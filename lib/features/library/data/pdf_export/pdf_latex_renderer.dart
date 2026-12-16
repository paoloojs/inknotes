import 'dart:math' as math;

import 'package:pdf/pdf.dart';

import '../../../editor/domain/latex_engine.dart';
import 'pdf_latex_math_boxes.dart';

export 'pdf_latex_math_boxes.dart';

/// Pure-Dart vector PDF layout & renderer for [LatexNode] trees.
///
/// When a TrueType Unicode mathematical font ([PdfTtfFont], e.g. STIX Two Math)
/// is provided via `mathFont` (or `romanFont`), renders Greek letters, STEM
/// operators, and blackboard-bold sets natively as embedded Unicode glyphs while
/// keeping ASCII math variables in `Times-Italic`. When falling back to
/// Standard 14 Type-1 fonts, renders non-WinAnsi symbols via crisp vector paths
/// ([PdfVectorGlyphBox]) and sanitizes remaining runes to WinAnsi so
/// `package:pdf` never throws on Unicode characters.
abstract final class PdfLatexRenderer {
  static const Set<String> _largeOperatorChars = <String>{
    '∑',
    '∏',
    '∫',
    '∬',
    '∮',
  };

  static const Set<int> _shortLowercaseRunes = <int>{
    // ASCII x-height lowercase without ascenders
    0x61, 0x63, 0x65, 0x67, 0x6D, 0x6E, 0x6F, 0x70, 0x71, 0x72, 0x73, 0x75,
    0x76, 0x77, 0x78, 0x79, 0x7A,
    // Short lowercase Greek
    0x03B1, 0x03B3, 0x03B5, 0x03F5, 0x03B7, 0x03B9, 0x03BA, 0x03BC, 0x03BD,
    0x03C0, 0x03C1, 0x03F1, 0x03C3, 0x03C4, 0x03C5, 0x03C9,
  };

