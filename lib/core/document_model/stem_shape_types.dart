// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../ink_engine/ink_engine.dart';

/// Quadrant layout for `PresetShapeKind.cartesianAxes`.
enum CartesianAxesMode {
  fourQuadrant,
  firstQuadrant;

  static CartesianAxesMode fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return CartesianAxesMode.fourQuadrant;
  }
}

/// Orientation for `PresetShapeKind.curlyBracket`.
enum CurlyBracketOrientation {
  left,
  right,
  top,
  bottom;

  static CurlyBracketOrientation fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return CurlyBracketOrientation.left;
  }
}

/// Pure-Dart polyline stroke emitted by `StemShapesGeometry`.
final class StemShapeStroke {
  const StemShapeStroke(this.points, {this.closed = false});

  final List<Vec2> points;
  final bool closed;
}

/// Pure-Dart vector decomposition of a parametric STEM shape.
final class StemShapeVectorData {
  const StemShapeVectorData({
    this.fillPolygons = const <StemShapeStroke>[],
    this.visibleStrokes = const <StemShapeStroke>[],
  });

  final List<StemShapeStroke> fillPolygons;
  final List<StemShapeStroke> visibleStrokes;
}
