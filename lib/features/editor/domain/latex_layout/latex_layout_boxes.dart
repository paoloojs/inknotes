// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Immutable backend-agnostic mathematical layout box tree produced by
/// [LatexLayoutEngine] and rendered by both Flutter Canvas and vector PDF
/// painters.
///
/// Zero `dart:ui`, Flutter, or PDF imports by design.
library;

import '../latex/latex_ast.dart';

/// Base typographic layout box defined by `width`, `ascent` (above alphabetic
/// baseline), and `descent` (below alphabetic baseline).
sealed class LatexLayoutBox {
  const LatexLayoutBox({
    required this.width,
    required this.ascent,
    required this.descent,
  });

  final double width;
  final double ascent;
  final double descent;

  double get height => ascent + descent;
}

/// Blank horizontal spacing box (`\,`, `\quad`, empty group fallback, etc.).
final class LatexSpaceBox extends LatexLayoutBox {
  const LatexSpaceBox({
    required super.width,
    required super.ascent,
    required super.descent,
  });
}

/// Horizontal sequence of baseline-aligned child boxes.
final class LatexGroupBox extends LatexLayoutBox {
  const LatexGroupBox({
    required this.children,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final List<LatexLayoutBox> children;
}

/// Single measured text/symbol run with precomputed math spacing padding and
/// an optional backend-owned [glyphPayload].
final class LatexTextBox extends LatexLayoutBox {
  const LatexTextBox({
    required this.text,
    required this.fontSize,
    required this.isMathItalic,
    required this.isOperator,
    required this.isFunction,
    required this.leftPad,
    required this.rightPad,
    required this.contentWidth,
    this.glyphPayload,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String text;
  final double fontSize;
  final bool isMathItalic;
  final bool isOperator;
  final bool isFunction;
  final double leftPad;
  final double rightPad;
  final double contentWidth;
  final Object? glyphPayload;
}

/// Fraction box (`\frac{numerator}{denominator}`) centered vertically around
/// [mathAxis].
final class LatexFractionBox extends LatexLayoutBox {
  const LatexFractionBox({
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

  final LatexLayoutBox numerator;
  final LatexLayoutBox denominator;
  final double mathAxis;
  final double barThickness;
  final double barWidth;
  final double outerPad;
  final double numShiftUp;
  final double denShiftDown;
}

/// Radical / nth-root box (`\sqrt{radicand}` or `\sqrt[index]{radicand}`).
final class LatexSqrtBox extends LatexLayoutBox {
  const LatexSqrtBox({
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

  final LatexLayoutBox radicand;
  final LatexLayoutBox? index;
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
}

/// Inline superscript/subscript box (`base^sup_sub`).
final class LatexScriptBox extends LatexLayoutBox {
  const LatexScriptBox({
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

  final LatexLayoutBox base;
  final LatexLayoutBox? superscript;
  final LatexLayoutBox? subscript;
  final double gap;
  final double supShift;
  final double subShift;
}

/// Display-style stacked-limit script box (`\sum_{i=1}^{n}`, `\lim_{x\to 0}`).
final class LatexStackedScriptBox extends LatexLayoutBox {
  const LatexStackedScriptBox({
    required this.base,
    required this.superscript,
    required this.subscript,
    required this.leftPad,
    required this.contentW,
    required this.baseDrop,
    required this.supShift,
    required this.subShift,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final LatexLayoutBox base;
  final LatexLayoutBox? superscript;
  final LatexLayoutBox? subscript;
  final double leftPad;
  final double contentW;
  final double baseDrop;
  final double supShift;
  final double subShift;
}

/// Stretchy delimited expression box (`\left( body \right)`).
final class LatexDelimitedBox extends LatexLayoutBox {
  const LatexDelimitedBox({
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
  final LatexLayoutBox body;
  final double fontSize;
  final double leftW;
  final double rightW;
  final double leftGap;
  final double rightGap;
  final double topExtent;
  final double bottomExtent;
}

/// Matrix or piecewise-cases environment box (`matrix`, `pmatrix`, `bmatrix`,
/// `vmatrix`, `cases`).
final class LatexMatrixBox extends LatexLayoutBox {
  const LatexMatrixBox({
    required this.rows,
    required this.colWidths,
    required this.rowAscents,
    required this.rowDescents,
    required this.colGap,
    required this.rowGap,
    required this.isCases,
    required this.leftDelimiter,
    required this.rightDelimiter,
    required this.fontSize,
    required this.mathAxis,
    required this.contentW,
    required this.contentH,
    required this.leftW,
    required this.rightW,
    required this.leftGap,
    required this.rightGap,
    required this.outerPad,
    required this.topExtent,
    required this.bottomExtent,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final List<List<LatexLayoutBox>> rows;
  final List<double> colWidths;
  final List<double> rowAscents;
  final List<double> rowDescents;
  final double colGap;
  final double rowGap;
  final bool isCases;
  final String leftDelimiter;
  final String rightDelimiter;
  final double fontSize;
  final double mathAxis;
  final double contentW;
  final double contentH;
  final double leftW;
  final double rightW;
  final double leftGap;
  final double rightGap;
  final double outerPad;
  final double topExtent;
  final double bottomExtent;
}

/// Mathematical over-accent box (`\vec`, `\hat`, `\overline`, `\bar`, `\dot`,
/// `\ddot`, `\tilde`).
final class LatexAccentBox extends LatexLayoutBox {
  const LatexAccentBox({
    required this.kind,
    required this.body,
    required this.fontSize,
    required this.accentGap,
    required this.accentHeight,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final LatexAccentKind kind;
  final LatexLayoutBox body;
  final double fontSize;
  final double accentGap;
  final double accentHeight;
}

/// Binomial coefficient box (`\binom{top}{bottom}`) with height-matched
/// parentheses.
final class LatexBinomBox extends LatexLayoutBox {
  const LatexBinomBox({
    required this.top,
    required this.bottom,
    required this.fontSize,
    required this.topShiftUp,
    required this.bottomShiftDown,
    required this.innerW,
    required this.leftW,
    required this.rightW,
    required this.innerGap,
    required this.outerPad,
    required this.topExtent,
    required this.bottomExtent,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final LatexLayoutBox top;
  final LatexLayoutBox bottom;
  final double fontSize;
  final double topShiftUp;
  final double bottomShiftDown;
  final double innerW;
  final double leftW;
  final double rightW;
  final double innerGap;
  final double outerPad;
  final double topExtent;
  final double bottomExtent;
}
