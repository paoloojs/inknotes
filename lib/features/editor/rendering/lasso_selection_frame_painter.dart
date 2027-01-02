// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/advanced_lasso.dart';
import '../state/canvas_controller.dart';

/// Pure vector drawing helpers for the active Advanced Lasso selection frame,
/// 4 zoom-invariant corner handles, rotation stem + circular arrow handle,
/// lock badge, and live rotation angle pill.
///
/// Supports both axis-aligned multi-item/stroke selections and oriented
/// bounding box ([LassoOrientedBox]) frames for single rotated [PageObject]s.
abstract final class LassoSelectionFramePainter {
  /// Paints the active Lasso selection box and handles onto [canvas].
  static void paintActiveSelection(
    Canvas canvas, {
    required CanvasController controller,
    required Transform2D liveTransform,
  }) {
    final selection = controller.advancedLassoSelection;
    if (selection.isEmpty) return;

    final zoom = controller.lassoZoomHint;
    final isAllLocked =
        selection.allObjectsLocked && selection.strokeIds.isEmpty;
    final accentColor = isAllLocked
        ? const Color(0xFFF59E0B)
        : const Color(0xFF2563EB);
    final obb = selection.orientedBox;

    canvas.save();
    if (controller.isLassoTransforming) {
      canvas.transform(transform2DToMatrix4(liveTransform));
    }
    _paintFrameInLocalSpace(
      canvas,
      bounds: obb?.unrotatedBounds ?? selection.bounds,
      orientedBox: obb,
      zoom: zoom,
      accentColor: accentColor,
      showTransformHandles: selection.hasUnlockedContent,
      showRotateStem: selection.hasUnlockedContent,
      hasLockedObjects: selection.hasLockedObjects,
    );
    canvas.restore();

    final rotDeg = controller.lassoLiveRotationDegrees;
    if (rotDeg != null) {
      final center = obb?.center ?? selection.bounds.center;
      _paintRotationAnglePill(canvas, center: center, deg: rotDeg, zoom: zoom);
    }
  }

  /// Paints the selection frame + corner dots during cross-page Lasso drag.
  static void paintCrossPageSelectionFrame(
    Canvas canvas, {
    required Rect2D selectionBounds,
    required LassoOrientedBox? orientedBox,
    required bool allObjectsLocked,
    required bool hasDraggedStrokes,
    required bool hasLockedObjects,
    required double zoom,
  }) {
    final isAllLocked = allObjectsLocked && !hasDraggedStrokes;
    final accentColor = isAllLocked
        ? const Color(0xFFF59E0B)
        : const Color(0xFF2563EB);
    canvas.save();
    _paintFrameInLocalSpace(
      canvas,
      bounds: orientedBox?.unrotatedBounds ?? selectionBounds,
      orientedBox: orientedBox,
      zoom: zoom,
      accentColor: accentColor,
      showTransformHandles: true,
      showRotateStem: false,
      hasLockedObjects: hasLockedObjects,
    );
    canvas.restore();
  }

