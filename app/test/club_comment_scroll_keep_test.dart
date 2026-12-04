// Acting on a comment keeps the reader where they are: a thread on screen is never swapped for
// a spinner while it reloads, and a like flips at once. No engine, no network.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/state/post_providers.dart';
import 'package:makapix_club/club/ui/widgets/comments_section.dart';

import 'l10n/club_fixtures.dart';

List<Map<String, dynamic>> _thread({int likes = 0, bool liked = false}) => [
      for (var i = 0; i < 40; i++)
        {
          'id': 'c$i',
          'depth': 0,
          'body': 'comment $i',
          'author_handle': 'pixel_bob',
          if (i == 30) 'like_count': likes,
          if (i == 30) 'liked_by_me': liked,
        },
    ];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pump(WidgetTester tester, FakeBackend backend) async {
  await tester.pumpWidget(ProviderScope(
    overrides: clubOverrides(backend: backend),
    child: const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            SizedBox(height: 900), // the artwork above the thread
            CommentsSection(postId: 1),
          ]),
        ),
      ),
    ),
  ));
  await _settle(tester);
}

double _offset(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

/// The Like button of comment 30, scrolled into view.
Future<Finder> _likeOf30(WidgetTester tester) async {
  await tester.ensureVisible(find.text('comment 30'));
  await _settle(tester);
  // Comments 0..29 each have one "Like" above it.
  return find.text('Like').at(30);
}

void main() {
  testWidgets('a like flips at once, reloads nothing, and leaves the scroll where it was',
      (tester) async {
    var loads = 0;
    final likes = <String>[];
    final backend = fixtureBackend()
      ..on('GET', r'/post/\d+/comments', (_) {
        loads++;
        return {'items': _thread()};
      })
      ..on('PUT', r'/post/comments/[^/]+/like', (r) {
        likes.add(r.path);
        return const <String, dynamic>{};
      })
      ..on('DELETE', r'/post/comments/[^/]+/like', (r) {
        likes.add('un:${r.path}');
        return const <String, dynamic>{};
      });
    await _pump(tester, backend);
    final like = await _likeOf30(tester);
    final before = _offset(tester);
    expect(before, greaterThan(900));

    await tester.tap(like);
    await tester.pump(); // one frame: no server answer needed
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await _settle(tester);
    expect(_offset(tester), before);
    expect(loads, 1);
    expect(likes.single, endsWith('/post/comments/c30/like'));

    // And back.
    await tester.tap(find.text('1'));
    await _settle(tester);
    expect(find.byIcon(Icons.favorite), findsNothing);
    expect(_offset(tester), before);
    expect(likes.last, startsWith('un:'));
    expect(loads, 1);
  });

  testWidgets('a like the server refuses flips back', (tester) async {
    final backend = fixtureBackend()
      ..on('GET', r'/post/\d+/comments', (_) => {'items': _thread()})
      ..on('PUT', r'/post/comments/[^/]+/like', (_) => const FakeStatus(500));
    await _pump(tester, backend);
    final like = await _likeOf30(tester);
    final before = _offset(tester);

    await tester.tap(like);
    await tester.pump();
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    await _settle(tester);
    expect(find.byIcon(Icons.favorite), findsNothing);
    expect(find.text('Like'), findsNWidgets(40));
    expect(_offset(tester), before);
  });

  testWidgets('deleting a comment reloads the thread without a spinner or a scroll jump',
      (tester) async {
    var loads = 0;
    final backend = fixtureBackend()
      ..on('GET', r'/post/\d+/comments', (_) {
        loads++;
        return {'items': _thread()};
      })
      ..on('DELETE', r'/post/comments/[^/]+$', (_) => const <String, dynamic>{});
    await _pump(tester, backend);
    await _likeOf30(tester);
    final before = _offset(tester);

    final container = ProviderScope.containerOf(tester.element(find.byType(CommentsSection)));
    final sawSpinner = <bool>[];
    container.read(commentsProvider(1).notifier).delete('c30');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      sawSpinner.add(find.byType(CircularProgressIndicator).evaluate().isNotEmpty);
    }
    expect(loads, 2);
    expect(sawSpinner, everyElement(isFalse));
    expect(_offset(tester), before);
  });

  testWidgets('a reload that fails keeps the thread on screen', (tester) async {
    var fail = false;
    final backend = fixtureBackend()
      ..on('GET', r'/post/\d+/comments',
          (_) => fail ? const FakeStatus(503) : {'items': _thread()});
    await _pump(tester, backend);
    await _likeOf30(tester);
    final before = _offset(tester);

    fail = true;
    final container = ProviderScope.containerOf(tester.element(find.byType(CommentsSection)));
    container.read(commentsProvider(1).notifier).load();
    await _settle(tester);
    expect(find.text('comment 30'), findsOneWidget);
    expect(_offset(tester), before);
  });
}
