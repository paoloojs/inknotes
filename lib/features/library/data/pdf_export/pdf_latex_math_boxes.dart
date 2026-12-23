// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Vector PDF box-tree painter over the shared pure-Dart [LatexLayoutBox] tree
/// produced by [LatexLayoutEngine].
library;

import 'package:pdf/pdf.dart';

import '../../../editor/domain/latex_layout/latex_layout_engine.dart';
import 'pdf_latex_decorations.dart';
import 'pdf_latex_vector_glyphs.dart';

/// Pre-measured PDF leaf segment stored in [LatexTextBox.glyphPayload] by
/// `PdfLatexGlyphMeasurer`.
sealed class PdfTextSegment {
  const PdfTextSegment({
    required this.width,
    required this.ascent,
    required this.descent,
  });

  final double width;
  final double ascent;
  final double descent;
}

/// Embedded font text run (TrueType Unicode math font or Standard 14 Type-1).
final class PdfFontTextSegment extends PdfTextSegment {
  const PdfFontTextSegment({
    required this.text,
    required this.font,
    required this.fontSize,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String text;
  final PdfFont font;
  final double fontSize;
}

/// Pure-vector PDF stroke glyph segment for non-WinAnsi mathematical symbols
/// when TrueType glyph support is unavailable.
final class PdfVectorGlyphSegment extends PdfTextSegment {
  const PdfVectorGlyphSegment({
    required this.symbol,
    required this.fontSize,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String symbol;
  final double fontSize;

  static bool isSupported(String symbol) =>
      PdfLatexVectorGlyphs.isSupported(symbol);

  factory PdfVectorGlyphSegment.create(String symbol, double fontSize) {
    final (wFactor, ascFactor, descFactor) = PdfLatexVectorGlyphs.metricsFor(
      symbol,
    );
    return PdfVectorGlyphSegment(
      symbol: symbol,
      fontSize: fontSize,
      width: fontSize * wFactor,
      ascent: fontSize * ascFactor,
      descent: fontSize * descFactor,
    );
  }
}

/// Backwards-compatible PDF layout wrapper around a shared [LatexLayoutBox]
/// tree produced by [LatexLayoutEngine].
final class PdfMathBox {
  const PdfMathBox(this.layoutBox);

  final LatexLayoutBox layoutBox;

  double get width => layoutBox.width;
  double get ascent => layoutBox.ascent;
  double get descent => layoutBox.descent;
  double get height => layoutBox.height;

  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    PdfLatexBoxPainter.paint(
      canvas,
      layoutBox,
      originX: originX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );
  }
}

/// Paints any [LatexLayoutBox] tree onto a `package:pdf` [PdfGraphics] canvas
/// using top-down baseline coordinates converted to PDF bottom-up Y.
abstract final class PdfLatexBoxPainter {
  static void paint(
    PdfGraphics canvas,
    LatexLayoutBox box, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    void child(LatexLayoutBox b, double x, double baselineY) => paint(
      canvas,
      b,
      originX: x,
      baselineTopDownY: baselineY,
      boxHeight: boxHeight,
      color: color,
    );

    void delim(
      String symbol,
      double leftX,
      double rightX,
      double topY,
      double bottomY,
      double fontSize,
    ) => PdfLatexDecorations.paintDelimiter(
      canvas,
      symbol: symbol,
      leftX: leftX,
      rightX: rightX,
      topY: topY,
      bottomY: bottomY,
      boxHeight: boxHeight,
      fontSize: fontSize,
      color: color,
    );

    switch (box) {
      case LatexSpaceBox():
        return;

      case LatexGroupBox():
        var cursorX = originX;
        for (final item in box.children) {
          child(item, cursorX, baselineTopDownY);
          cursorX += item.width;
        }

      case LatexTextBox():
        final segments = box.glyphPayload as List<PdfTextSegment>?;
        if (segments == null || segments.isEmpty) return;
        var cursorX = originX + box.leftPad;
        for (final seg in segments) {
          switch (seg) {
            case PdfFontTextSegment():
              canvas.setFillColor(color);
              canvas.drawString(
                seg.font,
                seg.fontSize,
                seg.text,
                cursorX,
                boxHeight - baselineTopDownY,
              );
            case PdfVectorGlyphSegment():
              PdfLatexVectorGlyphs.paint(
                canvas,
                symbol: seg.symbol,
                fontSize: seg.fontSize,
                width: seg.width,
                ascent: seg.ascent,
                descent: seg.descent,
                originX: cursorX,
                baselineTopDownY: baselineTopDownY,
                boxHeight: boxHeight,
                color: color,
              );
          }
          cursorX += seg.width;
        }

      case LatexFractionBox():
        final barLeft = originX + box.outerPad;
        final barPdfY = boxHeight - (baselineTopDownY - box.mathAxis);
        child(
          box.numerator,
          barLeft + (box.barWidth - box.numerator.width) * 0.5,
          baselineTopDownY - box.numShiftUp,
        );
        child(
          box.denominator,
          barLeft + (box.barWidth - box.denominator.width) * 0.5,
          baselineTopDownY + box.denShiftDown,
        );
        canvas.saveContext();
        canvas.setStrokeColor(color);
        canvas.setLineWidth(box.barThickness);
        canvas.setLineCap(PdfLineCap.round);
        canvas.moveTo(barLeft, barPdfY);
        canvas.lineTo(barLeft + box.barWidth, barPdfY);
        canvas.strokePath();
        canvas.restoreContext();

      case LatexSqrtBox():
        PdfLatexDecorations.paintSqrtOutline(
          canvas,
          box,
          originX: originX,
          baselineTopDownY: baselineTopDownY,
          boxHeight: boxHeight,
          color: color,
        );
        final rx = originX + box.indexExtraLeft;
        final index = box.index;
        if (index != null) {
          final indexX =
              (rx +
                      box.hookLead +
                      box.hookDrop * 0.45 -
                      index.width -
                      box.fontSize * 0.04)
                  .clamp(originX, rx + box.hookLead)
                  .toDouble();
          child(index, indexX, baselineTopDownY - box.indexBaselineAbove);
        }
        child(
          box.radicand,
          rx + box.radicalW + box.innerLeftPad,
          baselineTopDownY,
        );

      case LatexScriptBox():
        child(box.base, originX, baselineTopDownY);
        final scriptX = originX + box.base.width + box.gap;
        if (box.superscript != null) {
          child(box.superscript!, scriptX, baselineTopDownY - box.supShift);
        }
        if (box.subscript != null) {
          child(box.subscript!, scriptX, baselineTopDownY + box.subShift);
        }

      case LatexStackedScriptBox():
        final contentLeft = originX + box.leftPad;
        child(
          box.base,
          contentLeft + (box.contentW - box.base.width) * 0.5,
          baselineTopDownY + box.baseDrop,
        );
        if (box.superscript != null) {
          child(
            box.superscript!,
            contentLeft + (box.contentW - box.superscript!.width) * 0.5,
            baselineTopDownY - box.supShift,
          );
        }
        if (box.subscript != null) {
          child(
            box.subscript!,
            contentLeft + (box.contentW - box.subscript!.width) * 0.5,
            baselineTopDownY + box.subShift,
          );
        }

      case LatexDelimitedBox():
        final topY = baselineTopDownY - box.topExtent;
        final bottomY = baselineTopDownY + box.bottomExtent;
        if (box.leftW > 0.0) {
          delim(
            box.left.trim(),
            originX,
            originX + box.leftW,
            topY,
            bottomY,
            box.fontSize,
          );
        }
        final bodyX = originX + box.leftW + box.leftGap;
        child(box.body, bodyX, baselineTopDownY);
        if (box.rightW > 0.0) {
          final rightStart = bodyX + box.body.width + box.rightGap;
          delim(
            box.right.trim(),
            rightStart,
            rightStart + box.rightW,
            topY,
            bottomY,
            box.fontSize,
          );
        }

      case LatexMatrixBox():
        final topY = baselineTopDownY - box.topExtent;
        final bottomY = baselineTopDownY + box.bottomExtent;
        final leftStart = originX + box.outerPad;
        if (box.leftW > 0.0) {
          delim(
            box.leftDelimiter.trim(),
            leftStart,
            leftStart + box.leftW,
            topY,
            bottomY,
            box.fontSize,
          );
        }
        final contentLeft = leftStart + box.leftW + box.leftGap;
        var rowTop = (baselineTopDownY - box.mathAxis) - box.contentH * 0.5;
        for (var r = 0; r < box.rows.length; r++) {
          final row = box.rows[r];
          final rowBaselineY = rowTop + box.rowAscents[r];
          var colX = contentLeft;
          for (var c = 0; c < row.length && c < box.colWidths.length; c++) {
            final cell = row[c];
            final cellX = box.isCases
                ? colX
                : colX + (box.colWidths[c] - cell.width) * 0.5;
            child(cell, cellX, rowBaselineY);
            colX += box.colWidths[c] + box.colGap;
          }
          rowTop += box.rowAscents[r] + box.rowDescents[r] + box.rowGap;
        }
        if (box.rightW > 0.0) {
          final rightStart = contentLeft + box.contentW + box.rightGap;
          delim(
            box.rightDelimiter.trim(),
            rightStart,
            rightStart + box.rightW,
            topY,
            bottomY,
            box.fontSize,
          );
        }

      case LatexAccentBox():
        final bodyX = originX + (box.width - box.body.width) * 0.5;
        child(box.body, bodyX, baselineTopDownY);
        PdfLatexDecorations.paintAccentDecoration(
          canvas,
          box,
          originX: originX,
          baselineTopDownY: baselineTopDownY,
          boxHeight: boxHeight,
          color: color,
        );

      case LatexBinomBox():
        final topY = baselineTopDownY - box.topExtent;
        final bottomY = baselineTopDownY + box.bottomExtent;
        final leftStart = originX + box.outerPad;
        delim(
          '(',
          leftStart,
          leftStart + box.leftW,
          topY,
          bottomY,
          box.fontSize,
        );
        final innerLeft = leftStart + box.leftW + box.innerGap;
        child(
          box.top,
          innerLeft + (box.innerW - box.top.width) * 0.5,
          baselineTopDownY - box.topShiftUp,
        );
        child(
          box.bottom,
          innerLeft + (box.innerW - box.bottom.width) * 0.5,
          baselineTopDownY + box.bottomShiftDown,
        );
        final rightStart = innerLeft + box.innerW + box.innerGap;
        delim(
          ')',
          rightStart,
          rightStart + box.rightW,
          topY,
          bottomY,
          box.fontSize,
        );
    }
  }
}
