import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../models/club_error.dart';
import '../models/push_preferences.dart';
import '../push/push_messaging.dart';
import '../state/auth_controller.dart';
import '../state/push_controller.dart';
import 'widgets/common.dart';

/// Settings → Notifications: which OS notifications the member gets
/// (`/me/notification-preferences`, messages/0018-live-updates-push/ §2.2), and whether this
/// device shows them at all.
///
/// The switches belong to the account, for all its devices, so they show on a device without
/// push too (a desktop), with a line saying so. Each saves on the tap, like the other
/// account switches: it moves at once and goes back, with a message, when the server did not
/// take the change.
class NotificationSettingsPage extends ConsumerStatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  ConsumerState<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends ConsumerState<NotificationSettingsPage> {
  late final AppLifecycleListener _lifecycle;

  /// Null until asked; stays null where the device has no push.
  PushPermission? _permission;

  /// The member tried to turn notifications on here and the OS still refuses.
  bool _refused = false;

  /// What the server last said, once a switch was saved (the fetched value before that).
  PushPreferences? _saved;
  PushCategory? _saving;
  bool? _savingValue;

  @override
  void initState() {
    super.initState();
    _checkPermission();
    // The member may have changed the permission in the system settings and come back.
    _lifecycle = AppLifecycleListener(onResume: _checkPermission);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _checkPermission() async {
    final messaging = ref.read(pushMessagingProvider);
    if (!messaging.supported) return;
    try {
      if (!await messaging.init()) return;
      final p = await messaging.permission();
      if (mounted) setState(() => _permission = p);
    } catch (_) {/* the notice just stays as it is */}
  }

  Future<void> _turnOn() async {
    final messaging = ref.read(pushMessagingProvider);
    PushPermission p;
    try {
      p = await messaging.requestPermission();
    } catch (_) {
      p = PushPermission.denied;
    }
    await PushAskMemory.markAsked();
    if (!mounted) return;
    setState(() {
      _permission = p;
      _refused = p != PushPermission.granted;
    });
    // iOS hands out the token only now.
    if (p == PushPermission.granted) ref.read(pushControllerProvider).register();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(m)));

  Future<void> _save(PushCategory category, bool on) async {
    if (_saving != null) return;
    final saveFailed = context.l10n.commonSaveChangesFailed;
    setState(() {
      _saving = category;
      _savingValue = on;
    });
    String? failure;
    PushPreferences? applied;
    try {
      applied = await ref.read(pushApiProvider).setPreference(category, on);
    } on ClubError catch (e) {
      failure = e.describe(saveFailed);
    } catch (_) {
      failure = saveFailed;
    }
    if (!mounted) return;
    setState(() {
      _saving = null;
      _savingValue = null;
      if (applied != null) _saved = applied;
    });
    if (failure != null) _toast(failure);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final supported = ref.watch(pushMessagingProvider).supported;
    final async = ref.watch(pushPreferencesProvider);
    final prefs = _saved ?? async.valueOrNull;
    final moderator = ref.watch(isModeratorProvider);
    const muted = TextStyle(color: Colors.white54);

    Widget toggle(PushCategory c, String title, String description) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _saving == c ? _savingValue! : prefs!.isOn(c),
          onChanged: _saving != null ? null : (v) => _save(c, v),
          title: Text(title),
          subtitle: Text(description, style: muted),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.notifications)),
      body: CenteredContent(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.pushIntro, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 12),
            if (!supported)
              _Notice(icon: Icons.devices_other_outlined, text: l10n.pushNotOnThisDevice)
            else if (_permission != null && _permission != PushPermission.granted)
              _Notice(
                icon: Icons.notifications_off_outlined,
                text: _refused
                    ? '${l10n.pushPermissionOff} ${l10n.pushPermissionDeniedHint}'
                    : l10n.pushPermissionOff,
                action: _refused ? null : l10n.pushTurnOn,
                onAction: _turnOn,
              ),
            const SizedBox(height: 4),
            if (prefs == null && async.hasError)
              ClubErrorRetry(
                message: clubErrorText(async.error!, l10n.pushPrefsLoadFailed),
                onRetry: () async => ref.invalidate(pushPreferencesProvider),
              )
            else if (prefs == null)
              const Padding(
                  padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              toggle(PushCategory.conversation, l10n.pushCatConversation,
                  l10n.pushCatConversationDesc),
              toggle(PushCategory.appreciation, l10n.pushCatAppreciation,
                  l10n.pushCatAppreciationDesc),
              toggle(PushCategory.following, l10n.pushCatFollowing, l10n.pushCatFollowingDesc),
              toggle(PushCategory.account, l10n.pushCatAccount, l10n.pushCatAccountDesc),
              if (moderator)
                toggle(PushCategory.moderation, l10n.pushCatModeration,
                    l10n.pushCatModerationDesc),
            ],
          ],
        ),
      ),
    );
  }
}

/// A boxed line about this device, with an optional button.
class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  const _Notice({required this.icon, required this.text, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: cs.onSurfaceVariant))),
        ]),
        if (action != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(onPressed: onAction, child: Text(action!)),
          ),
      ]),
    );
  }
}

/// Puts the one-time "Turn on notifications?" question, before the system prompt: the OS lets
/// an app ask only once or twice, so the app first says what it would notify about. Asked the
/// first time a signed-in member opens the Notifications page on a device that has push and
/// has not granted it; never again after that, whatever the answer (Settings → Notifications
/// keeps the button).
Future<void> maybeAskForPush(BuildContext context, WidgetRef ref) async {
  final messaging = ref.read(pushMessagingProvider);
  if (!messaging.supported) return;
  try {
    if (!await messaging.init()) return;
    if (await messaging.permission() == PushPermission.granted) return;
    if (await PushAskMemory.asked()) return;
  } catch (_) {
    return;
  }
  if (!context.mounted) return;
  await PushAskMemory.markAsked();
  if (!context.mounted) return;
  final l10n = context.l10n;
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.pushAskTitle),
      content: Text(l10n.pushAskBody),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.pushAskLater)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.pushTurnOn)),
      ],
    ),
  );
  if (yes != true) return;
  try {
    final p = await messaging.requestPermission();
    if (p == PushPermission.granted) ref.read(pushControllerProvider).register();
  } catch (_) {/* Settings → Notifications still offers it */}
}
