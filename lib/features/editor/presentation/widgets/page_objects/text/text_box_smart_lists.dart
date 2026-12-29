// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/services.dart' show TextSelection;

import '../../../../../../core/document_model/document_model.dart';

/// Supported smart list styles for [TextPageObject].
enum TextListKind { bullet, numbered, checklist }

/// Output of a text + spans + selection transformation performed by
/// [TextBoxSmartLists].
final class TextListTransformResult {
  const TextListTransformResult({
    required this.text,
    required this.spans,
    required this.selection,
  });

  final String text;
  final List<TextStyleSpan> spans;
  final TextSelection selection;
}

/// Pure-Dart smart-list engine handling Enter auto-continuation, double-Enter
/// list exit, selection list toggling, line indentation, and interactive
/// checklist toggling (`☐ ↔ ☑`) while keeping [TextStyleSpan] ranges aligned.
abstract final class TextBoxSmartLists {
  static const String bulletChar = '•', bulletPrefix = '• ';
  static const String uncheckedChar = '☐', checkedChar = '☑';
  static const String uncheckedPrefix = '☐ ', checkedPrefix = '☑ ';
  static const String indentStep = '  ';

  static final RegExp _bulletPattern = RegExp(r'^([ \t]*)• ');
  static final RegExp _numberedPattern = RegExp(r'^([ \t]*)(\d+)\. ');
  static final RegExp _checklistPattern = RegExp(r'^([ \t]*)([☐☑]) ');

  static TextListTransformResult? handleEnterKey({
    required String oldText,
    required String newText,
    required TextSelection newSelection,
    required List<TextStyleSpan> spans,
  }) {
    if (newText.length != oldText.length + 1) return null;
    int? insertIdx;
    if (newSelection.isValid && newSelection.isCollapsed) {
      final cand = newSelection.baseOffset - 1;
      if (cand >= 0 &&
          cand < newText.length &&
          newText.codeUnitAt(cand) == 0x0A &&
          oldText.substring(0, cand) == newText.substring(0, cand) &&
          oldText.substring(cand) == newText.substring(cand + 1)) {
        insertIdx = cand;
      }
    }
    if (insertIdx == null) {
      var fallback = 0;
      while (fallback < oldText.length &&
          oldText.codeUnitAt(fallback) == newText.codeUnitAt(fallback)) {
        fallback++;
      }
      if (fallback >= newText.length ||
          newText.codeUnitAt(fallback) != 0x0A ||
          oldText.substring(fallback) != newText.substring(fallback + 1)) {
        return null;
      }
      insertIdx = fallback;
    }

    final lineStart = insertIdx == 0
        ? 0
        : (oldText.lastIndexOf('\n', insertIdx - 1) + 1);
    final prevLine = oldText.substring(lineStart, insertIdx);
    final parsed = _parseLinePrefix(prevLine);
    if (parsed == null) return null;

    if (prevLine.substring(parsed.prefixEnd).trim().isEmpty) {
      final removeStart = lineStart + parsed.indent.length;
      final updatedText =
          newText.substring(0, removeStart) + newText.substring(insertIdx + 1);
      final updatedSpans = TextSpanOperations.applyRangeReplacements(
        spans,
        edits: <TextRangeReplacement>[
          TextRangeReplacement(
            start: removeStart,
            end: insertIdx,
            replacementLength: 0,
          ),
        ],
        oldTextLength: oldText.length,
        newTextLength: updatedText.length,
      );
      return TextListTransformResult(
        text: updatedText,
        spans: updatedSpans,
        selection: TextSelection.collapsed(offset: removeStart),
      );
    }

    final nextPrefix = switch (parsed.kind) {
      TextListKind.bullet => '${parsed.indent}$bulletPrefix',
      TextListKind.numbered => '${parsed.indent}${parsed.number! + 1}. ',
      TextListKind.checklist => '${parsed.indent}$uncheckedPrefix',
    };
    final updatedText =
        '${newText.substring(0, insertIdx + 1)}$nextPrefix${newText.substring(insertIdx + 1)}';
    final insertedTotal = 1 + nextPrefix.length;
    final updatedSpans = TextSpanOperations.applyRangeReplacements(
      spans,
      edits: <TextRangeReplacement>[
        TextRangeReplacement(
          start: insertIdx,
          end: insertIdx,
          replacementLength: insertedTotal,
        ),
      ],
      oldTextLength: oldText.length,
      newTextLength: updatedText.length,
    );
    return TextListTransformResult(
      text: updatedText,
      spans: updatedSpans,
      selection: TextSelection.collapsed(offset: insertIdx + insertedTotal),
    );
  }

