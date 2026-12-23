// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke_point.dart';

/// Stateful, causal Centripetal Catmull-Rom curve smoother for digital ink.
///
/// Applies the single zero-lag spatial pass (`[0.2, 0.6, 0.2]`) on interior
/// `(x, y)` coordinates only (endpoints and pressure untouched) followed by
/// curvature-adaptive Centripetal Catmull-Rom ($\alpha = 0.5$) subdivision.
///
/// Lookahead guarantees prefix-stability:
/// - `control[i]` (interior) is final once `clean[i + 1]` arrives.
/// - Segment `i` (and its curvature-adaptive `steps`) is final once
///   `control[i + 2]` is final, i.e., once `clean[i + 3]` arrives.
/// - [computeProvisionalTail] evaluates only the remaining provisional tail
///   segments (at most 2 segments, O(1)) treating the latest raw point as an
///   unfiltered endpoint with mirrored phantom tangent, matching
///   [StrokeSmoother.smooth] bit-for-bit.
final class IncrementalStrokeSmoother {
  IncrementalStrokeSmoother({
    double smoothing = 0.35,
    double stepLength = 0.9,
    int minSubdivisionsPerSegment = 5,
    bool extraFluid = false,
  }) : _s = smoothing.clamp(0.0, 1.0),
       _clampedStep = stepLength.clamp(0.35, 3.0),
       _minSubdivisionsPerSegment = minSubdivisionsPerSegment,
       _effectiveMin = extraFluid
           ? math.max(minSubdivisionsPerSegment, 6)
           : minSubdivisionsPerSegment;

  final double _s;
  final double _clampedStep;
  final int _minSubdivisionsPerSegment;
  final int _effectiveMin;

  final List<StrokePoint> _clean = <StrokePoint>[];
  final List<StrokePoint> _control = <StrokePoint>[];
  final List<Vec2> _segDirs = <Vec2>[];
  final List<StrokePoint> _finalized = <StrokePoint>[];

  int _nextSegIdx = 0;
  int _drainCursor = 0;

  /// Number of deduplicated raw input points accepted so far.
  int get cleanPointCount => _clean.length;

  /// All permanently finalized smoothed samples emitted so far (prefix-stable).
  List<StrokePoint> get finalizedPoints => _finalized;

  /// Appends a raw [point], discarding true coincident duplicates (`<= 1e-4`
  /// squared distance), and advances any newly finalized Catmull-Rom segments.
  ///
  /// Returns `true` if the point was accepted (non-duplicate).
  bool add(StrokePoint point) {
    if (_clean.isNotEmpty &&
        point.position.distanceSquaredTo(_clean.last.position) <= 1e-4) {
      return false;
    }

    _clean.add(point);
    final count = _clean.length;

    if (count == 1) {
      _control.add(point);
      _finalized.add(point);
      return true;
    }

    if (count == 4) {
      // Finalize index 1 now that `_clean[3]` provides `nextNext` for
      // coherent-arc detection without adding any segment lookahead (segment 0
      // still finalizes at `count == 4`).
      final ctrl1 = _s > 0.01
          ? StrokeSmoother.cuspPreservingSmoothPoint(
              _clean[0],
              _clean[1],
              _clean[2],
              nextNext: _clean[3],
            )
          : _clean[1];
      _control.add(ctrl1);
      _segDirs.add((ctrl1.position - _control[0].position).normalized());

      final ctrl2 = _s > 0.01
          ? StrokeSmoother.cuspPreservingSmoothPoint(
              _clean[1],
              _clean[2],
              _clean[3],
              prevPrev: _clean[0],
            )
          : _clean[2];
      _control.add(ctrl2);
      _segDirs.add((ctrl2.position - _control[1].position).normalized());
    } else if (count >= 5) {
      // Index `j = count - 2` now has both neighbors and `prevPrev`.
      final j = count - 2;
      final ctrl = _s > 0.01
          ? StrokeSmoother.cuspPreservingSmoothPoint(
              _clean[j - 1],
              _clean[j],
              _clean[j + 1],
              prevPrev: _clean[j - 2],
            )
          : _clean[j];
      _control.add(ctrl);
      _segDirs.add(
        (ctrl.position - _control[_control.length - 2].position).normalized(),
      );
    }

    if (count >= 4) {
      // Segment `i` needs `control[i + 2]` (and `segDirs[i + 1]`) finalized.
      while (_nextSegIdx + 2 < _control.length) {
        final i = _nextSegIdx;
        final p1 = _control[i];
        final p2 = _control[i + 1];
        final p0 = i > 0
            ? _control[i - 1]
            : StrokeSmoother._mirrorPhantom(p1, p2);
        final p3 = _control[i + 2];
        _emitSegment(
          out: _finalized,
          i: i,
          p0: p0,
          p1: p1,
          p2: p2,
          p3: p3,
          prevDir: i > 0 ? _segDirs[i - 1] : null,
          currDir: _segDirs[i],
          nextDir: _segDirs[i + 1],
        );
        _nextSegIdx++;
      }
    }

    return true;
  }

