// Shared form-factor policy for both pillars (editor + Club). This is the single source of truth
// for breakpoints and width caps — nothing else in the app may hardcode a tablet/landscape rule.
import 'package:flutter/material.dart';

/// A viewport whose shortest side reaches this is "tablet-ish" (iPad, wide desktop window):
/// scaled-up chrome, scaled profile header.
const double kTabletBreakpoint = 600;

/// The artwork detail page goes two-pane (stage left, info/comments right) at/above this width.
const double kWideDetailBreakpoint = 840;

/// Centered max width for list/form surfaces (publish, settings, notifications, account, …).
const double kContentMaxWidth = 640;

/// Max width for modal bottom sheets (they center within wider viewports).
const double kSheetMaxWidth = 640;

bool isTabletSize(Size size) => size.shortestSide >= kTabletBreakpoint;

/// The editor switches to its landscape arrangement whenever the viewport is wider than tall —
/// a pure function of size (not device orientation), so desktop resizes and iPad Split View
/// behave identically to a physical rotation.
bool editorUsesLandscape(Size size) => size.width > size.height;

bool isTabletish(BuildContext context) => isTabletSize(MediaQuery.sizeOf(context));

/// Centers [child] and caps its width — the standard treatment for list/form surfaces that would
/// otherwise stretch edge-to-edge on tablets. Full-bleed surfaces (feed grids) don't use this.
class CenteredContent extends StatelessWidget {
  const CenteredContent({super.key, this.maxWidth = kContentMaxWidth, required this.child});

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
    );
  }
}

/// The app-wide replacement for [showModalBottomSheet]: identical behavior on phones, width-capped
/// (and therefore centered) on wider viewports. Every sheet in the app goes through here.
///
/// [barrierHole] opens a window in the sheet's barrier: inside the rectangle it returns (in the
/// coordinates of the navigator's overlay; null for no window) the scrim is not painted and
/// touches reach the page below, instead of closing the sheet. A tap anywhere else outside the
/// sheet still closes it. It is asked again whenever the window is resized.
///
/// [barrierColor] replaces the scrim's color; a transparent one leaves the page behind the
/// sheet at full brightness (the History list, whose preview is the canvas above it).
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool showDragHandle = false,
  Color? backgroundColor,
  Color? barrierColor,
  Rect? Function()? barrierHole,
}) {
  if (barrierHole != null) {
    // What showModalBottomSheet does, with the one route subclass that cuts the barrier.
    final navigator = Navigator.of(context);
    final localizations = MaterialLocalizations.of(context);
    return navigator.push(_HoledSheetRoute<T>(
      hole: barrierHole,
      builder: builder,
      capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
      isScrollControlled: isScrollControlled,
      barrierLabel: localizations.scrimLabel,
      barrierOnTapHint: localizations.scrimOnTapHint(localizations.bottomSheetLabel),
      backgroundColor: backgroundColor,
      constraints: const BoxConstraints(maxWidth: kSheetMaxWidth),
      modalBarrierColor: barrierColor ?? Theme.of(context).bottomSheetTheme.modalBarrierColor,
      showDragHandle: showDragHandle,
    ));
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    showDragHandle: showDragHandle,
    backgroundColor: backgroundColor,
    barrierColor: barrierColor,
    constraints: const BoxConstraints(maxWidth: kSheetMaxWidth),
    builder: builder,
  );
}

// A modal bottom sheet whose barrier has a rectangular window. The barrier is clipped to
// "everything but the window": a clipped-away area is neither painted (no scrim there) nor hit
// (RenderClipPath refuses hits outside its clip), so the pointer falls through to the route
// below, which a modal route does not otherwise block.
class _HoledSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _HoledSheetRoute({
    required this.hole,
    required super.builder,
    super.capturedThemes,
    super.isScrollControlled = false,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.backgroundColor,
    super.constraints,
    super.modalBarrierColor,
    super.showDragHandle,
  });

  final Rect? Function() hole;

  @override
  Widget buildModalBarrier() => ClipPath(clipper: _BarrierHoleClipper(hole), child: super.buildModalBarrier());
}

class _BarrierHoleClipper extends CustomClipper<Path> {
  const _BarrierHoleClipper(this.hole);

  final Rect? Function() hole;

  // Asked at paint / hit-test time, after layout, so the page below has its final geometry.
  @override
  Path getClip(Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final rect = hole();
    if (rect != null && !rect.isEmpty) path.addRect(rect);
    return path;
  }

  @override
  bool shouldReclip(_BarrierHoleClipper oldClipper) => true;
}
