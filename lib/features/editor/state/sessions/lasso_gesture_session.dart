// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import '../canvas_host.dart';
import '../tools/lasso_selection_controller.dart';
import 'gesture_session.dart';

enum _LassoSubState { draw, drag, resize, rotate }

/// Ephemeral gesture session for Advanced Lasso interactions:
/// Freehand/Rectangular/Tap selection drawing and interactive Drag, Corner
/// Resize, and 15°-snapped Rotation transforms.
final class LassoGestureSession implements GestureSession {
  LassoGestureSession({
    required this.host,
    required this.selectionController,
    required Vec2 startPos,
    required EditorToolState toolState,
    required double zoom,
    required VoidCallback clearSelection,
  }) {
    final currentSel = selectionController.selection;
    if (currentSel.isNotEmpty && currentSel.hasUnlockedContent) {
      final hitHandle = LassoSelectionGeometry.hitTestHandle(
        selection: currentSel,
        pagePos: startPos,
        zoom: zoom,
      );
      if (hitHandle != null) {
        _beginTransform(
          subState: hitHandle == LassoHandleKind.rotateStem
              ? _LassoSubState.rotate
              : _LassoSubState.resize,
          pagePos: startPos,
          handle: hitHandle,
        );
        return;
      }

      if (LassoSelectionGeometry.containsPoint(
        selection: currentSel,
        pagePos: startPos,
      )) {
        _beginTransform(subState: _LassoSubState.drag, pagePos: startPos);
        return;
      }
    }

    clearSelection();
    _subState = _LassoSubState.draw;
    selectionController.lastDrawMode = toolState.lassoMode;
    _filter = toolState.toLassoFilterConfig();
    _drawStartPos = startPos;
    _maxDragDistSq = 0.0;
    _rectPreview = null;
    _trail
      ..clear()
      ..add(startPos);
    host.notifyActiveLayer();
  }

  final CanvasHost host;
  final LassoSelectionController selectionController;

  late _LassoSubState _subState;

  // Draw sub-state fields
  final List<Vec2> _trail = <Vec2>[];
  LassoFilterConfig _filter = const LassoFilterConfig();
  Vec2? _drawStartPos;
  double _maxDragDistSq = 0.0;
  Rect2D? _rectPreview;

  // Transform sub-state fields (drag / resize / rotate)
  final Set<String> _hiddenStrokeIds = <String>{};
  List<Stroke> _transformOriginalStrokes = const <Stroke>[];
  List<PageObject> _transformOriginalObjects = const <PageObject>[];
  Rect2D _transformInitialBounds = Rect2D.empty;
  LassoOrientedBox? _transformInitialOrientedBox;
  Vec2? _transformStartPos;
  LassoHandleKind? _activeHandle;
  Transform2D _liveTransform = Transform2D.identity;
  Vec2 _dragDelta = Vec2.zero;
  double? _liveRotationDegrees;

  List<Vec2> get trail => _trail;
  Rect2D? get rectPreview => _rectPreview;
  Set<String> get hiddenStrokeIds => _hiddenStrokeIds;
  List<Stroke> get draggedStrokes => _transformOriginalStrokes;
  Vec2 get dragDelta => _dragDelta;
  Transform2D get liveTransform => _liveTransform;
  double? get liveRotationDegrees => _liveRotationDegrees;
  bool get hasActivePreview => _trail.isNotEmpty || _rectPreview != null;
  bool get isTransforming =>
      _subState == _LassoSubState.drag ||
      _subState == _LassoSubState.resize ||
      _subState == _LassoSubState.rotate;

  void clearVisualPreview() {
    CrossPageLassoRegistry.clearDragState(host);
    _trail.clear();
    _rectPreview = null;
    _drawStartPos = null;
    _hiddenStrokeIds.clear();
    _transformOriginalStrokes = const <Stroke>[];
    _transformOriginalObjects = const <PageObject>[];
    _liveTransform = Transform2D.identity;
    _dragDelta = Vec2.zero;
    _liveRotationDegrees = null;
  }

  @override
  void update(PointerSample sample) {
    switch (_subState) {
      case _LassoSubState.draw:
        _updateDraw(sample.pagePos);
      case _LassoSubState.drag:
        _updateDrag(sample.pagePos);
      case _LassoSubState.resize:
        _updateResize(sample.pagePos);
      case _LassoSubState.rotate:
        _updateRotate(sample.pagePos);
    }
  }

  @override
  void end(PointerSample sample) {
    switch (_subState) {
      case _LassoSubState.draw:
        _finishDraw();
      case _LassoSubState.drag:
      case _LassoSubState.resize:
      case _LassoSubState.rotate:
        _finishTransform();
    }
  }

  void _clearTransformState() {
    _hiddenStrokeIds.clear();
    _transformOriginalStrokes = const <Stroke>[];
    _transformOriginalObjects = const <PageObject>[];
    _transformStartPos = null;
    _activeHandle = null;
    _liveTransform = Transform2D.identity;
    _dragDelta = Vec2.zero;
    _liveRotationDegrees = null;
  }

