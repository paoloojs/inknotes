// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-vector `PdfGraphics` drawing primitives for stretchy delimiters,
/// mathematical over-accents, and radical hooks/overbars driven by shared
/// [LatexLayoutBox] geometry.
library;

import 'dart:math' as math;

import 'package:pdf/pdf.dart';

import '../../../editor/domain/latex_engine.dart';
import '../../../editor/domain/latex_layout/latex_layout_engine.dart';

/// Vector PDF decoration painters matching [LatexCanvasGlyphs] geometry.
abstract final class PdfLatexDecorations {
  /// Paints the radical hook and overbar of [box] onto [canvas].
  static void paintSqrtOutline(
    PdfGraphics canvas,
    LatexSqrtBox box, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final rx = originX + box.indexExtraLeft;
    final topY = baselineTopDownY - box.radTopOffset;
    final bottomY = baselineTopDownY + box.radBottomOffset;
    final midY =
        baselineTopDownY -
        math.max(
          box.fontSize * 0.24,
          (box.radTopOffset - box.radBottomOffset) * 0.35,
        );
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(box.strokeW);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.miter);
    canvas.moveTo(rx, py(midY + box.fontSize * 0.04));
    canvas.lineTo(rx + box.hookLead, py(midY - box.fontSize * 0.03));
    canvas.lineTo(rx + box.hookLead + box.hookDrop, py(bottomY));
    canvas.lineTo(rx + box.radicalW, py(topY));
    canvas.lineTo(
      rx +
          box.radicalW +
          box.innerLeftPad +
          box.radicand.width +
          box.rightPad * 0.85,
      py(topY),
    );
    canvas.strokePath();
    canvas.restoreContext();
  }

  /// Paints a stretchy mathematical delimiter spanning `[topY, bottomY]` in
  /// top-down coordinates onto [canvas].
  static void paintDelimiter(
    PdfGraphics canvas, {
    required String symbol,
    required double leftX,
    required double rightX,
    required double topY,
    required double bottomY,
    required double boxHeight,
    required double fontSize,
    required PdfColor color,
  }) {
    final strokeW = math.max(1.1, fontSize * 0.065);
    final l = leftX + strokeW * 0.5;
    final r = rightX - strokeW * 0.5;
    final t = topY + strokeW * 0.5;
    final b = bottomY - strokeW * 0.5;
    final midX = (l + r) * 0.5;
    final midY = (t + b) * 0.5;
    final h = b - t;
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(strokeW);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);

    switch (symbol) {
      case '(':
        canvas.moveTo(r, py(t));
        canvas.curveTo(l, py(t + h * 0.22), l, py(b - h * 0.22), r, py(b));
        canvas.strokePath();
      case ')':
        canvas.moveTo(l, py(t));
        canvas.curveTo(r, py(t + h * 0.22), r, py(b - h * 0.22), l, py(b));
        canvas.strokePath();
      case '[':
        final stemX = l + (r - l) * 0.22;
        canvas.moveTo(r, py(t));
        canvas.lineTo(stemX, py(t));
        canvas.lineTo(stemX, py(b));
        canvas.lineTo(r, py(b));
        canvas.strokePath();
      case ']':
        final stemX = r - (r - l) * 0.22;
        canvas.moveTo(l, py(t));
        canvas.lineTo(stemX, py(t));
        canvas.lineTo(stemX, py(b));
        canvas.lineTo(l, py(b));
        canvas.strokePath();
      case '{':
        canvas.moveTo(r, py(t));
        canvas.curveTo(
          midX,
          py(t),
          midX,
          py(midY - h * 0.08),
          midX,
          py(midY - h * 0.05),
        );
        canvas.lineTo(l, py(midY));
        canvas.lineTo(midX, py(midY + h * 0.05));
        canvas.curveTo(midX, py(midY + h * 0.08), midX, py(b), r, py(b));
        canvas.strokePath();
      case '}':
        canvas.moveTo(l, py(t));
        canvas.curveTo(
          midX,
          py(t),
          midX,
          py(midY - h * 0.08),
          midX,
          py(midY - h * 0.05),
        );
        canvas.lineTo(r, py(midY));
        canvas.lineTo(midX, py(midY + h * 0.05));
        canvas.curveTo(midX, py(midY + h * 0.08), midX, py(b), l, py(b));
        canvas.strokePath();
      case '|':
        canvas.moveTo(midX, py(t));
        canvas.lineTo(midX, py(b));
        canvas.strokePath();
      case '||' || '‖' || '∥':
        final off = math.max(1.6, (r - l) * 0.22);
        canvas.moveTo(midX - off, py(t));
        canvas.lineTo(midX - off, py(b));
        canvas.moveTo(midX + off, py(t));
        canvas.lineTo(midX + off, py(b));
        canvas.strokePath();
      case '⟨' || '<':
        canvas.moveTo(r, py(t));
        canvas.lineTo(l, py(midY));
        canvas.lineTo(r, py(b));
        canvas.strokePath();
      case '⟩' || '>':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(midY));
        canvas.lineTo(l, py(b));
        canvas.strokePath();
      default:
        canvas.moveTo(midX, py(t));
        canvas.lineTo(midX, py(b));
        canvas.strokePath();
    }

    canvas.restoreContext();
  }

  /// Paints the vector over-accent decoration of [box] onto [canvas],
  /// matching [LatexCanvasGlyphs.paintAccentDecoration].
  static void paintAccentDecoration(
    PdfGraphics canvas,
    LatexAccentBox box, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final centerX = originX + box.width * 0.5;
    final accentBottomY = baselineTopDownY - box.body.ascent - box.accentGap;
    final accentTopY = accentBottomY - box.accentHeight;
    final accentMidY = (accentTopY + accentBottomY) * 0.5;
    final strokeW = math.max(1.0, box.fontSize * 0.058);
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setFillColor(color);
    canvas.setLineWidth(strokeW);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);

    switch (box.kind) {
      case LatexAccentKind.vec:
        final arrowW = math.max(box.fontSize * 0.48, box.width * 0.88);
        final x0 = centerX - arrowW * 0.5;
        final x1 = centerX + arrowW * 0.5;
        final headLen = math.min(
          arrowW * 0.38,
          math.max(2.6, box.fontSize * 0.16),
        );
        final headHalfH = math.max(1.8, box.accentHeight * 0.44);
        canvas.moveTo(x0, py(accentMidY));
        canvas.lineTo(x1, py(accentMidY));
        canvas.moveTo(x1 - headLen, py(accentMidY - headHalfH));
        canvas.lineTo(x1, py(accentMidY));
        canvas.lineTo(x1 - headLen, py(accentMidY + headHalfH));
        canvas.strokePath();

      case LatexAccentKind.hat:
        final hatW = math.max(box.fontSize * 0.38, box.width * 0.80);
        final x0 = centerX - hatW * 0.5;
        final x1 = centerX + hatW * 0.5;
        canvas.moveTo(x0, py(accentBottomY));
        canvas.lineTo(centerX, py(accentTopY));
        canvas.lineTo(x1, py(accentBottomY));
        canvas.strokePath();

      case LatexAccentKind.overline:
        canvas.moveTo(originX, py(accentMidY));
        canvas.lineTo(originX + box.width, py(accentMidY));
        canvas.strokePath();

      case LatexAccentKind.bar:
        final barW = math.max(box.fontSize * 0.34, box.width * 0.68);
        canvas.moveTo(centerX - barW * 0.5, py(accentMidY));
        canvas.lineTo(centerX + barW * 0.5, py(accentMidY));
        canvas.strokePath();

      case LatexAccentKind.dot:
        final r = math.max(1.1, box.fontSize * 0.065);
        canvas.drawEllipse(centerX, py(accentMidY), r, r);
        canvas.fillPath();

      case LatexAccentKind.ddot:
        final r = math.max(1.05, box.fontSize * 0.06);
        final dx = math.max(r * 2.1, box.fontSize * 0.13);
        canvas.drawEllipse(centerX - dx, py(accentMidY), r, r);
        canvas.fillPath();
        canvas.drawEllipse(centerX + dx, py(accentMidY), r, r);
        canvas.fillPath();

      case LatexAccentKind.tilde:
        final tildeW = math.max(box.fontSize * 0.42, box.width * 0.80);
        final x0 = centerX - tildeW * 0.5;
        final x1 = centerX + tildeW * 0.5;
        final amp = math.max(1.6, box.accentHeight * 0.48);
        canvas.moveTo(x0, py(accentMidY + amp * 0.25));
        canvas.curveTo(
          x0 + tildeW * 0.25,
          py(accentMidY - amp * 1.55),
          x0 + tildeW * 0.75,
          py(accentMidY + amp * 1.55),
          x1,
          py(accentMidY - amp * 0.25),
        );
        canvas.strokePath();
    }

    canvas.restoreContext();
  }
}
