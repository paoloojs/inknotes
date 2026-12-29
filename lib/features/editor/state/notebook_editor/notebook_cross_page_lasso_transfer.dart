// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../tools/lasso_selection_controller.dart';

/// Atomically transfers an active Lasso selection (strokes and unlocked
/// [PageObject]s) between two pages of the same notebook.
///
/// Locked objects remain untouched on the source page. Both source and target
/// pages record single atomic Undo/Redo entries and update their diagnostics
/// and committed/active layer notifiers.
abstract final class NotebookCrossPageLassoTransfer {
  /// Returns `true` when at least one stroke or unlocked object was transferred
  /// from [sourcePageIndex] to [targetPageIndex].
  static bool transfer({
    required List<EditorPageSession> pages,
    required int sourcePageIndex,
    required int targetPageIndex,
    required Uuid uuid,
    required Future<void> Function(int index) ensurePageLoaded,
    Transform2D? sourceToTargetTransform,
    Vec2 targetOffset = Vec2.zero,
    List<Stroke>? originalStrokesOverride,
    List<PageObject>? originalObjectsOverride,
  }) {
    if (sourcePageIndex < 0 ||
        sourcePageIndex >= pages.length ||
        targetPageIndex < 0 ||
        targetPageIndex >= pages.length ||
        sourcePageIndex == targetPageIndex) {
      return false;
    }

    final sourcePage = pages[sourcePageIndex];
    final targetPage = pages[targetPageIndex];
    final sourceCc = sourcePage.canvasController;
    final targetCc = targetPage.canvasController;
    final sourceDoc = sourceCc.document;
    final targetDoc = targetCc.document;

    final origStrokes = _collectSourceStrokes(
      sourceDoc: sourceDoc,
      selectedStrokeIds: sourceCc.advancedLassoSelection.strokeIds,
      override: originalStrokesOverride,
    );
    final origObjects = _collectUnlockedSourceObjects(
      sourcePage: sourcePage,
      selectedObjectIds: sourceCc.advancedLassoSelection.objectIds,
      override: originalObjectsOverride,
    );
    if (origStrokes.isEmpty && origObjects.isEmpty) return false;

    origStrokes.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    origObjects.sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final finalTransform = computeClampedTransform(
      strokes: origStrokes,
      objects: origObjects,
      targetPage: targetPage,
      sourceToTargetTransform: sourceToTargetTransform,
      targetOffset: targetOffset,
    );

    final wasTargetUnhydrated = !targetPage.isHydrated;

    var currentTransferredStrokes = <Stroke>[
      for (final s in origStrokes)
        s
            .transformed(finalTransform)
            .copyWith(id: uuid.v4(), zIndex: targetDoc.allocateZIndex()),
    ];

    var nextObjZ = targetPage.nextObjectZIndex();
    var currentTransferredObjects = <PageObject>[
      for (final o in origObjects)
        copyPageObjectWithIdAndZIndex(
          AdvancedLassoEngine.transformPageObject(
            o.copyWithLocked(false),
            finalTransform,
          ),
          id: uuid.v4(),
          zIndex: nextObjZ++,
        ),
    ];

    final sourceStrokeIds = <String>[for (final s in origStrokes) s.id];
    final sourceObjectIds = <String>[for (final o in origObjects) o.id];
    final targetStrokeIds = <String>[
      for (final s in currentTransferredStrokes) s.id,
    ];
    final targetObjectIds = <String>[
      for (final o in currentTransferredObjects) o.id,
    ];

    final sourceRotation =
        sourceCc.advancedLassoSelection.orientedBox?.rotationRadians ?? 0.0;
    final targetRotation = LassoObbFitter.nextRotationForTransform(
      sourceRotation,
      finalTransform,
    );

    // 1. Clear source selection and remove strokes + unlocked objects in ONE
    //    atomic Undo/Redo step (reverting restores exact pre-drag snapshots).
    sourceCc.clearLassoSelection();
    if (origObjects.isEmpty) {
      sourceDoc.removeStrokes(sourceStrokeIds);
    } else {
      final restoredSourceObjects = List<PageObject>.unmodifiable(origObjects);
      sourceDoc.removeStrokesWithCustomAction(
        strokeIds: sourceStrokeIds,
        onApply: () {
          sourcePage.removeObjectsByIds(sourceObjectIds);
        },
        onRevert: () {
          sourcePage.restoreObjects(restoredSourceObjects);
        },
      );
    }
    sourceCc.diagnostics.value = sourceCc.diagnostics.value.copyWith(
      strokeCount: sourceDoc.strokeCount,
      cacheRebuilds: sourceCc.inkCache.rebuildCount + 1,
    );
    sourceCc.bumpCommittedLayer();
    sourceCc.notifyActiveLayer();
    sourceCc.notifyToolbar();

    // 2. Insert transformed strokes + objects onto target page in ONE atomic
    //    Undo/Redo step and activate the transferred Lasso selection.
    targetDoc.executeCustomAction(
      onApply: () {
        if (currentTransferredStrokes.isNotEmpty) {
          targetDoc.insertStrokesInternal(currentTransferredStrokes);
        }
        if (currentTransferredObjects.isNotEmpty) {
          targetPage.restoreObjects(currentTransferredObjects);
        }
      },
      onRevert: () {
        if (targetStrokeIds.isNotEmpty) {
          targetDoc.removeStrokeIdsInternal(targetStrokeIds);
        }
        if (targetObjectIds.isNotEmpty) {
          targetPage.removeObjectsByIds(targetObjectIds);
        }
      },
    );
    targetCc.setLassoSelection(
      strokeIds: targetStrokeIds,
      objectIds: targetObjectIds,
      rotationRadians: targetRotation,
    );
    targetCc.diagnostics.value = targetCc.diagnostics.value.copyWith(
      strokeCount: targetDoc.strokeCount,
      cacheRebuilds: targetCc.inkCache.rebuildCount + 1,
    );
    targetCc.bumpCommittedLayer();
    targetCc.notifyToolbar();

    if (wasTargetUnhydrated) {
      final strokeIdSet = targetStrokeIds.toSet();
      final objectIdSet = targetObjectIds.toSet();
      unawaited(
        ensurePageLoaded(targetPageIndex).then((_) {
          if (targetCc.isDisposed) return;
          final promoted = _promoteTransferredAboveHydrated(
            targetPage: targetPage,
            transferredStrokeIds: strokeIdSet,
            transferredObjectIds: objectIdSet,
          );
          if (promoted.strokes != null) {
            currentTransferredStrokes = promoted.strokes!;
          }
          if (promoted.objects != null) {
            currentTransferredObjects = promoted.objects!;
          }
        }),
      );
    }

    return true;
  }

