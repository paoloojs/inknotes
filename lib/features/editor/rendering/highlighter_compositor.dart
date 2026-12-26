// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../../core/ink_engine/ink_engine.dart';
import 'stroke_path_cache.dart';

/// Per-color zero-streak compositor for [InkToolType.highlighter] strokes.
///
/// Guarantees:
/// - **Zero-cost early-out:** pages/viewports with no visible highlighters
///   execute zero `canvas.saveLayer` calls and zero allocations.
/// - **Zero-streak overlap:** visible highlighters are grouped by their
///   OKLCH-calibrated opaque tint and drawn opaque (`BlendMode.srcOver`) inside
///   a single tightly-bounded `canvas.saveLayer(tightBounds, blendPaint)`
///   composited with [ui.BlendMode.darken] on light paper or
///   [ui.BlendMode.lighten] on dark paper / PDF Night filter.
///   Because `min(c, c) == c` and `max(c, c) == c`, overlapping passes of the
///   same color (including live strokes over committed strokes or warm tails
///   over rasterized textures) produce zero streaks and zero double-darkening,
///   while different colors blend naturally.
/// - **Tight GPU bounds:** each `saveLayer` rect is restricted to the union
///   bounding box of its color group, clamped to [clipBounds] when provided.
abstract final class HighlighterCompositor {
  /// Returns the optical zero-streak blend mode for highlighters on the given
  /// surface polarity.
  static ui.BlendMode blendModeFor({required bool isDarkBackground}) =>
      isDarkBackground ? ui.BlendMode.lighten : ui.BlendMode.darken;

  /// Converts a pure-Dart [HighlighterTipRibbon] for [centerline] into a
  /// single `PathFillType.nonZero` [ui.Path] for [HighlighterTip.chisel] or
  /// [HighlighterTip.rectangle].
  static ui.Path buildTipPath(
    List<Vec2> centerline, {
    required double width,
    required HighlighterTip tip,
  }) {
    final ribbon = HighlighterTipGeometry.buildRibbon(
      centerline,
      width: width,
      tip: tip,
    );
    final path = ui.Path()..fillType = ui.PathFillType.nonZero;
    for (final polygon in ribbon.polygons) {
      if (polygon.length < 3) continue;
      path.moveTo(polygon.first.x, polygon.first.y);
      for (var i = 1; i < polygon.length; i++) {
        path.lineTo(polygon[i].x, polygon[i].y);
      }
      path.close();
    }
    return path;
  }

  /// Renders all visible highlighter strokes in [strokes] grouped by calibrated
  /// OKLCH tint with zero-streak `saveLayer` compositing.
  static void drawHighlighters(
    ui.Canvas canvas,
    Iterable<Stroke> strokes, {
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    StrokePathCache? pathCache,
    ui.Rect? clipBounds,
  }) {
    Map<int, _HighlighterColorGroup>? groups;

    for (final stroke in strokes) {
      if (!stroke.style.isHighlighter ||
          stroke.isEmpty ||
          hiddenStrokeIds.contains(stroke.id)) {
        continue;
      }

      final calibratedArgb = OklchHighlighterColor.calibrateTintArgb(
        stroke.style.colorArgb,
        isDarkBackground: isDarkBackground,
        opacity: stroke.style.opacity,
      );
      final pad = math.max(4.0, stroke.style.baseWidth * 0.25);
      final b = stroke.bounds;

      groups ??= <int, _HighlighterColorGroup>{};
      final existing = groups[calibratedArgb];
      if (existing == null) {
        groups[calibratedArgb] = _HighlighterColorGroup(
          calibratedArgb: calibratedArgb,
          minX: b.left - pad,
          minY: b.top - pad,
          maxX: b.right + pad,
          maxY: b.bottom + pad,
          firstStroke: stroke,
        );
      } else {
        existing.add(
          stroke,
          left: b.left - pad,
          top: b.top - pad,
          right: b.right + pad,
          bottom: b.bottom + pad,
        );
      }
    }

    // Zero-cost early-out when no highlighters are visible.
    if (groups == null) return;

    final layerPaint = ui.Paint()
      ..blendMode = blendModeFor(isDarkBackground: isDarkBackground);

    for (final group in groups.values) {
      final bounds = _resolveLayerBounds(
        group.minX,
        group.minY,
        group.maxX,
        group.maxY,
        clipBounds: clipBounds,
      );
      if (bounds == null) continue;

      final opaqueColor = ui.Color(group.calibratedArgb);
      canvas.saveLayer(bounds, layerPaint);
      for (final stroke in group.strokes) {
        _drawOpaqueCommittedStroke(
          canvas,
          stroke,
          opaqueColor,
          pathCache: pathCache,
        );
      }
      canvas.restore();
    }
  }

