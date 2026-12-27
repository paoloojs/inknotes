// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';

/// Immutable snapshot of the camera transform and single-finger touch origin
/// captured when palm-first touch navigation begins.
final class PalmViewportSnapshot {
  PalmViewportSnapshot({
    required Matrix4 matrix,
    required this.pointerId,
    required this.startedAtMicros,
    required this.startPosition,
    required this.maxDisplacementPx,
    required this.isTouchActive,
  }) : _matrix = Matrix4.copy(matrix);

  final Matrix4 _matrix;
  final int pointerId;
  final int startedAtMicros;
  final Offset startPosition;
  final double maxDisplacementPx;
  final bool isTouchActive;

  /// Defensive copy of the captured camera transform matrix.
  Matrix4 get matrix => Matrix4.copy(_matrix);
}

/// One-shot rollback decision emitted when a stylus arrives within the
/// rollback window after a small accidental single-finger palm pan/fling.
final class PalmViewportRollbackDecision {
  PalmViewportRollbackDecision({
    required Matrix4 snapshotMatrix,
    required this.abortedTouchPointerId,
    required this.elapsedMicros,
    required this.displacementPx,
    required this.wasTouchActive,
  }) : _snapshotMatrix = Matrix4.copy(snapshotMatrix);

  final Matrix4 _snapshotMatrix;
  final int abortedTouchPointerId;
  final int elapsedMicros;
  final double displacementPx;
  final bool wasTouchActive;

  /// Defensive copy of the camera matrix to restore immediately.
  Matrix4 get snapshotMatrix => Matrix4.copy(_snapshotMatrix);
}

/// Pure-Dart state machine that rolls back accidental palm-first single-finger
/// viewport shifts (`< 85.0 px`) when a stylus hovers or touches down within
/// `250 ms` of the initial palm contact.
///
/// Supports an injectable monotonic clock (`nowMicros` or `now`) for 100%
/// deterministic unit and integration testing without real-time timers.
final class PalmFirstViewportRollbackController {
  PalmFirstViewportRollbackController({
    this.nowMicros,
    this.now,
    this.windowDuration = const Duration(milliseconds: defaultWindowMs),
    this.maxDisplacementPx = defaultMaxDisplacementPx,
  }) : assert(maxDisplacementPx > 0);

  /// Maximum elapsed duration from single-touch start for stylus rollback.
  static const int defaultWindowMs = 250;

  /// Maximum screen-pixel displacement eligible for automatic rollback.
  /// Any displacement `>= defaultMaxDisplacementPx` is treated as intentional.
  static const double defaultMaxDisplacementPx = 85.0;

  static const double _scaleEpsilon = 1e-4;
  static const double _cameraMotionEpsilon = 1e-6;

  final int Function()? nowMicros;
  final DateTime Function()? now;

  /// Rollback eligibility window from the initial single-finger touch-down.
  final Duration windowDuration;

  /// Displacement ceiling in logical screen pixels (exclusive).
  final double maxDisplacementPx;

  Matrix4? _snapshotMatrix;
  double _snapshotScale = 1.0;
  double _snapshotTx = 0.0;
  double _snapshotTy = 0.0;
  int? _pointerId;
  int? _startedAtMicros;
  Offset? _startPosition;
  double _maxDisplacementPx = 0.0;
  bool _isTouchActive = false;

  int get _windowMicros => windowDuration.inMicroseconds;

  /// Whether a candidate palm-first snapshot is currently armed.
  bool get hasActiveSnapshot => _snapshotMatrix != null;

  /// Returns an immutable copy of the currently armed snapshot, or `null`.
  PalmViewportSnapshot? get activeSnapshot {
    final matrix = _snapshotMatrix;
    final pointerId = _pointerId;
    final startedAt = _startedAtMicros;
    final startPos = _startPosition;
    if (matrix == null ||
        pointerId == null ||
        startedAt == null ||
        startPos == null) {
      return null;
    }
    return PalmViewportSnapshot(
      matrix: matrix,
      pointerId: pointerId,
      startedAtMicros: startedAt,
      startPosition: startPos,
      maxDisplacementPx: _maxDisplacementPx,
      isTouchActive: _isTouchActive,
    );
  }

  /// Captures a new camera snapshot at the start of a single-finger touch
  /// gesture when [palmRejectEnabled] is `true` and [readOnlyMode] is `false`.
  ///
  /// Returns `true` if a snapshot was armed, `false` if disabled.
  bool onSingleTouchStart({
    required int pointerId,
    required Offset startPosition,
    required Matrix4 currentMatrix,
    required bool palmRejectEnabled,
    required bool readOnlyMode,
    int? nowMicros,
  }) {
    if (!palmRejectEnabled || readOnlyMode) {
      invalidate();
      return false;
    }

    final storage = currentMatrix.storage;
    final scale = storage[0];
    final tx = storage[12];
    final ty = storage[13];
    if (!scale.isFinite || scale <= 0 || !tx.isFinite || !ty.isFinite) {
      invalidate();
      return false;
    }

    _snapshotMatrix = Matrix4.copy(currentMatrix);
    _snapshotScale = scale;
    _snapshotTx = tx;
    _snapshotTy = ty;
    _pointerId = pointerId;
    _startedAtMicros = _resolveNowMicros(nowMicros);
    _startPosition = startPosition;
    _maxDisplacementPx = 0.0;
    _isTouchActive = true;
    return true;
  }

  /// Immediately invalidates any armed snapshot when a second finger joins
  /// (pinch-to-zoom or 2/3-finger tap undo/redo).
  void onMultiTouchDetected() => invalidate();

