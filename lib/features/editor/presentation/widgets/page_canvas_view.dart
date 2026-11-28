import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_router.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import 'lasso_floating_toolbar.dart';
import 'page_objects_layer.dart';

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

  @override
  ConsumerState<PageCanvasView> createState() => PageCanvasViewState();
}

class PageCanvasViewState extends ConsumerState<PageCanvasView>
    with TickerProviderStateMixin {
  late final ViewportController _viewport;
  late final InputRouter _inputRouter;
  late final Listenable _cullingListenable;

  bool _initializedViewport = false;
  int _lastHandledNavRevision = -1;
  PageScrollDirection? _lastScrollDirection;

  NotebookEditorController get _notebook => widget.notebookController;

  @override
  void initState() {
    super.initState();
    _lastHandledNavRevision = _notebook.navigationRevision;
    _viewport = ViewportController(
      zoomNotifier: widget.zoomNotifier,
      vsync: this,
      currentPageIndexProvider: () => _notebook.currentPageIndex,
      onActivePageChanged: _notebook.setCurrentPageIndexFromScroll,
    );
    _inputRouter = InputRouter(
      viewport: _viewport,
      notebook: _notebook,
      readToolState: () => ref.read(editorToolProvider),
      readSelectedObjectId: () => widget.selectedObjectId,
      onSelectObject: widget.onSelectObject,
      onEraseAutoDeselect: () =>
          ref.read(editorToolProvider.notifier).returnToPreviousWritingTool(),
    );
    _cullingListenable = Listenable.merge(<Listenable>[
      _viewport.cullingRevision,
      _inputRouter.activeGesturePageId,
    ]);
    widget.zoomNotifier.addListener(_syncLassoZoomHint);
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
    widget.zoomNotifier.removeListener(_syncLassoZoomHint);
    _inputRouter.dispose();
    _viewport.dispose();
    super.dispose();
  }

  void resetViewport() {
    if (!_notebook.hasPages) return;
    _viewport.fitPageToViewport(_notebook.currentPageIndex);
  }

  void resetZoomInPlace() {
    _viewport.resetZoomInPlace();
  }

  void zoomBy(double factor) {
    _viewport.zoomBy(factor);
  }

  MouseCursor _cursorFor(EditorToolState state, {required bool isMousePanning}) {
    if (isMousePanning) return SystemMouseCursors.grabbing;
    return switch (state.activeMode) {
      EditorActiveMode.strokeEraser => SystemMouseCursors.precise,
      EditorActiveMode.textBox => SystemMouseCursors.text,
      EditorActiveMode.stickyNote => SystemMouseCursors.click,
      EditorActiveMode.shape => SystemMouseCursors.precise,
      EditorActiveMode.laser => SystemMouseCursors.precise,
      _ => SystemMouseCursors.precise,
    };
  }

  Widget _buildPageCard(
    PageSlot slot, {
    required bool isActive,
    required bool objectsInteractive,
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
                // Layer 1a: PDF page background (pdfrx)
                if (page.hasPdf)
                  RepaintBoundary(
                    child: PdfPageLayer(
                      key: ValueKey('pdf_${page.id}'),
                      document: page.pdfDocument!,
                      pageNumber: page.pdfPageNumber!,
                      pageWidth: page.width,
                      pageHeight: page.height,
                      zoomNotifier: widget.zoomNotifier,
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

                // Layer 2a: Cached ui.Picture of committed highlighters
                RepaintBoundary(
                  child: CustomPaint(
                    size: pageSize,
                    painter: CommittedInkPainter(
                      controller: page.canvasController,
                      isDarkBackground: page.isDarkBackground,
                      layer: CommittedInkLayer.highlightersOnly,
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

                // Layer 2b: Cached ui.Picture of committed pen & pencil strokes
                RepaintBoundary(
                  child: CustomPaint(
                    size: pageSize,
                    painter: CommittedInkPainter(
                      controller: page.canvasController,
                      isDarkBackground: page.isDarkBackground,
                      layer: CommittedInkLayer.pensOnly,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final toolState = ref.watch(editorToolProvider);
    ref.listen<EditorActiveMode>(
      editorToolProvider.select((s) => s.activeMode),
      (prev, next) {
        if (next != EditorActiveMode.strokeEraser) {
          _inputRouter.clearHoverCursor();
        }
      },
    );
    final objectsInteractive =
        toolState.activeMode.isObjectTool || widget.selectedObjectId != null;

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
                _viewport.fitPageToViewport(_notebook.currentPageIndex);
              }
            });
          } else if (_initializedViewport &&
              (navRev != _lastHandledNavRevision ||
                  _lastScrollDirection != scrollDir)) {
            _lastHandledNavRevision = navRev;
            _lastScrollDirection = scrollDir;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _notebook.hasPages) {
                _viewport.scrollToPageIndex(_notebook.currentPageIndex);
              }
            });
          }

          final layout = _viewport.layout;
          final activeIndex = _notebook.hasPages && layout.slots.isNotEmpty
              ? _notebook.currentPageIndex.clamp(0, layout.slots.length - 1)
              : 0;

          // Culled page stack rebuilds ONLY when layout changes or pan/zoom
          // crosses a culling bucket (NOT on every 60/120Hz transform frame).
          final stripContent = Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: math.max(1.0, layout.stripSize.width),
              height: math.max(1.0, layout.stripSize.height),
              child: ListenableBuilder(
                listenable: _cullingListenable,
                builder: (context, _) {
                  final visibleSlots = _viewport.visibleSlots(
                    activeIndex: activeIndex,
                    activeGesturePageId: _inputRouter.activeGesturePageId.value,
                  );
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
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          );

          final activeSlot =
              layout.slots.isNotEmpty ? layout.slots[activeIndex] : null;
          final activePage = activeSlot?.page;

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
                    onPointerDown: _inputRouter.handlePointerDown,
                    onPointerMove: _inputRouter.handlePointerMove,
                    onPointerUp: _inputRouter.handlePointerUp,
                    onPointerCancel: _inputRouter.handlePointerCancel,
                    onPointerSignal: _inputRouter.handlePointerSignal,
                    child: Container(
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
                    ),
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
                        final viewportRect =
                            _viewport.pageRectToViewport(sel.bounds, activeSlot);
                        final origin =
                            LassoFloatingToolbar.computeClampedPosition(
                          selectionViewportRect: viewportRect,
                          viewportSize: size,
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
            ],
          );
        },
      ),
    );
  }
}
