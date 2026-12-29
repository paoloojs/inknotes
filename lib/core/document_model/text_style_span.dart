// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Supported cross-platform font families for a `TextPageObject` and its
/// rich-text spans.
enum TextObjectFontFamily {
  sans,
  serif,
  mono;

  static TextObjectFontFamily fromName(String? value) {
    if (value == null) return TextObjectFontFamily.sans;
    for (final v in values) {
      if (v.name == value) return v;
    }
    return TextObjectFontFamily.sans;
  }
}

/// Optional inline style override applied to `[start, end)` UTF-16 code units
/// inside a `TextPageObject.text`.
///
/// Strictly pure-Dart and backwards-compatible: `highlightColorValue == 0`
/// explicitly clears an inherited box-level highlight on this range, whereas
/// `null` inherits the box default.
final class TextStyleSpan {
  const TextStyleSpan({
    required this.start,
    required this.end,
    this.isBold,
    this.isItalic,
    this.isUnderline,
    this.isStrikethrough,
    this.colorValue,
    this.highlightColorValue,
    this.fontSize,
    this.fontFamily,
  });

  final int start;
  final int end;
  final bool? isBold;
  final bool? isItalic;
  final bool? isUnderline;
  final bool? isStrikethrough;
  final int? colorValue;
  final int? highlightColorValue;
  final double? fontSize;
  final TextObjectFontFamily? fontFamily;

  bool get hasOverrides =>
      isBold != null ||
      isItalic != null ||
      isUnderline != null ||
      isStrikethrough != null ||
      colorValue != null ||
      highlightColorValue != null ||
      fontSize != null ||
      fontFamily != null;

  bool hasSameStyleAs(TextStyleSpan other) =>
      isBold == other.isBold &&
      isItalic == other.isItalic &&
      isUnderline == other.isUnderline &&
      isStrikethrough == other.isStrikethrough &&
      colorValue == other.colorValue &&
      highlightColorValue == other.highlightColorValue &&
      fontSize == other.fontSize &&
      fontFamily == other.fontFamily;

  /// Returns a new span with non-null style overrides from `this` layered over
  /// [base] on `[rangeStart, rangeEnd)`.
  TextStyleSpan layerOver(
    TextStyleSpan? base, {
    required int rangeStart,
    required int rangeEnd,
  }) => TextStyleSpan(
    start: rangeStart,
    end: rangeEnd,
    isBold: isBold ?? base?.isBold,
    isItalic: isItalic ?? base?.isItalic,
    isUnderline: isUnderline ?? base?.isUnderline,
    isStrikethrough: isStrikethrough ?? base?.isStrikethrough,
    colorValue: colorValue ?? base?.colorValue,
    highlightColorValue: highlightColorValue ?? base?.highlightColorValue,
    fontSize: fontSize ?? base?.fontSize,
    fontFamily: fontFamily ?? base?.fontFamily,
  );

  TextStyleSpan copyWith({
    int? start,
    int? end,
    bool? isBold,
    bool clearIsBold = false,
    bool? isItalic,
    bool clearIsItalic = false,
    bool? isUnderline,
    bool clearIsUnderline = false,
    bool? isStrikethrough,
    bool clearIsStrikethrough = false,
    int? colorValue,
    bool clearColorValue = false,
    int? highlightColorValue,
    bool clearHighlightColorValue = false,
    double? fontSize,
    bool clearFontSize = false,
    TextObjectFontFamily? fontFamily,
    bool clearFontFamily = false,
  }) => TextStyleSpan(
    start: start ?? this.start,
    end: end ?? this.end,
    isBold: clearIsBold ? null : (isBold ?? this.isBold),
    isItalic: clearIsItalic ? null : (isItalic ?? this.isItalic),
    isUnderline: clearIsUnderline ? null : (isUnderline ?? this.isUnderline),
    isStrikethrough: clearIsStrikethrough
        ? null
        : (isStrikethrough ?? this.isStrikethrough),
    colorValue: clearColorValue ? null : (colorValue ?? this.colorValue),
    highlightColorValue: clearHighlightColorValue
        ? null
        : (highlightColorValue ?? this.highlightColorValue),
    fontSize: clearFontSize ? null : (fontSize ?? this.fontSize),
    fontFamily: clearFontFamily ? null : (fontFamily ?? this.fontFamily),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'start': start,
    'end': end,
    if (isBold != null) 'isBold': isBold,
    if (isItalic != null) 'isItalic': isItalic,
    if (isUnderline != null) 'isUnderline': isUnderline,
    if (isStrikethrough != null) 'isStrikethrough': isStrikethrough,
    if (colorValue != null) 'colorValue': colorValue,
    if (highlightColorValue != null) 'highlightColorValue': highlightColorValue,
    if (fontSize != null) 'fontSize': fontSize,
    if (fontFamily != null) 'fontFamily': fontFamily!.name,
  };