  /// Updates the tracked single-finger screen displacement and camera
  /// translation delta, invalidating the snapshot as soon as the gesture
  /// exceeds [windowDuration], changes zoom scale, or reaches
  /// [maxDisplacementPx].
  void onSingleTouchMove({
    required int pointerId,
    required Offset currentPosition,
    required Matrix4 currentMatrix,
    int? nowMicros,
  }) {
    if (!hasActiveSnapshot) return;
    if (pointerId != _pointerId) {
      invalidate();
      return;
    }

    final elapsed = _resolveNowMicros(nowMicros) - _startedAtMicros!;
    if (elapsed < 0 || elapsed > _windowMicros) {
      invalidate();
      return;
    }

    if (!_hasMatchingScale(currentMatrix)) {
      invalidate();
      return;
    }

    final pointerDistance = (currentPosition - _startPosition!).distance;
    final cameraDistance = _cameraTranslationDelta(currentMatrix);
    final observed = math.max(
      _maxDisplacementPx,
      math.max(pointerDistance, cameraDistance),
    );
    if (!observed.isFinite || observed >= maxDisplacementPx) {
      invalidate();
      return;
    }
    _maxDisplacementPx = observed;
  }

  /// Marks the tracked single-finger touch as lifted or OS-cancelled while
  /// keeping the snapshot armed for the remainder of [windowDuration] so a
  /// brief palm brush + inertial fling still rolls back when the stylus lands.
  void onSingleTouchEnd({
    required int pointerId,
    required Matrix4 currentMatrix,
    int? nowMicros,
  }) {
    if (!hasActiveSnapshot || pointerId != _pointerId) return;
    _isTouchActive = false;

    final elapsed = _resolveNowMicros(nowMicros) - _startedAtMicros!;
    if (elapsed < 0 || elapsed > _windowMicros) {
      invalidate();
      return;
    }
    if (!_hasMatchingScale(currentMatrix)) {
      invalidate();
      return;
    }

    final cameraDistance = _cameraTranslationDelta(currentMatrix);
    final observed = math.max(_maxDisplacementPx, cameraDistance);
    if (!observed.isFinite || observed >= maxDisplacementPx) {
      invalidate();
      return;
    }
    _maxDisplacementPx = observed;
  }

  /// Evaluates an incoming stylus `PointerHoverEvent` or `PointerDownEvent`
  /// and consumes the armed snapshot (strictly one-shot) if eligible.
  ///
  /// Returns a [PalmViewportRollbackDecision] containing the snapshot matrix
  /// to restore, or `null` when no rollback should occur.
  PalmViewportRollbackDecision? consumeRollbackOnStylus({
    required PointerDeviceKind kind,
    required Matrix4 currentMatrix,
    required bool palmRejectEnabled,
    required bool readOnlyMode,
    bool isFlinging = false,
    int? nowMicros,
  }) {
    if (!_isStylusKind(kind)) return null;
    if (!hasActiveSnapshot) return null;
    if (!palmRejectEnabled || readOnlyMode) {
      invalidate();
      return null;
    }

    final elapsed = _resolveNowMicros(nowMicros) - _startedAtMicros!;
    if (elapsed < 0 || elapsed > _windowMicros) {
      invalidate();
      return null;
    }

    if (!_hasMatchingScale(currentMatrix)) {
      invalidate();
      return null;
    }

    final cameraDistance = _cameraTranslationDelta(currentMatrix);
    final effectiveDisplacement = math.max(_maxDisplacementPx, cameraDistance);
    if (!effectiveDisplacement.isFinite ||
        effectiveDisplacement >= maxDisplacementPx) {
      invalidate();
      return null;
    }

    final cameraMoved = cameraDistance > _cameraMotionEpsilon;
    if (!cameraMoved && !_isTouchActive && !isFlinging) {
      invalidate();
      return null;
    }

    final decision = PalmViewportRollbackDecision(
      snapshotMatrix: _snapshotMatrix!,
      abortedTouchPointerId: _pointerId!,
      elapsedMicros: elapsed,
      displacementPx: effectiveDisplacement,
      wasTouchActive: _isTouchActive,
    );
    invalidate();
    return decision;
  }

  /// Clears any armed snapshot without triggering a rollback.
  void invalidate() {
    _snapshotMatrix = null;
    _snapshotScale = 1.0;
    _snapshotTx = 0.0;
    _snapshotTy = 0.0;
    _pointerId = null;
    _startedAtMicros = null;
    _startPosition = null;
    _maxDisplacementPx = 0.0;
    _isTouchActive = false;
  }

  /// Resets all controller state (alias of [invalidate]).
  void reset() => invalidate();

  int _resolveNowMicros(int? explicitNowMicros) {
    if (explicitNowMicros != null) return explicitNowMicros;
    final customMicros = nowMicros;
    if (customMicros != null) return customMicros();
    final customDateTime = now;
    if (customDateTime != null) return customDateTime().microsecondsSinceEpoch;
    return DateTime.now().microsecondsSinceEpoch;
  }

  bool _hasMatchingScale(Matrix4 currentMatrix) {
    final currentScale = currentMatrix.storage[0];
    return currentScale.isFinite &&
        (currentScale - _snapshotScale).abs() <= _scaleEpsilon;
  }

  double _cameraTranslationDelta(Matrix4 currentMatrix) {
    final storage = currentMatrix.storage;
    final dx = storage[12] - _snapshotTx;
    final dy = storage[13] - _snapshotTy;
    return math.sqrt(dx * dx + dy * dy);
  }

  static bool _isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;
}
