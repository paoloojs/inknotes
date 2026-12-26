// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import '../../../core/ink_engine/ink_engine.dart';
import 'highlighter_compositor.dart';

/// Categorizes precomputed geometric primitives for a committed [Stroke] so
/// [StrokeRenderer] can replay strokes in O(1) without recomputing outlines or
/// path metrics.
enum StrokeGeometryKind {
  /// Produces no visible pixels (empty points or empty outline).
  empty,

  /// Closed variable-width ribbon outline painted with [ui.PaintingStyle.fill]
  /// (`PathFillType.nonZero`).
  filledPath,

  /// Open or closed path painted with [ui.PaintingStyle.stroke]
  /// (highlighters, Hold-to-Shape uniform primitives, dashed strokes).
  strokedPath,

  /// Single circular dot painted with [ui.PaintingStyle.fill].
  dot,

  /// Pre-sampled circle centers along a dotted centerline.
  dottedPositions,
}

/// Theme-independent cached geometry for a single committed [Stroke].
///
/// Only paint color / blend mode depends on `isDarkBackground`, so a cached
/// [StrokeCachedGeometry] remains valid across light/dark theme toggles and
/// zoom changes. Validity is checked by object identity ([identical] on
/// [strokeRef]) so transformed, split, or replaced strokes with the same ID
/// never return stale geometry.
final class StrokeCachedGeometry {
  const StrokeCachedGeometry({
    required this.strokeRef,
    required this.kind,
    this.path,
    this.dotCenter,
    this.dotRadius = 0.0,
    this.dotPositions = const <ui.Offset>[],
  });

  final Stroke strokeRef;
  final StrokeGeometryKind kind;
  final ui.Path? path;
  final ui.Offset? dotCenter;
  final double dotRadius;
  final List<ui.Offset> dotPositions;
}

/// Per-page cache mapping committed `stroke.id` to precomputed [ui.Path] /
/// circle geometry.
///
/// Eliminates redundant [StrokeOutlineBuilder.build], quadratic Bézier path
/// construction, and `Path.computeMetrics()` / `extractPath()` work whenever
/// a page repaints, invalidates, or re-bakes its committed ink layer.
final class StrokePathCache {
  final Map<String, StrokeCachedGeometry> _entries =
      <String, StrokeCachedGeometry>{};
  int _buildCount = 0;

  /// Total number of stroke geometries built since this cache was created.
  int get buildCount => _buildCount;

  /// Number of currently retained stroke entries.
  int get length => _entries.length;

  bool get isEmpty => _entries.isEmpty;

  /// Returns cached geometry for [stroke], building and storing it on a miss
  /// or when [stroke] has been replaced by a new immutable instance.
  StrokeCachedGeometry obtain(Stroke stroke) {
    final existing = _entries[stroke.id];
    if (existing != null && identical(existing.strokeRef, stroke)) {
      return existing;
    }
    final built = buildGeometry(stroke);
    _entries[stroke.id] = built;
    _buildCount++;
    return built;
  }

  /// Drops entries whose stroke IDs are no longer in [activeIds].
  void pruneToIds(Set<String> activeIds) {
    if (_entries.isEmpty) return;
    if (activeIds.isEmpty) {
      _entries.clear();
      return;
    }
    _entries.removeWhere((id, _) => !activeIds.contains(id));
  }

  /// Clears all cached stroke geometries without resetting [buildCount].
  void clear() {
    _entries.clear();
  }

  /// Computes theme-independent [StrokeCachedGeometry] for [stroke], matching
  /// every rendering branch in `StrokeRenderer.drawRawStroke` identically.
  static StrokeCachedGeometry buildGeometry(Stroke stroke) {
    final points = stroke.points;
    final style = stroke.style;
    if (points.isEmpty) {
      return StrokeCachedGeometry(
        strokeRef: stroke,
        kind: StrokeGeometryKind.empty,
      );
    }

    // Fast path for solid uniform Hold-to-Shape primitives: skip
    // StrokeOutlineBuilder.build entirely.
    if (style.isUniformShape &&
        points.length >= 2 &&
        !style.isHighlighter &&
        style.lineType == StrokeLineType.solid) {
      return StrokeCachedGeometry(
        strokeRef: stroke,
        kind: StrokeGeometryKind.strokedPath,
        path: buildUniformShapePath(points),
      );
    }

    final outline = StrokeOutlineBuilder.build(points, style);
    if (outline.isEmpty) {
      return StrokeCachedGeometry(
        strokeRef: stroke,
        kind: StrokeGeometryKind.empty,
      );
    }

    if (style.isHighlighter) {
      final pts = outline.centerline;
      if (pts.isEmpty) {
        return StrokeCachedGeometry(
          strokeRef: stroke,
          kind: StrokeGeometryKind.empty,
        );
      }
      if (style.highlighterTip != HighlighterTip.round) {
        final tipPath = HighlighterCompositor.buildTipPath(
          pts,
          width: style.baseWidth,
          tip: style.highlighterTip,
        );
        return StrokeCachedGeometry(
          strokeRef: stroke,
          kind: StrokeGeometryKind.filledPath,
          path: tipPath,
        );
      }
      if (pts.length == 1) {
        return StrokeCachedGeometry(
          strokeRef: stroke,
          kind: StrokeGeometryKind.dot,
          dotCenter: ui.Offset(pts.first.x, pts.first.y),
          dotRadius: style.baseWidth * 0.5,
        );
      }
      return StrokeCachedGeometry(
        strokeRef: stroke,
        kind: StrokeGeometryKind.strokedPath,
        path: buildSmoothOpenPath(pts),
      );
    }

    if (style.lineType != StrokeLineType.solid && !outline.isDot) {
      final pts = outline.centerline;
      if (pts.isEmpty) {
        return StrokeCachedGeometry(
          strokeRef: stroke,
          kind: StrokeGeometryKind.empty,
        );
      }
      if (pts.length == 1) {
        return StrokeCachedGeometry(
          strokeRef: stroke,
          kind: StrokeGeometryKind.dot,
          dotCenter: ui.Offset(pts.first.x, pts.first.y),
          dotRadius: style.baseWidth * 0.5,
        );
      }
      final source = buildSmoothOpenPath(pts);
      if (style.lineType == StrokeLineType.dotted) {
        return StrokeCachedGeometry(
          strokeRef: stroke,
          kind: StrokeGeometryKind.dottedPositions,
          dotPositions: extractDottedPositions(source, style.baseWidth),
          dotRadius: style.baseWidth * 0.52,
        );
      }
      return StrokeCachedGeometry(
        strokeRef: stroke,
        kind: StrokeGeometryKind.strokedPath,
        path: buildDashedPath(source, style.baseWidth),
      );
    }

    if (outline.isDot && outline.dotCenter != null) {
      return StrokeCachedGeometry(
        strokeRef: stroke,
        kind: StrokeGeometryKind.dot,
        dotCenter: ui.Offset(outline.dotCenter!.x, outline.dotCenter!.y),
        dotRadius: outline.dotRadius,
      );
    }

    return StrokeCachedGeometry(
      strokeRef: stroke,
      kind: StrokeGeometryKind.filledPath,
      path: buildSmoothPolygonPath(outline.polygon),
    );
  }

