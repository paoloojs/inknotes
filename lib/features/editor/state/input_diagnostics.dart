// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

/// Diagnostic metrics updated live for testing stroke fluidity, pressure,
/// point decimation, and palm rejection.
final class InputDiagnostics {
  const InputDiagnostics({
    this.lastPointerKind,
    this.lastPressure = 0.0,
    this.rawPressure = 0.0,
    this.pressureMin = 0.0,
    this.pressureMax = 1.0,
    this.filteredPressure = 0.0,
    this.hasHardwarePressure = false,
    this.rejectedTouchEvents = 0,
    this.lastStrokeRawPoints = 0,
    this.lastStrokeCommittedPoints = 0,
    this.strokeCount = 0,
    this.cacheRebuilds = 0,
  });

  final PointerDeviceKind? lastPointerKind;
  final double lastPressure;
  final double rawPressure;
  final double pressureMin;
  final double pressureMax;
  final double filteredPressure;
  final bool hasHardwarePressure;
  final int rejectedTouchEvents;
  final int lastStrokeRawPoints;
  final int lastStrokeCommittedPoints;
  final int strokeCount;
  final int cacheRebuilds;

  InputDiagnostics copyWith({
    PointerDeviceKind? lastPointerKind,
    double? lastPressure,
    double? rawPressure,
    double? pressureMin,
    double? pressureMax,
    double? filteredPressure,
    bool? hasHardwarePressure,
    int? rejectedTouchEvents,
    int? lastStrokeRawPoints,
    int? lastStrokeCommittedPoints,
    int? strokeCount,
    int? cacheRebuilds,
  }) => InputDiagnostics(
    lastPointerKind: lastPointerKind ?? this.lastPointerKind,
    lastPressure: lastPressure ?? this.lastPressure,
    rawPressure: rawPressure ?? this.rawPressure,
    pressureMin: pressureMin ?? this.pressureMin,
    pressureMax: pressureMax ?? this.pressureMax,
    filteredPressure: filteredPressure ?? this.filteredPressure,
    hasHardwarePressure: hasHardwarePressure ?? this.hasHardwarePressure,
    rejectedTouchEvents: rejectedTouchEvents ?? this.rejectedTouchEvents,
    lastStrokeRawPoints: lastStrokeRawPoints ?? this.lastStrokeRawPoints,
    lastStrokeCommittedPoints:
        lastStrokeCommittedPoints ?? this.lastStrokeCommittedPoints,
    strokeCount: strokeCount ?? this.strokeCount,
    cacheRebuilds: cacheRebuilds ?? this.cacheRebuilds,
  );
}
