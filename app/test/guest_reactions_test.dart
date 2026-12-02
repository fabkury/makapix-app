// Guest reactions and guest notifications (messages/0014-guest-reactions/): the
// `guests` rows of `GET /post/{id}/reaction-users`, the Reactions page that lists
// them, and the notifications whose actor is a signed-out visitor. No engine, no
// network: a fake backend answers underneath the real API client.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/club/api/club_api_client.dart';
import 'package:makapix_club/club/api/post_api.dart';
import 'package:makapix_club/club/auth/club_session.dart';
import 'package:makapix_club/club/config/club_config.dart';
import 'package:makapix_club/club/models/club_notification.dart';
import 'package:makapix_club/club/models/reactions.dart';
import 'package:makapix_club/club/ui/notifications_page.dart';
import 'package:makapix_club/club/ui/reactions_page.dart';
import 'package:makapix_club/club/ui/widgets/common.dart';

import 'l10n/club_fixtures.dart';

Map<String, dynamic> _member(String handle, String emoji) => {
      'emoji': emoji,
      'created_at': '2026-12-02T14:02:11Z',
      'user_handle': handle,
      'user_avatar_url': null,
      'user_public_sqid': 'k3Xp',
    };

/// The body the server message documents.
Map<String, dynamic> _documented() => {
      'items': [_member('alice', '❤️')],
      'total': 1,
      'guests': [
        {'emoji': '❤️', 'count': 2},
        {'emoji': '👍', 'count': 1},
      ],
      'guest_total': 3,
    };

Map<String, dynamic> _notif(String type,
        {String? handle = 'A guest', String? sqid, Map<String, dynamic> extra = const {}}) =>
    {
      'id': 'n-$type-$handle',
      'notification_type': type,
      'is_read': false,
      'created_at': '2026-12-02T14:02:11Z',
      'actor_handle': handle,
      'actor_avatar_url': null,
      'actor_public_sqid': sqid,
      'content_title': 'Sunset',
      'content_sqid': 'p1',
      ...extra,
    };

