// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/geometry.dart';
import '../models/stroke_point.dart';
import '../models/stroke_style.dart';

/// 1D One-Euro Filter (Casiez et al., CHI 2012).
///
/// Reduces jitter at low speeds while keeping latency minimal at high speeds.
final class OneEuroFilter1D {
  OneEuroFilter1D({
    this.minCutoff = 1.8,
    this.beta = 0.015,
    this.dCutoff = 1.0,
  });

  final double minCutoff;
  final double beta;
  final double dCutoff;

  double? _prevValue;
  double _prevDerivative = 0.0;

  void reset() {
    _prevValue = null;
    _prevDerivative = 0.0;
  }

  double filter(double value, double dtSeconds) {
    if (_prevValue == null) {
      _prevValue = value;
      _prevDerivative = 0.0;
      return value;
    }

    final dt = dtSeconds.clamp(1e-4, 0.25);
    final rawDerivative = (value - _prevValue!) / dt;
    final alphaD = _alpha(dCutoff, dt);
    final smoothedDerivative =
        alphaD * rawDerivative + (1.0 - alphaD) * _prevDerivative;
    _prevDerivative = smoothedDerivative;

    final cutoff = minCutoff + beta * smoothedDerivative.abs();
    final alpha = _alpha(cutoff, dt);
    final filtered = alpha * value + (1.0 - alpha) * _prevValue!;
    _prevValue = filtered;
    return filtered;
  }

  static double _alpha(double cutoff, double dt) {
    final tau = 1.0 / (2.0 * math.pi * cutoff);
    return 1.0 / (1.0 + tau / dt);
  }
}

/// Isotropic 2D One-Euro position filter with jitter-cancelling 2-step speed
/// and curvature-sign-aware cutoff preservation.
///
/// Unlike independent 1D X/Y One-Euro filters (whose per-axis derivative drops
/// to 0 at the top, bottom, and leftmost extrema of tight letters like `C`, `o`,
/// `e`, and `a`, squashing them flat), this filter computes a single isotropic
/// 2D cutoff from the 2-step Euclidean speed (which cancels alternating 1-sample
/// micro-jitter while tracking fast circular arcs with zero rotational vector
/// cancellation) plus a coherent-turn angular-rate boost that activates only
/// when consecutive turns share the same curvature sign.
final class _OneEuroFilter2D {
  _OneEuroFilter2D({
    required this.minCutoff,
    required this.beta,
    required this.curvatureBoostGain,
  });

  static const double _speedCutoff = 6.0;

  final double minCutoff;
  final double beta;
  final double curvatureBoostGain;

  double? _prevFiltX;
  double? _prevFiltY;
  Vec2? _prevRawPos;
  Vec2? _prevPrevRawPos;
  int _prevRawTsMicros = 0;
  int _prevPrevRawTsMicros = 0;
  double _prevTurnCross = 0.0;
  double? _smoothedSpeed;

  void reset() {
    _prevFiltX = null;
    _prevFiltY = null;
    _prevRawPos = null;
    _prevPrevRawPos = null;
    _prevRawTsMicros = 0;
    _prevPrevRawTsMicros = 0;
    _prevTurnCross = 0.0;
    _smoothedSpeed = null;
  }

