// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../state/canvas_controller.dart';

/// Layer 3a: Dedicated zero-`setState` overlay painter for the SpaceCut
/// ("Insert / Compact Vertical Space") tool.
///
/// Repaints exclusively on [CanvasController.spaceCutPreview] ticks during an
/// active vertical drag, rendering:
/// 1. All affected strokes translated live by `preview.deltaY` (highlighters
///    beneath pen strokes to match committed ink layering).
/// 2. A translucent accent band between the original cut line (`cutY`) and the
///    live drag position (`currentY`) — blue when opening space, amber when
///    compacting space.
/// 3. Full-width zoom-invariant dashed horizontal guide lines at `cutY` and
///    `currentY`.
/// 4. A centered high-contrast numeric delta pill (`↓ +120 pt` / `↑ -48 pt`)
///    paired with a circular directional grip badge on the active cut line.
final class SpaceCutOverlayPainter extends CustomPainter {
  SpaceCutOverlayPainter({
    required this.controller,
    required this.isDarkBackground,
    this.zoomListenable,
    this.readZoom,
    this.visibleWorldRect,
    this.readVisibleWorldRect,
    required this.formatDeltaLabel,
  }) : assert(
         zoomListenable != null || readZoom != null,
         'Either zoomListenable or readZoom must be provided',
       ),
       super(repaint: controller.spaceCutPreview);

  final CanvasController controller;
  final bool isDarkBackground;
  final ValueListenable<double>? zoomListenable;
  final double Function()? readZoom;
  final Rect? visibleWorldRect;
  final Rect Function()? readVisibleWorldRect;
  final String Function(String delta) formatDeltaLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final preview = controller.spaceCutPreview.value;
    if (preview == null) {
      controller.inkCache.releaseSpaceCutPicture();
      return;
    }

    // 1. Live shifted strokes preview (highlighters first, then pens) replayed
    //    from a cached ui.Picture in O(1) per drag frame.
    final strokes = controller.spaceCutAffectedStrokes;
    if (strokes.isNotEmpty) {
      canvas.save();
      canvas.translate(0.0, preview.deltaY);
      final picture = controller.inkCache.obtainSpaceCutPicture(
        strokes,
        isDarkBackground: isDarkBackground,
      );
      canvas.drawPicture(picture);
      canvas.restore();
    } else {
      controller.inkCache.releaseSpaceCutPicture();
    }

    // 2. Semantic accent palette: blue when opening space, amber when compacting.
    final isOpening = preview.deltaY >= 0.0;
    final accent = isOpening
        ? (isDarkBackground ? const Color(0xFF60A5FA) : const Color(0xFF2563EB))
        : (isDarkBackground
              ? const Color(0xFFFBBF24)
              : const Color(0xFFD97706));

    final currentY = preview.currentY;
    final hasDelta = preview.deltaY.abs() > 0.5;
    final rawBounds =
        visibleWorldRect ??
        readVisibleWorldRect?.call() ??
        Rect.fromLTWH(0.0, 0.0, size.width, size.height);
    final worldRect =
        (rawBounds.width > 0.0 &&
            rawBounds.height > 0.0 &&
            rawBounds.left.isFinite &&
            rawBounds.top.isFinite &&
            rawBounds.right.isFinite &&
            rawBounds.bottom.isFinite)
        ? rawBounds
        : Rect.fromLTWH(0.0, 0.0, size.width, size.height);

    // 3. Translucent vertical band between cutY and currentY.
    if (hasDelta) {
      final topY = math.min(preview.cutY, currentY);
      final bottomY = math.max(preview.cutY, currentY);
      canvas.drawRect(
        Rect.fromLTRB(worldRect.left, topY, worldRect.right, bottomY),
        Paint()
          ..color = accent.withValues(alpha: isDarkBackground ? 0.18 : 0.12)
          ..style = PaintingStyle.fill,
      );
    }

    // 4. Zoom-invariant full-width dashed horizontal cut lines.
    final rawZoom = zoomListenable?.value ?? readZoom?.call() ?? 1.0;
    final safeZoom = rawZoom.clamp(0.5, 3.0);
    final invZoom = 1.0 / safeZoom;
    final lineStrokeWidth = (1.6 * invZoom).clamp(0.8, 3.2);
    final dashLen = (8.0 * invZoom).clamp(4.0, 16.0);
    final gapLen = (5.0 * invZoom).clamp(2.5, 10.0);

    _drawHorizontalDashedLine(
      canvas,
      y: preview.cutY,
      startX: worldRect.left,
      endX: worldRect.right,
      dashLen: dashLen,
      gapLen: gapLen,
      paint: Paint()
        ..color = accent.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineStrokeWidth
        ..strokeCap = StrokeCap.round,
    );

