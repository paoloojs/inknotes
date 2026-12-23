// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import '../canvas_host.dart';

/// Persistent page-scoped controller for interactive multi-vertex polyline
/// drafting (`PresetShapeKind.polyline`).
///
/// Drives live canvas overlay previews via [CanvasHost.notifyActiveLayer] and
/// floating action pill visibility via [activeListenable] /
/// [vertexCountListenable] without calling `setState()` during pointer input.
final class PolylineDraftController {
  PolylineDraftController(this.host);

  static const Uuid _uuid = Uuid();
  static const int doubleTapWindowMs = 360;
  static const double snapRadiusPt = 14.0;

  final CanvasHost host;

  final ValueNotifier<bool> activeListenable = ValueNotifier<bool>(false);
  final ValueNotifier<int> vertexCountListenable = ValueNotifier<int>(0);

  final List<Vec2> _vertices = <Vec2>[];
  Vec2? _hoverPoint;
  EditorToolState? _toolState;
  int? _lastTapMs;
  Vec2? _lastTapPos;

  bool get isActive => _vertices.isNotEmpty;
  List<Vec2> get vertices => List<Vec2>.unmodifiable(_vertices);
  Vec2? get hoverPoint => _hoverPoint;
  EditorToolState? get toolState => _toolState;

  /// Appends a vertex in page coordinates, or commits immediately when the
  /// user double-taps the last vertex (`>= 2` vertices) or taps the first
  /// vertex (`>= 3` vertices) to close the loop.
  ///
  /// Returns `true` if this tap committed the polyline, `false` otherwise.
  bool addVertex(Vec2 pagePos, EditorToolState toolState, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _toolState = toolState;

    if (_vertices.length >= 2 &&
        _lastTapMs != null &&
        (now - _lastTapMs!) <= doubleTapWindowMs &&
        _lastTapPos != null &&
        _lastTapPos!.distanceTo(pagePos) <= snapRadiusPt) {
      confirm();
      return true;
    }

    if (_vertices.length >= 3 &&
        _vertices.first.distanceTo(pagePos) <= snapRadiusPt) {
      confirm(forceClosed: true);
      return true;
    }

    _vertices.add(pagePos);
    _lastTapMs = now;
    _lastTapPos = pagePos;
    activeListenable.value = true;
    vertexCountListenable.value = _vertices.length;
    host.notifyActiveLayer();
    return false;
  }

  /// Updates the live rubber-band hover target while a polyline draft is open.
  void updateHover(Vec2? pagePos) {
    if (!isActive) {
      _hoverPoint = null;
      return;
    }
    final prev = _hoverPoint;
    if (prev == null && pagePos == null) return;
    if (prev != null &&
        pagePos != null &&
        prev.x == pagePos.x &&
        prev.y == pagePos.y) {
      return;
    }
    _hoverPoint = pagePos;
    host.notifyActiveLayer();
  }

  /// Removes the most recently placed vertex, or cancels the draft when fewer
  /// than two vertices remain.
  void undoLastVertex() {
    if (_vertices.length <= 1) {
      cancel();
      return;
    }
    _vertices.removeLast();
    _lastTapMs = null;
    _lastTapPos = _vertices.last;
    vertexCountListenable.value = _vertices.length;
    host.notifyActiveLayer();
  }

  /// Commits the current vertices as a single atomic undoable [ShapePageObject].
  ShapePageObject? confirm({bool? forceClosed}) {
    if (_vertices.length < 2) {
      cancel();
      return null;
    }
    final toolState = _toolState;
    final closed = forceClosed ?? (toolState?.polylineClosed ?? false);
    final shape = StemShapesGeometry.createPolylineFromWorldPoints(
      id: _uuid.v4(),
      worldPoints: List<Vec2>.of(_vertices),
      strokeColorArgb: toolState?.shapeColorArgb ?? 0xFF1A1D24,
      strokeWidth: toolState?.shapeStrokeWidth ?? 2.5,
      fillColorArgb: toolState?.shapeFillColorArgb,
      colorFollowsTheme: toolState?.shapeColorFollowsTheme ?? true,
      lineStyle: toolState?.shapeLineStyle ?? StrokeLineType.solid,
      closed: closed,
    );

    _clearDraftState();
    host.pageObjects.onShapeCreated?.call(shape);
    return shape;
  }

  /// Aborts the in-progress polyline draft without committing any shape.
  void cancel() {
    if (_vertices.isEmpty && _hoverPoint == null && _toolState == null) {
      activeListenable.value = false;
      vertexCountListenable.value = 0;
      return;
    }
    _clearDraftState();
  }

  void _clearDraftState() {
    _vertices.clear();
    _hoverPoint = null;
    _toolState = null;
    _lastTapMs = null;
    _lastTapPos = null;
    activeListenable.value = false;
    vertexCountListenable.value = 0;
    host.notifyActiveLayer();
  }

  void dispose() {
    activeListenable.dispose();
    vertexCountListenable.dispose();
  }
}
