// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

/// Dominant cardinal axis locked during a single pan gesture when
/// "Cardinal scroll lock at fit zoom" is active.
enum LockedScrollAxis { horizontal, vertical }

/// Pure-Dart per-gesture cardinal 4-direction scroll axis locker.
///
/// When [enabled] is `true`, [isWhiteboard] is `false`, and
/// `currentScale <= fitScale + fitScaleEpsilon`, accumulates initial pointer
/// movement up to [deadzonePx] (`5.0` logical px) and then locks panning to
/// either [LockedScrollAxis.horizontal] (`dy == 0`) or
/// [LockedScrollAxis.vertical] (`dx == 0`) for the remainder of the gesture,
/// flushing the dominant component of the buffered displacement so zero
/// distance is lost.
///
/// Whenever zoomed in past `fitScale + fitScaleEpsilon`, disabled, or on an
/// infinite whiteboard, releases any active lock and passes deltas through
/// unchanged (free 360° panning).
final class CardinalScrollAxisLocker {
  static const double fitScaleEpsilon = 0.02;
  static const double deadzonePx = 5.0;

  LockedScrollAxis? _lockedAxis;
  Offset _accumulated = Offset.zero;

  /// Currently locked cardinal axis for the active gesture, or `null` if
  /// unlocked / still within the initial deadzone.
  LockedScrollAxis? get lockedAxis => _lockedAxis;

  /// Whether cardinal locking applies under the given camera state.
  static bool isEligible({
    required bool enabled,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    if (!enabled || isWhiteboard) return false;
    if (!currentScale.isFinite || !fitScale.isFinite || fitScale <= 0) {
      return false;
    }
    return currentScale <= fitScale + fitScaleEpsilon;
  }

  /// Resets locked axis and accumulated deadzone displacement between gestures.
  void reset() {
    _lockedAxis = null;
    _accumulated = Offset.zero;
  }

  /// Filters an incremental viewport pan [delta] according to the cardinal
  /// lock state.
  Offset filterDelta(
    Offset delta, {
    required bool enabled,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    if (!isEligible(
      enabled: enabled,
      isWhiteboard: isWhiteboard,
      currentScale: currentScale,
      fitScale: fitScale,
    )) {
      if (_lockedAxis != null || _accumulated != Offset.zero) {
        reset();
      }
      return delta;
    }

    if (delta == Offset.zero) return Offset.zero;

    final existing = _lockedAxis;
    if (existing != null) {
      return _project(delta, existing);
    }

    _accumulated += delta;
    if (_accumulated.distance < deadzonePx) {
      return Offset.zero;
    }

    final axis = _accumulated.dx.abs() >= _accumulated.dy.abs()
        ? LockedScrollAxis.horizontal
        : LockedScrollAxis.vertical;
    _lockedAxis = axis;
    final flushed = _project(_accumulated, axis);
    _accumulated = Offset.zero;
    return flushed;
  }

  /// Constrains a fling [velocity] (in pixels/second) to the locked cardinal
  /// axis when eligible, preventing diagonal momentum drift after lift-off.
  Offset constrainVelocity(
    Offset velocity, {
    required bool enabled,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    if (!isEligible(
      enabled: enabled,
      isWhiteboard: isWhiteboard,
      currentScale: currentScale,
      fitScale: fitScale,
    )) {
      return velocity;
    }
    final axis =
        _lockedAxis ??
        (velocity.dx.abs() >= velocity.dy.abs()
            ? LockedScrollAxis.horizontal
            : LockedScrollAxis.vertical);
    return _project(velocity, axis);
  }

  static Offset _project(Offset v, LockedScrollAxis axis) => switch (axis) {
    LockedScrollAxis.horizontal => Offset(v.dx, 0.0),
    LockedScrollAxis.vertical => Offset(0.0, v.dy),
  };
}
