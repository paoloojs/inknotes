// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../domain/page_model.dart';
import 'rich_text_editing_controller.dart';
import 'text_box_auto_grow.dart';
import 'text_box_smart_lists.dart';
import 'text_floating_toolbar_clipboard.dart';

/// Active sub-pill displayed directly beneath `TextFloatingToolbar`.
enum TextFloatingSubPopover {
  none,
  color,
  fontSize,
  format,
  align,
  lists,
  highlightAndBox,
  more,
}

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

  static bool _isLiveBinding(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) => TextFloatingToolbarClipboard.isLiveBinding(obj, binding);

  static TextSelection? _activeRangeSelection(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) => TextFloatingToolbarClipboard.activeRangeSelection(obj, binding);

  /// Resolves the effective style for the current caret/selection or whole box.
  static EffectiveTextStyle effectiveStyle(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) {
    if (_isLiveBinding(obj, binding) && binding!.controller.selection.isValid) {
      final sel = binding.controller.selection;
      final base = TextSpanOperations.effectiveStyleForRange(
        obj,
        start: sel.start,
        end: sel.end,
      );
      final pending = sel.isCollapsed
          ? binding.controller.pendingTypingStyle
          : null;
      if (pending != null) {
        return EffectiveTextStyle(
          isBold: pending.isBold ?? base.isBold,
          isItalic: pending.isItalic ?? base.isItalic,
          isUnderline: pending.isUnderline ?? base.isUnderline,
          isStrikethrough: pending.isStrikethrough ?? base.isStrikethrough,
          colorArgb: pending.colorValue ?? base.colorArgb,
          colorFollowsTheme: pending.colorValue == null
              ? base.colorFollowsTheme
              : false,
          highlightColorValue: pending.highlightColorValue == 0
              ? null
              : (pending.highlightColorValue ?? base.highlightColorValue),
          fontSize: pending.fontSize ?? base.fontSize,
          fontFamily: pending.fontFamily ?? base.fontFamily,
        );
      }
      return base;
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

    if (_isLiveBinding(obj, binding) &&
        binding!.controller.selection.isValid &&
        binding.controller.selection.isCollapsed &&
        obj.spans.isNotEmpty) {
      final selStart = binding.controller.selection.start.clamp(
        0,
        obj.text.length,
      );
      final probe = selStart > 0 ? selStart - 1 : 0;
      TextStyleSpan? hitSpan;
      for (final s in obj.spans) {
        if (probe >= s.start && probe < s.end) {
          hitSpan = s;
          break;
        }
      }
      if (hitSpan != null) {
        final seed = binding.controller.pendingTypingStyle ?? hitSpan;
        final nextPending = TextStyleSpan(
          start: 0,
          end: 1,
          isBold: isBold ?? seed.isBold,
          isItalic: isItalic ?? seed.isItalic,
          isUnderline: isUnderline ?? seed.isUnderline,
          isStrikethrough: isStrikethrough ?? seed.isStrikethrough,
          colorValue: setAdaptiveColor ? null : (colorValue ?? seed.colorValue),
          highlightColorValue: clearHighlight
              ? 0
              : (highlightColorValue ?? seed.highlightColorValue),
          fontSize: fontSize?.clamp(10.0, 64.0) ?? seed.fontSize,
          fontFamily: fontFamily ?? seed.fontFamily,
        );
        if (nextPending.hasOverrides) {
          binding.controller.setPendingTypingStyle(nextPending);
          return obj;
        }
      }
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
      final clearedSpans = <TextStyleSpan>[
        for (final s in updated.spans)
          TextStyleSpan(
            start: s.start,
            end: s.end,
            isBold: isBold != null ? null : s.isBold,
            isItalic: isItalic != null ? null : s.isItalic,
            isUnderline: isUnderline != null ? null : s.isUnderline,
            isStrikethrough: isStrikethrough != null ? null : s.isStrikethrough,
            colorValue: (setAdaptiveColor || colorValue != null)
                ? null
                : s.colorValue,
            highlightColorValue: (clearHighlight || highlightColorValue != null)
                ? null
                : s.highlightColorValue,
            fontSize: fontSize != null ? null : s.fontSize,
            fontFamily: fontFamily != null ? null : s.fontFamily,
          ),
      ];
      updated = updated.copyWith(
        spans: TextSpanOperations.pruneRedundant(clearedSpans, updated),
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
    final selection = _isLiveBinding(obj, binding)
        ? binding!.controller.selection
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
    if (_isLiveBinding(obj, binding)) {
      binding!.controller.applyProgrammaticEdit(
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
    final selection = _isLiveBinding(obj, binding)
        ? binding!.controller.selection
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
    if (_isLiveBinding(obj, binding)) {
      binding!.controller.applyProgrammaticEdit(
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
  }) => TextFloatingToolbarClipboard.copy(obj: obj, binding: binding);

  /// Cuts the active selection (or whole text if collapsed) and returns the
  /// updated [TextPageObject].
  static Future<TextPageObject?> cut({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
  }) =>
      TextFloatingToolbarClipboard.cut(obj: obj, binding: binding, page: page);

  /// Pastes clipboard text at the active caret/selection, preserving spans
  /// from [TextBoxRichClipboard] unless [plainTextOnly] is `true`.
  static Future<TextPageObject?> paste({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
    required bool plainTextOnly,
  }) => TextFloatingToolbarClipboard.paste(
    obj: obj,
    binding: binding,
    page: page,
    plainTextOnly: plainTextOnly,
  );
}
