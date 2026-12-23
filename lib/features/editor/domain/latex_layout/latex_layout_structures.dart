// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart structural mathematical layout builders (fractions, radicals,
/// matrices/cases, binomials, stretchy delimiters, and over-accents).
///
/// Zero `dart:ui`, Flutter, or PDF imports by design.
library;

import 'dart:math' as math;

import '../latex/latex_ast.dart';
import 'latex_layout_boxes.dart';
import 'latex_layout_metrics.dart';

/// Recursive callback used by [LatexLayoutStructures] to lay out child AST
/// nodes at a target [fontSize].
typedef LatexChildLayouter = LatexLayoutBox Function(
  LatexNode node, {
  required double fontSize,
});

/// Pure structural layout builders shared across Canvas and PDF backends.
abstract final class LatexLayoutStructures {
  static LatexFractionBox layoutFraction(
    LatexFractionNode node, {
    required double fontSize,
    required LatexChildLayouter layoutChild,
  }) {
    final childSize = math.max(6.0, fontSize * 0.82);
    final numBox = layoutChild(node.numerator, fontSize: childSize);
    final denBox = layoutChild(node.denominator, fontSize: childSize);

    final mathAxis = LatexLayoutMetrics.mathAxis(fontSize);
    final barThickness = math.max(1.0, fontSize * 0.06);
    final gap = math.max(2.0, fontSize * 0.14);
    final innerPad = fontSize * 0.14;
    final outerPad = fontSize * 0.08;

    final barWidth = math.max(numBox.width, denBox.width) + innerPad * 2.0;
    final numShiftUp = mathAxis + barThickness * 0.5 + gap + numBox.descent;
    final denShiftDown = -mathAxis + barThickness * 0.5 + gap + denBox.ascent;

    final ascent = numShiftUp + numBox.ascent;
    final descent = math.max(
      LatexLayoutMetrics.defaultDescent(fontSize),
      denShiftDown + denBox.descent,
    );

    return LatexFractionBox(
      numerator: numBox,
      denominator: denBox,
      mathAxis: mathAxis,
      barThickness: barThickness,
      barWidth: barWidth,
      outerPad: outerPad,
      numShiftUp: numShiftUp,
      denShiftDown: denShiftDown,
      width: barWidth + outerPad * 2.0,
      ascent: ascent,
      descent: descent,
    );
  }

  static LatexSqrtBox layoutSqrt(
    LatexSqrtNode node, {
    required double fontSize,
    required LatexChildLayouter layoutChild,
  }) {
    final radBox = layoutChild(node.radicand, fontSize: fontSize);
    final indexBox = node.index != null
        ? layoutChild(node.index!, fontSize: math.max(5.5, fontSize * 0.58))
        : null;

    final strokeW = math.max(1.1, fontSize * 0.065);
    final topPad = math.max(2.2, fontSize * 0.16) + strokeW;
    final radTopOffset = radBox.ascent + topPad;
    final radBottomOffset = math.max(radBox.descent, fontSize * 0.18);

    final hookLead = math.max(3.5, fontSize * 0.20);
    final hookDrop = math.max(3.5, fontSize * 0.22);
    final hookRise = math.max(5.5, fontSize * 0.34);
    final radicalW = hookLead + hookDrop + hookRise;
    final innerLeftPad = fontSize * 0.06;
    final rightPad = fontSize * 0.14;

    var indexExtraLeft = 0.0;
    var indexBaselineAbove = 0.0;
    var ascent = radTopOffset + strokeW * 0.5;
    if (indexBox != null) {
      indexExtraLeft = math.max(
        0.0,
        indexBox.width - (hookLead + hookDrop * 0.45) + fontSize * 0.06,
      );
      final hookMidAbove = math.max(
        fontSize * 0.24,
        (radTopOffset - radBottomOffset) * 0.35,
      );
      indexBaselineAbove = hookMidAbove + indexBox.descent + fontSize * 0.10;
      final indexTopAbove = indexBaselineAbove + indexBox.ascent;
      if (indexTopAbove > ascent) {
        ascent = indexTopAbove;
      }
    }

    return LatexSqrtBox(
      radicand: radBox,
      index: indexBox,
      fontSize: fontSize,
      strokeW: strokeW,
      radTopOffset: radTopOffset,
      radBottomOffset: radBottomOffset,
      hookLead: hookLead,
      hookDrop: hookDrop,
      radicalW: radicalW,
      innerLeftPad: innerLeftPad,
      rightPad: rightPad,
      indexExtraLeft: indexExtraLeft,
      indexBaselineAbove: indexBaselineAbove,
      width: indexExtraLeft + radicalW + innerLeftPad + radBox.width + rightPad,
      ascent: ascent,
      descent: radBottomOffset + strokeW * 0.5,
    );
  }

