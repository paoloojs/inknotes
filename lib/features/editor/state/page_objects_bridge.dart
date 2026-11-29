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
}

/// Legacy forwarding getters/setters mixed into `CanvasController` so
/// `EditorPageSession` and existing tests keep setting callbacks directly on
/// the controller until migrated to `controller.pageObjects`.
mixin PageObjectsBridgeForwarders {
  PageObjectsBridge get pageObjects;

  void Function(ShapePageObject shape)? get onShapeCreated =>
      pageObjects.onShapeCreated;
  set onShapeCreated(void Function(ShapePageObject shape)? v) =>
      pageObjects.onShapeCreated = v;

  void Function({required bool didErase, required bool wasForcedEraser})?
      get onEraseGestureCompleted => pageObjects.onEraseGestureCompleted;
  set onEraseGestureCompleted(
    void Function({required bool didErase, required bool wasForcedEraser})? v,
  ) =>
      pageObjects.onEraseGestureCompleted = v;

  List<ScribbleShapeTarget> Function()? get shapeTargetsProvider =>
      pageObjects.shapeTargetsProvider;
  set shapeTargetsProvider(List<ScribbleShapeTarget> Function()? v) =>
      pageObjects.shapeTargetsProvider = v;

  List<PageObject> Function(Iterable<String> shapeIds)?
      get onRemoveShapesForUndo => pageObjects.onRemoveShapesForUndo;
  set onRemoveShapesForUndo(
    List<PageObject> Function(Iterable<String> shapeIds)? v,
  ) =>
      pageObjects.onRemoveShapesForUndo = v;

  void Function(Iterable<PageObject> restored)? get onRestoreShapesForUndo =>
      pageObjects.onRestoreShapesForUndo;
  set onRestoreShapesForUndo(
    void Function(Iterable<PageObject> restored)? v,
  ) =>
      pageObjects.onRestoreShapesForUndo = v;

  List<PageObject> Function()? get pageObjectsProvider =>
      pageObjects.pageObjectsProvider;
  set pageObjectsProvider(List<PageObject> Function()? v) =>
      pageObjects.pageObjectsProvider = v;

  void Function(Iterable<PageObject> added)? get onAddObjectsForLasso =>
      pageObjects.onAddObjectsForLasso;
  set onAddObjectsForLasso(void Function(Iterable<PageObject> added)? v) =>
      pageObjects.onAddObjectsForLasso = v;

  void Function(Iterable<PageObject> updated)? get onUpdateObjectsForLasso =>
      pageObjects.onUpdateObjectsForLasso;
  set onUpdateObjectsForLasso(void Function(Iterable<PageObject> updated)? v) =>
      pageObjects.onUpdateObjectsForLasso = v;

  List<PageObject> Function(Iterable<String> removedIds)?
      get onRemoveObjectsForLasso => pageObjects.onRemoveObjectsForLasso;
  set onRemoveObjectsForLasso(
    List<PageObject> Function(Iterable<String> removedIds)? v,
  ) =>
      pageObjects.onRemoveObjectsForLasso = v;
}
