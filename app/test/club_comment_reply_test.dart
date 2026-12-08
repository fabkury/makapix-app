// Replying to comments (messages/0012-comment-sibling-reply/): a reply to a comment at the
// deepest level is posted next to it, under the same parent, and opens with a mention of its
// author. The one composer opens right under the comment being answered. No engine, no
// network — a fake backend answers underneath the real API client.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/ui/widgets/comments_section.dart';

import 'l10n/club_fixtures.dart';

// The signed-in fixture member is pixel_ada (t5). Order on screen: a, b, c, own, guest.
List<Map<String, dynamic>> _thread() => [
      {'id': 'a', 'depth': 0, 'body': 'top', 'author_handle': 'pixel_bob', 'author_public_sqid': 'b7'},
      {
        'id': 'b',
        'parent_id': 'a',
        'depth': 1,
        'body': 'middle',
        'author_handle': 'pixel_bob',
        'author_public_sqid': 'b7',
      },
      {
        'id': 'c',
        'parent_id': 'b',
        'depth': 2,
        'body': 'deep',
        'author_handle': 'pixel_bob',
        'author_public_sqid': 'b7',
      },
      {
        'id': 'own',
        'parent_id': 'b',
        'depth': 2,
        'body': 'mine',
        'author_handle': 'pixel_ada',
        'author_public_sqid': 't5',
      },
      {'id': 'guest', 'parent_id': 'b', 'depth': 2, 'body': 'anon'},
    ];

void main() {
  late List<Map<String, dynamic>> sent;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pumpThread(WidgetTester tester) async {
    sent = [];
    final backend = fixtureBackend()
      ..on('GET', r'/post/\d+/comments', (_) => {'items': _thread()})
      ..on('POST', r'/post/\d+/comments', (r) {
        sent.add((r.data as Map).cast<String, dynamic>());
        return const <String, dynamic>{};
      });
    await tester.pumpWidget(ProviderScope(
      overrides: clubOverrides(backend: backend),
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: CommentsSection(postId: 1)),
        ),
      ),
    ));
    await settle(tester);
  }

  Future<void> tapReply(WidgetTester tester, int index) async {
    final reply = find.text('Reply').at(index);
    await tester.ensureVisible(reply);
    await tester.tap(reply);
    await tester.pump();
  }

  String composerText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byIcon(Icons.send));
    await settle(tester);
  }

  testWidgets('every comment offers Reply, the deepest ones too', (tester) async {
    await pumpThread(tester);
    expect(find.text('Reply'), findsNWidgets(5));
  });

  testWidgets('a reply above the deepest level goes under the comment, with an empty composer',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 1);
    expect(find.text('Replying to @pixel_bob'), findsOneWidget);
    expect(composerText(tester), isEmpty);
    await send(tester, 'hi');
    expect(sent.single, {'body': 'hi', 'parent_id': 'b'});
  });

  testWidgets('a reply at the deepest level is a sibling that opens with a real mention',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 2);
    expect(find.text('Replying to @pixel_bob'), findsOneWidget);
    expect(composerText(tester), '@pixel_bob ');
    await send(tester, '@pixel_bob hi');
    expect(sent.single, {'body': '<@b7> hi', 'parent_id': 'b'});
    expect(composerText(tester), isEmpty);
  });

  testWidgets('the member may delete the mention; the reply is still a sibling', (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 2);
    await send(tester, 'hi');
    expect(sent.single, {'body': 'hi', 'parent_id': 'b'});
  });

  testWidgets('no mention for the member\'s own comment or a guest\'s, still a sibling',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 3);
    expect(composerText(tester), isEmpty);
    await tapReply(tester, 4);
    expect(find.text('Replying to @guest'), findsOneWidget);
    expect(composerText(tester), isEmpty);
    await send(tester, 'hi');
    expect(sent.single, {'body': 'hi', 'parent_id': 'b'});
  });

  testWidgets('text already in the composer is kept; the mention does not go on top of it',
      (tester) async {
    await pumpThread(tester);
    await tester.enterText(find.byType(TextField), 'draft');
    await tapReply(tester, 2);
    expect(composerText(tester), 'draft');
  });

  testWidgets('canceling takes an untouched mention back out, and leaves typed text alone',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 2);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.text('Replying to @pixel_bob'), findsNothing);
    expect(composerText(tester), isEmpty);

    await tapReply(tester, 2);
    await tester.enterText(find.byType(TextField), '@pixel_bob hi');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(composerText(tester), '@pixel_bob hi');
    // No reply target is left: it goes out as a top-level comment, mention and all.
    await tester.tap(find.byIcon(Icons.send));
    await settle(tester);
    expect(sent.single, {'body': '<@b7> hi'});
  });

  testWidgets('moving to a reply above the deepest level drops the untouched mention',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 2);
    await tapReply(tester, 0);
    expect(composerText(tester), isEmpty);
    await send(tester, 'hi');
    expect(sent.single, {'body': 'hi', 'parent_id': 'a'});
  });

  // The one composer moves: under the thread by default, right under the comment being
  // answered while a reply is open.
  double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;
  double left(WidgetTester tester, Finder f) => tester.getTopLeft(f).dx;
  bool focused(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;

  testWidgets('Reply opens the composer right under the comment, indented, and focused',
      (tester) async {
    await pumpThread(tester);
    expect(top(tester, find.byType(TextField)), greaterThan(top(tester, find.text('anon'))));
    expect(focused(tester), isFalse);

    await tapReply(tester, 1); // "middle"
    await settle(tester);
    expect(find.byType(TextField), findsOneWidget);
    final field = top(tester, find.byType(TextField));
    expect(field, greaterThan(top(tester, find.text('middle'))));
    expect(field, lessThan(top(tester, find.text('deep'))));
    expect(left(tester, find.byType(TextField)),
        greaterThan(left(tester, find.text('middle'))));
    expect(focused(tester), isTrue);
  });

  testWidgets('a reply at the deepest level opens the composer under that comment, level with it',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 2); // "deep"
    await settle(tester);
    final field = top(tester, find.byType(TextField));
    expect(field, greaterThan(top(tester, find.text('deep'))));
    expect(field, lessThan(top(tester, find.text('mine'))));
    expect(left(tester, find.byType(TextField)), lessThan(left(tester, find.text('deep'))));
  });

  testWidgets('Reply again closes the reply and the composer goes back under the thread',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 2);
    await settle(tester);
    await tapReply(tester, 2);
    await settle(tester);
    expect(find.text('Replying to @pixel_bob'), findsNothing);
    expect(composerText(tester), isEmpty); // the untouched mention went with it
    expect(top(tester, find.byType(TextField)), greaterThan(top(tester, find.text('anon'))));
    expect(focused(tester), isFalse);
  });

  testWidgets('a sent reply puts the composer back under the thread, unfocused', (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 0);
    await settle(tester);
    await send(tester, 'hi');
    expect(sent.single, {'body': 'hi', 'parent_id': 'a'});
    expect(top(tester, find.byType(TextField)), greaterThan(top(tester, find.text('anon'))));
    expect(focused(tester), isFalse);
  });

  testWidgets('moving the reply to another comment moves the composer and keeps the text',
      (tester) async {
    await pumpThread(tester);
    await tapReply(tester, 0);
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'draft');
    await tapReply(tester, 3); // "mine"
    await settle(tester);
    expect(composerText(tester), 'draft');
    final field = top(tester, find.byType(TextField));
    expect(field, greaterThan(top(tester, find.text('mine'))));
    expect(field, lessThan(top(tester, find.text('anon'))));
    expect(focused(tester), isTrue);
  });
}
