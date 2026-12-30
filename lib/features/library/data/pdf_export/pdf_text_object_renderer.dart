// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../../core/document_model/document_model.dart';
import 'pdf_latex_renderer.dart';
import 'pdf_objects_renderer.dart';

/// Pure-Dart vector PDF renderer for rich-text [TextPageObject]s supporting
/// box background/border, `Sans` / `Serif` / `Mono` Type-1 font families,
/// underline, strikethrough, text highlights, inline [TextStyleSpan]s,
/// checked-checklist visual strikethrough, alignment, and rotation.
///
/// Strictly pure-Dart: zero `dart:ui` or Flutter imports so it runs safely
/// inside the background PDF isolate.
abstract final class PdfTextObjectRenderer {
  /// Builds a positioned, optionally rotated `package:pdf` widget for [obj],
  /// or `null` if [obj] has no visible text, background, or border.
  static pw.Widget? buildPositionedTextWidget(
    TextPageObject obj, {
    required bool isDarkSurface,
  }) {
    final hasBoxChrome =
        obj.backgroundColorValue != null || obj.borderColorValue != null;
    if (obj.text.isEmpty && !hasBoxChrome) return null;
    if (!obj.x.isFinite ||
        !obj.y.isFinite ||
        !obj.width.isFinite ||
        !obj.height.isFinite ||
        obj.width <= 0.0 ||
        obj.height <= 0.0) {
      return null;
    }

    final align = switch (obj.align) {
      TextObjectAlign.left => pw.TextAlign.left,
      TextObjectAlign.center => pw.TextAlign.center,
      TextObjectAlign.right => pw.TextAlign.right,
    };

    final bgColor = obj.backgroundColorValue != null
        ? _argbToPdfColor(obj.backgroundColorValue!)
        : null;
    final borderColor = obj.borderColorValue != null
        ? _argbToPdfColor(obj.borderColorValue!)
        : null;

    final decoration = hasBoxChrome
        ? pw.BoxDecoration(
            color: bgColor,
            border: borderColor != null
                ? pw.Border.all(color: borderColor, width: 1.2)
                : null,
            borderRadius: pw.BorderRadius.circular(6),
          )
        : null;

    final spanChildren = _buildInlineSpans(obj, isDarkSurface: isDarkSurface);

    return pw.Positioned(
      left: obj.x,
      top: obj.y,
      child: PdfObjectsRenderer.maybeRotateWidget(
        obj.rotationRadians,
        pw.Container(
          width: obj.width,
          height: obj.height,
          padding: const pw.EdgeInsets.all(6),
          decoration: decoration,
          child: spanChildren.isEmpty
              ? pw.SizedBox.shrink()
              : pw.RichText(
                  textAlign: align,
                  text: pw.TextSpan(children: spanChildren),
                ),
        ),
      ),
    );
  }

  static List<pw.InlineSpan> _buildInlineSpans(
    TextPageObject obj, {
    required bool isDarkSurface,
  }) {
    if (obj.text.isEmpty) return const <pw.InlineSpan>[];

    final runs = TextSpanOperations.resolveRuns(obj);
    final checkedRanges = TextSpanOperations.checkedChecklistBodyRanges(
      obj.text,
    );
    final spans = <pw.InlineSpan>[];

    for (final run in runs) {
      final subRanges = _splitByCheckedRanges(run, checkedRanges);
      for (final seg in subRanges) {
        final rawText = obj.text.substring(seg.start, seg.end);
        final safeText = sanitizeForPdfType1(rawText);
        if (safeText.isEmpty) continue;

        final argb = run.resolvedColorArgb(isDarkBackground: isDarkSurface);
        final baseColor = _argbToPdfColor(argb);
        final effectiveColor = seg.isChecked
            ? PdfColor(baseColor.red, baseColor.green, baseColor.blue, 0.62)
            : baseColor;

        final decs = <pw.TextDecoration>[
          if (run.isUnderline) pw.TextDecoration.underline,
          if (run.isStrikethrough || seg.isChecked)
            pw.TextDecoration.lineThrough,
        ];
        final decoration = decs.isEmpty
            ? pw.TextDecoration.none
            : pw.TextDecoration.combine(decs);

        final highlightBg = run.highlightColorValue != null
            ? pw.BoxDecoration(color: _argbToPdfColor(run.highlightColorValue!))
            : null;

        spans.add(
          pw.TextSpan(
            text: safeText,
            style: pw.TextStyle(
              font: _resolvePdfFont(
                family: run.fontFamily,
                isBold: run.isBold,
                isItalic: run.isItalic,
              ),
              fontSize: run.fontSize,
              color: effectiveColor,
              decoration: decoration,
              decorationColor: effectiveColor,
              background: highlightBg,
              lineSpacing: run.fontSize * 0.28,
            ),
          ),
        );
      }
    }
    return spans;
  }

