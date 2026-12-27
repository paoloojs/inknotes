// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_router.dart';
import '../../rendering/tool_hover_cursor.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport_controller.dart';
import '../../state/zoombox_controller.dart';
import 'canvas_hud_overlays.dart';
import 'page_card_layers.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'page_objects/text/canvas_text_toolbar_overlay.dart';
import 'page_objects/text/rich_text_editing_controller.dart';
import 'whiteboard_canvas_surface.dart';
import 'zoombox_overlay.dart';

/// Interactive continuous multi-page canvas supporting 60/120Hz zero-`setState`
/// pan/zoom & touch fling inertia via [ViewportController], dedicated pointer
/// routing via [InputRouter], bucketed viewport culling, 90° page rotation,
/// imported PDF pages, interactive page objects, and a 3-layer ink pipeline +
/// dedicated laser layer under a single unified [Transform].
class PageCanvasView extends ConsumerStatefulWidget {
  const PageCanvasView({
    super.key,
    required this.notebookController,
    required this.templateRevision,
    required this.zoomNotifier,
    required this.resolveImageFile,
    this.selectedObjectId,
    this.onSelectObject,
    this.onLassoScreenshot,
    this.onLassoCopied,
    this.onLassoCut,
    this.onLassoSaveToElements,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.onShowMessage,
    this.stylusSideButtonController,
    this.onMultiFingerUndo,
    this.onMultiFingerRedo,
    this.zoomboxController,
  });

  final NotebookEditorController notebookController;
  final int templateRevision;
  final ValueNotifier<double> zoomNotifier;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final String? selectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final void Function(EditorPageSession page, Rect2D bounds)? onLassoScreenshot;
  final VoidCallback? onLassoCopied;
  final VoidCallback? onLassoCut;
  final ValueChanged<EditorPageSession>? onLassoSaveToElements;
  final void Function(EditorPageSession page, EquationPageObject eq)?
  onEditEquation;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final void Function(EditorPageSession page, InternalLinkPageObject link)?
  onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final VoidCallback? onInsertInternalLink;
  final ValueChanged<String>? onShowMessage;
  final StylusSideButtonController? stylusSideButtonController;
  final VoidCallback? onMultiFingerUndo;
  final VoidCallback? onMultiFingerRedo;
  final ZoomboxController? zoomboxController;

  @override
  ConsumerState<PageCanvasView> createState() => PageCanvasViewState();
}

