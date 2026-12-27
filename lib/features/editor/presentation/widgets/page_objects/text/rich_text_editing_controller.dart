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

  TextPageObject get model => _model;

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

    if (textChanged) {
      final clampedBase = selection.baseOffset.clamp(0, nextModel.text.length);
      final clampedExtent = selection.extentOffset.clamp(
        0,
        nextModel.text.length,
      );
      final nextValue = TextEditingValue(
        text: nextModel.text,
        selection: selection.isValid
            ? TextSelection(
                baseOffset: clampedBase,
                extentOffset: clampedExtent,
              )
            : TextSelection.collapsed(offset: nextModel.text.length),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_isDisposed && text != _model.text) {
          value = nextValue;
        }
      });
    }
  }

  bool _isDisposed = false;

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
      final updated = currentModel.copyWith(
        text: smartList.text,
        spans: TextSpanOperations.pruneRedundant(smartList.spans, currentModel),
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
    final updated = currentModel.copyWith(
      text: newText,
      spans: TextSpanOperations.pruneRedundant(adjustedSpans, currentModel),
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
    _model = updatedModel;
    pendingTypingStyle = null;
    value = TextEditingValue(text: updatedModel.text, selection: nextSelection);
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
    return TextBoxRichStyleHelper.buildRichTextSpan(
      effectiveModel,
      isDarkBackground: isDarkBackground,
      baseStyleOverride: style,
    );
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
