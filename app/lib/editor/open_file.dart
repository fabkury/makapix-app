// File → Open (CONTEXT.md "Open" vs "Import"): what the picker accepts, how a picked file is told
// apart, and the one refusal rule. Pure Dart so the rules are testable without the engine; the
// flow itself lives in editor_page.fileio.dart (`_open`, `_openMkpx`, `_openRaster`).
//
// Open brings a WHOLE file in as a new drawing, true to the source: an `.mkpx` with everything
// intact, a raster file at its own size with one frame per animation frame. It never crops or
// places (that is Import, into the current drawing), and it never scales without being told to: a
// raster that cannot be a drawing at its own size is offered as a smaller copy (ADR 0093).

import 'package:makapix_club/l10n/l10n.dart';

/// Raster formats Open accepts — the same set the Import picker offers.
const List<String> kOpenImageExtensions = ['png', 'gif', 'apng', 'webp', 'jpg', 'jpeg', 'bmp'];

/// Everything the Open picker lists: `.mkpx` first, then the raster formats.
const List<String> kOpenExtensions = ['mkpx', ...kOpenImageExtensions];

/// Still formats the engine does not read and a phone may (ADR 0100): the phone's decoder turns one
/// into a picture the engine takes. Listed by the file picker only where they are common in files.
const List<String> kPhoneImageExtensions = ['heic', 'heif', 'avif'];

/// The two `.mkpx` signatures (format spec §4.1 plain, §16 compact): `0x89 M K P X|Z 0D 0A 1A`.
/// The picked file is sniffed by these, never trusted by extension — Android pickers ignore the
/// filter and files get renamed — so a mislabeled document still Opens as a document and a
/// mislabeled image still Opens as an image.
bool isMkpxBytes(List<int> bytes) {
  if (bytes.length < 8) return false;
  return bytes[0] == 0x89 &&
      bytes[1] == 0x4D && // M
      bytes[2] == 0x4B && // K
      bytes[3] == 0x50 && // P
      (bytes[4] == 0x58 || bytes[4] == 0x5A) && // X plain · Z compact
      bytes[5] == 0x0D &&
      bytes[6] == 0x0A &&
      bytes[7] == 0x1A;
}

/// The drawing title for an opened file: the file name without its extension (any of the
/// accepted ones, case-insensitive). An unknown or missing extension leaves the name as is.
String titleFromFileName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return name;
  final ext = name.substring(dot + 1).toLowerCase();
  return kOpenExtensions.contains(ext) || kPhoneImageExtensions.contains(ext) ? name.substring(0, dot) : name;
}

/// The lowercased extension recorded as the imported format (provenance), or `image` when the
/// name carries none.
String importedFormatFromFileName(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 || dot == name.length - 1 ? 'image' : name.substring(dot + 1).toLowerCase();
}

/// The most frames a drawing has, and so the most a file may have (the engine's `MAX_FRAMES`).
const int kOpenMaxFrames = 1024;

/// Why a `w`×`h` raster cannot Open even as a smaller copy, as the message to show, or `null` when it
/// can: it is an animation larger than the decoder takes ([maxDim] on a side) or has too many frames.
/// A still over [maxDim] is not refused: the phone's decoder reduces it first (ADR 0100).
String? openRasterRefusal(String name, int w, int h, int frames, {required int maxDim}) {
  if (w < 1 || h < 1) return appL10n.openEmptyImage;
  if (frames > 1 && (w > maxDim || h > maxDim)) return appL10n.openOverMax(w, h, maxDim);
  return frames > kOpenMaxFrames ? appL10n.openTooLarge(name) : null;
}
