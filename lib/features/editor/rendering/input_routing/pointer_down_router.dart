// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../domain/editor_tool_state.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import 'canvas_hover_cursor_controller.dart';
import 'cooldown_touch_hold_tracker.dart';
import 'input_routing_surface.dart';
import 'page_object_routing_helper.dart';
import 'palm_first_viewport_rollback_controller.dart';
import 'palm_rejection_arbiter.dart';
import 'pointer_canvas_dispatcher.dart';
import 'viewport_navigation_handler.dart';

/// Handles the ordered `PointerDownEvent` arbitration pipeline shared by both
/// [InputRouter] and [TwoPageSpreadInputRouter]:
/// 1. Stylus activity & object-claimed pointer guards.
/// 2. Read-only navigation routing.
/// 3. Post-stylus palm cooldown & active stylus lock suppression.
/// 4. Stylus side-button resolution & desktop mouse panning.
/// 5. Page-object hit-testing, deselection, and deferred tap-to-spawn arming.
/// 6. Palm-rejection touch navigation vs. stylus/touch/mouse canvas dispatch.
final class PointerDownRouter {
  const PointerDownRouter({
    required this.surface,
    required this.palmRejection,
    required this.palmRollback,
    required this.cooldownHold,
    required this.navigation,
    required this.tapSpawn,
    required this.hoverCursor,
    required this.dispatcher,
    required this.objectClaimedPointers,
    required this.readToolState,
    required this.readSelectedObjectId,
    required this.onSelectObject,
    required this.onStylusArrival,
    required this.resolveNowMicros,
    required this.onUnfocusText,
    required this.isSpacePressed,
  });

  final InputRoutingSurface surface;
  final PalmRejectionArbiter palmRejection;
  final PalmFirstViewportRollbackController palmRollback;
  final CooldownTouchHoldTracker cooldownHold;
  final CanvasNavigationGestureHandler navigation;
  final DeferredTapSpawnController tapSpawn;
  final CanvasHoverCursorController hoverCursor;
  final PointerCanvasDispatcher dispatcher;
  final Set<int> objectClaimedPointers;
  final EditorToolState Function() readToolState;
  final String? Function() readSelectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final void Function({
    required PointerDeviceKind kind,
    required int nowMicros,
    required EditorToolState rawToolState,
    required bool wasFlinging,
  })
  onStylusArrival;
  final int Function(PointerEvent event) resolveNowMicros;
  final VoidCallback onUnfocusText;
  final bool Function() isSpacePressed;

