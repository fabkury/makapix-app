// What a History step says under its name (ADR 0069): the engine's detail parts in words.
// No engine: the parts are written here as the engine writes them
// (crates/engine/tests/history_detail.rs pins that side).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/history/history_detail.dart';
import 'package:makapix_club/editor/history/history_model.dart';
import 'package:makapix_club/l10n/l10n.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  String say(List<String> parts) => historyDetailText(en, [parts]);

  test('keywords read as the control that does it', () {
    expect(say(['k:h']), 'Horizontal');
    expect(say(['k:v', 'k:frame']), 'Vertical · Frame');
    expect(say(['k:all']), 'Select all');
    expect(say(['k:hide']), 'Hide');
  });

  test('values carry their unit', () {
    expect(say(['deg:90']), '90°');
    expect(say(['ms:120']), '120 ms');
    expect(say(['ms:62.5']), '62.5 ms');
    expect(say(['k:expand', 'px:3']), 'Expand · 3 px');
    expect(say(['k:opacity', 'n:128']), 'Opacity · 128');
    expect(say(['pct:50', 'frames:4']), '50% · 4 frames');
    expect(say(['layers:2']), '2 layers');
    expect(say(['xy:4,-2']), '+4, −2');
    expect(say(['xy:0,7']), '0, +7');
    expect(say(['scale:1500,1500']), '150%');
    expect(say(['scale:2000,500']), '200% × 50%');
    expect(say(['size2:64x64,128x96']), '64×64 → 128×96');
  });

  test('the adjustments read as their sliders do, and leave out what was not moved', () {
    expect(say(['hsv:20,-0.1,0']), 'H +20 · S −0.10');
    expect(say(['bc:-12,1.25']), 'B −12 · C +25');
    expect(say(['bc:0,0.9']), 'C −10');
    expect(say(['levels:10,1200,240']), '10 / 1.20 / 240');
  });

  test('blend modes and effects use their own names', () {
    expect(say(['blend:Multiply']), en.blendMultiply);
    expect(say(['k:add', 'fx:shadow']), '${en.fxAdd} · ${en.fxNameShadow}');
  });

  test('colors are swatches', () {
    final pieces = historyDetailPieces(en, [
      ['c:#FF000080', 'px:2'],
    ]);
    expect(pieces.first.color, const Color(0x80FF0000));
    expect(say(['c2:#FF0000FF,#00FF00FF']), '■ → ■');
  });

  test('what is not understood is left out, never shown raw', () {
    expect(say(['k:not_a_keyword']), '');
    expect(say(['future:1', 'k:h']), 'Horizontal');
    expect(say(['deg']), '');
    expect(say(['c:#12']), '');
    expect(say(['xy:1']), '');
    expect(say(['text:']), '');
  });

  test('a stroke reads as its swatch, its size, and what is off the default', () {
    expect(say(['c:#FF0000FF', 'px:3']), '■ · 3 px');
    expect(say(['c:#FF0000FF', 'px:3', 'kv:intensity,120']), '■ · 3 px · Intensity 120');
    expect(say(['px:4', 'k:square', 'k:frame']), '4 px · Square · Frame');
    expect(say(['c:#0000FFFF', 'kv:threshold,12', 'k:all_layers', 'k:not_contiguous']),
        '■ · Threshold 12 · All layers · Not contiguous');
    expect(say(['k:radial', 'cs:#FF0000FF,#00FF00FF,#0000FFFF']), 'Radial · ■■■');
    expect(say(['c:#FF0000FF', 'k:fill']), '■ · Fill');
    expect(say(['kv:not_a_name,3']), '');
  });

  test('a run of strokes is summed up parameter by parameter', () {
    String run(String code, List<List<String>> d) => historyDetailText(en, d, code: code);
    expect(
        run('brush', [
          ['c:#FF0000FF', 'px:3'],
          ['c:#00FF00FF', 'px:5'],
          ['c:#FF0000FF', 'px:4', 'k:square'],
        ]),
        '■■ · 3–5 px · Square');
    expect(
        run('airbrush', [
          ['c:#FF0000FF', 'px:3', 'kv:intensity,120'],
          ['c:#FF0000FF', 'px:3', 'kv:intensity,80'],
        ]),
        '■ · 3 px · Intensity 80–120');
    final many = [
      for (var i = 0; i < 9; i++) ['c:#0000${(i * 16 + 15).toRadixString(16).padLeft(2, '0')}FF', 'px:1'],
    ];
    expect(run('pencil', many), '${'■' * kHistoryMaxSwatches}… · 1 px');
    // One shared detail is shown as it is, and a run of commands keeps the list.
    expect(run('brush', [['c:#FF0000FF', 'px:3']]), '■ · 3 px');
    expect(run('flip', [['k:h'], ['k:v']]), 'Horizontal, Vertical');
  });

  test('several details are a list', () {
    expect(
        historyDetailText(en, [
          ['k:h'],
          ['k:v'],
        ]),
        'Horizontal, Vertical');
  });

  test('every keyword has words in every language', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      for (final k in historyDetailKeywords) {
        final s = historyDetailText(l, [
          ['k:$k'],
        ]);
        expect(s.trim(), isNotEmpty, reason: '$locale $k');
        expect(s.contains('\n'), isFalse, reason: '$locale $k');
        expect(s.contains('…'), isFalse, reason: '$locale $k: a step is done, not a menu item');
      }
      for (final k in historyDetailNamed) {
        expect(historyDetailText(l, [['kv:$k,5']]).trim(), endsWith(' 5'), reason: '$locale $k');
      }
      expect(l.historyFrames(3).trim(), isNotEmpty, reason: '$locale');
      expect(l.historyLayers(3).trim(), isNotEmpty, reason: '$locale');
    }
  });

  group('the run summary', () {
    const steps = [
      HistoryStep('flip', 1, ['k:h']),
      HistoryStep('flip', 1, ['k:v']),
      HistoryStep('flip', 1),
      HistoryStep('flip', 1, ['k:h']),
    ];

    test('distinct details, newest first, steps without one left out', () {
      expect(historyDetails(steps, 0, 3), [
        ['k:h'],
        ['k:v'],
      ]);
      expect(historyDetails(steps, 2, 2), isEmpty);
    });

    test('rows carry it: the header the summary, each child its own', () {
      final rows = historyRows(const HistoryList(4, steps), {0});
      expect(rows[0].details.length, 2);
      expect(rows[1].details, [
        ['k:h'],
      ]);
      expect(rows[2].details, isEmpty);
    });
  });

  test('the engine list parses with and without details', () {
    final h = HistoryList.parse('{"pos":2,"steps":[["brush",2],["flip",2,["k:h","k:frame"]]]}');
    expect(h.steps[0].detail, isEmpty);
    expect(h.steps[1].detail, ['k:h', 'k:frame']);
  });

  test('a note is one DSL statement on one line', () {
    expect(historyNoteDsl('Hi; you\nthere  '), 'StepNote(Hi, you there)');
    expect(historyNoteDsl('x' * 100).length, 'StepNote()'.length + 60);
  });
}