  /// Returns only the newly finalized smoothed samples emitted since the
  /// previous call to [takeFinalizedPoints].
  List<StrokePoint> takeFinalizedPoints() {
    if (_drainCursor >= _finalized.length) return const <StrokePoint>[];
    final slice = _finalized.sublist(_drainCursor);
    _drainCursor = _finalized.length;
    return slice;
  }

  /// Computes the provisional smoothed samples AFTER [finalizedPoints],
  /// treating the latest raw point as the stroke's final unfiltered endpoint.
  ///
  /// Does not mutate internal state; concatenation of
  /// `[...finalizedPoints, ...computeProvisionalTail()]` matches
  /// [StrokeSmoother.smooth] bit-for-bit.
  List<StrokePoint> computeProvisionalTail() {
    final count = _clean.length;
    if (count <= 1) return const <StrokePoint>[];

    if (count == 2) {
      final a = _clean[0];
      final b = _clean[1];
      final steps = math.max(
        _minSubdivisionsPerSegment,
        (a.position.distanceTo(b.position) / _clampedStep).ceil(),
      );
      final s = math.max(1, steps);
      return <StrokePoint>[
        for (var k = 1; k <= s; k++) StrokePoint.lerp(a, b, k / s),
      ];
    }

    if (count == 3) {
      // Only 3 raw points so far: `_control` holds `[clean[0]]`; evaluate
      // provisional `ctrl1` without `nextNext` and emit the 2 provisional segments.
      final c0 = _clean[0];
      final c1 = _s > 0.01
          ? StrokeSmoother.cuspPreservingSmoothPoint(
              _clean[0],
              _clean[1],
              _clean[2],
            )
          : _clean[1];
      final c2 = _clean[2];
      final dir0 = (c1.position - c0.position).normalized();
      final dir1 = (c2.position - c1.position).normalized();
      final tail = <StrokePoint>[];
      _emitSegment(
        out: tail,
        i: 0,
        p0: StrokeSmoother._mirrorPhantom(c0, c1),
        p1: c0,
        p2: c1,
        p3: c2,
        prevDir: null,
        currDir: dir0,
        nextDir: dir1,
      );
      _emitSegment(
        out: tail,
        i: 1,
        p0: c0,
        p1: c1,
        p2: c2,
        p3: StrokeSmoother._mirrorPhantom(c2, c1),
        prevDir: dir0,
        currDir: dir1,
        nextDir: null,
      );
      return tail;
    }

    // `count >= 4`: `_control` has indices `0 .. count - 2`; the last raw point
    // acts provisionally as unfiltered `control[count - 1]`.
    final n = count;
    final lastCtrl = _clean.last;
    final lastDir = (lastCtrl.position - _control.last.position).normalized();

    StrokePoint controlAt(int idx) =>
        idx < _control.length ? _control[idx] : lastCtrl;
    Vec2 dirAt(int idx) => idx < _segDirs.length ? _segDirs[idx] : lastDir;

    final tail = <StrokePoint>[];
    for (var i = _nextSegIdx; i < n - 1; i++) {
      final p1 = controlAt(i);
      final p2 = controlAt(i + 1);
      final p0 = i > 0
          ? controlAt(i - 1)
          : StrokeSmoother._mirrorPhantom(p1, p2);
      final p3 = i + 2 < n
          ? controlAt(i + 2)
          : StrokeSmoother._mirrorPhantom(p2, p1);
      _emitSegment(
        out: tail,
        i: i,
        p0: p0,
        p1: p1,
        p2: p2,
        p3: p3,
        prevDir: i > 0 ? dirAt(i - 1) : null,
        currDir: dirAt(i),
        nextDir: i + 1 < n - 1 ? dirAt(i + 1) : null,
      );
    }
    return tail;
  }

  /// Returns the complete smoothed stroke (finalized + provisional tail).
  List<StrokePoint> finish() {
    final tail = computeProvisionalTail();
    if (tail.isEmpty) return List<StrokePoint>.of(_finalized);
    return <StrokePoint>[..._finalized, ...tail];
  }

