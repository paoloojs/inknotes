// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'stylus_button_binding.dart';

/// Immutable live hardware telemetry snapshot captured by `StylusProbePad` and
/// hardware key listeners inside `StylusProbeDialog`.
final class StylusProbeTelemetry {
  const StylusProbeTelemetry({
    this.deviceKind,
    this.localPosition,
    this.isPointerDown = false,
    this.pressure = 0.0,
    this.pressureMin = 0.0,
    this.pressureMax = 1.0,
    this.tiltRadians = 0.0,
    this.orientationRadians = 0.0,
    this.buttons = 0,
    this.lastLogicalKeyId,
    this.lastPhysicalKeyId,
    this.lastKeyLabel,
    this.lastKeyDebugName,
  });

  static const StylusProbeTelemetry empty = StylusProbeTelemetry();

  final PointerDeviceKind? deviceKind;
  final Offset? localPosition;
  final bool isPointerDown;
  final double pressure;
  final double pressureMin;
  final double pressureMax;
  final double tiltRadians;
  final double orientationRadians;
  final int buttons;
  final int? lastLogicalKeyId;
  final int? lastPhysicalKeyId;
  final String? lastKeyLabel;
  final String? lastKeyDebugName;

  bool get hasPointerSample => deviceKind != null;
  bool get hasKeySample =>
      lastLogicalKeyId != null || lastPhysicalKeyId != null;

  /// Normalized pressure ratio in `[0.0, 1.0]` for the visual pressure bar.
  double get normalizedPressure {
    if (!hasPointerSample || !pressure.isFinite) return 0.0;
    final range = pressureMax - pressureMin;
    if (range.isFinite && range > 1e-6) {
      return ((pressure - pressureMin) / range).clamp(0.0, 1.0);
    }
    return pressure.clamp(0.0, 1.0);
  }

  /// Stylus tilt converted from radians to degrees.
  double get tiltDegrees =>
      tiltRadians.isFinite ? tiltRadians * (180.0 / math.pi) : 0.0;

  /// Stylus orientation / azimuth converted from radians to degrees.
  double get orientationDegrees => orientationRadians.isFinite
      ? orientationRadians * (180.0 / math.pi)
      : 0.0;

  /// Hexadecimal pointer buttons bitmask (e.g. `0x00`, `0x02`, `0x20`).
  String get buttonsHex => StylusButtonBinding.formatHexMask(buttons);

  /// Decoded hardware button flags for [buttons].
  List<String> get decodedButtonFlags =>
      StylusButtonBinding.decodePointerButtonFlags(buttons);

  /// Concise single-line summary of the last received hardware [KeyEvent].
  String formatLastKeySummary(String emptyPlaceholder) {
    if (!hasKeySample) return emptyPlaceholder;
    final parts = <String>[];
    final name = (lastKeyLabel != null && lastKeyLabel!.isNotEmpty)
        ? lastKeyLabel!
        : (lastKeyDebugName ?? '');
    if (name.isNotEmpty) parts.add(name);
    if (lastLogicalKeyId != null && lastLogicalKeyId! > 0) {
      parts.add(
        'logical:${StylusButtonBinding.formatHexMask(lastLogicalKeyId!)}',
      );
    }
    if (lastPhysicalKeyId != null && lastPhysicalKeyId! > 0) {
      parts.add(
        'hid:${StylusButtonBinding.formatHexMask(lastPhysicalKeyId!, minHexDigits: 8)}',
      );
    }
    return parts.isEmpty ? emptyPlaceholder : parts.join(' • ');
  }

  StylusProbeTelemetry withPointerEvent(
    PointerEvent event, {
    required bool isDown,
  }) => StylusProbeTelemetry(
    deviceKind: event.kind,
    localPosition: event.localPosition,
    isPointerDown: isDown,
    pressure: event.pressure,
    pressureMin: event.pressureMin,
    pressureMax: event.pressureMax,
    tiltRadians: event.tilt,
    orientationRadians: event.orientation,
    buttons: event.buttons,
    lastLogicalKeyId: lastLogicalKeyId,
    lastPhysicalKeyId: lastPhysicalKeyId,
    lastKeyLabel: lastKeyLabel,
    lastKeyDebugName: lastKeyDebugName,
  );

  StylusProbeTelemetry withKeyEvent(KeyEvent event) => StylusProbeTelemetry(
    deviceKind: deviceKind,
    localPosition: localPosition,
    isPointerDown: isPointerDown,
    pressure: pressure,
    pressureMin: pressureMin,
    pressureMax: pressureMax,
    tiltRadians: tiltRadians,
    orientationRadians: orientationRadians,
    buttons: buttons,
    lastLogicalKeyId: event.logicalKey.keyId,
    lastPhysicalKeyId: event.physicalKey.usbHidUsage,
    lastKeyLabel: event.logicalKey.keyLabel.trim().isNotEmpty
        ? event.logicalKey.keyLabel.trim()
        : event.logicalKey.debugName,
    lastKeyDebugName: event.logicalKey.debugName ?? event.physicalKey.debugName,
  );
}
