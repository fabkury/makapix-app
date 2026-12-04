import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../api/club_api_client.dart';
import '../auth/apple_oauth.dart';
import '../auth/club_session.dart';
import '../auth/github_oauth.dart';
import '../auth/restore_credential_service.dart';
import '../config/club_config.dart';
import '../models/club_error.dart';
import '../models/club_user.dart';

// ---- providers (single instances per ProviderContainer) ----

final clubConfigProvider = Provider<ClubConfig>((_) => ClubConfig.defaultConfig);

final clubSessionProvider =
    Provider<ClubSession>((ref) => ClubSession(config: ref.watch(clubConfigProvider)));

final clubApiClientProvider =
    Provider<ClubApiClient>((ref) => ClubApiClient(ref.watch(clubSessionProvider)));

final githubOAuthProvider =
    Provider<GithubOAuth>((ref) => GithubOAuth(ref.watch(clubConfigProvider)));

final appleOAuthProvider = Provider<AppleOAuth>((_) => const AppleOAuth());

/// Zero-Tap Sign-In (Play requirement, April 2027). Self-disables off Android.
final restoreCredentialServiceProvider = Provider<RestoreCredentialService>((ref) =>
    RestoreCredentialService(
      session: ref.watch(clubSessionProvider),
      api: ref.watch(clubApiClientProvider),
    ));

final authControllerProvider = StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(
    session: ref.watch(clubSessionProvider),
    api: ref.watch(clubApiClientProvider),
    oauth: ref.watch(githubOAuthProvider),
    apple: ref.watch(appleOAuthProvider),
    restore: ref.watch(restoreCredentialServiceProvider),
  )..init();
});

/// The signed-in user's stable id (`sub`), or null when signed out. Viewer-scoped keep-alive
/// providers (home feeds, grid-like overrides, notifications) watch this so an account switch
/// (A → signed out → B) rebuilds them, instead of leaking user A's server-filtered feed content
/// (e.g. monitored-hashtag posts), likes, or notifications into user B's session. The `select`
/// means token refreshes and same-user profile edits (`reloadMe`) rebuild nothing.
final currentUserSubProvider =
    Provider<String?>((ref) => ref.watch(authControllerProvider.select((s) => s.me?.user.sub)));

/// Whether the signed-in user holds the moderator (or owner) site role — the
/// single gate for every moderation affordance. Role changes only land via a
/// `/auth/me` refetch, so this is as live as [ClubMe] itself. The `select`
/// keeps token refreshes and profile edits from rebuilding moderation UI.
///
/// A cached identity that the server has not yet revalidated ([AuthState.stale]) never
/// unlocks moderation: a revoked moderator must not see the hub offline. Costs nothing —
/// every moderation action needs the server anyway.
final isModeratorProvider = Provider<bool>((ref) => ref.watch(
    authControllerProvider.select((s) => !s.stale && (s.me?.canModerate ?? false))));

// ---- state ----

enum AuthStatus { loading, signedOut, signingIn, signedIn, error }

class AuthState {
  final AuthStatus status;
  final ClubMe? me;
  final String? error;

  /// The machine-readable [ClubError.code] for a failure (e.g.
  /// `email_not_verified`), so the UI can offer a tailored next step.
  final String? errorCode;

  /// Signed in from the **cached** identity (the last successful `/auth/me`, persisted beside
  /// the tokens) and not yet revalidated by the server. True from the first frame of a cold
  /// start until `/auth/me` answers; stays true while it can't be reached — with [error] set
  /// once an attempt has failed — so the UI can say so and offer a retry. Everything a stale
  /// identity unlocks is safe: the server is the real gate for every action, and moderation UI
  /// stays hidden until revalidation ([isModeratorProvider]).
  final bool stale;

  const AuthState(this.status, {this.me, this.error, this.errorCode, this.stale = false});