  void handlePointerDown(PointerDownEvent event) {
    if (!event.localPosition.isFinite) return;
    hoverCursor.clearToolHover();
    final wasFlinging = surface.isFlinging;
    surface.stopFling();
    final notebook = surface.notebook;
    if (!notebook.hasPages) return;

    final nowMicros = resolveNowMicros(event);
    final kind = event.kind;
    final isStylus = PalmRejectionArbiter.isStylusKind(kind);

    if (isStylus) {
      palmRejection.recordStylusActivity(nowMicros);
      dispatcher.multiFingerTapRecognizer.invalidateForNavigation();
      cooldownHold.preemptOnStylusDown(notebook);
    }

    if (objectClaimedPointers.contains(event.pointer) ||
        surface.tryClaimPriorityOverlay(event, objectClaimedPointers)) {
      tapSpawn.cancel();
      palmRollback.invalidate();
      return;
    }

    final rawToolState = readToolState();

    // Read-Only Mode: route all inputs strictly to viewport navigation.
    if (rawToolState.readOnlyMode) {
      palmRollback.invalidate();
      _handleReadOnlyDown(event, rawToolState, isStylus: isStylus);
      return;
    }

    // Palm-first viewport rollback: must execute BEFORE viewportToSurface so
    // the stylus down-point and hit-testing use the restored camera matrix.
    if (isStylus) {
      onStylusArrival(
        kind: kind,
        nowMicros: nowMicros,
        rawToolState: rawToolState,
        wasFlinging: wasFlinging,
      );
    }

    // Post-stylus palm cooldown & active stylus lock on touch (checked before
    // deselection, tap-spawn, drawing, pan, or multi-finger undo/redo).
    if (kind == PointerDeviceKind.touch) {
      if (cooldownHold.arbitrateTouchDown(
        event: event,
        notebook: notebook,
        rawToolState: rawToolState,
        nowMicros: nowMicros,
        palmRejection: palmRejection,
        palmRollback: palmRollback,
        navigation: navigation,
        tapSpawn: tapSpawn,
        dispatcher: dispatcher,
      )) {
        return;
      }
      dispatcher.handleMultiFingerTouchDown(
        event,
        nowMicros: nowMicros,
        rawToolState: rawToolState,
      );
    }

    tapSpawn.cancelIfOtherPointer(event.pointer);

    final effectiveToolState = dispatcher.resolveToolStateForPointer(
      isStylus: isStylus,
      buttons: event.buttons,
      rawToolState: rawToolState,
    );

    if (kind == PointerDeviceKind.mouse) {
      if (CanvasNavigationGestureHandler.isMiddleOrRightMouseButton(
            event.buttons,
          ) ||
          isSpacePressed()) {
        tapSpawn.cancel();
        palmRollback.invalidate();
        navigation.beginMousePan(event.pointer, event.localPosition);
        return;
      }
      if ((event.buttons & kPrimaryMouseButton) == 0) return;
    }

    final surfacePos = surface.viewportToSurface(event.localPosition);
    final targetSlot = surface.findSlot(
      surfacePos,
      edgeSlop: surface.pointerDownEdgeSlop(effectiveToolState),
    );

    final rawSelectedId = readSelectedObjectId();
    final hadSelectedObject =
        rawSelectedId != null &&
        notebook.pages.any((p) => p.objectById(rawSelectedId) != null);
    if (rawSelectedId != null && !hadSelectedObject) onSelectObject?.call(null);
    if (_handleObjectOrTapSpawnDown(
      event: event,
      notebook: notebook,
      surfacePos: surfacePos,
      targetSlot: targetSlot,
      rawToolState: rawToolState,
      effectiveToolState: effectiveToolState,
      rawSelectedId: rawSelectedId,
      hadSelectedObject: hadSelectedObject,
      nowMicros: nowMicros,
    )) {
      return;
    }

    // Palm rejection ON: touch always pans/zooms.
    if (kind == PointerDeviceKind.touch &&
        effectiveToolState.rejectTouchForDrawing) {
      final page = targetSlot?.page ?? notebook.currentPage;
      page.canvasController.recordRejectedTouch();
      _registerTouchPointer(
        event,
        rawToolState: rawToolState,
        nowMicros: nowMicros,
        beginInteraction: true,
      );
      return;
    }

    if (targetSlot == null) {
      if (surface.panTouchOutsideSlotsWhenDrawingAllowed &&
          kind == PointerDeviceKind.touch) {
        _registerTouchPointer(
          event,
          rawToolState: rawToolState,
          nowMicros: nowMicros,
          beginInteraction: true,
        );
      }
      return;
    }

    if (targetSlot.index != notebook.currentPageIndex) {
      notebook.setCurrentPageIndexFromScroll(targetSlot.index);
    }

    final page = targetSlot.page;
    final pagePos = ViewportController.stripToPage(surfacePos, targetSlot);
    surface.bindPageCallbacks(page);

    if (isStylus) {
      dispatcher.startStylusPointer(
        event: event,
        surface: surface,
        targetSlot: targetSlot,
        pagePos: pagePos,
        effectiveToolState: effectiveToolState,
        zoom: surface.scale,
        onPreemptTouchNavigation: navigation.clearTouchPointers,
      );
      return;
    }

    if (kind == PointerDeviceKind.touch) {
      _registerTouchPointer(
        event,
        rawToolState: rawToolState,
        nowMicros: nowMicros,
      );
      if (palmRejection.shouldCancelDrawingForMultiTouch(
        navigation.touchPointerCount,
      )) {
        dispatcher.cancelActiveGestureIfAny();
        navigation.beginTouchInteraction();
        return;
      }
    }

    dispatcher.startNonStylusPointer(
      event: event,
      surface: surface,
      targetSlot: targetSlot,
      pagePos: pagePos,
      effectiveToolState: effectiveToolState,
      zoom: surface.scale,
    );
  }

  void _handleReadOnlyDown(
    PointerDownEvent event,
    EditorToolState rawToolState, {
    required bool isStylus,
  }) {
    tapSpawn.cancel();
    hoverCursor.clear();
    dispatcher.multiFingerTapRecognizer.reset();
    if (isStylus) {
      dispatcher.syncStylusSideButton(
        buttons: event.buttons,
        rawToolState: rawToolState,
        forceReadOnly: true,
      );
    }
    if (event.kind == PointerDeviceKind.touch) {
      navigation.registerTouchPointer(
        event.pointer,
        event.localPosition,
        timeStamp: event.timeStamp,
        beginInteraction: true,
      );
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        !CanvasNavigationGestureHandler.isAnyPrimaryActionMouseButton(
          event.buttons,
        )) {
      return;
    }
    navigation.beginMousePan(event.pointer, event.localPosition);
  }

