// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/latex/latex_parser.dart';
import 'package:ink_notes/features/editor/domain/latex/latex_plain_text.dart';
import 'package:ink_notes/features/editor/domain/latex/latex_scanner.dart';
import 'package:ink_notes/features/editor/domain/latex/latex_symbols.dart';
import 'package:ink_notes/features/editor/domain/latex_engine.dart';

void main() {
  group('LatexSymbols — registries & classifiers', () {
    test(
      'lowercaseGreekCommands and operatorCommands are subsets of symbolMap',
      () {
        for (final cmd in LatexSymbols.lowercaseGreekCommands) {
          expect(
            LatexSymbols.symbolMap.containsKey(cmd),
            isTrue,
            reason: 'Missing lowercase Greek command "$cmd" in symbolMap',
          );
        }
        for (final cmd in LatexSymbols.operatorCommands) {
          expect(
            LatexSymbols.symbolMap.containsKey(cmd),
            isTrue,
            reason: 'Missing operator command "$cmd" in symbolMap',
          );
        }
      },
    );

    test(
      'resolveSymbolCommand sets math italic and operator flags accurately',
      () {
        final alpha = LatexSymbols.resolveSymbolCommand('alpha');
        expect(alpha, const LatexTextNode('α', isMathItalic: true));

        final omegaUpper = LatexSymbols.resolveSymbolCommand('Omega');
        expect(omegaUpper, const LatexTextNode('Ω'));

        final sum = LatexSymbols.resolveSymbolCommand('sum');
        expect(sum, const LatexTextNode('∑', isOperator: true));

        final infty = LatexSymbols.resolveSymbolCommand('infty');
        expect(infty, const LatexTextNode('∞'));

        expect(LatexSymbols.resolveSymbolCommand('doesNotExist'), isNull);
      },
    );

    test('resolveSingleCharCommand maps spacing, escaped punctuation, and fallback', () {
      expect(
        LatexSymbols.resolveSingleCharCommand(','),
        const LatexSpaceNode(0.167),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand(':'),
        const LatexSpaceNode(0.222),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand(';'),
        const LatexSpaceNode(0.278),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand(' '),
        const LatexSpaceNode(0.333),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand('!'),
        const LatexSpaceNode(0.0),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand(r'\'),
        const LatexSpaceNode(0.5),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand('|'),
        const LatexTextNode('∥'),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand('{'),
        const LatexTextNode('{'),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand('%'),
        const LatexTextNode('%'),
      );
      expect(
        LatexSymbols.resolveSingleCharCommand('?'),
        const LatexTextNode(r'\?'),
      );
    });

    test('supportsStackedLimits distinguishes large ops, limit functions, and others', () {
      for (final op in LatexSymbols.largeOperatorChars) {
        expect(
          LatexSymbols.supportsStackedLimits(
            LatexTextNode(op, isOperator: true),
          ),
          isTrue,
        );
        // Same glyph without operator flag should not stack.
        expect(LatexSymbols.supportsStackedLimits(LatexTextNode(op)), isFalse);
      }
      for (final fn in LatexSymbols.limitFunctionNames) {
        expect(
          LatexSymbols.supportsStackedLimits(
            LatexTextNode(fn, isFunction: true),
          ),
          isTrue,
        );
      }
      expect(
        LatexSymbols.supportsStackedLimits(
          const LatexTextNode('sin', isFunction: true),
        ),
        isFalse,
      );
      expect(
        LatexSymbols.supportsStackedLimits(const LatexGroupNode(<LatexNode>[])),
        isFalse,
      );
    });

    test('matrixKindForEnvironment and mapBlackboardBold handle known and unknown entries', () {
      expect(
        LatexSymbols.matrixKindForEnvironment('matrix'),
        LatexMatrixKind.plain,
      );
      expect(
        LatexSymbols.matrixKindForEnvironment('pmatrix'),
        LatexMatrixKind.parens,
      );
      expect(
        LatexSymbols.matrixKindForEnvironment('bmatrix'),
        LatexMatrixKind.brackets,
      );
      expect(
        LatexSymbols.matrixKindForEnvironment('vmatrix'),
        LatexMatrixKind.pipes,
      );
      expect(
        LatexSymbols.matrixKindForEnvironment('cases'),
        LatexMatrixKind.cases,
      );
      expect(LatexSymbols.matrixKindForEnvironment('align'), isNull);

      expect(LatexSymbols.mapBlackboardBold('RNZ'), 'ℝℕℤ');
      expect(LatexSymbols.mapBlackboardBold('R+K'), 'ℝ+K');
    });
  });

  group('LatexScanner — lexical scanning & lookahead', () {
    test('lookingAtCommand respects alphabetic command boundaries', () {
      final scanner = LatexScanner(r'\rightarrow \right)');
      expect(scanner.lookingAtCommand('right'), isFalse);
      expect(scanner.lookingAtCommand('rightarrow'), isTrue);

      scanner.advance(12); // now at `\right)`
      expect(scanner.lookingAtCommand('right'), isTrue);
      expect(scanner.lookingAtCommand('rightarrow'), isFalse);
    });

    test('readNumber handles integers, decimals, and trailing period', () {
      final intScanner = LatexScanner('42+x');
      expect(intScanner.readNumber(), '42');
      expect(intScanner.peekChar, '+');

      final decScanner = LatexScanner('3.1415 ');
      expect(decScanner.readNumber(), '3.1415');
      expect(decScanner.peekChar, ' ');

      final trailingDot = LatexScanner('5.x');
      expect(trailingDot.readNumber(), '5');
      expect(trailingDot.peekChar, '.');
    });

    test(
      'readDelimiter parses literal, invisible, escaped, and named delimiters',
      () {
        final s1 = LatexScanner(r' . \{ \| \langle \rVert \backslash \unknown');
        expect(s1.readDelimiter(), '');
        expect(s1.readDelimiter(), '{');
        expect(s1.readDelimiter(), '∥');
        expect(s1.readDelimiter(), '⟨');
        expect(s1.readDelimiter(), '∥');
        expect(s1.readDelimiter(), r'\');

        final posBeforeUnknown = s1.pos;
        expect(s1.readDelimiter(), isNull);
        // Skip whitespace occurred before rejecting `\unknown`, cursor sits at `\`.
        expect(s1.pos, greaterThan(posBeforeUnknown));
        expect(s1.peekChar, r'\');
      },
    );

    test('readTextCommandBody preserves whitespace, nested braces, and escaped chars', () {
      final braced = LatexScanner(r' {a \{b\} \% \_ \& \$ \#\ x\\y}');
      expect(braced.readTextCommandBody(), r'a {b} % _ & $ # x y');

      final nested = LatexScanner('{foo {bar} baz}');
      expect(nested.readTextCommandBody(), 'foo {bar} baz');

      final unbraced = LatexScanner(' x+y');
      expect(unbraced.readTextCommandBody(), 'x');
      expect(unbraced.peekChar, '+');

      final unclosed = LatexScanner('{hello');
      expect(unclosed.readTextCommandBody(), 'hello');
      expect(unclosed.isAtEnd, isTrue);
    });

    test(
      'readBlackboardBoldRaw respects matrix boundaries and trims braced input',
      () {
        final insideMatrix = LatexScanner(' & b');
        expect(
          insideMatrix.readBlackboardBoldRaw(inMatrixEnvironment: true),
          isEmpty,
        );
        expect(insideMatrix.peekChar, '&');

        final braced = LatexScanner(' { R } ');
        expect(braced.readBlackboardBoldRaw(inMatrixEnvironment: false), 'R');
      },
    );

    test('readBracedEnvName and peekEndCommand handle valid, unbraced, and unclosed forms', () {
      final unbraced = LatexScanner('  x');
      final resUnbraced = unbraced.readBracedEnvName();
      expect(resUnbraced.name, isNull);
      expect(resUnbraced.closed, isFalse);
      expect(unbraced.pos, 0);

      final unclosed = LatexScanner(' {pmatrix');
      final resUnclosed = unclosed.readBracedEnvName();
      expect(resUnclosed.name, 'pmatrix');
      expect(resUnclosed.closed, isFalse);

      final endPeek = LatexScanner(r'\end { bmatrix } rest');
      final peeked = endPeek.peekEndCommand();
      expect(peeked.name, 'bmatrix');
      expect(endPeek.pos, 0); // non-destructive
      expect(r'\end { bmatrix } rest'.substring(peeked.endPos), ' rest');
    });
  });

  group('LatexParser & LatexCommandParser — structural edge cases', () {
    test('handles bare leading scripts, double scripts, and single-char LaTeX argument rule', () {
      // Isotope notation: ^{14}C
      final isotope = LatexParser('^{14}C').parseRoot();
      expect(isotope.children, hasLength(2));
      final leadingSup = isotope.children[0] as LatexScriptNode;
      expect(leadingSup.base, const LatexTextNode(''));
      expect(leadingSup.superscript, const LatexTextNode('14'));
      expect(isotope.children[1], const LatexTextNode('C', isMathItalic: true));

      // Standard LaTeX single-char argument rule: x_12 -> (x_1) followed by 2
      final x12 = LatexParser('x_12').parseRoot();
      expect(x12.children, hasLength(2));
      final script = x12.children[0] as LatexScriptNode;
      expect(script.subscript, const LatexTextNode('1'));
      expect(x12.children[1], const LatexTextNode('2'));

      // Double superscript wraps cleanly: x^2^3 -> (x^2)^3
      final doubleSup = LatexParser('x^2^3').parseRoot();
      final outer = doubleSup.children.single as LatexScriptNode;
      expect(outer.superscript, const LatexTextNode('3'));
      expect(outer.base, isA<LatexScriptNode>());
      expect(
        (outer.base as LatexScriptNode).superscript,
        const LatexTextNode('2'),
      );

      // Double subscript wraps cleanly: x_a_b -> (x_a)_b
      final doubleSub = LatexParser('x_a_b').parseRoot();
      final outerSub = doubleSub.children.single as LatexScriptNode;
      expect(outerSub.subscript, const LatexTextNode('b', isMathItalic: true));
      expect(outerSub.base, isA<LatexScriptNode>());
    });

    test('parses invisible delimiters, operatorname, and unclosed \\left inside matrices', () {
      final evalAt = LatexEngine.parse(r'\left.\frac{dy}{dx}\right|_0');
      final scripted = evalAt.children.single as LatexScriptNode;
      final delim = scripted.base as LatexDelimitedNode;
      expect(delim.left, '');
      expect(delim.right, '|');
      expect(delim.body, isA<LatexFractionNode>());
      expect(scripted.subscript, const LatexTextNode('0'));

      final opName = LatexEngine.parse(r'\operatorname{sgn}(x)');
      final fnNode = opName.children.first as LatexTextNode;
      expect(fnNode.text, 'sgn');
      expect(fnNode.isFunction, isTrue);
      expect(fnNode.isMathItalic, isFalse);

      // Unclosed \left inside a matrix cell must not swallow the next cell.
      final matrix =
          LatexEngine.parse(r'\begin{pmatrix} \left( a & b \end{pmatrix}')
                  .children
                  .single
              as LatexMatrixNode;
      expect(matrix.rows, hasLength(1));
      expect(matrix.rows.single, hasLength(2));
      expect(matrix.rows.single[0], isA<LatexDelimitedNode>());
      expect(
        matrix.rows.single[1],
        const LatexTextNode('b', isMathItalic: true),
      );
    });

    test('guards recursion depth without throwing on deeply nested groups', () {
      final open = List<String>.filled(LatexParser.maxDepth + 20, '{').join();
      final close = List<String>.filled(LatexParser.maxDepth + 20, '}').join();
      expect(() => LatexParser('${open}x$close').parseRoot(), returnsNormally);
    });
  });

  group('LatexPlainTextFormatter — pure AST formatting', () {
    test(
      'formats unary vs binary signs, nested fractions, and scripted functions',
      () {
        expect(LatexEngine.toPlainText('-x + (-y) - 3'), '-x + (-y) - 3');
        expect(
          LatexEngine.toPlainText(r'\frac{\frac{a}{b}}{c+d}'),
          '(a/b)/(c + d)',
        );
        expect(LatexEngine.toPlainText(r'\sin^2 x'), 'sin^2 x');
        expect(LatexEngine.toPlainText(r'\sin^2(x)'), 'sin^2(x)');

        // Direct pure-AST call without parsing
        const emptyAccent = LatexAccentNode(
          kind: LatexAccentKind.vec,
          body: LatexTextNode(''),
        );
        expect(LatexPlainTextFormatter.format(emptyAccent), 'vec');

        const spaces = LatexGroupNode(<LatexNode>[
          LatexTextNode('a', isMathItalic: true),
          LatexSpaceNode(0.5),
          LatexSpaceNode(1.0),
          LatexTextNode('b', isMathItalic: true),
        ]);
        expect(LatexPlainTextFormatter.format(spaces), 'a b');
      },
    );
  });
}
