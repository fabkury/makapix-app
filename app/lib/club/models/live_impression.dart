import 'post.dart';

/// One row of "Live on players": an artwork a player is showing, as listed on the
/// Contribute page (`GET /live/impressions`, server thread `messages/0021-live-impressions/`).
///
/// **A row never says whose device it was**: the server sends the device's model only, because
/// the time here is "now" and would tell when someone's player is running. Nothing in this
/// model can name the device's owner; do not add it.
class LiveImpression {
  /// Opaque, unique per row and stable across requests: the list key, and what tells a new row
  /// from one already on screen. A device that shows the same artwork again keeps its row and
  /// its id; the row moves to the top with a later [shownAt] (thread 0021, message 0004).
  final String id;

  /// UTC time of the latest showing. Null when the server sent none or it could not be read.
  final DateTime? shownAt;

  /// The model the player reports ("p3a"). Null when it reported none.
  final String? deviceModel;

  /// The showing came from the website's Web Player.
  final bool webPlayer;

  final Post post;

  const LiveImpression({
    required this.id,
    required this.post,
    this.shownAt,
    this.deviceModel,
    this.webPlayer = false,
  });

  /// Null for a row this build cannot show: no id, no post, or a post that is not an artwork
  /// (docs/adr/0077). Unknown fields are ignored.
  static LiveImpression? fromJson(Map<String, dynamic> j) {
    final id = (j['id'] ?? '').toString();
    final rawPost = j['post'];
    if (id.isEmpty || rawPost is! Map) return null;
    final post = Post.fromJson(rawPost.cast<String, dynamic>());
    if (!post.isArtwork || post.sqid.isEmpty) return null;
    final model = j['device_model']?.toString().trim();
    return LiveImpression(
      id: id,
      post: post,
      shownAt: DateTime.tryParse((j['shown_at'] ?? '').toString())?.toUtc(),
      deviceModel: model == null || model.isEmpty ? null : model,
      webPlayer: j['web_player'] == true,
    );
  }

  /// The rows of a `{items: [...]}` answer, in the server's order (newest first). Rows this
  /// build cannot show are left out, and so is a second row with an id already seen.
  static List<LiveImpression> listFromJson(Object? raw) {
    final out = <LiveImpression>[];
    if (raw is! List) return out;
    final seen = <String>{};
    for (final e in raw) {
      if (e is! Map) continue;
      final row = fromJson(e.cast<String, dynamic>());
      if (row != null && seen.add(row.id)) out.add(row);
    }
    return out;
  }
}
