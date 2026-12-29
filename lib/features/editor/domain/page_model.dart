// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../rendering/page_cache_budget.dart';
import '../state/canvas_controller.dart';
import '../../../core/document_model/page_conflict_metadata.dart';
import 'editor_tool_state.dart';
import 'page_objects.dart';

/// Represents a single page inside an open notebook.
///
/// Each page owns its own isolated [CanvasController] (and therefore its own
/// [PageInkDocument], [QuadTreeSpatialIndex], [PageInkCache], and Undo/Redo
/// [InkCommandStack]), its own list of interactive [PageObject]s, rotation,
/// and bookmark state.
final class EditorPageSession {
  EditorPageSession({
    required this.id,
    this.width = 595.0,
    this.height = 842.0,
    PaperTemplate? template,
    PageStyle? style,
    this.pdfDocument,
    this.pdfPageNumber,
    this.inkFileRelPath,
    this.deletedAt,
    this.rotationQuarterTurns = 0,
    this.isBookmarked = false,
    this.outlineTitle,
    this.isConflictCopy = false,
    this.conflictSourcePageIndex,
    this.isHydrated = true,
    this.isWhiteboard = false,
    Iterable<Stroke> initialStrokes = const <Stroke>[],
    Iterable<PageObject> initialObjects = const <PageObject>[],
    PageCacheBudget? cacheBudget,
  }) : style = style ?? PageStyle(template: template ?? PaperTemplate.dotted),
       canvasController = CanvasController(
         pageWidth: width,
         pageHeight: height,
         initialStrokes: initialStrokes,
         cacheBudget: cacheBudget,
       ),
       _objects = List<PageObject>.of(initialObjects) {
    final bridge = canvasController.pageObjects;
    bridge.shapeTargetsProvider = () => _objects
        .whereType<ShapePageObject>()
        .where((s) => !s.isLocked)
        .map((s) => s.toScribbleTarget())
        .toList(growable: false);
    bridge.onRemoveShapesForUndo = removeObjectsByIds;
    bridge.onRestoreShapesForUndo = restoreObjects;
    bridge.pageObjectsProvider = () => objects;
    bridge.onAddObjectsForLasso = restoreObjects;
    bridge.onUpdateObjectsForLasso = replaceObjects;
    bridge.onRemoveObjectsForLasso = removeObjectsByIds;
  }

  final String id;

  /// Logical page dimensions in PDF points (default A4: 595 x 842 pt).
  final double width;
  final double height;

  /// Optional imported PDF backing document + 1-based page number.
  final PdfDocument? pdfDocument;
  final int? pdfPageNumber;

  /// Relative path of the persisted `.ink` file when backed by local storage.
  String? inkFileRelPath;

  /// Soft-delete timestamp (null when active).
  DateTime? deletedAt;

  /// Clockwise rotation in 90-degree increments (`0, 1, 2, 3`).
  int rotationQuarterTurns;

  /// Whether this page is bookmarked in the thumbnails drawer.
  bool isBookmarked;

  /// Optional user-defined manual outline / TOC heading for this page.
  String? outlineTitle;

  /// Structured flag indicating a non-destructive 3-way sync conflict copy.
  bool isConflictCopy;

  /// Optional 0-based page index of the conflicting source page.
  int? conflictSourcePageIndex;

  bool get hasOutlineTitle =>
      outlineTitle != null && outlineTitle!.trim().isNotEmpty;

  bool get isEffectiveConflictCopy => PageConflictMetadata.isEffectiveConflict(
    isConflictCopy: isConflictCopy,
    rawOutlineTitle: outlineTitle,
  );

  String? get cleanOutlineTitle => PageConflictMetadata.cleanOutlineTitle(
    isConflictCopy: isConflictCopy,
    rawOutlineTitle: outlineTitle,
  );

  /// Whether this page's persisted `.ink` strokes and `.json` sidecar have
  /// been loaded from disk. Unvisited pages in large notebooks start with
  /// `isHydrated = false` and hydrate lazily on demand.
  bool isHydrated;

  /// When `true`, the on-disk `.ink` file could not be decoded safely by this
  /// app version (e.g. saved with a newer `INK1` format version) and autosave
  /// MUST NOT overwrite it on disk.
  bool isInkWriteProtected = false;

  /// Whether this session represents an unbounded infinite whiteboard canvas.
  final bool isWhiteboard;

  final CanvasController canvasController;

  PageStyle style;

