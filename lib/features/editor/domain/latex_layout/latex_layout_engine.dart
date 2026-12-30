// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Backend-agnostic pure-Dart mathematical layout engine shared by InkNotes'
/// Flutter Canvas painter (`LatexCanvasRenderer`) and vector PDF exporter
/// (`PdfLatexRenderer`).
///
/// Transforms an immutable [LatexNode] AST into an immutable [LatexLayoutBox]
/// tree using only a pluggable [LatexGlyphMeasurer] — zero Flutter UI or PDF
/// dependencies.
library;

import 'dart:math' as math;

import '../latex/latex_ast.dart';
import '../latex/latex_symbols.dart';
import 'latex_layout_boxes.dart';
import 'latex_layout_metrics.dart';
import 'latex_layout_structures.dart';

export 'latex_layout_boxes.dart';
export 'latex_layout_metrics.dart';

/// Shared pure-Dart mathematical typesetting layout engine.
abstract final class LatexLayoutEngine {
  /// Lays out [node] at [fontSize] using [measurer] to measure leaf text runs.
  static LatexLayoutBox layout(
    LatexNode node, {
    required double fontSize,
    required LatexGlyphMeasurer measurer,
    bool isLeadingInGroup = false,
  }) {
    if (!fontSize.isFinite || fontSize <= 0.0) {
      return const LatexSpaceBox(width: 0.0, ascent: 0.0, descent: 0.0);
    }
    LatexLayoutBox recurse(LatexNode child, {required double fontSize}) =>
        layout(child, fontSize: fontSize, measurer: measurer);

    return switch (node) {
      LatexGroupNode group => _layoutGroup(
        group,
        fontSize: fontSize,
        measurer: measurer,
      ),
      LatexTextNode text => _layoutText(
        text,
        fontSize: fontSize,
        measurer: measurer,
        isLeadingInGroup: isLeadingInGroup,
      ),
      LatexFractionNode frac => LatexLayoutStructures.layoutFraction(
        frac,
        fontSize: fontSize,
        layoutChild: recurse,
      ),
      LatexSqrtNode sqrtNode => LatexLayoutStructures.layoutSqrt(
        sqrtNode,
        fontSize: fontSize,
        layoutChild: recurse,
      ),
      LatexScriptNode script => _layoutScript(
        script,
        fontSize: fontSize,
        measurer: measurer,
      ),
      LatexDelimitedNode delim => LatexLayoutStructures.layoutDelimited(
        delim,
        fontSize: fontSize,
        layoutChild: recurse,
      ),
      LatexSpaceNode space => LatexSpaceBox(
        width: math.max(0.0, space.emWidth * fontSize),
        ascent: LatexLayoutMetrics.defaultAscent(fontSize),
        descent: LatexLayoutMetrics.defaultDescent(fontSize),
      ),
      LatexMatrixNode matrix => LatexLayoutStructures.layoutMatrix(
        matrix,
        fontSize: fontSize,
        layoutChild: recurse,
      ),
      LatexAccentNode accent => LatexLayoutStructures.layoutAccent(
        accent,
        fontSize: fontSize,
        layoutChild: recurse,
      ),
      LatexBinomNode binom => LatexLayoutStructures.layoutBinom(
        binom,
        fontSize: fontSize,
        layoutChild: recurse,
      ),
    };
  }

  static LatexLayoutBox _layoutGroup(
    LatexGroupNode group, {
    required double fontSize,
    required LatexGlyphMeasurer measurer,
  }) {
    if (group.children.isEmpty) {
      return LatexSpaceBox(
        width: 0.0,
        ascent: LatexLayoutMetrics.defaultAscent(fontSize),
        descent: LatexLayoutMetrics.defaultDescent(fontSize),
      );
    }

    final boxes = <LatexLayoutBox>[];
    var totalWidth = 0.0;
    var maxAscent = LatexLayoutMetrics.defaultAscent(fontSize);
    var maxDescent = LatexLayoutMetrics.defaultDescent(fontSize);

    for (var i = 0; i < group.children.length; i++) {
      final child = group.children[i];
      final prevIsOperator =
          i > 0 &&
          group.children[i - 1] is LatexTextNode &&
          (group.children[i - 1] as LatexTextNode).isOperator;
      final childBox = layout(
        child,
        fontSize: fontSize,
        measurer: measurer,
        isLeadingInGroup: i == 0 || prevIsOperator,
      );
      boxes.add(childBox);
      totalWidth += childBox.width;
      if (childBox.ascent > maxAscent) maxAscent = childBox.ascent;
      if (childBox.descent > maxDescent) maxDescent = childBox.descent;
    }

    return LatexGroupBox(
      children: boxes,
      width: totalWidth,
      ascent: maxAscent,
      descent: maxDescent,
    );
  }

