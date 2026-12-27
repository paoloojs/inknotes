// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/tool_hover_cursor.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/page_layout_mode.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/viewport/viewport_geometry.dart';
import '../../state/viewport_controller.dart';
import 'page_card_layers.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'page_objects/text/canvas_text_toolbar_overlay.dart';
import 'page_objects/text/rich_text_editing_controller.dart';
import 'two_page_spread_camera.dart';
import 'two_page_spread_input_router.dart';
import 'two_page_spread_surface.dart';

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
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.onShowMessage,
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
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final void Function(EditorPageSession page, InternalLinkPageObject link)?
  onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final VoidCallback? onInsertInternalLink;
  final ValueChanged<String>? onShowMessage;
  final StylusSideButtonController? stylusSideButtonController;
  final VoidCallback? onMultiFingerUndo;
  final VoidCallback? onMultiFingerRedo;
  final Widget? Function(EditorPageSession page, Size pageSize)?
  activePageOverlayBuilder;

  @override
  ConsumerState<TwoPageSpreadView> createState() => TwoPageSpreadViewState();
}

class TwoPageSpreadViewState extends ConsumerState<TwoPageSpreadView> {
  late final TwoPageSpreadCamera _camera;
  late final TwoPageSpreadInputRouter _inputRouter;
  final CrossPageLassoOverlayController _crossPageLasso =
      CrossPageLassoOverlayController();
  final ActiveTextEditingRegistry _activeTextBinding =
      ActiveTextEditingRegistry();
  StylusSideButtonController? _ownedStylusSideButtonController;

  bool _initializedViewport = false;
  int _lastSpreadIndex = -1;
  double _lastDevicePixelRatio = 1.0;

  NotebookEditorController get _notebook => widget.notebookController;

  StylusSideButtonController get _stylusSideButtonController =>
      widget.stylusSideButtonController ??
      (_ownedStylusSideButtonController ??= StylusSideButtonController());

  @override
  void initState() {
    super.initState();
    _camera = TwoPageSpreadCamera(
      zoomNotifier: widget.zoomNotifier,
      onScheduleZoomUpdate: _scheduleVisiblePagesZoomUpdate,
    );
    _inputRouter = TwoPageSpreadInputRouter(
      camera: _camera,
      readNotebook: () => _notebook,
      readToolState: () => ref.read(editorToolProvider),
      readSelectedObjectId: () => widget.selectedObjectId,
      readStylusSideButtonController: () => _stylusSideButtonController,
      onReturnToPreviousWritingTool: () =>
          ref.read(editorToolProvider.notifier).returnToPreviousWritingTool(),
      onSelectObject: (id) => widget.onSelectObject?.call(id),
      readMultiFingerUndo: () => widget.onMultiFingerUndo,
      readMultiFingerRedo: () => widget.onMultiFingerRedo,
    );
    widget.zoomNotifier.addListener(_onExternalZoomChanged);
  }

