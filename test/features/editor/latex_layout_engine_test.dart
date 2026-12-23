// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/latex_engine.dart';
import 'package:ink_notes/features/editor/domain/latex_layout/latex_layout_engine.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_latex_renderer.dart';
import 'package:pdf/pdf.dart';

/// Recorded call to [_DeterministicGlyphMeasurer.measureText].
final class _MeasuredCall {
  const _MeasuredCall({
    required this.text,
    required this.fontSize,
    required this.isStackedLimitBase,
  });

  final String text;
  final double fontSize;
  final bool isStackedLimitBase;
}

/// Pure-Dart deterministic fake [LatexGlyphMeasurer] for unit testing layout
/// geometry independently of platform fonts (DirectWrite / FreeType / PDF).
final class _DeterministicGlyphMeasurer implements LatexGlyphMeasurer {
  static const double _charWidthRatio = 0.55;
  static const double _ascentRatio = 0.72;
  static const double _descentRatio = 0.22;

  final List<_MeasuredCall> calls = <_MeasuredCall>[];

  @override
  LatexMeasuredGlyph measureText(
    LatexTextNode node, {
    required double fontSize,
    bool isStackedLimitBase = false,
  }) {
    calls.add(
      _MeasuredCall(
        text: node.text,
        fontSize: fontSize,
        isStackedLimitBase: isStackedLimitBase,
      ),
    );
    final runeCount = node.text.runes.length;
    return LatexMeasuredGlyph(
      width: runeCount * fontSize * _charWidthRatio,
      ascent: fontSize * _ascentRatio,
      descent: fontSize * _descentRatio,
      payload: 'glyph:${node.text}@$fontSize',
    );
  }
}

