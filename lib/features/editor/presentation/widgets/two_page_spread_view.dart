import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../domain/stylus_gesture_policy.dart';
import '../../rendering/input_router.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../rendering/space_cut_overlay_painter.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/page_layout_mode.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport_controller.dart';
import 'geometry_tool_overlay.dart';
import 'page_objects_layer.dart';

/// Interactive side-by-side two-page spread view for standard multi-page
/// notebooks.
///
/// Renders the active [PageSpreadPair] `(2k, 2k+1)` side by side with a book
/// spine divider, reuses each page's isolated [CanvasController] and
/// [PageStrokeCache], drives camera pan/zoom at 60/120Hz via a
/// [ValueNotifier]<[Matrix4]> with zero hot-path `setState()`, and routes
/// stylus/pen/eraser/lasso/shape/object interactions directly to whichever page
/// in the spread is touched (automatically focusing that page without resetting
/// camera zoom or pan).
class TwoPageSpreadView extends ConsumerStatefulWidget {
  const TwoPageSpreadView({
    super.key,
    required this.notebookController,
    required this.templateRevision,
    required this.zoomNotifier,
    required this.resolveImageFile,
    this.selectedObjectId,
    this.onSelectObject,
    this.onEditEquation,
    this.stylusSideButtonController,
    this.onMultiFingerUndo,
    this.onMultiFingerRedo,
    this.activePageOverlayBuilder,
  });

  final NotebookEditorController notebookController;
  final int templateRevision;
  final ValueNotifier<double> zoomNotifier;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final String? selectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final void Function(EditorPageSession page, EquationPageObject eq)?
      onEditEquation;
  final StylusSideButtonController? stylusSideButtonController;
  final VoidCallback? onMultiFingerUndo;
  final VoidCallback? onMultiFingerRedo;
  final Widget? Function(EditorPageSession page, Size pageSize)?
      activePageOverlayBuilder;

  @override
  ConsumerState<TwoPageSpreadView> createState() => TwoPageSpreadViewState();
}

class TwoPageSpreadViewState extends ConsumerState<TwoPageSpreadView> {
  static const Uuid _uuid = Uuid();
  static const double _spineWidth = 14.0;
  static const double _topSafeMargin = 76.0;
  static const double _bottomSafeMargin = 24.0;
  static const double _sideMargin = 28.0;
  static const double _spawnTapSlopPx = InputRouter.spawnTapSlopPx;

  final ValueNotifier<Matrix4> _transformNotifier =
      ValueNotifier<Matrix4>(Matrix4.identity());
  final ValueNotifier<bool> _isInteracting = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isMousePanning = ValueNotifier<bool>(false);

  final StylusPalmCooldownTracker _palmCooldownTracker =
      StylusPalmCooldownTracker();
  final MultiFingerTapRecognizer _multiFingerTapRecognizer =
      MultiFingerTapRecognizer();
  StylusSideButtonController? _ownedStylusSideButtonController;

  // Camera state (mutated without setState for 60/120Hz zero-rebuild pan/zoom).
  Size _viewportSize = Size.zero;
  Size _spreadSize = Size.zero;
  double _scale = 1.0;
  Offset _panOffset = Offset.zero;
  bool _isZoomLocked = false;
  bool _initializedViewport = false;
  int _lastSpreadIndex = -1;
  double _lastDevicePixelRatio = 1.0;
  int _activeInteractionCount = 0;

  // Current spread page slots used for coordinate mapping & hit-testing.
  PageSlot? _leftSlot;
  PageSlot? _rightSlot;

  // Pointer & gesture routing state.
  final Map<int, Offset> _touchPointers = <int, Offset>{};
  final Set<int> _objectClaimedPointers = <int>{};
  int? _mousePanPointerId;
  Offset? _lastMousePanPos;
  PageSlot? _activeGestureSlot;
  EditorPageSession? _hoveredEraserPage;
  EditorPageSession? _hoveredPolylinePage;
  bool _stylusDown = false;
  bool _touchInteractionActive = false;
  bool _mousePanInteractionActive = false;

  // Deferred tap-to-spawn state for TextBox / StickyNote / StudyTape.
  int? _pendingSpawnPointerId;
  Offset? _pendingSpawnStartLocalPos;
  PageSlot? _pendingSpawnSlot;
  Vec2? _pendingSpawnPagePos;

  NotebookEditorController get _notebook => widget.notebookController;

  StylusSideButtonController get _stylusSideButtonController =>
      widget.stylusSideButtonController ??
      (_ownedStylusSideButtonController ??= StylusSideButtonController());

  @override
  void initState() {
    super.initState();
    widget.zoomNotifier.addListener(_onExternalZoomChanged);
  }