  final List<PageObject> _objects;
  final Set<String> _draftEmptyTextIds = <String>{};

  /// Increments whenever [objects], [rotationQuarterTurns], or [isBookmarked]
  /// changes so UI overlays and background autosave react cleanly.
  final ValueNotifier<int> sidecarRevision = ValueNotifier<int>(0);

  List<PageObject> get objects => List<PageObject>.unmodifiable(_objects);

  double get visualWidth => rotationQuarterTurns.isOdd ? height : width;
  double get visualHeight => rotationQuarterTurns.isOdd ? width : height;

  PaperTemplate get template => style.template;
  set template(PaperTemplate value) {
    style = style.copyWith(template: value);
  }

  PageBackground get background => style.background;
  set background(PageBackground value) {
    style = style.copyWith(background: value);
  }

  bool get isDarkBackground => !hasPdf && style.isDark;

  bool get hasPdf => pdfDocument != null && pdfPageNumber != null;

  bool get isUntouchedStarter =>
      !hasPdf &&
      canvasController.document.isEmpty &&
      !canvasController.canUndo &&
      _objects.isEmpty &&
      !isBookmarked &&
      !hasOutlineTitle &&
      !isConflictCopy;

  /// Computes the tight union bounding box of all non-empty strokes and page
  /// objects in logical page/world coordinates, or `null` when empty.
  Rect2D? computeContentBounds() {
    var hasAny = false;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final s in canvasController.document.strokes) {
      if (s.isEmpty) continue;
      final b = s.bounds;
      hasAny = true;
      if (b.left < minX) minX = b.left;
      if (b.top < minY) minY = b.top;
      if (b.right > maxX) maxX = b.right;
      if (b.bottom > maxY) maxY = b.bottom;
    }
    for (final o in _objects) {
      final b = o.rotatedBounds;
      hasAny = true;
      if (b.left < minX) minX = b.left;
      if (b.top < minY) minY = b.top;
      if (b.right > maxX) maxX = b.right;
      if (b.bottom > maxY) maxY = b.bottom;
    }
    if (!hasAny) return null;
    return Rect2D(minX, minY, maxX, maxY);
  }

  PageSidecarData toSidecarData() => PageSidecarData(
    objects: List<PageObject>.of(_objects),
    rotationQuarterTurns: rotationQuarterTurns % 4,
    isBookmarked: isBookmarked,
    outlineTitle: hasOutlineTitle ? outlineTitle!.trim() : null,
    isConflictCopy: isConflictCopy,
    conflictSourcePageIndex: conflictSourcePageIndex,
  );

  /// Applies persisted sidecar metadata (`rotationQuarterTurns`,
  /// `isBookmarked`, `outlineTitle`, conflict flags) without hydrating `.ink`
  /// strokes, page objects, or flipping [isHydrated].
  bool applySidecarMetadataOnly(PageSidecarData sidecar) {
    var metadataChanged = false;
    if (rotationQuarterTurns == 0 && sidecar.rotationQuarterTurns != 0) {
      rotationQuarterTurns = sidecar.rotationQuarterTurns % 4;
      metadataChanged = true;
    }
    if (!isBookmarked && sidecar.isBookmarked) {
      isBookmarked = true;
      metadataChanged = true;
    }
    if (!hasOutlineTitle && sidecar.hasOutlineTitle) {
      outlineTitle = sidecar.outlineTitle!.trim();
      metadataChanged = true;
    }
    if (!isConflictCopy && sidecar.isConflictCopy) {
      isConflictCopy = true;
      metadataChanged = true;
    }
    if (conflictSourcePageIndex == null &&
        sidecar.conflictSourcePageIndex != null) {
      conflictSourcePageIndex = sidecar.conflictSourcePageIndex;
      metadataChanged = true;
    }
    return metadataChanged;
  }

  /// Hydrates a lazily-loaded page from disk (`.ink` + `.json` sidecar) without
  /// pushing to Undo history or losing any concurrent in-memory edits.
  bool hydrateFromStorage({
    required Iterable<Stroke> strokes,
    required PageSidecarData sidecar,
  }) {
    if (isHydrated) return false;
    isHydrated = true;

    if (strokes.isNotEmpty) {
      canvasController.hydrateInitialStrokes(strokes);
    }

    final metadataChanged = applySidecarMetadataOnly(sidecar);
    var sidecarChanged = metadataChanged;
    for (final obj in sidecar.objects) {
      if (_objects.every((existing) => existing.id != obj.id)) {
        _objects.add(obj);
        sidecarChanged = true;
      }
    }
    if (sidecarChanged) {
      _objects.sort((a, b) => a.zIndex.compareTo(b.zIndex));
      sidecarRevision.value++;
    }
    return metadataChanged;
  }

  int nextObjectZIndex() {
    var maxZ = 0;
    for (final o in _objects) {
      if (o.zIndex >= maxZ) maxZ = o.zIndex + 1;
    }
    return maxZ;
  }

  void addObject(PageObject object) {
    _objects.add(object);
    sidecarRevision.value++;
  }

  /// Inserts a newly spawned empty [TextPageObject] in draft state without
  /// pushing to `InkCommandStack` yet. If deselected while still empty,
  /// [discardDraftTextObjectIfEmpty] removes it cleanly with zero Undo noise;
  /// the first non-empty edit promotes it to a single undoable creation step.
  void addDraftTextObject(TextPageObject object) {
    _draftEmptyTextIds.add(object.id);
    addObject(object);
  }

  /// Marks a draft [TextPageObject] as permanent (for example when explicitly
  /// duplicated) so deselecting it will no longer auto-discard it.
  void promoteDraftTextObject(String objectId) {
    _draftEmptyTextIds.remove(objectId);
  }

  /// Removes a newly created draft [TextPageObject] if it is still empty,
  /// leaving `InkCommandStack` untouched.
  bool discardDraftTextObjectIfEmpty(String? objectId) {
    if (objectId == null || !_draftEmptyTextIds.remove(objectId)) {
      return false;
    }
    final existing = objectById(objectId);
    if (existing is TextPageObject && existing.text.trim().isEmpty) {
      removeObject(objectId);
      return true;
    }
    return false;
  }

  void updateObject(PageObject updated) {
    final idx = _objects.indexWhere((o) => o.id == updated.id);
    if (idx == -1) return;
    final zChanged = _objects[idx].zIndex != updated.zIndex;
    _objects[idx] = updated;
    if (zChanged) _objects.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    sidecarRevision.value++;
  }

  void removeObject(String objectId) {
    _draftEmptyTextIds.remove(objectId);
    final before = _objects.length;
    _objects.removeWhere((o) => o.id == objectId);
    if (_objects.length != before) {
      sidecarRevision.value++;
    }
  }

  /// Adds [object] to this page and records it in the unified page Undo/Redo stack.
  void addObjectUndoable(PageObject object) {
    canvasController.document.executeCustomAction(
      onApply: () => restoreObjects(<PageObject>[object]),
      onRevert: () => removeObject(object.id),
    );
    canvasController.notifyHistoryChanged();
  }

  void _upsertObject(PageObject updated) => objectById(updated.id) == null
      ? restoreObjects(<PageObject>[updated])
      : updateObject(updated);

  /// Replaces an existing object with [updated] and records the mutation in
  /// the unified page Undo/Redo stack (optionally coalescing consecutive edits
  /// such as typing via [coalesceKey]).
  void updateObjectUndoable(PageObject updated, {String? coalesceKey}) {
    final previous = objectById(updated.id);
    if (previous == null) return;
    if (updated is TextPageObject && _draftEmptyTextIds.contains(updated.id)) {
      if (updated.text.trim().isEmpty) {
        updateObject(updated);
        return;
      }
      _draftEmptyTextIds.remove(updated.id);
      canvasController.document.executeCustomAction(
        coalesceKey: coalesceKey,
        onApply: () => _upsertObject(updated),
        onRevert: () => removeObject(updated.id),
      );
      canvasController.notifyHistoryChanged();
      return;
    }
    canvasController.document.executeCustomAction(
      coalesceKey: coalesceKey,
      onApply: () => _upsertObject(updated),
      onRevert: () => updateObject(previous),
    );
    canvasController.notifyHistoryChanged();
  }

  /// Commits a single Undo/Redo step for a continuous drag, resize, or
  /// rotation whose intermediate frames were applied live via [updateObject].
  void commitObjectUpdateUndoable({
    required PageObject before,
    required PageObject after,
  }) {
    if (after is TextPageObject &&
        _draftEmptyTextIds.contains(after.id) &&
        after.text.trim().isEmpty) {
      return;
    }
    if (before.rotationRadians == after.rotationRadians &&
        before.x == after.x &&
        before.y == after.y &&
        before.width == after.width &&
        before.height == after.height) {
      return;
    }
    canvasController.document.pushAppliedCustomAction(
      onApply: () => updateObject(after),
      onRevert: () => updateObject(before),
    );
    canvasController.notifyHistoryChanged();
  }

  /// Batch-replaces matching objects by ID and bumps [sidecarRevision] once.
  void replaceObjects(Iterable<PageObject> updated) {
    var changed = false;
    var zChanged = false;
    for (final obj in updated) {
      final idx = _objects.indexWhere((o) => o.id == obj.id);
      if (idx != -1) {
        if (_objects[idx].zIndex != obj.zIndex) zChanged = true;
        _objects[idx] = obj;
        changed = true;
      }
    }
    if (zChanged) _objects.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    if (changed) sidecarRevision.value++;
  }

  /// Toggles [PageObject.isLocked] in the unified Undo/Redo stack.
  void toggleObjectLockUndoable(String objectId) {
    final existing = objectById(objectId);
    if (existing == null) return;
    updateObjectUndoable(existing.copyWithLocked(!existing.isLocked));
  }

  /// Removes [objectId] and records the deletion in the unified page Undo/Redo stack.
  /// Locked objects are ignored unless [allowLocked] is explicitly true.
  void removeObjectUndoable(String objectId, {bool allowLocked = false}) {
    final removed = objectById(objectId);
    if (removed == null) return;
    if (removed.isLocked && !allowLocked) return;
    canvasController.document.executeCustomAction(
      onApply: () => removeObject(objectId),
      onRevert: () => restoreObjects(<PageObject>[removed]),
    );
    canvasController.notifyHistoryChanged();
  }

  /// Removes all objects whose IDs appear in [objectIds] and returns the
  /// removed snapshots in original order (for unified Undo/Redo).
  List<PageObject> removeObjectsByIds(Iterable<String> objectIds) {
    final idSet = objectIds.toSet();
    if (idSet.isEmpty) return const <PageObject>[];
    final removed = <PageObject>[];
    _objects.removeWhere((o) {
      if (idSet.contains(o.id)) {
        removed.add(o);
        return true;
      }
      return false;
    });
    if (removed.isNotEmpty) {
      sidecarRevision.value++;
    }
    return removed;
  }

  /// Restores previously removed [objects] (used on Undo of scribble-erase).
  void restoreObjects(Iterable<PageObject> objects) {
    var changed = false;
    for (final obj in objects) {
      if (_objects.every((existing) => existing.id != obj.id)) {
        _objects.add(obj);
        changed = true;
      }
    }
    if (changed) {
      _objects.sort((a, b) => a.zIndex.compareTo(b.zIndex));
      sidecarRevision.value++;
    }
  }

  PageObject? objectById(String id) {
    for (final o in _objects) {
      if (o.id == id) return o;
    }
    return null;
  }

  /// Whether this page currently contains at least one [TapePageObject].
  bool get hasStudyTapes => _objects.any((o) => o is TapePageObject);
  int get studyTapeCount => _objects.whereType<TapePageObject>().length;
  bool get areAllStudyTapesRevealed {
    var hasTape = false;
    for (final o in _objects) {
      if (o is TapePageObject) {
        hasTape = true;
        if (!o.isRevealed) return false;
      }
    }
    return hasTape;
  }

  /// Toggles [TapePageObject.isRevealed] on [tapeId].
  void toggleStudyTapeRevealed(String tapeId) {
    final idx = _objects.indexWhere((o) => o.id == tapeId);
    if (idx == -1) return;
    final obj = _objects[idx];
    if (obj is! TapePageObject) return;
    _objects[idx] = obj.copyWith(isRevealed: !obj.isRevealed);
    sidecarRevision.value++;
  }

  /// Updates [TapePageObject.isRevealed] on every study tape that differs.
  void setAllStudyTapesRevealed(bool revealed) {
    var changed = false;
    for (var i = 0; i < _objects.length; i++) {
      final obj = _objects[i];
      if (obj is TapePageObject && obj.isRevealed != revealed) {
        _objects[i] = obj.copyWith(isRevealed: revealed);
        changed = true;
      }
    }
    if (changed) sidecarRevision.value++;
  }

  /// Reveals all study tapes if any are hidden, or hides all if all are revealed.
  void toggleAllStudyTapes() =>
      setAllStudyTapesRevealed(!areAllStudyTapesRevealed);

  void dispose() {
    canvasController.dispose();
    sidecarRevision.dispose();
  }
}
