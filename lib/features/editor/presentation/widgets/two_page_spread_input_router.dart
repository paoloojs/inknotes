import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../domain/stylus_gesture_policy.dart';
import '../../rendering/input_router.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport_controller.dart';
import 'two_page_spread_camera.dart';
import 'two_page_spread_surface.dart';

/// Dedicated pointer and gesture router for [TwoPageSpreadView].
///
/// Routes stylus/pen/eraser/lasso/shape/object interactions to whichever page
/// in the spread is hit while driving 60/120Hz camera pan/pinch/wheel gestures
/// through [TwoPageSpreadCamera] with zero widget `setState()`.
class TwoPageSpreadInputRouter {
  TwoPageSpreadInputRouter({
    required this.camera,
    required this.readNotebook,
    required this.readToolState,
    required this.readSelectedObjectId,
    required this.readStylusSideButtonController,
    required this.onReturnToPreviousWritingTool,
    required this.onSelectObject,
    required this.readMultiFingerUndo,
    required this.readMultiFingerRedo,
  });

  static const double _spawnTapSlopPx = InputRouter.spawnTapSlopPx;

  final TwoPageSpreadCamera camera;
  final NotebookEditorController Function() readNotebook;
  final EditorToolState Function() readToolState;
  final String? Function() readSelectedObjectId;
  final StylusSideButtonController Function() readStylusSideButtonController;
  final VoidCallback onReturnToPreviousWritingTool;
  final ValueChanged<String?> onSelectObject;
  final VoidCallback? Function() readMultiFingerUndo;
  final VoidCallback? Function() readMultiFingerRedo;

  final ValueNotifier<bool> isMousePanning = ValueNotifier<bool>(false);
  final StylusPalmCooldownTracker _palmCooldownTracker =
      StylusPalmCooldownTracker();
  final MultiFingerTapRecognizer _multiFingerTapRecognizer =
      MultiFingerTapRecognizer();

  final Map<int, Offset> _touchPointers = <int, Offset>{};
  final Set<int> _objectClaimedPointers = <int>{};
  final CardinalScrollAxisLocker _scrollAxisLocker = CardinalScrollAxisLocker();
  int? _mousePanPointerId;
  Offset? _lastMousePanPos;
  PageSlot? _activeGestureSlot;
  EditorPageSession? _hoveredEraserPage;
  EditorPageSession? _hoveredPolylinePage;
  bool _stylusDown = false;
  bool _touchInteractionActive = false;
  bool _mousePanInteractionActive = false;

  // Deferred tap-to-spawn state for TextBox / StickyNote / StudyTape.
  int? _pendingSpawnPointerId;
  Offset? _pendingSpawnStartLocalPos;
  PageSlot? _pendingSpawnSlot;
  Vec2? _pendingSpawnPagePos;

  NotebookEditorController get _notebook => readNotebook();
  bool get _isWhiteboard => _notebook.isWhiteboard;
  CardinalScrollAxisLocker get scrollAxisLocker => _scrollAxisLocker;
  StylusSideButtonController get _stylusSideButtonController =>
      readStylusSideButtonController();

  static bool _isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  static bool _isTapSpawnMode(EditorActiveMode mode) =>
      mode == EditorActiveMode.textBox ||
      mode == EditorActiveMode.stickyNote ||
      mode == EditorActiveMode.studyTape;