  /// Toggles [kind] on all lines covered by [selection] (or the current line
  /// when collapsed, or all lines when selection is invalid).
  static TextListTransformResult toggleListOnSelection({
    required String text,
    required TextSelection selection,
    required List<TextStyleSpan> spans,
    required TextListKind kind,
  }) {
    final ranges = _lineRanges(text);
    final selectedLineIndices = _selectedLineIndices(ranges, selection, text);
    if (selectedLineIndices.isEmpty) {
      final prefix = _prefixForKind(kind, 1);
      return TextListTransformResult(
        text: prefix,
        spans: const <TextStyleSpan>[],
        selection: TextSelection.collapsed(offset: prefix.length),
      );
    }

    final allMatchKind = selectedLineIndices.every((idx) {
      final r = ranges[idx];
      final parsed = _parseLinePrefix(text.substring(r.start, r.end));
      return parsed != null && parsed.kind == kind;
    });

    final edits = <TextRangeReplacement>[];
    final buf = StringBuffer();
    var cursor = 0;
    var numberCounter = 1;

    for (final lineIdx in selectedLineIndices) {
      final r = ranges[lineIdx];
      final line = text.substring(r.start, r.end);
      final parsed = _parseLinePrefix(line);
      final indent = parsed?.indent ?? _leadingWhitespace(line);
      final replaceStart = r.start + indent.length;
      final replaceEnd = parsed != null
          ? r.start + parsed.prefixEnd
          : replaceStart;
      final replacement = allMatchKind
          ? ''
          : _prefixForKind(kind, numberCounter++);
      buf
        ..write(text.substring(cursor, replaceStart))
        ..write(replacement);
      edits.add(
        TextRangeReplacement(
          start: replaceStart,
          end: replaceEnd,
          replacementLength: replacement.length,
        ),
      );
      cursor = replaceEnd;
    }
    return _finalizeLineEdits(
      text: text,
      buf: buf,
      cursor: cursor,
      edits: edits,
      spans: spans,
      selection: selection,
    );
  }

  /// Increases or decreases leading indentation (2 spaces) across all lines
  /// touched by [selection] while shifting [spans] deterministically.
  static TextListTransformResult adjustIndentOnSelection({
    required String text,
    required TextSelection selection,
    required List<TextStyleSpan> spans,
    required bool increase,
  }) {
    final ranges = _lineRanges(text);
    final selectedLineIndices = _selectedLineIndices(ranges, selection, text);
    final edits = <TextRangeReplacement>[];
    final buf = StringBuffer();
    var cursor = 0;
    for (final lineIdx in selectedLineIndices) {
      final r = ranges[lineIdx];
      final line = text.substring(r.start, r.end);
      if (increase) {
        buf
          ..write(text.substring(cursor, r.start))
          ..write(indentStep);
        edits.add(
          TextRangeReplacement(
            start: r.start,
            end: r.start,
            replacementLength: indentStep.length,
          ),
        );
        cursor = r.start;
      } else {
        final removeCount = line.startsWith(indentStep)
            ? indentStep.length
            : (line.startsWith(' ') || line.startsWith('\t') ? 1 : 0);
        if (removeCount > 0) {
          buf.write(text.substring(cursor, r.start));
          edits.add(
            TextRangeReplacement(
              start: r.start,
              end: r.start + removeCount,
              replacementLength: 0,
            ),
          );
          cursor = r.start + removeCount;
        }
      }
    }
    return edits.isEmpty
        ? TextListTransformResult(
            text: text,
            spans: spans,
            selection: selection,
          )
        : _finalizeLineEdits(
            text: text,
            buf: buf,
            cursor: cursor,
            edits: edits,
            spans: spans,
            selection: selection,
          );
  }

  static TextListTransformResult _finalizeLineEdits({
    required String text,
    required StringBuffer buf,
    required int cursor,
    required List<TextRangeReplacement> edits,
    required List<TextStyleSpan> spans,
    required TextSelection selection,
  }) {
    buf.write(text.substring(cursor));
    final updatedText = buf.toString();
    final updatedSpans = TextSpanOperations.applyRangeReplacements(
      spans,
      edits: edits,
      oldTextLength: text.length,
      newTextLength: updatedText.length,
    );
    return TextListTransformResult(
      text: updatedText,
      spans: updatedSpans,
      selection: _remapSelection(selection, edits, updatedText.length),
    );
  }

  /// Toggles `☐ ↔ ☑` on the checklist line containing [charOffset] when
  /// [charOffset] hits the checkbox glyph (`[0, indent + 2]`).
  static TextPageObject? toggleChecklistAtCharOffset(
    TextPageObject obj,
    int charOffset,
  ) {
    if (obj.text.isEmpty || charOffset < 0 || charOffset > obj.text.length) {
      return null;
    }
    final ranges = _lineRanges(obj.text);
    for (var i = 0; i < ranges.length; i++) {
      final r = ranges[i];
      if (charOffset < r.start || charOffset > r.end) continue;
      final m = _checklistPattern.firstMatch(
        obj.text.substring(r.start, r.end),
      );
      if (m == null) return null;
      return charOffset <= r.start + m.group(1)!.length + 2
          ? _flipChecklistGlyph(obj, r.start + m.group(1)!.length, m.group(2)!)
          : null;
    }
    return null;
  }

