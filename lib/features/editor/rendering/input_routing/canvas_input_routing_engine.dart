// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../domain/editor_tool_state.dart';
import '../../state/viewport_controller.dart';
import 'canvas_hover_cursor_controller.dart';
import 'cooldown_touch_hold_tracker.dart';
import 'input_routing_surface.dart';
import 'page_object_routing_helper.dart';
import 'palm_first_viewport_rollback_controller.dart';
import 'palm_rejection_arbiter.dart';
import 'pointer_canvas_dispatcher.dart';
import 'pointer_down_router.dart';
import 'viewport_navigation_handler.dart';

/// Shared pointer-routing orchestrator unifying palm rejection, read-only
/// navigation, stylus side-button latching, multi-finger tap Undo/Redo, mouse
/// pan, touch pan/pinch/fling, object claiming/hit-testing, deferred tap-spawn,
/// hover previews, and active page gesture dispatch across editor surfaces.
final class CanvasInputRoutingEngine {
  CanvasInputRoutingEngine({
    required this.surface,
    required this.palmRejection,
    PalmFirstViewportRollbackController? palmRollback,
    required this.navigation,
    required this.tapSpawn,
    required this.hoverCursor,
    required this.dispatcher,
    required this.readToolState,
    required this.readSelectedObjectId,
    required this.onSelectObject,
    required this.readMultiFingerUndo,
    required this.readMultiFingerRedo,
    required this.resolveNowMicros,
    required this.onUnfocusText,
    required this.isSpacePressed,
    required this.isCtrlPressed,
    required this.isShiftPressed,
  }) : palmRollback = palmRollback ?? PalmFirstViewportRollbackController() {
    _pointerDownRouter = PointerDownRouter(
      surface: surface,
      palmRejection: palmRejection,
      palmRollback: this.palmRollback,
      cooldownHold: _cooldownHold,
      navigation: navigation,
      tapSpawn: tapSpawn,
      hoverCursor: hoverCursor,
      dispatcher: dispatcher,
      objectClaimedPointers: _objectClaimedPointers,
      readToolState: readToolState,
      readSelectedObjectId: readSelectedObjectId,
      onSelectObject: onSelectObject,
      onStylusArrival: _handleStylusArrival,
      resolveNowMicros: resolveNowMicros,
      onUnfocusText: onUnfocusText,
      isSpacePressed: isSpacePressed,
    );
  }

  final InputRoutingSurface surface;
  final PalmRejectionArbiter palmRejection;
  final PalmFirstViewportRollbackController palmRollback;
  final CanvasNavigationGestureHandler navigation;
  final DeferredTapSpawnController tapSpawn;
  final CanvasHoverCursorController hoverCursor;
  final PointerCanvasDispatcher dispatcher;

  final EditorToolState Function() readToolState;
  final String? Function() readSelectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final VoidCallback? Function() readMultiFingerUndo;
  final VoidCallback? Function() readMultiFingerRedo;
  final int Function(PointerEvent event) resolveNowMicros;
  final VoidCallback onUnfocusText;
  final bool Function() isSpacePressed;
  final bool Function() isCtrlPressed;
  final bool Function() isShiftPressed;

  final Set<int> _objectClaimedPointers = <int>{};
  final CooldownTouchHoldTracker _cooldownHold = CooldownTouchHoldTracker();
  late final PointerDownRouter _pointerDownRouter;

  bool isPointerClaimed(int pointerId) =>
      _objectClaimedPointers.contains(pointerId);

  void claimObjectPointer(int pointerId, {int? pageIndex}) {
    surface.stopFling();
    palmRollback.invalidate();
    _objectClaimedPointers.add(pointerId);
    navigation.detachTouchPointer(pointerId);
    _cooldownHold.releaseHeldPointer(pointerId);
    if (surface.cancelPendingSpawnOnClaimObjectPointer) {
      tapSpawn.cancelIfMatchingPointer(pointerId);
    }
    final notebook = surface.notebook;
    if (pageIndex != null && pageIndex != notebook.currentPageIndex) {
      notebook.setCurrentPageIndexFromScroll(pageIndex);
    }
  }

