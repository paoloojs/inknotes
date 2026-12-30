// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/editor_tool_state.dart';

/// Layer 1: draws the paper sheet background (`white`, `cream`, `dark`) and
/// crisp pure-vector template guides (`blank`, `lined`, `linedWide`, `grid`,
/// `gridSmall`, `dotted`, `hexagonal`, `engineeringGrid`, `isometric`,
/// `cornell`) in logical page coordinates.
///
/// Rendered directly via vector canvas primitives so lines and dots remain
/// razor-sharp at any zoom level (40%–500%). When [drawPaperFill] is false
/// (e.g., over an imported PDF page), only optional template guides are drawn.
final class PaperTemplatePainter extends CustomPainter {
  const PaperTemplatePainter({required this.style, this.drawPaperFill = true});

  final PageStyle style;
  final bool drawPaperFill;

  PageBackground get _effectiveBackground =>
      drawPaperFill ? style.background : PageBackground.white;

  bool get _isEffectiveDark => _effectiveBackground == PageBackground.dark;

  Color get _lineColor => _isEffectiveDark
      ? const Color(0xFF475569).withValues(alpha: 0.55)
      : const Color(0xFFCBD5E1).withValues(alpha: 0.85);

  Color get _dotColor => _isEffectiveDark
      ? const Color(0xFF64748B).withValues(alpha: 0.72)
      : const Color(0xFF94A3B8).withValues(alpha: 0.65);

