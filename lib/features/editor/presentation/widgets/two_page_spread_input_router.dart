// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_routing/canvas_hover_cursor_controller.dart';
import '../../rendering/input_routing/canvas_input_routing_engine.dart';
import '../../rendering/input_routing/input_routing_surface.dart';
import '../../rendering/input_routing/page_object_routing_helper.dart';
import '../../rendering/input_routing/palm_first_viewport_rollback_controller.dart';
import '../../rendering/input_routing/palm_rejection_arbiter.dart';
import '../../rendering/input_routing/pointer_canvas_dispatcher.dart';
import '../../rendering/input_routing/viewport_navigation_handler.dart';
import '../../rendering/tool_hover_cursor.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport_controller.dart';
import '../../state/zoombox_controller.dart';
import 'two_page_spread_camera.dart';
import 'two_page_spread_surface.dart';
import 'zoombox_overlay_geometry.dart';

/// Dedicated pointer and gesture router for [TwoPageSpreadView].
///
/// Thin public facade delegating shared palm rejection ([PalmRejectionArbiter]),
/// pan/pinch navigation ([CanvasNavigationGestureHandler]), hover previews
/// ([CanvasHoverCursorController]), deferred tap-to-spawn
/// ([DeferredTapSpawnController]), and active page gesture dispatch
/// ([PointerCanvasDispatcher] / [CanvasInputRoutingEngine]) to the shared
/// modules under `lib/features/editor/rendering/input_routing/` while driving
/// 60/120Hz spread camera transforms through [TwoPageSpreadCamera] with zero
/// widget `setState()`.
class TwoPageSpreadInputRouter {
  TwoPageSpreadInputRouter({
    required this.camera,
    required this.readNotebook,
    required this.readToolState,
    required this.readSelectedObjectId,
    required this.readStylusSideButtonController,
    required this.onReturnToPreviousWritingTool,
    required this.onSelectObject,
    this.onInsertInternalLinkAt,
    required this.readMultiFingerUndo,
    required this.readMultiFingerRedo,
    this.readZoomboxController,
    PalmFirstViewportRollbackController? palmFirstRollbackController,
    this.nowMicros,
  }) : _palmRollback =
           palmFirstRollbackController ??
           PalmFirstViewportRollbackController() {
    _navigation = CanvasNavigationGestureHandler(
      trackFlingVelocity: false,
      allowPinchAboveTwoPointers: true,
      onBeginTouchInteraction: camera.beginInteraction,
      onEndTouchInteraction: camera.endInteraction,
      onBeginMouseInteraction: camera.beginInteraction,
      onEndMouseInteraction: camera.endInteraction,
    );
    _dispatcher = PointerCanvasDispatcher(
      palmRejection: _palmRejection,
      readStylusSideButtonController: readStylusSideButtonController,
    );
    _engine = CanvasInputRoutingEngine(
      surface: _SpreadCanvasRoutingSurface(this),
      palmRejection: _palmRejection,
      palmRollback: _palmRollback,
      navigation: _navigation,
      tapSpawn: _tapSpawn,
      hoverCursor: _hoverCursor,
      dispatcher: _dispatcher,
      readToolState: readToolState,
      readSelectedObjectId: readSelectedObjectId,
      onSelectObject: onSelectObject,
      readMultiFingerUndo: readMultiFingerUndo,
      readMultiFingerRedo: readMultiFingerRedo,
      resolveNowMicros: (event) =>
          nowMicros?.call() ?? event.timeStamp.inMicroseconds,
      onUnfocusText: _defaultUnfocusText,
      isSpacePressed: _isSpacePressed,
      isCtrlPressed: _isCtrlPressed,
      isShiftPressed: _isShiftPressed,
    );
  }

  final TwoPageSpreadCamera camera;
  final NotebookEditorController Function() readNotebook;
  final EditorToolState Function() readToolState;
  final String? Function() readSelectedObjectId;
  final StylusSideButtonController Function() readStylusSideButtonController;
  final VoidCallback onReturnToPreviousWritingTool;
  final ValueChanged<String?> onSelectObject;
  final void Function(EditorPageSession page, Offset pagePos)?
  onInsertInternalLinkAt;
  final VoidCallback? Function() readMultiFingerUndo;
  final VoidCallback? Function() readMultiFingerRedo;
  final ZoomboxController? Function()? readZoomboxController;
  final int Function()? nowMicros;