  static TextStyleSpan? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final startNum = raw['start'];
    final endNum = raw['end'];
    if (startNum is! num || endNum is! num) return null;
    if (!startNum.isFinite || !endNum.isFinite) return null;
    final start = startNum.toInt();
    final end = endNum.toInt();
    if (start < 0 || end <= start) return null;

    final rawFontSize = raw['fontSize'];
    final double? parsedFontSize;
    if (rawFontSize is num && rawFontSize.isFinite && rawFontSize > 0) {
      parsedFontSize = rawFontSize.toDouble().clamp(8.0, 96.0);
    } else {
      parsedFontSize = null;
    }

    final rawFontFamily = raw['fontFamily'];
    final parsedFontFamily = rawFontFamily is String
        ? TextObjectFontFamily.fromName(rawFontFamily)
        : null;

    final rawColorValue = raw['colorValue'];
    final rawHighlightColorValue = raw['highlightColorValue'];
    final span = TextStyleSpan(
      start: start,
      end: end,
      isBold: raw['isBold'] is bool ? raw['isBold'] as bool : null,
      isItalic: raw['isItalic'] is bool ? raw['isItalic'] as bool : null,
      isUnderline: raw['isUnderline'] is bool
          ? raw['isUnderline'] as bool
          : null,
      isStrikethrough: raw['isStrikethrough'] is bool
          ? raw['isStrikethrough'] as bool
          : null,
      colorValue: (rawColorValue is num && rawColorValue.isFinite)
          ? rawColorValue.toInt()
          : null,
      highlightColorValue:
          (rawHighlightColorValue is num && rawHighlightColorValue.isFinite)
          ? rawHighlightColorValue.toInt()
          : null,
      fontSize: parsedFontSize,
      fontFamily: parsedFontFamily,
    );
    return span.hasOverrides ? span : null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TextStyleSpan &&
          start == other.start &&
          end == other.end &&
          hasSameStyleAs(other));

  @override
  int get hashCode => Object.hash(
    start,
    end,
    isBold,
    isItalic,
    isUnderline,
    isStrikethrough,
    colorValue,
    highlightColorValue,
    fontSize,
    fontFamily,
  );
}

/// Fully resolved contiguous run of characters ready for canvas or PDF layout.
final class ResolvedTextRun {
  const ResolvedTextRun({
    required this.start,
    required this.end,
    required this.text,
    required this.isBold,
    required this.isItalic,
    required this.isUnderline,
    required this.isStrikethrough,
    required this.colorArgb,
    required this.colorFollowsTheme,
    required this.highlightColorValue,
    required this.fontSize,
    required this.fontFamily,
  });

  final int start;
  final int end;
  final String text;
  final bool isBold;
  final bool isItalic;
  final bool isUnderline;
  final bool isStrikethrough;
  final int colorArgb;
  final bool colorFollowsTheme;
  final int? highlightColorValue;
  final double fontSize;
  final TextObjectFontFamily fontFamily;

  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }
}

/// Effective formatting state computed for a cursor position or text selection.
final class EffectiveTextStyle {
  const EffectiveTextStyle({
    required this.isBold,
    required this.isItalic,
    required this.isUnderline,
    required this.isStrikethrough,
    required this.colorArgb,
    required this.colorFollowsTheme,
    required this.highlightColorValue,
    required this.fontSize,
    required this.fontFamily,
  });

  final bool isBold;
  final bool isItalic;
  final bool isUnderline;
  final bool isStrikethrough;
  final int colorArgb;
  final bool colorFollowsTheme;
  final int? highlightColorValue;
  final double fontSize;
  final TextObjectFontFamily fontFamily;
}

/// Descriptor of a single text replacement edit (`[start, end)` replaced with
/// [replacementLength] code units) used for multi-range span remapping.
final class TextRangeReplacement {
  const TextRangeReplacement({
    required this.start,
    required this.end,
    required this.replacementLength,
  });

  final int start;
  final int end;
  final int replacementLength;
}
