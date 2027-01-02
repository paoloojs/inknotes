// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import '../domain/stylus_gesture_policy.dart';
import '../presentation/widgets/zoombox_overlay_geometry.dart';
import '../state/notebook_editor_controller.dart';
import '../state/tools/stylus_side_button_controller.dart';
import '../state/viewport_controller.dart';
import '../state/zoombox_controller.dart';
import 'input_routing/canvas_hover_cursor_controller.dart';
import 'input_routing/canvas_input_routing_engine.dart';
import 'input_routing/input_routing_surface.dart';
import 'input_routing/page_object_routing_helper.dart';
import 'input_routing/palm_first_viewport_rollback_controller.dart';
import 'input_routing/palm_rejection_arbiter.dart';
import 'input_routing/pointer_canvas_dispatcher.dart';
import 'input_routing/viewport_navigation_handler.dart';
import 'tool_hover_cursor.dart';

/// Routes raw pointer and scroll/scale events across the continuous multi-page
/// canvas between viewport navigation (mouse pan, touch pan + fling inertia,
/// pinch-zoom, wheel scroll), page objects (deferred TextBox/StickyNote tap vs
/// drag, object pointer claiming), and per-page [CanvasController] gestures
/// (stylus/pen/eraser/lasso/shape/laser with palm rejection).
///
/// Thin public facade coordinating focused collaborators under
/// `lib/features/editor/rendering/input_routing/`:
/// - [PalmRejectionArbiter] for shared palm rejection and stylus priority.
/// - [CanvasNavigationGestureHandler] for mouse pan, touch pan/pinch, fling
///   inertia, cardinal scroll-axis locking, and wheel/scale signals.
/// - [DeferredTapSpawnController] & [PageObjectRoutingHelper] for page-object
///   hit-testing, tap-to-spawn deferral, and bridge callback wiring.
/// - [CanvasHoverCursorController] for polyline and eraser hover previews.
/// - [PointerCanvasDispatcher] & [CanvasInputRoutingEngine] for active gesture
///   dispatch, stylus side-button sync, and multi-finger tap Undo/Redo.
final class InputRouter {
  InputRouter({
    required this.viewport,
    required this.notebook,
    required this.readToolState,
    required this.readSelectedObjectId,
    this.onSelectObject,
    this.onInsertInternalLinkAt,
    this.onEraseAutoDeselect,
    this.onMultiFingerUndo,
    this.onMultiFingerRedo,
    this.zoomboxController,
    StylusSideButtonController? stylusSideButtonController,
    StylusPalmCooldownTracker? palmCooldownTracker,
    PalmFirstViewportRollbackController? palmFirstRollbackController,
    MultiFingerTapRecognizer? multiFingerTapRecognizer,
    this.nowMicros,
    VoidCallback? onUnfocusText,
    bool Function()? isSpacePressed,
    bool Function()? isCtrlPressed,
    bool Function()? isShiftPressed,
  }) : _ownsStylusSideButtonController = stylusSideButtonController == null,
       _stylusSideButtonController =
           stylusSideButtonController ?? StylusSideButtonController(),
       _palmRejection = PalmRejectionArbiter(
         cooldownTracker: palmCooldownTracker,
       ),
       _palmRollback =
           palmFirstRollbackController ??
           PalmFirstViewportRollbackController() {
    _dispatcher = PointerCanvasDispatcher(
      palmRejection: _palmRejection,
      readStylusSideButtonController: () => _stylusSideButtonController,
      multiFingerTapRecognizer: multiFingerTapRecognizer,
    );
    _engine = CanvasInputRoutingEngine(
      surface: _StripCanvasRoutingSurface(this),
      palmRejection: _palmRejection,
      palmRollback: _palmRollback,
      navigation: _navigation,
      tapSpawn: _tapSpawn,
      hoverCursor: _hoverCursor,
      dispatcher: _dispatcher,
      readToolState: readToolState,
      readSelectedObjectId: readSelectedObjectId,
      onSelectObject: onSelectObject,
      readMultiFingerUndo: () => onMultiFingerUndo,
      readMultiFingerRedo: () => onMultiFingerRedo,
      resolveNowMicros: (event) =>
          nowMicros?.call() ?? event.timeStamp.inMicroseconds,
      onUnfocusText: onUnfocusText ?? _defaultUnfocusText,
      isSpacePressed: isSpacePressed ?? _defaultIsSpacePressed,
      isCtrlPressed: isCtrlPressed ?? _defaultIsCtrlPressed,
      isShiftPressed: isShiftPressed ?? _defaultIsShiftPressed,
    );
  }

  static const double spawnTapSlopPx =
      DeferredTapSpawnController.spawnTapSlopPx;

  /// Default post-stylus palm cooldown window in microseconds.
  static const int postStylusPalmCooldownMicros = kDefaultPalmCooldownMs * 1000;

  final ViewportController viewport;
  NotebookEditorController notebook;

