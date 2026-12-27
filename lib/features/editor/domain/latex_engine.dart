// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart recursive-descent LaTeX parser, immutable AST, symbol catalog,
/// STEM quick-insert chips, and plain-text flattener.
///
/// Zero Flutter UI imports by design so it can be shared cleanly across canvas
/// painters, vector PDF export, search/copy helpers, and pure-Dart tests.
library;

import 'latex/latex_ast.dart';
import 'latex/latex_parser.dart';
import 'latex/latex_plain_text.dart';
import 'latex/latex_symbols.dart';

export 'latex/latex_ast.dart';
export 'latex/latex_symbols.dart' show LatexStemChip;

/// Pure-Dart LaTeX parser, symbol registry, STEM chips, and plain-text exporter.
///
/// Thin public facade delegating to the pure modules under
/// `lib/features/editor/domain/latex/`.
abstract final class LatexEngine {
  static const Map<String, String> symbolMap = LatexSymbols.symbolMap;

  static const Set<String> standardFunctions = LatexSymbols.standardFunctions;

  /// Standard blackboard-bold (`\mathbb{...}`) Unicode glyph mappings.
  static const Map<String, String> blackboardBoldMap =
      LatexSymbols.blackboardBoldMap;

  static const List<LatexStemChip> stemChips = LatexSymbols.stemChips;

  /// Returns whether [base] defaults to stacked display-style limits (above and
  /// below) when paired with subscripts or superscripts.
  static bool supportsStackedLimits(LatexNode base) =>
      LatexSymbols.supportsStackedLimits(base);

  /// Parses [input] into an immutable [LatexGroupNode] AST.
  ///
  /// Strictly resilient: never throws on malformed, truncated, deeply nested,
  /// or unknown LaTeX input; unknown or unbalanced tokens degrade gracefully
  /// into literal [LatexTextNode]s.
  static LatexGroupNode parse(String input) {
    if (input.isEmpty) return const LatexGroupNode(<LatexNode>[]);
    return LatexParser(input).parseRoot();
  }

  /// Flattens [latex] into a clean, human-readable plain-text representation
  /// by walking the parsed AST. Never throws on malformed input.
  static String toPlainText(String latex) {
    if (latex.trim().isEmpty) return '';
    return LatexPlainTextFormatter.format(parse(latex));
  }

  /// Flattens [latex] into screen-reader-friendly plain text without residual
  /// raw backslashes. Never throws on malformed input.
  static String toReadablePlainText(String latex) {
    if (latex.trim().isEmpty) return '';
    return LatexPlainTextFormatter.formatForSemantics(parse(latex));
  }
}
