// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../document_model/document_model.dart';
import '../text/bidi_text_utils.dart';

/// Shared Flutter text-style and [TextSpan] builder for [TextPageObject],
/// guaranteeing identical rendering across live [TextField] editing, static
/// display, drag previews, screenshots, and raster PDF exports.
abstract final class TextBoxRichStyleHelper {
  static const double lineHeight = 1.3;

  static String? flutterFontFamily(TextObjectFontFamily family) =>
      switch (family) {
        TextObjectFontFamily.sans => null,
        TextObjectFontFamily.serif => 'Georgia',
        TextObjectFontFamily.mono => 'Consolas',
      };

  static List<String>? flutterFontFallback(TextObjectFontFamily family) =>
      switch (family) {
        TextObjectFontFamily.sans => null,
        TextObjectFontFamily.serif => const <String>[
          'Times New Roman',
          'Noto Serif',
          'serif',
        ],
        TextObjectFontFamily.mono => const <String>[
          'SF Mono',
          'Roboto Mono',
          'monospace',
        ],
      };

  static TextAlign flutterTextAlign(TextObjectAlign align) => switch (align) {
    TextObjectAlign.left => TextAlign.left,
    TextObjectAlign.center => TextAlign.center,
    TextObjectAlign.right => TextAlign.right,
  };

  /// Resolves the effective [TextDirection] for [obj] using Unicode UAX #9
  /// first-strong detection.
  static TextDirection resolveTextDirection(
    TextPageObject obj, {
    TextDirection fallback = TextDirection.ltr,
  }) => detectTextDirection(obj.text, fallback: fallback);

  /// Resolves [align] with BiDi awareness so default-aligned (`left`) RTL text
  /// starts cleanly on the right edge while centered and end-aligned text
  /// mirror predictably.
  static TextAlign resolveTextAlign(
    TextObjectAlign align, {
    required TextDirection textDirection,
  }) => switch (align) {
    TextObjectAlign.left =>
      textDirection == TextDirection.rtl ? TextAlign.right : TextAlign.left,
    TextObjectAlign.center => TextAlign.center,
    TextObjectAlign.right =>
      textDirection == TextDirection.rtl ? TextAlign.left : TextAlign.right,
  };

  static TextDecoration? combineDecoration({
    required bool isUnderline,
    required bool isStrikethrough,
  }) {
    if (!isUnderline && !isStrikethrough) return null;
    if (isUnderline && isStrikethrough) {
      return TextDecoration.combine(const <TextDecoration>[
        TextDecoration.underline,
        TextDecoration.lineThrough,
      ]);
    }
    return isUnderline ? TextDecoration.underline : TextDecoration.lineThrough;
  }

  static TextStyle buildBaseTextStyle(
    TextPageObject obj, {
    required bool isDarkBackground,
  }) {
    final textColor = Color(
      obj.resolvedColorArgb(isDarkBackground: isDarkBackground),
    );
    return TextStyle(
      fontSize: obj.fontSize,
      fontWeight: obj.isBold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: obj.isItalic ? FontStyle.italic : FontStyle.normal,
      decoration: combineDecoration(
        isUnderline: obj.isUnderline,
        isStrikethrough: obj.isStrikethrough,
      ),
      decorationColor: textColor,
      color: textColor,
      backgroundColor: obj.highlightColorValue != null
          ? Color(obj.highlightColorValue!)
          : null,
      fontFamily: flutterFontFamily(obj.fontFamily),
      fontFamilyFallback: flutterFontFallback(obj.fontFamily),
      height: lineHeight,
    );
  }

  /// Builds a rich [TextSpan] for [obj] honoring every [TextStyleSpan] plus
  /// checked-checklist visual strikethrough on `☑ ` lines.
  static TextSpan buildRichTextSpan(
    TextPageObject obj, {
    required bool isDarkBackground,
    TextStyle? baseStyleOverride,
  }) {
    final baseStyle =
        baseStyleOverride ??
        buildBaseTextStyle(obj, isDarkBackground: isDarkBackground);
    final text = obj.text;
    if (text.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }

    final runs = TextSpanOperations.resolveRuns(obj);
    final checkedRanges = TextSpanOperations.checkedChecklistBodyRanges(text);

    final children = <TextSpan>[];
    for (final run in runs) {
      final subRanges = _splitRunByCheckedRanges(run, checkedRanges);
      for (final seg in subRanges) {
        final rawColor = Color(
          run.resolvedColorArgb(isDarkBackground: isDarkBackground),
        );
        final effectiveColor = seg.isChecked
            ? rawColor.withValues(alpha: 0.62)
            : rawColor;
        final decoration = combineDecoration(
          isUnderline: run.isUnderline,
          isStrikethrough: run.isStrikethrough || seg.isChecked,
        );
        children.add(
          TextSpan(
            text: text.substring(seg.start, seg.end),
            style: TextStyle(
              fontSize: run.fontSize,
              fontWeight: run.isBold ? FontWeight.w700 : FontWeight.w400,
              fontStyle: run.isItalic ? FontStyle.italic : FontStyle.normal,
              decoration: decoration,
              decorationColor: effectiveColor,
              color: effectiveColor,
              backgroundColor: run.highlightColorValue != null
                  ? Color(run.highlightColorValue!)
                  : null,
              fontFamily: flutterFontFamily(run.fontFamily),
              fontFamilyFallback: flutterFontFallback(run.fontFamily),
              height: lineHeight,
            ),
          ),
        );
      }
    }

    return TextSpan(style: baseStyle, children: children);
  }

  static List<({int start, int end, bool isChecked})> _splitRunByCheckedRanges(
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
