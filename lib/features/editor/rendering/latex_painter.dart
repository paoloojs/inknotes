// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/latex_engine.dart';
import '../domain/latex_layout/latex_layout_engine.dart';
import 'latex/latex_canvas_glyphs.dart';

/// Pure-Flutter mathematical typesetting canvas facade driven by
/// [LatexEngine.parse] and the shared pure-Dart [LatexLayoutEngine].
///
/// Consumes the backend-agnostic [LatexLayoutBox] tree (`width`, `ascent`,
/// `descent`) measured via [FlutterLatexGlyphMeasurer] and paints crisp vector
/// geometry for fraction bars, radical hooks + overbars, stacked limits,
/// matrices/cases, mathematical accents, binomials, and height-matched scaled
/// delimiters onto a Flutter [Canvas].
abstract final class LatexCanvasRenderer {
  /// Measures the natural typographic size of [latex] at [fontSize] (in
  /// logical pixels / PostScript points).
  static Size measure(
    String latex, {
    required double fontSize,
    required Color color,
  }) {
    final trimmed = latex.trim();
    if (trimmed.isEmpty) {
      return Size(0.0, LatexLayoutMetrics.emptyHeight(fontSize));
    }
    final root = LatexEngine.parse(trimmed);
    final box = LatexLayoutEngine.layout(
      root,
      fontSize: fontSize,
      measurer: FlutterLatexGlyphMeasurer(color: color),
    );
    try {
      return Size(box.width, box.height);
    } finally {
      _disposeBoxPainters(box);
    }
  }

  /// Paints [latex] centered inside [bounds].
  ///
  /// When [fitToBounds] is true (default), smoothly scales the laid-out box
  /// tree down whenever its natural width or height exceeds [bounds] so
  /// equations never overflow or clip harshly.
  static void paint(
    Canvas canvas,
    Rect bounds, {
    required String latex,
    required double fontSize,
    required Color color,
    bool fitToBounds = true,
  }) {
    if (bounds.isEmpty) return;
    final trimmed = latex.trim();
    if (trimmed.isEmpty) return;

    final root = LatexEngine.parse(trimmed);
    final box = LatexLayoutEngine.layout(
      root,
      fontSize: fontSize,
      measurer: FlutterLatexGlyphMeasurer(color: color),
    );
    try {
      if (box.width <= 0.0 || box.height <= 0.0) return;

      var scale = 1.0;
      if (fitToBounds) {
        final scaleX = bounds.width / box.width;
        final scaleY = bounds.height / box.height;
        scale = math.min(1.0, math.min(scaleX, scaleY));
        if (!scale.isFinite || scale <= 0.0) return;
      }

      final scaledW = box.width * scale;
      final scaledH = box.height * scale;
      final dx = bounds.left + (bounds.width - scaledW) * 0.5;
      final dy = bounds.top + (bounds.height - scaledH) * 0.5;

      canvas.save();
      canvas.clipRect(bounds);
      canvas.translate(dx, dy);
      if (scale != 1.0) {
        canvas.scale(scale, scale);
      }
      _paintBox(canvas, box, Offset(0.0, box.ascent), color);
      canvas.restore();
    } finally {
      _disposeBoxPainters(box);
    }
  }

  static void _disposeBoxPainters(LatexLayoutBox box) {
    switch (box) {
      case LatexSpaceBox():
        return;
      case LatexGroupBox():
        for (final child in box.children) {
          _disposeBoxPainters(child);
        }
      case LatexTextBox():
        (box.glyphPayload as TextPainter?)?.dispose();
      case LatexFractionBox():
        _disposeBoxPainters(box.numerator);
        _disposeBoxPainters(box.denominator);
      case LatexSqrtBox():
        if (box.index != null) _disposeBoxPainters(box.index!);
        _disposeBoxPainters(box.radicand);
      case LatexScriptBox():
        _disposeBoxPainters(box.base);
        if (box.superscript != null) _disposeBoxPainters(box.superscript!);
        if (box.subscript != null) _disposeBoxPainters(box.subscript!);
      case LatexStackedScriptBox():
        _disposeBoxPainters(box.base);
        if (box.superscript != null) _disposeBoxPainters(box.superscript!);
        if (box.subscript != null) _disposeBoxPainters(box.subscript!);
      case LatexDelimitedBox():
        _disposeBoxPainters(box.body);
      case LatexMatrixBox():
        for (final row in box.rows) {
          for (final cell in row) {
            _disposeBoxPainters(cell);
          }
        }
      case LatexAccentBox():
        _disposeBoxPainters(box.body);
      case LatexBinomBox():
        _disposeBoxPainters(box.top);
        _disposeBoxPainters(box.bottom);
    }
  }

