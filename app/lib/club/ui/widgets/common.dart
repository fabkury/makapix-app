import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../../anim/frame_cache.dart';
import '../../cache/artwork_cache.dart';
import '../../config/club_config.dart';
import '../../state/animation_settings.dart';
import 'pixel_scaled_image.dart';
import 'synced_pixel_art_image.dart';

/// Backdrop painted behind letterboxed/pillarboxed artwork (grid tiles, thumbnails),
/// so the square display area reads as a frame around non-square art.
const Color kArtworkBackdrop = Color(0xFF15171A);

/// Compact count for stat rows, e.g. 999 → "999", 12345 → "12.3k", 3400000 → "3.4M".
/// Other languages use their own compact notation (Japanese "1.2万"). German has none below a
/// million, where the count is grouped instead ("78.901", never "78901").
String compactCount(int n) {
  final locale = appL10n.localeName;
  if (locale != 'en') {
    final compact = NumberFormat.compact(locale: locale).format(n);
    final bare = RegExp(r'^\d{5,}$').hasMatch(compact);
    return bare ? NumberFormat.decimalPattern(locale).format(n) : compact;
  }
  if (n < 1000) return '$n';
  // 999500+ rounds to "1000k" in the k branch — hand it to M ("1M") instead.
  final (v, suffix) = n < 999500 ? (n / 1000.0, 'k') : (n / 1000000.0, 'M');
  final txt = v >= 99.95
      ? v.round().toString()
      : v.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  return '$txt$suffix';
}

/// A device type's name in the statistics: the known ones are translated; a new device the
/// server starts reporting is shown capitalized as the server sent it.
String statsBucketLabel(String key) => _knownOrCapitalized(key, appL10n.statsDevice(key));

/// A view type's name ("view", "impression", and the older "intentional", "listing", …),
/// translated; an unknown type is shown capitalized as the server sent it.
String statsViewTypeLabel(String key) => _knownOrCapitalized(key, appL10n.statsViewType(key));

String _knownOrCapitalized(String key, String label) {
  if (label != key || key.isEmpty) return label;
  return key[0].toUpperCase() + key.substring(1);
}

/// A compact count for the statistics pages: "12.3K" in English, the language's own compact
/// notation elsewhere.
String statsCount(int n) {
  if (appL10n.localeName != 'en') return compactCount(n);
  if (n < 1000) return '$n';
  if (n < 1000000) return '${(n / 1000).toStringAsFixed(n < 10000 ? 1 : 0)}K';
  return '${(n / 1000000).toStringAsFixed(1)}M';
}

/// Frame count and canvas size in the website's compact notation,
/// frames × (width×height): "8 × (64×64)"; a still image reads "1 × (64×64)".
/// Digits and signs only, so it is the same in every language.
String formatFramesAndSize({required int frameCount, required int width, required int height}) =>
    '${frameCount < 1 ? 1 : frameCount} × ($width×$height)';

/// An animation's length in seconds, rounded to 3 significant digits with trailing zeros
/// dropped, as the website shows it (messages/0019-post-duration): 1250 → "1.25 s",
/// 2000 → "2 s", 12345 → "12.3 s", 1234567 → "1230 s". The language's decimal separator.
String formatDurationSeconds(int ms) {
  final l10n = appL10n;
  // JavaScript's Number((ms / 1000).toPrecision(3)), the website's formula.
  final seconds = double.parse((ms / 1000).toStringAsPrecision(3));
  return l10n.artworkDurationSeconds(NumberFormat('0.####', l10n.localeName).format(seconds));
}

/// File size in the nearest of bytes/KiB/MiB, e.g. 512 → "512 bytes",
/// 38214 → "37.3 KiB", 5452595 → "5.2 MiB".
String formatFileSize(int bytes) {
  final l10n = appL10n;
  if (bytes < 1024) return l10n.fileSizeBytes(bytes);
  // KiB / MiB are unit symbols, the same in every language.
  final (v, unit) = bytes < 1024 * 1024
      ? (bytes / 1024.0, 'KiB') // l10n-ignore: unit symbol
      : (bytes / (1024.0 * 1024.0), 'MiB'); // l10n-ignore: unit symbol
  // One decimal at most, with the language's decimal separator ("37.3" / "37,3"). A no-break
  // space keeps the number and its unit on one line.
  return '${NumberFormat('0.#', l10n.localeName).format(v)}\u00A0$unit';
}

/// Compact relative time, e.g. "3h", "2d".
String timeAgo(DateTime? t) {
  if (t == null) return '';
  final l10n = appL10n;
  final d = DateTime.now().toUtc().difference(t.toUtc());
  if (d.inSeconds < 60) return l10n.timeAgoNow;
  if (d.inMinutes < 60) return l10n.timeAgoMinutes(d.inMinutes);
  if (d.inHours < 24) return l10n.timeAgoHours(d.inHours);
  if (d.inDays < 7) return l10n.timeAgoDays(d.inDays);
  if (d.inDays < 30) return l10n.timeAgoWeeks((d.inDays / 7).floor());
  if (d.inDays < 365) return l10n.timeAgoMonths((d.inDays / 30).floor());
  return l10n.timeAgoYears((d.inDays / 365).floor());
}

