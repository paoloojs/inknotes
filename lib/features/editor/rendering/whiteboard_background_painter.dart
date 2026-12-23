// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/editor_tool_state.dart';
import '../state/viewport_controller.dart';

/// Infinite procedural vector background painter for whiteboard canvases.
///
/// Listens directly to [viewport] (`super(repaint: viewport)`) for zero-`setState`
/// 60/120Hz repaints. Draws the active [PaperTemplate] anchored to world origin
/// `(0, 0)` by iterating ONLY over cells/lines inside [ViewportController.visibleWorldRect]
/// and converting directly to viewport screen coordinates so lines remain crisp
/// 1px hairlines from `15%` to `500%` zoom.
final class WhiteboardBackgroundPainter extends CustomPainter {
  WhiteboardBackgroundPainter({
    required this.viewport,
    required this.style,
    this.showOriginCrosshair = true,
  }) : super(repaint: viewport);

  final ViewportController viewport;
  final PageStyle style;
  final bool showOriginCrosshair;

  Color get _lineColor => style.isDark
      ? const Color(0xFF475569).withValues(alpha: 0.55)
      : const Color(0xFFCBD5E1).withValues(alpha: 0.85);

  Color get _dotColor => style.isDark
      ? const Color(0xFF64748B).withValues(alpha: 0.72)
      : const Color(0xFF94A3B8).withValues(alpha: 0.65);

  /// Multiplies [baseSpacing] by powers of two until the projected screen pixel
  /// step is at least [minScreenStep], preventing moiré and bounding per-frame
  /// draw work at low zoom levels (`scale < 0.35`).
  static double _adaptiveSpacing(
    double baseSpacing,
    double scale, {
    double minScreenStep = 10.0,
  }) {
    var step = baseSpacing;
    final maxStep = baseSpacing * 16.0;
    while (step * scale < minScreenStep && step < maxStep) {
      step *= 2.0;
    }
    return step;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // 1. Solid paper background fill across the entire viewport.
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Color(style.backgroundColorArgb),
    );

    final scale = viewport.scale;
    if (!scale.isFinite || scale <= 0.0) return;

    final worldRect = viewport.visibleWorldRect;
    if (!worldRect.isFinite || worldRect.isEmpty) return;
    final pan = viewport.panOffset;

    // 2. Infinite world-anchored template guides.
    switch (style.template) {
      case PaperTemplate.blank:
        break;
      case PaperTemplate.dotted:
        _paintDotted(canvas, worldRect, scale, pan);
      case PaperTemplate.grid:
        _paintGrid(canvas, size, worldRect, scale, pan, baseSpacing: 20.0);
      case PaperTemplate.gridSmall:
        _paintGrid(canvas, size, worldRect, scale, pan, baseSpacing: 14.0);
      case PaperTemplate.engineeringGrid:
        _paintEngineeringGrid(canvas, size, worldRect, scale, pan);
      case PaperTemplate.isometric:
        _paintIsometric(canvas, size, worldRect, scale, pan);
      case PaperTemplate.hexagonal:
        _paintHexagonal(canvas, worldRect, scale, pan, baseRadius: 16.0);
      case PaperTemplate.lined:
      case PaperTemplate.cornell:
        _paintHorizontalLines(
          canvas,
          size,
          worldRect,
          scale,
          pan,
          baseSpacing: 24.0,
        );
      case PaperTemplate.linedWide:
        _paintHorizontalLines(
          canvas,
          size,
          worldRect,
          scale,
          pan,
          baseSpacing: 32.0,
        );
    }