  ({double x, double y}) filter(
    double x,
    double y,
    double dtSeconds,
    int timestampMicros,
  ) {
    final curRaw = Vec2(x, y);
    if (_prevFiltX == null || _prevFiltY == null || _prevRawPos == null) {
      _prevFiltX = x;
      _prevFiltY = y;
      _prevRawPos = curRaw;
      _prevRawTsMicros = timestampMicros;
      _smoothedSpeed = null;
      return (x: x, y: y);
    }

    final dt = dtSeconds.clamp(1e-4, 0.25);
    final dCurr = curRaw - _prevRawPos!;

    // 2-step Euclidean speed cancels alternating 1-sample micro-jitter while
    // capturing true 2D arc speed without rotational vector cancellation.
    final double rawSpeed;
    var curvatureBoost = 0.0;
    final prevPrev = _prevPrevRawPos;
    if (prevPrev != null) {
      final dt2Micros = timestampMicros - _prevPrevRawTsMicros;
      final dt2 = dt2Micros > 0
          ? (dt2Micros / 1e6).clamp(2e-4, 0.5)
          : (dt * 2.0).clamp(2e-4, 0.5);
      rawSpeed = curRaw.distanceTo(prevPrev) / dt2;

      // Coherent-turn angular-rate boost: active ONLY when consecutive turns
      // share the same curvature sign (smooth arc like 'C'/'a'/'o'/'e'), never
      // on alternating jitter where cross products flip sign every sample.
      final dPrev = _prevRawPos! - prevPrev;
      final prevLenSq = dPrev.lengthSquared;
      final currLenSq = dCurr.lengthSquared;
      if (prevLenSq > 1e-6 && currLenSq > 1e-6) {
        final cross = dPrev.x * dCurr.y - dPrev.y * dCurr.x;
        final cosA = (dPrev.dot(dCurr) / math.sqrt(prevLenSq * currLenSq))
            .clamp(-1.0, 1.0);
        final turnAngle = math.acos(cosA);
        if (_prevTurnCross != 0.0 && cross * _prevTurnCross > 0.0) {
          curvatureBoost = (turnAngle / dt) * curvatureBoostGain;
        }
        _prevTurnCross = cross;
      }
    } else {
      rawSpeed = dCurr.length / dt;
    }

    final double speed;
    if (_smoothedSpeed == null) {
      speed = rawSpeed;
    } else {
      final alphaS = OneEuroFilter1D._alpha(_speedCutoff, dt);
      speed = alphaS * rawSpeed + (1.0 - alphaS) * _smoothedSpeed!;
    }
    _smoothedSpeed = speed;

    final cutoff = minCutoff + beta * speed + curvatureBoost;
    final alpha = OneEuroFilter1D._alpha(cutoff, dt);
    final filtX = alpha * x + (1.0 - alpha) * _prevFiltX!;
    final filtY = alpha * y + (1.0 - alpha) * _prevFiltY!;

    _prevFiltX = filtX;
    _prevFiltY = filtY;
    _prevPrevRawPos = _prevRawPos;
    _prevPrevRawTsMicros = _prevRawTsMicros;
    _prevRawPos = curRaw;
    _prevRawTsMicros = timestampMicros;
    return (x: filtX, y: filtY);
  }
}

/// Real-time input filter for an active stroke.
///
/// Design rules (avoiding double-smoothing, cliff jumps, and small-circle squishing):
/// 1. When `style.streamline <= 0.001` (stabilization slider at 0% — default):
///    **completely bypasses** One-Euro temporal filtering, passing raw tablet
///    `(x, y)` coordinates untouched with a `0.45` logical px distance gate to
///    discard hardware micro-jitter at 0ms lag.
/// 2. When `style.streamline > 0.001`: applies an isotropic 2D One-Euro filter
///    whose `minCutoff` ramps exponentially from `18.0 Hz` down to `1.8 Hz`
///    (and `beta` from `0.12` down to `0.015`) with coherent-curvature cutoff
///    preservation so tight letters like `C`, `e`, `o`, and `a` never squash.
/// 3. Smart pressure resolution: uses real hardware pressure when varying
///    stylus pressure is observed, with velocity-based fallback for mouse/touch.
final class StrokeInputFilter {
  StrokeInputFilter({
    required this.style,
    this.hasHardwarePressure = false,
    this.minDistance = zeroLagMinDistance,
  }) : _bypassPositionFilter = style.streamline <= 0.001,
       _effectiveStreamline = _effectiveStreamlineFor(style),
       _filterPos = _OneEuroFilter2D(
         minCutoff: _minCutoffFor(_effectiveStreamlineFor(style)),
         beta: _betaFor(_effectiveStreamlineFor(style)),
         curvatureBoostGain: _curvatureBoostGainFor(
           _effectiveStreamlineFor(style),
         ),
       ),
       _filterPressure = OneEuroFilter1D(
         minCutoff: _pressureMinCutoffFor(
           style.toolType,
           _effectiveStreamlineFor(style),
         ),
         beta: 0.06,
       );

