// A notification about a comment lands on that comment: the thread scrolls it into view and
// tints it for a moment. No engine, no network: a fake backend answers under the real client.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/notifications_page.dart';
import 'package:makapix_club/club/ui/widgets/comments_section.dart';

import 'l10n/club_fixtures.dart';

// Forty top-level comments, far taller than the test viewport; c20 has one reply.
List<Map<String, dynamic>> _thread() => [
      for (var i = 0; i < 40; i++)
        {'id': 'c$i', 'depth': 0, 'body': 'comment $i', 'author_handle': 'pixel_bob'},
      {'id': 'r20', 'parent_id': 'c20', 'depth': 1, 'body': 'the reply', 'author_handle': 'pixel_bob'},
    ];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpThread(WidgetTester tester, String? focus) async {
  final backend = fixtureBackend()
    ..on('GET', r'/post/\d+/comments', (_) => {'items': _thread()});
  await tester.pumpWidget(ProviderScope(
    overrides: clubOverrides(backend: backend),
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            const SizedBox(height: 900), // the artwork above the thread
            CommentsSection(postId: 1, focusCommentId: focus),
          ]),
        ),
      ),
    ),
  ));
  await _settle(tester);
}

/// The tint boxes on screen (a comment has no other rounded-8 decoration).
Finder _tints() => find.byWidgetPredicate((w) =>
    w is DecoratedBox &&
    w.decoration is BoxDecoration &&
    (w.decoration as BoxDecoration).borderRadius == BorderRadius.circular(8));

double _scrollOffset(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

void main() {
  setUpAll(() => initializeDateFormatting());

  testWidgets('the focused comment is scrolled into view and tinted, then the tint fades',
      (tester) async {
    await _pumpThread(tester, 'r20');

    final viewport = tester.getRect(find.byType(SingleChildScrollView));
    final target = tester.getRect(find.text('the reply'));
    expect(viewport.contains(target.topLeft) && viewport.contains(target.bottomRight), isTrue);

    // One tint, around the reply and not around its parent.
    expect(_tints(), findsOneWidget);
    final tint = tester.getRect(_tints());
    expect(tint.contains(target.center), isTrue);
    expect(tint.contains(tester.getRect(find.text('comment 20')).center), isFalse);
    FadeTransition fade() => tester.widget<FadeTransition>(
        find.ancestor(of: _tints(), matching: find.byType(FadeTransition)).first);
    expect(fade().opacity.value, 1);

    await tester.pump(const Duration(seconds: 3));
    expect(fade().opacity.value, 0);
    // The comment is still there and still answers.
    expect(find.text('the reply'), findsOneWidget);
  });

  testWidgets('it happens once: a reload of the thread does not scroll again', (tester) async {
    await _pumpThread(tester, 'c30');
    await tester.pump(const Duration(seconds: 3));
    final scrollable = find.byType(Scrollable).first;
    await tester.drag(scrollable, const Offset(0, 300));
    await _settle(tester);
    final offset = _scrollOffset(tester);
    // A like reloads nothing, but rebuilds the section.
    await tester.tap(find.text('Like').first, warnIfMissed: false);
    await _settle(tester);
    expect(_scrollOffset(tester), offset);
  });

  testWidgets('a comment that is not in the thread leaves the view at the top of the comments',
      (tester) async {
    await _pumpThread(tester, 'gone');
    expect(_tints(), findsNothing);
    expect(tester.getTopLeft(find.text('Comments (41)')).dy, closeTo(8, 1));
  });

  testWidgets('no focus: the thread stays where it is', (tester) async {
    await _pumpThread(tester, null);
    expect(_scrollOffset(tester), 0);
    expect(_tints(), findsNothing);
  });

  testWidgets('a comment notification opens the artwork on its comment', (tester) async {
    Map<String, dynamic> notif(String type, String? commentId) => {
          'id': 'n-$type',
          'notification_type': type,
          'is_read': true,
          'created_at': '2026-12-02T14:02:11Z',
          'actor_handle': 'bob',
          'actor_public_sqid': 'b7',
          'content_title': 'Sunset',
          'content_sqid': 'p1',
          'comment_id': commentId,
        };
    final backend = fixtureBackend()
      ..on('GET', r'/social-notifications/',
          (_) => {'items': [notif('comment_like', 'c7'), notif('reaction', null)]});
    await tester.pumpWidget(ProviderScope(
      overrides: clubOverrides(backend: backend),
      child: const MaterialApp(home: NotificationsPage()),
    ));
    await _settle(tester);

    String? opened() =>
        tester.widget<ArtworkDetailPage>(find.byType(ArtworkDetailPage)).focusCommentId;

    await tester.tap(find.textContaining('liked your comment'));
    await _settle(tester);
    expect(opened(), 'c7');
    Navigator.of(tester.element(find.byType(ArtworkDetailPage))).pop();
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the route is gone

    await tester.tap(find.textContaining('reacted'));
    await _settle(tester);
    expect(opened(), isNull);
  });
}
