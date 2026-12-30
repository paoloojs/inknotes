// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/page_objects.dart';
import 'shape_geometry.dart';

/// Pure Flutter vector painter for all 2D/3D & parametric STEM
/// [PresetShapeKind]s, supporting `lineStyle` (Solid/Dashed/Dotted),
/// translucent fill, dashed 3D hidden edges, and `rotationRadians`.
abstract final class ShapeVectorPainter {
  static const double fillAlpha = 0.28;

  static void drawShapeObject(
    Canvas canvas,
    ShapePageObject shape, {
    required Rect bounds,
    required bool isDarkBackground,
    bool applyRotation = false,
  }) {
    drawShape(
      canvas,
      bounds: bounds,
      kind: shape.shapeKind,
      strokeColorArgb: shape.resolvedStrokeColorArgb(
        isDarkBackground: isDarkBackground,
      ),
      strokeWidth: shape.strokeWidth,
      fillColorArgb: shape.fillColorArgb,
      lineStyle: shape.lineStyle,
      rotationRadians: applyRotation ? shape.rotationRadians : 0.0,
      cartesianAxesMode: shape.cartesianAxesMode,
      cartesianTickCount: shape.cartesianTickCount,
      vectorStartNorm: shape.vectorStartNorm,
      vectorEndNorm: shape.vectorEndNorm,
      bracketOrientation: shape.bracketOrientation,
      polylinePoints: shape.polylinePoints,
      polylineClosed: shape.polylineClosed,
    );
  }

  static void drawShape(
    Canvas canvas, {
    required Rect bounds,
    required PresetShapeKind kind,
    required int strokeColorArgb,
    required double strokeWidth,
    int? fillColorArgb,
    StrokeLineType lineStyle = StrokeLineType.solid,
    double rotationRadians = 0.0,
    CartesianAxesMode cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    int cartesianTickCount = 4,
    Vec2 vectorStartNorm = const Vec2(0.08, 0.85),
    Vec2 vectorEndNorm = const Vec2(0.92, 0.15),
    CurlyBracketOrientation bracketOrientation = CurlyBracketOrientation.left,
    List<Vec2> polylinePoints = const <Vec2>[],
    bool polylineClosed = false,
  }) {
    if (bounds.width < 1.0 && bounds.height < 1.0) return;

    final inset = (strokeWidth * 0.5).clamp(0.5, 12.0);
    final left = bounds.left + inset;
    final top = bounds.top + inset;
    final right = math.max(left + 1.0, bounds.right - inset);
    final bottom = math.max(top + 1.0, bounds.bottom - inset);

    final spec = ShapeGeometry.build(
      kind: kind,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      strokeWidth: strokeWidth,
      cartesianAxesMode: cartesianAxesMode,
      cartesianTickCount: cartesianTickCount,
      vectorStartNorm: vectorStartNorm,
      vectorEndNorm: vectorEndNorm,
      bracketOrientation: bracketOrientation,
      polylinePoints: polylinePoints,
      polylineClosed: polylineClosed,
    );

    final hasRotation = rotationRadians.abs() > 1e-6;
    if (hasRotation) {
      final center = bounds.center;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(rotationRadians);
      canvas.translate(-center.dx, -center.dy);
    }

    // 1. Optional translucent fill (skipped automatically for open paths).
    if (fillColorArgb != null && spec.fillPolygons.isNotEmpty) {
      final fillPaint = Paint()
        ..color = Color(fillColorArgb).withValues(alpha: fillAlpha)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      for (final poly in spec.fillPolygons) {
        final path = _buildPath(poly);
        canvas.drawPath(path, fillPaint);
      }
    }

    // 2. Hidden 3D back/interior edges (always rendered dashed at subtle alpha).
    if (spec.hiddenStrokes.isNotEmpty) {
      final hiddenPaint = Paint()
        ..color = Color(strokeColorArgb).withValues(alpha: 0.58)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, strokeWidth * 0.85)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;
      final dashLen = math.max(3.5, strokeWidth * 2.2);
      final gapLen = math.max(3.0, strokeWidth * 1.9);
      for (final prim in spec.hiddenStrokes) {
        _drawDashedPolyline(
          canvas,
          prim,
          hiddenPaint,
          dashLen: dashLen,
          gapLen: gapLen,
        );
      }
    }

