import 'dart:typed_data';

/// A request from the Club UI to open an artwork in the editor (club → editor).
/// Carries the downloaded bytes + the source post so the editor can later offer
/// "Replace original" / pre-fill remix metadata.
class ClubEditRequest {
  final Uint8List bytes;
  final int width;
  final int height;
  final int sourcePostId;
  final String sourceSqid;
  final String sourceTitle;
  final String sourceOwnerHandle;
  final bool isOwner;

  /// True when [bytes] are the post's layers (.mkpx) document — loaded into the
  /// engine as a full document (layers + frames). False when they are a
  /// rendered image to be imported (flattened).
  final bool isMkpx;

  /// Whether the source post currently has a layers file attached (drives the
  /// "replacing drops the layers file" warning at publish time).
  final bool sourceHasMkpx;

  /// The source post's `listed_at` (feed bump): when it can show as new again.
  final DateTime? sourceListedAt;

  const ClubEditRequest({
    required this.bytes,
    required this.width,
    required this.height,
    required this.sourcePostId,
    required this.sourceSqid,
    required this.sourceTitle,
    required this.sourceOwnerHandle,
    required this.isOwner,
    this.isMkpx = false,
    this.sourceHasMkpx = false,
    this.sourceListedAt,
  });
}

/// Provenance the editor keeps while editing a Club artwork; read by the publish
/// flow to offer Replace and pre-fill remix metadata.
///
/// It is stored with the drawing (ADR 0099), so it is still there after the artist opens another
/// drawing or restarts the app. What is stored is what was true when the artwork was opened: the
/// post may have changed since, and the server is the authority on a Replace.
class ClubEditSource {
  final int postId;
  final String sqid;
  final String title;
  final String ownerHandle;
  final bool isOwner;
  final bool hasMkpx;

  /// The account the post belongs to, when the artist who opened it was its owner; null when
  /// they were not. Replace is offered only to that same account: see [forAccount].
  final String? ownerSub;

  /// When the post was last placed at the top of the feeds; with the weekly limit, it says
  /// when a replace can show it as new again (feed bump). Null when unknown.
  final DateTime? listedAt;

  const ClubEditSource({
    required this.postId,
    required this.sqid,
    required this.title,
    required this.ownerHandle,
    required this.isOwner,
    this.hasMkpx = false,
    this.listedAt,
    this.ownerSub,
  }) : _stored = false;

  /// Read from a drawing's metadata rather than made when an artwork was opened.
  final bool _stored;

  /// The link as it stands for the account signed in now ([sub], null when signed out): the
  /// owner only while that account is the one that owned the post when it was opened. A stored
  /// link that names no owner is nobody's; one made in this session without an account to name
  /// keeps what the Club said.
  ClubEditSource forAccount(String? sub) {
    final owner = ownerSub == null ? isOwner && !_stored : sub != null && sub == ownerSub;
    return owner == isOwner
        ? this
        : ClubEditSource._(postId, sqid, title, ownerHandle, owner, hasMkpx, listedAt, ownerSub, _stored);
  }

  const ClubEditSource._(this.postId, this.sqid, this.title, this.ownerHandle, this.isOwner, this.hasMkpx,
      this.listedAt, this.ownerSub, this._stored);

  /// What is written in the drawing's `meta.json`. Ownership is stored as the account, never
  /// as a yes: a yes read back under another account would offer Replace on someone else's post.
  Map<String, dynamic> toJson() => {
        'postId': postId,
        'sqid': sqid,
        'title': title,
        'ownerHandle': ownerHandle,
        if (ownerSub != null) 'ownerSub': ownerSub,
        'hasMkpx': hasMkpx,
        if (listedAt != null) 'listedAt': listedAt!.toUtc().toIso8601String(),
      };

  /// Read [toJson] back; null for anything that is not a usable link. The result is nobody's
  /// until [forAccount] says whose.
  static ClubEditSource? fromJson(Object? json) {
    if (json is! Map) return null;
    final postId = json['postId'], sqid = json['sqid'];
    if (postId is! num || sqid is! String || sqid.isEmpty) return null;
    final listed = json['listedAt'];
    final owner = json['ownerSub'];
    return ClubEditSource._(
      postId.toInt(),
      sqid,
      json['title'] is String ? json['title'] as String : '',
      json['ownerHandle'] is String ? json['ownerHandle'] as String : '',
      false,
      json['hasMkpx'] == true,
      listed is String ? DateTime.tryParse(listed) : null,
      owner is String && owner.isNotEmpty ? owner : null,
      true,
    );
  }
}