  static void _paintFrameInLocalSpace(
    Canvas canvas, {
    required Rect2D bounds,
    required LassoOrientedBox? orientedBox,
    required double zoom,
    required Color accentColor,
    required bool showTransformHandles,
    required bool showRotateStem,
    required bool hasLockedObjects,
  }) {
    if (orientedBox != null && orientedBox.rotationRadians != 0.0) {
      final c = orientedBox.center;
      canvas.translate(c.x, c.y);
      canvas.rotate(orientedBox.rotationRadians);
      canvas.translate(-c.x, -c.y);
    }

    final frame = AdvancedLassoEngine.selectionFrameRect(bounds);
    final rect = Rect.fromLTRB(
      frame.left,
      frame.top,
      frame.right,
      frame.bottom,
    );
    final boxPath = ui.Path()
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)));

    canvas.drawPath(
      boxPath,
      Paint()
        ..color = accentColor.withValues(alpha: 0.06)
        ..style = PaintingStyle.fill,
    );
    drawDashedPath(
      canvas,
      boxPath,
      Paint()
        ..color = accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.4 / zoom.clamp(0.5, 3.0)).clamp(0.8, 2.5)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
      zoom: zoom,
    );

    final handleRadius = AdvancedLassoEngine.handleVisualRadiusForZoom(zoom);
    final handleStroke = (1.8 / zoom.clamp(0.5, 3.0)).clamp(0.8, 3.0);

    if (showTransformHandles) {
      if (showRotateStem) {
        final stemAnchor = orientedBox != null
            ? orientedBox.localRotationStemAnchor(zoom: zoom)
            : AdvancedLassoEngine.rotationStemAnchor(bounds, zoom: zoom);
        final stemPos = orientedBox != null
            ? orientedBox.localHandlePosition(
                LassoHandleKind.rotateStem,
                zoom: zoom,
              )
            : AdvancedLassoEngine.handlePosition(
                bounds,
                LassoHandleKind.rotateStem,
                zoom: zoom,
              );
        canvas.drawLine(
          Offset(stemAnchor.x, stemAnchor.y),
          Offset(stemPos.x, stemPos.y),
          Paint()
            ..color = accentColor
            ..strokeWidth = handleStroke
            ..strokeCap = StrokeCap.round,
        );
        drawRotationHandle(
          canvas,
          Offset(stemPos.x, stemPos.y),
          radius: handleRadius * 1.65,
          fill: accentColor,
          border: Colors.white,
          strokeWidth: handleStroke,
        );
      }

      for (final corner in const <LassoHandleKind>[
        LassoHandleKind.topLeft,
        LassoHandleKind.topRight,
        LassoHandleKind.bottomRight,
        LassoHandleKind.bottomLeft,
      ]) {
        final pos = orientedBox != null
            ? orientedBox.localHandlePosition(corner, zoom: zoom)
            : AdvancedLassoEngine.handlePosition(bounds, corner, zoom: zoom);
        drawHandleDot(
          canvas,
          Offset(pos.x, pos.y),
          radius: handleRadius,
          fill: accentColor,
          border: Colors.white,
          strokeWidth: handleStroke,
        );
      }
    }

    if (hasLockedObjects) {
      drawHandleDot(
        canvas,
        Offset(frame.right, frame.top),
        radius: handleRadius * 1.25,
        fill: const Color(0xFFF59E0B),
        border: Colors.white,
        strokeWidth: handleStroke * 0.85,
      );
    }
  }

  static void _paintRotationAnglePill(
    Canvas canvas, {
    required Vec2 center,
    required double deg,
    required double zoom,
  }) {
    final rounded = deg.round();
    final label = '${rounded == 0 ? 0 : rounded}°';
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: (11.5 / zoom.clamp(0.5, 3.0)).clamp(6.0, 20.0),
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    try {
      tp.layout();
      final padX = (6.0 / zoom.clamp(0.5, 3.0)).clamp(3.0, 12.0);
      final padY = (3.0 / zoom.clamp(0.5, 3.0)).clamp(1.5, 6.0);
      final pill = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(center.x, center.y),
          width: tp.width + padX * 2,
          height: tp.height + padY * 2,
        ),
        Radius.circular((8.0 / zoom.clamp(0.5, 3.0)).clamp(4.0, 14.0)),
      );
      canvas.drawRRect(
        pill,
        Paint()..color = const Color(0xFF0F172A).withValues(alpha: 0.88),
      );
      tp.paint(
        canvas,
        Offset(center.x - tp.width * 0.5, center.y - tp.height * 0.5),
      );
    } finally {
      tp.dispose();
    }
  }

  static Float64List transform2DToMatrix4(Transform2D t) =>
      Float64List.fromList(<double>[
        t.a,
        t.b,
        0.0,
        0.0,
        t.c,
        t.d,
        0.0,
        0.0,
        0.0,
        0.0,
        1.0,
        0.0,
        t.tx,
        t.ty,
        0.0,
        1.0,
      ]);

  static void drawRotationHandle(
    Canvas canvas,
    Offset center, {
    required double radius,
    required Color fill,
    required Color border,
    required double strokeWidth,
  }) {
    canvas.drawCircle(
      center,
      radius + strokeWidth * 0.65,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    drawHandleDot(
      canvas,
      center,
      radius: radius,
      fill: fill,
      border: border,
      strokeWidth: strokeWidth,
    );

    final iconR = radius * 0.46;
    final iconStroke = (radius * 0.17).clamp(0.8, 3.0);
    final iconPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = iconStroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    const startAngle = -math.pi * 0.65;
    const sweepAngle = math.pi * 1.45;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: iconR),
      startAngle,
      sweepAngle,
      false,
      iconPaint,
    );

    final endAngle = startAngle + sweepAngle;
    final tip = Offset(
      center.dx + iconR * math.cos(endAngle),
      center.dy + iconR * math.sin(endAngle),
    );
    final tangentAngle = endAngle + math.pi * 0.5;
    final headLen = iconR * 0.68;
    final wingA = Offset(
      tip.dx - headLen * math.cos(tangentAngle - 0.65),
      tip.dy - headLen * math.sin(tangentAngle - 0.65),
    );
    final wingB = Offset(
      tip.dx - headLen * math.cos(tangentAngle + 0.65),
      tip.dy - headLen * math.sin(tangentAngle + 0.65),
    );
    final headPath = ui.Path()
      ..moveTo(wingA.dx, wingA.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(wingB.dx, wingB.dy);
    canvas.drawPath(headPath, iconPaint);
  }

  static void drawHandleDot(
    Canvas canvas,
    Offset center, {
    required double radius,
    required Color fill,
    required Color border,
    required double strokeWidth,
  }) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = fill
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..isAntiAlias = true,
    );
  }

  static void drawDashedPath(
    Canvas canvas,
    ui.Path source,
    Paint paint, {
    double zoom = 1.0,
  }) {
    final invZoom = 1.0 / zoom.clamp(0.5, 3.0);
    final dashLen = (6.0 * invZoom).clamp(2.0, 18.0);
    final gapLen = (4.0 * invZoom).clamp(1.5, 12.0);
    final dashed = ui.Path();
    for (final metric in source.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final end = (dist + dashLen).clamp(0.0, metric.length);
        dashed.addPath(metric.extractPath(dist, end), Offset.zero);
        dist += dashLen + gapLen;
      }
    }
    canvas.drawPath(dashed, paint);
  }
}