  final PalmRejectionArbiter _palmRejection = PalmRejectionArbiter();
  final PalmFirstViewportRollbackController _palmRollback;
  final DeferredTapSpawnController _tapSpawn = DeferredTapSpawnController();
  final CanvasHoverCursorController _hoverCursor =
      CanvasHoverCursorController();
  late final CanvasNavigationGestureHandler _navigation;
  late final PointerCanvasDispatcher _dispatcher;
  late final CanvasInputRoutingEngine _engine;

  ValueNotifier<bool> get isMousePanning => _navigation.isMousePanning;
  ValueListenable<ToolHoverCursorState?> get toolHoverListenable =>
      _hoverCursor.toolHoverListenable;
  ValueListenable<int?> get hoveredPageIndexListenable =>
      _hoverCursor.hoveredPageIndexListenable;
  int? get hoveredPageIndex => _hoverCursor.hoveredPageIndex;
  CardinalScrollAxisLocker get scrollAxisLocker => _navigation.scrollAxisLocker;
  PalmFirstViewportRollbackController get palmFirstRollbackController =>
      _palmRollback;

  static void _defaultUnfocusText() =>
      FocusManager.instance.primaryFocus?.unfocus();

  static bool _isSpacePressed() =>
      HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space);

  static bool _isCtrlPressed() =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  static bool _isShiftPressed() => HardwareKeyboard.instance.isShiftPressed;

  void claimObjectPointer(int pointerId, {required int pageIndex}) =>
      _engine.claimObjectPointer(pointerId, pageIndex: pageIndex);

  void handlePointerDown(PointerDownEvent event) =>
      _engine.handlePointerDown(event);

  void handlePointerMove(PointerMoveEvent event) =>
      _engine.handlePointerMove(event);

  void handlePointerUp(PointerUpEvent event) => _engine.handlePointerUp(event);

  void handlePointerCancel(PointerCancelEvent event) =>
      _engine.handlePointerCancel(event);

  void handlePointerHover(PointerHoverEvent event) =>
      _engine.handlePointerHover(event);

  void handlePointerSignal(PointerSignalEvent event) =>
      _engine.handlePointerSignal(event);

  void clearHoverCursor() => _hoverCursor.clear();

  /// Ensures [page]'s shape-creation and erase-completion bridge callbacks are
  /// wired (used before committing a polyline from floating UI controls).
  void ensureShapeCallbackBound(EditorPageSession page) {
    PageObjectRoutingHelper.bindPageCallbacks(
      page: page,
      readToolState: readToolState,
      onSelectObject: onSelectObject,
      onClearHoverCursor: clearHoverCursor,
      onEraseAutoDeselect: onReturnToPreviousWritingTool,
    );
  }

  void dispose() => _engine.dispose();
}

final class _SpreadCanvasRoutingSurface implements InputRoutingSurface {
  const _SpreadCanvasRoutingSurface(this._router);

  final TwoPageSpreadInputRouter _router;

  @override
  NotebookEditorController get notebook => _router.readNotebook();

  @override
  bool get isWhiteboard => _router.readNotebook().isWhiteboard;

  @override
  double get scale => _router.camera.scale;

  @override
  double get fitScale => _router.camera.currentFitScale;

  @override
  double get minScale => ViewportController.minScale;

  @override
  bool get isZoomLocked => _router.camera.isZoomLocked;

  @override
  bool get supportsFling => false;

  @override
  bool get isFlinging => false;

  @override
  Matrix4 get transformMatrix => _router.camera.transformNotifier.value;

  @override
  bool get selectHitObjectOnObjectToolDown => true;

  @override
  bool get verifyHitBeforeTapSpawnUp => true;

  @override
  bool get panTouchOutsideSlotsWhenDrawingAllowed => true;