  static PdfMathBox layout(
    LatexNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
    bool isLeadingInGroup = false,
  }) {
    return switch (node) {
      LatexGroupNode group => _layoutGroup(
        group,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexTextNode text => _layoutText(
        text,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
        isLeadingInGroup: isLeadingInGroup,
      ),
      LatexFractionNode frac => _layoutFraction(
        frac,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexSqrtNode sqrtNode => _layoutSqrt(
        sqrtNode,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexScriptNode script => _layoutScript(
        script,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexDelimitedNode delim => _layoutDelimited(
        delim,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexMatrixNode matrix => _layoutMatrix(
        matrix,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexAccentNode accent => _layoutAccent(
        accent,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexBinomNode binom => _layoutBinom(
        binom,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
      ),
      LatexSpaceNode space => PdfSpaceBox(
        width: math.max(0.0, space.emWidth * fontSize),
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      ),
    };
  }

  static PdfMathBox _layoutGroup(
    LatexGroupNode group, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    if (group.children.isEmpty) {
      return PdfSpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    final boxes = <PdfMathBox>[];
    var totalWidth = 0.0;
    var maxAscent = fontSize * 0.72;
    var maxDescent = fontSize * 0.22;

    for (var i = 0; i < group.children.length; i++) {
      final child = group.children[i];
      final prevIsOp =
          i > 0 &&
          group.children[i - 1] is LatexTextNode &&
          (group.children[i - 1] as LatexTextNode).isOperator;
      final childBox = layout(
        child,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        mathFont: mathFont,
        isLeadingInGroup: i == 0 || prevIsOp,
      );
      boxes.add(childBox);
      totalWidth += childBox.width;
      if (childBox.ascent > maxAscent) maxAscent = childBox.ascent;
      if (childBox.descent > maxDescent) maxDescent = childBox.descent;
    }

    return PdfGroupBox(
      children: boxes,
      width: totalWidth,
      ascent: maxAscent,
      descent: maxDescent,
    );
  }

  static PdfMathBox _layoutText(
    LatexTextNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
    required bool isLeadingInGroup,
  }) {
    if (node.text.isEmpty) {
      return PdfSpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    final PdfTtfFont? unicodeMathFont = mathFont is PdfTtfFont
        ? mathFont
        : (romanFont is PdfTtfFont ? romanFont : null);
    final fallbackFont = node.isMathItalic ? italicFont : romanFont;
    final isLargeDisplayOp =
        node.isOperator && _largeOperatorChars.contains(node.text.trim());
    final effectiveSize = isLargeDisplayOp && unicodeMathFont != null
        ? fontSize * 1.26
        : fontSize;

    final parts = <PdfMathBox>[];
    final textBuffer = StringBuffer();
    PdfFont? activeRunFont;
    var activeRunNeedsSanitize = false;

    void flushTextRun() {
      if (textBuffer.isEmpty || activeRunFont == null) return;
      final raw = textBuffer.toString();
      textBuffer.clear();
      final runFont = activeRunFont!;
      final runText = activeRunNeedsSanitize || runFont is! PdfTtfFont
          ? sanitizeWinAnsi(raw)
          : raw;
      if (runText.isEmpty) return;

      final metrics = runFont.stringMetrics(runText);
      final w = math.max(0.0, metrics.advanceWidth * effectiveSize);
      final double asc;
      final double desc;
      if (runFont is PdfTtfFont) {
        final actualTop = math.max(0.0, metrics.bottom) * effectiveSize;
        final actualBot = math.max(0.0, -metrics.top) * effectiveSize;
        final cappedFontAsc = math.min(
          metrics.ascent * effectiveSize,
          effectiveSize * 0.90,
        );
        final cappedFontDesc = math.min(
          (-metrics.descent) * effectiveSize,
          effectiveSize * 0.26,
        );
        asc = math.max(
          effectiveSize * 0.68,
          math.max(actualTop, cappedFontAsc),
        );
        desc = math.max(
          effectiveSize * 0.20,
          math.max(actualBot, cappedFontDesc),
        );
      } else {
        asc = math.max(effectiveSize * 0.68, metrics.ascent * effectiveSize);
        desc = math.max(
          effectiveSize * 0.20,
          (-metrics.descent) * effectiveSize,
        );
      }

      parts.add(
        PdfTextRunBox(
          text: runText,
          font: runFont,
          fontSize: effectiveSize,
          width: w,
          ascent: asc,
          descent: desc,
        ),
      );
    }

    void appendRune(String ch, PdfFont targetFont, {required bool sanitize}) {
      if (activeRunFont != targetFont || activeRunNeedsSanitize != sanitize) {
        flushTextRun();
        activeRunFont = targetFont;
        activeRunNeedsSanitize = sanitize;
      }
      textBuffer.write(ch);
    }

    for (final rune in node.text.runes) {
      final ch = String.fromCharCode(rune);
      if (unicodeMathFont != null) {
        if (node.isMathItalic && rune >= 0x20 && rune <= 0x7E) {
          // Keep ASCII Latin math variables in authentic Times-Italic.
          appendRune(ch, italicFont, sanitize: false);
        } else if (unicodeMathFont.isRuneSupported(rune)) {
          // Render Unicode Greek, operators, and blackboard-bold sets natively
          // through the embedded STIX Two Math TrueType font.
          appendRune(ch, unicodeMathFont, sanitize: false);
        } else if (PdfVectorGlyphBox.isSupported(ch)) {
          flushTextRun();
          parts.add(PdfVectorGlyphBox.create(ch, fontSize));
        } else {
          appendRune(ch, fallbackFont, sanitize: true);
        }
      } else {
        // Type-1 fallback path: vector glyphs for key math symbols + WinAnsi.
        if (PdfVectorGlyphBox.isSupported(ch)) {
          flushTextRun();
          parts.add(PdfVectorGlyphBox.create(ch, fontSize));
        } else {
          appendRune(ch, fallbackFont, sanitize: true);
        }
      }
    }
    flushTextRun();

    if (parts.isEmpty) {
      return PdfSpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    var leftPad = 0.0;
    var rightPad = 0.0;
    if (node.isOperator) {
      final trimmed = node.text.trim();
      if (trimmed == ',' || trimmed == ';') {
        rightPad = fontSize * 0.16;
      } else if (trimmed == '!' || trimmed == '′') {
        rightPad = fontSize * 0.06;
      } else if (isLeadingInGroup &&
          (trimmed == '-' ||
              trimmed == '−' ||
              trimmed == '+' ||
              trimmed == '±')) {
        leftPad = fontSize * 0.04;
        rightPad = fontSize * 0.06;
      } else {
        leftPad = fontSize * 0.18;
        rightPad = fontSize * 0.18;
      }
    } else if (node.isFunction) {
      leftPad = isLeadingInGroup ? 0.0 : fontSize * 0.06;
      rightPad = fontSize * 0.14;
    } else if (node.isMathItalic) {
      rightPad = fontSize * 0.04;
    }

    final children = <PdfMathBox>[
      if (leftPad > 0.0)
        PdfSpaceBox(
          width: leftPad,
          ascent: fontSize * 0.72,
          descent: fontSize * 0.22,
        ),
      ...parts,
      if (rightPad > 0.0)
        PdfSpaceBox(
          width: rightPad,
          ascent: fontSize * 0.72,
          descent: fontSize * 0.22,
        ),
    ];

    if (children.length == 1) return children.first;
    var w = 0.0;
    var asc = fontSize * 0.72;
    var desc = fontSize * 0.22;
    for (final c in children) {
      w += c.width;
      if (c.ascent > asc) asc = c.ascent;
      if (c.descent > desc) desc = c.descent;
    }
    return PdfGroupBox(
      children: children,
      width: w,
      ascent: asc,
      descent: desc,
    );
  }

  static PdfMathBox _layoutFraction(
    LatexFractionNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final childSize = math.max(5.0, fontSize * 0.82);
    final numBox = layout(
      node.numerator,
      fontSize: childSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final denBox = layout(
      node.denominator,
      fontSize: childSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );

    final mathAxis = fontSize * 0.30;
    final barThickness = math.max(0.8, fontSize * 0.06);
    final gap = math.max(1.8, fontSize * 0.14);
    final innerPad = fontSize * 0.14;
    final outerPad = fontSize * 0.08;

    final barWidth = math.max(numBox.width, denBox.width) + innerPad * 2.0;
    final numShiftUp = mathAxis + barThickness * 0.5 + gap + numBox.descent;
    final denShiftDown = -mathAxis + barThickness * 0.5 + gap + denBox.ascent;

    return PdfFractionBox(
      numerator: numBox,
      denominator: denBox,
      mathAxis: mathAxis,
      barThickness: barThickness,
      barWidth: barWidth,
      outerPad: outerPad,
      numShiftUp: numShiftUp,
      denShiftDown: denShiftDown,
      width: barWidth + outerPad * 2.0,
      ascent: numShiftUp + numBox.ascent,
      descent: math.max(fontSize * 0.22, denShiftDown + denBox.descent),
    );
  }

  static PdfMathBox _layoutSqrt(
    LatexSqrtNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final radBox = layout(
      node.radicand,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final indexBox = node.index != null
        ? layout(
            node.index!,
            fontSize: math.max(4.5, fontSize * 0.58),
            romanFont: romanFont,
            italicFont: italicFont,
            mathFont: mathFont,
          )
        : null;

    final strokeW = math.max(0.85, fontSize * 0.065);
    final topPad = math.max(2.0, fontSize * 0.16) + strokeW;
    final radTopOffset = radBox.ascent + topPad;
    final radBottomOffset = math.max(radBox.descent, fontSize * 0.18);

    final hookLead = math.max(3.0, fontSize * 0.20);
    final hookDrop = math.max(3.0, fontSize * 0.22);
    final hookRise = math.max(4.8, fontSize * 0.34);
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
      if (indexTopAbove > ascent) ascent = indexTopAbove;
    }

    return PdfSqrtBox(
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

  static PdfMathBox _layoutScript(
    LatexScriptNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final baseBox = layout(
      node.base,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final scriptSize = math.max(
      5.0,
      fontSize * (node.stackLimits ? 0.65 : 0.68),
    );
    final supBox = node.superscript != null
        ? layout(
            node.superscript!,
            fontSize: scriptSize,
            romanFont: romanFont,
            italicFont: italicFont,
            mathFont: mathFont,
          )
        : null;
    final subBox = node.subscript != null
        ? layout(
            node.subscript!,
            fontSize: scriptSize,
            romanFont: romanFont,
            italicFont: italicFont,
            mathFont: mathFont,
          )
        : null;
    if (supBox == null && subBox == null) return baseBox;

    if (node.stackLimits) {
      final vGap = math.max(1.5, fontSize * 0.12);
      final sidePad = fontSize * 0.08;
      final contentWidth = math.max(
        baseBox.width,
        math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0),
      );
      final supShift = supBox != null
          ? baseBox.ascent + vGap + supBox.descent
          : 0.0;
      final subShift = subBox != null
          ? baseBox.descent + vGap + subBox.ascent
          : 0.0;

      return PdfStackedScriptBox(
        base: baseBox,
        superscript: supBox,
        subscript: subBox,
        sidePad: sidePad,
        contentWidth: contentWidth,
        supShift: supShift,
        subShift: subShift,
        width: contentWidth + sidePad * 2.0,
        ascent: supBox != null ? supShift + supBox.ascent : baseBox.ascent,
        descent: subBox != null ? subShift + subBox.descent : baseBox.descent,
      );
    }

    final gap = fontSize * 0.05;
    var supShift = math.max(baseBox.ascent * 0.56, fontSize * 0.42);
    var subShift = math.max(
      baseBox.descent * 0.50 + fontSize * 0.22,
      fontSize * 0.24,
    );

    if (supBox != null && subBox != null) {
      final minSep = fontSize * 0.10;
      final supBottom = supShift - supBox.descent;
      final subTop = -subShift + subBox.ascent;
      final overlap = (subTop + minSep) - supBottom;
      if (overlap > 0.0) {
        supShift += overlap * 0.55;
        subShift += overlap * 0.45;
      }
    }

    final scriptsWidth = math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0);
    return PdfScriptBox(
      base: baseBox,
      superscript: supBox,
      subscript: subBox,
      gap: gap,
      supShift: supShift,
      subShift: subShift,
      width: baseBox.width + gap + scriptsWidth + fontSize * 0.04,
      ascent: math.max(
        baseBox.ascent,
        supBox != null ? supShift + supBox.ascent : 0.0,
      ),
      descent: math.max(
        baseBox.descent,
        subBox != null ? subShift + subBox.descent : 0.0,
      ),
    );
  }

  static double _delimiterWidth(
    String sym,
    double fontSize,
    double delimHeight,
  ) {
    final t = sym.trim();
    if (t.isEmpty || t == '.') return 0.0;
    final sf = (delimHeight / (fontSize * 1.1)).clamp(1.0, 1.65);
    return switch (t) {
      '|' => math.max(3.0, fontSize * 0.22),
      '||' || '‖' => math.max(5.5, fontSize * 0.36),
      '{' || '}' => math.max(5.5, fontSize * 0.38 * sf),
      _ => math.max(4.5, fontSize * 0.30 * sf),
    };
  }

  static PdfMathBox _layoutDelimited(
    LatexDelimitedNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final bodyBox = layout(
      node.body,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final padY = fontSize * 0.07;
    final topExtent = math.max(bodyBox.ascent + padY, fontSize * 0.78);
    final bottomExtent = math.max(bodyBox.descent + padY, fontSize * 0.26);
    final delimHeight = topExtent + bottomExtent;

    final leftW = _delimiterWidth(node.left, fontSize, delimHeight);
    final rightW = _delimiterWidth(node.right, fontSize, delimHeight);
    final innerGap = fontSize * 0.06;
    final leftGap = leftW > 0.0 ? innerGap : 0.0;
    final rightGap = rightW > 0.0 ? innerGap : 0.0;

    return PdfDelimitedBox(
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

  static PdfMathBox _layoutMatrix(
    LatexMatrixNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final leftDelim = node.kind.leftDelimiter;
    final rightDelim = node.kind.rightDelimiter;
    final numCols = node.rows.fold<int>(
      0,
      (maxCols, row) => math.max(maxCols, row.length),
    );
    final mathAxis = fontSize * 0.30;
    final padY = fontSize * 0.10;
    final innerGap = fontSize * 0.14;
    final outerPad = fontSize * 0.08;

    // Gracefully handle empty matrices or matrices with zero columns.
    if (node.rows.isEmpty || numCols == 0) {
      final emptyGridW = fontSize * 0.45;
      final topExtent = fontSize * 0.78;
      final bottomExtent = fontSize * 0.26;
      final delimH = topExtent + bottomExtent;
      final leftW = _delimiterWidth(leftDelim, fontSize, delimH);
      final rightW = _delimiterWidth(rightDelim, fontSize, delimH);
      return PdfMatrixBox(
        rows: const <List<PdfMathBox>>[],
        colWidths: const <double>[],
        rowAscents: const <double>[],
        rowDescents: const <double>[],
        colGap: 0.0,
        rowGap: 0.0,
        gridWidth: emptyGridW,
        gridTopAboveBaseline: mathAxis,
        leftDelimiter: leftDelim,
        rightDelimiter: rightDelim,
        leftW: leftW,
        rightW: rightW,
        innerGap: innerGap,
        outerPad: outerPad,
        topExtent: topExtent,
        bottomExtent: bottomExtent,
        alignLeft: node.kind.isCases,
        fontSize: fontSize,
        width:
            outerPad +
            leftW +
            (leftW > 0.0 ? innerGap : 0.0) +
            emptyGridW +
            (rightW > 0.0 ? innerGap : 0.0) +
            rightW +
            outerPad,
        ascent: topExtent,
        descent: bottomExtent,
      );
    }

    final cellFontSize = math.max(
      5.0,
      fontSize * (node.rows.length >= 3 ? 0.86 : 0.92),
    );
    final minColW = fontSize * 0.22;
    final colWidths = List<double>.filled(numCols, minColW);
    final rowAscents = List<double>.filled(
      node.rows.length,
      cellFontSize * 0.72,
    );
    final rowDescents = List<double>.filled(
      node.rows.length,
      cellFontSize * 0.22,
    );
    final laidOutRows = <List<PdfMathBox>>[];

    for (var r = 0; r < node.rows.length; r++) {
      final rawRow = node.rows[r];
      final rowBoxes = <PdfMathBox>[];
      for (var c = 0; c < rawRow.length; c++) {
        final box = layout(
          rawRow[c],
          fontSize: cellFontSize,
          romanFont: romanFont,
          italicFont: italicFont,
          mathFont: mathFont,
        );
        rowBoxes.add(box);
        if (box.width > colWidths[c]) colWidths[c] = box.width;
        if (box.ascent > rowAscents[r]) rowAscents[r] = box.ascent;
        if (box.descent > rowDescents[r]) rowDescents[r] = box.descent;
      }
      laidOutRows.add(rowBoxes);
    }

    final colGap = node.kind.isCases ? fontSize * 0.65 : fontSize * 0.55;
    final rowGap = math.max(2.0, fontSize * 0.28);
    var gridWidth = math.max(0, numCols - 1) * colGap;
    for (final cw in colWidths) {
      gridWidth += cw;
    }

    var gridHeight = math.max(0, node.rows.length - 1) * rowGap;
    for (var r = 0; r < node.rows.length; r++) {
      gridHeight += rowAscents[r] + rowDescents[r];
    }

    final gridTopAboveBaseline = mathAxis + gridHeight * 0.5;
    final gridBottomBelowBaseline = gridHeight * 0.5 - mathAxis;
    final topExtent = math.max(gridTopAboveBaseline + padY, fontSize * 0.78);
    final bottomExtent = math.max(
      gridBottomBelowBaseline + padY,
      fontSize * 0.26,
    );
    final delimHeight = topExtent + bottomExtent;

    final leftW = _delimiterWidth(leftDelim, fontSize, delimHeight);
    final rightW = _delimiterWidth(rightDelim, fontSize, delimHeight);
    final totalWidth =
        outerPad +
        leftW +
        (leftW > 0.0 ? innerGap : 0.0) +
        gridWidth +
        (rightW > 0.0 ? innerGap : 0.0) +
        rightW +
        outerPad;

    return PdfMatrixBox(
      rows: laidOutRows,
      colWidths: colWidths,
      rowAscents: rowAscents,
      rowDescents: rowDescents,
      colGap: colGap,
      rowGap: rowGap,
      gridWidth: gridWidth,
      gridTopAboveBaseline: gridTopAboveBaseline,
      leftDelimiter: leftDelim,
      rightDelimiter: rightDelim,
      leftW: leftW,
      rightW: rightW,
      innerGap: innerGap,
      outerPad: outerPad,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      alignLeft: node.kind.isCases,
      fontSize: fontSize,
      width: totalWidth,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  static PdfMathBox _layoutBinom(
    LatexBinomNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final childSize = math.max(5.0, fontSize * 0.84);
    final topBox = layout(
      node.top,
      fontSize: childSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final bottomBox = layout(
      node.bottom,
      fontSize: childSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );

    final mathAxis = fontSize * 0.30;
    final vGap = math.max(2.2, fontSize * 0.22);
    final contentWidth = math.max(topBox.width, bottomBox.width);
    final totalContentH = topBox.height + vGap + bottomBox.height;

    final topEdgeAboveBaseline = mathAxis + totalContentH * 0.5;
    final topShiftUp = topEdgeAboveBaseline - topBox.ascent;
    final bottomEdgeBelowBaseline = totalContentH * 0.5 - mathAxis;
    final bottomShiftDown = bottomEdgeBelowBaseline - bottomBox.descent;

    final padY = fontSize * 0.10;
    final topExtent = math.max(topEdgeAboveBaseline + padY, fontSize * 0.78);
    final bottomExtent = math.max(
      bottomEdgeBelowBaseline + padY,
      fontSize * 0.26,
    );
    final delimH = topExtent + bottomExtent;
    final delimW = _delimiterWidth('(', fontSize, delimH);
    final innerGap = fontSize * 0.10;
    final outerPad = fontSize * 0.06;

    return PdfBinomBox(
      topBox: topBox,
      bottomBox: bottomBox,
      contentWidth: contentWidth,
      topShiftUp: topShiftUp,
      bottomShiftDown: bottomShiftDown,
      delimW: delimW,
      innerGap: innerGap,
      outerPad: outerPad,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      fontSize: fontSize,
      width:
          outerPad +
          delimW +
          innerGap +
          contentWidth +
          innerGap +
          delimW +
          outerPad,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  static bool _isShortLowercaseBody(LatexNode body) {
    final LatexNode target;
    if (body is LatexGroupNode && body.children.length == 1) {
      target = body.children.first;
    } else {
      target = body;
    }
    if (target is! LatexTextNode) return false;
    final trimmed = target.text.trim();
    if (trimmed.isEmpty) return false;
    for (final rune in trimmed.runes) {
      if (!_shortLowercaseRunes.contains(rune)) return false;
    }
    return true;
  }

  static PdfMathBox _layoutAccent(
    LatexAccentNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
  }) {
    final bodyBox = layout(
      node.body,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final strokeW = math.max(0.8, fontSize * 0.062);
    final gap = math.max(1.2, fontSize * 0.08);
    final anchorTop = _isShortLowercaseBody(node.body)
        ? math.min(bodyBox.ascent, fontSize * 0.58)
        : bodyBox.ascent;

    final double spanW;
    final double accentH;
    switch (node.kind) {
      case LatexAccentKind.overline:
        spanW = math.max(fontSize * 0.45, bodyBox.width);
        accentH = strokeW;
      case LatexAccentKind.bar:
        spanW = math.max(fontSize * 0.44, bodyBox.width * 0.78);
        accentH = strokeW;
      case LatexAccentKind.vec:
        spanW = math.max(fontSize * 0.56, bodyBox.width * 0.92);
        accentH = math.max(1.5, fontSize * 0.10) * 2.0;
      case LatexAccentKind.hat:
        spanW = math.max(fontSize * 0.46, bodyBox.width * 0.88);
        accentH = math.max(2.2, fontSize * 0.17);
      case LatexAccentKind.dot:
        final r = math.max(0.95, fontSize * 0.068);
        spanW = r * 2.0;
        accentH = r * 2.0;
      case LatexAccentKind.ddot:
        final r = math.max(0.90, fontSize * 0.064);
        final dx = math.max(r * 1.9, fontSize * 0.11);
        spanW = (dx + r) * 2.0;
        accentH = r * 2.0;
      case LatexAccentKind.tilde:
        spanW = math.max(fontSize * 0.52, bodyBox.width * 0.88);
        accentH = math.max(1.4, fontSize * 0.085) * 2.0;
    }

    final totalWidth = math.max(bodyBox.width, spanW);
    final totalAscent = math.max(
      bodyBox.ascent,
      anchorTop + gap + accentH + strokeW * 0.5,
    );

    return PdfAccentBox(
      kind: node.kind,
      body: bodyBox,
      fontSize: fontSize,
      strokeW: strokeW,
      anchorTopAboveBaseline: anchorTop,
      gap: gap,
      accentSpanWidth: spanW,
      width: totalWidth,
      ascent: totalAscent,
      descent: bodyBox.descent,
    );
  }

  /// Maps Unicode Greek/math symbols to clean WinAnsi / Latin-1 characters so
  /// built-in Type-1 PDF fonts (`Times`, `Helvetica`) never throw on Unicode.
  static String sanitizeWinAnsi(String input) {
    final out = StringBuffer();
    for (final rune in input.runes) {
      final mapped = _unicodeToWinAnsi[rune];
      if (mapped != null) {
        out.write(mapped);
      } else if (rune >= 0x20 && rune <= 0x7E) {
        out.writeCharCode(rune);
      } else if (rune >= 0xA0 && rune <= 0xFF) {
        out.writeCharCode(rune);
      } else if (rune == 0x09 || rune == 0x0A || rune == 0x0D) {
        out.write(' ');
      } else {
        out.write('?');
      }
    }
    return out.toString();
  }

  static const Map<int, String> _unicodeToWinAnsi = <int, String>{
    // Math punctuation & operators
    0x2212: '-', // MINUS SIGN
    0x2013: '-', // EN DASH
    0x2014: '-', // EM DASH
    0x22C5: '\u00B7', // DOT OPERATOR -> MIDDLE DOT
    0x2219: '\u00B7', // BULLET OPERATOR
    0x2022: '\u00B7', // BULLET
    0x2032: "'", // PRIME
    0x2033: "''", // DOUBLE PRIME
    0x2026: '...', // HORIZONTAL ELLIPSIS
    0x22EF: '...', // MIDLINE ELLIPSIS
    0x2213: '-/+', // MINUS-OR-PLUS
    0x2202: 'd', // PARTIAL DIFFERENTIAL
    0x221D: '~', // PROPORTIONAL TO
    0x2227: '^', // LOGICAL AND
    0x2228: 'v', // LOGICAL OR
    0x2225: '||', // PARALLEL TO
    0x2245: '~=', // APPROXIMATELY EQUAL TO
    0x2261: '===', // IDENTICAL TO
    0x226A: '<<', // MUCH LESS-THAN
    0x226B: '>>', // MUCH GREATER-THAN
    0x27E8: '<', // LEFT ANGLE BRACKET
    0x27E9: '>', // RIGHT ANGLE BRACKET
    0x2016: '||', // DOUBLE VERTICAL LINE
    // Blackboard bold sets & multi-integrals
    0x211D: 'R',
    0x2115: 'N',
    0x2124: 'Z',
    0x211A: 'Q',
    0x2102: 'C',
    0x210D: 'H',
    0x2119: 'P',
    0x222C: 'iint',
    0x222E: 'oint',
    // Greek lowercase
    0x03B1: 'alpha',
    0x03B2: 'beta',
    0x03B3: 'gamma',
    0x03B4: 'delta',
    0x03B5: 'eps',
    0x03F5: 'eps',
    0x03B6: 'zeta',
    0x03B7: 'eta',
    0x03B8: 'theta',
    0x03D1: 'theta',
    0x03B9: 'iota',
    0x03BA: 'kappa',
    0x03BB: 'lambda',
    0x03BC: '\u00B5', // MICRO SIGN (native Latin-1 mu)
    0x03BD: 'nu',
    0x03BE: 'xi',
    0x03BF: 'o',
    0x03C0: 'pi',
    0x03C1: 'rho',
    0x03F1: 'rho',
    0x03C2: 'sigma',
    0x03C3: 'sigma',
    0x03C4: 'tau',
    0x03C5: 'upsilon',
    0x03C6: 'phi',
    0x03D5: 'phi',
    0x03C7: 'chi',
    0x03C8: 'psi',
    0x03C9: 'omega',
    // Greek uppercase
    0x0391: 'A',
    0x0392: 'B',
    0x0393: 'Gamma',
    0x0394: 'Delta',
    0x0395: 'E',
    0x0396: 'Z',
    0x0397: 'H',
    0x0398: 'Theta',
    0x0399: 'I',
    0x039A: 'K',
    0x039B: 'Lambda',
    0x039C: 'M',
    0x039D: 'N',
    0x039E: 'Xi',
    0x039F: 'O',
    0x03A0: 'Pi',
    0x03A1: 'P',
    0x03A3: 'Sigma',
    0x03A4: 'T',
    0x03A5: 'Y',
    0x03A6: 'Phi',
    0x03A7: 'X',
    0x03A8: 'Psi',
    0x03A9: 'Omega',
  };
}