  /// Renders a single live (or raw) highlighter stroke with OKLCH perceptual
  /// calibration, exact tip geometry, and a tightly-bounded `saveLayer` so it
  /// produces zero streaks over itself or over committed highlighters of the
  /// same color.
  static void drawActiveHighlighter(
    ui.Canvas canvas,
    List<StrokePoint> points,
    StrokeStyle style, {
    StrokeOutline? prebuiltOutline,
    bool isDarkBackground = false,
    ui.Rect? clipBounds,
  }) {
    if (points.isEmpty || !style.isHighlighter) return;

    final outline =
        prebuiltOutline ?? StrokeOutlineBuilder.build(points, style);
    final pts = outline.centerline;
    if (outline.isEmpty || pts.isEmpty) return;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final p in pts) {
      if (!p.x.isFinite || !p.y.isFinite) continue;
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    if (!minX.isFinite || !minY.isFinite) return;

    final inflate = style.maxRadius + math.max(4.0, style.baseWidth * 0.25);
    final bounds = _resolveLayerBounds(
      minX - inflate,
      minY - inflate,
      maxX + inflate,
      maxY + inflate,
      clipBounds: clipBounds,
    );
    if (bounds == null) return;

    final calibratedArgb = OklchHighlighterColor.calibrateTintArgb(
      style.colorArgb,
      isDarkBackground: isDarkBackground,
      opacity: style.opacity,
    );
    final opaqueColor = ui.Color(calibratedArgb);
    final layerPaint = ui.Paint()
      ..blendMode = blendModeFor(isDarkBackground: isDarkBackground);

    canvas.saveLayer(bounds, layerPaint);
    _drawOpaqueFromCenterline(canvas, pts, style, opaqueColor);
    canvas.restore();
  }

  static void _drawOpaqueCommittedStroke(
    ui.Canvas canvas,
    Stroke stroke,
    ui.Color opaqueColor, {
    StrokePathCache? pathCache,
  }) {
    if (pathCache != null) {
      final geom = pathCache.obtain(stroke);
      _drawOpaqueCachedGeometry(canvas, geom, stroke.style, opaqueColor);
      return;
    }
    final outline = StrokeOutlineBuilder.build(stroke.points, stroke.style);
    if (outline.isEmpty || outline.centerline.isEmpty) return;
    _drawOpaqueFromCenterline(
      canvas,
      outline.centerline,
      stroke.style,
      opaqueColor,
    );
  }

  static void _drawOpaqueCachedGeometry(
    ui.Canvas canvas,
    StrokeCachedGeometry geom,
    StrokeStyle style,
    ui.Color opaqueColor,
  ) {
    final paint = ui.Paint()
      ..color = opaqueColor
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;

    switch (geom.kind) {
      case StrokeGeometryKind.empty:
      case StrokeGeometryKind.dottedPositions:
        return;
      case StrokeGeometryKind.dot:
        paint.style = ui.PaintingStyle.fill;
        canvas.drawCircle(geom.dotCenter!, geom.dotRadius, paint);
      case StrokeGeometryKind.strokedPath:
        paint
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = style.baseWidth;
        canvas.drawPath(geom.path!, paint);
      case StrokeGeometryKind.filledPath:
        paint.style = ui.PaintingStyle.fill;
        canvas.drawPath(geom.path!, paint);
    }
  }

  static void _drawOpaqueFromCenterline(
    ui.Canvas canvas,
    List<Vec2> pts,
    StrokeStyle style,
    ui.Color opaqueColor,
  ) {
    if (pts.isEmpty) return;

    final paint = ui.Paint()
      ..color = opaqueColor
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;

    if (style.highlighterTip != HighlighterTip.round) {
      final path = buildTipPath(
        pts,
        width: style.baseWidth,
        tip: style.highlighterTip,
      );
      paint.style = ui.PaintingStyle.fill;
      canvas.drawPath(path, paint);
      return;
    }

    if (pts.length == 1) {
      paint.style = ui.PaintingStyle.fill;
      canvas.drawCircle(
        ui.Offset(pts.first.x, pts.first.y),
        style.baseWidth * 0.5,
        paint,
      );
      return;
    }

    paint
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = style.baseWidth;
    final path = StrokePathCache.buildSmoothOpenPath(pts);
    canvas.drawPath(path, paint);
  }

  static ui.Rect? _resolveLayerBounds(
    double left,
    double top,
    double right,
    double bottom, {
    ui.Rect? clipBounds,
  }) {
    if (!left.isFinite ||
        !top.isFinite ||
        !right.isFinite ||
        !bottom.isFinite) {
      return null;
    }
    var rect = ui.Rect.fromLTRB(left, top, right, bottom);
    if (clipBounds != null) {
      rect = rect.intersect(clipBounds);
    }
    if (rect.width <= 0.0 || rect.height <= 0.0) return null;
    return rect;
  }
}

final class _HighlighterColorGroup {
  _HighlighterColorGroup({
    required this.calibratedArgb,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
    required Stroke firstStroke,
  }) : strokes = <Stroke>[firstStroke];

  final int calibratedArgb;
  final List<Stroke> strokes;
  double minX;
  double minY;
  double maxX;
  double maxY;

  void add(
    Stroke stroke, {
    required double left,
    required double top,
    required double right,
    required double bottom,
  }) {
    strokes.add(stroke);
    if (left < minX) minX = left;
    if (top < minY) minY = top;
    if (right > maxX) maxX = right;
    if (bottom > maxY) maxY = bottom;
  }
}
