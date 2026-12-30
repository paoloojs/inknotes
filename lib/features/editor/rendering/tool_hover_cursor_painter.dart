// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart' show HighlighterTip;
import 'tool_hover_cursor.dart';

/// Ultra-lightweight `CustomPainter` rendering the proportional hover cursor
/// for Pen, Highlighter, Lasso, and Laser directly in viewport coordinates
/// with zero widget rebuilds.
final class ToolHoverCursorPainter extends CustomPainter {
  ToolHoverCursorPainter({required this.cursorListenable})
    : super(repaint: cursorListenable);

  final ValueListenable<ToolHoverCursorState?> cursorListenable;

  static const Color _darkRingColor = Color(0xFF0F172A);

  @override
  void paint(Canvas canvas, Size size) {
    final state = cursorListenable.value;
    if (state == null) return;
    final pos = state.viewportPosition;
    if (!pos.dx.isFinite || !pos.dy.isFinite) return;

    switch (state.kind) {
      case ToolHoverCursorKind.pen:
        _paintPenCursor(canvas, pos, state);
      case ToolHoverCursorKind.highlighter:
        _paintHighlighterCursor(canvas, pos, state);
      case ToolHoverCursorKind.lasso:
        _paintLassoCursor(canvas, pos, state);
      case ToolHoverCursorKind.laser:
        _paintLaserCursor(canvas, pos, state);
    }
  }

  void _paintPenCursor(Canvas canvas, Offset center, ToolHoverCursorState s) {
    final diameter = ToolHoverCursorGeometry.scaledDiameterDp(
      baseWidth: s.baseWidth,
      zoom: s.zoom,
    );
    final radius = diameter * 0.5;
    final penColor = Color(s.colorArgb);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = penColor.withValues(alpha: 0.24)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    canvas.drawCircle(
      center,
      radius + 0.65,
      Paint()
        ..color = _darkRingColor.withValues(alpha: 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center,
      math.max(0.8, radius - 0.35),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05
        ..isAntiAlias = true,
    );

    if (diameter >= 9.0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = penColor.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..isAntiAlias = true,
      );
    }
  }

  void _paintHighlighterCursor(
    Canvas canvas,
    Offset center,
    ToolHoverCursorState s,
  ) {
    final fp = ToolHoverCursorGeometry.highlighterFootprintDp(
      baseWidth: s.baseWidth,
      zoom: s.zoom,
      tip: s.highlighterTip,
      pageRotationQuarterTurns: s.pageRotationQuarterTurns,
    );
    final tint = Color(s.colorArgb);
    final fillPaint = Paint()
      ..color = tint.withValues(alpha: s.isDarkBackground ? 0.42 : 0.50)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final outerStroke = Paint()
      ..color = _darkRingColor.withValues(alpha: 0.76)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..isAntiAlias = true;
    final innerStroke = Paint()
      ..color = Colors.white.withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..isAntiAlias = true;

    if (s.highlighterTip == HighlighterTip.round) {
      final radius = fp.heightDp * 0.5;
      canvas.drawCircle(center, radius, fillPaint);
      canvas.drawCircle(center, radius + 0.6, outerStroke);
      canvas.drawCircle(center, math.max(1.0, radius - 0.4), innerStroke);
      return;
    }

    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (fp.angleRadians != 0.0) {
      canvas.rotate(fp.angleRadians);
    }
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: fp.widthDp,
      height: fp.heightDp,
    );
    final outerRect = rect.inflate(0.55);
    final innerRect = rect.deflate(0.35);
    canvas.drawRect(rect, fillPaint);
    canvas.drawRect(outerRect, outerStroke);
    if (innerRect.width > 0.6 && innerRect.height > 0.6) {
      canvas.drawRect(innerRect, innerStroke);
    }
    canvas.restore();
  }

  void _paintLassoCursor(Canvas canvas, Offset center, ToolHoverCursorState s) {
    const r = ToolHoverCursorGeometry.lassoRingRadiusDp;
    final accent = Color(s.colorArgb);

    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = accent.withValues(alpha: 0.09)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    canvas.drawCircle(
      center,
      r + 0.6,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..isAntiAlias = true,
    );

    const dashCount = 6;
    const step = (math.pi * 2.0) / dashCount;
    const sweep = step * 0.56;
    final dashPaint = Paint()
      ..color = accent.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final arcRect = Rect.fromCircle(center: center, radius: r);
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(arcRect, i * step, sweep, false, dashPaint);
    }

    const crossHalf = 2.2;
    final haloPaint = Paint()
      ..color = _darkRingColor.withValues(alpha: 0.85)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final corePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.95)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(center.dx - crossHalf, center.dy),
      Offset(center.dx + crossHalf, center.dy),
      haloPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - crossHalf),
      Offset(center.dx, center.dy + crossHalf),
      haloPaint,
    );
    canvas.drawLine(
      Offset(center.dx - crossHalf, center.dy),
      Offset(center.dx + crossHalf, center.dy),
      corePaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - crossHalf),
      Offset(center.dx, center.dy + crossHalf),
      corePaint,
    );
  }

  void _paintLaserCursor(Canvas canvas, Offset center, ToolHoverCursorState s) {
    final accent = Color(s.colorArgb);
    const outerRadius = ToolHoverCursorGeometry.laserReticleRadiusDp;

    canvas.drawCircle(
      center,
      outerRadius + 2.0,
      Paint()
        ..color = accent.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center,
      outerRadius,
      Paint()
        ..color = accent.withValues(alpha: 0.90)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center,
      2.2,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.96)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant ToolHoverCursorPainter oldDelegate) =>
      oldDelegate.cursorListenable != cursorListenable;
}

/// Zero-rebuild overlay wrapper mounting [ToolHoverCursorPainter] inside an
/// isolated [RepaintBoundary] and [IgnorePointer].
class ToolHoverCursorOverlay extends StatelessWidget {
  const ToolHoverCursorOverlay({super.key, required this.cursorListenable});

  final ValueListenable<ToolHoverCursorState?> cursorListenable;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: ToolHoverCursorPainter(
                cursorListenable: cursorListenable,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
