// The bundled emoji on the app's licenses page (About → Licenses): the SerenityOS emoji
// pictures (BSD-2-Clause, which asks that the copyright notice ship with them) and the Unicode
// CLDR emoji names (Unicode License v3). The texts are assets written by
// tools/emoji/build_emoji.py.
// l10n-ignore-file: project names are proper nouns; license texts are shown as written.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'emoji_library.dart';

bool _registered = false;

/// Add the emoji licenses to Flutter's [LicenseRegistry]. Idempotent; the assets are read only
/// when the licenses page is opened.
void registerEmojiLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    const dir = '${EmojiLibrary.assetDir}/licenses';
    for (final (name, file) in const [
      ('SerenityOS Emoji', 'SerenityOS-BSD-2-Clause.txt'),
      ('Unicode CLDR emoji names', 'Unicode-License-v3.txt'),
    ]) {
      try {
        yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('$dir/$file'));
      } catch (_) {
        // A build without the emoji assets simply lists no emoji license.
      }
    }
  });
}