void main() {
  const fontSize = 20.0;

  group('LatexLayoutEngine — primitives, spacing & baseline invariants', () {
    test(
      'empty groups, empty text, and explicit space nodes use default metrics',
      () {
        final measurer = _DeterministicGlyphMeasurer();

        final emptyGroup = LatexLayoutEngine.layout(
          const LatexGroupNode(<LatexNode>[]),
          fontSize: fontSize,
          measurer: measurer,
        );
        expect(emptyGroup, isA<LatexSpaceBox>());
        expect(emptyGroup.width, 0.0);
        expect(emptyGroup.ascent, closeTo(fontSize * 0.72, 1e-9));
        expect(emptyGroup.descent, closeTo(fontSize * 0.22, 1e-9));
        expect(emptyGroup.height, closeTo(fontSize * 0.94, 1e-9));
        expect(measurer.calls, isEmpty);

        final emptyText = LatexLayoutEngine.layout(
          const LatexTextNode(''),
          fontSize: fontSize,
          measurer: measurer,
        );
        expect(emptyText, isA<LatexSpaceBox>());
        expect(emptyText.width, 0.0);

        final quad = LatexLayoutEngine.layout(
          const LatexSpaceNode(1.0),
          fontSize: fontSize,
          measurer: measurer,
        );
        expect(quad, isA<LatexSpaceBox>());
        expect(quad.width, closeTo(fontSize, 1e-9));

        final negativeSpace = LatexLayoutEngine.layout(
          const LatexSpaceNode(-0.5),
          fontSize: fontSize,
          measurer: measurer,
        );
        expect(negativeSpace.width, 0.0);
      },
    );

    test('applies math spacing padding for unary signs, binary ops, punctuation, functions, and italic variables', () {
      final measurer = _DeterministicGlyphMeasurer();
      final ast = LatexEngine.parse(r'-x + \sin(y)');
      final group = LatexLayoutEngine.layout(
        ast,
        fontSize: fontSize,
        measurer: measurer,
      ) as LatexGroupBox;

      final textBoxes = group.children.whereType<LatexTextBox>().toList();

      // Leading unary minus sits tight against operand: 0.04 / 0.06
      final unaryMinus = textBoxes.first;
      expect(unaryMinus.text, '-');
      expect(unaryMinus.leftPad, closeTo(fontSize * 0.04, 1e-9));
      expect(unaryMinus.rightPad, closeTo(fontSize * 0.06, 1e-9));

      // Italic variable 'x' gets subtle 0.04 right italic correction.
      final xBox = textBoxes[1];
      expect(xBox.text, 'x');
      expect(xBox.isMathItalic, isTrue);
      expect(xBox.leftPad, 0.0);
      expect(xBox.rightPad, closeTo(fontSize * 0.04, 1e-9));
      expect(xBox.width, closeTo(xBox.contentWidth + fontSize * 0.04, 1e-9));

      // Binary '+' gets symmetric 0.18 / 0.18 padding.
      final plusBox = textBoxes[2];
      expect(plusBox.text, '+');
      expect(plusBox.leftPad, closeTo(fontSize * 0.18, 1e-9));
      expect(plusBox.rightPad, closeTo(fontSize * 0.18, 1e-9));

      // Function '\sin' after operator is treated as leading (leftPad == 0).
      final sinBox = textBoxes.firstWhere((b) => b.text == 'sin');
      expect(sinBox.isFunction, isTrue);
      expect(sinBox.leftPad, 0.0);
      expect(sinBox.rightPad, closeTo(fontSize * 0.14, 1e-9));

      // Non-leading function, punctuation, postfix, and Unicode minus operators.
      final nonLeadingSin = LatexLayoutMetrics.textPadding(
        const LatexTextNode('sin', isFunction: true),
        fontSize: fontSize,
        isLeadingInGroup: false,
      );
      expect(nonLeadingSin.$1, closeTo(fontSize * 0.06, 1e-9));
      expect(nonLeadingSin.$2, closeTo(fontSize * 0.14, 1e-9));

      final commaPad = LatexLayoutMetrics.textPadding(
        const LatexTextNode(',', isOperator: true),
        fontSize: fontSize,
        isLeadingInGroup: false,
      );
      expect(commaPad.$1, 0.0);
      expect(commaPad.$2, closeTo(fontSize * 0.16, 1e-9));

      final bangPad = LatexLayoutMetrics.textPadding(
        const LatexTextNode('!', isOperator: true),
        fontSize: fontSize,
        isLeadingInGroup: false,
      );
      expect(bangPad.$1, 0.0);
      expect(bangPad.$2, closeTo(fontSize * 0.06, 1e-9));

      final unicodeUnaryMinus = LatexLayoutMetrics.textPadding(
        const LatexTextNode('−', isOperator: true),
        fontSize: fontSize,
        isLeadingInGroup: true,
      );
      expect(unicodeUnaryMinus.$1, closeTo(fontSize * 0.04, 1e-9));
      expect(unicodeUnaryMinus.$2, closeTo(fontSize * 0.06, 1e-9));
    });
  });

  group('LatexLayoutEngine — fractions, radicals, and scripts', () {
    test('lays out fractions symmetrically around mathAxis with scaled children', () {
      final measurer = _DeterministicGlyphMeasurer();
      final ast = LatexEngine.parse(r'\frac{a + b}{c}');
      final group = LatexLayoutEngine.layout(
        ast,
        fontSize: fontSize,
        measurer: measurer,
      ) as LatexGroupBox;
      final frac = group.children.single as LatexFractionBox;

      final expectedChildSize = math.max(6.0, fontSize * 0.82);
      expect(
        measurer.calls.every((c) => c.fontSize == expectedChildSize),
        isTrue,
      );

      expect(frac.mathAxis, closeTo(fontSize * 0.30, 1e-9));
      expect(frac.barThickness, closeTo(math.max(1.0, fontSize * 0.06), 1e-9));
      expect(
        frac.barWidth,
        closeTo(
          math.max(frac.numerator.width, frac.denominator.width) +
              fontSize * 0.28,
          1e-9,
        ),
      );
      expect(frac.width, closeTo(frac.barWidth + frac.outerPad * 2.0, 1e-9));

      // Numerator sits strictly above bar; denominator sits strictly below bar.
      final numBottomAboveBaseline = frac.numShiftUp - frac.numerator.descent;
      final denTopAboveBaseline =
          -(frac.denShiftDown - frac.denominator.ascent);
      expect(numBottomAboveBaseline, greaterThan(frac.mathAxis));
      expect(denTopAboveBaseline, lessThan(frac.mathAxis));
      expect(
        frac.ascent,
        closeTo(frac.numShiftUp + frac.numerator.ascent, 1e-9),
      );
      expect(
        frac.descent,
        closeTo(
          math.max(
            fontSize * 0.22,
            frac.denShiftDown + frac.denominator.descent,
          ),
          1e-9,
        ),
      );
    });

    test('lays out square roots and nth-roots with overbar, hook, and wide index offset', () {
      final measurer = _DeterministicGlyphMeasurer();

      final sqrtGroup = LatexLayoutEngine.layout(
        LatexEngine.parse(r'\sqrt{x^2 + 1}'),
        fontSize: fontSize,
        measurer: measurer,
      ) as LatexGroupBox;
      final sqrtBox = sqrtGroup.children.single as LatexSqrtBox;
      expect(sqrtBox.index, isNull);
      expect(sqrtBox.indexExtraLeft, 0.0);
      expect(sqrtBox.ascent, greaterThan(sqrtBox.radicand.ascent));
      expect(
        sqrtBox.width,
        greaterThan(sqrtBox.radicand.width + sqrtBox.radicalW),
      );

      // Wide index pushes radical right via indexExtraLeft and preserves ascent.
      final nthGroup = LatexLayoutEngine.layout(
        LatexEngine.parse(r'\sqrt[n+1]{x}'),
        fontSize: fontSize,
        measurer: measurer,
      ) as LatexGroupBox;
      final nthBox = nthGroup.children.single as LatexSqrtBox;
      expect(nthBox.index, isNotNull);
      expect(nthBox.indexExtraLeft, greaterThan(0.0));
      expect(nthBox.indexBaselineAbove, greaterThan(0.0));
      expect(
        nthBox.ascent,
        greaterThanOrEqualTo(nthBox.indexBaselineAbove + nthBox.index!.ascent),
      );
      expect(
        nthBox.width,
        closeTo(
          nthBox.indexExtraLeft +
              nthBox.radicalW +
              nthBox.innerLeftPad +
              nthBox.radicand.width +
              nthBox.rightPad,
          1e-9,
        ),
      );
    });

    test('inline scripts prevent vertical overlap between simultaneous superscript and subscript', () {
      final measurer = _DeterministicGlyphMeasurer();
      final ast = LatexEngine.parse(r'x_{\frac{a}{b}}^{\frac{c}{d}}');
      final group = LatexLayoutEngine.layout(
        ast,
        fontSize: fontSize,
        measurer: measurer,
      ) as LatexGroupBox;
      final script = group.children.single as LatexScriptBox;

      expect(script.superscript, isNotNull);
      expect(script.subscript, isNotNull);

      // Verify vertical clearance >= minSep (0.10 * fontSize)
      final supBottom = script.supShift - script.superscript!.descent;
      final subTop = -script.subShift + script.subscript!.ascent;
      expect(supBottom - subTop, greaterThanOrEqualTo(fontSize * 0.10 - 1e-9));
      expect(
        script.ascent,
        closeTo(script.supShift + script.superscript!.ascent, 1e-9),
      );
      expect(
        script.descent,
        closeTo(script.subShift + script.subscript!.descent, 1e-9),
      );
    });

    test('stacked limits scale large operators 1.38x, center on mathAxis, and honor \\nolimits', () {
      final sumMeasurer = _DeterministicGlyphMeasurer();
      final sumGroup = LatexLayoutEngine.layout(
        LatexEngine.parse(r'\sum_{i=1}^{n}'),
        fontSize: fontSize,
        measurer: sumMeasurer,
      ) as LatexGroupBox;
      final stackedSum = sumGroup.children.single as LatexStackedScriptBox;

      // Base ∑ measured at 1.38x with isStackedLimitBase=true and zero padding.
      final sumCall = sumMeasurer.calls.firstWhere((c) => c.text == '∑');
      expect(sumCall.fontSize, closeTo(fontSize * 1.38, 1e-9));
      expect(sumCall.isStackedLimitBase, isTrue);
      final sumBase = stackedSum.base as LatexTextBox;
      expect(sumBase.leftPad, 0.0);
      expect(sumBase.rightPad, 0.0);
      expect(stackedSum.baseDrop, isNot(0.0));
      expect(
        stackedSum.ascent,
        closeTo(stackedSum.supShift + stackedSum.superscript!.ascent, 1e-9),
      );
      expect(
        stackedSum.descent,
        closeTo(stackedSum.subShift + stackedSum.subscript!.descent, 1e-9),
      );

      // Limit function '\lim' stays at 1.0x with baseDrop == 0.0.
      final limMeasurer = _DeterministicGlyphMeasurer();
      final limGroup = LatexLayoutEngine.layout(
        LatexEngine.parse(r'\lim_{x \to 0}'),
        fontSize: fontSize,
        measurer: limMeasurer,
      ) as LatexGroupBox;
      final stackedLim = limGroup.children.single as LatexStackedScriptBox;
      final limCall = limMeasurer.calls.firstWhere((c) => c.text == 'lim');
      expect(limCall.fontSize, closeTo(fontSize, 1e-9));
      expect(limCall.isStackedLimitBase, isFalse);
      expect(stackedLim.baseDrop, 0.0);

      // Explicit \nolimits yields an inline LatexScriptBox.
      final noLimGroup = LatexLayoutEngine.layout(
        LatexEngine.parse(r'\sum\nolimits_{i=1}^{n}'),
        fontSize: fontSize,
        measurer: _DeterministicGlyphMeasurer(),
      ) as LatexGroupBox;
      expect(noLimGroup.children.single, isA<LatexScriptBox>());
    });
  });

  group('LatexLayoutEngine — matrices, binomials, delimiters, and accents', () {
    test('lays out matrices, cases, and empty matrices with height-matched delimiters', () {
      final measurer = _DeterministicGlyphMeasurer();

      final pmat =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(
                  r'\begin{pmatrix} a & b + c \\ d & e \end{pmatrix}',
                ),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexMatrixBox;
      expect(pmat.rows, hasLength(2));
      expect(pmat.colWidths, hasLength(2));
      expect(pmat.colWidths[1], greaterThan(pmat.colWidths[0]));
      expect(pmat.leftW, greaterThan(0.0));
      expect(pmat.rightW, greaterThan(0.0));
      expect(pmat.isCases, isFalse);
      expect(pmat.colGap, closeTo(fontSize * 0.65, 1e-9));

      final casesBox =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(
                  r'\begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}',
                ),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexMatrixBox;
      expect(casesBox.isCases, isTrue);
      expect(casesBox.leftDelimiter, '{');
      expect(casesBox.rightDelimiter, '');
      expect(casesBox.leftW, greaterThan(0.0));
      expect(casesBox.rightW, 0.0);
      expect(casesBox.colGap, closeTo(fontSize * 0.90, 1e-9));

      final emptyPmat =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(r'\begin{pmatrix}\end{pmatrix}'),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexMatrixBox;
      expect(emptyPmat.rows, isEmpty);
      expect(emptyPmat.width, greaterThan(0.0));
      expect(emptyPmat.height, greaterThan(0.0));
    });

    test('lays out binomials symmetrically around mathAxis and scales stretchy delimiters', () {
      final measurer = _DeterministicGlyphMeasurer();

      final binom =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(r'\binom{n + 1}{k}'),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexBinomBox;
      expect(binom.leftW, greaterThan(0.0));
      expect(binom.rightW, closeTo(binom.leftW, 1e-9));
      expect(binom.innerW, greaterThanOrEqualTo(binom.top.width));
      expect(binom.ascent, closeTo(binom.topExtent, 1e-9));
      expect(binom.descent, closeTo(binom.bottomExtent, 1e-9));

      // Stretchy delimiters grow with taller inner body (fraction vs plain x).
      final shortDelim =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(r'\left( x \right)'),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexDelimitedBox;
      final tallDelim =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(r'\left( \frac{a}{b} \right)'),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexDelimitedBox;
      expect(tallDelim.height, greaterThan(shortDelim.height));
      expect(tallDelim.leftW, greaterThan(shortDelim.leftW));

      // Invisible left delimiter (\left.) reserves zero width and zero gap.
      final evalDelim =
          (LatexLayoutEngine.layout(
                LatexEngine.parse(r'\left. \frac{dy}{dx} \right|'),
                fontSize: fontSize,
                measurer: measurer,
              ) as LatexGroupBox).children.single
              as LatexDelimitedBox;
      expect(evalDelim.leftW, 0.0);
      expect(evalDelim.leftGap, 0.0);
      expect(evalDelim.rightW, greaterThan(0.0));
      expect(evalDelim.rightGap, greaterThan(0.0));
    });

    test('lays out all 7 mathematical accent variants above body ascent', () {
      final measurer = _DeterministicGlyphMeasurer();
      const commands = <(String, LatexAccentKind)>[
        (r'\vec{E}', LatexAccentKind.vec),
        (r'\hat{u}', LatexAccentKind.hat),
        (r'\overline{AB}', LatexAccentKind.overline),
        (r'\bar{x}', LatexAccentKind.bar),
        (r'\dot{q}', LatexAccentKind.dot),
        (r'\ddot{q}', LatexAccentKind.ddot),
        (r'\tilde{\psi}', LatexAccentKind.tilde),
      ];

      for (final (src, expectedKind) in commands) {
        final box =
            (LatexLayoutEngine.layout(
                  LatexEngine.parse(src),
                  fontSize: fontSize,
                  measurer: measurer,
                ) as LatexGroupBox).children.single
                as LatexAccentBox;
        expect(box.kind, expectedKind);
        expect(box.width, greaterThanOrEqualTo(fontSize * 0.45));
        expect(
          box.ascent,
          closeTo(
            box.body.ascent +
                box.accentGap +
                box.accentHeight +
                fontSize * 0.04,
            1e-9,
          ),
        );
        expect(box.descent, closeTo(box.body.descent, 1e-9));
      }
    });
  });

  group('Canvas & PDF backend structural parity', () {
    test('PdfLatexRenderer delegates to shared LatexLayoutEngine for all STEM constructs', () {
      final pdfDoc = PdfDocument();
      final romanFont = PdfFont.times(pdfDoc);
      final italicFont = PdfFont.timesItalic(pdfDoc);

      const equations = <String>[
        r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
        r'\sum_{i=1}^{n} \binom{n}{i} x^i',
        r'\int_{-\infty}^{\infty} e^{-\alpha x^2}\,dx = \sqrt{\frac{\pi}{\alpha}}',
        r'\nabla \times \vec{E} = -\frac{\partial \vec{B}}{\partial t}',
        r'f(x) = \begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}',
        r'\left\| \begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix} \right\|',
      ];

      final fakeMeasurer = _DeterministicGlyphMeasurer();
      for (final src in equations) {
        final ast = LatexEngine.parse(src);
        final pdfBox = PdfLatexRenderer.layout(
          ast,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
        );
        final pureBox = LatexLayoutEngine.layout(
          ast,
          fontSize: fontSize,
          measurer: fakeMeasurer,
        );

        expect(pdfBox.width, greaterThan(0.0), reason: 'Zero width for $src');
        expect(pdfBox.height, greaterThan(0.0), reason: 'Zero height for $src');
        expect(pdfBox.width.isFinite, isTrue);
        expect(pdfBox.ascent.isFinite, isTrue);
        expect(pdfBox.descent.isFinite, isTrue);

        // Both backends produce the exact same box-tree topology from
        // LatexLayoutEngine.
        expect(
          _boxTopology(pdfBox.layoutBox),
          equals(_boxTopology(pureBox)),
          reason: 'Topology mismatch for $src',
        );
      }

      // Sanitizer helper remains publicly accessible on PdfLatexRenderer.
      expect(
        PdfLatexRenderer.sanitizeWinAnsi('α + β − γ'),
        'alpha + beta - gamma',
      );
    });
  });
}