  /// Logical pixel distance gate used on the zero-lag path (`streamline <= 0.001`)
  /// to discard tablet micro-jitter while preserving dense samples on tight
  /// 8–12 pt handwriting curves (`a, e, o, d, g`).
  static const double zeroLagMinDistance = 0.45;

  final StrokeStyle style;
  final bool hasHardwarePressure;
  final double minDistance;

  final bool _bypassPositionFilter;
  final double _effectiveStreamline;

  final _OneEuroFilter2D _filterPos;
  final OneEuroFilter1D _filterPressure;

  StrokePoint? _lastRaw;
  StrokePoint? _lastAccepted;
  double _emaPressure = 0.5;
  bool _observedVaryingPressure = false;
  double? _initialRawPressure;
  int _sampleCount = 0;

  /// Effective streamline in `[0.0, 0.45]` derived strictly from the user's
  /// stabilization slider (0.0 at 0%, max 0.45 at 100%).
  double get effectiveStreamline => _effectiveStreamline;

  /// Effective One-Euro `minCutoff` (Hz) for diagnostics/testing.
  double get activeMinCutoff => _filterPos.minCutoff;

  /// Raw position of the last accepted pointer sample (unfiltered), used by
  /// `StrokeSession` on `PointerUp` to detect genuine lift-off travel without
  /// re-pushing stationary lift-off events when stabilization lags behind.
  Vec2? get lastRawPosition => _lastRaw?.position;

  static double _effectiveStreamlineFor(StrokeStyle style) {
    final s = style.streamline.clamp(0.0, 1.0);
    if (s <= 0.001) return 0.0;
    return (s * 0.45).clamp(0.0, 0.45);
  }

  static double _minCutoffFor(double effectiveStreamline) {
    // effectiveStreamline is in 0.0..0.45.
    // Smooth exponential ramp from 18.0 Hz (near 0%, ultra-crisp, zero 'C'
    // deformation) down to 1.8 Hz (100%, full calligraphic stabilization).
    final t = (effectiveStreamline / 0.45).clamp(0.0, 1.0);
    return 18.0 * math.pow(0.1, t).toDouble();
  }

  static double _betaFor(double effectiveStreamline) {
    // High beta at low streamline keeps tight curves and fast scribbles glued
    // to the nib, tapering smoothly to 0.015 at 100% stabilization.
    final t = (effectiveStreamline / 0.45).clamp(0.0, 1.0);
    return 0.12 * math.pow(0.125, t).toDouble();
  }

  static double _curvatureBoostGainFor(double effectiveStreamline) {
    // Scales coherent-turn angular-rate cutoff preservation smoothly across
    // the stabilization range so tight curved letters ('C', 'a', 'e', 'o') keep
    // their true height/width even at moderate-to-high stabilization.
    final t = (effectiveStreamline / 0.45).clamp(0.0, 1.0);
    return 0.65 * (1.0 - 0.35 * t);
  }

  static double _pressureMinCutoffFor(
    InkToolType toolType,
    double effectiveStreamline,
  ) {
    final t = (effectiveStreamline / 0.45).clamp(0.0, 1.0);
    final highEnd = toolType == InkToolType.brushPen ? 2.8 : 4.4;
    return 12.0 + (highEnd - 12.0) * t;
  }

  void reset() {
    _filterPos.reset();
    _filterPressure.reset();
    _lastRaw = null;
    _lastAccepted = null;
    _emaPressure = 0.5;
    _observedVaryingPressure = false;
    _initialRawPressure = null;
    _sampleCount = 0;
  }

