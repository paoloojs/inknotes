// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';

import '../../domain/stylus_gesture_policy.dart';

/// Arbitration decision for an incoming touch-down pointer event.
enum TouchDownDecision {
  /// Suppress completely (active stylus lock or post-stylus palm cooldown).
  suppressAsPalm,

  /// Reject for drawing and route to viewport pan/pinch navigation.
  routeToNavigation,

  /// Allow touch pointer to participate in drawing / tool gestures.
  allowDrawing,
}

/// Shared palm-rejection and stylus-priority state machine consumed by both
/// [InputRouter] and [TwoPageSpreadInputRouter].
///
/// Tracks the active stylus lock (`isStylusDown`) and post-stylus palm
/// cooldown window (`StylusPalmCooldownTracker`), providing deterministic
/// arbitration rules for touch suppression, multi-touch preemption, stylus
/// preemption, and touch fling gating without any Flutter widget dependencies.
final class PalmRejectionArbiter {
  PalmRejectionArbiter({StylusPalmCooldownTracker? cooldownTracker})
    : cooldownTracker = cooldownTracker ?? StylusPalmCooldownTracker();

  /// Underlying monotonic timestamp tracker for post-stylus palm cooldowns.
  final StylusPalmCooldownTracker cooldownTracker;

  bool _stylusDown = false;

  /// Whether a stylus pointer is currently locked onto a page gesture.
  bool get isStylusDown => _stylusDown;

  /// Whether touch navigation (pan/pinch) must be suppressed because a stylus
  /// gesture is currently active.
  bool get shouldSuppressTouchNavigation => _stylusDown;

  /// Returns `true` for stylus and inverted-stylus (tail eraser) devices.
  static bool isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  /// Returns [value] when finite, or [fallback] when `NaN` / `Infinity`.
  static double sanitizeFinite(double value, [double fallback = 0.0]) =>
      value.isFinite ? value : fallback;

  /// Normalizes pointer pressure into `[0.05, 1.0]`, defaulting to `0.5`.
  static double normalizePressure(PointerEvent event) {
    final minP = event.pressureMin;
    final maxP = event.pressureMax;
    final p = event.pressure;
    if (minP.isFinite &&
        maxP.isFinite &&
        p.isFinite &&
        maxP > minP &&
        p > 0.0) {
      return ((p - minP) / (maxP - minP)).clamp(0.05, 1.0);
    }
    return 0.5;
  }

  /// Returns `true` if [event] originates from a pressure-capable stylus.
  static bool hasHardwarePressure(PointerEvent event) {
    if (isStylusKind(event.kind)) {
      return event.pressureMin.isFinite &&
          event.pressureMax.isFinite &&
          event.pressureMax > event.pressureMin;
    }
    return false;
  }

  /// Records stylus activity at [nowMicros] (down, move, up, cancel, or hover)
  /// to refresh the post-stylus palm-rejection cooldown window.
  void recordStylusActivity(int nowMicros) {
    cooldownTracker.recordStylusActivity(nowMicros);
  }

  /// Engages the active stylus lock when a stylus begins a page gesture.
  void engageStylusLock() {
    _stylusDown = true;
  }

  /// Releases the active stylus lock when a stylus pointer lifts or cancels.
  void releaseStylusLock() {
    _stylusDown = false;
  }

  /// Returns `true` when an incoming touch-down at [nowMicros] must be
  /// suppressed as a palm contact (active stylus lock or within
  /// [palmCooldownMs] of the last stylus activity).
  bool shouldSuppressTouchDown(int nowMicros, {required int palmCooldownMs}) {
    return _stylusDown ||
        cooldownTracker.shouldSuppressTouch(
          nowMicros,
          cooldownMs: palmCooldownMs,
        );
  }

  /// Classifies a touch-down event according to active stylus lock, cooldown
  /// window, and the user's [rejectTouchForDrawing] preference.
  TouchDownDecision classifyTouchDown({
    required int nowMicros,
    required int palmCooldownMs,
    required bool rejectTouchForDrawing,
  }) {
    if (shouldSuppressTouchDown(nowMicros, palmCooldownMs: palmCooldownMs)) {
      return TouchDownDecision.suppressAsPalm;
    }
    if (rejectTouchForDrawing) {
      return TouchDownDecision.routeToNavigation;
    }
    return TouchDownDecision.allowDrawing;
  }

  /// Returns `true` when an incoming stylus pointer should preempt a stale
  /// previous active pointer (e.g. rapid Windows Ink re-contact).
  bool shouldPreemptActivePointer({
    required int? activePointerId,
    required int incomingStylusPointerId,
  }) {
    return activePointerId != null &&
        activePointerId != incomingStylusPointerId;
  }

  /// Returns `true` when a second (or subsequent) simultaneous touch contact
  /// should cancel an active single-finger touch stroke in favor of pan/pinch.
  bool shouldCancelDrawingForMultiTouch(int activeTouchPointerCount) {
    return activeTouchPointerCount >= 2;
  }

  /// Returns `true` when an active stylus lock or multi-touch contact should
  /// cancel a pending tap-to-spawn object gesture.
  bool shouldCancelPendingSpawnOnTouch(int activeTouchPointerCount) {
    return _stylusDown || activeTouchPointerCount >= 2;
  }

  /// Returns `true` when releasing a touch pointer is eligible to start
  /// inertial fling scrolling.
  bool canStartTouchFling({
    required bool wasTouchPan,
    required int remainingTouchCount,
  }) {
    return wasTouchPan && remainingTouchCount == 0 && !_stylusDown;
  }

  /// Clears only the recorded stylus cooldown timestamp without altering
  /// [isStylusDown].
  void resetCooldown() {
    cooldownTracker.reset();
  }

  /// Resets both active stylus lock and cooldown state (e.g. on dispose).
  void reset() {
    _stylusDown = false;
    cooldownTracker.reset();
  }
}
