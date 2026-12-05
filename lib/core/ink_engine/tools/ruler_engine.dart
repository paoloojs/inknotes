import 'dart:math' as math;

import '../models/geometry.dart';

/// Physical PDF point conversion: 72 pt = 1 inch = 2.54 cm (~28.3465 pt/cm).
const double kPointsPerCm = 72.0 / 2.54;
const double kDefaultRulerLengthPt = 12.0 * kPointsPerCm;
const double kDefaultRulerThicknessPt = 54.0;
const double kDefaultProtractorRadiusPt = 115.0;

/// Supported virtual drafting / geometry tools on a page.
enum GeometryToolType {
  ruler,
  setSquare45,
  setSquare3060,
  protractor,
}

/// Kind of geometric primitive a stroke is currently snapped to.
enum GeometrySnapKind {
  segment,
  arc,
}

/// Immutable pose and configuration of the active virtual geometry tool
/// in logical page coordinates.
final class GeometryToolState {
  const GeometryToolState({
    this.type = GeometryToolType.ruler,
    this.center = const Vec2(297.5, 421.0),
    this.angleRad = 0.0,
    this.visible = false,
    this.lengthPt = kDefaultRulerLengthPt,
    this.thicknessPt = kDefaultRulerThicknessPt,
    this.radiusPt = kDefaultProtractorRadiusPt,
  });

  final GeometryToolType type;
  final Vec2 center;
  final double angleRad;
  final bool visible;
  final double lengthPt;
  final double thicknessPt;
  final double radiusPt;

  /// Normalized rotation angle in degrees within `[0.0, 360.0)`.
  double get angleDegrees =>
      RulerEngine.normalizeAngleDeg(angleRad * 180.0 / math.pi);

