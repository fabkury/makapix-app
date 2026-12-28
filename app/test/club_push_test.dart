// OS push (messages/0018-live-updates-push/ Part 2): the token's life, the per-category
// switches, the one-time question, and where a tapped push goes. No Firebase, no engine, no
// network: a scripted [FakePush] stands in for the device, a fake backend for the server.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:makapix_club/club/models/push_preferences.dart';
import 'package:makapix_club/club/push/push_messaging.dart';
import 'package:makapix_club/club/state/edit_bridge.dart' show openClubProvider;
import 'package:makapix_club/club/state/auth_controller.dart';
import 'package:makapix_club/club/state/live_hints.dart';
import 'package:makapix_club/club/state/push_controller.dart';
import 'package:makapix_club/club/state/rules_gate.dart';
import 'package:makapix_club/club/ui/artwork_detail_page.dart';
import 'package:makapix_club/club/ui/club_home_page.dart';
import 'package:makapix_club/club/ui/notification_settings_page.dart';
import 'package:makapix_club/club/ui/notifications_page.dart';
import 'package:makapix_club/club/ui/profile_page.dart';
import 'package:makapix_club/shell/app_shell.dart';
import 'package:makapix_club/shell/launch_pillar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/club_fixtures.dart';

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The JSON bodies a [FakeBackend] route received.
class _Bodies {
  final list = <Map<String, dynamic>>[];
  Object? record(RequestOptions r) {
    list.add((r.data as Map).cast<String, dynamic>());
    return const <String, dynamic>{};
  }
}

class _CountingPush extends FakePush {
  int inits = 0;
  @override
  Future<bool> init() async {
    inits++;
    return true;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting());

  group('PushOpen', () {
    test('reads the data block, where every value is a string and absent means none', () {
      final o = PushOpen.fromData({
        'notification_id': 'n-1',
        'type': 'comment_reply',
        'category': 'conversation',
        'post_sqid': 'k3Xa',
        'comment_id': 'c-9',
        'actor_sqid': 'Zq1',
      });
      expect(o.notificationId, 'n-1');
      expect(o.commentId, 'c-9');
      expect(o.contentCount, isNull);
      expect(o.link!.isPost, isTrue);
      expect(o.link!.sqid, 'k3Xa');
    });

    test('a push with no artwork has no link: the tap opens the Notifications page', () {
      expect(PushOpen.fromData({'type': 'follow', 'actor_sqid': 'Zq1'}).link, isNull);
      expect(PushOpen.fromData(const {}).link, isNull);
    });

    test('a batch from a followed artist opens the artist, when the count comes along', () {
      final one = PushOpen.fromData(
          {'type': 'followed_post', 'post_sqid': 'k3Xa', 'actor_sqid': 'Zq1'});
      expect(one.link!.isPost, isTrue);
      final many = PushOpen.fromData({
        'type': 'followed_post',
        'post_sqid': 'k3Xa',
        'actor_sqid': 'Zq1',
        'content_count': '3',
      });
      expect(many.link!.isProfile, isTrue);
      expect(many.link!.sqid, 'Zq1');
    });
  });

  group('PushPreferences', () {
    test('a category the server did not send is on', () {
      final p = PushPreferences.fromJson({
        'push': {'appreciation': false, 'someday': false}
      });
      expect(p.isOn(PushCategory.appreciation), isFalse);
      expect(p.isOn(PushCategory.conversation), isTrue);
      expect(p.withValue(PushCategory.conversation, false).isOn(PushCategory.conversation),
          isFalse);
      expect(PushPreferences.fromJson(const {}).isOn(PushCategory.moderation), isTrue);
    });
  });

