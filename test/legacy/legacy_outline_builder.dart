// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:ink_notes/core/ink_engine/models/geometry.dart';
import 'package:ink_notes/core/ink_engine/models/stroke_point.dart';
import 'package:ink_notes/core/ink_engine/models/stroke_style.dart';
import 'package:ink_notes/core/ink_engine/pipeline/outline_builder.dart';
import 'package:ink_notes/core/ink_engine/pipeline/pressure_mapper.dart';

import 'legacy_stroke_smoother.dart';

/// Batch reference snapshot of `StrokeOutlineBuilder` for T0 equivalence
/// testing (updated for cusp/coherent-arc smoothing, cusp-aware normal
/// blending, inner-corner swallowtail guard, and non-0.5 hardware pressure
/// preservation).
abstract final class LegacyStrokeOutlineBuilder {
  static StrokeOutline build(
    List<StrokePoint> rawPoints,
    StrokeStyle style, {
    double stepLength = 0.9,
  }) {
    if (rawPoints.isEmpty) return StrokeOutline.empty;

    if (rawPoints.length == 1) {
      final p = rawPoints.first;
      final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
      return StrokeOutline(
        polygon: _circlePolygon(p.position, r, segments: 16),
        centerline: [p.position],
        isDot: true,
        dotCenter: p.position,
        dotRadius: r,
      );
    }

    final profile = PressureMapper.profileFor(style.toolType);
    final isBrush = style.toolType == InkToolType.brushPen;
    final effectiveSmoothing = (style.smoothing + profile.smoothingBoost).clamp(
      0.0,
      1.0,
    );

    final smoothed = LegacyStrokeSmoother.smooth(
      rawPoints,
      smoothing: effectiveSmoothing,
      stepLength: stepLength,
      minSubdivisionsPerSegment: isBrush ? 6 : 5,
      extraFluid: isBrush,
    );

    final pts = <StrokePoint>[smoothed.first];
    for (var i = 1; i < smoothed.length; i++) {
      if (smoothed[i].position.distanceSquaredTo(pts.last.position) > 1e-4) {
        pts.add(smoothed[i]);
      }
    }

    if (pts.length == 1) {
      final p = pts.first;
      final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
      return StrokeOutline(
        polygon: _circlePolygon(p.position, r, segments: 16),
        centerline: [p.position],
        isDot: true,
        dotCenter: p.position,
        dotRadius: r,
      );
    }

    final centerline = [for (final p in pts) p.position];

    if (style.isHighlighter) {
      return StrokeOutline(
        polygon: const <Vec2>[],
        centerline: centerline,
        isDot: false,
      );
    }

    final n = pts.length;
    final cumLen = List<double>.filled(n, 0.0);
    final velocities = List<double>.filled(n, 0.0);

    var minP = pts.first.pressure;
    var maxP = pts.first.pressure;
    var emaVelocity = 0.0;

    for (var i = 1; i < n; i++) {
      final pVal = pts[i].pressure;
      if (pVal < minP) minP = pVal;
      if (pVal > maxP) maxP = pVal;

      final segLen = pts[i].position.distanceTo(pts[i - 1].position);
      cumLen[i] = cumLen[i - 1] + segLen;

      final dtMicros = pts[i].timestampMicros - pts[i - 1].timestampMicros;
      if (dtMicros > 0) {
        final instVel = (segLen / (dtMicros / 1e6)).clamp(0.0, 3500.0);
        emaVelocity = i == 1 ? instVel : (emaVelocity * 0.76 + instVel * 0.24);
      } else {
        final proxyVel = (segLen * 120.0).clamp(0.0, 2600.0);
        emaVelocity = i == 1
            ? proxyVel
            : (emaVelocity * 0.78 + proxyVel * 0.22);
      }
      velocities[i] = emaVelocity;
    }
    velocities[0] = velocities.length > 1 ? velocities[1] : 0.0;

    final totalLen = cumLen.last;
    if (totalLen < 0.35) {
      final p = pts.first;
      final r = PressureMapper.radiusFor(pressure: p.pressure, style: style);
      return StrokeOutline(
        polygon: _circlePolygon(p.position, r, segments: 16),
        centerline: [p.position],
        isDot: true,
        dotCenter: p.position,
        dotRadius: r,
      );
    }

    final avgP = (minP + maxP) * 0.5;
    final hasConstantPressure =
        (maxP - minP) < 0.015 && (avgP - 0.5).abs() < 0.02;
    final pressures = List<double>.filled(n, 0.5);
    if (hasConstantPressure && style.simulatePressure) {
      const rateOfChange = 0.275;
      var simP = 0.52;
      pressures[0] = simP;
      final sizeRef = math.max(2.0, style.baseWidth * 1.35);
      for (var i = 1; i < n; i++) {
        final dist = cumLen[i] - cumLen[i - 1];
        final sp = math.min(1.0, dist / sizeRef);
        final velNorm = (velocities[i] / 1450.0).clamp(0.0, 1.0);
        final combinedSpeed = math.max(sp, velNorm * 0.85);
        final rp = (1.0 - combinedSpeed).clamp(0.12, 0.94);
        simP = (simP + (rp - simP) * (combinedSpeed * rateOfChange + 0.06))
            .clamp(0.12, 0.94);
        pressures[i] = simP;
      }
    } else {
      for (var i = 0; i < n; i++) {
        pressures[i] = pts[i].pressure;
      }
    }

    final taperStartDist = profile.taperStartFactor > 0
        ? math.min(totalLen * 0.20, style.baseWidth * profile.taperStartFactor)
        : 0.0;
    final taperEndDist = profile.taperEndFactor > 0
        ? math.min(totalLen * 0.26, style.baseWidth * profile.taperEndFactor)
        : 0.0;

    final rawRadii = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      var taperFactor = 1.0;
      if (taperStartDist > 0.5 && cumLen[i] < taperStartDist) {
        final k = (cumLen[i] / taperStartDist).clamp(0.0, 1.0);
        final ease = k * k * (3.0 - 2.0 * k);
        taperFactor = math.min(taperFactor, 0.36 + 0.64 * ease);
      }
      final distFromEnd = totalLen - cumLen[i];
      if (taperEndDist > 0.5 && distFromEnd < taperEndDist) {
        final k = (distFromEnd / taperEndDist).clamp(0.0, 1.0);
        final ease = k * k * (3.0 - 2.0 * k);
        taperFactor = math.min(taperFactor, 0.14 + 0.86 * ease);
      }

      rawRadii[i] = PressureMapper.radiusFor(
        pressure: pressures[i],
        velocity: velocities[i],
        style: style,
        taperFactor: taperFactor,
      );
    }