/// When an artwork was last shown on a member's screen, for the Displayed on list: "today",
/// "yesterday", "5 days ago". [day] is a UTC calendar day and is compared with today's UTC
/// day; nothing finer is ever derived or shown (a time of day would reveal when someone's
/// player is running — server rule, `messages/0009-impression-list/`).
String shownDayLabel(DateTime? day, {DateTime? now}) {
  if (day == null) return '';
  final l10n = appL10n;
  final n = (now ?? DateTime.now()).toUtc();
  final days = DateTime.utc(n.year, n.month, n.day)
      .difference(DateTime.utc(day.year, day.month, day.day))
      .inDays;
  // A day ahead of ours (clock skew) still reads as today.
  if (days <= 0) return l10n.displayedOnToday;
  if (days == 1) return l10n.displayedOnYesterday;
  return l10n.displayedOnDaysAgo(days);
}

/// An error message whose lines after the first are the server's own text
/// (`ClubError.describe`): the first line in [style], the rest smaller and muted.
/// A single-line message is a plain [Text].
class ClubMessageText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  const ClubMessageText(this.text, {super.key, this.style, this.textAlign});

  @override
  Widget build(BuildContext context) {
    final cut = text.indexOf('\n');
    if (cut < 0) return Text(text, style: style, textAlign: textAlign);
    final base = DefaultTextStyle.of(context).style.merge(style);
    final color = base.color ?? Colors.white;
    return Text.rich(
      TextSpan(text: text.substring(0, cut), children: [
        TextSpan(
          text: text.substring(cut),
          style: TextStyle(
            fontSize: (base.fontSize ?? 14) * 0.85,
            color: color.withValues(alpha: color.a * 0.7),
          ),
        ),
      ]),
      style: style,
      textAlign: textAlign,
    );
  }
}

class ClubErrorRetry extends StatelessWidget {
  final String message;
  final Future<void> Function() onRetry;
  const ClubErrorRetry({super.key, required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off, size: 40, color: Colors.white30),
            const SizedBox(height: 12),
            ClubMessageText(message,
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: Text(context.l10n.commonRetry)),
          ]),
        ),
      );
}

class ClubEmpty extends StatelessWidget {
  final String message;
  final IconData icon;
  const ClubEmpty({super.key, required this.message, this.icon = Icons.inbox_outlined});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 40, color: Colors.white24),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38)),
          ]),
        ),
      );
}

class SignInPrompt extends StatelessWidget {
  final String message;
  final VoidCallback onSignIn;
  const SignInPrompt({super.key, required this.message, required this.onSignIn});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline, size: 40, color: Colors.white30),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
            const SizedBox(height: 12),
            FilledButton(onPressed: onSignIn, child: Text(context.l10n.commonSignIn)),
          ]),
        ),
      );
}

/// Pixel-art image with graceful loading/error, scaled by the Club's rule
/// ([pixelArtFilterFor]): nearest neighbor, except bilinear when drawn smaller than its file.
///
/// Static artworks (`frameCount <= 1`, the default) render through today's
/// CachedNetworkImage path, untouched. Call sites that pass a `Post`'s
/// `frameCount`/`width`/`height` opt animated artworks into clock-synchronized playback
/// (`SyncedPixelArtImage`) — unless the post's estimated decoded size is over the
/// per-post cap (or dimensions are unknown), in which case it takes the unsynced
/// fallback seam. The server's frame_count/width/height are routing hints only; the
/// decoder re-verifies against the actual file.
class PixelArtImage extends ConsumerWidget {
  final String url;
  final BoxFit fit;

  /// Which part of a cropped artwork shows (a profile banner's vertical focus).
  final Alignment alignment;

  /// Server-reported frame count (`Post.frameCount`); 1 = static.
  final int frameCount;

  /// Artwork pixel dimensions, for the pre-decode size check. 0 = unknown.
  final int width;
  final int height;

  /// Detail-page override: play even when autoplay/reduce-motion says frozen.
  final bool forcePlay;

  const PixelArtImage({
    super.key,
    required this.url,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.frameCount = 1,
    this.width = 0,
    this.height = 0,
    this.forcePlay = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (url.isEmpty) {
      return const ColoredBox(
        color: kArtworkBackdrop,
        child: Center(child: Icon(Icons.image_not_supported, color: Colors.white24)),
      );
    }
    if (frameCount <= 1) return cachedNetworkArtImage(url, fit, alignment: alignment);
    if (width <= 0 ||
        height <= 0 ||
        !AnimationFrameCache.underPerPostCap(width: width, height: height, frameCount: frameCount)) {
      return buildUnsyncedAnimatedFallback(url, fit, alignment: alignment);
    }
    final autoplay = ref.watch(animationAutoplayProvider);
    final playing = forcePlay || (autoplay && !MediaQuery.disableAnimationsOf(context));
    return SyncedPixelArtImage(url: url, fit: fit, alignment: alignment, playing: playing);
  }
}

/// A small circular avatar from a URL, falling back to the handle's initial. Avatars are
/// pixel art like any artwork: enlarged with nearest neighbor, smoothed only when drawn
/// smaller than the file ([PixelScaledImage]).
class HandleAvatar extends StatelessWidget {
  final String? url;
  final String handle;
  final double radius;
  const HandleAvatar({super.key, required this.url, required this.handle, this.radius = 16});
  @override
  Widget build(BuildContext context) {
    final has = url != null && url!.isNotEmpty;
    final initial =
        Text(handle.isNotEmpty ? handle[0].toUpperCase() : '?', style: TextStyle(fontSize: radius));
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFF2A2D31),
      child: has
          ? PixelCircleImage(
              image:
                  CachedNetworkImageProvider(resolveClubUrl(url!), cacheManager: avatarImageCache),
              radius: radius,
              fallback: initial,
            )
          : initial,
    );
  }
}
