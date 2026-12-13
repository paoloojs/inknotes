/// Pure-Dart recursive-descent LaTeX parser, immutable AST, symbol catalog,
/// STEM quick-insert chips, and plain-text flattener.
///
/// Zero Flutter UI imports by design so it can be shared cleanly across canvas
/// painters, vector PDF export, search/copy helpers, and pure-Dart tests.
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
  const LatexFractionNode({
    required this.numerator,
    required this.denominator,
  });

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
  const LatexSqrtNode({
    required this.radicand,
    this.index,
  });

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
  const LatexMatrixNode({
    required this.kind,
    required this.rows,
  });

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
  int get hashCode => Object.hash(
        kind,
        Object.hashAll(rows.map(Object.hashAll)),
      );

  @override
  String toString() => 'LatexMatrixNode(kind=$kind, rows=$rows)';
}

/// Mathematical accent / over-decoration variant.
enum LatexAccentKind {
  vec,
  hat,
  overline,
  bar,
  dot,
  ddot,
  tilde,
}

/// Accented or over-decorated expression (`\vec{x}`, `\hat{x}`, `\overline{x}`,
/// `\bar{x}`, `\dot{x}`, `\ddot{x}`, `\tilde{x}`).
final class LatexAccentNode extends LatexNode {
  const LatexAccentNode({
    required this.kind,
    required this.body,
  });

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
  const LatexBinomNode({
    required this.top,
    required this.bottom,
  });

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

/// Pure-Dart LaTeX parser, symbol registry, STEM chips, and plain-text exporter.
abstract final class LatexEngine {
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
    LatexStemChip(
      id: 'sup',
      label: 'x²',
      snippet: '^{}',
      cursorBackOffset: 1,
    ),
    LatexStemChip(
      id: 'sub',
      label: 'xᵢ',
      snippet: '_{}',
      cursorBackOffset: 1,
    ),
    LatexStemChip(
      id: 'sum',
      label: '∑',
      snippet: r'\sum ',
    ),
    LatexStemChip(
      id: 'int',
      label: '∫',
      snippet: r'\int ',
    ),
    LatexStemChip(
      id: 'alpha',
      label: 'α',
      snippet: r'\alpha ',
    ),
    LatexStemChip(
      id: 'beta',
      label: 'β',
      snippet: r'\beta ',
    ),
    LatexStemChip(
      id: 'theta',
      label: 'θ',
      snippet: r'\theta ',
    ),
    LatexStemChip(
      id: 'pi',
      label: 'π',
      snippet: r'\pi ',
    ),
    LatexStemChip(
      id: 'infty',
      label: '∞',
      snippet: r'\infty ',
    ),
    LatexStemChip(
      id: 'pm',
      label: '±',
      snippet: r'\pm ',
    ),
    LatexStemChip(
      id: 'le',
      label: '≤',
      snippet: r'\le ',
    ),
    LatexStemChip(
      id: 'ge',
      label: '≥',
      snippet: r'\ge ',
    ),
    LatexStemChip(
      id: 'neq',
      label: '≠',
      snippet: r'\neq ',
    ),
    LatexStemChip(
      id: 'to',
      label: '→',
      snippet: r'\to ',
    ),
  ];

