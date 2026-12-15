import 'package:flutter_test/flutter_test.dart';
import 'package:makapix_club/editor/persistence/autosave_controller.dart';
import 'package:makapix_club/engine_ffi.dart';

/// The snapshot path against the real engine (ADR 0092).
void main() {
  test('saves the document as of the call, byte for byte, even past dispose', () async {
    final e = Engine(64, 64);
    e.run('FillNoise(1)\nAddFrame()\nFillNoise(2)\nSelectAll()');
    const meta = {'k': 'v'};
    final want = e.saveWithMeta(meta);
    final saving = e.saveInBackground(meta, AutosaveController.fnv1a64);
    e.run('FillNoise(3)'); // drawn while the save is encoded
    expect(e.saveWithMeta(meta), isNot(want));
    e.dispose();
    final (bytes, hash) = await saving;
    expect(bytes, want);
    expect(hash, AutosaveController.fnv1a64(want));
  });
}
