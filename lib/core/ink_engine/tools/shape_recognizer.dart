// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke_point.dart';

/// Geometric primitive recognized by "Draw and Hold" (Hold-to-Shape).
enum RecognizedShapeKind { line, arrow, circle, ellipse, triangle, rectangle }

/// Recognized shape specification capable of regenerating crisp [StrokePoint]s
/// interactively as the user moves the stylus before lifting.
final class RecognizedShape {
  const RecognizedShape({
    required this.kind,
    required this.anchor,
    required this.handle,
    required this.center,
    required this.radiusX,
    required this.radiusY,
    required this.rotationRadians,
    required this.vertices,
    required this.averagePressure,
    this.activeVertexIndex = -1,
    this.baseHandle,
    this.baseRadiusX,
    this.baseRadiusY,
    this.baseRotationRadians,
    this.baseVertices,
  });

  static const double _minRadius = 5.0;
  static const double _maxRadius = 2000.0;
  static const double _centerFreezeDistSq = 36.0;
  static const int _maxSegmentSamples = 2048;

  final RecognizedShapeKind kind;
  final Vec2 anchor;
  final Vec2 handle;
  final Vec2 center;
  final double radiusX;
  final double radiusY;
  final double rotationRadians;
  final List<Vec2> vertices;
  final double averagePressure;
  final int activeVertexIndex;
  final Vec2? baseHandle;
  final double? baseRadiusX;
  final double? baseRadiusY;
  final double? baseRotationRadians;
  final List<Vec2>? baseVertices;

  Vec2 get start => anchor;
  Vec2 get end => handle;

  static ({Vec2 left, Vec2 right}) arrowHeadWings(Vec2 start, Vec2 end) {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final shaftLen = math.sqrt(dx * dx + dy * dy);
    if (shaftLen <= 1e-6) return (left: end, right: end);
    final headLen = math.min(math.max(12.0, shaftLen * 0.18), 28.0);
    const wingHalfAngle = 28.0 * math.pi / 180.0;
    final backAngle = math.atan2(-dy, -dx);
    return (
      left: Vec2(
        end.x + math.cos(backAngle + wingHalfAngle) * headLen,
        end.y + math.sin(backAngle + wingHalfAngle) * headLen,
      ),
      right: Vec2(
        end.x + math.cos(backAngle - wingHalfAngle) * headLen,
        end.y + math.sin(backAngle - wingHalfAngle) * headLen,
      ),
    );
  }

