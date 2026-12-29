// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

/// Lightweight, binding-independent touch velocity estimator over a sliding
/// ~110ms window using event timestamps directly.
final class TouchVelocityTracker {
  static const Duration _window = Duration(milliseconds: 110);
  static const Duration _pauseCutoff = Duration(milliseconds: 60);

  final List<({Duration time, Offset pos})> _samples =
      <({Duration time, Offset pos})>[];

  void addPosition(Duration timeStamp, Offset position) {
    _samples.add((time: timeStamp, pos: position));
    final cutoff = timeStamp - _window;
    while (_samples.length > 2 && _samples.first.time < cutoff) {
      _samples.removeAt(0);
    }
    if (_samples.length > 16) {
      _samples.removeRange(0, _samples.length - 16);
    }
  }

  Offset getPixelsPerSecond() {
    if (_samples.length < 2) return Offset.zero;
    final last = _samples.last;
    final prev = _samples[_samples.length - 2];
    // If the user held their finger still before lifting, do not fling.
    if (last.time - prev.time > _pauseCutoff &&
        (last.pos - prev.pos).distanceSquared < 4.0) {
      return Offset.zero;
    }
    final first = _samples.first;
    final dtSec =
        (last.time - first.time).inMicroseconds /
        Duration.microsecondsPerSecond;
    if (dtSec < 0.004) return Offset.zero;
    return (last.pos - first.pos) / dtSec;
  }
}
