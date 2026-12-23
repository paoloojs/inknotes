// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Owns interruptible [FrictionSimulation] fling physics, smooth camera
/// recenter/fit-to-content interpolation, and the underlying [Ticker]
/// lifecycles for viewport camera motion.
///
/// Works deterministically without a [TickerProvider] (for unit tests) by
/// advancing frames via [stepFlingAt] and [stepRecenterAt].
final class ViewportMotionDriver {
  ViewportMotionDriver({
    this._vsync,
    required this._isDisposed,
    required this._readPanOffset,
    required this._readScale,
    required this._clampPan,
    required this._onMotionStateChanged,
    required this._onFlingFrame,
    required this._onRecenterFrame,
    required this._onRecenterCompleted,
  });

  static const Duration backToPageAnimationDuration = Duration(
    milliseconds: 280,
  );

  /// Touch fling tuning constants.
  static const double minFlingVelocity = 120.0;
  static const double maxFlingVelocity = 4500.0;
  static const double flingDrag = 0.038;
  static const Tolerance flingTolerance = Tolerance(
    distance: 0.5,
    velocity: 18.0,
  );

  final TickerProvider? _vsync;
  final bool Function() _isDisposed;
  final Offset Function() _readPanOffset;
  final double Function() _readScale;
  final Offset Function(Offset raw) _clampPan;
  final VoidCallback _onMotionStateChanged;
  final ValueChanged<Offset> _onFlingFrame;
  final void Function(
    Offset nextOffset,
    double nextScale, {
    required bool scaleChanged,
  })
  _onRecenterFrame;
  final VoidCallback _onRecenterCompleted;

  // Active fling inertia state.
  Ticker? _flingTicker;
  FrictionSimulation? _flingSim;
  Offset _flingStartOffset = Offset.zero;
  Offset _flingDirection = Offset.zero;

  // Active "Back to page" / "Fit to content" smooth camera animation state.
  Ticker? _recenterTicker;
  bool _isAnimatingToPage = false;
  Offset _recenterStartOffset = Offset.zero;
  Offset _recenterTargetOffset = Offset.zero;
  double _recenterStartScale = 1.0;
  double _recenterTargetScale = 1.0;
  Duration _recenterDuration = backToPageAnimationDuration;
  Curve _recenterCurve = Curves.easeOutCubic;

  bool get hasVsync => _vsync != null;
  bool get isFlinging => _flingSim != null;
  bool get isAnimatingToPage => _isAnimatingToPage;

  /// Starts a smooth camera animation from ([startOffset], [startScale]) to
  /// ([targetOffset], [targetScale]) over [duration] with [curve].
  void startRecenter({
    required Offset startOffset,
    required Offset targetOffset,
    required double startScale,
    required double targetScale,
    required Duration duration,
    required Curve curve,
  }) {
    _recenterStartOffset = startOffset;
    _recenterTargetOffset = targetOffset;
    _recenterStartScale = startScale;
    _recenterTargetScale = targetScale;
    _recenterDuration = duration;
    _recenterCurve = curve;
    _isAnimatingToPage = true;
    _onMotionStateChanged();

    final vsync = _vsync;
    if (vsync != null) {
      _recenterTicker ??= vsync.createTicker(_onRecenterTick);
      _recenterTicker!.start();
    }
  }

  /// Advances an active recenter/fit animation to [elapsed].
  /// Returns `true` while still animating, `false` once finished.
  bool stepRecenterAt(Duration elapsed) {
    if (!_isAnimatingToPage) return false;
    final totalUs = _recenterDuration.inMicroseconds;
    final rawT = totalUs <= 0
        ? 1.0
        : (elapsed.inMicroseconds / totalUs).clamp(0.0, 1.0);
    final curvedT = _recenterCurve.transform(rawT);
    final nextOffset = Offset.lerp(
      _recenterStartOffset,
      _recenterTargetOffset,
      curvedT,
    )!;
    final nextScale =
        _recenterStartScale +
        (_recenterTargetScale - _recenterStartScale) * curvedT;
    final offsetChanged =
        (nextOffset - _readPanOffset()).distanceSquared > 1e-6;
    final scaleChanged = (nextScale - _readScale()).abs() > 1e-6;

    if (offsetChanged || scaleChanged) {
      _onRecenterFrame(nextOffset, nextScale, scaleChanged: scaleChanged);
    }

    if (rawT >= 1.0) {
      stopRecenterAnimation();
      _onRecenterCompleted();
      return false;
    }
    return true;
  }

  /// Immediately halts any active "Back to page" or "Fit to content" animation.
  void stopRecenterAnimation() {
    _isAnimatingToPage = false;
    if (_recenterTicker?.isActive ?? false) {
      _recenterTicker!.stop();
    }
    _onMotionStateChanged();
  }

  /// Starts a smooth natural-inertia fling using [FrictionSimulation].
  /// Returns `false` if [pixelsPerSecond] is non-finite or below
  /// [minFlingVelocity].
  bool startFling(Offset pixelsPerSecond) {
    stopFling();
    final rawSpeed = pixelsPerSecond.distance;
    if (!rawSpeed.isFinite || rawSpeed < minFlingVelocity) return false;

    final speed = math.min(rawSpeed, maxFlingVelocity);
    _flingDirection = pixelsPerSecond / rawSpeed;
    _flingStartOffset = _readPanOffset();
    _flingSim = FrictionSimulation(
      flingDrag,
      0.0,
      speed,
      tolerance: flingTolerance,
    );
    _onMotionStateChanged();

    final vsync = _vsync;
    if (vsync != null) {
      _flingTicker ??= vsync.createTicker(_onFlingTick);
      _flingTicker!.start();
    }
    return true;
  }

  /// Advances an active fling simulation to [elapsedSeconds].
  /// Returns `true` while the fling remains active, `false` once settled.
  bool stepFlingAt(double elapsedSeconds) {
    final sim = _flingSim;
    if (sim == null) return false;

    final distance = sim.x(elapsedSeconds);
    final rawNext = _flingStartOffset + _flingDirection * distance;
    final clamped = _clampPan(rawNext);

    final prevOffset = _readPanOffset();
    final hitBounds =
        (clamped - rawNext).distanceSquared > 0.25 &&
        (clamped - prevOffset).distanceSquared < 0.01;

    if ((clamped - prevOffset).distanceSquared > 1e-6) {
      _onFlingFrame(clamped);
    }

    if (sim.isDone(elapsedSeconds) || hitBounds) {
      stopFling();
      return false;
    }
    return true;
  }

  /// Immediately halts any active fling or recenter camera animation.
  void stopFling() {
    _flingSim = null;
    if (_flingTicker?.isActive ?? false) {
      _flingTicker!.stop();
    }
    stopRecenterAnimation();
    _onMotionStateChanged();
  }

  void _onFlingTick(Duration elapsed) {
    if (_isDisposed()) {
      stopFling();
      return;
    }
    stepFlingAt(elapsed.inMicroseconds / Duration.microsecondsPerSecond);
  }

  void _onRecenterTick(Duration elapsed) {
    if (_isDisposed()) {
      stopRecenterAnimation();
      return;
    }
    stepRecenterAt(elapsed);
  }

  /// Stops active animations and disposes any allocated [Ticker] instances.
  void dispose() {
    stopFling();
    _flingTicker?.dispose();
    _flingTicker = null;
    _recenterTicker?.dispose();
    _recenterTicker = null;
  }
}
