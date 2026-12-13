import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/latex_engine.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_keyboard_shortcuts.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/equation_editor_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
  );
}

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

/// Recursively collects all [LatexNode]s in pre-order for structural assertions.
List<LatexNode> _collectNodes(LatexNode node) {
  final out = <LatexNode>[node];
  switch (node) {
    case LatexGroupNode(:final children):
      for (final child in children) {
        out.addAll(_collectNodes(child));
      }
    case LatexFractionNode(:final numerator, :final denominator):
      out.addAll(_collectNodes(numerator));
      out.addAll(_collectNodes(denominator));
    case LatexSqrtNode(:final radicand, :final index):
      if (index != null) out.addAll(_collectNodes(index));
      out.addAll(_collectNodes(radicand));
    case LatexScriptNode(:final base, :final superscript, :final subscript):
      out.addAll(_collectNodes(base));
      if (subscript != null) out.addAll(_collectNodes(subscript));
      if (superscript != null) out.addAll(_collectNodes(superscript));
    case LatexDelimitedNode(:final body):
      out.addAll(_collectNodes(body));
    case LatexMatrixNode(:final rows):
      for (final row in rows) {
        for (final cell in row) {
          out.addAll(_collectNodes(cell));
        }
      }
    case LatexAccentNode(:final body):
      out.addAll(_collectNodes(body));
    case LatexBinomNode(:final top, :final bottom):
      out.addAll(_collectNodes(top));
      out.addAll(_collectNodes(bottom));
    case LatexTextNode():
    case LatexSpaceNode():
      break;
  }
  return out;
}

