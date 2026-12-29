// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/page_objects.dart';
import '../canvas_host.dart';

export 'cross_page_lasso_geometry.dart';
export 'cross_page_lasso_registry.dart';

/// Persistent page-scoped controller for the active Advanced Lasso selection,
/// zoom-invariant handle hint, atomic editing commands (delete, duplicate,
/// recolor, lock/unlock), and cross-page clipboard operations.
final class LassoSelectionController {
  LassoSelectionController(this.host);

  static const Uuid _uuid = Uuid();

  final CanvasHost host;

  AdvancedLassoSelection _selection = AdvancedLassoSelection.empty;
  LassoMode lastDrawMode = LassoMode.freehand;
  double _zoomHint = 1.0;

  AdvancedLassoSelection get selection => _selection;
  LassoSelection get coreSelection => _selection.toCoreSelection();
  bool get hasSelection => _selection.isNotEmpty;
  double get zoomHint => _zoomHint;

  void setZoomHintSilently(double zoom) {
    _zoomHint = zoom.clamp(0.4, 5.0);
  }

  /// Updates zoom hint used by Layer 3 to keep lasso handles zoom-invariant.
  void setZoomHint(double zoom) {
    final clamped = zoom.clamp(0.4, 5.0);
    if ((_zoomHint - clamped).abs() < 1e-3) return;
    _zoomHint = clamped;
    if (_selection.isNotEmpty) {
      host.notifyActiveLayer();
    }
  }

  void replaceSelection(AdvancedLassoSelection next) {
    _selection = next;
  }

  void refreshSelection({double? rotationRadians}) {
    _selection = AdvancedLassoEngine.rebuildSelection(
      strokeIds: _selection.strokeIds,
      objectIds: _selection.objectIds,
      lookupStroke: host.document.strokeById,
      lookupObject: host.pageObjects.lookupPageObject,
      rotationRadians:
          rotationRadians ?? _selection.orientedBox?.rotationRadians ?? 0.0,
    );
  }

  /// Programmatically selects a specific set of strokes/objects.
  void setSelection({
    Iterable<String> strokeIds = const <String>[],
    Iterable<String> objectIds = const <String>[],
    double rotationRadians = 0.0,
  }) {
    _selection = AdvancedLassoEngine.rebuildSelection(
      strokeIds: strokeIds,
      objectIds: objectIds,
      lookupStroke: host.document.strokeById,
      lookupObject: host.pageObjects.lookupPageObject,
      rotationRadians: rotationRadians,
    );
    host.notifyActiveLayer();
    host.notifyToolbar();
  }

  void clear({bool hasActivePreview = false, VoidCallback? onClearPreview}) {
    if (_selection.isEmpty && !hasActivePreview) {
      return;
    }
    _selection = AdvancedLassoSelection.empty;
    onClearPreview?.call();
    host.notifyActiveLayer();
    host.notifyToolbar();
  }

  /// Deletes all selected strokes and unlocked [PageObject]s in ONE atomic
  /// Undo/Redo step (locked objects remain protected).
  void deleteSelection({VoidCallback? onClearSelection}) {
    if (_selection.isEmpty) return;
    final strokeIds = List<String>.of(_selection.strokeIds);
    final unlockedObjIds = <String>[
      for (final id in _selection.objectIds)
        if (host.pageObjects.lookupPageObject(id) case final obj?
            when !obj.isLocked)
          id,
    ];
    if (strokeIds.isEmpty && unlockedObjIds.isEmpty) return;

    if (onClearSelection != null) {
      onClearSelection();
    } else {
      clear();
    }

    if (unlockedObjIds.isEmpty) {
      host.document.removeStrokes(strokeIds);
    } else {
      var removedObjects = const <PageObject>[];
      host.document.removeStrokesWithCustomAction(
        strokeIds: strokeIds,
        onApply: () {
          removedObjects =
              host.pageObjects.onRemoveObjectsForLasso?.call(unlockedObjIds) ??
              const <PageObject>[];
        },
        onRevert: () {
          if (removedObjects.isNotEmpty) {
            host.pageObjects.onAddObjectsForLasso?.call(removedObjects);
          }
        },
      );
    }

    host.diagnostics.value = host.diagnostics.value.copyWith(
      strokeCount: host.document.strokeCount,
      cacheRebuilds: host.inkCache.rebuildCount + 1,
    );
    host.bumpCommittedLayer();
    host.notifyToolbar();
  }

