import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/latex_engine.dart';

/// Pure-Flutter mathematical typesetting layout & canvas painter driven by
/// [LatexEngine.parse].
///
/// Builds an explicit typographic box tree (`width`, `ascent`, `descent`) with
/// accurate baseline metrics via [TextPainter] and crisp vector geometry for
/// fraction bars, radical hooks + overbars, stacked superscripts/subscripts,
/// matrices/cases, mathematical accents, binomials, and height-matched scaled
/// delimiters.
abstract final class LatexCanvasRenderer {
  static const String _mathFontFamily = 'InkNotesMath';
  static const List<String> _mathFontFallback = <String>[
    'Georgia',
    'Times New Roman',
    'DejaVu Serif',
    'Noto Serif',
    'serif',
  ];

  static const Set<String> _largeOperatorChars = <String>{
    '∑',
    '∫',
    '∬',
    '∮',
    '∏',
  };

  /// Measures the natural typographic size of [latex] at [fontSize] (in
  /// logical pixels / PostScript points).
  static Size measure(
    String latex, {
    required double fontSize,
    required Color color,
  }) {
    final trimmed = latex.trim();
    if (trimmed.isEmpty) {
      return Size(0.0, fontSize * 0.94);
    }
    final root = LatexEngine.parse(trimmed);
    final box = _layoutNode(root, fontSize: fontSize, color: color);
    return Size(box.width, box.height);
  }

  /// Paints [latex] centered inside [bounds].
  ///
  /// When [fitToBounds] is true (default), smoothly scales the laid-out box
  /// tree down whenever its natural width or height exceeds [bounds] so
  /// equations never overflow or clip harshly.
  static void paint(
    Canvas canvas,
    Rect bounds, {
    required String latex,
    required double fontSize,
    required Color color,
    bool fitToBounds = true,
  }) {
    if (bounds.isEmpty) return;
    final trimmed = latex.trim();
    if (trimmed.isEmpty) return;

    final root = LatexEngine.parse(trimmed);
    final box = _layoutNode(root, fontSize: fontSize, color: color);
    if (box.width <= 0.0 || box.height <= 0.0) return;

    var scale = 1.0;
    if (fitToBounds) {
      final scaleX = bounds.width / box.width;
      final scaleY = bounds.height / box.height;
      scale = math.min(1.0, math.min(scaleX, scaleY));
      if (!scale.isFinite || scale <= 0.0) return;
    }

    final scaledW = box.width * scale;
    final scaledH = box.height * scale;
    final dx = bounds.left + (bounds.width - scaledW) * 0.5;
    final dy = bounds.top + (bounds.height - scaledH) * 0.5;

    canvas.save();
    canvas.clipRect(bounds);
    canvas.translate(dx, dy);
    if (scale != 1.0) {
      canvas.scale(scale, scale);
    }
    box.paint(canvas, Offset(0.0, box.ascent));
    canvas.restore();
  }

  static _MathBox _layoutNode(
    LatexNode node, {
    required double fontSize,
    required Color color,
    bool isLeadingInGroup = false,
  }) {
    return switch (node) {
      LatexGroupNode group => _layoutGroup(
        group,
        fontSize: fontSize,
        color: color,
      ),
      LatexTextNode text => _layoutText(
        text,
        fontSize: fontSize,
        color: color,
        isLeadingInGroup: isLeadingInGroup,
      ),
      LatexFractionNode frac => _layoutFraction(
        frac,
        fontSize: fontSize,
        color: color,
      ),
      LatexSqrtNode sqrtNode => _layoutSqrt(
        sqrtNode,
        fontSize: fontSize,
        color: color,
      ),
      LatexScriptNode script => _layoutScript(
        script,
        fontSize: fontSize,
        color: color,
      ),
      LatexDelimitedNode delim => _layoutDelimited(
        delim,
        fontSize: fontSize,
        color: color,
      ),
      LatexSpaceNode space => _SpaceBox(
        width: math.max(0.0, space.emWidth * fontSize),
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      ),
      LatexMatrixNode matrix => _layoutMatrix(
        matrix,
        fontSize: fontSize,
        color: color,
      ),
      LatexAccentNode accent => _layoutAccent(
        accent,
        fontSize: fontSize,
        color: color,
      ),
      LatexBinomNode binom => _layoutBinom(
        binom,
        fontSize: fontSize,
        color: color,
      ),
    };
  }