  RecognizedShape adjustedTo(Vec2 newHandle) {
    if (!newHandle.x.isFinite || !newHandle.y.isFinite) return this;
    switch (kind) {
      case RecognizedShapeKind.line:
      case RecognizedShapeKind.arrow:
        final snapped = HoldToShapeRecognizer.snapLineEndpoint(
          anchor,
          newHandle,
        );
        final verts = kind == RecognizedShapeKind.arrow
            ? () {
                final w = arrowHeadWings(anchor, snapped);
                return <Vec2>[anchor, snapped, w.left, w.right];
              }()
            : <Vec2>[anchor, snapped];
        return RecognizedShape(
          kind: kind,
          anchor: anchor,
          handle: snapped,
          center: Vec2.lerp(anchor, snapped, 0.5),
          radiusX: (snapped.x - anchor.x).abs() * 0.5,
          radiusY: (snapped.y - anchor.y).abs() * 0.5,
          rotationRadians: math.atan2(
            snapped.y - anchor.y,
            snapped.x - anchor.x,
          ),
          vertices: verts,
          averagePressure: averagePressure,
        );

      case RecognizedShapeKind.circle:
        final r = newHandle
            .distanceTo(center)
            .clamp(6.0, _maxRadius)
            .toDouble();
        final rot = newHandle.distanceSquaredTo(center) < _centerFreezeDistSq
            ? rotationRadians
            : math.atan2(newHandle.y - center.y, newHandle.x - center.x);
        return RecognizedShape(
          kind: kind,
          anchor: center,
          handle: newHandle,
          center: center,
          radiusX: r,
          radiusY: r,
          rotationRadians: rot,
          vertices: const <Vec2>[],
          averagePressure: averagePressure,
        );

      case RecognizedShapeKind.ellipse:
        final refHandle = baseHandle ?? handle;
        final refRx = baseRadiusX ?? radiusX;
        final refRy = baseRadiusY ?? radiusY;
        final refRot = baseRotationRadians ?? rotationRadians;
        final refDist = math.max(6.0, refHandle.distanceTo(center));
        final newDist = math.max(6.0, newHandle.distanceTo(center));
        final scale = (newDist / refDist).clamp(0.2, 5.0).toDouble();
        final nextRot =
            newHandle.distanceSquaredTo(center) < _centerFreezeDistSq
            ? rotationRadians
            : refRot +
                  (math.atan2(newHandle.y - center.y, newHandle.x - center.x) -
                      math.atan2(
                        refHandle.y - center.y,
                        refHandle.x - center.x,
                      ));
        return RecognizedShape(
          kind: kind,
          anchor: center,
          handle: newHandle,
          center: center,
          radiusX: (refRx * scale).clamp(_minRadius, _maxRadius).toDouble(),
          radiusY: (refRy * scale).clamp(_minRadius, _maxRadius).toDouble(),
          rotationRadians: nextRot,
          vertices: const <Vec2>[],
          averagePressure: averagePressure,
          baseHandle: refHandle,
          baseRadiusX: refRx,
          baseRadiusY: refRy,
          baseRotationRadians: refRot,
        );

      case RecognizedShapeKind.triangle:
        if (vertices.length == 3) {
          final idx = activeVertexIndex >= 0 && activeVertexIndex < 3
              ? activeVertexIndex
              : 2;
          final nextVerts = List<Vec2>.of(vertices)..[idx] = newHandle;
          final b = Rect2D.fromIterable(nextVerts);
          return RecognizedShape(
            kind: kind,
            anchor: b.center,
            handle: newHandle,
            center: b.center,
            radiusX: math.max(_minRadius, b.width * 0.5),
            radiusY: math.max(_minRadius, b.height * 0.5),
            rotationRadians: rotationRadians,
            vertices: nextVerts,
            averagePressure: averagePressure,
            activeVertexIndex: idx,
          );
        }
        return this;

      case RecognizedShapeKind.rectangle:
        final refHandle = baseHandle ?? handle;
        final refVerts = baseVertices ?? vertices;
        final refRx = baseRadiusX ?? radiusX;
        final refRy = baseRadiusY ?? radiusY;
        final refRot = baseRotationRadians ?? rotationRadians;
        final refDist = math.max(6.0, refHandle.distanceTo(center));
        final newDist = math.max(6.0, newHandle.distanceTo(center));
        var scale = (newDist / refDist).clamp(0.2, 5.0).toDouble();
        final minRefR = math.min(refRx, refRy);
        final maxRefR = math.max(refRx, refRy);
        if (minRefR > 1e-6 && minRefR * scale < _minRadius) {
          scale = _minRadius / minRefR;
        }
        if (maxRefR > 1e-6 && maxRefR * scale > _maxRadius) {
          scale = _maxRadius / maxRefR;
        }
        final dAngle = newHandle.distanceSquaredTo(center) < _centerFreezeDistSq
            ? (rotationRadians - refRot)
            : math.atan2(newHandle.y - center.y, newHandle.x - center.x) -
                  math.atan2(refHandle.y - center.y, refHandle.x - center.x);
        final rotMatrix = Transform2D.scaleAround(
          scale,
          scale,
          center,
        ).compose(Transform2D.rotationAround(dAngle, center));
        return RecognizedShape(
          kind: kind,
          anchor: center,
          handle: newHandle,
          center: center,
          radiusX: (refRx * scale).clamp(_minRadius, _maxRadius).toDouble(),
          radiusY: (refRy * scale).clamp(_minRadius, _maxRadius).toDouble(),
          rotationRadians: refRot + dAngle,
          vertices: <Vec2>[for (final v in refVerts) rotMatrix.apply(v)],
          averagePressure: averagePressure,
          baseHandle: refHandle,
          baseRadiusX: refRx,
          baseRadiusY: refRy,
          baseRotationRadians: refRot,
          baseVertices: refVerts,
        );
    }
  }

