// The moderator queues (messages/0020-mod-queue/0001): the feature switch, the declined
// state, the Report payload, which actions each target allows, and where taps go.
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/mod_report.dart';
import 'package:makapix_club/club/models/post.dart';
import 'package:makapix_club/club/models/server_config.dart';
import 'package:makapix_club/club/ui/mod_queue_routes.dart';
import 'package:makapix_club/club/ui/pending_approval_page.dart';
import 'package:makapix_club/club/ui/reports_queue_page.dart';

Map<String, dynamic> _moderation({Object? modQueue}) => {
      'report_reasons': [
        {'code': 'spam', 'label': 'Spam'}
      ],
      'mod_queue': ?modQueue,
    };

Map<String, dynamic> _report({String type = 'post', Map<String, dynamic>? target}) => {
      'id': 'r1',
      'target_type': type,
      'target_id': type == 'post' ? '3591' : 'x',
      'reason_code': 'copyright',
      'notes': 'looks copied',
      'mod_notes': null,
      'status': 'open',
      'action_taken': null,
      'reporter_handle': 'somebody',
      'target': target,
      'created_at': '2026-12-08T14:03:11Z',
      'updated_at': null,
    };

void main() {
  group('mod_queue switch', () {
    test('absent, false, or a non-bool reads as off', () {
      for (final v in [null, false, 'true', 1]) {
        final cfg = ClubServerConfig.fromJson({'moderation': _moderation(modQueue: v)});
        expect(cfg.modQueueEnabled, isFalse, reason: '$v');
      }
    });

    test('true turns it on', () {
      final cfg = ClubServerConfig.fromJson({'moderation': _moderation(modQueue: true)});
      expect(cfg.modQueueEnabled, isTrue);
    });

    test('no moderation block at all is off', () {
      expect(ClubServerConfig.fromJson(const {}).modQueueEnabled, isFalse);
    });
  });

  group('public_declined', () {
    Map<String, dynamic> post(Object? declined) => {
          'id': 1,
          'public_sqid': 'aB3x',
          'kind': 'artwork',
          'title': 't',
          'public_visibility': false,
          'public_declined': ?declined,
          'owner': {'id': 'u', 'public_sqid': 'k9Qz', 'handle': 'artist'},
        };

    test('reads the flag, and an older server without it is not declined', () {
      expect(Post.fromJson(post(true)).publicDeclined, isTrue);
      expect(Post.fromJson(post(false)).publicDeclined, isFalse);
      expect(Post.fromJson(post(null)).publicDeclined, isFalse);
    });
  });

  group('ModReport', () {
    test('parses the contract example', () {
      final r = ModReport.fromJson(_report(target: {
        'post_public_sqid': 'aB3x',
        'post_title': 'Sunset',
        'post_art_url': 'https://vault.makapix.club/a.png',
        'post_owner_handle': 'artist',
        'post_owner_public_sqid': 'k9Qz',
        'comment_body': null,
        'user_handle': null,
        'user_public_sqid': null,
        'user_avatar_url': null,
      }));
      expect(r.id, 'r1');
      expect(r.targetType, 'post');
      expect(r.targetId, '3591');
      expect(r.reasonCode, 'copyright');
      expect(r.notes, 'looks copied');
      expect(r.reporterHandle, 'somebody');
      expect(r.target!.postSqid, 'aB3x');
      expect(r.target!.postTitle, 'Sunset');
      expect(r.target!.postOwnerHandle, 'artist');
      expect(r.target!.userHandle, isNull);
      expect(r.createdAt, DateTime.utc(2026, 12, 8, 14, 3, 11));
    });

    test('a signed-out reporter and a vanished target are null', () {
      final j = _report()..['reporter_handle'] = null;
      final r = ModReport.fromJson(j);
      expect(r.reporterHandle, isNull);
      expect(r.target, isNull);
    });

    test('actions follow the table of §3.2', () {
      const t = {'post_public_sqid': 'aB3x'};
      expect(ModReport.fromJson(_report(type: 'post', target: t)).actions,
          [ReportAction.none, ReportAction.hide, ReportAction.takeDown]);
      expect(ModReport.fromJson(_report(type: 'comment', target: t)).actions,
          [ReportAction.none, ReportAction.hide, ReportAction.takeDown]);
      expect(
          ModReport.fromJson(_report(type: 'user', target: const {'user_handle': 'x'})).actions,
          [ReportAction.none, ReportAction.hide, ReportAction.ban]);
    });

    test('a report whose target is gone can only be dismissed', () {
      expect(ModReport.fromJson(_report(type: 'user')).actions, [ReportAction.none]);
    });

    test('wire values and which actions confirm', () {
      expect(ReportAction.values.map((a) => a.wire), ['none', 'hide', 'take_down', 'ban']);
      expect(ReportAction.values.where((a) => a.confirms),
          [ReportAction.takeDown, ReportAction.ban]);
    });
  });

  test('ModerationSummary', () {
    final s = ModerationSummary.fromJson({'pending_posts': 3, 'open_reports': 1});
    expect(s.pendingPosts, 3);
    expect(s.openReports, 1);
    expect(s.total, 4);
    expect(ModerationSummary.fromJson(const {}).total, 0);
  });

  group('tap routing', () {
    test('post_pending opens the pending queue for a moderator', () {
      expect(modQueueDestination('post_pending', isModerator: true, modQueue: true),
          isA<PendingApprovalPage>());
    });

    test('new_report opens the reports queue only with the mod queue', () {
      expect(modQueueDestination('new_report', isModerator: true, modQueue: true),
          isA<ReportsQueuePage>());
      expect(modQueueDestination('new_report', isModerator: true, modQueue: false), isNull);
    });

    test('never for a non-moderator, nor for other types', () {
      expect(modQueueDestination('post_pending', isModerator: false, modQueue: true), isNull);
      expect(modQueueDestination('new_report', isModerator: false, modQueue: true), isNull);
      expect(modQueueDestination('post_declined', isModerator: true, modQueue: true), isNull);
      expect(modQueueDestination(null, isModerator: true, modQueue: true), isNull);
    });
  });
}
