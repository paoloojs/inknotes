// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../../../../core/ink_engine/ink_engine.dart';

/// Pure-Dart coordinate conversion, target-page resolution, and bounds clamping
/// helpers for cross-page Lasso transfers.
abstract final class CrossPageLassoGeometry {
  /// Exact affine transform mapping a page's unrotated logical coordinates
  /// (`0..pageWidth x 0..pageHeight`) into world/strip/spread coordinates,
  /// honoring clockwise [rotationQuarterTurns].
  static Transform2D pageToWorldTransform({
    required Rect2D slotRect,
    required double pageWidth,
    required double pageHeight,
    required int rotationQuarterTurns,
  }) {
    final l = slotRect.left;
    final t = slotRect.top;
    return switch (((rotationQuarterTurns % 4) + 4) % 4) {
      1 => Transform2D(a: 0, b: 1, c: -1, d: 0, tx: l + pageHeight, ty: t),
      2 => Transform2D(
        a: -1,
        b: 0,
        c: 0,
        d: -1,
        tx: l + pageWidth,
        ty: t + pageHeight,
      ),
      3 => Transform2D(a: 0, b: -1, c: 1, d: 0, tx: l, ty: t + pageWidth),
      _ => Transform2D(a: 1, b: 0, c: 0, d: 1, tx: l, ty: t),
    };
  }

  /// Exact inverse of [pageToWorldTransform]: maps world/strip/spread
  /// coordinates into a page's unrotated logical coordinates.
  static Transform2D worldToPageTransform({
    required Rect2D slotRect,
    required double pageWidth,
    required double pageHeight,
    required int rotationQuarterTurns,
  }) {
    final l = slotRect.left;
    final t = slotRect.top;
    return switch (((rotationQuarterTurns % 4) + 4) % 4) {
      1 => Transform2D(a: 0, b: -1, c: 1, d: 0, tx: -t, ty: pageHeight + l),
      2 => Transform2D(
        a: -1,
        b: 0,
        c: 0,
        d: -1,
        tx: pageWidth + l,
        ty: pageHeight + t,
      ),
      3 => Transform2D(a: 0, b: 1, c: -1, d: 0, tx: pageWidth + t, ty: -l),
      _ => Transform2D(a: 1, b: 0, c: 0, d: 1, tx: -l, ty: -t),
    };
  }

  /// Projects a page-space axis-aligned [pageRect] through [transform] and
  /// returns the axis-aligned bounding box of its 4 transformed corners.
  static Rect2D transformRectBounds({
    required Rect2D pageRect,
    required Transform2D transform,
  }) {
    if (pageRect.isEmpty) return Rect2D.empty;
    return Rect2D.fromIterable(<Vec2>[
      transform.apply(Vec2(pageRect.left, pageRect.top)),
      transform.apply(Vec2(pageRect.right, pageRect.top)),
      transform.apply(Vec2(pageRect.right, pageRect.bottom)),
      transform.apply(Vec2(pageRect.left, pageRect.bottom)),
    ]);
  }

  /// Resolves which candidate page slot index should receive a dragged
  /// selection with [draggedWorldBounds]:
  /// 1. Any slot containing `draggedWorldBounds.center` wins immediately.
  /// 2. Otherwise, a different slot (`index != sourceIndex`) with the largest
  ///    intersection area exceeding `50%` of the selection area wins.
  /// Returns `null` if no page matches.
  static int? resolveTargetSlotIndex({
    required int sourceIndex,
    required Rect2D draggedWorldBounds,
    required List<({int index, Rect2D rect})> candidates,
  }) {
    if (draggedWorldBounds.isEmpty || candidates.isEmpty) return null;

    final center = draggedWorldBounds.center;
    for (final c in candidates) {
      if (c.rect.contains(center)) {
        return c.index;
      }
    }

    final evalRect = Rect2D(
      draggedWorldBounds.left - 0.5,
      draggedWorldBounds.top - 0.5,
      draggedWorldBounds.right + 0.5,
      draggedWorldBounds.bottom + 0.5,
    );
    final evalArea = math.max(1e-6, evalRect.width * evalRect.height);

    int? bestIndex;
    var bestArea = 0.0;
    for (final c in candidates) {
      final interLeft = math.max(evalRect.left, c.rect.left);
      final interTop = math.max(evalRect.top, c.rect.top);
      final interRight = math.min(evalRect.right, c.rect.right);
      final interBottom = math.min(evalRect.bottom, c.rect.bottom);
      final interW = math.max(0.0, interRight - interLeft);
      final interH = math.max(0.0, interBottom - interTop);
      final area = interW * interH;
      if (area > bestArea) {
        bestArea = area;
        bestIndex = c.index;
      }
    }

    if (bestIndex != null &&
        bestIndex != sourceIndex &&
        bestArea > evalArea * 0.5) {
      return bestIndex;
    }
    return null;
  }

