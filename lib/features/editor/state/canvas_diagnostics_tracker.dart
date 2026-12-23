// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';

import 'input_diagnostics.dart';

/// Owns the throttled [InputDiagnostics] notifier for a single page canvas.
///
/// Updates on pointer moves are suppressed unless at least one listener is
/// observing [notifier] and at least [throttleMicros] have elapsed since the
/// previous emission.
final class CanvasDiagnosticsTracker {
  CanvasDiagnosticsTracker({int initialStrokeCount = 0})
    : _notifier = _DiagnosticsNotifier(
        initialStrokeCount > 0
            ? InputDiagnostics(strokeCount: initialStrokeCount)
            : const InputDiagnostics(),
      );

  static const int throttleMicros = 100000; // 100ms (max 10Hz)

  final _DiagnosticsNotifier _notifier;
  int _lastUpdateMicros = 0;

  ValueNotifier<InputDiagnostics> get notifier => _notifier;

  PointerDeviceKind get lastPointerKind =>
      _notifier.value.lastPointerKind ?? PointerDeviceKind.unknown;

  void markPointerStartTimestamp(int timestampMicros) {
    _lastUpdateMicros = timestampMicros;
  }

  void recordPointerStart({
    required PointerDeviceKind kind,
    required double pressure,
    required double? rawPressure,
    required double pressureMin,
    required double pressureMax,
    required double filteredPressure,
    required bool hasHardwarePressure,
  }) {
    _notifier.value = _notifier.value.copyWith(
      lastPointerKind: kind,
      lastPressure: pressure,
      rawPressure: rawPressure ?? pressure,
      pressureMin: pressureMin,
      pressureMax: pressureMax,
      filteredPressure: filteredPressure,
      hasHardwarePressure: hasHardwarePressure,
    );
  }

  void recordPointerMoveIfDue({
    required int timestampMicros,
    required PointerDeviceKind kind,
    required double pressure,
    required double? rawPressure,
    required double? pressureMin,
    required double? pressureMax,
    required double filteredPressure,
  }) {
    if (!_notifier.isObserved) return;
    if ((timestampMicros - _lastUpdateMicros).abs() < throttleMicros) return;
    _lastUpdateMicros = timestampMicros;
    _notifier.value = _notifier.value.copyWith(
      lastPointerKind: kind,
      lastPressure: pressure,
      rawPressure: rawPressure ?? pressure,
      pressureMin: pressureMin,
      pressureMax: pressureMax,
      filteredPressure: filteredPressure,
    );
  }

  void recordRejectedTouch() {
    _notifier.value = _notifier.value.copyWith(
      lastPointerKind: PointerDeviceKind.touch,
      rejectedTouchEvents: _notifier.value.rejectedTouchEvents + 1,
    );
  }

  void recordStrokeCount(int strokeCount) {
    _notifier.value = _notifier.value.copyWith(strokeCount: strokeCount);
  }

  void recordDocumentMutation({
    required int strokeCount,
    required int cacheRebuilds,
  }) {
    _notifier.value = _notifier.value.copyWith(
      strokeCount: strokeCount,
      cacheRebuilds: cacheRebuilds,
    );
  }

  void dispose() => _notifier.dispose();
}

final class _DiagnosticsNotifier extends ValueNotifier<InputDiagnostics> {
  _DiagnosticsNotifier(super.value);

  bool get isObserved => hasListeners;
}
