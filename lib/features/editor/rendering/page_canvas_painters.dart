// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../state/canvas_controller.dart';
import '../state/tools/polyline_draft_controller.dart';
import '../state/viewport_controller.dart';
import 'highlighter_compositor.dart';
import 'page_stroke_cache.dart';
import 'shape_object_painter.dart';
import 'stroke_renderer.dart';

/// Selects which committed ink sub-layer [CommittedInkPainter] renders.
enum CommittedInkLayer {
  /// Renders highlighters first, then opaque pen strokes on top.
  all,

  /// Renders only committed highlighter strokes (below live highlighter & pens).
  highlightersOnly,

  /// Renders only committed pen & pencil strokes (above highlighters).
  pensOnly,
}

/// Layer 2: draws the cached committed page strokes, using asynchronous
/// resolution-aware GPU raster textures ([PageStrokeCache]) when
/// [useRasterCache] is enabled on bounded pages, or cached vector [ui.Picture]s
/// ([PageInkCache]) as an instant fallback / exact vector path.
///
/// Replays highlighters first and opaque pen strokes second so ink and PDF text
/// stay crisp. Only repaints when [CanvasController.committedLayerVersion]
/// increments, when [isDarkBackground] changes, when switching pages, or once
/// when an async raster bake finishes — NEVER per-frame during pinch-zoom.
final class CommittedInkPainter extends CustomPainter {
  CommittedInkPainter({
    required this.controller,
    this.isDarkBackground = false,
    this.layer = CommittedInkLayer.all,
    this.unbounded = false,
    this.zoomListenable,
    this.isViewportInteracting,
    this.devicePixelRatio = 1.0,
    this.useRasterCache = false,
    this.allowZoomReschedule = true,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           controller.committedLayerVersion,
           controller.spaceCutActiveListenable,
           if (useRasterCache) controller.inkCache.strokeRasterCache,
         ]),
       );

  final CanvasController controller;
  final bool isDarkBackground;
  final CommittedInkLayer layer;
  final bool unbounded;
  final ValueListenable<double>? zoomListenable;
  final bool Function()? isViewportInteracting;
  final double devicePixelRatio;
  final bool useRasterCache;
  final bool allowZoomReschedule;

  @override
  void paint(Canvas canvas, Size size) {
    if (useRasterCache && !unbounded) {
      final logicalBounds = ui.Rect.fromLTWH(
        0,
        0,
        controller.document.pageWidth,
        controller.document.pageHeight,
      );
      final snapshot = controller.inkCache.strokeRasterCache.obtainOrSchedule(
        document: controller.document,
        logicalBounds: logicalBounds,
        zoomScale: zoomListenable?.value ?? 1.0,
        devicePixelRatio: devicePixelRatio,
        hiddenStrokeIds: controller.hiddenStrokeIds,
        isDarkBackground: isDarkBackground,
        isViewportInteracting: isViewportInteracting?.call() ?? false,
        allowZoomReschedule: allowZoomReschedule,
      );
      if (snapshot != null) {
        _drawRasterSnapshot(canvas, snapshot);
        return;
      }
    }

    final pictures = controller.inkCache.obtainPictures(
      controller.document,
      hiddenStrokeIds: controller.hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
      unbounded: unbounded,
    );
    switch (layer) {
      case CommittedInkLayer.all:
        canvas.drawPicture(pictures.highlighters);
        canvas.drawPicture(pictures.pens);
      case CommittedInkLayer.highlightersOnly:
        canvas.drawPicture(pictures.highlighters);
      case CommittedInkLayer.pensOnly:
        canvas.drawPicture(pictures.pens);
    }
  }

  void _drawRasterSnapshot(Canvas canvas, CachedRasterImages snapshot) {
    final dstRect = snapshot.logicalBounds;
    final pathCache = controller.inkCache.pathCache;
    if (layer == CommittedInkLayer.all ||
        layer == CommittedInkLayer.highlightersOnly) {
      final hlImg = snapshot.highlightersImage;
      if (hlImg != null) {
        final srcRect = ui.Rect.fromLTWH(
          0,
          0,
          hlImg.width.toDouble(),
          hlImg.height.toDouble(),
        );
        canvas.drawImageRect(
          hlImg,
          srcRect,
          dstRect,
          Paint()
            ..filterQuality = FilterQuality.medium
            ..blendMode = HighlighterCompositor.blendModeFor(
              isDarkBackground: isDarkBackground,
            ),
        );
      }
      if (snapshot.warmHighlighters.isNotEmpty) {
        StrokeRenderer.drawHighlighters(
          canvas,
          snapshot.warmHighlighters,
          isDarkBackground: isDarkBackground,
          pathCache: pathCache,
          clipBounds: dstRect,
        );
      }
    }
    if (layer == CommittedInkLayer.all || layer == CommittedInkLayer.pensOnly) {
      final penImg = snapshot.pensImage;
      if (penImg != null) {
        final srcRect = ui.Rect.fromLTWH(
          0,
          0,
          penImg.width.toDouble(),
          penImg.height.toDouble(),
        );
        canvas.drawImageRect(
          penImg,
          srcRect,
          dstRect,
          Paint()..filterQuality = FilterQuality.medium,
        );
      }
      if (snapshot.warmPens.isNotEmpty) {
        StrokeRenderer.drawPenStrokes(
          canvas,
          snapshot.warmPens,
          isDarkBackground: isDarkBackground,
          pathCache: pathCache,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CommittedInkPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.isDarkBackground != isDarkBackground ||
      oldDelegate.layer != layer ||
      oldDelegate.unbounded != unbounded ||
      oldDelegate.useRasterCache != useRasterCache ||
      oldDelegate.allowZoomReschedule != allowZoomReschedule ||
      oldDelegate.devicePixelRatio != devicePixelRatio ||
      oldDelegate.zoomListenable != zoomListenable;
}

/// Wraps any world-space [CustomPainter] so it paints inside a viewport-sized
/// [RepaintBoundary] transformed by [viewport.transformMatrix], ensuring
/// unbounded whiteboard strokes at arbitrary negative/positive coordinates
/// are never clipped or culled by fixed page bounds.
final class ViewportTransformPainter extends CustomPainter {
  ViewportTransformPainter({
    required this.viewport,
    required this.child,
    Listenable? childRepaint,
  }) : super(
         repaint: childRepaint == null
             ? viewport
             : Listenable.merge(<Listenable>[viewport, childRepaint]),
       );

  final ViewportController viewport;
  final CustomPainter child;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.transform(viewport.transformMatrix.storage);
    child.paint(canvas, size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ViewportTransformPainter oldDelegate) =>
      oldDelegate.viewport != viewport ||
      oldDelegate.child.runtimeType != child.runtimeType ||
      child.shouldRepaint(oldDelegate.child);
}

/// Layer 2a-live: draws ONLY the active live highlighter stroke between
/// committed highlighters and committed pen strokes so highlighter ink glides
/// immediately beneath pen strokes with zero visual jump on `PointerUp`.
final class ActiveHighlighterPainter extends CustomPainter {
  ActiveHighlighterPainter({
    required this.controller,
    this.isDarkBackground = false,
    this.unbounded = false,
  }) : super(repaint: controller.activeLayerListenable);

  final CanvasController controller;
  final bool isDarkBackground;
  final bool unbounded;

  @override
  void paint(Canvas canvas, Size size) {
    final style = controller.activeStyle;
    if (style == null ||
        !style.isHighlighter ||
        controller.activePoints.isEmpty) {
      return;
    }
    final clipBounds = unbounded
        ? null
        : ui.Rect.fromLTWH(
            0,
            0,
            controller.document.pageWidth,
            controller.document.pageHeight,
          );
    StrokeRenderer.drawRawStroke(
      canvas,
      controller.activePoints,
      style,
      prebuiltOutline: controller.activeOutline,
      isDarkBackground: isDarkBackground,
      clipBounds: clipBounds,
    );
  }

  @override
  bool shouldRepaint(covariant ActiveHighlighterPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.isDarkBackground != isDarkBackground ||
      oldDelegate.unbounded != unbounded;
}

/// Layer 3: ultra-lightweight painter for 120Hz active stroke preview,
/// Hold-to-Shape snap indicator, StrokeEraser cursor, Lasso overlay,
/// and preset shape drag preview.
final class ActiveOverlayPainter extends CustomPainter {
  ActiveOverlayPainter({
    required this.controller,
    this.isDarkBackground = false,
    this.includeHighlighter = true,
  }) : super(repaint: controller.activeLayerListenable);

  final CanvasController controller;
  final bool isDarkBackground;
  final bool includeHighlighter;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Live active stroke preview (or Hold-to-Shape adjusted stroke).
    final style = controller.activeStyle;
    if (style != null && controller.activePoints.isNotEmpty) {
      if (!style.isHighlighter || includeHighlighter) {
        if (controller.hasLiveBakedChunks) {
          final baked = controller.obtainLiveBakedPicture(
            isDarkBackground: isDarkBackground,
          );
          if (baked != null) {
            canvas.drawPicture(baked);
          }
        }
        StrokeRenderer.drawRawStroke(
          canvas,
          controller.activePoints,
          style,
          prebuiltOutline: controller.activeOutline,
          isDarkBackground: isDarkBackground,
        );
      }

      // Visual anchor/handle cue when snapped via Hold-to-Shape.
      final snapped = controller.recognizedShape;
      if (controller.isAdjustingHoldShape && snapped != null) {
        final handle = Offset(snapped.handle.x, snapped.handle.y);
        canvas.drawCircle(
          handle,
          5.5,
          Paint()
            ..color = const Color(0xFF2563EB).withValues(alpha: 0.25)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          handle,
          3.2,
          Paint()
            ..color = const Color(0xFF2563EB)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }

    // 2. Preset Shape live drag preview.
    final shapePreview = controller.activeShapePreview;
    if (shapePreview != null) {
      ShapeVectorPainter.drawShapeObject(
        canvas,
        shapePreview,
        bounds: Rect.fromLTWH(
          shapePreview.x,
          shapePreview.y,
          shapePreview.width,
          shapePreview.height,
        ),
        isDarkBackground: isDarkBackground,
        applyRotation: true,
      );
    }

    // 2b. Live interactive Polyline draft preview (zero setState()).
    final polylineDraft = controller.polylineDraft;
    if (polylineDraft.isActive) {
      _paintPolylineDraft(canvas, polylineDraft);
    }

    // 3. Bi-color eraser cursor ring (amber for Precision, red for Standard)
    //    with outer dark + inner light high-contrast rings and 2px center
    //    crosshair so it remains crisp on both white/cream and dark paper.
    final cursor = controller.eraserCursor;
    if (cursor != null) {
      final center = Offset(cursor.x, cursor.y);
      final r = controller.eraserRadius;
      final isPrecision = controller.eraserCursorMode == EraserMode.precision;
      final accent = isPrecision
          ? const Color(0xFFFF9800)
          : const Color(0xFFF44336);
      final fillAlpha = controller.isEraserActivelyDragging ? 0.16 : 0.09;

      // Translucent mode tint fill.
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = accent.withValues(alpha: fillAlpha)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
      // Outer high-contrast dark ring (visible on light paper).
      canvas.drawCircle(
        center,
        r + 0.75,
        Paint()
          ..color = const Color(0xFF0F172A).withValues(alpha: 0.82)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..isAntiAlias = true,
      );
      // Inner high-contrast light ring (visible on dark paper).
      canvas.drawCircle(
        center,
        (r - 0.75).clamp(1.0, double.infinity),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..isAntiAlias = true,
      );
      // Colored mode indicator ring right on the true eraser radius.
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = accent.withValues(alpha: 0.88)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15
          ..isAntiAlias = true,
      );

      // 2px center crosshair (dark halo + light core for dual-surface contrast).
      const crossHalf = 2.0;
      final crossHalo = Paint()
        ..color = const Color(0xFF0F172A).withValues(alpha: 0.85)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      final crossCore = Paint()
        ..color = Colors.white.withValues(alpha: 0.95)
        ..strokeWidth = 1.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(center.dx - crossHalf, center.dy),
        Offset(center.dx + crossHalf, center.dy),
        crossHalo,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy - crossHalf),
        Offset(center.dx, center.dy + crossHalf),
        crossHalo,
      );
      canvas.drawLine(
        Offset(center.dx - crossHalf, center.dy),
        Offset(center.dx + crossHalf, center.dy),
        crossCore,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy - crossHalf),
        Offset(center.dx, center.dy + crossHalf),
        crossCore,
      );
    }

    // 5. Live lasso drawing marquee (Freehand polygon or Rectangular box).
    final rectPreview = controller.lassoRectPreview;
    if (rectPreview != null) {
      final r = Rect.fromLTRB(
        rectPreview.left,
        rectPreview.top,
        rectPreview.right,
        rectPreview.bottom,
      );
      final path = ui.Path()..addRect(r);
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF2563EB).withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      _drawDashedPath(
        canvas,
        path,
        Paint()
          ..color = const Color(0xFF2563EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    } else {
      final trail = controller.lassoTrail;
      if (trail.length >= 2) {
        final path = ui.Path()..moveTo(trail.first.x, trail.first.y);
        for (var i = 1; i < trail.length; i++) {
          path.lineTo(trail[i].x, trail[i].y);
        }
        path.close();

        canvas.drawPath(
          path,
          Paint()
            ..color = const Color(0xFF2563EB).withValues(alpha: 0.08)
            ..style = PaintingStyle.fill,
        );
        _drawDashedPath(
          canvas,
          path,
          Paint()
            ..color = const Color(0xFF2563EB)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }

    // 6. Live transformed lasso strokes (drag, proportional resize, or 15° rotate).
    //    Replays a cached ui.Picture in O(1) per frame instead of rebuilding
    //    stroke paths on every 60–120 Hz drag tick.
    final liveTransform = controller.lassoLiveTransform;
    final draggedStrokes = controller.lassoDraggedStrokes;
    if (draggedStrokes.isNotEmpty) {
      canvas.save();
      canvas.transform(_transform2DToMatrix4(liveTransform));
      final lassoPicture = controller.inkCache.obtainLassoPicture(
        draggedStrokes,
        isDarkBackground: isDarkBackground,
      );
      canvas.drawPicture(lassoPicture);
      canvas.restore();
    } else {
      controller.inkCache.releaseLassoPicture();
    }

    // 7. Active lasso selection frame, 4 zoom-invariant corner handles,
    //    auto-flipping rotation stem, and lock badge.
    final selection = controller.advancedLassoSelection;
    if (selection.isNotEmpty) {
      final zoom = controller.lassoZoomHint;
      final isAllLocked =
          selection.allObjectsLocked && selection.strokeIds.isEmpty;
      final accentColor = isAllLocked
          ? const Color(0xFFF59E0B)
          : const Color(0xFF2563EB);

      canvas.save();
      if (controller.isLassoTransforming) {
        canvas.transform(_transform2DToMatrix4(liveTransform));
      }

      final frame = AdvancedLassoEngine.selectionFrameRect(selection.bounds);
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
      _drawDashedPath(
        canvas,
        boxPath,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.4 / zoom.clamp(0.5, 3.0)).clamp(0.8, 2.5)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );

      final handleRadius = AdvancedLassoEngine.handleVisualRadiusForZoom(zoom);
      final handleStroke = (1.8 / zoom.clamp(0.5, 3.0)).clamp(0.8, 3.0);

      if (selection.hasUnlockedContent) {
        // Rotation stem + circular handle with rotation arrow icon
        // (flips downward when selection is near top of page).
        final stemAnchor = AdvancedLassoEngine.rotationStemAnchor(
          selection.bounds,
          zoom: zoom,
        );
        final stemPos = AdvancedLassoEngine.handlePosition(
          selection.bounds,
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
        _drawRotationHandle(
          canvas,
          Offset(stemPos.x, stemPos.y),
          radius: handleRadius * 1.65,
          fill: accentColor,
          border: Colors.white,
          strokeWidth: handleStroke,
        );

        // 4 corner proportional resize handles.
        for (final corner in const <LassoHandleKind>[
          LassoHandleKind.topLeft,
          LassoHandleKind.topRight,
          LassoHandleKind.bottomRight,
          LassoHandleKind.bottomLeft,
        ]) {
          final pos = AdvancedLassoEngine.handlePosition(
            selection.bounds,
            corner,
            zoom: zoom,
          );
          _drawHandleDot(
            canvas,
            Offset(pos.x, pos.y),
            radius: handleRadius,
            fill: accentColor,
            border: Colors.white,
            strokeWidth: handleStroke,
          );
        }
      }

      // Discreet lock indicator pill when selection includes locked objects.
      if (selection.hasLockedObjects) {
        final badgeRadius = handleRadius * 1.25;
        final badgeCenter = Offset(frame.right, frame.top);
        _drawHandleDot(
          canvas,
          badgeCenter,
          radius: badgeRadius,
          fill: const Color(0xFFF59E0B),
          border: Colors.white,
          strokeWidth: handleStroke * 0.85,
        );
      }

      canvas.restore();

      // Live rotation angle readout pill while rotating.
      final rotDeg = controller.lassoLiveRotationDegrees;
      if (rotDeg != null) {
        final center = selection.bounds.center;
        final rounded = rotDeg.round();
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
        )..layout();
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
      }
    }
  }

  static Float64List _transform2DToMatrix4(Transform2D t) =>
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

  static void _drawRotationHandle(
    Canvas canvas,
    Offset center, {
    required double radius,
    required Color fill,
    required Color border,
    required double strokeWidth,
  }) {
    // Soft outer halo shadow for high legibility on light & dark paper.
    canvas.drawCircle(
      center,
      radius + strokeWidth * 0.65,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    _drawHandleDot(
      canvas,
      center,
      radius: radius,
      fill: fill,
      border: border,
      strokeWidth: strokeWidth,
    );

    // Pure-vector clockwise circular rotation arrow icon inside the handle.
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

    // Arrowhead at the end of the arc.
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

  static void _drawHandleDot(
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

  void _paintPolylineDraft(Canvas canvas, PolylineDraftController draft) {
    final verts = draft.vertices;
    if (verts.isEmpty) return;

    final ts = draft.toolState;
    final strokeArgb = (ts?.shapeColorFollowsTheme ?? true)
        ? (isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24)
        : (ts?.shapeColorArgb ?? 0xFF1A1D24);
    final strokeWidth = ts?.shapeStrokeWidth ?? 2.5;
    final lineStyle = ts?.shapeLineStyle ?? StrokeLineType.solid;
    final strokeColor = Color(strokeArgb);

    if (verts.length >= 2) {
      final path = ui.Path()..moveTo(verts.first.x, verts.first.y);
      for (var i = 1; i < verts.length; i++) {
        path.lineTo(verts[i].x, verts[i].y);
      }
      final paint = Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;
      switch (lineStyle) {
        case StrokeLineType.solid:
          canvas.drawPath(path, paint);
        case StrokeLineType.dashed:
          _drawDashedPath(canvas, path, paint);
        case StrokeLineType.dotted:
          _drawDottedPath(
            canvas,
            path,
            color: strokeColor,
            strokeWidth: strokeWidth,
          );
      }
    }

    // Subtle dashed rubber-band segment from the last vertex to hover cursor.
    final hover = draft.hoverPoint;
    if (hover != null) {
      final rubberPath = ui.Path()
        ..moveTo(verts.last.x, verts.last.y)
        ..lineTo(hover.x, hover.y);
      _drawDashedPath(
        canvas,
        rubberPath,
        Paint()
          ..color = strokeColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.2, strokeWidth * 0.8)
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true,
      );
    }

    // Crisp circular vertex handles; highlight vertex 0 when >= 3 vertices
    // to indicate the close-loop snap target.
    final canClose = verts.length >= 3;
    for (var i = 0; i < verts.length; i++) {
      final center = Offset(verts[i].x, verts[i].y);
      final isFirstCloseTarget = canClose && i == 0;
      if (isFirstCloseTarget) {
        canvas.drawCircle(
          center,
          7.5,
          Paint()
            ..color = const Color(0xFF10B981).withValues(alpha: 0.22)
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
        canvas.drawCircle(
          center,
          7.5,
          Paint()
            ..color = const Color(0xFF10B981)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..isAntiAlias = true,
        );
      }
      _drawHandleDot(
        canvas,
        center,
        radius: isFirstCloseTarget ? 4.2 : 3.6,
        fill: isFirstCloseTarget
            ? const Color(0xFF10B981)
            : const Color(0xFF2563EB),
        border: Colors.white,
        strokeWidth: 1.4,
      );
    }
  }

  static void _drawDottedPath(
    Canvas canvas,
    ui.Path source, {
    required Color color,
    required double strokeWidth,
  }) {
    final spacing = math.max(4.5, strokeWidth * 2.4);
    final radius = math.max(0.75, strokeWidth * 0.54);
    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    for (final metric in source.computeMetrics()) {
      var dist = 0.0;
      while (dist <= metric.length) {
        final tangent = metric.getTangentForOffset(dist);
        if (tangent != null) {
          canvas.drawCircle(tangent.position, radius, dotPaint);
        }
        dist += spacing;
      }
    }
  }

  static void _drawDashedPath(Canvas canvas, ui.Path source, Paint paint) {
    const dashLen = 6.0;
    const gapLen = 4.0;
    for (final metric in source.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final end = (dist + dashLen).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(dist, end), paint);
        dist += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant ActiveOverlayPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.isDarkBackground != isDarkBackground ||
      oldDelegate.includeHighlighter != includeHighlighter;
}

/// Dedicated ultra-lightweight painter for the ephemeral red Laser Pointer
/// trail, isolated inside its own [RepaintBoundary] with zero per-segment
/// `MaskFilter.blur` passes.
final class LaserOverlayPainter extends CustomPainter {
  LaserOverlayPainter({required this.controller})
    : super(repaint: controller.laserLayerListenable);

  final CanvasController controller;

  @override
  void paint(Canvas canvas, Size size) {
    final now = DateTime.now().millisecondsSinceEpoch;
    controller.pruneExpiredLaserSamples(now);
    final samples = controller.laserSamples;
    if (samples.isEmpty) return;

    const lifetime = CanvasController.laserLifetimeMs;

    // Group consecutive segments into 4 fading opacity buckets so the entire
    // trail renders with only a handful of lightweight Path draws (no blur).
    const bucketCount = 4;
    final bucketPaths = List<ui.Path>.generate(bucketCount, (_) => ui.Path());
    final bucketHasSegments = List<bool>.filled(bucketCount, false);

    for (var i = 1; i < samples.length; i++) {
      final curr = samples[i];
      if (curr.isBreak) continue;
      final prev = samples[i - 1];
      final life = (1.0 - (now - curr.createdAtMs) / lifetime).clamp(0.0, 1.0);
      if (life <= 0.01) continue;

      final bIdx = (life * bucketCount).floor().clamp(0, bucketCount - 1);
      final path = bucketPaths[bIdx];
      path.moveTo(prev.position.x, prev.position.y);
      path.lineTo(curr.position.x, curr.position.y);
      bucketHasSegments[bIdx] = true;
    }

    final outerHaloPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final innerCorePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    for (var b = 0; b < bucketCount; b++) {
      if (!bucketHasSegments[b]) continue;
      final t = (b + 0.65) / bucketCount; // 0.16 .. 0.91

      // Pass 1: Wide translucent red outer halo (zero blur overhead).
      outerHaloPaint
        ..color = const Color(0xFFFF1E1E).withValues(alpha: t * 0.28)
        ..strokeWidth = 7.5 + 5.5 * t;
      canvas.drawPath(bucketPaths[b], outerHaloPaint);

      // Pass 2: Crisp luminous red/white core.
      innerCorePaint
        ..color = Color.lerp(
          const Color(0xFFFF3B30),
          Colors.white,
          t * 0.58,
        )!.withValues(alpha: (t * 0.96).clamp(0.0, 1.0))
        ..strokeWidth = 2.0 + 1.8 * t;
      canvas.drawPath(bucketPaths[b], innerCorePaint);
    }

    // Lightweight concentric glowing tip dot at newest sample.
    final tip = samples.last;
    final tipLife = (1.0 - (now - tip.createdAtMs) / lifetime).clamp(0.0, 1.0);
    if (tipLife > 0.05) {
      final tipOffset = Offset(tip.position.x, tip.position.y);
      canvas.drawCircle(
        tipOffset,
        9.0 * tipLife,
        Paint()
          ..color = const Color(0xFFFF1E1E).withValues(alpha: tipLife * 0.24),
      );
      canvas.drawCircle(
        tipOffset,
        5.2 * tipLife,
        Paint()
          ..color = const Color(0xFFFF2D2D).withValues(alpha: tipLife * 0.55),
      );
      canvas.drawCircle(
        tipOffset,
        2.8 * tipLife,
        Paint()..color = Colors.white.withValues(alpha: tipLife),
      );
    }
  }

  @override
  bool shouldRepaint(covariant LaserOverlayPainter oldDelegate) =>
      oldDelegate.controller != controller;
}