class PageCanvasViewState extends ConsumerState<PageCanvasView>
    with TickerProviderStateMixin {
  late final ViewportController _viewport;
  late final InputRouter _inputRouter;
  final CrossPageLassoOverlayController _crossPageLasso =
      CrossPageLassoOverlayController();
  final ValueNotifier<int> _cullingVersion = ValueNotifier<int>(0);
  final ActiveTextEditingRegistry _activeTextBinding =
      ActiveTextEditingRegistry();
  Set<String> _lastRenderedSlotIds = const <String>{};
  final Set<int> _activeTouchPointers = <int>{};
  bool _touchInteractionActive = false;
  bool _mousePanInteractionActive = false;
  double _lastDevicePixelRatio = 1.0;

  bool _initializedViewport = false;
  int _lastHandledNavRevision = -1;
  PageScrollDirection? _lastScrollDirection;

  NotebookEditorController get _notebook => widget.notebookController;
  ViewportController get viewportController => _viewport;
  InputRouter get inputRouter => _inputRouter;

  @override
  void initState() {
    super.initState();
    _lastHandledNavRevision = _notebook.navigationRevision;
    _viewport = ViewportController(
      zoomNotifier: widget.zoomNotifier,
      vsync: this,
      currentPageIndexProvider: () => _notebook.currentPageIndex,
      onActivePageChanged: _notebook.setCurrentPageIndexFromScroll,
    )..setWhiteboardMode(_notebook.isWhiteboard);
    _inputRouter = InputRouter(
      viewport: _viewport,
      notebook: _notebook,
      readToolState: () => ref.read(editorToolProvider),
      readSelectedObjectId: () => widget.selectedObjectId,
      onSelectObject: widget.onSelectObject,
      onEraseAutoDeselect: () =>
          ref.read(editorToolProvider.notifier).returnToPreviousWritingTool(),
      stylusSideButtonController: widget.stylusSideButtonController,
      onMultiFingerUndo: widget.onMultiFingerUndo,
      onMultiFingerRedo: widget.onMultiFingerRedo,
    );
    _viewport.cullingRevision.addListener(_onViewportCullingChanged);
    _viewport.interactingListenable.addListener(_onViewportInteractingChanged);
    _inputRouter.activeGesturePageId.addListener(_onActiveGesturePageChanged);
    _inputRouter.isMousePanning.addListener(_onMousePanningChanged);
    widget.zoomNotifier.addListener(_onZoomChanged);
    _notebook.addListener(_syncCrossPageLassoBindings);
    _syncCrossPageLassoBindings();
  }

  void _syncCrossPageLassoBindings() {
    _crossPageLasso.syncBindings(
      notebook: _notebook,
      slotsProvider: () => _viewport.layout.slots,
      enabled: !_notebook.isWhiteboard,
    );
  }

  @override
  void didUpdateWidget(covariant PageCanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notebookController != widget.notebookController) {
      oldWidget.notebookController.removeListener(_syncCrossPageLassoBindings);
      widget.notebookController.addListener(_syncCrossPageLassoBindings);
      _syncCrossPageLassoBindings();
    }
  }

  void _onViewportCullingChanged() {
    _cullingVersion.value++;
  }

  void _onActiveGesturePageChanged() {
    final gesturePageId = _inputRouter.activeGesturePageId.value;
    // Skip rebuilding the page stack on every PointerDown/PointerUp when the
    // gesture's page is already mounted inside the visible slot set.
    if (gesturePageId != null &&
        !_lastRenderedSlotIds.contains(gesturePageId)) {
      _cullingVersion.value++;
    }
  }

  void _onMousePanningChanged() {
    final panning = _inputRouter.isMousePanning.value;
    if (panning && !_mousePanInteractionActive) {
      _mousePanInteractionActive = true;
      _viewport.beginInteraction();
    } else if (!panning && _mousePanInteractionActive) {
      _mousePanInteractionActive = false;
      _viewport.endInteraction();
    }
  }

  void _onViewportInteractingChanged() {
    if (!_viewport.isInteracting) {
      _scheduleVisiblePagesZoomUpdate();
    }
  }

  void _onZoomChanged() {
    _syncLassoZoomHint();
    _scheduleVisiblePagesZoomUpdate();
  }

  void _scheduleVisiblePagesZoomUpdate() {
    if (_notebook.isWhiteboard || !_notebook.hasPages) return;
    final zoom = widget.zoomNotifier.value;
    final isInteracting = _viewport.isInteracting;
    if (_lastRenderedSlotIds.isEmpty) {
      _notebook.currentPage.canvasController.inkCache.strokeRasterCache
          .scheduleZoomUpdate(
            zoomScale: zoom,
            devicePixelRatio: _lastDevicePixelRatio,
            isViewportInteracting: isInteracting,
          );
      return;
    }
    for (final page in _notebook.pages) {
      if (_lastRenderedSlotIds.contains(page.id)) {
        page.canvasController.inkCache.strokeRasterCache.scheduleZoomUpdate(
          zoomScale: zoom,
          devicePixelRatio: _lastDevicePixelRatio,
          isViewportInteracting: isInteracting,
        );
      }
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers.add(event.pointer);
    }
    _inputRouter.handlePointerDown(event);
    if (event.kind == PointerDeviceKind.touch && !_touchInteractionActive) {
      if (_activeTouchPointers.length >= 2 ||
          _inputRouter.activeGesturePageId.value == null) {
        _touchInteractionActive = true;
        _viewport.beginInteraction();
      }
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final prevScale = _viewport.scale;
    final prevPan = _viewport.panOffset;
    _inputRouter.handlePointerMove(event);
    if (event.kind == PointerDeviceKind.touch &&
        !_touchInteractionActive &&
        (_viewport.scale != prevScale || _viewport.panOffset != prevPan)) {
      _touchInteractionActive = true;
      _viewport.beginInteraction();
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    _inputRouter.handlePointerUp(event);
    _releaseTouchPointer(event.pointer);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _inputRouter.handlePointerCancel(event);
    _releaseTouchPointer(event.pointer);
  }

  void _releaseTouchPointer(int pointerId) {
    _activeTouchPointers.remove(pointerId);
    if (_activeTouchPointers.isEmpty && _touchInteractionActive) {
      _touchInteractionActive = false;
      _viewport.endInteraction();
    }
  }

  void _syncLassoZoomHint() {
    if (!_notebook.hasPages) return;
    final cc = _notebook.currentPage.canvasController;
    if (cc.hasLassoSelection) {
      cc.setLassoZoomHint(widget.zoomNotifier.value);
    }
  }

  @override
  void dispose() {
    _viewport.cullingRevision.removeListener(_onViewportCullingChanged);
    _viewport.interactingListenable.removeListener(
      _onViewportInteractingChanged,
    );
    _inputRouter.activeGesturePageId.removeListener(
      _onActiveGesturePageChanged,
    );
    _inputRouter.isMousePanning.removeListener(_onMousePanningChanged);
    _notebook.removeListener(_syncCrossPageLassoBindings);
    _crossPageLasso.dispose();
    _cullingVersion.dispose();
    _activeTextBinding.dispose();
    widget.zoomNotifier.removeListener(_onZoomChanged);
    for (final page in _notebook.pages) {
      page.canvasController.inkCache.strokeRasterCache.cancelPendingDebounce();
    }
    _inputRouter.dispose();
    _viewport.dispose();
    super.dispose();
  }

  void fitToContent({bool animate = true}) {
    if (!_notebook.hasPages) return;
    final bounds = _notebook.computeCurrentPageContentBounds();
    final contentRect = bounds == null
        ? null
        : Rect.fromLTRB(bounds.left, bounds.top, bounds.right, bounds.bottom);
    _viewport.fitToContent(contentRect, animate: animate);
  }

  void resetViewport() {
    if (!_notebook.hasPages) return;
    if (_notebook.isWhiteboard) {
      fitToContent();
      return;
    }
    _viewport.fitPageToViewport(_notebook.currentPageIndex);
  }

  void animateBackToActivePage() {
    if (!_notebook.hasPages) return;
    _viewport.animateToPageIndex(_notebook.currentPageIndex);
  }

  void resetZoomInPlace() {
    _viewport.resetZoomInPlace();
  }

  void zoomBy(double factor) {
    _viewport.zoomBy(factor);
  }

  Widget _buildPageCard(
    PageSlot slot, {
    required bool isActive,
    required bool objectsInteractive,
    required EditorActiveMode activeToolMode,
    required bool readOnlyMode,
    required PdfReadingFilter pdfReadingFilter,
  }) {
    final page = slot.page;
    if (!page.isHydrated) {
      unawaited(_notebook.ensurePageLoaded(slot.index));
    }
    final pageSize = Size(page.width, page.height);

    return UnboundedHitTestBox(
      key: ValueKey('canvas_page_${page.id}'),
      child: SizedBox(
        width: slot.rect.width,
        height: slot.rect.height,
        child: UnboundedObjectsStack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isActive ? 0.14 : 0.08,
                        ),
                        blurRadius: isActive ? 24 : 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            PageCardLayers(
              page: page,
              pdfKeyPrefix: 'pdf_',
              zoomNotifier: widget.zoomNotifier,
              devicePixelRatio: _lastDevicePixelRatio,
              isViewportInteracting: () => _viewport.isInteracting,
              objectsInteractive: objectsInteractive,
              activeToolMode: activeToolMode,
              readOnlyMode: readOnlyMode,
              pdfReadingFilter: pdfReadingFilter,
              resolveImageFile: widget.resolveImageFile,
              selectedObjectId: widget.selectedObjectId,
              onClaimPointer: (pointerId) => _inputRouter.claimObjectPointer(
                pointerId,
                pageIndex: slot.index,
              ),
              onActivatePage: () {
                if (slot.index != _notebook.currentPageIndex) {
                  _notebook.setCurrentPageIndexFromScroll(slot.index);
                }
              },
              onSelectObject: widget.onSelectObject,
              onEditEquation: widget.onEditEquation,
              onFollowInternalLink: widget.onFollowInternalLink,
              onEditInternalLink: widget.onEditInternalLink,
              onSaveObjectAsElement: widget.onSaveObjectAsElement,
              onInsertInternalLink: widget.onInsertInternalLink,
              activeTextBindingNotifier: _activeTextBinding,
              showTextFloatingToolbar: false,
              activeOverlay: widget.zoomboxController != null && isActive
                  ? ZoomboxOverlay(
                      controller: widget.zoomboxController!,
                      pageSize: pageSize,
                      zoomListenable: widget.zoomNotifier,
                      onClaimPointer: (pointerId) => _inputRouter
                          .claimObjectPointer(pointerId, pageIndex: slot.index),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  void _cancelActivePolylineDrafts() {
    for (final page in _notebook.pages) {
      if (page.canvasController.polylineDraft.isActive) {
        page.canvasController.polylineDraft.cancel();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _lastDevicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final toolState = ref.watch(editorToolProvider);
    _viewport
      ..setWhiteboardMode(_notebook.isWhiteboard)
      ..setZoomLocked(toolState.lockZoom);
    ref.listen<EditorActiveMode>(
      editorToolProvider.select((s) => s.activeMode),
      (prev, next) {
        if (prev != next) {
          _inputRouter.clearHoverCursor();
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
          _inputRouter.clearHoverCursor();
          _cancelActivePolylineDrafts();
        }
      },
    );
    ref.listen<bool>(editorToolProvider.select((s) => s.readOnlyMode), (
      prev,
      next,
    ) {
      if (next) {
        _inputRouter.clearHoverCursor();
        _cancelActivePolylineDrafts();
      }
    });
    final objectsInteractive =
        !toolState.readOnlyMode &&
        (toolState.activeMode.isObjectTool || widget.selectedObjectId != null);

    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final scrollDir = toolState.scrollDirection;
          final navRev = _notebook.navigationRevision;

          _viewport.updateViewportSize(size, notify: false);
          _viewport.updateLayout(_notebook.pages, scrollDir, notify: false);

          if (!_initializedViewport && size.width > 0 && size.height > 0) {
            _initializedViewport = true;
            _lastHandledNavRevision = navRev;
            _lastScrollDirection = scrollDir;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _notebook.hasPages) {
                if (_notebook.isWhiteboard) {
                  fitToContent(animate: false);
                } else {
                  _viewport.fitPageToViewport(
                    _notebook.currentPageIndex,
                    ignoreLock: true,
                  );
                }
              }
            });
          } else if (_initializedViewport &&
              (navRev != _lastHandledNavRevision ||
                  _lastScrollDirection != scrollDir)) {
            _lastHandledNavRevision = navRev;
            _lastScrollDirection = scrollDir;
            if (!_notebook.isWhiteboard) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _notebook.hasPages) {
                  _viewport.scrollToPageIndex(_notebook.currentPageIndex);
                }
              });
            }
          }

          final layout = _viewport.layout;
          final activeIndex = _notebook.hasPages && layout.slots.isNotEmpty
              ? _notebook.currentPageIndex.clamp(0, layout.slots.length - 1)
              : 0;
          final activeSlot = layout.slots.isNotEmpty
              ? layout.slots[activeIndex]
              : null;
          final activePage = activeSlot?.page;

          final Widget canvasSurface;
          if (_notebook.isWhiteboard &&
              activeSlot != null &&
              activePage != null) {
            canvasSurface = WhiteboardCanvasSurface(
              notebook: _notebook,
              viewport: _viewport,
              inputRouter: _inputRouter,
              zoomNotifier: widget.zoomNotifier,
              activeSlot: activeSlot,
              activePage: activePage,
              objectsInteractive: objectsInteractive,
              activeToolMode: toolState.activeMode,
              readOnlyMode: toolState.readOnlyMode,
              resolveImageFile: widget.resolveImageFile,
              selectedObjectId: widget.selectedObjectId,
              onSelectObject: widget.onSelectObject,
              onEditEquation: widget.onEditEquation,
              onFollowInternalLink: widget.onFollowInternalLink,
              onEditInternalLink: widget.onEditInternalLink,
              onSaveObjectAsElement: widget.onSaveObjectAsElement,
              onInsertInternalLink: widget.onInsertInternalLink,
              activeTextBindingNotifier: _activeTextBinding,
              showTextFloatingToolbar: false,
            );
          } else {
            // Culled page stack rebuilds ONLY when layout changes or pan/zoom
            // crosses a culling bucket (NOT on every 60/120Hz transform frame).
            final stripContent = Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: math.max(1.0, layout.stripSize.width),
                height: math.max(1.0, layout.stripSize.height),
                child: ListenableBuilder(
                  listenable: _cullingVersion,
                  builder: (context, _) {
                    final visibleSlots = _viewport.visibleSlots(
                      activeIndex: activeIndex,
                      activeGesturePageId:
                          _inputRouter.activeGesturePageId.value,
                    );
                    _lastRenderedSlotIds = <String>{
                      for (final slot in visibleSlots) slot.page.id,
                    };
                    return UnboundedObjectsStack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final slot in visibleSlots)
                          Positioned.fromRect(
                            rect: slot.rect,
                            child: _buildPageCard(
                              slot,
                              isActive: slot.index == activeIndex,
                              objectsInteractive: objectsInteractive,
                              activeToolMode: toolState.activeMode,
                              readOnlyMode: toolState.readOnlyMode,
                              pdfReadingFilter: toolState.pdfReadingFilter,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            );

            canvasSurface = Container(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ListenableBuilder(
                      listenable: _viewport,
                      child: stripContent,
                      builder: (context, child) => Transform(
                        transform: _viewport.transformMatrix,
                        alignment: Alignment.topLeft,
                        child: child,
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: _crossPageLasso.isActive,
                      builder: (context, isActive, _) {
                        if (!isActive) return const SizedBox.shrink();
                        return IgnorePointer(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              key: const Key('cross_page_lasso_overlay'),
                              size: size,
                              painter: CrossPageLassoOverlayPainter(
                                dragStateListenable: _crossPageLasso.dragState,
                                transformListenable: _viewport,
                                transformProvider: () =>
                                    _viewport.transformMatrix,
                                slotsProvider: () => _viewport.layout.slots,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          }

          return Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _inputRouter.isMousePanning,
                  builder: (context, isMousePanning, child) => MouseRegion(
                    cursor: editorCanvasCursorFor(
                      toolState,
                      isMousePanning: isMousePanning,
                    ),
                    onExit: (_) => _inputRouter.clearHoverCursor(),
                    child: child,
                  ),
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerHover: _inputRouter.handlePointerHover,
                    onPointerDown: _handlePointerDown,
                    onPointerMove: _handlePointerMove,
                    onPointerUp: _handlePointerUp,
                    onPointerCancel: _handlePointerCancel,
                    onPointerSignal: _inputRouter.handlePointerSignal,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        canvasSurface,
                        ToolHoverCursorOverlay(
                          key: const Key('canvas_tool_hover_cursor'),
                          cursorListenable: _inputRouter.toolHoverListenable,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              if (activeSlot != null && activePage != null)
                CanvasLassoToolbarOverlay(
                  notebook: _notebook,
                  viewport: _viewport,
                  activeSlot: activeSlot,
                  activePage: activePage,
                  viewportSize: size,
                  onLassoScreenshot: widget.onLassoScreenshot,
                  onLassoCopied: widget.onLassoCopied,
                  onLassoCut: widget.onLassoCut,
                  onLassoSaveToElements: widget.onLassoSaveToElements,
                  onEditEquation: widget.onEditEquation,
                  onFollowInternalLink: widget.onFollowInternalLink,
                  onEditInternalLink: widget.onEditInternalLink,
                ),

              if (widget.selectedObjectId != null && layout.slots.isNotEmpty)
                Builder(
                  builder: (_) {
                    final selId = widget.selectedObjectId!;
                    PageSlot? textSlot;
                    if (activeSlot != null &&
                        activeSlot.page.objectById(selId) is TextPageObject) {
                      textSlot = activeSlot;
                    } else {
                      for (final s in layout.slots) {
                        if (s.page.objectById(selId) is TextPageObject) {
                          textSlot = s;
                          break;
                        }
                      }
                    }
                    if (textSlot == null) return const SizedBox.shrink();
                    final slot = textSlot;
                    return CanvasTextToolbarOverlay(
                      page: slot.page,
                      selectedObjectId: selId,
                      readOnlyMode: toolState.readOnlyMode,
                      viewportSize: size,
                      transformListenable: _viewport,
                      pageRectToViewport: (r) => _viewport.pageRectToViewport(
                        Rect2D(r.left, r.top, r.right, r.bottom),
                        slot,
                      ),
                      activeBindingListenable: _activeTextBinding,
                      onSelectObject: (id) => widget.onSelectObject?.call(id),
                      onClaimPointer: (pointerId) => _inputRouter
                          .claimObjectPointer(pointerId, pageIndex: slot.index),
                      onInsertInternalLink: widget.onInsertInternalLink,
                      onSaveObjectAsElement: widget.onSaveObjectAsElement,
                      onShowMessage: widget.onShowMessage,
                    );
                  },
                ),

              // Interactive Polyline draft floating action pill (zero setState()).
              if (activePage != null)
                ValueListenableBuilder<bool>(
                  valueListenable: activePage
                      .canvasController
                      .polylineDraft
                      .activeListenable,
                  builder: (context, isDraftActive, _) {
                    if (!isDraftActive) return const SizedBox.shrink();
                    final draft = activePage.canvasController.polylineDraft;
                    return ValueListenableBuilder<int>(
                      valueListenable: draft.vertexCountListenable,
                      builder: (context, count, _) => PolylineDraftPillOverlay(
                        vertexCount: count,
                        onUndoVertex: draft.undoLastVertex,
                        onCloseLoop: () {
                          _inputRouter.ensureShapeCallbackBound(activePage);
                          draft.confirm(forceClosed: true);
                        },
                        onConfirm: () {
                          _inputRouter.ensureShapeCallbackBound(activePage);
                          draft.confirm();
                        },
                        onCancel: draft.cancel,
                      ),
                    );
                  },
                ),

              // 4-edge directional "Back to page" pill when the active page
              // moves > 40px outside the viewport (up / down / left / right).
              // Hidden on infinite whiteboards (where Fit-to-Content / Minimap
              // provide spatial navigation instead).
              if (!_notebook.isWhiteboard)
                ValueListenableBuilder<OffscreenDirection?>(
                  valueListenable: _viewport.offscreenDirection,
                  builder: (context, dir, _) {
                    if (dir == null) return const SizedBox.shrink();
                    return BackToPagePillOverlay(
                      direction: dir,
                      onTap: animateBackToActivePage,
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}