  static pw.Font _resolvePdfFont({
    required TextObjectFontFamily family,
    required bool isBold,
    required bool isItalic,
  }) => switch (family) {
    TextObjectFontFamily.sans => switch ((isBold, isItalic)) {
      (true, true) => pw.Font.helveticaBoldOblique(),
      (true, false) => pw.Font.helveticaBold(),
      (false, true) => pw.Font.helveticaOblique(),
      (false, false) => pw.Font.helvetica(),
    },
    TextObjectFontFamily.serif => switch ((isBold, isItalic)) {
      (true, true) => pw.Font.timesBoldItalic(),
      (true, false) => pw.Font.timesBold(),
      (false, true) => pw.Font.timesItalic(),
      (false, false) => pw.Font.times(),
    },
    TextObjectFontFamily.mono => switch ((isBold, isItalic)) {
      (true, true) => pw.Font.courierBoldOblique(),
      (true, false) => pw.Font.courierBold(),
      (false, true) => pw.Font.courierOblique(),
      (false, false) => pw.Font.courier(),
    },
  };

  static PdfColor _argbToPdfColor(int argb) {
    final a = ((argb >> 24) & 0xFF) / 255.0;
    final r = ((argb >> 16) & 0xFF) / 255.0;
    final g = ((argb >> 8) & 0xFF) / 255.0;
    final b = (argb & 0xFF) / 255.0;
    return PdfColor(r, g, b, a);
  }

  /// Builds a positioned, optionally rotated `package:pdf` widget for a
  /// [StickyNotePageObject] with full WinAnsi sanitization (preserving line
  /// breaks) and finite positive dimension validation.
  static pw.Widget? buildPositionedStickyNoteWidget(StickyNotePageObject obj) {
    if (!obj.x.isFinite ||
        !obj.y.isFinite ||
        !obj.width.isFinite ||
        !obj.height.isFinite ||
        obj.width <= 0.0 ||
        obj.height <= 0.0) {
      return null;
    }
    final safeFontSize = obj.fontSize.isFinite && obj.fontSize > 0.0
        ? obj.fontSize
        : 12.0;
    final safeText = sanitizeForPdfType1(obj.text);

    return pw.Positioned(
      left: obj.x,
      top: obj.y,
      child: PdfObjectsRenderer.maybeRotateWidget(
        obj.rotationRadians,
        pw.Container(
          width: obj.width,
          height: obj.height,
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(obj.noteColor.fillArgb),
            border: pw.Border.all(
              color: PdfColor.fromInt(obj.noteColor.borderArgb),
              width: 1.0,
            ),
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: safeText.isEmpty
              ? pw.SizedBox.shrink()
              : pw.Text(
                  safeText,
                  style: pw.TextStyle(
                    fontSize: safeFontSize,
                    color: const PdfColor.fromInt(0xFF1E293B),
                  ),
                ),
        ),
      ),
    );
  }

  /// Sanitizes text for PDF Type-1 Latin-1 encoding while preserving line
  /// breaks, crisp bullets (`-`), and readable checklist glyphs (`[ ]` / `[x]`).
  static String sanitizeForPdfType1(String input) {
    final replaced = input
        .replaceAll('☐', '[ ]')
        .replaceAll('☑', '[x]')
        .replaceAll('•', '-')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final buf = StringBuffer();
    final lines = replaced.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) buf.write('\n');
      final line = lines[i];
      for (final rune in line.runes) {
        if (rune == 0x09) {
          buf.write('  ');
        } else {
          buf.write(
            PdfLatexRenderer.sanitizeWinAnsi(String.fromCharCode(rune)),
          );
        }
      }
    }
    return buf.toString();
  }

  static List<({int start, int end, bool isChecked})> _splitByCheckedRanges(
    ResolvedTextRun run,
    List<({int start, int end})> checkedRanges,
  ) {
    if (checkedRanges.isEmpty) {
      return <({int start, int end, bool isChecked})>[
        (start: run.start, end: run.end, isChecked: false),
      ];
    }
    final out = <({int start, int end, bool isChecked})>[];
    var cursor = run.start;
    for (final chk in checkedRanges) {
      if (chk.end <= cursor) continue;
      if (chk.start >= run.end) break;
      final ovStart = math.max(cursor, chk.start);
      final ovEnd = math.min(run.end, chk.end);
      if (ovStart > cursor) {
        out.add((start: cursor, end: ovStart, isChecked: false));
      }
      if (ovEnd > ovStart) {
        out.add((start: ovStart, end: ovEnd, isChecked: true));
      }
      cursor = ovEnd;
    }
    if (cursor < run.end) {
      out.add((start: cursor, end: run.end, isChecked: false));
    }
    return out;
  }
}
