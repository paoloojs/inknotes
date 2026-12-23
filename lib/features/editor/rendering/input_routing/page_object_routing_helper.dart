// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../presentation/widgets/page_objects_layer.dart';
import '../../state/viewport_controller.dart';

/// Resolved target produced when a deferred tap-to-spawn gesture completes
/// cleanly within [DeferredTapSpawnController.spawnTapSlopPx].
final class PendingSpawnTarget {
  const PendingSpawnTarget({required this.slot, required this.pagePos});

  final PageSlot slot;
  final Vec2 pagePos;
}

/// Outcome of processing a `PointerMove` while a tap-to-spawn gesture is armed.
enum PendingSpawnMoveOutcome {
  /// No pending spawn was active or the event belonged to another pointer.
  none,

  /// The pending spawn was canceled (dragged past slop or multi-touch).
  canceled,

  /// Touch pointer moved within slop; caller should suppress pan until slop
  /// is exceeded.
  holdWithinSlop,
}

/// Pure state machine for deferred TextBox / StickyNote / StudyTape tap-to-spawn
/// creation (spawns only on `PointerUp` if a single pointer moved less than
/// [spawnTapSlopPx], avoiding accidental boxes during pan or pinch gestures).
final class DeferredTapSpawnController {
  DeferredTapSpawnController({this.slopPx = spawnTapSlopPx});

  static const double spawnTapSlopPx = 10.0;

  final double slopPx;

  int? _pointerId;
  Offset? _startLocalPos;
  PageSlot? _slot;
  Vec2? _pagePos;

  bool get hasPendingSpawn => _pointerId != null;
  int? get pendingPointerId => _pointerId;

  static bool isTapSpawnMode(EditorActiveMode mode) =>
      mode == EditorActiveMode.textBox ||
      mode == EditorActiveMode.stickyNote ||
      mode == EditorActiveMode.studyTape;

  void begin({
    required int pointerId,
    required Offset startLocalPos,
    required PageSlot slot,
    required Vec2 pagePos,
  }) {
    _pointerId = pointerId;
    _startLocalPos = startLocalPos;
    _slot = slot;
    _pagePos = pagePos;
  }

  void cancel() {
    _pointerId = null;
    _startLocalPos = null;
    _slot = null;
    _pagePos = null;
  }

  void cancelIfOtherPointer(int pointerId) {
    if (_pointerId != null && _pointerId != pointerId) {
      cancel();
    }
  }

  void cancelIfMatchingPointer(int pointerId) {
    if (_pointerId == pointerId) {
      cancel();
    }
  }

  PendingSpawnMoveOutcome handleMove({
    required int pointerId,
    required Offset localPosition,
    required bool isTouch,
    required int activeTouchCount,
  }) {
    if (_pointerId == null) return PendingSpawnMoveOutcome.none;
    if (activeTouchCount >= 2) {
      cancel();
      return PendingSpawnMoveOutcome.canceled;
    }
    if (_pointerId == pointerId && _startLocalPos != null) {
      final dist = (localPosition - _startLocalPos!).distance;
      if (dist >= slopPx) {
        cancel();
        return PendingSpawnMoveOutcome.canceled;
      }
      if (isTouch) {
        return PendingSpawnMoveOutcome.holdWithinSlop;
      }
    }
    return PendingSpawnMoveOutcome.none;
  }

  /// Evaluates [PointerUpEvent] against an armed spawn pointer.
  ///
  /// Returns `matched: true` when [pointerId] owned the pending spawn (even if
  /// it moved past slop or another touch finger remained active, in which case
  /// `target` is `null`).
  ({bool matched, PendingSpawnTarget? target}) consumeOnUp({
    required int pointerId,
    required Offset localPosition,
    required bool hasRemainingTouchPointers,
  }) {
    if (_pointerId != pointerId) {
      return (matched: false, target: null);
    }
    final slot = _slot;
    final pagePos = _pagePos;
    final startLocal = _startLocalPos;
    cancel();

    final movedTooFar =
        startLocal != null && (localPosition - startLocal).distance >= slopPx;
    if (!movedTooFar &&
        !hasRemainingTouchPointers &&
        slot != null &&
        pagePos != null) {
      return (
        matched: true,
        target: PendingSpawnTarget(slot: slot, pagePos: pagePos),
      );
    }
    return (matched: true, target: null);
  }
}

/// Page-object hit-testing, tap-to-spawn creation, and bridge callback wiring
/// helpers extracted from [InputRouter].
abstract final class PageObjectRoutingHelper {
  static const Uuid _uuid = Uuid();

  /// Returns the topmost persisted [PageObject] on [page] whose oriented
  /// bounding box (inflated by [inflate]) contains [pagePos], or `null`.
  static PageObject? hitTestObject(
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

  /// Returns `true` if [pagePos] hits any persisted object (respecting
  /// rotation), the selected object's mini-toolbar, or its zoom-invariant
  /// resize/rotation handles.
  static bool hitsAnyObject({
    required EditorPageSession page,
    required Vec2 pagePos,
    required String? selectedObjectId,
    required double scale,
  }) {
    if (hitTestObject(page, pagePos) != null) {
      return true;
    }
    if (selectedObjectId == null) return false;
    final pt = Offset(pagePos.x, pagePos.y);
    final isUnbounded = page.isWhiteboard;
    for (final obj in page.objects) {
      if (obj.id != selectedObjectId) continue;

      final toolbarRect = PageObjectsLayer.toolbarRectFor(
        obj,
        page.width,
        page.height,
        unbounded: isUnbounded,
      ).inflate(12.0);
      if (toolbarRect.contains(pt)) return true;

      if (!obj.isLocked) {
        final handleHit = PageObjectsLayer.interactiveHandleHitSizeForZoom(
          scale,
        );
        final handleRadius = handleHit * 0.5 + 4.0;
        final rotateCenter = PageObjectsLayer.objectRotateHandleCenterFor(
          obj,
          scale,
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

  /// Spawns a new [TextPageObject], [StickyNotePageObject], or [TapePageObject]
  /// on [page] at [pagePos] according to [toolState.activeMode].
  static void spawnTapObject({
    required EditorPageSession page,
    required Vec2 pagePos,
    required EditorToolState toolState,
    required ValueChanged<String?>? onSelectObject,
  }) {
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

  /// Wires [EditorPageSession.canvasController]'s `pageObjects` callbacks for
  /// shape commits and eraser auto-deselect.
  static void bindPageCallbacks({
    required EditorPageSession page,
    required EditorToolState Function() readToolState,
    required ValueChanged<String?>? onSelectObject,
    required VoidCallback onClearHoverCursor,
    required VoidCallback? onEraseAutoDeselect,
  }) {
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
            onClearHoverCursor();
            onEraseAutoDeselect?.call();
          }
        };
  }
}
