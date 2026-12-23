// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';

/// Pure-Dart partial-stroke precision eraser operating strictly on immutable
/// [Stroke] / [StrokePoint] models without modifying the calibrated ink
/// pipeline under `lib/core/ink_engine/`.
///
/// Intersects each candidate stroke's polyline segments analytically against
/// the eraser disk (on tap) or swept capsule (on drag), removing covered
/// sub-intervals and splitting the original stroke into `0`, `1`, or more clean
/// replacement strokes with exact interpolated boundary points (`x`, `y`,
/// `pressure`, `tiltX`, `tiltY`, `timestampMicros`), identical [StrokeStyle],
/// and identical `zIndex`.
final class PrecisionEraser implements EraserStrategy {
  PrecisionEraser({
    this.radius = 12.0,
    this.eraseHighlightersOnly = false,
    this.minFragmentLength = 1.0,
    String Function()? idGenerator,
  }) : _idGenerator = idGenerator ?? _defaultIdGenerator;

  static const Uuid _uuid = Uuid();
  static const double _eps = 1e-6;

  static String _defaultIdGenerator() => _uuid.v4();

  @override
  final double radius;

  /// When true, only highlighter strokes are erased/split; pen ink is ignored.
  final bool eraseHighlightersOnly;

  /// Minimum polyline arc length (in logical page units) required for a split
  /// fragment to survive. Filters out degenerate 1-point or sub-pixel specks.
  final double minFragmentLength;

  final String Function() _idGenerator;

  @override
  EraserStepResult erasePoint(Vec2 point, SpatialIndex index) {
    final queryBox = Rect2D.fromCenter(point, radius, radius);
    final candidates = index.queryRect(queryBox);
    if (candidates.isEmpty) return EraserStepResult.empty;

    return _processCandidates(
      candidates: candidates,
      eraserBounds: queryBox,
      splitFn: (stroke) => splitStrokeByPoint(stroke, point),
    );
  }

  @override
  EraserStepResult eraseSegment(Vec2 from, Vec2 to, SpatialIndex index) {
    if (from.distanceSquaredTo(to) <= 1e-9) {
      return erasePoint(to, index);
    }
    final queryBox = Rect2D.fromPoints(from, to).inflate(radius);
    final candidates = index.queryRect(queryBox);
    if (candidates.isEmpty) return EraserStepResult.empty;

    return _processCandidates(
      candidates: candidates,
      eraserBounds: queryBox,
      splitFn: (stroke) => splitStrokeBySegment(stroke, from, to),
    );
  }

  /// Splits [stroke] against a circular eraser centered at [point] with
  /// [radius].
  ///
  /// Returns `null` when [stroke] is untouched (not hit or filtered out by
  /// [eraseHighlightersOnly]). Otherwise returns the list of surviving
  /// replacement strokes (`0`, `1`, or more).
  List<Stroke>? splitStrokeByPoint(Stroke stroke, Vec2 point) {
    if (eraseHighlightersOnly && !stroke.style.isHighlighter) return null;
    if (stroke.isEmpty) return null;

    final eraserBounds = Rect2D.fromCenter(point, radius, radius);
    if (!stroke.bounds.overlaps(eraserBounds)) return null;

    return _splitStroke(
      stroke: stroke,
      eraserBounds: eraserBounds,
      pointInside: (p) => p.distanceSquaredTo(point) <= radius * radius,
      segmentInterval: (a, b) => _segmentCircleInterval(a, b, point, radius),
    );
  }

  /// Splits [stroke] against an eraser capsule swept from [from] to [to] with
  /// [radius].
  ///
  /// Returns `null` when [stroke] is untouched (not hit or filtered out by
  /// [eraseHighlightersOnly]). Otherwise returns the list of surviving
  /// replacement strokes (`0`, `1`, or more).
  List<Stroke>? splitStrokeBySegment(Stroke stroke, Vec2 from, Vec2 to) {
    if (from.distanceSquaredTo(to) <= 1e-9) {
      return splitStrokeByPoint(stroke, to);
    }
    if (eraseHighlightersOnly && !stroke.style.isHighlighter) return null;
    if (stroke.isEmpty) return null;

    final eraserBounds = Rect2D.fromPoints(from, to).inflate(radius);
    if (!stroke.bounds.overlaps(eraserBounds)) return null;

    final rSq = radius * radius;
    return _splitStroke(
      stroke: stroke,
      eraserBounds: eraserBounds,
      pointInside: (p) =>
          GeometryUtils.pointToSegmentDistanceSquared(p, from, to) <= rSq,
      segmentInterval: (a, b) =>
          _segmentCapsuleInterval(a, b, from, to, radius),
    );
  }

