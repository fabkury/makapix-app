// T4 sweeps: reporting, blocked users, mention and monitored-hashtag settings, and the
// moderator tools (moderation hub, user management and its dialogs) — batch C7. Plus the
// report notifications' sentences, which are composed in code.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/club_notification.dart';
import 'package:makapix_club/club/models/comment.dart';
import 'package:makapix_club/club/models/report.dart';
import 'package:makapix_club/club/models/safety_copy.dart';
import 'package:makapix_club/club/ui/blocked_users_page.dart';
import 'package:makapix_club/club/ui/mentions_settings_page.dart';
import 'package:makapix_club/club/ui/moderation_hub_page.dart';
import 'package:makapix_club/club/ui/monitored_hashtags_page.dart';
import 'package:makapix_club/club/ui/pending_review_page.dart';
import 'package:makapix_club/club/ui/report_page.dart';
import 'package:makapix_club/club/ui/reports_queue_page.dart';
import 'package:makapix_club/club/ui/user_management_page.dart';

import 'club_fixtures.dart';
import 'l10n_test_support.dart';
import 'sweep.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
String _ahead(Duration d) => DateTime.now().toUtc().add(d).toIso8601String();

Map<String, dynamic> _umd({bool banned = false, bool hidden = false}) => {
      'id': 7,
      'user_key': 'u-key-b7',
      'public_sqid': 'b7',
      'handle': 'pixel_bob',
      'reputation': 1234,
      'auto_public_approval': hidden,
      'hidden_by_mod': hidden,
      'banned_until': banned ? _ahead(const Duration(days: 30)) : null,
      'roles': const ['user'],
      'created_at': '2025-03-09T10:00:00Z',
    };

FakeBackend _backend({bool banned = false, bool hidden = false}) => fixtureBackend()
  ..on('GET', r'/me/blocks', (_) => {
        'items': [
          {'public_sqid': 'b7', 'handle': 'pixel_bob', 'blocked_at': _ago(const Duration(days: 3))},
          {'public_sqid': 'c9', 'handle': 'pixel_cy', 'blocked_at': _ago(Duration.zero)},
        ],
        'next_cursor': null,
      })
  ..on('POST', r'/report', (_) => const <String, dynamic>{})
  ..on('GET', r'/admin/user/b7/manage', (_) => _umd(banned: banned, hidden: hidden))
  ..on('GET', r'/admin/moderation-summary', (_) => {'pending_posts': 3, 'open_reports': 12})
  ..on('GET', r'/admin/pending-approval', (_) => {
        'items': [
          {
            ...fixturePostJson(1),
            'artwork_modified_at': _ago(const Duration(hours: 5)),
            'provenance': {'upload_channel': 'app', 'creation_method': 'editor_hand_drawn'},
            'author_context': {
              'posts_public': 9,
              'posts_pending': 2,
              'posts_declined': 1,
              'posts_hidden_by_mod': 1,
              'open_reports': 2,
              'banned_until': null,
              'requeued': true,
            },
          },
          {...fixturePostJson(2, title: ''), 'artwork_modified_at': _ago(const Duration(days: 2))},
        ],
        'next_cursor': null,
      })
  ..on('GET', r'/admin/pulse', (_) => {
        'items': [
          _event('post', '1', handle: 'pixel_ada', extra: {
            'post_public_sqid': 'eDfc',
            'post_title': 'Sunset Tower',
            'creation_method': 'external_file',
            'upload_channel': 'web',
            'flags': ['hidden_by_mod', 'non_conformant'],
          }),
          _event('comment', '2', extra: {
            'anonymous_id': '12.34',
            'post_public_sqid': 'eDfc',
            'post_title': 'Sunset Tower',
            'comment_preview': 'Nice colors',
            'is_reply': true,
            'flags': ['deleted_by_owner'],
          }),
          _event('post_reaction', '3', handle: 'pixel_bob', extra: {
            'emoji': '\u{1F525}',
            'post_public_sqid': 'eDfc',
            'post_title': 'Sunset Tower',
          }),
          _event('comment_like', '4', handle: 'pixel_bob', extra: {'comment_preview': 'Nice'}),
          _event('player', '5', handle: 'pixel_cy', extra: {'player_model': 'p3a'}),
          _event('profile', '6', handle: 'pixel_new', extra: {
            'actor_created_at': _ago(const Duration(hours: 3)),
            'flags': ['deactivated', 'banned', 'hidden_by_user', 'deleted_by_mod'],
          }),
        ],
        'next_cursor': null,
      })
  ..on('GET', r'/admin/online-players', (_) => {
        'online_players': [
          {'id': 'p1', 'name': 'Desk Matrix', 'device_model': 'p3a', 'firmware_version': '1.4.0',
            'owner_handle': 'pixel_bob', 'transport': 'mqtt', 'last_seen_at': _ago(Duration.zero)},
        ],
        'total_online': 1,
        'recent_players': [
          {'id': 'p2', 'name': null, 'device_model': 'p64',
            'last_seen_at': _ago(const Duration(days: 2)), 'owner_handle': 'pixel_cy'},
        ],
        'recent_window_days': 7,
      })
  ..on('GET', r'/admin/sitewide-stats', (_) => _siteStats())
  ..on('GET', r'/report', (_) => {
        'items': [
          _modReport('r1', 'post', '3591', 'copyright', notes: 'Copied sprite',
              target: {
                'post_public_sqid': 'eDfc',
                'post_title': 'Sunset Tower',
                'post_owner_handle': 'pixel_bob',
                'post_owner_public_sqid': 'b7',
              }),
          _modReport('r2', 'comment', 'c-uuid', 'harassment', target: {
            'post_public_sqid': 'eDfc',
            'post_title': 'Desk Matrix',
            'post_owner_handle': 'pixel_bob',
            'comment_body': 'Rude words',
          }),
          _modReport('r3', 'user', 'b7', 'spam', reporter: null, target: {
            'user_handle': 'pixel_bob',
            'user_public_sqid': 'b7',
          }),
          _modReport('r4', 'post', '12', 'other'),
        ],
        'next_cursor': null,
      });