/// Captures the recursive runtime type structure of a [LatexLayoutBox] tree.
String _boxTopology(LatexLayoutBox box) => switch (box) {
  LatexSpaceBox() => 'Space',
  LatexTextBox() => 'Text',
  LatexGroupBox(:final children) =>
    'Group(${children.map(_boxTopology).join(',')})',
  LatexFractionBox(:final numerator, :final denominator) =>
    'Frac(${_boxTopology(numerator)},${_boxTopology(denominator)})',
  LatexSqrtBox(:final radicand, :final index) =>
    'Sqrt(${index == null ? '_' : _boxTopology(index)},${_boxTopology(radicand)})',
  LatexScriptBox(:final base, :final superscript, :final subscript) =>
    'Script(${_boxTopology(base)},${superscript == null ? '_' : _boxTopology(superscript)},${subscript == null ? '_' : _boxTopology(subscript)})',
  LatexStackedScriptBox(:final base, :final superscript, :final subscript) =>
    'Stacked(${_boxTopology(base)},${superscript == null ? '_' : _boxTopology(superscript)},${subscript == null ? '_' : _boxTopology(subscript)})',
  LatexDelimitedBox(:final body) => 'Delim(${_boxTopology(body)})',
  LatexMatrixBox(:final rows) =>
    'Matrix(${rows.map((r) => '[${r.map(_boxTopology).join(',')}]').join(';')})',
  LatexAccentBox(:final kind, :final body) =>
    'Accent(${kind.name},${_boxTopology(body)})',
  LatexBinomBox(:final top, :final bottom) =>
    'Binom(${_boxTopology(top)},${_boxTopology(bottom)})',
};