  const AuthState.loading() : this(AuthStatus.loading);
  const AuthState.signedOut() : this(AuthStatus.signedOut);
  const AuthState.signingIn() : this(AuthStatus.signingIn);
  AuthState.signedIn(ClubMe me, {bool stale = false, String? error})
      : this(AuthStatus.signedIn, me: me, stale: stale, error: error);
  const AuthState.failure(String message, {String? code})
      : this(AuthStatus.error, error: message, errorCode: code);

  bool get isSignedIn => status == AuthStatus.signedIn;
  bool get isBusy => status == AuthStatus.loading || status == AuthStatus.signingIn;

  /// Signed in from the cache and the last revalidation attempt failed to reach the server —
  /// the "showing your saved sign-in" condition the home page surfaces with a retry.
  bool get isOfflineSignedIn => isSignedIn && stale && error != null;

  /// True when a failure means the email is registered but unverified — the UI
  /// routes these to the verify-email screen. Tolerant of envelope differences.
  bool get isUnverified =>
      status == AuthStatus.error &&
      (errorCode == 'email_not_verified' ||
          (error?.toLowerCase().contains('not verified') ?? false));
}

/// Orchestrates sign-in/out and exposes [AuthState] to the UI. The editor never
/// waits on this — auth runs in the background and gates only Club actions.
class AuthController extends StateNotifier<AuthState> {
  final ClubSession session;
  final ClubApiClient api;
  final GithubOAuth oauth;
  final AppleOAuth apple;

  /// Zero-Tap Sign-In (Android Restore Credentials). Nullable so tests and non-Android builds can
  /// leave it out entirely — every call site is null-safe and the feature simply doesn't run.
  final RestoreCredentialService? restore;

  AuthController({
    required this.session,
    required this.api,
    required this.oauth,
    this.apple = const AppleOAuth(),
    this.restore,
  }) : super(const AuthState.loading()) {
    // A background refresh failure clears tokens but can't drive our state directly; listen for it
    // so we leave the signed-in UI instead of becoming a zombie session with no token. [audit F-4b]
    session.onSessionInvalidated = _onSessionInvalidated;
    // Zero-Tap Sign-In: register this device's restore credential once per interactive sign-in.
    //
    // NOT on every cold start, which is what an earlier revision did: Credential Manager mints a
    // NEW credential on each call, so `credential_id` differs every time and the server's upsert
    // never fires — it inserts. Android keeps only one restore key per app per device, so each
    // launch orphaned the previous row permanently (server message 0007 found three dead rows from
    // three test launches). Anchoring on the grant means one row per sign-in instead.
    //
    // Not awaited: registration must never delay the UI reaching the signed-in state.
    session.onInteractiveSignIn = () => unawaited(restore?.register() ?? Future.value());
    appLanguage.addListener(syncLocale);
  }

  void _onSessionInvalidated([ClubError? cause]) {
    if (!mounted) return;
    if (cause != null) {
      // Banned or deactivated: say so on the sign-in form instead of a silent sign-out.
      state = AuthState.failure(cause.message, code: cause.code);
    } else if (state.status != AuthStatus.signedOut) {
      state = const AuthState.signedOut();
    }
  }

  @override
  void dispose() {
    session.onSessionInvalidated = null;
    session.onInteractiveSignIn = null;
    appLanguage.removeListener(syncLocale);
    super.dispose();
  }