  @override
  bool get cancelPendingSpawnOnClaimObjectPointer => true;

  @override
  bool get hasPriorityOverlay =>
      _router.readZoomboxController?.call()?.isEnabled ?? false;

  @override
  Offset viewportToSurface(Offset viewportPos) =>
      _router.camera.viewportToSpread(viewportPos);

  @override
  List<PageSlot> get slots => <PageSlot>[
    ?_router.camera.leftSlot,
    ?_router.camera.rightSlot,
  ];

  @override
  PageSlot? findSlot(Offset surfacePos, {required double edgeSlop}) =>
      _router.camera.hitTestSpreadSlot(surfacePos, edgeSlop: edgeSlop);

  @override
  double pointerDownEdgeSlop(EditorToolState toolState) =>
      toolState.activeMode == EditorActiveMode.lasso ||
          _router.readSelectedObjectId() != null
      ? (56.0 / _router.camera.scale.clamp(0.5, 3.0))
      : 14.0;

  @override
  double eraserHoverEdgeSlop(EditorToolState toolState) => 14.0;

  @override
  void panBy(Offset delta) => _router.camera.panBy(delta);

  @override
  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) => _router.camera.pinchZoom(
    prevCenter: prevCenter,
    nextCenter: nextCenter,
    scaleDelta: scaleDelta,
  );

  @override
  void zoomAround(Offset focalViewportPos, double factor) =>
      _router.camera.zoomAround(focalViewportPos, factor);

  @override
  void scrollByWheel(Offset scrollDelta, {required bool isShiftPressed}) {
    final delta = isShiftPressed
        ? Offset(scrollDelta.dy, scrollDelta.dx)
        : scrollDelta;
    _router.camera.panBy(-delta);
  }

  @override
  void stopFling() {}

  @override
  void startFling(Offset velocity) {}

  @override
  void restoreTransformMatrix(Matrix4 matrix) =>
      _router.camera.restoreTransformMatrix(matrix);

  @override
  bool hitsSelectedObject(
    EditorPageSession page,
    Vec2 pagePos,
    String? selectedObjectId,
  ) => PageObjectRoutingHelper.hitsSelectedObject(
    page: page,
    pagePos: pagePos,
    selectedObjectId: selectedObjectId,
    scale: _router.camera.scale,
  );

  @override
  bool hitsPriorityOverlay(EditorPageSession page, Vec2 pagePos) {
    final zb = _router.readZoomboxController?.call();
    if (zb == null || !zb.isEnabled || !notebook.hasPages) return false;
    if (page.id != notebook.currentPage.id) return false;
    return ZoomboxOverlayGeometry.hitsInteractiveHandle(
      Offset(pagePos.x, pagePos.y),
      targetRect: zb.targetRect,
      pageSize: Size(page.width, page.height),
      zoom: _router.camera.scale,
    );
  }

  @override
  bool hitsAnyObject(
    EditorPageSession page,
    Vec2 pagePos,
    String? selectedObjectId,
  ) => PageObjectRoutingHelper.hitsAnyObject(
    page: page,
    pagePos: pagePos,
    selectedObjectId: selectedObjectId,
    scale: _router.camera.scale,
  );

  @override
  PageObject? hitTestObject(EditorPageSession page, Vec2 pagePos) =>
      PageObjectRoutingHelper.hitTestObject(page, pagePos);

  @override
  PageObject? hitTestSelectableObject(
    EditorPageSession page,
    Vec2 pagePos,
    EditorActiveMode mode,
  ) => PageObjectRoutingHelper.hitTestSelectableObject(page, pagePos, mode);

  @override
  void spawnTapObject(
    EditorPageSession page,
    Vec2 pagePos,
    EditorToolState toolState,
  ) => SpreadObjectInteractionHelper.spawnTextOrSticky(
    page: page,
    pagePos: pagePos,
    toolState: toolState,
    onSelectObject: _router.onSelectObject,
    onRequestInsertInternalLink: _router.onInsertInternalLinkAt,
  );

  @override
  void bindPageCallbacks(EditorPageSession page) =>
      _router.ensureShapeCallbackBound(page);
}
