// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Immutable AST models for InkNotes' pure-Dart LaTeX engine.
///
/// Zero Flutter UI imports by design so AST nodes can be shared directly across
/// parsers, layout engines, canvas painters, vector PDF export, and tests.
library;

/// Base type for all immutable LaTeX AST nodes.
sealed class LatexNode {
  const LatexNode();
}

/// Ordered sequence of child [LatexNode]s (top-level expression or `{...}` group).
final class LatexGroupNode extends LatexNode {
  const LatexGroupNode(this.children);

  final List<LatexNode> children;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LatexGroupNode || children.length != other.children.length) {
      return false;
    }
    for (var i = 0; i < children.length; i++) {
      if (children[i] != other.children[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(children);

  @override
  String toString() => 'LatexGroupNode($children)';
}

/// Text, variable, symbol, operator, or standard math function leaf node.
final class LatexTextNode extends LatexNode {
  const LatexTextNode(
    this.text, {
    this.isMathItalic = false,
    this.isOperator = false,
    this.isFunction = false,
  });

  final String text;
  final bool isMathItalic;
  final bool isOperator;
  final bool isFunction;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexTextNode &&
          text == other.text &&
          isMathItalic == other.isMathItalic &&
          isOperator == other.isOperator &&
          isFunction == other.isFunction);

  @override
  int get hashCode => Object.hash(text, isMathItalic, isOperator, isFunction);

  @override
  String toString() =>
      'LatexTextNode($text, italic=$isMathItalic, op=$isOperator, fn=$isFunction)';
}

/// Fraction node (`\frac{numerator}{denominator}`).
final class LatexFractionNode extends LatexNode {
  const LatexFractionNode({required this.numerator, required this.denominator});

  final LatexNode numerator;
  final LatexNode denominator;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexFractionNode &&
          numerator == other.numerator &&
          denominator == other.denominator);

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() => 'LatexFractionNode($numerator / $denominator)';
}

/// Radical / nth-root node (`\sqrt{radicand}` or `\sqrt[index]{radicand}`).
final class LatexSqrtNode extends LatexNode {
  const LatexSqrtNode({required this.radicand, this.index});

  final LatexNode radicand;
  final LatexNode? index;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexSqrtNode &&
          radicand == other.radicand &&
          index == other.index);

  @override
  int get hashCode => Object.hash(radicand, index);

  @override
  String toString() => 'LatexSqrtNode(index=$index, radicand=$radicand)';
}

/// Base expression with optional superscript and/or subscript (`base^sup_sub`).
///
/// When [stackLimits] is `true` (automatically enabled for display-style large
/// operators such as `\sum`, `\prod`, `\int`, `\iint`, `\oint` and limit
/// functions such as `\lim`, `\limsup`, `\liminf`, `\sup`, `\inf`, `\max`,
/// `\min`, or toggled explicitly via `\limits` / `\nolimits`), renderers stack
/// [superscript] above and [subscript] below [base].
final class LatexScriptNode extends LatexNode {
  const LatexScriptNode({
    required this.base,
    this.superscript,
    this.subscript,
    this.stackLimits = false,
  });

  final LatexNode base;
  final LatexNode? superscript;
  final LatexNode? subscript;
  final bool stackLimits;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexScriptNode &&
          base == other.base &&
          superscript == other.superscript &&
          subscript == other.subscript &&
          stackLimits == other.stackLimits);

  @override
  int get hashCode => Object.hash(base, superscript, subscript, stackLimits);

  @override
  String toString() =>
      'LatexScriptNode(base=$base, sup=$superscript, sub=$subscript, stackLimits=$stackLimits)';
}

/// Stretchy delimited expression (`\left( body \right)`).
final class LatexDelimitedNode extends LatexNode {
  const LatexDelimitedNode({
    required this.left,
    required this.right,
    required this.body,
  });

  final String left;
  final String right;
  final LatexNode body;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexDelimitedNode &&
          left == other.left &&
          right == other.right &&
          body == other.body);

  @override
  int get hashCode => Object.hash(left, right, body);

  @override
  String toString() => 'LatexDelimitedNode($left $body $right)';
}

/// Explicit horizontal spacing command (`\,`, `\:`, `\;`, `\quad`, `\qquad`, `\ `).
final class LatexSpaceNode extends LatexNode {
  const LatexSpaceNode(this.emWidth);

  final double emWidth;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexSpaceNode && emWidth == other.emWidth);

  @override
  int get hashCode => emWidth.hashCode;

  @override
  String toString() => 'LatexSpaceNode($emWidth)';
}

/// Matrix or piecewise-cases environment variant.
enum LatexMatrixKind {
  plain(leftDelimiter: '', rightDelimiter: '', isCases: false),
  parens(leftDelimiter: '(', rightDelimiter: ')', isCases: false),
  brackets(leftDelimiter: '[', rightDelimiter: ']', isCases: false),
  pipes(leftDelimiter: '|', rightDelimiter: '|', isCases: false),
  cases(leftDelimiter: '{', rightDelimiter: '', isCases: true);

  const LatexMatrixKind({
    required this.leftDelimiter,
    required this.rightDelimiter,
    required this.isCases,
  });

  final String leftDelimiter;
  final String rightDelimiter;
  final bool isCases;
}

/// Matrix or piecewise-cases environment node (`\begin{pmatrix}...\end{pmatrix}`,
/// `\begin{bmatrix}...\end{bmatrix}`, `\begin{vmatrix}...\end{vmatrix}`,
/// `\begin{matrix}...\end{matrix}`, `\begin{cases}...\end{cases}`).
final class LatexMatrixNode extends LatexNode {
  const LatexMatrixNode({required this.kind, required this.rows});

  final LatexMatrixKind kind;
  final List<List<LatexNode>> rows;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! LatexMatrixNode ||
        kind != other.kind ||
        rows.length != other.rows.length) {
      return false;
    }
    for (var r = 0; r < rows.length; r++) {
      final rowA = rows[r];
      final rowB = other.rows[r];
      if (rowA.length != rowB.length) return false;
      for (var c = 0; c < rowA.length; c++) {
        if (rowA[c] != rowB[c]) return false;
      }
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(kind, Object.hashAll(rows.map(Object.hashAll)));

  @override
  String toString() => 'LatexMatrixNode(kind=$kind, rows=$rows)';
}

/// Mathematical accent / over-decoration variant.
enum LatexAccentKind { vec, hat, overline, bar, dot, ddot, tilde }

/// Accented or over-decorated expression (`\vec{x}`, `\hat{x}`, `\overline{x}`,
/// `\bar{x}`, `\dot{x}`, `\ddot{x}`, `\tilde{x}`).
final class LatexAccentNode extends LatexNode {
  const LatexAccentNode({required this.kind, required this.body});

  final LatexAccentKind kind;
  final LatexNode body;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexAccentNode && kind == other.kind && body == other.body);

  @override
  int get hashCode => Object.hash(kind, body);

  @override
  String toString() => 'LatexAccentNode(kind=$kind, body=$body)';
}

/// Binomial coefficient node (`\binom{top}{bottom}`).
final class LatexBinomNode extends LatexNode {
  const LatexBinomNode({required this.top, required this.bottom});

  final LatexNode top;
  final LatexNode bottom;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LatexBinomNode && top == other.top && bottom == other.bottom);

  @override
  int get hashCode => Object.hash(top, bottom);

  @override
  String toString() => 'LatexBinomNode($top, $bottom)';
}
