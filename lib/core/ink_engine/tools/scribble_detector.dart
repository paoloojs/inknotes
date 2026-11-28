import 'dart:math' as math;

import '../models/geometry.dart';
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

    final hitIds = <String>{};
    for (var i = 0; i < points.length - 1; i++) {
      final hits = index.hitTestSegment(
        points[i].position,
        points[i + 1].position,
        hitPadding,
      );
      for (final s in hits) {
        if (!includeHighlighters && s.style.isHighlighter) continue;
        hitIds.add(s.id);
      }
    }

    return hitIds.toList(growable: false);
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
          if (GeometryUtils.pointToSegmentDistanceSquared(a1, b1, b2) <= padSq ||
              GeometryUtils.pointToSegmentDistanceSquared(a2, b1, b2) <= padSq) {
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

    // 1. Subsample to movement vectors >= 4.0 pt so tiny digitizer jitter does
    //    not create fake direction reversals.
    final waypoints = <Vec2>[points.first.position];
    for (var i = 1; i < points.length; i++) {
      final p = points[i].position;
      if (p.distanceSquaredTo(waypoints.last) >= 16.0) {
        waypoints.add(p);
      }
    }
    if (waypoints.last.distanceSquaredTo(points.last.position) > 4.0) {
      waypoints.add(points.last.position);
    }
    if (waypoints.length < 5) return false;

    var pathLength = 0.0;
    for (var i = 1; i < waypoints.length; i++) {
      pathLength += waypoints[i].distanceTo(waypoints[i - 1]);
    }
    if (pathLength < 55.0) return false;

    final bbox = Rect2D.fromIterable(waypoints);
    final diag = math.sqrt(bbox.width * bbox.width + bbox.height * bbox.height);
    if (diag < 12.0) return false;

    // A scribble packs lots of path length inside a compact bounding box
    // (typically pathLength / diag >= 2.2), unlike normal horizontal writing.
    final density = pathLength / diag;
    if (density < 2.15) return false;

    // 2. Count sharp direction reversals (angle >= ~105 degrees, cos <= -0.25).
    var sharpReversals = 0;
    Vec2? prevDir;
    for (var i = 1; i < waypoints.length; i++) {
      final dir = (waypoints[i] - waypoints[i - 1]).normalized();
      if (dir.lengthSquared < 0.5) continue;
      if (prevDir != null) {
        final dot = prevDir.dot(dir).clamp(-1.0, 1.0);
        if (dot <= -0.25) {
          sharpReversals++;
        }
      }
      prevDir = dir;
    }

    // Require at least 3 sharp zig-zag reversals (e.g. forward-back-forward-back).
    if (sharpReversals < 3) return false;

    // 3. Reject closed circles/ellipses (which turn gradually rather than
    //    reversing sharply back over the same band).
    final startEndDist = waypoints.first.distanceTo(waypoints.last);
    if (sharpReversals == 3 && density < 2.6 && startEndDist < diag * 0.25) {
      return false;
    }

    return true;
  }
}
