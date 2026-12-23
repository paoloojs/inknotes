// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';

/// Ephemeral laser trail sample (never persisted to the page document).
final class LaserSample {
  const LaserSample({
    required this.position,
    required this.createdAtMs,
    this.isBreak = false,
  });

  final Vec2 position;
  final int createdAtMs;
  final bool isBreak;
}

/// Persistent page-scoped state for the ephemeral laser pointer trail
/// (~1.5s fade, capped buffer, never persisted).
final class LaserTrail {
  static const int lifetimeMs = 1500;
  static const int maxSamples = 72;

  final List<LaserSample> _samples = <LaserSample>[];
  final _LaserLayerSignal _layerSignal = _LaserLayerSignal();
  Timer? _fadeTimer;

  Listenable get layerListenable => _layerSignal;
  List<LaserSample> get samples => _samples;

  void startAt(Vec2 pagePos) {
    final now = DateTime.now().millisecondsSinceEpoch;
    pruneExpired(now);
    _samples.add(
      LaserSample(position: pagePos, createdAtMs: now, isBreak: true),
    );
    _enforceCap();
    ensureFadeTimer();
    _layerSignal.notify();
  }

  void addSample(Vec2 pagePos) {
    if (_samples.isNotEmpty &&
        _samples.last.position.distanceSquaredTo(pagePos) < 9.0) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    pruneExpired(now);
    _samples.add(LaserSample(position: pagePos, createdAtMs: now));
    _enforceCap();
    ensureFadeTimer();
    _layerSignal.notify();
  }

  /// Drops laser samples older than [lifetimeMs] immediately. Safe to call
  /// right before painting.
  void pruneExpired([int? nowMs]) {
    if (_samples.isEmpty) return;
    final cutoff =
        (nowMs ?? DateTime.now().millisecondsSinceEpoch) - lifetimeMs;
    var dropCount = 0;
    while (dropCount < _samples.length &&
        _samples[dropCount].createdAtMs < cutoff) {
      dropCount++;
    }
    if (dropCount > 0) {
      _samples.removeRange(0, dropCount);
    }
    _enforceCap();
  }

  void ensureFadeTimer() {
    if (_fadeTimer != null) return;
    _fadeTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _pruneTick(),
    );
  }

  void _enforceCap() {
    if (_samples.length > maxSamples) {
      _samples.removeRange(0, _samples.length - maxSamples);
    }
  }

  void _pruneTick() {
    pruneExpired();
    if (_samples.isEmpty) {
      _fadeTimer?.cancel();
      _fadeTimer = null;
    }
    _layerSignal.notify();
  }

  void dispose() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _layerSignal.dispose();
  }
}

final class _LaserLayerSignal extends ChangeNotifier {
  void notify() => notifyListeners();
}
