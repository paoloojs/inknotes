// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';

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

  Offset viewportToSurface(Offset viewportPos);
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
