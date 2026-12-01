// The comment's sheet (messages/0013-comment-actions/): tap-and-hold anywhere on a comment, or
// a right click, opens who liked it and the comment's actions. Report, Delete and the moderator
// actions are in the sheet, not on the comment's row. No engine, no network.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:makapix_club/club/models/club_user.dart';
import 'package:makapix_club/club/ui/widgets/comments_section.dart';

import 'l10n/club_fixtures.dart';

// The signed-in fixture member is pixel_ada. Order on screen: theirs, mine, gone.
List<Map<String, dynamic>> _thread() => [
      {
        'id': 'theirs',
        'depth': 0,
        'body': 'hello @pixel_ada',
        'author_handle': 'pixel_bob',
        'author_public_sqid': 'b7',
        'like_count': 2,
      },
      {
        'id': 'mine',
        'depth': 0,
        'body': 'my words',
        'author_handle': 'pixel_ada',
        'author_public_sqid': 't5',
      },
      {
        'id': 'gone',
        'depth': 0,
        'body': '',
        'author_handle': 'pixel_bob',
        'author_public_sqid': 'b7',
        'deleted_by_owner': true,
      },
    ];

void main() {
  late FakeBackend backend;
  late List<String> calls;

  // The app gets its date symbols from the localization delegates; this bare MaterialApp has none.
  setUpAll(() => initializeDateFormatting());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pumpThread(WidgetTester tester,
      {bool signedIn = true, ClubMe? me, Object? likers}) async {
    calls = [];
    backend = fixtureBackend()
      ..on('GET', r'/post/\d+/comments', (_) => {'items': _thread()})
      ..on('GET', r'/post/comments/[^/]+/like-users', (r) {
        calls.add('GET ${r.uri.path.split('/comments/').last}');
        return likers ??
            {
              'items': [
                {'user_handle': 'pixel_cy', 'user_public_sqid': 'c9'},
              ],
              'total': 1,
            };
      })
      ..on('DELETE', r'/post/comments/[^/]+', (r) {
        calls.add('DELETE ${r.uri.path.split('/comments/').last}');
        return const <String, dynamic>{};
      });
    await tester.pumpWidget(ProviderScope(
      overrides: clubOverrides(signedIn: signedIn, me: me, backend: backend),
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: CommentsSection(postId: 1)),
        ),
      ),
    ));
    await settle(tester);
  }

  Finder reply(int index) => find.byIcon(Icons.reply).at(index);

  Future<void> hold(WidgetTester tester, Finder target) async {
    await tester.longPress(target);
    await settle(tester);
  }

  testWidgets('the row keeps Like and Reply; Report, Delete and Mod are not on it',
      (tester) async {
    await pumpThread(tester, me: fixtureModerator());
    expect(find.byIcon(Icons.reply), findsNWidgets(3));
    expect(find.byIcon(Icons.flag_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
    expect(find.byIcon(Icons.shield_outlined), findsNothing);
  });

  testWidgets('tap-and-hold on someone else\'s comment: likers, Copy and Report', (tester) async {
    await pumpThread(tester);
    await hold(tester, reply(0));
    expect(find.text('Who liked this comment'), findsOneWidget);
    expect(find.text('@pixel_cy'), findsOneWidget);
    expect(find.text('Copy comment'), findsOneWidget);
    expect(find.text('Report'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Mod'), findsNothing);
    expect(calls, ['GET theirs/like-users']);
  });

  testWidgets('the avatar and the like count open the sheet too', (tester) async {
    await pumpThread(tester);
    await hold(tester, find.text('2'));
    expect(find.text('Copy comment'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // the barrier
    await settle(tester);
    expect(find.text('Copy comment'), findsNothing);
    await hold(tester, find.text('pixel_bob').first);
    expect(find.text('Copy comment'), findsOneWidget);
  });

  testWidgets('a right click opens the sheet', (tester) async {
    await pumpThread(tester);
    await tester.tap(find.text('pixel_bob').first, buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('Copy comment'), findsOneWidget);
  });

  testWidgets('own comment with no likes: no request, Delete in place of Report', (tester) async {
    await pumpThread(tester);
    await hold(tester, reply(1));
    expect(find.text('No likes yet.'), findsOneWidget);
    expect(find.text('Report'), findsNothing);
    expect(calls, isEmpty);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(calls, ['DELETE mine']);
    expect(find.text('Copy comment'), findsNothing); // the sheet closed
  });

  testWidgets('signed out: a hint in place of the list, and the endpoint is not called',
      (tester) async {
    await pumpThread(tester, signedIn: false);
    await hold(tester, reply(0));
    expect(find.text('Sign in to see who liked this comment.'), findsOneWidget);
    expect(find.text('Copy comment'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('Copy comment puts the plain text on the clipboard', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpThread(tester);
    await hold(tester, reply(0));
    await tester.tap(find.text('Copy comment'));
    await settle(tester);
    expect(copied, 'hello @pixel_ada');
    expect(find.text('Comment copied.'), findsOneWidget);
  });

  testWidgets('a like shows relative time for 24 hours, then the exact date and time',
      (tester) async {
    String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
    final old = DateTime.now().subtract(const Duration(days: 9));
    await pumpThread(tester, likers: {
      'items': [
        {'user_handle': 'pixel_cy', 'created_at': ago(const Duration(hours: 3))},
        {'user_handle': 'pixel_di', 'created_at': ago(const Duration(days: 9))},
      ],
      'total': 2,
    });
    await hold(tester, reply(0));
    final exact = DateFormat.yMMMd('en').add_jm().format(old);
    expect(find.text('3h'), findsOneWidget);
    expect(find.text(exact), findsOneWidget);
    // The exact moment of the recent like is its tooltip.
    final recent = DateFormat.yMMMd('en')
        .add_jm()
        .format(DateTime.now().subtract(const Duration(hours: 3)));
    expect(find.byTooltip(recent), findsOneWidget);
    expect(find.byTooltip(exact), findsOneWidget);
  });

  testWidgets('a list shorter than the count (blocks) is not an error and not "no likes"',
      (tester) async {
    await pumpThread(tester, likers: {'items': const [], 'total': 0});
    await hold(tester, reply(0));
    expect(find.text('No likes yet.'), findsNothing);
    expect(find.text('Could not load who liked this comment.'), findsNothing);
    expect(find.text('Copy comment'), findsOneWidget);
  });

  testWidgets('a refused list shows the load text and keeps the actions', (tester) async {
    await pumpThread(tester, likers: const FakeStatus(404, 'comment_not_found'));
    await hold(tester, reply(0));
    expect(find.text('Could not load who liked this comment.'), findsOneWidget);
    expect(find.text('Copy comment'), findsOneWidget);
  });

  testWidgets('a deleted comment: nothing for a member', (tester) async {
    await pumpThread(tester);
    await hold(tester, reply(2));
    expect(find.byType(BottomSheet), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('a deleted comment: a moderator gets the likers and Mod, no Copy', (tester) async {
    await pumpThread(tester, me: fixtureModerator());
    await hold(tester, reply(2));
    expect(calls, ['GET gone/like-users']);
    expect(find.text('Copy comment'), findsNothing);
    expect(find.text('Report'), findsNothing);
    await tester.tap(find.text('Mod'));
    await settle(tester);
    expect(find.text('Undelete'), findsOneWidget);
    expect(find.text('Purge original text…'), findsOneWidget);
  });

  testWidgets('Mod on a live comment: moderator delete and hide', (tester) async {
    await pumpThread(tester, me: fixtureModerator());
    await hold(tester, reply(0));
    await tester.tap(find.text('Mod'));
    await settle(tester);
    expect(find.text('Delete (mod)…'), findsOneWidget);
    expect(find.text('Hide'), findsOneWidget);
    expect(find.text('Undelete'), findsNothing);
  });
}