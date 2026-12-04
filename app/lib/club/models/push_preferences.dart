/// The kinds of OS notification a member can switch off (messages/0018-live-updates-push/
/// §2.2). The wire name is also the Android notification channel id.
enum PushCategory {
  /// `comment`, `comment_reply`, `mention`.
  conversation('conversation'),

  /// `reaction`, `comment_like`, `follow`, `remix`, `profile_banner`.
  appreciation('appreciation'),

  /// `followed_post`.
  following('following'),

  /// `post_promoted`, `post_approved`, `trust_granted`, `mod_hashtags_updated`,
  /// `reputation_change`, `moderator_granted`, `moderator_revoked`, `report_resolved`.
  account('account'),

  /// `new_report`. Shown to moderators only.
  moderation('moderation');

  final String wire;
  const PushCategory(this.wire);
}

/// `GET /me/notification-preferences`: per member, for all their devices, push only. The
/// Notifications page in the app records everything whatever these say.
class PushPreferences {
  final Map<String, bool> _push;
  const PushPreferences(this._push);

  /// A category the server did not send is on: that is its default, and a server that adds
  /// one later must not look switched off here.
  bool isOn(PushCategory c) => _push[c.wire] ?? true;

  PushPreferences withValue(PushCategory c, bool on) =>
      PushPreferences({..._push, c.wire: on});

  factory PushPreferences.fromJson(Map<String, dynamic> j) {
    final raw = j['push'];
    return PushPreferences({
      if (raw is Map)
        for (final e in raw.entries)
          if (e.value is bool) e.key.toString(): e.value as bool,
    });
  }
}
