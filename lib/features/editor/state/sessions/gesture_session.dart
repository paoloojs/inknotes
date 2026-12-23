// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import '../../../../core/ink_engine/ink_engine.dart';

/// Immutable pointer event sample delivered to an active [GestureSession].
final class PointerSample {
  const PointerSample({
    required this.pointerId,
    required this.pagePos,
    required this.pressure,
    required this.tiltX,
    required this.tiltY,
    required this.timestampMicros,
    required this.kind,
  });

  final int pointerId;
  final Vec2 pagePos;
  final double pressure;
  final double tiltX;
  final double tiltY;
  final int timestampMicros;
  final PointerDeviceKind kind;
}

/// Ephemeral interactive gesture session owned by [CanvasController] for the
/// duration of a single pointer down → move* → up/cancel sequence.
abstract interface class GestureSession {
  void update(PointerSample sample);
  void end(PointerSample sample);

  /// Aborts the gesture cleanly and cancels any timers owned by this session.
  void cancel();
}
