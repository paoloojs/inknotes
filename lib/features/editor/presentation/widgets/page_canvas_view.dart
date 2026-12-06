import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_router.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../rendering/space_cut_overlay_painter.dart';
import '../../rendering/whiteboard_background_painter.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport_controller.dart';
import '../../state/zoombox_controller.dart';
import 'geometry_tool_overlay.dart';
import 'lasso_floating_toolbar.dart';
import 'page_objects_layer.dart';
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
    this.onEditEquation,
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
  final void Function(EditorPageSession page, EquationPageObject eq)?
      onEditEquation;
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
  final ValueNotifier<int> _cullingVersion = ValueNotifier<int>(0);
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
  }

  void _onViewportCullingChanged() {
    _cullingVersion.value++;
  }

  void _onActiveGesturePageChanged() {
    final gesturePageId = _inputRouter.activeGesturePageId.value;
    // Skip rebuilding the page stack on every PointerDown/PointerUp when the
    // gesture's page is already mounted inside the visible slot set.
    if (gesturePageId != null && !_lastRenderedSlotIds.contains(gesturePageId)) {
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
    _viewport.interactingListenable
        .removeListener(_onViewportInteractingChanged);
    _inputRouter.activeGesturePageId.removeListener(_onActiveGesturePageChanged);
    _inputRouter.isMousePanning.removeListener(_onMousePanningChanged);
    _cullingVersion.dispose();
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

  MouseCursor _cursorFor(EditorToolState state, {required bool isMousePanning}) {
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

    return Container(
      key: ValueKey('canvas_page_${page.id}'),
      width: slot.rect.width,
      height: slot.rect.height,
      decoration: BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isActive ? 0.14 : 0.08),
            blurRadius: isActive ? 24 : 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRect(
        child: RotatedBox(
          quarterTurns: page.rotationQuarterTurns % 4,
          child: SizedBox(
            width: pageSize.width,
            height: pageSize.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Layer 1a: PDF page background (pdfrx) + screen-only reading filter
                if (page.hasPdf)
                  RepaintBoundary(
                    child: PdfPageLayer(
                      key: ValueKey('pdf_${page.id}'),
                      document: page.pdfDocument!,
                      pageNumber: page.pdfPageNumber!,
                      pageWidth: page.width,
                      pageHeight: page.height,
                      zoomNotifier: widget.zoomNotifier,
                      readingFilter: pdfReadingFilter,
                    ),
                  ),

                // Layer 1b: Crisp pure-vector paper & template guides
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

                // Layer 1c: Image rasters beneath ink so users can annotate and
                // highlight directly on top of screenshots, diagrams, and photos.
                RepaintBoundary(
                  child: PageImageRasterLayer(
                    page: page,
                    resolveImageFile: widget.resolveImageFile,
                  ),
                ),

                // Layer 2a: Cached committed highlighters (GPU raster cache +
                // instant vector fallback)
                RepaintBoundary(
                  child: CustomPaint(
                    size: pageSize,
                    painter: CommittedInkPainter(
                      controller: page.canvasController,
                      isDarkBackground: page.isDarkBackground,
                      layer: CommittedInkLayer.highlightersOnly,
                      zoomListenable: widget.zoomNotifier,
                      isViewportInteracting: () => _viewport.isInteracting,
                      devicePixelRatio: _lastDevicePixelRatio,
                      useRasterCache: true,
                    ),
                  ),
                ),

                // Layer 2a-live: Active highlighter glides immediately beneath
                // committed pen strokes (zero visual jump on PointerUp)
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

                // Layer 2b: Cached committed pen & pencil strokes (GPU raster
                // cache + instant vector fallback)
                RepaintBoundary(
                  child: CustomPaint(
                    size: pageSize,
                    painter: CommittedInkPainter(
                      controller: page.canvasController,
                      isDarkBackground: page.isDarkBackground,
                      layer: CommittedInkLayer.pensOnly,
                      zoomListenable: widget.zoomNotifier,
                      isViewportInteracting: () => _viewport.isInteracting,
                      devicePixelRatio: _lastDevicePixelRatio,
                      useRasterCache: true,
                    ),
                  ),
                ),

                // Layer 2.5: Persisted page objects (shapes, text boxes,
                // sticky notes, and image selection/handles) isolated in a
                // RepaintBoundary so 120Hz Layer 3 repaints never dirty objects.
                RepaintBoundary(
                  child: PageObjectsLayer(
                    page: page,
                    selectedObjectId: widget.selectedObjectId,
                    interactive: objectsInteractive,
                    renderImageRasters: false,
                    zoomListenable: widget.zoomNotifier,
                    resolveImageFile: widget.resolveImageFile,
                    onClaimPointer: (pointerId) =>
                        _inputRouter.claimObjectPointer(
                      pointerId,
                      pageIndex: slot.index,
                    ),
                    onSelectObject: (id) {
                      if (slot.index != _notebook.currentPageIndex) {
                        _notebook.setCurrentPageIndexFromScroll(slot.index);
                      }
                      widget.onSelectObject?.call(id);
                    },
                    onUpdateObject: (updated) =>
                        page.updateObjectUndoable(updated),
                    onLiveUpdateObject: (updated) => page.updateObject(updated),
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

                // Layer 3: 120Hz active pen stroke / shape preview /
                // eraser / lasso overlay isolated in its own RepaintBoundary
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

                // Layer 3a: Live SpaceCut drag overlay & shifted strokes preview
                RepaintBoundary(
                  child: IgnorePointer(
                    child: CustomPaint(
                      size: pageSize,
                      painter: SpaceCutOverlayPainter(
                        controller: page.canvasController,
                        isDarkBackground: page.isDarkBackground,
                        readZoom: () => widget.zoomNotifier.value,
                        formatDeltaLabel:
                            AppLocalizations.of(context)?.spaceCutDeltaLabel ??
                                (delta) => '$delta pt',
                      ),
                    ),
                  ),
                ),

                // Layer 3b: Dedicated RepaintBoundary for the
                // lightweight fading red Laser Pointer trail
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

                // Layer 3c: Interactive Virtual Geometry Tools
                // (Ruler, 45°/30°60° Set Squares, Protractor). Mounted
                // conditionally via ValueListenableBuilder (zero idle overhead).
                ValueListenableBuilder<bool>(
                  valueListenable:
                      page.canvasController.geometryTool.visibleListenable,
                  builder: (context, isGeometryVisible, _) {
                    if (!isGeometryVisible) return const SizedBox.shrink();
                    return GeometryToolOverlay(
                      controller: page.canvasController.geometryTool,
                      pageWidth: page.width,
                      pageHeight: page.height,
                      isDarkBackground: page.isDarkBackground,
                      interactive: !readOnlyMode,
                      zoomListenable: widget.zoomNotifier,
                      onClaimPointer: (pointerId) =>
                          _inputRouter.claimObjectPointer(
                        pointerId,
                        pageIndex: slot.index,
                      ),
                    );
                  },
                ),

                // Layer 3d: Zoombox target frame overlay on the active page
                if (widget.zoomboxController != null && isActive)
                  ZoomboxOverlay(
                    controller: widget.zoomboxController!,
                    pageSize: pageSize,
                    zoomListenable: widget.zoomNotifier,
                    onClaimPointer: (pointerId) =>
                        _inputRouter.claimObjectPointer(
                      pointerId,
                      pageIndex: slot.index,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWhiteboardSurface({
    required BuildContext context,
    required PageSlot activeSlot,
    required EditorPageSession activePage,
    required bool objectsInteractive,
    required bool readOnlyMode,
  }) {
    if (!activePage.isHydrated) {
      unawaited(_notebook.ensurePageLoaded(activeSlot.index));
    }

    final cc = activePage.canvasController;
    final committedRepaint = Listenable.merge(<Listenable>[
      cc.committedLayerVersion,
      cc.spaceCutActiveListenable,
    ]);

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Layer 1: Infinite procedural vector whiteboard background
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: WhiteboardBackgroundPainter(
                  viewport: _viewport,
                  style: activePage.style,
                ),
              ),
            ),
          ),

          // Layer 1c: Image rasters beneath ink (unbounded world coords)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: ListenableBuilder(
                  listenable: _viewport,
                  child: PageImageRasterLayer(
                    page: activePage,
                    resolveImageFile: widget.resolveImageFile,
                  ),
                  builder: (context, child) => Transform(
                    transform: _viewport.transformMatrix,
                    alignment: Alignment.topLeft,
                    child: child,
                  ),
                ),
              ),
            ),
          ),

          // Layer 2a: Committed highlighters (unbounded world coords)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ViewportTransformPainter(
                    viewport: _viewport,
                    child: CommittedInkPainter(
                      controller: cc,
                      isDarkBackground: activePage.isDarkBackground,
                      layer: CommittedInkLayer.highlightersOnly,
                      unbounded: true,
                    ),
                    childRepaint: committedRepaint,
                  ),
                ),
              ),
            ),
          ),

          // Layer 2a-live: Active highlighter beneath committed pen strokes
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ViewportTransformPainter(
                    viewport: _viewport,
                    child: ActiveHighlighterPainter(
                      controller: cc,
                      isDarkBackground: activePage.isDarkBackground,
                    ),
                    childRepaint: cc.activeLayerListenable,
                  ),
                ),
              ),
            ),
          ),

          // Layer 2b: Committed pen & pencil strokes (unbounded world coords)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ViewportTransformPainter(
                    viewport: _viewport,
                    child: CommittedInkPainter(
                      controller: cc,
                      isDarkBackground: activePage.isDarkBackground,
                      layer: CommittedInkLayer.pensOnly,
                      unbounded: true,
                    ),
                    childRepaint: committedRepaint,
                  ),
                ),
              ),
            ),
          ),

          // Layer 2.5 & 3c: Interactive page objects + virtual geometry tools
          // under a single viewport Transform inside _UnboundedHitTestBox so
          // objects at negative or distant positive coordinates render and
          // receive taps/drags cleanly.
          Positioned.fill(
            child: ListenableBuilder(
              listenable: _viewport,
              child: _UnboundedHitTestBox(
                child: _UnboundedStack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    _UnboundedHitTestBox(
                      isRepaintBoundary: true,
                      child: PageObjectsLayer(
                        page: activePage,
                        selectedObjectId: widget.selectedObjectId,
                        interactive: objectsInteractive,
                        renderImageRasters: false,
                        zoomListenable: widget.zoomNotifier,
                        resolveImageFile: widget.resolveImageFile,
                        onClaimPointer: (pointerId) =>
                            _inputRouter.claimObjectPointer(
                          pointerId,
                          pageIndex: activeSlot.index,
                        ),
                        onSelectObject: (id) => widget.onSelectObject?.call(id),
                        onUpdateObject: (updated) =>
                            activePage.updateObjectUndoable(updated),
                        onLiveUpdateObject: (updated) =>
                            activePage.updateObject(updated),
                        onCommitObjectTransform: (before, after) =>
                            activePage.commitObjectUpdateUndoable(
                          before: before,
                          after: after,
                        ),
                        onTextChanged: (updated) =>
                            activePage.updateObjectUndoable(
                          updated,
                          coalesceKey: 'text_${updated.id}',
                        ),
                        onDeleteObject: (id) {
                          activePage.removeObjectUndoable(id);
                          if (widget.selectedObjectId == id) {
                            widget.onSelectObject?.call(null);
                          }
                        },
                        onDuplicateObject: (dup) {
                          activePage.addObjectUndoable(dup);
                          widget.onSelectObject?.call(dup.id);
                        },
                        onEditEquation: widget.onEditEquation == null
                            ? null
                            : (eq) => widget.onEditEquation!(activePage, eq),
                        onToggleTape: (tape) =>
                            activePage.toggleStudyTapeRevealed(tape.id),
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: cc.geometryTool.visibleListenable,
                      builder: (context, isGeometryVisible, _) {
                        if (!isGeometryVisible) return const SizedBox.shrink();
                        return GeometryToolOverlay(
                          controller: cc.geometryTool,
                          pageWidth: activePage.width,
                          pageHeight: activePage.height,
                          isDarkBackground: activePage.isDarkBackground,
                          interactive: !readOnlyMode,
                          zoomListenable: widget.zoomNotifier,
                          onClaimPointer: (pointerId) =>
                              _inputRouter.claimObjectPointer(
                            pointerId,
                            pageIndex: activeSlot.index,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              builder: (context, child) => Transform(
                transform: _viewport.transformMatrix,
                alignment: Alignment.topLeft,
                child: child,
              ),
            ),
          ),

          // Layer 3: Active stroke / shape / eraser / lasso overlay
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ViewportTransformPainter(
                    viewport: _viewport,
                    child: ActiveOverlayPainter(
                      controller: cc,
                      isDarkBackground: activePage.isDarkBackground,
                      includeHighlighter: false,
                    ),
                    childRepaint: cc.activeLayerListenable,
                  ),
                ),
              ),
            ),
          ),

          // Layer 3a: Live SpaceCut drag overlay
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ViewportTransformPainter(
                    viewport: _viewport,
                    child: SpaceCutOverlayPainter(
                      controller: cc,
                      isDarkBackground: activePage.isDarkBackground,
                      readZoom: () => widget.zoomNotifier.value,
                      formatDeltaLabel:
                          AppLocalizations.of(context)?.spaceCutDeltaLabel ??
                              (delta) => '$delta pt',
                    ),
                    childRepaint: cc.spaceCutPreview,
                  ),
                ),
              ),
            ),
          ),

          // Layer 3b: Lightweight fading red Laser Pointer trail
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ViewportTransformPainter(
                    viewport: _viewport,
                    child: LaserOverlayPainter(
                      controller: cc,
                    ),
                    childRepaint: cc.laserLayerListenable,
                  ),
                ),
              ),
            ),
          ),
        ],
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
        if (next != EditorActiveMode.strokeEraser) {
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
    ref.listen<bool>(
      editorToolProvider.select((s) => s.readOnlyMode),
      (prev, next) {
        if (next) {
          _inputRouter.clearHoverCursor();
          _cancelActivePolylineDrafts();
        }
      },
    );
    final objectsInteractive = !toolState.readOnlyMode &&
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
          final activeSlot =
              layout.slots.isNotEmpty ? layout.slots[activeIndex] : null;
          final activePage = activeSlot?.page;

          final Widget canvasSurface;
          if (_notebook.isWhiteboard &&
              activeSlot != null &&
              activePage != null) {
            canvasSurface = _buildWhiteboardSurface(
              context: context,
              activeSlot: activeSlot,
              activePage: activePage,
              objectsInteractive: objectsInteractive,
              readOnlyMode: toolState.readOnlyMode,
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
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final slot in visibleSlots)
                          Positioned.fromRect(
                            rect: slot.rect,
                            child: _buildPageCard(
                              slot,
                              isActive: slot.index == activeIndex,
                              objectsInteractive: objectsInteractive,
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
                child: ListenableBuilder(
                  listenable: _viewport,
                  child: stripContent,
                  builder: (context, child) => Transform(
                    transform: _viewport.transformMatrix,
                    alignment: Alignment.topLeft,
                    child: child,
                  ),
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
                    cursor:
                        _cursorFor(toolState, isMousePanning: isMousePanning),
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
                    child: canvasSurface,
                  ),
                ),
              ),

              // Screen-space clamped Advanced Lasso floating action toolbar.
              // Outer listener watches toolbarStateListenable so panning/zooming
              // with NO active selection incurs zero widget rebuilds.
              if (activeSlot != null && activePage != null)
                ListenableBuilder(
                  listenable:
                      activePage.canvasController.toolbarStateListenable,
                  builder: (context, _) {
                    final cc = activePage.canvasController;
                    final sel = cc.advancedLassoSelection;
                    if (sel.isEmpty || cc.isLassoTransforming) {
                      return const SizedBox.shrink();
                    }
                    return ListenableBuilder(
                      listenable: _viewport,
                      builder: (context, _) {
                        final framePageRect =
                            AdvancedLassoEngine.selectionFrameRect(sel.bounds);
                        final viewportRect = _viewport.pageRectToViewport(
                          framePageRect,
                          activeSlot,
                        );
                        final Rect? rotateHandleViewportRect =
                            sel.hasUnlockedContent
                                ? _viewport.pageRectToViewport(
                                    AdvancedLassoEngine.rotationHandlePageRect(
                                      sel.bounds,
                                      zoom: _viewport.scale,
                                    ),
                                    activeSlot,
                                  )
                                : null;
                        final origin =
                            LassoFloatingToolbar.computeClampedPosition(
                          selectionViewportRect: viewportRect,
                          viewportSize: size,
                          avoidViewportRect: rotateHandleViewportRect,
                        );
                        return Positioned(
                          left: origin.dx,
                          top: origin.dy,
                          child: LassoFloatingToolbar(
                            selection: sel,
                            hasClipboard: _notebook.hasLassoClipboard,
                            onDuplicate: cc.duplicateLassoSelection,
                            onRecolor: (argb, {colorFollowsTheme = false}) =>
                                cc.recolorLassoSelection(
                              argb,
                              colorFollowsTheme: colorFollowsTheme,
                            ),
                            onToggleLock: cc.setLassoObjectsLocked,
                            onScreenshot: () => widget.onLassoScreenshot
                                ?.call(activePage, sel.bounds),
                            onCut: () {
                              if (_notebook.cutCurrentPageLasso()) {
                                widget.onLassoCut?.call();
                              }
                            },
                            onCopy: () {
                              if (_notebook.copyCurrentPageLasso()) {
                                widget.onLassoCopied?.call();
                              }
                            },
                            onPaste: _notebook.pasteLassoToCurrentPage,
                            onDelete: cc.deleteLassoSelection,
                          ),
                        );
                      },
                    );
                  },
                ),

              // Interactive Polyline draft floating action pill (zero setState()).
              if (activePage != null)
                ValueListenableBuilder<bool>(
                  valueListenable:
                      activePage.canvasController.polylineDraft.activeListenable,
                  builder: (context, isDraftActive, _) {
                    if (!isDraftActive) return const SizedBox.shrink();
                    final draft = activePage.canvasController.polylineDraft;
                    return ValueListenableBuilder<int>(
                      valueListenable: draft.vertexCountListenable,
                      builder: (context, count, _) => _PolylineDraftPillOverlay(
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
                    return _BackToPagePillOverlay(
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

/// Lightweight proxy box that forwards [hitTest] directly to [hitTestChildren]
/// without rejecting negative or out-of-bounds world coordinates.
class _UnboundedHitTestBox extends SingleChildRenderObjectWidget {
  const _UnboundedHitTestBox({
    required super.child,
    this.isRepaintBoundary = false,
  });

  final bool isRepaintBoundary;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderUnboundedHitTestBox(isRepaintBoundary);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderUnboundedHitTestBox renderObject,
  ) {
    renderObject.repaintBoundary = isRepaintBoundary;
  }
}

class _RenderUnboundedHitTestBox extends RenderProxyBox {
  _RenderUnboundedHitTestBox(this._isRepaintBoundary);

  bool _isRepaintBoundary;

  set repaintBoundary(bool value) {
    if (_isRepaintBoundary == value) return;
    _isRepaintBoundary = value;
    markNeedsCompositingBitsUpdate();
  }

  @override
  bool get isRepaintBoundary => _isRepaintBoundary;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}

/// [Stack] whose [RenderStack] delegates [hitTest] straight to children so
/// positioned children at negative or arbitrarily large whiteboard world
/// coordinates remain interactive.
class _UnboundedStack extends Stack {
  const _UnboundedStack({
    super.fit,
    super.clipBehavior,
    super.children,
  });

  @override
  RenderStack createRenderObject(BuildContext context) =>
      _RenderUnboundedStack(
        alignment: alignment,
        textDirection: textDirection ?? Directionality.maybeOf(context),
        fit: fit,
        clipBehavior: clipBehavior,
      );
}

class _RenderUnboundedStack extends RenderStack {
  _RenderUnboundedStack({
    super.alignment,
    super.textDirection,
    super.fit,
    super.clipBehavior,
  });

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}

/// Anchored directional pill prompting the user to smoothly glide back to the
/// active page (`↑` / `↓` / `←` / `→`).
class _BackToPagePillOverlay extends StatelessWidget {
  const _BackToPagePillOverlay({
    required this.direction,
    required this.onTap,
  });

  final OffscreenDirection direction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF1E293B).withValues(alpha: 0.96)
        : Colors.white.withValues(alpha: 0.96);
    final border =
        isDark ? const Color(0xFF3B82F6) : const Color(0xFF93C5FD);
    final fg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);

    final (IconData icon, Key iconKey, Alignment alignment, EdgeInsets margin) =
        switch (direction) {
      OffscreenDirection.up => (
          Icons.arrow_upward_rounded,
          const Key('back_to_page_arrow_up'),
          Alignment.topCenter,
          const EdgeInsets.only(top: 76),
        ),
      OffscreenDirection.down => (
          Icons.arrow_downward_rounded,
          const Key('back_to_page_arrow_down'),
          Alignment.bottomCenter,
          const EdgeInsets.only(bottom: 20),
        ),
      OffscreenDirection.left => (
          Icons.arrow_back_rounded,
          const Key('back_to_page_arrow_left'),
          Alignment.centerLeft,
          const EdgeInsets.only(left: 16),
        ),
      OffscreenDirection.right => (
          Icons.arrow_forward_rounded,
          const Key('back_to_page_arrow_right'),
          Alignment.centerRight,
          const EdgeInsets.only(right: 16),
        ),
    };

    final arrowWidget = Icon(icon, key: iconKey, size: 16, color: fg);
    final labelWidget = Text(
      l10n.backToPageLabel,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: fg,
      ),
    );

    return Positioned.fill(
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: margin,
          child: Tooltip(
            message: l10n.backToPageTooltip,
            child: Material(
              key: const Key('back_to_page_pill'),
              color: bg,
              elevation: 6,
              shadowColor: Colors.black.withValues(alpha: isDark ? 0.4 : 0.14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: border, width: 1.2),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: direction == OffscreenDirection.right
                        ? <Widget>[
                            labelWidget,
                            const SizedBox(width: 6),
                            arrowWidget,
                          ]
                        : <Widget>[
                            arrowWidget,
                            const SizedBox(width: 6),
                            labelWidget,
                          ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom-center floating action pill for committing, closing, stepping back,
/// or cancelling an active multi-vertex polyline draft.
class _PolylineDraftPillOverlay extends StatelessWidget {
  const _PolylineDraftPillOverlay({
    required this.vertexCount,
    required this.onUndoVertex,
    required this.onCloseLoop,
    required this.onConfirm,
    required this.onCancel,
  });

  final int vertexCount;
  final VoidCallback onUndoVertex;
  final VoidCallback onCloseLoop;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final canConfirm = vertexCount >= 2;
    final canClose = vertexCount >= 3;

    return Positioned.fill(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Material(
            key: const Key('polyline_draft_pill'),
            color: const Color(0xFF161C27).withValues(alpha: 0.96),
            elevation: 8,
            shadowColor: Colors.black.withValues(alpha: 0.40),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: Color(0xFF2B3548), width: 1.2),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.polyline_rounded,
                    size: 16,
                    color: Color(0xFF60A5FA),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l10n.polylineHintStatus(vertexCount),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFE2E8F0),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _PolylinePillButton(
                    key: const Key('polyline_undo_vertex_btn'),
                    icon: Icons.undo_rounded,
                    tooltip: l10n.polylineUndoVertexAction,
                    enabled: true,
                    onTap: onUndoVertex,
                  ),
                  const SizedBox(width: 4),
                  _PolylinePillButton(
                    key: const Key('polyline_close_loop_btn'),
                    icon: Icons.pentagon_outlined,
                    label: l10n.polylineCloseLoopAction,
                    tooltip: l10n.polylineCloseLoopAction,
                    enabled: canClose,
                    accent: const Color(0xFF10B981),
                    onTap: onCloseLoop,
                  ),
                  const SizedBox(width: 4),
                  _PolylinePillButton(
                    key: const Key('polyline_confirm_btn'),
                    icon: Icons.check_rounded,
                    label: l10n.polylineConfirmAction,
                    tooltip: l10n.polylineConfirmAction,
                    enabled: canConfirm,
                    accent: const Color(0xFF2563EB),
                    filled: canConfirm,
                    onTap: onConfirm,
                  ),
                  const SizedBox(width: 4),
                  _PolylinePillButton(
                    key: const Key('polyline_cancel_btn'),
                    icon: Icons.close_rounded,
                    tooltip: l10n.commonCancel,
                    enabled: true,
                    accent: const Color(0xFFF87171),
                    onTap: onCancel,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PolylinePillButton extends StatelessWidget {
  const _PolylinePillButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
    this.label,
    this.accent,
    this.filled = false,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;
  final String? label;
  final Color? accent;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final fg = !enabled
        ? const Color(0xFF64748B)
        : (filled ? Colors.white : (accent ?? const Color(0xFFE2E8F0)));
    final bg = filled && enabled
        ? (accent ?? const Color(0xFF2563EB))
        : const Color(0xFF1F2736);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: label == null ? 7 : 9,
              vertical: 5,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: fg),
                if (label != null) ...[
                  const SizedBox(width: 4),
                  Text(
                    label!,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
