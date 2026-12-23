// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke.dart';
import '../models/stroke_point.dart';
import '../spatial/spatial_index.dart';

/// Pure-Dart geometric descriptor of a preset shape object on a page so
/// [ScribbleDetector] can hit-test shapes without depending on Flutter widgets.
final class ScribbleShapeTarget {
  const ScribbleShapeTarget({
    required this.id,
    required this.bounds,
    this.segments = const <(Vec2, Vec2)>[],
    this.isClosedArea = true,
    this.isEllipse = false,
    this.strokeWidth = 2.5,
  });

  final String id;
  final Rect2D bounds;
  final List<(Vec2, Vec2)> segments;
  final bool isClosedArea;
  final bool isEllipse;
  final double strokeWidth;
}

/// Pure-Dart detector for the "Scribble-to-erase" (Barrare per cancellare) pen
/// gesture.
///
/// Recognizes rapid back-and-forth zig-zag scribbling over existing strokes
/// and preset shapes while carefully rejecting normal cursive handwriting and
/// empty-page doodles.
abstract final class ScribbleDetector {
  /// Returns the IDs of underlying strokes to erase if [points] form a
  /// scribble gesture over existing strokes in [index]; returns an empty list
  /// otherwise.
  static List<String> detectErasedStrokeIds({
    required List<StrokePoint> points,
    required SpatialIndex index,
    double hitPadding = 4.0,
    bool includeHighlighters = true,
    bool alreadyVerifiedScribble = false,
  }) {
    if (!alreadyVerifiedScribble && !isScribbleGesture(points)) {
      return const <String>[];
    }

    final waypoints = _extractWaypoints(points);
    if (waypoints.length < 2) return const <String>[];

    final candidates = <String, Stroke>{};
    final distinctSegmentHits = <String, int>{};
    final lastHitSegIndex = <String, int>{};
    final lastHitPosition = <String, Vec2>{};

    for (var i = 0; i < waypoints.length - 1; i++) {
      final a = waypoints[i];
      final b = waypoints[i + 1];
      final hits = index.hitTestSegment(a, b, hitPadding);
      for (final s in hits) {
        if (!includeHighlighters && s.style.isHighlighter) continue;
        candidates[s.id] = s;
        final hitPos = _closestPointOnSegmentToStroke(a, b, s);
        final prevSeg = lastHitSegIndex[s.id];
        final prevPos = lastHitPosition[s.id];
        // A single apex grazing a neighboring stroke hits both adjacent
        // segments at the same shared vertex; only count a new segment hit
        // when non-adjacent or separated by >= 2.0 pt along the target.
        final isDistinctHit =
            prevSeg == null ||
            (i - prevSeg) > 1 ||
            (prevPos != null && hitPos.distanceSquaredTo(prevPos) >= 4.0);
        if (isDistinctHit) {
          distinctSegmentHits[s.id] = (distinctSegmentHits[s.id] ?? 0) + 1;
          lastHitPosition[s.id] = hitPos;
        }
        lastHitSegIndex[s.id] = i;
      }
    }

    if (candidates.isEmpty) return const <String>[];

    final minWaypointsInside = (waypoints.length * 0.20).ceil();
    final erasedIds = <String>[];
    for (final entry in candidates.entries) {
      final stroke = entry.value;
      if ((distinctSegmentHits[stroke.id] ?? 0) >= 2) {
        erasedIds.add(stroke.id);
        continue;
      }
      final expanded = stroke.bounds.inflate(
        hitPadding + stroke.style.baseWidth * 0.5,
      );
      var insideCount = 0;
      for (final wp in waypoints) {
        if (expanded.contains(wp)) {
          insideCount++;
          if (insideCount >= minWaypointsInside) {
            erasedIds.add(stroke.id);
            break;
          }
        }
      }
    }

    return erasedIds;
  }