  @override
  void didUpdateWidget(covariant TwoPageSpreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zoomNotifier != widget.zoomNotifier) {
      oldWidget.zoomNotifier.removeListener(_onExternalZoomChanged);
      _camera.updateZoomNotifier(widget.zoomNotifier);
      widget.zoomNotifier.addListener(_onExternalZoomChanged);
    }
  }

  @override
  void dispose() {
    widget.zoomNotifier.removeListener(_onExternalZoomChanged);
    _crossPageLasso.dispose();
    _activeTextBinding.dispose();
    _inputRouter.dispose();
    for (final page in _notebook.pages) {
      page.canvasController.inkCache.strokeRasterCache.cancelPendingDebounce();
    }
    _ownedStylusSideButtonController?.dispose();
    _camera.dispose();
    super.dispose();
  }

  /// Zooms around the viewport center by [factor].
  void zoomBy(double factor) => _camera.zoomBy(factor);

  /// Fits the current two-page spread cleanly inside the viewport.
  void resetViewport() {
    if (!_notebook.hasPages) return;
    _camera.fitSpreadToViewport(ignoreLock: false);
  }

  /// Resets zoom to 100% (`scale = 1.0`) anchored at the viewport center.
  void resetZoomInPlace() => _camera.resetZoomInPlace();

  void _onExternalZoomChanged() {
    _syncLassoZoomHint();
    _scheduleVisiblePagesZoomUpdate();
  }

  void _syncLassoZoomHint() {
    if (!_notebook.hasPages) return;
    for (final slot in <PageSlot?>[_camera.leftSlot, _camera.rightSlot]) {
      final cc = slot?.page.canvasController;
      if (cc != null && cc.hasLassoSelection) {
        cc.setLassoZoomHint(widget.zoomNotifier.value);
      }
    }
  }

  void _scheduleVisiblePagesZoomUpdate() {
    if (!_notebook.hasPages) return;
    final zoom = widget.zoomNotifier.value;
    final interacting = _camera.isInteracting.value;
    for (final slot in <PageSlot?>[_camera.leftSlot, _camera.rightSlot]) {
      final page = slot?.page;
      if (page == null) continue;
      page.canvasController.inkCache.strokeRasterCache.scheduleZoomUpdate(
        zoomScale: zoom,
        devicePixelRatio: _lastDevicePixelRatio,
        isViewportInteracting: interacting,
      );
    }
  }

  void _cancelActivePolylineDrafts() {
    for (final page in _notebook.pages) {
      if (page.canvasController.polylineDraft.isActive) {
        page.canvasController.polylineDraft.cancel();
      }
    }
  }

  List<PageSlot> _currentSpreadSlots() => <PageSlot>[
    ?_camera.leftSlot,
    ?_camera.rightSlot,
  ];

  @override
  Widget build(BuildContext context) {
    _lastDevicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final toolState = ref.watch(editorToolProvider);
    _camera.isZoomLocked = toolState.lockZoom;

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
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;

    return ExcludeSemantics(
      child: ListenableBuilder(
        listenable: _notebook,
        builder: (context, _) {
          final pages = _notebook.pages;
          if (pages.isEmpty) {
            _camera.leftSlot = null;
            _camera.rightSlot = null;
            return Container(color: Theme.of(context).scaffoldBackgroundColor);
          }

          final activeIndex = _notebook.currentPageIndex.clamp(
            0,
            pages.length - 1,
          );
          final pair = PageSpreadLayout.pairForPage(activeIndex, pages.length);
          final spreadIndex = PageSpreadLayout.spreadIndexForPage(
            activeIndex,
            pages.length,
          );

          final leftPage = pages[pair.leftPageIndex];
          final rightPage = pair.rightPageIndex != null
              ? pages[pair.rightPageIndex!]
              : null;

          final leftW = leftPage.visualWidth;
          final leftH = leftPage.visualHeight;
          final rightW = rightPage?.visualWidth ?? 0.0;
          final rightH = rightPage?.visualHeight ?? 0.0;
          final spreadHeight = math.max(1.0, math.max(leftH, rightH));
          final spreadWidth = math.max(
            1.0,
            rightPage == null
                ? leftW
                : leftW + TwoPageSpreadCamera.spineWidth + rightW,
          );
          _camera.spreadSize = Size(spreadWidth, spreadHeight);

          final leftRect = Rect.fromLTWH(
            0.0,
            (spreadHeight - leftH) * 0.5,
            leftW,
            leftH,
          );
          final rightRect = rightPage == null
              ? null
              : Rect.fromLTWH(
                  leftW + TwoPageSpreadCamera.spineWidth,
                  (spreadHeight - rightH) * 0.5,
                  rightW,
                  rightH,
                );
          final spineRect = rightPage == null
              ? null
              : Rect.fromLTWH(
                  leftW,
                  0.0,
                  TwoPageSpreadCamera.spineWidth,
                  spreadHeight,
                );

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
          _camera.leftSlot = leftSlot;
          _camera.rightSlot = rightSlot;
          _crossPageLasso.syncBindings(
            notebook: _notebook,
            slotsProvider: _currentSpreadSlots,
            pages: <EditorPageSession>[leftPage, ?rightPage],
            enabled: !_notebook.isWhiteboard,
          );

          return LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              _camera.viewportSize = size;

              if (!_initializedViewport && size.width > 0 && size.height > 0) {
                _initializedViewport = true;
                _lastSpreadIndex = spreadIndex;
                _camera.applyInitialFit();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  _camera.syncZoomNotifier();
                  _scheduleVisiblePagesZoomUpdate();
                });
              } else if (_initializedViewport &&
                  spreadIndex != _lastSpreadIndex) {
                _lastSpreadIndex = spreadIndex;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  _inputRouter.clearHoverCursor();
                  _camera.fitSpreadToViewport(ignoreLock: false);
                });
              }

              final spreadContent = Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: spreadWidth,
                  height: spreadHeight,
                  child: UnboundedObjectsStack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fromRect(
                        rect: leftRect,
                        child: SpreadPageCard(
                          notebook: _notebook,
                          slot: leftSlot,
                          isLeft: true,
                          isActive: activeIndex == pair.leftPageIndex,
                          objectsInteractive: objectsInteractive,
                          activeToolMode: toolState.activeMode,
                          readOnlyMode: toolState.readOnlyMode,
                          pdfReadingFilter: toolState.pdfReadingFilter,
                          zoomNotifier: widget.zoomNotifier,
                          devicePixelRatio: _lastDevicePixelRatio,
                          isViewportInteracting: () =>
                              _camera.isInteracting.value,
                          resolveImageFile: widget.resolveImageFile,
                          selectedObjectId: widget.selectedObjectId,
                          onClaimPointer: _inputRouter.claimObjectPointer,
                          onSelectObject: widget.onSelectObject,
                          onEditEquation: widget.onEditEquation,
                          onFollowInternalLink: widget.onFollowInternalLink,
                          onEditInternalLink: widget.onEditInternalLink,
                          onSaveObjectAsElement: widget.onSaveObjectAsElement,
                          onInsertInternalLink: widget.onInsertInternalLink,
                          activeTextBindingNotifier: _activeTextBinding,
                          showTextFloatingToolbar: false,
                          activePageOverlayBuilder:
                              widget.activePageOverlayBuilder,
                        ),
                      ),
                      if (spineRect != null)
                        SpreadSpineDivider(
                          rect: spineRect,
                          isDarkTheme: isDarkTheme,
                        ),
                      if (rightSlot != null && rightRect != null)
                        Positioned.fromRect(
                          rect: rightRect,
                          child: SpreadPageCard(
                            notebook: _notebook,
                            slot: rightSlot,
                            isLeft: false,
                            isActive: activeIndex == pair.rightPageIndex,
                            objectsInteractive: objectsInteractive,
                            activeToolMode: toolState.activeMode,
                            readOnlyMode: toolState.readOnlyMode,
                            pdfReadingFilter: toolState.pdfReadingFilter,
                            zoomNotifier: widget.zoomNotifier,
                            devicePixelRatio: _lastDevicePixelRatio,
                            isViewportInteracting: () =>
                                _camera.isInteracting.value,
                            resolveImageFile: widget.resolveImageFile,
                            selectedObjectId: widget.selectedObjectId,
                            onClaimPointer: _inputRouter.claimObjectPointer,
                            onSelectObject: widget.onSelectObject,
                            onEditEquation: widget.onEditEquation,
                            onFollowInternalLink: widget.onFollowInternalLink,
                            onEditInternalLink: widget.onEditInternalLink,
                            onSaveObjectAsElement: widget.onSaveObjectAsElement,
                            onInsertInternalLink: widget.onInsertInternalLink,
                            activeTextBindingNotifier: _activeTextBinding,
                            showTextFloatingToolbar: false,
                            activePageOverlayBuilder:
                                widget.activePageOverlayBuilder,
                          ),
                        ),
                    ],
                  ),
                ),
              );

              final spreadSurface = ValueListenableBuilder<bool>(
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
                  onPointerDown: _inputRouter.handlePointerDown,
                  onPointerMove: _inputRouter.handlePointerMove,
                  onPointerUp: _inputRouter.handlePointerUp,
                  onPointerCancel: _inputRouter.handlePointerCancel,
                  onPointerSignal: _inputRouter.handlePointerSignal,
                  child: Container(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ValueListenableBuilder<Matrix4>(
                            valueListenable: _camera.transformNotifier,
                            child: spreadContent,
                            builder: (context, matrix, child) => Transform(
                              transform: matrix,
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
                                    key: const Key(
                                      'spread_cross_page_lasso_overlay',
                                    ),
                                    size: size,
                                    painter: CrossPageLassoOverlayPainter(
                                      dragStateListenable:
                                          _crossPageLasso.dragState,
                                      transformListenable:
                                          _camera.transformNotifier,
                                      transformProvider: () =>
                                          _camera.transformNotifier.value,
                                      slotsProvider: _currentSpreadSlots,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          ToolHoverCursorOverlay(
                            key: const Key('spread_tool_hover_cursor'),
                            cursorListenable: _inputRouter.toolHoverListenable,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );

              PageSlot? textSlot;
              final selId = widget.selectedObjectId;
              if (selId != null) {
                if (leftSlot.page.objectById(selId) is TextPageObject) {
                  textSlot = leftSlot;
                } else if (rightSlot != null &&
                    rightSlot.page.objectById(selId) is TextPageObject) {
                  textSlot = rightSlot;
                }
              }

              return Stack(
                fit: StackFit.expand,
                children: [
                  spreadSurface,
                  if (textSlot != null && selId != null)
                    CanvasTextToolbarOverlay(
                      page: textSlot.page,
                      selectedObjectId: selId,
                      readOnlyMode: toolState.readOnlyMode,
                      viewportSize: size,
                      transformListenable: _camera.transformNotifier,
                      pageRectToViewport: (r) =>
                          ViewportGeometry.pageRectToViewport(
                            Rect2D(r.left, r.top, r.right, r.bottom),
                            textSlot!,
                            panOffset: _camera.panOffset,
                            scale: _camera.scale,
                          ),
                      activeBindingListenable: _activeTextBinding,
                      onSelectObject: (id) => widget.onSelectObject?.call(id),
                      onClaimPointer: (pointerId) =>
                          _inputRouter.claimObjectPointer(
                            pointerId,
                            pageIndex: textSlot!.index,
                          ),
                      onInsertInternalLink: widget.onInsertInternalLink,
                      onSaveObjectAsElement: widget.onSaveObjectAsElement,
                      onShowMessage: widget.onShowMessage,
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