  @override
  void cancel() {
    switch (_subState) {
      case _LassoSubState.draw:
        _trail.clear();
        _drawStartPos = null;
        _rectPreview = null;
        _maxDragDistSq = 0.0;
      case _LassoSubState.drag:
      case _LassoSubState.resize:
      case _LassoSubState.rotate:
        CrossPageLassoRegistry.clearDragState(host);
        if (_transformOriginalObjects.isNotEmpty) {
          host.pageObjects.onUpdateObjectsForLasso?.call(
            _transformOriginalObjects,
          );
        }
        _clearTransformState();
        host.bumpCommittedLayer();
        host.notifyToolbar();
    }
  }

  void _beginTransform({
    required _LassoSubState subState,
    required Vec2 pagePos,
    LassoHandleKind? handle,
  }) {
    final currentSel = selectionController.selection;
    _subState = subState;
    _transformStartPos = pagePos;
    _activeHandle = handle;
    _transformInitialBounds = currentSel.bounds;
    _transformInitialOrientedBox = currentSel.orientedBox;
    _liveTransform = Transform2D.identity;
    _dragDelta = Vec2.zero;
    _liveRotationDegrees = subState == _LassoSubState.rotate ? 0.0 : null;

    _hiddenStrokeIds
      ..clear()
      ..addAll(currentSel.strokeIds);
    _transformOriginalStrokes = <Stroke>[
      for (final id in currentSel.strokeIds) ?host.document.strokeById(id),
    ];
    if (currentSel.objectIds.isEmpty) {
      _transformOriginalObjects = const <PageObject>[];
    } else {
      final objectsById = <String, PageObject>{
        for (final obj in host.pageObjects.currentPageObjects) obj.id: obj,
      };
      _transformOriginalObjects = <PageObject>[
        for (final id in currentSel.objectIds)
          if (objectsById[id] case final obj? when !obj.isLocked) obj,
      ];
    }

    if (subState == _LassoSubState.drag) {
      _notifyCrossPageDragOverlay();
    }

    host.bumpCommittedLayer();
    host.notifyActiveLayer();
    host.notifyToolbar();
  }

  void _updateDraw(Vec2 pagePos) {
    final start = _drawStartPos;
    if (start != null) {
      final dSq = start.distanceSquaredTo(pagePos);
      if (dSq > _maxDragDistSq) _maxDragDistSq = dSq;
    }

    if (selectionController.lastDrawMode == LassoMode.rectangular) {
      if (start != null) {
        _rectPreview = Rect2D.fromPoints(start, pagePos);
        host.notifyActiveLayer();
      }
      return;
    }

    if (_trail.isEmpty || _trail.last.distanceSquaredTo(pagePos) >= 9.0) {
      _trail.add(pagePos);
      host.notifyActiveLayer();
    }
  }

  void _finishDraw() {
    final start = _drawStartPos;
    final wasTap =
        _maxDragDistSq <
        AdvancedLassoEngine.tapSlopPt * AdvancedLassoEngine.tapSlopPt;
    if (wasTap && start != null) {
      selectionController.replaceSelection(
        AdvancedLassoEngine.selectByTap(
          point: start,
          index: host.document.spatialIndex,
          objects: host.pageObjects.currentPageObjects,
          filter: _filter,
        ),
      );
    } else if (selectionController.lastDrawMode == LassoMode.rectangular &&
        _rectPreview != null) {
      selectionController.replaceSelection(
        AdvancedLassoEngine.selectRectangular(
          rect: _rectPreview!,
          index: host.document.spatialIndex,
          objects: host.pageObjects.currentPageObjects,
          filter: _filter,
        ),
      );
    } else if (_trail.length >= 3) {
      selectionController.replaceSelection(
        AdvancedLassoEngine.selectFreehand(
          polygon: _trail,
          index: host.document.spatialIndex,
          objects: host.pageObjects.currentPageObjects,
          filter: _filter,
        ),
      );
    }

    _trail.clear();
    _drawStartPos = null;
    _rectPreview = null;
    _maxDragDistSq = 0.0;
    host.notifyActiveLayer();
    host.notifyToolbar();
  }

  void _updateDrag(Vec2 pagePos) {
    final start = _transformStartPos;
    if (start == null) return;
    _dragDelta = pagePos - start;
    _liveTransform = Transform2D.translation(_dragDelta.x, _dragDelta.y);
    _applyLiveObjectsTransform();
    _notifyCrossPageDragOverlay();
    host.notifyActiveLayer();
  }

  void _notifyCrossPageDragOverlay() {
    if (_subState != _LassoSubState.drag) return;
    final currentSel = selectionController.selection;
    if (currentSel.isEmpty) return;
    CrossPageLassoRegistry.notifyDragState(
      host,
      CrossPageLassoDragState(
        sourceHost: host,
        selectionBounds: _transformInitialBounds,
        orientedBox: _transformInitialOrientedBox,
        dragDelta: _dragDelta,
        liveTransform: _liveTransform,
        draggedStrokes: _transformOriginalStrokes,
        draggedObjects: _transformOriginalObjects,
        zoomHint: selectionController.zoomHint,
        hasLockedObjects: currentSel.hasLockedObjects,
        allObjectsLocked: currentSel.allObjectsLocked,
      ),
    );
  }

