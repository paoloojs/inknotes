// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'page_object.dart';
import 'text_style_span.dart';

/// Pure-Dart rich-text span normalization, split/merge, edit shifting, and
/// run resolution shared by live Flutter editing and vector PDF export.
abstract final class TextSpanOperations {
  /// Clamps [spans] to `[0, textLength]`, resolves overlaps (later spans take
  /// precedence on conflicting fields while preserving orthogonal overrides),
  /// and merges adjacent spans with identical styles.
  static List<TextStyleSpan> normalize(
    List<TextStyleSpan> spans,
    int textLength,
  ) {
    if (textLength <= 0 || spans.isEmpty) {
      return const <TextStyleSpan>[];
    }

    final clamped = <TextStyleSpan>[];
    final boundarySet = <int>{};
    for (final span in spans) {
      if (!span.hasOverrides) continue;
      final s = span.start.clamp(0, textLength);
      final e = span.end.clamp(0, textLength);
      if (e <= s) continue;
      clamped.add(span.copyWith(start: s, end: e));
      boundarySet
        ..add(s)
        ..add(e);
    }
    if (clamped.isEmpty) return const <TextStyleSpan>[];

    final boundaries = boundarySet.toList()..sort();
    final merged = <TextStyleSpan>[];
    for (var i = 0; i + 1 < boundaries.length; i++) {
      final segStart = boundaries[i];
      final segEnd = boundaries[i + 1];
      if (segEnd <= segStart) continue;

      TextStyleSpan? acc;
      for (final span in clamped) {
        if (span.start <= segStart && span.end >= segEnd) {
          acc = span.layerOver(acc, rangeStart: segStart, rangeEnd: segEnd);
        }
      }
      if (acc == null || !acc.hasOverrides) continue;

      if (merged.isNotEmpty &&
          merged.last.end == acc.start &&
          merged.last.hasSameStyleAs(acc)) {
        merged[merged.length - 1] = merged.last.copyWith(end: acc.end);
      } else {
        merged.add(acc);
      }
    }
    return List<TextStyleSpan>.unmodifiable(merged);
  }

  /// Strips span overrides that redundantly match [base]'s box-level style.
  static List<TextStyleSpan> pruneRedundant(
    List<TextStyleSpan> spans,
    TextPageObject base,
  ) {
    if (spans.isEmpty) return const <TextStyleSpan>[];
    final cleaned = <TextStyleSpan>[];
    for (final span in spans) {
      final effectiveHighlight = span.highlightColorValue == 0
          ? (base.highlightColorValue == null ? null : 0)
          : (span.highlightColorValue == base.highlightColorValue
                ? null
                : span.highlightColorValue);
      final pruned = TextStyleSpan(
        start: span.start,
        end: span.end,
        isBold: span.isBold == base.isBold ? null : span.isBold,
        isItalic: span.isItalic == base.isItalic ? null : span.isItalic,
        isUnderline: span.isUnderline == base.isUnderline
            ? null
            : span.isUnderline,
        isStrikethrough: span.isStrikethrough == base.isStrikethrough
            ? null
            : span.isStrikethrough,
        colorValue:
            (!base.colorFollowsTheme && span.colorValue == base.colorArgb)
            ? null
            : span.colorValue,
        highlightColorValue: effectiveHighlight,
        fontSize: span.fontSize == base.fontSize ? null : span.fontSize,
        fontFamily: span.fontFamily == base.fontFamily ? null : span.fontFamily,
      );
      if (pruned.hasOverrides) cleaned.add(pruned);
    }
    return normalize(cleaned, base.text.length);
  }

