// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../core/text/bidi_text_utils.dart';
import '../../../../../../core/widgets/text_box_rich_style_helper.dart';
import '../../../../domain/page_model.dart';
import 'text_box_smart_lists.dart';

export '../../../../../../core/widgets/text_box_rich_style_helper.dart'
    show TextBoxRichStyleHelper;

/// Pure-Flutter [TextEditingController] rendering [TextPageObject.spans] live
/// inside [TextField] and keeping spans aligned across typing, smart lists,
/// and Undo/Redo.
final class RichTextEditingController extends TextEditingController {
  RichTextEditingController({
    required TextPageObject model,
    required this.isDarkBackground,
  }) : _model = model,
       super(text: model.text);

  TextPageObject _model;
  bool isDarkBackground;
  TextStyleSpan? pendingTypingStyle;
  bool _isDisposed = false;
  bool _pendingModelSync = false;

  TextPageObject get model => _model;
  bool get isDisposed => _isDisposed;

  /// Clamps [offset] into `[0, text.length]` and steps back by 1 if it would
  /// split a UTF-16 surrogate pair.
  static int clampUtf16Offset(String text, int offset) {
    var clamped = offset.clamp(0, text.length);
    if (clamped > 0 &&
        clamped < text.length &&
        (text.codeUnitAt(clamped - 1) & 0xFC00) == 0xD800 &&
        (text.codeUnitAt(clamped) & 0xFC00) == 0xDC00) {
      clamped--;
    }
    return clamped;
  }

  /// Updates [pendingTypingStyle] and notifies toolbar listeners without
  /// pushing an Undo command.
  void setPendingTypingStyle(TextStyleSpan? style) {
    if (_isDisposed) return;
    pendingTypingStyle = style;
    notifyListeners();
  }

  @override
  set value(TextEditingValue newValue) {
    if (pendingTypingStyle != null &&
        newValue.text == super.value.text &&
        newValue.selection != super.value.selection) {
      pendingTypingStyle = null;
    }
    super.value = newValue;
  }

  /// Resolved BiDi text direction for the live text currently in this
  /// controller.
  TextDirection get resolvedTextDirection => detectTextDirection(text);

  /// Synchronizes the controller with an external [model] update (such as
  /// formatting toolbar buttons or Undo/Redo) without losing selection or
  /// triggering synchronous notifications during widget `didUpdateWidget`.
  void syncFromModel(
    TextPageObject nextModel, {
    required bool isDarkBackground,
  }) {
    final textChanged = text != nextModel.text;
    _model = nextModel;
    this.isDarkBackground = isDarkBackground;

    if (textChanged && !_pendingModelSync) {
      _pendingModelSync = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingModelSync = false;
        if (_isDisposed || text == _model.text) return;
        final targetText = _model.text;
        final nextSelection = selection.isValid
            ? TextSelection(
                baseOffset: clampUtf16Offset(targetText, selection.baseOffset),
                extentOffset: clampUtf16Offset(
                  targetText,
                  selection.extentOffset,
                ),
              )
            : TextSelection.collapsed(offset: targetText.length);
        value = TextEditingValue(text: targetText, selection: nextSelection);
      });
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  /// Processes a user edit from `TextField.onChanged`, applying smart-list
  /// Enter handling and deterministic span shifting, and returns the updated
  /// [TextPageObject].
  TextPageObject handleUserTextChanged(TextPageObject currentModel) {
    final oldText = currentModel.text;
    final newText = text;

    final smartList = TextBoxSmartLists.handleEnterKey(
      oldText: oldText,
      newText: newText,
      newSelection: selection,
      spans: currentModel.spans,
    );
    if (smartList != null) {
      final withText = currentModel.copyWith(text: smartList.text);
      final updated = withText.copyWith(
        spans: TextSpanOperations.pruneRedundant(smartList.spans, withText),
      );
      _model = updated;
      pendingTypingStyle = null;
      value = TextEditingValue(
        text: smartList.text,
        selection: smartList.selection,
      );
      return updated;
    }

    final adjustedSpans = TextSpanOperations.adjustForTextEdit(
      currentModel.spans,
      oldText: oldText,
      newText: newText,
      typingStyle: pendingTypingStyle,
    );
    final withText = currentModel.copyWith(text: newText);
    final updated = withText.copyWith(
      spans: TextSpanOperations.pruneRedundant(adjustedSpans, withText),
    );
    _model = updated;
    pendingTypingStyle = null;
    return updated;
  }