  void _emitSegment({
    required List<StrokePoint> out,
    required int i,
    required StrokePoint p0,
    required StrokePoint p1,
    required StrokePoint p2,
    required StrokePoint p3,
    required Vec2? prevDir,
    required Vec2 currDir,
    required Vec2? nextDir,
  }) {
    final segLen = p1.position.distanceTo(p2.position);
    if (segLen <= 1e-5) return;

    var maxTurnAngle = 0.0;
    if (prevDir != null) {
      final dot = prevDir.dot(currDir).clamp(-1.0, 1.0);
      maxTurnAngle = math.max(maxTurnAngle, math.acos(dot));
    }
    if (nextDir != null) {
      final dot = currDir.dot(nextDir).clamp(-1.0, 1.0);
      maxTurnAngle = math.max(maxTurnAngle, math.acos(dot));
    }

    final lengthSteps = (segLen / _clampedStep).ceil();
    // Tight loops & small circles always receive high subdivision density.
    final curvatureSteps = maxTurnAngle > 0.10
        ? 6 + (maxTurnAngle / 0.20).ceil()
        : _effectiveMin;
    final baseMin = _s <= 0.01 ? 1 : math.max(_effectiveMin, curvatureSteps);
    final steps = math.max(baseMin, lengthSteps).clamp(1, 18);

    StrokeSmoother._appendCentripetalCatmullRom(
      result: out,
      p0: p0,
      p1: p1,
      p2: p2,
      p3: p3,
      steps: steps,
      enableCurve: _s > 0.01,
    );
  }
}

/// Pure Dart curve smoother for digital ink strokes.
///
/// Applies a single zero-lag spatial pass (`[0.2, 0.6, 0.2]`) on interior
/// `(x, y)` coordinates only (endpoints and pressure untouched) followed by
/// **Centripetal Catmull-Rom spline subdivision** ($\alpha = 0.5$) with
/// curvature-adaptive subdivision counts (5–18 subpoints on tight curves and
/// small handwriting eyelets like `C`, `o`, and `e`).
abstract final class StrokeSmoother {
  /// Subdivides [points] into a smooth, faithful curve passing through every
  /// recorded control point without inward shrinking.
  static List<StrokePoint> smooth(
    List<StrokePoint> points, {
    double smoothing = 0.35,
    double stepLength = 0.9,
    int minSubdivisionsPerSegment = 5,
    bool extraFluid = false,
  }) {
    if (points.length <= 1) {
      return List<StrokePoint>.of(points);
    }
    final smoother = IncrementalStrokeSmoother(
      smoothing: smoothing,
      stepLength: stepLength,
      minSubdivisionsPerSegment: minSubdivisionsPerSegment,
      extraFluid: extraFluid,
    );
    for (final p in points) {
      smoother.add(p);
    }
    return smoother.finish();
  }

  /// Applies the `[0.2, 0.6, 0.2]` interior spatial pass with both cusp
  /// preservation and coherent-arc protection:
  /// - On alternating-sign jitter (or initial interior sample without [prevPrev]),
  ///   keeps full `0.2` neighbor weight for gentle turns (`<= 45°`), tapering
  ///   linearly down to `0.0` at `>= 90°` so sharp cusps (`a, d, g, m, n`) are
  ///   never cut or snapped inward.
  /// - On coherent-sign convex/concave arcs (`prevCross * currCross > 0`, e.g.
  ///   tight cursive `C, o, e, a`), tapers neighbor weight from `0.2` at `<= 12°`
  ///   down to `0.0` at `>= 24°` so Centripetal Catmull-Rom interpolates directly
  ///   through the recorded arc without radial squashing or flattening.
  static StrokePoint cuspPreservingSmoothPoint(
    StrokePoint prev,
    StrokePoint curr,
    StrokePoint next, {
    StrokePoint? prevPrev,
    StrokePoint? nextNext,
  }) {
    final dIn = curr.position - prev.position;
    final dOut = next.position - curr.position;
    final inLenSq = dIn.lengthSquared;
    final outLenSq = dOut.lengthSquared;
    if (inLenSq <= 1e-9 || outLenSq <= 1e-9) return curr;

    final cosAngle = (dIn.dot(dOut) / math.sqrt(inLenSq * outLenSq)).clamp(
      -1.0,
      1.0,
    );

    var isCoherentArc = false;
    final currCross = dIn.x * dOut.y - dIn.y * dOut.x;
    if (prevPrev != null) {
      final dPrev = prev.position - prevPrev.position;
      if (dPrev.lengthSquared > 1e-9) {
        final prevCross = dPrev.x * dIn.y - dPrev.y * dIn.x;
        isCoherentArc = prevCross * currCross > 0.0;
      }
    } else if (nextNext != null) {
      final dNext = nextNext.position - next.position;
      if (dNext.lengthSquared > 1e-9) {
        final nextCross = dOut.x * dNext.y - dOut.y * dNext.x;
        isCoherentArc = currCross * nextCross > 0.0;
      }
    }

    final double w;
    if (isCoherentArc) {
      // cos(12°) ≈ 0.9781476, cos(24°) ≈ 0.9135455.
      const cos12 = 0.9781476007338057;
      const cos24 = 0.9135454576426009;
      if (cosAngle >= cos12) {
        w = 0.2;
      } else if (cosAngle <= cos24) {
        w = 0.0;
      } else {
        w = 0.2 * ((cosAngle - cos24) / (cos12 - cos24));
      }
    } else {
      // cos(45°) ≈ 0.70710678, cos(90°) = 0.0.
      const cos45 = 0.7071067811865476;
      if (cosAngle >= cos45) {
        w = 0.2;
      } else if (cosAngle <= 0.0) {
        w = 0.0;
      } else {
        w = 0.2 * (cosAngle / cos45);
      }
    }
    if (w <= 0.0) return curr;

    final centerW = 1.0 - 2.0 * w;
    return curr.copyWith(
      x: w * prev.x + centerW * curr.x + w * next.x,
      y: w * prev.y + centerW * curr.y + w * next.y,
    );
  }