  void _syncTouchIdleState() {
    if (navigation.hasTouchPointers) return;
    _cooldownHold.onAllTouchPointersReleased();
    if (!_cooldownHold.hasHeld &&
        dispatcher.multiFingerTapRecognizer.activePointerCount == 0) {
      dispatcher.multiFingerTapRecognizer.onAllTouchesReleased();
    }
  }

  bool _detachTouchWithRollback(PointerEvent event, int nowMicros) {
    final removedTouch = navigation.detachTouchPointer(event.pointer);
    if (event.kind == PointerDeviceKind.touch && removedTouch) {
      palmRollback.onSingleTouchEnd(
        pointerId: event.pointer,
        currentMatrix: surface.transformMatrix,
        nowMicros: nowMicros,
      );
    }
    return removedTouch;
  }

  void _cancelTouchTap(int pointerId) {
    dispatcher.multiFingerTapRecognizer
      ..onTouchCancel(pointerId)
      ..invalidateForNavigation();
  }

  void handlePointerDown(PointerDownEvent event) =>
      _pointerDownRouter.handlePointerDown(event);

  void handlePointerMove(PointerMoveEvent event) {
    if (!event.localPosition.isFinite) return;
    final nowMicros = resolveNowMicros(event);
    final isStylus = PalmRejectionArbiter.isStylusKind(event.kind);
    if (isStylus) {
      palmRejection.recordStylusActivity(nowMicros);
      dispatcher.syncStylusSideButton(
        buttons: event.buttons,
        rawToolState: readToolState(),
      );
    }

    if (_objectClaimedPointers.contains(event.pointer) ||
        _cooldownHold.handleTouchMove(event, nowMicros: nowMicros)) {
      return;
    }

    if (event.kind == PointerDeviceKind.touch) {
      dispatcher.handleMultiFingerTouchMove(
        event,
        nowMicros: nowMicros,
        rawToolState: readToolState(),
      );
    }

    final spawnOutcome = tapSpawn.handleMove(
      pointerId: event.pointer,
      localPosition: event.localPosition,
      isTouch: event.kind == PointerDeviceKind.touch,
      activeTouchCount: navigation.touchPointerCount,
    );
    if (spawnOutcome == PendingSpawnMoveOutcome.holdWithinSlop) {
      if (event.kind == PointerDeviceKind.touch) {
        navigation.syncTouchPointerPosition(event.pointer, event.localPosition);
      }
      navigation.recordTouchVelocitySample(
        event.timeStamp,
        event.localPosition,
      );
      if (event.kind == PointerDeviceKind.touch &&
          navigation.touchPointerCount == 1) {
        palmRollback.onSingleTouchMove(
          pointerId: event.pointer,
          currentPosition: event.localPosition,
          currentMatrix: surface.transformMatrix,
          nowMicros: nowMicros,
        );
      }
      return;
    }

    if (navigation.isMousePanPointer(event.pointer)) {
      palmRollback.invalidate();
      final rawToolState = readToolState();
      if (navigation.handleMousePanMove(
        event,
        lockScrollAxisAtFitZoom: rawToolState.lockScrollAxisAtFitZoom,
        isWhiteboard: surface.isWhiteboard,
        currentScale: surface.scale,
        fitScale: surface.fitScale,
        onPanBy: surface.panBy,
      )) {
        return;
      }
    }

    if (event.kind == PointerDeviceKind.touch &&
        navigation.containsTouchPointer(event.pointer) &&
        dispatcher.activeCanvasPointerId != event.pointer) {
      if (palmRejection.shouldSuppressTouchNavigation) return;
      final rawToolState = readToolState();
      final scaleBefore = surface.scale;
      final navResult = navigation.handleTouchNavigationMove(
        event,
        lockScrollAxisAtFitZoom: rawToolState.lockScrollAxisAtFitZoom,
        isWhiteboard: surface.isWhiteboard,
        currentScale: surface.scale,
        fitScale: surface.fitScale,
        minScale: surface.minScale,
        maxScale: ViewportController.maxScale,
        isZoomLocked: surface.isZoomLocked,
        onPanBy: surface.panBy,
        onPinchZoom: surface.pinchZoom,
      );
      if (navResult.zoomed ||
          navResult.moved ||
          (surface.scale - scaleBefore).abs() > 1e-4) {
        dispatcher.multiFingerTapRecognizer.invalidateForNavigation();
      }
      if (navigation.touchPointerCount == 1) {
        palmRollback.onSingleTouchMove(
          pointerId: event.pointer,
          currentPosition: event.localPosition,
          currentMatrix: surface.transformMatrix,
          nowMicros: nowMicros,
        );
      } else {
        palmRollback.onMultiTouchDetected();
      }
      return;
    }

    if (event.kind == PointerDeviceKind.touch) {
      navigation.syncTouchPointerPosition(event.pointer, event.localPosition);
    }
    dispatcher.updateActivePointer(event, surface: surface);
  }

