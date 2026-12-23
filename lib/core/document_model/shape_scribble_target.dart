// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
part of 'page_object.dart';

Vec2 _rotateShapePoint(ShapePageObject shape, Vec2 p) {
  if (shape.rotationRadians == 0.0) return p;
  final c = shape.bounds.center;
  final dx = p.x - c.x;
  final dy = p.y - c.y;
  final cosA = math.cos(shape.rotationRadians);
  final sinA = math.sin(shape.rotationRadians);
  return Vec2(c.x + dx * cosA - dy * sinA, c.y + dx * sinA + dy * cosA);
}

List<(Vec2, Vec2)> _rotateShapeSegments(
  ShapePageObject shape,
  List<(Vec2, Vec2)> segs,
) {
  if (shape.rotationRadians == 0.0) return segs;
  return <(Vec2, Vec2)>[
    for (final (a, b) in segs)
      (_rotateShapePoint(shape, a), _rotateShapePoint(shape, b)),
  ];
}

List<(Vec2, Vec2)> _stemDataToSegments(StemShapeVectorData data) {
  final segs = <(Vec2, Vec2)>[];
  for (final stroke in data.visibleStrokes) {
    final pts = stroke.points;
    if (pts.length < 2) continue;
    for (var i = 0; i < pts.length - 1; i++) {
      segs.add((pts[i], pts[i + 1]));
    }
    if (stroke.closed && pts.length >= 3) {
      segs.add((pts.last, pts.first));
    }
  }
  return segs;
}

ScribbleShapeTarget _buildShapeScribbleTarget(ShapePageObject shape) {
  final left = shape.x;
  final top = shape.y;
  final right = shape.x + shape.width;
  final bottom = shape.y + shape.height;
  final cx = shape.x + shape.width * 0.5;
  final cy = shape.y + shape.height * 0.5;
  final hitBounds = shape.rotatedBounds;
  final strokeWidth = shape.strokeWidth;

  switch (shape.shapeKind) {
    case PresetShapeKind.line:
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: false,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, <(Vec2, Vec2)>[
          (Vec2(left, bottom), Vec2(right, top)),
        ]),
      );

    case PresetShapeKind.arrow:
      final headLen = math.min(
        math.max(10.0, strokeWidth * 4.5),
        shape.width * 0.42,
      );
      final headHalf = math.min(
        math.max(8.0, strokeWidth * 3.4),
        shape.height * 0.45,
      );
      final tip = Vec2(right, cy);
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: false,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, <(Vec2, Vec2)>[
          (Vec2(left, cy), tip),
          (Vec2(right - headLen, cy - headHalf), tip),
          (tip, Vec2(right - headLen, cy + headHalf)),
        ]),
      );

    case PresetShapeKind.cartesianAxes:
      final data = StemShapeBuilders.buildCartesianAxes(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        strokeWidth: strokeWidth,
        mode: shape.cartesianAxesMode,
        tickCount: shape.cartesianTickCount,
      );
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: false,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, _stemDataToSegments(data)),
      );

    case PresetShapeKind.vector:
      final data = StemShapeBuilders.buildVector(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        strokeWidth: strokeWidth,
        startNorm: shape.vectorStartNorm,
        endNorm: shape.vectorEndNorm,
      );
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: false,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, _stemDataToSegments(data)),
      );

    case PresetShapeKind.curlyBracket:
      final data = StemShapeBuilders.buildCurlyBracket(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        orientation: shape.bracketOrientation,
        stepsPerSegment: 6,
      );
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: false,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, _stemDataToSegments(data)),
      );

    case PresetShapeKind.polyline:
      final data = StemShapeBuilders.buildPolyline(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        normalizedPoints: shape.polylinePoints,
        closed: shape.polylineClosed,
      );
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: shape.polylineClosed && data.fillPolygons.isNotEmpty,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, _stemDataToSegments(data)),
      );

    case PresetShapeKind.parabola:
      final segs = <(Vec2, Vec2)>[];
      const steps = 8;
      Vec2? prev;
      for (var i = 0; i <= steps; i++) {
        final t = -1.0 + 2.0 * (i / steps);
        final px = cx + t * (shape.width * 0.48);
        final py = bottom - (1.0 - t * t) * (shape.height * 0.92);
        final pt = Vec2(px, py);
        if (prev != null) segs.add((prev, pt));
        prev = pt;
      }
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isClosedArea: false,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, segs),
      );

    case PresetShapeKind.circle:
    case PresetShapeKind.sphere:
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        isEllipse: shape.rotationRadians == 0.0,
        strokeWidth: strokeWidth,
        segments: shape.rotationRadians == 0.0
            ? const <(Vec2, Vec2)>[]
            : _rotateShapeSegments(shape, <(Vec2, Vec2)>[
                (Vec2(left, top), Vec2(right, top)),
                (Vec2(right, top), Vec2(right, bottom)),
                (Vec2(right, bottom), Vec2(left, bottom)),
                (Vec2(left, bottom), Vec2(left, top)),
              ]),
      );

    case PresetShapeKind.triangle:
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, <(Vec2, Vec2)>[
          (Vec2(cx, top), Vec2(right, bottom)),
          (Vec2(right, bottom), Vec2(left, bottom)),
          (Vec2(left, bottom), Vec2(cx, top)),
        ]),
      );

    case PresetShapeKind.rightTriangle:
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, <(Vec2, Vec2)>[
          (Vec2(left, top), Vec2(right, bottom)),
          (Vec2(right, bottom), Vec2(left, bottom)),
          (Vec2(left, bottom), Vec2(left, top)),
        ]),
      );

    case PresetShapeKind.diamond:
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, <(Vec2, Vec2)>[
          (Vec2(cx, top), Vec2(right, cy)),
          (Vec2(right, cy), Vec2(cx, bottom)),
          (Vec2(cx, bottom), Vec2(left, cy)),
          (Vec2(left, cy), Vec2(cx, top)),
        ]),
      );

    case PresetShapeKind.square:
    case PresetShapeKind.roundedRect:
    case PresetShapeKind.pentagon:
    case PresetShapeKind.hexagon:
    case PresetShapeKind.cuboid:
    case PresetShapeKind.squarePyramid:
    case PresetShapeKind.triangularPrism:
    case PresetShapeKind.cone:
    case PresetShapeKind.cylinder:
    case PresetShapeKind.hollowCylinder:
    case PresetShapeKind.paraboloid:
    case PresetShapeKind.frustum:
      return ScribbleShapeTarget(
        id: shape.id,
        bounds: hitBounds,
        strokeWidth: strokeWidth,
        segments: _rotateShapeSegments(shape, <(Vec2, Vec2)>[
          (Vec2(left, top), Vec2(right, top)),
          (Vec2(right, top), Vec2(right, bottom)),
          (Vec2(right, bottom), Vec2(left, bottom)),
          (Vec2(left, bottom), Vec2(left, top)),
        ]),
      );
  }
}
