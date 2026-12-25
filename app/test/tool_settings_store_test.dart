// The fail-soft reader of the remembered tool settings (ADR 0068): stored text is untrusted,
// so nothing in it may throw or put a value the editor does not accept into a tool.
import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/tool_settings_store.dart';

void main() {
  test('damaged or foreign text reads as empty', () {
    for (final raw in [null, '', 'not json', '[1,2]', '42', '"x"', '{"a":']) {
      expect(ToolSettingsReader.parse(raw).isEmpty, isTrue, reason: '$raw');
    }
  });

  test('a round trip keeps every kind of value', () {
    final r = ToolSettingsReader.parse(encodeToolSettings({
      'on': true,
      'n': 7,
      'x': 1.5,
      'kind': 'Ellipse',
      'color': '#FF0000FF',
      'sizes': {'Brush': 12, 'Eraser': 3},
      'set': ['Pencil', 'Brush'],
    }));
    expect(r.boolean('on', false), isTrue);
    expect(r.integer('n', 1, 1, 255), 7);
    expect(r.number('x', 1, 0, 2), 1.5);
    expect(r.oneOf('kind', 'Rectangle', const ['Rectangle', 'Ellipse']), 'Ellipse');
    expect(r.text('color'), '#FF0000FF');
    expect(r.text('n'), isNull, reason: 'not a string');
    expect(r.text('absent'), isNull);
    expect(r.intMap('sizes', (_) => true, 1, 255), {'Brush': 12, 'Eraser': 3});
    expect(r.stringSet('set', (_) => true), {'Pencil', 'Brush'});
  });

  test('missing keys and wrong types keep the fallback', () {
    final r = ToolSettingsReader.parse('{"on":"yes","n":"7","x":true,"kind":3,"sizes":[1],"set":{}}');
    expect(r.boolean('on', true), isTrue);
    expect(r.boolean('absent', false), isFalse);
    expect(r.integer('n', 4, 1, 255), 4);
    expect(r.number('x', 0.5, 0, 2), 0.5);
    expect(r.oneOf('kind', 'Rectangle', const ['Rectangle']), 'Rectangle');
    expect(r.intMap('sizes', (_) => true, 1, 255), isNull);
    expect(r.stringSet('set', (_) => true), isNull);
  });

  test('values are clamped and unknown names dropped', () {
    final r = ToolSettingsReader.parse(
        '{"n":9000,"m":-3,"whole":3.0,"frac":3.5,"x":99,"kind":"Hexagon",'
        '"sizes":{"Brush":900,"Gone":4,"Eraser":"big"},"set":["Pencil","Gone",5]}');
    expect(r.integer('n', 1, 1, 255), 255);
    expect(r.integer('m', 1, 1, 255), 1);
    expect(r.integer('whole', 1, 1, 255), 3);
    expect(r.integer('frac', 1, 1, 255), 1, reason: 'a fraction is not an integer setting');
    expect(r.number('x', 1, 0, 2), 2);
    expect(r.oneOf('kind', 'Rectangle', const ['Rectangle', 'Ellipse']), 'Rectangle');
    bool known(String t) => t != 'Gone';
    expect(r.intMap('sizes', known, 1, 255), {'Brush': 255});
    expect(r.stringSet('set', known), {'Pencil'});
  });
}