  /// Generates dense, clean [StrokePoint]s representing this shape so it can be
  /// rendered and committed seamlessly as a first-class vector [Stroke].
  List<StrokePoint> toStrokePoints() {
    final p = averagePressure.clamp(0.25, 0.85);
    switch (kind) {
      case RecognizedShapeKind.line:
        return _sampleSegment(anchor, handle, p, step: 4.0);

      case RecognizedShapeKind.arrow:
        final wings = arrowHeadWings(anchor, handle);
        final segments = <(Vec2, Vec2)>[
          (anchor, handle),
          (handle, wings.left),
          (wings.left, handle),
          (handle, wings.right),
        ];
        final pts = <StrokePoint>[];
        var ts = 0;
        for (final (a, b) in segments) {
          final segPts = _sampleSegment(a, b, p, step: 4.0, startTs: ts);
          if (pts.isNotEmpty && segPts.isNotEmpty) {
            pts.addAll(segPts.skip(1));
          } else {
            pts.addAll(segPts);
          }
          if (pts.isNotEmpty) {
            ts = pts.last.timestampMicros;
          }
        }
        return pts;

      case RecognizedShapeKind.circle:
      case RecognizedShapeKind.ellipse:
        const segments = 72;
        final cosR = math.cos(rotationRadians);
        final sinR = math.sin(rotationRadians);
        final pts = <StrokePoint>[];
        for (var i = 0; i <= segments; i++) {
          final theta = (2.0 * math.pi * i) / segments;
          final lx = math.cos(theta) * radiusX;
          final ly = math.sin(theta) * radiusY;
          pts.add(
            StrokePoint(
              x: center.x + lx * cosR - ly * sinR,
              y: center.y + lx * sinR + ly * cosR,
              pressure: p,
              timestampMicros: i * 4000,
            ),
          );
        }
        return pts;

      case RecognizedShapeKind.triangle:
      case RecognizedShapeKind.rectangle:
        if (vertices.length < 3) return const <StrokePoint>[];
        final pts = <StrokePoint>[];
        var ts = 0;
        for (var i = 0; i < vertices.length; i++) {
          final a = vertices[i];
          final b = vertices[(i + 1) % vertices.length];
          final segPts = _sampleSegment(a, b, p, step: 5.0, startTs: ts);
          if (pts.isNotEmpty && segPts.isNotEmpty) {
            pts.addAll(segPts.skip(1));
          } else {
            pts.addAll(segPts);
          }
          ts += segPts.length * 4000;
        }
        return pts;
    }
  }

  static List<StrokePoint> _sampleSegment(
    Vec2 a,
    Vec2 b,
    double pressure, {
    double step = 5.0,
    int startTs = 0,
  }) {
    final len = a.distanceTo(b);
    if (!len.isFinite || !step.isFinite || step <= 0.0) {
      return <StrokePoint>[
        StrokePoint(
          x: a.x,
          y: a.y,
          pressure: pressure,
          timestampMicros: startTs,
        ),
      ];
    }
    final count = math.min(
      _maxSegmentSamples,
      math.max(2, (len / step).ceil()),
    );
    return <StrokePoint>[
      for (var i = 0; i <= count; i++)
        StrokePoint(
          x: a.x + (b.x - a.x) * (i / count),
          y: a.y + (b.y - a.y) * (i / count),
          pressure: pressure,
          timestampMicros: startTs + i * 4000,
        ),
    ];
  }
}

/// Pure-Dart geometric classifier for "Disegna e tieni premuto" (Hold-to-Shape).
abstract final class HoldToShapeRecognizer {
  /// Maximum ratio between total stroke path length and convex-hull perimeter
  /// allowed for single-loop closed shapes (rejects multi-loop spirals and
  /// cursive handwriting).
  static const double maxClosedPathToHullRatio = 1.25;

