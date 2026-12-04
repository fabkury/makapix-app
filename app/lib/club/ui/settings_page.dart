import 'package:flutter/material.dart';

import 'package:makapix_club/l10n/app_locale.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/language_page.dart';
import 'package:makapix_club/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/monitored_hashtags.dart';
import '../models/club_error.dart';
import '../models/club_user.dart';
import '../state/animation_settings.dart';
import '../state/api_providers.dart';
import '../state/publish_providers.dart';
import '../state/auth_controller.dart';
import 'auth/account_management_page.dart';
import 'blocked_users_page.dart';
import 'mentions_settings_page.dart';
import 'monitored_hashtags_page.dart';
import 'notification_settings_page.dart';
import 'scaling_lab_page.dart';
import 'widgets/common.dart';
import 'widgets/external_links.dart';

/// User settings (`SPEC-CLUB.md` §21). General holds the device-local options that need no
/// account (language); Account tiles push sub-pages (account management, blocked users, the
/// monitored-hashtag content filter) and end with the Displayed on privacy switch; Playback is
/// device-local. Mirrors the website's
/// `/u/{sqid}/settings`.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final signedIn = ref.watch(authControllerProvider).isSignedIn;
    // Safety affordances (blocked-users list, community/contact links) appear
    // once the moderation config key is live.
    final moderation = ref.watch(serverConfigProvider).valueOrNull?.moderation;
    // "N of M shown" summary for the monitored-hashtags tile; updates via the
    // auth controller when the sub-page saves.
    final approved =
        ref.watch(authControllerProvider).me?.user.approvedHashtags ?? const [];
    final shownCount = approved.where(kMonitoredHashtagTags.contains).length;
    // The Mentions row rides the same launch signal as the composers.
    final mentionsEnabled =
        ref.watch(serverConfigProvider).valueOrNull?.mentionsEnabled ?? false;
    final mentionPolicy = ref.watch(authControllerProvider).me?.user.mentionPolicy ??
        MentionPolicy.everyone;
    // The language row needs no account, so it leads the page signed in or out. It only
    // appears once the build offers more than English (kTranslationsShipped).
    final languageRows = availableLanguages.length > 1
        ? <Widget>[
            Text(l10n.settingsSectionGeneral, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            const LanguageTile(),
            const Divider(height: 24),
          ]
        : const <Widget>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle), actions: [
        // Developer builds only (kScalingLab): the nearest-neighbor vs smooth comparison.
        if (kScalingLab)
          IconButton(
            icon: const Icon(Icons.compare),
            tooltip: 'Scaling lab', // l10n-ignore: developer-only entry, absent from store builds
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const ScalingLabPage())),
          ),
      ]),
      body: CenteredContent(
          child: signedIn
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ...languageRows,
                Text(l10n.settingsSectionAccount, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.manage_accounts_outlined),
                  title: Text(l10n.settingsAccountManagement),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const AccountManagementPage())),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.notifications_outlined),
                  title: Text(l10n.notifications),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const NotificationSettingsPage())),
                ),
                if (moderation != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.block),
                    title: Text(l10n.settingsBlockedUsers),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const BlockedUsersPage())),
                  ),
                if (mentionsEnabled)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.alternate_email),
                    title: Text(l10n.settingsMentions),
                    subtitle: Text(
                      l10n.settingsMentionsSummary(mentionPolicy.wire),
                      style: const TextStyle(color: Colors.white54),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const MentionsSettingsPage())),
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tag),
                  title: Text(l10n.settingsMonitoredHashtags),
                  subtitle: Text(
                    l10n.settingsMonitoredHashtagsSummary(shownCount, kMonitoredHashtags.length),
                    style: const TextStyle(color: Colors.white54),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const MonitoredHashtagsPage())),
                ),
                const _DisplayedOnSwitch(),
                const Divider(height: 24),
                // Playback is the page's first LOCAL setting: device-scoped, persisted via
                // SharedPreferences, and applied immediately — no Save button (unlike the
                // server-side monitored-hashtags sub-page above).
                Text(l10n.settingsSectionPlayback, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                SwitchListTile(
                  value: ref.watch(animationAutoplayProvider),
                  onChanged: (v) => ref.read(animationAutoplayProvider.notifier).set(v),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.settingsPlayAnimations),
                  subtitle: Text(
                    l10n.settingsPlayAnimationsSubtitle,
                    style: const TextStyle(color: Colors.white54),
                  ),
                ),
                if (moderation != null) ...[
                  const Divider(height: 24),
                  Text(l10n.settingsSectionCommunity, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  if (moderation.guidelinesUrl.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.gavel_outlined),
                      title: Text(l10n.settingsCommunityRules),
                      trailing: const Icon(Icons.open_in_new, size: 16),
                      onTap: () => openExternalUrl(context, moderation.guidelinesUrl),
                    ),
                  if (moderation.moderationPolicyUrl.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.shield_outlined),
                      title: Text(l10n.settingsModerationPolicy),
                      trailing: const Icon(Icons.open_in_new, size: 16),
                      onTap: () => openExternalUrl(context, moderation.moderationPolicyUrl),
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.mail_outline),
                    title: Text(l10n.settingsContactModerators),
                    subtitle: Text(moderation.contactEmail),
                    onTap: () => openEmail(context, moderation.contactEmail),
                  ),
                ],
              ],
            )
          : Column(children: [
              if (languageRows.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start, children: languageRows),
                ),
              Expanded(
                child: SignInPrompt(
                  message: l10n.settingsSignInPrompt,
                  onSignIn: () => Navigator.pop(context),
                ),
              ),
            ])),
    );
  }
}

