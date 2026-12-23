// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:pdf/pdf.dart';

import '../../../editor/domain/editor_tool_state.dart';

/// Pure-Dart vector PDF renderer for paper backgrounds and all supported paper
/// templates (dotted, lined, wide-lined, grid, small grid, hexagonal,
/// engineering grid, isometric, and Cornell).
abstract final class PdfBackgroundRenderer {
  /// Paints the optional paper background color fill and optional crisp vector
  /// paper template onto [canvas].
  static void paintPageBackgroundAndTemplate(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageStyle style,
    required bool hasPdf,
    required bool includeBackgroundColor,
    required bool includeTemplate,
    required bool isDarkSurface,
  }) {
    // 1. Optional background color fill (non-PDF pages).
    if (!hasPdf && includeBackgroundColor) {
      canvas.saveContext();
      canvas.setFillColor(PdfColor.fromInt(style.backgroundColorArgb));
      canvas.drawRect(0, 0, width, height);
      canvas.fillPath();
      canvas.restoreContext();
    }

    // 2. Optional crisp vector paper template.
    if (includeTemplate && style.template != PaperTemplate.blank) {
      final surfaceBackground = isDarkSurface
          ? PageBackground.dark
          : (!hasPdf &&
                    includeBackgroundColor &&
                    style.background == PageBackground.cream
                ? PageBackground.cream
                : PageBackground.white);
      paintVectorTemplate(
        canvas,
        width: width,
        height: height,
        style: style,
        surfaceBackground: surfaceBackground,
      );
    }
  }

  /// Paints vector ruling for [style.template] onto [canvas].
  static void paintVectorTemplate(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageStyle style,
    required PageBackground surfaceBackground,
  }) {
    final isDarkSurface = surfaceBackground.isDark;
    final lineColor = isDarkSurface
        ? const PdfColor.fromInt(0xFF475569)
        : const PdfColor.fromInt(0xFFCBD5E1);
    final lineAlpha = isDarkSurface ? 0.55 : 0.85;
    final dotColor = isDarkSurface
        ? const PdfColor.fromInt(0xFF64748B)
        : const PdfColor.fromInt(0xFF94A3B8);
    final dotAlpha = isDarkSurface ? 0.72 : 0.65;

    double pdfY(double y) => height - y;

    switch (style.template) {
      case PaperTemplate.blank:
        return;

      case PaperTemplate.dotted:
        const spacing = 22.0;
        const margin = 28.0;
        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(fillOpacity: dotAlpha));
        canvas.setFillColor(dotColor);
        for (var y = margin; y <= height - margin; y += spacing) {
          for (var x = margin; x <= width - margin; x += spacing) {
            canvas.drawEllipse(x, pdfY(y), 1.0, 1.0);
          }
        }
        canvas.fillPath();
        canvas.restoreContext();

      case PaperTemplate.lined:
      case PaperTemplate.linedWide:
        final spacing = style.template == PaperTemplate.linedWide ? 32.0 : 24.0;
        const topMargin = 56.0;
        const sideMargin = 24.0;
        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
        canvas.setStrokeColor(lineColor);
        canvas.setLineWidth(0.75);
        for (var y = topMargin; y <= height - 28.0; y += spacing) {
          final py = pdfY(y);
          canvas.moveTo(sideMargin, py);
          canvas.lineTo(width - sideMargin, py);
        }
        canvas.strokePath();

        // Soft vertical margin guide.
        canvas.setGraphicState(
          PdfGraphicState(strokeOpacity: isDarkSurface ? 0.30 : 0.42),
        );
        canvas.setStrokeColor(const PdfColor.fromInt(0xFFF87171));
        canvas.setLineWidth(0.85);
        canvas.moveTo(64.0, 0);
        canvas.lineTo(64.0, height);
        canvas.strokePath();
        canvas.restoreContext();

      case PaperTemplate.grid:
      case PaperTemplate.gridSmall:
        final spacing = style.template == PaperTemplate.gridSmall ? 14.0 : 20.0;
        const margin = 20.0;
        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
        canvas.setStrokeColor(lineColor);
        canvas.setLineWidth(0.65);
        for (var x = margin; x <= width - margin; x += spacing) {
          canvas.moveTo(x, pdfY(margin));
          canvas.lineTo(x, pdfY(height - margin));
        }
        for (var y = margin; y <= height - margin; y += spacing) {
          final py = pdfY(y);
          canvas.moveTo(margin, py);
          canvas.lineTo(width - margin, py);
        }
        canvas.strokePath();
        canvas.restoreContext();

      case PaperTemplate.hexagonal:
        const radius = 16.0;
        const margin = 22.0;
        final hexWidth = math.sqrt(3) * radius;
        final vertStep = radius * 1.5;

        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
        canvas.setStrokeColor(lineColor);
        canvas.setLineWidth(0.65);

        var row = 0;
        for (
          var cy = margin + radius;
          cy <= height - margin - radius;
          cy += vertStep
        ) {
          final xOffset = row.isOdd ? hexWidth * 0.5 : 0.0;
          for (
            var cx = margin + radius + xOffset;
            cx <= width - margin - radius;
            cx += hexWidth
          ) {
            for (var i = 0; i < 6; i++) {
              final angle = (math.pi / 180.0) * (60 * i - 30);
              final vx = cx + radius * math.cos(angle);
              final vy = pdfY(cy + radius * math.sin(angle));
              if (i == 0) {
                canvas.moveTo(vx, vy);
              } else {
                canvas.lineTo(vx, vy);
              }
            }
            canvas.closePath();
          }
          row++;
        }
        canvas.strokePath();
        canvas.restoreContext();

      case PaperTemplate.engineeringGrid:
        _paintPdfEngineeringGrid(
          canvas,
          width: width,
          height: height,
          surfaceBackground: surfaceBackground,
        );

      case PaperTemplate.isometric:
        _paintPdfIsometric(
          canvas,
          width: width,
          height: height,
          surfaceBackground: surfaceBackground,
        );

      case PaperTemplate.cornell:
        _paintPdfCornell(
          canvas,
          width: width,
          height: height,
          surfaceBackground: surfaceBackground,
        );
    }
  }

  static void _paintPdfEngineeringGrid(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageBackground surfaceBackground,
  }) {
    const minorStep = 14.173; // 5 mm in PostScript points
    final minMargin = math.min(28.0, math.min(width, height) * 0.05);
    final availW = width - minMargin * 2;
    final availH = height - minMargin * 2;
    if (availW < minorStep || availH < minorStep) return;

    final rawCols = (availW / minorStep).floor();
    final rawRows = (availH / minorStep).floor();
    final cols = rawCols >= 10 ? (rawCols ~/ 5) * 5 : rawCols;
    final rows = rawRows >= 10 ? (rawRows ~/ 5) * 5 : rawRows;
    if (cols <= 0 || rows <= 0) return;

    final gridW = cols * minorStep;
    final gridH = rows * minorStep;
    final left = (width - gridW) * 0.5;
    final top = (height - gridH) * 0.5;
    final right = left + gridW;
    final bottom = top + gridH;
    double pdfY(double y) => height - y;

    final (
      minorColor,
      minorAlpha,
      majorColor,
      majorAlpha,
      frameColor,
      frameAlpha,
    ) = switch (surfaceBackground) {
      PageBackground.white => (
        const PdfColor.fromInt(0xFF2E7D6B),
        0.20,
        const PdfColor.fromInt(0xFF2E7D6B),
        0.45,
        const PdfColor.fromInt(0xFF1F6657),
        0.62,
      ),
      PageBackground.cream => (
        const PdfColor.fromInt(0xFF2D6A4F),
        0.22,
        const PdfColor.fromInt(0xFF2D6A4F),
        0.48,
        const PdfColor.fromInt(0xFF1B513A),
        0.64,
      ),
      PageBackground.dark => (
        const PdfColor.fromInt(0xFF5EEAD4),
        0.15,
        const PdfColor.fromInt(0xFF5EEAD4),
        0.34,
        const PdfColor.fromInt(0xFF5EEAD4),
        0.50,
      ),
    };

    canvas.saveContext();

    // Minor interior lines.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: minorAlpha));
    canvas.setStrokeColor(minorColor);
    canvas.setLineWidth(0.50);
    for (var i = 1; i < cols; i++) {
      if (i % 5 == 0) continue;
      final x = left + i * minorStep;
      canvas.moveTo(x, pdfY(top));
      canvas.lineTo(x, pdfY(bottom));
    }
    for (var j = 1; j < rows; j++) {
      if (j % 5 == 0) continue;
      final py = pdfY(top + j * minorStep);
      canvas.moveTo(left, py);
      canvas.lineTo(right, py);
    }
    canvas.strokePath();

    // Major 5x5 interior lines.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: majorAlpha));
    canvas.setStrokeColor(majorColor);
    canvas.setLineWidth(0.95);
    for (var i = 5; i < cols; i += 5) {
      final x = left + i * minorStep;
      canvas.moveTo(x, pdfY(top));
      canvas.lineTo(x, pdfY(bottom));
    }
    for (var j = 5; j < rows; j += 5) {
      final py = pdfY(top + j * minorStep);
      canvas.moveTo(left, py);
      canvas.lineTo(right, py);
    }
    canvas.strokePath();

    // Crisp outer frame around the computation grid block.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: frameAlpha));
    canvas.setStrokeColor(frameColor);
    canvas.setLineWidth(1.25);
    canvas.drawRect(left, pdfY(bottom), gridW, gridH);
    canvas.strokePath();

    canvas.restoreContext();
  }

  static void _paintPdfIsometric(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageBackground surfaceBackground,
  }) {
    const step = 20.0;
    final dx = step * math.sqrt(3) * 0.5;
    final slope = 1.0 / math.sqrt(3);
    final margin = math.min(20.0, math.min(width, height) * 0.05);
    final left = margin;
    final top = margin;
    final right = width - margin;
    final bottom = height - margin;
    if (right <= left || bottom <= top) return;

    final rectW = right - left;
    final rectH = bottom - top;
    double pdfY(double y) => height - y;

    final (lineColor, lineAlpha) = switch (surfaceBackground) {
      PageBackground.white => (const PdfColor.fromInt(0xFF94A3B8), 0.55),
      PageBackground.cream => (const PdfColor.fromInt(0xFF8B8175), 0.45),
      PageBackground.dark => (const PdfColor.fromInt(0xFF64748B), 0.42),
    };

    canvas.saveContext();
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
    canvas.setStrokeColor(lineColor);
    canvas.setLineWidth(0.60);

    // 90° vertical lines.
    for (var x = left; x <= right + 0.01; x += dx) {
      canvas.moveTo(x, pdfY(top));
      canvas.lineTo(x, pdfY(bottom));
    }

    // +30° down-right diagonal family (analytically clipped to page margins).
    final posMin = (-(slope * rectW) / step).floor();
    final posMax = (rectH / step).ceil();
    for (var m = posMin; m <= posMax; m++) {
      final yLeft = top + m * step;
      final x0 = math.max(left, left + (top - yLeft) / slope);
      final x1 = math.min(right, left + (bottom - yLeft) / slope);
      if (x1 > x0) {
        canvas.moveTo(x0, pdfY(yLeft + slope * (x0 - left)));
        canvas.lineTo(x1, pdfY(yLeft + slope * (x1 - left)));
      }
    }

    // 150° (-30°) up-right diagonal family (analytically clipped).
    final negMax = ((rectH + slope * rectW) / step).ceil();
    for (var m = 0; m <= negMax; m++) {
      final yLeft = top + m * step;
      final x0 = math.max(left, left + (yLeft - bottom) / slope);
      final x1 = math.min(right, left + (yLeft - top) / slope);
      if (x1 > x0) {
        canvas.moveTo(x0, pdfY(yLeft - slope * (x0 - left)));
        canvas.lineTo(x1, pdfY(yLeft - slope * (x1 - left)));
      }
    }

    canvas.strokePath();
    canvas.restoreContext();
  }

  static void _paintPdfCornell(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageBackground surfaceBackground,
  }) {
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
    double pdfY(double y) => height - y;

    final (
      dividerColor,
      dividerAlpha,
      notesColor,
      notesAlpha,
      summaryColor,
      summaryAlpha,
    ) = switch (surfaceBackground) {
      PageBackground.white => (
        const PdfColor.fromInt(0xFF64748B),
        0.62,
        const PdfColor.fromInt(0xFFCBD5E1),
        0.85,
        const PdfColor.fromInt(0xFFCBD5E1),
        0.58,
      ),
      PageBackground.cream => (
        const PdfColor.fromInt(0xFF78716C),
        0.58,
        const PdfColor.fromInt(0xFFD6CEC0),
        0.88,
        const PdfColor.fromInt(0xFFD6CEC0),
        0.62,
      ),
      PageBackground.dark => (
        const PdfColor.fromInt(0xFF94A3B8),
        0.48,
        const PdfColor.fromInt(0xFF475569),
        0.55,
        const PdfColor.fromInt(0xFF475569),
        0.38,
      ),
    };

    canvas.saveContext();

    // Main right-hand notes ruling.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: notesAlpha));
    canvas.setStrokeColor(notesColor);
    canvas.setLineWidth(0.65);
    for (var y = headerY + lineSpacing; y <= summaryY - 8.0; y += lineSpacing) {
      final py = pdfY(y);
      canvas.moveTo(cueX, py);
      canvas.lineTo(width - sideMargin, py);
    }
    canvas.strokePath();

    // Subtle ruling inside bottom summary band.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: summaryAlpha));
    canvas.setStrokeColor(summaryColor);
    canvas.setLineWidth(0.65);
    for (
      var y = summaryY + lineSpacing;
      y <= height - bottomMargin;
      y += lineSpacing
    ) {
      final py = pdfY(y);
      canvas.moveTo(sideMargin, py);
      canvas.lineTo(width - sideMargin, py);
    }
    canvas.strokePath();

    // Structural Cornell dividers.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: dividerAlpha));
    canvas.setStrokeColor(dividerColor);
    canvas.setLineWidth(1.15);
    canvas.moveTo(sideMargin, pdfY(headerY));
    canvas.lineTo(width - sideMargin, pdfY(headerY));
    canvas.moveTo(sideMargin, pdfY(summaryY));
    canvas.lineTo(width - sideMargin, pdfY(summaryY));
    canvas.moveTo(cueX, pdfY(headerY));
    canvas.lineTo(cueX, pdfY(summaryY));
    canvas.strokePath();

    canvas.restoreContext();
  }
}