    // 3. Subtle spatial orientation crosshair at world origin (0, 0).
    if (showOriginCrosshair && worldRect.inflate(24.0).contains(Offset.zero)) {
      _paintOriginCrosshair(canvas, pan);
    }
  }

  void _paintDotted(Canvas canvas, Rect worldRect, double scale, Offset pan) {
    final step = _adaptiveSpacing(22.0, scale, minScreenStep: 12.0);
    final minIx = (worldRect.left / step).floor();
    final maxIx = (worldRect.right / step).ceil();
    final minIy = (worldRect.top / step).floor();
    final maxIy = (worldRect.bottom / step).ceil();

    final cols = maxIx - minIx + 1;
    final rows = maxIy - minIy + 1;
    if (cols <= 0 || rows <= 0) return;

    final coords = Float32List(cols * rows * 2);
    var idx = 0;
    for (var iy = minIy; iy <= maxIy; iy++) {
      final sy = iy * step * scale + pan.dy;
      for (var ix = minIx; ix <= maxIx; ix++) {
        coords[idx++] = ix * step * scale + pan.dx;
        coords[idx++] = sy;
      }
    }

    final dotDiameter = (2.1 * scale).clamp(1.6, 3.4);
    final paint = Paint()
      ..color = _dotColor
      ..strokeWidth = dotDiameter
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawRawPoints(ui.PointMode.points, coords, paint);
  }

  void _paintGrid(
    Canvas canvas,
    Size size,
    Rect worldRect,
    double scale,
    Offset pan, {
    required double baseSpacing,
  }) {
    final step = _adaptiveSpacing(baseSpacing, scale, minScreenStep: 10.0);
    final minIx = (worldRect.left / step).floor();
    final maxIx = (worldRect.right / step).ceil();
    final minIy = (worldRect.top / step).floor();
    final maxIy = (worldRect.bottom / step).ceil();

    final path = Path();
    for (var ix = minIx; ix <= maxIx; ix++) {
      final sx = ix * step * scale + pan.dx;
      path
        ..moveTo(sx, 0.0)
        ..lineTo(sx, size.height);
    }
    for (var iy = minIy; iy <= maxIy; iy++) {
      final sy = iy * step * scale + pan.dy;
      path
        ..moveTo(0.0, sy)
        ..lineTo(size.width, sy);
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = _lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..isAntiAlias = true,
    );
  }

  void _paintHorizontalLines(
    Canvas canvas,
    Size size,
    Rect worldRect,
    double scale,
    Offset pan, {
    required double baseSpacing,
  }) {
    final step = _adaptiveSpacing(baseSpacing, scale, minScreenStep: 10.0);
    final minIy = (worldRect.top / step).floor();
    final maxIy = (worldRect.bottom / step).ceil();

    final path = Path();
    for (var iy = minIy; iy <= maxIy; iy++) {
      final sy = iy * step * scale + pan.dy;
      path
        ..moveTo(0.0, sy)
        ..lineTo(size.width, sy);
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = _lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..isAntiAlias = true,
    );
  }

  void _paintEngineeringGrid(
    Canvas canvas,
    Size size,
    Rect worldRect,
    double scale,
    Offset pan,
  ) {
    const minorStep = 14.173; // 5 mm in PostScript points
    const baseMajorStep = minorStep * 5.0;

    final (minorColor, majorColor) = switch (style.background) {
      PageBackground.white => (
        const Color(0xFF2E7D6B).withValues(alpha: 0.20),
        const Color(0xFF2E7D6B).withValues(alpha: 0.45),
      ),
      PageBackground.cream => (
        const Color(0xFF2D6A4F).withValues(alpha: 0.22),
        const Color(0xFF2D6A4F).withValues(alpha: 0.48),
      ),
      PageBackground.dark => (
        const Color(0xFF5EEAD4).withValues(alpha: 0.15),
        const Color(0xFF5EEAD4).withValues(alpha: 0.34),
      ),
    };

    final drawMinor = minorStep * scale >= 10.0;
    if (drawMinor) {
      final minIx = (worldRect.left / minorStep).floor();
      final maxIx = (worldRect.right / minorStep).ceil();
      final minIy = (worldRect.top / minorStep).floor();
      final maxIy = (worldRect.bottom / minorStep).ceil();

      final minorPath = Path();
      final majorPath = Path();

      for (var ix = minIx; ix <= maxIx; ix++) {
        final sx = ix * minorStep * scale + pan.dx;
        final target = ix % 5 == 0 ? majorPath : minorPath;
        target
          ..moveTo(sx, 0.0)
          ..lineTo(sx, size.height);
      }
      for (var iy = minIy; iy <= maxIy; iy++) {
        final sy = iy * minorStep * scale + pan.dy;
        final target = iy % 5 == 0 ? majorPath : minorPath;
        target
          ..moveTo(0.0, sy)
          ..lineTo(size.width, sy);
      }

      canvas.drawPath(
        minorPath,
        Paint()
          ..color = minorColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75
          ..isAntiAlias = true,
      );
      canvas.drawPath(
        majorPath,
        Paint()
          ..color = majorColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15
          ..isAntiAlias = true,
      );
      return;
    }

    // At low zoom (< ~70%), omit minor cells and adapt major 5x5 lines so the
    // screen step stays >= 10px with zero moiré.
    final majorStep = _adaptiveSpacing(
      baseMajorStep,
      scale,
      minScreenStep: 10.0,
    );
    final minIx = (worldRect.left / majorStep).floor();
    final maxIx = (worldRect.right / majorStep).ceil();
    final minIy = (worldRect.top / majorStep).floor();
    final maxIy = (worldRect.bottom / majorStep).ceil();

    final majorPath = Path();
    for (var ix = minIx; ix <= maxIx; ix++) {
      final sx = ix * majorStep * scale + pan.dx;
      majorPath
        ..moveTo(sx, 0.0)
        ..lineTo(sx, size.height);
    }
    for (var iy = minIy; iy <= maxIy; iy++) {
      final sy = iy * majorStep * scale + pan.dy;
      majorPath
        ..moveTo(0.0, sy)
        ..lineTo(size.width, sy);
    }

    canvas.drawPath(
      majorPath,
      Paint()
        ..color = majorColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..isAntiAlias = true,
    );
  }

  void _paintIsometric(
    Canvas canvas,
    Size size,
    Rect worldRect,
    double scale,
    Offset pan,
  ) {
    final step = _adaptiveSpacing(20.0, scale, minScreenStep: 12.0);
    final dx = step * math.sqrt(3) * 0.5;
    final slope = 1.0 / math.sqrt(3);

    final lineColor = switch (style.background) {
      PageBackground.white => const Color(0xFF94A3B8).withValues(alpha: 0.55),
      PageBackground.cream => const Color(0xFF8B8175).withValues(alpha: 0.45),
      PageBackground.dark => const Color(0xFF64748B).withValues(alpha: 0.42),
    };

    final path = Path();

    // 90° vertical lines anchored at wx = 0.
    final minIx = (worldRect.left / dx).floor();
    final maxIx = (worldRect.right / dx).ceil();
    for (var ix = minIx; ix <= maxIx; ix++) {
      final sx = ix * dx * scale + pan.dx;
      path
        ..moveTo(sx, 0.0)
        ..lineTo(sx, size.height);
    }

    // +30° down-right family: wy(wx) = m * step + slope * wx.
    final posMin = ((worldRect.top - slope * worldRect.right) / step).floor();
    final posMax = ((worldRect.bottom - slope * worldRect.left) / step).ceil();
    final wxLeft = worldRect.left;
    final wxRight = worldRect.right;
    final sxLeft = wxLeft * scale + pan.dx;
    final sxRight = wxRight * scale + pan.dx;

    for (var m = posMin; m <= posMax; m++) {
      final intercept = m * step;
      final sy0 = (intercept + slope * wxLeft) * scale + pan.dy;
      final sy1 = (intercept + slope * wxRight) * scale + pan.dy;
      path
        ..moveTo(sxLeft, sy0)
        ..lineTo(sxRight, sy1);
    }

    // 150° (-30°) up-right family: wy(wx) = m * step - slope * wx.
    final negMin = ((worldRect.top + slope * worldRect.left) / step).floor();
    final negMax = ((worldRect.bottom + slope * worldRect.right) / step).ceil();
    for (var m = negMin; m <= negMax; m++) {
      final intercept = m * step;
      final sy0 = (intercept - slope * wxLeft) * scale + pan.dy;
      final sy1 = (intercept - slope * wxRight) * scale + pan.dy;
      path
        ..moveTo(sxLeft, sy0)
        ..lineTo(sxRight, sy1);
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..isAntiAlias = true,
    );
  }

  void _paintHexagonal(
    Canvas canvas,
    Rect worldRect,
    double scale,
    Offset pan, {
    required double baseRadius,
  }) {
    final radius = _adaptiveSpacing(baseRadius, scale, minScreenStep: 12.0);
    final hexWidth = math.sqrt(3) * radius;
    final vertStep = radius * 1.5;

    final minRow = ((worldRect.top - radius) / vertStep).floor();
    final maxRow = ((worldRect.bottom + radius) / vertStep).ceil();

    final path = Path();
    // Precompute screen-space vertex offsets for one pointy-top hexagon.
    final scaledR = radius * scale;
    final vxOffsets = List<double>.filled(6, 0.0);
    final vyOffsets = List<double>.filled(6, 0.0);
    for (var i = 0; i < 6; i++) {
      final angle = (math.pi / 180.0) * (60 * i - 30);
      vxOffsets[i] = scaledR * math.cos(angle);
      vyOffsets[i] = scaledR * math.sin(angle);
    }

    for (var row = minRow; row <= maxRow; row++) {
      final cy = row * vertStep;
      final scy = cy * scale + pan.dy;
      final xOffset = row.isOdd ? hexWidth * 0.5 : 0.0;
      final minCol = ((worldRect.left - radius - xOffset) / hexWidth).floor();
      final maxCol = ((worldRect.right + radius - xOffset) / hexWidth).ceil();

      for (var col = minCol; col <= maxCol; col++) {
        final cx = col * hexWidth + xOffset;
        final scx = cx * scale + pan.dx;
        path.moveTo(scx + vxOffsets[0], scy + vyOffsets[0]);
        for (var i = 1; i < 6; i++) {
          path.lineTo(scx + vxOffsets[i], scy + vyOffsets[i]);
        }
        path.close();
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = _lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..isAntiAlias = true,
    );
  }

  void _paintOriginCrosshair(Canvas canvas, Offset pan) {
    final ox = pan.dx;
    final oy = pan.dy;
    const arm = 10.0;
    final crosshairColor = style.isDark
        ? const Color(0xFF94A3B8).withValues(alpha: 0.42)
        : const Color(0xFF64748B).withValues(alpha: 0.36);

    final paint = Paint()
      ..color = crosshairColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    canvas.drawLine(Offset(ox - arm, oy), Offset(ox + arm, oy), paint);
    canvas.drawLine(Offset(ox, oy - arm), Offset(ox, oy + arm), paint);
    canvas.drawCircle(Offset(ox, oy), 2.5, paint);
  }

  @override
  bool shouldRepaint(covariant WhiteboardBackgroundPainter oldDelegate) =>
      oldDelegate.viewport != viewport ||
      oldDelegate.style != style ||
      oldDelegate.showOriginCrosshair != showOriginCrosshair;
}
