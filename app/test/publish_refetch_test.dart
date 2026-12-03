// Refetch on publish: after a publish or a replace succeeds, the loaded lists that can show
// the result are fetched again, and Pulse once more after the server's staleness window.
// No engine, no network: counting fetchers stand in for the feeds.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/models/page.dart';
import 'package:makapix_club/club/models/post.dart';
import 'package:makapix_club/club/models/pulse_card.dart';
import 'package:makapix_club/club/state/auth_controller.dart';
import 'package:makapix_club/club/state/feed_providers.dart';
import 'package:makapix_club/club/state/paged.dart';
import 'package:makapix_club/club/state/publish_refetch.dart';
import 'package:makapix_club/club/state/pulse_providers.dart';

import 'l10n/club_fixtures.dart';

PulseCard _card(List<Post> posts, {String id = 'posts:t5:1'}) => PulseCard.fromJson({
      'id': id,
      'kind': 'posts',
      'actor': {'public_sqid': 't5', 'handle': 'pixel_ada', 'avatar_url': null},
      'started_at': '2026-11-25T11:40:02+00:00',
      'updated_at': '2026-11-25T14:02:11+00:00',
      'count': posts.length,
      'posts': [for (final p in posts) fixturePostJson(p.id)],
    })!;

/// Counting stand-ins for the feeds, Pulse, and the member's own gallery.
class _Lists {
  final Map<FeedKind, int> feeds = {for (final k in FeedKind.values) k: 0};
  int pulse = 0;
  int gallery = 0;

  /// What `GET /pulse` answers, per call (the last entry repeats).
  List<Page<PulseCard>> pulsePages = [const Page(items: [])];

  ProviderContainer container() {
    final c = ProviderContainer(overrides: [
      authControllerProvider.overrideWith((ref) => FakeAuth(AuthState.signedIn(fixtureMe()))),
      feedProvider.overrideWith((ref, kind) => PagedNotifier<Post>((_) async {
            feeds[kind] = feeds[kind]! + 1;
            return const Page(items: []);
          })
            ..loadInitial()),
      ownerFeedProvider.overrideWith((ref, key) => PagedNotifier<Post>((_) async {
            gallery++;
            return const Page(items: []);
          })
            ..loadInitial()),
      pulseProvider.overrideWith((ref) => PagedNotifier<PulseCard>((cursor) async {
            final page = pulsePages[pulse < pulsePages.length ? pulse : pulsePages.length - 1];
            pulse++;
            return page;
          })
            ..loadInitial()),
    ]);
    addTearDown(c.dispose);
    return c;
  }
}

void main() {
  final post = fixturePost(7);

  testWidgets('a publish refetches Recent, Pulse and the own gallery, not the other home feeds', (tester) async {
    final lists = _Lists();
    final c = lists.container();
    for (final k in FeedKind.values) {
      c.read(feedProvider(k));
    }
    c.read(pulseProvider);
    final sub = c.listen(ownerFeedProvider('u-key-1'), (_, _) {});
    await tester.pump();
    expect(lists.feeds.values, everyElement(1));

    c.read(publishRefetchProvider).afterPublish(post);
    await tester.pump();
    expect(lists.feeds[FeedKind.recent], 2);
    expect(lists.feeds[FeedKind.promoted], 1);
    expect(lists.feeds[FeedKind.following], 1);
    expect(lists.pulse, 2);
    expect(lists.gallery, 2);
    sub.close();
    await tester.pump(kPulseFollowUpAfter); // let the late Pulse ask run out
  });

  testWidgets('lists that were never opened are not fetched', (tester) async {
    final lists = _Lists();
    final c = lists.container();
    c.read(publishRefetchProvider).afterPublish(post);
    c.read(publishRefetchProvider).afterReplace(post);
    await tester.pump(kPulseFollowUpAfter * 2);
    expect(lists.feeds.values, everyElement(0));
    expect(lists.pulse, 0);
    expect(lists.gallery, 0);
  });

  testWidgets('a hidden post refetches only the own gallery', (tester) async {
    final lists = _Lists();
    final c = lists.container();
    c.read(feedProvider(FeedKind.recent));
    c.read(pulseProvider);
    final sub = c.listen(ownerFeedProvider('u-key-1'), (_, _) {});
    await tester.pump();

    final hidden = Post.fromJson({...fixturePostJson(7), 'hidden_by_user': true});
    c.read(publishRefetchProvider).afterPublish(hidden);
    await tester.pump(kPulseFollowUpAfter * 2);
    expect(lists.feeds[FeedKind.recent], 1);
    expect(lists.pulse, 1);
    expect(lists.gallery, 2);
    sub.close();
    await tester.pump(const Duration(milliseconds: 1)); // the gallery's auto-dispose timer
  });

  testWidgets('a replace refetches every loaded home feed', (tester) async {
    final lists = _Lists();
    final c = lists.container();
    for (final k in FeedKind.values) {
      c.read(feedProvider(k));
    }
    await tester.pump();
    c.read(publishRefetchProvider).afterReplace(post);
    await tester.pump();
    expect(lists.feeds.values, everyElement(2));
  });

  testWidgets('Pulse is asked once more after the staleness window when the card is still missing', (tester) async {
    final lists = _Lists();
    final c = lists.container();
    c.read(pulseProvider);
    await tester.pump();

    c.read(publishRefetchProvider).afterPublish(post);
    await tester.pump();
    expect(lists.pulse, 2);
    await tester.pump(kPulseFollowUpAfter - const Duration(seconds: 1));
    expect(lists.pulse, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(lists.pulse, 3);
    await tester.pump(kPulseFollowUpAfter * 2); // once, not a poll
    expect(lists.pulse, 3);
  });

  testWidgets('no second ask when the first refetch already brought the card', (tester) async {
    final lists = _Lists()
      ..pulsePages = [
        const Page(items: []),
        Page(items: [_card([post])]),
      ];
    final c = lists.container();
    c.read(pulseProvider);
    await tester.pump();

    c.read(publishRefetchProvider).afterPublish(post);
    await tester.pump(kPulseFollowUpAfter * 2);
    expect(lists.pulse, 2);
  });

  testWidgets('no second ask while the member has paged deeper into the timeline', (tester) async {
    final other = _card([fixturePost(1)]);
    final lists = _Lists()
      ..pulsePages = [Page(items: [other], nextCursor: 'c1')];
    final c = lists.container();
    c.read(pulseProvider);
    await tester.pump();

    c.read(publishRefetchProvider).afterPublish(post);
    await tester.pump();
    lists.pulsePages = [Page(items: [_card([fixturePost(2)], id: 'posts:b7:2')])];
    c.read(pulseProvider.notifier).loadMore();
    await tester.pump();
    expect(lists.pulse, 3);
    await tester.pump(kPulseFollowUpAfter * 2);
    expect(lists.pulse, 3);
  });
}
