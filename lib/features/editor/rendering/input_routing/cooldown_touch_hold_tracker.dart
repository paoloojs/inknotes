// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/stylus_gesture_policy.dart';
import '../../state/notebook_editor_controller.dart';
import 'page_object_routing_helper.dart';
import 'palm_first_viewport_rollback_controller.dart';
import 'palm_rejection_arbiter.dart';
import 'pointer_canvas_dispatcher.dart';
import 'viewport_navigation_handler.dart';

/// Snapshot of a single touch pointer placed in temporary hold during
/// post-stylus palm cooldown or stylus hover while the stylus is lifted.
///
/// The held pointer cannot draw, pan, spawn objects, or deselect anything on
/// its own, but if a second finger arrives while it is still down, both
/// pointers are immediately promoted (`0 ms` delay) into 2-finger viewport
/// navigation (pinch-zoom / pan) without recording false rejected touches.
final class HeldCooldownTouch {
  HeldCooldownTouch({
    required this.pointerId,
    required this.initialLocalPosition,
    required this.initialTimeStamp,
    required this.downMicros,
  }) : currentLocalPosition = initialLocalPosition,
       currentTimeStamp = initialTimeStamp,
       lastActivityMicros = downMicros;

  final int pointerId;
  final Offset initialLocalPosition;
  Offset currentLocalPosition;
  final Duration initialTimeStamp;
  Duration currentTimeStamp;
  final int downMicros;
  int lastActivityMicros;
}

/// Pure-Dart state machine coordinating temporary single-finger hold and
/// immediate 2-finger promotion during post-stylus palm cooldown or stylus
/// hover (`!isStylusDown`).
final class CooldownTouchHoldTracker {
  /// Maximum inactivity duration for a held pointer before it is pruned as a
  /// stale/orphaned contact (e.g. OS dropped `PointerUp`/`PointerCancel`).
  static const int staleHoldTimeoutMicros = 1500000;

  /// Held-pointer travel threshold beyond which promotion enters pinch-zoom
  /// directly and permanently disqualifies multi-finger tap Undo/Redo.
  static const double heldTapSlopPx = 4.0;

  final Map<int, HeldCooldownTouch> _held = <int, HeldCooldownTouch>{};
  bool _multiTouchBypassActive = false;

  /// Whether at least one touch pointer is currently held awaiting a possible
  /// second finger.
  bool get hasHeld => _held.isNotEmpty;

  /// Number of currently held touch pointers.
  int get heldCount => _held.length;

  /// Whether an active multi-touch gesture has already bypassed the cooldown
  /// window (remains `true` until all touch pointers lift or a real stylus
  /// `PointerDown` arrives).
  bool get isMultiTouchBypassActive => _multiTouchBypassActive;

  /// Returns `true` if [pointerId] is currently held in cooldown limbo.
  bool containsHeldPointer(int pointerId) => _held.containsKey(pointerId);

  /// Places [pointerId] in temporary hold while suppressing single-finger
  /// drawing, panning, and deselection.
  void holdPointer({
    required int pointerId,
    required Offset localPosition,
    required Duration timeStamp,
    required int downMicros,
  }) {
    _held[pointerId] = HeldCooldownTouch(
      pointerId: pointerId,
      initialLocalPosition: localPosition,
      initialTimeStamp: timeStamp,
      downMicros: downMicros,
    );
  }

  /// Updates the latest screen position/timestamp of a held pointer so that
  /// promoting it to a 2-finger pinch anchors at its current contact point
  /// with zero jump. Returns `true` if [pointerId] was held and consumed.
  bool updateHeldPointer(
    int pointerId,
    Offset localPosition,
    Duration timeStamp, {
    int? nowMicros,
  }) {
    final entry = _held[pointerId];
    if (entry == null) return false;
    entry.currentLocalPosition = localPosition;
    entry.currentTimeStamp = timeStamp;
    entry.lastActivityMicros = nowMicros ?? timeStamp.inMicroseconds;
    return true;
  }