  /// Computes the 2D convex hull of [points] in counter-clockwise order using
  /// Andrew's monotone chain (`O(n log n)`), deduplicating identical vertices
  /// and filtering collinear edge points.
  static List<Vec2> computeConvexHull(List<Vec2> points) {
    if (points.length <= 1) return List<Vec2>.of(points);

    final sorted = List<Vec2>.of(points)
      ..sort((a, b) {
        final cmpX = a.x.compareTo(b.x);
        if (cmpX != 0) return cmpX;
        return a.y.compareTo(b.y);
      });

    final unique = <Vec2>[sorted.first];
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].distanceSquaredTo(unique.last) > 1e-12) {
        unique.add(sorted[i]);
      }
    }
    if (unique.length <= 2) return unique;

    double cross(Vec2 o, Vec2 a, Vec2 b) =>
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

    final lower = <Vec2>[];
    for (final p in unique) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, p) <= 1e-9) {
        lower.removeLast();
      }
      lower.add(p);
    }

    final upper = <Vec2>[];
    for (var i = unique.length - 1; i >= 0; i--) {
      final p = unique[i];
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, p) <= 1e-9) {
        upper.removeLast();
      }
      upper.add(p);
    }

    lower.removeLast();
    upper.removeLast();
    return <Vec2>[...lower, ...upper];
  }

  /// Sum of edge lengths around a closed convex [hull].
  static double hullPerimeter(List<Vec2> hull) {
    if (hull.length < 2) return 0.0;
    var perimeter = 0.0;
    for (var i = 0; i < hull.length; i++) {
      perimeter += hull[i].distanceTo(hull[(i + 1) % hull.length]);
    }
    return perimeter;
  }

  /// Ratio between polyline path length of [points] and its convex-hull
  /// perimeter (`double.infinity` if the hull is degenerate).
  static double pathToHullPerimeterRatio(List<Vec2> points) {
    if (points.length < 2) return double.infinity;
    var pathLen = 0.0;
    for (var i = 1; i < points.length; i++) {
      pathLen += points[i].distanceTo(points[i - 1]);
    }
    final hull = computeConvexHull(points);
    final perimeter = hullPerimeter(hull);
    if (perimeter <= 1e-3) return double.infinity;
    return pathLen / perimeter;
  }

  /// Closes an open polygon candidate [corners] by intersecting the initial
  /// and final edge tangents when the endpoint gap is within `(2.0, maxGap]`,
  /// clamped safely to [maxExtension] from the gap midpoint.
  static List<Vec2> closePolygonWithTangents(
    List<Vec2> corners,
    List<Vec2> strokePoints, {
    required double maxGap,
    required double maxExtension,
  }) {
    if (corners.length < 4) return corners;
    final gap = corners.first.distanceTo(corners.last);
    if (gap <= 2.0 || gap > maxGap) return corners;

    final p0 = corners.first;
    final p1 = corners.last;
    final mid = Vec2.lerp(p0, p1, 0.5);
    final inner = corners.sublist(1, corners.length - 1);

    final tStart = (corners[1] - p0).normalized();
    final tEnd = (p1 - corners[corners.length - 2]).normalized();
    if (tStart.lengthSquared <= 1e-9 || tEnd.lengthSquared <= 1e-9) {
      return <Vec2>[mid, ...inner];
    }

    final det = tStart.x * tEnd.y - tStart.y * tEnd.x;
    if (det.abs() >= 0.18) {
      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final s = (dx * tEnd.y - dy * tEnd.x) / det;
      final ix = Vec2(p0.x + tStart.x * s, p0.y + tStart.y * s);
      if (ix.x.isFinite &&
          ix.y.isFinite &&
          ix.distanceTo(mid) <= maxExtension) {
        return <Vec2>[ix, ...inner];
      }
    }

    return <Vec2>[mid, ...inner];
  }

  /// Snaps line angle to multiples of 45 degrees (0, 45, 90, 135, 180...) when
  /// within [toleranceDegrees].
  static Vec2 snapLineEndpoint(
    Vec2 start,
    Vec2 rawEnd, {
    double toleranceDegrees = 8.0,
  }) {
    final dx = rawEnd.x - start.x;
    final dy = rawEnd.y - start.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return rawEnd;

    final angleDeg = math.atan2(dy, dx) * 180.0 / math.pi;
    final nearest45 = (angleDeg / 45.0).round() * 45.0;
    if ((angleDeg - nearest45).abs() <= toleranceDegrees) {
      final rad = nearest45 * math.pi / 180.0;
      return Vec2(start.x + math.cos(rad) * len, start.y + math.sin(rad) * len);
    }
    return rawEnd;
  }

  /// Attempts to recognize [points] as a line, circle, ellipse, triangle, or
  /// rectangle. Returns `null` if the stroke is too short or ambiguous.
  static RecognizedShape? recognize(List<StrokePoint> points) {
    if (points.length < 4) return null;

    final positions = [for (final p in points) p.position];
    var pathLen = 0.0;
    final pressures = <double>[];
    for (var i = 0; i < points.length; i++) {
      pressures.add(points[i].pressure);
      if (i > 0) {
        pathLen += positions[i].distanceTo(positions[i - 1]);
      }
    }
    if (pathLen < 18.0) return null;

    // Use median pressure of the stroke so start/end lift dips do not thin out
    // the resulting uniform shape.
    pressures.sort();
    final midIdx = pressures.length ~/ 2;
    final medianPressure =
        (pressures.length.isOdd
                ? pressures[midIdx]
                : (pressures[midIdx - 1] + pressures[midIdx]) * 0.5)
            .clamp(0.25, 0.85);
    final avgPressure = medianPressure;

    final start = positions.first;
    final end = positions.last;
    final chordLen = start.distanceTo(end);
    final bbox = Rect2D.fromIterable(positions);
    final diag = math.sqrt(bbox.width * bbox.width + bbox.height * bbox.height);
    if (diag < 32.0) return null;

    // 1. Check Straight Line first.
    if (chordLen >= 16.0 && pathLen / chordLen <= 1.20) {
      var maxDevSq = 0.0;
      for (final p in positions) {
        final dSq = GeometryUtils.pointToSegmentDistanceSquared(p, start, end);
        if (dSq > maxDevSq) maxDevSq = dSq;
      }
      final maxDev = math.sqrt(maxDevSq);
      final lineTolerance = math.max(7.0, chordLen * 0.09);
      if (maxDev <= lineTolerance) {
        final snappedEnd = snapLineEndpoint(start, end);
        return RecognizedShape(
          kind: RecognizedShapeKind.line,
          anchor: start,
          handle: snappedEnd,
          center: Vec2.lerp(start, snappedEnd, 0.5),
          radiusX: (snappedEnd.x - start.x).abs() * 0.5,
          radiusY: (snappedEnd.y - start.y).abs() * 0.5,
          rotationRadians: math.atan2(
            snappedEnd.y - start.y,
            snappedEnd.x - start.x,
          ),
          vertices: <Vec2>[start, snappedEnd],
          averagePressure: avgPressure,
        );
      }
    }

    // 1b. Check single-stroke Freehand Arrow (shaft + V/chevron arrowhead).
    final arrow = _tryRecognizeArrow(positions, pathLen, avgPressure);
    if (arrow != null) {
      return arrow;
    }

    // 2. Closed shape candidates: start and end must be reasonably close.
    final closeThreshold = math.max(26.0, diag * 0.36);
    if (chordLen > closeThreshold || pathLen < 65.0) {
      return null;
    }

    // Single-loop anti-false-positive guard: reject multi-loop spirals,
    // cursive words, and overlapping scribbles whose path length significantly
    // exceeds their convex-hull perimeter.
    final hull = computeConvexHull(positions);
    final hullPerim = hullPerimeter(hull);
    if (hullPerim <= 1e-3 || pathLen / hullPerim > maxClosedPathToHullRatio) {
      return null;
    }

    final center = bbox.center;
    final rx = math.max(6.0, bbox.width * 0.5);
    final ry = math.max(6.0, bbox.height * 0.5);

    // Measure ellipse fit error (normalized radial distance to ellipse boundary).
    var sumRadialErr = 0.0;
    for (final p in positions) {
      final nx = (p.x - center.x) / rx;
      final ny = (p.y - center.y) / ry;
      final rNorm = math.sqrt(nx * nx + ny * ny);
      sumRadialErr += (rNorm - 1.0).abs();
    }
    final avgEllipseErr = sumRadialErr / positions.length;

    // Simplify closed outline via Douglas-Peucker + tangent-guided closure.
    final corners = _extractClosedCorners(
      positions,
      epsilon: math.max(8.0, diag * 0.085),
      closeThreshold: closeThreshold,
      diag: diag,
    );

    // 2a. Triangle (3 corners and worse ellipse fit than triangle fit).
    //     Lock the 2 vertices farthest from the stylus tip and bind the 3rd
    //     (closest) vertex directly to the cursor for free corner adjustment.
    if (corners.length == 3) {
      final triErr = _polygonFitError(positions, corners) / diag;
      if (triErr < 0.075 && triErr < avgEllipseErr * 0.95) {
        var closestIdx = 0;
        var minDistSq = double.infinity;
        for (var i = 0; i < 3; i++) {
          final dSq = corners[i].distanceSquaredTo(end);
          if (dSq < minDistSq) {
            minDistSq = dSq;
            closestIdx = i;
          }
        }
        return RecognizedShape(
          kind: RecognizedShapeKind.triangle,
          anchor: center,
          handle: corners[closestIdx],
          center: center,
          radiusX: rx,
          radiusY: ry,
          rotationRadians: 0.0,
          vertices: corners,
          averagePressure: avgPressure,
          activeVertexIndex: closestIdx,
        );
      }
    }

    // 2b. Rectangle / Square (always exact 90-degree corners, axis-aligned
    //     when tilt is within +-15 degrees, and exact square when ratio ~ 1:1).
    if (corners.length == 4 || corners.length == 5) {
      final ortho = _fitOrthogonalRect(positions, corners);
      final orthoErr = _polygonFitError(positions, ortho.vertices) / diag;
      if (orthoErr < 0.06 && orthoErr < avgEllipseErr * 0.92) {
        return RecognizedShape(
          kind: RecognizedShapeKind.rectangle,
          anchor: ortho.center,
          handle: end,
          center: ortho.center,
          radiusX: ortho.halfW,
          radiusY: ortho.halfH,
          rotationRadians: ortho.angleRad,
          vertices: ortho.vertices,
          averagePressure: avgPressure,
        );
      }
    }

    // 2c. Circle vs Ellipse.
    if (avgEllipseErr < 0.12) {
      final aspect = rx / ry;
      final isCircle = aspect >= 0.78 && aspect <= 1.28;
      final avgR = (rx + ry) * 0.5;
      return RecognizedShape(
        kind: isCircle
            ? RecognizedShapeKind.circle
            : RecognizedShapeKind.ellipse,
        anchor: center,
        handle: end,
        center: center,
        radiusX: isCircle ? avgR : rx,
        radiusY: isCircle ? avgR : ry,
        rotationRadians: 0.0,
        vertices: const <Vec2>[],
        averagePressure: avgPressure,
      );
    }

    return null;
  }

  /// Detects a continuous single-stroke freehand arrow consisting of a straight
  /// (or gently curved) shaft from `start` to `tip`, followed by a V/chevron
  /// arrowhead at `tip`.
  static RecognizedShape? _tryRecognizeArrow(
    List<Vec2> positions,
    double pathLen,
    double avgPressure,
  ) {
    final n = positions.length;
    final minTipIdx = math.max(2, (n * 0.35).floor());
    final maxTipIdx = n - 3;
    if (minTipIdx > maxTipIdx) return null;

    final start = positions.first;
    final end = positions.last;

    var tipIdx = minTipIdx;
    var maxTipDistSq = -1.0;
    for (var i = minTipIdx; i <= maxTipIdx; i++) {
      final dSq = start.distanceSquaredTo(positions[i]);
      if (dSq > maxTipDistSq) {
        maxTipDistSq = dSq;
        tipIdx = i;
      }
    }

    final tip = positions[tipIdx];
    final shaftLen = start.distanceTo(tip);
    if (shaftLen < 30.0) return null;
    if (end.distanceTo(start) < shaftLen * 0.35) return null;

    var shaftPathLen = 0.0;
    var maxDevSq = 0.0;
    for (var i = 0; i <= tipIdx; i++) {
      if (i > 0) {
        shaftPathLen += positions[i].distanceTo(positions[i - 1]);
      }
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        positions[i],
        start,
        tip,
      );
      if (dSq > maxDevSq) maxDevSq = dSq;
    }
    if (shaftPathLen / shaftLen > 1.25) return null;
    final maxDev = math.sqrt(maxDevSq);
    if (maxDev > math.max(12.0, shaftLen * 0.14)) return null;

    final suffixCount = n - 1 - tipIdx;
    if (suffixCount < 2) return null;

    final shaftDir = (tip - start) / shaftLen;
    var minAlong = double.infinity;
    var maxAlong = double.negativeInfinity;
    var minLat = double.infinity;
    var maxLat = double.negativeInfinity;
    var maxSuffixDist = 0.0;
    Vec2? firstSignificant;

    for (var i = tipIdx + 1; i < n; i++) {
      final rel = positions[i] - tip;
      final dist = rel.length;
      if (dist > maxSuffixDist) maxSuffixDist = dist;
      if (firstSignificant == null && dist >= 4.0) {
        firstSignificant = positions[i];
      }

      final along = rel.dot(shaftDir);
      final lateral = rel.x * (-shaftDir.y) + rel.y * shaftDir.x;
      if (along < minAlong) minAlong = along;
      if (along > maxAlong) maxAlong = along;
      if (lateral < minLat) minLat = lateral;
      if (lateral > maxLat) maxLat = lateral;
    }

    if (minAlong > -math.max(6.0, shaftLen * 0.06)) return null;
    if (maxAlong > math.max(8.0, shaftLen * 0.14)) return null;
    if (maxSuffixDist < 7.0 ||
        maxSuffixDist > math.max(shaftLen * 0.58, 65.0)) {
      return null;
    }
    if (minLat > -3.5 || maxLat < 3.5) return null;
    if (maxLat - minLat > shaftLen * 0.85) return null;
    if (firstSignificant == null) return null;

    final turnDir = (firstSignificant - tip).normalized();
    if (turnDir.dot(shaftDir) >= -0.20) return null;

    final snappedTip = snapLineEndpoint(start, tip);
    final wings = RecognizedShape.arrowHeadWings(start, snappedTip);
    return RecognizedShape(
      kind: RecognizedShapeKind.arrow,
      anchor: start,
      handle: snappedTip,
      center: Vec2.lerp(start, snappedTip, 0.5),
      radiusX: (snappedTip.x - start.x).abs() * 0.5,
      radiusY: (snappedTip.y - start.y).abs() * 0.5,
      rotationRadians: math.atan2(
        snappedTip.y - start.y,
        snappedTip.x - start.x,
      ),
      vertices: <Vec2>[start, snappedTip, wings.left, wings.right],
      averagePressure: avgPressure,
    );
  }

  static ({
    Vec2 center,
    double halfW,
    double halfH,
    double angleRad,
    List<Vec2> vertices,
  })
  _fitOrthogonalRect(List<Vec2> positions, List<Vec2> corners) {
    final candidateAngles = <double>[0.0];
    if (corners.length >= 3) {
      for (var i = 0; i < corners.length; i++) {
        final a = corners[i];
        final b = corners[(i + 1) % corners.length];
        if (a.distanceSquaredTo(b) < 25.0) continue;
        candidateAngles.add(
          _normalizeRectAngle(math.atan2(b.y - a.y, b.x - a.x)),
        );
      }
    }

    const axisSnapRad = 15.0 * math.pi / 180.0;
    var best = _buildOrthoRectAtAngle(positions, 0.0);
    var bestErr = _polygonFitError(positions, best.vertices);

    for (var i = 1; i < candidateAngles.length; i++) {
      final rawAngle = candidateAngles[i];
      final angle = rawAngle.abs() <= axisSnapRad ? 0.0 : rawAngle;
      if (angle == 0.0) continue;
      final built = _buildOrthoRectAtAngle(positions, angle);
      final err = _polygonFitError(positions, built.vertices);
      if (err < bestErr) {
        best = built;
        bestErr = err;
      }
    }
    return best;
  }

  /// Normalizes any angle into `[-pi/4, +pi/4]` modulo `pi/2` (90°).
  static double _normalizeRectAngle(double rad) {
    const halfPi = math.pi * 0.5;
    var a = rad % halfPi;
    if (a > math.pi * 0.25) a -= halfPi;
    if (a < -math.pi * 0.25) a += halfPi;
    return a;
  }

  static ({
    Vec2 center,
    double halfW,
    double halfH,
    double angleRad,
    List<Vec2> vertices,
  })
  _buildOrthoRectAtAngle(List<Vec2> positions, double angleRad) {
    final cosA = math.cos(angleRad);
    final sinA = math.sin(angleRad);

    var minU = double.infinity;
    var maxU = -double.infinity;
    var minV = double.infinity;
    var maxV = -double.infinity;

    for (final p in positions) {
      final u = p.x * cosA + p.y * sinA;
      final v = -p.x * sinA + p.y * cosA;
      if (u < minU) minU = u;
      if (u > maxU) maxU = u;
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }

    final cu = (minU + maxU) * 0.5;
    final cv = (minV + maxV) * 0.5;
    var halfW = math.max(5.0, (maxU - minU) * 0.5);
    var halfH = math.max(5.0, (maxV - minV) * 0.5);

    // Snap near-1:1 aspect ratio to an exact square.
    final ratio = halfW / halfH;
    if (ratio >= 0.82 && ratio <= 1.22) {
      final side = (halfW + halfH) * 0.5;
      halfW = side;
      halfH = side;
    }

    Vec2 toWorld(double u, double v) =>
        Vec2(u * cosA - v * sinA, u * sinA + v * cosA);

    final center = toWorld(cu, cv);
    final vertices = <Vec2>[
      toWorld(cu - halfW, cv - halfH),
      toWorld(cu + halfW, cv - halfH),
      toWorld(cu + halfW, cv + halfH),
      toWorld(cu - halfW, cv + halfH),
    ];

    return (
      center: center,
      halfW: halfW,
      halfH: halfH,
      angleRad: angleRad,
      vertices: vertices,
    );
  }

  static double _polygonFitError(List<Vec2> pts, List<Vec2> vertices) {
    if (pts.isEmpty || vertices.length < 3) return double.infinity;
    var sum = 0.0;
    for (final p in pts) {
      var minDistSq = double.infinity;
      for (var i = 0; i < vertices.length; i++) {
        final a = vertices[i];
        final b = vertices[(i + 1) % vertices.length];
        final dSq = GeometryUtils.pointToSegmentDistanceSquared(p, a, b);
        if (dSq < minDistSq) minDistSq = dSq;
      }
      sum += math.sqrt(minDistSq);
    }
    return sum / pts.length;
  }

  static List<Vec2> _extractClosedCorners(
    List<Vec2> pts, {
    required double epsilon,
    required double closeThreshold,
    required double diag,
  }) {
    if (pts.length < 4) return pts;
    final simplified = _rdpOpen(pts, epsilon);
    if (simplified.length <= 3) return simplified;

    // Close an open gap via tangent-guided intersection when present;
    // otherwise merge coinciding endpoints directly.
    var out = List<Vec2>.of(simplified);
    final gap = out.first.distanceTo(out.last);
    if (out.length >= 4 && gap > 2.0 && gap <= closeThreshold) {
      out = closePolygonWithTangents(
        out,
        pts,
        maxGap: closeThreshold,
        maxExtension: math.max(closeThreshold * 0.85, diag * 0.25),
      );
    } else if (out.length > 3 && gap < epsilon * 1.5) {
      out.removeLast();
    }

    // Prune nearly collinear vertices (turning angle < 25 degrees).
    var changed = true;
    while (changed && out.length > 3) {
      changed = false;
      for (var i = 0; i < out.length; i++) {
        final prev = out[(i - 1 + out.length) % out.length];
        final curr = out[i];
        final next = out[(i + 1) % out.length];
        final v1 = (curr - prev).normalized();
        final v2 = (next - curr).normalized();
        if (v1.dot(v2) > 0.90) {
          out.removeAt(i);
          changed = true;
          break;
        }
      }
    }
    return out;
  }

  static List<Vec2> _rdpOpen(List<Vec2> pts, double eps) {
    if (pts.length <= 2) return pts;
    final keep = List<bool>.filled(pts.length, false)
      ..[0] = true
      ..[pts.length - 1] = true;
    final epsSq = eps * eps;
    final stack = <(int, int)>[(0, pts.length - 1)];
    while (stack.isNotEmpty) {
      final (start, end) = stack.removeLast();
      if (end <= start + 1) continue;
      var maxDistSq = 0.0;
      var split = -1;
      final a = pts[start];
      final b = pts[end];
      for (var i = start + 1; i < end; i++) {
        final dSq = GeometryUtils.pointToSegmentDistanceSquared(pts[i], a, b);
        if (dSq > maxDistSq) {
          maxDistSq = dSq;
          split = i;
        }
      }
      if (maxDistSq > epsSq && split != -1) {
        keep[split] = true;
        stack.add((split, end));
        stack.add((start, split));
      }
    }
    return <Vec2>[
      for (var i = 0; i < pts.length; i++)
        if (keep[i]) pts[i],
    ];
  }
}