    var radii = List<double>.of(rawRadii);
    final radiusPasses = isBrush ? 2 : 1;
    for (var pass = 0; pass < radiusPasses; pass++) {
      final next = List<double>.of(radii);
      for (var i = 1; i < n - 1; i++) {
        next[i] = 0.25 * radii[i - 1] + 0.50 * radii[i] + 0.25 * radii[i + 1];
      }
      radii = next;
    }

    final rawNormals = List<Vec2>.filled(n, const Vec2(0, 1));
    Vec2 prevNormal = const Vec2(0, 1);
    for (var i = 0; i < n; i++) {
      Vec2 tangent;
      if (i == 0) {
        tangent = (pts[1].position - pts[0].position).normalized();
      } else if (i == n - 1) {
        tangent = (pts[n - 1].position - pts[n - 2].position).normalized();
      } else {
        final tPrev = (pts[i].position - pts[i - 1].position).normalized();
        final tNext = (pts[i + 1].position - pts[i].position).normalized();
        final sum = tPrev + tNext;
        tangent = sum.lengthSquared > 1e-6 ? sum.normalized() : tNext;
      }

      var normal = tangent.perpendicular;
      if (normal.lengthSquared <= 1e-9) {
        normal = prevNormal;
      } else {
        normal = normal.normalized();
      }
      rawNormals[i] = normal;
      prevNormal = normal;
    }

    final normals = List<Vec2>.of(rawNormals);
    for (var i = 1; i < n - 1; i++) {
      if (rawNormals[i - 1].dot(rawNormals[i + 1]) <= 0.25) {
        normals[i] = rawNormals[i];
      } else {
        final blended =
            rawNormals[i - 1] * 0.12 +
            rawNormals[i] * 0.76 +
            rawNormals[i + 1] * 0.12;
        if (blended.lengthSquared > 1e-6) {
          normals[i] = blended.normalized();
        }
      }
    }

    final left = <Vec2>[];
    final right = <Vec2>[];
    const dupEpsSq = 1e-4;

    for (var i = 0; i < n; i++) {
      final offset = normals[i] * radii[i];
      final lPt = pts[i].position + offset;
      final rPt = pts[i].position - offset;

      if (i == 0 || i == n - 1) {
        left.add(lPt);
        right.add(rPt);
      } else {
        final seg = pts[i].position - pts[i - 1].position;
        final dL = lPt - left.last;
        if (dL.lengthSquared > dupEpsSq && dL.dot(seg) >= 0.0) {
          left.add(lPt);
        }
        final dR = rPt - right.last;
        if (dR.lengthSquared > dupEpsSq && dR.dot(seg) >= 0.0) {
          right.add(rPt);
        }
      }
    }

    final polygon = <Vec2>[...left];

    const capSteps = 12;
    final endCenter = pts.last.position;
    final endStartVec = left.last - endCenter;
    final endRadius = endStartVec.length;
    if (endRadius > 0.12) {
      final startAngle = math.atan2(endStartVec.y, endStartVec.x);
      for (var k = 1; k < capSteps; k++) {
        final angle = startAngle - math.pi * (k / capSteps);
        polygon.add(
          Vec2(
            endCenter.x + math.cos(angle) * endRadius,
            endCenter.y + math.sin(angle) * endRadius,
          ),
        );
      }
    }

    for (var i = right.length - 1; i >= 0; i--) {
      polygon.add(right[i]);
    }

    final startCenter = pts.first.position;
    final startVec = right.first - startCenter;
    final startRadius = startVec.length;
    if (startRadius > 0.12) {
      final startAngle = math.atan2(startVec.y, startVec.x);
      for (var k = 1; k < capSteps; k++) {
        final angle = startAngle - math.pi * (k / capSteps);
        polygon.add(
          Vec2(
            startCenter.x + math.cos(angle) * startRadius,
            startCenter.y + math.sin(angle) * startRadius,
          ),
        );
      }
    }

    return StrokeOutline(
      polygon: polygon,
      centerline: centerline,
      isDot: false,
    );
  }

  static List<Vec2> _circlePolygon(
    Vec2 center,
    double radius, {
    int segments = 16,
  }) {
    final pts = <Vec2>[];
    for (var i = 0; i < segments; i++) {
      final angle = (2.0 * math.pi * i) / segments;
      pts.add(
        Vec2(
          center.x + math.cos(angle) * radius,
          center.y + math.sin(angle) * radius,
        ),
      );
    }
    return pts;
  }
}
