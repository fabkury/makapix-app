// A one-time copy of every drawing, made by a build with Live layers switched on before it
// touches any of them (ADR 0065; docs/live-layers/DESIGN.md "Working rules").
//
// Such a build writes `.mkpx` v11, which a store build refuses, so the drawings a phone held
// before it was installed are copied aside first: to the app's own folder on shared storage
// (`Android/data/club.makapix.app/files/pre-live-backup/`), where `adb pull` can reach them.
// The app's private folder cannot be read from outside a release build.
//
// The editor waits on this before it loads or saves a drawing, and a copy that fails leaves
// the editor without persistence rather than let it write. Android only: a desktop build's
// drawings are already ordinary files. Unreleased scaffolding: it goes away with the switch.
// l10n-ignore-file: file names and a marker file nobody reads on screen
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kDone = 'editor.preLiveBackup_v1';
const _kFiles = ['doc.mkpx', 'doc.mkpx.bak', 'meta.json'];

Future<bool>? _once;

/// Whether the drawings may be touched: the copy exists (made now or on an earlier launch),
/// or there is nothing to copy, or this is not a phone. One run per process.
Future<bool> preLiveBackup() {
  // Off a phone there is nothing to do, and nothing is remembered: a future kept from one
  // widget test's zone would never complete in the next.
  if (!Platform.isAndroid) return Future.value(true);
  return _once ??= _run();
}

Future<bool> _run() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_kDone) == true) return true;
    final support = await getApplicationSupportDirectory();
    final src = Directory(p.join(support.path, 'drawings'));
    final ext = await getExternalStorageDirectory();
    if (ext == null) return false;
    final dst = Directory(p.join(ext.path, 'pre-live-backup'));
    var copied = 0, drawings = 0;
    if (await src.exists()) {
      await for (final d in src.list()) {
        if (d is! Directory) continue;
        drawings++;
        final out = Directory(p.join(dst.path, p.basename(d.path)));
        await out.create(recursive: true);
        for (final name in _kFiles) {
          final f = File(p.join(d.path, name));
          if (!await f.exists()) continue;
          final to = await f.copy(p.join(out.path, name));
          if (await to.length() != await f.length()) return false;
          copied++;
        }
      }
    }
    await dst.create(recursive: true);
    await File(p.join(dst.path, 'BACKUP_COMPLETE.txt'))
        .writeAsString('drawings=$drawings files=$copied at=${DateTime.now().toIso8601String()}\n', flush: true);
    await prefs.setBool(_kDone, true);
    debugPrint('pre-Live backup: $drawings drawings, $copied files -> ${dst.path}');
    return true;
  } catch (e) {
    debugPrint('pre-Live backup failed: $e');
    return false;
  }
}
