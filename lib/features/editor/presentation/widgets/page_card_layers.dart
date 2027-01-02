// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../rendering/space_cut_overlay_painter.dart';
import '../../state/canvas_host.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/lasso_selection_controller.dart';
import '../../state/viewport_controller.dart';
import 'geometry_tool_overlay.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'page_objects/text/rich_text_editing_controller.dart';
import 'page_objects_layer.dart';
import 'page_semantics_overlay.dart';

export 'cross_page_lasso_overlay_painter.dart'
    show CrossPageLassoOverlayPainter;

/// Resolves the mouse cursor for an editor canvas surface given the active tool
/// and desktop mouse-pan state.
MouseCursor editorCanvasCursorFor(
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
    EditorActiveMode.internalLink => SystemMouseCursors.click,
    EditorActiveMode.shape => SystemMouseCursors.precise,
    EditorActiveMode.insertSpace => SystemMouseCursors.resizeUpDown,
    EditorActiveMode.laser => SystemMouseCursors.precise,
    _ => SystemMouseCursors.precise,
  };
}

/// Shared multi-layer paginated page stack used by both [PageCanvasView] and
/// [TwoPageSpreadView].
///
/// Preserves strict `RepaintBoundary` layer isolation:
/// - 1a: PDF page background (`pdfrx`) + screen-only reading filter
/// - 1b: Pure-vector paper & template guides
/// - 1c: `ImagePageObject` rasters rendered **beneath** ink
/// - 2a: Cached committed highlighters
/// - 2a-live: Active highlighter gliding **beneath** committed pen strokes
/// - 2b: Cached committed pen & pencil strokes
/// - 2.5: Interactive persisted page objects (shapes, text, sticky notes, handles)
/// - 3: 120Hz active pen / shape / eraser / lasso overlay
/// - 3a: Live SpaceCut drag preview
/// - 3b: Fading Laser Pointer trail
/// - 3c: Conditional Virtual Geometry Tools overlay (zero idle overhead)
/// - 3d: Optional active-page overlay (e.g. `ZoomboxOverlay`)
class PageCardLayers extends StatelessWidget {
  const PageCardLayers({
    super.key,
    required this.page,
    this.pageIndex = 0,
    this.totalPages = 1,
    this.pdfOutlineTitle,
    required this.zoomNotifier,
    required this.devicePixelRatio,
    required this.isViewportInteracting,
    required this.objectsInteractive,
    required this.readOnlyMode,
    required this.pdfReadingFilter,
    required this.resolveImageFile,
    required this.onClaimPointer,
    this.activeToolMode,
    this.pdfKeyPrefix = 'pdf_',
    this.selectedObjectId,
    this.onActivatePage,
    this.onSelectObject,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.activeTextBindingNotifier,
    this.showTextFloatingToolbar = true,
    this.activeOverlay,
  });

  final EditorPageSession page;
  final int pageIndex;
  final int totalPages;
  final String? pdfOutlineTitle;
  final ValueNotifier<double> zoomNotifier;
  final double devicePixelRatio;
  final bool Function() isViewportInteracting;
  final bool objectsInteractive;
  final bool readOnlyMode;
  final PdfReadingFilter pdfReadingFilter;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ValueChanged<int> onClaimPointer;
  final EditorActiveMode? activeToolMode;
  final String pdfKeyPrefix;
  final String? selectedObjectId;
  final VoidCallback? onActivatePage;
  final ValueChanged<String?>? onSelectObject;
  final void Function(EditorPageSession page, EquationPageObject eq)?
  onEditEquation;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final void Function(EditorPageSession page, InternalLinkPageObject link)?
  onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final VoidCallback? onInsertInternalLink;
  final ActiveTextEditingRegistry? activeTextBindingNotifier;
  final bool showTextFloatingToolbar;
  final Widget? activeOverlay;