  group('the device token', () {
    (ProviderContainer, FakePush, _Bodies, _Bodies, FakeAuth) start(
        {bool signedIn = true}) {
      final push = FakePush();
      final registered = _Bodies(), unregistered = _Bodies();
      final backend = fixtureBackend()
        ..on('POST', r'/me/push-tokens', registered.record)
        ..on('POST', r'/me/push-tokens/unregister', unregistered.record);
      late FakeAuth auth;
      final container = ProviderContainer(overrides: [
        ...clubOverrides(backend: backend),
        authControllerProvider.overrideWith((ref) => auth = FakeAuth(signedIn
            ? AuthState.signedIn(fixtureMe())
            : const AuthState.signedOut())),
        pushMessagingProvider.overrideWithValue(push),
      ]);
      addTearDown(container.dispose);
      container.read(pushControllerProvider);
      return (container, push, registered, unregistered, auth);
    }

    // Real time, for the registration's chain of awaits. 20 ms was too short for the first
    // test of the group on a busy workstation (2026-12-28: the release gate failed on it).
    Future<void> idle() => Future<void>.delayed(const Duration(milliseconds: 250));

    test('is registered once for the signed-in member, and again when it changes', () async {
      final (container, push, registered, _, _) = start();
      await idle();
      expect(registered.list, [
        {'token': 'tok-1', 'platform': 'android'}
      ]);
      await container.read(pushControllerProvider).register();
      expect(registered.list.length, 1, reason: 'the same token is not sent twice a run');

      push.refreshes.add('tok-2');
      await idle();
      expect(registered.list.last, {'token': 'tok-2', 'platform': 'android'});
    });

    test('is not registered while signed out', () async {
      final (_, _, registered, _, _) = start(signedIn: false);
      await idle();
      expect(registered.list, isEmpty);
    });

    test('registering starts the tap routing and remembers that this install uses push',
        () async {
      SharedPreferences.setMockInitialValues({});
      final (container, push, _, _, auth) = start();
      await idle();
      expect(await PushUseMemory.read(), isTrue);
      push.opens.add(PushOpen.fromData({'type': 'comment', 'post_sqid': 'p1'}));
      await idle();
      expect(container.read(pendingPushOpenProvider)?.postSqid, 'p1');
      expect(container.read(openClubProvider), 1);

      await auth.beforeLogout!();
      await idle();
      expect(await PushUseMemory.read(), isFalse);
    });

    test('a sign-out unregisters it and deletes it on the device', () async {
      final (_, push, _, unregistered, auth) = start();
      await idle();
      expect(auth.beforeLogout, isNotNull);
      await auth.beforeLogout!();
      expect(unregistered.list, [
        {'token': 'tok-1'}
      ]);
      expect(push.deleted, 1);
    });

    test('the device forgets it even when the server cannot be told', () async {
      final push = FakePush();
      final backend = fixtureBackend()
        ..on('POST', r'/me/push-tokens/unregister', (_) => const FakeStatus(503));
      late FakeAuth auth;
      final container = ProviderContainer(overrides: [
        ...clubOverrides(backend: backend),
        authControllerProvider
            .overrideWith((ref) => auth = FakeAuth(AuthState.signedIn(fixtureMe()))),
        pushMessagingProvider.overrideWithValue(push),
      ]);
      addTearDown(container.dispose);
      container.read(pushControllerProvider);
      await idle();
      await auth.beforeLogout!();
      expect(push.deleted, 1);
    });

    test('a session that ended by itself still makes the device stop listening', () async {
      final (_, push, _, unregistered, auth) = start();
      await idle();
      auth.reset(); // a refused refresh, a ban: no chance to call the server
      await idle();
      expect(unregistered.list, isEmpty);
      expect(push.deleted, 1);
    });
  });