  static bool _isSpacePressed() =>
      HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space);

  static bool _isCtrlPressed() =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  static bool _isShiftPressed() => HardwareKeyboard.instance.isShiftPressed;

  void claimObjectPointer(int pointerId, {required int pageIndex}) {
    _objectClaimedPointers.add(pointerId);
    if (pageIndex != _notebook.currentPageIndex) {
      _notebook.setCurrentPageIndexFromScroll(pageIndex);
    }
  }

  void _bindPageCallbacks(EditorPageSession page) {
    final bridge = page.canvasController.pageObjects;
    bridge.onShapeCreated = (shape) {
      final positioned = shape.copyWith(zIndex: page.nextObjectZIndex());
      page.addObjectUndoable(positioned);
      onSelectObject(positioned.id);
    };
    bridge.onEraseGestureCompleted =
        ({required bool didErase, required bool wasForcedEraser}) {
          if (wasForcedEraser) return;
          final toolState = readToolState();
          if (toolState.activeMode == EditorActiveMode.strokeEraser &&
              toolState.eraserAutoDeselect) {
            clearHoverCursor();
            onReturnToPreviousWritingTool();
          }
        };
  }

  void _beginTouchInteraction() {
    if (!_touchInteractionActive) {
      _touchInteractionActive = true;
      camera.beginInteraction();
    }
  }

  void _endTouchInteractionIfIdle() {
    if (_touchPointers.isEmpty && _touchInteractionActive) {
      _touchInteractionActive = false;
      camera.endInteraction();
    }
  }

  void _registerTouchPointer(int pointerId, Offset localPosition) {
    _touchPointers[pointerId] = localPosition;
    _scrollAxisLocker.reset();
  }

  void _beginMousePan(int pointerId, Offset localPosition) {
    _scrollAxisLocker.reset();
    _mousePanPointerId = pointerId;
    _lastMousePanPos = localPosition;
    isMousePanning.value = true;
    if (!_mousePanInteractionActive) {
      _mousePanInteractionActive = true;
      camera.beginInteraction();
    }
  }

  void _endMousePan() {
    _mousePanPointerId = null;
    _lastMousePanPos = null;
    isMousePanning.value = false;
    _scrollAxisLocker.reset();
    if (_mousePanInteractionActive) {
      _mousePanInteractionActive = false;
      camera.endInteraction();
    }
  }

  void _cancelPendingSpawn() {
    _pendingSpawnPointerId = null;
    _pendingSpawnStartLocalPos = null;
    _pendingSpawnSlot = null;
    _pendingSpawnPagePos = null;
  }

  void handlePointerDown(PointerDownEvent event) {
    if (!_notebook.hasPages) return;

    final nowMicros = event.timeStamp.inMicroseconds;
    final kind = event.kind;
    final isStylus = _isStylusKind(kind);

    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      _multiFingerTapRecognizer.invalidate();
    }

    if (_objectClaimedPointers.contains(event.pointer)) {
      _cancelPendingSpawn();
      return;
    }

    if (_pendingSpawnPointerId != null &&
        _pendingSpawnPointerId != event.pointer) {
      _cancelPendingSpawn();
    }

    final rawToolState = readToolState();

    // Read-Only Mode: pan & pinch-zoom only.
    if (rawToolState.readOnlyMode) {
      _cancelPendingSpawn();
      clearHoverCursor();
      _multiFingerTapRecognizer.reset();
      if (isStylus) {
        _stylusSideButtonController.updateFromPointerButtons(
          buttons: event.buttons,
          configuredAction: rawToolState.stylusSideButtonAction,
          readOnly: true,
        );
      }
      if (kind == PointerDeviceKind.touch) {
        _registerTouchPointer(event.pointer, event.localPosition);
        _beginTouchInteraction();
        return;
      }
      if (kind == PointerDeviceKind.mouse &&
          (event.buttons &
                  (kPrimaryMouseButton |
                      kMiddleMouseButton |
                      kSecondaryMouseButton)) ==
              0) {
        return;
      }
      _beginMousePan(event.pointer, event.localPosition);
      return;
    }

    // Touch palm-cooldown suppression & multi-finger tap recognition.
    if (kind == PointerDeviceKind.touch) {
      if (_stylusDown ||
          _palmCooldownTracker.shouldSuppressTouch(
            nowMicros,
            cooldownMs: rawToolState.palmCooldownMs,
          )) {
        _notebook.currentPage.canvasController.recordRejectedTouch();
        return;
      }
      if (rawToolState.multiFingerUndoRedoEnabled) {
        _multiFingerTapRecognizer.onTouchDown(
          event.pointer,
          event.localPosition.dx,
          event.localPosition.dy,
          nowMicros,
        );
      } else {
        _multiFingerTapRecognizer.reset();
      }
    }

    // Stylus barrel/side button hold latch.
    final EditorToolState effectiveToolState;
    if (isStylus) {
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
      effectiveToolState = _stylusSideButtonController.effectiveToolState(
        rawToolState,
      );
    } else {
      effectiveToolState = rawToolState;
    }

    // Desktop mouse pan: middle/right drag or Space+left drag.
    if (kind == PointerDeviceKind.mouse) {
      final isMiddleOrRight =
          (event.buttons & kMiddleMouseButton) != 0 ||
          (event.buttons & kSecondaryMouseButton) != 0;
      if (isMiddleOrRight || _isSpacePressed()) {
        _cancelPendingSpawn();
        _beginMousePan(event.pointer, event.localPosition);
        return;
      }
      if ((event.buttons & kPrimaryMouseButton) == 0) return;
    }

    final spreadPos = camera.viewportToSpread(event.localPosition);
    final edgeSlop = effectiveToolState.activeMode == EditorActiveMode.lasso
        ? (44.0 / camera.scale.clamp(0.5, 3.0))
        : 14.0;
    final targetSlot = camera.hitTestSpreadSlot(spreadPos, edgeSlop: edgeSlop);

    final rawSelectedId = readSelectedObjectId();
    final hadSelectedObject =
        rawSelectedId != null &&
        _notebook.pages.any((p) => p.objectById(rawSelectedId) != null);
    if (rawSelectedId != null && !hadSelectedObject) {
      onSelectObject(null);
    }

    if (targetSlot != null) {
      final page = targetSlot.page;
      final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);

      if (!page.canvasController.polylineDraft.isActive &&
          (effectiveToolState.activeMode.isObjectTool || hadSelectedObject) &&
          SpreadObjectInteractionHelper.hitsAnyObject(
            page: page,
            pagePos: pagePos,
            selectedObjectId: rawSelectedId,
            scale: camera.scale,
          )) {
        if (targetSlot.index != _notebook.currentPageIndex) {
          _notebook.setCurrentPageIndexFromScroll(targetSlot.index);
        }
        return;
      }

      if (hadSelectedObject) {
        FocusManager.instance.primaryFocus?.unfocus();
        onSelectObject(null);
      }

      if (_isTapSpawnMode(effectiveToolState.activeMode)) {
        if (kind == PointerDeviceKind.touch) {
          _registerTouchPointer(event.pointer, event.localPosition);
          if (_stylusDown || _touchPointers.length >= 2) {
            _cancelPendingSpawn();
            _beginTouchInteraction();
            return;
          }
        }
        if (hadSelectedObject) return;
        if (pagePos.x >= 0 &&
            pagePos.x <= page.width &&
            pagePos.y >= 0 &&
            pagePos.y <= page.height) {
          _pendingSpawnPointerId = event.pointer;
          _pendingSpawnStartLocalPos = event.localPosition;
          _pendingSpawnSlot = targetSlot;
          _pendingSpawnPagePos = pagePos;
        }
        return;
      }
    } else if (hadSelectedObject) {
      FocusManager.instance.primaryFocus?.unfocus();
      onSelectObject(null);
    }

    if (_isTapSpawnMode(effectiveToolState.activeMode)) {
      if (kind == PointerDeviceKind.touch && !_stylusDown) {
        _registerTouchPointer(event.pointer, event.localPosition);
        _beginTouchInteraction();
      }
      return;
    }

    // Palm rejection ON: touch always pans/zooms the spread.
    if (kind == PointerDeviceKind.touch &&
        effectiveToolState.rejectTouchForDrawing) {
      final page = targetSlot?.page ?? _notebook.currentPage;
      page.canvasController.recordRejectedTouch();
      _registerTouchPointer(event.pointer, event.localPosition);
      _beginTouchInteraction();
      return;
    }

    if (targetSlot == null) {
      if (kind == PointerDeviceKind.touch) {
        _registerTouchPointer(event.pointer, event.localPosition);
        _beginTouchInteraction();
      }
      return;
    }

    // Activate hit page in-place without resetting spread camera zoom/pan.
    if (targetSlot.index != _notebook.currentPageIndex) {
      _notebook.setCurrentPageIndexFromScroll(targetSlot.index);
    }

    final page = targetSlot.page;
    final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);
    _bindPageCallbacks(page);

    if (isStylus) {
      final prevSlot = _activeGestureSlot;
      final prevPtrId = prevSlot?.page.canvasController.activePointerId;
      if (prevSlot != null && prevPtrId != null && prevPtrId != event.pointer) {
        prevSlot.page.canvasController.cancelPointer(prevPtrId);
      }
      _stylusDown = true;
      _touchPointers.clear();
      _scrollAxisLocker.reset();
      _endTouchInteractionIfIdle();
      _activeGestureSlot = targetSlot;
      final forceEraser =
          kind == PointerDeviceKind.invertedStylus ||
          _stylusSideButtonController.currentLatch ==
              StylusSideButtonAction.eraser;
      page.canvasController.startPointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: InputRouter.normalizePressure(event),
        hasHardwarePressure: InputRouter.hasHardwarePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: nowMicros,
        kind: kind,
        toolState: effectiveToolState,
        forceEraser: forceEraser,
        zoom: camera.scale,
        rawPressure: event.pressure,
        pressureMin: event.pressureMin,
        pressureMax: event.pressureMax,
      );
      if (page.canvasController.activePointerId == null) {
        _activeGestureSlot = null;
      }
      return;
    }

    // Touch when palm rejection is OFF: 1 finger draws, 2+ fingers pan/zoom.
    if (kind == PointerDeviceKind.touch) {
      _registerTouchPointer(event.pointer, event.localPosition);
      if (_touchPointers.length >= 2) {
        final activeSlot = _activeGestureSlot;
        final activeId = activeSlot?.page.canvasController.activePointerId;
        if (activeSlot != null && activeId != null) {
          activeSlot.page.canvasController.cancelPointer(activeId);
        }
        _activeGestureSlot = null;
        _beginTouchInteraction();
        return;
      }
    }

    _activeGestureSlot = targetSlot;
    page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: InputRouter.normalizePressure(event),
      hasHardwarePressure: InputRouter.hasHardwarePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: nowMicros,
      kind: kind,
      toolState: effectiveToolState,
      zoom: camera.scale,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
    if (page.canvasController.activePointerId == null) {
      _activeGestureSlot = null;
    }
  }

  void handlePointerMove(PointerMoveEvent event) {
    final nowMicros = event.timeStamp.inMicroseconds;
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      final rawToolState = readToolState();
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
    }

    if (_objectClaimedPointers.contains(event.pointer)) {
      return;
    }

    if (event.kind == PointerDeviceKind.touch) {
      final rawToolState = readToolState();
      if (rawToolState.readOnlyMode ||
          !rawToolState.multiFingerUndoRedoEnabled) {
        _multiFingerTapRecognizer.reset();
      } else {
        _multiFingerTapRecognizer.onTouchMove(
          event.pointer,
          event.localPosition.dx,
          event.localPosition.dy,
          nowMicros,
        );
      }
    }

    if (_pendingSpawnPointerId != null) {
      if (_touchPointers.length >= 2) {
        _cancelPendingSpawn();
      } else if (_pendingSpawnPointerId == event.pointer &&
          _pendingSpawnStartLocalPos != null) {
        final dist =
            (event.localPosition - _pendingSpawnStartLocalPos!).distance;
        if (dist >= _spawnTapSlopPx) {
          _cancelPendingSpawn();
        } else if (event.kind == PointerDeviceKind.touch) {
          return;
        }
      }
    }

    if (_mousePanPointerId == event.pointer && _lastMousePanPos != null) {
      final rawDelta = event.localPosition - _lastMousePanPos!;
      _lastMousePanPos = event.localPosition;
      final toolState = readToolState();
      final delta = _scrollAxisLocker.filterDelta(
        rawDelta,
        enabled: toolState.lockScrollAxisAtFitZoom,
        isWhiteboard: _isWhiteboard,
        currentScale: camera.scale,
        fitScale: camera.currentFitScale,
      );
      if (delta != Offset.zero) {
        camera.panBy(delta);
      }
      return;
    }

    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;

    if (event.kind == PointerDeviceKind.touch &&
        _touchPointers.containsKey(event.pointer) &&
        activeController?.activePointerId != event.pointer) {
      if (_stylusDown) return;

      _beginTouchInteraction();
      final prevPos = _touchPointers[event.pointer]!;
      final nextPos = event.localPosition;

      if (_touchPointers.length == 1) {
        _touchPointers[event.pointer] = nextPos;
        final toolState = readToolState();
        final delta = _scrollAxisLocker.filterDelta(
          nextPos - prevPos,
          enabled: toolState.lockScrollAxisAtFitZoom,
          isWhiteboard: _isWhiteboard,
          currentScale: camera.scale,
          fitScale: camera.currentFitScale,
        );
        if (delta != Offset.zero) {
          camera.panBy(delta);
        }
        return;
      }

      if (_touchPointers.length >= 2) {
        final otherEntry = _touchPointers.entries.firstWhere(
          (e) => e.key != event.pointer,
        );
        final otherPos = otherEntry.value;

        final prevCenter = (prevPos + otherPos) * 0.5;
        final nextCenter = (nextPos + otherPos) * 0.5;
        final prevDist = (prevPos - otherPos).distance;
        final nextDist = (nextPos - otherPos).distance;

        _touchPointers[event.pointer] = nextPos;

        final scaleDelta = prevDist > 10.0
            ? (nextDist / prevDist).clamp(0.85, 1.18)
            : 1.0;
        final toolState = readToolState();
        final projectedScale = camera.isZoomLocked
            ? camera.scale
            : (camera.scale * scaleDelta).clamp(
                ViewportController.minScale,
                ViewportController.maxScale,
              );
        final filteredPan = _scrollAxisLocker.filterDelta(
          nextCenter - prevCenter,
          enabled: toolState.lockScrollAxisAtFitZoom,
          isWhiteboard: _isWhiteboard,
          currentScale: projectedScale,
          fitScale: camera.currentFitScale,
        );
        camera.pinchZoom(
          prevCenter: prevCenter,
          nextCenter: prevCenter + filteredPan,
          scaleDelta: scaleDelta,
        );
        return;
      }
    }

    if (activeSlot != null &&
        activeController != null &&
        activeController.activePointerId == event.pointer) {
      final pagePos = ViewportController.stripToPage(
        camera.viewportToSpread(event.localPosition),
        activeSlot,
      );
      activeController.updatePointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: InputRouter.normalizePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: nowMicros,
        kind: event.kind,
        rawPressure: event.pressure,
        pressureMin: event.pressureMin,
        pressureMax: event.pressureMax,
      );
    }
  }

  void handlePointerUp(PointerUpEvent event) {
    final nowMicros = event.timeStamp.inMicroseconds;
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      final rawToolState = readToolState();
      _stylusSideButtonController.releasePointerLatch(
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
    }

    if (_objectClaimedPointers.remove(event.pointer)) {
      if (isStylus) {
        _stylusDown = false;
      }
      return;
    }

    if (_mousePanPointerId == event.pointer) {
      _endMousePan();
      return;
    }

    if (_touchPointers.remove(event.pointer) != null) {
      _scrollAxisLocker.reset();
    }
    _endTouchInteractionIfIdle();

    if (isStylus) {
      _stylusDown = false;
    }

    if (event.kind == PointerDeviceKind.touch) {
      final rawToolState = readToolState();
      if (rawToolState.readOnlyMode ||
          !rawToolState.multiFingerUndoRedoEnabled) {
        _multiFingerTapRecognizer.reset();
      } else {
        final tapResult = _multiFingerTapRecognizer.onTouchUp(
          event.pointer,
          event.localPosition.dx,
          event.localPosition.dy,
          nowMicros,
        );
        if (tapResult != null && _notebook.hasPages) {
          if (tapResult == MultiFingerTapResult.undo) {
            (readMultiFingerUndo() ??
                _notebook.currentPage.canvasController.undo)();
          } else if (tapResult == MultiFingerTapResult.redo) {
            (readMultiFingerRedo() ??
                _notebook.currentPage.canvasController.redo)();
          }
        }
      }
    }

    if (_pendingSpawnPointerId == event.pointer) {
      final slot = _pendingSpawnSlot;
      final pagePos = _pendingSpawnPagePos;
      final startLocal = _pendingSpawnStartLocalPos;
      _cancelPendingSpawn();

      final movedTooFar =
          startLocal != null &&
          (event.localPosition - startLocal).distance >= _spawnTapSlopPx;
      if (!movedTooFar &&
          _touchPointers.isEmpty &&
          slot != null &&
          pagePos != null) {
        final toolState = readToolState();
        if (_isTapSpawnMode(toolState.activeMode)) {
          if (slot.index != _notebook.currentPageIndex) {
            _notebook.setCurrentPageIndexFromScroll(slot.index);
          }
          SpreadObjectInteractionHelper.spawnTextOrSticky(
            page: slot.page,
            pagePos: pagePos,
            toolState: toolState,
            onSelectObject: onSelectObject,
          );
        }
      }
      return;
    }

    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;
    if (activeSlot != null &&
        activeController != null &&
        activeController.activePointerId == event.pointer) {
      final pagePos = ViewportController.stripToPage(
        camera.viewportToSpread(event.localPosition),
        activeSlot,
      );
      activeController.endPointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: InputRouter.normalizePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: nowMicros,
      );
      _activeGestureSlot = null;
    }
  }

  void handlePointerCancel(PointerCancelEvent event) {
    final nowMicros = event.timeStamp.inMicroseconds;
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      final rawToolState = readToolState();
      _stylusSideButtonController.releasePointerLatch(
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
    }

    _objectClaimedPointers.remove(event.pointer);
    if (_pendingSpawnPointerId == event.pointer) {
      _cancelPendingSpawn();
    }
    if (_mousePanPointerId == event.pointer) {
      _endMousePan();
    }
    if (_touchPointers.remove(event.pointer) != null) {
      _scrollAxisLocker.reset();
    }
    _endTouchInteractionIfIdle();

    if (event.kind == PointerDeviceKind.touch) {
      _multiFingerTapRecognizer.onTouchCancel(event.pointer);
    }
    if (isStylus) {
      _stylusDown = false;
    }
    final activeSlot = _activeGestureSlot;
    if (activeSlot != null) {
      activeSlot.page.canvasController.cancelPointer(event.pointer);
      _activeGestureSlot = null;
    }
  }

  void handlePointerHover(PointerHoverEvent event) {
    if (!_notebook.hasPages) {
      clearHoverCursor();
      return;
    }
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(event.timeStamp.inMicroseconds);
    }
    final toolState = readToolState();
    if (isStylus) {
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: toolState.stylusSideButtonAction,
        readOnly: toolState.readOnlyMode,
      );
    }
    if (toolState.readOnlyMode || isMousePanning.value) {
      clearHoverCursor();
      return;
    }
    final effectiveToolState = isStylus
        ? _stylusSideButtonController.effectiveToolState(toolState)
        : toolState;

    final showPolylineHover =
        effectiveToolState.activeMode == EditorActiveMode.shape &&
        effectiveToolState.selectedShapeKind == PresetShapeKind.polyline;
    if (showPolylineHover) {
      _clearEraserHoverOnly();
      final spreadPos = camera.viewportToSpread(event.localPosition);
      final targetSlot = camera.hitTestSpreadSlot(spreadPos, edgeSlop: 14.0);
      if (targetSlot == null) {
        _clearPolylineHoverOnly();
        return;
      }
      final page = targetSlot.page;
      if (_hoveredPolylinePage != null && _hoveredPolylinePage != page) {
        _hoveredPolylinePage!.canvasController.polylineDraft.updateHover(null);
      }
      _hoveredPolylinePage = page;
      final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);
      page.canvasController.polylineDraft.updateHover(pagePos);
      return;
    }

    _clearPolylineHoverOnly();

    final showEraserHover =
        effectiveToolState.activeMode == EditorActiveMode.strokeEraser ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (!showEraserHover) {
      _clearEraserHoverOnly();
      return;
    }

    final spreadPos = camera.viewportToSpread(event.localPosition);
    final targetSlot = camera.hitTestSpreadSlot(spreadPos, edgeSlop: 14.0);
    if (targetSlot == null) {
      _clearEraserHoverOnly();
      return;
    }

    final page = targetSlot.page;
    if (_hoveredEraserPage != null && _hoveredEraserPage != page) {
      _hoveredEraserPage!.canvasController.clearEraserHover();
    }
    _hoveredEraserPage = page;
    final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);
    page.canvasController.updateEraserHover(
      pagePos,
      radius: effectiveToolState.eraserRadius,
      mode: effectiveToolState.eraserMode,
    );
  }

  void handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      if (_isCtrlPressed() && !camera.isZoomLocked) {
        final zoomFactor = math.exp(-event.scrollDelta.dy * 0.0022);
        camera.zoomAround(event.localPosition, zoomFactor);
      } else {
        final delta = _isShiftPressed()
            ? Offset(event.scrollDelta.dy, event.scrollDelta.dx)
            : event.scrollDelta;
        camera.panBy(-delta);
      }
    } else if (event is PointerScaleEvent) {
      camera.zoomAround(event.localPosition, event.scale);
    }
  }

  void clearHoverCursor() {
    _clearEraserHoverOnly();
    _clearPolylineHoverOnly();
  }

  void _clearEraserHoverOnly() {
    final prev = _hoveredEraserPage;
    if (prev == null) return;
    _hoveredEraserPage = null;
    prev.canvasController.clearEraserHover();
  }

  void _clearPolylineHoverOnly() {
    final prev = _hoveredPolylinePage;
    if (prev == null) return;
    _hoveredPolylinePage = null;
    prev.canvasController.polylineDraft.updateHover(null);
  }

  void dispose() {
    clearHoverCursor();
    final activePage = _activeGestureSlot?.page;
    final ptrId = activePage?.canvasController.activePointerId;
    if (activePage != null && ptrId != null) {
      activePage.canvasController.cancelPointer(ptrId);
    }
    _activeGestureSlot = null;
    _scrollAxisLocker.reset();
    _palmCooldownTracker.reset();
    _multiFingerTapRecognizer.reset();
    isMousePanning.dispose();
  }
}