  /// Returns the IDs of preset shapes intersected by a scribble gesture.
  static List<String> detectErasedShapeIds({
    required List<StrokePoint> points,
    required Iterable<ScribbleShapeTarget> shapes,
    double hitPadding = 6.0,
    bool alreadyVerifiedScribble = false,
  }) {
    if (shapes.isEmpty) return const <String>[];
    if (!alreadyVerifiedScribble && !isScribbleGesture(points)) {
      return const <String>[];
    }

    final scribblePositions = [for (final p in points) p.position];
    final scribbleBounds = Rect2D.fromIterable(scribblePositions);
    final hitIds = <String>[];

    for (final shape in shapes) {
      final pad = hitPadding + shape.strokeWidth * 0.5;
      final expanded = shape.bounds.inflate(pad);
      if (!scribbleBounds.overlaps(expanded)) continue;

      if (_scribbleHitsShape(scribblePositions, shape, pad)) {
        hitIds.add(shape.id);
      }
    }
    return hitIds;
  }

  static bool _scribbleHitsShape(
    List<Vec2> scribblePts,
    ScribbleShapeTarget shape,
    double pad,
  ) {
    final padSq = pad * pad;

    // 1. Direct intersection or proximity to any border/arrow segment.
    if (shape.segments.isNotEmpty) {
      for (var i = 0; i < scribblePts.length - 1; i++) {
        final a1 = scribblePts[i];
        final a2 = scribblePts[i + 1];
        for (final (b1, b2) in shape.segments) {
          if (_segmentsIntersect(a1, a2, b1, b2)) return true;
          if (GeometryUtils.pointToSegmentDistanceSquared(a1, b1, b2) <=
                  padSq ||
              GeometryUtils.pointToSegmentDistanceSquared(a2, b1, b2) <=
                  padSq) {
            return true;
          }
        }
      }
    }

    // 2. Closed shapes (ellipse / circle / square / triangle / diamond):
    //    scribbling across the interior also erases the shape cleanly.
    if (shape.isEllipse) {
      final cx = shape.bounds.center.x;
      final cy = shape.bounds.center.y;
      final rx = math.max(1.0, shape.bounds.width * 0.5 + pad);
      final ry = math.max(1.0, shape.bounds.height * 0.5 + pad);
      var insideCount = 0;
      for (final p in scribblePts) {
        final nx = (p.x - cx) / rx;
        final ny = (p.y - cy) / ry;
        if (nx * nx + ny * ny <= 1.0) {
          insideCount++;
          if (insideCount >= 2) return true;
        }
      }
    } else if (shape.isClosedArea) {
      var insideCount = 0;
      for (final p in scribblePts) {
        if (shape.bounds.contains(p)) {
          insideCount++;
          if (insideCount >= 2) return true;
        }
      }
    }

    return false;
  }

