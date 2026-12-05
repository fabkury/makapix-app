import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/color_derive.dart';
import 'package:makapix_club/editor/color_picker_page.dart';
import 'package:makapix_club/editor/widgets/geared_slider.dart';
import 'package:makapix_club/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // Regression (iPhone 12 TestFlight report, from when the picker was a dialog): the content
  // sits in a SingleChildScrollView, and under iOS BOUNCING scroll physics the scrollable
  // accepts vertical drags even at zero scroll extent — with pan recognizers, every vertical
  // drag on the hue ramp was stolen mid-gesture (the initial down landed, then tracking died).
  // The per-axis recognizers must win the arena and track the WHOLE drag.
  Widget app(Widget home) => MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS), // bouncing physics = the thief
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      );

  // The drag/tap tests read their results from the H/S/V fields, which are only on screen in
  // HSV mode — seed the stored mode accordingly. (Other tests override this per-test.)
  setUp(() {
    SharedPreferences.setMockInitialValues({kColorPickerModePref: 'hsv'});
  });

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  // The picker sizes itself from MediaQuery, so every test pins the surface to make the
  // geometry deterministic. On a phone in portrait the square reaches its 280px cap, so the
  // ramp is 26×280.
  Future<void> pumpAt(WidgetTester tester, Size size) async {
    setSize(tester, size);
    await tester.pumpWidget(app(const ColorPickerPage(initial: Color(0xFFFF0000))));
    await tester.pump(); // flush the stored-mode load
  }

  // Opens the page through a route so the pop value is observable.
  Future<Color? Function()> open(
    WidgetTester tester, {
    Size size = const Size(430, 932),
    Color initial = const Color(0xFFFF0000),
    Color? primary,
    Color? previous,
    List<Color> palette = const [],
  }) async {
    setSize(tester, size);
    Color? picked;
    var closed = false;
    await tester.pumpWidget(app(Builder(
      builder: (ctx) => TextButton(
        onPressed: () async {
          picked = await Navigator.of(ctx).push<Color>(MaterialPageRoute(
            builder: (_) => ColorPickerPage(
              initial: initial,
              primary: primary,
              previous: previous,
              palette: palette,
            ),
          ));
          closed = true;
        },
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return () {
      expect(closed, isTrue, reason: 'the page must have popped');
      return picked;
    };
  }

  String field(WidgetTester tester, String id) =>
      tester.widget<TextField>(find.byKey(Key('pickerField_$id'))).controller!.text;

  testWidgets('hue ramp tracks a full vertical drag under iOS bouncing physics', (tester) async {
    await pumpAt(tester, const Size(430, 932));
    final ramp = find.byKey(const Key('pickerHueRamp'));
    expect(tester.getSize(ramp), const Size(26, 280));
    // Drag from the center (y=140 → hue 180°, cyan) down 120 px (y=260 → 260/280·360 ≈ 334°).
    // The BROKEN version kept cyan: the down landed but the scrollable stole the updates.
    await tester.drag(ramp, const Offset(0, 120), warnIfMissed: false);
    await tester.pump();
    expect(field(tester, 'h'), '334', reason: 'H field shows the fully-tracked hue');
  });

  testWidgets('SV square tracks a diagonal drag under iOS bouncing physics', (tester) async {
    await pumpAt(tester, const Size(430, 932));
    // The drag is off-finger: the color starts where it is (red: S=100, V=100) and moves by the
    // finger's travel, toward the bottom-left here. The BROKEN version lost the vertical part.
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('pickerSvSquare'))));
    await g.moveBy(const Offset(-30, 30)); // the recognizer takes the first step to engage
    await g.moveBy(const Offset(-70, 70));
    await g.up();
    await tester.pump();
    // S = 1 − 70/280 = 75%, V = 1 − 70/280 = 75%: both fields track.
    expect(field(tester, 's'), '75');
    expect(field(tester, 'v'), '75');
  });

  group('off-finger dragging', () {
    testWidgets('touching the square moves nothing; a tap puts the color under the finger', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      final center = tester.getCenter(find.byKey(const Key('pickerSvSquare')));
      final g = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(field(tester, 's'), '100', reason: 'a finger down is not a pick');
      expect(field(tester, 'v'), '100');
      await g.up();
      await tester.pump();
      expect(field(tester, 's'), '50', reason: 'the finished tap is');
      expect(field(tester, 'v'), '50');
    });

    testWidgets('a drag anywhere on the square moves the color from where it is', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      final sq = tester.getRect(find.byKey(const Key('pickerSvSquare')));
      // Finger near the bottom-left corner, far from the color (top-right corner): 70 px left.
      final g = await tester.startGesture(sq.bottomLeft + const Offset(150, -20));
      await g.moveBy(const Offset(-30, 0)); // the recognizer takes the first step to engage
      await g.moveBy(const Offset(-70, 0));
      await g.up();
      await tester.pump();
      expect(field(tester, 's'), '75', reason: '1 − 70/280');
      expect(field(tester, 'v'), '100', reason: 'no vertical travel');
    });

    testWidgets('the bars still follow the finger', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('pickerHueRamp'))));
      await tester.pump();
      expect(field(tester, 'h'), '180', reason: 'the hue is set on the way down');
      await g.up();
    });
  });

  group('color wheel', () {
    final toggle = find.byKey(const Key('pickerStyleToggle'));
    final wheel = find.byKey(const Key('pickerWheel'));
    final bar = find.byKey(const Key('pickerValueBar'));

    Future<void> pumpWheel(WidgetTester tester, Size size) async {
      SharedPreferences.setMockInitialValues({
        kColorPickerModePref: 'hsv',
        kColorPickerStylePref: 'wheel',
      });
      await pumpAt(tester, size);
    }

    testWidgets('the button swaps the square for the wheel, and the choice persists', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      expect(wheel, findsNothing);
      await tester.tap(toggle);
      await tester.pump();
      expect(wheel, findsOneWidget);
      expect(bar, findsOneWidget);
      expect(find.byKey(const Key('pickerSvSquare')), findsNothing);
      expect(find.byKey(const Key('pickerHueRamp')), findsNothing);
      expect(tester.getSize(wheel), const Size(280, 280), reason: 'the same footprint as the square');
      expect((await SharedPreferences.getInstance()).getString(kColorPickerStylePref), 'wheel');
      await tester.tap(toggle);
      await tester.pump();
      expect(wheel, findsNothing);
      expect((await SharedPreferences.getInstance()).getString(kColorPickerStylePref), 'square');
    });

    testWidgets('a stored wheel choice is restored', (tester) async {
      await pumpWheel(tester, const Size(430, 932));
      expect(wheel, findsOneWidget);
    });

    testWidgets('a tap picks hue by angle and saturation by distance', (tester) async {
      await pumpWheel(tester, const Size(430, 932));
      final c = tester.getCenter(wheel);
      await tester.tapAt(c + const Offset(0, 70)); // straight down, halfway out
      await tester.pump();
      expect(field(tester, 'h'), '90', reason: 'clockwise from the right: down is 90°');
      expect(field(tester, 's'), '50');
      expect(field(tester, 'v'), '100', reason: 'the wheel never touches the value');
      await tester.tapAt(c + const Offset(-135, -135)); // a corner of the box, outside the disc
      await tester.pump();
      expect(field(tester, 'h'), '225');
      expect(field(tester, 's'), '100', reason: 'lands on the rim');
    });

    testWidgets('a drag is off-finger on the wheel too', (tester) async {
      await pumpWheel(tester, const Size(430, 932));
      final c = tester.getCenter(wheel);
      final g = await tester.startGesture(c + const Offset(-60, 60));
      await tester.pump(const Duration(milliseconds: 300));
      expect(field(tester, 's'), '100', reason: 'a finger down is not a pick');
      // Red sits on the rim at the right; 70 px left is halfway to the center.
      await g.moveBy(const Offset(-30, 0)); // the recognizer takes the first step to engage
      await g.moveBy(const Offset(-70, 0));
      await g.up();
      await tester.pump();
      expect(field(tester, 'h'), '0');
      expect(field(tester, 's'), '50');
    });

    testWidgets('the brightness bar follows the finger, bright at the top', (tester) async {
      await pumpWheel(tester, const Size(430, 932));
      final r = tester.getRect(bar);
      await tester.tapAt(r.center);
      await tester.pump();
      expect(field(tester, 'v'), '50');
      await tester.drag(bar, Offset(0, r.height / 4), warnIfMissed: false);
      await tester.pump();
      expect(field(tester, 'v'), '25');
      expect(field(tester, 'h'), '0', reason: 'the bar never touches the hue');
    });

    testWidgets('fits a 320 px phone and a landscape phone', (tester) async {
      for (final size in const [Size(320, 568), Size(844, 390)]) {
        await pumpWheel(tester, size);
        expect(tester.takeException(), isNull);
        final w = tester.getRect(wheel), b = tester.getRect(bar);
        expect(w.left, greaterThanOrEqualTo(14), reason: 'room for the ring at the rim');
        expect(b.right, lessThanOrEqualTo(size.width - 2));
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('a plain tap still sets the hue immediately (the down handler)', (tester) async {
    await pumpAt(tester, const Size(430, 932));
    await tester.tapAt(tester.getCenter(find.byKey(const Key('pickerHueRamp'))));
    await tester.pump();
    expect(field(tester, 'h'), '180', reason: 'tap at ramp center = 180°');
  });

  testWidgets('the picker area fits, markers included, at iPhone 12 portrait width', (tester) async {
    // Overflowed content paints but is NOT hit-testable (the old dialog's dead-zone bug), and
    // the scrollable clips at its edges: the square and the ramp must sit on screen with room
    // for the markers they draw past their bounds (14 px: the ring, r=12 plus its stroke).
    await pumpAt(tester, const Size(390, 844));
    final ramp = tester.getRect(find.byKey(const Key('pickerHueRamp')));
    final square = tester.getRect(find.byKey(const Key('pickerSvSquare')));
    expect(ramp.width, 26);
    expect(ramp.right, lessThanOrEqualTo(390 - 14));
    expect(square.left, greaterThanOrEqualTo(14));
    await tester.tapAt(Offset(ramp.right - 1, ramp.center.dy));
    await tester.pump();
    expect(field(tester, 'h'), '180', reason: 'a tap at the ramp right edge lands');
  });

  group('landscape (iPhone 12: 844×390)', () {
    testWidgets('two panes: picker left, controls right, no overflow', (tester) async {
      await pumpAt(tester, const Size(844, 390));
      expect(tester.takeException(), isNull);
      final square = tester.getRect(find.byKey(const Key('pickerSvSquare')));
      expect(square.bottom, lessThanOrEqualTo(390), reason: 'the square fits under the app bar');
      expect(tester.getRect(find.byKey(const Key('pickerOriginal'))).left, greaterThan(square.right),
          reason: 'the controls sit in a pane right of the picker');
      expect(find.byKey(const Key('pickerConfirm')), findsOneWidget);
    });

    testWidgets('hue drag tracks in landscape', (tester) async {
      await pumpAt(tester, const Size(844, 390));
      final ramp = find.byKey(const Key('pickerHueRamp'));
      final hgt = tester.getSize(ramp).height;
      await tester.drag(ramp, Offset(0, hgt / 4), warnIfMissed: false);
      await tester.pump();
      expect(field(tester, 'h'), '270', reason: 'three quarters down the ramp');
    });
  });

  group('commit', () {
    testWidgets('OK pops the picked color, Back pops null', (tester) async {
      var result = await open(tester, initial: const Color(0xFF00FF00));
      await tester.tap(find.byKey(const Key('pickerConfirm')));
      await tester.pumpAndSettle();
      expect(result(), const Color(0xFF00FF00));
      result = await open(tester, initial: const Color(0xFF00FF00));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(result(), isNull);
    });

    testWidgets('OK applies a hex typed without Enter', (tester) async {
      final result = await open(tester);
      await tester.enterText(find.byKey(const Key('pickerField_hex')), '12345678');
      await tester.tap(find.byKey(const Key('pickerConfirm')));
      await tester.pumpAndSettle();
      expect(result(), const Color(0x78123456));
    });
  });

  group('sliders', () {
    testWidgets('every number of the selected model has a geared slider, plus alpha', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpAt(tester, const Size(430, 932));
      for (final id in ['r', 'g', 'b', 'a']) {
        final s = tester.widget<GearedSlider>(find.byKey(Key('pickerSlider_$id')));
        expect(s.gearRatio, kColorSliderGearRatio, reason: '4:1 on the page');
        expect(s.trackColors, isNotNull, reason: 'tinted track');
      }
      expect(find.byKey(const Key('pickerSlider_h')), findsNothing);
      await tester.tap(find.text('HSV'));
      await tester.pump();
      for (final id in ['h', 's', 'v', 'a']) {
        final s = tester.widget<GearedSlider>(find.byKey(Key('pickerSlider_$id')));
        expect(s.gearRatio, id == 'h' ? kSliderGearRatio : kColorSliderGearRatio,
            reason: 'hue alone keeps the house 6:1');
      }
      expect(find.byKey(const Key('pickerSlider_r')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kColorPickerModePref), 'hsv', reason: 'the chosen mode persists');
    });

    testWidgets('reopens in the stored mode', (tester) async {
      await pumpAt(tester, const Size(430, 932)); // HSV from setUp
      expect(find.byKey(const Key('pickerSlider_h')), findsOneWidget);
    });

    testWidgets('a drag is geared down; a press on the track never jumps', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      final alpha = find.byKey(const Key('pickerSlider_a'));
      final rect = tester.getRect(alpha);
      await tester.tapAt(Offset(rect.left + 20, rect.center.dy));
      await tester.pump();
      expect(field(tester, 'a'), '255', reason: 'pressing the track does not move the thumb');
      // 150 px of finger is at most 37.5 px of thumb on a ~300 px track: about 30 of 255.
      await tester.drag(alpha, const Offset(-150, 0));
      await tester.pump();
      final a = int.parse(field(tester, 'a'));
      expect(a, inInclusiveRange(220, 232), reason: 'ungeared, this drag would land near 130');
    });

    testWidgets('an RGB slider moves its channel and the hex follows', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpAt(tester, const Size(430, 932));
      await tester.drag(find.byKey(const Key('pickerSlider_g')), const Offset(150, 0));
      await tester.pump();
      final g = int.parse(field(tester, 'g'));
      expect(g, inInclusiveRange(23, 35));
      expect(field(tester, 'r'), '255');
      expect(field(tester, 'hex'), 'FF${g.toRadixString(16).padLeft(2, '0').toUpperCase()}00');
    });

    testWidgets('dragging a channel through gray keeps the hue', (tester) async {
      SharedPreferences.setMockInitialValues({});
      setSize(tester, const Size(430, 932));
      await tester.pumpWidget(app(const ColorPickerPage(initial: Color(0xFF000A00))));
      await tester.pump();
      // Green down to 0 makes the color black, which has no hue of its own.
      await tester.drag(find.byKey(const Key('pickerSlider_g')), const Offset(-300, 0));
      await tester.pump();
      expect(field(tester, 'hex'), '000000');
      await tester.tap(find.text('HSV'));
      await tester.pump();
      expect(field(tester, 'h'), '120', reason: 'the hue the user was on survives black');
    });
  });

  group('keyboard dismissal (iOS)', () {
    testWidgets('numeric fields carry a keyboard with a Done key', (tester) async {
      await pumpAt(tester, const Size(430, 932)); // host theme is iOS
      final tf = tester.widget<TextField>(find.byKey(const Key('pickerField_h')));
      // The bare iOS number pad has no return key; signed:true selects the
      // numbers-and-punctuation keyboard, which does.
      expect(tf.keyboardType, const TextInputType.numberWithOptions(signed: true));
      expect(tf.textInputAction, TextInputAction.done);
    });

    Future<EditableText> focusH(WidgetTester tester) async {
      final hField = find.byKey(const Key('pickerField_h'));
      await tester.tap(hField);
      await tester.pump();
      final editable = tester.widget<EditableText>(
        find.descendant(of: hField, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);
      return editable;
    }

    testWidgets('tapping outside a field dismisses the keyboard', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      final editable = await focusH(tester);
      await tester.tap(find.text('Shades')); // a label: not interactive
      await tester.pump();
      expect(editable.focusNode.hasFocus, isFalse);
    });

    testWidgets('tapping the picker area dismisses the keyboard', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      final editable = await focusH(tester);
      await tester.tapAt(tester.getCenter(find.byKey(const Key('pickerSvSquare'))));
      await tester.pump();
      expect(editable.focusNode.hasFocus, isFalse);
    });
  });

  // The sources strip is the editor's primary-to-target contract: every color target opens this
  // page, and the page always offers the primary / previous primary / palette as one-tap
  // sources. A source tap sets the WORKING color and keeps the page open; OK commits it.
  group('sources strip', () {
    const primary = Color(0xFF123456), prev = Color(0xFF654321);
    const palette = [Color(0xFF00FF00), Color(0x80FF00FF)];
    final primaryKey = find.byKey(const Key('pickerSourcePrimary'));
    final prevKey = find.byKey(const Key('pickerSourcePrevious'));
    final paletteKey = find.byKey(const Key('pickerSourcePalette'));
    final ok = find.byKey(const Key('pickerConfirm'));

    testWidgets('absent when the caller passes no sources', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      expect(primaryKey, findsNothing);
      expect(prevKey, findsNothing);
      expect(paletteKey, findsNothing);
    });

    testWidgets('tapping Primary adopts it, stays open, and OK returns it exactly', (tester) async {
      final result = await open(tester, primary: primary, previous: prev, palette: palette);
      expect(field(tester, 'hex'), 'FF0000', reason: 'opens on the initial color');
      await tester.tap(primaryKey);
      await tester.pump();
      expect(field(tester, 'hex'), '123456', reason: 'the hex field jumps to the primary');
      expect(ok, findsOneWidget, reason: 'a source tap does not close the page');
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(result(), primary, reason: 'the round trip through HSV is exact');
    });

    testWidgets('Prev and palette swatches adopt too, alpha included', (tester) async {
      final result = await open(tester, primary: primary, previous: prev, palette: palette);
      await tester.tap(prevKey);
      await tester.pump();
      expect(field(tester, 'hex'), '654321');
      // The palette lane: its second swatch is translucent, and the alpha comes along.
      final swatches = find.descendant(of: paletteKey, matching: find.byType(GestureDetector));
      expect(swatches, findsNWidgets(2));
      await tester.tap(swatches.at(1));
      await tester.pump();
      expect(field(tester, 'hex'), 'FF00FF80', reason: 'hex shows RRGGBBAA for alpha < 255');
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(result(), palette[1]);
    });

    testWidgets('picking for the primary itself withholds the Primary source only', (tester) async {
      await open(tester, previous: prev, palette: palette);
      expect(primaryKey, findsNothing);
      expect(prevKey, findsOneWidget);
      expect(paletteKey, findsOneWidget);
    });

    testWidgets('the strip is present in landscape as well', (tester) async {
      await open(tester, size: const Size(844, 390), primary: primary, previous: prev, palette: palette);
      expect(tester.takeException(), isNull);
      await tester.tap(primaryKey);
      await tester.pump();
      expect(field(tester, 'hex'), '123456');
    });
  });

  group('before / after', () {
    testWidgets('tapping the original goes back to it', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      await tester.tapAt(tester.getCenter(find.byKey(const Key('pickerHueRamp'))));
      await tester.pump();
      expect(field(tester, 'hex'), '00FFFF');
      await tester.tap(find.byKey(const Key('pickerOriginal')));
      await tester.pump();
      expect(field(tester, 'hex'), 'FF0000');
    });
  });

  group('derived colors', () {
    Finder swatches(String id) =>
        find.descendant(of: find.byKey(Key('picker$id')), matching: find.byType(GestureDetector));

    testWidgets('a shade is adopted and the ramp holds still while it is explored', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      expect(swatches('Shades'), findsNWidgets(9));
      await tester.tap(swatches('Shades').first);
      await tester.pump();
      expect(field(tester, 'hex'), isNot('FF0000'), reason: 'the darkest shade is the color now');
      // The middle swatch is still the color the ramp was built from.
      await tester.tap(swatches('Shades').at(4));
      await tester.pump();
      expect(field(tester, 'hex'), 'FF0000');
    });

    String hexOf(Color c) =>
        (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

    Future<void> tapSwatch(WidgetTester tester, int i) async {
      await tester.ensureVisible(swatches('Harmonies').at(i));
      await tester.pump();
      await tester.tap(swatches('Harmonies').at(i));
      await tester.pump();
    }

    Future<void> pickKind(WidgetTester tester, HarmonyKind k) async {
      final chip = find.byKey(Key('pickerHarmony_${k.name}'));
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await tester.pump();
    }

    testWidgets('a harmony is adopted; any other edit rebuilds the strips', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpAt(tester, const Size(430, 932));
      const red = Color(0xFFFF0000);
      await pickKind(tester, HarmonyKind.complement);
      expect(swatches('Harmonies'), findsNWidgets(2));
      await tapSwatch(tester, 1);
      expect(field(tester, 'hex'), hexOf(harmonies(red, HarmonyKind.complement)[1]));
      // The strip held still: its first swatch is still the color it was built from.
      await tapSwatch(tester, 0);
      expect(field(tester, 'hex'), 'FF0000');
      // An edit from elsewhere re-anchors: the strip's base becomes the new color.
      await tester.ensureVisible(find.byKey(const Key('pickerHueRamp')));
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byKey(const Key('pickerHueRamp'))));
      await tester.pump();
      final moved = field(tester, 'hex');
      expect(moved, isNot('FF0000'));
      await tapSwatch(tester, 1);
      expect(
        field(tester, 'hex'),
        hexOf(harmonies(Color(0xFF000000 | int.parse(moved, radix: 16)), HarmonyKind.complement)[1]),
      );
    });

    testWidgets('the chips switch the harmony kind, and the choice persists', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpAt(tester, const Size(430, 932));
      expect(swatches('Harmonies'), findsNWidgets(HarmonyKind.analogous.offsets.length));
      for (final k in HarmonyKind.values.reversed) {
        await pickKind(tester, k);
        expect(swatches('Harmonies'), findsNWidgets(k.offsets.length), reason: k.name);
      }
      await pickKind(tester, HarmonyKind.square);
      expect(field(tester, 'hex'), 'FF0000', reason: 'choosing a kind does not change the color');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kColorPickerHarmonyPref), 'square');
    });

    testWidgets('a stored harmony kind is restored', (tester) async {
      SharedPreferences.setMockInitialValues({kColorPickerHarmonyPref: 'triad'});
      await pumpAt(tester, const Size(430, 932));
      await tester.pump();
      expect(swatches('Harmonies'), findsNWidgets(3));
    });

    testWidgets('the chips fit a 320 px phone in every arrangement', (tester) async {
      await pumpAt(tester, const Size(320, 568));
      expect(tester.takeException(), isNull);
      await pumpAt(tester, const Size(844, 390));
      expect(tester.takeException(), isNull);
    });
  });

  group('desktop keys', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('arrows nudge the active row; Shift steps by ten; Up/Down change the row', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(field(tester, 'hex'), 'FE0000', reason: 'the first row (R) is active at open');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(field(tester, 'hex'), 'F40000');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(field(tester, 'hex'), 'F40100', reason: 'Down moved to G');
    });

    testWidgets('the row of the slider touched last takes the arrows', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      await tester.drag(find.byKey(const Key('pickerSlider_b')), const Offset(30, 0));
      await tester.pump();
      final before = int.parse(field(tester, 'b'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(field(tester, 'b'), '${before + 1}');
    });

    testWidgets('inside a text field the arrows belong to the field', (tester) async {
      await pumpAt(tester, const Size(430, 932));
      await tester.tap(find.byKey(const Key('pickerField_r')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(field(tester, 'hex'), 'FF0000');
    });

    testWidgets('Enter confirms, Esc cancels', (tester) async {
      var result = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(result(), const Color(0xFFFE0000));
      result = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(result(), isNull);
    });
  });
}
