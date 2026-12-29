// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../core/document_model/document_model.dart';

/// Persisted default formatting preferences applied to newly created
/// [TextPageObject]s ("Set as default style" in the Floating Text Bar).
final class TextBoxDefaults {
  const TextBoxDefaults({
    this.fontSize = 16.0,
    this.isBold = false,
    this.isItalic = false,
    this.isUnderline = false,
    this.isStrikethrough = false,
    this.align = TextObjectAlign.left,
    this.colorArgb = 0xFF1A1D24,
    this.colorFollowsTheme = true,
    this.highlightColorValue,
    this.backgroundColorValue,
    this.borderColorValue,
    this.fontFamily = TextObjectFontFamily.sans,
    this.customColors = const <int>[],
  });

  factory TextBoxDefaults.fromTextObject(
    TextPageObject obj, {
    List<int> customColors = const <int>[],
  }) => TextBoxDefaults(
    fontSize: obj.fontSize.clamp(10.0, 64.0),
    isBold: obj.isBold,
    isItalic: obj.isItalic,
    isUnderline: obj.isUnderline,
    isStrikethrough: obj.isStrikethrough,
    align: obj.align,
    colorArgb: obj.colorArgb,
    colorFollowsTheme: obj.colorFollowsTheme,
    highlightColorValue: obj.highlightColorValue,
    backgroundColorValue: obj.backgroundColorValue,
    borderColorValue: obj.borderColorValue,
    fontFamily: obj.fontFamily,
    customColors: List<int>.unmodifiable(customColors),
  );

  final double fontSize;
  final bool isBold;
  final bool isItalic;
  final bool isUnderline;
  final bool isStrikethrough;
  final TextObjectAlign align;
  final int colorArgb;
  final bool colorFollowsTheme;
  final int? highlightColorValue;
  final int? backgroundColorValue;
  final int? borderColorValue;
  final TextObjectFontFamily fontFamily;
  final List<int> customColors;

  TextBoxDefaults copyWith({
    double? fontSize,
    bool? isBold,
    bool? isItalic,
    bool? isUnderline,
    bool? isStrikethrough,
    TextObjectAlign? align,
    int? colorArgb,
    bool? colorFollowsTheme,
    int? highlightColorValue,
    bool clearHighlightColor = false,
    int? backgroundColorValue,
    bool clearBackgroundColor = false,
    int? borderColorValue,
    bool clearBorderColor = false,
    TextObjectFontFamily? fontFamily,
    List<int>? customColors,
  }) => TextBoxDefaults(
    fontSize: fontSize ?? this.fontSize,
    isBold: isBold ?? this.isBold,
    isItalic: isItalic ?? this.isItalic,
    isUnderline: isUnderline ?? this.isUnderline,
    isStrikethrough: isStrikethrough ?? this.isStrikethrough,
    align: align ?? this.align,
    colorArgb: colorArgb ?? this.colorArgb,
    colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
    highlightColorValue: clearHighlightColor
        ? null
        : (highlightColorValue ?? this.highlightColorValue),
    backgroundColorValue: clearBackgroundColor
        ? null
        : (backgroundColorValue ?? this.backgroundColorValue),
    borderColorValue: clearBorderColor
        ? null
        : (borderColorValue ?? this.borderColorValue),
    fontFamily: fontFamily ?? this.fontFamily,
    customColors: customColors ?? this.customColors,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'fontSize': fontSize,
    'isBold': isBold,
    'isItalic': isItalic,
    'isUnderline': isUnderline,
    'isStrikethrough': isStrikethrough,
    'align': align.name,
    'colorArgb': colorArgb,
    'colorFollowsTheme': colorFollowsTheme,
    if (highlightColorValue != null) 'highlightColorValue': highlightColorValue,
    if (backgroundColorValue != null)
      'backgroundColorValue': backgroundColorValue,
    if (borderColorValue != null) 'borderColorValue': borderColorValue,
    'fontFamily': fontFamily.name,
    if (customColors.isNotEmpty) 'customColors': customColors,
  };

  static TextBoxDefaults fromJson(Object? raw) {
    if (raw is! Map) return const TextBoxDefaults();
    final rawSize = raw['fontSize'];
    final fontSize = (rawSize is num && rawSize.isFinite)
        ? rawSize.toDouble().clamp(10.0, 64.0)
        : 16.0;
    final rawColors = raw['customColors'];
    final customColors = <int>[];
    if (rawColors is List) {
      for (final item in rawColors) {
        if (item is int) {
          final opaque = 0xFF000000 | (item & 0x00FFFFFF);
          if (!customColors.contains(opaque)) {
            customColors.add(opaque);
            if (customColors.length >= 12) break;
          }
        }
      }
    }
    final rawColorArgb = raw['colorArgb'];
    final rawHighlight = raw['highlightColorValue'];
    final rawBackground = raw['backgroundColorValue'];
    final rawBorder = raw['borderColorValue'];
    return TextBoxDefaults(
      fontSize: fontSize,
      isBold: raw['isBold'] is bool ? raw['isBold'] as bool : false,
      isItalic: raw['isItalic'] is bool ? raw['isItalic'] as bool : false,
      isUnderline: raw['isUnderline'] is bool
          ? raw['isUnderline'] as bool
          : false,
      isStrikethrough: raw['isStrikethrough'] is bool
          ? raw['isStrikethrough'] as bool
          : false,
      align: TextObjectAlign.fromName(
        raw['align'] is String ? raw['align'] as String : null,
      ),
      colorArgb: (rawColorArgb is num && rawColorArgb.isFinite)
          ? rawColorArgb.toInt()
          : 0xFF1A1D24,
      colorFollowsTheme: raw['colorFollowsTheme'] is bool
          ? raw['colorFollowsTheme'] as bool
          : true,
      highlightColorValue: (rawHighlight is num && rawHighlight.isFinite)
          ? rawHighlight.toInt()
          : null,
      backgroundColorValue: (rawBackground is num && rawBackground.isFinite)
          ? rawBackground.toInt()
          : null,
      borderColorValue: (rawBorder is num && rawBorder.isFinite)
          ? rawBorder.toInt()
          : null,
      fontFamily: TextObjectFontFamily.fromName(
        raw['fontFamily'] is String ? raw['fontFamily'] as String : null,
      ),
      customColors: List<int>.unmodifiable(customColors),
    );
  }

  static bool _listEquals(List<int> a, List<int> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TextBoxDefaults &&
          fontSize == other.fontSize &&
          isBold == other.isBold &&
          isItalic == other.isItalic &&
          isUnderline == other.isUnderline &&
          isStrikethrough == other.isStrikethrough &&
          align == other.align &&
          colorArgb == other.colorArgb &&
          colorFollowsTheme == other.colorFollowsTheme &&
          highlightColorValue == other.highlightColorValue &&
          backgroundColorValue == other.backgroundColorValue &&
          borderColorValue == other.borderColorValue &&
          fontFamily == other.fontFamily &&
          _listEquals(customColors, other.customColors));

  @override
  int get hashCode => Object.hash(
    fontSize,
    isBold,
    isItalic,
    isUnderline,
    isStrikethrough,
    align,
    colorArgb,
    colorFollowsTheme,
    highlightColorValue,
    backgroundColorValue,
    borderColorValue,
    fontFamily,
    Object.hashAll(customColors),
  );
}