  void handlePointerUp(PointerUpEvent event) {
    final nowMicros = resolveNowMicros(event);
    final isStylus = PalmRejectionArbiter.isStylusKind(event.kind);
    if (isStylus) {
      palmRejection.recordStylusActivity(nowMicros);
      dispatcher.releaseStylusSideButtonLatch(readToolState());
    }

    if (_objectClaimedPointers.remove(event.pointer)) {
      if (isStylus) palmRejection.releaseStylusLock();
      navigation.detachTouchPointer(event.pointer);
      _cooldownHold.releaseHeldPointer(event.pointer);
      _syncTouchIdleState();
      return;
    }
    if (_cooldownHold.handleHeldTouchRelease(
      event,
      surface.notebook,
      navigation,
    )) {
      _syncTouchIdleState();
      return;
    }

    if (navigation.endMousePanIfMatching(event.pointer)) {
      palmRollback.invalidate();
      return;
    }

    final wasTouchPan =
        event.kind == PointerDeviceKind.touch &&
        navigation.isSingleTouchPanPointer(
          event.pointer,
          activeCanvasPointerId: dispatcher.activeCanvasPointerId,
        );
    final removedTouch = _detachTouchWithRollback(event, nowMicros);
    if (isStylus) palmRejection.releaseStylusLock();

    if (event.kind == PointerDeviceKind.touch) {
      dispatcher.handleMultiFingerTouchUp(
        event,
        nowMicros: nowMicros,
        rawToolState: readToolState(),
        notebook: surface.notebook,
        onMultiFingerUndo: readMultiFingerUndo(),
        onMultiFingerRedo: readMultiFingerRedo(),
      );
    }

    final spawnUp = tapSpawn.consumeOnUp(
      pointerId: event.pointer,
      localPosition: event.localPosition,
      hasRemainingTouchPointers: navigation.hasTouchPointers,
    );
    if (spawnUp.matched) {
      navigation.clearVelocityTracker();
      navigation.scrollAxisLocker.reset();
      navigation.endTouchInteractionIfIdle();
      _syncTouchIdleState();
      surface.completeTapSpawn(
        event,
        spawnUp.target,
        toolState: readToolState(),
        selectedObjectId: readSelectedObjectId(),
        onSelectObject: onSelectObject,
      );
      return;
    }

    if (surface.supportsFling &&
        palmRejection.canStartTouchFling(
          wasTouchPan: wasTouchPan,
          remainingTouchCount: navigation.touchPointerCount,
        )) {
      final rawToolState = readToolState();
      final velocity = navigation.consumeFlingVelocity(
        timeStamp: event.timeStamp,
        localPosition: event.localPosition,
        lockScrollAxisAtFitZoom: rawToolState.lockScrollAxisAtFitZoom,
        isWhiteboard: surface.isWhiteboard,
        currentScale: surface.scale,
        fitScale: surface.fitScale,
      );
      if (velocity != null) surface.startFling(velocity);
      _syncTouchIdleState();
      return;
    }

    navigation.finalizeTouchRelease(removedTouch: removedTouch);
    _syncTouchIdleState();
    dispatcher.endActivePointer(event, surface: surface);
  }

