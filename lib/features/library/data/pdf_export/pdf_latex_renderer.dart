// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:pdf/pdf.dart';

import '../../../editor/domain/latex/latex_symbols.dart';
import '../../../editor/domain/latex_engine.dart';
import '../../../editor/domain/latex_layout/latex_layout_engine.dart';
import 'pdf_latex_math_boxes.dart';
import 'pdf_latex_winansi.dart';

export 'pdf_latex_math_boxes.dart';

/// Pure-Dart vector PDF layout & renderer facade for [LatexNode] trees driven
/// by the shared [LatexLayoutEngine].
///
/// When a TrueType Unicode mathematical font ([PdfTtfFont], e.g. STIX Two Math)
/// is provided via `mathFont` (or `romanFont`), renders Greek letters, STEM
/// operators, and blackboard-bold sets natively as embedded Unicode glyphs while
/// keeping ASCII math variables in `Times-Italic`. When falling back to
/// Standard 14 Type-1 fonts, renders non-WinAnsi symbols via crisp vector paths
/// ([PdfVectorGlyphSegment]) and sanitizes remaining runes to WinAnsi so
/// `package:pdf` never throws on Unicode characters.
abstract final class PdfLatexRenderer {
  /// Lays out [node] at [fontSize] using the shared [LatexLayoutEngine] and
  /// returns a paintable [PdfMathBox].
  static PdfMathBox layout(
    LatexNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    PdfFont? mathFont,
    bool isLeadingInGroup = false,
  }) {
    final measurer = PdfLatexGlyphMeasurer(
      romanFont: romanFont,
      italicFont: italicFont,
      mathFont: mathFont,
    );
    final box = LatexLayoutEngine.layout(
      node,
      fontSize: fontSize,
      measurer: measurer,
      isLeadingInGroup: isLeadingInGroup,
    );
    return PdfMathBox(box);
  }

  /// Maps Unicode Greek/math symbols to clean WinAnsi / Latin-1 characters so
  /// built-in Type-1 PDF fonts (`Times`, `Helvetica`) never throw on Unicode.
  static String sanitizeWinAnsi(String input) =>
      PdfLatexWinAnsi.sanitize(input);
}

/// `package:pdf` [PdfFont]-backed implementation of [LatexGlyphMeasurer].
///
/// Segments each [LatexTextNode] into embedded font runs and vector-glyph
/// fallbacks once during layout, attaching the pre-segmented
/// `List<PdfTextSegment>` in [LatexMeasuredGlyph.payload].
final class PdfLatexGlyphMeasurer implements LatexGlyphMeasurer {
  const PdfLatexGlyphMeasurer({
    required this.romanFont,
    required this.italicFont,
    this.mathFont,
  });

  final PdfFont romanFont;
  final PdfFont italicFont;
  final PdfFont? mathFont;

  @override
  LatexMeasuredGlyph measureText(
    LatexTextNode node, {
    required double fontSize,
    bool isStackedLimitBase = false,
  }) {
    final PdfTtfFont? unicodeMathFont = mathFont is PdfTtfFont
        ? mathFont as PdfTtfFont
        : (romanFont is PdfTtfFont ? romanFont as PdfTtfFont : null);
    final fallbackFont = node.isMathItalic ? italicFont : romanFont;
    final isStandaloneLargeOp =
        !isStackedLimitBase &&
        node.isOperator &&
        LatexSymbols.largeOperatorChars.contains(node.text.trim());
    final effectiveSize = isStandaloneLargeOp && unicodeMathFont != null
        ? fontSize * 1.26
        : fontSize;

    final segments = <PdfTextSegment>[];
    final textBuffer = StringBuffer();
    PdfFont? activeRunFont;
    var activeRunNeedsSanitize = false;

    void flushTextRun() {
      if (textBuffer.isEmpty || activeRunFont == null) return;
      final raw = textBuffer.toString();
      textBuffer.clear();
      final runFont = activeRunFont!;
      final runText = activeRunNeedsSanitize || runFont is! PdfTtfFont
          ? PdfLatexWinAnsi.sanitize(raw)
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

      segments.add(
        PdfFontTextSegment(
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
        } else if (PdfVectorGlyphSegment.isSupported(ch)) {
          flushTextRun();
          segments.add(PdfVectorGlyphSegment.create(ch, fontSize));
        } else {
          appendRune(ch, fallbackFont, sanitize: true);
        }
      } else {
        // Type-1 fallback path: vector glyphs for key math symbols + WinAnsi.
        if (PdfVectorGlyphSegment.isSupported(ch)) {
          flushTextRun();
          segments.add(PdfVectorGlyphSegment.create(ch, fontSize));
        } else {
          appendRune(ch, fallbackFont, sanitize: true);
        }
      }
    }
    flushTextRun();

    if (segments.isEmpty) {
      return LatexMeasuredGlyph(
        width: 0.0,
        ascent: LatexLayoutMetrics.defaultAscent(fontSize),
        descent: LatexLayoutMetrics.defaultDescent(fontSize),
      );
    }

    var totalWidth = 0.0;
    var maxAscent = LatexLayoutMetrics.defaultAscent(fontSize);
    var maxDescent = LatexLayoutMetrics.defaultDescent(fontSize);
    for (final seg in segments) {
      totalWidth += seg.width;
      if (seg.ascent > maxAscent) maxAscent = seg.ascent;
      if (seg.descent > maxDescent) maxDescent = seg.descent;
    }

    return LatexMeasuredGlyph(
      width: totalWidth,
      ascent: maxAscent,
      descent: maxDescent,
      payload: segments,
    );
  }
}
