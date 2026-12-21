// Stills the engine cannot take, prepared by the phone's decoder (ADR 0100).
//
// The engine's decoder reads PNG, GIF, APNG, WebP, JPEG and BMP, up to `Engine.maxDim` on a side.
// A camera photo is often larger, and often HEIC. Such a still is decoded here with Flutter, at a
// reduced size when it is too big, and handed to the engine as a PNG. Everything the engine can
// read goes to it untouched, and so does every animation: this file never sees those.
//
// The rules are pure Dart so they are testable without the engine or a device; only
// [prepareStill] touches the decoder.
import 'dart:typed_data';
import 'dart:ui' as ui;

/// The longest side Import reduces a too-large still to (ADR 0100, the user's choice over 4096): a
/// quarter of the memory, and still four times a 512 canvas on each side.
const int kImportReduceTo = 2048;

/// Whether the engine's decoder reads a file that starts with [b], told by its signature and never
/// by its name (the same formats as `crates/codec`'s `image` features).
bool engineReadsImage(List<int> b) {
  bool at(int offset, List<int> sig) {
    if (b.length < offset + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[offset + i] != sig[i]) return false;
    }
    return true;
  }

  return at(0, const [0x89, 0x50, 0x4E, 0x47]) || // PNG, APNG
      at(0, const [0x47, 0x49, 0x46, 0x38]) || // GIF
      at(0, const [0xFF, 0xD8, 0xFF]) || // JPEG
      at(0, const [0x42, 0x4D]) || // BMP
      (at(0, const [0x52, 0x49, 0x46, 0x46]) && at(8, const [0x57, 0x45, 0x42, 0x50])); // WebP
}

/// What is to be done with a picture before the engine gets it.
enum PictureFit {
  /// The engine takes it as it is.
  asIs,

  /// A still the engine cannot take: [prepareStill] makes one it can.
  prepare,

  /// An animation with a side over the limit. Animations are not prepared.
  refuseTooLarge,

  /// An animation in a format the engine does not read.
  refuseUnreadable,
}

/// The rule of ADR 0100 for a [w]×[h] picture of [frames] frames. [engineReads] is
/// [engineReadsImage] of its bytes; [maxDim] is the longest side the engine's decoder takes.
PictureFit pictureFit(
    {required int w, required int h, required int frames, required bool engineReads, required int maxDim}) {
  final tooBig = w > maxDim || h > maxDim;
  if (!tooBig && engineReads) return PictureFit.asIs;
  if (frames <= 1) return PictureFit.prepare;
  return tooBig ? PictureFit.refuseTooLarge : PictureFit.refuseUnreadable;
}

/// [w]×[h] with its longest side brought down to [maxSide], proportions kept and no side under one
/// pixel. A size already within [maxSide] is returned as it is.
({int w, int h}) reducedSize(int w, int h, int maxSide) {
  final longest = w > h ? w : h;
  if (longest <= maxSide) return (w: w, h: h);
  int scaled(int side) {
    final s = (side * maxSide / longest).round();
    return s < 1 ? 1 : (s > maxSide ? maxSide : s);
  }

  return (w: scaled(w), h: scaled(h));
}

/// A still as the engine will be given it: PNG [bytes] of a [w]×[h] picture.
class PreparedPicture {
  final Uint8List bytes;
  final int w, h;
  const PreparedPicture(this.bytes, this.w, this.h);
}

/// Decodes the still in [bytes] with the platform's decoder, no larger than [maxSide] on its longest
/// side, and encodes it as a PNG. Null when this device does not read the format.
///
/// The decoder turns a photo the right way up and scales it smoothly. PNG keeps any transparency
/// and is a format the engine is sure to read.
Future<PreparedPicture?> prepareStill(Uint8List bytes, {required int maxSide}) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    // The decoder is told the size as it sees the picture, so the reduction keeps the proportions
    // whichever way up the file stores it.
    codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
      final r = reducedSize(w, h, maxSide);
      return ui.TargetImageSize(width: r.w, height: r.h);
    });
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return null;
    return PreparedPicture(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes), image.width, image.height);
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// Whether [pickedName] is a number the picker made up and not the picture's name: Android's photo
/// picker hands over the picture's id in the media store (`169291.jpg`, seen on a Pixel 2026-12-21).
bool isMadeUpPhotoName(String pickedName) {
  final dot = pickedName.lastIndexOf('.');
  final stem = dot <= 0 ? pickedName : pickedName.substring(0, dot);
  return RegExp(r'^\d+$').hasMatch(stem);
}

/// The name a picture from the phone's photos goes by where the picker made one up (iOS hands over
/// `image_<uuid>_<time>.jpg`, Android a bare number): [label] with the extension of [pickedName], so the format is still told.
String photoNameFor(String pickedName, String label) {
  final dot = pickedName.lastIndexOf('.');
  return dot <= 0 || dot == pickedName.length - 1 ? label : '$label${pickedName.substring(dot).toLowerCase()}';
}
