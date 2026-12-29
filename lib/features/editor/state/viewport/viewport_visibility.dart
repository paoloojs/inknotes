// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import 'viewport_strip_layout.dart';

/// Direction pointing back toward the active page when it has moved off-screen
/// beyond [ViewportVisibility.backToPageThresholdPx].
enum OffscreenDirection { up, down, left, right }

/// Pure stateless visibility, slot culling, active-page selection, and
/// off-screen directional indicator calculations for a continuous page strip.
abstract final class ViewportVisibility {
  static const double cullingMarginPt = 400.0;
  static const double cullingBucketPt = 160.0;
  static const double backToPageThresholdPx = 40.0;

  /// Returns the currently visible rectangle in strip logical coordinates,
  /// expanded by [margin] points on all sides.
  static Rect visibleStripRect({
    required Size viewportSize,
    required Offset panOffset,
    required double scale,
    double margin = 0.0,
  }) {
    if (viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        !scale.isFinite ||
        scale <= 0 ||
        !panOffset.isFinite) {
      return const Rect.fromLTWH(-1000, -1000, 3000, 3000);
    }
    return Rect.fromLTRB(
      -panOffset.dx / scale - margin,
      -panOffset.dy / scale - margin,
      (viewportSize.width - panOffset.dx) / scale + margin,
      (viewportSize.height - panOffset.dy) / scale + margin,
    );
  }

  /// Returns the culled subset of [PageSlot]s intersecting the viewport
  /// (+[cullingMargin] margin) plus [activeIndex] and [activeGesturePageId].
  static List<PageSlot> visibleSlots({
    required StripLayout layout,
    required Size viewportSize,
    required Offset panOffset,
    required double scale,
    required int activeIndex,
    String? activeGesturePageId,
    double cullingMargin = cullingMarginPt,
  }) {
    if (layout.slots.isEmpty) return const <PageSlot>[];
    final visRect = visibleStripRect(
      viewportSize: viewportSize,
      panOffset: panOffset,
      scale: scale,
      margin: cullingMargin,
    );
    return <PageSlot>[
      for (final slot in layout.slots)
        if (slot.rect.overlaps(visRect) ||
            slot.index == activeIndex ||
            (activeGesturePageId != null &&
                slot.page.id == activeGesturePageId))
          slot,
    ];
  }

  /// Computes the page index with the largest visible intersection area
  /// (breaking ties by closest center distance).
  static int computeActivePageIndex({
    required StripLayout layout,
    required Size viewportSize,
    required Offset panOffset,
    required double scale,
    int fallbackIndex = 0,
  }) {
    if (viewportSize == Size.zero || layout.slots.isEmpty) {
      return fallbackIndex;
    }

    final visRect = visibleStripRect(
      viewportSize: viewportSize,
      panOffset: panOffset,
      scale: scale,
    );
    final visCenter = visRect.center;

    var bestIdx = fallbackIndex.clamp(0, layout.slots.length - 1);
    var bestArea = -1.0;
    var bestDistSq = double.infinity;

    for (final slot in layout.slots) {
      final inter = slot.rect.intersect(visRect);
      final area = (inter.width > 0 && inter.height > 0)
          ? inter.width * inter.height
          : 0.0;
      final d = slot.rect.center - visCenter;
      final distSq = d.dx * d.dx + d.dy * d.dy;

      if (area > bestArea + 1.0 ||
          ((area - bestArea).abs() <= 1.0 && distSq < bestDistSq)) {
        bestArea = area;
        bestDistSq = distSq;
        bestIdx = slot.index;
      }
    }

    return bestIdx;
  }

  /// Returns the dominant direction pointing back toward [pageIndex] when that
  /// page lies more than [thresholdPx] (`40px`) outside the viewport on any of
  /// the 4 edges (`up`, `down`, `left`, `right`), or `null` otherwise.
  static OffscreenDirection? computeOffscreenDirection({
    required StripLayout layout,
    required Size viewportSize,
    required Offset panOffset,
    required double scale,
    required bool isWhiteboard,
    required int pageIndex,
    double thresholdPx = backToPageThresholdPx,
  }) {
    if (isWhiteboard ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        layout.slots.isEmpty) {
      return null;
    }

    final idx = pageIndex.clamp(0, layout.slots.length - 1);
    final rect = layout.slots[idx].rect;
    final pageLeft = rect.left * scale + panOffset.dx;
    final pageRight = rect.right * scale + panOffset.dx;
    final pageTop = rect.top * scale + panOffset.dy;
    final pageBottom = rect.bottom * scale + panOffset.dy;

    final aboveDist = -pageBottom;
    final belowDist = pageTop - viewportSize.height;
    final leftDist = -pageRight;
    final rightDist = pageLeft - viewportSize.width;

    OffscreenDirection? best;
    var bestExcess = thresholdPx;

    if (aboveDist > bestExcess) {
      bestExcess = aboveDist;
      best = OffscreenDirection.up;
    }
    if (belowDist > bestExcess) {
      bestExcess = belowDist;
      best = OffscreenDirection.down;
    }
    if (leftDist > bestExcess) {
      bestExcess = leftDist;
      best = OffscreenDirection.left;
    }
    if (rightDist > bestExcess) {
      best = OffscreenDirection.right;
    }
    return best;
  }
}

/// Tracks quantized pan/zoom culling buckets so the visible page [Stack] only
/// rebuilds when the camera crosses a culling bucket boundary.
final class ViewportCullingTracker {
  int _lastBucketX = 0;
  int _lastBucketY = 0;
  int _lastBucketScale = 10;

  /// Returns `true` and updates tracked buckets if [panOffset]/[scale] crossed
  /// a bucket boundary or [force] is `true`.
  bool markIfCrossed({
    required Offset panOffset,
    required double scale,
    bool force = false,
    double bucketPt = ViewportVisibility.cullingBucketPt,
  }) {
    if (!scale.isFinite ||
        scale <= 0 ||
        !panOffset.isFinite ||
        !bucketPt.isFinite ||
        bucketPt <= 0) {
      return false;
    }
    final bx = (-panOffset.dx / (scale * bucketPt)).floor();
    final by = (-panOffset.dy / (scale * bucketPt)).floor();
    final bs = (scale * 5.0).round();
    if (force ||
        bx != _lastBucketX ||
        by != _lastBucketY ||
        bs != _lastBucketScale) {
      _lastBucketX = bx;
      _lastBucketY = by;
      _lastBucketScale = bs;
      return true;
    }
    return false;
  }
}