  /// Consumes a touch [PointerMoveEvent] if its pointer is currently held.
  bool handleTouchMove(PointerMoveEvent event, {int? nowMicros}) =>
      event.kind == PointerDeviceKind.touch &&
      updateHeldPointer(
        event.pointer,
        event.localPosition,
        event.timeStamp,
        nowMicros: nowMicros,
      );

  /// Prunes stale/orphaned held pointers that received no move/up/cancel for
  /// longer than [staleHoldTimeoutMicros].
  void pruneStaleHeldPointers(int nowMicros) {
    if (_held.isEmpty) return;
    _held.removeWhere((_, entry) {
      final idle = nowMicros - entry.lastActivityMicros;
      return idle < 0 || idle > staleHoldTimeoutMicros;
    });
  }

  /// Releases a held pointer on `PointerUp` or `PointerCancel` when no second
  /// finger ever joined. Returns `true` if [pointerId] was held (meaning it
  /// should now be counted as a rejected single-finger palm touch on up).
  bool releaseHeldPointer(int pointerId) => _held.remove(pointerId) != null;

  /// Handles `PointerUp` / `PointerCancel` for a held touch pointer, recording
  /// the rejected single-finger touch on `PointerUp` and clearing multi-touch
  /// bypass when idle.
  bool handleHeldTouchRelease(
    PointerEvent event,
    NotebookEditorController notebook,
    CanvasNavigationGestureHandler navigation,
  ) {
    if (event.kind != PointerDeviceKind.touch ||
        !releaseHeldPointer(event.pointer)) {
      return false;
    }
    if (event is PointerUpEvent && notebook.hasPages) {
      notebook.currentPage.canvasController.recordRejectedTouch();
    }
    if (!navigation.hasTouchPointers) {
      onAllTouchPointersReleased();
    }
    return true;
  }

  /// Preempts any held touches on stylus `PointerDown` and records each
  /// discarded single-finger palm contact on the active page.
  void preemptOnStylusDown(NotebookEditorController notebook) {
    final discarded = onStylusDownPreempt();
    for (var i = 0; i < discarded; i++) {
      notebook.currentPage.canvasController.recordRejectedTouch();
    }
  }

  /// Promotes all currently held pointers into active multi-touch navigation
  /// and activates the cooldown bypass for the duration of the gesture.
  List<HeldCooldownTouch> promoteAllForMultiTouch() {
    final promoted = _held.values.toList(growable: false);
    _held.clear();
    _multiTouchBypassActive = true;
    return promoted;
  }

  /// Marks the cooldown bypass active when a second finger joins a touch
  /// pointer that was already registered in viewport navigation.
  void activateMultiTouchBypass() {
    _multiTouchBypassActive = true;
  }

  /// Clears the multi-touch cooldown bypass once all touch pointers have lifted.
  void onAllTouchPointersReleased() {
    if (_held.isEmpty) {
      _multiTouchBypassActive = false;
    }
  }

  /// Preempts any held touches and clears the multi-touch bypass when a real
  /// stylus `PointerDown` contacts the screen. Returns the number of held
  /// single-finger touches that were discarded as palm contacts.
  int onStylusDownPreempt() {
    final discardedCount = _held.length;
    _held.clear();
    _multiTouchBypassActive = false;
    return discardedCount;
  }

