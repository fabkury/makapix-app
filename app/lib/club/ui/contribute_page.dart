import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../anim/animation_timeline.dart';
import '../publish/publish_draft.dart';
import '../state/edit_bridge.dart';
import '../state/live_impressions.dart';
import 'publish_page.dart';
import 'widgets/live_on_players.dart';

/// The Contribute page — a peer to the feeds (it sits left of Recommended in the swipe pager).
///
/// Two ways to add art to the Club, mirroring the website's Contribute page but without asking
/// which device you're on (this client is always a phone/tablet): draw it in the native Makapix
/// Editor, or upload an image file directly (skipping the editor). The editor hands `lib/club`
/// only bytes; a direct upload hands its file's bytes straight to the same publish flow.
///
/// Under the two options, in the space they leave, "Live on players" shows what players are
/// displaying right now ([LiveOnPlayers], messages/0021-live-impressions/).
class ContributePage extends ConsumerStatefulWidget {
  /// Whether this page is the one showing in the Club home's pager. "Live on players" asks
  /// the server only then.
  final bool active;

  const ContributePage({super.key, this.active = true});
  @override
  ConsumerState<ContributePage> createState() => _ContributePageState();
}

class _ContributePageState extends ConsumerState<ContributePage> {
  // Directly uploadable image formats — the four the server's vault accepts.
  static const List<String> _uploadFormats = ['png', 'gif', 'webp', 'bmp'];
  bool _picking = false;

  // "Live on players" shows as many rows as fit under the two options without making the
  // page scroll. The options' height depends on the language and the text size, so it is
  // measured after each layout; three rows show even where that makes the page scroll.
  static const double _padTop = 24, _padBottom = 24;
  static const int _minLiveRows = 3;
  final _optionsKey = GlobalKey();
  int _liveRows = _minLiveRows;

  void _fitLiveRows(double viewportHeight) {
    final box = _optionsKey.currentContext?.findRenderObject();
    if (!mounted || box is! RenderBox || !box.hasSize || !viewportHeight.isFinite) return;
    final free =
        viewportHeight - _padTop - _padBottom - box.size.height - LiveOnPlayers.headerHeight;
    final rows =
        (free / LiveOnPlayers.rowHeight).floor().clamp(_minLiveRows, kLiveImpressionsLimit);
    if (rows != _liveRows) setState(() => _liveRows = rows);
  }

  void _openEditor() => ref.read(openEditorProvider.notifier).state++;

  // Pick an image file, read its dimensions/frame count locally (no engine), and hand it to the
  // same publish flow the editor uses. Conformance (size, format, byte cap) is judged there.
  Future<void> _uploadFile() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _uploadFormats,
        withData: true, // populate `bytes` on every platform (files are ≤ a few MB)
      );
      if (res == null || res.files.isEmpty) return;
      final f = res.files.single;
      final bytes = f.bytes;
      if (bytes == null) {
        if (mounted) _snack(context.l10n.contributeReadError);
        return;
      }
      // Decode just enough to size the artwork for the conformance check. `instantiateImageCodec`
      // handles PNG/GIF/WebP/BMP and reports the frame count for animated files.
      final ui.Codec codec;
      try {
        codec = await ui.instantiateImageCodec(bytes);
      } catch (_) {
        if (mounted) _snack(context.l10n.contributeNotImage);
        return;
      }
      final frame = await codec.getNextFrame();
      // For animated files, walk the remaining frames to sum the loop duration (shown
      // on the publish sheet, same clamp rules feeds play by). Best-effort metadata.
      int? totalDurationMs;
      if (codec.frameCount > 1) {
        try {
          final delays = <int>[frame.duration.inMilliseconds];
          for (var i = 1; i < codec.frameCount; i++) {
            final fi = await codec.getNextFrame();
            delays.add(fi.duration.inMilliseconds);
            fi.image.dispose(); // only the first frame's image is kept (for sizing)
          }
          totalDurationMs = AnimationTimeline.computeTotalDurationMs(delays);
        } catch (_) {/* metadata only — never blocks the upload */}
      }
      final draft = PublishDraft(
        bytes: bytes,
        format: _formatOf(f.extension, bytes),
        filename: f.name,
        width: frame.image.width,
        height: frame.image.height,
        frameCount: codec.frameCount,
        totalDurationMs: totalDurationMs,
      );
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PublishPage(draft: draft)));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  // Prefer the picked file's extension; fall back to sniffing the magic bytes.
  String _formatOf(String? ext, Uint8List bytes) {
    final e = ext?.toLowerCase();
    if (e != null && _uploadFormats.contains(e)) return e;
    return _sniffFormat(bytes) ?? 'png';
  }

  String? _sniffFormat(Uint8List b) {
    bool at(int i, List<int> sig) =>
        b.length >= i + sig.length && [for (var k = 0; k < sig.length; k++) b[i + k] == sig[k]].every((v) => v);
    if (at(0, [0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (at(0, [0x47, 0x49, 0x46])) return 'gif'; // "GIF"
    if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) return 'webp'; // RIFF….WEBP
    if (at(0, [0x42, 0x4D])) return 'bmp'; // "BM"
    return null;
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return LayoutBuilder(builder: (context, constraints) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _fitLiveRows(constraints.maxHeight));
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, _padTop, 20, _padBottom),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    key: _optionsKey,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _options(cs, l10n),
                  ),
                  LiveOnPlayers(active: widget.active, maxRows: _liveRows),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }

  List<Widget> _options(ColorScheme cs, AppLocalizations l10n) => [
                Text(l10n.contribute,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(l10n.contributeTagline,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, color: Colors.white54)),
                const SizedBox(height: 28),
                _OptionCard(
                  icon: Icons.brush_outlined,
                  accent: cs.primary,
                  title: 'Makapix Editor', // l10n-ignore: product name
                  description: l10n.contributeEditorBody,
                  onTap: _openEditor,
                ),
                const SizedBox(height: 16),
                _OptionCard(
                  icon: Icons.upload_file_outlined,
                  accent: cs.primary,
                  title: l10n.contributeUploadTitle,
                  description: l10n.contributeUploadBody,
                  onTap: _uploadFile,
                  busy: _picking,
                ),
      ];
}

/// A large, tappable contribute option: icon + title + one-line pitch.
class _OptionCard extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String description;
  final VoidCallback onTap;
  final bool busy;
  const _OptionCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.description,
    required this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF15171A),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF2A2D31)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: busy
                    ? Center(
                        child: SizedBox(
                            height: 24, width: 24, child: CircularProgressIndicator(strokeWidth: 2, color: accent)))
                    : Icon(icon, size: 40, color: accent),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(description, style: const TextStyle(fontSize: 13, color: Colors.white54, height: 1.3)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: Colors.white30),
            ],
          ),
        ),
      ),
    );
  }
}
