// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../domain/page_model.dart';
import 'rich_text_editing_controller.dart';
import 'text_box_auto_grow.dart';
import 'text_box_smart_lists.dart';

/// Stateless formatting, list, indent, and clipboard operations executed by
/// `TextFloatingToolbar` while keeping `TextField` focus and selection intact.
abstract final class TextFloatingToolbarActions {
  static const List<double> quickFontSizes = <double>[
    12,
    14,
    16,
    18,
    24,
    32,
    48,
  ];

  /// Translucent text-highlight swatch palette (consistent across Canvas & PDF).
  static const List<int> highlightPalette = <int>[
    0x66FDE047, // Warm Yellow
    0x6686EFAC, // Mint Green
    0x6693C5FD, // Sky Blue
    0x66F9A8D4, // Soft Pink
    0x66FDBA74, // Peach Orange
    0x66C4B5FD, // Lavender
  ];

  /// Soft box-fill tint palette for `TextPageObject.backgroundColorValue`.
  static const List<int> boxFillPalette = <int>[
    0xE6FFFFFF, // Crisp White
    0xE6FEF9C3, // Soft Cream
    0xE6DBEAFE, // Pale Sky
    0xE6DCFCE7, // Pale Mint
    0xE6FCE7F3, // Pale Rose
    0xE61E293B, // Dark Slate
  ];

  /// Crisp box-border color palette for `TextPageObject.borderColorValue`.
  static const List<int> boxBorderPalette = <int>[
    0xFF94A3B8, // Slate
    0xFF2563EB, // Royal Blue
    0xFFDC2626, // Crimson
    0xFF059669, // Emerald
    0xFFD97706, // Amber
    0xFF7C3AED, // Violet
  ];

  /// Computes a viewport-space `(left, top)` origin anchored above
  /// [boxViewportRect], clamped inside [viewportSize] and strictly above the
  /// virtual keyboard (`viewInsetsBottom`).
  static Offset computeClampedPosition({
    required Rect boxViewportRect,
    required Size viewportSize,
    required double viewInsetsBottom,
    required double toolbarWidth,
    required double toolbarHeight,
    required double topInset,
    required double margin,
  }) {
    final maxLeft = math.max(
      margin,
      viewportSize.width - toolbarWidth - margin,
    );
    final left = (boxViewportRect.center.dx - toolbarWidth * 0.5)
        .clamp(margin, maxLeft)
        .toDouble();
    final visibleBottom = math.max(
      topInset + toolbarHeight + margin,
      viewportSize.height - math.max(0.0, viewInsetsBottom),
    );
    final maxTop = math.max(topInset, visibleBottom - toolbarHeight - margin);
    final top = (boxViewportRect.top - toolbarHeight - 10.0)
        .clamp(topInset, maxTop)
        .toDouble();
    return Offset(left, top);
  }

  static TextSelection? _activeRangeSelection(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) {
    if (binding == null || binding.objectId != obj.id) return null;
    final sel = binding.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final s = math.min(sel.start, sel.end).clamp(0, obj.text.length);
    final e = math.max(sel.start, sel.end).clamp(0, obj.text.length);
    if (e <= s) return null;
    return TextSelection(baseOffset: s, extentOffset: e);
  }

  /// Resolves the effective style for the current caret/selection or whole box.
  static EffectiveTextStyle effectiveStyle(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) {
    if (binding != null &&
        binding.objectId == obj.id &&
        binding.controller.selection.isValid) {
      final sel = binding.controller.selection;
      return TextSpanOperations.effectiveStyleForRange(
        obj,
        start: sel.start,
        end: sel.end,
      );
    }
    return TextSpanOperations.effectiveStyleForRange(obj, start: 0, end: 0);
  }

