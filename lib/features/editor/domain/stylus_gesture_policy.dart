// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
// Pure-Dart stylus gesture policies, palm-cooldown tracking, and multi-finger
// tap recognition for the editor (zero Flutter UI dependencies).

import 'dart:math' as math;

/// Default post-stylus palm-rejection cooldown window in milliseconds.
const int kDefaultPalmCooldownMs = 1100;

/// Minimum configurable palm-rejection cooldown window in milliseconds (`0` = off).
const int kMinPalmCooldownMs = 0;

/// Maximum configurable palm-rejection cooldown window in milliseconds.
const int kMaxPalmCooldownMs = 1500;

/// Configurable action triggered while holding a stylus barrel/side button.
enum StylusSideButtonAction {
  none,
  eraser,
  lasso;

  static StylusSideButtonAction fromStorageName(String? value) {
    if (value == null) return StylusSideButtonAction.eraser;
    for (final action in StylusSideButtonAction.values) {
      if (action.name == value) return action;
    }
    return StylusSideButtonAction.eraser;
  }
}

/// Tracks recent stylus activity timestamps to suppress accidental palm touches
/// during a configurable post-stylus cooldown window.
final class StylusPalmCooldownTracker {
  StylusPalmCooldownTracker();

  int? _lastStylusMicros;

  /// Timestamp (in microseconds) of the most recent recorded stylus activity.
  int? get lastStylusMicros => _lastStylusMicros;

  /// Records stylus activity at [nowMicros] if monotonic with the previous event.
  void recordStylusActivity(int nowMicros) {
    final prev = _lastStylusMicros;
    if (prev == null || nowMicros >= prev) {
      _lastStylusMicros = nowMicros;
    }
  }

  /// Returns `true` when touch input at [nowMicros] falls within [cooldownMs]
  /// after the last recorded stylus activity.
  bool shouldSuppressTouch(int nowMicros, {required int cooldownMs}) {
    if (cooldownMs <= 0) return false;
    final last = _lastStylusMicros;
    if (last == null) return false;
    final delta = nowMicros - last;
    return delta >= 0 && delta < cooldownMs * 1000;
  }

  /// Clears any recorded stylus activity timestamp.
  void reset() {
    _lastStylusMicros = null;
  }
}

/// Discrete editor command recognized by [MultiFingerTapRecognizer].
enum MultiFingerTapResult { undo, redo }

/// Pure-Dart state machine recognizing quick two-finger tap (undo) and
/// three-finger tap (redo) gestures with bounded displacement, pinch-span
/// stability, centroid stability, arrival spread, and session-wide lockout
/// after viewport navigation or interruptions.
final class MultiFingerTapRecognizer {
  MultiFingerTapRecognizer({
    this.maxMovementPx = 14.0,
    this.maxDurationMs = 300,
    this.maxPinchSpanDeltaPx = 6.0,
    this.maxCentroidMovementPx = 10.0,
    this.maxArrivalSpreadMs = defaultMaxArrivalSpreadMs,
  });

  /// Maximum time between the 1st finger down and subsequent fingers joining
  /// for a simultaneous multi-finger tap.
  static const int defaultMaxArrivalSpreadMs = 160;

  /// Maximum allowed pointer travel from its initial touch-down position.
  final double maxMovementPx;

  /// Maximum allowed gesture duration from first touch-down to final lift.
  final int maxDurationMs;

  /// Maximum allowed change in inter-finger span before disqualifying as pinch.
  final double maxPinchSpanDeltaPx;

  /// Maximum allowed shift of the multi-finger midpoint before disqualifying
  /// as a 2-finger pan.
  final double maxCentroidMovementPx;

  /// Maximum allowed arrival spread between first and last finger down.
  final int maxArrivalSpreadMs;

  final Map<int, ({double dx, double dy})> _startPositions =
      <int, ({double dx, double dy})>{};
  final Map<int, ({double dx, double dy})> _currentPositions =
      <int, ({double dx, double dy})>{};
  int? _gestureStartMicros;
  int _maxPointers = 0;
  bool _invalidated = false;
  bool _lockedOutUntilIdle = false;
  int? _pairPointerA;
  int? _pairPointerB;
  double? _initialSpanPx;
  ({double dx, double dy})? _initialCentroid;

  /// Number of currently active touch pointers tracked by this gesture.
  int get activePointerCount => _startPositions.length;

  /// Peak concurrent pointer count observed in the current gesture.
  int get maxPointers => _maxPointers;

  /// Whether the current gesture has already been disqualified from firing.
  bool get isInvalidated => _invalidated || _lockedOutUntilIdle;

  /// Registers a touch-down event for [pointerId] at ([dx], [dy]) and [nowMicros].
  void onTouchDown(int pointerId, double dx, double dy, int nowMicros) {
    if (_startPositions.isEmpty) {
      _gestureStartMicros = nowMicros;
      _maxPointers = 0;
      _invalidated = _lockedOutUntilIdle;
      _pairPointerA = null;
      _pairPointerB = null;
      _initialSpanPx = null;
      _initialCentroid = null;
    } else {
      final elapsed = nowMicros - _gestureStartMicros!;
      if (elapsed < 0 ||
          elapsed > maxDurationMs * 1000 ||
          elapsed > maxArrivalSpreadMs * 1000) {
        _invalidated = true;
      }
    }

    _startPositions[pointerId] = (dx: dx, dy: dy);
    _currentPositions[pointerId] = (dx: dx, dy: dy);
    if (_startPositions.length > _maxPointers) {
      _maxPointers = _startPositions.length;
    }
    if (_maxPointers > 3) {
      _invalidated = true;
    }

    if (_pairPointerA == null && _startPositions.length >= 2) {
      final keys = _startPositions.keys.toList(growable: false);
      _pairPointerA = keys[0];
      _pairPointerB = keys[1];
      final a = _currentPositions[_pairPointerA!]!;
      final b = _currentPositions[_pairPointerB!]!;
      _initialSpanPx = _distance(a, b);
      _initialCentroid = (dx: (a.dx + b.dx) * 0.5, dy: (a.dy + b.dy) * 0.5);
    }
  }