  group('Settings → Notifications', () {
    Future<(FakeBackend, _Bodies)> open(WidgetTester tester,
        {FakePush? push, bool moderator = false}) async {
      SharedPreferences.setMockInitialValues({});
      // Tall enough for all five switches: the page is a lazy list.
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final patches = _Bodies();
      final backend = fixtureBackend()
        ..on('PATCH', r'/me/notification-preferences', (r) {
          patches.record(r);
          final sent = ((r.data as Map)['push'] as Map).cast<String, dynamic>();
          return {
            'push': {...(fixturePushPreferencesJson()['push'] as Map), ...sent}
          };
        });
      await tester.pumpWidget(ProviderScope(
        overrides: [
          ...clubOverrides(backend: backend, me: moderator ? fixtureModerator() : null),
          if (push != null) pushMessagingProvider.overrideWithValue(push),
        ],
        child: const MaterialApp(home: NotificationSettingsPage()),
      ));
      await _settle(tester);
      return (backend, patches);
    }

    Finder toggle(String title) => find.widgetWithText(SwitchListTile, title);
    bool isOn(WidgetTester tester, String title) =>
        tester.widget<SwitchListTile>(toggle(title)).value;

    testWidgets('shows the member\'s switches; the fifth only to a moderator', (tester) async {
      await open(tester);
      expect(isOn(tester, 'Comments and mentions'), isTrue);
      expect(isOn(tester, 'Reactions and followers'), isFalse);
      expect(toggle('Artists you follow'), findsOneWidget);
      expect(toggle('Your artworks and account'), findsOneWidget);
      expect(toggle('Reports to review'), findsNothing);
      // A device without push says so, and the switches still work for the others.
      expect(find.textContaining('does not receive notifications'), findsOneWidget);
    });

    testWidgets('a moderator sees the reports switch', (tester) async {
      await open(tester, moderator: true);
      expect(toggle('Reports to review'), findsOneWidget);
    });

    testWidgets('a tap saves that one category', (tester) async {
      final (_, patches) = await open(tester);
      await tester.tap(toggle('Reactions and followers'));
      await _settle(tester);
      expect(patches.list, [
        {
          'push': {'appreciation': true}
        }
      ]);
      expect(isOn(tester, 'Reactions and followers'), isTrue);
    });

    testWidgets('a switch goes back, with a message, when the server refuses', (tester) async {
      final (backend, _) = await open(tester);
      backend.on('PATCH', r'/me/notification-preferences', (_) => const FakeStatus(503));
      await tester.tap(toggle('Comments and mentions'));
      await _settle(tester);
      expect(isOn(tester, 'Comments and mentions'), isTrue);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('offers to turn notifications on, and says where to go when the OS refuses',
        (tester) async {
      final push = FakePush();
      await open(tester, push: push);
      expect(find.textContaining('turned off for Makapix Club'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await _settle(tester);
      expect(push.requests, 1);
      expect(find.text('Turn on'), findsNothing);
      expect(find.textContaining('in the device settings'), findsOneWidget);
    });

    testWidgets('the notice goes once the OS allows notifications', (tester) async {
      final push = FakePush(onRequest: PushPermission.granted);
      await open(tester, push: push);
      await tester.tap(find.text('Turn on'));
      await _settle(tester);
      expect(find.textContaining('turned off for Makapix Club'), findsNothing);
    });
  });

  group('the one-time question', () {
    Future<void> openInbox(WidgetTester tester, FakePush push,
        {Map<String, Object> prefs = const {}}) async {
      SharedPreferences.setMockInitialValues(prefs);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          ...clubOverrides(backend: fixtureBackend()),
          pushMessagingProvider.overrideWithValue(push),
        ],
        child: const MaterialApp(home: NotificationsPage()),
      ));
      await _settle(tester);
    }

    testWidgets('is put when the Notifications page opens, and leads to the system prompt',
        (tester) async {
      final push = FakePush(current: PushPermission.notDetermined, onRequest: PushPermission.granted);
      await openInbox(tester, push);
      expect(find.text('Turn on notifications?'), findsOneWidget);
      expect(push.requests, 0, reason: 'the system prompt waits for a yes');
      await tester.tap(find.text('Turn on'));
      await _settle(tester);
      expect(push.requests, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PushAskMemory.key), isTrue);
    });

    testWidgets('"Not now" asks the system nothing', (tester) async {
      final push = FakePush(current: PushPermission.notDetermined);
      await openInbox(tester, push);
      await tester.tap(find.text('Not now'));
      await _settle(tester);
      expect(push.requests, 0);
      expect(find.text('Turn on notifications?'), findsNothing);
    });

    testWidgets('is not put twice, nor when notifications are already allowed',
        (tester) async {
      await openInbox(tester, FakePush(current: PushPermission.notDetermined),
          prefs: {PushAskMemory.key: true});
      expect(find.text('Turn on notifications?'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await openInbox(tester, FakePush(current: PushPermission.granted));
      expect(find.text('Turn on notifications?'), findsNothing);
    });
  });

  group('a tapped push', () {
    Future<_Bodies> home(WidgetTester tester, PushOpen open) async {
      SharedPreferences.setMockInitialValues({kRulesPrefKey: kRulesVersion});
      final read = _Bodies();
      final backend = fixtureBackend()
        ..on('POST', r'/social-notifications/mark-read', (r) {
          read.list.add({'ids': r.data});
          return const <String, dynamic>{};
        });
      await tester.pumpWidget(ProviderScope(
        overrides: [
          ...clubOverrides(backend: backend),
          liveHintJitterProvider.overrideWithValue(() => Duration.zero),
          pendingPushOpenProvider.overrideWith((ref) => open),
        ],
        child: const MaterialApp(home: ClubHomePage()),
      ));
      await _settle(tester, 12);
      return read;
    }

    testWidgets('opens the artwork and marks the inbox item read', (tester) async {
      final read = await home(
          tester,
          PushOpen.fromData(
              {'notification_id': 'n-7', 'type': 'reaction', 'post_sqid': 'p1'}));
      expect(find.byType(ArtworkDetailPage), findsOneWidget);
      expect(read.list, [
        {
          'ids': ['n-7']
        }
      ]);
      final container = ProviderScope.containerOf(
          tester.element(find.byType(ClubHomePage, skipOffstage: false)));
      expect(container.read(pendingPushOpenProvider), isNull);
    });

    testWidgets('opens the artist for a batch, and the inbox when the item opens nothing',
        (tester) async {
      await home(
          tester,
          PushOpen.fromData({
            'type': 'followed_post',
            'post_sqid': 'p1',
            'actor_sqid': 'b7',
            'content_count': '4',
          }));
      expect(find.byType(ProfilePage), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await home(tester, PushOpen.fromData({'type': 'follow', 'actor_sqid': 'b7'}));
      expect(find.byType(NotificationsPage), findsOneWidget);
    });

    testWidgets('surfaces the Club when the app is on the editor', (tester) async {
      SharedPreferences.setMockInitialValues({PushUseMemory.key: true});
      final push = FakePush();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          launchPillarProvider.overrideWithValue(AppPillar.editor),
          pushMessagingProvider.overrideWithValue(push),
        ],
        child: const MaterialApp(
          home: AppShell(
            clubPillar: Text('club'),
            editorPillar: Text('editor'),
          ),
        ),
      ));
      await _settle(tester, 3);
      expect(find.text('editor'), findsOneWidget);

      push.opens.add(PushOpen.fromData({'type': 'comment', 'post_sqid': 'p1'}));
      await _settle(tester, 3);
      expect(find.text('club'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.byType(AppShell)));
      expect(container.read(pendingPushOpenProvider)?.postSqid, 'p1');
    });

    testWidgets('an install that never used push does not start the push service at launch',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final push = _CountingPush();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          launchPillarProvider.overrideWithValue(AppPillar.editor),
          pushMessagingProvider.overrideWithValue(push),
        ],
        child: const MaterialApp(
          home: AppShell(clubPillar: Text('club'), editorPillar: Text('editor')),
        ),
      ));
      await _settle(tester, 3);
      expect(push.inits, 0);
      expect(find.text('editor'), findsOneWidget);
    });

    testWidgets('that started the app lands the same way', (tester) async {
      SharedPreferences.setMockInitialValues({PushUseMemory.key: true});
      final push = FakePush()..first = PushOpen.fromData({'type': 'comment', 'post_sqid': 'p1'});
      await tester.pumpWidget(ProviderScope(
        overrides: [
          launchPillarProvider.overrideWithValue(AppPillar.editor),
          pushMessagingProvider.overrideWithValue(push),
        ],
        child: const MaterialApp(
          home: AppShell(clubPillar: Text('club'), editorPillar: Text('editor')),
        ),
      ));
      await _settle(tester, 3);
      expect(find.text('club'), findsOneWidget);
    });
  });
}