  static TextPageObject _maybeAutoGrow(
    TextPageObject obj,
    EditorPageSession? page,
  ) {
    if (page == null) return obj;
    return TextBoxAutoGrow.ensureHeightFits(
      obj,
      isDarkBackground: page.isDarkBackground,
      isWhiteboard: page.isWhiteboard,
      pageHeight: page.height,
    );
  }

  /// Applies a formatting mutation either to the active non-collapsed text
  /// selection via `spans` or to the box-level properties when collapsed.
  static TextPageObject applyInlineOrBoxStyle({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
    bool? isBold,
    bool? isItalic,
    bool? isUnderline,
    bool? isStrikethrough,
    int? colorValue,
    bool setAdaptiveColor = false,
    int? highlightColorValue,
    bool clearHighlight = false,
    double? fontSize,
    TextObjectFontFamily? fontFamily,
  }) {
    final range = _activeRangeSelection(obj, binding);
    final bool needsAutoGrow =
        fontSize != null || fontFamily != null || isBold != null;

    if (range != null) {
      final updatedSpans = TextSpanOperations.applyStyle(
        obj.spans,
        textLength: obj.text.length,
        start: range.start,
        end: range.end,
        isBold: isBold,
        isItalic: isItalic,
        isUnderline: isUnderline,
        isStrikethrough: isStrikethrough,
        colorValue: colorValue,
        clearColor: setAdaptiveColor,
        highlightColorValue: highlightColorValue,
        clearHighlight: clearHighlight,
        fontSize: fontSize?.clamp(10.0, 64.0),
        fontFamily: fontFamily,
      );
      final updated = obj.copyWith(
        spans: TextSpanOperations.pruneRedundant(updatedSpans, obj),
      );
      return needsAutoGrow ? _maybeAutoGrow(updated, page) : updated;
    }

    var updated = obj.copyWith(
      isBold: isBold,
      isItalic: isItalic,
      isUnderline: isUnderline,
      isStrikethrough: isStrikethrough,
      colorArgb: setAdaptiveColor ? 0xFF1A1D24 : colorValue,
      colorFollowsTheme: setAdaptiveColor
          ? true
          : (colorValue != null ? false : null),
      highlightColorValue: highlightColorValue,
      clearHighlightColor: clearHighlight,
      fontSize: fontSize?.clamp(10.0, 64.0),
      fontFamily: fontFamily,
    );
    if (updated.spans.isNotEmpty) {
      updated = updated.copyWith(
        spans: TextSpanOperations.pruneRedundant(updated.spans, updated),
      );
    }
    return needsAutoGrow ? _maybeAutoGrow(updated, page) : updated;
  }

  /// Toggles [kind] list prefix on the selected lines (or current/all lines).
  static TextPageObject toggleList({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
    required TextListKind kind,
  }) {
    final selection = (binding != null && binding.objectId == obj.id)
        ? binding.controller.selection
        : const TextSelection.collapsed(offset: -1);
    final result = TextBoxSmartLists.toggleListOnSelection(
      text: obj.text,
      selection: selection,
      spans: obj.spans,
      kind: kind,
    );
    final updated = _maybeAutoGrow(
      obj.copyWith(text: result.text, spans: result.spans),
      page,
    );
    if (binding != null && binding.objectId == obj.id) {
      binding.controller.applyProgrammaticEdit(
        updatedModel: updated,
        nextSelection: result.selection,
      );
    }
    return updated;
  }

  /// Increases or decreases indentation on the selected lines (or current line).
  static TextPageObject adjustIndent({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
    required bool increase,
  }) {
    final selection = (binding != null && binding.objectId == obj.id)
        ? binding.controller.selection
        : const TextSelection.collapsed(offset: -1);
    final result = TextBoxSmartLists.adjustIndentOnSelection(
      text: obj.text,
      selection: selection,
      spans: obj.spans,
      increase: increase,
    );
    final updated = _maybeAutoGrow(
      obj.copyWith(text: result.text, spans: result.spans),
      page,
    );
    if (binding != null && binding.objectId == obj.id) {
      binding.controller.applyProgrammaticEdit(
        updatedModel: updated,
        nextSelection: result.selection,
      );
    }
    return updated;
  }