Map<String, dynamic> _event(String type, String id,
        {String? handle, Map<String, dynamic> extra = const {}}) =>
    {
      'type': type,
      'id': id,
      'created_at': _ago(Duration(hours: int.parse(id) * 7)),
      'actor_handle': handle,
      'actor_public_sqid': handle == null ? null : 'b7',
      ...extra,
    };

List<Map<String, dynamic>> _days(int n, int Function(int) f) => [
      for (var i = 0; i < n; i++)
        {
          'date': DateTime.utc(2026, 12, 1 + i).toIso8601String().substring(0, 10),
          'count': f(i),
        },
    ];

/// A `metric_ranges` answer (messages/0023-mod-dashboard/0002 §5).
Map<String, dynamic> _siteStats() {
  const totals = {
    'page_views': 44100, 'unique_visitors': 13900,
    'page_views_authenticated': 9600, 'unique_visitors_authenticated': 2510,
    'new_signups': 14, 'new_posts': 91,
    'post_reactions': 630, 'comment_likes': 72, 'comments': 88, 'active_members': 47,
    'player_impressions': 214800, 'active_players': 10,
  };
  final daily = _days(14, (i) => 100 + i * 37);
  final small = _days(14, (i) => i % 5);
  return {
    'window_days': 14,
    'available_days': 10,
    'totals': totals,
    'previous': {for (final e in totals.entries) e.key: (e.value * 0.8).round()},
    'community': {
      'post_reactions': 630, 'comment_likes': 72, 'comments': 88, 'active_members': 47,
      'daily_post_reactions': daily, 'daily_comment_likes': small,
      'daily_comments': small, 'daily_active_members': small,
    },
    'total_page_views_14d': 1, 'unique_visitors_14d': 1, 'new_signups_14d': 1,
    'new_posts_14d': 1, 'total_api_calls_14d': 1234567, 'total_errors_14d': 321,
    'daily_views': daily, 'daily_unique_visitors': daily, 'daily_signups': small,
    'daily_posts': small, 'daily_views_authenticated': daily,
    'daily_unique_visitors_authenticated': daily,
    'hourly_views': [
      for (var h = 0; h < 24; h++)
        {'hour': DateTime.utc(2026, 12, 14, h).toIso8601String(), 'count': h * 3},
    ],
    'views_by_page': {'/': 900, '/recent': 400},
    'views_by_country': {'BR': 500, 'DE': 300},
    'views_by_device': {'mobile': 700, 'app_android': 200},
    'top_referrers': {'reddit.com': 80},
    'errors_by_type': {'404': 300, '500': 21},
    'total_player_artwork_views_14d': 1, 'active_players_14d': 1,
    'daily_player_views': daily,
    'views_by_player': {'Desk Matrix': 900, 'Shelf': 300},
    'computed_at': _ago(Duration.zero),
  };
}

Map<String, dynamic> _modReport(String id, String type, String targetId, String reason,
        {String? notes, String? reporter = 'pixel_ada', Map<String, dynamic>? target}) =>
    {
      'id': id,
      'target_type': type,
      'target_id': targetId,
      'reason_code': reason,
      'notes': notes,
      'status': 'open',
      'reporter_handle': reporter,
      'target': target,
      'created_at': _ago(const Duration(hours: 2)),
    };

