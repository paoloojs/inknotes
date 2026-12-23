// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:ink_notes/core/ink_engine/models/geometry.dart';
import 'package:ink_notes/core/ink_engine/models/stroke_point.dart';

/// Batch reference snapshot of `StrokeSmoother` for T0 equivalence testing
/// (updated for cusp-preserving + coherent-arc-preserving `[0.2, 0.6, 0.2]`
/// spatial pass).
abstract final class LegacyStrokeSmoother {
  static List<StrokePoint> smooth(
    List<StrokePoint> points, {
    double smoothing = 0.35,
    double stepLength = 0.9,
    int minSubdivisionsPerSegment = 5,
    bool extraFluid = false,
  }) {
    final rawCount = points.length;
    if (rawCount <= 1) {
      return List<StrokePoint>.of(points);
    }

    final clean = <StrokePoint>[points.first];
    for (var i = 1; i < rawCount; i++) {
      if (points[i].position.distanceSquaredTo(clean.last.position) > 1e-4) {
        clean.add(points[i]);
      }
    }
    if (clean.length <= 1) return clean;

    final clampedStep = stepLength.clamp(0.35, 3.0);
    final s = smoothing.clamp(0.0, 1.0);

    if (clean.length == 2) {
      return _subdivideLine(
        clean[0],
        clean[1],
        math.max(
          minSubdivisionsPerSegment,
          (clean[0].position.distanceTo(clean[1].position) / clampedStep)
              .ceil(),
        ),
      );
    }

    final control = (s > 0.01 && clean.length >= 3)
        ? <StrokePoint>[
            clean.first,
            for (var i = 1; i < clean.length - 1; i++)
              _cuspPreservingSmooth(
                clean[i - 1],
                clean[i],
                clean[i + 1],
                prevPrev: i >= 2 ? clean[i - 2] : null,
                nextNext: i == 1 && clean.length >= 4 ? clean[3] : null,
              ),
            clean.last,
          ]
        : clean;

    final n = control.length;
    final segDirs = List<Vec2>.generate(
      n - 1,
      (i) => (control[i + 1].position - control[i].position).normalized(),
    );

    final result = <StrokePoint>[control.first];
    final effectiveMin = extraFluid
        ? math.max(minSubdivisionsPerSegment, 6)
        : minSubdivisionsPerSegment;

    for (var i = 0; i < n - 1; i++) {
      final p1 = control[i];
      final p2 = control[i + 1];
      final p0 = i > 0 ? control[i - 1] : _mirrorPhantom(p1, p2);
      final p3 = i + 2 < n ? control[i + 2] : _mirrorPhantom(p2, p1);

      final segLen = p1.position.distanceTo(p2.position);
      if (segLen <= 1e-5) continue;

      var maxTurnAngle = 0.0;
      if (i > 0) {
        final dot = segDirs[i - 1].dot(segDirs[i]).clamp(-1.0, 1.0);
        maxTurnAngle = math.max(maxTurnAngle, math.acos(dot));
      }
      if (i + 1 < segDirs.length) {
        final dot = segDirs[i].dot(segDirs[i + 1]).clamp(-1.0, 1.0);
        maxTurnAngle = math.max(maxTurnAngle, math.acos(dot));
      }

      final lengthSteps = (segLen / clampedStep).ceil();
      final curvatureSteps = maxTurnAngle > 0.10
          ? 6 + (maxTurnAngle / 0.20).ceil()
          : effectiveMin;
      final baseMin = s <= 0.01 ? 1 : math.max(effectiveMin, curvatureSteps);
      final steps = math.max(baseMin, lengthSteps).clamp(1, 18);

      _appendCentripetalCatmullRom(
        result: result,
        p0: p0,
        p1: p1,
        p2: p2,
        p3: p3,
        steps: steps,
        enableCurve: s > 0.01,
      );
    }

    return result;
  }

  static StrokePoint _cuspPreservingSmooth(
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

  static List<StrokePoint> _subdivideLine(
    StrokePoint a,
    StrokePoint b,
    int steps,
  ) {
    final s = math.max(1, steps);
    return <StrokePoint>[
      a,
      for (var k = 1; k <= s; k++) StrokePoint.lerp(a, b, k / s),
    ];
  }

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
