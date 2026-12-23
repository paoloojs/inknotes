// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../../core/ink_engine/ink_engine.dart';
import 'stroke_path_cache.dart';

/// Translates pure [Stroke] / [StrokeOutline] models into Flutter `Canvas` calls.
///
/// Features:
/// - Smooth quadratic Bézier midpoint contours (`nonZero` fill rule)
/// - Optical `BlendMode.multiply` / `screen` highlighters beneath ink
/// - Procedural cached graphite grain `ImageShader` for [InkToolType.pencil]
/// - Crisp dashed & dotted strokes
/// - Adaptive light/dark ink color resolution (`colorFollowsTheme`)
abstract final class StrokeRenderer {
  static ui.ImageShader? _graphiteGrainShader;

  /// Lazily creates a deterministic 48x48 repeating graphite tooth texture
  /// once per app session (zero per-frame allocations, tinted with `ColorFilter`).
  static ui.ImageShader _ensureGraphiteShader() {
    final cached = _graphiteGrainShader;
    if (cached != null) return cached;

    const tileSize = 48;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 48, 48));

    // Deterministic seeded PRNG for subtle paper-tooth graphite texture.
    final rng = math.Random(0x6A09E667);

    // Base soft coat so thin strokes never break up into invisible holes.
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 48, 48),
      ui.Paint()..color = const ui.Color(0x88FFFFFF),
    );

    final grainPaint = ui.Paint()..style = ui.PaintingStyle.fill;
    for (var y = 0; y < tileSize; y += 2) {
      for (var x = 0; x < tileSize; x += 2) {
        final sample = rng.nextDouble();
        if (sample > 0.34) {
          final alpha = (0.25 + sample * 0.72).clamp(0.0, 1.0);
          grainPaint.color = const ui.Color(0xFFFFFFFF)
              .withValues(alpha: alpha);
          final radius = sample > 0.78 ? 1.15 : 0.85;
          canvas.drawCircle(
            ui.Offset(x + rng.nextDouble() * 1.4, y + rng.nextDouble() * 1.4),
            radius,
            grainPaint,
          );
        }
      }
    }

    final picture = recorder.endRecording();
    final image = picture.toImageSync(tileSize, tileSize);
    picture.dispose();

    final identity = Float64List.fromList(<double>[
      1,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      1,
    ]);
    final shader = ui.ImageShader(
      image,
      ui.TileMode.repeated,
      ui.TileMode.repeated,
      identity,
    );
    _graphiteGrainShader = shader;
    return shader;
  }

  /// Renders highlighters first, followed by pen & pencil strokes on top.
  static void drawStrokes(
    ui.Canvas canvas,
    Iterable<Stroke> strokes, {
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    StrokePathCache? pathCache,
  }) {
    drawHighlighters(
      canvas,
      strokes,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
      pathCache: pathCache,
    );
    drawPenStrokes(
      canvas,
      strokes,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
      pathCache: pathCache,
    );
  }

  /// Renders only highlighter strokes (Pass 1 — optical blend beneath ink).
  static void drawHighlighters(
    ui.Canvas canvas,
    Iterable<Stroke> strokes, {
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    StrokePathCache? pathCache,
  }) {
    for (final stroke in strokes) {
      if (!stroke.style.isHighlighter || hiddenStrokeIds.contains(stroke.id)) {
        continue;
      }
      drawStroke(
        canvas,
        stroke,
        isDarkBackground: isDarkBackground,
        pathCache: pathCache,
      );
    }
  }

  /// Renders only non-highlighter ink & pencil strokes (Pass 2).
  static void drawPenStrokes(
    ui.Canvas canvas,
    Iterable<Stroke> strokes, {
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    StrokePathCache? pathCache,
  }) {
    for (final stroke in strokes) {
      if (stroke.style.isHighlighter || hiddenStrokeIds.contains(stroke.id)) {
        continue;
      }
      drawStroke(
        canvas,
        stroke,
        isDarkBackground: isDarkBackground,
        pathCache: pathCache,
      );
    }
  }

  /// Renders a single committed [Stroke], using [pathCache] when supplied to
  /// replay precomputed [ui.Path] / dot geometry in O(1) without rebuilding
  /// outlines or path metrics.
  static void drawStroke(
    ui.Canvas canvas,
    Stroke stroke, {
    bool isDarkBackground = false,
    StrokePathCache? pathCache,
  }) {
    if (pathCache == null) {
      drawRawStroke(
        canvas,
        stroke.points,
        stroke.style,
        isDarkBackground: isDarkBackground,
      );
      return;
    }
    final geom = pathCache.obtain(stroke);
    _drawCachedGeometry(
      canvas,
      geom,
      stroke.style,
      isDarkBackground: isDarkBackground,
    );
  }

  static void _drawCachedGeometry(
    ui.Canvas canvas,
    StrokeCachedGeometry geom,
    StrokeStyle style, {
    required bool isDarkBackground,
  }) {
    if (geom.kind == StrokeGeometryKind.empty) return;

    final resolvedArgb = style.resolvedColorArgb(
      isDarkBackground: isDarkBackground,
    );
    final effectiveColor = ui.Color(resolvedArgb)
        .withValues(alpha: style.opacity);

    if (style.isHighlighter) {
      final paint = ui.Paint()
        ..color = effectiveColor
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round
        ..blendMode = isDarkBackground
            ? ui.BlendMode.screen
            : ui.BlendMode.multiply
        ..isAntiAlias = true;
      switch (geom.kind) {
        case StrokeGeometryKind.dot:
          paint.style = ui.PaintingStyle.fill;
          canvas.drawCircle(geom.dotCenter!, geom.dotRadius, paint);
        case StrokeGeometryKind.strokedPath:
          paint
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = style.baseWidth;
          canvas.drawPath(geom.path!, paint);
        case StrokeGeometryKind.empty:
        case StrokeGeometryKind.filledPath:
        case StrokeGeometryKind.dottedPositions:
          break;
      }
      return;
    }

    switch (geom.kind) {
      case StrokeGeometryKind.empty:
        return;
      case StrokeGeometryKind.filledPath:
        final paint = _createInkFillPaint(
          effectiveColor,
          isPencil: style.isPencil,
        );
        canvas.drawPath(geom.path!, paint);
      case StrokeGeometryKind.strokedPath:
        final paint = _createInkStrokePaint(
          effectiveColor,
          width: style.baseWidth,
          isPencil: style.isPencil,
        );
        canvas.drawPath(geom.path!, paint);
      case StrokeGeometryKind.dot:
        final paint = _createInkFillPaint(
          effectiveColor,
          isPencil: style.isPencil,
        );
        canvas.drawCircle(geom.dotCenter!, geom.dotRadius, paint);
      case StrokeGeometryKind.dottedPositions:
        final paint = _createInkFillPaint(
          effectiveColor,
          isPencil: style.isPencil,
        );
        final r = geom.dotRadius;
        for (final pos in geom.dotPositions) {
          canvas.drawCircle(pos, r, paint);
        }
    }
  }

  static ui.Paint _createInkFillPaint(
    ui.Color effectiveColor, {
    required bool isPencil,
  }) {
    final paint = ui.Paint()
      ..color = effectiveColor
      ..style = ui.PaintingStyle.fill
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;
    if (isPencil) {
      paint
        ..shader = _ensureGraphiteShader()
        ..colorFilter = ui.ColorFilter.mode(effectiveColor, ui.BlendMode.srcIn);
    }
    return paint;
  }

  static ui.Paint _createInkStrokePaint(
    ui.Color effectiveColor, {
    required double width,
    required bool isPencil,
  }) {
    final paint = ui.Paint()
      ..color = effectiveColor
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;
    if (isPencil) {
      paint
        ..shader = _ensureGraphiteShader()
        ..colorFilter = ui.ColorFilter.mode(effectiveColor, ui.BlendMode.srcIn);
    }
    return paint;
  }

  /// Renders a single stroke (committed or active live preview).
  static void drawRawStroke(
    ui.Canvas canvas,
    List<StrokePoint> points,
    StrokeStyle style, {
    StrokeOutline? prebuiltOutline,
    bool isDarkBackground = false,
  }) {
    if (points.isEmpty) return;

    final resolvedArgb = style.resolvedColorArgb(
      isDarkBackground: isDarkBackground,
    );
    final baseColor = ui.Color(resolvedArgb);
    final effectiveColor = baseColor.withValues(alpha: style.opacity);

    // Fast path for solid uniform Hold-to-Shape primitives: avoids calling
    // StrokeOutlineBuilder.build() when only the uniform polyline is needed.
    if (style.isUniformShape &&
        points.length >= 2 &&
        !style.isHighlighter &&
        style.lineType == StrokeLineType.solid &&
        (prebuiltOutline == null || !prebuiltOutline.isEmpty)) {
      _drawUniformShapeStroke(
        canvas,
        points,
        effectiveColor,
        style.baseWidth,
        isPencil: style.isPencil,
      );
      return;
    }

    final outline =
        prebuiltOutline ?? StrokeOutlineBuilder.build(points, style);
    if (outline.isEmpty) return;

    if (style.isHighlighter) {
      _drawHighlighter(
        canvas,
        outline,
        effectiveColor,
        style.baseWidth,
        isDarkBackground: isDarkBackground,
      );
      return;
    }

    if (style.lineType != StrokeLineType.solid && !outline.isDot) {
      _drawPatternedStroke(
        canvas,
        outline,
        effectiveColor,
        style.baseWidth,
        style.lineType,
        isPencil: style.isPencil,
      );
      return;
    }

    final paint = _createInkFillPaint(effectiveColor, isPencil: style.isPencil);

    if (outline.isDot && outline.dotCenter != null) {
      canvas.drawCircle(
        ui.Offset(outline.dotCenter!.x, outline.dotCenter!.y),
        outline.dotRadius,
        paint,
      );
      return;
    }

    final path = StrokePathCache.buildSmoothPolygonPath(outline.polygon);
    canvas.drawPath(path, paint);
  }

  /// Renders all settled [FinalizedChunk]s of an active opaque pen stroke in a
  /// **single** `PathFillType.nonZero` [ui.Path] and a **single** `drawPath`
  /// call so adjacent on-curve cuts cancel cleanly with zero double-AA seam.
  static void drawFinalizedChunks(
    ui.Canvas canvas,
    List<FinalizedChunk> chunks,
    StrokeStyle style, {
    bool isDarkBackground = false,
  }) {
    if (chunks.isEmpty) return;

    final path = buildFinalizedChunksPath(chunks);
    final resolvedArgb = style.resolvedColorArgb(
      isDarkBackground: isDarkBackground,
    );
    final effectiveColor = ui.Color(resolvedArgb)
        .withValues(alpha: style.opacity);
    final paint = ui.Paint()
      ..color = effectiveColor
      ..style = ui.PaintingStyle.fill
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  /// Builds a single unified `nonZero` [ui.Path] containing every settled
  /// [FinalizedChunk], sliced strictly **on-curve** at quadratic Bézier
  /// midpoints so every outer contour segment matches [_buildSmoothPolygonPath]
  /// bit-for-bit.
  static ui.Path buildFinalizedChunksPath(List<FinalizedChunk> chunks) {
    final path = ui.Path()..fillType = ui.PathFillType.nonZero;
    for (final chunk in chunks) {
      final left = chunk.left;
      final right = chunk.right;
      if (chunk.isFirst) {
        if (left.length < 2 || right.length < 2) continue;
        final cap = chunk.startCap;
        final startAnchor = cap.isNotEmpty ? cap.last : right.first;
        final firstMid = Vec2.lerp(startAnchor, left.first, 0.5);
        path.moveTo(firstMid.x, firstMid.y);

        for (var j = 0; j < left.length - 1; j++) {
          final curr = left[j];
          final mid = Vec2.lerp(curr, left[j + 1], 0.5);
          path.quadraticBezierTo(curr.x, curr.y, mid.x, mid.y);
        }

        final midREnd = Vec2.lerp(right[right.length - 2], right.last, 0.5);
        path.lineTo(midREnd.x, midREnd.y);

        for (var j = right.length - 2; j >= 1; j--) {
          final curr = right[j];
          final mid = Vec2.lerp(curr, right[j - 1], 0.5);
          path.quadraticBezierTo(curr.x, curr.y, mid.x, mid.y);
        }

        final capTarget = cap.isNotEmpty ? cap.first : left.first;
        final midR0 = Vec2.lerp(right.first, capTarget, 0.5);
        path.quadraticBezierTo(right.first.x, right.first.y, midR0.x, midR0.y);

        for (var c = 0; c < cap.length; c++) {
          final next = c + 1 < cap.length ? cap[c + 1] : left.first;
          final mid = Vec2.lerp(cap[c], next, 0.5);
          path.quadraticBezierTo(cap[c].x, cap[c].y, mid.x, mid.y);
        }
        path.close();
      } else {
        if (left.length < 3 || right.length < 3) continue;
        final midLStart = Vec2.lerp(left[0], left[1], 0.5);
        path.moveTo(midLStart.x, midLStart.y);

        for (var j = 1; j < left.length - 1; j++) {
          final curr = left[j];
          final mid = Vec2.lerp(curr, left[j + 1], 0.5);
          path.quadraticBezierTo(curr.x, curr.y, mid.x, mid.y);
        }

        final midREnd = Vec2.lerp(right[right.length - 2], right.last, 0.5);
        path.lineTo(midREnd.x, midREnd.y);

        for (var j = right.length - 2; j >= 1; j--) {
          final curr = right[j];
          final mid = Vec2.lerp(curr, right[j - 1], 0.5);
          path.quadraticBezierTo(curr.x, curr.y, mid.x, mid.y);
        }
        path.close();
      }
    }
    return path;
  }

  /// Renders a Hold-to-Shape geometric primitive with strictly uniform width,
  /// `StrokeCap.round`, `StrokeJoin.round`, and zero start/end tapering so
  /// closed shapes (circles, ellipses, triangles, rectangles) have identical
  /// thickness at their closure seam.
  static void _drawUniformShapeStroke(
    ui.Canvas canvas,
    List<StrokePoint> points,
    ui.Color color,
    double width, {
    bool isPencil = false,
  }) {
    final paint = _createInkStrokePaint(
      color,
      width: width,
      isPencil: isPencil,
    );
    final path = StrokePathCache.buildUniformShapePath(points);
    canvas.drawPath(path, paint);
  }

  static void _drawPatternedStroke(
    ui.Canvas canvas,
    StrokeOutline outline,
    ui.Color color,
    double width,
    StrokeLineType lineType, {
    bool isPencil = false,
  }) {
    final pts = outline.centerline;
    if (pts.isEmpty) return;

    final dotPaint = _createInkFillPaint(color, isPencil: isPencil);

    if (pts.length == 1) {
      canvas.drawCircle(
        ui.Offset(pts.first.x, pts.first.y),
        width * 0.5,
        dotPaint,
      );
      return;
    }

    final source = StrokePathCache.buildSmoothOpenPath(pts);
    if (lineType == StrokeLineType.dotted) {
      final positions = StrokePathCache.extractDottedPositions(source, width);
      final r = width * 0.52;
      for (final pos in positions) {
        canvas.drawCircle(pos, r, dotPaint);
      }
      return;
    }

    final strokePaint = _createInkStrokePaint(
      color,
      width: width,
      isPencil: isPencil,
    );
    final dashedPath = StrokePathCache.buildDashedPath(source, width);
    canvas.drawPath(dashedPath, strokePaint);
  }

  static void _drawHighlighter(
    ui.Canvas canvas,
    StrokeOutline outline,
    ui.Color color,
    double width, {
    required bool isDarkBackground,
  }) {
    final pts = outline.centerline;
    if (pts.isEmpty) return;

    final paint = ui.Paint()
      ..color = color
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..blendMode = isDarkBackground
          ? ui.BlendMode.screen
          : ui.BlendMode.multiply
      ..isAntiAlias = true;

    if (pts.length == 1) {
      canvas.drawCircle(
        ui.Offset(pts.first.x, pts.first.y),
        width * 0.5,
        paint..style = ui.PaintingStyle.fill,
      );
      return;
    }

    final path = StrokePathCache.buildSmoothOpenPath(pts);
    canvas.drawPath(path, paint);
  }
}