Future<void> _pump(WidgetTester tester, Widget page, FakeBackend backend) async {
  await tester.pumpWidget(ProviderScope(
    overrides: clubOverrides(backend: backend),
    child: MaterialApp(home: page),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('PostReactors.fromJson', () {
    test('reads members and the guest counts the server documents', () {
      final r = PostReactors.fromJson(_documented());
      expect(r.members.single.handle, 'alice');
      expect(r.guests.map((g) => (g.emoji, g.count)), [('❤️', 2), ('👍', 1)]);
      expect(r.guestTotal, 3);
      expect(r.total, 4);
      expect(r.isEmpty, isFalse);
    });

    test('a server without the guest fields reads as no guests', () {
      final r = PostReactors.fromJson({
        'items': [_member('alice', '❤️')],
        'total': 1,
      });
      expect(r.guests, isEmpty);
      expect(r.guestTotal, 0);
      expect(r.total, 1);
    });

    test('only guests is not empty; nothing at all is', () {
      final onlyGuests = PostReactors.fromJson({
        'items': const [],
        'total': 0,
        'guests': [
          {'emoji': '🔥', 'count': 5},
        ],
        'guest_total': 5,
      });
      expect(onlyGuests.isEmpty, isFalse);
      expect(onlyGuests.total, 5);
      expect(PostReactors.fromJson({'items': const [], 'guests': const []}).isEmpty, isTrue);
    });

    test('drops malformed guest entries, so the total matches the rows', () {
      final r = PostReactors.fromJson({
        'items': const [],
        'guests': [
          {'emoji': '❤️', 'count': 2},
          {'emoji': '', 'count': 4},
          {'emoji': '👍', 'count': 0},
          {'emoji': '🔥'},
        ],
        'guest_total': 9,
      });
      expect(r.guests.single.emoji, '❤️');
      expect(r.total, 2);
    });

    test('emojiCounts adds guests to members, curated emojis first', () {
      final r = PostReactors.fromJson({
        'items': [_member('alice', '❤️'), _member('bob', '🎉')],
        'guests': [
          {'emoji': '❤️', 'count': 2},
          {'emoji': '👍', 'count': 1},
        ],
      });
      expect(r.emojiCounts, {'👍': 1, '❤️': 3, '🎉': 1});
      expect(r.emojiCounts.keys.toList(), ['👍', '❤️', '🎉']);
    });
  });

  test('PostApi.reactionUsers reads the guest fields', () async {
    final backend = FakeBackend()..on('GET', r'/post/7/reaction-users', (_) => _documented());
    final client = ClubApiClient(ClubSession(config: ClubConfig.defaultConfig));
    client.dio.httpClientAdapter = backend;
    final r = await PostApi(client).reactionUsers(7);
    expect(r.members, hasLength(1));
    expect(r.guestTotal, 3);
  });

  group('ReactionsPage', () {
    testWidgets('lists members, then one row per guest emoji; the title counts both',
        (tester) async {
      final backend = FakeBackend()
        ..on('GET', r'/post/\d+/reaction-users', (_) => _documented());
      await _pump(tester, ReactionsPage(post: fixturePost(1)), backend);

      expect(find.text('Reactions (4)'), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);
      expect(find.text('2 guests'), findsOneWidget);
      expect(find.text('1 guest'), findsOneWidget);
      // Guest rows come after the member rows, in the server's order.
      final alice = tester.getTopLeft(find.text('alice')).dy;
      final two = tester.getTopLeft(find.text('2 guests')).dy;
      final one = tester.getTopLeft(find.text('1 guest')).dy;
      expect(alice < two && two < one, isTrue);
      // The guest text lines up with the member handles: an empty avatar slot.
      expect(tester.getTopLeft(find.text('2 guests')).dx, tester.getTopLeft(find.text('alice')).dx);
      // Faceless: the only avatar on the page is the member's.
      expect(find.byType(HandleAvatar), findsOneWidget);
      // The summary chips count members and guests together: ❤️ 1 + 2.
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('an artwork with only guest reactions shows the guest rows, not the empty state',
        (tester) async {
      final backend = FakeBackend()
        ..on(
            'GET',
            r'/post/\d+/reaction-users',
            (_) => {
                  'items': const [],
                  'total': 0,
                  'guests': [
                    {'emoji': '🔥', 'count': 2},
                  ],
                  'guest_total': 2,
                });
      await _pump(tester, ReactionsPage(post: fixturePost(1)), backend);

      expect(find.text('Reactions (2)'), findsOneWidget);
      expect(find.text('2 guests'), findsOneWidget);
      expect(find.byType(ClubEmpty), findsNothing);
    });

    testWidgets('no reactions at all still shows the empty state', (tester) async {
      final backend = FakeBackend()
        ..on('GET', r'/post/\d+/reaction-users',
            (_) => {'items': const [], 'total': 0, 'guests': const [], 'guest_total': 0});
      await _pump(tester, ReactionsPage(post: fixturePost(1)), backend);

      expect(find.text('Reactions (0)'), findsOneWidget);
      expect(find.byType(ClubEmpty), findsOneWidget);
    });
  });

  group('ClubNotification.isGuestActor', () {
    test('a null actor sqid on reaction, comment and comment_reply is a guest', () {
      for (final type in ['reaction', 'comment', 'comment_reply']) {
        expect(ClubNotification.fromJson(_notif(type)).isGuestActor, isTrue, reason: type);
        expect(ClubNotification.fromJson(_notif(type, handle: 'bob', sqid: 'b7')).isGuestActor,
            isFalse,
            reason: type);
      }
      // A reply stored before the server said "A guest".
      expect(ClubNotification.fromJson(_notif('comment_reply', handle: 'Anonymous')).isGuestActor,
          isTrue);
    });

    test('other types with no actor are not guests', () {
      for (final type in ['follow', 'post_approved', 'reputation_change', 'trust_granted']) {
        expect(ClubNotification.fromJson(_notif(type, handle: null)).isGuestActor, isFalse,
            reason: type);
      }
    });
  });

  group('NotificationsPage', () {
    testWidgets('a guest gets the app phrase and a neutral avatar; a member keeps the handle',
        (tester) async {
      final backend = fixtureBackend()
        ..on(
            'GET',
            r'/social-notifications/',
            (_) => {
                  'items': [
                    _notif('reaction', extra: {'emoji': '❤️'}),
                    _notif('comment', extra: {'comment_id': 'c1', 'comment_preview': 'nice'}),
                    // Stored before the rename: the old English handle must not show.
                    _notif('comment_reply',
                        handle: 'Anonymous',
                        extra: {'comment_id': 'c2', 'comment_preview': 'thanks'}),
                    _notif('follow', handle: 'bob', sqid: 'b7'),
                  ],
                });
      await _pump(tester, const NotificationsPage(), backend);

      expect(find.text('A guest reacted ❤️ to Sunset'), findsOneWidget);
      expect(find.text('A guest commented: nice'), findsOneWidget);
      expect(find.text('A guest replied: thanks'), findsOneWidget);
      expect(find.textContaining('Anonymous'), findsNothing);
      // Three guests, three neutral avatars; the one member keeps the letter avatar.
      expect(find.byIcon(Icons.person_outline), findsNWidgets(3));
      expect(find.byType(HandleAvatar), findsOneWidget);
    });
  });
}
