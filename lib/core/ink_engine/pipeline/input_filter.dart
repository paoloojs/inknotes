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

/// Real-time input filter for an active stroke.
///
/// Design rules (avoiding double-smoothing, cliff jumps, and small-circle squishing):
/// 1. When `style.streamline <= 0.001` (stabilization slider at 0% — default):
///    **completely bypasses** One-Euro temporal filtering, passing raw tablet
///    `(x, y)` coordinates untouched with a `1.0` logical px distance gate to
///    discard hardware micro-jitter at 0ms lag.
/// 2. When `style.streamline > 0.001`: smoothly ramps `minCutoff` exponentially
///    from `18.0 Hz` down to `1.8 Hz` (and `beta` from `0.12` down to `0.015`)
///    so low stabilization values (`5%–20%`) never introduce a cliff or deform
///    tight letters like `C`, `e`, or `o`.
/// 3. Smart pressure resolution: uses real hardware pressure when varying
///    stylus pressure is observed, with velocity-based fallback for mouse/touch.
final class StrokeInputFilter {
  StrokeInputFilter({
    required this.style,
    this.hasHardwarePressure = false,
    this.minDistance = 0.5,
  })  : _bypassPositionFilter = style.streamline <= 0.001,
        _effectiveStreamline = _effectiveStreamlineFor(style),
        _filterX = OneEuroFilter1D(
          minCutoff: _minCutoffFor(_effectiveStreamlineFor(style)),
          beta: _betaFor(_effectiveStreamlineFor(style)),
        ),
        _filterY = OneEuroFilter1D(
          minCutoff: _minCutoffFor(_effectiveStreamlineFor(style)),
          beta: _betaFor(_effectiveStreamlineFor(style)),
        ),
        _filterPressure = OneEuroFilter1D(
          minCutoff: _pressureMinCutoffFor(
            style.toolType,
            _effectiveStreamlineFor(style),
          ),
          beta: 0.06,
        );

  /// Logical pixel distance gate used on the zero-lag path (`streamline <= 0.001`)
  /// to discard tablet micro-jitter without introducing any temporal lag.
  static const double zeroLagMinDistance = 1.0;

  final StrokeStyle style;
  final bool hasHardwarePressure;
  final double minDistance;

  final bool _bypassPositionFilter;
  final double _effectiveStreamline;

  final OneEuroFilter1D _filterX;
  final OneEuroFilter1D _filterY;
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
  double get activeMinCutoff => _filterX.minCutoff;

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

  static double _pressureMinCutoffFor(
    InkToolType toolType,
    double effectiveStreamline,
  ) {
    final t = (effectiveStreamline / 0.45).clamp(0.0, 1.0);
    final highEnd = toolType == InkToolType.brushPen ? 2.8 : 4.4;
    return 12.0 + (highEnd - 12.0) * t;
  }

  void reset() {
    _filterX.reset();
    _filterY.reset();
    _filterPressure.reset();
    _lastRaw = null;
    _lastAccepted = null;
    _emaPressure = 0.5;
    _observedVaryingPressure = false;
    _initialRawPressure = null;
    _sampleCount = 0;
  }

  /// Processes a raw sampled [point]. Returns `null` if the sample is closer
  /// than the active distance gate to the previous accepted point.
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
      _filterX.filter(point.x, 1 / 120);
      _filterY.filter(point.y, 1 / 120);
      _filterPressure.filter(initialPressure, 1 / 120);
      final accepted = point.copyWith(pressure: initialPressure);
      _lastRaw = point;
      _lastAccepted = accepted;
      return accepted;
    }

    final prevRaw = _lastRaw!;
    final prevAccepted = _lastAccepted!;

    // At 0% stabilization enforce a 1.0 logical px spatial distance gate to
    // discard hardware tablet micro-jitter at zero temporal lag; otherwise honor
    // minDistance (<= 0.5 px).
    final activeMinDist = minDistance <= 0.0
        ? 0.0
        : (_bypassPositionFilter
            ? math.max(minDistance, zeroLagMinDistance)
            : minDistance);
    if (!forceAccept &&
        activeMinDist > 0.0 &&
        point.position.distanceSquaredTo(prevAccepted.position) <
            activeMinDist * activeMinDist) {
      return null;
    }

    final dtMicros = point.timestampMicros - prevRaw.timestampMicros;
    final dtSeconds =
        dtMicros > 0 ? (dtMicros / 1e6).clamp(1 / 1000, 0.25) : 1 / 120;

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
      // Single-stage One-Euro stabilization (no second trailing lerp drag and
      // never bypassed on forceAccept/pen-up, eliminating curve snap/shift).
      outX = _filterX.filter(point.x, dtSeconds);
      outY = _filterY.filter(point.y, dtSeconds);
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

    final trustHardware = _observedVaryingPressure ||
        (hasHardwarePressure && _sampleCount <= 4);
    if (trustHardware) {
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