  static ({List<Stroke>? strokes, List<PageObject>? objects})
  _promoteTransferredAboveHydrated({
    required EditorPageSession targetPage,
    required Set<String> transferredStrokeIds,
    required Set<String> transferredObjectIds,
  }) {
    final targetCc = targetPage.canvasController;
    final targetDoc = targetCc.document;
    List<Stroke>? promotedStrokes;
    List<PageObject>? promotedObjects;

    if (transferredStrokeIds.isNotEmpty) {
      var maxOtherZ = -1;
      final mine = <Stroke>[];
      for (final s in targetDoc.strokes) {
        if (transferredStrokeIds.contains(s.id)) {
          mine.add(s);
        } else if (s.zIndex > maxOtherZ) {
          maxOtherZ = s.zIndex;
        }
      }
      if (mine.isNotEmpty && maxOtherZ >= 0) {
        mine.sort((a, b) => a.zIndex.compareTo(b.zIndex));
        if (mine.first.zIndex <= maxOtherZ) {
          var nextZ = maxOtherZ + 1;
          promotedStrokes = <Stroke>[
            for (final s in mine)
              () {
                final allocated = math.max(nextZ, targetDoc.allocateZIndex());
                nextZ = allocated + 1;
                return s.copyWith(zIndex: allocated);
              }(),
          ];
          targetDoc.replaceStrokesInternal(promotedStrokes);
          targetCc.bumpCommittedLayer();
        }
      }
    }

    if (transferredObjectIds.isNotEmpty) {
      var maxOtherObjZ = -1;
      final mine = <PageObject>[];
      for (final o in targetPage.objects) {
        if (transferredObjectIds.contains(o.id)) {
          mine.add(o);
        } else if (o.zIndex > maxOtherObjZ) {
          maxOtherObjZ = o.zIndex;
        }
      }
      if (mine.isNotEmpty && maxOtherObjZ >= 0) {
        mine.sort((a, b) => a.zIndex.compareTo(b.zIndex));
        if (mine.first.zIndex <= maxOtherObjZ) {
          var nextZ = maxOtherObjZ + 1;
          promotedObjects = <PageObject>[
            for (final o in mine) o.copyWithZIndex(nextZ++),
          ];
          targetPage.replaceObjects(promotedObjects);
        }
      }
    }

    return (strokes: promotedStrokes, objects: promotedObjects);
  }

