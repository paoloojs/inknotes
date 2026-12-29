// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../domain/page_model.dart';
import 'rich_text_editing_controller.dart';
import 'text_box_auto_grow.dart';

/// Disposal-safe rich-text Copy / Cut / Paste helpers backing
/// `TextFloatingToolbarActions`.
abstract final class TextFloatingToolbarClipboard {
  static bool isLiveBinding(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) =>
      binding != null &&
      binding.objectId == obj.id &&
      !binding.controller.isDisposed;

  static TextSelection? activeRangeSelection(
    TextPageObject obj,
    ActiveTextEditingBinding? binding,
  ) {
    if (!isLiveBinding(obj, binding)) return null;
    final sel = binding!.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final s = math.min(sel.start, sel.end).clamp(0, obj.text.length);
    final e = math.max(sel.start, sel.end).clamp(0, obj.text.length);
    if (e <= s) return null;
    return TextSelection(baseOffset: s, extentOffset: e);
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

  static Future<void> copy({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
  }) async {
    final range = activeRangeSelection(obj, binding);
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

  static Future<TextPageObject?> cut({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
  }) async {
    final range = activeRangeSelection(obj, binding);
    final start = range?.start ?? 0;
    final end = range?.end ?? obj.text.length;
    if (end <= start) return null;

    await copy(obj: obj, binding: binding);
    if (binding != null && binding.controller.isDisposed) return null;
    final latestObj = page == null
        ? obj
        : switch (page.objectById(obj.id)) {
            final TextPageObject t => t,
            _ => null,
          };
    if (latestObj == null) return null;
    final safeStart = start.clamp(0, latestObj.text.length);
    final safeEnd = end.clamp(safeStart, latestObj.text.length);
    if (safeEnd <= safeStart) return null;

    final nextText =
        latestObj.text.substring(0, safeStart) +
        latestObj.text.substring(safeEnd);
    final nextSpans = TextSpanOperations.applyRangeReplacements(
      latestObj.spans,
      edits: <TextRangeReplacement>[
        TextRangeReplacement(
          start: safeStart,
          end: safeEnd,
          replacementLength: 0,
        ),
      ],
      oldTextLength: latestObj.text.length,
      newTextLength: nextText.length,
    );
    final updated = _maybeAutoGrow(
      latestObj.copyWith(text: nextText, spans: nextSpans),
      page,
    );
    if (isLiveBinding(latestObj, binding)) {
      binding!.controller.applyProgrammaticEdit(
        updatedModel: updated,
        nextSelection: TextSelection.collapsed(offset: safeStart),
      );
    }
    return updated;
  }

  static Future<TextPageObject?> paste({
    required TextPageObject obj,
    required ActiveTextEditingBinding? binding,
    required EditorPageSession? page,
    required bool plainTextOnly,
  }) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text;
    if (pasted == null || pasted.isEmpty) return null;
    if (binding != null && binding.controller.isDisposed) return null;
    final latestObj = page == null
        ? obj
        : switch (page.objectById(obj.id)) {
            final TextPageObject t => t,
            _ => null,
          };
    if (latestObj == null) return null;

    final int start;
    final int end;
    if (isLiveBinding(latestObj, binding) &&
        binding!.controller.selection.isValid) {
      final sel = binding.controller.selection;
      start = math.min(sel.start, sel.end).clamp(0, latestObj.text.length);
      end = math.max(sel.start, sel.end).clamp(0, latestObj.text.length);
    } else {
      start = latestObj.text.length;
      end = latestObj.text.length;
    }

    final nextText =
        latestObj.text.substring(0, start) +
        pasted +
        latestObj.text.substring(end);
    var nextSpans = TextSpanOperations.applyRangeReplacements(
      latestObj.spans,
      edits: <TextRangeReplacement>[
        TextRangeReplacement(
          start: start,
          end: end,
          replacementLength: pasted.length,
        ),
      ],
      oldTextLength: latestObj.text.length,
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
    final withText = latestObj.copyWith(text: nextText);
    final updated = _maybeAutoGrow(
      withText.copyWith(
        spans: TextSpanOperations.pruneRedundant(nextSpans, withText),
      ),
      page,
    );
    if (isLiveBinding(latestObj, binding)) {
      binding!.controller.applyProgrammaticEdit(
        updatedModel: updated,
        nextSelection: TextSelection.collapsed(offset: start + pasted.length),
      );
    }
    return updated;
  }
}
