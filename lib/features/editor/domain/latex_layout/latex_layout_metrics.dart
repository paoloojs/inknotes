// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart typographic measurement interface and shared math layout metrics
/// used by both the Flutter Canvas and vector PDF LaTeX backends.
///
/// Zero `dart:ui`, Flutter, or PDF imports by design.
library;

import 'dart:math' as math;

import '../latex/latex_ast.dart';

/// Backend-measured raw glyph dimensions (excluding operator/function/italic
/// padding, which [LatexLayoutMetrics.textPadding] computes uniformly).
final class LatexMeasuredGlyph {
  const LatexMeasuredGlyph({
    required this.width,
    required this.ascent,
    required this.descent,
    this.payload,
  });

  final double width;
  final double ascent;
  final double descent;

  /// Optional backend-owned render artifact (e.g. a laid-out Flutter
  /// `TextPainter` or pre-segmented PDF glyph runs) retained to avoid
  /// re-measuring during paint.
  final Object? payload;
}

/// Minimal text/glyph measurement contract bridging [LatexLayoutEngine] to any
/// rendering backend (Flutter `TextPainter`, `package:pdf` `PdfFont`, or fake
/// deterministic test measurers).
abstract interface class LatexGlyphMeasurer {
  /// Measures raw glyph metrics for [node] at [fontSize].
  ///
  /// When [isStackedLimitBase] is `true`, the layout engine has already scaled
  /// display-style large operator bases (`∑`, `∏`, `∫`, `∬`, `∮`) for stacked
  /// limits so backends must not apply an additional display-operator scale.
  LatexMeasuredGlyph measureText(
    LatexTextNode node, {
    required double fontSize,
    bool isStackedLimitBase = false,
  });
}

/// Shared pure-Dart mathematical typesetting constants and geometry helpers.
abstract final class LatexLayoutMetrics {
  /// Default typographic ascent ratio for empty expressions and spacers.
  static const double defaultAscentRatio = 0.72;

  /// Default typographic descent ratio for empty expressions and spacers.
  static const double defaultDescentRatio = 0.22;

  /// Height of the mathematical axis (fraction bars, matrices, big operators)
  /// above the alphabetic baseline as a multiple of `fontSize`.
  static const double mathAxisRatio = 0.30;

  static double defaultAscent(double fontSize) => fontSize * defaultAscentRatio;

  static double defaultDescent(double fontSize) =>
      fontSize * defaultDescentRatio;

  static double emptyHeight(double fontSize) =>
      fontSize * (defaultAscentRatio + defaultDescentRatio);

  static double mathAxis(double fontSize) => fontSize * mathAxisRatio;

  /// Computes horizontal padding `(leftPad, rightPad)` around a
  /// [LatexTextNode] according to mathematical spacing conventions.
  static (double leftPad, double rightPad) textPadding(
    LatexTextNode node, {
    required double fontSize,
    required bool isLeadingInGroup,
  }) {
    if (node.isOperator) {
      final trimmed = node.text.trim();
      if (trimmed == ',' || trimmed == ';') {
        return (0.0, fontSize * 0.16);
      }
      if (trimmed == '!' || trimmed == '′') {
        return (0.0, fontSize * 0.06);
      }
      if (isLeadingInGroup &&
          (trimmed == '-' ||
              trimmed == '−' ||
              trimmed == '+' ||
              trimmed == '±')) {
        // Unary prefix sign sits tight against its operand.
        return (fontSize * 0.04, fontSize * 0.06);
      }
      return (fontSize * 0.18, fontSize * 0.18);
    }
    if (node.isFunction) {
      return (isLeadingInGroup ? 0.0 : fontSize * 0.06, fontSize * 0.14);
    }
    if (node.isMathItalic) {
      // Subtle italic correction prevents slanted ascenders colliding with
      // adjacent superscripts or closing delimiters.
      return (0.0, fontSize * 0.04);
    }
    return (0.0, 0.0);
  }

  /// Computes the width reserved for a height-matched stretchy delimiter
  /// [symbol] spanning [height] at [fontSize].
  static double delimiterWidth(String symbol, double fontSize, double height) {
    final trimmed = symbol.trim();
    if (trimmed.isEmpty || trimmed == '.') return 0.0;
    if (!fontSize.isFinite || fontSize <= 0.0) return 0.0;
    final safeHeight = height.isFinite && height > 0.0 ? height : 0.0;
    final scaleFactor = (safeHeight / (fontSize * 1.1)).clamp(1.0, 1.55);
    return switch (trimmed) {
      '|' => math.max(3.5, fontSize * 0.22),
      '||' || '‖' || '∥' => math.max(6.0, fontSize * 0.36),
      '{' || '}' => math.max(6.0, fontSize * 0.38 * scaleFactor),
      '[' || ']' => math.max(5.0, fontSize * 0.30 * scaleFactor),
      '(' || ')' => math.max(5.0, fontSize * 0.30 * scaleFactor),
      _ => math.max(5.5, fontSize * 0.34 * scaleFactor),
    };
  }

  /// Computes the vertical height reserved for mathematical accent [kind] at
  /// [fontSize].
  static double accentHeight(LatexAccentKind kind, double fontSize) =>
      switch (kind) {
        LatexAccentKind.vec => math.max(3.6, fontSize * 0.22),
        LatexAccentKind.hat => math.max(3.2, fontSize * 0.20),
        LatexAccentKind.overline => math.max(1.8, fontSize * 0.10),
        LatexAccentKind.bar => math.max(1.8, fontSize * 0.10),
        LatexAccentKind.dot => math.max(2.6, fontSize * 0.14),
        LatexAccentKind.ddot => math.max(2.6, fontSize * 0.14),
        LatexAccentKind.tilde => math.max(3.0, fontSize * 0.18),
      };
}