  /// Applies a programmatic text + spans + selection replacement (such as
  /// list toggle, indent, or paste) directly on this controller.
  void applyProgrammaticEdit({
    required TextPageObject updatedModel,
    required TextSelection nextSelection,
  }) {
    if (_isDisposed) return;
    _model = updatedModel;
    pendingTypingStyle = null;
    final targetText = updatedModel.text;
    final safeSelection = nextSelection.isValid
        ? TextSelection(
            baseOffset: clampUtf16Offset(targetText, nextSelection.baseOffset),
            extentOffset: clampUtf16Offset(
              targetText,
              nextSelection.extentOffset,
            ),
          )
        : TextSelection.collapsed(offset: targetText.length);
    value = TextEditingValue(text: targetText, selection: safeSelection);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final effectiveModel = _model.text == text
        ? _model
        : _model.copyWith(
            text: text,
            spans: TextSpanOperations.adjustForTextEdit(
              _model.spans,
              oldText: _model.text,
              newText: text,
              typingStyle: pendingTypingStyle,
            ),
          );
    final richSpan = TextBoxRichStyleHelper.buildRichTextSpan(
      effectiveModel,
      isDarkBackground: isDarkBackground,
      baseStyleOverride: style,
    );
    final composing = value.composing;
    if (!withComposing ||
        !composing.isValid ||
        composing.isCollapsed ||
        composing.start < 0 ||
        composing.end > text.length) {
      return richSpan;
    }
    return _applyComposingUnderline(richSpan, composing);
  }

  static TextSpan _applyComposingUnderline(
    TextSpan richSpan,
    TextRange composing,
  ) {
    final children = richSpan.children;
    if (children == null || children.isEmpty) return richSpan;
    final out = <InlineSpan>[];
    var cursor = 0;
    for (final child in children) {
      if (child is! TextSpan || child.text == null) {
        out.add(child);
        continue;
      }
      final t = child.text!;
      final segStart = cursor;
      final segEnd = cursor + t.length;
      cursor = segEnd;
      if (segEnd <= composing.start || segStart >= composing.end) {
        out.add(child);
        continue;
      }
      final ovStart = math.max(segStart, composing.start) - segStart;
      final ovEnd = math.min(segEnd, composing.end) - segStart;
      if (ovStart > 0) {
        out.add(TextSpan(text: t.substring(0, ovStart), style: child.style));
      }
      final baseDeco = child.style?.decoration;
      final underlined = baseDeco == null || baseDeco == TextDecoration.none
          ? TextDecoration.underline
          : TextDecoration.combine(<TextDecoration>[
              baseDeco,
              TextDecoration.underline,
            ]);
      out.add(
        TextSpan(
          text: t.substring(ovStart, ovEnd),
          style: (child.style ?? const TextStyle()).copyWith(
            decoration: underlined,
          ),
        ),
      );
      if (ovEnd < t.length) {
        out.add(TextSpan(text: t.substring(ovEnd), style: child.style));
      }
    }
    return TextSpan(style: richSpan.style, children: out);
  }
}

/// Disposal-safe [ValueNotifier] holding the active [ActiveTextEditingBinding]
/// plus a shared transform flag so `CanvasTextToolbarOverlay` hides cleanly
/// during live drag, resize, or rotation gestures.
final class ActiveTextEditingRegistry
    extends ValueNotifier<ActiveTextEditingBinding?> {
  ActiveTextEditingRegistry() : super(null);

  final ValueNotifier<bool> isTransforming = ValueNotifier<bool>(false);
  bool _disposed = false;

  void setBinding(ActiveTextEditingBinding binding) {
    if (_disposed) return;
    value = binding;
  }

  void setTransforming(bool transforming) {
    if (_disposed || isTransforming.value == transforming) return;
    isTransforming.value = transforming;
  }

  void clearIfMatching(String objectId) {
    if (_disposed) return;
    if (value?.objectId == objectId) {
      value = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    isTransforming.dispose();
    super.dispose();
  }
}

/// Live binding exposing the currently focused [RichTextEditingController] and
/// [FocusNode] to the Floating Text Formatting Bar without coupling widgets.
final class ActiveTextEditingBinding {
  const ActiveTextEditingBinding({
    required this.objectId,
    required this.page,
    required this.controller,
    required this.focusNode,
  });

  final String objectId;
  final EditorPageSession page;
  final RichTextEditingController controller;
  final FocusNode focusNode;
}

/// Lightweight in-memory rich-text clipboard storing plain text alongside
/// 0-based relative [TextStyleSpan]s so Cut/Copy + Paste preserves rich styles
/// while Paste Plain Text strips spans.
final class TextBoxRichClipboard {
  TextBoxRichClipboard._();

  static String? _lastPlainText;
  static List<TextStyleSpan> _lastRelativeSpans = const <TextStyleSpan>[];

  static void record({
    required String plainText,
    required List<TextStyleSpan> sourceSpans,
    required int selectionStart,
    required int selectionEnd,
  }) {
    _lastPlainText = plainText;
    final relative = <TextStyleSpan>[];
    for (final span in sourceSpans) {
      if (span.end <= selectionStart || span.start >= selectionEnd) continue;
      final s = math.max(span.start, selectionStart) - selectionStart;
      final e = math.min(span.end, selectionEnd) - selectionStart;
      if (e > s) {
        relative.add(span.copyWith(start: s, end: e));
      }
    }
    _lastRelativeSpans = List<TextStyleSpan>.unmodifiable(relative);
  }

  static List<TextStyleSpan> spansForPlainText(String plainText) {
    if (_lastPlainText == plainText) return _lastRelativeSpans;
    return const <TextStyleSpan>[];
  }

  static void clear() {
    _lastPlainText = null;
    _lastRelativeSpans = const <TextStyleSpan>[];
  }
}