  /// Updates an active touch pointer and invalidates the gesture if duration,
  /// per-finger travel, pinch span delta, or centroid travel exceed bounds.
  void onTouchMove(int pointerId, double dx, double dy, int nowMicros) {
    final start = _startPositions[pointerId];
    if (start == null) return;
    _currentPositions[pointerId] = (dx: dx, dy: dy);

    final startMicros = _gestureStartMicros;
    if (startMicros != null &&
        (nowMicros - startMicros) > maxDurationMs * 1000) {
      _invalidated = true;
      return;
    }

    final diffX = dx - start.dx;
    final diffY = dy - start.dy;
    if ((diffX * diffX + diffY * diffY) > maxMovementPx * maxMovementPx) {
      _invalidated = true;
      return;
    }

    _checkMultiFingerGeometry();
  }

  /// Releases [pointerId] and returns a [MultiFingerTapResult] once all active
  /// pointers lift cleanly within duration, movement, and pinch bounds.
  MultiFingerTapResult? onTouchUp(
    int pointerId,
    double dx,
    double dy,
    int nowMicros,
  ) {
    final start = _startPositions[pointerId];
    if (start == null) return null;
    _currentPositions[pointerId] = (dx: dx, dy: dy);

    final startMicros = _gestureStartMicros;
    if (startMicros == null ||
        nowMicros < startMicros ||
        (nowMicros - startMicros) > maxDurationMs * 1000) {
      _invalidated = true;
    } else {
      final diffX = dx - start.dx;
      final diffY = dy - start.dy;
      if ((diffX * diffX + diffY * diffY) > maxMovementPx * maxMovementPx) {
        _invalidated = true;
      } else {
        _checkMultiFingerGeometry();
      }
    }

    _startPositions.remove(pointerId);
    _currentPositions.remove(pointerId);

    if (activePointerCount > 0) {
      return null;
    }

    final MultiFingerTapResult? result;
    if (!_invalidated && !_lockedOutUntilIdle && _maxPointers == 2) {
      result = MultiFingerTapResult.undo;
    } else if (!_invalidated && !_lockedOutUntilIdle && _maxPointers == 3) {
      result = MultiFingerTapResult.redo;
    } else {
      result = null;
    }
    _clearGestureFields();
    return result;
  }

  /// Cancels [pointerId], invalidating the current gesture and resetting when no
  /// active pointers remain.
  void onTouchCancel(int pointerId) {
    _startPositions.remove(pointerId);
    _currentPositions.remove(pointerId);
    _invalidated = true;
    if (_startPositions.isEmpty) {
      _clearGestureFields();
    }
  }

  /// Invalidates the current gesture (e.g. when a stylus or pan takes over).
  void invalidate() {
    _invalidated = true;
    if (_startPositions.isEmpty) {
      _clearGestureFields();
    }
  }

  /// Permanently invalidates tap recognition for the remainder of the current
  /// touch session (after any viewport zoom/pan, held-pointer pinch promotion,
  /// stylus preemption, or cancellation) until [onAllTouchesReleased] confirms
  /// `activeTouchCount == 0`.
  void invalidateForNavigation() {
    _invalidated = true;
    _lockedOutUntilIdle = true;
    if (_startPositions.isEmpty) {
      _clearGestureFields();
    }
  }

  /// Clears the session lockout once every touch pointer across navigation,
  /// cooldown hold, and tap tracking has physically lifted.
  void onAllTouchesReleased() {
    if (_startPositions.isEmpty) {
      _lockedOutUntilIdle = false;
      _clearGestureFields();
    }
  }

  /// Resets all tracked gesture state.
  void reset() {
    _lockedOutUntilIdle = false;
    _clearGestureFields();
  }

  void _clearGestureFields() {
    _startPositions.clear();
    _currentPositions.clear();
    _gestureStartMicros = null;
    _maxPointers = 0;
    _invalidated = false;
    _pairPointerA = null;
    _pairPointerB = null;
    _initialSpanPx = null;
    _initialCentroid = null;
  }

  void _checkMultiFingerGeometry() {
    final pA = _pairPointerA;
    final pB = _pairPointerB;
    final initSpan = _initialSpanPx;
    final initCentroid = _initialCentroid;
    if (pA == null || pB == null || initSpan == null || initCentroid == null) {
      return;
    }
    final a = _currentPositions[pA];
    final b = _currentPositions[pB];
    if (a == null || b == null) return;

    final span = _distance(a, b);
    if ((span - initSpan).abs() > maxPinchSpanDeltaPx) {
      _invalidated = true;
      return;
    }

    final cx = (a.dx + b.dx) * 0.5 - initCentroid.dx;
    final cy = (a.dy + b.dy) * 0.5 - initCentroid.dy;
    if ((cx * cx + cy * cy) > maxCentroidMovementPx * maxCentroidMovementPx) {
      _invalidated = true;
    }
  }

  static double _distance(
    ({double dx, double dy}) a,
    ({double dx, double dy}) b,
  ) {
    final dx = a.dx - b.dx;
    final dy = a.dy - b.dy;
    return math.sqrt(dx * dx + dy * dy);
  }
}