  void handlePointerCancel(PointerCancelEvent event) {
    final nowMicros = resolveNowMicros(event);
    final isStylus = PalmRejectionArbiter.isStylusKind(event.kind);
    if (isStylus) {
      palmRejection.recordStylusActivity(nowMicros);
      dispatcher.releaseStylusSideButtonLatch(readToolState());
    }

    _objectClaimedPointers.remove(event.pointer);
    if (_cooldownHold.handleHeldTouchRelease(
      event,
      surface.notebook,
      navigation,
    )) {
      _cancelTouchTap(event.pointer);
      _syncTouchIdleState();
      return;
    }
    tapSpawn.cancelIfMatchingPointer(event.pointer);
    navigation.endMousePanIfMatching(event.pointer);
    final removedTouch = _detachTouchWithRollback(event, nowMicros);
    navigation.finalizeTouchRelease(removedTouch: removedTouch);
    if (event.kind == PointerDeviceKind.touch) _cancelTouchTap(event.pointer);
    _syncTouchIdleState();
    if (isStylus) palmRejection.releaseStylusLock();
    dispatcher.cancelActivePointer(event.pointer);
  }

  void handlePointerHover(PointerHoverEvent event) {
    if (!event.localPosition.isFinite || !surface.notebook.hasPages) {
      hoverCursor.clear();
      return;
    }
    final rawToolState = readToolState();
    final isStylus = PalmRejectionArbiter.isStylusKind(event.kind);
    if (isStylus) {
      final nowMicros = resolveNowMicros(event);
      if (palmRejection.isStylusDown) {
        palmRejection.releaseStylusLock();
        dispatcher.releaseStylusSideButtonLatch(rawToolState);
        dispatcher.cancelActiveGestureIfAny();
        _syncTouchIdleState();
      }
      palmRejection.recordStylusActivity(nowMicros);
      _handleStylusArrival(
        kind: event.kind,
        nowMicros: nowMicros,
        rawToolState: rawToolState,
        wasFlinging: surface.isFlinging,
      );
    }
    final effectiveToolState = dispatcher.resolveToolStateForPointer(
      isStylus: isStylus,
      buttons: event.buttons,
      rawToolState: rawToolState,
    );
    hoverCursor.updateHover(
      event: event,
      effectiveToolState: effectiveToolState,
      hasPages: true,
      isMousePanning: navigation.isMousePanning.value,
      isWhiteboard: surface.isWhiteboard,
      slots: surface.slots,
      viewportToSurface: surface.viewportToSurface,
      zoom: surface.scale,
    );
  }

  void handlePointerSignal(PointerSignalEvent event) {
    surface.stopFling();
    palmRollback.invalidate();
    navigation.handlePointerSignal(
      event,
      isCtrlPressed: isCtrlPressed(),
      isShiftPressed: isShiftPressed(),
      isZoomLocked: surface.isZoomLocked,
      onZoomAround: surface.zoomAround,
      onScroll: (delta, shift) =>
          surface.scrollByWheel(delta, isShiftPressed: shift),
    );
  }

  void _handleStylusArrival({
    required PointerDeviceKind kind,
    required int nowMicros,
    required EditorToolState rawToolState,
    required bool wasFlinging,
  }) {
    if (navigation.touchPointerCount >= 2) {
      palmRollback.invalidate();
      return;
    }
    final decision = palmRollback.consumeRollbackOnStylus(
      kind: kind,
      currentMatrix: surface.transformMatrix,
      palmRejectEnabled: rawToolState.rejectTouchForDrawing,
      readOnlyMode: rawToolState.readOnlyMode,
      isFlinging: wasFlinging,
      nowMicros: nowMicros,
    );
    if (decision == null) return;
    surface.stopFling();
    navigation.clearTouchPointers();
    tapSpawn.cancel();
    dispatcher.multiFingerTapRecognizer.reset();
    surface.restoreTransformMatrix(decision.snapshotMatrix);
  }

  void dispose() {
    hoverCursor.dispose();
    dispatcher.dispose();
    navigation.dispose();
    _cooldownHold.reset();
    palmRollback.reset();
    palmRejection.reset();
  }
}