  /// Uniform-width polyline path for Hold-to-Shape geometric primitives.
  static ui.Path buildUniformShapePath(List<StrokePoint> points) {
    final isClosed =
        points.length >= 4 &&
        points.first.position.distanceSquaredTo(points.last.position) <= 4.0;
    final limit = isClosed ? points.length - 1 : points.length;

    final path = ui.Path()..moveTo(points.first.x, points.first.y);
    for (var i = 1; i < limit; i++) {
      path.lineTo(points[i].x, points[i].y);
    }
    if (isClosed) {
      path.close();
    }
    return path;
  }

  /// Extracts all dash segments from [source] into a single reusable [ui.Path].
  static ui.Path buildDashedPath(ui.Path source, double width) {
    final dashLen = (width * 3.0).clamp(4.0, 28.0);
    final gapLen = (width * 2.2).clamp(3.5, 22.0);
    final result = ui.Path();
    for (final metric in source.computeMetrics()) {
      var dist = 0.0;
      while (dist <= metric.length) {
        final end = (dist + dashLen).clamp(0.0, metric.length);
        result.addPath(metric.extractPath(dist, end), ui.Offset.zero);
        dist += dashLen + gapLen;
      }
    }
    return result;
  }

  /// Pre-samples dot centers along [source] for dotted strokes.
  static List<ui.Offset> extractDottedPositions(ui.Path source, double width) {
    final gapLen = (width * 2.2).clamp(4.0, 22.0);
    final positions = <ui.Offset>[];
    for (final metric in source.computeMetrics()) {
      var dist = 0.0;
      while (dist <= metric.length) {
        final tangent = metric.getTangentForOffset(dist);
        if (tangent != null) {
          positions.add(tangent.position);
        }
        dist += gapLen;
      }
    }
    return List<ui.Offset>.unmodifiable(positions);
  }

  /// Open quadratic Bézier midpoint spline (zero direct `lineTo` on curves).
  static ui.Path buildSmoothOpenPath(List<Vec2> pts) {
    final path = ui.Path()..moveTo(pts.first.x, pts.first.y);
    if (pts.length == 2) {
      final mid = Vec2.lerp(pts[0], pts[1], 0.5);
      path.quadraticBezierTo(mid.x, mid.y, pts[1].x, pts[1].y);
      return path;
    }

    for (var i = 1; i < pts.length - 1; i++) {
      final curr = pts[i];
      final next = pts[i + 1];
      final mid = Vec2.lerp(curr, next, 0.5);
      path.quadraticBezierTo(curr.x, curr.y, mid.x, mid.y);
    }

    final prev = pts[pts.length - 2];
    final last = pts.last;
    final tailCtrl = Vec2.lerp(prev, last, 0.75);
    path.quadraticBezierTo(tailCtrl.x, tailCtrl.y, last.x, last.y);
    return path;
  }

  /// Closed quadratic Bézier midpoint contour with `nonZero` fill rule so tight
  /// self-overlapping loops never create hollow even-odd artifacts.
  static ui.Path buildSmoothPolygonPath(List<Vec2> polygon) {
    final path = ui.Path()..fillType = ui.PathFillType.nonZero;
    final n = polygon.length;
    if (n < 3) return path;

    final firstMid = Vec2.lerp(polygon[n - 1], polygon[0], 0.5);
    path.moveTo(firstMid.x, firstMid.y);

    for (var i = 0; i < n; i++) {
      final curr = polygon[i];
      final next = polygon[(i + 1) % n];
      final mid = Vec2.lerp(curr, next, 0.5);
      path.quadraticBezierTo(curr.x, curr.y, mid.x, mid.y);
    }
    path.close();
    return path;
  }
}