  static LatexLayoutBox _layoutText(
    LatexTextNode node, {
    required double fontSize,
    required LatexGlyphMeasurer measurer,
    required bool isLeadingInGroup,
    bool suppressPadding = false,
    bool isStackedLimitBase = false,
  }) {
    if (node.text.isEmpty) {
      return LatexSpaceBox(
        width: 0.0,
        ascent: LatexLayoutMetrics.defaultAscent(fontSize),
        descent: LatexLayoutMetrics.defaultDescent(fontSize),
      );
    }

    final measured = measurer.measureText(
      node,
      fontSize: fontSize,
      isStackedLimitBase: isStackedLimitBase,
    );
    final (leftPad, rightPad) = suppressPadding
        ? (0.0, 0.0)
        : LatexLayoutMetrics.textPadding(
            node,
            fontSize: fontSize,
            isLeadingInGroup: isLeadingInGroup,
          );

    return LatexTextBox(
      text: node.text,
      fontSize: fontSize,
      isMathItalic: node.isMathItalic,
      isOperator: node.isOperator,
      isFunction: node.isFunction,
      leftPad: leftPad,
      rightPad: rightPad,
      contentWidth: measured.width,
      glyphPayload: measured.payload,
      width: leftPad + measured.width + rightPad,
      ascent: measured.ascent,
      descent: measured.descent,
    );
  }

  static LatexLayoutBox _layoutScript(
    LatexScriptNode node, {
    required double fontSize,
    required LatexGlyphMeasurer measurer,
  }) {
    if (node.stackLimits &&
        (node.superscript != null || node.subscript != null)) {
      return _layoutStackedScript(node, fontSize: fontSize, measurer: measurer);
    }

    final baseBox = layout(node.base, fontSize: fontSize, measurer: measurer);
    final scriptSize = math.max(6.0, fontSize * 0.68);
    final supBox = node.superscript != null
        ? layout(node.superscript!, fontSize: scriptSize, measurer: measurer)
        : null;
    final subBox = node.subscript != null
        ? layout(node.subscript!, fontSize: scriptSize, measurer: measurer)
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

    return LatexScriptBox(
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

  static LatexLayoutBox _layoutStackedScript(
    LatexScriptNode node, {
    required double fontSize,
    required LatexGlyphMeasurer measurer,
  }) {
    final baseNode = node.base;
    final isLargeOp =
        baseNode is LatexTextNode &&
        LatexSymbols.largeOperatorChars.contains(baseNode.text);
    final baseFontSize = isLargeOp ? fontSize * 1.38 : fontSize;
    final baseBox = baseNode is LatexTextNode
        ? _layoutText(
            baseNode,
            fontSize: baseFontSize,
            measurer: measurer,
            isLeadingInGroup: true,
            suppressPadding: true,
            isStackedLimitBase: isLargeOp,
          )
        : layout(baseNode, fontSize: baseFontSize, measurer: measurer);

    final scriptSize = math.max(6.0, fontSize * 0.64);
    final supBox = node.superscript != null
        ? layout(node.superscript!, fontSize: scriptSize, measurer: measurer)
        : null;
    final subBox = node.subscript != null
        ? layout(node.subscript!, fontSize: scriptSize, measurer: measurer)
        : null;

    final mathAxis = LatexLayoutMetrics.mathAxis(fontSize);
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
        : math.max(LatexLayoutMetrics.defaultAscent(fontSize), baseTopAbove);
    final descent = subBox != null
        ? subShift + subBox.descent
        : math.max(
            LatexLayoutMetrics.defaultDescent(fontSize),
            baseBottomBelow,
          );

    final contentW = math.max(
      baseBox.width,
      math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0),
    );
    final leftPad = isLargeOp ? fontSize * 0.14 : fontSize * 0.08;
    final rightPad = isLargeOp ? fontSize * 0.16 : fontSize * 0.14;

    return LatexStackedScriptBox(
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
}