  @override
  Widget build(BuildContext context) {
    final pageSize = Size(page.width, page.height);
    final quarterTurns = page.rotationQuarterTurns % 4;
    final effectiveDarkSurface =
        page.isDarkBackground ||
        (page.hasPdf && pdfReadingFilter == PdfReadingFilter.night);

    final Widget pageStack = UnboundedObjectsStack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        // Clipped page surface (Layers 1a–2b: PDF, paper, rasters, committed ink)
        Positioned.fill(
          child: ExcludeSemantics(
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Layer 1a: PDF page background (pdfrx) + screen-only reading filter
                  if (page.hasPdf)
                    RepaintBoundary(
                      child: PdfPageLayer(
                        key: ValueKey('$pdfKeyPrefix${page.id}'),
                        document: page.pdfDocument!,
                        pageNumber: page.pdfPageNumber!,
                        pageWidth: page.width,
                        pageHeight: page.height,
                        zoomNotifier: zoomNotifier,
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
                      resolveImageFile: resolveImageFile,
                    ),
                  ),

                  // Layer 2a: Cached committed highlighters (GPU raster cache +
                  // instant vector fallback)
                  RepaintBoundary(
                    child: CustomPaint(
                      size: pageSize,
                      painter: CommittedInkPainter(
                        controller: page.canvasController,
                        isDarkBackground: effectiveDarkSurface,
                        layer: CommittedInkLayer.highlightersOnly,
                        zoomListenable: zoomNotifier,
                        isViewportInteracting: isViewportInteracting,
                        devicePixelRatio: devicePixelRatio,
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
                          isDarkBackground: effectiveDarkSurface,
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
                        isDarkBackground: effectiveDarkSurface,
                        layer: CommittedInkLayer.pensOnly,
                        zoomListenable: zoomNotifier,
                        isViewportInteracting: isViewportInteracting,
                        devicePixelRatio: devicePixelRatio,
                        useRasterCache: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Layer 2.4: Targeted page & object Semantics overlay (zero hot-path
        // rebuilds). Placed BEFORE PageObjectsLayer so live TextField editing
        // and selection toolbars in Layer 2.5 are never semantically occluded.
        Positioned.fill(
          child: PageSemanticsOverlay(
            page: page,
            pageIndex: pageIndex,
            totalPages: totalPages,
            pdfOutlineTitle: pdfOutlineTitle,
            objectsInteractive: objectsInteractive,
            selectedObjectId: selectedObjectId,
            activeTextBindingNotifier: activeTextBindingNotifier,
            onFollowInternalLink: onFollowInternalLink,
            onToggleTape: (tape) => page.toggleStudyTapeRevealed(tape.id),
          ),
        ),

        // Layer 2.5: Persisted page objects (shapes, text boxes,
        // sticky notes, handles, and mini-toolbars) inside UnboundedHitTestBox
        // so handles/toolbars protruding outside object or page bounds stay
        // 100% hittable while isolated in a RepaintBoundary.
        Positioned.fill(
          child: UnboundedHitTestBox(
            isRepaintBoundary: true,
            child: PageObjectsLayer(
              page: page,
              selectedObjectId: selectedObjectId,
              interactive: objectsInteractive,
              activeToolMode: activeToolMode,
              renderImageRasters: false,
              zoomListenable: zoomNotifier,
              resolveImageFile: resolveImageFile,
              onClaimPointer: onClaimPointer,
              onSelectObject: (id) {
                onActivatePage?.call();
                onSelectObject?.call(id);
              },
              onUpdateObject: (updated) => page.updateObjectUndoable(updated),
              onLiveUpdateObject: (updated) => page.updateObject(updated),
              onCommitObjectTransform: (before, after) =>
                  page.commitObjectUpdateUndoable(before: before, after: after),
              onTextChanged: (updated) => page.updateObjectUndoable(
                updated,
                coalesceKey: 'text_${updated.id}',
              ),
              onDeleteObject: (id) {
                page.removeObjectUndoable(id);
                if (selectedObjectId == id) {
                  onSelectObject?.call(null);
                }
              },
              onDuplicateObject: (dup) {
                page.addObjectUndoable(dup);
                onSelectObject?.call(dup.id);
              },
              onEditEquation: onEditEquation == null
                  ? null
                  : (eq) => onEditEquation!(page, eq),
              onFollowInternalLink: onFollowInternalLink,
              onEditInternalLink: onEditInternalLink == null
                  ? null
                  : (link) => onEditInternalLink!(page, link),
              onSaveObjectAsElement: onSaveObjectAsElement,
              onInsertInternalLink: onInsertInternalLink,
              activeTextBindingNotifier: activeTextBindingNotifier,
              showTextFloatingToolbar: showTextFloatingToolbar,
              onToggleTape: (tape) => page.toggleStudyTapeRevealed(tape.id),
            ),
          ),
        ),

        // Clipped Layer 3–3b: active ink/shape/lasso, SpaceCut, and Laser trail
        Positioned.fill(
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildActiveOverlayLayer(
                      pageSize,
                      isDarkBackground: effectiveDarkSurface,
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        size: pageSize,
                        painter: SpaceCutOverlayPainter(
                          controller: page.canvasController,
                          isDarkBackground: effectiveDarkSurface,
                          zoomListenable: zoomNotifier,
                          formatDeltaLabel:
                              AppLocalizations.of(context)
                                  ?.spaceCutDeltaLabel ??
                              (delta) => '$delta pt',
                        ),
                      ),
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        size: pageSize,
                        painter: LaserOverlayPainter(
                          controller: page.canvasController,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Layer 3c: Interactive Virtual Geometry Tools
        ValueListenableBuilder<bool>(
          valueListenable: page.canvasController.geometryTool.visibleListenable,
          builder: (context, isGeometryVisible, _) {
            if (!isGeometryVisible) return const SizedBox.shrink();
            return GeometryToolOverlay(
              controller: page.canvasController.geometryTool,
              pageWidth: page.width,
              pageHeight: page.height,
              isDarkBackground: effectiveDarkSurface,
              interactive: !readOnlyMode,
              zoomListenable: zoomNotifier,
              onClaimPointer: onClaimPointer,
            );
          },
        ),

        // Optional Layer 3d: Active-page overlay hook (e.g. Zoombox frame)
        ?activeOverlay,
      ],
    );

    final sized = UnboundedHitTestBox(
      child: SizedBox(
        width: pageSize.width,
        height: pageSize.height,
        child: pageStack,
      ),
    );

    return quarterTurns == 0
        ? sized
        : RotatedBox(quarterTurns: quarterTurns, child: sized);
  }

  Widget _buildActiveOverlayLayer(
    Size pageSize, {
    required bool isDarkBackground,
  }) {
    final activeOverlayChild = RepaintBoundary(
      child: IgnorePointer(
        child: CustomPaint(
          size: pageSize,
          painter: ActiveOverlayPainter(
            controller: page.canvasController,
            isDarkBackground: isDarkBackground,
            includeHighlighter: false,
          ),
        ),
      ),
    );

    final overlayActiveListenable =
        CrossPageLassoRegistry.overlayActiveListenableFor(
          page.canvasController,
        );
    if (overlayActiveListenable == null) {
      return activeOverlayChild;
    }

    return ValueListenableBuilder<bool>(
      valueListenable: overlayActiveListenable,
      child: activeOverlayChild,
      builder: (context, isCrossPageDragActive, child) {
        final suppressed =
            isCrossPageDragActive &&
            CrossPageLassoRegistry.isOverlayPainting(page.canvasController);
        return Visibility(
          visible: !suppressed,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: child!,
        );
      },
    );
  }
}

/// Coordinates cross-page Lasso drag preview state (`ValueNotifier`-driven,
/// zero `setState`) and drop-target resolution for multi-page canvas views
/// (`PageCanvasView` and `TwoPageSpreadView`).
final class CrossPageLassoOverlayController {
  final ValueNotifier<CrossPageLassoDragState?> dragState =
      ValueNotifier<CrossPageLassoDragState?>(null);
  final ValueNotifier<bool> isActive = ValueNotifier<bool>(false);

  final Set<CanvasHost> _boundHosts = <CanvasHost>{};
  bool _disposed = false;

  static Rect2D _rectToRect2D(Rect r) =>
      Rect2D(r.left, r.top, r.right, r.bottom);

  static Transform2D _slotPageToWorld(PageSlot slot) =>
      CrossPageLassoGeometry.pageToWorldTransform(
        slotRect: _rectToRect2D(slot.rect),
        pageWidth: slot.page.width,
        pageHeight: slot.page.height,
        rotationQuarterTurns: slot.page.rotationQuarterTurns,
      );

  static Transform2D _slotWorldToPage(PageSlot slot) =>
      CrossPageLassoGeometry.worldToPageTransform(
        slotRect: _rectToRect2D(slot.rect),
        pageWidth: slot.page.width,
        pageHeight: slot.page.height,
        rotationQuarterTurns: slot.page.rotationQuarterTurns,
      );

  static PageSlot? _findSlotForHost(List<PageSlot> slots, CanvasHost host) {
    for (final slot in slots) {
      if (identical(slot.page.canvasController, host)) return slot;
    }
    return null;
  }

  static PageSlot? _findSlotByIndex(List<PageSlot> slots, int index) {
    for (final slot in slots) {
      if (slot.index == index) return slot;
    }
    return null;
  }

  /// Registers cross-page Lasso bindings for all pages in [notebook] (or the
  /// specified [pages] subset). Safe to call repeatedly whenever page list or
  /// layout mode changes.
  void syncBindings({
    required NotebookEditorController notebook,
    required List<PageSlot> Function() slotsProvider,
    Iterable<EditorPageSession>? pages,
    bool enabled = true,
  }) {
    if (_disposed) return;
    final targetPages = pages ?? notebook.pages;
    final nextHosts = <CanvasHost>{};

    for (final page in targetPages) {
      final host = page.canvasController;
      nextHosts.add(host);
      final overlayEnabled = enabled && !page.isWhiteboard;
      CrossPageLassoRegistry.bind(
        host,
        CrossPageLassoHostBinding(
          owner: this,
          isWhiteboard: page.isWhiteboard,
          isOverlayActive: overlayEnabled,
          overlayActiveListenable: overlayEnabled ? isActive : null,
          onDragStateChanged: overlayEnabled
              ? (state) => _handleDragStateChanged(state, slotsProvider)
              : null,
          onResolveDropTransfer: overlayEnabled
              ? ({
                  required Rect2D initialBounds,
                  required Vec2 dragDelta,
                  required List<Stroke> originalStrokes,
                  required List<PageObject> originalObjects,
                }) => _resolveDropTransfer(
                  notebook: notebook,
                  sourceHost: host,
                  slotsProvider: slotsProvider,
                  initialBounds: initialBounds,
                  dragDelta: dragDelta,
                  originalStrokes: originalStrokes,
                  originalObjects: originalObjects,
                )
              : null,
        ),
      );
    }

    for (final oldHost in _boundHosts.difference(nextHosts)) {
      CrossPageLassoRegistry.unbind(oldHost, owner: this);
    }
    _boundHosts
      ..clear()
      ..addAll(nextHosts);
  }

  void _handleDragStateChanged(
    CrossPageLassoDragState? state,
    List<PageSlot> Function() slotsProvider,
  ) {
    if (_disposed) return;
    if (state == null) {
      if (dragState.value != null) {
        dragState.value = null;
      }
      if (isActive.value) {
        isActive.value = false;
      }
      return;
    }

    int? hoveredTarget;
    final slots = slotsProvider();
    final sourceSlot = _findSlotForHost(slots, state.sourceHost);
    if (sourceSlot != null && !state.selectionBounds.isEmpty) {
      final draggedWorldBounds = CrossPageLassoGeometry.transformRectBounds(
        pageRect: state.selectionBounds,
        transform: state.liveTransform.compose(_slotPageToWorld(sourceSlot)),
      );
      final resolvedIdx = CrossPageLassoGeometry.resolveTargetSlotIndex(
        sourceIndex: sourceSlot.index,
        draggedWorldBounds: draggedWorldBounds,
        candidates: <({int index, Rect2D rect})>[
          for (final s in slots) (index: s.index, rect: _rectToRect2D(s.rect)),
        ],
      );
      if (resolvedIdx != null && resolvedIdx != sourceSlot.index) {
        hoveredTarget = resolvedIdx;
      }
    }

    dragState.value = state.copyWith(
      hoveredTargetPageIndex: hoveredTarget,
      clearHoveredTarget: hoveredTarget == null,
    );
    if (!isActive.value) {
      isActive.value = true;
    }
  }

  bool _resolveDropTransfer({
    required NotebookEditorController notebook,
    required CanvasHost sourceHost,
    required List<PageSlot> Function() slotsProvider,
    required Rect2D initialBounds,
    required Vec2 dragDelta,
    required List<Stroke> originalStrokes,
    required List<PageObject> originalObjects,
  }) {
    if (_disposed || initialBounds.isEmpty) return false;
    final slots = slotsProvider();
    final sourceSlot = _findSlotForHost(slots, sourceHost);
    if (sourceSlot == null) return false;

    final liveTranslation = Transform2D.translation(dragDelta.x, dragDelta.y);
    final sourceToWorld = _slotPageToWorld(sourceSlot);
    final draggedWorldBounds = CrossPageLassoGeometry.transformRectBounds(
      pageRect: initialBounds,
      transform: liveTranslation.compose(sourceToWorld),
    );

    final targetIndex = CrossPageLassoGeometry.resolveTargetSlotIndex(
      sourceIndex: sourceSlot.index,
      draggedWorldBounds: draggedWorldBounds,
      candidates: <({int index, Rect2D rect})>[
        for (final s in slots) (index: s.index, rect: _rectToRect2D(s.rect)),
      ],
    );
    if (targetIndex == null || targetIndex == sourceSlot.index) {
      return false;
    }

    final targetSlot = _findSlotByIndex(slots, targetIndex);
    if (targetSlot == null) return false;

    final sourceToTarget = liveTranslation
        .compose(sourceToWorld)
        .compose(_slotWorldToPage(targetSlot));

    return notebook.transferLassoSelectionAcrossPages(
      sourcePageIndex: sourceSlot.index,
      targetPageIndex: targetSlot.index,
      sourceToTargetTransform: sourceToTarget,
      originalStrokesOverride: originalStrokes,
      originalObjectsOverride: originalObjects,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final host in _boundHosts) {
      CrossPageLassoRegistry.unbind(host, owner: this);
    }
    _boundHosts.clear();
    dragState.dispose();
    isActive.dispose();
  }
}
