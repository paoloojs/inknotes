import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/editor_tool_state.dart';

/// Layer 1: draws the paper sheet background (`white`, `cream`, `dark`) and
/// crisp pure-vector template guides (`blank`, `lined`, `linedWide`, `grid`,
/// `gridSmall`, `dotted`, `hexagonal`) in logical page coordinates.
///
/// Rendered directly via vector canvas primitives so lines and dots remain
/// razor-sharp at any zoom level (40%–500%). When [drawPaperFill] is false
/// (e.g., over an imported PDF page), only optional template guides are drawn.
final class PaperTemplatePainter extends CustomPainter {
  const PaperTemplatePainter({
    required this.style,
    this.drawPaperFill = true,
  });

  final PageStyle style;
  final bool drawPaperFill;

  Color get _lineColor => style.isDark
      ? const Color(0xFF475569).withValues(alpha: 0.55)
      : const Color(0xFFCBD5E1).withValues(alpha: 0.85);

  Color get _dotColor => style.isDark
      ? const Color(0xFF64748B).withValues(alpha: 0.72)
      : const Color(0xFF94A3B8).withValues(alpha: 0.65);

  Color get _marginLineColor => style.isDark
      ? const Color(0xFFF87171).withValues(alpha: 0.30)
      : const Color(0xFFF87171).withValues(alpha: 0.42);

  @override
  void paint(Canvas canvas, Size size) {
    if (drawPaperFill) {
      final bgPaint = Paint()..color = Color(style.backgroundColorArgb);
      canvas.drawRect(Offset.zero & size, bgPaint);
    }

    switch (style.template) {
      case PaperTemplate.blank:
        return;
      case PaperTemplate.dotted:
        _paintDotted(canvas, size);
      case PaperTemplate.lined:
        _paintLined(canvas, size, spacing: 24.0);
      case PaperTemplate.linedWide:
        _paintLined(canvas, size, spacing: 32.0);
      case PaperTemplate.grid:
        _paintGrid(canvas, size, spacing: 20.0);
      case PaperTemplate.gridSmall:
        _paintGrid(canvas, size, spacing: 14.0);
      case PaperTemplate.hexagonal:
        _paintHexagonal(canvas, size, radius: 16.0);
    }
  }

  void _paintDotted(Canvas canvas, Size size) {
    const spacing = 22.0;
    const margin = 28.0;
    final paint = Paint()
      ..color = _dotColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    for (var y = margin; y <= size.height - margin; y += spacing) {
      for (var x = margin; x <= size.width - margin; x += spacing) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  void _paintLined(Canvas canvas, Size size, {required double spacing}) {
    const topMargin = 56.0;
    const sideMargin = 24.0;
    final linePaint = Paint()
      ..color = _lineColor
      ..strokeWidth = 0.75
      ..isAntiAlias = true;

    for (var y = topMargin; y <= size.height - 28.0; y += spacing) {
      canvas.drawLine(
        Offset(sideMargin, y),
        Offset(size.width - sideMargin, y),
        linePaint,
      );
    }

    // Soft vertical margin guide.
    final marginPaint = Paint()
      ..color = _marginLineColor
      ..strokeWidth = 0.85
      ..isAntiAlias = true;
    canvas.drawLine(
      Offset(64.0, 0),
      Offset(64.0, size.height),
      marginPaint,
    );
  }

  void _paintGrid(Canvas canvas, Size size, {required double spacing}) {
    const margin = 20.0;
    final paint = Paint()
      ..color = _lineColor
      ..strokeWidth = 0.65
      ..isAntiAlias = true;

    for (var x = margin; x <= size.width - margin; x += spacing) {
      canvas.drawLine(
        Offset(x, margin),
        Offset(x, size.height - margin),
        paint,
      );
    }
    for (var y = margin; y <= size.height - margin; y += spacing) {
      canvas.drawLine(
        Offset(margin, y),
        Offset(size.width - margin, y),
        paint,
      );
    }
  }

  void _paintHexagonal(Canvas canvas, Size size, {required double radius}) {
    const margin = 22.0;
    final paint = Paint()
      ..color = _lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..isAntiAlias = true;

    final hexWidth = math.sqrt(3) * radius;
    final vertStep = radius * 1.5;

    final path = Path();
    var row = 0;
    for (var cy = margin + radius;
        cy <= size.height - margin - radius;
        cy += vertStep) {
      final xOffset = row.isOdd ? hexWidth * 0.5 : 0.0;
      for (var cx = margin + radius + xOffset;
          cx <= size.width - margin - radius;
          cx += hexWidth) {
        for (var i = 0; i < 6; i++) {
          final angle = (math.pi / 180.0) * (60 * i - 30);
          final vx = cx + radius * math.cos(angle);
          final vy = cy + radius * math.sin(angle);
          if (i == 0) {
            path.moveTo(vx, vy);
          } else {
            path.lineTo(vx, vy);
          }
        }
        path.close();
      }
      row++;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant PaperTemplatePainter oldDelegate) =>
      oldDelegate.style != style ||
      oldDelegate.drawPaperFill != drawPaperFill;
}