  static void _paintBox(
    Canvas canvas,
    LatexLayoutBox box,
    Offset baselineOrigin,
    Color color,
  ) {
    switch (box) {
      case LatexSpaceBox():
        return;

      case LatexGroupBox():
        var cursorX = baselineOrigin.dx;
        for (final child in box.children) {
          _paintBox(canvas, child, Offset(cursorX, baselineOrigin.dy), color);
          cursorX += child.width;
        }

      case LatexTextBox():
        final painter = box.glyphPayload as TextPainter?;
        painter?.paint(
          canvas,
          Offset(
            baselineOrigin.dx + box.leftPad,
            baselineOrigin.dy - box.ascent,
          ),
        );

      case LatexFractionBox():
        final barLeft = baselineOrigin.dx + box.outerPad;
        final barY = baselineOrigin.dy - box.mathAxis;
        final numX = barLeft + (box.barWidth - box.numerator.width) * 0.5;
        _paintBox(
          canvas,
          box.numerator,
          Offset(numX, baselineOrigin.dy - box.numShiftUp),
          color,
        );
        final denX = barLeft + (box.barWidth - box.denominator.width) * 0.5;
        _paintBox(
          canvas,
          box.denominator,
          Offset(denX, baselineOrigin.dy + box.denShiftDown),
          color,
        );
        final barPaint = Paint()
          ..color = color
          ..strokeWidth = box.barThickness
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true;
        canvas.drawLine(
          Offset(barLeft, barY),
          Offset(barLeft + box.barWidth, barY),
          barPaint,
        );

      case LatexSqrtBox():
        LatexCanvasGlyphs.paintSqrtOutline(
          canvas,
          box,
          baselineOrigin: baselineOrigin,
          color: color,
        );
        final rx = baselineOrigin.dx + box.indexExtraLeft;
        final index = box.index;
        if (index != null) {
          final indexX =
              (rx +
                      box.hookLead +
                      box.hookDrop * 0.45 -
                      index.width -
                      box.fontSize * 0.04)
                  .clamp(baselineOrigin.dx, rx + box.hookLead)
                  .toDouble();
          _paintBox(
            canvas,
            index,
            Offset(indexX, baselineOrigin.dy - box.indexBaselineAbove),
            color,
          );
        }
        _paintBox(
          canvas,
          box.radicand,
          Offset(rx + box.radicalW + box.innerLeftPad, baselineOrigin.dy),
          color,
        );

      case LatexScriptBox():
        _paintBox(canvas, box.base, baselineOrigin, color);
        final scriptX = baselineOrigin.dx + box.base.width + box.gap;
        if (box.superscript != null) {
          _paintBox(
            canvas,
            box.superscript!,
            Offset(scriptX, baselineOrigin.dy - box.supShift),
            color,
          );
        }
        if (box.subscript != null) {
          _paintBox(
            canvas,
            box.subscript!,
            Offset(scriptX, baselineOrigin.dy + box.subShift),
            color,
          );
        }

      case LatexStackedScriptBox():
        final contentLeft = baselineOrigin.dx + box.leftPad;
        final baseX = contentLeft + (box.contentW - box.base.width) * 0.5;
        _paintBox(
          canvas,
          box.base,
          Offset(baseX, baselineOrigin.dy + box.baseDrop),
          color,
        );
        if (box.superscript != null) {
          final supX =
              contentLeft + (box.contentW - box.superscript!.width) * 0.5;
          _paintBox(
            canvas,
            box.superscript!,
            Offset(supX, baselineOrigin.dy - box.supShift),
            color,
          );
        }
        if (box.subscript != null) {
          final subX =
              contentLeft + (box.contentW - box.subscript!.width) * 0.5;
          _paintBox(
            canvas,
            box.subscript!,
            Offset(subX, baselineOrigin.dy + box.subShift),
            color,
          );
        }

      case LatexDelimitedBox():
        final topY = baselineOrigin.dy - box.topExtent;
        final bottomY = baselineOrigin.dy + box.bottomExtent;
        if (box.leftW > 0.0) {
          LatexCanvasGlyphs.paintDelimiter(
            canvas,
            symbol: box.left.trim(),
            rect: Rect.fromLTRB(
              baselineOrigin.dx,
              topY,
              baselineOrigin.dx + box.leftW,
              bottomY,
            ),
            color: color,
            fontSize: box.fontSize,
          );
        }
        final bodyX = baselineOrigin.dx + box.leftW + box.leftGap;
        _paintBox(canvas, box.body, Offset(bodyX, baselineOrigin.dy), color);
        if (box.rightW > 0.0) {
          final rightX = bodyX + box.body.width + box.rightGap;
          LatexCanvasGlyphs.paintDelimiter(
            canvas,
            symbol: box.right.trim(),
            rect: Rect.fromLTRB(rightX, topY, rightX + box.rightW, bottomY),
            color: color,
            fontSize: box.fontSize,
          );
        }

      case LatexMatrixBox():
        final topY = baselineOrigin.dy - box.topExtent;
        final bottomY = baselineOrigin.dy + box.bottomExtent;
        final leftStart = baselineOrigin.dx + box.outerPad;
        if (box.leftW > 0.0) {
          LatexCanvasGlyphs.paintDelimiter(
            canvas,
            symbol: box.leftDelimiter.trim(),
            rect: Rect.fromLTRB(
              leftStart,
              topY,
              leftStart + box.leftW,
              bottomY,
            ),
            color: color,
            fontSize: box.fontSize,
          );
        }
        final contentLeft = leftStart + box.leftW + box.leftGap;
        var rowTop = (baselineOrigin.dy - box.mathAxis) - box.contentH * 0.5;
        for (var r = 0; r < box.rows.length; r++) {
          final row = box.rows[r];
          final rowBaselineY = rowTop + box.rowAscents[r];
          var colX = contentLeft;
          for (var c = 0; c < row.length; c++) {
            final cell = row[c];
            final cellX = box.isCases
                ? colX
                : colX + (box.colWidths[c] - cell.width) * 0.5;
            _paintBox(canvas, cell, Offset(cellX, rowBaselineY), color);
            colX += box.colWidths[c] + box.colGap;
          }
          rowTop += box.rowAscents[r] + box.rowDescents[r] + box.rowGap;
        }
        if (box.rightW > 0.0) {
          final rightX = contentLeft + box.contentW + box.rightGap;
          LatexCanvasGlyphs.paintDelimiter(
            canvas,
            symbol: box.rightDelimiter.trim(),
            rect: Rect.fromLTRB(rightX, topY, rightX + box.rightW, bottomY),
            color: color,
            fontSize: box.fontSize,
          );
        }

      case LatexAccentBox():
        final bodyX = baselineOrigin.dx + (box.width - box.body.width) * 0.5;
        _paintBox(canvas, box.body, Offset(bodyX, baselineOrigin.dy), color);
        LatexCanvasGlyphs.paintAccentDecoration(
          canvas,
          box,
          baselineOrigin: baselineOrigin,
          color: color,
        );

      case LatexBinomBox():
        final topY = baselineOrigin.dy - box.topExtent;
        final bottomY = baselineOrigin.dy + box.bottomExtent;
        final leftStart = baselineOrigin.dx + box.outerPad;
        LatexCanvasGlyphs.paintDelimiter(
          canvas,
          symbol: '(',
          rect: Rect.fromLTRB(leftStart, topY, leftStart + box.leftW, bottomY),
          color: color,
          fontSize: box.fontSize,
        );
        final innerLeft = leftStart + box.leftW + box.innerGap;
        final topX = innerLeft + (box.innerW - box.top.width) * 0.5;
        _paintBox(
          canvas,
          box.top,
          Offset(topX, baselineOrigin.dy - box.topShiftUp),
          color,
        );
        final bottomX = innerLeft + (box.innerW - box.bottom.width) * 0.5;
        _paintBox(
          canvas,
          box.bottom,
          Offset(bottomX, baselineOrigin.dy + box.bottomShiftDown),
          color,
        );
        final rightStart = innerLeft + box.innerW + box.innerGap;
        LatexCanvasGlyphs.paintDelimiter(
          canvas,
          symbol: ')',
          rect: Rect.fromLTRB(
            rightStart,
            topY,
            rightStart + box.rightW,
            bottomY,
          ),
          color: color,
          fontSize: box.fontSize,
        );
    }
  }
}

/// [CustomPainter] wrapper around [LatexCanvasRenderer.paint] for embedding
/// equations in [PageObjectItem] and live preview dialogs.
final class LatexPainter extends CustomPainter {
  const LatexPainter({
    required this.latex,
    required this.fontSize,
    required this.color,
    this.fitToBounds = true,
    this.padding = EdgeInsets.zero,
  });

  final String latex;
  final double fontSize;
  final Color color;
  final bool fitToBounds;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = padding.deflateRect(Offset.zero & size);
    if (bounds.isEmpty) return;
    LatexCanvasRenderer.paint(
      canvas,
      bounds,
      latex: latex,
      fontSize: fontSize,
      color: color,
      fitToBounds: fitToBounds,
    );
  }

  @override
  bool shouldRepaint(covariant LatexPainter oldDelegate) =>
      oldDelegate.latex != latex ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.color != color ||
      oldDelegate.fitToBounds != fitToBounds ||
      oldDelegate.padding != padding;
}
