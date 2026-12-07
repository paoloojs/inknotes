import 'dart:math' as math;

import 'package:pdf/pdf.dart';

import 'pdf_latex_vector_glyphs.dart';

/// Base layout box for vector PDF LaTeX equation rendering.
sealed class PdfMathBox {
  const PdfMathBox({
    required this.width,
    required this.ascent,
    required this.descent,
  });

  final double width;
  final double ascent;
  final double descent;

  double get height => ascent + descent;

  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  });
}

final class PdfSpaceBox extends PdfMathBox {
  const PdfSpaceBox({
    required super.width,
    required super.ascent,
    required super.descent,
  });

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {}
}

final class PdfGroupBox extends PdfMathBox {
  const PdfGroupBox({
    required this.children,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final List<PdfMathBox> children;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    var cursorX = originX;
    for (final child in children) {
      child.paint(
        canvas,
        originX: cursorX,
        baselineTopDownY: baselineTopDownY,
        boxHeight: boxHeight,
        color: color,
      );
      cursorX += child.width;
    }
  }
}

final class PdfTextRunBox extends PdfMathBox {
  const PdfTextRunBox({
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

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    canvas.setFillColor(color);
    canvas.drawString(
      font,
      fontSize,
      text,
      originX,
      boxHeight - baselineTopDownY,
    );
  }
}

/// Pure-vector PDF stroke glyph box for non-WinAnsi mathematical symbols.
final class PdfVectorGlyphBox extends PdfMathBox {
  const PdfVectorGlyphBox({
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

  factory PdfVectorGlyphBox.create(String symbol, double fontSize) {
    final (wFactor, ascFactor, descFactor) =
        PdfLatexVectorGlyphs.metricsFor(symbol);
    return PdfVectorGlyphBox(
      symbol: symbol,
      fontSize: fontSize,
      width: fontSize * wFactor,
      ascent: fontSize * ascFactor,
      descent: fontSize * descFactor,
    );
  }

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    PdfLatexVectorGlyphs.paint(
      canvas,
      symbol: symbol,
      fontSize: fontSize,
      width: width,
      ascent: ascent,
      descent: descent,
      originX: originX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );
  }
}

final class PdfFractionBox extends PdfMathBox {
  const PdfFractionBox({
    required this.numerator,
    required this.denominator,
    required this.mathAxis,
    required this.barThickness,
    required this.barWidth,
    required this.outerPad,
    required this.numShiftUp,
    required this.denShiftDown,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final PdfMathBox numerator;
  final PdfMathBox denominator;
  final double mathAxis;
  final double barThickness;
  final double barWidth;
  final double outerPad;
  final double numShiftUp;
  final double denShiftDown;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final barLeft = originX + outerPad;
    final barPdfY = boxHeight - (baselineTopDownY - mathAxis);

    numerator.paint(
      canvas,
      originX: barLeft + (barWidth - numerator.width) * 0.5,
      baselineTopDownY: baselineTopDownY - numShiftUp,
      boxHeight: boxHeight,
      color: color,
    );
    denominator.paint(
      canvas,
      originX: barLeft + (barWidth - denominator.width) * 0.5,
      baselineTopDownY: baselineTopDownY + denShiftDown,
      boxHeight: boxHeight,
      color: color,
    );

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(barThickness);
    canvas.setLineCap(PdfLineCap.round);
    canvas.moveTo(barLeft, barPdfY);
    canvas.lineTo(barLeft + barWidth, barPdfY);
    canvas.strokePath();
    canvas.restoreContext();
  }
}

final class PdfSqrtBox extends PdfMathBox {
  const PdfSqrtBox({
    required this.radicand,
    required this.index,
    required this.fontSize,
    required this.strokeW,
    required this.radTopOffset,
    required this.radBottomOffset,
    required this.hookLead,
    required this.hookDrop,
    required this.radicalW,
    required this.innerLeftPad,
    required this.rightPad,
    required this.indexExtraLeft,
    required this.indexBaselineAbove,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final PdfMathBox radicand;
  final PdfMathBox? index;
  final double fontSize;
  final double strokeW;
  final double radTopOffset;
  final double radBottomOffset;
  final double hookLead;
  final double hookDrop;
  final double radicalW;
  final double innerLeftPad;
  final double rightPad;
  final double indexExtraLeft;
  final double indexBaselineAbove;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final rx = originX + indexExtraLeft;
    final topY = baselineTopDownY - radTopOffset;
    final bottomY = baselineTopDownY + radBottomOffset;
    final midY = baselineTopDownY -
        math.max(fontSize * 0.24, (radTopOffset - radBottomOffset) * 0.35);
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(strokeW);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.miter);
    canvas.moveTo(rx, py(midY + fontSize * 0.04));
    canvas.lineTo(rx + hookLead, py(midY - fontSize * 0.03));
    canvas.lineTo(rx + hookLead + hookDrop, py(bottomY));
    canvas.lineTo(rx + radicalW, py(topY));
    canvas.lineTo(
      rx + radicalW + innerLeftPad + radicand.width + rightPad * 0.85,
      py(topY),
    );
    canvas.strokePath();
    canvas.restoreContext();

    if (index != null) {
      final indexX =
          (rx + hookLead + hookDrop * 0.45 - index!.width - fontSize * 0.04)
              .clamp(originX, rx + hookLead)
              .toDouble();
      index!.paint(
        canvas,
        originX: indexX,
        baselineTopDownY: baselineTopDownY - indexBaselineAbove,
        boxHeight: boxHeight,
        color: color,
      );
    }

    radicand.paint(
      canvas,
      originX: rx + radicalW + innerLeftPad,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );
  }
}

final class PdfScriptBox extends PdfMathBox {
  const PdfScriptBox({
    required this.base,
    required this.superscript,
    required this.subscript,
    required this.gap,
    required this.supShift,
    required this.subShift,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final PdfMathBox base;
  final PdfMathBox? superscript;
  final PdfMathBox? subscript;
  final double gap;
  final double supShift;
  final double subShift;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    base.paint(
      canvas,
      originX: originX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );
    final scriptX = originX + base.width + gap;
    superscript?.paint(
      canvas,
      originX: scriptX,
      baselineTopDownY: baselineTopDownY - supShift,
      boxHeight: boxHeight,
      color: color,
    );
    subscript?.paint(
      canvas,
      originX: scriptX,
      baselineTopDownY: baselineTopDownY + subShift,
      boxHeight: boxHeight,
      color: color,
    );
  }
}

final class PdfDelimitedBox extends PdfMathBox {
  const PdfDelimitedBox({
    required this.left,
    required this.right,
    required this.body,
    required this.fontSize,
    required this.leftW,
    required this.rightW,
    required this.leftGap,
    required this.rightGap,
    required this.topExtent,
    required this.bottomExtent,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String left;
  final String right;
  final PdfMathBox body;
  final double fontSize;
  final double leftW;
  final double rightW;
  final double leftGap;
  final double rightGap;
  final double topExtent;
  final double bottomExtent;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final topY = baselineTopDownY - topExtent;
    final bottomY = baselineTopDownY + bottomExtent;

    if (leftW > 0.0) {
      _paintDelimiter(
        canvas,
        symbol: left.trim(),
        leftX: originX,
        rightX: originX + leftW,
        topY: topY,
        bottomY: bottomY,
        boxHeight: boxHeight,
        fontSize: fontSize,
        color: color,
      );
    }

    final bodyX = originX + leftW + leftGap;
    body.paint(
      canvas,
      originX: bodyX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );

    if (rightW > 0.0) {
      final rightStart = bodyX + body.width + rightGap;
      _paintDelimiter(
        canvas,
        symbol: right.trim(),
        leftX: rightStart,
        rightX: rightStart + rightW,
        topY: topY,
        bottomY: bottomY,
        boxHeight: boxHeight,
        fontSize: fontSize,
        color: color,
      );
    }
  }

  static void _paintDelimiter(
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
    final strokeW = math.max(0.85, fontSize * 0.065);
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
        canvas.curveTo(
          midX,
          py(midY + h * 0.08),
          midX,
          py(b),
          r,
          py(b),
        );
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
        canvas.curveTo(
          midX,
          py(midY + h * 0.08),
          midX,
          py(b),
          l,
          py(b),
        );
        canvas.strokePath();
      case '|':
        canvas.moveTo(midX, py(t));
        canvas.lineTo(midX, py(b));
        canvas.strokePath();
      case '||' || '‖':
        final off = math.max(1.4, (r - l) * 0.22);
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
}
