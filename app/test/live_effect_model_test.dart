// The shell's read model of Live layers and Effects (ADR 0064): pure Dart, no engine.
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
}