void main() {
  group('M14 — Pure-Dart LaTeX Parser (LatexEngine)', () {
    test(
      '1a. Parses fractions, roots, nth-roots, scripts, spaces, and \\left(...\\right) into exact AST nodes',
      () {
        // Fraction: \frac{a+b}{c}
        final fracAst = LatexEngine.parse(r'\frac{a+b}{c}');
        expect(fracAst, isA<LatexGroupNode>());
        expect(fracAst.children, hasLength(1));
        final frac = fracAst.children.single as LatexFractionNode;
        final numTexts = _collectNodes(frac.numerator)
            .whereType<LatexTextNode>()
            .map((n) => n.text)
            .toList();
        final denTexts = _collectNodes(frac.denominator)
            .whereType<LatexTextNode>()
            .map((n) => n.text)
            .toList();
        expect(numTexts, containsAllInOrder(<String>['a', '+', 'b']));
        expect(denTexts, contains('c'));
        expect(LatexEngine.toPlainText(r'\frac{a+b}{c}'), '(a + b)/c');

        // Square root: \sqrt{x^2+1}
        final sqrtAst = LatexEngine.parse(r'\sqrt{x^2+1}');
        final sqrtNode = sqrtAst.children.single as LatexSqrtNode;
        expect(sqrtNode.index, isNull);
        final sqrtScripts =
            _collectNodes(sqrtNode.radicand).whereType<LatexScriptNode>().toList();
        expect(sqrtScripts, hasLength(1));
        expect(sqrtScripts.single.superscript, isNotNull);
        expect(sqrtScripts.single.subscript, isNull);
        expect(LatexEngine.toPlainText(r'\sqrt{x^2+1}'), contains('√'));

        // Nth root: \sqrt[3]{27}
        final nthRootAst = LatexEngine.parse(r'\sqrt[3]{27}');
        final nthRoot = nthRootAst.children.single as LatexSqrtNode;
        expect(nthRoot.index, isNotNull);
        expect(
          _collectNodes(nthRoot.index!)
              .whereType<LatexTextNode>()
              .map((n) => n.text)
              .join(),
          '3',
        );
        expect(
          _collectNodes(nthRoot.radicand)
              .whereType<LatexTextNode>()
              .map((n) => n.text)
              .join(),
          '27',
        );
        expect(LatexEngine.toPlainText(r'\sqrt[3]{27}'), '√[3](27)');

        // Superscript only: x^{2}
        final supAst = LatexEngine.parse('x^{2}');
        final supNode = supAst.children.single as LatexScriptNode;
        expect((supNode.base as LatexTextNode).text, 'x');
        expect(supNode.superscript, isNotNull);
        expect(supNode.subscript, isNull);
        expect(LatexEngine.toPlainText('x^{2}'), 'x^2');

        // Subscript only: x_{i}
        final subAst = LatexEngine.parse('x_{i}');
        final subNode = subAst.children.single as LatexScriptNode;
        expect((subNode.base as LatexTextNode).text, 'x');
        expect(subNode.subscript, isNotNull);
        expect(subNode.superscript, isNull);
        expect(LatexEngine.toPlainText('x_{i}'), 'x_i');

        // Combined subscript + superscript: x_i^2
        final bothAst = LatexEngine.parse('x_i^2');
        final bothNode = bothAst.children.single as LatexScriptNode;
        expect((bothNode.base as LatexTextNode).text, 'x');
        expect(bothNode.subscript, isNotNull);
        expect(bothNode.superscript, isNotNull);
        expect(LatexEngine.toPlainText('x_i^2'), 'x_i^2');

        // Delimited expression: \left( a + b \right)
        final delimAst = LatexEngine.parse(r'\left( a + b \right)');
        final delimNode = delimAst.children.single as LatexDelimitedNode;
        expect(delimNode.left, '(');
        expect(delimNode.right, ')');
        expect(
          _collectNodes(delimNode.body)
              .whereType<LatexTextNode>()
              .map((n) => n.text),
          containsAllInOrder(<String>['a', '+', 'b']),
        );
        expect(LatexEngine.toPlainText(r'\left( a + b \right)'), '(a + b)');

        // Spacing command produces LatexSpaceNode
        final spacedAst = LatexEngine.parse(r'a\quad b');
        expect(spacedAst.children.whereType<LatexSpaceNode>(), isNotEmpty);
      },
    );

    test(
      '1b. Recognizes Greek letters, STEM operators, standard functions, and valid stemChips',
      () {
        const expectedGreek = <String, String>{
          'alpha': 'α',
          'beta': 'β',
          'theta': 'θ',
          'pi': 'π',
          'Omega': 'Ω',
        };
        for (final entry in expectedGreek.entries) {
          expect(LatexEngine.symbolMap[entry.key], entry.value);
          final parsed = LatexEngine.parse('\\${entry.key}');
          final leaves = _collectNodes(parsed).whereType<LatexTextNode>().toList();
          expect(leaves, hasLength(1));
          expect(leaves.single.text, entry.value);
          expect(LatexEngine.toPlainText('\\${entry.key}'), entry.value);
        }

        const expectedOps = <String, String>{
          'sum': '∑',
          'int': '∫',
          'infty': '∞',
          'pm': '±',
          'le': '≤',
          'ge': '≥',
          'neq': '≠',
          'to': '→',
          'partial': '∂',
          'nabla': '∇',
        };
        for (final entry in expectedOps.entries) {
          expect(LatexEngine.symbolMap[entry.key], entry.value);
          final parsed = LatexEngine.parse('\\${entry.key}');
          final leaves = _collectNodes(parsed).whereType<LatexTextNode>().toList();
          expect(leaves, hasLength(1));
          expect(leaves.single.text, entry.value);
          expect(LatexEngine.toPlainText('\\${entry.key}'), entry.value);
        }

        for (final fn in const <String>['sin', 'cos', 'lim']) {
          expect(LatexEngine.standardFunctions, contains(fn));
          final parsed = LatexEngine.parse('\\$fn(x)');
          final fnNodes = _collectNodes(parsed)
              .whereType<LatexTextNode>()
              .where((n) => n.isFunction)
              .toList();
          expect(fnNodes, isNotEmpty);
          expect(fnNodes.first.text, fn);
          expect(LatexEngine.toPlainText('\\$fn(x)'), contains(fn));
        }

        // STEM quick-insert chips have valid metadata and required IDs.
        expect(LatexEngine.stemChips, isNotEmpty);
        final chipIds = LatexEngine.stemChips.map((c) => c.id).toSet();
        expect(chipIds, containsAll(<String>['frac', 'sqrt', 'alpha']));
        for (final chip in LatexEngine.stemChips) {
          expect(chip.id, isNotEmpty);
          expect(chip.label, isNotEmpty);
          expect(chip.snippet, isNotEmpty);
          expect(
            chip.cursorBackOffset,
            inInclusiveRange(0, chip.snippet.length),
          );
        }
      },
    );

    test(
      '1c. Resilient fallback on malformed, truncated, or unknown input never throws',
      () {
        const malformedInputs = <String>[
          r'\frac{',
          r'\frac{1}',
          r'\sqrt[',
          r'\sqrt[3]{',
          r'\left( a + b',
          r'\left',
          r'\right)',
          r'\unknownxyz',
          '^',
          '_',
          'x^{',
          '}}}',
          '',
          '   ',
        ];

        for (final raw in malformedInputs) {
          late LatexGroupNode ast;
          late String plain;
          expect(
            () {
              ast = LatexEngine.parse(raw);
              plain = LatexEngine.toPlainText(raw);
            },
            returnsNormally,
            reason: 'LatexEngine must never throw on malformed input: "$raw"',
          );
          expect(ast, isA<LatexGroupNode>());
          expect(plain, isA<String>());
        }

        expect(LatexEngine.parse('').children, isEmpty);
        expect(LatexEngine.toPlainText(''), isEmpty);
        expect(LatexEngine.toPlainText(r'\unknownxyz'), contains('unknownxyz'));
      },
    );

    test(
      '1d. Parses matrix and cases environments (including nested environments, trailing \\\\, and empty cells) into LatexMatrixNode',
      () {
        // Verify enum delimiter & alignment metadata.
        expect(LatexMatrixKind.plain.leftDelimiter, '');
        expect(LatexMatrixKind.plain.rightDelimiter, '');
        expect(LatexMatrixKind.plain.isCases, isFalse);
        expect(LatexMatrixKind.parens.leftDelimiter, '(');
        expect(LatexMatrixKind.parens.rightDelimiter, ')');
        expect(LatexMatrixKind.parens.isCases, isFalse);
        expect(LatexMatrixKind.brackets.leftDelimiter, '[');
        expect(LatexMatrixKind.brackets.rightDelimiter, ']');
        expect(LatexMatrixKind.brackets.isCases, isFalse);
        expect(LatexMatrixKind.pipes.leftDelimiter, '|');
        expect(LatexMatrixKind.pipes.rightDelimiter, '|');
        expect(LatexMatrixKind.pipes.isCases, isFalse);
        expect(LatexMatrixKind.cases.leftDelimiter, '{');
        expect(LatexMatrixKind.cases.rightDelimiter, '');
        expect(LatexMatrixKind.cases.isCases, isTrue);

        // Plain matrix
        final plainAst =
            LatexEngine.parse(r'\begin{matrix} 1 & 2 \\ 3 & 4 \end{matrix}');
        final plainMatrix = plainAst.children.single as LatexMatrixNode;
        expect(plainMatrix.kind, LatexMatrixKind.plain);
        expect(plainMatrix.rows, hasLength(2));
        expect(plainMatrix.rows[0], hasLength(2));
        expect(plainMatrix.rows[1], hasLength(2));
        expect((plainMatrix.rows[0][0] as LatexTextNode).text, '1');
        expect((plainMatrix.rows[1][1] as LatexTextNode).text, '4');
        expect(
          LatexEngine.toPlainText(r'\begin{matrix} 1 & 2 \\ 3 & 4 \end{matrix}'),
          '1, 2; 3, 4',
        );

        // Parenthesized matrix with trailing \\
        final pmatrixAst = LatexEngine.parse(
          r'\begin{pmatrix} a & b \\ c & d \\ \end{pmatrix}',
        );
        final pmatrix = pmatrixAst.children.single as LatexMatrixNode;
        expect(pmatrix.kind, LatexMatrixKind.parens);
        expect(pmatrix.rows, hasLength(2));
        expect(
          LatexEngine.toPlainText(
            r'\begin{pmatrix} a & b \\ c & d \\ \end{pmatrix}',
          ),
          '(a, b; c, d)',
        );

        // Bracketed & determinant pipe matrices
        final bmatrix = LatexEngine.parse(
          r'\begin{bmatrix} 1 & 0 \\ 0 & 1 \end{bmatrix}',
        ).children.single as LatexMatrixNode;
        expect(bmatrix.kind, LatexMatrixKind.brackets);
        expect(
          LatexEngine.toPlainText(
            r'\begin{bmatrix} 1 & 0 \\ 0 & 1 \end{bmatrix}',
          ),
          '[1, 0; 0, 1]',
        );

        final vmatrix = LatexEngine.parse(
          r'\begin{vmatrix} a & b \\ c & d \end{vmatrix}',
        ).children.single as LatexMatrixNode;
        expect(vmatrix.kind, LatexMatrixKind.pipes);
        expect(
          LatexEngine.toPlainText(
            r'\begin{vmatrix} a & b \\ c & d \end{vmatrix}',
          ),
          '|a, b; c, d|',
        );

        // Piecewise cases environment
        final casesAst = LatexEngine.parse(
          r'f(x) = \begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}',
        );
        final casesNode =
            casesAst.children.whereType<LatexMatrixNode>().single;
        expect(casesNode.kind, LatexMatrixKind.cases);
        expect(casesNode.rows, hasLength(2));
        expect(casesNode.rows[0], hasLength(2));
        expect(casesNode.rows[1], hasLength(2));
        expect(
          LatexEngine.toPlainText(
            r'\begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}',
          ),
          '{x^2, x ≥ 0; -x, x < 0}',
        );

        // Nested matrix inside matrix cell
        final nestedAst = LatexEngine.parse(
          r'\begin{pmatrix} a & \begin{bmatrix} 1 \\ 2 \end{bmatrix} \\ c & d \end{pmatrix}',
        );
        final outer = nestedAst.children.single as LatexMatrixNode;
        expect(outer.kind, LatexMatrixKind.parens);
        expect(outer.rows, hasLength(2));
        expect(outer.rows[0][1], isA<LatexMatrixNode>());
        final inner = outer.rows[0][1] as LatexMatrixNode;
        expect(inner.kind, LatexMatrixKind.brackets);
        expect(inner.rows, hasLength(2));
        expect((inner.rows[0][0] as LatexTextNode).text, '1');
        expect((inner.rows[1][0] as LatexTextNode).text, '2');
        expect(
          LatexEngine.toPlainText(
            r'\begin{pmatrix} a & \begin{bmatrix} 1 \\ 2 \end{bmatrix} \\ c & d \end{pmatrix}',
          ),
          '(a, [1; 2]; c, d)',
        );

        // Intentional empty cells preserved; completely empty matrix has 0 rows
        final sparse = LatexEngine.parse(
          r'\begin{pmatrix} a & \\ & d \end{pmatrix}',
        ).children.single as LatexMatrixNode;
        expect(sparse.rows, hasLength(2));
        expect(sparse.rows[0], hasLength(2));
        expect(sparse.rows[1], hasLength(2));
        expect((sparse.rows[0][1] as LatexGroupNode).children, isEmpty);
        expect((sparse.rows[1][0] as LatexGroupNode).children, isEmpty);

        final emptyMatrix = LatexEngine.parse(
          r'\begin{pmatrix}\end{pmatrix}',
        ).children.single as LatexMatrixNode;
        expect(emptyMatrix.rows, isEmpty);

        // Value equality & hashCode
        final p1 = LatexEngine.parse(
          r'\begin{pmatrix} a & b \\ c & d \end{pmatrix}',
        ).children.single as LatexMatrixNode;
        final p2 = LatexEngine.parse(
          r'\begin{pmatrix} a & b \\ c & d \end{pmatrix}',
        ).children.single as LatexMatrixNode;
        expect(p1, equals(p2));
        expect(p1.hashCode, equals(p2.hashCode));
        expect(p1, isNot(equals(vmatrix)));
      },
    );

    test(
      '1e. Parses mathematical accents (\\vec, \\hat, \\overline, \\bar, \\dot, \\ddot, \\tilde) with braced and unbraced arguments',
      () {
        const cases = <(String, LatexAccentKind, String)>[
          (r'\vec{x}', LatexAccentKind.vec, 'vec(x)'),
          (r'\vec x', LatexAccentKind.vec, 'vec(x)'),
          (r'\hat{n}', LatexAccentKind.hat, 'hat(n)'),
          (r'\hat\theta', LatexAccentKind.hat, 'hat(θ)'),
          (r'\overline{AB}', LatexAccentKind.overline, 'overline(AB)'),
          (r'\bar{x}', LatexAccentKind.bar, 'bar(x)'),
          (r'\dot{q}', LatexAccentKind.dot, 'dot(q)'),
          (r'\ddot{q}', LatexAccentKind.ddot, 'ddot(q)'),
          (r'\tilde{f}', LatexAccentKind.tilde, 'tilde(f)'),
          (r'\widehat{x}', LatexAccentKind.hat, 'hat(x)'),
          (r'\widetilde{y}', LatexAccentKind.tilde, 'tilde(y)'),
          (r'\overrightarrow{AB}', LatexAccentKind.vec, 'vec(AB)'),
        ];

        for (final (src, expectedKind, expectedPlain) in cases) {
          final ast = LatexEngine.parse(src);
          expect(ast.children, hasLength(1), reason: 'Input: $src');
          final accent = ast.children.single as LatexAccentNode;
          expect(accent.kind, expectedKind, reason: 'Input: $src');
          expect(LatexEngine.toPlainText(src), expectedPlain);
        }

        // Script attached to accented base (e.g. `\vec{v}_i^2`)
        final scriptedAccent = LatexEngine.parse(r'\vec{v}_i^2');
        final scriptNode = scriptedAccent.children.single as LatexScriptNode;
        expect(scriptNode.stackLimits, isFalse);
        expect(scriptNode.base, isA<LatexAccentNode>());
        expect((scriptNode.base as LatexAccentNode).kind, LatexAccentKind.vec);
        expect(LatexEngine.toPlainText(r'\vec{v}_i^2'), 'vec(v)_i^2');

        // Nested accents (`\overline{\vec{x}}`)
        final nested = LatexEngine.parse(r'\overline{\vec{x}}')
            .children
            .single as LatexAccentNode;
        expect(nested.kind, LatexAccentKind.overline);
        expect(nested.body, isA<LatexAccentNode>());
        expect((nested.body as LatexAccentNode).kind, LatexAccentKind.vec);
        expect(LatexEngine.toPlainText(r'\overline{\vec{x}}'), 'overline(vec(x))');

        // Equality & hashCode
        const a1 = LatexAccentNode(
          kind: LatexAccentKind.vec,
          body: LatexTextNode('x', isMathItalic: true),
        );
        final a2 = LatexEngine.parse(r'\vec x').children.single;
        expect(a1, equals(a2));
        expect(a1.hashCode, equals(a2.hashCode));
      },
    );

    test(
      '1f. Parses \\binom{n}{k} into LatexBinomNode and \\mathbb{...} into upright blackboard-bold Unicode glyphs',
      () {
        // \binom{n}{k} and unbraced \binom nk
        final binomAst = LatexEngine.parse(r'\binom{n}{k}');
        final binom = binomAst.children.single as LatexBinomNode;
        expect((binom.top as LatexTextNode).text, 'n');
        expect((binom.bottom as LatexTextNode).text, 'k');
        expect(LatexEngine.toPlainText(r'\binom{n}{k}'), 'binom(n, k)');

        final unbracedBinom =
            LatexEngine.parse(r'\binom nk').children.single as LatexBinomNode;
        expect(unbracedBinom, equals(binom));
        expect(unbracedBinom.hashCode, equals(binom.hashCode));

        final dbinom = LatexEngine.parse(r'\dbinom{n+1}{k-1}')
            .children
            .single as LatexBinomNode;
        expect(
          LatexEngine.toPlainText(r'\dbinom{n+1}{k-1}'),
          'binom(n + 1, k - 1)',
        );
        expect(dbinom.top, isA<LatexGroupNode>());

        // \mathbb standard sets
        const expectedSets = <String, String>{
          'R': 'ℝ',
          'N': 'ℕ',
          'Z': 'ℤ',
          'Q': 'ℚ',
          'C': 'ℂ',
          'H': 'ℍ',
          'P': 'ℙ',
        };
        for (final entry in expectedSets.entries) {
          expect(LatexEngine.blackboardBoldMap[entry.key], entry.value);
          final parsed = LatexEngine.parse('\\mathbb{${entry.key}}');
          final leaf = parsed.children.single as LatexTextNode;
          expect(leaf.text, entry.value);
          expect(leaf.isMathItalic, isFalse);
          expect(LatexEngine.toPlainText('\\mathbb{${entry.key}}'), entry.value);
        }

        // Unbraced \mathbb R and scripted \mathbb{R}^3
        final unbracedSet =
            LatexEngine.parse(r'\mathbb R').children.single as LatexTextNode;
        expect(unbracedSet.text, 'ℝ');
        expect(unbracedSet.isMathItalic, isFalse);

        final r3 = LatexEngine.parse(r'\mathbb{R}^3')
            .children
            .single as LatexScriptNode;
        expect((r3.base as LatexTextNode).text, 'ℝ');
        expect((r3.base as LatexTextNode).isMathItalic, isFalse);
        expect((r3.superscript as LatexTextNode).text, '3');
        expect(r3.stackLimits, isFalse);
        expect(LatexEngine.toPlainText(r'x \in \mathbb{R}^3'), 'x ∈ ℝ^3');

        // Fallback on unmapped characters and empty argument
        final unmapped =
            LatexEngine.parse(r'\mathbb{K}').children.single as LatexTextNode;
        expect(unmapped.text, 'K');
        expect(unmapped.isMathItalic, isFalse);

        final emptyBb =
            LatexEngine.parse(r'\mathbb{}').children.single as LatexTextNode;
        expect(emptyBb.text, '');
        expect(emptyBb.isMathItalic, isFalse);
      },
    );

    test(
      '1g. Sets LatexScriptNode.stackLimits for large operators, limit functions, and \\limits / \\nolimits overrides',
      () {
        const stackedExprs = <String>[
          r'\sum_{i=1}^{n} a_i',
          r'\prod_{k=1}^{m} k',
          r'\int_{0}^{\infty} e^{-x}\,dx',
          r'\iint_{D} f(x,y)\,dA',
          r'\oint_{C} \vec{F} \cdot d\vec{r}',
          r'\lim_{x \to 0} \frac{\sin x}{x}',
          r'\limsup_{n \to \infty} x_n',
          r'\liminf_{n \to \infty} x_n',
          r'\sup_{x \in A} f(x)',
          r'\inf_{x \in A} f(x)',
          r'\max_{1 \le i \le n} a_i',
          r'\min_{x \in \mathbb{R}} g(x)',
        ];

        for (final src in stackedExprs) {
          final ast = LatexEngine.parse(src);
          final first = ast.children.first as LatexScriptNode;
          expect(
            first.stackLimits,
            isTrue,
            reason: 'Expected stackLimits=true for: $src',
          );
        }

        // Plain-text spacing after stacked limit functions & large operators
        expect(
          LatexEngine.toPlainText(r'\sum_{i=1}^{n} a_i'),
          '∑_(i = 1)^n a_i',
        );
        expect(
          LatexEngine.toPlainText(r'\lim_{x \to 0} f(x)'),
          'lim_(x → 0) f(x)',
        );

        // Regular bases remain inline (stackLimits == false)
        final regularScript =
            LatexEngine.parse(r'x_i^2').children.single as LatexScriptNode;
        expect(regularScript.stackLimits, isFalse);
        final sinSq =
            LatexEngine.parse(r'\sin^2(x)').children.first as LatexScriptNode;
        expect(sinSq.stackLimits, isFalse);

        // Explicit \nolimits overrides large operator default
        final noLimitsSum = LatexEngine.parse(r'\sum\nolimits_{i=1}^{n}')
            .children
            .single as LatexScriptNode;
        expect(noLimitsSum.stackLimits, isFalse);
        expect(noLimitsSum.subscript, isNotNull);
        expect(noLimitsSum.superscript, isNotNull);

        // Explicit \limits forces stacked limits on arbitrary base
        final forcedLimits = LatexEngine.parse(r'f\limits_a^b')
            .children
            .single as LatexScriptNode;
        expect(forcedLimits.stackLimits, isTrue);

        // Equality & hashCode distinguish stackLimits
        final stackedSum = LatexEngine.parse(r'\sum_{i=1}^{n}')
            .children
            .single as LatexScriptNode;
        expect(stackedSum, isNot(equals(noLimitsSum)));
      },
    );

    test(
      '1h. Resilient fallback on malformed matrices, mismatched/orphan \\end, unknown environments, accents, \\binom, and \\mathbb',
      () {
        const malformedSprint4A = <String>[
          r'\begin{pmatrix} a & b',
          r'\begin{pmatrix} a &',
          r'\begin{pmatrix} a & b \\',
          r'\begin{pmatrix',
          r'\begin',
          r'\begin{} a \end{}',
          r'\end{pmatrix}',
          r'\end{pmatrix',
          r'\end',
          r'\begin{pmatrix} a & b \end{bmatrix}',
          r'\begin{pmatrix} \begin{bmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}',
          r'\begin{foo} a + b \end{foo}',
          r'\begin{foo} a + b',
          r'a & b',
          r'a \\ b',
          r'&',
          r'\\',
          r'\vec',
          r'\vec{',
          r'\hat',
          r'\overline{',
          r'\binom',
          r'\binom{n}',
          r'\binom{n}{',
          r'\mathbb',
          r'\mathbb{',
          r'\mathbb{R',
          r'\limits',
          r'\nolimits',
          r'\begin{pmatrix} \vec & \binom{n} \\ \mathbb & \left( a \end{pmatrix}',
        ];

        for (final raw in malformedSprint4A) {
          late LatexGroupNode ast;
          late String plain;
          expect(
            () {
              ast = LatexEngine.parse(raw);
              plain = LatexEngine.toPlainText(raw);
            },
            returnsNormally,
            reason: 'LatexEngine must never throw on malformed input: "$raw"',
          );
          expect(ast, isA<LatexGroupNode>());
          expect(plain, isA<String>());
        }

        // Unclosed pmatrix still preserves parsed cells
        final unclosed = LatexEngine.parse(r'\begin{pmatrix} a & b')
            .children
            .single as LatexMatrixNode;
        expect(unclosed.kind, LatexMatrixKind.parens);
        expect(unclosed.rows, hasLength(1));
        expect(unclosed.rows.single, hasLength(2));

        // Mismatched \end closes gracefully without leaking trailing tokens
        final mismatched = LatexEngine.parse(
          r'\begin{pmatrix} a & b \end{bmatrix}',
        );
        expect(mismatched.children, hasLength(1));
        expect(mismatched.children.single, isA<LatexMatrixNode>());

        // Inner unclosed environment does not steal outer \end{pmatrix}
        final innerUnclosed = LatexEngine.parse(
          r'\begin{pmatrix} \begin{bmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}',
        );
        expect(innerUnclosed.children, hasLength(1));
        final outerMat = innerUnclosed.children.single as LatexMatrixNode;
        expect(outerMat.kind, LatexMatrixKind.parens);
        expect(outerMat.rows.single.single, isA<LatexMatrixNode>());
        expect(
          (outerMat.rows.single.single as LatexMatrixNode).kind,
          LatexMatrixKind.brackets,
        );

        // Unknown environment preserves inner math cleanly
        expect(LatexEngine.toPlainText(r'\begin{foo} a + b \end{foo}'), 'a + b');

        // Deeply nested environments hit _maxDepth safely without stack overflow
        final deepOpen = List<String>.filled(80, r'\begin{pmatrix}').join();
        final deepClose = List<String>.filled(80, r'\end{pmatrix}').join();
        expect(() => LatexEngine.parse('${deepOpen}x$deepClose'), returnsNormally);
      },
    );
  });

  group('M14 — Persistence (PageSidecarData) & Unified Undo/Redo', () {
    test(
      '2a. PageSidecarData JSON round-trip preserves every EquationPageObject and TapePageObject field',
      () {
        const equation = EquationPageObject(
          id: 'eq_quad',
          x: 64.5,
          y: 112.25,
          width: 280.0,
          height: 84.0,
          zIndex: 3,
          isLocked: true,
          rotationRadians: 0.25,
          latex: r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
          colorArgb: 0xFF2563EB,
          colorFollowsTheme: false,
          fontSizePt: 26.0,
        );
        const hiddenTape = TapePageObject(
          id: 'tape_hidden',
          x: 90.0,
          y: 240.0,
          width: 190.0,
          height: 44.0,
          zIndex: 4,
          isLocked: false,
          rotationRadians: -0.125,
          colorArgb: 0xFF10B981,
          isRevealed: false,
          label: 'Formula key',
        );
        const revealedTape = TapePageObject(
          id: 'tape_revealed',
          x: 110.0,
          y: 310.0,
          width: 160.0,
          height: 36.0,
          zIndex: 5,
          isLocked: true,
          rotationRadians: 0.0,
          colorArgb: 0xFFF59E0B,
          isRevealed: true,
        );

        const sidecar = PageSidecarData(
          objects: <PageObject>[equation, hiddenTape, revealedTape],
          rotationQuarterTurns: 1,
          isBookmarked: true,
          outlineTitle: 'Quadratic Roots',
        );

        final encoded = sidecar.encodeJson();
        final decoded = PageSidecarData.decodeJson(encoded);

        expect(decoded.rotationQuarterTurns, 1);
        expect(decoded.isBookmarked, isTrue);
        expect(decoded.outlineTitle, 'Quadratic Roots');
        expect(decoded.objects, hasLength(3));

        final rtEq = decoded.objects[0] as EquationPageObject;
        expect(rtEq.id, equation.id);
        expect(rtEq.x, closeTo(equation.x, 1e-9));
        expect(rtEq.y, closeTo(equation.y, 1e-9));
        expect(rtEq.width, closeTo(equation.width, 1e-9));
        expect(rtEq.height, closeTo(equation.height, 1e-9));
        expect(rtEq.zIndex, equation.zIndex);
        expect(rtEq.isLocked, isTrue);
        expect(rtEq.rotationRadians, closeTo(0.25, 1e-9));
        expect(rtEq.latex, equation.latex);
        expect(rtEq.colorArgb, 0xFF2563EB);
        expect(rtEq.colorFollowsTheme, isFalse);
        expect(rtEq.fontSizePt, closeTo(26.0, 1e-9));
        expect(rtEq.resolvedColorArgb(isDarkBackground: true), 0xFF2563EB);

        // Adaptive color follows paper theme when colorFollowsTheme == true.
        final adaptiveEq = rtEq.copyWith(colorFollowsTheme: true);
        expect(
          adaptiveEq.resolvedColorArgb(isDarkBackground: false),
          isNot(adaptiveEq.resolvedColorArgb(isDarkBackground: true)),
        );

        final rtHidden = decoded.objects[1] as TapePageObject;
        expect(rtHidden.id, hiddenTape.id);
        expect(rtHidden.x, closeTo(hiddenTape.x, 1e-9));
        expect(rtHidden.y, closeTo(hiddenTape.y, 1e-9));
        expect(rtHidden.width, closeTo(hiddenTape.width, 1e-9));
        expect(rtHidden.height, closeTo(hiddenTape.height, 1e-9));
        expect(rtHidden.zIndex, hiddenTape.zIndex);
        expect(rtHidden.isLocked, isFalse);
        expect(rtHidden.rotationRadians, closeTo(-0.125, 1e-9));
        expect(rtHidden.colorArgb, 0xFF10B981);
        expect(rtHidden.isRevealed, isFalse);
        expect(rtHidden.label, 'Formula key');

        final rtRevealed = decoded.objects[2] as TapePageObject;
        expect(rtRevealed.id, revealedTape.id);
        expect(rtRevealed.isLocked, isTrue);
        expect(rtRevealed.colorArgb, 0xFFF59E0B);
        expect(rtRevealed.isRevealed, isTrue);
        expect(rtRevealed.label, isNull);

        // Direct PageObject.fromJson round-trip check.
        expect(PageObject.fromJson(equation.toJson()), isA<EquationPageObject>());
        expect(PageObject.fromJson(hiddenTape.toJson()), isA<TapePageObject>());
      },
    );

    test(
      '2b. Additive backwards compatibility: legacy sidecar JSON without equations or study tapes loads identically',
      () {
        const legacyJson = '''
{
  "version": 1,
  "rotationQuarterTurns": 2,
  "isBookmarked": true,
  "outlineTitle": "Legacy Chapter",
  "objects": [
    {
      "type": "text",
      "id": "legacy_txt",
      "x": 40.0,
      "y": 50.0,
      "width": 180.0,
      "height": 48.0,
      "zIndex": 0,
      "text": "Hello legacy note",
      "fontSize": 16.0,
      "colorArgb": 4279901476
    },
    {
      "type": "sticky",
      "id": "legacy_sticky",
      "x": 240.0,
      "y": 90.0,
      "width": 150.0,
      "height": 120.0,
      "zIndex": 1,
      "text": "Remember exam",
      "noteColor": "yellow",
      "fontSize": 14.0
    },
    {
      "type": "future_unknown_type",
      "id": "ignored_obj",
      "x": 0.0,
      "y": 0.0,
      "width": 10.0,
      "height": 10.0
    }
  ]
}
''';

        final decoded = PageSidecarData.decodeJson(legacyJson);
        expect(decoded.rotationQuarterTurns, 2);
        expect(decoded.isBookmarked, isTrue);
        expect(decoded.outlineTitle, 'Legacy Chapter');
        expect(decoded.objects, hasLength(2));
        expect(decoded.objects[0], isA<TextPageObject>());
        expect((decoded.objects[0] as TextPageObject).text, 'Hello legacy note');
        expect(decoded.objects[1], isA<StickyNotePageObject>());
        expect((decoded.objects[1] as StickyNotePageObject).text, 'Remember exam');
      },
    );

    test(
      '2c. EditorPageSession undo/redo handles add, update, lock toggle, and remove for EquationPageObject and TapePageObject',
      () {
        final page = EditorPageSession(id: 'm14_undo_page');
        addTearDown(page.dispose);
        final canvas = page.canvasController;

        const eq1 = EquationPageObject(
          id: 'eq_1',
          x: 60.0,
          y: 80.0,
          width: 220.0,
          height: 70.0,
          latex: r'E = mc^2',
          fontSizePt: 22.0,
        );
        const tape1 = TapePageObject(
          id: 'tape_1',
          x: 60.0,
          y: 180.0,
          width: 200.0,
          height: 44.0,
          colorArgb: 0xFFF59E0B,
          isRevealed: false,
        );

        // 1. Add both objects undoably.
        page.addObjectUndoable(eq1);
        page.addObjectUndoable(tape1);
        expect(page.objects, hasLength(2));
        expect(canvas.canUndo, isTrue);

        // Undo add tape -> only equation remains; Redo restores tape.
        canvas.undo();
        expect(page.objectById('tape_1'), isNull);
        expect(page.objectById('eq_1'), isNotNull);
        canvas.redo();
        expect(page.objectById('tape_1'), isA<TapePageObject>());

        // 2. Update both objects undoably.
        final eqUpdated = eq1.copyWith(
          latex: r'\int_0^\infty e^{-x}\,dx = 1',
          fontSizePt: 28.0,
        );
        page.updateObjectUndoable(eqUpdated);
        expect(
          (page.objectById('eq_1')! as EquationPageObject).latex,
          r'\int_0^\infty e^{-x}\,dx = 1',
        );
        expect(
          (page.objectById('eq_1')! as EquationPageObject).fontSizePt,
          28.0,
        );

        final tapeUpdated = tape1.copyWith(
          colorArgb: 0xFF3B82F6,
          label: 'Integral result',
        );
        page.updateObjectUndoable(tapeUpdated);
        expect((page.objectById('tape_1')! as TapePageObject).colorArgb, 0xFF3B82F6);
        expect(
          (page.objectById('tape_1')! as TapePageObject).label,
          'Integral result',
        );

        // Undo both updates and redo them.
        canvas.undo();
        expect((page.objectById('tape_1')! as TapePageObject).colorArgb, 0xFFF59E0B);
        canvas.undo();
        expect((page.objectById('eq_1')! as EquationPageObject).latex, r'E = mc^2');

        canvas.redo();
        expect(
          (page.objectById('eq_1')! as EquationPageObject).latex,
          r'\int_0^\infty e^{-x}\,dx = 1',
        );
        canvas.redo();
        expect((page.objectById('tape_1')! as TapePageObject).colorArgb, 0xFF3B82F6);

        // 3. Toggle lock on both objects undoably & verify locked guard.
        page.toggleObjectLockUndoable('eq_1');
        page.toggleObjectLockUndoable('tape_1');
        expect(page.objectById('eq_1')!.isLocked, isTrue);
        expect(page.objectById('tape_1')!.isLocked, isTrue);

        // Locked objects cannot be removed without allowLocked: true.
        page.removeObjectUndoable('eq_1');
        page.removeObjectUndoable('tape_1');
        expect(page.objects, hasLength(2));

        // Undo lock toggles -> unlocked again; Redo -> locked; Undo -> unlocked.
        canvas.undo();
        expect(page.objectById('tape_1')!.isLocked, isFalse);
        canvas.undo();
        expect(page.objectById('eq_1')!.isLocked, isFalse);

        // 4. Remove both unlocked objects undoably and undo/redo cleanly.
        page.removeObjectUndoable('eq_1');
        page.removeObjectUndoable('tape_1');
        expect(page.objects, isEmpty);

        canvas.undo();
        expect(page.objectById('tape_1'), isA<TapePageObject>());
        canvas.undo();
        expect(page.objectById('eq_1'), isA<EquationPageObject>());

        canvas.redo();
        expect(page.objectById('eq_1'), isNull);
        canvas.redo();
        expect(page.objects, isEmpty);
      },
    );
  });

  group(
    'M14 — Study Tape Active Recall (Edit mode, Read-Only mode & Page Show/Hide All)',
    () {
      late Directory tempDir;
      late AppDirectories dirs;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('inknotes_m14_tape_');
        dirs = AppDirectories(overrideRootDir: tempDir);
      });

      tearDown(() async {
        await _deleteTempDirSafely(tempDir);
      });

      test(
        '3a. EditorPageSession manages hasStudyTapes, areAllStudyTapesRevealed, toggleStudyTapeRevealed, setAllStudyTapesRevealed & toggleAllStudyTapes',
        () {
          final page = EditorPageSession(
            id: 'tape_logic_page',
            initialObjects: const <PageObject>[
              EquationPageObject(
                id: 'eq_only',
                x: 20,
                y: 20,
                width: 120,
                height: 40,
                latex: 'a^2 + b^2 = c^2',
              ),
            ],
          );
          addTearDown(page.dispose);

          expect(page.hasStudyTapes, isFalse);
          expect(page.areAllStudyTapesRevealed, isFalse);

          // No-op when toggling missing or non-tape ID.
          final revBefore = page.sidecarRevision.value;
          page.toggleStudyTapeRevealed('eq_only');
          page.toggleStudyTapeRevealed('nonexistent');
          expect(page.sidecarRevision.value, revBefore);

          page.addObject(
            const TapePageObject(
              id: 't1',
              x: 40,
              y: 100,
              width: 160,
              height: 40,
              isRevealed: false,
            ),
          );
          page.addObject(
            const TapePageObject(
              id: 't2',
              x: 40,
              y: 170,
              width: 160,
              height: 40,
              isRevealed: false,
            ),
          );

          expect(page.hasStudyTapes, isTrue);
          expect(page.areAllStudyTapesRevealed, isFalse);

          // Toggle single tape -> mixed state, so areAllStudyTapesRevealed stays false.
          page.toggleStudyTapeRevealed('t1');
          expect((page.objectById('t1')! as TapePageObject).isRevealed, isTrue);
          expect((page.objectById('t2')! as TapePageObject).isRevealed, isFalse);
          expect(page.areAllStudyTapesRevealed, isFalse);

          // toggleAllStudyTapes reveals all when mixed/hidden.
          page.toggleAllStudyTapes();
          expect(page.areAllStudyTapesRevealed, isTrue);
          expect((page.objectById('t1')! as TapePageObject).isRevealed, isTrue);
          expect((page.objectById('t2')! as TapePageObject).isRevealed, isTrue);

          // toggleAllStudyTapes hides all when all are revealed.
          page.toggleAllStudyTapes();
          expect(page.areAllStudyTapesRevealed, isFalse);
          expect((page.objectById('t1')! as TapePageObject).isRevealed, isFalse);
          expect((page.objectById('t2')! as TapePageObject).isRevealed, isFalse);

          // Direct setAllStudyTapesRevealed(true / false) bumps revision only on actual change.
          final rev1 = page.sidecarRevision.value;
          page.setAllStudyTapesRevealed(true);
          expect(page.areAllStudyTapesRevealed, isTrue);
          expect(page.sidecarRevision.value, rev1 + 1);
          page.setAllStudyTapesRevealed(true);
          expect(page.sidecarRevision.value, rev1 + 1);

          page.setAllStudyTapesRevealed(false);
          expect(page.areAllStudyTapesRevealed, isFalse);
          expect(page.sidecarRevision.value, rev1 + 2);
        },
      );

      testWidgets(
        '3b. PageObjectsLayer taps on study_tape_tap_<id> flip isRevealed in BOTH Edit mode (interactive: true) and Read-Only mode (interactive: false)',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(1280, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          for (final interactive in const <bool>[true, false]) {
            final tapeId = interactive ? 'tape_edit' : 'tape_readonly';
            final page = EditorPageSession(
              id: 'page_interactive_$interactive',
              initialObjects: <PageObject>[
                TapePageObject(
                  id: tapeId,
                  x: 80.0,
                  y: 120.0,
                  width: 220.0,
                  height: 54.0,
                  isRevealed: false,
                ),
              ],
            );
            addTearDown(page.dispose);

            await tester.pumpWidget(
              _wrapApp(
                Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 595,
                      height: 842,
                      child: ValueListenableBuilder<int>(
                        valueListenable: page.sidecarRevision,
                        builder: (context, _, child) => PageObjectsLayer(
                          page: page,
                          selectedObjectId: null,
                          interactive: interactive,
                          resolveImageFile: (_) async => null,
                          onSelectObject: (_) {},
                          onUpdateObject: page.updateObject,
                          onDeleteObject: page.removeObject,
                          onToggleTape: (tape) =>
                              page.toggleStudyTapeRevealed(tape.id),
                        ),
                      ),
                    ),
                  ),
                ),
                dirs: dirs,
              ),
            );
            await tester.pumpAndSettle();

            final tapeFinder = find.byKey(ValueKey('study_tape_tap_$tapeId'));
            expect(
              tapeFinder,
              findsOneWidget,
              reason: 'Tape tap target must render when interactive=$interactive',
            );
            expect((page.objectById(tapeId)! as TapePageObject).isRevealed, isFalse);

            // First tap: false -> true
            await tester.tap(tapeFinder);
            await tester.pumpAndSettle();
            expect(
              (page.objectById(tapeId)! as TapePageObject).isRevealed,
              isTrue,
              reason: 'First tap must reveal tape when interactive=$interactive',
            );

            // Second tap: true -> false
            await tester.tap(tapeFinder);
            await tester.pumpAndSettle();
            expect(
              (page.objectById(tapeId)! as TapePageObject).isRevealed,
              isFalse,
              reason: 'Second tap must hide tape when interactive=$interactive',
            );
          }
        },
      );

      testWidgets(
        '3c. EditorToolbar shows page_toggle_all_tape_button when Study Tapes exist, toggles all tapes, and remains accessible in Read-Only mode',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(1440, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final notebook = NotebookEditorController(title: 'Study Deck');
          addTearDown(notebook.dispose);

          late WidgetRef capturedRef;
          await tester.pumpWidget(
            _wrapApp(
              Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  return Scaffold(
                    body: Align(
                      alignment: Alignment.topCenter,
                      child: EditorToolbar(
                        notebookController: notebook,
                        isThumbnailsOpen: false,
                        onToggleThumbnails: () {},
                        onImportPdf: () {},
                        onInsertImage: () {},
                        onEditCurrentPageTemplate: () {},
                        onExportCurrentPagePdf: () {},
                        onResetZoom: () {},
                        onInsertEquation: () {},
                      ),
                    ),
                  );
                },
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          final toggleAllFinder =
              find.byKey(const Key('page_toggle_all_tape_button'));
          expect(toggleAllFinder, findsNothing);

          // Add two hidden study tapes to the active page.
          final page = notebook.currentPage;
          page.addObject(
            const TapePageObject(
              id: 'tb_tape_1',
              x: 40,
              y: 100,
              width: 180,
              height: 44,
              isRevealed: false,
            ),
          );
          page.addObject(
            const TapePageObject(
              id: 'tb_tape_2',
              x: 40,
              y: 180,
              width: 180,
              height: 44,
              isRevealed: false,
            ),
          );
          await tester.pumpAndSettle();

          expect(toggleAllFinder, findsOneWidget);
          final l10n =
              AppLocalizations.of(tester.element(toggleAllFinder))!;
          expect(find.text(l10n.studyTapeShowAll), findsOneWidget);

          // Tap Show All -> both tapes revealed & button switches to Hide All.
          await tester.tap(toggleAllFinder);
          await tester.pumpAndSettle();
          expect(page.areAllStudyTapesRevealed, isTrue);
          expect(find.text(l10n.studyTapeHideAll), findsOneWidget);

          // Tap Hide All -> both tapes hidden again.
          await tester.tap(toggleAllFinder);
          await tester.pumpAndSettle();
          expect(page.areAllStudyTapesRevealed, isFalse);
          expect(find.text(l10n.studyTapeShowAll), findsOneWidget);

          // Enable Read-Only mode: Show/Hide All Study Tape pill remains active!
          capturedRef.read(editorToolProvider.notifier).setReadOnlyMode(true);
          await tester.pumpAndSettle();

          expect(toggleAllFinder, findsOneWidget);
          await tester.tap(toggleAllFinder);
          await tester.pumpAndSettle();
          expect(page.areAllStudyTapesRevealed, isTrue);
          expect(find.text(l10n.studyTapeHideAll), findsOneWidget);

          await tester.tap(toggleAllFinder);
          await tester.pumpAndSettle();
          expect(page.areAllStudyTapesRevealed, isFalse);
        },
      );
    },
  );

  group('M14 — Vector PDF Export (LaTeX Equations & Study Tape)', () {
    test(
      '4. Exporting a page with EquationPageObject + hidden & revealed TapePageObjects produces valid %PDF- bytes larger than a blank page',
      () async {
        const blankPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: [],
          objects: [],
        );

        const populatedPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: [],
          objects: <PageObject>[
            EquationPageObject(
              id: 'pdf_eq_quadratic',
              x: 48.0,
              y: 72.0,
              width: 320.0,
              height: 86.0,
              latex: r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
              colorArgb: 0xFF1A1D24,
              colorFollowsTheme: false,
              fontSizePt: 22.0,
            ),
            EquationPageObject(
              id: 'pdf_eq_series',
              x: 48.0,
              y: 190.0,
              width: 240.0,
              height: 68.0,
              latex: r'\sum_{i=1}^{n} \alpha_i',
              colorArgb: 0xFF1D4ED8,
              colorFollowsTheme: false,
              fontSizePt: 20.0,
            ),
            TapePageObject(
              id: 'pdf_tape_hidden',
              x: 48.0,
              y: 300.0,
              width: 220.0,
              height: 46.0,
              colorArgb: 0xFFF59E0B,
              isRevealed: false,
              label: 'Hidden answer',
            ),
            TapePageObject(
              id: 'pdf_tape_revealed',
              x: 48.0,
              y: 370.0,
              width: 220.0,
              height: 46.0,
              colorArgb: 0xFF10B981,
              isRevealed: true,
              label: 'Revealed answer',
            ),
          ],
        );

        const exporter = PdfExportService();
        final blankBytes = await exporter.buildPdfBytes(
          title: 'Blank Reference',
          pages: const <ExportablePageData>[blankPage],
        );
        final populatedBytes = await exporter.buildPdfBytes(
          title: 'M14 Equations & Study Tape',
          pages: const <ExportablePageData>[populatedPage],
        );

        expect(blankBytes, isNotEmpty);
        expect(populatedBytes, isNotEmpty);
        expect(String.fromCharCodes(populatedBytes.take(5)), '%PDF-');
        expect(populatedBytes.length, greaterThan(blankBytes.length));
      },
    );
  });

  group('M14 — UI, EquationEditorDialog STEM Chips & Shortcuts (Q / K)', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inknotes_m14_ui_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    testWidgets(
      '5a. EquationEditorDialog updates live preview, inserts STEM chips at cursor, and returns EquationEditorResult',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        EquationEditorResult? result;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showEquationEditorDialog(context);
                    },
                    child: const Text('Open Equation Dialog'),
                  ),
                ),
              ),
            ),
            dirs: dirs,
          ),
        );

        await tester.tap(find.text('Open Equation Dialog'));
        await tester.pumpAndSettle();

        final dialogFinder = find.byKey(const Key('equation_editor_dialog'));
        expect(dialogFinder, findsOneWidget);

        final l10n = AppLocalizations.of(tester.element(dialogFinder))!;
        final previewFinder = find.byKey(const Key('equation_live_preview'));
        final fieldFinder = find.byKey(const Key('equation_latex_field'));
        final confirmFinder = find.byKey(const Key('equation_confirm_button'));

        expect(previewFinder, findsOneWidget);
        expect(fieldFinder, findsOneWidget);
        expect(confirmFinder, findsOneWidget);

        // Initially empty -> empty preview message is shown.
        expect(
          find.descendant(
            of: previewFinder,
            matching: find.text(l10n.equationDialogPreviewEmpty),
          ),
          findsOneWidget,
        );

        // Typing LaTeX updates live preview (placeholder disappears & CustomPaint appears).
        await tester.enterText(fieldFinder, r'x^2 + 1');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: previewFinder,
            matching: find.text(l10n.equationDialogPreviewEmpty),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: previewFinder,
            matching: find.byType(CustomPaint),
          ),
          findsOneWidget,
        );

        // Clear and test STEM quick-insert chips at cursor position:
        // 1) frac inserts `\frac{}{}` with cursor inside first `{}` (offset 6).
        // 2) alpha inserts `\alpha ` at cursor offset 6 -> `\frac{\alpha }{}`.
        // 3) move cursor to end and tap sqrt -> appends `\sqrt{}`.
        await tester.enterText(fieldFinder, '');
        await tester.pumpAndSettle();

        final fracChip = find.byKey(const Key('equation_chip_frac'));
        final alphaChip = find.byKey(const Key('equation_chip_alpha'));
        final sqrtChip = find.byKey(const Key('equation_chip_sqrt'));
        expect(fracChip, findsOneWidget);
        expect(alphaChip, findsOneWidget);
        expect(sqrtChip, findsOneWidget);

        await tester.tap(fracChip);
        await tester.pumpAndSettle();
        final textField = tester.widget<TextField>(fieldFinder);
        final controller = textField.controller!;
        expect(controller.text, r'\frac{}{}');
        expect(controller.selection.baseOffset, 6);

        await tester.tap(alphaChip);
        await tester.pumpAndSettle();
        expect(controller.text, r'\frac{\alpha }{}');

        controller.selection =
            TextSelection.collapsed(offset: controller.text.length);
        await tester.pump();
        await tester.tap(sqrtChip);
        await tester.pumpAndSettle();
        expect(controller.text, r'\frac{\alpha }{}\sqrt{}');

        // Select 24 pt font size preset and confirm.
        final size24Finder = find.descendant(
          of: dialogFinder,
          matching: find.text('24 pt'),
        );
        expect(size24Finder, findsOneWidget);
        await tester.ensureVisible(size24Finder);
        await tester.pumpAndSettle();
        await tester.tap(size24Finder);
        await tester.pumpAndSettle();

        await tester.tap(confirmFinder);
        await tester.pumpAndSettle();

        expect(dialogFinder, findsNothing);
        expect(result, isNotNull);
        expect(result!.latex, r'\frac{\alpha }{}\sqrt{}');
        expect(result!.fontSizePt, closeTo(24.0, 1e-6));
        expect(result!.colorFollowsTheme, isTrue);
        expect(result!.colorArgb, 0xFF1A1D24);
      },
    );

    testWidgets(
      '5b. EditorKeyboardShortcutsHandler routes Q to onInsertEquation & K to EditorActiveMode.studyTape, blocks both in Read-Only mode, and suppresses both when EditableText has focus',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        var readOnly = false;
        var insertEquationCount = 0;
        final selectedModes = <EditorActiveMode>[];
        late BuildContext capturedContext;

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) {
                capturedContext = context;
                return Scaffold(
                  body: Center(
                    child: TextField(focusNode: focusNode),
                  ),
                );
              },
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final handler = EditorKeyboardShortcutsHandler(
          getContext: () => capturedContext,
          isMounted: () => true,
          isReadOnly: () => readOnly,
          onSelectPenSlot: (_) {},
          onSelectToolMode: selectedModes.add,
          onUndo: () {},
          onRedo: () {},
          onCopy: () {},
          onCut: () {},
          onPaste: () {},
          onDelete: () {},
          onEscape: () {},
          onPreviousPage: () {},
          onNextPage: () {},
          onToggleSearch: () {},
          onGoToPage: () {},
          onZoomIn: () {},
          onZoomOut: () {},
          onZoomReset: () {},
          onToggleZenMode: () {},
          onShowShortcutsHelp: () {},
          onInsertEquation: () => insertEquationCount++,
          isControlPressed: () => false,
          isMetaPressed: () => false,
          isShiftPressed: () => false,
          isAltPressed: () => false,
        );

        const keyQEvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyQ,
          logicalKey: LogicalKeyboardKey.keyQ,
          timeStamp: Duration.zero,
        );
        const keyKEvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyK,
          logicalKey: LogicalKeyboardKey.keyK,
          timeStamp: Duration.zero,
        );

        // Normal editor state -> Q triggers onInsertEquation, K selects studyTape.
        expect(handler.handleKeyEvent(keyQEvent), isTrue);
        expect(insertEquationCount, 1);

        expect(handler.handleKeyEvent(keyKEvent), isTrue);
        expect(selectedModes, <EditorActiveMode>[EditorActiveMode.studyTape]);

        // Read-Only mode -> both Q and K are blocked.
        readOnly = true;
        expect(handler.handleKeyEvent(keyQEvent), isFalse);
        expect(handler.handleKeyEvent(keyKEvent), isFalse);
        expect(insertEquationCount, 1);
        expect(selectedModes, hasLength(1));
        readOnly = false;

        // With EditableText (TextField) focused -> both Q and K are strictly suppressed.
        focusNode.requestFocus();
        await tester.pump();
        expect(handler.handleKeyEvent(keyQEvent), isFalse);
        expect(handler.handleKeyEvent(keyKEvent), isFalse);
        expect(insertEquationCount, 1);
        expect(selectedModes, hasLength(1));
      },
    );

    testWidgets(
      '5c. ShortcutsHelpDialog displays Q (Insert LaTeX equation) and K (Study Tape tool)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(
              body: Center(child: ShortcutsHelpDialog()),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final dialogFinder = find.byType(ShortcutsHelpDialog);
        expect(dialogFinder, findsOneWidget);

        final l10n = AppLocalizations.of(tester.element(dialogFinder))!;
        expect(find.text(l10n.shortcutEquation), findsOneWidget);
        expect(find.text(l10n.shortcutStudyTape), findsOneWidget);
        expect(
          find.descendant(of: dialogFinder, matching: find.text('Q')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialogFinder, matching: find.text('K')),
          findsOneWidget,
        );
      },
    );
  });
}