  static _MathBox _layoutGroup(
    LatexGroupNode group, {
    required double fontSize,
    required Color color,
  }) {
    if (group.children.isEmpty) {
      return _SpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    final boxes = <_MathBox>[];
    var totalWidth = 0.0;
    var maxAscent = fontSize * 0.72;
    var maxDescent = fontSize * 0.22;

    for (var i = 0; i < group.children.length; i++) {
      final child = group.children[i];
      final prevIsOperator =
          i > 0 &&
          group.children[i - 1] is LatexTextNode &&
          (group.children[i - 1] as LatexTextNode).isOperator;
      final childBox = _layoutNode(
        child,
        fontSize: fontSize,
        color: color,
        isLeadingInGroup: i == 0 || prevIsOperator,
      );
      boxes.add(childBox);
      totalWidth += childBox.width;
      if (childBox.ascent > maxAscent) maxAscent = childBox.ascent;
      if (childBox.descent > maxDescent) maxDescent = childBox.descent;
    }

    return _GroupBox(
      children: boxes,
      width: totalWidth,
      ascent: maxAscent,
      descent: maxDescent,
    );
  }

  static _MathBox _layoutText(
    LatexTextNode node, {
    required double fontSize,
    required Color color,
    required bool isLeadingInGroup,
    bool suppressPadding = false,
  }) {
    if (node.text.isEmpty) {
      return _SpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    final style = TextStyle(
      fontFamily: _mathFontFamily,
      fontFamilyFallback: _mathFontFallback,
      fontSize: fontSize,
      fontStyle: node.isMathItalic ? FontStyle.italic : FontStyle.normal,
      fontWeight: FontWeight.w400,
      color: color,
      height: 1.0,
    );

    final painter = TextPainter(
      text: TextSpan(text: node.text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();

    final rawBaseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final ascent = rawBaseline.isFinite && rawBaseline > 0.0
        ? rawBaseline
        : painter.height * 0.78;
    final descent = math.max(0.0, painter.height - ascent);

    var leftPad = 0.0;
    var rightPad = 0.0;
    if (!suppressPadding) {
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
          // Unary prefix sign sits tight against its operand.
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
        // Subtle italic correction prevents slanted ascenders colliding with
        // adjacent superscripts or closing delimiters.
        rightPad = fontSize * 0.04;
      }
    }

    return _TextBox(
      painter: painter,
      leftPad: leftPad,
      width: leftPad + painter.width + rightPad,
      ascent: ascent,
      descent: descent,
    );
  }

  static _MathBox _layoutFraction(
    LatexFractionNode node, {
    required double fontSize,
    required Color color,
  }) {
    final childSize = math.max(6.0, fontSize * 0.82);
    final numBox = _layoutNode(
      node.numerator,
      fontSize: childSize,
      color: color,
    );
    final denBox = _layoutNode(
      node.denominator,
      fontSize: childSize,
      color: color,
    );

    final mathAxis = fontSize * 0.30;
    final barThickness = math.max(1.0, fontSize * 0.06);
    final gap = math.max(2.0, fontSize * 0.14);
    final innerPad = fontSize * 0.14;
    final outerPad = fontSize * 0.08;

    final barWidth = math.max(numBox.width, denBox.width) + innerPad * 2.0;
    final numShiftUp = mathAxis + barThickness * 0.5 + gap + numBox.descent;
    final denShiftDown = -mathAxis + barThickness * 0.5 + gap + denBox.ascent;

    final ascent = numShiftUp + numBox.ascent;
    final descent = math.max(fontSize * 0.22, denShiftDown + denBox.descent);

    return _FractionBox(
      numerator: numBox,
      denominator: denBox,
      color: color,
      mathAxis: mathAxis,
      barThickness: barThickness,
      barWidth: barWidth,
      outerPad: outerPad,
      numShiftUp: numShiftUp,
      denShiftDown: denShiftDown,
      width: barWidth + outerPad * 2.0,
      ascent: ascent,
      descent: descent,
    );
  }

  static _MathBox _layoutSqrt(
    LatexSqrtNode node, {
    required double fontSize,
    required Color color,
  }) {
    final radBox = _layoutNode(node.radicand, fontSize: fontSize, color: color);
    final indexBox = node.index != null
        ? _layoutNode(
            node.index!,
            fontSize: math.max(5.5, fontSize * 0.58),
            color: color,
          )
        : null;

    final strokeW = math.max(1.1, fontSize * 0.065);
    final topPad = math.max(2.2, fontSize * 0.16) + strokeW;
    final radTopOffset = radBox.ascent + topPad;
    final radBottomOffset = math.max(radBox.descent, fontSize * 0.18);

    final hookLead = math.max(3.5, fontSize * 0.20);
    final hookDrop = math.max(3.5, fontSize * 0.22);
    final hookRise = math.max(5.5, fontSize * 0.34);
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
      if (indexTopAbove > ascent) {
        ascent = indexTopAbove;
      }
    }

    return _SqrtBox(
      radicand: radBox,
      index: indexBox,
      color: color,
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

  static _MathBox _layoutScript(
    LatexScriptNode node, {
    required double fontSize,
    required Color color,
  }) {
    if (node.stackLimits &&
        (node.superscript != null || node.subscript != null)) {
      return _layoutStackedScript(node, fontSize: fontSize, color: color);
    }

    final baseBox = _layoutNode(node.base, fontSize: fontSize, color: color);
    final scriptSize = math.max(6.0, fontSize * 0.68);
    final supBox = node.superscript != null
        ? _layoutNode(node.superscript!, fontSize: scriptSize, color: color)
        : null;
    final subBox = node.subscript != null
        ? _layoutNode(node.subscript!, fontSize: scriptSize, color: color)
        : null;

    if (supBox == null && subBox == null) return baseBox;

    final gap = fontSize * 0.05;
    var supShift = math.max(baseBox.ascent * 0.56, fontSize * 0.42);
    var subShift = math.max(
      baseBox.descent * 0.50 + fontSize * 0.22,
      fontSize * 0.24,
    );

    // Ensure simultaneous superscript and subscript never overlap vertically.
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
    final trailingPad = fontSize * 0.04;
    final ascent = math.max(
      baseBox.ascent,
      supBox != null ? supShift + supBox.ascent : 0.0,
    );
    final descent = math.max(
      baseBox.descent,
      subBox != null ? subShift + subBox.descent : 0.0,
    );

    return _ScriptBox(
      base: baseBox,
      superscript: supBox,
      subscript: subBox,
      gap: gap,
      supShift: supShift,
      subShift: subShift,
      width: baseBox.width + gap + scriptsWidth + trailingPad,
      ascent: ascent,
      descent: descent,
    );
  }

  static _MathBox _layoutStackedScript(
    LatexScriptNode node, {
    required double fontSize,
    required Color color,
  }) {
    final baseNode = node.base;
    final isLargeOp =
        baseNode is LatexTextNode &&
        _largeOperatorChars.contains(baseNode.text);
    final baseFontSize = isLargeOp ? fontSize * 1.38 : fontSize;
    final baseBox = baseNode is LatexTextNode
        ? _layoutText(
            baseNode,
            fontSize: baseFontSize,
            color: color,
            isLeadingInGroup: true,
            suppressPadding: true,
          )
        : _layoutNode(baseNode, fontSize: baseFontSize, color: color);

    final scriptSize = math.max(6.0, fontSize * 0.64);
    final supBox = node.superscript != null
        ? _layoutNode(node.superscript!, fontSize: scriptSize, color: color)
        : null;
    final subBox = node.subscript != null
        ? _layoutNode(node.subscript!, fontSize: scriptSize, color: color)
        : null;

    final mathAxis = fontSize * 0.30;
    final baseMidAbove = (baseBox.ascent - baseBox.descent) * 0.5;
    final baseDrop = isLargeOp ? (baseMidAbove - mathAxis) : 0.0;
    final baseTopAbove = baseBox.ascent - baseDrop;
    final baseBottomBelow = baseBox.descent + baseDrop;

    final limitGap = math.max(1.5, fontSize * (isLargeOp ? 0.06 : 0.08));
    final supShift = supBox != null
        ? baseTopAbove + limitGap + supBox.descent
        : 0.0;
    final subShift = subBox != null
        ? baseBottomBelow + limitGap + subBox.ascent
        : 0.0;

    final ascent = supBox != null
        ? supShift + supBox.ascent
        : math.max(fontSize * 0.72, baseTopAbove);
    final descent = subBox != null
        ? subShift + subBox.descent
        : math.max(fontSize * 0.22, baseBottomBelow);

    final contentW = math.max(
      baseBox.width,
      math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0),
    );
    final leftPad = isLargeOp ? fontSize * 0.14 : fontSize * 0.08;
    final rightPad = isLargeOp ? fontSize * 0.16 : fontSize * 0.14;

    return _StackedScriptBox(
      base: baseBox,
      superscript: supBox,
      subscript: subBox,
      leftPad: leftPad,
      contentW: contentW,
      baseDrop: baseDrop,
      supShift: supShift,
      subShift: subShift,
      width: leftPad + contentW + rightPad,
      ascent: ascent,
      descent: descent,
    );
  }

  static _MathBox _layoutMatrix(
    LatexMatrixNode node, {
    required double fontSize,
    required Color color,
  }) {
    final rowBoxes = <List<_MathBox>>[
      for (final row in node.rows)
        <_MathBox>[
          for (final cell in row)
            _layoutNode(cell, fontSize: fontSize, color: color),
        ],
    ];

    var colCount = 0;
    for (final row in rowBoxes) {
      if (row.length > colCount) colCount = row.length;
    }

    final colGap = node.kind.isCases ? fontSize * 0.90 : fontSize * 0.65;
    final rowGap = math.max(3.0, fontSize * 0.24);
    final hasDelims =
        node.kind.leftDelimiter.isNotEmpty ||
        node.kind.rightDelimiter.isNotEmpty;

    final List<double> colWidths;
    final List<double> rowAscents;
    final List<double> rowDescents;
    double contentW;
    double contentH;

    if (rowBoxes.isEmpty || colCount == 0) {
      colWidths = const <double>[];
      rowAscents = const <double>[];
      rowDescents = const <double>[];
      contentW = hasDelims ? fontSize * 0.36 : 0.0;
      contentH = fontSize * 0.94;
    } else {
      colWidths = List<double>.filled(colCount, 0.0);
      rowAscents = List<double>.filled(rowBoxes.length, fontSize * 0.72);
      rowDescents = List<double>.filled(rowBoxes.length, fontSize * 0.22);

      for (var r = 0; r < rowBoxes.length; r++) {
        final row = rowBoxes[r];
        for (var c = 0; c < row.length; c++) {
          final cell = row[c];
          if (cell.width > colWidths[c]) colWidths[c] = cell.width;
          if (cell.ascent > rowAscents[r]) rowAscents[r] = cell.ascent;
          if (cell.descent > rowDescents[r]) rowDescents[r] = cell.descent;
        }
      }

      contentW =
          colWidths.fold(0.0, (a, b) => a + b) +
          colGap * math.max(0, colCount - 1);
      if (contentW <= 0.0 && hasDelims) {
        contentW = fontSize * 0.36;
      }

      contentH = 0.0;
      for (var r = 0; r < rowBoxes.length; r++) {
        contentH += rowAscents[r] + rowDescents[r];
      }
      contentH += rowGap * math.max(0, rowBoxes.length - 1);
    }

    final mathAxis = fontSize * 0.30;
    final padY = fontSize * 0.12;
    final totalH = math.max(contentH + padY * 2.0, fontSize * 1.04);
    final topExtent = totalH * 0.5 + mathAxis;
    final bottomExtent = math.max(fontSize * 0.22, totalH * 0.5 - mathAxis);
    final delimHeight = topExtent + bottomExtent;

    final leftDelim = node.kind.leftDelimiter;
    final rightDelim = node.kind.rightDelimiter;
    final leftW = _delimiterWidth(leftDelim, fontSize, delimHeight);
    final rightW = _delimiterWidth(rightDelim, fontSize, delimHeight);
    final innerGap = fontSize * 0.14;
    final leftGap = leftW > 0.0 ? innerGap : 0.0;
    final rightGap = rightW > 0.0 ? innerGap : 0.0;
    final outerPad = hasDelims ? fontSize * 0.05 : 0.0;

    return _MatrixBox(
      rows: rowBoxes,
      colWidths: colWidths,
      rowAscents: rowAscents,
      rowDescents: rowDescents,
      colGap: colGap,
      rowGap: rowGap,
      isCases: node.kind.isCases,
      leftDelimiter: leftDelim,
      rightDelimiter: rightDelim,
      color: color,
      fontSize: fontSize,
      mathAxis: mathAxis,
      contentW: contentW,
      contentH: contentH,
      leftW: leftW,
      rightW: rightW,
      leftGap: leftGap,
      rightGap: rightGap,
      outerPad: outerPad,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      width:
          outerPad + leftW + leftGap + contentW + rightGap + rightW + outerPad,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  static _MathBox _layoutAccent(
    LatexAccentNode node, {
    required double fontSize,
    required Color color,
  }) {
    final bodyBox = _layoutNode(node.body, fontSize: fontSize, color: color);
    final totalW = math.max(bodyBox.width, fontSize * 0.45);
    final accentGap = math.max(1.2, fontSize * 0.06);
    final accentHeight = switch (node.kind) {
      LatexAccentKind.vec => math.max(3.6, fontSize * 0.22),
      LatexAccentKind.hat => math.max(3.2, fontSize * 0.20),
      LatexAccentKind.overline => math.max(1.8, fontSize * 0.10),
      LatexAccentKind.bar => math.max(1.8, fontSize * 0.10),
      LatexAccentKind.dot => math.max(2.6, fontSize * 0.14),
      LatexAccentKind.ddot => math.max(2.6, fontSize * 0.14),
      LatexAccentKind.tilde => math.max(3.0, fontSize * 0.18),
    };
    final topPad = fontSize * 0.04;

    return _AccentBox(
      kind: node.kind,
      body: bodyBox,
      color: color,
      fontSize: fontSize,
      accentGap: accentGap,
      accentHeight: accentHeight,
      width: totalW,
      ascent: bodyBox.ascent + accentGap + accentHeight + topPad,
      descent: bodyBox.descent,
    );
  }

  static _MathBox _layoutBinom(
    LatexBinomNode node, {
    required double fontSize,
    required Color color,
  }) {
    final childSize = math.max(6.0, fontSize * 0.82);
    final topBox = _layoutNode(node.top, fontSize: childSize, color: color);
    final bottomBox = _layoutNode(
      node.bottom,
      fontSize: childSize,
      color: color,
    );

    final mathAxis = fontSize * 0.30;
    final gap = math.max(2.5, fontSize * 0.22);
    final halfGap = gap * 0.5;
    final topShiftUp = mathAxis + halfGap + topBox.descent;
    final bottomShiftDown = -mathAxis + halfGap + bottomBox.ascent;

    final padY = fontSize * 0.10;
    final rawTopAbove = topShiftUp + topBox.ascent + padY;
    final rawBottomBelow = math.max(
      fontSize * 0.26,
      bottomShiftDown + bottomBox.descent + padY,
    );
    final halfSpan = math.max(
      rawTopAbove - mathAxis,
      rawBottomBelow + mathAxis,
    );
    final topExtent = halfSpan + mathAxis;
    final bottomExtent = math.max(fontSize * 0.22, halfSpan - mathAxis);
    final delimHeight = topExtent + bottomExtent;

    final leftW = _delimiterWidth('(', fontSize, delimHeight);
    final rightW = _delimiterWidth(')', fontSize, delimHeight);
    final innerGap = fontSize * 0.10;
    final outerPad = fontSize * 0.05;
    final innerW = math.max(
      math.max(topBox.width, bottomBox.width),
      fontSize * 0.35,
    );

    return _BinomBox(
      top: topBox,
      bottom: bottomBox,
      color: color,
      fontSize: fontSize,
      topShiftUp: topShiftUp,
      bottomShiftDown: bottomShiftDown,
      innerW: innerW,
      leftW: leftW,
      rightW: rightW,
      innerGap: innerGap,
      outerPad: outerPad,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      width:
          outerPad + leftW + innerGap + innerW + innerGap + rightW + outerPad,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  static _MathBox _layoutDelimited(
    LatexDelimitedNode node, {
    required double fontSize,
    required Color color,
  }) {
    final bodyBox = _layoutNode(node.body, fontSize: fontSize, color: color);
    final padY = fontSize * 0.07;
    final topExtent = math.max(bodyBox.ascent + padY, fontSize * 0.78);
    final bottomExtent = math.max(bodyBox.descent + padY, fontSize * 0.26);
    final delimHeight = topExtent + bottomExtent;

    final leftW = _delimiterWidth(node.left, fontSize, delimHeight);
    final rightW = _delimiterWidth(node.right, fontSize, delimHeight);
    final innerGap = fontSize * 0.06;

    final leftGap = leftW > 0.0 ? innerGap : 0.0;
    final rightGap = rightW > 0.0 ? innerGap : 0.0;

    return _DelimitedBox(
      left: node.left,
      right: node.right,
      body: bodyBox,
      color: color,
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

  static double _delimiterWidth(String symbol, double fontSize, double height) {
    final trimmed = symbol.trim();
    if (trimmed.isEmpty || trimmed == '.') return 0.0;
    final scaleFactor = (height / (fontSize * 1.1)).clamp(1.0, 1.55);
    return switch (trimmed) {
      '|' => math.max(3.5, fontSize * 0.22),
      '||' || '‖' => math.max(6.0, fontSize * 0.36),
      '{' || '}' => math.max(6.0, fontSize * 0.38 * scaleFactor),
      '[' || ']' => math.max(5.0, fontSize * 0.30 * scaleFactor),
      '(' || ')' => math.max(5.0, fontSize * 0.30 * scaleFactor),
      _ => math.max(5.5, fontSize * 0.34 * scaleFactor),
    };
  }
}

/// [CustomPainter] wrapper around [LatexCanvasRenderer.paint] for embedding
/// equations in [PageObjectItem] and live preview dialogs.
final class LatexPainter extends CustomPainter {
  const LatexPainter({
    required this.latex,
    required this.fontSize,
    required this.color,
    this.fitToBounds = true,
    this.padding = EdgeInsets.zero,
  });

  final String latex;
  final double fontSize;
  final Color color;
  final bool fitToBounds;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = padding.deflateRect(Offset.zero & size);
    if (bounds.isEmpty) return;
    LatexCanvasRenderer.paint(
      canvas,
      bounds,
      latex: latex,
      fontSize: fontSize,
      color: color,
      fitToBounds: fitToBounds,
    );
  }

  @override
  bool shouldRepaint(covariant LatexPainter oldDelegate) =>
      oldDelegate.latex != latex ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.color != color ||
      oldDelegate.fitToBounds != fitToBounds ||
      oldDelegate.padding != padding;
}

sealed class _MathBox {
  const _MathBox({
    required this.width,
    required this.ascent,
    required this.descent,
  });

  final double width;
  final double ascent;
  final double descent;

  double get height => ascent + descent;

  /// Paints this box with its baseline starting at [baselineOrigin].
  void paint(Canvas canvas, Offset baselineOrigin);
}

final class _SpaceBox extends _MathBox {
  const _SpaceBox({
    required super.width,
    required super.ascent,
    required super.descent,
  });

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {}
}

final class _GroupBox extends _MathBox {
  const _GroupBox({
    required this.children,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final List<_MathBox> children;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    var cursorX = baselineOrigin.dx;
    for (final child in children) {
      child.paint(canvas, Offset(cursorX, baselineOrigin.dy));
      cursorX += child.width;
    }
  }
}

final class _TextBox extends _MathBox {
  const _TextBox({
    required this.painter,
    required this.leftPad,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final TextPainter painter;
  final double leftPad;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    painter.paint(
      canvas,
      Offset(baselineOrigin.dx + leftPad, baselineOrigin.dy - ascent),
    );
  }
}

final class _FractionBox extends _MathBox {
  const _FractionBox({
    required this.numerator,
    required this.denominator,
    required this.color,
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

  final _MathBox numerator;
  final _MathBox denominator;
  final Color color;
  final double mathAxis;
  final double barThickness;
  final double barWidth;
  final double outerPad;
  final double numShiftUp;
  final double denShiftDown;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final barLeft = baselineOrigin.dx + outerPad;
    final barY = baselineOrigin.dy - mathAxis;

    final numX = barLeft + (barWidth - numerator.width) * 0.5;
    numerator.paint(canvas, Offset(numX, baselineOrigin.dy - numShiftUp));

    final denX = barLeft + (barWidth - denominator.width) * 0.5;
    denominator.paint(canvas, Offset(denX, baselineOrigin.dy + denShiftDown));

    final barPaint = Paint()
      ..color = color
      ..strokeWidth = barThickness
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    canvas.drawLine(
      Offset(barLeft, barY),
      Offset(barLeft + barWidth, barY),
      barPaint,
    );
  }
}

final class _SqrtBox extends _MathBox {
  const _SqrtBox({
    required this.radicand,
    required this.index,
    required this.color,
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

  final _MathBox radicand;
  final _MathBox? index;
  final Color color;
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

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final rx = baselineOrigin.dx + indexExtraLeft;
    final topY = baselineOrigin.dy - radTopOffset;
    final bottomY = baselineOrigin.dy + radBottomOffset;
    final midY =
        baselineOrigin.dy -
        math.max(fontSize * 0.24, (radTopOffset - radBottomOffset) * 0.35);

    final path = Path()
      ..moveTo(rx, midY + fontSize * 0.04)
      ..lineTo(rx + hookLead, midY - fontSize * 0.03)
      ..lineTo(rx + hookLead + hookDrop, bottomY)
      ..lineTo(rx + radicalW, topY)
      ..lineTo(
        rx + radicalW + innerLeftPad + radicand.width + rightPad * 0.85,
        topY,
      );

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.miter
      ..strokeMiterLimit = 4.0
      ..isAntiAlias = true;
    canvas.drawPath(path, strokePaint);

    if (index != null) {
      final indexX =
          (rx + hookLead + hookDrop * 0.45 - index!.width - fontSize * 0.04)
              .clamp(baselineOrigin.dx, rx + hookLead)
              .toDouble();
      index!.paint(
        canvas,
        Offset(indexX, baselineOrigin.dy - indexBaselineAbove),
      );
    }

    radicand.paint(
      canvas,
      Offset(rx + radicalW + innerLeftPad, baselineOrigin.dy),
    );
  }
}

final class _ScriptBox extends _MathBox {
  const _ScriptBox({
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

  final _MathBox base;
  final _MathBox? superscript;
  final _MathBox? subscript;
  final double gap;
  final double supShift;
  final double subShift;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    base.paint(canvas, baselineOrigin);
    final scriptX = baselineOrigin.dx + base.width + gap;
    superscript?.paint(canvas, Offset(scriptX, baselineOrigin.dy - supShift));
    subscript?.paint(canvas, Offset(scriptX, baselineOrigin.dy + subShift));
  }
}

final class _DelimitedBox extends _MathBox {
  const _DelimitedBox({
    required this.left,
    required this.right,
    required this.body,
    required this.color,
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
  final _MathBox body;
  final Color color;
  final double fontSize;
  final double leftW;
  final double rightW;
  final double leftGap;
  final double rightGap;
  final double topExtent;
  final double bottomExtent;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final topY = baselineOrigin.dy - topExtent;
    final bottomY = baselineOrigin.dy + bottomExtent;

    if (leftW > 0.0) {
      _paintDelimiter(
        canvas,
        symbol: left.trim(),
        rect: Rect.fromLTRB(
          baselineOrigin.dx,
          topY,
          baselineOrigin.dx + leftW,
          bottomY,
        ),
        color: color,
        fontSize: fontSize,
      );
    }

    final bodyX = baselineOrigin.dx + leftW + leftGap;
    body.paint(canvas, Offset(bodyX, baselineOrigin.dy));

    if (rightW > 0.0) {
      final rightX = bodyX + body.width + rightGap;
      _paintDelimiter(
        canvas,
        symbol: right.trim(),
        rect: Rect.fromLTRB(rightX, topY, rightX + rightW, bottomY),
        color: color,
        fontSize: fontSize,
      );
    }
  }

  static void _paintDelimiter(
    Canvas canvas, {
    required String symbol,
    required Rect rect,
    required Color color,
    required double fontSize,
  }) {
    final strokeW = math.max(1.1, fontSize * 0.065);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final l = rect.left + strokeW * 0.5;
    final r = rect.right - strokeW * 0.5;
    final t = rect.top + strokeW * 0.5;
    final b = rect.bottom - strokeW * 0.5;
    final midY = (t + b) * 0.5;
    final midX = (l + r) * 0.5;
    final h = b - t;

    switch (symbol) {
      case '(':
        final path = Path()
          ..moveTo(r, t)
          ..cubicTo(l, t + h * 0.22, l, b - h * 0.22, r, b);
        canvas.drawPath(path, paint);
      case ')':
        final path = Path()
          ..moveTo(l, t)
          ..cubicTo(r, t + h * 0.22, r, b - h * 0.22, l, b);
        canvas.drawPath(path, paint);
      case '[':
        final path = Path()
          ..moveTo(r, t)
          ..lineTo(l + (r - l) * 0.22, t)
          ..lineTo(l + (r - l) * 0.22, b)
          ..lineTo(r, b);
        canvas.drawPath(path, paint);
      case ']':
        final path = Path()
          ..moveTo(l, t)
          ..lineTo(r - (r - l) * 0.22, t)
          ..lineTo(r - (r - l) * 0.22, b)
          ..lineTo(l, b);
        canvas.drawPath(path, paint);
      case '{':
        final path = Path()
          ..moveTo(r, t)
          ..cubicTo(midX, t, midX, midY - h * 0.08, midX, midY - h * 0.06)
          ..quadraticBezierTo(midX, midY, l, midY)
          ..quadraticBezierTo(midX, midY, midX, midY + h * 0.06)
          ..cubicTo(midX, midY + h * 0.08, midX, b, r, b);
        canvas.drawPath(path, paint);
      case '}':
        final path = Path()
          ..moveTo(l, t)
          ..cubicTo(midX, t, midX, midY - h * 0.08, midX, midY - h * 0.06)
          ..quadraticBezierTo(midX, midY, r, midY)
          ..quadraticBezierTo(midX, midY, midX, midY + h * 0.06)
          ..cubicTo(midX, midY + h * 0.08, midX, b, l, b);
        canvas.drawPath(path, paint);
      case '|':
        canvas.drawLine(Offset(midX, t), Offset(midX, b), paint);
      case '||' || '‖':
        final offset = math.max(1.6, (r - l) * 0.22);
        canvas.drawLine(
          Offset(midX - offset, t),
          Offset(midX - offset, b),
          paint,
        );
        canvas.drawLine(
          Offset(midX + offset, t),
          Offset(midX + offset, b),
          paint,
        );
      case '⟨' || '<':
        final path = Path()
          ..moveTo(r, t)
          ..lineTo(l, midY)
          ..lineTo(r, b);
        canvas.drawPath(path, paint);
      case '⟩' || '>':
        final path = Path()
          ..moveTo(l, t)
          ..lineTo(r, midY)
          ..lineTo(l, b);
        canvas.drawPath(path, paint);
      default:
        final tp = TextPainter(
          text: TextSpan(
            text: symbol,
            style: TextStyle(
              fontFamily: LatexCanvasRenderer._mathFontFamily,
              fontFamilyFallback: LatexCanvasRenderer._mathFontFallback,
              fontSize: fontSize,
              color: color,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        if (tp.height > 0.0) {
          final sy = (rect.height / tp.height).clamp(0.8, 3.0);
          canvas.save();
          canvas.translate(rect.center.dx, rect.center.dy);
          canvas.scale(1.0, sy);
          tp.paint(canvas, Offset(-tp.width * 0.5, -tp.height * 0.5));
          canvas.restore();
        }
    }
  }
}

final class _StackedScriptBox extends _MathBox {
  const _StackedScriptBox({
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

  final _MathBox base;
  final _MathBox? superscript;
  final _MathBox? subscript;
  final double leftPad;
  final double contentW;
  final double baseDrop;
  final double supShift;
  final double subShift;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final contentLeft = baselineOrigin.dx + leftPad;
    final baseX = contentLeft + (contentW - base.width) * 0.5;
    base.paint(canvas, Offset(baseX, baselineOrigin.dy + baseDrop));

    if (superscript != null) {
      final supX = contentLeft + (contentW - superscript!.width) * 0.5;
      superscript!.paint(canvas, Offset(supX, baselineOrigin.dy - supShift));
    }
    if (subscript != null) {
      final subX = contentLeft + (contentW - subscript!.width) * 0.5;
      subscript!.paint(canvas, Offset(subX, baselineOrigin.dy + subShift));
    }
  }
}

final class _MatrixBox extends _MathBox {
  const _MatrixBox({
    required this.rows,
    required this.colWidths,
    required this.rowAscents,
    required this.rowDescents,
    required this.colGap,
    required this.rowGap,
    required this.isCases,
    required this.leftDelimiter,
    required this.rightDelimiter,
    required this.color,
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

  final List<List<_MathBox>> rows;
  final List<double> colWidths;
  final List<double> rowAscents;
  final List<double> rowDescents;
  final double colGap;
  final double rowGap;
  final bool isCases;
  final String leftDelimiter;
  final String rightDelimiter;
  final Color color;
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

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final topY = baselineOrigin.dy - topExtent;
    final bottomY = baselineOrigin.dy + bottomExtent;
    final leftStart = baselineOrigin.dx + outerPad;

    if (leftW > 0.0) {
      _DelimitedBox._paintDelimiter(
        canvas,
        symbol: leftDelimiter.trim(),
        rect: Rect.fromLTRB(leftStart, topY, leftStart + leftW, bottomY),
        color: color,
        fontSize: fontSize,
      );
    }

    final contentLeft = leftStart + leftW + leftGap;
    var rowTop = (baselineOrigin.dy - mathAxis) - contentH * 0.5;
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final rowBaselineY = rowTop + rowAscents[r];
      var colX = contentLeft;
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        final cellX = isCases ? colX : colX + (colWidths[c] - cell.width) * 0.5;
        cell.paint(canvas, Offset(cellX, rowBaselineY));
        colX += colWidths[c] + colGap;
      }
      rowTop += rowAscents[r] + rowDescents[r] + rowGap;
    }

    if (rightW > 0.0) {
      final rightX = contentLeft + contentW + rightGap;
      _DelimitedBox._paintDelimiter(
        canvas,
        symbol: rightDelimiter.trim(),
        rect: Rect.fromLTRB(rightX, topY, rightX + rightW, bottomY),
        color: color,
        fontSize: fontSize,
      );
    }
  }
}

final class _AccentBox extends _MathBox {
  const _AccentBox({
    required this.kind,
    required this.body,
    required this.color,
    required this.fontSize,
    required this.accentGap,
    required this.accentHeight,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final LatexAccentKind kind;
  final _MathBox body;
  final Color color;
  final double fontSize;
  final double accentGap;
  final double accentHeight;

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final bodyX = baselineOrigin.dx + (width - body.width) * 0.5;
    body.paint(canvas, Offset(bodyX, baselineOrigin.dy));

    final centerX = baselineOrigin.dx + width * 0.5;
    final accentBottomY = baselineOrigin.dy - body.ascent - accentGap;
    final accentTopY = accentBottomY - accentHeight;
    final accentMidY = (accentTopY + accentBottomY) * 0.5;
    final strokeW = math.max(1.0, fontSize * 0.058);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    switch (kind) {
      case LatexAccentKind.vec:
        final arrowW = math.max(fontSize * 0.48, width * 0.88);
        final x0 = centerX - arrowW * 0.5;
        final x1 = centerX + arrowW * 0.5;
        final headLen = math.min(arrowW * 0.38, math.max(2.6, fontSize * 0.16));
        final headHalfH = math.max(1.8, accentHeight * 0.44);
        canvas.drawLine(
          Offset(x0, accentMidY),
          Offset(x1, accentMidY),
          strokePaint,
        );
        final headPath = Path()
          ..moveTo(x1 - headLen, accentMidY - headHalfH)
          ..lineTo(x1, accentMidY)
          ..lineTo(x1 - headLen, accentMidY + headHalfH);
        canvas.drawPath(headPath, strokePaint);

      case LatexAccentKind.hat:
        final hatW = math.max(fontSize * 0.38, width * 0.80);
        final x0 = centerX - hatW * 0.5;
        final x1 = centerX + hatW * 0.5;
        final hatPath = Path()
          ..moveTo(x0, accentBottomY)
          ..lineTo(centerX, accentTopY)
          ..lineTo(x1, accentBottomY);
        canvas.drawPath(hatPath, strokePaint);

      case LatexAccentKind.overline:
        canvas.drawLine(
          Offset(baselineOrigin.dx, accentMidY),
          Offset(baselineOrigin.dx + width, accentMidY),
          strokePaint,
        );

      case LatexAccentKind.bar:
        final barW = math.max(fontSize * 0.34, width * 0.68);
        canvas.drawLine(
          Offset(centerX - barW * 0.5, accentMidY),
          Offset(centerX + barW * 0.5, accentMidY),
          strokePaint,
        );

      case LatexAccentKind.dot:
        final r = math.max(1.1, fontSize * 0.065);
        canvas.drawCircle(Offset(centerX, accentMidY), r, fillPaint);

      case LatexAccentKind.ddot:
        final r = math.max(1.05, fontSize * 0.06);
        final dx = math.max(r * 2.1, fontSize * 0.13);
        canvas.drawCircle(Offset(centerX - dx, accentMidY), r, fillPaint);
        canvas.drawCircle(Offset(centerX + dx, accentMidY), r, fillPaint);

      case LatexAccentKind.tilde:
        final tildeW = math.max(fontSize * 0.42, width * 0.80);
        final x0 = centerX - tildeW * 0.5;
        final x1 = centerX + tildeW * 0.5;
        final amp = math.max(1.6, accentHeight * 0.48);
        final tildePath = Path()
          ..moveTo(x0, accentMidY + amp * 0.25)
          ..cubicTo(
            x0 + tildeW * 0.25,
            accentMidY - amp * 1.55,
            x0 + tildeW * 0.75,
            accentMidY + amp * 1.55,
            x1,
            accentMidY - amp * 0.25,
          );
        canvas.drawPath(tildePath, strokePaint);
    }
  }
}

final class _BinomBox extends _MathBox {
  const _BinomBox({
    required this.top,
    required this.bottom,
    required this.color,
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

  final _MathBox top;
  final _MathBox bottom;
  final Color color;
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

  @override
  void paint(Canvas canvas, Offset baselineOrigin) {
    final topY = baselineOrigin.dy - topExtent;
    final bottomY = baselineOrigin.dy + bottomExtent;
    final leftStart = baselineOrigin.dx + outerPad;

    _DelimitedBox._paintDelimiter(
      canvas,
      symbol: '(',
      rect: Rect.fromLTRB(leftStart, topY, leftStart + leftW, bottomY),
      color: color,
      fontSize: fontSize,
    );

    final innerLeft = leftStart + leftW + innerGap;
    final topX = innerLeft + (innerW - top.width) * 0.5;
    top.paint(canvas, Offset(topX, baselineOrigin.dy - topShiftUp));

    final bottomX = innerLeft + (innerW - bottom.width) * 0.5;
    bottom.paint(canvas, Offset(bottomX, baselineOrigin.dy + bottomShiftDown));

    final rightStart = innerLeft + innerW + innerGap;
    _DelimitedBox._paintDelimiter(
      canvas,
      symbol: ')',
      rect: Rect.fromLTRB(rightStart, topY, rightStart + rightW, bottomY),
      color: color,
      fontSize: fontSize,
    );
  }
}
