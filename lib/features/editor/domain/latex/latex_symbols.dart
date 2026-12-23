// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Symbol registries, command lookup tables, STEM quick-insert chips, and
/// operator/limit classification helpers for the pure-Dart LaTeX domain.
library;

import 'latex_ast.dart';

/// Quick-insert STEM snippet chip displayed in the LaTeX equation editor.
final class LatexStemChip {
  const LatexStemChip({
    required this.id,
    required this.label,
    required this.snippet,
    this.cursorBackOffset = 0,
  });

  final String id;
  final String label;
  final String snippet;
  final int cursorBackOffset;
}

/// Pure-Dart LaTeX symbol, command, delimiter, accent, and chip registries.
abstract final class LatexSymbols {
  static const Map<String, String> symbolMap = <String, String>{
    // Lowercase Greek
    'alpha': 'α',
    'beta': 'β',
    'gamma': 'γ',
    'delta': 'δ',
    'epsilon': 'ϵ',
    'varepsilon': 'ε',
    'zeta': 'ζ',
    'eta': 'η',
    'theta': 'θ',
    'vartheta': 'ϑ',
    'iota': 'ι',
    'kappa': 'κ',
    'lambda': 'λ',
    'mu': 'μ',
    'nu': 'ν',
    'xi': 'ξ',
    'pi': 'π',
    'rho': 'ρ',
    'sigma': 'σ',
    'tau': 'τ',
    'upsilon': 'υ',
    'phi': 'ϕ',
    'varphi': 'φ',
    'chi': 'χ',
    'psi': 'ψ',
    'omega': 'ω',

    // Uppercase Greek
    'Gamma': 'Γ',
    'Delta': 'Δ',
    'Theta': 'Θ',
    'Lambda': 'Λ',
    'Xi': 'Ξ',
    'Pi': 'Π',
    'Sigma': 'Σ',
    'Upsilon': 'Υ',
    'Phi': 'Φ',
    'Psi': 'Ψ',
    'Omega': 'Ω',

    // Operators & STEM symbols
    'sum': '∑',
    'int': '∫',
    'iint': '∬',
    'oint': '∮',
    'prod': '∏',
    'infty': '∞',
    'pm': '±',
    'mp': '∓',
    'times': '×',
    'cdot': '·',
    'div': '÷',
    'le': '≤',
    'leq': '≤',
    'ge': '≥',
    'geq': '≥',
    'neq': '≠',
    'ne': '≠',
    'approx': '≈',
    'equiv': '≡',
    'propto': '∝',
    'to': '→',
    'rightarrow': '→',
    'leftarrow': '←',
    'leftrightarrow': '↔',
    'Rightarrow': '⇒',
    'Leftarrow': '⇐',
    'Leftrightarrow': '⇔',
    'partial': '∂',
    'nabla': '∇',
    'in': '∈',
    'notin': '∉',
    'subset': '⊂',
    'subseteq': '⊆',
    'cup': '∪',
    'cap': '∩',
    'emptyset': '∅',
    'forall': '∀',
    'exists': '∃',
    'deg': '°',
    'circ': '∘',
    'angle': '∠',
    'perp': '⊥',
    'parallel': '∥',
    'ldots': '…',
    'dots': '…',
    'cdots': '⋯',
  };

  static const Set<String> standardFunctions = <String>{
    'sin',
    'cos',
    'tan',
    'cot',
    'sec',
    'csc',
    'arcsin',
    'arccos',
    'arctan',
    'sinh',
    'cosh',
    'tanh',
    'log',
    'ln',
    'exp',
    'lim',
    'limsup',
    'liminf',
    'sup',
    'inf',
    'max',
    'min',
    'det',
    'arg',
    'gcd',
    'mod',
  };

  /// Standard blackboard-bold (`\mathbb{...}`) Unicode glyph mappings.
  static const Map<String, String> blackboardBoldMap = <String, String>{
    'C': 'ℂ',
    'H': 'ℍ',
    'N': 'ℕ',
    'P': 'ℙ',
    'Q': 'ℚ',
    'R': 'ℝ',
    'Z': 'ℤ',
  };

  static const List<LatexStemChip> stemChips = <LatexStemChip>[
    LatexStemChip(
      id: 'frac',
      label: 'a/b',
      snippet: r'\frac{}{}',
      cursorBackOffset: 3,
    ),
    LatexStemChip(
      id: 'sqrt',
      label: '√x',
      snippet: r'\sqrt{}',
      cursorBackOffset: 1,
    ),
    LatexStemChip(id: 'sup', label: 'x²', snippet: '^{}', cursorBackOffset: 1),
    LatexStemChip(id: 'sub', label: 'xᵢ', snippet: '_{}', cursorBackOffset: 1),
    LatexStemChip(id: 'sum', label: '∑', snippet: r'\sum '),
    LatexStemChip(id: 'int', label: '∫', snippet: r'\int '),
    LatexStemChip(id: 'alpha', label: 'α', snippet: r'\alpha '),
    LatexStemChip(id: 'beta', label: 'β', snippet: r'\beta '),
    LatexStemChip(id: 'theta', label: 'θ', snippet: r'\theta '),
    LatexStemChip(id: 'pi', label: 'π', snippet: r'\pi '),
    LatexStemChip(id: 'infty', label: '∞', snippet: r'\infty '),
    LatexStemChip(id: 'pm', label: '±', snippet: r'\pm '),
    LatexStemChip(id: 'le', label: '≤', snippet: r'\le '),
    LatexStemChip(id: 'ge', label: '≥', snippet: r'\ge '),
    LatexStemChip(id: 'neq', label: '≠', snippet: r'\neq '),
    LatexStemChip(id: 'to', label: '→', snippet: r'\to '),
  ];