  static StrokePoint _mirrorPhantom(StrokePoint anchor, StrokePoint neighbor) =>
      StrokePoint(
        x: anchor.x * 2.0 - neighbor.x,
        y: anchor.y * 2.0 - neighbor.y,
        pressure: anchor.pressure,
        tiltX: anchor.tiltX,
        tiltY: anchor.tiltY,
        timestampMicros: anchor.timestampMicros,
      );

  /// Evaluates exact Centripetal Catmull-Rom ($\alpha = 0.5$) between [p1] and
  /// [p2] using Barry & Goldman's algorithm without flattening arcs toward chords.
  static void _appendCentripetalCatmullRom({
    required List<StrokePoint> result,
    required StrokePoint p0,
    required StrokePoint p1,
    required StrokePoint p2,
    required StrokePoint p3,
    required int steps,
    required bool enableCurve,
  }) {
    if (!enableCurve) {
      for (var k = 1; k <= steps; k++) {
        result.add(StrokePoint.lerp(p1, p2, k / steps));
      }
      return;
    }

    const eps = 1e-4;
    final d01 = math.sqrt(math.max(eps, p0.position.distanceTo(p1.position)));
    final d12 = math.sqrt(math.max(eps, p1.position.distanceTo(p2.position)));
    final d23 = math.sqrt(math.max(eps, p2.position.distanceTo(p3.position)));

    const t0 = 0.0;
    final t1 = t0 + d01;
    final t2 = t1 + d12;
    final t3 = t2 + d23;

    for (var k = 1; k <= steps; k++) {
      final u = k / steps;
      final t = t1 + (t2 - t1) * u;

      final a1x = _lerpRatio(p0.x, p1.x, t0, t1, t);
      final a1y = _lerpRatio(p0.y, p1.y, t0, t1, t);
      final a2x = _lerpRatio(p1.x, p2.x, t1, t2, t);
      final a2y = _lerpRatio(p1.y, p2.y, t1, t2, t);
      final a3x = _lerpRatio(p2.x, p3.x, t2, t3, t);
      final a3y = _lerpRatio(p2.y, p3.y, t2, t3, t);

      final b1x = _lerpRatio(a1x, a2x, t0, t2, t);
      final b1y = _lerpRatio(a1y, a2y, t0, t2, t);
      final b2x = _lerpRatio(a2x, a3x, t1, t3, t);
      final b2y = _lerpRatio(a2y, a3y, t1, t3, t);

      final crX = _lerpRatio(b1x, b2x, t1, t2, t);
      final crY = _lerpRatio(b1y, b2y, t1, t2, t);

      final smoothU = u * u * (3.0 - 2.0 * u);
      result.add(
        StrokePoint(
          x: crX,
          y: crY,
          pressure: p1.pressure + (p2.pressure - p1.pressure) * smoothU,
          tiltX: p1.tiltX + (p2.tiltX - p1.tiltX) * u,
          tiltY: p1.tiltY + (p2.tiltY - p1.tiltY) * u,
          timestampMicros:
              p1.timestampMicros +
              ((p2.timestampMicros - p1.timestampMicros) * u).round(),
        ),
      );
    }
  }

  static double _lerpRatio(
    double v0,
    double v1,
    double ta,
    double tb,
    double t,
  ) {
    final denom = tb - ta;
    if (denom.abs() <= 1e-7) return v1;
    return ((tb - t) * v0 + (t - ta) * v1) / denom;
  }
}
