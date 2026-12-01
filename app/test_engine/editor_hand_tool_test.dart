// The Hand tool on the REAL editor (ADR 0048, user request 2026-12-01): one finger navigates
// the view. A drag pans, a double tap zooms in, and the options row holds the zoom controls.
// It ships hidden from the row-3 grid, on fresh installs and on installs with a saved hidden
// set; it never reaches the engine or the journal.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:makapix_club/editor/tools.dart';
import 'package:makapix_club/editor/widgets/painters.dart';
import 'package:makapix_club/editor/widgets/tool_tile.dart';

import 'editor_harness.dart';

Finder _tile(String dsl) => find.byWidgetPredicate((w) => w is ToolTile && w.tool.dsl == dsl);
final _zoomOut = find.byKey(const ValueKey('hand-zoom-out'));
final _zoomIn = find.byKey(const ValueKey('hand-zoom-in'));
final _readout = find.byKey(const ValueKey('hand-zoom-readout'));
final _fit = find.byKey(const ValueKey('hand-fit'));
final _actual = find.byKey(const ValueKey('hand-actual'));

/// Every tool shown: the install has been through hide-on-arrival already.
final _shown = <String, Object>{
  'tool_hidden_v1': <String>[],
  'tool_hidden_arrived_v1': kHiddenOnArrivalTools.toList(),
};

/// The view transform the canvas is painted with: screen px per canvas px, and the canvas
/// origin on screen.
(double, Offset) _view(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter));
  final p = paint.painter! as CanvasPainter;
  return (p.scale, p.off);
}

Finder get _canvas => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CanvasPainter);

Future<void> _select(WidgetTester tester, String dsl) async {
  await tester.ensureVisible(_tile(dsl).first);
  await tester.pump();
  await tester.tap(_tile(dsl).first);
  await settleReal(tester, rounds: 2);
}