  /// Computes the effective transform to land [strokes] and [objects] inside
  /// [targetPage], clamping the landed bounding box on bounded (non-whiteboard)
  /// pages.
  static Transform2D computeClampedTransform({
    required List<Stroke> strokes,
    required List<PageObject> objects,
    required EditorPageSession targetPage,
    Transform2D? sourceToTargetTransform,
    Vec2 targetOffset = Vec2.zero,
  }) {
    final baseTransform =
        sourceToTargetTransform ??
        Transform2D.translation(targetOffset.x, targetOffset.y);

    var landedBounds = Rect2D.empty;
    for (final s in strokes) {
      landedBounds = landedBounds.union(s.transformed(baseTransform).bounds);
    }
    for (final o in objects) {
      landedBounds = landedBounds.union(
        AdvancedLassoEngine.transformPageObject(o, baseTransform).rotatedBounds,
      );
    }

    if (!targetPage.isWhiteboard && !landedBounds.isEmpty) {
      final clampFix = CrossPageLassoGeometry.clampBoundsDeltaInsidePage(
        bounds: landedBounds,
        pageWidth: targetPage.width,
        pageHeight: targetPage.height,
      );
      if (clampFix != Vec2.zero) {
        return baseTransform.compose(
          Transform2D.translation(clampFix.x, clampFix.y),
        );
      }
    }
    return baseTransform;
  }

  /// Returns a copy of any sealed [PageObject] subtype with updated [id] and
  /// [zIndex].
  static PageObject copyPageObjectWithIdAndZIndex(
    PageObject obj, {
    required String id,
    required int zIndex,
  }) => switch (obj) {
    ShapePageObject s => s.copyWith(id: id, zIndex: zIndex),
    TextPageObject t => t.copyWith(id: id, zIndex: zIndex),
    ImagePageObject img => img.copyWith(id: id, zIndex: zIndex),
    StickyNotePageObject sn => sn.copyWith(id: id, zIndex: zIndex),
    EquationPageObject eq => eq.copyWith(id: id, zIndex: zIndex),
    TapePageObject tape => tape.copyWith(id: id, zIndex: zIndex),
    InternalLinkPageObject link => link.copyWith(id: id, zIndex: zIndex),
  };

  static List<Stroke> _collectSourceStrokes({
    required PageInkDocument sourceDoc,
    required Iterable<String> selectedStrokeIds,
    List<Stroke>? override,
  }) {
    final result = <Stroke>[];
    if (override != null) {
      for (final s in override) {
        if (sourceDoc.strokeById(s.id) != null) {
          result.add(s);
        }
      }
      return result;
    }
    for (final id in selectedStrokeIds) {
      final s = sourceDoc.strokeById(id);
      if (s != null) result.add(s);
    }
    return result;
  }

  static List<PageObject> _collectUnlockedSourceObjects({
    required EditorPageSession sourcePage,
    required Iterable<String> selectedObjectIds,
    List<PageObject>? override,
  }) {
    final result = <PageObject>[];
    if (override != null) {
      for (final o in override) {
        if (!o.isLocked && sourcePage.objectById(o.id) != null) {
          result.add(o);
        }
      }
      return result;
    }
    for (final id in selectedObjectIds) {
      final o = sourcePage.objectById(id);
      if (o != null && !o.isLocked) result.add(o);
    }
    return result;
  }
}