  /// Copies the active selection (or whole text if collapsed) to the system
  /// clipboard and records relative [TextStyleSpan]s in [TextBoxRichClipboard].
  static Future<void> copy({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
  }) async {
    final range = _activeRangeSelection(obj, binding);
    final start = range?.start ?? 0;
    final end = range?.end ?? obj.text.length;
    if (end <= start) return;
    final slice = obj.text.substring(start, end);
    TextBoxRichClipboard.record(
      plainText: slice,
      sourceSpans: obj.spans,
      selectionStart: start,
      selectionEnd: end,
    );
    await Clipboard.setData(ClipboardData(text: slice));
  }

  /// Cuts the active selection (or whole text if collapsed) and returns the
  /// updated [TextPageObject].
  static Future<TextPageObject?> cut({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
  }) async {
    final range = _activeRangeSelection(obj, binding);
    final start = range?.start ?? 0;
    final end = range?.end ?? obj.text.length;
    if (end <= start) return null;

    await copy(obj: obj, binding: binding);
    final nextText = obj.text.substring(0, start) + obj.text.substring(end);
    final nextSpans = TextSpanOperations.applyRangeReplacements(
      obj.spans,
      edits: <TextRangeReplacement>[
        TextRangeReplacement(start: start, end: end, replacementLength: 0),
      ],
      oldTextLength: obj.text.length,
      newTextLength: nextText.length,
    );
    final updated = _maybeAutoGrow(
      obj.copyWith(text: nextText, spans: nextSpans),
      page,
    );
    if (binding != null && binding.objectId == obj.id) {
      binding.controller.applyProgrammaticEdit(
        updatedModel: updated,
        nextSelection: TextSelection.collapsed(offset: start),
      );
    }
    return updated;
  }

  /// Pastes clipboard text at the active caret/selection, preserving spans
  /// from [TextBoxRichClipboard] unless [plainTextOnly] is `true`.
  static Future<TextPageObject?> paste({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
    required bool plainTextOnly,
  }) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text;
    if (pasted == null || pasted.isEmpty) return null;

    final int start;
    final int end;
    if (binding != null &&
        binding.objectId == obj.id &&
        binding.controller.selection.isValid) {
      final sel = binding.controller.selection;
      start = math.min(sel.start, sel.end).clamp(0, obj.text.length);
      end = math.max(sel.start, sel.end).clamp(0, obj.text.length);
    } else {
      start = obj.text.length;
      end = obj.text.length;
    }

    final nextText =
        obj.text.substring(0, start) + pasted + obj.text.substring(end);
    var nextSpans = TextSpanOperations.applyRangeReplacements(
      obj.spans,
      edits: <TextRangeReplacement>[
        TextRangeReplacement(
          start: start,
          end: end,
          replacementLength: pasted.length,
        ),
      ],
      oldTextLength: obj.text.length,
      newTextLength: nextText.length,
    );
    if (!plainTextOnly) {
      final copiedSpans = TextBoxRichClipboard.spansForPlainText(pasted);
      if (copiedSpans.isNotEmpty) {
        nextSpans = TextSpanOperations.normalize(<TextStyleSpan>[
          ...nextSpans,
          for (final s in copiedSpans)
            s.copyWith(start: s.start + start, end: s.end + start),
        ], nextText.length);
      }
    }
    final updated = _maybeAutoGrow(
      obj.copyWith(
        text: nextText,
        spans: TextSpanOperations.pruneRedundant(nextSpans, obj),
      ),
      page,
    );
    if (binding != null && binding.objectId == obj.id) {
      binding.controller.applyProgrammaticEdit(
        updatedModel: updated,
        nextSelection: TextSelection.collapsed(offset: start + pasted.length),
      );
    }
    return updated;
  }
}
