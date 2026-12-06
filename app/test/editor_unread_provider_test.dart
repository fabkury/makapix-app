// The count the editor's notification badge shows (ADR 0071): zero for a signed-out install,
// without the unread count, its poll, or the live stream ever being created.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/state/notifications_providers.dart';
import 'package:makapix_club/club/state/notifications_sse.dart';

import 'l10n/club_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('signed out: zero, and nothing of the notification machinery is started', () {
    final c = ProviderContainer(overrides: clubOverrides(signedIn: false));
    addTearDown(c.dispose);
    expect(c.read(editorUnreadProvider), 0);
    expect(c.exists(unreadCountProvider), isFalse);
    expect(c.exists(notificationsSseProvider), isFalse);
  });

  testWidgets('signed in: the same count as the Club bell', (tester) async {
    final c = ProviderContainer(overrides: clubOverrides(backend: fixtureBackend()));
    addTearDown(c.dispose);
    await tester.runAsync(() async {
      c.read(editorUnreadProvider);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    expect(c.read(editorUnreadProvider), 3); // the fixture backend's unread count
    c.read(unreadCountProvider.notifier).bump();
    expect(c.read(editorUnreadProvider), 4);
    await tester.pump(const Duration(milliseconds: 1)); // riverpod schedules its refresh on a zero timer
  });
}
