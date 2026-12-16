import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import '../domain/stylus_gesture_policy.dart';
import '../presentation/widgets/page_objects_layer.dart';
import '../state/notebook_editor_controller.dart';
import '../state/tools/stylus_side_button_controller.dart';
import '../state/viewport_controller.dart';

/// Routes raw pointer and scroll/scale events across the continuous multi-page
/// canvas between viewport navigation (mouse pan, touch pan + fling inertia,
/// pinch-zoom, wheel scroll), page objects (deferred TextBox/StickyNote tap vs
/// drag, object pointer claiming), and per-page [CanvasController] gestures
/// (stylus/pen/eraser/lasso/shape/laser with palm rejection).
final class InputRouter {
  InputRouter({
    required this.viewport,
    required this.notebook,
    required this.readToolState,
    required this.readSelectedObjectId,
    this.onSelectObject,
    this.onEraseAutoDeselect,
    this.onMultiFingerUndo,
    this.onMultiFingerRedo,
    StylusSideButtonController? stylusSideButtonController,
    StylusPalmCooldownTracker? palmCooldownTracker,
    MultiFingerTapRecognizer? multiFingerTapRecognizer,
    this.nowMicros,
    VoidCallback? onUnfocusText,
    bool Function()? isSpacePressed,
    bool Function()? isCtrlPressed,
    bool Function()? isShiftPressed,
  }) : _ownsStylusSideButtonController = stylusSideButtonController == null,
       _stylusSideButtonController =
           stylusSideButtonController ?? StylusSideButtonController(),
       _palmCooldownTracker =
           palmCooldownTracker ?? StylusPalmCooldownTracker(),
       _multiFingerTapRecognizer =
           multiFingerTapRecognizer ?? MultiFingerTapRecognizer(),
       _onUnfocusText = onUnfocusText ?? _defaultUnfocusText,
       _isSpacePressed = isSpacePressed ?? _defaultIsSpacePressed,
       _isCtrlPressed = isCtrlPressed ?? _defaultIsCtrlPressed,
       _isShiftPressed = isShiftPressed ?? _defaultIsShiftPressed;

  static const Uuid _uuid = Uuid();
  static const double spawnTapSlopPx = 10.0;

  /// Default post-stylus palm cooldown window in microseconds.
  static const int postStylusPalmCooldownMicros = kDefaultPalmCooldownMs * 1000;

  final ViewportController viewport;
  final NotebookEditorController notebook;
  final EditorToolState Function() readToolState;
  final String? Function() readSelectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final VoidCallback? onEraseAutoDeselect;
  final VoidCallback? onMultiFingerUndo;
  final VoidCallback? onMultiFingerRedo;

  final bool _ownsStylusSideButtonController;
  final StylusSideButtonController _stylusSideButtonController;
  final StylusPalmCooldownTracker _palmCooldownTracker;
  final MultiFingerTapRecognizer _multiFingerTapRecognizer;
  final int Function()? nowMicros;

  final VoidCallback _onUnfocusText;
  final bool Function() _isSpacePressed;
  final bool Function() _isCtrlPressed;
  final bool Function() _isShiftPressed;

  /// Fires when desktop middle/right/Space+Left mouse panning starts or stops
  /// so the cursor updates without rebuilding [PageCanvasView].
  final ValueNotifier<bool> isMousePanning = ValueNotifier<bool>(false);

  /// Page ID currently receiving an active ink/shape/lasso/eraser gesture so
  /// viewport culling never unmounts a page mid-stroke.
  final ValueNotifier<String?> activeGesturePageId = ValueNotifier<String?>(
    null,
  );

  PageSlot? _activeGestureSlot;
  EditorPageSession? _hoveredEraserPage;
  EditorPageSession? _hoveredPolylinePage;
  final Map<int, Offset> _touchPointers = <int, Offset>{};
  final Set<int> _objectClaimedPointers = <int>{};
  final CardinalScrollAxisLocker _scrollAxisLocker = CardinalScrollAxisLocker();
  _TouchVelocityTracker? _touchVelocityTracker;
  int? _mousePanPointerId;
  Offset? _lastMousePanPos;
  bool _stylusDown = false;

  // Deferred TextBox / StickyNote tap-vs-drag state (spawns only on PointerUp
  // if single pointer moved < spawnTapSlopPx, avoiding accidental boxes on pan/pinch).
  int? _pendingSpawnPointerId;
  Offset? _pendingSpawnStartLocalPos;
  PageSlot? _pendingSpawnSlot;
  Vec2? _pendingSpawnPagePos;