  GeometryToolState copyWith({
    GeometryToolType? type,
    Vec2? center,
    double? angleRad,
    bool? visible,
    double? lengthPt,
    double? thicknessPt,
    double? radiusPt,
  }) {
    return GeometryToolState(
      type: type ?? this.type,
      center: center ?? this.center,
      angleRad: angleRad ?? this.angleRad,
      visible: visible ?? this.visible,
      lengthPt: lengthPt ?? this.lengthPt,
      thicknessPt: thicknessPt ?? this.thicknessPt,
      radiusPt: radiusPt ?? this.radiusPt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeometryToolState &&
          type == other.type &&
          center == other.center &&
          angleRad == other.angleRad &&
          visible == other.visible &&
          lengthPt == other.lengthPt &&
          thicknessPt == other.thicknessPt &&
          radiusPt == other.radiusPt;

  @override
  int get hashCode => Object.hash(
        type,
        center,
        angleRad,
        visible,
        lengthPt,
        thicknessPt,
        radiusPt,
      );

  @override
  String toString() =>
      'GeometryToolState(type: $type, center: $center, angleRad: $angleRad, '
      'visible: $visible, lengthPt: $lengthPt, thicknessPt: $thicknessPt, '
      'radiusPt: $radiusPt)';
}

/// A straight snappable edge of a geometry tool in logical page coordinates.
final class GeometrySegment {
  const GeometrySegment({
    required this.edgeIndex,
    required this.start,
    required this.end,
  });

  final int edgeIndex;
  final Vec2 start;
  final Vec2 end;

  double get lengthPt => start.distanceTo(end);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeometrySegment &&
          edgeIndex == other.edgeIndex &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(edgeIndex, start, end);

  @override
  String toString() =>
      'GeometrySegment(edgeIndex: $edgeIndex, start: $start, end: $end)';
}

/// Active magnetic snap lock acquired at stroke start.
final class GeometrySnapLock {
  const GeometrySnapLock({
    required this.kind,
    required this.edgeIndex,
    required this.anchorPoint,
    this.anchorAngleDeg,
  });

  final GeometrySnapKind kind;
  final int edgeIndex;
  final Vec2 anchorPoint;
  final double? anchorAngleDeg;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeometrySnapLock &&
          kind == other.kind &&
          edgeIndex == other.edgeIndex &&
          anchorPoint == other.anchorPoint &&
          anchorAngleDeg == other.anchorAngleDeg;

  @override
  int get hashCode => Object.hash(kind, edgeIndex, anchorPoint, anchorAngleDeg);

  @override
  String toString() =>
      'GeometrySnapLock(kind: $kind, edgeIndex: $edgeIndex, '
      'anchorPoint: $anchorPoint, anchorAngleDeg: $anchorAngleDeg)';
}

/// Projected point and live measurement telemetry for a snapped pointer sample.
final class GeometrySnapResult {
  const GeometrySnapResult({
    required this.projectedPoint,
    required this.lock,
    this.distanceCm,
    this.angleDeg,
    this.sweepAngleDeg,
  });

  final Vec2 projectedPoint;
  final GeometrySnapLock lock;
  final double? distanceCm;
  final double? angleDeg;
  final double? sweepAngleDeg;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GeometrySnapResult &&
          projectedPoint == other.projectedPoint &&
          lock == other.lock &&
          distanceCm == other.distanceCm &&
          angleDeg == other.angleDeg &&
          sweepAngleDeg == other.sweepAngleDeg;

  @override
  int get hashCode =>
      Object.hash(projectedPoint, lock, distanceCm, angleDeg, sweepAngleDeg);

  @override
  String toString() =>
      'GeometrySnapResult(projectedPoint: $projectedPoint, lock: $lock, '
      'distanceCm: $distanceCm, angleDeg: $angleDeg, '
      'sweepAngleDeg: $sweepAngleDeg)';
}

/// Pure-Dart geometric engine for ruler, set squares (45° & 30°/60°),
/// and semicircular protractor hit-testing, magnetic snapping, and projection.
final class RulerEngine {
  const RulerEngine._();

  static const double pointsPerCm = kPointsPerCm;
  static const double defaultSnapThresholdPt = 18.0;
  static const double defaultAngleSnapToleranceDeg = 3.0;

  static const double _twoPi = 2.0 * math.pi;

  static double ptToCm(double pt) => pt / kPointsPerCm;

  static double cmToPt(double cm) => cm * kPointsPerCm;

  /// Normalizes [angleRad] into `[0.0, 2 * pi)`, cleaning up `-0.0`.
  static double normalizeAngleRad(double angleRad) {
    if (!angleRad.isFinite) return 0.0;
    var normalized = angleRad % _twoPi;
    if (normalized < 0.0) {
      normalized += _twoPi;
    }
    if (normalized >= _twoPi || normalized == 0.0) {
      return 0.0;
    }
    return normalized;
  }

  /// Normalizes [deg] into `[0.0, 360.0)`, cleaning up `-0.0`.
  static double normalizeAngleDeg(double deg) {
    if (!deg.isFinite) return 0.0;
    var normalized = deg % 360.0;
    if (normalized < 0.0) {
      normalized += 360.0;
    }
    if (normalized >= 360.0 || normalized == 0.0) {
      return 0.0;
    }
    return normalized;
  }

  /// Transforms a point from tool-local space to logical page coordinates.
  static Vec2 localToPage(Vec2 local, GeometryToolState state) {
    final cosA = math.cos(state.angleRad);
    final sinA = math.sin(state.angleRad);
    return Vec2(
      state.center.x + local.x * cosA - local.y * sinA,
      state.center.y + local.x * sinA + local.y * cosA,
    );
  }

  /// Transforms a point from logical page coordinates into tool-local space.
  static Vec2 pageToLocal(Vec2 page, GeometryToolState state) {
    final dx = page.x - state.center.x;
    final dy = page.y - state.center.y;
    final cosA = math.cos(state.angleRad);
    final sinA = math.sin(state.angleRad);
    return Vec2(
      dx * cosA + dy * sinA,
      -dx * sinA + dy * cosA,
    );
  }

  /// Leg length in points for the 45°/45°/90° isosceles set square.
  static double setSquare45LegPt(GeometryToolState state) =>
      (state.lengthPt * (7.0 / 12.0)).clamp(100.0, 320.0);

  /// Short and long leg lengths in points for the 30°/60°/90° set square.
  static ({double shortLeg, double longLeg}) setSquare3060LegsPt(
    GeometryToolState state,
  ) {
    final shortLeg = (state.lengthPt * (5.0 / 12.0)).clamp(85.0, 260.0);
    final longLeg = shortLeg * math.sqrt(3.0);
    return (shortLeg: shortLeg, longLeg: longLeg);
  }

  /// Returns all straight snappable edges of [state] in logical page coordinates.
  static List<GeometrySegment> segmentsFor(GeometryToolState state) {
    switch (state.type) {
      case GeometryToolType.ruler:
        final halfL = state.lengthPt * 0.5;
        final halfT = state.thicknessPt * 0.5;
        final tl = localToPage(Vec2(-halfL, -halfT), state);
        final tr = localToPage(Vec2(halfL, -halfT), state);
        final bl = localToPage(Vec2(-halfL, halfT), state);
        final br = localToPage(Vec2(halfL, halfT), state);
        return <GeometrySegment>[
          GeometrySegment(edgeIndex: 0, start: tl, end: tr),
          GeometrySegment(edgeIndex: 1, start: bl, end: br),
        ];

      case GeometryToolType.setSquare45:
        final leg = setSquare45LegPt(state);
        final a = localToPage(Vec2(-leg / 3.0, leg / 3.0), state);
        final b = localToPage(Vec2(-leg / 3.0, -2.0 * leg / 3.0), state);
        final c = localToPage(Vec2(2.0 * leg / 3.0, leg / 3.0), state);
        return <GeometrySegment>[
          GeometrySegment(edgeIndex: 0, start: a, end: c),
          GeometrySegment(edgeIndex: 1, start: a, end: b),
          GeometrySegment(edgeIndex: 2, start: b, end: c),
        ];

      case GeometryToolType.setSquare3060:
        final (:shortLeg, :longLeg) = setSquare3060LegsPt(state);
        final a = localToPage(Vec2(-longLeg / 3.0, shortLeg / 3.0), state);
        final b =
            localToPage(Vec2(-longLeg / 3.0, -2.0 * shortLeg / 3.0), state);
        final c =
            localToPage(Vec2(2.0 * longLeg / 3.0, shortLeg / 3.0), state);
        return <GeometrySegment>[
          GeometrySegment(edgeIndex: 0, start: a, end: c),
          GeometrySegment(edgeIndex: 1, start: a, end: b),
          GeometrySegment(edgeIndex: 2, start: b, end: c),
        ];

      case GeometryToolType.protractor:
        final r = state.radiusPt;
        return <GeometrySegment>[
          GeometrySegment(
            edgeIndex: 1,
            start: localToPage(Vec2(-r, 0.0), state),
            end: localToPage(Vec2(r, 0.0), state),
          ),
        ];
    }
  }

  /// Returns the perimeter polygon of [state] in logical page coordinates.
  static List<Vec2> bodyPolygonPage(GeometryToolState state) {
    switch (state.type) {
      case GeometryToolType.ruler:
        final halfL = state.lengthPt * 0.5;
        final halfT = state.thicknessPt * 0.5;
        return <Vec2>[
          localToPage(Vec2(-halfL, -halfT), state),
          localToPage(Vec2(halfL, -halfT), state),
          localToPage(Vec2(halfL, halfT), state),
          localToPage(Vec2(-halfL, halfT), state),
        ];

      case GeometryToolType.setSquare45:
        final leg = setSquare45LegPt(state);
        return <Vec2>[
          localToPage(Vec2(-leg / 3.0, leg / 3.0), state),
          localToPage(Vec2(-leg / 3.0, -2.0 * leg / 3.0), state),
          localToPage(Vec2(2.0 * leg / 3.0, leg / 3.0), state),
        ];

      case GeometryToolType.setSquare3060:
        final (:shortLeg, :longLeg) = setSquare3060LegsPt(state);
        return <Vec2>[
          localToPage(Vec2(-longLeg / 3.0, shortLeg / 3.0), state),
          localToPage(Vec2(-longLeg / 3.0, -2.0 * shortLeg / 3.0), state),
          localToPage(Vec2(2.0 * longLeg / 3.0, shortLeg / 3.0), state),
        ];

      case GeometryToolType.protractor:
        final r = state.radiusPt;
        const steps = 36; // 5° increments -> 37 perimeter points (0°..180°).
        return List<Vec2>.generate(
          steps + 1,
          (i) {
            if (i == 0) {
              return localToPage(Vec2(r, 0.0), state);
            }
            if (i == steps ~/ 2) {
              return localToPage(Vec2(0.0, -r), state);
            }
            if (i == steps) {
              return localToPage(Vec2(-r, 0.0), state);
            }
            final theta = i * (math.pi / steps);
            return localToPage(
              Vec2(r * math.cos(theta), -r * math.sin(theta)),
              state,
            );
          },
          growable: false,
        );
    }
  }

  /// Magnetically snaps [rawAngleRad] to multiples of 45° when within
  /// [snapToleranceDeg] degrees.
  static double snapAngleRad(
    double rawAngleRad, {
    double snapToleranceDeg = defaultAngleSnapToleranceDeg,
  }) {
    final normalizedRad = normalizeAngleRad(rawAngleRad);
    if (snapToleranceDeg < 0.0) {
      return normalizedRad;
    }
    final deg = normalizedRad * 180.0 / math.pi;
    final nearestStep = (deg / 45.0).round();
    final targetDeg = nearestStep * 45.0;
    if ((deg - targetDeg).abs() <= snapToleranceDeg + 1e-9) {
      final snappedDeg = targetDeg % 360.0;
      return snappedDeg == 0.0 ? 0.0 : snappedDeg * math.pi / 180.0;
    }
    return normalizedRad;
  }

  /// Returns `true` when [angleRad] is within [epsilonDeg] of any 45° multiple.
  static bool isAtCardinalAngle(
    double angleRad, {
    double epsilonDeg = 0.25,
  }) {
    if (epsilonDeg < 0.0) return false;
    final deg = normalizeAngleRad(angleRad) * 180.0 / math.pi;
    final nearestStep = (deg / 45.0).round();
    final targetDeg = nearestStep * 45.0;
    return (deg - targetDeg).abs() <= epsilonDeg + 1e-9;
  }

  /// Rotates [state] by [deltaDeg] degrees, normalizing the angle cleanly and
  /// snapping tiny floating-point error within `1e-6`° of an integer degree
  /// to exact radians.
  static GeometryToolState rotateByDegrees(
    GeometryToolState state,
    double deltaDeg,
  ) {
    final rawRad = state.angleRad + deltaDeg * math.pi / 180.0;
    final normalizedRad = normalizeAngleRad(rawRad);
    final deg = normalizedRad * 180.0 / math.pi;
    final roundedDeg = deg.roundToDouble();
    if ((deg - roundedDeg).abs() <= 1e-6) {
      final exactDeg = normalizeAngleDeg(roundedDeg);
      final exactRad = exactDeg == 0.0 ? 0.0 : exactDeg * math.pi / 180.0;
      return state.copyWith(angleRad: exactRad);
    }
    return state.copyWith(angleRad: normalizedRad);
  }

  /// Returns `true` if [point] (page space) lies inside the body of [state],
  /// shrunk inward by [insetPt] (`>= 0`) from snappable edges.
  static bool hitTestBody(
    Vec2 point,
    GeometryToolState state, {
    double insetPt = 0.0,
  }) {
    if (!state.visible) return false;
    final inset = math.max(0.0, insetPt);
    final local = pageToLocal(point, state);

    switch (state.type) {
      case GeometryToolType.ruler:
        final halfL = state.lengthPt * 0.5;
        final halfT = state.thicknessPt * 0.5;
        if (halfT - inset < 0.0 || halfL < 0.0) return false;
        return local.x >= -halfL &&
            local.x <= halfL &&
            local.y >= -halfT + inset &&
            local.y <= halfT - inset;

      case GeometryToolType.setSquare45:
        final leg = setSquare45LegPt(state);
        final dBottom = (leg / 3.0) - local.y;
        final dLeft = local.x + (leg / 3.0);
        // Hypotenuse through B(-leg/3, -2*leg/3) and C(2*leg/3, leg/3):
        // inward normal pointing toward A is (-1/sqrt(2), +1/sqrt(2)).
        final dHyp =
            ((local.y + 2.0 * leg / 3.0) - (local.x + leg / 3.0)) / math.sqrt2;
        return dBottom >= inset && dLeft >= inset && dHyp >= inset;

      case GeometryToolType.setSquare3060:
        final (:shortLeg, :longLeg) = setSquare3060LegsPt(state);
        final dBottom = (shortLeg / 3.0) - local.y;
        final dLeft = local.x + (longLeg / 3.0);
        // Hypotenuse through B(-longLeg/3, -2*shortLeg/3) and C(2*longLeg/3, shortLeg/3):
        // vector BC = (longLeg, shortLeg), length = 2 * shortLeg,
        // inward normal pointing toward A is (-shortLeg / hyp, +longLeg / hyp).
        final hyp = math.sqrt(longLeg * longLeg + shortLeg * shortLeg);
        final dHyp = (-(local.x + longLeg / 3.0) * shortLeg +
                (local.y + 2.0 * shortLeg / 3.0) * longLeg) /
            hyp;
        return dBottom >= inset && dLeft >= inset && dHyp >= inset;

      case GeometryToolType.protractor:
        final maxRadius = state.radiusPt - inset;
        if (maxRadius < 0.0) return false;
        if (local.y > -inset) return false;
        return local.lengthSquared <= maxRadius * maxRadius;
    }
  }

  /// Finds the closest snappable edge or protractor arc within [thresholdPt]
  /// of [point] in page space, or returns `null` if hidden or out of range.
  static GeometrySnapLock? findSnapTarget(
    Vec2 point,
    GeometryToolState state, {
    double thresholdPt = defaultSnapThresholdPt,
  }) {
    if (!state.visible || thresholdPt < 0.0) return null;

    var bestDist = double.infinity;
    GeometrySnapLock? bestLock;

    for (final segment in segmentsFor(state)) {
      final projected = _projectOntoSegment(point, segment.start, segment.end);
      final dist = point.distanceTo(projected);
      if (dist <= thresholdPt && dist < bestDist) {
        bestDist = dist;
        bestLock = GeometrySnapLock(
          kind: GeometrySnapKind.segment,
          edgeIndex: segment.edgeIndex,
          anchorPoint: projected,
        );
      }
    }

    if (state.type == GeometryToolType.protractor) {
      final local = pageToLocal(point, state);
      if (local.y <= thresholdPt) {
        final theta = _protractorArcTheta(local);
        final r = state.radiusPt;
        final localProj = Vec2(r * math.cos(theta), -r * math.sin(theta));
        final pageProj = localToPage(localProj, state);
        final dist = point.distanceTo(pageProj);
        if (dist <= thresholdPt && dist < bestDist) {
          final angleDeg = (theta * 180.0 / math.pi).clamp(0.0, 180.0);
          bestLock = GeometrySnapLock(
            kind: GeometrySnapKind.arc,
            edgeIndex: 0,
            anchorPoint: pageProj,
            anchorAngleDeg: angleDeg,
          );
        }
      }
    }

    return bestLock;
  }

  /// Projects [point] onto the previously acquired [lock] on [state] and
  /// computes live distance or angle telemetry.
  static GeometrySnapResult projectPoint(
    Vec2 point,
    GeometryToolState state,
    GeometrySnapLock lock,
  ) {
    switch (lock.kind) {
      case GeometrySnapKind.segment:
        final segments = segmentsFor(state);
        GeometrySegment? target;
        for (final segment in segments) {
          if (segment.edgeIndex == lock.edgeIndex) {
            target = segment;
            break;
          }
        }
        if (target == null) {
          if (segments.isEmpty) {
            return GeometrySnapResult(projectedPoint: point, lock: lock);
          }
          target = segments.first;
        }
        final projected = _projectOntoSegment(point, target.start, target.end);
        final distanceCm = ptToCm(projected.distanceTo(lock.anchorPoint));
        return GeometrySnapResult(
          projectedPoint: projected,
          lock: lock,
          distanceCm: distanceCm,
        );

      case GeometrySnapKind.arc:
        final local = pageToLocal(point, state);
        final theta = _protractorArcTheta(local);
        final r = state.radiusPt;
        final localProj = Vec2(r * math.cos(theta), -r * math.sin(theta));
        final projected = localToPage(localProj, state);
        final angleDeg = (theta * 180.0 / math.pi).clamp(0.0, 180.0);
        final sweepAngleDeg =
            (angleDeg - (lock.anchorAngleDeg ?? angleDeg)).abs();
        return GeometrySnapResult(
          projectedPoint: projected,
          lock: lock,
          angleDeg: angleDeg,
          sweepAngleDeg: sweepAngleDeg,
        );
    }
  }

  static Vec2 _projectOntoSegment(Vec2 point, Vec2 start, Vec2 end) {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final lenSq = dx * dx + dy * dy;
    if (lenSq <= 1e-12) {
      return start;
    }
    final t =
        (((point.x - start.x) * dx + (point.y - start.y) * dy) / lenSq).clamp(
      0.0,
      1.0,
    );
    return Vec2(start.x + t * dx, start.y + t * dy);
  }

  /// Closest polar angle `theta` in `[0, pi]` on the protractor's upper
  /// semicircle (`0°` at `(+r, 0)`, `90°` at `(0, -r)`, `180°` at `(-r, 0)`).
  static double _protractorArcTheta(Vec2 local) {
    if (local.y < 0.0) {
      return math.atan2(-local.y, local.x).clamp(0.0, math.pi);
    }
    return local.x >= 0.0 ? 0.0 : math.pi;
  }
}