  static LatexMatrixBox layoutMatrix(
    LatexMatrixNode node, {
    required double fontSize,
    required LatexChildLayouter layoutChild,
  }) {
    final rowBoxes = <List<LatexLayoutBox>>[
      for (final row in node.rows)
        <LatexLayoutBox>[
          for (final cell in row) layoutChild(cell, fontSize: fontSize),
        ],
    ];

    var colCount = 0;
    for (final row in rowBoxes) {
      if (row.length > colCount) colCount = row.length;
    }

    final colGap = node.kind.isCases ? fontSize * 0.90 : fontSize * 0.65;
    final rowGap = math.max(3.0, fontSize * 0.24);
    final hasDelims =
        node.kind.leftDelimiter.isNotEmpty ||
        node.kind.rightDelimiter.isNotEmpty;

    final List<double> colWidths;
    final List<double> rowAscents;
    final List<double> rowDescents;
    double contentW;
    double contentH;

    if (rowBoxes.isEmpty || colCount == 0) {
      colWidths = const <double>[];
      rowAscents = const <double>[];
      rowDescents = const <double>[];
      contentW = hasDelims ? fontSize * 0.36 : 0.0;
      contentH = LatexLayoutMetrics.emptyHeight(fontSize);
    } else {
      colWidths = List<double>.filled(colCount, 0.0);
      rowAscents = List<double>.filled(
        rowBoxes.length,
        LatexLayoutMetrics.defaultAscent(fontSize),
      );
      rowDescents = List<double>.filled(
        rowBoxes.length,
        LatexLayoutMetrics.defaultDescent(fontSize),
      );

      for (var r = 0; r < rowBoxes.length; r++) {
        final row = rowBoxes[r];
        for (var c = 0; c < row.length; c++) {
          final cell = row[c];
          if (cell.width > colWidths[c]) colWidths[c] = cell.width;
          if (cell.ascent > rowAscents[r]) rowAscents[r] = cell.ascent;
          if (cell.descent > rowDescents[r]) rowDescents[r] = cell.descent;
        }
      }

      contentW =
          colWidths.fold(0.0, (a, b) => a + b) +
          colGap * math.max(0, colCount - 1);
      if (contentW <= 0.0 && hasDelims) {
        contentW = fontSize * 0.36;
      }

      contentH = 0.0;
      for (var r = 0; r < rowBoxes.length; r++) {
        contentH += rowAscents[r] + rowDescents[r];
      }
      contentH += rowGap * math.max(0, rowBoxes.length - 1);
    }

    final mathAxis = LatexLayoutMetrics.mathAxis(fontSize);
    final padY = fontSize * 0.12;
    final totalH = math.max(contentH + padY * 2.0, fontSize * 1.04);
    final topExtent = totalH * 0.5 + mathAxis;
    final bottomExtent = math.max(
      LatexLayoutMetrics.defaultDescent(fontSize),
      totalH * 0.5 - mathAxis,
    );
    final delimHeight = topExtent + bottomExtent;

    final leftDelim = node.kind.leftDelimiter;
    final rightDelim = node.kind.rightDelimiter;
    final leftW = LatexLayoutMetrics.delimiterWidth(
      leftDelim,
      fontSize,
      delimHeight,
    );
    final rightW = LatexLayoutMetrics.delimiterWidth(
      rightDelim,
      fontSize,
      delimHeight,
    );
    final innerGap = fontSize * 0.14;
    final leftGap = leftW > 0.0 ? innerGap : 0.0;
    final rightGap = rightW > 0.0 ? innerGap : 0.0;
    final outerPad = hasDelims ? fontSize * 0.05 : 0.0;

    return LatexMatrixBox(
      rows: rowBoxes,
      colWidths: colWidths,
      rowAscents: rowAscents,
      rowDescents: rowDescents,
      colGap: colGap,
      rowGap: rowGap,
      isCases: node.kind.isCases,
      leftDelimiter: leftDelim,
      rightDelimiter: rightDelim,
      fontSize: fontSize,
      mathAxis: mathAxis,
      contentW: contentW,
      contentH: contentH,
      leftW: leftW,
      rightW: rightW,
      leftGap: leftGap,
      rightGap: rightGap,
      outerPad: outerPad,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      width:
          outerPad + leftW + leftGap + contentW + rightGap + rightW + outerPad,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  static LatexAccentBox layoutAccent(
    LatexAccentNode node, {
    required double fontSize,
    required LatexChildLayouter layoutChild,
  }) {
    final bodyBox = layoutChild(node.body, fontSize: fontSize);
    final totalW = math.max(bodyBox.width, fontSize * 0.45);
    final accentGap = math.max(1.2, fontSize * 0.06);
    final accentHeight = LatexLayoutMetrics.accentHeight(node.kind, fontSize);
    final topPad = fontSize * 0.04;

    return LatexAccentBox(
      kind: node.kind,
      body: bodyBox,
      fontSize: fontSize,
      accentGap: accentGap,
      accentHeight: accentHeight,
      width: totalW,
      ascent: bodyBox.ascent + accentGap + accentHeight + topPad,
      descent: bodyBox.descent,
    );
  }

  static LatexBinomBox layoutBinom(
    LatexBinomNode node, {
    required double fontSize,
    required LatexChildLayouter layoutChild,
  }) {
    final childSize = math.max(6.0, fontSize * 0.82);
    final topBox = layoutChild(node.top, fontSize: childSize);
    final bottomBox = layoutChild(node.bottom, fontSize: childSize);

    final mathAxis = LatexLayoutMetrics.mathAxis(fontSize);
    final gap = math.max(2.5, fontSize * 0.22);
    final halfGap = gap * 0.5;
    final topShiftUp = mathAxis + halfGap + topBox.descent;
    final bottomShiftDown = -mathAxis + halfGap + bottomBox.ascent;

    final padY = fontSize * 0.10;
    final rawTopAbove = topShiftUp + topBox.ascent + padY;
    final rawBottomBelow = math.max(
      fontSize * 0.26,
      bottomShiftDown + bottomBox.descent + padY,
    );
    final halfSpan = math.max(
      rawTopAbove - mathAxis,
      rawBottomBelow + mathAxis,
    );
    final topExtent = halfSpan + mathAxis;
    final bottomExtent = math.max(
      LatexLayoutMetrics.defaultDescent(fontSize),
      halfSpan - mathAxis,
    );
    final delimHeight = topExtent + bottomExtent;

    final leftW = LatexLayoutMetrics.delimiterWidth('(', fontSize, delimHeight);
    final rightW = LatexLayoutMetrics.delimiterWidth(
      ')',
      fontSize,
      delimHeight,
    );
    final innerGap = fontSize * 0.10;
    final outerPad = fontSize * 0.05;
    final innerW = math.max(
      math.max(topBox.width, bottomBox.width),
      fontSize * 0.35,
    );

    return LatexBinomBox(
      top: topBox,
      bottom: bottomBox,
      fontSize: fontSize,
      topShiftUp: topShiftUp,
      bottomShiftDown: bottomShiftDown,
      innerW: innerW,
      leftW: leftW,
      rightW: rightW,
      innerGap: innerGap,
      outerPad: outerPad,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      width:
          outerPad + leftW + innerGap + innerW + innerGap + rightW + outerPad,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  static LatexDelimitedBox layoutDelimited(
    LatexDelimitedNode node, {
    required double fontSize,
    required LatexChildLayouter layoutChild,
  }) {
    final bodyBox = layoutChild(node.body, fontSize: fontSize);
    final padY = fontSize * 0.07;
    final topExtent = math.max(bodyBox.ascent + padY, fontSize * 0.78);
    final bottomExtent = math.max(bodyBox.descent + padY, fontSize * 0.26);
    final delimHeight = topExtent + bottomExtent;

    final leftW = LatexLayoutMetrics.delimiterWidth(
      node.left,
      fontSize,
      delimHeight,
    );
    final rightW = LatexLayoutMetrics.delimiterWidth(
      node.right,
      fontSize,
      delimHeight,
    );
    final innerGap = fontSize * 0.06;
    final leftGap = leftW > 0.0 ? innerGap : 0.0;
    final rightGap = rightW > 0.0 ? innerGap : 0.0;

    return LatexDelimitedBox(
      left: node.left,
      right: node.right,
      body: bodyBox,
      fontSize: fontSize,
      leftW: leftW,
      rightW: rightW,
      leftGap: leftGap,
      rightGap: rightGap,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      width: leftW + leftGap + bodyBox.width + rightGap + rightW,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }
}