  EraserStepResult _processCandidates({
    required List<Stroke> candidates,
    required Rect2D eraserBounds,
    required List<Stroke>? Function(Stroke stroke) splitFn,
  }) {
    final removedIds = <String>[];
    final addedStrokes = <Stroke>[];

    for (final stroke in candidates) {
      if (eraseHighlightersOnly && !stroke.style.isHighlighter) continue;
      if (!stroke.bounds.overlaps(eraserBounds)) continue;

      final replacements = splitFn(stroke);
      if (replacements == null) continue;

      removedIds.add(stroke.id);
      addedStrokes.addAll(replacements);
    }

    if (removedIds.isEmpty) return EraserStepResult.empty;
    return EraserStepResult(
      removedStrokeIds: removedIds,
      addedStrokes: addedStrokes,
    );
  }

  List<Stroke>? _splitStroke({
    required Stroke stroke,
    required Rect2D eraserBounds,
    required bool Function(Vec2 p) pointInside,
    required ({double t0, double t1})? Function(Vec2 a, Vec2 b) segmentInterval,
  }) {
    final pts = stroke.points;
    if (pts.isEmpty) return null;

    // Single-point dot stroke: either completely erased or untouched.
    if (pts.length == 1) {
      return pointInside(pts.first.position) ? const <Stroke>[] : null;
    }

    final runs = <List<StrokePoint>>[];
    var currentRun = <StrokePoint>[];
    var modified = false;

    void flushCurrentRun() {
      if (currentRun.isNotEmpty) {
        runs.add(currentRun);
        currentRun = <StrokePoint>[];
      }
    }

    void appendUnique(StrokePoint pt) {
      if (currentRun.isEmpty ||
          currentRun.last.position.distanceSquaredTo(pt.position) > 1e-8) {
        currentRun.add(pt);
      }
    }

    for (var i = 0; i < pts.length - 1; i++) {
      final pA = pts[i];
      final pB = pts[i + 1];
      final a = pA.position;
      final b = pB.position;

      // Fast per-segment AABB reject before analytic intersection math.
      final segMinX = math.min(a.x, b.x);
      final segMaxX = math.max(a.x, b.x);
      final segMinY = math.min(a.y, b.y);
      final segMaxY = math.max(a.y, b.y);
      final mayHit =
          segMaxX >= eraserBounds.left &&
          segMinX <= eraserBounds.right &&
          segMaxY >= eraserBounds.top &&
          segMinY <= eraserBounds.bottom;

      final hit = mayHit ? segmentInterval(a, b) : null;
      if (hit == null) {
        appendUnique(pA);
        appendUnique(pB);
        continue;
      }

      final t0 = hit.t0;
      final t1 = hit.t1;
      // Ignore pure tangent grazing at a single boundary point with zero width.
      if (t1 - t0 <= _eps && (t0 <= _eps || t1 >= 1.0 - _eps)) {
        appendUnique(pA);
        appendUnique(pB);
        continue;
      }

      modified = true;
      final cutsStart = t0 <= _eps;
      final cutsEnd = t1 >= 1.0 - _eps;

      if (cutsStart && cutsEnd) {
        // Entire segment lies inside the eraser.
        flushCurrentRun();
      } else if (cutsStart) {
        // Left part of segment erased; right remainder starts a fresh fragment.
        flushCurrentRun();
        final entry = StrokePoint.lerp(pA, pB, t1);
        appendUnique(entry);
        appendUnique(pB);
      } else if (cutsEnd) {
        // Right part of segment erased; close current fragment at cut point.
        appendUnique(pA);
        final exit = StrokePoint.lerp(pA, pB, t0);
        appendUnique(exit);
        flushCurrentRun();
      } else {
        // Interior cut: split segment into left tail + new right head.
        appendUnique(pA);
        final exit = StrokePoint.lerp(pA, pB, t0);
        appendUnique(exit);
        flushCurrentRun();

        final entry = StrokePoint.lerp(pA, pB, t1);
        appendUnique(entry);
        appendUnique(pB);
      }
    }

    flushCurrentRun();

    if (!modified) return null;

    final out = <Stroke>[];
    for (final run in runs) {
      if (run.length < 2) continue;
      if (_polylineLength(run) < minFragmentLength) continue;
      out.add(
        Stroke(
          id: _idGenerator(),
          style: stroke.style,
          points: run,
          zIndex: stroke.zIndex,
        ),
      );
    }
    return out;
  }