  bool get isStylusDown => _stylusDown;
  bool get hasPendingSpawn => _pendingSpawnPointerId != null;
  bool get _isWhiteboard => viewport.isWhiteboard || notebook.isWhiteboard;
  CardinalScrollAxisLocker get scrollAxisLocker => _scrollAxisLocker;
  StylusSideButtonController get stylusSideButtonController =>
      _stylusSideButtonController;
  StylusPalmCooldownTracker get palmCooldownTracker => _palmCooldownTracker;
  MultiFingerTapRecognizer get multiFingerTapRecognizer =>
      _multiFingerTapRecognizer;

  void resetStylusPalmCooldown() => _palmCooldownTracker.reset();

  static bool _isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  int _resolveNowMicros(PointerEvent event) =>
      nowMicros?.call() ?? event.timeStamp.inMicroseconds;

  static bool _isTapSpawnMode(EditorActiveMode mode) =>
      mode == EditorActiveMode.textBox ||
      mode == EditorActiveMode.stickyNote ||
      mode == EditorActiveMode.studyTape;

  static void _defaultUnfocusText() =>
      FocusManager.instance.primaryFocus?.unfocus();

  static bool _defaultIsSpacePressed() =>
      HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space);

  static bool _defaultIsCtrlPressed() =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  static bool _defaultIsShiftPressed() =>
      HardwareKeyboard.instance.isShiftPressed;

  /// Marks [pointerId] as owned by a child inside [PageObjectsLayer] (object,
  /// drag handle, resize handle, or mini-toolbar) so the parent canvas
  /// [Listener] does not deselect or initiate a canvas gesture.
  void claimObjectPointer(int pointerId, {int? pageIndex}) {
    viewport.stopFling();
    _objectClaimedPointers.add(pointerId);
    if (_pendingSpawnPointerId == pointerId) {
      _cancelPendingSpawn();
    }
    if (pageIndex != null && pageIndex != notebook.currentPageIndex) {
      notebook.setCurrentPageIndexFromScroll(pageIndex);
    }
  }

  /// Normalizes pointer pressure into `[0.05, 1.0]`, defaulting to `0.5`.
  static double normalizePressure(PointerEvent event) {
    final minP = event.pressureMin;
    final maxP = event.pressureMax;
    if (maxP > minP && event.pressure > 0.0) {
      return ((event.pressure - minP) / (maxP - minP)).clamp(0.05, 1.0);
    }
    return 0.5;
  }

  /// Returns true if [event] originates from a pressure-capable stylus.
  static bool hasHardwarePressure(PointerEvent event) {
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      return event.pressureMax > event.pressureMin;
    }
    return false;
  }

  /// Returns the topmost persisted [PageObject] on [page] whose oriented
  /// bounding box (inflated by [inflate]) contains [pagePos], or `null`.
  PageObject? hitTestObject(
    EditorPageSession page,
    Vec2 pagePos, {
    double inflate = 8.0,
  }) {
    PageObject? best;
    for (var i = page.objects.length - 1; i >= 0; i--) {
      final obj = page.objects[i];
      if (!obj.containsPoint(pagePos, inflate: inflate)) continue;
      if (best == null || obj.zIndex > best.zIndex) {
        best = obj;
      }
    }
    return best;
  }

  /// Returns true if [pagePos] hits any persisted object (respecting rotation),
  /// the selected object's mini-toolbar, or its zoom-invariant resize/rotation
  /// handles.
  bool hitsAnyObject(EditorPageSession page, Vec2 pagePos) {
    if (hitTestObject(page, pagePos) != null) {
      return true;
    }
    final selectedId = readSelectedObjectId();
    if (selectedId == null) return false;
    final pt = Offset(pagePos.x, pagePos.y);
    final isUnbounded = page.isWhiteboard;
    for (final obj in page.objects) {
      if (obj.id != selectedId) continue;

      final toolbarRect = PageObjectsLayer.toolbarRectFor(
        obj,
        page.width,
        page.height,
        unbounded: isUnbounded,
      ).inflate(12.0);
      if (toolbarRect.contains(pt)) return true;

      if (!obj.isLocked) {
        final handleHit = PageObjectsLayer.interactiveHandleHitSizeForZoom(
          viewport.scale,
        );
        final handleRadius = handleHit * 0.5 + 4.0;
        final rotateCenter = PageObjectsLayer.objectRotateHandleCenterFor(
          obj,
          viewport.scale,
          page.width,
          page.height,
          unbounded: isUnbounded,
        );
        final rotateRadius = (handleHit * 1.15).clamp(32.0, 92.0) * 0.5 + 4.0;
        if ((pt - rotateCenter).distance <= rotateRadius) return true;

        if (obj is ShapePageObject) {
          for (final (sx, sy) in const <(double, double)>[
            (-1.0, -1.0),
            (1.0, -1.0),
            (-1.0, 1.0),
            (1.0, 1.0),
          ]) {
            final corner = PageObjectsLayer.objectCornerCenterFor(
              obj,
              sx,
              sy,
              page.width,
              page.height,
              unbounded: isUnbounded,
            );
            if ((pt - corner).distance <= handleRadius) return true;
          }
        } else {
          final handleCenter = PageObjectsLayer.resizeHandleCenterFor(
            obj,
            page.width,
            page.height,
            unbounded: isUnbounded,
          );
          if ((pt - handleCenter).distance <= handleRadius) return true;
        }
      }
      break;
    }
    return false;
  }

  void handlePointerDown(PointerDownEvent event) {
    // Interrupt any running touch fling immediately on the next touch/click.
    viewport.stopFling();

    if (!notebook.hasPages) return;

    final nowMicros = _resolveNowMicros(event);
    final kind = event.kind;
    final isStylus = _isStylusKind(kind);

    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      _multiFingerTapRecognizer.invalidate();
    }

    // 0. Child in PageObjectsLayer already claimed this pointer.
    if (_objectClaimedPointers.contains(event.pointer)) {
      _cancelPendingSpawn();
      return;
    }

    // Any multi-pointer arrival cancels a pending TextBox/StickyNote tap spawn.
    if (_pendingSpawnPointerId != null &&
        _pendingSpawnPointerId != event.pointer) {
      _cancelPendingSpawn();
    }

    final rawToolState = readToolState();

    // 0b. Read-Only Mode: route ALL pointer inputs (mouse, touch, stylus)
    //     strictly to safe viewport pan/scroll/zoom — zero writing, erasing,
    //     lasso selection, or object creation.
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
        _registerTouchPointer(event);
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
      _scrollAxisLocker.reset();
      _mousePanPointerId = event.pointer;
      _lastMousePanPos = event.localPosition;
      isMousePanning.value = true;
      return;
    }

    // 0c. Post-stylus palm cooldown & active stylus lock on touch:
    //     Checked BEFORE object deselection, tap-spawn, drawing, or pan so
    //     accidental palms during the cooldown window never draw, select,
    //     deselect, spawn, pan, or trigger multi-finger undo/redo.
    if (kind == PointerDeviceKind.touch) {
      if (_stylusDown ||
          _palmCooldownTracker.shouldSuppressTouch(
            nowMicros,
            cooldownMs: rawToolState.palmCooldownMs,
          )) {
        notebook.currentPage.canvasController.recordRejectedTouch();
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

    // Resolve stylus barrel/side-button hold latch before mode-dependent logic.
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

    // 1. Desktop mouse panning: middle button, right button, or Space + left click.
    if (kind == PointerDeviceKind.mouse) {
      final isMiddleOrRight =
          (event.buttons & kMiddleMouseButton) != 0 ||
          (event.buttons & kSecondaryMouseButton) != 0;
      if (isMiddleOrRight || _isSpacePressed()) {
        _cancelPendingSpawn();
        _scrollAxisLocker.reset();
        _mousePanPointerId = event.pointer;
        _lastMousePanPos = event.localPosition;
        isMousePanning.value = true;
        return;
      }
      if ((event.buttons & kPrimaryMouseButton) == 0) return;
    }

    final stripPos = viewport.viewportToStrip(event.localPosition);
    final edgeSlop = effectiveToolState.activeMode == EditorActiveMode.lasso
        ? (44.0 / viewport.scale.clamp(0.5, 3.0))
        : 14.0;
    final targetSlot = viewport.findSlotForStripPos(
      stripPos,
      edgeSlop: edgeSlop,
    );

    final rawSelectedId = readSelectedObjectId();
    final hadSelectedObject =
        rawSelectedId != null &&
        notebook.pages.any((p) => p.objectById(rawSelectedId) != null);
    if (rawSelectedId != null && !hadSelectedObject) {
      onSelectObject?.call(null);
    }

    if (targetSlot != null) {
      final page = targetSlot.page;
      final pagePos = ViewportController.stripToPage(stripPos, targetSlot);

      // 2. Object tool or active object selection hitting an object/toolbar/handle.
      if (!page.canvasController.polylineDraft.isActive &&
          (effectiveToolState.activeMode.isObjectTool || hadSelectedObject) &&
          hitsAnyObject(page, pagePos)) {
        _cancelPendingSpawn();
        if (targetSlot.index != notebook.currentPageIndex) {
          notebook.setCurrentPageIndexFromScroll(targetSlot.index);
        }
        final hitObj = hitTestObject(page, pagePos);
        if (hitObj != null &&
            effectiveToolState.activeMode.isObjectTool &&
            hitObj.id != rawSelectedId) {
          onSelectObject?.call(hitObj.id);
        }
        return;
      }

      // Clicking empty paper deselects any selected object and unfocuses text.
      if (hadSelectedObject) {
        _onUnfocusText();
        onSelectObject?.call(null);
      }

      // 3. Deferred TextBox / StickyNote / StudyTape creation (spawns on
      //    PointerUp only if single pointer moved < spawnTapSlopPx).
      if (_isTapSpawnMode(effectiveToolState.activeMode)) {
        if (kind == PointerDeviceKind.touch) {
          _registerTouchPointer(event);
          if (_stylusDown || _touchPointers.length >= 2) {
            _cancelPendingSpawn();
            return;
          }
        }
        if (hadSelectedObject) return;
        if (page.isWhiteboard ||
            (pagePos.x >= 0 &&
                pagePos.x <= page.width &&
                pagePos.y >= 0 &&
                pagePos.y <= page.height)) {
          _pendingSpawnPointerId = event.pointer;
          _pendingSpawnStartLocalPos = event.localPosition;
          _pendingSpawnSlot = targetSlot;
          _pendingSpawnPagePos = pagePos;
        }
        return;
      }
    } else if (hadSelectedObject) {
      _onUnfocusText();
      onSelectObject?.call(null);
    }

    // Touch pan/pinch outside pages when TextBox/StickyNote/StudyTape is active.
    if (_isTapSpawnMode(effectiveToolState.activeMode)) {
      if (kind == PointerDeviceKind.touch && !_stylusDown) {
        _registerTouchPointer(event);
      }
      return;
    }

    // 4. Touch panning (with palm rejection ON) works anywhere on the strip
    //    including page gaps (stylus/cooldown suppression handled in 0c).
    if (kind == PointerDeviceKind.touch &&
        effectiveToolState.rejectTouchForDrawing) {
      final activePage = targetSlot?.page ?? notebook.currentPage;
      activePage.canvasController.recordRejectedTouch();
      _registerTouchPointer(event);
      return;
    }

    if (targetSlot == null) return;

    if (targetSlot.index != notebook.currentPageIndex) {
      notebook.setCurrentPageIndexFromScroll(targetSlot.index);
    }

    final page = targetSlot.page;
    final pagePos = ViewportController.stripToPage(stripPos, targetSlot);
    _bindShapeCallback(page);

    // 5. Stylus / invertedStylus always has highest priority + palm lock.
    if (isStylus) {
      // Guard against rapid Windows Ink re-contact arriving before a stale
      // previous pointer finished/cancelled.
      final prevSlot = _activeGestureSlot;
      final prevPtrId = prevSlot?.page.canvasController.activePointerId;
      if (prevSlot != null && prevPtrId != null && prevPtrId != event.pointer) {
        prevSlot.page.canvasController.cancelPointer(prevPtrId);
      }
      _stylusDown = true;
      _touchPointers.clear();
      _touchVelocityTracker = null;
      _scrollAxisLocker.reset();
      _setActiveGestureSlot(targetSlot);
      final forceEraser =
          kind == PointerDeviceKind.invertedStylus ||
          _stylusSideButtonController.currentLatch ==
              StylusSideButtonAction.eraser;
      page.canvasController.startPointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: normalizePressure(event),
        hasHardwarePressure: hasHardwarePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: event.timeStamp.inMicroseconds,
        kind: kind,
        toolState: effectiveToolState,
        forceEraser: forceEraser,
        zoom: viewport.scale,
        rawPressure: event.pressure,
        pressureMin: event.pressureMin,
        pressureMax: event.pressureMax,
      );
      if (page.canvasController.activePointerId == null) {
        _setActiveGestureSlot(null);
      }
      return;
    }

    // 6. Touch input when palm rejection is OFF (1 finger draws, 2 fingers pan/zoom).
    if (kind == PointerDeviceKind.touch) {
      _registerTouchPointer(event);
      if (_touchPointers.length >= 2) {
        final activeSlot = _activeGestureSlot;
        final activeId = activeSlot?.page.canvasController.activePointerId;
        if (activeSlot != null && activeId != null) {
          activeSlot.page.canvasController.cancelPointer(activeId);
        }
        _setActiveGestureSlot(null);
        return;
      }
    }

    // 7. Route to ink/shape/laser/eraser/lasso engine on the touched page.
    _setActiveGestureSlot(targetSlot);
    page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: normalizePressure(event),
      hasHardwarePressure: hasHardwarePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: kind,
      toolState: effectiveToolState,
      zoom: viewport.scale,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
    if (page.canvasController.activePointerId == null) {
      _setActiveGestureSlot(null);
    }
  }

  void handlePointerMove(PointerMoveEvent event) {
    final nowMicros = _resolveNowMicros(event);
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

    // Cancel pending TextBox/StickyNote tap spawn if dragged past slop or if
    // a second touch finger is active (pan/pinch takes over cleanly).
    if (_pendingSpawnPointerId != null) {
      if (_touchPointers.length >= 2) {
        _cancelPendingSpawn();
      } else if (_pendingSpawnPointerId == event.pointer &&
          _pendingSpawnStartLocalPos != null) {
        final dist =
            (event.localPosition - _pendingSpawnStartLocalPos!).distance;
        if (dist >= spawnTapSlopPx) {
          _cancelPendingSpawn();
        } else if (event.kind == PointerDeviceKind.touch) {
          _touchVelocityTracker?.addPosition(
            event.timeStamp,
            event.localPosition,
          );
          return;
        }
      }
    }

    if (_mousePanPointerId == event.pointer && _lastMousePanPos != null) {
      final rawDelta = event.localPosition - _lastMousePanPos!;
      _lastMousePanPos = event.localPosition;
      final rawToolState = readToolState();
      final delta = _scrollAxisLocker.filterDelta(
        rawDelta,
        enabled: rawToolState.lockScrollAxisAtFitZoom,
        isWhiteboard: _isWhiteboard,
        currentScale: viewport.scale,
        fitScale: viewport.currentFitScale,
      );
      if (delta != Offset.zero) {
        viewport.panBy(delta);
      }
      return;
    }

    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;

    if (event.kind == PointerDeviceKind.touch &&
        _touchPointers.containsKey(event.pointer) &&
        activeController?.activePointerId != event.pointer) {
      if (_stylusDown) return;

      final prevPos = _touchPointers[event.pointer]!;
      final nextPos = event.localPosition;

      if (_touchPointers.length == 1) {
        _touchPointers[event.pointer] = nextPos;
        _touchVelocityTracker?.addPosition(event.timeStamp, nextPos);
        final rawToolState = readToolState();
        final delta = _scrollAxisLocker.filterDelta(
          nextPos - prevPos,
          enabled: rawToolState.lockScrollAxisAtFitZoom,
          isWhiteboard: _isWhiteboard,
          currentScale: viewport.scale,
          fitScale: viewport.currentFitScale,
        );
        if (delta != Offset.zero) {
          viewport.panBy(delta);
        }
        return;
      }

      if (_touchPointers.length == 2) {
        _touchVelocityTracker = null;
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
        final rawToolState = readToolState();
        final projectedScale = viewport.isZoomLocked
            ? viewport.scale
            : (viewport.scale * scaleDelta).clamp(
                viewport.effectiveMinScale,
                ViewportController.maxScale,
              );
        final filteredPan = _scrollAxisLocker.filterDelta(
          nextCenter - prevCenter,
          enabled: rawToolState.lockScrollAxisAtFitZoom,
          isWhiteboard: _isWhiteboard,
          currentScale: projectedScale,
          fitScale: viewport.currentFitScale,
        );
        viewport.pinchZoom(
          prevCenter: prevCenter,
          nextCenter: prevCenter + filteredPan,
          scaleDelta: scaleDelta,
        );
        return;
      }

      _touchPointers[event.pointer] = nextPos;
      return;
    }

    if (activeSlot != null &&
        activeController != null &&
        activeController.activePointerId == event.pointer) {
      final pagePos = ViewportController.stripToPage(
        viewport.viewportToStrip(event.localPosition),
        activeSlot,
      );
      activeController.updatePointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: normalizePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: event.timeStamp.inMicroseconds,
        kind: event.kind,
        rawPressure: event.pressure,
        pressureMin: event.pressureMin,
        pressureMax: event.pressureMax,
      );
    }
  }

  void handlePointerUp(PointerUpEvent event) {
    final nowMicros = _resolveNowMicros(event);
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
      _mousePanPointerId = null;
      _lastMousePanPos = null;
      isMousePanning.value = false;
      _scrollAxisLocker.reset();
      return;
    }

    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;
    final wasTouchPan =
        event.kind == PointerDeviceKind.touch &&
        _touchPointers.length == 1 &&
        _touchPointers.containsKey(event.pointer) &&
        activeController?.activePointerId != event.pointer;

    final removedTouch = _touchPointers.remove(event.pointer) != null;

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
        if (tapResult != null && notebook.hasPages) {
          if (tapResult == MultiFingerTapResult.undo) {
            (onMultiFingerUndo ?? notebook.currentPage.canvasController.undo)();
          } else if (tapResult == MultiFingerTapResult.redo) {
            (onMultiFingerRedo ?? notebook.currentPage.canvasController.redo)();
          }
        }
      }
    }

    if (_pendingSpawnPointerId == event.pointer) {
      final slot = _pendingSpawnSlot;
      final pagePos = _pendingSpawnPagePos;
      final startLocal = _pendingSpawnStartLocalPos;
      _cancelPendingSpawn();
      _touchVelocityTracker = null;
      _scrollAxisLocker.reset();

      final movedTooFar =
          startLocal != null &&
          (event.localPosition - startLocal).distance >= spawnTapSlopPx;
      if (!movedTooFar &&
          _touchPointers.isEmpty &&
          slot != null &&
          pagePos != null) {
        final toolState = readToolState();
        if (_isTapSpawnMode(toolState.activeMode)) {
          final upPagePos = ViewportController.stripToPage(
            viewport.viewportToStrip(event.localPosition),
            slot,
          );
          if (hitsAnyObject(slot.page, pagePos) ||
              hitsAnyObject(slot.page, upPagePos)) {
            final existing =
                hitTestObject(slot.page, upPagePos) ??
                hitTestObject(slot.page, pagePos);
            if (existing != null) {
              onSelectObject?.call(existing.id);
            }
            return;
          }
          if (slot.index != notebook.currentPageIndex) {
            notebook.setCurrentPageIndexFromScroll(slot.index);
          }
          _spawnTextOrSticky(slot.page, pagePos, toolState);
        }
      }
      return;
    }

    if (wasTouchPan && _touchPointers.isEmpty && !_stylusDown) {
      final tracker = _touchVelocityTracker;
      _touchVelocityTracker = null;
      if (tracker != null) {
        tracker.addPosition(event.timeStamp, event.localPosition);
        final rawVelocity = tracker.getPixelsPerSecond();
        final rawToolState = readToolState();
        final velocity = _scrollAxisLocker.constrainVelocity(
          rawVelocity,
          enabled: rawToolState.lockScrollAxisAtFitZoom,
          isWhiteboard: _isWhiteboard,
          currentScale: viewport.scale,
          fitScale: viewport.currentFitScale,
        );
        if (velocity.distance >= ViewportController.minFlingVelocity) {
          viewport.startFling(velocity);
        }
      }
      _scrollAxisLocker.reset();
      return;
    }

    if (removedTouch) {
      _scrollAxisLocker.reset();
    }
    if (_touchPointers.isEmpty) {
      _touchVelocityTracker = null;
    }

    if (activeSlot != null &&
        activeController != null &&
        activeController.activePointerId == event.pointer) {
      final pagePos = ViewportController.stripToPage(
        viewport.viewportToStrip(event.localPosition),
        activeSlot,
      );
      activeController.endPointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: normalizePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: event.timeStamp.inMicroseconds,
      );
      _setActiveGestureSlot(null);
    }
  }

  void handlePointerCancel(PointerCancelEvent event) {
    final nowMicros = _resolveNowMicros(event);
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
      _mousePanPointerId = null;
      _lastMousePanPos = null;
      isMousePanning.value = false;
      _scrollAxisLocker.reset();
    }
    if (_touchPointers.remove(event.pointer) != null) {
      _scrollAxisLocker.reset();
    }
    if (_touchPointers.isEmpty) {
      _touchVelocityTracker = null;
    }
    if (event.kind == PointerDeviceKind.touch) {
      _multiFingerTapRecognizer.onTouchCancel(event.pointer);
    }
    if (isStylus) {
      _stylusDown = false;
    }
    final activeSlot = _activeGestureSlot;
    if (activeSlot != null) {
      activeSlot.page.canvasController.cancelPointer(event.pointer);
      _setActiveGestureSlot(null);
    }
  }

  void handlePointerHover(PointerHoverEvent event) {
    if (!notebook.hasPages) {
      clearHoverCursor();
      return;
    }
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(_resolveNowMicros(event));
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
      final stripPos = viewport.viewportToStrip(event.localPosition);
      final targetSlot = viewport.findSlotForStripPos(stripPos, edgeSlop: 14.0);
      if (targetSlot == null) {
        _clearPolylineHoverOnly();
        return;
      }
      final page = targetSlot.page;
      if (_hoveredPolylinePage != null && _hoveredPolylinePage != page) {
        _hoveredPolylinePage!.canvasController.polylineDraft.updateHover(null);
      }
      _hoveredPolylinePage = page;
      final pagePos = ViewportController.stripToPage(stripPos, targetSlot);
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

    final stripPos = viewport.viewportToStrip(event.localPosition);
    final edgeSlop = effectiveToolState.activeMode == EditorActiveMode.lasso
        ? (44.0 / viewport.scale.clamp(0.5, 3.0))
        : 14.0;
    final targetSlot = viewport.findSlotForStripPos(
      stripPos,
      edgeSlop: edgeSlop,
    );
    if (targetSlot == null) {
      _clearEraserHoverOnly();
      return;
    }

    final page = targetSlot.page;
    if (_hoveredEraserPage != null && _hoveredEraserPage != page) {
      _hoveredEraserPage!.canvasController.clearEraserHover();
    }
    _hoveredEraserPage = page;
    final pagePos = ViewportController.stripToPage(stripPos, targetSlot);
    page.canvasController.updateEraserHover(
      pagePos,
      radius: effectiveToolState.eraserRadius,
      mode: effectiveToolState.eraserMode,
    );
  }

  /// Clears any hover-only eraser cursor or polyline rubber-band hover (e.g.,
  /// when pointer exits canvas or user switches tools).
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

  /// Ensures [page]'s shape-creation bridge callback is wired (used before
  /// committing a polyline from floating UI controls).
  void ensureShapeCallbackBound(EditorPageSession page) {
    _bindShapeCallback(page);
  }

  void handlePointerSignal(PointerSignalEvent event) {
    viewport.stopFling();
    if (event is PointerScrollEvent) {
      if (_isCtrlPressed() && !viewport.isZoomLocked) {
        final zoomFactor = math.exp(-event.scrollDelta.dy * 0.0022);
        viewport.zoomAround(event.localPosition, zoomFactor);
      } else {
        viewport.scrollByWheel(
          scrollDelta: event.scrollDelta,
          isShiftPressed: _isShiftPressed(),
        );
      }
    } else if (event is PointerScaleEvent) {
      viewport.zoomAround(event.localPosition, event.scale);
    }
  }

  void _registerTouchPointer(PointerDownEvent event) {
    _touchPointers[event.pointer] = event.localPosition;
    _scrollAxisLocker.reset();
    if (_touchPointers.length == 1) {
      _touchVelocityTracker = _TouchVelocityTracker()
        ..addPosition(event.timeStamp, event.localPosition);
    } else {
      _touchVelocityTracker = null;
    }
  }

  void _cancelPendingSpawn() {
    _pendingSpawnPointerId = null;
    _pendingSpawnStartLocalPos = null;
    _pendingSpawnSlot = null;
    _pendingSpawnPagePos = null;
  }

  void _setActiveGestureSlot(PageSlot? slot) {
    _activeGestureSlot = slot;
    final nextId = slot?.page.id;
    if (activeGesturePageId.value != nextId) {
      activeGesturePageId.value = nextId;
    }
  }

  void _spawnTextOrSticky(
    EditorPageSession page,
    Vec2 pagePos,
    EditorToolState toolState,
  ) {
    if (toolState.activeMode == EditorActiveMode.textBox) {
      const boxW = 200.0;
      const boxH = 68.0;
      final obj = TextPageObject(
        id: _uuid.v4(),
        x: page.isWhiteboard
            ? pagePos.x
            : pagePos.x.clamp(8.0, math.max(8.0, page.width - boxW)),
        y: page.isWhiteboard
            ? pagePos.y
            : pagePos.y.clamp(8.0, math.max(8.0, page.height - boxH)),
        width: boxW,
        height: boxH,
        zIndex: page.nextObjectZIndex(),
        colorArgb: toolState.penColorArgb,
        colorFollowsTheme: toolState.penColorFollowsTheme,
      );
      page.addObjectUndoable(obj);
      onSelectObject?.call(obj.id);
    } else if (toolState.activeMode == EditorActiveMode.stickyNote) {
      const noteW = 165.0;
      const noteH = 145.0;
      final rawX = pagePos.x - noteW * 0.5;
      final rawY = pagePos.y - 24.0;
      final obj = StickyNotePageObject(
        id: _uuid.v4(),
        x: page.isWhiteboard
            ? rawX
            : rawX.clamp(8.0, math.max(8.0, page.width - noteW)),
        y: page.isWhiteboard
            ? rawY
            : rawY.clamp(8.0, math.max(8.0, page.height - noteH)),
        width: noteW,
        height: noteH,
        zIndex: page.nextObjectZIndex(),
        noteColor: toolState.selectedStickyColor,
      );
      page.addObjectUndoable(obj);
      onSelectObject?.call(obj.id);
    } else if (toolState.activeMode == EditorActiveMode.studyTape) {
      const tapeW = 180.0;
      const tapeH = 48.0;
      final rawX = pagePos.x - tapeW * 0.5;
      final rawY = pagePos.y - tapeH * 0.5;
      final obj = TapePageObject(
        id: _uuid.v4(),
        x: page.isWhiteboard
            ? rawX
            : rawX.clamp(8.0, math.max(8.0, page.width - tapeW)),
        y: page.isWhiteboard
            ? rawY
            : rawY.clamp(8.0, math.max(8.0, page.height - tapeH)),
        width: tapeW,
        height: tapeH,
        zIndex: page.nextObjectZIndex(),
        colorArgb: TapePageObject.defaultColorArgb,
        isRevealed: false,
      );
      page.addObjectUndoable(obj);
      onSelectObject?.call(obj.id);
    }
  }

  void _bindShapeCallback(EditorPageSession page) {
    final bridge = page.canvasController.pageObjects;
    bridge.onShapeCreated = (shape) {
      final positioned = shape.copyWith(zIndex: page.nextObjectZIndex());
      page.addObjectUndoable(positioned);
      onSelectObject?.call(positioned.id);
    };
    bridge.onEraseGestureCompleted =
        ({required bool didErase, required bool wasForcedEraser}) {
          if (wasForcedEraser) return;
          final toolState = readToolState();
          if (toolState.activeMode == EditorActiveMode.strokeEraser &&
              toolState.eraserAutoDeselect) {
            clearHoverCursor();
            onEraseAutoDeselect?.call();
          }
        };
  }

  void dispose() {
    clearHoverCursor();
    final activePage = _activeGestureSlot?.page;
    final ptrId = activePage?.canvasController.activePointerId;
    if (activePage != null && ptrId != null) {
      activePage.canvasController.cancelPointer(ptrId);
    }
    _activeGestureSlot = null;
    _touchVelocityTracker = null;
    _scrollAxisLocker.reset();
    _palmCooldownTracker.reset();
    _multiFingerTapRecognizer.reset();
    if (_ownsStylusSideButtonController) {
      _stylusSideButtonController.dispose();
    }
    isMousePanning.dispose();
    activeGesturePageId.dispose();
  }
}

