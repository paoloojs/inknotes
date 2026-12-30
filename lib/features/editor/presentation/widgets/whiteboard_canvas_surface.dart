// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_router.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/space_cut_overlay_painter.dart';
import '../../rendering/whiteboard_background_painter.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import 'geometry_tool_overlay.dart';
import 'page_objects/text/rich_text_editing_controller.dart';
import 'page_objects_layer.dart';
import 'page_semantics_overlay.dart';

/// Infinite procedural vector whiteboard canvas surface with unbounded world
/// coordinate hit-testing and strict `RepaintBoundary` layer isolation.
///
/// Drives all pan/zoom transforms purely through [ViewportController] without
/// triggering widget `setState()`.
class WhiteboardCanvasSurface extends StatelessWidget {
  const WhiteboardCanvasSurface({
    super.key,
    required this.notebook,
    required this.viewport,
    required this.inputRouter,
    required this.zoomNotifier,
    required this.activeSlot,
    required this.activePage,
    required this.objectsInteractive,
    required this.readOnlyMode,
    required this.resolveImageFile,
    this.pdfOutlineTitle,
    this.activeToolMode,
    this.selectedObjectId,
    this.onSelectObject,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.activeTextBindingNotifier,
    this.showTextFloatingToolbar = true,
  });

  final NotebookEditorController notebook;
  final ViewportController viewport;
  final InputRouter inputRouter;
  final ValueNotifier<double> zoomNotifier;
  final PageSlot activeSlot;
  final EditorPageSession activePage;
  final bool objectsInteractive;
  final bool readOnlyMode;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final String? pdfOutlineTitle;
  final EditorActiveMode? activeToolMode;
  final String? selectedObjectId;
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

  @override
  Widget build(BuildContext context) {
    if (!activePage.isHydrated) {
      unawaited(notebook.ensurePageLoaded(activeSlot.index));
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
          // Layers 1–2b: Purely visual high-frequency ink, rasters & grid.
          Positioned.fill(
            child: ExcludeSemantics(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: WhiteboardBackgroundPainter(
                        viewport: viewport,
                        style: activePage.style,
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: ListenableBuilder(
                        listenable: viewport,
                        child: PageImageRasterLayer(
                          page: activePage,
                          resolveImageFile: resolveImageFile,
                        ),
                        builder: (context, child) => Transform(
                          transform: viewport.transformMatrix,
                          alignment: Alignment.topLeft,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: ViewportTransformPainter(
                          viewport: viewport,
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
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: ViewportTransformPainter(
                          viewport: viewport,
                          child: ActiveHighlighterPainter(
                            controller: cc,
                            isDarkBackground: activePage.isDarkBackground,
                            unbounded: true,
                          ),
                          childRepaint: cc.activeLayerListenable,
                        ),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: ViewportTransformPainter(
                          viewport: viewport,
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
                ],
              ),
            ),
          ),

          // Layer 2.5 & 3c: Interactive page objects + virtual geometry tools
          // under a single viewport Transform inside _UnboundedHitTestBox so
          // objects at negative or distant positive coordinates render and
          // receive taps/drags cleanly.
          Positioned.fill(
            child: ListenableBuilder(
              listenable: viewport,
              child: _UnboundedHitTestBox(
                child: _UnboundedStack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      child: PageSemanticsOverlay(
                        page: activePage,
                        pageIndex: activeSlot.index,
                        totalPages: notebook.pageCount,
                        pdfOutlineTitle: pdfOutlineTitle,
                        objectsInteractive: objectsInteractive,
                        selectedObjectId: selectedObjectId,
                        activeTextBindingNotifier: activeTextBindingNotifier,
                        onFollowInternalLink: onFollowInternalLink,
                        onToggleTape: (tape) =>
                            activePage.toggleStudyTapeRevealed(tape.id),
                      ),
                    ),
                    _UnboundedHitTestBox(
                      isRepaintBoundary: true,
                      child: PageObjectsLayer(
                        page: activePage,
                        selectedObjectId: selectedObjectId,
                        interactive: objectsInteractive,
                        activeToolMode: activeToolMode,
                        renderImageRasters: false,
                        zoomListenable: zoomNotifier,
                        resolveImageFile: resolveImageFile,
                        onClaimPointer: (pointerId) =>
                            inputRouter.claimObjectPointer(
                              pointerId,
                              pageIndex: activeSlot.index,
                            ),
                        onSelectObject: (id) => onSelectObject?.call(id),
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
                          if (selectedObjectId == id) {
                            onSelectObject?.call(null);
                          }
                        },
                        onDuplicateObject: (dup) {
                          activePage.addObjectUndoable(dup);
                          onSelectObject?.call(dup.id);
                        },
                        onEditEquation: onEditEquation == null
                            ? null
                            : (eq) => onEditEquation!(activePage, eq),
                        onFollowInternalLink: onFollowInternalLink,
                        onEditInternalLink: onEditInternalLink == null
                            ? null
                            : (link) => onEditInternalLink!(activePage, link),
                        onSaveObjectAsElement: onSaveObjectAsElement,
                        onInsertInternalLink: onInsertInternalLink,
                        activeTextBindingNotifier: activeTextBindingNotifier,
                        showTextFloatingToolbar: showTextFloatingToolbar,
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
                          unbounded: true,
                          zoomListenable: zoomNotifier,
                          onClaimPointer: (pointerId) =>
                              inputRouter.claimObjectPointer(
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
                transform: viewport.transformMatrix,
                alignment: Alignment.topLeft,
                child: child,
              ),
            ),
          ),

          // Layers 3–3b: Purely visual active ink, SpaceCut, and Laser trail.
          Positioned.fill(
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: ViewportTransformPainter(
                          viewport: viewport,
                          child: ActiveOverlayPainter(
                            controller: cc,
                            isDarkBackground: activePage.isDarkBackground,
                            includeHighlighter: false,
                          ),
                          childRepaint: cc.activeLayerListenable,
                        ),
                      ),
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: ViewportTransformPainter(
                          viewport: viewport,
                          child: SpaceCutOverlayPainter(
                            controller: cc,
                            isDarkBackground: activePage.isDarkBackground,
                            readZoom: () => zoomNotifier.value,
                            readVisibleWorldRect: () =>
                                viewport.visibleWorldRect,
                            formatDeltaLabel:
                                AppLocalizations.of(context)
                                    ?.spaceCutDeltaLabel ??
                                (delta) => '$delta pt',
                          ),
                          childRepaint: cc.spaceCutPreview,
                        ),
                      ),
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: ViewportTransformPainter(
                          viewport: viewport,
                          child: LaserOverlayPainter(controller: cc),
                          childRepaint: cc.laserLayerListenable,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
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
  const _UnboundedStack({super.fit, super.clipBehavior, super.children});

  @override
  RenderStack createRenderObject(BuildContext context) => _RenderUnboundedStack(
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