  /// Updates the active [NotebookEditorController] reference when
  /// `PageCanvasView` receives a new controller via `didUpdateWidget`.
  void updateNotebook(NotebookEditorController next) => notebook = next;
  final EditorToolState Function() readToolState;
  final String? Function() readSelectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final void Function(EditorPageSession page, Offset pagePos)?
  onInsertInternalLinkAt;
  final VoidCallback? onEraseAutoDeselect;
  final VoidCallback? onMultiFingerUndo;
  final VoidCallback? onMultiFingerRedo;
  final ZoomboxController? zoomboxController;
  final int Function()? nowMicros;

  final bool _ownsStylusSideButtonController;
  final StylusSideButtonController _stylusSideButtonController;
  final PalmRejectionArbiter _palmRejection;
  final PalmFirstViewportRollbackController _palmRollback;
  final CanvasNavigationGestureHandler _navigation =
      CanvasNavigationGestureHandler(
        trackFlingVelocity: true,
        allowPinchAboveTwoPointers: true,
      );
  final DeferredTapSpawnController _tapSpawn = DeferredTapSpawnController();
  final CanvasHoverCursorController _hoverCursor =
      CanvasHoverCursorController();
  late final PointerCanvasDispatcher _dispatcher;
  late final CanvasInputRoutingEngine _engine;

  /// Fires when desktop middle/right/Space+Left mouse panning starts or stops
  /// so the cursor updates without rebuilding [PageCanvasView].
  ValueNotifier<bool> get isMousePanning => _navigation.isMousePanning;

  /// Viewport-space hover cursor preview for Pen, Highlighter, Lasso, and
  /// Laser driven directly into [ToolHoverCursorPainter] with zero rebuilds.
  ValueListenable<ToolHoverCursorState?> get toolHoverListenable =>
      _hoverCursor.toolHoverListenable;

  /// Active page index currently under a hover cursor (`null` in gaps/exit).
  ValueListenable<int?> get hoveredPageIndexListenable =>
      _hoverCursor.hoveredPageIndexListenable;

  int? get hoveredPageIndex => _hoverCursor.hoveredPageIndex;

  /// Page ID currently receiving an active ink/shape/lasso/eraser gesture so
  /// viewport culling never unmounts a page mid-stroke.
  ValueNotifier<String?> get activeGesturePageId =>
      _dispatcher.activeGesturePageId;

  bool get isStylusDown => _palmRejection.isStylusDown;
  bool get hasPendingSpawn => _tapSpawn.hasPendingSpawn;
  CardinalScrollAxisLocker get scrollAxisLocker => _navigation.scrollAxisLocker;
  StylusSideButtonController get stylusSideButtonController =>
      _stylusSideButtonController;
  StylusPalmCooldownTracker get palmCooldownTracker =>
      _palmRejection.cooldownTracker;
  PalmFirstViewportRollbackController get palmFirstRollbackController =>
      _palmRollback;
  MultiFingerTapRecognizer get multiFingerTapRecognizer =>
      _dispatcher.multiFingerTapRecognizer;

  void resetStylusPalmCooldown() => _palmRejection.resetCooldown();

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
  void claimObjectPointer(int pointerId, {int? pageIndex}) =>
      _engine.claimObjectPointer(pointerId, pageIndex: pageIndex);

  /// Returns `true` if [pointerId] has been claimed by a page object or
  /// priority overlay handle (e.g. `ZoomboxOverlay`).
  bool isPointerClaimed(int pointerId) => _engine.isPointerClaimed(pointerId);

  /// Normalizes pointer pressure into `[0.05, 1.0]`, defaulting to `0.5`.
  static double normalizePressure(PointerEvent event) =>
      PalmRejectionArbiter.normalizePressure(event);

  /// Returns true if [event] originates from a pressure-capable stylus.
  static bool hasHardwarePressure(PointerEvent event) =>
      PalmRejectionArbiter.hasHardwarePressure(event);

  /// Returns the topmost persisted [PageObject] on [page] whose oriented
  /// bounding box (inflated by [inflate]) contains [pagePos], or `null`.
  PageObject? hitTestObject(
    EditorPageSession page,
    Vec2 pagePos, {
    double inflate = 8.0,
  }) => PageObjectRoutingHelper.hitTestObject(page, pagePos, inflate: inflate);

  /// Returns true if [pagePos] hits any persisted object (respecting rotation),
  /// the selected object's mini-toolbar, or its zoom-invariant resize/rotation
  /// handles.
  bool hitsAnyObject(EditorPageSession page, Vec2 pagePos) =>
      PageObjectRoutingHelper.hitsAnyObject(
        page: page,
        pagePos: pagePos,
        selectedObjectId: readSelectedObjectId(),
        scale: viewport.scale,
      );

  void handlePointerDown(PointerDownEvent event) =>
      _engine.handlePointerDown(event);

  void handlePointerMove(PointerMoveEvent event) =>
      _engine.handlePointerMove(event);

  void handlePointerUp(PointerUpEvent event) => _engine.handlePointerUp(event);

  void handlePointerCancel(PointerCancelEvent event) =>
      _engine.handlePointerCancel(event);

  void handlePointerHover(PointerHoverEvent event) =>
      _engine.handlePointerHover(event);

