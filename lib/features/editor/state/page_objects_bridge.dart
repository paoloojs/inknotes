// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../core/ink_engine/ink_engine.dart';
import '../domain/page_objects.dart';

/// Groups the nullable callbacks wired by `EditorPageSession` so gesture
/// sessions and tool controllers can query and mutate [PageObject]s together
/// with ink strokes in ONE atomic Undo/Redo step without coupling directly to
/// Riverpod or Flutter widgets.
final class PageObjectsBridge {
  /// Optional callback fired when a preset shape drag finishes.
  void Function(ShapePageObject shape)? onShapeCreated;

  /// Optional callback fired when an erasing gesture completes (`PointerUp`).
  /// [wasForcedEraser] is true when erasing was triggered via an inverted
  /// stylus tail while another tool remained selected.
  void Function({required bool didErase, required bool wasForcedEraser})?
  onEraseGestureCompleted;

  /// Providers wired by `EditorPageSession` so Scribble-to-erase and Advanced
  /// Lasso can query and mutate [PageObject]s together with ink strokes in ONE
  /// atomic Undo/Redo step.
  List<ScribbleShapeTarget> Function()? shapeTargetsProvider;
  List<PageObject> Function(Iterable<String> shapeIds)? onRemoveShapesForUndo;
  void Function(Iterable<PageObject> restored)? onRestoreShapesForUndo;
  List<PageObject> Function()? pageObjectsProvider;
  void Function(Iterable<PageObject> added)? onAddObjectsForLasso;
  void Function(Iterable<PageObject> updated)? onUpdateObjectsForLasso;
  List<PageObject> Function(Iterable<String> removedIds)?
  onRemoveObjectsForLasso;

  List<PageObject> get currentPageObjects =>
      pageObjectsProvider?.call() ?? const <PageObject>[];

  PageObject? lookupPageObject(String id) {
    for (final o in currentPageObjects) {
      if (o.id == id) return o;
    }
    return null;
  }

  /// Returns the next strictly higher `zIndex` above all current page objects.
  int nextObjectZIndex() {
    var maxZ = -1;
    for (final o in currentPageObjects) {
      if (o.zIndex > maxZ) maxZ = o.zIndex;
    }
    return maxZ + 1;
  }
}
