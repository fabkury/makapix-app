/// The moderator's view of a report: one row of `GET /v1/report?status=open`
/// (messages/0020-mod-queue/0001 §3.1). The reporter's own confirmation is the
/// smaller `Report` in report.dart.
class ModReport {
  final String id;

  /// `post` · `comment` · `user`.
  final String targetType;

  /// The post's integer id, the comment's UUID, or the user's public sqid.
  final String targetId;
  final String reasonCode;

  /// The reporter's note, if they wrote one.
  final String? notes;
  final String status;

  /// Null for a signed-out reporter.
  final String? reporterHandle;

  /// Null when the reported thing no longer exists.
  final ModReportTarget? target;
  final DateTime? createdAt;

  const ModReport({
    required this.id,
    required this.targetType,
    required this.targetId,
    required this.reasonCode,
    this.notes,
    this.status = 'open',
    this.reporterHandle,
    this.target,
    this.createdAt,
  });

  factory ModReport.fromJson(Map<String, dynamic> j) {
    String? s(Object? v) {
      final t = v?.toString();
      return t == null || t.isEmpty ? null : t;
    }

    return ModReport(
      id: (j['id'] ?? '').toString(),
      targetType: (j['target_type'] ?? '').toString(),
      targetId: (j['target_id'] ?? '').toString(),
      reasonCode: (j['reason_code'] ?? '').toString(),
      notes: s(j['notes']),
      status: (j['status'] ?? 'open').toString(),
      reporterHandle: s(j['reporter_handle']),
      target: j['target'] is Map
          ? ModReportTarget.fromJson((j['target'] as Map).cast<String, dynamic>())
          : null,
      createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()),
    );
  }

  /// The actions that apply to this report's target (§3.2's table). A report whose target
  /// is gone can only be dismissed: any other action 404s.
  List<ReportAction> get actions {
    if (target == null) return const [ReportAction.none];
    return switch (targetType) {
      'post' || 'comment' => const [ReportAction.none, ReportAction.hide, ReportAction.takeDown],
      'user' => const [ReportAction.none, ReportAction.hide, ReportAction.ban],
      _ => const [ReportAction.none],
    };
  }
}

/// What was reported, as the server describes it. Post targets fill the `post*` fields;
/// comment targets fill them with the comment's parent post plus [commentBody] (an
/// excerpt); user targets fill the `user*` fields.
class ModReportTarget {
  final String? postSqid;
  final String? postTitle;
  final String? postArtUrl;
  final String? postOwnerHandle;
  final String? postOwnerSqid;
  final String? commentBody;
  final String? userHandle;
  final String? userSqid;
  final String? userAvatarUrl;

  const ModReportTarget({
    this.postSqid,
    this.postTitle,
    this.postArtUrl,
    this.postOwnerHandle,
    this.postOwnerSqid,
    this.commentBody,
    this.userHandle,
    this.userSqid,
    this.userAvatarUrl,
  });

  factory ModReportTarget.fromJson(Map<String, dynamic> j) {
    String? s(String key) {
      final v = j[key]?.toString();
      return v == null || v.isEmpty ? null : v;
    }

    return ModReportTarget(
      postSqid: s('post_public_sqid'),
      postTitle: s('post_title'),
      postArtUrl: s('post_art_url'),
      postOwnerHandle: s('post_owner_handle'),
      postOwnerSqid: s('post_owner_public_sqid'),
      commentBody: s('comment_body'),
      userHandle: s('user_handle'),
      userSqid: s('user_public_sqid'),
      userAvatarUrl: s('user_avatar_url'),
    );
  }
}

/// `action_taken` on `PATCH /v1/report/{id}`. The server applies it itself.
enum ReportAction {
  /// Dismiss the report; nothing happens to the target.
  none('none'),

  /// Hide the post or comment, or hide the member's profile.
  hide('hide'),

  /// Post made invisible; comment replaced by the "[deleted by moderator]" tombstone.
  takeDown('take_down'),

  /// The member is banned for 7 days.
  ban('ban');

  final String wire;
  const ReportAction(this.wire);

  /// Whether the action changes the target in a way that deserves a confirmation step.
  bool get confirms => this == takeDown || this == ban;
}

/// `GET /v1/admin/moderation-summary`: the counts behind the moderation hub's badges.
class ModerationSummary {
  final int pendingPosts;
  final int openReports;

  const ModerationSummary({this.pendingPosts = 0, this.openReports = 0});

  int get total => pendingPosts + openReports;

  factory ModerationSummary.fromJson(Map<String, dynamic> j) => ModerationSummary(
        pendingPosts: (j['pending_posts'] as num?)?.toInt() ?? 0,
        openReports: (j['open_reports'] as num?)?.toInt() ?? 0,
      );
}