/// Lightweight, binding-independent touch velocity estimator over a sliding
/// ~100ms window using event timestamps directly.
final class _TouchVelocityTracker {
  static const Duration _window = Duration(milliseconds: 110);
  static const Duration _pauseCutoff = Duration(milliseconds: 60);

  final List<({Duration time, Offset pos})> _samples =
      <({Duration time, Offset pos})>[];

  void addPosition(Duration timeStamp, Offset position) {
    _samples.add((time: timeStamp, pos: position));
    final cutoff = timeStamp - _window;
    while (_samples.length > 2 && _samples.first.time < cutoff) {
      _samples.removeAt(0);
    }
    if (_samples.length > 16) {
      _samples.removeRange(0, _samples.length - 16);
    }
  }

  Offset getPixelsPerSecond() {
    if (_samples.length < 2) return Offset.zero;
    final last = _samples.last;
    final prev = _samples[_samples.length - 2];
    // If the user held their finger still before lifting, do not fling.
    if (last.time - prev.time > _pauseCutoff &&
        (last.pos - prev.pos).distanceSquared < 4.0) {
      return Offset.zero;
    }
    final first = _samples.first;
    final dtSec =
        (last.time - first.time).inMicroseconds /
        Duration.microsecondsPerSecond;
    if (dtSec < 0.004) return Offset.zero;
    return (last.pos - first.pos) / dtSec;
  }
}
