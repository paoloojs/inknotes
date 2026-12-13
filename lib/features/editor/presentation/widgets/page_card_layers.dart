import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../rendering/space_cut_overlay_painter.dart';
import 'geometry_tool_overlay.dart';
import 'page_objects_layer.dart';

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
    required this.zoomNotifier,
    required this.devicePixelRatio,
    required this.isViewportInteracting,
    required this.objectsInteractive,
    required this.readOnlyMode,
    required this.pdfReadingFilter,
    required this.resolveImageFile,
    required this.onClaimPointer,
    this.pdfKeyPrefix = 'pdf_',
    this.selectedObjectId,
    this.onActivatePage,
    this.onSelectObject,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.activeOverlay,
  });

  final EditorPageSession page;
  final ValueNotifier<double> zoomNotifier;
  final double devicePixelRatio;
  final bool Function() isViewportInteracting;
  final bool objectsInteractive;
  final bool readOnlyMode;
  final PdfReadingFilter pdfReadingFilter;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ValueChanged<int> onClaimPointer;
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
  final Widget? activeOverlay;

  @override
  Widget build(BuildContext context) {
    final pageSize = Size(page.width, page.height);

    return ClipRect(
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
                    isDarkBackground: page.isDarkBackground,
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
                    zoomListenable: zoomNotifier,
                    isViewportInteracting: isViewportInteracting,
                    devicePixelRatio: devicePixelRatio,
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
                  selectedObjectId: selectedObjectId,
                  interactive: objectsInteractive,
                  renderImageRasters: false,
                  zoomListenable: zoomNotifier,
                  resolveImageFile: resolveImageFile,
                  onClaimPointer: onClaimPointer,
                  onSelectObject: (id) {
                    onActivatePage?.call();
                    onSelectObject?.call(id);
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
                      zoomListenable: zoomNotifier,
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
                    zoomListenable: zoomNotifier,
                    onClaimPointer: onClaimPointer,
                  );
                },
              ),

              // Optional Layer 3d: Active-page overlay hook (e.g. Zoombox frame)
              ?activeOverlay,
            ],
          ),
        ),
      ),
    );
  }
}