    // 3. Visible primary strokes honoring `lineStyle`.
    final strokePaint = Paint()
      ..color = Color(strokeColorArgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    for (final prim in spec.visibleStrokes) {
      switch (lineStyle) {
        case StrokeLineType.solid:
          canvas.drawPath(_buildPath(prim), strokePaint);
        case StrokeLineType.dashed:
          _drawDashedPolyline(
            canvas,
            prim,
            strokePaint,
            dashLen: math.max(6.0, strokeWidth * 3.4),
            gapLen: math.max(4.5, strokeWidth * 2.3),
          );
        case StrokeLineType.dotted:
          _drawDottedPolyline(
            canvas,
            prim,
            strokePaint,
            spacing: math.max(4.5, strokeWidth * 2.4),
          );
      }
    }

    if (hasRotation) {
      canvas.restore();
    }
  }

  static Path _buildPath(ShapePathPrimitive prim) {
    final path = Path();
    if (prim.points.isEmpty) return path;
    path.moveTo(prim.points[0].x, prim.points[0].y);
    for (var i = 1; i < prim.points.length; i++) {
      path.lineTo(prim.points[i].x, prim.points[i].y);
    }
    if (prim.closed) path.close();
    return path;
  }

  static void _drawDashedPolyline(
    Canvas canvas,
    ShapePathPrimitive prim,
    Paint paint, {
    required double dashLen,
    required double gapLen,
  }) {
    final pts = prim.points;
    if (pts.length < 2) return;
    final segCount = prim.closed ? pts.length : pts.length - 1;
    var drawing = true;
    var remaining = dashLen;

    for (var i = 0; i < segCount; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-4) continue;
      final ux = dx / len;
      final uy = dy / len;

      var cursor = 0.0;
      while (cursor < len) {
        final step = math.min(remaining, len - cursor);
        if (drawing) {
          canvas.drawLine(
            Offset(a.x + ux * cursor, a.y + uy * cursor),
            Offset(a.x + ux * (cursor + step), a.y + uy * (cursor + step)),
            paint,
          );
        }
        cursor += step;
        remaining -= step;
        if (remaining <= 1e-4) {
          drawing = !drawing;
          remaining = drawing ? dashLen : gapLen;
        }
      }
    }
  }

  static void _drawDottedPolyline(
    Canvas canvas,
    ShapePathPrimitive prim,
    Paint strokePaint, {
    required double spacing,
  }) {
    final pts = prim.points;
    if (pts.length < 2) return;
    final dotPaint = Paint()
      ..color = strokePaint.color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final radius = math.max(0.75, strokePaint.strokeWidth * 0.54);
    final segCount = prim.closed ? pts.length : pts.length - 1;

    var distSinceLast = spacing; // draw first dot at start
    for (var i = 0; i < segCount; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-4) continue;
      final ux = dx / len;
      final uy = dy / len;

      var cursor = 0.0;
      while (cursor < len) {
        final need = spacing - distSinceLast;
        if (need <= len - cursor) {
          cursor += math.max(0.0, need);
          canvas.drawCircle(
            Offset(a.x + ux * cursor, a.y + uy * cursor),
            radius,
            dotPaint,
          );
          distSinceLast = 0.0;
        } else {
          distSinceLast += (len - cursor);
          break;
        }
      }
    }
  }
}

/// CustomPainter wrapper for a single [ShapePageObject] inside `PageObjectsLayer`.
///
/// Note: rotation is applied by `_PageObjectItem` via `Transform.rotate` so
/// hit-testing, selection border, and content stay perfectly aligned.
final class SingleShapeObjectPainter extends CustomPainter {
  const SingleShapeObjectPainter({
    required this.shape,
    this.isDarkBackground = false,
  });

  final ShapePageObject shape;
  final bool isDarkBackground;

  @override
  void paint(Canvas canvas, Size size) {
    ShapeVectorPainter.drawShapeObject(
      canvas,
      shape,
      bounds: Offset.zero & size,
      isDarkBackground: isDarkBackground,
    );
  }

  @override
  bool shouldRepaint(covariant SingleShapeObjectPainter oldDelegate) {
    if (oldDelegate.isDarkBackground != isDarkBackground) return true;
    final a = oldDelegate.shape;
    final b = shape;
    if (identical(a, b)) return false;
    return a.shapeKind != b.shapeKind ||
        a.strokeColorArgb != b.strokeColorArgb ||
        a.colorFollowsTheme != b.colorFollowsTheme ||
        a.strokeWidth != b.strokeWidth ||
        a.fillColorArgb != b.fillColorArgb ||
        a.lineStyle != b.lineStyle ||
        a.width != b.width ||
        a.height != b.height ||
        a.cartesianAxesMode != b.cartesianAxesMode ||
        a.cartesianTickCount != b.cartesianTickCount ||
        a.vectorStartNorm != b.vectorStartNorm ||
        a.vectorEndNorm != b.vectorEndNorm ||
        a.bracketOrientation != b.bracketOrientation ||
        a.polylineClosed != b.polylineClosed ||
        !listEquals(a.polylinePoints, b.polylinePoints);
  }
}