  /// Clears any hover-only eraser cursor or polyline rubber-band hover (e.g.,
  /// when pointer exits canvas or user switches tools).
  void clearHoverCursor() => _hoverCursor.clear();

  /// Ensures [page]'s shape-creation bridge callback is wired (used before
  /// committing a polyline from floating UI controls).
  void ensureShapeCallbackBound(EditorPageSession page) {
    PageObjectRoutingHelper.bindPageCallbacks(
      page: page,
      readToolState: readToolState,
      onSelectObject: onSelectObject,
      onClearHoverCursor: clearHoverCursor,
      onEraseAutoDeselect: onEraseAutoDeselect,
    );
  }

  void handlePointerSignal(PointerSignalEvent event) =>
      _engine.handlePointerSignal(event);

  void dispose() {
    _engine.dispose();
    if (_ownsStylusSideButtonController) {
      _stylusSideButtonController.dispose();
    }
  }
}

final class _StripCanvasRoutingSurface implements InputRoutingSurface {
  const _StripCanvasRoutingSurface(this._router);

  final InputRouter _router;

  @override
  NotebookEditorController get notebook => _router.notebook;

  @override
  bool get isWhiteboard =>
      _router.viewport.isWhiteboard || _router.notebook.isWhiteboard;

  @override
  double get scale => _router.viewport.scale;

  @override
  double get fitScale => _router.viewport.currentFitScale;

  @override
  double get minScale => _router.viewport.effectiveMinScale;

  @override
  bool get isZoomLocked => _router.viewport.isZoomLocked;

  @override
  bool get supportsFling => true;

  @override
  bool get isFlinging => _router.viewport.isFlinging;

  @override
  Matrix4 get transformMatrix => _router.viewport.transformMatrix;

  @override
  bool get selectHitObjectOnObjectToolDown => true;

  @override
  bool get verifyHitBeforeTapSpawnUp => true;

  @override
  bool get panTouchOutsideSlotsWhenDrawingAllowed => true;

  @override
  bool get cancelPendingSpawnOnClaimObjectPointer => true;

  @override
  bool get hasPriorityOverlay => _router.zoomboxController?.isEnabled ?? false;

  @override
  Offset viewportToSurface(Offset viewportPos) =>
      _router.viewport.viewportToStrip(viewportPos);

  @override
  List<PageSlot> get slots => _router.viewport.layout.slots;

  @override
  PageSlot? findSlot(Offset surfacePos, {required double edgeSlop}) =>
      _router.viewport.findSlotForStripPos(surfacePos, edgeSlop: edgeSlop);

  @override
  double pointerDownEdgeSlop(EditorToolState toolState) =>
      toolState.activeMode == EditorActiveMode.lasso ||
          _router.readSelectedObjectId() != null
      ? (56.0 / _router.viewport.scale.clamp(0.5, 3.0))
      : 14.0;

  @override
  double eraserHoverEdgeSlop(EditorToolState toolState) =>
      pointerDownEdgeSlop(toolState);

  @override
  void panBy(Offset delta) => _router.viewport.panBy(delta);

  @override
  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) => _router.viewport.pinchZoom(
    prevCenter: prevCenter,
    nextCenter: nextCenter,
    scaleDelta: scaleDelta,
  );

  @override
  void zoomAround(Offset focalViewportPos, double factor) =>
      _router.viewport.zoomAround(focalViewportPos, factor);

  @override
  void scrollByWheel(Offset scrollDelta, {required bool isShiftPressed}) =>
      _router.viewport.scrollByWheel(
        scrollDelta: scrollDelta,
        isShiftPressed: isShiftPressed,
      );

  @override
  void stopFling() => _router.viewport.stopFling();

  @override
  void startFling(Offset velocity) => _router.viewport.startFling(velocity);

  @override
  void restoreTransformMatrix(Matrix4 matrix) =>
      _router.viewport.restoreTransformMatrix(matrix);

  @override
  bool hitsSelectedObject(
    EditorPageSession page,
    Vec2 pagePos,
    String? selectedObjectId,
  ) => PageObjectRoutingHelper.hitsSelectedObject(
    page: page,
    pagePos: pagePos,
    selectedObjectId: selectedObjectId,
    scale: _router.viewport.scale,
  );

  @override
  bool hitsPriorityOverlay(EditorPageSession page, Vec2 pagePos) {
    final zb = _router.zoomboxController;
    if (zb == null || !zb.isEnabled || !notebook.hasPages) return false;
    if (page.id != notebook.currentPage.id) return false;
    return ZoomboxOverlayGeometry.hitsInteractiveHandle(
      Offset(pagePos.x, pagePos.y),
      targetRect: zb.targetRect,
      pageSize: Size(page.width, page.height),
      zoom: _router.viewport.scale,
    );
  }

  @override
  bool hitsAnyObject(
    EditorPageSession page,
    Vec2 pagePos,
    String? selectedObjectId,
  ) => _router.hitsAnyObject(page, pagePos);

  @override
  PageObject? hitTestObject(EditorPageSession page, Vec2 pagePos) =>
      _router.hitTestObject(page, pagePos);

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
  ) => PageObjectRoutingHelper.spawnTapObject(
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
