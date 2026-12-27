// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/stylus_gesture_policy.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport_controller.dart';
import 'palm_rejection_arbiter.dart';

/// Shared active-page gesture dispatcher, stylus side-button synchronizer, and
/// multi-finger tap undo/redo coordinator used by both [InputRouter] and
/// [TwoPageSpreadInputRouter].
final class PointerCanvasDispatcher {
  PointerCanvasDispatcher({
    required this.palmRejection,
    required this.readStylusSideButtonController,
    MultiFingerTapRecognizer? multiFingerTapRecognizer,
  }) : multiFingerTapRecognizer =
           multiFingerTapRecognizer ?? MultiFingerTapRecognizer();

  final PalmRejectionArbiter palmRejection;
  final StylusSideButtonController Function() readStylusSideButtonController;
  final MultiFingerTapRecognizer multiFingerTapRecognizer;

  /// Page ID currently receiving an active ink/shape/lasso/eraser gesture so
  /// viewport culling never unmounts a page mid-stroke.
  final ValueNotifier<String?> activeGesturePageId = ValueNotifier<String?>(
    null,
  );

  PageSlot? _activeGestureSlot;

  PageSlot? get activeGestureSlot => _activeGestureSlot;

  int? get activeCanvasPointerId =>
      _activeGestureSlot?.page.canvasController.activePointerId;

  /// Resolves the effective transient [EditorToolState] for [event], syncing
  /// stylus barrel/side-button latches when [isStylus] is `true`.
  EditorToolState resolveToolStateForPointer({
    required bool isStylus,
    required int buttons,
    required EditorToolState rawToolState,
  }) {
    if (!isStylus) return rawToolState;
    final sideButtons = readStylusSideButtonController();
    sideButtons.updateFromPointerButtons(
      buttons: buttons,
      configuredAction: rawToolState.stylusSideButtonAction,
      binding: rawToolState.stylusButtonBinding,
      readOnly: rawToolState.readOnlyMode,
    );
    return sideButtons.effectiveToolState(rawToolState);
  }

  /// Updates the stylus side-button latch from a stylus move/hover/readOnly
  /// event without returning a derived tool state.
  void syncStylusSideButton({
    required int buttons,
    required EditorToolState rawToolState,
    bool? forceReadOnly,
  }) {
    readStylusSideButtonController().updateFromPointerButtons(
      buttons: buttons,
      configuredAction: rawToolState.stylusSideButtonAction,
      binding: rawToolState.stylusButtonBinding,
      readOnly: forceReadOnly ?? rawToolState.readOnlyMode,
    );
  }

  /// Releases the stylus pointer-button latch on `PointerUp` / `PointerCancel`.
  void releaseStylusSideButtonLatch(EditorToolState rawToolState) {
    readStylusSideButtonController().releasePointerLatch(
      configuredAction: rawToolState.stylusSideButtonAction,
      readOnly: rawToolState.readOnlyMode,
    );
  }

  /// Feeds a touch-down event into [multiFingerTapRecognizer].
  void handleMultiFingerTouchDown(
    PointerDownEvent event, {
    required int nowMicros,
    required EditorToolState rawToolState,
  }) {
    if (rawToolState.multiFingerUndoRedoEnabled) {
      multiFingerTapRecognizer.onTouchDown(
        event.pointer,
        event.localPosition.dx,
        event.localPosition.dy,
        nowMicros,
      );
    } else {
      multiFingerTapRecognizer.reset();
    }
  }

  /// Feeds a touch-move event into [multiFingerTapRecognizer].
  void handleMultiFingerTouchMove(
    PointerMoveEvent event, {
    required int nowMicros,
    required EditorToolState rawToolState,
  }) {
    if (rawToolState.readOnlyMode || !rawToolState.multiFingerUndoRedoEnabled) {
      multiFingerTapRecognizer.reset();
    } else {
      multiFingerTapRecognizer.onTouchMove(
        event.pointer,
        event.localPosition.dx,
        event.localPosition.dy,
        nowMicros,
      );
    }
  }

