// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../history/ink_command_stack.dart';
import '../models/geometry.dart';
import '../models/stroke.dart';
import '../spatial/quad_tree.dart';
import '../spatial/spatial_index.dart';

/// Pure in-memory ink document for a single page.
///
/// Owns committed strokes, their synchronized [SpatialIndex], undo/redo
/// history, and a monotonically increasing [revision] counter that UI caches
/// (`ui.Picture` / tile cache) watch to invalidate only when ink changes.
final class PageInkDocument implements InkDocumentTarget {
  PageInkDocument({
    this.pageWidth = 595.0,
    this.pageHeight = 842.0,
    Iterable<Stroke> initialStrokes = const <Stroke>[],
    SpatialIndex? spatialIndex,
    InkCommandStack? history,
  }) : _spatialIndex =
           spatialIndex ??
           QuadTreeSpatialIndex(
             bounds: Rect2D(
               -pageWidth,
               -pageHeight,
               pageWidth * 2,
               pageHeight * 2,
             ),
           ),
       _history = history ?? InkCommandStack() {
    for (final s in initialStrokes) {
      _strokesById[s.id] = s;
      if (s.zIndex >= _nextZIndex) {
        _nextZIndex = s.zIndex + 1;
      }
    }
    _rebuildOrderedAndSpatial();
  }

  final double pageWidth;
  final double pageHeight;

  final SpatialIndex _spatialIndex;
  final InkCommandStack _history;

  final Map<String, Stroke> _strokesById = <String, Stroke>{};
  List<Stroke> _orderedStrokes = const <Stroke>[];
  int _nextZIndex = 0;
  int _revision = 0;

  int get revision => _revision;
  bool get isEmpty => _orderedStrokes.isEmpty;
  int get strokeCount => _orderedStrokes.length;
  List<Stroke> get strokes => _orderedStrokes;
  SpatialIndex get spatialIndex => _spatialIndex;

  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;

  int allocateZIndex() => _nextZIndex++;

  Stroke? strokeById(String id) => _strokesById[id];

  void addStroke(Stroke stroke) {
    final normalized = stroke.zIndex == 0 && _nextZIndex > 0
        ? stroke.copyWith(zIndex: allocateZIndex())
        : stroke;
    if (normalized.zIndex >= _nextZIndex) {
      _nextZIndex = normalized.zIndex + 1;
    }
    _history.execute(AddStrokesCommand([normalized]), this);
  }

  /// Removes strokes live during an eraser swipe without pushing to undo yet.
  /// Returns the removed [Stroke] snapshots so the caller can commit one
  /// batched [RemoveStrokesCommand] on pointer-up.
  List<Stroke> removeStrokesTransient(Iterable<String> strokeIds) {
    final removed = <Stroke>[];
    for (final id in strokeIds) {
      final s = _strokesById[id];
      if (s != null) removed.add(s);
    }
    if (removed.isEmpty) return const <Stroke>[];
    removeStrokeIdsInternal(removed.map((s) => s.id));
    return removed;
  }

  void commitTransientRemovals(List<Stroke> removedStrokes) {
    if (removedStrokes.isEmpty) return;
    _history.pushApplied(RemoveStrokesCommand(removedStrokes));
  }

  void removeStrokes(Iterable<String> strokeIds) {
    final removed = <Stroke>[];
    for (final id in strokeIds) {
      final s = _strokesById[id];
      if (s != null) removed.add(s);
    }
    if (removed.isEmpty) return;
    _history.execute(RemoveStrokesCommand(removed), this);
  }

  /// Removes [strokeIds] and executes [onApply]/[onRevert] together as a single
  /// atomic Undo/Redo entry (used when Scribble-to-erase deletes both strokes
  /// and preset shape objects at once).
  void removeStrokesWithCustomAction({
    Iterable<String> strokeIds = const <String>[],
    required void Function() onApply,
    required void Function() onRevert,
  }) {
    final removed = <Stroke>[];
    for (final id in strokeIds) {
      final s = _strokesById[id];
      if (s != null) removed.add(s);
    }
    _history.execute(
      CustomActionCommand(
        removedStrokes: removed,
        onApply: onApply,
        onRevert: onRevert,
      ),
      this,
    );
  }

