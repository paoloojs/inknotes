// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import 'lasso_floating_toolbar.dart';
import 'overlay_pill_tap_target.dart';

/// Screen-space clamped Advanced Lasso floating action toolbar overlay.
///
/// Outer listener watches `toolbarStateListenable` so panning/zooming with NO
/// active selection incurs zero widget rebuilds.
class CanvasLassoToolbarOverlay extends StatelessWidget {
  const CanvasLassoToolbarOverlay({
    super.key,
    required this.notebook,
    this.viewport,
    this.transformListenable,
    this.pageRectToViewport,
    this.readScale,
    required this.activeSlot,
    required this.activePage,
    required this.viewportSize,
    this.onLassoScreenshot,
    this.onLassoCopied,
    this.onLassoCut,
    this.onLassoSaveToElements,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
  }) : assert(
         viewport != null ||
             (transformListenable != null &&
                 pageRectToViewport != null &&
                 readScale != null),
         'Provide either viewport or (transformListenable, pageRectToViewport, readScale)',
       );

  final NotebookEditorController notebook;
  final ViewportController? viewport;
  final Listenable? transformListenable;
  final Rect Function(Rect2D pageRect)? pageRectToViewport;
  final double Function()? readScale;
  final PageSlot activeSlot;
  final EditorPageSession activePage;
  final Size viewportSize;
  final void Function(EditorPageSession page, Rect2D bounds)? onLassoScreenshot;
  final VoidCallback? onLassoCopied;
  final VoidCallback? onLassoCut;
  final ValueChanged<EditorPageSession>? onLassoSaveToElements;
  final void Function(EditorPageSession page, EquationPageObject eq)?
  onEditEquation;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final void Function(EditorPageSession page, InternalLinkPageObject link)?
  onEditInternalLink;

  @override
  Widget build(BuildContext context) {
    final cameraListenable = transformListenable ?? viewport!;
    Rect mapPageRect(Rect2D rect) =>
        pageRectToViewport?.call(rect) ??
        viewport!.pageRectToViewport(rect, activeSlot);
    double currentScale() => readScale?.call() ?? viewport!.scale;

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        activePage.canvasController.toolbarStateListenable,
        activePage.sidecarRevision,
      ]),
      builder: (context, _) {
        final cc = activePage.canvasController;
        final sel = cc.advancedLassoSelection;
        if (sel.isEmpty || cc.isLassoTransforming) {
          return const SizedBox.shrink();
        }
        final singleObj = sel.strokeIds.isEmpty && sel.objectIds.length == 1
            ? activePage.objectById(sel.objectIds.single)
            : null;
        return ListenableBuilder(
          listenable: cameraListenable,
          builder: (context, _) {
            final framePageRect = AdvancedLassoEngine.selectionFrameRect(
              sel.bounds,
            );
            final viewportRect = mapPageRect(framePageRect);
            final Rect? rotateHandleViewportRect = sel.hasUnlockedContent
                ? mapPageRect(
                    AdvancedLassoEngine.rotationHandlePageRect(
                      sel.bounds,
                      zoom: currentScale(),
                      orientedBox: sel.orientedBox,
                    ),
                  )
                : null;
            final maxBarW = math.max(
              120.0,
              viewportSize.width - 2 * LassoFloatingToolbar.edgeMargin,
            );
            final estBarW = math.min(
              singleObj != null
                  ? LassoFloatingToolbar.unifiedSingleObjectEstimatedWidth
                  : LassoFloatingToolbar.estimatedWidth,
              maxBarW,
            );
            final origin = LassoFloatingToolbar.computeClampedPosition(
              selectionViewportRect: viewportRect,
              viewportSize: viewportSize,
              avoidViewportRect: rotateHandleViewportRect,
              toolbarWidth: estBarW,
            );
            return Positioned(
              left: origin.dx,
              top: origin.dy,
              child: LassoFloatingToolbar(
                maxWidth: maxBarW,
                selection: sel,
                hasClipboard: notebook.hasLassoClipboard,
                singleSelectedObject: singleObj,
                onUpdateObject: singleObj == null
                    ? null
                    : (updated) {
                        activePage.updateObjectUndoable(updated);
                        cc.setLassoSelection(objectIds: <String>[updated.id]);
                      },
                onEditEquation:
                    singleObj is EquationPageObject && onEditEquation != null
                    ? () => onEditEquation!(activePage, singleObj)
                    : null,
                onFollowInternalLink:
                    singleObj is InternalLinkPageObject &&
                        onFollowInternalLink != null
                    ? () => onFollowInternalLink!(singleObj)
                    : null,
                onEditInternalLink:
                    singleObj is InternalLinkPageObject &&
                        onEditInternalLink != null
                    ? () => onEditInternalLink!(activePage, singleObj)
                    : null,
                onDuplicate: cc.duplicateLassoSelection,
                onRecolor: (argb, {colorFollowsTheme = false}) =>
                    cc.recolorLassoSelection(
                      argb,
                      colorFollowsTheme: colorFollowsTheme,
                    ),
                onToggleLock: cc.setLassoObjectsLocked,
                onScreenshot: () =>
                    onLassoScreenshot?.call(activePage, sel.bounds),
                onCut: () {
                  if (notebook.cutCurrentPageLasso()) {
                    onLassoCut?.call();
                  }
                },
                onCopy: () {
                  if (notebook.copyCurrentPageLasso()) {
                    onLassoCopied?.call();
                  }
                },
                onPaste: notebook.pasteLassoToCurrentPage,
                onDelete: cc.deleteLassoSelection,
                onSaveToElements: onLassoSaveToElements == null
                    ? null
                    : () => onLassoSaveToElements!(activePage),
              ),
            );
          },
        );
      },
    );
  }
}

/// Anchored directional pill prompting the user to smoothly glide back to the
/// active page (`↑` / `↓` / `←` / `→`).
class BackToPagePillOverlay extends StatelessWidget {
  const BackToPagePillOverlay({
    super.key,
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
    final border = isDark ? const Color(0xFF3B82F6) : const Color(0xFF93C5FD);
    final fg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);

    final (
      IconData icon,
      Key iconKey,
      Alignment alignment,
      EdgeInsets margin,
    ) = switch (direction) {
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
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
    );

    return Positioned.fill(
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: margin,
          child: OverlayPillTapTarget(
            pillKey: const Key('back_to_page_pill'),
            tooltip: l10n.backToPageTooltip,
            backgroundColor: bg,
            borderColor: border,
            shadowColor: Colors.black.withValues(alpha: isDark ? 0.4 : 0.14),
            onTap: onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: direction == OffscreenDirection.right
                  ? <Widget>[labelWidget, const SizedBox(width: 6), arrowWidget]
                  : <Widget>[
                      arrowWidget,
                      const SizedBox(width: 6),
                      labelWidget,
                    ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom-center floating action pill for committing, closing, stepping back,
/// or cancelling an active multi-vertex polyline draft.
class PolylineDraftPillOverlay extends StatelessWidget {
  const PolylineDraftPillOverlay({
    super.key,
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
    final bottomOffset = MediaQuery.sizeOf(context).width < 760 ? 64.0 : 24.0;

    return Positioned.fill(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomOffset),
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
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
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