  /// Load persisted tokens; if present, verify by fetching /auth/me.
  Future<void> init() async {
    try {
      await session.load();
    } catch (_) {
      // Secure storage can throw (e.g. an Android Keystore reset). Degrade to signed-out rather
      // than hanging on the loading spinner forever; drop any corrupt entry. [audit F-5]
      try {
        await session.clear();
      } catch (_) {/* best-effort */}
      state = const AuthState.signedOut();
      return;
    }
    if (!session.isSignedIn) {
      // Zero-Tap Sign-In: no tokens may mean a clean install *or* a device migration, which
      // cannot carry the token store (its Keystore key is non-exportable). Try a silent restore
      // before routing to the welcome screen. We are still in AuthStatus.loading here, which the
      // home page renders as a resolving surface with the editor and the local library reachable
      // (never a blocking spinner); the attempt is hard-bounded by
      // RestoreCredentialService.attemptTimeout so it cannot strand the app there. Any failure
      // falls through to exactly today's behavior.
      final restored = await restore?.tryRestore() ?? false;
      if (!restored) {
        state = const AuthState.signedOut();
        return;
      }
    } else {
      // Optimistic signed-in: enter the signed-in state from the cached identity NOW, before the
      // network. The elevator case (the phone believes it is online but nothing gets through)
      // used to hold the whole Club behind `/auth/me` for the full connect timeout; with the
      // cache the home paints at once and `/auth/me` revalidates behind it. A missing or corrupt
      // cache (first launch after the update, or a tampered entry) just means today's path.
      final me = _cachedMe();
      if (me != null) state = AuthState.signedIn(me, stale: true);
    }
    await _loadMe();
  }