  bool _handleObjectOrTapSpawnDown({
    required PointerDownEvent event,
    required NotebookEditorController notebook,
    required Offset surfacePos,
    required PageSlot? targetSlot,
    required EditorToolState rawToolState,
    required EditorToolState effectiveToolState,
    required String? rawSelectedId,
    required bool hadSelectedObject,
    required int nowMicros,
  }) {
    final kind = event.kind;
    if (targetSlot != null) {
      final page = targetSlot.page;
      final pagePos = ViewportController.stripToPage(surfacePos, targetSlot);

      // Priority 1: When an object is selected (and Lasso is not active) and
      // PointerDown lands on its mini-toolbar, resize/rotation handles, or
      // body, ALWAYS yield the pointer to the selected object without spawning
      // a second object, switching to an overlapping background object, or
      // starting canvas pan/scroll.
      final isLassoActive =
          effectiveToolState.activeMode == EditorActiveMode.lasso ||
          page.canvasController.hasLassoSelection;
      if (!isLassoActive &&
          !page.canvasController.polylineDraft.isActive &&
          hadSelectedObject &&
          surface.hitsSelectedObject(page, pagePos, rawSelectedId)) {
        tapSpawn.cancel();
        palmRollback.invalidate();
        if (targetSlot.index != notebook.currentPageIndex) {
          notebook.setCurrentPageIndexFromScroll(targetSlot.index);
        }
        return true;
      }

      // Priority 2: With Shape, TextBox, StickyNote, or StudyTape tool active,
      // tapping an existing unlocked object of the same type (or a tool-less
      // unlocked object like Image/Equation/Link) re-selects it for direct
      // editing instead of spawning a duplicate on top.
      if (!page.canvasController.polylineDraft.isActive &&
          effectiveToolState.activeMode.isObjectTool) {
        final hitObj = surface.hitTestSelectableObject(
          page,
          pagePos,
          effectiveToolState.activeMode,
        );
        if (hitObj != null) {
          tapSpawn.cancel();
          palmRollback.invalidate();
          if (targetSlot.index != notebook.currentPageIndex) {
            notebook.setCurrentPageIndexFromScroll(targetSlot.index);
          }
          if (surface.selectHitObjectOnObjectToolDown &&
              hitObj.id != rawSelectedId) {
            onSelectObject?.call(hitObj.id);
          }
          return true;
        }
      }

      // Priority 3: Tapping empty space deselects any active object without
      // immediately spawning a new shape/text/sticky on that same tap.
      if (hadSelectedObject) {
        onUnfocusText();
        onSelectObject?.call(null);
        if (effectiveToolState.activeMode.isObjectTool) {
          if (kind == PointerDeviceKind.touch) {
            _registerTouchPointer(
              event,
              rawToolState: rawToolState,
              nowMicros: nowMicros,
              beginInteraction: effectiveToolState.rejectTouchForDrawing,
            );
          }
          return true;
        }
      }

      if (DeferredTapSpawnController.isTapSpawnMode(
        effectiveToolState.activeMode,
      )) {
        if (kind == PointerDeviceKind.touch) {
          _registerTouchPointer(
            event,
            rawToolState: rawToolState,
            nowMicros: nowMicros,
          );
          if (palmRejection.shouldCancelPendingSpawnOnTouch(
            navigation.touchPointerCount,
          )) {
            tapSpawn.cancel();
            navigation.beginTouchInteraction();
            return true;
          }
        }
        if (page.isWhiteboard ||
            (pagePos.x >= 0 &&
                pagePos.x <= page.width &&
                pagePos.y >= 0 &&
                pagePos.y <= page.height)) {
          if (PalmRejectionArbiter.isStylusKind(kind)) {
            palmRejection.engageStylusLock();
          }
          tapSpawn.begin(
            pointerId: event.pointer,
            startLocalPos: event.localPosition,
            slot: targetSlot,
            pagePos: pagePos,
          );
        }
        return true;
      }
    } else if (hadSelectedObject) {
      onUnfocusText();
      onSelectObject?.call(null);
    }
    if (DeferredTapSpawnController.isTapSpawnMode(
      effectiveToolState.activeMode,
    )) {
      if (kind == PointerDeviceKind.touch && !palmRejection.isStylusDown) {
        _registerTouchPointer(
          event,
          rawToolState: rawToolState,
          nowMicros: nowMicros,
          beginInteraction: true,
        );
      }
      return true;
    }
    return false;
  }

  void _registerTouchPointer(
    PointerDownEvent event, {
    required EditorToolState rawToolState,
    required int nowMicros,
    bool beginInteraction = false,
  }) {
    final matrixBefore = surface.transformMatrix;
    navigation.registerTouchPointer(
      event.pointer,
      event.localPosition,
      timeStamp: event.timeStamp,
      beginInteraction: beginInteraction,
    );
    if (navigation.touchPointerCount == 1) {
      palmRollback.onSingleTouchStart(
        pointerId: event.pointer,
        startPosition: event.localPosition,
        currentMatrix: matrixBefore,
        palmRejectEnabled: rawToolState.rejectTouchForDrawing,
        readOnlyMode: rawToolState.readOnlyMode,
        nowMicros: nowMicros,
      );
    } else {
      palmRollback.onMultiTouchDetected();
    }
  }
}