  static const Set<String> lowercaseGreekCommands = <String>{
    'alpha',
    'beta',
    'gamma',
    'delta',
    'epsilon',
    'varepsilon',
    'zeta',
    'eta',
    'theta',
    'vartheta',
    'iota',
    'kappa',
    'lambda',
    'mu',
    'nu',
    'xi',
    'pi',
    'rho',
    'sigma',
    'tau',
    'upsilon',
    'phi',
    'varphi',
    'chi',
    'psi',
    'omega',
  };

  static const Set<String> operatorCommands = <String>{
    'sum',
    'int',
    'iint',
    'oint',
    'prod',
    'pm',
    'mp',
    'times',
    'cdot',
    'div',
    'le',
    'leq',
    'ge',
    'geq',
    'neq',
    'ne',
    'approx',
    'equiv',
    'propto',
    'to',
    'rightarrow',
    'leftarrow',
    'leftrightarrow',
    'Rightarrow',
    'Leftarrow',
    'Leftrightarrow',
    'in',
    'notin',
    'subset',
    'subseteq',
    'cup',
    'cap',
    'circ',
    'perp',
    'parallel',
  };

  static const Set<String> largeOperatorChars = <String>{
    '∑',
    '∫',
    '∬',
    '∮',
    '∏',
  };

  static const Set<String> limitFunctionNames = <String>{
    'lim',
    'limsup',
    'liminf',
    'sup',
    'inf',
    'max',
    'min',
  };

  static const Map<String, LatexAccentKind> accentCommands =
      <String, LatexAccentKind>{
        'vec': LatexAccentKind.vec,
        'overrightarrow': LatexAccentKind.vec,
        'hat': LatexAccentKind.hat,
        'widehat': LatexAccentKind.hat,
        'overline': LatexAccentKind.overline,
        'bar': LatexAccentKind.bar,
        'dot': LatexAccentKind.dot,
        'ddot': LatexAccentKind.ddot,
        'tilde': LatexAccentKind.tilde,
        'widetilde': LatexAccentKind.tilde,
      };

  static const Map<String, String> delimiterCommands = <String, String>{
    'langle': '⟨',
    'rangle': '⟩',
    'lfloor': '⌊',
    'rfloor': '⌋',
    'lceil': '⌈',
    'rceil': '⌉',
    'lvert': '|',
    'rvert': '|',
    'vert': '|',
    'lVert': '∥',
    'rVert': '∥',
    'Vert': '∥',
    'lbrace': '{',
    'rbrace': '}',
    'backslash': r'\',
  };

  /// Returns whether [base] defaults to stacked display-style limits (above and
  /// below) when paired with subscripts or superscripts.
  static bool supportsStackedLimits(LatexNode base) {
    if (base is! LatexTextNode) return false;
    if (base.isOperator && largeOperatorChars.contains(base.text)) {
      return true;
    }
    if (base.isFunction && limitFunctionNames.contains(base.text)) {
      return true;
    }
    return false;
  }

  /// Resolves an environment name (e.g. `pmatrix`, `cases`) to its
  /// [LatexMatrixKind], or `null` for non-matrix environments.
  static LatexMatrixKind? matrixKindForEnvironment(String name) =>
      switch (name) {
        'matrix' => LatexMatrixKind.plain,
        'pmatrix' => LatexMatrixKind.parens,
        'bmatrix' => LatexMatrixKind.brackets,
        'vmatrix' => LatexMatrixKind.pipes,
        'cases' => LatexMatrixKind.cases,
        _ => null,
      };

  /// Resolves a single-character non-letter command following `\` (e.g. `\,`,
  /// `\{`, `\|`, `\\`) into its corresponding AST node.
  static LatexNode resolveSingleCharCommand(String sym) => switch (sym) {
    ',' => const LatexSpaceNode(0.167),
    ':' => const LatexSpaceNode(0.222),
    ';' => const LatexSpaceNode(0.278),
    ' ' => const LatexSpaceNode(0.333),
    '!' => const LatexSpaceNode(0.0),
    '{' => const LatexTextNode('{'),
    '}' => const LatexTextNode('}'),
    '%' => const LatexTextNode('%'),
    '_' => const LatexTextNode('_'),
    '\\' => const LatexSpaceNode(0.5),
    '|' => const LatexTextNode('∥'),
    '&' => const LatexTextNode('&'),
    r'$' => const LatexTextNode(r'$'),
    '#' => const LatexTextNode('#'),
    _ => LatexTextNode('\\$sym'),
  };

  /// Resolves an alphabetic symbol command (Greek letters and STEM operators)
  /// into a [LatexTextNode], or `null` if [name] is not in [symbolMap].
  static LatexTextNode? resolveSymbolCommand(String name) {
    final mapped = symbolMap[name];
    if (mapped == null) return null;
    return LatexTextNode(
      mapped,
      isMathItalic: lowercaseGreekCommands.contains(name),
      isOperator: operatorCommands.contains(name),
    );
  }

  /// Maps characters in [raw] to their Unicode blackboard-bold equivalents
  /// when available in [blackboardBoldMap], preserving unmapped characters.
  static String mapBlackboardBold(String raw) {
    final mapped = StringBuffer();
    for (final rune in raw.runes) {
      final char = String.fromCharCode(rune);
      mapped.write(blackboardBoldMap[char] ?? char);
    }
    return mapped.toString();
  }
}
