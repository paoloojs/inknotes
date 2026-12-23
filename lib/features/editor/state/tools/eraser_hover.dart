// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';

/// Persistent page-scoped hover state for the eraser cursor ring on Layer 3.
final class EraserHover {
  Vec2? _cursor;
  double _radius = 12.0;
  EraserMode _mode = EraserMode.wholeStroke;

  Vec2? get cursor => _cursor;
  double get radius => _radius;
  EraserMode get mode => _mode;

  /// Updates the hover-only eraser cursor without triggering widget rebuilds.
  void update(
    Vec2 pagePos, {
    required double radius,
    required EraserMode mode,
    required bool isErasing,
    required VoidCallback notifyActiveLayer,
  }) {
    _cursor = pagePos;
    _radius = radius;
    _mode = mode;
    if (!isErasing) {
      notifyActiveLayer();
    }
  }

  /// Clears any hover-only eraser cursor from Layer 3.
  void clear({
    required bool isErasing,
    required VoidCallback notifyActiveLayer,
  }) {
    if (_cursor == null) return;
    _cursor = null;
    if (!isErasing) {
      notifyActiveLayer();
    }
  }

  /// Keeps hover radius/mode synchronized with the latest active erase gesture.
  void syncFromActive({required double radius, required EraserMode mode}) {
    _radius = radius;
    _mode = mode;
  }
}