    if (hasDelta) {
      _drawHorizontalDashedLine(
        canvas,
        y: currentY,
        startX: worldRect.left,
        endX: worldRect.right,
        dashLen: dashLen,
        gapLen: gapLen,
        paint: Paint()
          ..color = accent.withValues(alpha: 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineStrokeWidth
          ..strokeCap = StrokeCap.round,
      );
    }

    // 5. Centered numeric delta pill & circular directional grip badge.
    final rounded = preview.deltaY.round();
    final signed = rounded > 0 ? '+$rounded' : '$rounded';
    final arrow = rounded > 0 ? '↓' : (rounded < 0 ? '↑' : '↕');
    final text = '$arrow ${formatDeltaLabel(signed)}';

    final fontSize = (12.0 * invZoom).clamp(7.0, 22.0);
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    final Rect pillRect;
    final double centerY;
    final double gripRadius = (8.5 * invZoom).clamp(4.5, 16.0);
    final double gripGap = (6.0 * invZoom).clamp(3.0, 12.0);
    final double margin = (6.0 * invZoom).clamp(3.0, 12.0);
    try {
      tp.layout();

      final padX = (9.0 * invZoom).clamp(4.5, 16.0);
      final padY = (4.5 * invZoom).clamp(2.5, 9.0);
      final pillWidth = tp.width + padX * 2.0;
      final pillHeight = tp.height + padY * 2.0;
      final pillRadius = (pillHeight * 0.5).clamp(6.0, 18.0);

      final halfBadgeExtent = math.max(pillHeight * 0.5, gripRadius);
      final minCenterY = worldRect.top + halfBadgeExtent + margin;
      final maxCenterY = math.max(
        minCenterY,
        worldRect.bottom - halfBadgeExtent - margin,
      );
      centerY = currentY.clamp(minCenterY, maxCenterY).toDouble();
      final centerX = worldRect.center.dx;

      pillRect = Rect.fromCenter(
        center: Offset(centerX, centerY),
        width: pillWidth,
        height: pillHeight,
      );
      final pillRRect = RRect.fromRectAndRadius(
        pillRect,
        Radius.circular(pillRadius),
      );

      canvas.drawRRect(
        pillRRect,
        Paint()
          ..color = const Color(0xFF0F172A).withValues(alpha: 0.92)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRRect(
        pillRRect,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.4 * invZoom).clamp(0.8, 2.6)
          ..isAntiAlias = true,
      );
      tp.paint(
        canvas,
        Offset(centerX - tp.width * 0.5, centerY - tp.height * 0.5),
      );
    } finally {
      tp.dispose();
    }

    // Circular directional grip badge to the left of the pill on the cut line.
    final minGripX = worldRect.left + gripRadius + margin;
    final gripCenterX = math.max(
      minGripX,
      pillRect.left - gripGap - gripRadius,
    );
    final gripCenter = Offset(gripCenterX, centerY);
    _drawDirectionalGripBadge(
      canvas,
      center: gripCenter,
      radius: gripRadius,
      accent: accent,
      borderWidth: (1.5 * invZoom).clamp(0.8, 2.8),
      directionSign: rounded.sign,
    );
  }

  static void _drawHorizontalDashedLine(
    Canvas canvas, {
    required double y,
    required double startX,
    required double endX,
    required double dashLen,
    required double gapLen,
    required Paint paint,
  }) {
    if (endX <= startX) return;
    final path = ui.Path();
    final step = dashLen + gapLen;
    for (var x = startX; x < endX; x += step) {
      final segEndX = math.min(x + dashLen, endX);
      path.moveTo(x, y);
      path.lineTo(segEndX, y);
    }
    canvas.drawPath(path, paint);
  }

  static void _drawDirectionalGripBadge(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color accent,
    required double borderWidth,
    required int directionSign,
  }) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = accent
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth
        ..isAntiAlias = true,
    );

    final chevronPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = (radius * 0.22).clamp(1.0, 2.8)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final halfW = radius * 0.34;
    final tipOffset = radius * 0.42;
    final innerOffset = radius * 0.12;

    if (directionSign >= 0) {
      // Downward chevron.
      final yBase = directionSign > 0
          ? center.dy - innerOffset
          : center.dy + innerOffset;
      final yTip = directionSign > 0
          ? center.dy + tipOffset * 0.72
          : center.dy + tipOffset;
      final downPath = ui.Path()
        ..moveTo(center.dx - halfW, yBase)
        ..lineTo(center.dx, yTip)
        ..lineTo(center.dx + halfW, yBase);
      canvas.drawPath(downPath, chevronPaint);
    }
    if (directionSign <= 0) {
      // Upward chevron.
      final yBase = directionSign < 0
          ? center.dy + innerOffset
          : center.dy - innerOffset;
      final yTip = directionSign < 0
          ? center.dy - tipOffset * 0.72
          : center.dy - tipOffset;
      final upPath = ui.Path()
        ..moveTo(center.dx - halfW, yBase)
        ..lineTo(center.dx, yTip)
        ..lineTo(center.dx + halfW, yBase);
      canvas.drawPath(upPath, chevronPaint);
    }
  }

  @override
  bool shouldRepaint(covariant SpaceCutOverlayPainter oldDelegate) {
    if (oldDelegate.controller != controller ||
        oldDelegate.isDarkBackground != isDarkBackground ||
        oldDelegate.visibleWorldRect != visibleWorldRect ||
        oldDelegate.readVisibleWorldRect != readVisibleWorldRect) {
      return true;
    }
    if (zoomListenable != null || oldDelegate.zoomListenable != null) {
      if (oldDelegate.zoomListenable != zoomListenable) return true;
    } else if (oldDelegate.readZoom?.call() != readZoom?.call()) {
      return true;
    }
    return oldDelegate.formatDeltaLabel('0') != formatDeltaLabel('0');
  }
}
