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
import 'cross_page_pointer_handoff.dart';
import 'input_routing_surface.dart';
import 'palm_rejection_arbiter.dart';

/// Shared active-page gesture dispatcher, cross-page handoff host, stylus
/// side-button synchronizer, and multi-finger tap undo/redo coordinator used
/// by both [InputRouter] and [TwoPageSpreadInputRouter].
final class PointerCanvasDispatcher {
  PointerCanvasDispatcher({
    required this.palmRejection,
    required this.readStylusSideButtonController,
    MultiFingerTapRecognizer? multiFingerTapRecognizer,
  }) : multiFingerTapRecognizer =
           multiFingerTapRecognizer ?? MultiFingerTapRecognizer() {
    _handoff = CrossPagePointerHandoff(
      onActiveGesturePageIdChanged: _updateActiveGesturePageId,
    );
  }

  final PalmRejectionArbiter palmRejection;
  final StylusSideButtonController Function() readStylusSideButtonController;
  final MultiFingerTapRecognizer multiFingerTapRecognizer;

  /// Page ID currently receiving an active ink/shape/lasso/eraser gesture so
  /// viewport culling never unmounts a page mid-stroke.
  final ValueNotifier<String?> activeGesturePageId = ValueNotifier<String?>(
    null,
  );

  late final CrossPagePointerHandoff _handoff;

  PageSlot? get activeGestureSlot => _handoff.activeSlot;

  int? get activeCanvasPointerId =>
      _handoff.activePointerId ??
      _handoff.activeSlot?.page.canvasController.activePointerId;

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
    required InputRoutingSurface surface,
    required PageSlot targetSlot,
    required Vec2 pagePos,
    required EditorToolState effectiveToolState,
    required double zoom,
    required VoidCallback onPreemptTouchNavigation,
  }) {
    final prevPtrId = activeCanvasPointerId;
    if (prevPtrId != null &&
        palmRejection.shouldPreemptActivePointer(
          activePointerId: prevPtrId,
          incomingStylusPointerId: event.pointer,
        )) {
      _handoff.cancel(prevPtrId);
    }
    palmRejection.engageStylusLock();
    onPreemptTouchNavigation();

    final forceEraser =
        event.kind == PointerDeviceKind.invertedStylus ||
        readStylusSideButtonController().currentLatch ==
            StylusSideButtonAction.eraser;
    _handoff.start(
      event: event,
      surface: surface,
      targetSlot: targetSlot,
      pagePos: pagePos,
      effectiveToolState: effectiveToolState,
      forceEraser: forceEraser,
      zoom: zoom,
    );
  }

  /// Starts a mouse or touch drawing/tool gesture on [targetSlot].
  void startNonStylusPointer({
    required PointerDownEvent event,
    required InputRoutingSurface surface,
    required PageSlot targetSlot,
    required Vec2 pagePos,
    required EditorToolState effectiveToolState,
    required double zoom,
  }) {
    if (_handoff.isActive) return;
    _handoff.start(
      event: event,
      surface: surface,
      targetSlot: targetSlot,
      pagePos: pagePos,
      effectiveToolState: effectiveToolState,
      forceEraser: false,
      zoom: zoom,
    );
  }

  /// Forwards a `PointerMoveEvent` through the cross-page handoff coordinator
  /// if [event] owns the active canvas pointer.
  void updateActivePointer(
    PointerMoveEvent event, {
    required InputRoutingSurface surface,
  }) => _handoff.update(event, surface: surface);

  /// Forwards a `PointerUpEvent` through the cross-page handoff coordinator if
  /// [event] owns the active canvas pointer.
  void endActivePointer(
    PointerUpEvent event, {
    required InputRoutingSurface surface,
  }) => _handoff.end(event, surface: surface);

  /// Cancels the active page gesture with [pointerId] (used on `PointerCancel`).
  void cancelActivePointer(int pointerId) => _handoff.cancel(pointerId);

  /// Cancels any active pointer on the current gesture slot (used when a
  /// second touch finger preempts 1-finger touch drawing).
  void cancelActiveGestureIfAny() => _handoff.cancel();

  void _updateActiveGesturePageId(String? nextId) {
    if (activeGesturePageId.value != nextId) {
      activeGesturePageId.value = nextId;
    }
  }

  void dispose() {
    _handoff.cancel();
    multiFingerTapRecognizer.reset();
    activeGesturePageId.dispose();
  }
}