  /// Arbitrates an incoming touch `PointerDownEvent` against active stylus
  /// lock, post-stylus cooldown, and stylus hover:
  /// - While `palmRejection.isStylusDown` is `true`, rejects immediately.
  /// - If a 1st finger was held (or another touch pointer is already active in
  ///   [navigation]), immediately promotes both pointers into 2-finger viewport
  ///   navigation (`0 ms` delay) without recording false rejected touches.
  /// - Otherwise, if cooldown/hover suppression is active, holds the 1st finger
  ///   in temporary limbo until a 2nd finger joins or it lifts.
  ///
  /// Returns `true` when [event] was fully handled (rejected, held, or promoted
  /// directly into multi-touch navigation).
  bool arbitrateTouchDown({
    required PointerDownEvent event,
    required NotebookEditorController notebook,
    required EditorToolState rawToolState,
    required int nowMicros,
    required PalmRejectionArbiter palmRejection,
    required PalmFirstViewportRollbackController palmRollback,
    required CanvasNavigationGestureHandler navigation,
    required DeferredTapSpawnController tapSpawn,
    required PointerCanvasDispatcher dispatcher,
  }) {
    if (palmRejection.isStylusDown) {
      dispatcher.multiFingerTapRecognizer.invalidateForNavigation();
      notebook.currentPage.canvasController.recordRejectedTouch();
      return true;
    }

    pruneStaleHeldPointers(nowMicros);
    _held.remove(event.pointer);

    if (hasHeld) {
      final wasAlreadyBypassing =
          isMultiTouchBypassActive || navigation.hasTouchPointers;
      final promoted = promoteAllForMultiTouch();
      tapSpawn.cancel();
      palmRollback.onMultiTouchDetected();
      dispatcher.cancelActiveGestureIfAny();
      var disqualifyTap = wasAlreadyBypassing;
      for (final held in promoted) {
        navigation.registerTouchPointer(
          held.pointerId,
          held.currentLocalPosition,
          timeStamp: held.currentTimeStamp,
          beginInteraction: true,
        );
        final movedDuringHold =
            (held.currentLocalPosition - held.initialLocalPosition).distance;
        final holdElapsed = nowMicros - held.downMicros;
        if (movedDuringHold > heldTapSlopPx ||
            holdElapsed < 0 ||
            holdElapsed >
                MultiFingerTapRecognizer.defaultMaxArrivalSpreadMs * 1000) {
          disqualifyTap = true;
        }
      }
      navigation.registerTouchPointer(
        event.pointer,
        event.localPosition,
        timeStamp: event.timeStamp,
        beginInteraction: true,
      );
      if (disqualifyTap) {
        dispatcher.multiFingerTapRecognizer.invalidateForNavigation();
      } else {
        for (final held in promoted) {
          if (rawToolState.multiFingerUndoRedoEnabled) {
            dispatcher.multiFingerTapRecognizer.onTouchDown(
              held.pointerId,
              held.initialLocalPosition.dx,
              held.initialLocalPosition.dy,
              held.downMicros,
            );
            if (held.currentLocalPosition != held.initialLocalPosition) {
              dispatcher.multiFingerTapRecognizer.onTouchMove(
                held.pointerId,
                held.currentLocalPosition.dx,
                held.currentLocalPosition.dy,
                nowMicros,
              );
            }
          }
        }
        dispatcher.handleMultiFingerTouchDown(
          event,
          nowMicros: nowMicros,
          rawToolState: rawToolState,
        );
      }
      return true;
    }

    if (!palmRejection.shouldSuppressTouchDown(
      nowMicros,
      palmCooldownMs: rawToolState.palmCooldownMs,
    )) {
      return false;
    }

    if (navigation.hasTouchPointers || isMultiTouchBypassActive) {
      final wasBypassing = isMultiTouchBypassActive;
      activateMultiTouchBypass();
      tapSpawn.cancel();
      palmRollback.onMultiTouchDetected();
      dispatcher.cancelActiveGestureIfAny();
      navigation.registerTouchPointer(
        event.pointer,
        event.localPosition,
        timeStamp: event.timeStamp,
        beginInteraction: true,
      );
      if (wasBypassing) {
        dispatcher.multiFingerTapRecognizer.invalidateForNavigation();
      } else {
        dispatcher.handleMultiFingerTouchDown(
          event,
          nowMicros: nowMicros,
          rawToolState: rawToolState,
        );
      }
      return true;
    }

    holdPointer(
      pointerId: event.pointer,
      localPosition: event.localPosition,
      timeStamp: event.timeStamp,
      downMicros: nowMicros,
    );
    return true;
  }

  /// Resets all internal state (e.g., on dispose or read-only mode entry).
  void reset() {
    _held.clear();
    _multiTouchBypassActive = false;
  }
}
