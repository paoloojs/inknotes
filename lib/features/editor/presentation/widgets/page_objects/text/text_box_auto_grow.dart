// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import 'rich_text_editing_controller.dart';

/// Vertical auto-grow layout calculator for [TextPageObject] using Flutter's
/// [TextPainter] over the exact rich-text [TextSpan] hierarchy.
abstract final class TextBoxAutoGrow {
  static const double minBoxHeight = 44.0;
  static const double horizontalPadding = 12.0;

  /// Top drag strip (`22`) + vertical inner padding (`12`) + descender/caret
  /// safety margin (`8`) matching live `PageObjectTextBoxBody` chrome.
  static const double verticalChrome = 42.0;

  /// Measures the minimum box height needed to display [obj] at [widthOverride]
  /// (or `obj.width`) without clipping any wrapped line.
  static double computeMinHeight(
    TextPageObject obj, {
    required bool isDarkBackground,
    double? widthOverride,
  }) {
    final targetWidth = widthOverride ?? obj.width;
    final maxTextWidth = math.max(8.0, targetWidth - horizontalPadding);
    final measureText = obj.text.isEmpty ? 'Ag' : obj.text;
    final measureObj = obj.text.isEmpty ? obj.copyWith(text: measureText) : obj;
    final dir = TextBoxRichStyleHelper.resolveTextDirection(measureObj);
    final painter = TextPainter(
      text: TextBoxRichStyleHelper.buildRichTextSpan(
        measureObj,
        isDarkBackground: isDarkBackground,
      ),
      textAlign: TextBoxRichStyleHelper.resolveTextAlign(
        obj.align,
        textDirection: dir,
      ),
      textDirection: dir,
    );
    var textHeight = 0.0;
    try {
      painter.layout(maxWidth: maxTextWidth);
      textHeight = painter.height;
    } finally {
      painter.dispose();
    }

    // Account for a trailing newline that opens a fresh editable line.
    if (obj.text.endsWith('\n')) {
      textHeight += obj.fontSize * TextBoxRichStyleHelper.lineHeight;
    }
    return math.max(minBoxHeight, (textHeight + verticalChrome).ceilToDouble());
  }

  /// Returns [obj] with its `height` expanded (or refitted when [refitHeight]
  /// is true, e.g. during horizontal side-handle resize) so text never clips.
  static TextPageObject ensureHeightFits(
    TextPageObject obj, {
    required bool isDarkBackground,
    required bool isWhiteboard,
    required double pageHeight,
    bool refitHeight = false,
  }) {
    final minH = computeMinHeight(obj, isDarkBackground: isDarkBackground);
    final maxAllowedH = isWhiteboard
        ? double.infinity
        : math.max(minBoxHeight, pageHeight - obj.y);
    final clampedMinH = math.min(minH, maxAllowedH);

    final double nextHeight;
    if (refitHeight) {
      nextHeight = clampedMinH;
    } else if (clampedMinH > obj.height + 0.5) {
      nextHeight = clampedMinH;
    } else {
      return obj;
    }

    if ((nextHeight - obj.height).abs() <= 0.5) return obj;
    return obj.copyWith(height: nextHeight);
  }
}
