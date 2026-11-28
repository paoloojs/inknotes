import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke_point.dart';

/// Geometric primitive recognized by "Draw and Hold" (Hold-to-Shape).
enum RecognizedShapeKind {
  line,
  circle,
  ellipse,
  triangle,
  rectangle,
}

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
  });

  final RecognizedShapeKind kind;

  /// Fixed origin during post-hold drag (line start or shape center).
  final Vec2 anchor;

  /// Movable handle position (line end, triangle active vertex, or outer drag point).
  final Vec2 handle;

  final Vec2 center;
  final double radiusX;
  final double radiusY;
  final double rotationRadians;

  /// Normalized or world-space vertices for triangle/rectangle.
  final List<Vec2> vertices;
  final double averagePressure;

  /// For [RecognizedShapeKind.triangle], index (`0..2`) of the vertex closest
  /// to the stylus tip that tracks the cursor freely while the other 2 remain locked.
  final int activeVertexIndex;

  /// Regenerates the shape adjusted to a new live pointer [newHandle] while
  /// the user continues holding & dragging before lifting the pen.
  RecognizedShape adjustedTo(Vec2 newHandle) {
    switch (kind) {
      case RecognizedShapeKind.line:
        final snapped = HoldToShapeRecognizer.snapLineEndpoint(anchor, newHandle);
        return RecognizedShape(
          kind: kind,
          anchor: anchor,
          handle: snapped,
          center: Vec2.lerp(anchor, snapped, 0.5),
          radiusX: (snapped.x - anchor.x).abs() * 0.5,
          radiusY: (snapped.y - anchor.y).abs() * 0.5,
          rotationRadians: math.atan2(snapped.y - anchor.y, snapped.x - anchor.x),
          vertices: <Vec2>[anchor, snapped],
          averagePressure: averagePressure,
        );

      case RecognizedShapeKind.circle:
        final r = math.max(6.0, newHandle.distanceTo(center));
        final rot = math.atan2(newHandle.y - center.y, newHandle.x - center.x);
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
        final oldDist = math.max(6.0, handle.distanceTo(center));
        final newDist = math.max(6.0, newHandle.distanceTo(center));
        final scale = (newDist / oldDist).clamp(0.2, 5.0);
        final oldAngle = math.atan2(handle.y - center.y, handle.x - center.x);
        final newAngle = math.atan2(newHandle.y - center.y, newHandle.x - center.x);
        return RecognizedShape(
          kind: kind,
          anchor: center,
          handle: newHandle,
          center: center,
          radiusX: math.max(5.0, radiusX * scale),
          radiusY: math.max(5.0, radiusY * scale),
          rotationRadians: rotationRadians + (newAngle - oldAngle),
          vertices: const <Vec2>[],
          averagePressure: averagePressure,
        );

      case RecognizedShapeKind.triangle:
        if (vertices.length == 3) {
          final idx = activeVertexIndex >= 0 && activeVertexIndex < 3
              ? activeVertexIndex
              : 2;
          final nextVerts = List<Vec2>.of(vertices);
          nextVerts[idx] = newHandle;
          final b = Rect2D.fromIterable(nextVerts);
          return RecognizedShape(
            kind: kind,
            anchor: b.center,
            handle: newHandle,
            center: b.center,
            radiusX: math.max(5.0, b.width * 0.5),
            radiusY: math.max(5.0, b.height * 0.5),
            rotationRadians: rotationRadians,
            vertices: nextVerts,
            averagePressure: averagePressure,
            activeVertexIndex: idx,
          );
        }
        return this;

      case RecognizedShapeKind.rectangle:
        final oldDist = math.max(6.0, handle.distanceTo(center));
        final newDist = math.max(6.0, newHandle.distanceTo(center));
        final scale = (newDist / oldDist).clamp(0.2, 5.0);
        final oldAngle = math.atan2(handle.y - center.y, handle.x - center.x);
        final newAngle = math.atan2(newHandle.y - center.y, newHandle.x - center.x);
        final dAngle = newAngle - oldAngle;
        final rotMatrix = Transform2D.scaleAround(scale, scale, center)
            .compose(Transform2D.rotationAround(dAngle, center));
        final nextVerts = [for (final v in vertices) rotMatrix.apply(v)];
        return RecognizedShape(
          kind: kind,
          anchor: center,
          handle: newHandle,
          center: center,
          radiusX: radiusX * scale,
          radiusY: radiusY * scale,
          rotationRadians: rotationRadians + dAngle,
          vertices: nextVerts,
          averagePressure: averagePressure,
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
    final count = math.max(2, (len / step).ceil());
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
      return Vec2(
        start.x + math.cos(rad) * len,
        start.y + math.sin(rad) * len,
      );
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
    final medianPressure = (pressures.length.isOdd
            ? pressures[midIdx]
            : (pressures[midIdx - 1] + pressures[midIdx]) * 0.5)
        .clamp(0.25, 0.85);
    final avgPressure = medianPressure;

    final start = positions.first;
    final end = positions.last;
    final chordLen = start.distanceTo(end);
    final bbox = Rect2D.fromIterable(positions);
    final diag = math.sqrt(bbox.width * bbox.width + bbox.height * bbox.height);
    if (diag < 10.0) return null;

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
          rotationRadians:
              math.atan2(snappedEnd.y - start.y, snappedEnd.x - start.x),
          vertices: <Vec2>[start, snappedEnd],
          averagePressure: avgPressure,
        );
      }
    }

    // 2. Closed shape candidates: start and end must be reasonably close.
    final closeThreshold = math.max(26.0, diag * 0.36);
    if (chordLen > closeThreshold || pathLen < 42.0) {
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

    // Simplify closed outline via Douglas-Peucker to detect polygon corners.
    final corners = _extractClosedCorners(positions, epsilon: math.max(8.0, diag * 0.085));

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
      if (orthoErr < 0.085 && orthoErr < avgEllipseErr * 0.92) {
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
    if (avgEllipseErr < 0.22) {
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

    // Fallback for loosely drawn boxes: still strictly 90-degree orthogonalized.
    final fallbackOrtho = _fitOrthogonalRect(positions, corners);
    if (_polygonFitError(positions, fallbackOrtho.vertices) / diag < 0.11) {
      return RecognizedShape(
        kind: RecognizedShapeKind.rectangle,
        anchor: fallbackOrtho.center,
        handle: end,
        center: fallbackOrtho.center,
        radiusX: fallbackOrtho.halfW,
        radiusY: fallbackOrtho.halfH,
        rotationRadians: fallbackOrtho.angleRad,
        vertices: fallbackOrtho.vertices,
        averagePressure: avgPressure,
      );
    }

    return null;
  }

  /// Fits an exact 90-degree rectangle (or square when aspect ratio is close to
  /// 1:1) to [positions]. Snaps orientation to 0° when within ±15° of the axes.
  static ({
    Vec2 center,
    double halfW,
    double halfH,
    double angleRad,
    List<Vec2> vertices,
  }) _fitOrthogonalRect(List<Vec2> positions, List<Vec2> corners) {
    // Candidate orientations: axis-aligned (0 rad) plus each edge angle of the
    // simplified polygon (normalized into [-pi/4, +pi/4]).
    final candidateAngles = <double>[0.0];
    if (corners.length >= 3) {
      for (var i = 0; i < corners.length; i++) {
        final a = corners[i];
        final b = corners[(i + 1) % corners.length];
        if (a.distanceSquaredTo(b) < 25.0) continue;
        final raw = math.atan2(b.y - a.y, b.x - a.x);
        candidateAngles.add(_normalizeRectAngle(raw));
      }
    }

    ({
      Vec2 center,
      double halfW,
      double halfH,
      double angleRad,
      List<Vec2> vertices,
      double err,
    })? best;

    for (final rawAngle in candidateAngles) {
      // Snap to exact horizontal/vertical axes if tilt is within +-15 degrees.
      const axisSnapRad = 15.0 * math.pi / 180.0;
      final angle = rawAngle.abs() <= axisSnapRad ? 0.0 : rawAngle;

      final built = _buildOrthoRectAtAngle(positions, angle);
      final err = _polygonFitError(positions, built.vertices);
      if (best == null || err < best.err) {
        best = (
          center: built.center,
          halfW: built.halfW,
          halfH: built.halfH,
          angleRad: angle,
          vertices: built.vertices,
          err: err,
        );
      }
    }

    if (best != null) {
      return (
        center: best.center,
        halfW: best.halfW,
        halfH: best.halfH,
        angleRad: best.angleRad,
        vertices: best.vertices,
      );
    }
    return _buildOrthoRectAtAngle(positions, 0.0);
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
  }) _buildOrthoRectAtAngle(List<Vec2> positions, double angleRad) {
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

    Vec2 toWorld(double u, double v) => Vec2(
          u * cosA - v * sinA,
          u * sinA + v * cosA,
        );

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
  }) {
    if (pts.length < 4) return pts;
    final simplified = _rdpOpen(pts, epsilon);
    if (simplified.length <= 3) return simplified;

    // Merge last vertex into first if closed loop endpoints coincide.
    final out = List<Vec2>.of(simplified);
    if (out.length > 3 && out.first.distanceTo(out.last) < epsilon * 1.5) {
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
    final keep = List<bool>.filled(pts.length, false);
    keep[0] = true;
    keep[pts.length - 1] = true;
    _rdpRecurse(pts, 0, pts.length - 1, eps * eps, keep);
    return <Vec2>[
      for (var i = 0; i < pts.length; i++)
        if (keep[i]) pts[i],
    ];
  }

  static void _rdpRecurse(
    List<Vec2> pts,
    int start,
    int end,
    double epsSq,
    List<bool> keep,
  ) {
    if (end <= start + 1) return;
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
      _rdpRecurse(pts, start, split, epsSq, keep);
      _rdpRecurse(pts, split, end, epsSq, keep);
    }
  }
}
