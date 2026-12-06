// The notification badge on the REAL editor (ADR 0071, user request 2026-12-06): the count of
// unread Club notifications rides the ☰ button and both "Exit to Club" rows, follows the count
// live, and has an on/off row in ☰ → View that survives a relaunch.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:makapix_club/club/state/notifications_providers.dart';
import 'package:makapix_club/club/ui/unread_badge.dart';

import 'editor_harness.dart';

final _count = StateProvider<int>((ref) => 0);
final _overrides = [editorUnreadProvider.overrideWith((ref) => ref.watch(_count))];

/// The badges that draw something (a zero count builds the widget but paints nothing).
Finder _badge(String text) =>
    find.descendant(of: find.byType(UnreadBadge), matching: find.text(text));

void _setCount(WidgetTester tester, int n) =>
    ProviderScope.containerOf(tester.element(find.byIcon(Icons.menu))).read(_count.notifier).state = n;

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.menu));
  await settleReal(tester, rounds: 6);
}

Future<void> _dismiss(WidgetTester tester) async {
  await tester.tapAt(const Offset(4, 4));
  await settleReal(tester, rounds: 6);
}

void main() {
  final l = l10nFor(const Locale('en'));

  testWidgets('no unread notifications: no badge anywhere', (tester) async {
    await pumpEditor(tester, const Locale('en'), overrides: _overrides);
    expect(find.descendant(of: find.byType(UnreadBadge), matching: find.byType(Text)), findsNothing);
    await _openMenu(tester);
    expect(find.descendant(of: find.byType(UnreadBadge), matching: find.byType(Text)), findsNothing);
    await _dismiss(tester);
    await closeEditor(tester);
  });

  testWidgets('the count rides the menu button and both Exit to Club rows, live', (tester) async {
    await pumpEditor(tester, const Locale('en'), overrides: _overrides);
    _setCount(tester, 3);
    await tester.pump();
    expect(_badge('3'), findsOneWidget); // on the ☰ button

    await _openMenu(tester);
    expect(_badge('3'), findsNWidgets(2)); // the button, and the menu's Exit to Club row
    expect(
        find.descendant(
            of: find.widgetWithText(PopupMenuItem<String>, l.menuExitToClub), matching: _badge('3')),
        findsOneWidget);

    // A notification that arrives while the menu is open shows at once.
    _setCount(tester, 4);
    await tester.pump();
    expect(_badge('4'), findsNWidgets(2));

    // The Social submenu holds the other Exit to Club row.
    await tester.tap(find.text(l.menuSocial));
    await settleReal(tester, rounds: 6);
    expect(
        find.descendant(of: find.widgetWithText(ListTile, l.menuExitToClub), matching: _badge('4')),
        findsOneWidget);
    await _dismiss(tester);

    _setCount(tester, 250);
    await tester.pump();
    expect(_badge('99+'), findsOneWidget);
    await closeEditor(tester);
  });

  testWidgets('View → Notification badge turns it off, and the choice survives a relaunch', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), overrides: _overrides);
    _setCount(tester, 2);
    await tester.pump();
    expect(_badge('2'), findsOneWidget);

    await _openMenu(tester);
    await tester.tap(find.text(l.menuView));
    await settleReal(tester, rounds: 6);
    await tester.ensureVisible(find.text(l.viewClubBadgeOn));
    await tester.tap(find.text(l.viewClubBadgeOn));
    await settleReal(tester, rounds: 6);
    expect(find.byType(UnreadBadge), findsNothing);
    await _openMenu(tester);
    expect(find.byType(UnreadBadge), findsNothing);
    await _dismiss(tester);
    await closeEditor(tester);

    await pumpEditor(tester, const Locale('en'), reopen: dir, overrides: _overrides);
    _setCount(tester, 2);
    await tester.pump();
    expect(find.byType(UnreadBadge), findsNothing);
    await _openMenu(tester);
    await tester.tap(find.text(l.menuView));
    await settleReal(tester, rounds: 6);
    expect(find.text(l.viewClubBadgeOff), findsOneWidget);
    await _dismiss(tester);
    await closeEditor(tester);
  });
}
