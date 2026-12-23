// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/ink_engine/ink_engine.dart';
import '../tools/laser_trail.dart';
import 'gesture_session.dart';

/// Ephemeral gesture session that feeds pointer positions into [LaserTrail].
final class LaserSession implements GestureSession {
  LaserSession(this._trail, Vec2 startPos) {
    _trail.startAt(startPos);
  }

  final LaserTrail _trail;

  @override
  void update(PointerSample sample) {
    _trail.addSample(sample.pagePos);
  }

  @override
  void end(PointerSample sample) {
    // Trail continues fading naturally via LaserTrail's periodic timer until empty.
    _trail.ensureFadeTimer();
  }

  @override
  void cancel() {
    // Trail persists and fades naturally; no ephemeral state to revert.
  }
}