  /// Duplicates all selected strokes & unlocked [PageObject]s with a smart
  /// visible offset in ONE atomic Undo/Redo step and selects the duplicates.
  bool duplicateSelection() {
    if (_selection.isEmpty) return false;
    final offset = AdvancedLassoEngine.smartDuplicateOffset(
      bounds: _selection.bounds,
      pageWidth: host.document.pageWidth,
      pageHeight: host.document.pageHeight,
    );
    final matrix = Transform2D.translation(offset.x, offset.y);

    final newStrokes = <Stroke>[];
    for (final id in _selection.strokeIds) {
      final s = host.document.strokeById(id);
      if (s == null) continue;
      newStrokes.add(
        s
            .transformed(matrix)
            .copyWith(id: _uuid.v4(), zIndex: host.document.allocateZIndex()),
      );
    }

    final unlockedSource = <PageObject>[
      for (final id in _selection.objectIds)
        if (host.pageObjects.lookupPageObject(id) case final o?
            when !o.isLocked)
          o,
    ]..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    var nextObjZ = host.pageObjects.nextObjectZIndex();
    final newObjects = <PageObject>[
      for (final o in unlockedSource)
        AdvancedLassoEngine.transformPageObject(
          o,
          matrix,
        ).copyWithId(_uuid.v4()).copyWithZIndex(nextObjZ++),
    ];

    if (newStrokes.isEmpty && newObjects.isEmpty) return false;

    final newStrokeIds = <String>[for (final s in newStrokes) s.id];
    final newObjectIds = <String>[for (final o in newObjects) o.id];

    host.document.executeCustomAction(
      onApply: () {
        if (newStrokes.isNotEmpty) {
          host.document.insertStrokesInternal(newStrokes);
        }
        if (newObjects.isNotEmpty) {
          host.pageObjects.onAddObjectsForLasso?.call(newObjects);
        }
      },
      onRevert: () {
        if (newStrokeIds.isNotEmpty) {
          host.document.removeStrokeIdsInternal(newStrokeIds);
        }
        if (newObjectIds.isNotEmpty) {
          host.pageObjects.onRemoveObjectsForLasso?.call(newObjectIds);
        }
      },
    );

    final sourceRotation = _selection.orientedBox?.rotationRadians ?? 0.0;
    setSelection(
      strokeIds: newStrokeIds,
      objectIds: newObjectIds,
      rotationRadians: sourceRotation,
    );
    host.diagnostics.value = host.diagnostics.value.copyWith(
      strokeCount: host.document.strokeCount,
      cacheRebuilds: host.inkCache.rebuildCount + 1,
    );
    host.bumpCommittedLayer();
    host.notifyToolbar();
    return true;
  }