  @override
  void didUpdateWidget(covariant TwoPageSpreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zoomNotifier != widget.zoomNotifier) {
      oldWidget.zoomNotifier.removeListener(_onExternalZoomChanged);
      widget.zoomNotifier.addListener(_onExternalZoomChanged);
    }
  }

  @override
  void dispose() {
    widget.zoomNotifier.removeListener(_onExternalZoomChanged);
    _clearHoverCursor();
    final activePage = _activeGestureSlot?.page;
    final ptrId = activePage?.canvasController.activePointerId;
    if (activePage != null && ptrId != null) {
      activePage.canvasController.cancelPointer(ptrId);
    }
    _activeGestureSlot = null;
    for (final page in _notebook.pages) {
      page.canvasController.inkCache.strokeRasterCache.cancelPendingDebounce();
    }
    _palmCooldownTracker.reset();
    _multiFingerTapRecognizer.reset();
    _ownedStylusSideButtonController?.dispose();
    _transformNotifier.dispose();
    _isInteracting.dispose();
    _isMousePanning.dispose();
    super.dispose();
  }

  /// Zooms around the viewport center by [factor].
  void zoomBy(double factor) {
    if (_isZoomLocked || _viewportSize == Size.zero) return;
    _zoomAround(_viewportSize.center(Offset.zero), factor);
  }

  /// Fits the current two-page spread cleanly inside the viewport.
  void resetViewport() {
    if (!_notebook.hasPages) return;
    _fitSpreadToViewport(ignoreLock: false);
  }

  /// Resets zoom to 100% (`scale = 1.0`) anchored at the viewport center.
  void resetZoomInPlace() {
    if (_isZoomLocked || _viewportSize == Size.zero) return;
    if ((_scale - 1.0).abs() < 1e-4) return;
    _zoomAround(_viewportSize.center(Offset.zero), 1.0 / _scale);
  }

  Matrix4 _buildTransformMatrix() => Matrix4.identity()
    ..translateByDouble(_panOffset.dx, _panOffset.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1);

  void _commitTransform({bool syncZoom = true}) {
    _transformNotifier.value = _buildTransformMatrix();
    if (syncZoom) {
      _syncZoomNotifier();
    }
  }

  void _syncZoomNotifier() {
    if ((widget.zoomNotifier.value - _scale).abs() > 1e-4) {
      widget.zoomNotifier.value = _scale;
    }
  }

  void _onExternalZoomChanged() {
    _syncLassoZoomHint();
    _scheduleVisiblePagesZoomUpdate();
  }

  void _syncLassoZoomHint() {
    if (!_notebook.hasPages) return;
    for (final slot in <PageSlot?>[_leftSlot, _rightSlot]) {
      final cc = slot?.page.canvasController;
      if (cc != null && cc.hasLassoSelection) {
        cc.setLassoZoomHint(widget.zoomNotifier.value);
      }
    }
  }

  void _beginInteraction() {
    _activeInteractionCount++;
    if (!_isInteracting.value) {
      _isInteracting.value = true;
    }
  }

  void _endInteraction() {
    if (_activeInteractionCount > 0) {
      _activeInteractionCount--;
    }
    if (_activeInteractionCount == 0 && _isInteracting.value) {
      _isInteracting.value = false;
      _scheduleVisiblePagesZoomUpdate();
    }
  }

  void _scheduleVisiblePagesZoomUpdate() {
    if (!_notebook.hasPages) return;
    final zoom = widget.zoomNotifier.value;
    final interacting = _isInteracting.value;
    for (final slot in <PageSlot?>[_leftSlot, _rightSlot]) {
      final page = slot?.page;
      if (page == null) continue;
      page.canvasController.inkCache.strokeRasterCache.scheduleZoomUpdate(
        zoomScale: zoom,
        devicePixelRatio: _lastDevicePixelRatio,
        isViewportInteracting: interacting,
      );
    }
  }

  ({double scale, Offset pan}) _computeFitCamera({bool ignoreLock = false}) {
    final availW = math.max(120.0, _viewportSize.width - _sideMargin * 2);
    final availH = math.max(
      120.0,
      _viewportSize.height - _topSafeMargin - _bottomSafeMargin,
    );
    final targetScale = (_isZoomLocked && !ignoreLock)
        ? _scale
        : math
            .min(availW / _spreadSize.width, availH / _spreadSize.height)
            .clamp(
              ViewportController.minScale,
              math.min(1.45, ViewportController.maxScale),
            )
            .toDouble();
    final targetX = (_viewportSize.width - _spreadSize.width * targetScale) *
        0.5;
    final targetY = _topSafeMargin +
        math.max(0.0, (availH - _spreadSize.height * targetScale) * 0.5);
    return (scale: targetScale, pan: Offset(targetX, targetY));
  }

  void _fitSpreadToViewport({bool ignoreLock = false}) {
    if (_viewportSize.width <= 0 ||
        _viewportSize.height <= 0 ||
        _spreadSize.width <= 0 ||
        _spreadSize.height <= 0) {
      return;
    }
    final fitted = _computeFitCamera(ignoreLock: ignoreLock);
    _scale = fitted.scale;
    _panOffset = fitted.pan;
    _commitTransform();
    _scheduleVisiblePagesZoomUpdate();
  }

  Offset _clampPan(Offset raw) => ViewportController.clampPanOffset(
        raw: raw,
        stripSize: _spreadSize,
        viewport: _viewportSize,
        scale: _scale,
      );

  void _panBy(Offset delta) {
    if (_viewportSize == Size.zero) return;
    _panOffset = _clampPan(_panOffset + delta);
    _commitTransform(syncZoom: false);
  }

  void _zoomAround(Offset focalViewportPos, double factor) {
    if (_isZoomLocked) return;
    final nextScale = (_scale * factor)
        .clamp(ViewportController.minScale, ViewportController.maxScale)
        .toDouble();
    if ((nextScale - _scale).abs() < 1e-4) return;

    final spreadPointBefore = (focalViewportPos - _panOffset) / _scale;
    _scale = nextScale;
    _panOffset = _clampPan(focalViewportPos - spreadPointBefore * _scale);
    _commitTransform();
    _scheduleVisiblePagesZoomUpdate();
  }

  void _pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) {
    if (_isZoomLocked) {
      _panBy(nextCenter - prevCenter);
      return;
    }

    const minAllowedScale = ViewportController.minScale;
    const maxAllowedScale = ViewportController.maxScale;
    final rawNextScale = _scale * scaleDelta;
    final nextScale = rawNextScale.clamp(minAllowedScale, maxAllowedScale);

    Offset effectiveCenter = nextCenter;
    if (rawNextScale < minAllowedScale) {
      if (_scale <= minAllowedScale + 1e-4) {
        effectiveCenter = scaleDelta < 0.98 ? prevCenter : nextCenter;
      } else {
        final f = ((minAllowedScale - _scale) / (rawNextScale - _scale))
            .clamp(0.0, 1.0);
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    } else if (rawNextScale > maxAllowedScale) {
      if (_scale >= maxAllowedScale - 1e-4) {
        effectiveCenter = scaleDelta > 1.02 ? prevCenter : nextCenter;
      } else {
        final f = ((maxAllowedScale - _scale) / (rawNextScale - _scale))
            .clamp(0.0, 1.0);
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    }

    final spreadPointBefore = (prevCenter - _panOffset) / _scale;
    _scale = nextScale;
    _panOffset = _clampPan(effectiveCenter - spreadPointBefore * _scale);
    _commitTransform();
  }

  Offset _viewportToSpread(Offset viewportPos) =>
      (viewportPos - _panOffset) / _scale;

  PageSlot? _hitTestSpreadSlot(Offset spreadPos, {double edgeSlop = 14.0}) {
    final left = _leftSlot;
    final right = _rightSlot;
    if (left != null && left.rect.contains(spreadPos)) return left;
    if (right != null && right.rect.contains(spreadPos)) return right;
    if (edgeSlop > 0) {
      final hitLeft =
          left != null && left.rect.inflate(edgeSlop).contains(spreadPos);
      final hitRight =
          right != null && right.rect.inflate(edgeSlop).contains(spreadPos);
      if (hitLeft && hitRight) {
        final distLeft = (spreadPos.dx - left.rect.right).abs();
        final distRight = (spreadPos.dx - right.rect.left).abs();
        return distLeft <= distRight ? left : right;
      }
      if (hitLeft) return left;
      if (hitRight) return right;
    }
    return null;
  }

  static bool _isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  static bool _isTapSpawnMode(EditorActiveMode mode) =>
      mode == EditorActiveMode.textBox ||
      mode == EditorActiveMode.stickyNote ||
      mode == EditorActiveMode.studyTape;

  static bool _isSpacePressed() =>
      HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space);

  static bool _isCtrlPressed() =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  static bool _isShiftPressed() => HardwareKeyboard.instance.isShiftPressed;

  void _claimObjectPointer(int pointerId, {required int pageIndex}) {
    _objectClaimedPointers.add(pointerId);
    if (pageIndex != _notebook.currentPageIndex) {
      _notebook.setCurrentPageIndexFromScroll(pageIndex);
    }
  }

  bool _hitsAnyObject(EditorPageSession page, Vec2 pagePos) {
    final selectedId = widget.selectedObjectId;
    final pt = Offset(pagePos.x, pagePos.y);
    for (final obj in page.objects) {
      if (obj.containsPoint(pagePos, inflate: 8.0)) {
        return true;
      }
      if (obj.id == selectedId) {
        final toolbarRect = PageObjectsLayer.toolbarRectFor(
          obj,
          page.width,
          page.height,
        ).inflate(8.0);
        if (toolbarRect.contains(pt)) return true;

        if (!obj.isLocked) {
          final handleRadius =
              PageObjectsLayer.resizeHitSizeForZoom(_scale) * 0.5 + 4.0;
          final rotateCenter = PageObjectsLayer.objectRotateHandleCenterFor(
            obj,
            _scale,
            page.width,
            page.height,
          );
          final rotateRadius =
              (PageObjectsLayer.resizeHitSizeForZoom(_scale) * 1.15)
                          .clamp(24.0, 72.0) *
                      0.5 +
                  4.0;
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
              );
              if ((pt - corner).distance <= handleRadius) return true;
            }
          } else {
            final handleCenter = PageObjectsLayer.resizeHandleCenterFor(
              obj,
              page.width,
              page.height,
            );
            if ((pt - handleCenter).distance <= handleRadius) return true;
          }
        }
      }
    }
    return false;
  }

  void _bindPageCallbacks(EditorPageSession page) {
    final bridge = page.canvasController.pageObjects;
    bridge.onShapeCreated = (shape) {
      final positioned = shape.copyWith(zIndex: page.nextObjectZIndex());
      page.addObjectUndoable(positioned);
      widget.onSelectObject?.call(positioned.id);
    };
    bridge.onEraseGestureCompleted = ({
      required bool didErase,
      required bool wasForcedEraser,
    }) {
      if (wasForcedEraser) return;
      final toolState = ref.read(editorToolProvider);
      if (toolState.activeMode == EditorActiveMode.strokeEraser &&
          toolState.eraserAutoDeselect) {
        _clearHoverCursor();
        ref.read(editorToolProvider.notifier).returnToPreviousWritingTool();
      }
    };
  }

  void _beginTouchInteraction() {
    if (!_touchInteractionActive) {
      _touchInteractionActive = true;
      _beginInteraction();
    }
  }

  void _endTouchInteractionIfIdle() {
    if (_touchPointers.isEmpty && _touchInteractionActive) {
      _touchInteractionActive = false;
      _endInteraction();
    }
  }

  void _beginMousePan(int pointerId, Offset localPosition) {
    _mousePanPointerId = pointerId;
    _lastMousePanPos = localPosition;
    _isMousePanning.value = true;
    if (!_mousePanInteractionActive) {
      _mousePanInteractionActive = true;
      _beginInteraction();
    }
  }

  void _endMousePan() {
    _mousePanPointerId = null;
    _lastMousePanPos = null;
    _isMousePanning.value = false;
    if (_mousePanInteractionActive) {
      _mousePanInteractionActive = false;
      _endInteraction();
    }
  }

  void _cancelPendingSpawn() {
    _pendingSpawnPointerId = null;
    _pendingSpawnStartLocalPos = null;
    _pendingSpawnSlot = null;
    _pendingSpawnPagePos = null;
  }

  void _spawnTextOrSticky(
    EditorPageSession page,
    Vec2 pagePos,
    EditorToolState toolState,
  ) {
    if (toolState.activeMode == EditorActiveMode.textBox) {
      const boxW = 200.0;
      const boxH = 68.0;
      final obj = TextPageObject(
        id: _uuid.v4(),
        x: pagePos.x.clamp(8.0, math.max(8.0, page.width - boxW)),
        y: pagePos.y.clamp(8.0, math.max(8.0, page.height - boxH)),
        width: boxW,
        height: boxH,
        zIndex: page.nextObjectZIndex(),
        colorArgb: toolState.penColorArgb,
        colorFollowsTheme: toolState.penColorFollowsTheme,
      );
      page.addObjectUndoable(obj);
      widget.onSelectObject?.call(obj.id);
    } else if (toolState.activeMode == EditorActiveMode.stickyNote) {
      const noteW = 165.0;
      const noteH = 145.0;
      final rawX = pagePos.x - noteW * 0.5;
      final rawY = pagePos.y - 24.0;
      final obj = StickyNotePageObject(
        id: _uuid.v4(),
        x: rawX.clamp(8.0, math.max(8.0, page.width - noteW)),
        y: rawY.clamp(8.0, math.max(8.0, page.height - noteH)),
        width: noteW,
        height: noteH,
        zIndex: page.nextObjectZIndex(),
        noteColor: toolState.selectedStickyColor,
      );
      page.addObjectUndoable(obj);
      widget.onSelectObject?.call(obj.id);
    } else if (toolState.activeMode == EditorActiveMode.studyTape) {
      const tapeW = 180.0;
      const tapeH = 48.0;
      final rawX = pagePos.x - tapeW * 0.5;
      final rawY = pagePos.y - tapeH * 0.5;
      final obj = TapePageObject(
        id: _uuid.v4(),
        x: rawX.clamp(8.0, math.max(8.0, page.width - tapeW)),
        y: rawY.clamp(8.0, math.max(8.0, page.height - tapeH)),
        width: tapeW,
        height: tapeH,
        zIndex: page.nextObjectZIndex(),
        colorArgb: TapePageObject.defaultColorArgb,
        isRevealed: false,
      );
      page.addObjectUndoable(obj);
      widget.onSelectObject?.call(obj.id);
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!_notebook.hasPages) return;

    final nowMicros = event.timeStamp.inMicroseconds;
    final kind = event.kind;
    final isStylus = _isStylusKind(kind);

    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      _multiFingerTapRecognizer.invalidate();
    }

    if (_objectClaimedPointers.contains(event.pointer)) {
      _cancelPendingSpawn();
      return;
    }

    if (_pendingSpawnPointerId != null &&
        _pendingSpawnPointerId != event.pointer) {
      _cancelPendingSpawn();
    }

    final rawToolState = ref.read(editorToolProvider);

    // Read-Only Mode: pan & pinch-zoom only.
    if (rawToolState.readOnlyMode) {
      _cancelPendingSpawn();
      _clearHoverCursor();
      _multiFingerTapRecognizer.reset();
      if (isStylus) {
        _stylusSideButtonController.updateFromPointerButtons(
          buttons: event.buttons,
          configuredAction: rawToolState.stylusSideButtonAction,
          readOnly: true,
        );
      }
      if (kind == PointerDeviceKind.touch) {
        _touchPointers[event.pointer] = event.localPosition;
        _beginTouchInteraction();
        return;
      }
      if (kind == PointerDeviceKind.mouse &&
          (event.buttons &
                  (kPrimaryMouseButton |
                      kMiddleMouseButton |
                      kSecondaryMouseButton)) ==
              0) {
        return;
      }
      _beginMousePan(event.pointer, event.localPosition);
      return;
    }

    // Touch palm-cooldown suppression & multi-finger tap recognition.
    if (kind == PointerDeviceKind.touch) {
      if (_stylusDown ||
          _palmCooldownTracker.shouldSuppressTouch(
            nowMicros,
            cooldownMs: rawToolState.palmCooldownMs,
          )) {
        _notebook.currentPage.canvasController.recordRejectedTouch();
        return;
      }
      if (rawToolState.multiFingerUndoRedoEnabled) {
        _multiFingerTapRecognizer.onTouchDown(
          event.pointer,
          event.localPosition.dx,
          event.localPosition.dy,
          nowMicros,
        );
      } else {
        _multiFingerTapRecognizer.reset();
      }
    }

    // Stylus barrel/side button hold latch.
    final EditorToolState effectiveToolState;
    if (isStylus) {
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
      effectiveToolState =
          _stylusSideButtonController.effectiveToolState(rawToolState);
    } else {
      effectiveToolState = rawToolState;
    }

    // Desktop mouse pan: middle/right drag or Space+left drag.
    if (kind == PointerDeviceKind.mouse) {
      final isMiddleOrRight = (event.buttons & kMiddleMouseButton) != 0 ||
          (event.buttons & kSecondaryMouseButton) != 0;
      if (isMiddleOrRight || _isSpacePressed()) {
        _cancelPendingSpawn();
        _beginMousePan(event.pointer, event.localPosition);
        return;
      }
      if ((event.buttons & kPrimaryMouseButton) == 0) return;
    }

    final spreadPos = _viewportToSpread(event.localPosition);
    final edgeSlop = effectiveToolState.activeMode == EditorActiveMode.lasso
        ? (44.0 / _scale.clamp(0.5, 3.0))
        : 14.0;
    final targetSlot = _hitTestSpreadSlot(spreadPos, edgeSlop: edgeSlop);

    final rawSelectedId = widget.selectedObjectId;
    final hadSelectedObject = rawSelectedId != null &&
        _notebook.pages.any((p) => p.objectById(rawSelectedId) != null);
    if (rawSelectedId != null && !hadSelectedObject) {
      widget.onSelectObject?.call(null);
    }

    if (targetSlot != null) {
      final page = targetSlot.page;
      final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);

      if (!page.canvasController.polylineDraft.isActive &&
          (effectiveToolState.activeMode.isObjectTool || hadSelectedObject) &&
          _hitsAnyObject(page, pagePos)) {
        if (targetSlot.index != _notebook.currentPageIndex) {
          _notebook.setCurrentPageIndexFromScroll(targetSlot.index);
        }
        return;
      }

      if (hadSelectedObject) {
        FocusManager.instance.primaryFocus?.unfocus();
        widget.onSelectObject?.call(null);
      }

      if (_isTapSpawnMode(effectiveToolState.activeMode)) {
        if (kind == PointerDeviceKind.touch) {
          _touchPointers[event.pointer] = event.localPosition;
          if (_stylusDown || _touchPointers.length >= 2) {
            _cancelPendingSpawn();
            _beginTouchInteraction();
            return;
          }
        }
        if (hadSelectedObject) return;
        if (pagePos.x >= 0 &&
            pagePos.x <= page.width &&
            pagePos.y >= 0 &&
            pagePos.y <= page.height) {
          _pendingSpawnPointerId = event.pointer;
          _pendingSpawnStartLocalPos = event.localPosition;
          _pendingSpawnSlot = targetSlot;
          _pendingSpawnPagePos = pagePos;
        }
        return;
      }
    } else if (hadSelectedObject) {
      FocusManager.instance.primaryFocus?.unfocus();
      widget.onSelectObject?.call(null);
    }

    if (_isTapSpawnMode(effectiveToolState.activeMode)) {
      if (kind == PointerDeviceKind.touch && !_stylusDown) {
        _touchPointers[event.pointer] = event.localPosition;
        _beginTouchInteraction();
      }
      return;
    }

    // Palm rejection ON: touch always pans/zooms the spread.
    if (kind == PointerDeviceKind.touch &&
        effectiveToolState.rejectTouchForDrawing) {
      final page = targetSlot?.page ?? _notebook.currentPage;
      page.canvasController.recordRejectedTouch();
      _touchPointers[event.pointer] = event.localPosition;
      _beginTouchInteraction();
      return;
    }

    if (targetSlot == null) {
      if (kind == PointerDeviceKind.touch) {
        _touchPointers[event.pointer] = event.localPosition;
        _beginTouchInteraction();
      }
      return;
    }

    // Activate hit page in-place without resetting spread camera zoom/pan.
    if (targetSlot.index != _notebook.currentPageIndex) {
      _notebook.setCurrentPageIndexFromScroll(targetSlot.index);
    }

    final page = targetSlot.page;
    final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);
    _bindPageCallbacks(page);

    if (isStylus) {
      final prevSlot = _activeGestureSlot;
      final prevPtrId = prevSlot?.page.canvasController.activePointerId;
      if (prevSlot != null && prevPtrId != null && prevPtrId != event.pointer) {
        prevSlot.page.canvasController.cancelPointer(prevPtrId);
      }
      _stylusDown = true;
      _touchPointers.clear();
      _endTouchInteractionIfIdle();
      _activeGestureSlot = targetSlot;
      final forceEraser = kind == PointerDeviceKind.invertedStylus ||
          _stylusSideButtonController.currentLatch ==
              StylusSideButtonAction.eraser;
      page.canvasController.startPointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: InputRouter.normalizePressure(event),
        hasHardwarePressure: InputRouter.hasHardwarePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: nowMicros,
        kind: kind,
        toolState: effectiveToolState,
        forceEraser: forceEraser,
        zoom: _scale,
        rawPressure: event.pressure,
        pressureMin: event.pressureMin,
        pressureMax: event.pressureMax,
      );
      if (page.canvasController.activePointerId == null) {
        _activeGestureSlot = null;
      }
      return;
    }

    // Touch when palm rejection is OFF: 1 finger draws, 2+ fingers pan/zoom.
    if (kind == PointerDeviceKind.touch) {
      _touchPointers[event.pointer] = event.localPosition;
      if (_touchPointers.length >= 2) {
        final activeSlot = _activeGestureSlot;
        final activeId = activeSlot?.page.canvasController.activePointerId;
        if (activeSlot != null && activeId != null) {
          activeSlot.page.canvasController.cancelPointer(activeId);
        }
        _activeGestureSlot = null;
        _beginTouchInteraction();
        return;
      }
    }

    _activeGestureSlot = targetSlot;
    page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: pagePos,
      pressure: InputRouter.normalizePressure(event),
      hasHardwarePressure: InputRouter.hasHardwarePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: nowMicros,
      kind: kind,
      toolState: effectiveToolState,
      zoom: _scale,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
    if (page.canvasController.activePointerId == null) {
      _activeGestureSlot = null;
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final nowMicros = event.timeStamp.inMicroseconds;
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      final rawToolState = ref.read(editorToolProvider);
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
    }

    if (_objectClaimedPointers.contains(event.pointer)) {
      return;
    }

    if (event.kind == PointerDeviceKind.touch) {
      final rawToolState = ref.read(editorToolProvider);
      if (rawToolState.readOnlyMode ||
          !rawToolState.multiFingerUndoRedoEnabled) {
        _multiFingerTapRecognizer.reset();
      } else {
        _multiFingerTapRecognizer.onTouchMove(
          event.pointer,
          event.localPosition.dx,
          event.localPosition.dy,
          nowMicros,
        );
      }
    }

    if (_pendingSpawnPointerId != null) {
      if (_touchPointers.length >= 2) {
        _cancelPendingSpawn();
      } else if (_pendingSpawnPointerId == event.pointer &&
          _pendingSpawnStartLocalPos != null) {
        final dist = (event.localPosition - _pendingSpawnStartLocalPos!).distance;
        if (dist >= _spawnTapSlopPx) {
          _cancelPendingSpawn();
        } else if (event.kind == PointerDeviceKind.touch) {
          return;
        }
      }
    }

    if (_mousePanPointerId == event.pointer && _lastMousePanPos != null) {
      final delta = event.localPosition - _lastMousePanPos!;
      _lastMousePanPos = event.localPosition;
      _panBy(delta);
      return;
    }

    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;

    if (event.kind == PointerDeviceKind.touch &&
        _touchPointers.containsKey(event.pointer) &&
        activeController?.activePointerId != event.pointer) {
      if (_stylusDown) return;

      _beginTouchInteraction();
      final prevPos = _touchPointers[event.pointer]!;
      final nextPos = event.localPosition;

      if (_touchPointers.length == 1) {
        _touchPointers[event.pointer] = nextPos;
        _panBy(nextPos - prevPos);
        return;
      }

      if (_touchPointers.length >= 2) {
        final otherEntry = _touchPointers.entries
            .firstWhere((e) => e.key != event.pointer);
        final otherPos = otherEntry.value;

        final prevCenter = (prevPos + otherPos) * 0.5;
        final nextCenter = (nextPos + otherPos) * 0.5;
        final prevDist = (prevPos - otherPos).distance;
        final nextDist = (nextPos - otherPos).distance;

        _touchPointers[event.pointer] = nextPos;

        final scaleDelta =
            prevDist > 10.0 ? (nextDist / prevDist).clamp(0.85, 1.18) : 1.0;
        _pinchZoom(
          prevCenter: prevCenter,
          nextCenter: nextCenter,
          scaleDelta: scaleDelta,
        );
        return;
      }
    }

    if (activeSlot != null &&
        activeController != null &&
        activeController.activePointerId == event.pointer) {
      final pagePos = ViewportController.stripToPage(
        _viewportToSpread(event.localPosition),
        activeSlot,
      );
      activeController.updatePointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: InputRouter.normalizePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: nowMicros,
        kind: event.kind,
        rawPressure: event.pressure,
        pressureMin: event.pressureMin,
        pressureMax: event.pressureMax,
      );
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    final nowMicros = event.timeStamp.inMicroseconds;
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      final rawToolState = ref.read(editorToolProvider);
      _stylusSideButtonController.releasePointerLatch(
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
    }

    if (_objectClaimedPointers.remove(event.pointer)) {
      if (isStylus) {
        _stylusDown = false;
      }
      return;
    }

    if (_mousePanPointerId == event.pointer) {
      _endMousePan();
      return;
    }

    _touchPointers.remove(event.pointer);
    _endTouchInteractionIfIdle();

    if (isStylus) {
      _stylusDown = false;
    }

    if (event.kind == PointerDeviceKind.touch) {
      final rawToolState = ref.read(editorToolProvider);
      if (rawToolState.readOnlyMode ||
          !rawToolState.multiFingerUndoRedoEnabled) {
        _multiFingerTapRecognizer.reset();
      } else {
        final tapResult = _multiFingerTapRecognizer.onTouchUp(
          event.pointer,
          event.localPosition.dx,
          event.localPosition.dy,
          nowMicros,
        );
        if (tapResult != null && _notebook.hasPages) {
          if (tapResult == MultiFingerTapResult.undo) {
            (widget.onMultiFingerUndo ??
                _notebook.currentPage.canvasController.undo)();
          } else if (tapResult == MultiFingerTapResult.redo) {
            (widget.onMultiFingerRedo ??
                _notebook.currentPage.canvasController.redo)();
          }
        }
      }
    }

    if (_pendingSpawnPointerId == event.pointer) {
      final slot = _pendingSpawnSlot;
      final pagePos = _pendingSpawnPagePos;
      final startLocal = _pendingSpawnStartLocalPos;
      _cancelPendingSpawn();

      final movedTooFar = startLocal != null &&
          (event.localPosition - startLocal).distance >= _spawnTapSlopPx;
      if (!movedTooFar &&
          _touchPointers.isEmpty &&
          slot != null &&
          pagePos != null) {
        final toolState = ref.read(editorToolProvider);
        if (_isTapSpawnMode(toolState.activeMode)) {
          if (slot.index != _notebook.currentPageIndex) {
            _notebook.setCurrentPageIndexFromScroll(slot.index);
          }
          _spawnTextOrSticky(slot.page, pagePos, toolState);
        }
      }
      return;
    }

    final activeSlot = _activeGestureSlot;
    final activeController = activeSlot?.page.canvasController;
    if (activeSlot != null &&
        activeController != null &&
        activeController.activePointerId == event.pointer) {
      final pagePos = ViewportController.stripToPage(
        _viewportToSpread(event.localPosition),
        activeSlot,
      );
      activeController.endPointer(
        pointerId: event.pointer,
        pagePos: pagePos,
        pressure: InputRouter.normalizePressure(event),
        tiltX: event.tilt,
        tiltY: event.orientation,
        timestampMicros: nowMicros,
      );
      _activeGestureSlot = null;
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    final nowMicros = event.timeStamp.inMicroseconds;
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(nowMicros);
      final rawToolState = ref.read(editorToolProvider);
      _stylusSideButtonController.releasePointerLatch(
        configuredAction: rawToolState.stylusSideButtonAction,
        readOnly: rawToolState.readOnlyMode,
      );
    }

    _objectClaimedPointers.remove(event.pointer);
    if (_pendingSpawnPointerId == event.pointer) {
      _cancelPendingSpawn();
    }
    if (_mousePanPointerId == event.pointer) {
      _endMousePan();
    }
    _touchPointers.remove(event.pointer);
    _endTouchInteractionIfIdle();

    if (event.kind == PointerDeviceKind.touch) {
      _multiFingerTapRecognizer.onTouchCancel(event.pointer);
    }
    if (isStylus) {
      _stylusDown = false;
    }
    final activeSlot = _activeGestureSlot;
    if (activeSlot != null) {
      activeSlot.page.canvasController.cancelPointer(event.pointer);
      _activeGestureSlot = null;
    }
  }

  void _handlePointerHover(PointerHoverEvent event) {
    if (!_notebook.hasPages) {
      _clearHoverCursor();
      return;
    }
    final isStylus = _isStylusKind(event.kind);
    if (isStylus) {
      _palmCooldownTracker.recordStylusActivity(event.timeStamp.inMicroseconds);
    }
    final toolState = ref.read(editorToolProvider);
    if (isStylus) {
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: toolState.stylusSideButtonAction,
        readOnly: toolState.readOnlyMode,
      );
    }
    if (toolState.readOnlyMode || _isMousePanning.value) {
      _clearHoverCursor();
      return;
    }
    final effectiveToolState = isStylus
        ? _stylusSideButtonController.effectiveToolState(toolState)
        : toolState;

    final showPolylineHover =
        effectiveToolState.activeMode == EditorActiveMode.shape &&
            effectiveToolState.selectedShapeKind == PresetShapeKind.polyline;
    if (showPolylineHover) {
      _clearEraserHoverOnly();
      final spreadPos = _viewportToSpread(event.localPosition);
      final targetSlot = _hitTestSpreadSlot(spreadPos, edgeSlop: 14.0);
      if (targetSlot == null) {
        _clearPolylineHoverOnly();
        return;
      }
      final page = targetSlot.page;
      if (_hoveredPolylinePage != null && _hoveredPolylinePage != page) {
        _hoveredPolylinePage!.canvasController.polylineDraft.updateHover(null);
      }
      _hoveredPolylinePage = page;
      final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);
      page.canvasController.polylineDraft.updateHover(pagePos);
      return;
    }

    _clearPolylineHoverOnly();

    final showEraserHover =
        effectiveToolState.activeMode == EditorActiveMode.strokeEraser ||
            event.kind == PointerDeviceKind.invertedStylus;
    if (!showEraserHover) {
      _clearEraserHoverOnly();
      return;
    }

    final spreadPos = _viewportToSpread(event.localPosition);
    final targetSlot = _hitTestSpreadSlot(spreadPos, edgeSlop: 14.0);
    if (targetSlot == null) {
      _clearEraserHoverOnly();
      return;
    }

    final page = targetSlot.page;
    if (_hoveredEraserPage != null && _hoveredEraserPage != page) {
      _hoveredEraserPage!.canvasController.clearEraserHover();
    }
    _hoveredEraserPage = page;
    final pagePos = ViewportController.stripToPage(spreadPos, targetSlot);
    page.canvasController.updateEraserHover(
      pagePos,
      radius: effectiveToolState.eraserRadius,
      mode: effectiveToolState.eraserMode,
    );
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      if (_isCtrlPressed() && !_isZoomLocked) {
        final zoomFactor = math.exp(-event.scrollDelta.dy * 0.0022);
        _zoomAround(event.localPosition, zoomFactor);
      } else {
        final delta = _isShiftPressed()
            ? Offset(event.scrollDelta.dy, event.scrollDelta.dx)
            : event.scrollDelta;
        _panBy(-delta);
      }
    } else if (event is PointerScaleEvent) {
      _zoomAround(event.localPosition, event.scale);
    }
  }

  void _clearHoverCursor() {
    _clearEraserHoverOnly();
    _clearPolylineHoverOnly();
  }

  void _clearEraserHoverOnly() {
    final prev = _hoveredEraserPage;
    if (prev == null) return;
    _hoveredEraserPage = null;
    prev.canvasController.clearEraserHover();
  }

  void _clearPolylineHoverOnly() {
    final prev = _hoveredPolylinePage;
    if (prev == null) return;
    _hoveredPolylinePage = null;
    prev.canvasController.polylineDraft.updateHover(null);
  }

  void _cancelActivePolylineDrafts() {
    for (final page in _notebook.pages) {
      if (page.canvasController.polylineDraft.isActive) {
        page.canvasController.polylineDraft.cancel();
      }
    }
  }

  MouseCursor _cursorFor(
    EditorToolState state, {
    required bool isMousePanning,
  }) {
    if (isMousePanning) return SystemMouseCursors.grabbing;
    if (state.readOnlyMode) return SystemMouseCursors.grab;
    return switch (state.activeMode) {
      EditorActiveMode.strokeEraser => SystemMouseCursors.precise,
      EditorActiveMode.textBox => SystemMouseCursors.text,
      EditorActiveMode.stickyNote => SystemMouseCursors.click,
      EditorActiveMode.studyTape => SystemMouseCursors.click,
      EditorActiveMode.shape => SystemMouseCursors.precise,
      EditorActiveMode.insertSpace => SystemMouseCursors.resizeUpDown,
      EditorActiveMode.laser => SystemMouseCursors.precise,
      _ => SystemMouseCursors.precise,
    };
  }

  Widget _buildPageCard(
    PageSlot slot, {
    required bool isLeft,
    required bool isActive,
    required bool objectsInteractive,
    required bool readOnlyMode,
    required PdfReadingFilter pdfReadingFilter,
  }) {
    final page = slot.page;
    if (!page.isHydrated) {
      unawaited(_notebook.ensurePageLoaded(slot.index));
    }
    final pageSize = Size(page.width, page.height);
    final activeOverlay =
        isActive ? widget.activePageOverlayBuilder?.call(page, pageSize) : null;
    final accentColor = Theme.of(context).colorScheme.primary;

    return KeyedSubtree(
      key: isLeft
          ? const Key('spread_left_page')
          : const Key('spread_right_page'),
      child: Container(
        key: Key('spread_page_${page.id}'),
        width: slot.rect.width,
        height: slot.rect.height,
        decoration: BoxDecoration(
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isActive ? 0.16 : 0.08),
              blurRadius: isActive ? 22 : 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: RotatedBox(
                quarterTurns: page.rotationQuarterTurns % 4,
                child: SizedBox(
                  width: pageSize.width,
                  height: pageSize.height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Layer 1a: PDF page background + screen-only reading filter
                      if (page.hasPdf)
                        RepaintBoundary(
                          child: PdfPageLayer(
                            key: ValueKey('spread_pdf_${page.id}'),
                            document: page.pdfDocument!,
                            pageNumber: page.pdfPageNumber!,
                            pageWidth: page.width,
                            pageHeight: page.height,
                            zoomNotifier: widget.zoomNotifier,
                            readingFilter: pdfReadingFilter,
                          ),
                        ),

                      // Layer 1b: Pure-vector paper & template guides
                      if (!page.hasPdf || page.template != PaperTemplate.blank)
                        RepaintBoundary(
                          child: CustomPaint(
                            size: pageSize,
                            painter: PaperTemplatePainter(
                              style: page.style,
                              drawPaperFill: !page.hasPdf,
                            ),
                          ),
                        ),

                      // Layer 1c: Image rasters beneath ink
                      RepaintBoundary(
                        child: PageImageRasterLayer(
                          page: page,
                          resolveImageFile: widget.resolveImageFile,
                        ),
                      ),

                      // Layer 2a: Cached committed highlighters
                      RepaintBoundary(
                        child: CustomPaint(
                          size: pageSize,
                          painter: CommittedInkPainter(
                            controller: page.canvasController,
                            isDarkBackground: page.isDarkBackground,
                            layer: CommittedInkLayer.highlightersOnly,
                            zoomListenable: widget.zoomNotifier,
                            isViewportInteracting: () => _isInteracting.value,
                            devicePixelRatio: _lastDevicePixelRatio,
                            useRasterCache: true,
                          ),
                        ),
                      ),

                      // Layer 2a-live: Active highlighter beneath committed pens
                      RepaintBoundary(
                        child: IgnorePointer(
                          child: CustomPaint(
                            size: pageSize,
                            painter: ActiveHighlighterPainter(
                              controller: page.canvasController,
                              isDarkBackground: page.isDarkBackground,
                            ),
                          ),
                        ),
                      ),

                      // Layer 2b: Cached committed pen & pencil strokes
                      RepaintBoundary(
                        child: CustomPaint(
                          size: pageSize,
                          painter: CommittedInkPainter(
                            controller: page.canvasController,
                            isDarkBackground: page.isDarkBackground,
                            layer: CommittedInkLayer.pensOnly,
                            zoomListenable: widget.zoomNotifier,
                            isViewportInteracting: () => _isInteracting.value,
                            devicePixelRatio: _lastDevicePixelRatio,
                            useRasterCache: true,
                          ),
                        ),
                      ),

                      // Layer 2.5: Persisted page objects
                      RepaintBoundary(
                        child: PageObjectsLayer(
                          page: page,
                          selectedObjectId: widget.selectedObjectId,
                          interactive: objectsInteractive,
                          renderImageRasters: false,
                          zoomListenable: widget.zoomNotifier,
                          resolveImageFile: widget.resolveImageFile,
                          onClaimPointer: (pointerId) => _claimObjectPointer(
                            pointerId,
                            pageIndex: slot.index,
                          ),
                          onSelectObject: (id) {
                            if (slot.index != _notebook.currentPageIndex) {
                              _notebook
                                  .setCurrentPageIndexFromScroll(slot.index);
                            }
                            widget.onSelectObject?.call(id);
                          },
                          onUpdateObject: (updated) =>
                              page.updateObjectUndoable(updated),
                          onLiveUpdateObject: (updated) =>
                              page.updateObject(updated),
                          onCommitObjectTransform: (before, after) =>
                              page.commitObjectUpdateUndoable(
                            before: before,
                            after: after,
                          ),
                          onTextChanged: (updated) => page.updateObjectUndoable(
                            updated,
                            coalesceKey: 'text_${updated.id}',
                          ),
                          onDeleteObject: (id) {
                            page.removeObjectUndoable(id);
                            if (widget.selectedObjectId == id) {
                              widget.onSelectObject?.call(null);
                            }
                          },
                          onDuplicateObject: (dup) {
                            page.addObjectUndoable(dup);
                            widget.onSelectObject?.call(dup.id);
                          },
                          onEditEquation: widget.onEditEquation == null
                              ? null
                              : (eq) => widget.onEditEquation!(page, eq),
                          onToggleTape: (tape) =>
                              page.toggleStudyTapeRevealed(tape.id),
                        ),
                      ),

                      // Layer 3: Active pen / shape / eraser / lasso overlay
                      RepaintBoundary(
                        child: IgnorePointer(
                          child: CustomPaint(
                            size: pageSize,
                            painter: ActiveOverlayPainter(
                              controller: page.canvasController,
                              isDarkBackground: page.isDarkBackground,
                              includeHighlighter: false,
                            ),
                          ),
                        ),
                      ),

                      // Layer 3a: Live SpaceCut drag overlay
                      RepaintBoundary(
                        child: IgnorePointer(
                          child: CustomPaint(
                            size: pageSize,
                            painter: SpaceCutOverlayPainter(
                              controller: page.canvasController,
                              isDarkBackground: page.isDarkBackground,
                              readZoom: () => widget.zoomNotifier.value,
                              formatDeltaLabel: AppLocalizations.of(context)
                                      ?.spaceCutDeltaLabel ??
                                  (delta) => '$delta pt',
                            ),
                          ),
                        ),
                      ),

                      // Layer 3b: Fading Laser Pointer trail
                      RepaintBoundary(
                        child: IgnorePointer(
                          child: CustomPaint(
                            size: pageSize,
                            painter: LaserOverlayPainter(
                              controller: page.canvasController,
                            ),
                          ),
                        ),
                      ),

                      // Layer 3c: Virtual Geometry Tools (zero idle overhead)
                      ValueListenableBuilder<bool>(
                        valueListenable: page
                            .canvasController.geometryTool.visibleListenable,
                        builder: (context, isGeometryVisible, _) {
                          if (!isGeometryVisible) {
                            return const SizedBox.shrink();
                          }
                          return GeometryToolOverlay(
                            controller: page.canvasController.geometryTool,
                            pageWidth: page.width,
                            pageHeight: page.height,
                            isDarkBackground: page.isDarkBackground,
                            interactive: !readOnlyMode,
                            zoomListenable: widget.zoomNotifier,
                            onClaimPointer: (pointerId) => _claimObjectPointer(
                              pointerId,
                              pageIndex: slot.index,
                            ),
                          );
                        },
                      ),

                      // Optional active-page overlay hook (e.g. Zoombox frame)
                      ?activeOverlay,
                    ],
                  ),
                ),
              ),
            ),

            // Subtle non-layout active-page border highlight
            if (isActive)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: accentColor.withValues(alpha: 0.55),
                      width: 2.0,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpineDivider({
    required Rect rect,
    required bool isDarkTheme,
  }) {
    final edgeShadow = Colors.black.withValues(alpha: isDarkTheme ? 0.34 : 0.14);
    final creaseLine = isDarkTheme
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.18);

    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: DecoratedBox(
          key: const Key('spread_spine_divider'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: <Color>[
                edgeShadow,
                Colors.transparent,
                creaseLine,
                Colors.transparent,
                edgeShadow,
              ],
              stops: const <double>[0.0, 0.35, 0.5, 0.65, 1.0],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _lastDevicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final toolState = ref.watch(editorToolProvider);
    _isZoomLocked = toolState.lockZoom;

    ref.listen<EditorActiveMode>(
      editorToolProvider.select((s) => s.activeMode),
      (prev, next) {
        if (next != EditorActiveMode.strokeEraser) {
          _clearHoverCursor();
        }
        if (next != EditorActiveMode.shape) {
          _cancelActivePolylineDrafts();
        }
      },
    );
    ref.listen<PresetShapeKind>(
      editorToolProvider.select((s) => s.selectedShapeKind),
      (prev, next) {
        if (next != PresetShapeKind.polyline) {
          _clearHoverCursor();
          _cancelActivePolylineDrafts();
        }
      },
    );
    ref.listen<bool>(
      editorToolProvider.select((s) => s.readOnlyMode),
      (prev, next) {
        if (next) {
          _clearHoverCursor();
          _cancelActivePolylineDrafts();
        }
      },
    );

    final objectsInteractive = !toolState.readOnlyMode &&
        (toolState.activeMode.isObjectTool || widget.selectedObjectId != null);
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;

    return ExcludeSemantics(
      child: ListenableBuilder(
        listenable: _notebook,
        builder: (context, _) {
          final pages = _notebook.pages;
          if (pages.isEmpty) {
            _leftSlot = null;
            _rightSlot = null;
            return Container(
              color: Theme.of(context).scaffoldBackgroundColor,
            );
          }

          final activeIndex =
              _notebook.currentPageIndex.clamp(0, pages.length - 1);
          final pair = PageSpreadLayout.pairForPage(activeIndex, pages.length);
          final spreadIndex =
              PageSpreadLayout.spreadIndexForPage(activeIndex, pages.length);

          final leftPage = pages[pair.leftPageIndex];
          final rightPage =
              pair.rightPageIndex != null ? pages[pair.rightPageIndex!] : null;

          final leftW = leftPage.visualWidth;
          final leftH = leftPage.visualHeight;
          final rightW = rightPage?.visualWidth ?? 0.0;
          final rightH = rightPage?.visualHeight ?? 0.0;
          final spreadHeight = math.max(1.0, math.max(leftH, rightH));
          final spreadWidth = math.max(
            1.0,
            rightPage == null ? leftW : leftW + _spineWidth + rightW,
          );
          _spreadSize = Size(spreadWidth, spreadHeight);

          final leftRect = Rect.fromLTWH(
            0.0,
            (spreadHeight - leftH) * 0.5,
            leftW,
            leftH,
          );
          final rightRect = rightPage == null
              ? null
              : Rect.fromLTWH(
                  leftW + _spineWidth,
                  (spreadHeight - rightH) * 0.5,
                  rightW,
                  rightH,
                );
          final spineRect = rightPage == null
              ? null
              : Rect.fromLTWH(leftW, 0.0, _spineWidth, spreadHeight);

          final leftSlot = PageSlot(
            index: pair.leftPageIndex,
            page: leftPage,
            rect: leftRect,
          );
          final rightSlot = rightPage == null
              ? null
              : PageSlot(
                  index: pair.rightPageIndex!,
                  page: rightPage,
                  rect: rightRect!,
                );
          _leftSlot = leftSlot;
          _rightSlot = rightSlot;

          return LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              _viewportSize = size;

              if (!_initializedViewport && size.width > 0 && size.height > 0) {
                _initializedViewport = true;
                _lastSpreadIndex = spreadIndex;
                final fitted = _computeFitCamera(ignoreLock: true);
                _scale = fitted.scale;
                _panOffset = fitted.pan;
                _transformNotifier.value = _buildTransformMatrix();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  _syncZoomNotifier();
                  _scheduleVisiblePagesZoomUpdate();
                });
              } else if (_initializedViewport &&
                  spreadIndex != _lastSpreadIndex) {
                _lastSpreadIndex = spreadIndex;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  _clearHoverCursor();
                  _fitSpreadToViewport(ignoreLock: false);
                });
              }

              final spreadContent = Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: spreadWidth,
                  height: spreadHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fromRect(
                        rect: leftRect,
                        child: _buildPageCard(
                          leftSlot,
                          isLeft: true,
                          isActive: activeIndex == pair.leftPageIndex,
                          objectsInteractive: objectsInteractive,
                          readOnlyMode: toolState.readOnlyMode,
                          pdfReadingFilter: toolState.pdfReadingFilter,
                        ),
                      ),
                      if (spineRect != null)
                        _buildSpineDivider(
                          rect: spineRect,
                          isDarkTheme: isDarkTheme,
                        ),
                      if (rightSlot != null && rightRect != null)
                        Positioned.fromRect(
                          rect: rightRect,
                          child: _buildPageCard(
                            rightSlot,
                            isLeft: false,
                            isActive: activeIndex == pair.rightPageIndex,
                            objectsInteractive: objectsInteractive,
                            readOnlyMode: toolState.readOnlyMode,
                            pdfReadingFilter: toolState.pdfReadingFilter,
                          ),
                        ),
                    ],
                  ),
                ),
              );

              return ValueListenableBuilder<bool>(
                valueListenable: _isMousePanning,
                builder: (context, isMousePanning, child) => MouseRegion(
                  cursor: _cursorFor(
                    toolState,
                    isMousePanning: isMousePanning,
                  ),
                  onExit: (_) => _clearHoverCursor(),
                  child: child,
                ),
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerHover: _handlePointerHover,
                  onPointerDown: _handlePointerDown,
                  onPointerMove: _handlePointerMove,
                  onPointerUp: _handlePointerUp,
                  onPointerCancel: _handlePointerCancel,
                  onPointerSignal: _handlePointerSignal,
                  child: Container(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: ClipRect(
                      child: ValueListenableBuilder<Matrix4>(
                        valueListenable: _transformNotifier,
                        child: spreadContent,
                        builder: (context, matrix, child) => Transform(
                          transform: matrix,
                          alignment: Alignment.topLeft,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
