// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
part of 'page_object.dart';

final class ShapePageObject extends PageObject {
  const ShapePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    required this.shapeKind,
    this.strokeColorArgb = 0xFF2563EB,
    this.strokeWidth = 2.5,
    this.fillColorArgb,
    this.colorFollowsTheme = false,
    this.lineStyle = StrokeLineType.solid,
    this.cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    this.cartesianTickCount = 4,
    this.vectorStartNorm = const Vec2(0.08, 0.85),
    this.vectorEndNorm = const Vec2(0.92, 0.15),
    this.bracketOrientation = CurlyBracketOrientation.left,
    this.polylinePoints = const <Vec2>[],
    this.polylineClosed = false,
  });

  final PresetShapeKind shapeKind;
  final int strokeColorArgb;
  final double strokeWidth;
  final int? fillColorArgb;
  final bool colorFollowsTheme;
  final StrokeLineType lineStyle;
  final CartesianAxesMode cartesianAxesMode;
  final int cartesianTickCount;
  final Vec2 vectorStartNorm;
  final Vec2 vectorEndNorm;
  final CurlyBracketOrientation bracketOrientation;
  final List<Vec2> polylinePoints;
  final bool polylineClosed;

  /// Alias for [fillColorArgb] (`null` = No fill).
  int? get fillColorValue => fillColorArgb;

  /// Resolves the effective border color for light/dark paper surfaces.
  int resolvedStrokeColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return strokeColorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  /// Builds a pure-Dart geometric target so [ScribbleDetector] can hit-test
  /// this preset shape during "Scribble to erase".
  ScribbleShapeTarget toScribbleTarget() => _buildShapeScribbleTarget(this);

  ShapePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    PresetShapeKind? shapeKind,
    int? strokeColorArgb,
    double? strokeWidth,
    int? fillColorArgb,
    bool? colorFollowsTheme,
    StrokeLineType? lineStyle,
    double? rotationRadians,
    CartesianAxesMode? cartesianAxesMode,
    int? cartesianTickCount,
    Vec2? vectorStartNorm,
    Vec2? vectorEndNorm,
    CurlyBracketOrientation? bracketOrientation,
    List<Vec2>? polylinePoints,
    bool? polylineClosed,
    bool clearFill = false,
  }) => ShapePageObject(
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    zIndex: zIndex ?? this.zIndex,
    isLocked: isLocked ?? this.isLocked,
    shapeKind: shapeKind ?? this.shapeKind,
    strokeColorArgb: strokeColorArgb ?? this.strokeColorArgb,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    fillColorArgb: clearFill ? null : (fillColorArgb ?? this.fillColorArgb),
    colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
    lineStyle: lineStyle ?? this.lineStyle,
    rotationRadians: rotationRadians ?? this.rotationRadians,
    cartesianAxesMode: cartesianAxesMode ?? this.cartesianAxesMode,
    cartesianTickCount: cartesianTickCount ?? this.cartesianTickCount,
    vectorStartNorm: vectorStartNorm ?? this.vectorStartNorm,
    vectorEndNorm: vectorEndNorm ?? this.vectorEndNorm,
    bracketOrientation: bracketOrientation ?? this.bracketOrientation,
    polylinePoints: polylinePoints ?? this.polylinePoints,
    polylineClosed: polylineClosed ?? this.polylineClosed,
  );

  @override
  ShapePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) => copyWith(x: x, y: y, width: width, height: height);

  @override
  ShapePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  ShapePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  ShapePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  ShapePageObject copyWithZIndex(int zIndex) => copyWith(zIndex: zIndex);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'shape',
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'zIndex': zIndex,
    if (isLocked) 'isLocked': true,
    'shapeKind': shapeKind.name,
    'strokeColorArgb': strokeColorArgb,
    'strokeWidth': strokeWidth,
    'fillColorArgb': fillColorArgb,
    'colorFollowsTheme': colorFollowsTheme,
    if (lineStyle != StrokeLineType.solid) 'lineStyle': lineStyle.name,
    if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
    if (shapeKind == PresetShapeKind.cartesianAxes ||
        cartesianAxesMode != CartesianAxesMode.fourQuadrant)
      'axesMode': cartesianAxesMode.name,
    if (shapeKind == PresetShapeKind.cartesianAxes || cartesianTickCount != 4)
      'axesTicks': cartesianTickCount,
    if (shapeKind == PresetShapeKind.vector ||
        vectorStartNorm != const Vec2(0.08, 0.85))
      'vectorStart': <double>[vectorStartNorm.x, vectorStartNorm.y],
    if (shapeKind == PresetShapeKind.vector ||
        vectorEndNorm != const Vec2(0.92, 0.15))
      'vectorEnd': <double>[vectorEndNorm.x, vectorEndNorm.y],
    if (shapeKind == PresetShapeKind.curlyBracket ||
        bracketOrientation != CurlyBracketOrientation.left)
      'bracketOrientation': bracketOrientation.name,
    if (polylinePoints.isNotEmpty)
      'polylinePoints': <List<double>>[
        for (final p in polylinePoints) <double>[p.x, p.y],
      ],
    if (polylineClosed) 'polylineClosed': true,
  };
}