void main() {
  group('report notifications are composed in the language', () {
    ClubNotification post({String? title = 'Sunset'}) => ClubNotification.fromJson({
          'id': '1',
          'notification_type': 'new_report',
          'reason_code': 'copyright',
          'content_title': title,
          'content_sqid': 'eDfc',
        });
    ClubNotification comment() => ClubNotification.fromJson({
          'id': '2',
          'notification_type': 'new_report',
          'reason_code': 'harassment',
          'content_title': 'Sunset',
          'content_sqid': 'eDfc',
          'comment_id': 'c-uuid',
        });

    testWidgets('Japanese', (tester) async {
      await pumpLocalized(tester, const Locale('ja'), const SizedBox());
      expect(newReportText(post()), '新しい通報：「Sunset」（理由：著作権または知的財産権の侵害）');
      expect(newReportText(comment()), '新しい通報：「Sunset」へのコメント（理由：嫌がらせまたはいじめ）');
      expect(reportResolvedText(post(title: null)), 'ご協力ありがとうございます。通報（投稿）を確認しました。');
    });

    testWidgets('Spanish capitalizes the subject after the colon', (tester) async {
      await pumpLocalized(tester, const Locale('es'), const SizedBox());
      expect(newReportText(comment()),
          'Nueva denuncia: Un comentario en «Sunset». Motivo: Acoso o intimidación');
    });

    testWidgets('the English reason label from the server loses to the translation',
        (tester) async {
      final reasons = fixtureServerConfig().moderation!.reportReasons;
      await pumpLocalized(tester, const Locale('de'), const SizedBox());
      expect(reportReasonLabel('spam', reasons: reasons), 'Spam oder irreführend');
      // A code the app does not know still shows as the server named it.
      expect(reportReasonLabel('new_code', reasons: reasons), 'new_code');
    });
  });

  sweepScreen(
    'Report a post',
    build: () => ReportPage(target: ReportTarget.post(fixturePost(1))),
    backend: _backend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Report a comment, sent dialog',
    build: () => ReportPage(
        target: ReportTarget.comment(Comment.fromJson(fixtureCommentsJson().first))),
    backend: _backend,
    overrides: (b) => clubOverrides(backend: b),
    act: (tester) async {
      await tester.tap(find.byType(RadioListTile<String>).first);
      await tester.pump();
      // The form is a lazy list: on a short phone the submit button is not built yet.
      await tester.scrollUntilVisible(find.byType(FilledButton), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'the report was not sent');
    },
  );

  sweepScreen(
    'Blocked users',
    // A handle is user text, ellipsized by design when the row runs out of room.
    allowTruncated: [RegExp('^@')],
    allowLatin: const ['pixel_cy'],
    build: () => const BlockedUsersPage(),
    backend: _backend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Mentions settings',
    build: () => const MentionsSettingsPage(),
    backend: _backend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Monitored hashtags settings',
    build: () => const MonitoredHashtagsPage(),
    backend: _backend,
    overrides: (b) => clubOverrides(backend: b),
  );

  sweepScreen(
    'Moderation hub',
    // Handles and titles are user text, ellipsized by design.
    allowTruncated: [RegExp('^@'), RegExp('Sunset')],
    build: () => const ModerationHubPage(),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    allowLatin: [RegExp(r'@\w+'), 'Sunset Tower', 'p3a'],
  );

  for (final (tab, name) in const [(1, 'queue'), (2, 'activity'), (3, 'metrics')])
    sweepScreen(
      'Moderation hub, $name tab',
      // Handles, titles and comment text are user text, ellipsized by design.
      allowTruncated: [RegExp('^@'), RegExp('Sunset'), RegExp('Nice')],
      build: () => ModerationHubPage(initialTab: tab),
      backend: _backend,
      overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
      allowLatin: [RegExp(r'@\w+'), 'Sunset Tower', 'Nice colors', 'Nice', 'Desk Matrix', 'Shelf',
        'reddit.com', 'p3a', 'p64', 'MQTT', '/recent', 'app', 'web'],
    );

  sweepScreen(
    'Pending review',
    allowTruncated: [RegExp('^@')],
    build: () => const PendingReviewPage(),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    allowLatin: [RegExp(r'@\w+'), 'Sunset Tower', 'app'],
  );

  sweepScreen(
    'Reports queue',
    build: () => const ReportsQueuePage(),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
  );

  sweepScreen(
    'User management',
    build: () => const UserManagementPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
  );

  sweepScreen(
    'User management, banned and hidden user',
    build: () => const UserManagementPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: () => _backend(banned: true, hidden: true),
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
  );

  sweepScreen(
    'User management, reputation change',
    build: () => const UserManagementPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    act: (tester) async {
      // A lazy list: the reputation card is not built on a short phone until scrolled to.
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byType(Slider), 200, scrollable: list);
      await tester.enterText(find.byType(TextField).first, '-25');
      await tester.pump();
      await tester.drag(list, const Offset(0, -600));
    },
  );

  sweepScreen(
    'User management, hide profile dialog',
    build: () => const UserManagementPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    act: (tester) => tester.tap(find.byIcon(Icons.visibility_off_outlined)),
  );

  sweepScreen(
    'User management, unban dialog',
    build: () => const UserManagementPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: () => _backend(banned: true),
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    act: (tester) async {
      await tapVisible(tester, find.byIcon(Icons.lock_open));
    },
  );

  sweepScreen(
    'User management, reveal email dialog',
    build: () => const UserManagementPage(sqid: 'b7', handle: 'pixel_bob'),
    backend: _backend,
    overrides: (b) => clubOverrides(me: fixtureModerator(), backend: b),
    act: (tester) => tapVisible(tester, find.byIcon(Icons.alternate_email)),
  );

  sweepScreen(
    'Ban length dialog',
    build: () =>
        Opener((context, ref) => showBanDurationDialog(context, handle: 'pixel_bob')),
    act: tapOpener,
  );
}
