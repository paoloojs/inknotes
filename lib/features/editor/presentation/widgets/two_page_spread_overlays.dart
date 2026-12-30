// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport/viewport_geometry.dart';
import '../../state/viewport_controller.dart';
import 'canvas_hud_overlays.dart';
import 'page_objects/text/canvas_text_toolbar_overlay.dart';
import 'page_objects/text/rich_text_editing_controller.dart';
import 'two_page_spread_camera.dart';
import 'two_page_spread_input_router.dart';

/// Screen-space floating HUD overlays for [TwoPageSpreadView]:
/// - [CanvasLassoToolbarOverlay] for any active lasso selection on the spread,
/// - [CanvasTextToolbarOverlay] for a selected [TextPageObject], and
/// - [PolylineDraftPillOverlay] for an active multi-vertex polyline draft.
class TwoPageSpreadHudOverlays extends StatelessWidget {
  const TwoPageSpreadHudOverlays({
    super.key,
    required this.notebook,
    required this.camera,
    required this.inputRouter,
    required this.leftSlot,
    required this.rightSlot,
    required this.activePageIndex,
    required this.viewportSize,
    required this.readOnlyMode,
    required this.selectedObjectId,
    required this.activeTextBinding,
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
  });

  final NotebookEditorController notebook;
  final TwoPageSpreadCamera camera;
  final TwoPageSpreadInputRouter inputRouter;
  final PageSlot leftSlot;
  final PageSlot? rightSlot;
  final int activePageIndex;
  final Size viewportSize;
  final bool readOnlyMode;
  final String? selectedObjectId;
  final ActiveTextEditingRegistry activeTextBinding;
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

  @override
  Widget build(BuildContext context) {
    final visibleSlots = <PageSlot>[leftSlot, ?rightSlot];

    PageSlot? textSlot;
    final selId = selectedObjectId;
    if (selId != null) {
      for (final slot in visibleSlots) {
        if (slot.page.objectById(selId) is TextPageObject) {
          textSlot = slot;
          break;
        }
      }
    }

    final polylineListenables = <Listenable>[
      for (final slot in visibleSlots)
        slot.page.canvasController.polylineDraft.activeListenable,
    ];

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Floating Lasso toolbar for whichever visible spread page holds
        //    an active selection.
        for (final slot in visibleSlots)
          CanvasLassoToolbarOverlay(
            notebook: notebook,
            transformListenable: camera.transformNotifier,
            pageRectToViewport: (r) => ViewportGeometry.pageRectToViewport(
              r,
              slot,
              panOffset: camera.panOffset,
              scale: camera.scale,
            ),
            readScale: () => camera.scale,
            activeSlot: slot,
            activePage: slot.page,
            viewportSize: viewportSize,
            onLassoScreenshot: onLassoScreenshot,
            onLassoCopied: onLassoCopied,
            onLassoCut: onLassoCut,
            onLassoSaveToElements: onLassoSaveToElements,
            onEditEquation: onEditEquation,
            onFollowInternalLink: onFollowInternalLink,
            onEditInternalLink: onEditInternalLink,
          ),

        // 2. Floating rich-text formatting bar when a TextPageObject is selected.
        if (textSlot != null && selId != null)
          CanvasTextToolbarOverlay(
            page: textSlot.page,
            selectedObjectId: selId,
            readOnlyMode: readOnlyMode,
            viewportSize: viewportSize,
            transformListenable: camera.transformNotifier,
            pageRectToViewport: (r) => ViewportGeometry.pageRectToViewport(
              Rect2D(r.left, r.top, r.right, r.bottom),
              textSlot!,
              panOffset: camera.panOffset,
              scale: camera.scale,
            ),
            activeBindingListenable: activeTextBinding,
            onSelectObject: (id) => onSelectObject?.call(id),
            onClaimPointer: (pointerId) => inputRouter.claimObjectPointer(
              pointerId,
              pageIndex: textSlot!.index,
            ),
            onInsertInternalLink: onInsertInternalLink,
            onSaveObjectAsElement: onSaveObjectAsElement,
            onShowMessage: onShowMessage,
          ),

        // 3. Interactive Polyline draft floating action pill.
        ListenableBuilder(
          listenable: Listenable.merge(polylineListenables),
          builder: (context, _) {
            EditorPageSession? draftPage;
            for (final slot in visibleSlots) {
              if (slot.page.canvasController.polylineDraft.isActive) {
                draftPage = slot.page;
                break;
              }
            }
            if (draftPage == null) return const SizedBox.shrink();
            final page = draftPage;
            final draft = page.canvasController.polylineDraft;
            return ValueListenableBuilder<int>(
              valueListenable: draft.vertexCountListenable,
              builder: (context, count, _) => PolylineDraftPillOverlay(
                vertexCount: count,
                onUndoVertex: draft.undoLastVertex,
                onCloseLoop: () {
                  inputRouter.ensureShapeCallbackBound(page);
                  draft.confirm(forceClosed: true);
                },
                onConfirm: () {
                  inputRouter.ensureShapeCallbackBound(page);
                  draft.confirm();
                },
                onCancel: draft.cancel,
              ),
            );
          },
        ),
      ],
    );
  }
}
