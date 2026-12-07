// OS push notifications, the app's half (messages/0018-live-updates-push/ Part 2): keep the
// server's copy of this device's token current while a member is signed in, forget it when
// they sign out, and route a tapped push to where the same inbox item goes.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/push_api.dart';
import '../models/push_preferences.dart';
import '../push/push_messaging.dart';
import '../push/push_messaging_firebase.dart';
import 'auth_controller.dart';
import 'edit_bridge.dart' show openClubProvider;

final pushApiProvider = Provider<PushApi>((ref) => PushApi(ref.watch(clubApiClientProvider)));

/// The push service of this device and build. Tests override it with a fake.
final pushMessagingProvider = Provider<PushMessaging>((ref) => createPushMessaging());

/// A push the member tapped, waiting for the Club home to open it. Set by [PushTapRouter]
/// (which also asks the shell for the Club), cleared by the home when it navigates. The editor
/// sets an empty [PushOpen] here when the badge of an "Exit to Club" row is tapped: with
/// nothing to link to, the home opens the Notifications page.
final pendingPushOpenProvider = StateProvider<PushOpen?>((_) => null);

/// The member's push switches; refetched per account.
final pushPreferencesProvider = FutureProvider.autoDispose<PushPreferences>((ref) {
  ref.watch(currentUserSubProvider);
  return ref.read(pushApiProvider).preferences();
});

/// Whether this install has a push token registered for a member. It decides one thing: if
/// the push service is started when the app launches. The service belongs to a third party
/// (Firebase) and talks to it when started, so someone who only draws, or never signed in,
/// or signed out, never starts it. A launch needs it only to learn that a tapped
/// notification started the app, and only an install with a registered token gets
/// notifications.
class PushUseMemory {
  PushUseMemory._();

  static const String key = 'club.push_in_use_v1';

  static Future<bool> read() async {
    try {
      final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 2));
      return prefs.getBool(key) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> write(bool inUse) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getBool(key) ?? false) == inUse) return;
      await prefs.setBool(key, inUse);
    } catch (_) {/* costs the routing of one cold-start tap at worst */}
  }
}

/// Hands tapped notifications to the app: stores the tap in [pendingPushOpenProvider] and asks
/// the shell for the Club pillar, whose home then opens what the push is about.
class PushTapRouter {
  final Ref ref;
  StreamSubscription<PushOpen>? _taps;
  bool _started = false;

  PushTapRouter(this.ref);

  /// Idempotent. Called at launch on an install that uses push ([PushUseMemory]), and when a
  /// member's token is first registered in a session.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final messaging = ref.read(pushMessagingProvider);
    try {
      if (!await messaging.init()) return;
      _taps = messaging.onOpened.listen(_open, onError: (Object _) {});
      final first = await messaging.initialOpen();
      if (first != null) _open(first);
    } catch (e) {
      debugPrint('[push] taps not routed: $e'); // a tap then only brings the app forward
    }
  }

  void _open(PushOpen open) {
    ref.read(pendingPushOpenProvider.notifier).state = open;
    ref.read(openClubProvider.notifier).state++;
  }

  void dispose() => _taps?.cancel();
}

final pushTapRouterProvider = Provider<PushTapRouter>((ref) {
  final r = PushTapRouter(ref);
  ref.onDispose(r.dispose);
  return r;
});

class PushController {
  final Ref ref;
  StreamSubscription<String>? _refresh;
  String? _registered; // "<sub>|<token>" of the last registration this run
  String? _token;
  bool _disposed = false;

  PushController(this.ref);

  PushMessaging get _messaging => ref.read(pushMessagingProvider);

  /// The signed-in member changed: [sub] is null when signed out.
  void onIdentity(String? previous, String? sub) {
    if (sub != null) {
      unawaited(register());
    } else if (previous != null) {
      // Signed out without the sign-out button (a refused refresh, a ban): the server cannot
      // be told, so at least this device stops listening. A deliberate sign-out already did
      // both in [beforeLogout].
      ref.read(pendingPushOpenProvider.notifier).state = null;
      unawaited(_forgetLocalToken());
    }
  }

  /// Registers this device's token under the signed-in member: once per app start and
  /// member, and again whenever the token changes. Never throws.
  Future<void> register() async {
    final messaging = _messaging;
    try {
      if (_disposed || !await messaging.init()) return;
      unawaited(ref.read(pushTapRouterProvider).start());
      _refresh ??= messaging.onTokenRefresh.listen(_send, onError: (Object _) {});
      final token = await messaging.token();
      if (token != null) await _send(token);
    } catch (e) {
      debugPrint('[push] register skipped: $e');
    }
  }

  Future<void> _send(String token) async {
    final sub = ref.read(currentUserSubProvider);
    if (_disposed || sub == null || token.isEmpty) return;
    _token = token;
    final key = '$sub|$token';
    if (_registered == key) return;
    _registered = key; // claimed before the call, so a second caller meanwhile does not repeat it
    try {
      await ref.read(pushApiProvider).registerToken(token, _messaging.platform);
      unawaited(PushUseMemory.write(true));
    } catch (e) {
      // Offline, rate-limited, or a server from before push: the next app start tries again.
      if (_registered == key) _registered = null;
      debugPrint('[push] token not registered: $e');
    }
  }

  /// Runs before the session's tokens are dropped: tell the server, then forget the token
  /// locally whatever the server said. Bounded, so it cannot hold up signing out.
  Future<void> beforeLogout() async {
    final messaging = _messaging;
    if (!messaging.supported) return;
    try {
      final token = _token ?? await messaging.token().timeout(const Duration(seconds: 2));
      if (token != null) {
        await ref
            .read(pushApiProvider)
            .unregisterToken(token)
            .timeout(const Duration(seconds: 3));
      }
    } catch (e) {
      debugPrint('[push] unregister skipped: $e');
    }
    await _forgetLocalToken();
  }

  Future<void> _forgetLocalToken() async {
    final had = _token != null || _registered != null;
    _token = null;
    _registered = null;
    unawaited(PushUseMemory.write(false));
    final messaging = _messaging;
    if (!messaging.supported || !had) return;
    try {
      await messaging.deleteToken().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('[push] local token not deleted: $e');
    }
  }

  void dispose() {
    _disposed = true;
    _refresh?.cancel();
  }
}

/// Kept alive once the Club has shown: it follows the signed-in identity from then on.
final pushControllerProvider = Provider<PushController>((ref) {
  final c = PushController(ref);
  final auth = ref.read(authControllerProvider.notifier);
  auth.beforeLogout = c.beforeLogout;
  ref.onDispose(() {
    if (auth.beforeLogout == c.beforeLogout) auth.beforeLogout = null;
    c.dispose();
  });
  ref.listen<String?>(currentUserSubProvider, c.onIdentity, fireImmediately: true);
  return c;
});

/// Whether the one-time "Turn on notifications?" question was already put to this install.
class PushAskMemory {
  PushAskMemory._();

  static const String key = 'club.push_asked_v1';

  static Future<bool> asked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) ?? false;
    } catch (_) {
      return true; // cannot remember, so do not risk asking on every visit
    }
  }

  static Future<void> markAsked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, true);
    } catch (_) {/* asks again next time: acceptable */}
  }
}