  /// Recolors all selected strokes and unlocked shapes/text boxes in ONE
  /// atomic Undo/Redo step.
  bool recolorSelection(int colorArgb, {bool colorFollowsTheme = false}) {
    if (_selection.isEmpty) return false;

    final beforeStrokes = <Stroke>[];
    final afterStrokes = <Stroke>[];
    for (final id in _selection.strokeIds) {
      final s = host.document.strokeById(id);
      if (s == null) continue;
      beforeStrokes.add(s);
      afterStrokes.add(
        s.copyWith(
          style: s.style.copyWith(
            colorArgb: colorArgb,
            colorFollowsTheme: s.style.isHighlighter
                ? false
                : colorFollowsTheme,
          ),
        ),
      );
    }

    final beforeObjects = <PageObject>[];
    final afterObjects = <PageObject>[];
    for (final id in _selection.objectIds) {
      final o = host.pageObjects.lookupPageObject(id);
      if (o == null || o.isLocked) continue;
      if (o is ShapePageObject) {
        beforeObjects.add(o);
        afterObjects.add(
          o.copyWith(
            strokeColorArgb: colorArgb,
            colorFollowsTheme: colorFollowsTheme,
          ),
        );
      } else if (o is TextPageObject) {
        beforeObjects.add(o);
        afterObjects.add(
          o.copyWith(
            colorArgb: colorArgb,
            colorFollowsTheme: colorFollowsTheme,
          ),
        );
      } else if (o is EquationPageObject) {
        beforeObjects.add(o);
        afterObjects.add(
          o.copyWith(
            colorArgb: colorArgb,
            colorFollowsTheme: colorFollowsTheme,
          ),
        );
      } else if (o is TapePageObject) {
        beforeObjects.add(o);
        afterObjects.add(o.copyWith(colorArgb: colorArgb));
      } else if (o is InternalLinkPageObject) {
        beforeObjects.add(o);
        afterObjects.add(o.copyWith(colorArgb: colorArgb));
      }
    }

    if (afterStrokes.isEmpty && afterObjects.isEmpty) return false;

    host.document.executeCustomAction(
      onApply: () {
        if (afterStrokes.isNotEmpty) {
          host.document.replaceStrokesInternal(afterStrokes);
        }
        if (afterObjects.isNotEmpty) {
          host.pageObjects.onUpdateObjectsForLasso?.call(afterObjects);
        }
      },
      onRevert: () {
        if (beforeStrokes.isNotEmpty) {
          host.document.replaceStrokesInternal(beforeStrokes);
        }
        if (beforeObjects.isNotEmpty) {
          host.pageObjects.onUpdateObjectsForLasso?.call(beforeObjects);
        }
      },
    );

    host.bumpCommittedLayer();
    host.notifyToolbar();
    return true;
  }

  /// Locks or unlocks all [PageObject]s in the active Lasso selection in ONE
  /// atomic Undo/Redo step.
  bool setObjectsLocked(bool locked) {
    if (!_selection.hasObjects) return false;
    final before = <PageObject>[];
    final after = <PageObject>[];
    for (final id in _selection.objectIds) {
      final o = host.pageObjects.lookupPageObject(id);
      if (o == null || o.isLocked == locked) continue;
      before.add(o);
      after.add(o.copyWithLocked(locked));
    }
    if (after.isEmpty) return false;

    host.document.executeCustomAction(
      onApply: () => host.pageObjects.onUpdateObjectsForLasso?.call(after),
      onRevert: () => host.pageObjects.onUpdateObjectsForLasso?.call(before),
    );
    refreshSelection();
    host.notifyActiveLayer();
    host.notifyToolbar();
    return true;
  }

  /// Copies all selected strokes & objects into an immutable clipboard snapshot.
  LassoClipboardData? copySelection() {
    if (_selection.isEmpty) return null;
    final strokes = <Stroke>[
      for (final id in _selection.strokeIds) ?host.document.strokeById(id),
    ];
    final objects = <PageObject>[
      for (final id in _selection.objectIds)
        ?host.pageObjects.lookupPageObject(id),
    ];
    if (strokes.isEmpty && objects.isEmpty) return null;
    return LassoClipboardData(
      strokes: strokes,
      objects: objects,
      bounds: _selection.bounds,
      rotationRadians: _selection.orientedBox?.rotationRadians ?? 0.0,
    );
  }

