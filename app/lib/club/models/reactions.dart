/// The curated reaction set surfaced in the app (SPEC-CLUB §12). The server
/// accepts any emoji, but the app presents these five for consistency with the
/// website.
const List<String> kReactionEmojis = ['👍', '❤️', '🔥', '😊', '💎'];

/// Per-post reaction aggregate: `GET /post/{id}/reactions`.
class ReactionTotals {
  final Map<String, int> totals;
  final Map<String, int> authenticatedTotals;
  final Map<String, int> anonymousTotals;
  final Set<String> mine;

  const ReactionTotals({
    this.totals = const {},
    this.authenticatedTotals = const {},
    this.anonymousTotals = const {},
    this.mine = const {},
  });

  static Map<String, int> _intMap(Object? v) {
    if (v is! Map) return const {};
    return v.map((k, val) => MapEntry(k.toString(), (val as num).toInt()));
  }

  factory ReactionTotals.fromJson(Map<String, dynamic> j) => ReactionTotals(
        totals: _intMap(j['totals']),
        authenticatedTotals: _intMap(j['authenticated_totals']),
        anonymousTotals: _intMap(j['anonymous_totals']),
        mine: ((j['mine'] as List?) ?? const []).map((e) => e.toString()).toSet(),
      );

  int countFor(String emoji) => totals[emoji] ?? 0;
  bool hasMine(String emoji) => mine.contains(emoji);
  int get mineCount => mine.length;

  /// Per-emoji counts derived from a fetched reactor list, ordered by the curated
  /// set first (then any others), so a summary header stays consistent with the rows.
  ///
  /// [guests] adds the faceless guest reactions of the same list, so the summary
  /// matches the member rows plus the guest rows.
  static Map<String, int> countEmojis(List<ReactionUser> reactors,
      {List<GuestReactionCount> guests = const []}) {
    final raw = <String, int>{};
    for (final r in reactors) {
      raw[r.emoji] = (raw[r.emoji] ?? 0) + 1;
    }
    for (final g in guests) {
      raw[g.emoji] = (raw[g.emoji] ?? 0) + g.count;
    }
    final out = <String, int>{};
    for (final e in kReactionEmojis) {
      if (raw.containsKey(e)) out[e] = raw.remove(e)!;
    }
    out.addAll(raw); // any non-curated emojis the server returned, in encounter order
    return out;
  }

  /// Optimistic local toggle of one emoji (add/remove), respecting idempotency.
  /// Caller enforces the ≤5/user cap before adding.
  ReactionTotals withLocal({required String emoji, required bool add}) {
    final t = Map<String, int>.from(totals);
    final mn = Set<String>.from(mine);
    if (add && !mn.contains(emoji)) {
      mn.add(emoji);
      t[emoji] = (t[emoji] ?? 0) + 1;
    } else if (!add && mn.contains(emoji)) {
      mn.remove(emoji);
      final c = (t[emoji] ?? 1) - 1;
      if (c <= 0) {
        t.remove(emoji);
      } else {
        t[emoji] = c;
      }
    }
    return ReactionTotals(
      totals: t,
      authenticatedTotals: authenticatedTotals,
      anonymousTotals: anonymousTotals,
      mine: mn,
    );
  }
}

/// One member row of the Reactions page: an item of `GET /post/{id}/reaction-users`.
/// The list is capped at the 200 most recent (no pagination). Guests are not in it;
/// they come as per-emoji counts ([GuestReactionCount]).
class ReactionUser {
  final String emoji;
  final DateTime? createdAt;
  final String handle;
  final String? avatarUrl;
  final String? sqid;

  const ReactionUser({
    required this.emoji,
    required this.createdAt,
    required this.handle,
    this.avatarUrl,
    this.sqid,
  });

  factory ReactionUser.fromJson(Map<String, dynamic> j) => ReactionUser(
        emoji: (j['emoji'] ?? '').toString(),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()),
        handle: (j['user_handle'] ?? '').toString(),
        avatarUrl: j['user_avatar_url'] as String?,
        sqid: j['user_public_sqid'] as String?,
      );
}

/// How many guest (signed-out) reactions carry one emoji: an entry of `guests` in
/// `GET /post/{id}/reaction-users` (messages/0014-guest-reactions/). Guests are
/// faceless by contract: no name, no avatar, no time, only a count per emoji.
class GuestReactionCount {
  final String emoji;
  final int count;

  const GuestReactionCount({required this.emoji, required this.count});

  factory GuestReactionCount.fromJson(Map<String, dynamic> j) => GuestReactionCount(
        emoji: (j['emoji'] ?? '').toString(),
        count: (j['count'] as num?)?.toInt() ?? 0,
      );
}

/// Everyone who reacted to a post: `GET /post/{id}/reaction-users`. Shape is
/// `{items, total, guests, guest_total}`, not the cursor-paged `Page<T>` envelope.
class PostReactors {
  /// Member rows, newest first (server-capped at 200).
  final List<ReactionUser> members;

  /// Guest reactions per emoji, in the server's order (count descending, then emoji).
  final List<GuestReactionCount> guests;

  const PostReactors({this.members = const [], this.guests = const []});

  /// A server that predates the guest fields sends neither; both then read as none.
  /// `guest_total` is not read: it is the sum of the counts, which [guestTotal] takes
  /// from the rows shown, so the header can never disagree with them.
  factory PostReactors.fromJson(Map<String, dynamic> j) => PostReactors(
        members: ((j['items'] as List?) ?? const [])
            .map((e) => ReactionUser.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        guests: ((j['guests'] as List?) ?? const [])
            .map((e) => GuestReactionCount.fromJson((e as Map).cast<String, dynamic>()))
            .where((g) => g.emoji.isNotEmpty && g.count > 0)
            .toList(),
      );

  int get guestTotal => guests.fold(0, (sum, g) => sum + g.count);

  /// The header count: member rows plus guest reactions.
  int get total => members.length + guestTotal;

  bool get isEmpty => members.isEmpty && guests.isEmpty;

  /// Per-emoji counts of members and guests together, curated emojis first.
  Map<String, int> get emojiCounts => ReactionTotals.countEmojis(members, guests: guests);
}