  /// Applies style overrides or clears to `[start, end)` by splitting any
  /// straddling spans, updating the covered range, and merging adjacent runs.
  static List<TextStyleSpan> applyStyle(
    List<TextStyleSpan> spans, {
    required int textLength,
    required int start,
    required int end,
    bool? isBold,
    bool? isItalic,
    bool? isUnderline,
    bool? isStrikethrough,
    int? colorValue,
    bool clearColor = false,
    int? highlightColorValue,
    bool clearHighlight = false,
    double? fontSize,
    bool clearFontSize = false,
    TextObjectFontFamily? fontFamily,
    bool clearFontFamily = false,
  }) {
    if (textLength <= 0) return const <TextStyleSpan>[];
    final s = math.min(start, end).clamp(0, textLength);
    final e = math.max(start, end).clamp(0, textLength);
    if (e <= s) return normalize(spans, textLength);

    final normalized = normalize(spans, textLength);
    final output = <TextStyleSpan>[];
    var cursor = s;

    TextStyleSpan mutate(TextStyleSpan? existing, int segStart, int segEnd) {
      return TextStyleSpan(
        start: segStart,
        end: segEnd,
        isBold: isBold ?? existing?.isBold,
        isItalic: isItalic ?? existing?.isItalic,
        isUnderline: isUnderline ?? existing?.isUnderline,
        isStrikethrough: isStrikethrough ?? existing?.isStrikethrough,
        colorValue: clearColor ? null : (colorValue ?? existing?.colorValue),
        highlightColorValue: clearHighlight
            ? 0
            : (highlightColorValue ?? existing?.highlightColorValue),
        fontSize: clearFontSize ? null : (fontSize ?? existing?.fontSize),
        fontFamily: clearFontFamily
            ? null
            : (fontFamily ?? existing?.fontFamily),
      );
    }

    for (final span in normalized) {
      if (span.end <= s || span.start >= e) {
        output.add(span);
        continue;
      }
      if (span.start < s) output.add(span.copyWith(end: s));
      final overlapStart = math.max(span.start, s);
      final overlapEnd = math.min(span.end, e);
      if (cursor < overlapStart) {
        final gap = mutate(null, cursor, overlapStart);
        if (gap.hasOverrides) output.add(gap);
      }
      final updated = mutate(span, overlapStart, overlapEnd);
      if (updated.hasOverrides) output.add(updated);
      cursor = overlapEnd;
      if (span.end > e) output.add(span.copyWith(start: e));
    }

    if (cursor < e) {
      final tail = mutate(null, cursor, e);
      if (tail.hasOverrides) output.add(tail);
    }

    return normalize(output, textLength);
  }