  /// Computes the minimal translation delta needed to keep [bounds] safely
  /// inside `[0, pageWidth] x [0, pageHeight]` (with [margin] inset when the
  /// selection fits within the page).
  static Vec2 clampBoundsDeltaInsidePage({
    required Rect2D bounds,
    required double pageWidth,
    required double pageHeight,
    double margin = 6.0,
  }) {
    if (bounds.isEmpty || pageWidth <= 0 || pageHeight <= 0) {
      return Vec2.zero;
    }

    double adjustAxis(double minVal, double maxVal, double pageSpan) {
      final span = maxVal - minVal;
      final inset = span <= pageSpan - margin * 2.0 ? margin : 0.0;
      if (span <= pageSpan - inset * 2.0) {
        if (minVal < inset) return inset - minVal;
        if (maxVal > pageSpan - inset) return (pageSpan - inset) - maxVal;
        return 0.0;
      }
      if (minVal > 0.0) return -minVal;
      if (maxVal < pageSpan) return pageSpan - maxVal;
      return 0.0;
    }

    return Vec2(
      adjustAxis(bounds.left, bounds.right, pageWidth),
      adjustAxis(bounds.top, bounds.bottom, pageHeight),
    );
  }

  /// Safe out-of-bounds fallback for same-page Lasso translation drops:
  /// - When the dragged selection remains mostly inside the page (center
  ///   inside and `>= 50%` overlap), returns [dragDelta] unchanged.
  /// - When it falls completely or mostly outside the page, clamps the delta
  ///   so the selection lands safely visible inside the page bounds.
  static Vec2 clampOutOfBoundsDragDelta({
    required Rect2D initialBounds,
    required Vec2 dragDelta,
    required double pageWidth,
    required double pageHeight,
    double margin = 6.0,
  }) {
    if (initialBounds.isEmpty || pageWidth <= 0 || pageHeight <= 0) {
      return dragDelta;
    }

    final dragged = Rect2D(
      initialBounds.left + dragDelta.x,
      initialBounds.top + dragDelta.y,
      initialBounds.right + dragDelta.x,
      initialBounds.bottom + dragDelta.y,
    );
    final pageRect = Rect2D(0.0, 0.0, pageWidth, pageHeight);

    final evalRect = Rect2D(
      dragged.left - 0.5,
      dragged.top - 0.5,
      dragged.right + 0.5,
      dragged.bottom + 0.5,
    );
    final evalArea = math.max(1e-6, evalRect.width * evalRect.height);
    final interW = math.max(
      0.0,
      math.min(evalRect.right, pageWidth) - math.max(evalRect.left, 0.0),
    );
    final interH = math.max(
      0.0,
      math.min(evalRect.bottom, pageHeight) - math.max(evalRect.top, 0.0),
    );
    final visibleRatio = (interW * interH) / evalArea;

    if (pageRect.contains(dragged.center) && visibleRatio >= 0.5) {
      return dragDelta;
    }

    final fix = clampBoundsDeltaInsidePage(
      bounds: dragged,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
      margin: margin,
    );
    return dragDelta + fix;
  }
}