  /// Executes and records a page-level custom Undo/Redo command (such as
  /// creating, editing, or deleting a [PageObject]) in the unified page stack.
  void executeCustomAction({
    required void Function() onApply,
    required void Function() onRevert,
    String? coalesceKey,
  }) {
    _history.execute(
      CustomActionCommand(
        onApply: onApply,
        onRevert: onRevert,
        coalesceKey: coalesceKey,
      ),
      this,
    );
  }

  /// Records an already-applied page-level custom command (e.g., committing
  /// one single Undo step at the end of a continuous object drag or resize).
  void pushAppliedCustomAction({
    required void Function() onApply,
    required void Function() onRevert,
    String? coalesceKey,
  }) {
    _history.pushApplied(
      CustomActionCommand(
        onApply: onApply,
        onRevert: onRevert,
        coalesceKey: coalesceKey,
      ),
    );
  }

  void transformStrokes(Iterable<String> strokeIds, Transform2D transform) {
    final before = <Stroke>[];
    final after = <Stroke>[];
    for (final id in strokeIds) {
      final s = _strokesById[id];
      if (s == null) continue;
      before.add(s);
      after.add(s.transformed(transform));
    }
    if (before.isEmpty) return;
    _history.execute(
      TransformStrokesCommand(before: before, after: after),
      this,
    );
  }

  /// Executes and records an atomic [SpaceCutCommand] shifting strokes and
  /// optional page-level side effects (such as [PageObject]s) in a single
  /// Undo/Redo step, keeping [SpatialIndex] synchronized and bumping [revision].
  void executeSpaceCut({
    Iterable<Stroke> beforeStrokes = const <Stroke>[],
    Iterable<Stroke> afterStrokes = const <Stroke>[],
    void Function()? onApplySideEffects,
    void Function()? onRevertSideEffects,
  }) {
    final beforeList = List<Stroke>.unmodifiable(beforeStrokes);
    final afterList = List<Stroke>.unmodifiable(afterStrokes);
    if (beforeList.isEmpty &&
        afterList.isEmpty &&
        onApplySideEffects == null &&
        onRevertSideEffects == null) {
      return;
    }
    _history.execute(
      SpaceCutCommand(
        beforeStrokes: beforeList,
        afterStrokes: afterList,
        onApplySideEffects: onApplySideEffects,
        onRevertSideEffects: onRevertSideEffects,
      ),
      this,
    );
  }

  void clearPage() {
    if (_orderedStrokes.isEmpty) return;
    _history.execute(ClearPageCommand(_orderedStrokes), this);
  }

  bool undo() => _history.undo(this);
  bool redo() => _history.redo(this);

  @override
  void insertStrokesInternal(Iterable<Stroke> strokes) {
    var changed = false;
    for (final s in strokes) {
      _strokesById[s.id] = s;
      _spatialIndex.insert(s);
      if (s.zIndex >= _nextZIndex) {
        _nextZIndex = s.zIndex + 1;
      }
      changed = true;
    }
    if (changed) {
      _sortStrokes();
      _revision++;
    }
  }

  @override
  void removeStrokeIdsInternal(Iterable<String> strokeIds) {
    var changed = false;
    for (final id in strokeIds) {
      if (_strokesById.remove(id) != null) {
        _spatialIndex.remove(id);
        changed = true;
      }
    }
    if (changed) {
      _sortStrokes();
      _revision++;
    }
  }

  @override
  void replaceStrokesInternal(Iterable<Stroke> strokes) {
    var changed = false;
    for (final s in strokes) {
      _strokesById[s.id] = s;
      _spatialIndex.insert(s);
      changed = true;
    }
    if (changed) {
      _sortStrokes();
      _revision++;
    }
  }

  void _rebuildOrderedAndSpatial() {
    _sortStrokes();
    _spatialIndex.rebuild(_orderedStrokes);
  }

  void _sortStrokes() {
    final list = _strokesById.values.toList(growable: false)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    _orderedStrokes = List<Stroke>.unmodifiable(list);
  }
}