  /// Deterministically shifts, trims, or extends [spans] when [oldText] is
  /// edited into [newText].
  static List<TextStyleSpan> adjustForTextEdit(
    List<TextStyleSpan> spans, {
    required String oldText,
    required String newText,
    TextStyleSpan? typingStyle,
  }) {
    if (oldText == newText) return normalize(spans, newText.length);
    if (newText.isEmpty) return const <TextStyleSpan>[];

    final oldLen = oldText.length;
    final newLen = newText.length;
    final minLen = math.min(oldLen, newLen);

    var prefix = 0;
    while (prefix < minLen &&
        oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    if (prefix > 0 &&
        (_splitsSurrogate(oldText, prefix) ||
            _splitsSurrogate(newText, prefix))) {
      prefix--;
    }

    var suffix = 0;
    while (suffix < (minLen - prefix) &&
        oldText.codeUnitAt(oldLen - 1 - suffix) ==
            newText.codeUnitAt(newLen - 1 - suffix)) {
      suffix++;
    }
    if (suffix > 0 &&
        (_splitsSurrogate(oldText, oldLen - suffix) ||
            _splitsSurrogate(newText, newLen - suffix))) {
      suffix--;
    }

    final delStart = prefix;
    final delEnd = oldLen - suffix;
    final insLen = newLen - prefix - suffix;
    final delta = newLen - oldLen;
    final isPureInsert = delStart == delEnd;
    final hasTypingStyle = typingStyle != null && typingStyle.hasOverrides;

    final adjusted = <TextStyleSpan>[];
    for (final span in normalize(spans, oldLen)) {
      if (span.end < delStart) {
        adjusted.add(span);
      } else if (span.end == delStart) {
        if (isPureInsert && insLen > 0 && !hasTypingStyle) {
          adjusted.add(span.copyWith(end: delStart + insLen));
        } else {
          adjusted.add(span);
        }
      } else if (span.start >= delEnd) {
        adjusted.add(
          span.copyWith(start: span.start + delta, end: span.end + delta),
        );
      } else if (isPureInsert && span.start < delStart && span.end > delStart) {
        if (hasTypingStyle) {
          adjusted
            ..add(span.copyWith(end: delStart))
            ..add(
              span.copyWith(start: delStart + insLen, end: span.end + insLen),
            );
        } else {
          adjusted.add(span.copyWith(end: span.end + insLen));
        }
      } else {
        // Deletion or replacement overlapping [span.start, span.end).
        if (span.start < delStart) {
          final leftEnd = (!hasTypingStyle && insLen > 0)
              ? delStart + insLen
              : delStart;
          adjusted.add(span.copyWith(end: leftEnd));
        }
        if (span.end > delEnd) {
          final rightStart = delStart + insLen;
          final rightEnd = span.end + delta;
          if (rightEnd > rightStart) {
            adjusted.add(span.copyWith(start: rightStart, end: rightEnd));
          }
        }
      }
    }

    if (insLen > 0 && hasTypingStyle) {
      adjusted.add(
        typingStyle.copyWith(start: delStart, end: delStart + insLen),
      );
    }

    return normalize(adjusted, newLen);
  }

  /// Remaps [spans] across a sorted list of non-overlapping range replacements
  /// (for multi-line list prefix toggles and indentation changes).
  static List<TextStyleSpan> applyRangeReplacements(
    List<TextStyleSpan> spans, {
    required List<TextRangeReplacement> edits,
    required int oldTextLength,
    required int newTextLength,
  }) {
    if (spans.isEmpty || newTextLength <= 0) return const <TextStyleSpan>[];
    if (edits.isEmpty) return normalize(spans, newTextLength);

    final sortedEdits = List<TextRangeReplacement>.of(edits)
      ..sort((a, b) => a.start.compareTo(b.start));

    int mapOffset(int offset, {required bool isEnd}) {
      var shift = 0;
      for (final edit in sortedEdits) {
        if (offset < edit.start) break;
        if (offset > edit.end) {
          shift += edit.replacementLength - (edit.end - edit.start);
          continue;
        }
        if (edit.start == edit.end) {
          if (offset == edit.start) {
            return isEnd
                ? offset + shift
                : offset + shift + edit.replacementLength;
          }
        } else if (isEnd && offset == edit.start) {
          return offset + shift;
        } else {
          return edit.start + shift + edit.replacementLength;
        }
      }
      return offset + shift;
    }

    final mapped = <TextStyleSpan>[];
    for (final span in normalize(spans, oldTextLength)) {
      final newStart = mapOffset(span.start, isEnd: false);
      final newEnd = mapOffset(span.end, isEnd: true);
      if (newEnd > newStart) {
        mapped.add(span.copyWith(start: newStart, end: newEnd));
      }
    }
    return normalize(mapped, newTextLength);
  }

  /// Resolves [obj] into contiguous styled runs covering `[0, obj.text.length)`.
  static List<ResolvedTextRun> resolveRuns(TextPageObject obj) {
    final text = obj.text;
    if (text.isEmpty) return const <ResolvedTextRun>[];

    final spans = normalize(obj.spans, text.length);
    final runs = <ResolvedTextRun>[];
    var cursor = 0;

    ResolvedTextRun buildRun(int start, int end, TextStyleSpan? span) {
      final highlight = span?.highlightColorValue == 0
          ? null
          : (span?.highlightColorValue ?? obj.highlightColorValue);
      return ResolvedTextRun(
        start: start,
        end: end,
        text: text.substring(start, end),
        isBold: span?.isBold ?? obj.isBold,
        isItalic: span?.isItalic ?? obj.isItalic,
        isUnderline: span?.isUnderline ?? obj.isUnderline,
        isStrikethrough: span?.isStrikethrough ?? obj.isStrikethrough,
        colorArgb: span?.colorValue ?? obj.colorArgb,
        colorFollowsTheme: span?.colorValue == null
            ? obj.colorFollowsTheme
            : false,
        highlightColorValue: highlight,
        fontSize: span?.fontSize ?? obj.fontSize,
        fontFamily: span?.fontFamily ?? obj.fontFamily,
      );
    }

    for (final span in spans) {
      if (span.start > cursor) runs.add(buildRun(cursor, span.start, null));
      runs.add(buildRun(span.start, span.end, span));
      cursor = span.end;
    }
    if (cursor < text.length) runs.add(buildRun(cursor, text.length, null));
    return runs;
  }

  /// Computes the effective style displayed by the Floating Text Formatting Bar
  /// for the active caret or selection `[start, end)`.
  static EffectiveTextStyle effectiveStyleForRange(
    TextPageObject obj, {
    required int start,
    required int end,
  }) {
    final base = EffectiveTextStyle(
      isBold: obj.isBold,
      isItalic: obj.isItalic,
      isUnderline: obj.isUnderline,
      isStrikethrough: obj.isStrikethrough,
      colorArgb: obj.colorArgb,
      colorFollowsTheme: obj.colorFollowsTheme,
      highlightColorValue: obj.highlightColorValue,
      fontSize: obj.fontSize,
      fontFamily: obj.fontFamily,
    );
    final textLen = obj.text.length;
    if (textLen == 0 || obj.spans.isEmpty) return base;

    final s = math.min(start, end).clamp(0, textLen);
    final e = math.max(start, end).clamp(0, textLen);
    final runs = resolveRuns(obj);
    if (runs.isEmpty) return base;

    if (s == e) {
      final probe = s > 0 ? s - 1 : 0;
      for (final r in runs) {
        if (probe >= r.start && probe < r.end) {
          return EffectiveTextStyle(
            isBold: r.isBold,
            isItalic: r.isItalic,
            isUnderline: r.isUnderline,
            isStrikethrough: r.isStrikethrough,
            colorArgb: r.colorArgb,
            colorFollowsTheme: r.colorFollowsTheme,
            highlightColorValue: r.highlightColorValue,
            fontSize: r.fontSize,
            fontFamily: r.fontFamily,
          );
        }
      }
      return base;
    }
    final covered = <ResolvedTextRun>[
      for (final r in runs)
        if (r.end > s && r.start < e) r,
    ];
    if (covered.isEmpty) return base;
    final first = covered.first;
    return EffectiveTextStyle(
      isBold: covered.every((r) => r.isBold),
      isItalic: covered.every((r) => r.isItalic),
      isUnderline: covered.every((r) => r.isUnderline),
      isStrikethrough: covered.every((r) => r.isStrikethrough),
      colorArgb: first.colorArgb,
      colorFollowsTheme: first.colorFollowsTheme,
      highlightColorValue: first.highlightColorValue,
      fontSize: first.fontSize,
      fontFamily: first.fontFamily,
    );
  }

  static bool _splitsSurrogate(String s, int i) =>
      i > 0 &&
      i < s.length &&
      (s.codeUnitAt(i - 1) & 0xFC00) == 0xD800 &&
      (s.codeUnitAt(i) & 0xFC00) == 0xDC00;

  static final RegExp _checkedChecklistLine = RegExp(r'^([ \t]*)☑ ');

  /// Returns `[start, end)` ranges of text bodies following `☑ ` on completed
  /// checklist lines (pure-Dart, shared by Canvas & PDF renderers).
  static List<({int start, int end})> checkedChecklistBodyRanges(String text) {
    if (!text.contains('☑')) return const <({int start, int end})>[];
    final out = <({int start, int end})>[];
    for (var start = 0, i = 0; i <= text.length; i++) {
      if (i == text.length || text.codeUnitAt(i) == 0x0A) {
        final m = _checkedChecklistLine.firstMatch(text.substring(start, i));
        if (m != null && i > start + m.end) {
          out.add((start: start + m.end, end: i));
        }
        start = i + 1;
      }
    }
    return out;
  }
}