  /// Copies selected strokes & unlocked objects and deletes them in ONE atomic
  /// Undo/Redo step.
  LassoClipboardData? cutSelection({VoidCallback? onClearSelection}) {
    if (_selection.isEmpty) return null;
    final strokes = <Stroke>[
      for (final id in _selection.strokeIds) ?host.document.strokeById(id),
    ];
    final unlockedObjects = <PageObject>[
      for (final id in _selection.objectIds)
        if (host.pageObjects.lookupPageObject(id) case final obj?
            when !obj.isLocked)
          obj,
    ];
    if (strokes.isEmpty && unlockedObjects.isEmpty) return null;
    final clip = LassoClipboardData(
      strokes: strokes,
      objects: unlockedObjects,
      bounds: _selection.bounds,
      rotationRadians: _selection.orientedBox?.rotationRadians ?? 0.0,
    );
    deleteSelection(onClearSelection: onClearSelection);
    return clip;
  }

  /// Pastes [clipboard] onto this page in ONE atomic Undo/Redo step, assigning
  /// fresh UUIDs and selecting the pasted elements immediately.
  bool pasteClipboard(
    LassoClipboardData clipboard, {
    bool applySamePageOffset = true,
  }) {
    if (clipboard.isEmpty) return false;

    Vec2 offset = Vec2.zero;
    if (applySamePageOffset) {
      offset = AdvancedLassoEngine.smartDuplicateOffset(
        bounds: clipboard.bounds,
        pageWidth: host.document.pageWidth,
        pageHeight: host.document.pageHeight,
      );
    } else {
      // Keep pasted selection comfortably inside target page dimensions.
      var dx = 0.0;
      var dy = 0.0;
      if (clipboard.bounds.right > host.document.pageWidth - 8.0) {
        dx = (host.document.pageWidth - 8.0) - clipboard.bounds.right;
      }
      if (clipboard.bounds.left + dx < 8.0) {
        dx = 8.0 - clipboard.bounds.left;
      }
      if (clipboard.bounds.bottom > host.document.pageHeight - 8.0) {
        dy = (host.document.pageHeight - 8.0) - clipboard.bounds.bottom;
      }
      if (clipboard.bounds.top + dy < 8.0) {
        dy = 8.0 - clipboard.bounds.top;
      }
      offset = Vec2(dx, dy);
    }

    final matrix = Transform2D.translation(offset.x, offset.y);
    final pastedStrokes = <Stroke>[
      for (final s in clipboard.strokes)
        s
            .transformed(matrix)
            .copyWith(id: _uuid.v4(), zIndex: host.document.allocateZIndex()),
    ];
    final sortedClipObjects = List<PageObject>.of(clipboard.objects)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    var nextObjZ = host.pageObjects.nextObjectZIndex();
    final pastedObjects = <PageObject>[
      for (final o in sortedClipObjects)
        AdvancedLassoEngine.transformPageObject(
          o.copyWithLocked(false),
          matrix,
        ).copyWithId(_uuid.v4()).copyWithZIndex(nextObjZ++),
    ];

    if (pastedStrokes.isEmpty && pastedObjects.isEmpty) return false;

    final pastedStrokeIds = <String>[for (final s in pastedStrokes) s.id];
    final pastedObjectIds = <String>[for (final o in pastedObjects) o.id];

    host.document.executeCustomAction(
      onApply: () {
        if (pastedStrokes.isNotEmpty) {
          host.document.insertStrokesInternal(pastedStrokes);
        }
        if (pastedObjects.isNotEmpty) {
          host.pageObjects.onAddObjectsForLasso?.call(pastedObjects);
        }
      },
      onRevert: () {
        if (pastedStrokeIds.isNotEmpty) {
          host.document.removeStrokeIdsInternal(pastedStrokeIds);
        }
        if (pastedObjectIds.isNotEmpty) {
          host.pageObjects.onRemoveObjectsForLasso?.call(pastedObjectIds);
        }
      },
    );

    setSelection(
      strokeIds: pastedStrokeIds,
      objectIds: pastedObjectIds,
      rotationRadians: clipboard.rotationRadians,
    );
    host.diagnostics.value = host.diagnostics.value.copyWith(
      strokeCount: host.document.strokeCount,
      cacheRebuilds: host.inkCache.rebuildCount + 1,
    );
    host.bumpCommittedLayer();
    host.notifyToolbar();
    return true;
  }
}
