// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke_point.dart';

/// Pressure- and curvature-aware Ramer-Douglas-Peucker point decimator.
///
/// Compacts raw high-frequency (120–240Hz) stroke samples upon commit using a
/// tight tolerance (`<= 0.5 px`) while explicitly preserving tight curves,
/// loops, and pressure extrema so committed strokes never flatten.
abstract final class PointDecimator {
  static List<StrokePoint> decimate(
    List<StrokePoint> points, {
    double positionEpsilon = 0.08,
    double pressureEpsilon = 0.025,
    double maxPreservedBendRadians = 0.14, // ~8 deg
  }) {
    if (points.length <= 2) return List<StrokePoint>.of(points);

    final keep = List<bool>.filled(points.length, false);
    keep[0] = true;
    keep[points.length - 1] = true;

    // Pre-mark sharp curve / loop vertices so tight handwriting eyelets
    // ("e", "a", "o", "g") are never flattened at stroke commit.
    final cosThreshold = math.cos(maxPreservedBendRadians);
    for (var i = 1; i < points.length - 1; i++) {
      final vPrev = (points[i].position - points[i - 1].position).normalized();
      final vNext = (points[i + 1].position - points[i].position).normalized();
      if (vPrev.lengthSquared > 0.5 && vNext.lengthSquared > 0.5) {
        if (vPrev.dot(vNext) < cosThreshold) {
          keep[i] = true;
        }
      }
    }

    final clampedPosEps = positionEpsilon.clamp(0.05, 0.5);
    final epsSq = clampedPosEps * clampedPosEps;

    // Run RDP between already-marked curvature anchor indices.
    var segStart = 0;
    for (var i = 1; i < points.length; i++) {
      if (keep[i]) {
        _rdp(
          points: points,
          start: segStart,
          end: i,
          epsSq: epsSq,
          pressureEps: pressureEpsilon,
          keep: keep,
        );
        segStart = i;
      }
    }

    final out = <StrokePoint>[];
    for (var i = 0; i < points.length; i++) {
      if (keep[i]) out.add(points[i]);
    }
    return out;
  }

  static void _rdp({
    required List<StrokePoint> points,
    required int start,
    required int end,
    required double epsSq,
    required double pressureEps,
    required List<bool> keep,
  }) {
    if (end <= start + 1) return;

    final stack = <(int, int)>[(start, end)];
    while (stack.isNotEmpty) {
      final (segStart, segEnd) = stack.removeLast();
      if (segEnd <= segStart + 1) continue;

      final a = points[segStart];
      final b = points[segEnd];
      final abLenSq = a.position.distanceSquaredTo(b.position);

      var maxScore = 0.0;
      var splitIndex = -1;

      for (var i = segStart + 1; i < segEnd; i++) {
        final p = points[i];
        final distSq = GeometryUtils.pointToSegmentDistanceSquared(
          p.position,
          a.position,
          b.position,
        );

        var t = 0.0;
        if (abLenSq > 1e-9) {
          t =
              (((p.x - a.x) * (b.x - a.x)) + ((p.y - a.y) * (b.y - a.y))) /
              abLenSq;
          t = t.clamp(0.0, 1.0);
        }
        final expectedPressure = a.pressure + (b.pressure - a.pressure) * t;
        final pressureDiff = (p.pressure - expectedPressure).abs();

        final posExceeded = distSq > epsSq;
        final pressureExceeded = pressureDiff > pressureEps;
        if (posExceeded || pressureExceeded) {
          final score =
              (distSq / (epsSq + 1e-9)) + (pressureDiff / (pressureEps + 1e-9));
          if (score > maxScore) {
            maxScore = score;
            splitIndex = i;
          }
        }
      }

      if (splitIndex != -1) {
        keep[splitIndex] = true;
        if (segEnd > splitIndex + 1) {
          stack.add((splitIndex, segEnd));
        }
        if (splitIndex > segStart + 1) {
          stack.add((segStart, splitIndex));
        }
      }
    }
  }
}