  static double _polylineLength(List<StrokePoint> points) {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      total += points[i - 1].position.distanceTo(points[i].position);
    }
    return total;
  }

  /// Analytic intersection of segment `a -> b` (`t in [0, 1]`) with circle
  /// `(center, radius)`. Returns `null` when disjoint.
  static ({double t0, double t1})? _segmentCircleInterval(
    Vec2 a,
    Vec2 b,
    Vec2 center,
    double radius,
  ) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final fx = a.x - center.x;
    final fy = a.y - center.y;
    final rSq = radius * radius;

    final quadA = dx * dx + dy * dy;
    if (quadA <= 1e-12) {
      return (fx * fx + fy * fy <= rSq) ? (t0: 0.0, t1: 1.0) : null;
    }

    final quadB = 2.0 * (fx * dx + fy * dy);
    final quadC = fx * fx + fy * fy - rSq;
    final disc = quadB * quadB - 4.0 * quadA * quadC;
    if (disc < 0.0) return null;

    final sqrtDisc = math.sqrt(disc);
    final inv2A = 0.5 / quadA;
    final rawT0 = (-quadB - sqrtDisc) * inv2A;
    final rawT1 = (-quadB + sqrtDisc) * inv2A;

    if (rawT1 < 0.0 || rawT0 > 1.0) return null;
    final t0 = rawT0.clamp(0.0, 1.0);
    final t1 = rawT1.clamp(0.0, 1.0);
    return (t0: t0, t1: t1);
  }

  /// Analytic intersection of segment `a -> b` (`t in [0, 1]`) with the convex
  /// capsule swept along `from -> to` with radius [radius].
  ///
  /// Because a capsule is the union of `Disk(from, r)`, `Disk(to, r)`, and the
  /// oriented rectangle along `from -> to` of half-width `r` (and is convex),
  /// its intersection with any line segment is a single contiguous interval
  /// `[tMin, tMax] ⊆ [0, 1]` or empty.
  static ({double t0, double t1})? _segmentCapsuleInterval(
    Vec2 a,
    Vec2 b,
    Vec2 from,
    Vec2 to,
    double radius,
  ) {
    final iStart = _segmentCircleInterval(a, b, from, radius);
    final iEnd = _segmentCircleInterval(a, b, to, radius);
    final iRect = _segmentOrientedRectInterval(a, b, from, to, radius);

    var hasAny = false;
    var minT = 1.0;
    var maxT = 0.0;

    void include(({double t0, double t1})? interval) {
      if (interval == null) return;
      hasAny = true;
      if (interval.t0 < minT) minT = interval.t0;
      if (interval.t1 > maxT) maxT = interval.t1;
    }

    include(iStart);
    include(iEnd);
    include(iRect);

    if (!hasAny) return null;
    return (t0: minT, t1: maxT);
  }

  /// Liang-Barsky slab clipping of segment `a -> b` against the oriented
  /// rectangle spanning `from -> to` with perpendicular half-width [radius].
  static ({double t0, double t1})? _segmentOrientedRectInterval(
    Vec2 a,
    Vec2 b,
    Vec2 from,
    Vec2 to,
    double radius,
  ) {
    final ex = to.x - from.x;
    final ey = to.y - from.y;
    final len = math.sqrt(ex * ex + ey * ey);
    if (len <= 1e-9) return null;

    final ux = ex / len;
    final uy = ey / len;
    // Perpendicular unit vector.
    final vx = -uy;
    final vy = ux;

    // Express segment P(t) = a + t*(b - a) in capsule-local (u, v) coordinates.
    final relAx = a.x - from.x;
    final relAy = a.y - from.y;
    final segDx = b.x - a.x;
    final segDy = b.y - a.y;

    final u0 = relAx * ux + relAy * uy;
    final du = segDx * ux + segDy * uy;
    final v0 = relAx * vx + relAy * vy;
    final dv = segDx * vx + segDy * vy;

    var tMin = 0.0;
    var tMax = 1.0;

    // Clip against 0 <= u0 + t*du <= len
    if (du.abs() <= 1e-12) {
      if (u0 < 0.0 || u0 > len) return null;
    } else {
      final invDu = 1.0 / du;
      var t1 = (0.0 - u0) * invDu;
      var t2 = (len - u0) * invDu;
      if (t1 > t2) {
        final tmp = t1;
        t1 = t2;
        t2 = tmp;
      }
      if (t1 > tMin) tMin = t1;
      if (t2 < tMax) tMax = t2;
      if (tMin > tMax) return null;
    }

    // Clip against -radius <= v0 + t*dv <= radius
    if (dv.abs() <= 1e-12) {
      if (v0 < -radius || v0 > radius) return null;
    } else {
      final invDv = 1.0 / dv;
      var t1 = (-radius - v0) * invDv;
      var t2 = (radius - v0) * invDv;
      if (t1 > t2) {
        final tmp = t1;
        t1 = t2;
        t2 = tmp;
      }
      if (t1 > tMin) tMin = t1;
      if (t2 < tMax) tMax = t2;
      if (tMin > tMax) return null;
    }

    return (t0: tMin.clamp(0.0, 1.0), t1: tMax.clamp(0.0, 1.0));
  }
}