  ClubMe? _cachedMe() {
    final json = session.cachedMeJson;
    if (json == null) return null;
    try {
      return ClubMe.fromJson((jsonDecode(json) as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  /// Re-fetch `/auth/me` and flip to signed-in (or signed-out on an auth error).
  /// Used after the in-app registration sign-in and after onboarding /
  /// account-management changes so the UI reflects the server immediately.
  Future<void> reloadMe() => _loadMe();

  Future<void> _loadMe() async {
    try {
      final json = await api.me();
      final me = ClubMe.fromJson(json);
      // Persist the identity for the next cold start (every revalidation refreshes it, so
      // handle/avatar/role changes reach the cache). Not awaited: a slow secure-storage write
      // must never delay the signed-in UI.
      unawaited(session.cacheMe(jsonEncode(json)));
      state = AuthState.signedIn(me);
      syncLocale();
    } on ClubError catch (e) {
      if (e.isAuth) {
        // The server rejected the tokens: the cached identity goes with them (session.clear).
        await session.clear();
        state = const AuthState.signedOut();
      } else if (e.isAccountBlocked) {
        await session.clear();
        state = AuthState.failure(e.message, code: e.code);
      } else {
        final msg = e.describe(appL10n.authAccountLoadError);
        _keepStaleOr(AuthState.failure(msg), msg);
      }
    } catch (_) {
      final msg = appL10n.authAccountLoadError;
      _keepStaleOr(AuthState.failure(msg), msg);
    }
  }

  /// A revalidation that could not reach the server keeps the optimistic signed-in state (now
  /// flagged with the error, for the home page's offline strip); without a cached identity it
  /// is the plain failure it always was.
  void _keepStaleOr(AuthState failure, String message) {
    final cur = state;
    final me = cur.me;
    if (cur.isSignedIn && cur.stale && me != null) {
      state = AuthState.signedIn(me, stale: true, error: message);
    } else {
      state = failure;
    }
  }

  /// The user and tag last sent to the server (`userKey|tag`), so a language is sent once.
  String? _sentLocale;

  /// Keeps the user's server-side locale (the language of their emails) equal to the
  /// language the app shows: after every sign-in and whenever the language changes.
  /// Best-effort and never awaited: a failure is retried at the next sign-in or change.
  void syncLocale() {
    final me = state.me;
    final tag = appLanguageTag();
    if (!state.isSignedIn || state.stale || me == null || me.user.userKey.isEmpty) return;
    final sent = '${me.user.userKey}|$tag';
    if (tag == me.user.locale || sent == _sentLocale) return;
    _sentLocale = sent;
    unawaited(api.setLocale(me.user.userKey, tag).catchError((Object _) {
      if (_sentLocale == sent) _sentLocale = null;
    }));
  }

  Future<void> loginPassword(String email, String password) async {
    state = const AuthState.signingIn();
    try {
      await session.loginPassword(email.trim(), password);
      await _loadMe();
    } on ClubError catch (e) {
      // A plain 401 here is the server's "Invalid email or password." (code unauthorized).
      final msg = e.code == 'unauthorized'
          ? appL10n.authWrongCredentials
          : e.describe(appL10n.authSignInFailed);
      state = AuthState.failure(msg, code: e.code);
    } catch (_) {
      state = AuthState.failure(appL10n.commonUnexpectedError);
    }
  }

  Future<void> loginGithub() async {
    state = const AuthState.signingIn();
    try {
      final res = await oauth.authorize();
      await session.exchangeAuthCode(res.code, res.verifier);
      await _loadMe();
    } on ClubError catch (e) {
      state = AuthState.failure(e.describe(appL10n.githubFailedRetry));
    } catch (_) {
      state = AuthState.failure(appL10n.commonUnexpectedError);
    }
  }

  /// Sign in with Apple (iOS 13+). Gated behind [ClubConfig.kAppleSignInEnabled] +
  /// [AppleOAuth.isAvailable]; the UI only shows the button when both hold. Mirrors
  /// [loginGithub]: grab the Apple credential, exchange it for Makapix tokens, load /me.
  Future<void> loginApple() async {
    state = const AuthState.signingIn();
    try {
      final r = await apple.authorize();
      await session.loginApple(
        identityToken: r.identityToken,
        rawNonce: r.rawNonce,
        authorizationCode: r.authorizationCode,
        givenName: r.givenName,
        familyName: r.familyName,
        email: r.email,
      );
      await _loadMe();
    } on ClubError catch (e) {
      // A user-canceled sheet returns to the form quietly rather than as an error.
      if (e.code == 'apple_canceled') {
        state = const AuthState.signedOut();
      } else {
        state = AuthState.failure(e.describe(appL10n.appleFailed), code: e.code);
      }
    } catch (_) {
      state = AuthState.failure(appL10n.commonUnexpectedError);
    }
  }

  /// Runs at the start of a deliberate sign-out, while the session can still reach the
  /// server: push uses it to unregister this device's token
  /// (messages/0018-live-updates-push/ §2.1). Best-effort and bounded.
  Future<void> Function()? beforeLogout;

  Future<void> logout() async {
    try {
      await beforeLogout?.call().timeout(const Duration(seconds: 6));
    } catch (_) {/* it must not be able to block signing out */}
    // Zero-Tap Sign-In: drop the restore credential only on *explicit* sign-out. The involuntary
    // clears (corrupt storage, 401 on /auth/me, failed refresh) deliberately keep it — those are
    // recoverable, and discarding it there would cost the user their next silent sign-in for no
    // security gain. Best-effort: it must not be able to block signing out.
    await restore?.clear();
    await session.logout();
    state = const AuthState.signedOut();
  }

  /// Reflect a settings change to the monitored-hashtag filter in the in-memory
  /// session, so the UI sees it without a full `/auth/me` round-trip. (Feeds are
  /// filtered server-side, so callers also re-fetch them after this.)
  void updateApprovedHashtags(List<String> tags) {
    final me = state.me;
    if (me == null) return;
    state = AuthState.signedIn(me.copyWith(user: me.user.copyWith(approvedHashtags: tags)),
        stale: state.stale, error: state.error);
  }

  /// Mirror a saved `mention_policy` into the cached identity, so Settings
  /// reflects it without a round trip to `/auth/me`.
  void updateMentionPolicy(MentionPolicy policy) {
    final me = state.me;
    if (me == null) return;
    state = AuthState.signedIn(me.copyWith(user: me.user.copyWith(mentionPolicy: policy)),
        stale: state.stale, error: state.error);
  }

  /// Mirror a saved `show_in_impression_lists` into the in-memory identity, so Settings
  /// reflects it without a round trip to `/auth/me`.
  void updateShowInImpressionLists(bool show) {
    final me = state.me;
    if (me == null) return;
    state = AuthState.signedIn(
        me.copyWith(user: me.user.copyWith(showInImpressionLists: show)),
        stale: state.stale,
        error: state.error);
  }

  /// Dismiss an error back to the sign-in form.
  void reset() => state = const AuthState.signedOut();
}