  static bool _segmentsIntersect(Vec2 p1, Vec2 p2, Vec2 p3, Vec2 p4) {
    double cross(Vec2 o, Vec2 a, Vec2 b) =>
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

    final d1 = cross(p3, p4, p1);
    final d2 = cross(p3, p4, p2);
    final d3 = cross(p1, p2, p3);
    final d4 = cross(p1, p2, p4);

    if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
      return true;
    }
    return false;
  }

  /// Pure geometric classification of whether [points] look like an
  /// intentional back-and-forth scribble rather than handwriting or a shape.
  static bool isScribbleGesture(List<StrokePoint> points) {
    if (points.length < 10) return false;

    // 1. Subsample to movement vectors >= 4.5 pt (distSq >= 20.25) so tiny
    //    digitizer jitter does not create fake reversals while preserving fast
    //    hand-drawn scribble turns.
    final waypoints = _extractWaypoints(points);
    if (waypoints.length < 5) return false;

    var pathLength = 0.0;
    for (var i = 1; i < waypoints.length; i++) {
      pathLength += waypoints[i].distanceTo(waypoints[i - 1]);
    }
    if (pathLength < 55.0) return false;

    final bbox = Rect2D.fromIterable(waypoints);
    final diag = math.sqrt(bbox.width * bbox.width + bbox.height * bbox.height);
    if (diag < 12.0) return false;

    // A scribble packs substantial path length inside a compact bounding box
    // (pathLength / diag >= 2.25), unlike normal writing.
    final density = pathLength / diag;
    if (density < 2.25) return false;

    // 2. Count direction reversals (angle >= ~105 degrees, cos <= -0.26),
    //    supporting both crisp zig-zags and smooth "U"-turn bends over a
    //    compact turnaround chord.
    var sharpReversals = 0;
    final reversalPoints = <Vec2>[];
    Vec2? prevDir;
    Vec2? legDir;
    Vec2? legExitPos;
    final maxUTurnChord = math.max(18.0, diag * 0.38);
    final maxUTurnChordSq = maxUTurnChord * maxUTurnChord;

    for (var i = 1; i < waypoints.length; i++) {
      final dir = (waypoints[i] - waypoints[i - 1]).normalized();
      if (dir.lengthSquared < 0.5) continue;
      if (prevDir != null) {
        final directDot = prevDir.dot(dir).clamp(-1.0, 1.0);
        final isSharp = directDot <= -0.26;
        var isSoftUTurn = false;
        if (!isSharp && legDir != null && legExitPos != null) {
          final legDot = legDir.dot(dir).clamp(-1.0, 1.0);
          if (legDot <= -0.26 &&
              waypoints[i - 1].distanceSquaredTo(legExitPos) <=
                  maxUTurnChordSq) {
            isSoftUTurn = true;
          }
        }
        if (isSharp || isSoftUTurn) {
          sharpReversals++;
          reversalPoints.add(waypoints[i - 1]);
          legDir = dir;
          legExitPos = waypoints[i];
        } else if (legDir == null || legDir.dot(dir) >= 0.5) {
          legDir = dir;
          legExitPos = waypoints[i];
        }
      } else {
        legDir = dir;
        legExitPos = waypoints[i];
      }
      prevDir = dir;
    }

    // Require at least 3 zig-zag / U-turn reversals.
    if (sharpReversals < 3) return false;

    // 3. Anti-monotonic progression (anti-cursive) filter:
    //    Project turning points onto the gesture's principal axis (2D PCA major
    //    axis, falling back to bounding-box major axis). In cursive writing or
    //    advancing hatching, vertices progress monotonically along the axis; in
    //    an intentional scribble they repeatedly backtrack across the same band.
    final axis = _principalAxis(waypoints, bbox);
    double project(Vec2 p) => p.x * axis.x + p.y * axis.y;

    var minProj = double.infinity;
    var maxProj = -double.infinity;
    for (final wp in waypoints) {
      final pr = project(wp);
      if (pr < minProj) minProj = pr;
      if (pr > maxProj) maxProj = pr;
    }
    final axisSpan = maxProj - minProj;
    if (axisSpan < 10.0) return false;

    final anchors = <Vec2>[waypoints.first, ...reversalPoints, waypoints.last];
    final minSwing = math.max(8.0, axisSpan * 0.22);

    var posTravel = 0.0;
    var negTravel = 0.0;
    var posSwings = 0;
    var negSwings = 0;
    var signAlternations = 0;
    var prevAnchorProj = project(anchors.first);
    var lastExtreme = prevAnchorProj;
    var lastSign = 0;

    for (var i = 1; i < anchors.length; i++) {
      final currProj = project(anchors[i]);
      final step = currProj - prevAnchorProj;
      prevAnchorProj = currProj;
      if (step > 0) {
        posTravel += step;
      } else {
        negTravel += -step;
      }

      final deltaFromExtreme = currProj - lastExtreme;
      if (lastSign == 0) {
        if (deltaFromExtreme.abs() >= minSwing) {
          lastSign = deltaFromExtreme > 0 ? 1 : -1;
          if (lastSign > 0) {
            posSwings++;
          } else {
            negSwings++;
          }
          lastExtreme = currProj;
        }
      } else if (deltaFromExtreme * lastSign > 0) {
        lastExtreme = currProj;
      } else if (deltaFromExtreme.abs() >= minSwing) {
        lastSign = -lastSign;
        if (lastSign > 0) {
          posSwings++;
        } else {
          negSwings++;
        }
        signAlternations++;
        lastExtreme = currProj;
      }
    }

    final maxTravel = math.max(posTravel, negTravel);
    final minTravel = math.min(posTravel, negTravel);
    final backtrackRatio = maxTravel > 1e-6 ? minTravel / maxTravel : 0.0;
    if (posSwings < 1 ||
        negSwings < 1 ||
        (posSwings + negSwings) < 3 ||
        signAlternations < 2 ||
        backtrackRatio < 0.30) {
      return false;
    }

    return true;
  }

  static List<Vec2> _extractWaypoints(List<StrokePoint> points) {
    if (points.isEmpty) return const <Vec2>[];
    final waypoints = <Vec2>[points.first.position];
    for (var i = 1; i < points.length; i++) {
      final p = points[i].position;
      if (p.distanceSquaredTo(waypoints.last) >= 20.25) {
        waypoints.add(p);
      }
    }
    if (waypoints.last.distanceSquaredTo(points.last.position) > 4.0) {
      waypoints.add(points.last.position);
    }
    return waypoints;
  }

  static Vec2 _principalAxis(List<Vec2> waypoints, Rect2D bbox) {
    var mx = 0.0;
    var my = 0.0;
    for (final p in waypoints) {
      mx += p.x;
      my += p.y;
    }
    mx /= waypoints.length;
    my /= waypoints.length;

    var cxx = 0.0;
    var cyy = 0.0;
    var cxy = 0.0;
    for (final p in waypoints) {
      final dx = p.x - mx;
      final dy = p.y - my;
      cxx += dx * dx;
      cyy += dy * dy;
      cxy += dx * dy;
    }

    if ((cxx - cyy).abs() < 1e-6 && cxy.abs() < 1e-6) {
      return bbox.width >= bbox.height ? const Vec2(1, 0) : const Vec2(0, 1);
    }
    final angle = 0.5 * math.atan2(2.0 * cxy, cxx - cyy);
    return Vec2(math.cos(angle), math.sin(angle));
  }

  static Vec2 _closestPointOnSegmentToStroke(Vec2 a, Vec2 b, Stroke stroke) {
    final pts = stroke.points;
    if (pts.isEmpty) return a;
    if (pts.length == 1) {
      return _projectPointOntoSegment(pts.first.position, a, b);
    }

    var bestDistSq = double.infinity;
    var bestPos = a;

    for (var i = 0; i < pts.length - 1; i++) {
      final p1 = pts[i].position;
      final p2 = pts[i + 1].position;
      final intersection = _segmentIntersectionPoint(a, b, p1, p2);
      if (intersection != null) return intersection;

      final dA = GeometryUtils.pointToSegmentDistanceSquared(a, p1, p2);
      if (dA < bestDistSq) {
        bestDistSq = dA;
        bestPos = a;
      }
      final dB = GeometryUtils.pointToSegmentDistanceSquared(b, p1, p2);
      if (dB < bestDistSq) {
        bestDistSq = dB;
        bestPos = b;
      }
      final projP1 = _projectPointOntoSegment(p1, a, b);
      final dP1 = p1.distanceSquaredTo(projP1);
      if (dP1 < bestDistSq) {
        bestDistSq = dP1;
        bestPos = projP1;
      }
      final projP2 = _projectPointOntoSegment(p2, a, b);
      final dP2 = p2.distanceSquaredTo(projP2);
      if (dP2 < bestDistSq) {
        bestDistSq = dP2;
        bestPos = projP2;
      }
    }
    return bestPos;
  }

  static Vec2 _projectPointOntoSegment(Vec2 p, Vec2 a, Vec2 b) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final lenSq = dx * dx + dy * dy;
    if (lenSq < 1e-9) return a;
    final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq).clamp(0.0, 1.0);
    return Vec2(a.x + dx * t, a.y + dy * t);
  }

  static Vec2? _segmentIntersectionPoint(Vec2 p1, Vec2 p2, Vec2 p3, Vec2 p4) {
    if (!_segmentsIntersect(p1, p2, p3, p4)) return null;
    final dx1 = p2.x - p1.x;
    final dy1 = p2.y - p1.y;
    final dx2 = p4.x - p3.x;
    final dy2 = p4.y - p3.y;
    final denom = dx1 * dy2 - dy1 * dx2;
    if (denom.abs() < 1e-9) return Vec2.lerp(p1, p2, 0.5);
    final t = (((p3.x - p1.x) * dy2 - (p3.y - p1.y) * dx2) / denom).clamp(
      0.0,
      1.0,
    );
    return Vec2(p1.x + dx1 * t, p1.y + dy1 * t);
  }
}