  /// Toggles `☐ ↔ ☑` on 0-based [lineIndex], preserving [TextStyleSpan] offsets.
  static TextPageObject? toggleChecklistAtLineIndex(
    TextPageObject obj,
    int lineIndex,
  ) {
    final ranges = _lineRanges(obj.text);
    if (lineIndex < 0 || lineIndex >= ranges.length) return null;
    final r = ranges[lineIndex];
    final m = _checklistPattern.firstMatch(obj.text.substring(r.start, r.end));
    return m == null
        ? null
        : _flipChecklistGlyph(obj, r.start + m.group(1)!.length, m.group(2)!);
  }

  static TextPageObject _flipChecklistGlyph(
    TextPageObject obj,
    int glyphOffset,
    String currentGlyph,
  ) => obj.copyWith(
    text:
        '${obj.text.substring(0, glyphOffset)}'
        '${currentGlyph == uncheckedChar ? checkedChar : uncheckedChar}'
        '${obj.text.substring(glyphOffset + 1)}',
  );

  static bool hasChecklistLines(String text) =>
      (text.contains(uncheckedChar) || text.contains(checkedChar)) &&
      _lineRanges(
        text,
      ).any((r) => _checklistPattern.hasMatch(text.substring(r.start, r.end)));

  static String _prefixForKind(TextListKind kind, int number) => switch (kind) {
    TextListKind.bullet => bulletPrefix,
    TextListKind.numbered => '$number. ',
    TextListKind.checklist => uncheckedPrefix,
  };

  static String _leadingWhitespace(String line) {
    var i = 0;
    while (i < line.length &&
        (line.codeUnitAt(i) == 0x20 || line.codeUnitAt(i) == 0x09)) {
      i++;
    }
    return line.substring(0, i);
  }

  static _ParsedListPrefix? _parseLinePrefix(String line) {
    final bullet = _bulletPattern.firstMatch(line);
    if (bullet != null) {
      return (
        kind: TextListKind.bullet,
        indent: bullet.group(1)!,
        prefixEnd: bullet.end,
        number: null,
      );
    }
    final numbered = _numberedPattern.firstMatch(line);
    final numVal = numbered == null ? null : int.tryParse(numbered.group(2)!);
    if (numbered != null && numVal != null) {
      return (
        kind: TextListKind.numbered,
        indent: numbered.group(1)!,
        prefixEnd: numbered.end,
        number: numVal,
      );
    }
    final check = _checklistPattern.firstMatch(line);
    return check == null
        ? null
        : (
            kind: TextListKind.checklist,
            indent: check.group(1)!,
            prefixEnd: check.end,
            number: null,
          );
  }

  static List<({int start, int end})> _lineRanges(String text) {
    final ranges = <({int start, int end})>[];
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0A) {
        ranges.add((start: start, end: i));
        start = i + 1;
      }
    }
    ranges.add((start: start, end: text.length));
    return ranges;
  }

  static List<int> _selectedLineIndices(
    List<({int start, int end})> ranges,
    TextSelection selection,
    String text,
  ) {
    if (ranges.isEmpty) return const <int>[];
    if (!selection.isValid) return List<int>.generate(ranges.length, (i) => i);
    final selStart = math
        .min(selection.start, selection.end)
        .clamp(0, text.length);
    final selEnd = math
        .max(selection.start, selection.end)
        .clamp(0, text.length);
    final out = <int>[];
    for (var i = 0; i < ranges.length; i++) {
      final r = ranges[i];
      if (selStart == selEnd) {
        if (selStart >= r.start && selStart <= r.end) {
          out.add(i);
          break;
        }
      } else if (r.end >= selStart && r.start < selEnd) {
        out.add(i);
      }
    }
    if (out.isEmpty) out.add(ranges.length - 1);
    return out;
  }

  static TextSelection _remapSelection(
    TextSelection selection,
    List<TextRangeReplacement> edits,
    int newLength,
  ) {
    if (!selection.isValid) return TextSelection.collapsed(offset: newLength);
    int map(int offset) {
      var shift = 0;
      for (final e in edits) {
        if (offset < e.start) break;
        if (offset >= e.end) {
          shift += e.replacementLength - (e.end - e.start);
        } else {
          return (e.start + shift + e.replacementLength).clamp(0, newLength);
        }
      }
      return (offset + shift).clamp(0, newLength);
    }

    return TextSelection(
      baseOffset: map(selection.baseOffset),
      extentOffset: map(selection.extentOffset),
    );
  }
}

typedef _ParsedListPrefix = ({
  TextListKind kind,
  String indent,
  int prefixEnd,
  int? number,
});