  void _updateResize(Vec2 pagePos) {
    final handle = _activeHandle;
    if (handle == null) return;
    _liveTransform = LassoSelectionGeometry.computeCornerResizeTransform(
      initialBounds: _transformInitialBounds,
      orientedBox: _transformInitialOrientedBox,
      draggedCorner: handle,
      pointerPos: pagePos,
    );
    _applyLiveObjectsTransform();
    host.notifyActiveLayer();
  }

  void _updateRotate(Vec2 pagePos) {
    final start = _transformStartPos;
    if (start == null) return;
    final rot = LassoSelectionGeometry.computeRotationTransform(
      initialBounds: _transformInitialBounds,
      orientedBox: _transformInitialOrientedBox,
      dragStartPos: start,
      currentPos: pagePos,
    );
    _liveTransform = rot.matrix;
    _liveRotationDegrees = rot.snappedRadians * 180.0 / math.pi;
    _applyLiveObjectsTransform();
    host.notifyActiveLayer();
  }

  void _applyLiveObjectsTransform() {
    if (_transformOriginalObjects.isEmpty) return;
    final transformed = <PageObject>[
      for (final obj in _transformOriginalObjects)
        AdvancedLassoEngine.transformPageObject(obj, _liveTransform),
    ];
    host.pageObjects.onUpdateObjectsForLasso?.call(transformed);
  }

  void _finishTransform() {
    final subState = _subState;
    var effectiveMatrix = _liveTransform;
    final delta = _dragDelta;
    final initialBounds = _transformInitialBounds;
    final origStrokes = _transformOriginalStrokes;
    final origObjects = _transformOriginalObjects;

    CrossPageLassoRegistry.clearDragState(host);
    _clearTransformState();

    if (subState == _LassoSubState.drag &&
        (origStrokes.isNotEmpty || origObjects.isNotEmpty)) {
      final binding = CrossPageLassoRegistry.bindingFor(host);
      final transferred =
          binding?.onResolveDropTransfer?.call(
            initialBounds: initialBounds,
            dragDelta: delta,
            originalStrokes: origStrokes,
            originalObjects: origObjects,
          ) ??
          false;
      if (transferred) {
        host.inkCache.releaseLassoPicture();
        return;
      }

      if (!(binding?.isWhiteboard ?? false) && !initialBounds.isEmpty) {
        final safeDelta = CrossPageLassoGeometry.clampOutOfBoundsDragDelta(
          initialBounds: initialBounds,
          dragDelta: delta,
          pageWidth: host.document.pageWidth,
          pageHeight: host.document.pageHeight,
        );
        if (safeDelta != delta) {
          effectiveMatrix = Transform2D.translation(safeDelta.x, safeDelta.y);
        }
      }
    }

    final isIdentity =
        (effectiveMatrix.a - 1.0).abs() < 1e-4 &&
        effectiveMatrix.b.abs() < 1e-4 &&
        effectiveMatrix.c.abs() < 1e-4 &&
        (effectiveMatrix.d - 1.0).abs() < 1e-4 &&
        effectiveMatrix.tx.abs() < 0.25 &&
        effectiveMatrix.ty.abs() < 0.25;
    if (!isIdentity && (origStrokes.isNotEmpty || origObjects.isNotEmpty)) {
      if (origObjects.isEmpty) {
        host.document.transformStrokes(
          origStrokes.map((s) => s.id),
          effectiveMatrix,
        );
      } else {
        final afterStrokes = <Stroke>[
          for (final s in origStrokes) s.transformed(effectiveMatrix),
        ];
        final afterObjects = <PageObject>[
          for (final o in origObjects)
            AdvancedLassoEngine.transformPageObject(o, effectiveMatrix),
        ];
        // Apply final stroke & object transforms atomically in one Undo/Redo step.
        if (afterStrokes.isNotEmpty) {
          host.document.replaceStrokesInternal(afterStrokes);
        }
        host.pageObjects.onUpdateObjectsForLasso?.call(afterObjects);
        host.document.pushAppliedCustomAction(
          onApply: () {
            if (afterStrokes.isNotEmpty) {
              host.document.replaceStrokesInternal(afterStrokes);
            }
            if (afterObjects.isNotEmpty) {
              host.pageObjects.onUpdateObjectsForLasso?.call(afterObjects);
            }
          },
          onRevert: () {
            if (origStrokes.isNotEmpty) {
              host.document.replaceStrokesInternal(origStrokes);
            }
            if (origObjects.isNotEmpty) {
              host.pageObjects.onUpdateObjectsForLasso?.call(origObjects);
            }
          },
        );
      }

      selectionController.refreshSelection();
    } else if (origObjects.isNotEmpty) {
      // Snap objects back cleanly if transform ended at identity (e.g. 0° snap).
      host.pageObjects.onUpdateObjectsForLasso?.call(origObjects);
    }

    host.bumpCommittedLayer();
    host.notifyActiveLayer();
    host.notifyToolbar();
  }
}
