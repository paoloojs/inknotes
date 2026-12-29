// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import 'page_object_routing_helper.dart';

/// Surface adapter isolating coordinate mapping, camera operations, and object
/// hit/spawn policy between continuous strip view ([InputRouter]) and
/// side-by-side spread view ([TwoPageSpreadInputRouter]).
abstract interface class InputRoutingSurface {
  NotebookEditorController get notebook;
  bool get isWhiteboard;
  double get scale;
  double get fitScale;
  double get minScale;
  bool get isZoomLocked;
  bool get supportsFling;
  bool get isFlinging;
  Matrix4 get transformMatrix;
  bool get selectHitObjectOnObjectToolDown;
  bool get verifyHitBeforeTapSpawnUp;
  bool get panTouchOutsideSlotsWhenDrawingAllowed;
  bool get cancelPendingSpawnOnClaimObjectPointer;
  bool get hasPriorityOverlay;

  Offset viewportToSurface(Offset viewportPos);
  List<PageSlot> get slots;
  PageSlot? findSlot(Offset surfacePos, {required double edgeSlop});
  double pointerDownEdgeSlop(EditorToolState toolState);
  double eraserHoverEdgeSlop(EditorToolState toolState);

  void panBy(Offset delta);
  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  });
  void zoomAround(Offset focalViewportPos, double factor);
  void scrollByWheel(Offset scrollDelta, {required bool isShiftPressed});
  void stopFling();
  void startFling(Offset velocity);
  void restoreTransformMatrix(Matrix4 matrix);

  bool hitsSelectedObject(
    EditorPageSession page,
    Vec2 pagePos,
    String? selectedObjectId,
  );
  bool hitsPriorityOverlay(EditorPageSession page, Vec2 pagePos);
  bool hitsAnyObject(
    EditorPageSession page,
    Vec2 pagePos,
    String? selectedObjectId,
  );
  PageObject? hitTestObject(EditorPageSession page, Vec2 pagePos);
  PageObject? hitTestSelectableObject(
    EditorPageSession page,
    Vec2 pagePos,
    EditorActiveMode mode,
  );
  void spawnTapObject(
    EditorPageSession page,
    Vec2 pagePos,
    EditorToolState toolState,
  );
  void bindPageCallbacks(EditorPageSession page);
}

/// Priority-overlay pointer claiming helper shared by [PointerDownRouter].
extension InputRoutingSurfacePriorityOverlay on InputRoutingSurface {
  bool tryClaimPriorityOverlay(
    PointerDownEvent event,
    Set<int> objectClaimedPointers,
  ) {
    if (!hasPriorityOverlay) return false;
    final surfacePos = viewportToSurface(event.localPosition);
    final slot = findSlot(surfacePos, edgeSlop: 56.0 / scale.clamp(0.5, 3.0));
    if (slot == null) return false;
    final pagePos = ViewportController.stripToPage(surfacePos, slot);
    if (!hitsPriorityOverlay(slot.page, pagePos)) return false;
    objectClaimedPointers.add(event.pointer);
    return true;
  }

  /// Completes a deferred tap-to-spawn gesture on `PointerUp`, re-checking
  /// selectable object hits when [verifyHitBeforeTapSpawnUp] is enabled.
  void completeTapSpawn(
    PointerUpEvent event,
    PendingSpawnTarget? target, {
    required EditorToolState toolState,
    required String? selectedObjectId,
    required ValueChanged<String?>? onSelectObject,
  }) {
    if (target == null ||
        !DeferredTapSpawnController.isTapSpawnMode(toolState.activeMode)) {
      return;
    }
    final livePageIndex = notebook.pages.indexWhere(
      (pg) => identical(pg, target.slot.page),
    );
    if (livePageIndex == -1 || target.slot.page.canvasController.isDisposed) {
      return;
    }
    if (verifyHitBeforeTapSpawnUp) {
      final upPagePos = ViewportController.stripToPage(
        viewportToSurface(event.localPosition),
        target.slot,
      );
      if (hitsSelectedObject(
            target.slot.page,
            target.pagePos,
            selectedObjectId,
          ) ||
          hitsSelectedObject(target.slot.page, upPagePos, selectedObjectId)) {
        return;
      }
      final existing =
          hitTestSelectableObject(
            target.slot.page,
            upPagePos,
            toolState.activeMode,
          ) ??
          hitTestSelectableObject(
            target.slot.page,
            target.pagePos,
            toolState.activeMode,
          );
      if (existing != null) {
        onSelectObject?.call(existing.id);
        return;
      }
    }
    if (livePageIndex != notebook.currentPageIndex) {
      notebook.setCurrentPageIndexFromScroll(livePageIndex);
    }
    spawnTapObject(target.slot.page, target.pagePos, toolState);
  }
}