  /// Feeds a touch-up event into [multiFingerTapRecognizer] and dispatches
  /// Undo/Redo when a 2-finger or 3-finger tap completes cleanly.
  void handleMultiFingerTouchUp(
    PointerUpEvent event, {
    required int nowMicros,
    required EditorToolState rawToolState,
    required NotebookEditorController notebook,
    required VoidCallback? onMultiFingerUndo,
    required VoidCallback? onMultiFingerRedo,
  }) {
    if (rawToolState.readOnlyMode || !rawToolState.multiFingerUndoRedoEnabled) {
      multiFingerTapRecognizer.reset();
      return;
    }
    final tapResult = multiFingerTapRecognizer.onTouchUp(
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

  /// Starts a highest-priority stylus gesture on [targetSlot], preempting any
  /// stale active pointer and engaging the palm-rejection stylus lock.
  void startStylusPointer({
    required PointerDownEvent event,
    required PageSlot targetSlot,
    required Vec2 pagePos,
    required EditorToolState effectiveToolState,
    required double zoom,
    required VoidCallback onPreemptTouchNavigation,
  }) {
    final prevSlot = _activeGestureSlot;
    final prevPtrId = prevSlot?.page.canvasController.activePointerId;
    if (prevSlot != null &&
        palmRejection.shouldPreemptActivePointer(
          activePointerId: prevPtrId,
          incomingStylusPointerId: event.pointer,
        )) {
      prevSlot.page.canvasController.cancelPointer(prevPtrId!);
    }
    palmRejection.engageStylusLock();
    onPreemptTouchNavigation();
    _setActiveGestureSlot(targetSlot);

    final forceEraser =
        event.kind == PointerDeviceKind.invertedStylus ||
        readStylusSideButtonController().currentLatch ==
            StylusSideButtonAction.eraser;
    final page = targetSlot.page;
    page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: PalmRejectionArbiter.normalizePressure(event),
      hasHardwarePressure: PalmRejectionArbiter.hasHardwarePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: event.kind,
      toolState: effectiveToolState,
      forceEraser: forceEraser,
      zoom: zoom,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
    if (page.canvasController.activePointerId == null) {
      _setActiveGestureSlot(null);
    }
  }

  /// Starts a mouse or touch drawing/tool gesture on [targetSlot].
  void startNonStylusPointer({
    required PointerDownEvent event,
    required PageSlot targetSlot,
    required Vec2 pagePos,
    required EditorToolState effectiveToolState,
    required double zoom,
  }) {
    _setActiveGestureSlot(targetSlot);
    final page = targetSlot.page;
    page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: PalmRejectionArbiter.normalizePressure(event),
      hasHardwarePressure: PalmRejectionArbiter.hasHardwarePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: event.kind,
      toolState: effectiveToolState,
      zoom: zoom,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
    if (page.canvasController.activePointerId == null) {
      _setActiveGestureSlot(null);
    }
  }

  /// Forwards a `PointerMoveEvent` to the active page gesture if [event] owns
  /// the active canvas pointer.
  void updateActivePointer(
    PointerMoveEvent event, {
    required Offset Function(Offset viewportPos) viewportToSurface,
  }) {
    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;
    if (activeSlot == null ||
        activeController == null ||
        activeController.activePointerId != event.pointer) {
      return;
    }
    final pagePos = ViewportController.stripToPage(
      viewportToSurface(event.localPosition),
      activeSlot,
    );
    activeController.updatePointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: PalmRejectionArbiter.normalizePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: event.kind,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
  }

  /// Forwards a `PointerUpEvent` to the active page gesture if [event] owns
  /// the active canvas pointer.
  void endActivePointer(
    PointerUpEvent event, {
    required Offset Function(Offset viewportPos) viewportToSurface,
  }) {
    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;
    if (activeSlot == null ||
        activeController == null ||
        activeController.activePointerId != event.pointer) {
      return;
    }
    final pagePos = ViewportController.stripToPage(
      viewportToSurface(event.localPosition),
      activeSlot,
    );
    activeController.endPointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: PalmRejectionArbiter.normalizePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
    );
    _setActiveGestureSlot(null);
  }

  /// Cancels the active page gesture with [pointerId] (used on `PointerCancel`).
  void cancelActivePointer(int pointerId) {
    final activeSlot = _activeGestureSlot;
    if (activeSlot != null) {
      activeSlot.page.canvasController.cancelPointer(pointerId);
      _setActiveGestureSlot(null);
    }
  }

  /// Cancels any active pointer on the current gesture slot (used when a
  /// second touch finger preempts 1-finger touch drawing).
  void cancelActiveGestureIfAny() {
    final activeSlot = _activeGestureSlot;
    final activeId = activeSlot?.page.canvasController.activePointerId;
    if (activeSlot != null && activeId != null) {
      activeSlot.page.canvasController.cancelPointer(activeId);
    }
    _setActiveGestureSlot(null);
  }

  void _setActiveGestureSlot(PageSlot? slot) {
    _activeGestureSlot = slot;
    final nextId = slot?.page.id;
    if (activeGesturePageId.value != nextId) {
      activeGesturePageId.value = nextId;
    }
  }

  void dispose() {
    final activePage = _activeGestureSlot?.page;
    final ptrId = activePage?.canvasController.activePointerId;
    if (activePage != null && ptrId != null) {
      activePage.canvasController.cancelPointer(ptrId);
    }
    _activeGestureSlot = null;
    multiFingerTapRecognizer.reset();
    activeGesturePageId.dispose();
  }
}