  Color get _marginLineColor => _isEffectiveDark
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
      case PaperTemplate.engineeringGrid:
        _paintEngineeringGrid(canvas, size);
      case PaperTemplate.isometric:
        _paintIsometric(canvas, size);
      case PaperTemplate.cornell:
        _paintCornell(canvas, size);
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
    canvas.drawLine(Offset(64.0, 0), Offset(64.0, size.height), marginPaint);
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
      canvas.drawLine(Offset(margin, y), Offset(size.width - margin, y), paint);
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
    for (
      var cy = margin + radius;
      cy <= size.height - margin - radius;
      cy += vertStep
    ) {
      final xOffset = row.isOdd ? hexWidth * 0.5 : 0.0;
      for (
        var cx = margin + radius + xOffset;
        cx <= size.width - margin - radius;
        cx += hexWidth
      ) {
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

  /// Classic 5x5 engineering computation pad grid (5 mm minor step, bold major
  /// lines every 5 cells, and a crisp outer frame centered on the sheet).
  void _paintEngineeringGrid(Canvas canvas, Size size) {
    const minorStep = 14.173; // 5 mm in PostScript points
    final minMargin = math.min(28.0, math.min(size.width, size.height) * 0.05);
    final availW = size.width - minMargin * 2;
    final availH = size.height - minMargin * 2;
    if (availW < minorStep || availH < minorStep) return;

    final rawCols = (availW / minorStep).floor();
    final rawRows = (availH / minorStep).floor();
    final cols = rawCols >= 10 ? (rawCols ~/ 5) * 5 : rawCols;
    final rows = rawRows >= 10 ? (rawRows ~/ 5) * 5 : rawRows;
    if (cols <= 0 || rows <= 0) return;

    final gridW = cols * minorStep;
    final gridH = rows * minorStep;
    final left = (size.width - gridW) * 0.5;
    final top = (size.height - gridH) * 0.5;
    final right = left + gridW;
    final bottom = top + gridH;

    final (minorColor, majorColor, frameColor) = switch (_effectiveBackground) {
      PageBackground.white => (
        const Color(0xFF2E7D6B).withValues(alpha: 0.20),
        const Color(0xFF2E7D6B).withValues(alpha: 0.45),
        const Color(0xFF1F6657).withValues(alpha: 0.62),
      ),
      PageBackground.cream => (
        const Color(0xFF2D6A4F).withValues(alpha: 0.22),
        const Color(0xFF2D6A4F).withValues(alpha: 0.48),
        const Color(0xFF1B513A).withValues(alpha: 0.64),
      ),
      PageBackground.dark => (
        const Color(0xFF5EEAD4).withValues(alpha: 0.15),
        const Color(0xFF5EEAD4).withValues(alpha: 0.34),
        const Color(0xFF5EEAD4).withValues(alpha: 0.50),
      ),
    };

    final minorPath = Path();
    final majorPath = Path();

    for (var i = 1; i < cols; i++) {
      final x = left + i * minorStep;
      final target = i % 5 == 0 ? majorPath : minorPath;
      target
        ..moveTo(x, top)
        ..lineTo(x, bottom);
    }
    for (var j = 1; j < rows; j++) {
      final y = top + j * minorStep;
      final target = j % 5 == 0 ? majorPath : minorPath;
      target
        ..moveTo(left, y)
        ..lineTo(right, y);
    }

    canvas.drawPath(
      minorPath,
      Paint()
        ..color = minorColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.50
        ..isAntiAlias = true,
    );
    canvas.drawPath(
      majorPath,
      Paint()
        ..color = majorColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95
        ..isAntiAlias = true,
    );
    canvas.drawRect(
      Rect.fromLTWH(left, top, gridW, gridH),
      Paint()
        ..color = frameColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..isAntiAlias = true,
    );
  }

  /// Procedural 30° / 150° / 90° equilateral isometric grid with exact vertex
  /// alignment and analytic clipping to clean page margins.
  void _paintIsometric(Canvas canvas, Size size) {
    const step = 20.0;
    final dx = step * math.sqrt(3) * 0.5;
    final slope = 1.0 / math.sqrt(3);
    final margin = math.min(20.0, math.min(size.width, size.height) * 0.05);
    final left = margin;
    final top = margin;
    final right = size.width - margin;
    final bottom = size.height - margin;
    if (right <= left || bottom <= top) return;

    final rectW = right - left;
    final rectH = bottom - top;

    final lineColor = switch (_effectiveBackground) {
      PageBackground.white => const Color(0xFF94A3B8).withValues(alpha: 0.55),
      PageBackground.cream => const Color(0xFF8B8175).withValues(alpha: 0.45),
      PageBackground.dark => const Color(0xFF64748B).withValues(alpha: 0.42),
    };

    final path = Path();

    // 90° vertical lines.
    for (var x = left; x <= right + 0.01; x += dx) {
      path
        ..moveTo(x, top)
        ..lineTo(x, bottom);
    }

    // +30° down-right diagonal family: y(x) = top + m * step + slope * (x - left).
    final posMin = (-(slope * rectW) / step).floor();
    final posMax = (rectH / step).ceil();
    for (var m = posMin; m <= posMax; m++) {
      final yLeft = top + m * step;
      final x0 = math.max(left, left + (top - yLeft) / slope);
      final x1 = math.min(right, left + (bottom - yLeft) / slope);
      if (x1 > x0) {
        path
          ..moveTo(x0, yLeft + slope * (x0 - left))
          ..lineTo(x1, yLeft + slope * (x1 - left));
      }
    }

    // 150° (-30°) up-right diagonal family: y(x) = top + m * step - slope * (x - left).
    final negMax = ((rectH + slope * rectW) / step).ceil();
    for (var m = 0; m <= negMax; m++) {
      final yLeft = top + m * step;
      final x0 = math.max(left, left + (yLeft - bottom) / slope);
      final x1 = math.min(right, left + (yLeft - top) / slope);
      if (x1 > x0) {
        path
          ..moveTo(x0, yLeft - slope * (x0 - left))
          ..lineTo(x1, yLeft - slope * (x1 - left));
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.60
        ..isAntiAlias = true,
    );
  }

  /// Classic academic Cornell notes layout with proportional header band,
  /// 30% left cue column, ruled right-hand notes area, and bottom summary band.
  void _paintCornell(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    final sideMargin = (width * 0.04).clamp(16.0, 28.0);
    final bottomMargin = (height * 0.025).clamp(12.0, 24.0);
    final contentW = width - sideMargin * 2;
    if (contentW <= 0 || height <= 0) return;

    var headerY = (height * 0.115).clamp(48.0, 110.0);
    var summaryY = height - (height * 0.165).clamp(64.0, 160.0);
    if (summaryY <= headerY + 24.0) {
      headerY = height * 0.12;
      summaryY = height * 0.84;
    }
    final cueX = sideMargin + contentW * 0.30;
    const lineSpacing = 24.0;

    final (
      dividerColor,
      notesRuleColor,
      summaryRuleColor,
    ) = switch (_effectiveBackground) {
      PageBackground.white => (
        const Color(0xFF64748B).withValues(alpha: 0.62),
        const Color(0xFFCBD5E1).withValues(alpha: 0.85),
        const Color(0xFFCBD5E1).withValues(alpha: 0.58),
      ),
      PageBackground.cream => (
        const Color(0xFF78716C).withValues(alpha: 0.58),
        const Color(0xFFD6CEC0).withValues(alpha: 0.88),
        const Color(0xFFD6CEC0).withValues(alpha: 0.62),
      ),
      PageBackground.dark => (
        const Color(0xFF94A3B8).withValues(alpha: 0.48),
        const Color(0xFF475569).withValues(alpha: 0.55),
        const Color(0xFF475569).withValues(alpha: 0.38),
      ),
    };

    // Main right-hand notes ruling.
    final notesPath = Path();
    for (var y = headerY + lineSpacing; y <= summaryY - 8.0; y += lineSpacing) {
      notesPath
        ..moveTo(cueX, y)
        ..lineTo(width - sideMargin, y);
    }
    canvas.drawPath(
      notesPath,
      Paint()
        ..color = notesRuleColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..isAntiAlias = true,
    );

    // Subtle ruling inside bottom summary band.
    final summaryPath = Path();
    for (
      var y = summaryY + lineSpacing;
      y <= height - bottomMargin;
      y += lineSpacing
    ) {
      summaryPath
        ..moveTo(sideMargin, y)
        ..lineTo(width - sideMargin, y);
    }
    canvas.drawPath(
      summaryPath,
      Paint()
        ..color = summaryRuleColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..isAntiAlias = true,
    );

    // Structural Cornell dividers (header, summary, and left cue column).
    final dividerPath = Path()
      ..moveTo(sideMargin, headerY)
      ..lineTo(width - sideMargin, headerY)
      ..moveTo(sideMargin, summaryY)
      ..lineTo(width - sideMargin, summaryY)
      ..moveTo(cueX, headerY)
      ..lineTo(cueX, summaryY);
    canvas.drawPath(
      dividerPath,
      Paint()
        ..color = dividerColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant PaperTemplatePainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.drawPaperFill != drawPaperFill;
}