  /// Processes a raw sampled [point]. Returns `null` if the sample is closer
  /// than the active distance gate to the previous accepted raw sample.
  StrokePoint? push(StrokePoint point, {bool forceAccept = false}) {
    _sampleCount++;
    if (_lastAccepted == null) {
      _initialRawPressure = point.pressure;
      final initialPressure = _resolvePressure(
        rawPressure: point.pressure,
        velocity: 0.0,
        dtSeconds: 1 / 120,
      );
      _emaPressure = initialPressure;
      _filterPos.filter(point.x, point.y, 1 / 120, point.timestampMicros);
      _filterPressure.filter(initialPressure, 1 / 120);
      final accepted = point.copyWith(pressure: initialPressure);
      _lastRaw = point;
      _lastAccepted = accepted;
      return accepted;
    }

    final prevRaw = _lastRaw!;
    final prevAccepted = _lastAccepted!;

    // At 0% stabilization enforce the calibrated 0.45 logical px spatial gate
    // to discard sub-pixel tablet jitter while preserving small-letter detail;
    // otherwise honor minDistance in raw coordinate space so sharp reversals
    // (e.g. cursive 'a' cusp) never drop samples when crossing a lagged nib.
    final activeMinDist = minDistance <= 0.0
        ? 0.0
        : (_bypassPositionFilter ? zeroLagMinDistance : minDistance);
    if (!forceAccept &&
        activeMinDist > 0.0 &&
        point.position.distanceSquaredTo(prevRaw.position) <
            activeMinDist * activeMinDist) {
      return null;
    }

    final dtMicros = point.timestampMicros - prevRaw.timestampMicros;
    final dtSeconds = dtMicros > 0
        ? (dtMicros / 1e6).clamp(1 / 1000, 0.25)
        : 1 / 120;

    if (_initialRawPressure != null &&
        (point.pressure - _initialRawPressure!).abs() > 0.008) {
      _observedVaryingPressure = true;
    }

    final double outX;
    final double outY;
    if (_bypassPositionFilter) {
      // Zero stabilization: pass exact raw tablet coordinates untouched.
      outX = point.x;
      outY = point.y;
    } else {
      // Single-stage isotropic 2D One-Euro stabilization (never bypassed on
      // forceAccept/pen-up, eliminating curve snap/shift and 'C' flattening).
      final filtered = _filterPos.filter(
        point.x,
        point.y,
        dtSeconds,
        point.timestampMicros,
      );
      outX = filtered.x;
      outY = filtered.y;
    }

    final distance = Vec2(outX, outY).distanceTo(prevAccepted.position);
    final velocity = distance / dtSeconds;

    final resolvedPressure = _resolvePressure(
      rawPressure: point.pressure,
      velocity: velocity,
      dtSeconds: dtSeconds,
    );
    final filteredPressure = _bypassPositionFilter
        ? resolvedPressure.clamp(0.05, 1.0)
        : _filterPressure.filter(resolvedPressure, dtSeconds).clamp(0.05, 1.0);

    final accepted = StrokePoint(
      x: outX,
      y: outY,
      pressure: filteredPressure,
      tiltX: point.tiltX,
      tiltY: point.tiltY,
      timestampMicros: point.timestampMicros,
    );

    _lastRaw = point;
    _lastAccepted = accepted;
    return accepted;
  }

  double _resolvePressure({
    required double rawPressure,
    required double velocity,
    required double dtSeconds,
  }) {
    if (style.isHighlighter) return 0.5;

    if (hasHardwarePressure) {
      // Always trust hardware stylus pressure (never fall back to velocity
      // simulation mid-stroke). Guard only against spurious zero-pressure
      // lift-off packets by holding the previous valid hardware pressure.
      if (rawPressure <= 0.0 && _sampleCount > 1) {
        return _emaPressure.clamp(0.05, 1.0);
      }
      final p = rawPressure.clamp(0.05, 1.0);
      _emaPressure = p;
      return p;
    }

    if (_observedVaryingPressure) {
      final p = rawPressure.clamp(0.05, 1.0);
      _emaPressure = p;
      return p;
    }

    if (!style.simulatePressure) {
      return 0.5;
    }

    const maxVelocity = 1500.0;
    final sp = (velocity / maxVelocity).clamp(0.0, 1.0);
    final rp = (1.0 - sp * 0.82).clamp(0.14, 0.92);
    final rate = (0.14 + sp * 0.28).clamp(0.10, 0.48);
    final dtFactor = (dtSeconds * 60.0).clamp(0.25, 2.0);
    _emaPressure = (_emaPressure + (rp - _emaPressure) * (rate * dtFactor))
        .clamp(0.12, 0.94);
    return _emaPressure;
  }
}
