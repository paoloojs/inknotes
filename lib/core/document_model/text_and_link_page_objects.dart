// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
part of 'page_object.dart';

final class TextPageObject extends PageObject {
  const TextPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.text = '',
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
    this.spans = const <TextStyleSpan>[],
  });

  final String text;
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
  final List<TextStyleSpan> spans;

  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  TextPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? text,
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
    List<TextStyleSpan>? spans,
  }) => TextPageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    text: text ?? this.text,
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
    spans: spans ?? this.spans,
  );

  @override
  TextPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  TextPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  TextPageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  TextPageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  TextPageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'text',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    'text': text,
    'fontSize': fontSize,
    'isBold': isBold,
    'isItalic': isItalic,
    if (isUnderline) 'isUnderline': true,
    if (isStrikethrough) 'isStrikethrough': true,
    'align': align.name,
    'colorArgb': colorArgb,
    'colorFollowsTheme': colorFollowsTheme,
    if (highlightColorValue != null) 'highlightColorValue': highlightColorValue,
    if (backgroundColorValue != null)
      'backgroundColorValue': backgroundColorValue,
    if (borderColorValue != null) 'borderColorValue': borderColorValue,
    if (fontFamily != TextObjectFontFamily.sans) 'fontFamily': fontFamily.name,
    if (spans.isNotEmpty)
      'spans': <Map<String, Object?>>[for (final s in spans) s.toJson()],
  };
}

final class StickyNotePageObject extends PageObject {
  const StickyNotePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.text = '',
    this.noteColor = StickyNoteColor.yellow,
    this.fontSize = 14.0,
  });

  final String text;
  final StickyNoteColor noteColor;
  final double fontSize;

  StickyNotePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? text,
    StickyNoteColor? noteColor,
    double? fontSize,
  }) => StickyNotePageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    text: text ?? this.text,
    noteColor: noteColor ?? this.noteColor,
    fontSize: fontSize ?? this.fontSize,
  );

  @override
  StickyNotePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  StickyNotePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  StickyNotePageObject copyWithLocked(bool locked) =>
      copyWith(isLocked: locked);

  @override
  StickyNotePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  StickyNotePageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'sticky',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    'text': text,
    'noteColor': noteColor.name,
    'fontSize': fontSize,
  };
}

/// Interactive internal hyperlink pill placed on a notebook page that jumps to
/// another page in the same notebook or in a different local notebook.
final class InternalLinkPageObject extends PageObject {
  const InternalLinkPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.targetNotebookId,
    this.targetPageId,
    this.targetPageIndex,
    this.label = '',
    this.colorArgb = defaultColorArgb,
    this.targetNotebookTitle,
  });

  static const int defaultColorArgb = 0xFF2563EB;
  static const List<int> palette = <int>[
    0xFF2563EB,
    0xFF7C3AED,
    0xFF0D9488,
    0xFFD97706,
    0xFFDC2626,
  ];

  /// Target notebook ID (`null` means same/current notebook; non-null may equal
  /// the current notebook ID or reference another local notebook).
  final String? targetNotebookId;

  /// Preferred stable page ID that survives page reordering and insertions.
  final String? targetPageId;

  /// Optional 0-based fallback page index when [targetPageId] is absent.
  final int? targetPageIndex;

  /// User-visible display label (e.g. `"Theorem 3"` or `"Page 4"`).
  final String label;

  /// Accent color ARGB for the link pill.
  final int colorArgb;

  /// Optional cached notebook title for cross-notebook link display.
  final String? targetNotebookTitle;

  bool isSameNotebook(String? currentNotebookId) =>
      targetNotebookId == null ||
      (currentNotebookId != null && targetNotebookId == currentNotebookId);

  InternalLinkPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? targetNotebookId,
    bool clearTargetNotebookId = false,
    String? targetPageId,
    bool clearTargetPageId = false,
    int? targetPageIndex,
    bool clearTargetPageIndex = false,
    String? label,
    int? colorArgb,
    String? targetNotebookTitle,
    bool clearTargetNotebookTitle = false,
  }) => InternalLinkPageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    targetNotebookId: clearTargetNotebookId
        ? null
        : (targetNotebookId ?? this.targetNotebookId),
    targetPageId: clearTargetPageId
        ? null
        : (targetPageId ?? this.targetPageId),
    targetPageIndex: clearTargetPageIndex
        ? null
        : (targetPageIndex ?? this.targetPageIndex),
    label: label ?? this.label,
    colorArgb: colorArgb ?? this.colorArgb,
    targetNotebookTitle: clearTargetNotebookTitle
        ? null
        : (targetNotebookTitle ?? this.targetNotebookTitle),
  );

  @override
  InternalLinkPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  InternalLinkPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  InternalLinkPageObject copyWithLocked(bool locked) =>
      copyWith(isLocked: locked);

  @override
  InternalLinkPageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  InternalLinkPageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'internal_link',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    if (targetNotebookId != null) 'targetNotebookId': targetNotebookId,
    if (targetPageId != null) 'targetPageId': targetPageId,
    if (targetPageIndex != null) 'targetPageIndex': targetPageIndex,
    'label': label,
    'colorArgb': colorArgb,
    if (targetNotebookTitle != null) 'targetNotebookTitle': targetNotebookTitle,
  };
}
