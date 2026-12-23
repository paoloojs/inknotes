// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
part of 'page_object.dart';

final class ImagePageObject extends PageObject {
  const ImagePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    required this.imageRelPath,
    this.fallbackAbsPath,
  });

  /// Path relative to the app storage root (`notebooks/<id>/assets/<uuid>.ext`).
  final String imageRelPath;

  /// Fallback absolute path used in standalone non-persistent sessions.
  final String? fallbackAbsPath;

  ImagePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? imageRelPath,
    String? fallbackAbsPath,
  }) => ImagePageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    imageRelPath: imageRelPath ?? this.imageRelPath,
    fallbackAbsPath: fallbackAbsPath ?? this.fallbackAbsPath,
  );

  @override
  ImagePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  ImagePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  ImagePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  ImagePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  ImagePageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'image',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    'imageRelPath': imageRelPath,
    if (fallbackAbsPath != null) 'fallbackAbsPath': fallbackAbsPath,
  };
}

/// Vector LaTeX equation object placed on a notebook page.
final class EquationPageObject extends PageObject {
  const EquationPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.latex = '',
    this.colorArgb = 0xFF1A1D24,
    this.colorFollowsTheme = true,
    this.fontSizePt = 22.0,
  });

  final String latex;
  final int colorArgb;
  final bool colorFollowsTheme;
  final double fontSizePt;

  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  EquationPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? latex,
    int? colorArgb,
    bool? colorFollowsTheme,
    double? fontSizePt,
  }) => EquationPageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    latex: latex ?? this.latex,
    colorArgb: colorArgb ?? this.colorArgb,
    colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
    fontSizePt: fontSizePt ?? this.fontSizePt,
  );

  @override
  EquationPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  EquationPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  EquationPageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  EquationPageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  EquationPageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'equation',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    'latex': latex,
    'colorArgb': colorArgb,
    'colorFollowsTheme': colorFollowsTheme,
    'fontSizePt': fontSizePt,
  };
}

/// Interactive active-recall Study Tape strip placed over notes to hide/reveal
/// answers or formulas on tap.
final class TapePageObject extends PageObject {
  const TapePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.colorArgb = defaultColorArgb,
    this.isRevealed = false,
    this.label,
  });

  static const int defaultColorArgb = 0xFFF59E0B;
  static const List<int> palette = <int>[
    0xFFF59E0B, // Warm Amber
    0xFF3B82F6, // Cobalt Blue
    0xFF10B981, // Emerald
    0xFFEC4899, // Rose Pink
    0xFF8B5CF6, // Violet
  ];

  final int colorArgb;
  final bool isRevealed;
  final String? label;

  TapePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    int? colorArgb,
    bool? isRevealed,
    String? label,
    bool clearLabel = false,
  }) => TapePageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    colorArgb: colorArgb ?? this.colorArgb,
    isRevealed: isRevealed ?? this.isRevealed,
    label: clearLabel ? null : (label ?? this.label),
  );

  @override
  TapePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  TapePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  TapePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  TapePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  TapePageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'tape',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    'colorArgb': colorArgb,
    'isRevealed': isRevealed,
    if (label != null) 'label': label,
  };
}
