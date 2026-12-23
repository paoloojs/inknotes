// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../canvas_host.dart';
import '../tools/eraser_hover.dart';
import 'gesture_session.dart';

/// Ephemeral gesture session for both Precision partial-stroke and Whole-Stroke
/// erasing, committing all changes in a single atomic Undo/Redo step on lift.
final class EraserSession implements GestureSession {
  EraserSession({
    required this.host,
    required Vec2 startPos,
    required EraserStrategy eraser,
    required EraserMode mode,
    required this._wasForcedEraser,
    required EraserHover hover,
  }) : _eraser = eraser,
       _mode = mode,
       _cursor = startPos {
    hover.syncFromActive(radius: eraser.radius, mode: mode);
    final result = eraser.erasePoint(startPos, host.document.spatialIndex);
    _applyTransientErase(result);
    host.notifyActiveLayer();
  }

  final CanvasHost host;
  EraserStrategy? _eraser;
  final EraserMode _mode;
  bool _wasForcedEraser;
  Vec2? _cursor;

  /// Pre-existing strokes removed or split during the current erase gesture.
  final Map<String, Stroke> _erasedOriginals = <String, Stroke>{};

  /// Newly created split fragments still alive in the current erase gesture.
  final Map<String, Stroke> _erasedCreated = <String, Stroke>{};

  Vec2? get cursor => _cursor;
  double? get radius => _eraser?.radius;
  EraserMode get mode => _mode;
  bool get hasActiveEraser => _eraser != null;

  @override
  void update(PointerSample sample) {
    final eraser = _eraser;
    final prev = _cursor;
    if (eraser == null || prev == null) return;

    final result = eraser.eraseSegment(
      prev,
      sample.pagePos,
      host.document.spatialIndex,
    );
    _cursor = sample.pagePos;
    _applyTransientErase(result);
    host.notifyActiveLayer();
  }

  @override
  void end(PointerSample sample) {
    final hadChanges = _erasedOriginals.isNotEmpty || _erasedCreated.isNotEmpty;
    if (hadChanges) {
      final removedOrig = List<Stroke>.of(_erasedOriginals.values);
      final addedFinal = List<Stroke>.of(_erasedCreated.values);
      _erasedOriginals.clear();
      _erasedCreated.clear();

      if (addedFinal.isEmpty) {
        host.document.commitTransientRemovals(removedOrig);
      } else {
        host.document.pushAppliedCustomAction(
          onApply: () {
            if (removedOrig.isNotEmpty) {
              host.document.removeStrokeIdsInternal(
                removedOrig.map((s) => s.id),
              );
            }
            if (addedFinal.isNotEmpty) {
              host.document.insertStrokesInternal(addedFinal);
            }
          },
          onRevert: () {
            if (addedFinal.isNotEmpty) {
              host.document.removeStrokeIdsInternal(
                addedFinal.map((s) => s.id),
              );
            }
            if (removedOrig.isNotEmpty) {
              host.document.insertStrokesInternal(removedOrig);
            }
          },
        );
      }
      host.notifyToolbar();
    }

    final forced = _wasForcedEraser;
    _cursor = null;
    _eraser = null;
    _wasForcedEraser = false;
    host.notifyActiveLayer();

    host.pageObjects.onEraseGestureCompleted?.call(
      didErase: hadChanges,
      wasForcedEraser: forced,
    );
  }

  @override
  void cancel() {
    final hadChanges = _erasedOriginals.isNotEmpty || _erasedCreated.isNotEmpty;
    if (_erasedCreated.isNotEmpty) {
      host.document.removeStrokeIdsInternal(_erasedCreated.keys);
      _erasedCreated.clear();
    }
    if (_erasedOriginals.isNotEmpty) {
      host.document.insertStrokesInternal(_erasedOriginals.values);
      _erasedOriginals.clear();
    }
    if (hadChanges) {
      host.diagnostics.value = host.diagnostics.value.copyWith(
        strokeCount: host.document.strokeCount,
        cacheRebuilds: host.inkCache.rebuildCount + 1,
      );
      host.bumpCommittedLayer();
    }
    _cursor = null;
    _eraser = null;
    _wasForcedEraser = false;
  }

  void _applyTransientErase(EraserStepResult result) {
    if (!result.hasChanges) return;
    final removed = host.document.removeStrokesTransient(
      result.removedStrokeIds,
    );
    if (removed.isEmpty && result.addedStrokes.isEmpty) return;

    for (final s in removed) {
      if (_erasedCreated.remove(s.id) == null) {
        _erasedOriginals[s.id] = s;
      }
    }

    if (result.addedStrokes.isNotEmpty) {
      host.document.insertStrokesInternal(result.addedStrokes);
      for (final s in result.addedStrokes) {
        _erasedCreated[s.id] = s;
      }
    }

    host.diagnostics.value = host.diagnostics.value.copyWith(
      strokeCount: host.document.strokeCount,
      cacheRebuilds: host.inkCache.rebuildCount + 1,
    );
    host.bumpCommittedLayer();
  }
}
