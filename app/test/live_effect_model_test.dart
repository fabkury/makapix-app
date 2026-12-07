// The shell's read model of Live layers and Effects (ADR 0064): pure Dart, no engine.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/layers/layer_model.dart';
import 'package:makapix_club/editor/layers/layer_names.dart';
import 'package:makapix_club/editor/live/effect_model.dart';
import 'package:makapix_club/l10n/app_localizations_en.dart';
import 'package:makapix_club/l10n/app_localizations_pt.dart';

const _seed = GradientSeed(kind: 'Radial', smooth: true, dither: '0', stops: ['#FF0000FF', '#00FF00FF', '#0000FFFF']);

void main() {
  test('a layer entry gives its Effects and its Live kind, and survives junk', () {
    final layer = {
      'name': 'Shape',
      'fx': [
        {'on': true, 'spec': 'outline,#000000FF,outside,round,2'},
        {'on': false, 'spec': 'invert'},
        'junk',
      ],
      'live': {'kind': 'shape', 'spec': 'shape,Rectangle,2,3,9,8,0,0,#FF0000FF,fill,1,crisp,off,c,c,off'},
    };
    final fx = layerFx(layer);
    expect(fx.map((e) => e.kind), ['outline', 'invert']);
    expect(fx[1].on, isFalse);
    expect(layerLive(layer)!.isFigure, isTrue);
    expect(layerFx({'name': 'x'}), isEmpty);
    expect(layerLive({'live': 3}), isNull);
    expect(layerFx(null), isEmpty);
  });

  test('a spec is edited one token at a time', () {
    const spec = 'shadow,#000000FF,1,1';
    expect(fxSet(spec, 2, -4), 'shadow,#000000FF,-4,1');
    expect(fxInt(spec, 3), 1);
    expect(fxTok(spec, 9), '');
    expect(fxSet(spec, 9, 1), spec);
  });

  test('every kind has a default the engine grammar accepts in shape', () {
    for (final k in kFxKinds) {
      final spec = fxDefault(k, color: '#11223344', w: 32, h: 16, gradient: _seed, palette: 2);
      expect(spec.split(',').first, k);
    }
    expect(fxDefault('gradient', color: '#11223344', w: 32, h: 16, gradient: _seed),
        'gradient,Radial,0,0,31,0,255,Normal,smooth,0,#FF0000FF@0,#00FF00FF@500,#0000FFFF@1000');
    expect(fxDefault('transform', color: '#11223344', w: 32, h: 16, gradient: _seed),
        'transform,32,16,0,0,1000,1000,0,0,0,none,plain,1000');
    // A Transform made on a Shape or Line layer turns about the figure's own center.
    expect(fxDefault('transform', color: '#11223344', w: 32, h: 16, gradient: _seed, pivot2: (11, 7)),
        'transform,11,7,0,0,1000,1000,0,0,0,none,plain,1000');
    // What a figure can take into its settings: no skew, one scale for both axes.
    expect(fxTransformFitsFigure('transform,11,7,3,-2,2000,2000,524,0,0,h,plain,1000'), isTrue);
    expect(fxTransformFitsFigure('transform,11,7,0,0,2000,1000,0,0,0,none,plain,1000'), isFalse);
    expect(fxTransformFitsFigure('transform,11,7,0,0,1000,1000,0,250,0,none,plain,1000'), isFalse);
    expect(fxTransformFitsFigure('transform,11,7,0,0,1000,1000,0,0,-250,none,plain,1000'), isFalse);
    expect(fxDefault('palettize', color: '#11223344', w: 32, h: 16, gradient: _seed, palette: 2), 'palettize,2,plain');
  });

  test('a Gradient overlay is taken apart for the Gradient tool, and a Palettize is aimed', () {
    const spec = 'gradient,Radial,1,2,3,4,128,Multiply,smooth,blue,#000000FF@0,#FFFFFF80@1000';
    final g = LiveGradient.ofOverlay(spec)!;
    expect((g.kind, g.ax, g.ay, g.bx, g.by, g.smooth, g.dither), ('Radial', 1, 2, 3, 4, true, 'blue'));
    expect(g.colors, ['#000000FF', '#FFFFFF80']);
    expect(LiveGradient.parse(spec), isNull, reason: 'a layer spec has no opacity and blend');
    expect(LiveGradient.ofOverlay('gradient,Linear,0,0,1,1,linear,0,#FF0000FF@0,#0000FFFF@1000000'), isNull);
    expect(fxPalettizeAim('palettize,0,dither,#000000FF', 3), 'palettize,3,dither');
  });

  test('a Text layer remembers its words and settings through the spec', () {
    const t = HeldText(words: 'héllo\nwörld 日本', font: 'f1', align: 2, letter: -1, line: 3, wrap: 40, color: '#FF00FFFF', dx: 1, dy: -2);
    final h = HeldSpec.parse('text,5,-6,${t.dataHex}')!;
    expect((h.x, h.y), (5, -6));
    final back = HeldText.of(h.data)!;
    expect((back.words, back.font, back.align, back.letter, back.line, back.wrap, back.color, back.dx, back.dy),
        ('héllo\nwörld 日本', 'f1', 2, -1, 3, 40, '#FF00FFFF', 1, -2));
    expect(RegExp(r'^[0-9a-f]*$').hasMatch(t.dataHex), isTrue, reason: 'lowercase hex only: safe inside a DSL line');
    expect(back.size, 1, reason: 'a layer kept before the Size existed reads as 1');
    expect(t.dataHex, isNot(contains('227a22')), reason: 'Size 1 writes no "z": the bytes are what they always were');
    const big = HeldText(words: 'a', font: 'f1', align: 0, letter: 0, line: 0, wrap: null, color: '#FF00FFFF', dx: 0, dy: 0, size: 3);
    expect(HeldText.of(HeldSpec.parse('text,0,0,${big.dataHex}')!.data)!.size, 3);
    expect(HeldSpec.parse('text,5,-6,zz'), isNull);
    expect(HeldSpec.parse('text,5'), isNull);
  });

  test('a Text layer is titled by its first words', () {
    HeldText t(String w) => HeldText(words: w, font: 'f', align: 0, letter: 0, line: 0, wrap: null, color: '#000000FF', dx: 0, dy: 0);
    expect(t('Hi').title(), 'Hi');
    expect(t('one two\nthree four five six').title(), 'one two three…');
    expect(t('abcdefghijklmnopqrstuvwxyz').title(), 'abcdefghijklmnopqr…');
    expect(t('  ').title(), '');
  });

  test('an Emoji layer remembers its emoji and scale', () {
    final h = HeldSpec.parse('emoji,0,0,${const HeldEmoji('U+1F600', 3).dataHex}')!;
    final e = HeldEmoji.of(h.data)!;
    expect((e.id, e.scale), ('U+1F600', 3));
  });

  test('a Shape layer spec is taken apart', () {
    final s = LiveShape.parse('shape,Triangle,0,1,5,6,785,-250,#0000FF80,hollow,2,aa,both,7,c,h')!;
    expect((s.kind, s.ax, s.ay, s.bx, s.by, s.rotMrad, s.tipMilli), ('Triangle', 0, 1, 5, 6, 785, -250));
    expect((s.color, s.fill, s.lineWidth, s.aa, s.symMode, s.symAx, s.symAy, s.wrapMode), ('#0000FF80', false, 2, true, 3, 7, null, 1));
    expect(LiveShape.parse('shape,Rectangle,1,2'), isNull);
    expect(argbOfHex('#0000FF80'), 0x800000FF);
    expect(argbOfHex('0000FF80'), isNull);
  });

  test('a Gradient layer spec is taken apart', () {
    final g = LiveGradient.parse('gradient,Radial,-3,4,20,21,smooth,blue,#FF0000FF@0,#00FF0080@500000,#0000FFFF@1000000')!;
    expect((g.kind, g.ax, g.ay, g.bx, g.by, g.smooth, g.dither), ('Radial', -3, 4, 20, 21, true, 'blue'));
    expect(g.colors, ['#FF0000FF', '#00FF0080', '#0000FFFF']);
    expect(LiveGradient.parse('gradient,Linear,0,0,1,1,linear,0,#FF0000FF@0,red@1000000'), isNull);
    expect(LiveGradient.parse('gradient,Linear,0,0'), isNull);
    expect(LiveGradient.parse('shape,Rectangle,1,2'), isNull);
    const live = LiveInfo('gradient', 'gradient,Linear,0,0,1,1,linear,0,#FF0000FF@0,#0000FFFF@1000000');
    expect((live.isGradient, live.isFigure, live.engineDrawn), (true, false, true));
    final pt = AppLocalizationsPt();
    expect(shownLayerName(pt, 'Gradient', liveKind: 'gradient'), pt.toolGradient);
  });

  test('a Live layer nobody named reads as its kind, a Text layer as its words', () {
    final pt = AppLocalizationsPt(), en = AppLocalizationsEn();
    expect(shownLayerName(pt, 'Shape', liveKind: 'shape'), pt.toolShape);
    expect(shownLayerName(pt, 'Text', liveKind: 'text', liveTitle: 'Olá'), 'Olá');
    expect(shownLayerName(pt, 'Text', liveKind: 'text'), pt.toolText);
    expect(shownLayerName(en, 'My sign', liveKind: 'text', liveTitle: 'Olá'), 'My sign', reason: 'a typed name wins');
    expect(shownLayerName(en, 'Shape'), 'Shape', reason: 'a Pixel layer named Shape is just that');
  });

  test('the Layers page row carries the badges', () {
    final rows = parseLayerDetail([
      {
        'layers': [
          {'id': 1, 'name': 'Layer 1'},
          {
            'id': 2,
            'name': 'Text',
            'fx': [
              {'on': true, 'spec': 'invert'},
            ],
            'live': {'kind': 'text', 'spec': 'text,0,0,${const HeldText(words: 'Hey', font: 'f', align: 0, letter: 0, line: 0, wrap: null, color: '#000000FF', dx: 0, dy: 0).dataHex}'},
          },
        ],
      },
    ], 0);
    expect((rows[0].fxCount, rows[0].liveKind), (0, null));
    expect((rows[1].fxCount, rows[1].liveKind, rows[1].liveTitle), (1, 'text', 'Hey'));
  });

  // ADR 0076: the handles of a Draft sit where a layer's Transform shows the figure.
  group('a Transform as geometry', () {
    FxTransform tf(String spec) => FxTransform.parse(spec)!;

    test('a point goes there and comes back', () {
      for (final spec in [
        'transform,12,8,3,-2,1000,1000,1571,0,0,none,plain,1000',
        'transform,19,17,0,0,2000,2000,349,0,0,h,plain,1000',
        'transform,0,0,5,5,500,1500,2000,250,-100,v,plain,1000',
      ]) {
        final t = tf(spec);
        final (x, y) = t.apply(7.25, -3.5);
        final (bx, by) = t.unapply(x, y);
        expect(bx, closeTo(7.25, 1e-9), reason: spec);
        expect(by, closeTo(-3.5, 1e-9), reason: spec);
      }
      // A quarter turn clockwise about (6, 4): a step right is shown as a step down.
      final q = tf('transform,12,8,0,0,1000,1000,1571,0,0,none,plain,1000');
      expect(q.applyVec(1, 0), (0.0, 1.0));
      expect(q.unapplyVec(1, 0), (0.0, -1.0), reason: 'a drag right is the figure moving up, in its own terms');
      expect(tf('transform,12,8,0,0,1000,1000,0,0,0,none,plain,1000').isIdentity, isTrue);
    });

    test('the corners are the ones the engine draws', () {
      // The same cases as `a_transform_goes_into_the_settings` in crates/engine/src/live.rs.
      List<double> fold(String spec, {bool points = false}) {
        final f = tf(spec).foldEnds(points ? 0 : 2, points ? 0 : 2, points ? 10 : 9, points ? 0 : 5, points: points);
        return [f.ax, f.ay, f.bx, f.by];
      }

      expect(fold('transform,0,0,3,-2,1000,1000,0,0,0,none,plain,1000'), [5, 0, 12, 3]);
      final turned = fold('transform,12,8,0,0,1000,1000,1571,0,0,none,plain,1000');
      expect([turned[0], turned[2]]..sort(), [4, 7]);
      expect([turned[1], turned[3]]..sort(), [0, 7]);
      final free = fold('transform,12,8,0,0,1000,1000,349,0,0,none,plain,1000');
      expect((free[0] + free[2], free[1] + free[3]), (11, 7), reason: 'the center stays');
      expect(fold('transform,12,8,0,0,2000,2000,0,0,0,none,plain,1000'), [-2, 0, 13, 7], reason: 'the cover doubles');
      expect(fold('transform,11,1,0,0,1000,1000,1571,0,0,none,plain,1000', points: true), [5, -5, 5, 5]);
    });

    test('the angle shown, and the own angle for a shown one', () {
      final q = tf('transform,12,8,0,0,1000,1000,1571,0,0,none,plain,1000');
      expect(q.shownRot(0), closeTo(1.571, 1e-9));
      expect(q.madeRot(1.571), closeTo(0, 1e-9));
      // A flip mirrors the figure's own turn; top to bottom is that, half way round.
      final h = tf('transform,12,8,0,0,1000,1000,500,0,0,h,plain,1000');
      expect(h.shownRot(0.2), closeTo(0.3, 1e-9));
      final v = tf('transform,12,8,0,0,1000,1000,0,0,0,v,plain,1000');
      expect(v.shownRot(0.2).abs(), closeTo(math.pi - 0.2, 1e-9));
      for (final t in [q, h, v, tf('transform,0,0,0,0,1000,2000,300,250,0,none,plain,1000')]) {
        final back = t.madeRot(t.shownRot(0.7));
        expect(math.sin(back - 0.7).abs(), lessThan(1e-9));
        expect(math.cos(back - 0.7), closeTo(1, 1e-9));
      }
      expect(h.mirrors, isTrue);
      expect(h.shownTurn(0.4), -0.4);
      expect(tf('transform,12,8,0,0,2000,2000,0,0,0,none,plain,1000').zoom, closeTo(2, 1e-9));
    });
  });
}
