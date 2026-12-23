// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
// Pure-Dart stylus gesture policies, palm-cooldown tracking, and multi-finger
// tap recognition for the editor (zero Flutter UI dependencies).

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
/// three-finger tap (redo) gestures with bounded displacement and duration.
final class MultiFingerTapRecognizer {
  MultiFingerTapRecognizer({
    this.maxMovementPx = 14.0,
    this.maxDurationMs = 300,
  });

  /// Maximum allowed pointer travel from its initial touch-down position.
  final double maxMovementPx;

  /// Maximum allowed gesture duration from first touch-down to final lift.
  final int maxDurationMs;

  final Map<int, ({double dx, double dy})> _startPositions =
      <int, ({double dx, double dy})>{};
  int? _gestureStartMicros;
  int _maxPointers = 0;
  bool _invalidated = false;

  /// Number of currently active touch pointers tracked by this gesture.
  int get activePointerCount => _startPositions.length;

  /// Peak concurrent pointer count observed in the current gesture.
  int get maxPointers => _maxPointers;

  /// Whether the current gesture has already been disqualified from firing.
  bool get isInvalidated => _invalidated;

  /// Registers a touch-down event for [pointerId] at ([dx], [dy]) and [nowMicros].
  void onTouchDown(int pointerId, double dx, double dy, int nowMicros) {
    if (_startPositions.isEmpty) {
      _gestureStartMicros = nowMicros;
      _maxPointers = 0;
      _invalidated = false;
    } else if ((nowMicros - _gestureStartMicros!) > maxDurationMs * 1000) {
      _invalidated = true;
    }

    _startPositions[pointerId] = (dx: dx, dy: dy);
    if (_startPositions.length > _maxPointers) {
      _maxPointers = _startPositions.length;
    }
    if (_maxPointers > 3) {
      _invalidated = true;
    }
  }

  /// Updates an active touch pointer and invalidates the gesture if duration or
  /// movement thresholds are exceeded.
  void onTouchMove(int pointerId, double dx, double dy, int nowMicros) {
    final start = _startPositions[pointerId];
    if (start == null) return;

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
    }
  }

  /// Releases [pointerId] and returns a [MultiFingerTapResult] once all active
  /// pointers lift cleanly within duration and movement bounds.
  MultiFingerTapResult? onTouchUp(
    int pointerId,
    double dx,
    double dy,
    int nowMicros,
  ) {
    final start = _startPositions.remove(pointerId);
    if (start == null) return null;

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
      }
    }

    if (activePointerCount > 0) {
      return null;
    }

    final MultiFingerTapResult? result;
    if (!_invalidated && _maxPointers == 2) {
      result = MultiFingerTapResult.undo;
    } else if (!_invalidated && _maxPointers == 3) {
      result = MultiFingerTapResult.redo;
    } else {
      result = null;
    }
    reset();
    return result;
  }

  /// Cancels [pointerId], invalidating the current gesture and resetting when no
  /// active pointers remain.
  void onTouchCancel(int pointerId) {
    _startPositions.remove(pointerId);
    _invalidated = true;
    if (_startPositions.isEmpty) {
      reset();
    }
  }

  /// Invalidates the current gesture (e.g. when a stylus or pan takes over).
  void invalidate() {
    _invalidated = true;
    if (_startPositions.isEmpty) {
      reset();
    }
  }

  /// Resets all tracked gesture state.
  void reset() {
    _startPositions.clear();
    _gestureStartMicros = null;
    _maxPointers = 0;
    _invalidated = false;
  }
}
