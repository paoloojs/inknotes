// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../ink_engine/ink_engine.dart';
import 'page_object.dart';
import 'page_object_enums.dart';
import 'stem_shape_builders.dart';
import 'stem_shape_types.dart';

/// Pure-Dart parametric vector geometry builders and `ShapePageObject`
/// factories for STEM page shapes: Cartesian axes (4-quadrant / 1st-quadrant
/// with ticks), directed vectors, smooth typographic curly brackets, and
/// multi-vertex polylines.
abstract final class StemShapesGeometry {
  static const List<Vec2> defaultPolylineNormalized =
      StemShapeBuilders.defaultPolylineNormalized;

  /// Builds 4-quadrant or 1st-quadrant Cartesian axes with arrowheads and
  /// regular tick marks.
  static StemShapeVectorData buildCartesianAxes({
    required double left,
    required double top,
    required double right,
    required double bottom,
    required double strokeWidth,
    CartesianAxesMode mode = CartesianAxesMode.fourQuadrant,
    int tickCount = 4,
  }) => StemShapeBuilders.buildCartesianAxes(
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    strokeWidth: strokeWidth,
    mode: mode,
    tickCount: tickCount,
  );

  /// Builds a directed vector from normalized [startNorm] to [endNorm] with a
  /// proportional arrowhead aligned to the shaft direction.
  static StemShapeVectorData buildVector({
    required double left,
    required double top,
    required double right,
    required double bottom,
    required double strokeWidth,
    Vec2 startNorm = const Vec2(0.08, 0.85),
    Vec2 endNorm = const Vec2(0.92, 0.15),
  }) => StemShapeBuilders.buildVector(
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    strokeWidth: strokeWidth,
    startNorm: startNorm,
    endNorm: endNorm,
  );

  /// Builds a smooth typographic curly brace (`{`, `}`, overbrace, underbrace)
  /// from four joined cubic Bézier segments.
  static StemShapeVectorData buildCurlyBracket({
    required double left,
    required double top,
    required double right,
    required double bottom,
    CurlyBracketOrientation orientation = CurlyBracketOrientation.left,
    int stepsPerSegment = 14,
  }) => StemShapeBuilders.buildCurlyBracket(
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    orientation: orientation,
    stepsPerSegment: stepsPerSegment,
  );

  /// Builds an open or closed polyline from normalized `[0..1]` vertices.
  static StemShapeVectorData buildPolyline({
    required double left,
    required double top,
    required double right,
    required double bottom,
    List<Vec2> normalizedPoints = const <Vec2>[],
    bool closed = false,
  }) => StemShapeBuilders.buildPolyline(
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    normalizedPoints: normalizedPoints,
    closed: closed,
  );

  /// Constructs a [ShapePageObject] of kind [PresetShapeKind.polyline] from
  /// world-space vertices, normalizing them into the padded bounding box.
  static ShapePageObject createPolylineFromWorldPoints({
    required String id,
    required List<Vec2> worldPoints,
    required int strokeColorArgb,
    required double strokeWidth,
    int? fillColorArgb,
    bool colorFollowsTheme = false,
    StrokeLineType lineStyle = StrokeLineType.solid,
    bool closed = false,
    int zIndex = 0,
  }) {
    if (worldPoints.length < 2) {
      final origin = worldPoints.isEmpty ? Vec2.zero : worldPoints.first;
      return ShapePageObject(
        id: id,
        x: origin.x - 12.0,
        y: origin.y - 12.0,
        width: 24.0,
        height: 24.0,
        zIndex: zIndex,
        shapeKind: PresetShapeKind.polyline,
        strokeColorArgb: strokeColorArgb,
        strokeWidth: strokeWidth,
        fillColorArgb: fillColorArgb,
        colorFollowsTheme: colorFollowsTheme,
        lineStyle: lineStyle,
        polylinePoints: defaultPolylineNormalized,
        polylineClosed: closed,
      );
    }

    final pad = math.max(6.0, strokeWidth);
    final rawBounds = Rect2D.fromIterable(worldPoints, padding: pad);
    final width = math.max(24.0, rawBounds.width);
    final height = math.max(24.0, rawBounds.height);
    final left = rawBounds.center.x - width * 0.5;
    final top = rawBounds.center.y - height * 0.5;

    final normalized = <Vec2>[
      for (final p in worldPoints)
        Vec2(
          ((p.x - left) / width).clamp(0.0, 1.0),
          ((p.y - top) / height).clamp(0.0, 1.0),
        ),
    ];

    return ShapePageObject(
      id: id,
      x: left,
      y: top,
      width: width,
      height: height,
      zIndex: zIndex,
      shapeKind: PresetShapeKind.polyline,
      strokeColorArgb: strokeColorArgb,
      strokeWidth: strokeWidth,
      fillColorArgb: fillColorArgb,
      colorFollowsTheme: colorFollowsTheme,
      lineStyle: lineStyle,
      polylinePoints: normalized,
      polylineClosed: closed && worldPoints.length >= 3,
    );
  }

  /// Constructs a [ShapePageObject] of kind [PresetShapeKind.vector] from
  /// world-space [start] and [end] endpoints.
  static ShapePageObject createVectorFromEndpoints({
    required String id,
    required Vec2 start,
    required Vec2 end,
    required int strokeColorArgb,
    required double strokeWidth,
    bool colorFollowsTheme = false,
    StrokeLineType lineStyle = StrokeLineType.solid,
    int zIndex = 0,
  }) {
    final pad = math.max(12.0, strokeWidth * 3.5);
    final rawBounds = Rect2D.fromIterable(<Vec2>[start, end], padding: pad);
    final width = math.max(28.0, rawBounds.width);
    final height = math.max(28.0, rawBounds.height);
    final left = rawBounds.center.x - width * 0.5;
    final top = rawBounds.center.y - height * 0.5;

    final startNorm = Vec2(
      ((start.x - left) / width).clamp(0.0, 1.0),
      ((start.y - top) / height).clamp(0.0, 1.0),
    );
    final endNorm = Vec2(
      ((end.x - left) / width).clamp(0.0, 1.0),
      ((end.y - top) / height).clamp(0.0, 1.0),
    );

    return ShapePageObject(
      id: id,
      x: left,
      y: top,
      width: width,
      height: height,
      zIndex: zIndex,
      shapeKind: PresetShapeKind.vector,
      strokeColorArgb: strokeColorArgb,
      strokeWidth: strokeWidth,
      colorFollowsTheme: colorFollowsTheme,
      lineStyle: lineStyle,
      vectorStartNorm: startNorm,
      vectorEndNorm: endNorm,
    );
  }
}
