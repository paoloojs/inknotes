// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// Pure zoom-invariant geometry and hit-testing metrics for `ZoomboxOverlay`.
///
/// Guarantees comfortable `>= 44×44 dp` screen-space touch targets for both the
/// top-center `===` drag pill and the bottom-right resize handle across the
/// full zoom range while keeping visual chrome sleek and leaving the interior
/// of [targetRect] unobstructed for ink writing.
abstract final class ZoomboxOverlayGeometry {
  /// Minimum interactive hit-test dimension in logical screen dp.
  static const double minTouchHitSizeDp = 44.0;

  /// Minimum interactive width for the top-center `===` drag pill in screen dp.
  static const double minDragHitWidthDp = 56.0;

  static double safeZoom(double zoom) => zoom.clamp(0.35, 5.0).toDouble();

  /// Border stroke width in page logical units (~2 screen dp).
  static double borderWidthForZoom(double zoom) =>
      (2.0 / safeZoom(zoom)).clamp(1.2, 3.5).toDouble();

  /// Interactive border drag strip thickness in page logical units (~16 dp) so
  /// dragging the frame edge is effortless without encroaching on interior ink.
  static double edgeHitThicknessForZoom(double zoom) =>
      (16.0 / safeZoom(zoom)).clamp(8.0, 32.0).toDouble();

  /// Visual circle diameter of the bottom-right resize handle in page units.
  static double resizeVisualSizeForZoom(double zoom) =>
      (22.0 / safeZoom(zoom)).clamp(14.0, 36.0).toDouble();

  /// Visual dimensions `(width, height)` of the top-center `===` drag pill.
  static Size dragVisualSizeForZoom(double zoom) {
    final h = resizeVisualSizeForZoom(zoom);
    final w = (h * 1.8).clamp(26.0, 64.0).toDouble();
    return Size(w, h);
  }

  /// Zoom-invariant interactive hit-test size (`>= 44×44 dp` on screen) for
  /// the bottom-right resize handle, expressed in page logical units.
  static double resizeHitSizeForZoom(double zoom) =>
      (minTouchHitSizeDp / safeZoom(zoom)).clamp(18.0, 126.0).toDouble();

  /// Zoom-invariant interactive hit-test box (`>= 56×44 dp` on screen) for the
  /// top-center `===` drag pill, expressed in page logical units.
  static Size dragHitSizeForZoom(double zoom) {
    final z = safeZoom(zoom);
    return Size(
      (minDragHitWidthDp / z).clamp(28.0, 160.0).toDouble(),
      (minTouchHitSizeDp / z).clamp(18.0, 126.0).toDouble(),
    );
  }

  /// Center point (in page logical coordinates) of the top-center drag pill.
  static Offset dragHandleCenter(Rect targetRect, Size pageSize) {
    final cx = (targetRect.left + targetRect.width * 0.5)
        .clamp(0.0, math.max(0.0, pageSize.width))
        .toDouble();
    final cy = targetRect.top
        .clamp(0.0, math.max(0.0, pageSize.height))
        .toDouble();
    return Offset(cx, cy);
  }

  /// Center point (in page logical coordinates) of the bottom-right resize knob.
  static Offset resizeHandleCenter(Rect targetRect, Size pageSize) {
    final cx = targetRect.right
        .clamp(0.0, math.max(0.0, pageSize.width))
        .toDouble();
    final cy = targetRect.bottom
        .clamp(0.0, math.max(0.0, pageSize.height))
        .toDouble();
    return Offset(cx, cy);
  }

  /// Interactive hit-test [Rect] (in page logical coordinates) for the
  /// top-center `===` drag handle.
  static Rect dragHandleHitRect(Rect targetRect, Size pageSize, double zoom) {
    final size = dragHitSizeForZoom(zoom);
    return Rect.fromCenter(
      center: dragHandleCenter(targetRect, pageSize),
      width: size.width,
      height: size.height,
    );
  }

  /// Interactive hit-test [Rect] (in page logical coordinates) for the
  /// bottom-right resize handle.
  static Rect resizeHandleHitRect(Rect targetRect, Size pageSize, double zoom) {
    final size = resizeHitSizeForZoom(zoom);
    return Rect.fromCenter(
      center: resizeHandleCenter(targetRect, pageSize),
      width: size,
      height: size,
    );
  }

  /// Interactive border drag strips (`top`, `bottom`, `left`, `right`) in page
  /// logical coordinates.
  static List<Rect> edgeDragRects(Rect targetRect, double zoom) {
    final t = edgeHitThicknessForZoom(zoom);
    final half = t * 0.5;
    return <Rect>[
      Rect.fromLTWH(
        targetRect.left,
        targetRect.top - half,
        math.max(1.0, targetRect.width),
        t,
      ),
      Rect.fromLTWH(
        targetRect.left,
        targetRect.bottom - half,
        math.max(1.0, targetRect.width),
        t,
      ),
      Rect.fromLTWH(
        targetRect.left - half,
        targetRect.top,
        t,
        math.max(1.0, targetRect.height),
      ),
      Rect.fromLTWH(
        targetRect.right - half,
        targetRect.top,
        t,
        math.max(1.0, targetRect.height),
      ),
    ];
  }

  /// Returns `true` when [pagePos] lands inside the drag handle, resize
  /// handle, or any border drag strip of the active Zoombox overlay.
  static bool hitsInteractiveHandle(
    Offset pagePos, {
    required Rect targetRect,
    required Size pageSize,
    required double zoom,
  }) {
    if (resizeHandleHitRect(targetRect, pageSize, zoom).contains(pagePos)) {
      return true;
    }
    if (dragHandleHitRect(targetRect, pageSize, zoom).contains(pagePos)) {
      return true;
    }
    for (final strip in edgeDragRects(targetRect, zoom)) {
      if (strip.contains(pagePos)) return true;
    }
    return false;
  }
}