  static const Set<String> _lowercaseGreekCommands = <String>{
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

  static const Set<String> _operatorCommands = <String>{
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

  static const Set<String> _largeOperatorChars = <String>{
    '∑',
    '∫',
    '∬',
    '∮',
    '∏',
  };

  static const Set<String> _limitFunctionNames = <String>{
    'lim',
    'limsup',
    'liminf',
    'sup',
    'inf',
    'max',
    'min',
  };

  /// Returns whether [base] defaults to stacked display-style limits (above and
  /// below) when paired with subscripts or superscripts.
  static bool supportsStackedLimits(LatexNode base) {
    if (base is! LatexTextNode) return false;
    if (base.isOperator && _largeOperatorChars.contains(base.text)) {
      return true;
    }
    if (base.isFunction && _limitFunctionNames.contains(base.text)) {
      return true;
    }
    return false;
  }

  /// Parses [input] into an immutable [LatexGroupNode] AST.
  ///
  /// Strictly resilient: never throws on malformed, truncated, deeply nested,
  /// or unknown LaTeX input; unknown or unbalanced tokens degrade gracefully
  /// into literal [LatexTextNode]s.
  static LatexGroupNode parse(String input) {
    if (input.isEmpty) return const LatexGroupNode(<LatexNode>[]);
    final parser = _LatexParser(input);
    return parser.parseRoot();
  }

  /// Flattens [latex] into a clean, human-readable plain-text representation
  /// by walking the parsed AST. Never throws on malformed input.
  static String toPlainText(String latex) {
    if (latex.trim().isEmpty) return '';
    final ast = parse(latex);
    final raw = _flattenNode(ast);
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _flattenNode(LatexNode node) {
    switch (node) {
      case LatexGroupNode(:final children):
        return _flattenSequence(children);

      case LatexTextNode(:final text):
        return text;

      case LatexFractionNode(:final numerator, :final denominator):
        final numText = _flattenNode(numerator).trim();
        final denText = _flattenNode(denominator).trim();
        final formattedNum = _needsParentheses(numerator, numText)
            ? '($numText)'
            : numText;
        final formattedDen = _needsParentheses(denominator, denText)
            ? '($denText)'
            : denText;
        return '$formattedNum/$formattedDen';

      case LatexSqrtNode(:final radicand, :final index):
        final radText = _flattenNode(radicand).trim();
        final wrappedRad = _isSimpleToken(radicand, radText)
            ? radText
            : '($radText)';
        if (index != null) {
          final idxText = _flattenNode(index).trim();
          if (idxText.isNotEmpty) {
            return '√[$idxText]($radText)';
          }
        }
        return '√$wrappedRad';

      case LatexScriptNode(:final base, :final superscript, :final subscript):
        final buf = StringBuffer(_flattenNode(base));
        if (subscript != null) {
          final subText = _flattenNode(subscript).trim();
          if (subText.isNotEmpty) {
            buf.write('_');
            buf.write(_isSimpleToken(subscript, subText) ? subText : '($subText)');
          }
        }
        if (superscript != null) {
          final supText = _flattenNode(superscript).trim();
          if (supText.isNotEmpty) {
            buf.write('^');
            buf.write(_isSimpleToken(superscript, supText) ? supText : '($supText)');
          }
        }
        return buf.toString();

      case LatexDelimitedNode(:final left, :final right, :final body):
        final bodyText = _flattenNode(body).trim();
        return '$left$bodyText$right';

      case LatexSpaceNode():
        return ' ';

      case LatexMatrixNode(:final kind, :final rows):
        final rowTexts = <String>[];
        for (final row in rows) {
          final cellTexts = row.map((cell) => _flattenNode(cell).trim());
          rowTexts.add(cellTexts.join(', '));
        }
        final inner = rowTexts.join('; ');
        return switch (kind) {
          LatexMatrixKind.plain => inner,
          LatexMatrixKind.parens => '($inner)',
          LatexMatrixKind.brackets => '[$inner]',
          LatexMatrixKind.pipes => '|$inner|',
          LatexMatrixKind.cases => '{$inner}',
        };

      case LatexAccentNode(:final kind, :final body):
        final bodyText = _flattenNode(body).trim();
        if (bodyText.isEmpty) return kind.name;
        return '${kind.name}($bodyText)';

      case LatexBinomNode(:final top, :final bottom):
        final topText = _flattenNode(top).trim();
        final bottomText = _flattenNode(bottom).trim();
        return 'binom($topText, $bottomText)';
    }
  }

  static String _flattenSequence(List<LatexNode> nodes) {
    if (nodes.isEmpty) return '';
    final buf = StringBuffer();
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      final prev = i > 0 ? nodes[i - 1] : null;
      final next = i + 1 < nodes.length ? nodes[i + 1] : null;

      if (node is LatexSpaceNode) {
        if (buf.isNotEmpty && !buf.toString().endsWith(' ')) {
          buf.write(' ');
        }
        continue;
      }

      if (node is LatexTextNode && node.isOperator) {
        final isLargeOp = _largeOperatorChars.contains(node.text);
        final isUnarySign = (node.text == '-' || node.text == '+') &&
            (prev == null ||
                (prev is LatexTextNode &&
                    (prev.isOperator ||
                        prev.text == '(' ||
                        prev.text == '[' ||
                        prev.text == '{' ||
                        prev.text == ',')));
        if (isUnarySign) {
          buf.write(node.text);
        } else if (isLargeOp) {
          if (buf.isNotEmpty && !buf.toString().endsWith(' ')) {
            buf.write(' ');
          }
          buf.write(node.text);
          if (next != null && next is! LatexSpaceNode) {
            buf.write(' ');
          }
        } else {
          if (buf.isNotEmpty && !buf.toString().endsWith(' ')) {
            buf.write(' ');
          }
          buf.write(node.text);
          if (next != null && next is! LatexSpaceNode) {
            buf.write(' ');
          }
        }
        continue;
      }

      if (node is LatexTextNode && node.isFunction) {
        buf.write(node.text);
        if (next != null && !_startsWithOpeningPunctuation(next)) {
          buf.write(' ');
        }
        continue;
      }

      final text = _flattenNode(node);
      buf.write(text);

      // Add a space after a scripted large operator or limit function
      // (e.g. `\sum_{i=1}^n x_i`, `\lim_{x \to 0} f(x)`).
      if (node is LatexScriptNode && next != null && next is! LatexSpaceNode) {
        if (supportsStackedLimits(node.base)) {
          buf.write(' ');
        } else if (node.base is LatexTextNode &&
            (node.base as LatexTextNode).isFunction &&
            !_startsWithOpeningPunctuation(next)) {
          buf.write(' ');
        }
      }
    }
    return buf.toString();
  }

  static bool _startsWithOpeningPunctuation(LatexNode node) {
    if (node is LatexDelimitedNode) return true;
    if (node is LatexSpaceNode) return true;
    if (node is LatexTextNode) {
      return node.text == '(' ||
          node.text == '[' ||
          node.text == '{' ||
          node.text == ',' ||
          node.text == '.' ||
          node.text == ';';
    }
    return false;
  }

  static bool _isSimpleToken(LatexNode node, String flatText) {
    if (flatText.isEmpty) return true;
    if (flatText.length == 1) return true;
    if (node is LatexTextNode && !node.isOperator) {
      return !flatText.contains(' ');
    }
    if (node is LatexGroupNode && node.children.length == 1) {
      return _isSimpleToken(node.children.first, flatText);
    }
    return false;
  }

  static bool _needsParentheses(LatexNode node, String flatText) {
    if (flatText.isEmpty) return false;
    if (node is LatexDelimitedNode) return false;
    if (node is LatexTextNode) return false;
    if (node is LatexGroupNode) {
      if (node.children.length <= 1) {
        return node.children.isNotEmpty &&
            _needsParentheses(node.children.first, flatText);
      }
      return true;
    }
    if (node is LatexFractionNode) return true;
    return false;
  }
}

final class _LatexParser {
  _LatexParser(this._input);

  static const int _maxDepth = 64;

  final String _input;
  int _pos = 0;
  final List<String> _envStack = <String>[];
  int _matrixEnvDepth = 0;

  bool get _isAtEnd => _pos >= _input.length;

  bool get _inMatrixEnvironment => _matrixEnvDepth > 0;

  int get _peekCodeUnit => _input.codeUnitAt(_pos);

  String get _peekChar => _input[_pos];

  LatexGroupNode parseRoot() {
    final nodes = _parseSequence(
      depth: 0,
      stopAtCloseBrace: false,
      stopAtRightCommand: false,
      stopAtCloseBracket: false,
    );
    return LatexGroupNode(List<LatexNode>.unmodifiable(nodes));
  }

  List<LatexNode> _parseSequence({
    required int depth,
    required bool stopAtCloseBrace,
    required bool stopAtRightCommand,
    required bool stopAtCloseBracket,
    bool stopAtMatrixSeparators = false,
    bool stopAtEndCommand = false,
  }) {
    final nodes = <LatexNode>[];

    while (!_isAtEnd) {
      _skipWhitespace();
      if (_isAtEnd) break;

      final ch = _peekChar;
      if (stopAtCloseBrace && ch == '}') {
        _pos++;
        break;
      }
      if (stopAtCloseBracket && ch == ']') {
        _pos++;
        break;
      }
      if (stopAtRightCommand && _lookingAtCommand('right')) {
        break;
      }
      if (stopAtMatrixSeparators && (ch == '&' || _lookingAtRowBreak())) {
        break;
      }
      if (stopAtEndCommand && _lookingAtCommand('end')) {
        break;
      }

      final startPos = _pos;
      final node = _parseAtomWithScripts(depth);
      if (node != null) {
        nodes.add(node);
      }
      // Absolute safety guard: guarantee forward progress on every iteration.
      if (_pos == startPos) {
        nodes.add(LatexTextNode(_input[_pos]));
        _pos++;
      }
    }

    return nodes;
  }

  LatexNode? _parseAtomWithScripts(int depth) {
    _skipWhitespace();
    if (_isAtEnd) return null;

    final ch = _peekChar;

    // Handle bare leading '^' or '_' gracefully (e.g. `^{14}C` or malformed `^`).
    if (ch == '^' || ch == '_') {
      return _parseBareScript(depth);
    }

    final base = _parsePrimaryAtom(depth);
    if (base == null) return null;

    return _attachScripts(base, depth);
  }

  LatexNode _parseBareScript(int depth) {
    final ch = _peekChar;
    _pos++;
    _skipWhitespace();
    if (_isAtEnd ||
        _peekChar == '}' ||
        _peekChar == ']' ||
        (_inMatrixEnvironment &&
            (_peekChar == '&' ||
                _lookingAtRowBreak() ||
                _lookingAtCommand('end')))) {
      return LatexTextNode(ch);
    }
    final arg = _parseArgument(depth + 1);
    final scriptNode = ch == '^'
        ? LatexScriptNode(base: const LatexTextNode(''), superscript: arg)
        : LatexScriptNode(base: const LatexTextNode(''), subscript: arg);
    return _attachScripts(scriptNode, depth);
  }

  LatexNode _attachScripts(LatexNode base, int depth) {
    var currentBase = base;
    LatexNode? superscript;
    LatexNode? subscript;
    bool? explicitStackLimits;

    // If base was already a script node from bare script, merge cleanly.
    if (currentBase is LatexScriptNode &&
        (currentBase.superscript == null || currentBase.subscript == null)) {
      superscript = currentBase.superscript;
      subscript = currentBase.subscript;
      if (currentBase.stackLimits) {
        explicitStackLimits = true;
      }
      currentBase = currentBase.base;
    }

    while (!_isAtEnd) {
      final savedPos = _pos;
      _skipWhitespace();
      if (_isAtEnd) {
        _pos = savedPos;
        break;
      }

      if (_lookingAtCommand('limits')) {
        _pos += 7; // consume `\limits`
        explicitStackLimits = true;
        continue;
      }
      if (_lookingAtCommand('nolimits')) {
        _pos += 9; // consume `\nolimits`
        explicitStackLimits = false;
        continue;
      }

      final ch = _peekChar;
      if (ch == '^') {
        _pos++;
        final arg = _parseArgument(depth + 1);
        if (superscript == null) {
          superscript = arg;
        } else {
          // Malformed double superscript (e.g. `x^2^3`): wrap cleanly.
          final stack = explicitStackLimits ??
              LatexEngine.supportsStackedLimits(currentBase);
          currentBase = LatexScriptNode(
            base: currentBase,
            superscript: superscript,
            subscript: subscript,
            stackLimits: stack,
          );
          explicitStackLimits = null;
          superscript = arg;
          subscript = null;
        }
      } else if (ch == '_') {
        _pos++;
        final arg = _parseArgument(depth + 1);
        if (subscript == null) {
          subscript = arg;
        } else {
          // Malformed double subscript (e.g. `x_a_b`): wrap cleanly.
          final stack = explicitStackLimits ??
              LatexEngine.supportsStackedLimits(currentBase);
          currentBase = LatexScriptNode(
            base: currentBase,
            superscript: superscript,
            subscript: subscript,
            stackLimits: stack,
          );
          explicitStackLimits = null;
          superscript = null;
          subscript = arg;
        }
      } else {
        _pos = savedPos;
        break;
      }
    }

    if (superscript != null || subscript != null) {
      final stack = explicitStackLimits ??
          LatexEngine.supportsStackedLimits(currentBase);
      return LatexScriptNode(
        base: currentBase,
        superscript: superscript,
        subscript: subscript,
        stackLimits: stack,
      );
    }
    return currentBase;
  }

  LatexNode? _parsePrimaryAtom(int depth) {
    _skipWhitespace();
    if (_isAtEnd) return null;

    if (depth >= _maxDepth) {
      final literal = _input[_pos];
      _pos++;
      return LatexTextNode(literal);
    }

    final ch = _peekChar;

    // Braced group `{ ... }`
    if (ch == '{') {
      _pos++;
      final children = _parseSequence(
        depth: depth + 1,
        stopAtCloseBrace: true,
        stopAtRightCommand: false,
        stopAtCloseBracket: false,
      );
      return LatexGroupNode(List<LatexNode>.unmodifiable(children));
    }

    // Stray closing brace at top-level or inside non-brace context
    if (ch == '}') {
      _pos++;
      return const LatexTextNode('}');
    }

    // Command starting with `\`
    if (ch == r'\') {
      return _parseCommand(depth);
    }

    // Numbers (digits with optional decimal point followed by digits)
    if (_isDigit(_peekCodeUnit)) {
      final start = _pos;
      while (!_isAtEnd && _isDigit(_peekCodeUnit)) {
        _pos++;
      }
      if (!_isAtEnd &&
          _peekChar == '.' &&
          _pos + 1 < _input.length &&
          _isDigit(_input.codeUnitAt(_pos + 1))) {
        _pos++;
        while (!_isAtEnd && _isDigit(_peekCodeUnit)) {
          _pos++;
        }
      }
      return LatexTextNode(_input.substring(start, _pos));
    }

    // Single ASCII letter -> math italic variable
    if (_isAsciiLetter(_peekCodeUnit)) {
      _pos++;
      return LatexTextNode(ch, isMathItalic: true);
    }

    // Standard math operators
    if (ch == '+' || ch == '-' || ch == '=' || ch == '<' || ch == '>') {
      _pos++;
      return LatexTextNode(ch, isOperator: true);
    }

    // Any other literal character (punctuation, unicode, parentheses, etc.)
    _pos++;
    return LatexTextNode(ch);
  }

  LatexNode _parseArgument(int depth) {
    _skipWhitespace();
    if (_isAtEnd) return const LatexTextNode('');

    if (depth >= _maxDepth) {
      final literal = _input[_pos];
      _pos++;
      return LatexTextNode(literal);
    }

    final ch = _peekChar;

    // Braced argument `{ ... }`
    if (ch == '{') {
      _pos++;
      final children = _parseSequence(
        depth: depth + 1,
        stopAtCloseBrace: true,
        stopAtRightCommand: false,
        stopAtCloseBracket: false,
      );
      if (children.length == 1) return children.first;
      return LatexGroupNode(List<LatexNode>.unmodifiable(children));
    }

    // Unexpected closing brace / bracket or matrix boundary when argument is missing
    if (ch == '}' ||
        ch == ']' ||
        (_inMatrixEnvironment &&
            (ch == '&' || _lookingAtRowBreak() || _lookingAtCommand('end')))) {
      return const LatexTextNode('');
    }

    // Command argument (e.g. `\frac\alpha\beta` or `x^\infty`)
    if (ch == r'\') {
      return _parseCommand(depth);
    }

    // Single-character argument (standard LaTeX rule: `x_12` -> `x_1` then `2`)
    _pos++;
    if (_isAsciiLetter(ch.codeUnitAt(0))) {
      return LatexTextNode(ch, isMathItalic: true);
    }
    if (ch == '+' || ch == '-' || ch == '=' || ch == '<' || ch == '>') {
      return LatexTextNode(ch, isOperator: true);
    }
    return LatexTextNode(ch);
  }

  LatexNode _parseCommand(int depth) {
    // Consume `\`
    _pos++;
    if (_isAtEnd) {
      return const LatexTextNode(r'\');
    }

    final firstCode = _peekCodeUnit;

    // Single-character non-letter command (e.g. `\,`, `\:`, `\;`, `\ `, `\{`, `\}`, `\%`, `\_`, `\\`)
    if (!_isAsciiLetter(firstCode)) {
      final sym = _peekChar;
      _pos++;
      return switch (sym) {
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
    }

    // Alphabetic command name
    final nameStart = _pos;
    while (!_isAtEnd && _isAsciiLetter(_peekCodeUnit)) {
      _pos++;
    }
    final name = _input.substring(nameStart, _pos);

    // Structural commands
    switch (name) {
      case 'frac':
      case 'dfrac':
      case 'tfrac':
        final numerator = _parseArgument(depth + 1);
        final denominator = _parseArgument(depth + 1);
        return LatexFractionNode(
          numerator: numerator,
          denominator: denominator,
        );

      case 'binom':
      case 'dbinom':
      case 'tbinom':
        final top = _parseArgument(depth + 1);
        final bottom = _parseArgument(depth + 1);
        return LatexBinomNode(top: top, bottom: bottom);

      case 'vec':
      case 'overrightarrow':
        return LatexAccentNode(
          kind: LatexAccentKind.vec,
          body: _parseArgument(depth + 1),
        );

      case 'hat':
      case 'widehat':
        return LatexAccentNode(
          kind: LatexAccentKind.hat,
          body: _parseArgument(depth + 1),
        );

      case 'overline':
        return LatexAccentNode(
          kind: LatexAccentKind.overline,
          body: _parseArgument(depth + 1),
        );

      case 'bar':
        return LatexAccentNode(
          kind: LatexAccentKind.bar,
          body: _parseArgument(depth + 1),
        );

      case 'dot':
        return LatexAccentNode(
          kind: LatexAccentKind.dot,
          body: _parseArgument(depth + 1),
        );

      case 'ddot':
        return LatexAccentNode(
          kind: LatexAccentKind.ddot,
          body: _parseArgument(depth + 1),
        );

      case 'tilde':
      case 'widetilde':
        return LatexAccentNode(
          kind: LatexAccentKind.tilde,
          body: _parseArgument(depth + 1),
        );

      case 'mathbb':
        return _parseBlackboardBold();

      case 'begin':
        return _parseBeginEnvironment(depth);

      case 'end':
        final parsed = _readBracedEnvName();
        if (parsed.name == null) {
          return const LatexTextNode(r'\end');
        }
        return LatexTextNode(
          parsed.closed ? '\\end{${parsed.name}}' : '\\end{${parsed.name}',
        );

      case 'limits':
      case 'nolimits':
        return const LatexTextNode('');

      case 'sqrt':
        return _parseSqrt(depth);

      case 'left':
        return _parseLeftRight(depth);

      case 'right':
        // Stray `\right` without a matching `\left`: degrade gracefully.
        final delim = _readDelimiter();
        return LatexTextNode(delim ?? r'\right');

      case 'text':
      case 'mathrm':
      case 'textrm':
      case 'mathbf':
        return _parseTextCommand(isFunction: false);

      case 'operatorname':
        return _parseTextCommand(isFunction: true);

      case 'quad':
        return const LatexSpaceNode(1.0);

      case 'qquad':
        return const LatexSpaceNode(2.0);
    }

    // Known Greek & STEM symbol map
    final mapped = LatexEngine.symbolMap[name];
    if (mapped != null) {
      return LatexTextNode(
        mapped,
        isMathItalic: LatexEngine._lowercaseGreekCommands.contains(name),
        isOperator: LatexEngine._operatorCommands.contains(name),
      );
    }

    // Known standard math functions (`\sin`, `\cos`, `\lim`, ...)
    if (LatexEngine.standardFunctions.contains(name)) {
      return LatexTextNode(name, isFunction: true);
    }

    // Unknown command: degrade gracefully to literal text
    return LatexTextNode('\\$name');
  }

  LatexNode _parseSqrt(int depth) {
    _skipWhitespace();
    LatexNode? indexNode;
    if (!_isAtEnd && _peekChar == '[') {
      _pos++;
      final idxChildren = _parseSequence(
        depth: depth + 1,
        stopAtCloseBrace: false,
        stopAtRightCommand: false,
        stopAtCloseBracket: true,
      );
      if (idxChildren.length == 1) {
        indexNode = idxChildren.first;
      } else if (idxChildren.isNotEmpty) {
        indexNode = LatexGroupNode(List<LatexNode>.unmodifiable(idxChildren));
      }
    }
    final radicand = _parseArgument(depth + 1);
    return LatexSqrtNode(radicand: radicand, index: indexNode);
  }

  LatexNode _parseLeftRight(int depth) {
    final leftDelim = _readDelimiter();
    if (leftDelim == null) {
      return const LatexTextNode(r'\left');
    }

    final bodyChildren = _parseSequence(
      depth: depth + 1,
      stopAtCloseBrace: false,
      stopAtRightCommand: true,
      stopAtCloseBracket: false,
      stopAtMatrixSeparators: _inMatrixEnvironment,
      stopAtEndCommand: _inMatrixEnvironment,
    );

    var rightDelim = '';
    if (!_isAtEnd && _lookingAtCommand('right')) {
      _pos += 6; // consume `\right`
      rightDelim = _readDelimiter() ?? '';
    }

    final body = bodyChildren.length == 1
        ? bodyChildren.first
        : LatexGroupNode(List<LatexNode>.unmodifiable(bodyChildren));

    return LatexDelimitedNode(
      left: leftDelim,
      right: rightDelim,
      body: body,
    );
  }

  String? _readDelimiter() {
    _skipWhitespace();
    if (_isAtEnd) return null;

    final ch = _peekChar;
    if (ch == '.') {
      _pos++;
      return '';
    }
    if (ch == '(' ||
        ch == ')' ||
        ch == '[' ||
        ch == ']' ||
        ch == '|' ||
        ch == '/' ||
        ch == '<' ||
        ch == '>') {
      _pos++;
      return ch;
    }
    if (ch == r'\') {
      if (_pos + 1 >= _input.length) return null;
      final next = _input[_pos + 1];
      if (next == '{' || next == '}') {
        _pos += 2;
        return next;
      }
      if (next == '|') {
        _pos += 2;
        return '∥';
      }
      if (_isAsciiLetter(next.codeUnitAt(0))) {
        final start = _pos + 1;
        var end = start;
        while (end < _input.length && _isAsciiLetter(_input.codeUnitAt(end))) {
          end++;
        }
        final cmd = _input.substring(start, end);
        final mapped = switch (cmd) {
          'langle' => '⟨',
          'rangle' => '⟩',
          'lfloor' => '⌊',
          'rfloor' => '⌋',
          'lceil' => '⌈',
          'rceil' => '⌉',
          'lvert' || 'rvert' || 'vert' => '|',
          'lVert' || 'rVert' || 'Vert' => '∥',
          'lbrace' => '{',
          'rbrace' => '}',
          'backslash' => r'\',
          _ => null,
        };
        if (mapped != null) {
          _pos = end;
          return mapped;
        }
      }
    }
    return null;
  }

  LatexNode _parseTextCommand({required bool isFunction}) {
    _skipWhitespace();
    if (_isAtEnd) {
      return LatexTextNode('', isFunction: isFunction);
    }

    if (_peekChar != '{') {
      final ch = _peekChar;
      _pos++;
      return LatexTextNode(ch, isFunction: isFunction);
    }

    // Consume opening `{` and read literal text preserving whitespace.
    _pos++;
    final buf = StringBuffer();
    var braceDepth = 1;
    while (!_isAtEnd && braceDepth > 0) {
      final ch = _peekChar;
      if (ch == r'\' && _pos + 1 < _input.length) {
        final next = _input[_pos + 1];
        if (next == '{' ||
            next == '}' ||
            next == '%' ||
            next == '_' ||
            next == '&' ||
            next == r'$' ||
            next == '#' ||
            next == ' ') {
          buf.write(next);
          _pos += 2;
          continue;
        }
        if (next == r'\') {
          buf.write(' ');
          _pos += 2;
          continue;
        }
      }
      if (ch == '{') {
        braceDepth++;
        buf.write(ch);
        _pos++;
      } else if (ch == '}') {
        braceDepth--;
        if (braceDepth > 0) {
          buf.write(ch);
        }
        _pos++;
      } else {
        buf.write(ch);
        _pos++;
      }
    }

    return LatexTextNode(
      buf.toString(),
      isMathItalic: false,
      isFunction: isFunction,
    );
  }

  LatexNode _parseBlackboardBold() {
    _skipWhitespace();
    if (_isAtEnd) {
      return const LatexTextNode('', isMathItalic: false);
    }

    final ch = _peekChar;
    if (ch == '}' ||
        ch == ']' ||
        (_inMatrixEnvironment &&
            (ch == '&' || _lookingAtRowBreak() || _lookingAtCommand('end')))) {
      return const LatexTextNode('', isMathItalic: false);
    }

    String raw;
    if (ch == '{') {
      _pos++; // consume `{`
      final buf = StringBuffer();
      var braceDepth = 1;
      while (!_isAtEnd && braceDepth > 0) {
        final cur = _peekChar;
        if (cur == '{') {
          braceDepth++;
          buf.write(cur);
          _pos++;
        } else if (cur == '}') {
          braceDepth--;
          if (braceDepth > 0) {
            buf.write(cur);
          }
          _pos++;
        } else {
          buf.write(cur);
          _pos++;
        }
      }
      raw = buf.toString().trim();
    } else {
      _pos++;
      raw = ch;
    }

    if (raw.isEmpty) {
      return const LatexTextNode('', isMathItalic: false);
    }

    final mapped = StringBuffer();
    for (final rune in raw.runes) {
      final char = String.fromCharCode(rune);
      mapped.write(LatexEngine.blackboardBoldMap[char] ?? char);
    }
    return LatexTextNode(mapped.toString(), isMathItalic: false);
  }

  LatexNode _parseBeginEnvironment(int depth) {
    final parsed = _readBracedEnvName();
    if (parsed.name == null) {
      return const LatexTextNode(r'\begin');
    }
    if (!parsed.closed) {
      return LatexTextNode('\\begin{${parsed.name}');
    }
    final envName = parsed.name!;
    final matrixKind = _matrixKindForEnvironment(envName);
    if (matrixKind != null) {
      return _parseMatrixEnvironment(matrixKind, envName, depth);
    }
    return _parseUnknownEnvironment(envName, depth);
  }

  LatexNode _parseMatrixEnvironment(
    LatexMatrixKind kind,
    String envName,
    int depth,
  ) {
    _envStack.add(envName);
    _matrixEnvDepth++;
    try {
      final rows = <List<LatexNode>>[];
      var currentRow = <LatexNode>[];

      while (!_isAtEnd) {
        final cellStart = _pos;
        final cellChildren = _parseSequence(
          depth: depth + 1,
          stopAtCloseBrace: false,
          stopAtRightCommand: false,
          stopAtCloseBracket: false,
          stopAtMatrixSeparators: true,
          stopAtEndCommand: true,
        );

        final cellNode = _collapseNodes(cellChildren);
        final cellIsEmpty = cellChildren.isEmpty;

        _skipWhitespace();
        if (_isAtEnd) {
          if (currentRow.isNotEmpty || !cellIsEmpty) {
            currentRow.add(cellNode);
            rows.add(List<LatexNode>.unmodifiable(currentRow));
            currentRow = <LatexNode>[];
          }
          break;
        }

        if (_peekChar == '&') {
          _pos++;
          currentRow.add(cellNode);
          continue;
        }

        if (_lookingAtRowBreak()) {
          _pos += 2; // consume `\\`
          currentRow.add(cellNode);
          rows.add(List<LatexNode>.unmodifiable(currentRow));
          currentRow = <LatexNode>[];
          continue;
        }

        if (_lookingAtCommand('end')) {
          final endInfo = _peekEndCommand();
          final endName = endInfo.name;
          final matchesOuter = endName != null &&
              endName != envName &&
              _envStack.length > 1 &&
              _envStack.sublist(0, _envStack.length - 1).contains(endName);
          if (!matchesOuter) {
            _pos = endInfo.endPos;
          }
          if (currentRow.isNotEmpty || !cellIsEmpty) {
            currentRow.add(cellNode);
            rows.add(List<LatexNode>.unmodifiable(currentRow));
            currentRow = <LatexNode>[];
          }
          break;
        }

        if (_pos == cellStart) {
          break;
        }
      }

      if (currentRow.isNotEmpty) {
        currentRow.add(const LatexGroupNode(<LatexNode>[]));
        rows.add(List<LatexNode>.unmodifiable(currentRow));
      }

      return LatexMatrixNode(
        kind: kind,
        rows: List<List<LatexNode>>.unmodifiable(rows),
      );
    } finally {
      _matrixEnvDepth--;
      _envStack.removeLast();
    }
  }

  LatexNode _parseUnknownEnvironment(String envName, int depth) {
    _envStack.add(envName);
    try {
      final children = _parseSequence(
        depth: depth + 1,
        stopAtCloseBrace: false,
        stopAtRightCommand: false,
        stopAtCloseBracket: false,
        stopAtMatrixSeparators: false,
        stopAtEndCommand: true,
      );
      _skipWhitespace();
      if (!_isAtEnd && _lookingAtCommand('end')) {
        final endInfo = _peekEndCommand();
        final endName = endInfo.name;
        final matchesOuter = endName != null &&
            endName != envName &&
            _envStack.length > 1 &&
            _envStack.sublist(0, _envStack.length - 1).contains(endName);
        if (!matchesOuter) {
          _pos = endInfo.endPos;
        }
      }
      return LatexGroupNode(List<LatexNode>.unmodifiable(children));
    } finally {
      _envStack.removeLast();
    }
  }

  ({String? name, bool closed}) _readBracedEnvName() {
    final savedPos = _pos;
    _skipWhitespace();
    if (_isAtEnd || _peekChar != '{') {
      _pos = savedPos;
      return (name: null, closed: false);
    }
    _pos++; // consume `{`
    final start = _pos;
    while (!_isAtEnd && _peekChar != '}') {
      _pos++;
    }
    final raw = _input.substring(start, _pos).trim();
    if (!_isAtEnd && _peekChar == '}') {
      _pos++; // consume `}`
      return (name: raw, closed: true);
    }
    return (name: raw, closed: false);
  }

  ({String? name, int endPos}) _peekEndCommand() {
    var i = _pos + 4; // skip `\end`
    while (i < _input.length) {
      final c = _input.codeUnitAt(i);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        i++;
      } else {
        break;
      }
    }
    if (i >= _input.length || _input[i] != '{') {
      return (name: null, endPos: _pos + 4);
    }
    i++; // skip `{`
    final start = i;
    while (i < _input.length && _input[i] != '}') {
      i++;
    }
    final name = _input.substring(start, i).trim();
    if (i < _input.length && _input[i] == '}') {
      i++; // skip `}`
    }
    return (name: name, endPos: i);
  }

  static LatexMatrixKind? _matrixKindForEnvironment(String name) =>
      switch (name) {
        'matrix' => LatexMatrixKind.plain,
        'pmatrix' => LatexMatrixKind.parens,
        'bmatrix' => LatexMatrixKind.brackets,
        'vmatrix' => LatexMatrixKind.pipes,
        'cases' => LatexMatrixKind.cases,
        _ => null,
      };

  static LatexNode _collapseNodes(List<LatexNode> children) {
    if (children.length == 1) return children.first;
    return LatexGroupNode(List<LatexNode>.unmodifiable(children));
  }

  bool _lookingAtRowBreak() =>
      _pos + 1 < _input.length &&
      _input.codeUnitAt(_pos) == 0x5C /* \ */ &&
      _input.codeUnitAt(_pos + 1) == 0x5C /* \ */;

  bool _lookingAtCommand(String commandName) {
    final needed = 1 + commandName.length;
    if (_pos + needed > _input.length) return false;
    if (_input.codeUnitAt(_pos) != 0x5C /* \ */) return false;
    for (var i = 0; i < commandName.length; i++) {
      if (_input.codeUnitAt(_pos + 1 + i) != commandName.codeUnitAt(i)) {
        return false;
      }
    }
    // Ensure the command name isn't just a prefix of a longer command (e.g. `\rightarrow`).
    if (_pos + needed < _input.length &&
        _isAsciiLetter(_input.codeUnitAt(_pos + needed))) {
      return false;
    }
    return true;
  }

  void _skipWhitespace() {
    while (!_isAtEnd) {
      final c = _peekCodeUnit;
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        _pos++;
      } else {
        break;
      }
    }
  }

  static bool _isAsciiLetter(int codeUnit) =>
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);

  static bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;
}