/// Account → "Show me in Displayed on lists" (`users.show_in_impression_lists`, server thread
/// `messages/0009-impression-list/`): one switch per account, on by default. Off hides the
/// member from every artwork's Displayed on list, for everyone; their showings still count.
///
/// Saved on the tap, like the Mentions radio: the switch moves at once and goes back, with a
/// message, when the server did not take the change (offline included).
class _DisplayedOnSwitch extends ConsumerStatefulWidget {
  const _DisplayedOnSwitch();

  @override
  ConsumerState<_DisplayedOnSwitch> createState() => _DisplayedOnSwitchState();
}

class _DisplayedOnSwitchState extends ConsumerState<_DisplayedOnSwitch> {
  /// The value being saved; null when idle, and the account's own value shows.
  bool? _pending;

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(m)));

  Future<void> _save(bool next) async {
    if (_pending != null) return;
    final userKey = ref.read(authControllerProvider).me?.user.userKey ?? '';
    if (userKey.isEmpty) {
      _toast(context.l10n.commonNoAccountId);
      return;
    }
    final saveFailed = context.l10n.commonSaveChangesFailed;
    setState(() => _pending = next);
    String? failure;
    try {
      final applied =
          await ref.read(settingsApiProvider).setShowInImpressionLists(userKey, next);
      ref.read(authControllerProvider.notifier).updateShowInImpressionLists(applied);
    } on ClubError catch (e) {
      failure = e.describe(saveFailed);
    } catch (_) {
      failure = saveFailed;
    }
    if (!mounted) return;
    setState(() => _pending = null);
    if (failure != null) _toast(failure);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final saved = ref.watch(
        authControllerProvider.select((s) => s.me?.user.showInImpressionLists ?? true));
    return SwitchListTile(
      value: _pending ?? saved,
      onChanged: _pending != null ? null : _save,
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.tv_outlined),
      title: Text(l10n.settingsShowInDisplayedOn),
      subtitle: Text(
        l10n.settingsShowInDisplayedOnSubtitle,
        style: const TextStyle(color: Colors.white54),
      ),
    );
  }
}