/// Lets a view glide (150 ms) run to its target.
Future<void> _glide(WidgetTester tester) async {
  await tester.pump(); // the ticker's first frame: elapsed zero
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _press(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _glide(tester);
}

List<String> _journalActions(Directory dir) => [
      for (final f in dir.listSync(recursive: true))
        if (f is File && f.path.endsWith('journal.mkpxj'))
          ...f.readAsLinesSync().where((l) => l.startsWith('+')),
    ];

void main() {
  testWidgets('Hand is hidden from the grid on a fresh install', (tester) async {
    await pumpEditor(tester, const Locale('en'));
    expect(_tile('Brush'), findsWidgets);
    expect(_tile('Hand'), findsNothing);
    await closeEditor(tester);
  });

  testWidgets('Hand arrives hidden on an install that already went through Blur, once', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: {
      'tool_hidden_v1': <String>[],
      'tool_hidden_arrived_v1': <String>['Blur'],
    });
    expect(_tile('Blur'), findsWidgets, reason: 'the user had shown Blur; that stands');
    expect(_tile('Hand'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('tool_hidden_v1'), unorderedEquals(['Hand', 'Echo']), reason: 'Echo arrives with it (ADR 0049)');
    expect(prefs.getStringList('tool_hidden_arrived_v1'), unorderedEquals(['Blur', 'Hand', 'Echo']));
    await closeEditor(tester);

    // The user showed it afterwards: the next launch leaves that choice alone.
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    expect(_tile('Hand'), findsWidgets);
    await closeEditor(tester);
  });

  testWidgets('one finger pans, a double tap zooms in, a tap alone does nothing', (tester) async {
    final dir = await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Hand');
    final center = tester.getCenter(_canvas);
    final (s0, off0) = _view(tester);

    // A drag moves the view by the drag, less the tap slop it took to become a pan.
    final g = await tester.startGesture(center);
    await g.moveBy(const Offset(10, 0)); // leaves the slop: panning starts here
    await g.moveBy(const Offset(40, 25));
    await tester.pump();
    final (s1, off1) = _view(tester);
    expect(s1, s0);
    expect(off1 - off0, const Offset(40, 25));
    await g.up();
    await tester.pump();

    // A single tap leaves the view alone.
    await tester.tapAt(center);
    await tester.pump();
    expect(_view(tester), (s1, off1));

    // The second tap of a pair zooms in one step, and the tapped canvas point stays put.
    final at = center + const Offset(30, -20);
    final local = at - tester.getTopLeft(_canvas); // the view's offsets are canvas-box local
    final before = (local - off1) / s1;
    await tester.tapAt(at);
    await _glide(tester);
    final (s2, off2) = _view(tester);
    expect(s2, closeTo(s1 * 1.5, 1e-6));
    final after = (local - off2) / s2;
    expect(after.dx, closeTo(before.dx, 1e-6));
    expect(after.dy, closeTo(before.dy, 1e-6));

    // A third tap is the first of a new pair, not another zoom.
    await tester.tapAt(at);
    await tester.pump();
    expect(_view(tester).$1, s2);

    // Two taps far apart are not a double tap.
    await tester.tapAt(center + const Offset(150, 150));
    await tester.pump();
    expect(_view(tester).$1, s2);

    await closeEditor(tester);
    // The Hand is shell-only: nothing it does reaches the engine or the journal.
    final actions = _journalActions(dir).join('\n');
    expect(actions, isNot(contains('Hand')));
    expect(actions, isNot(contains('PointerDown')));
  });

  testWidgets('the Hand row zooms out and in, shows the scale, fits, and goes 1:1', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Hand');
    final (fitScale, fitOff) = _view(tester);
    String readout() => tester.widget<Text>(_readout).data!;
    expect(readout(), '${(fitScale * 100).round()}%');
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(find.byTooltip('Zoom out'), findsOneWidget);

    await _press(tester, _zoomIn);
    expect(_view(tester).$1, closeTo(fitScale * 1.5, 1e-6));
    expect(readout(), '${(fitScale * 150).round()}%');
    await _press(tester, _zoomOut);
    await _press(tester, _zoomOut);
    expect(_view(tester).$1, closeTo(fitScale / 1.5, 1e-6));

    await _press(tester, _actual);
    expect(_view(tester).$1, closeTo(1.0, 1e-6));
    expect(readout(), '100%');

    // Fit undoes zoom and pan together.
    final g = await tester.startGesture(tester.getCenter(_canvas));
    await g.moveBy(const Offset(10, 0));
    await g.moveBy(const Offset(33, 12));
    await g.up();
    await tester.pump();
    await _press(tester, _fit);
    expect(_view(tester), (fitScale, fitOff));

    // The buttons stop at the zoom limits.
    for (var i = 0; i < 12; i++) {
      await _press(tester, _zoomOut);
    }
    expect(tester.widget<IconButton>(_zoomOut).onPressed, isNull);
    // The floor is a quarter of fit, or half size when that is smaller still: 1:1 and the 50%
    // chip are always within reach, and no gesture snaps back out of them.
    expect(_view(tester).$1, closeTo(fitScale * 0.25 < 0.5 ? fitScale * 0.25 : 0.5, 1e-6));

    await closeEditor(tester);
  });

  testWidgets('a commanded zoom glides: the focal point holds still, a touch lands on the target', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Hand');
    final center = tester.getCenter(_canvas);
    final local = center + const Offset(30, -20) - tester.getTopLeft(_canvas);
    final at = center + const Offset(30, -20);
    final (s0, off0) = _view(tester);
    final focal = (local - off0) / s0;

    await tester.tapAt(at);
    await tester.pump();
    await tester.tapAt(at);
    await tester.pump(); // the glide's first frame
    expect(_view(tester).$1, s0, reason: 'the double tap does not jump');
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      final (s, off) = _view(tester);
      expect(s, greaterThan(s0));
      expect(s, lessThan(s0 * 1.5));
      final now = (local - off) / s;
      expect(now.dx, closeTo(focal.dx, 1e-6), reason: 'the tapped pixel stays under the finger mid-glide');
      expect(now.dy, closeTo(focal.dy, 1e-6));
    }
    // A touch mid-glide ends it on its target before anything reads the view.
    final g = await tester.startGesture(center);
    await tester.pump();
    final (s1, off1) = _view(tester);
    expect(s1, closeTo(s0 * 1.5, 1e-6));
    await g.moveBy(const Offset(10, 0));
    await g.moveBy(const Offset(20, 0));
    await g.up();
    await tester.pump();
    expect(_view(tester).$2 - off1, const Offset(20, 0));

    // Quick steps add up: the second + counts from where the first is heading.
    final (s2, _) = _view(tester);
    await tester.ensureVisible(_zoomIn);
    await tester.pump();
    await tester.tap(_zoomIn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(_zoomIn);
    await _glide(tester);
    expect(_view(tester).$1, closeTo(s2 * 2.25, 1e-6));

    await closeEditor(tester);
  });

  testWidgets('under the OS reduce-motion setting the view changes at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Hand');
    final (s0, _) = _view(tester);
    await tester.ensureVisible(_zoomIn);
    await tester.pump();
    await tester.tap(_zoomIn);
    await tester.pump();
    expect(_view(tester).$1, closeTo(s0 * 1.5, 1e-6));
    await closeEditor(tester);
  });

  testWidgets('a second finger turns a Hand drag into the usual pinch', (tester) async {
    await pumpEditor(tester, const Locale('en'), prefs: _shown);
    await _select(tester, 'Hand');
    final center = tester.getCenter(_canvas);
    final (s0, _) = _view(tester);

    final a = await tester.startGesture(center - const Offset(40, 0), pointer: 1);
    final b = await tester.startGesture(center + const Offset(40, 0), pointer: 2);
    await b.moveBy(const Offset(80, 0)); // fingers 80 px apart → 160 px apart
    await tester.pump();
    expect(_view(tester).$1, closeTo(s0 * 2, 1e-6));
    await b.up();
    await a.up();
    await tester.pump();
    // Lifting out of a pinch is not a tap: the next tap is a first tap.
    await tester.tapAt(center);
    await tester.pump();
    expect(_view(tester).$1, closeTo(s0 * 2, 1e-6));

    await closeEditor(tester);
  });
}
