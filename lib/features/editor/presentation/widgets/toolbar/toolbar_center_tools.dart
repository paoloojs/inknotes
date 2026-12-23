// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../domain/advanced_lasso.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/editor_providers.dart';
import '../../../state/notebook_editor_controller.dart';
import '../eraser_settings_popover.dart';
import '../shape_settings_popover.dart';
import '../toolbar_action_buttons.dart';
import 'toolbar_popover_host.dart';

/// Center scrollable tool strip of the floating editor toolbar: Undo/Redo,
/// 3 independent pen slots, highlighter/eraser/lasso/shapes dropdowns, laser,
/// object insertion (text, photo, sticky note), lasso clipboard & selection
/// actions, and secondary page/input utilities.
class ToolbarCenterTools extends StatelessWidget {
  const ToolbarCenterTools({
    super.key,
    required this.notebook,
    required this.canvasController,
    required this.state,
    required this.notifier,
    required this.activePopover,
    required this.isDark,
    required this.fgPrimary,
    required this.fgMuted,
    required this.chipBg,
    required this.barBorder,
    required this.onPenSlotTap,
    required this.onHighlighterTap,
    required this.onEraserTap,
    required this.onLassoTap,
    required this.onShapeTap,
    required this.onGeometryToolTap,
    required this.onSelectNonPenMode,
    required this.onInsertImageTap,
    required this.onResetZoom,
    this.onInsertEquation,
    this.onOpenElements,
    this.onInsertInternalLink,
    this.showUndoRedo = true,
  });

  final NotebookEditorController notebook;
  final CanvasController canvasController;
  final EditorToolState state;
  final EditorToolNotifier notifier;
  final ToolbarPopoverKind? activePopover;
  final bool isDark;
  final Color fgPrimary;
  final Color fgMuted;
  final Color chipBg;
  final Color barBorder;
  final ValueChanged<int> onPenSlotTap;
  final VoidCallback onHighlighterTap;
  final VoidCallback onEraserTap;
  final VoidCallback onLassoTap;
  final VoidCallback onShapeTap;
  final VoidCallback onGeometryToolTap;
  final ValueChanged<EditorActiveMode> onSelectNonPenMode;
  final VoidCallback onInsertImageTap;
  final VoidCallback onResetZoom;
  final VoidCallback? onInsertEquation;
  final VoidCallback? onOpenElements;
  final VoidCallback? onInsertInternalLink;
  final bool showUndoRedo;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final platform = Theme.of(context).platform;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showUndoRedo) ...[
          // Per-page Undo / Redo
          ListenableBuilder(
            listenable: canvasController.toolbarStateListenable,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ToolbarIconAction(
                  key: const Key('toolbar_undo_button'),
                  icon: Icons.undo_rounded,
                  tooltip: l10n.toolbarUndo,
                  enabled: canvasController.canUndo,
                  isDark: isDark,
                  onTap: canvasController.undo,
                ),
                ToolbarIconAction(
                  key: const Key('toolbar_redo_button'),
                  icon: Icons.redo_rounded,
                  tooltip: l10n.toolbarRedo,
                  enabled: canvasController.canRedo,
                  isDark: isDark,
                  onTap: canvasController.redo,
                ),
              ],
            ),
          ),
          ToolbarDivider(isDark: isDark),
        ],

        // 3 Compact Independent Pens (Pen 1 / Pen 2 / Pen 3)
        for (var i = 0; i < state.penSlots.length; i++)
          ToolbarPenSlotButton(
            key: Key('toolbar_pen_slot_${i + 1}'),
            slotNumber: i + 1,
            slot: state.penSlots[i],
            selected:
                state.isPenActive &&
                !state.readOnlyMode &&
                state.activePenSlotIndex == i,
            isPopoverOpen:
                activePopover == ToolbarPopoverKind.pen &&
                state.isPenActive &&
                !state.readOnlyMode &&
                state.activePenSlotIndex == i,
            isDark: isDark,
            onTap: () => onPenSlotTap(i),
          ),

        // Highlighter dropdown
        ToolbarDropdownToolButton(
          key: const Key('toolbar_highlighter_button'),
          tooltip: l10n.toolbarHighlighterTooltip,
          icon: Icons.border_color_rounded,
          label: l10n.toolbarHighlighter,
          selected:
              state.activeMode == EditorActiveMode.highlighter &&
              !state.readOnlyMode,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.highlighter &&
              state.activeMode == EditorActiveMode.highlighter &&
              !state.readOnlyMode,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          horizontalPadding: 7.5,
          fontWeight: FontWeight.w600,
          onTap: onHighlighterTap,
        ),

        // Eraser dropdown
        ToolbarDropdownToolButton(
          key: const Key('toolbar_eraser_button'),
          tooltip: l10n.toolbarEraserTooltip(
            localizedEraserModeLabel(l10n, state.eraserMode),
          ),
          iconWidget: EraserVectorIcon(
            color: state.activeMode == EditorActiveMode.strokeEraser
                ? Colors.white
                : fgPrimary,
            accentColor: state.eraserMode == EraserMode.precision
                ? EraserSettingsPopover.precisionAccent
                : EraserSettingsPopover.wholeStrokeAccent,
          ),
          label: l10n.toolbarEraser,
          selected: state.activeMode == EditorActiveMode.strokeEraser,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.eraser &&
              state.activeMode == EditorActiveMode.strokeEraser,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          horizontalPadding: 7.5,
          fontWeight: FontWeight.w600,
          onTap: onEraserTap,
        ),

        // Advanced Lasso dropdown
        ToolbarDropdownToolButton(
          key: const Key('toolbar_lasso_button'),
          tooltip: l10n.toolbarLassoTooltip(
            localizedLassoModeLabel(l10n, state.lassoMode),
          ),
          icon: state.lassoMode == LassoMode.rectangular
              ? Icons.crop_free_rounded
              : Icons.gesture_rounded,
          label: l10n.toolbarLasso,
          selected: state.activeMode == EditorActiveMode.lasso,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.lasso &&
              state.activeMode == EditorActiveMode.lasso,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          horizontalPadding: 7.5,
          fontWeight: FontWeight.w600,
          onTap: onLassoTap,
        ),

        // Preset Shapes dropdown
        ToolbarDropdownToolButton(
          key: const Key('toolbar_shape_button'),
          tooltip: l10n.toolbarShapesTooltip(
            localizedShapeKindLabel(l10n, state.selectedShapeKind),
          ),
          icon: ShapeSettingsPopover.iconFor(state.selectedShapeKind),
          label: l10n.toolbarShapes,
          selected: state.activeMode == EditorActiveMode.shape,
          isPopoverOpen: activePopover == ToolbarPopoverKind.shape,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          horizontalPadding: 7.5,
          fontWeight: FontWeight.w600,
          onTap: onShapeTap,
        ),

        // Virtual Ruler / Set Squares / Protractor dropdown
        ValueListenableBuilder<bool>(
          valueListenable: canvasController.geometryTool.visibleListenable,
          builder: (context, isRulerVisible, _) => ToolbarDropdownToolButton(
            key: const Key('toolbar_ruler_button'),
            tooltip: l10n.toolbarGeometryToolsTooltip,
            icon: Icons.straighten_rounded,
            label: l10n.toolbarGeometryTools,
            selected: isRulerVisible && !state.readOnlyMode,
            isPopoverOpen:
                activePopover == ToolbarPopoverKind.geometry &&
                isRulerVisible &&
                !state.readOnlyMode,
            fgPrimary: fgPrimary,
            fgMuted: fgMuted,
            horizontalPadding: 7.5,
            fontWeight: FontWeight.w600,
            onTap: onGeometryToolTap,
          ),
        ),

        Tooltip(
          message: formatPlatformTooltip(
            l10n.toolbarInsertSpaceTooltip,
            platform,
          ),
          child: ToolbarToolButton(
            key: const Key('toolbar_insert_space_button'),
            icon: Icons.expand_rounded,
            label: l10n.toolbarInsertSpace,
            selected:
                state.activeMode == EditorActiveMode.insertSpace &&
                !state.readOnlyMode,
            isDark: isDark,
            onTap: () => onSelectNonPenMode(EditorActiveMode.insertSpace),
          ),
        ),

        ToolbarToolButton(
          icon: Icons.flare_rounded,
          label: l10n.toolbarLaser,
          selected: state.activeMode == EditorActiveMode.laser,
          isDark: isDark,
          onTap: () => onSelectNonPenMode(EditorActiveMode.laser),
        ),

        ToolbarDivider(isDark: isDark),

        ToolbarToolButton(
          icon: Icons.text_fields_rounded,
          label: l10n.toolbarText,
          selected: state.activeMode == EditorActiveMode.textBox,
          isDark: isDark,
          onTap: () => onSelectNonPenMode(EditorActiveMode.textBox),
        ),
        ToolbarToolButton(
          icon: Icons.add_photo_alternate_outlined,
          label: l10n.toolbarPhoto,
          selected: false,
          isDark: isDark,
          onTap: onInsertImageTap,
        ),
        ToolbarToolButton(
          icon: Icons.sticky_note_2_outlined,
          label: l10n.toolbarStickyNote,
          selected: state.activeMode == EditorActiveMode.stickyNote,
          isDark: isDark,
          onTap: () => onSelectNonPenMode(EditorActiveMode.stickyNote),
        ),
        Tooltip(
          message: formatPlatformTooltip(l10n.toolbarEquationTooltip, platform),
          child: ToolbarToolButton(
            key: const Key('toolbar_equation_button'),
            icon: Icons.functions_rounded,
            label: l10n.toolbarEquation,
            selected: false,
            isDark: isDark,
            onTap: onInsertEquation ?? () {},
          ),
        ),
        Tooltip(
          message: formatPlatformTooltip(
            l10n.toolbarStudyTapeTooltip,
            platform,
          ),
          child: ToolbarToolButton(
            key: const Key('toolbar_study_tape_button'),
            icon: Icons.visibility_off_outlined,
            label: l10n.toolbarStudyTape,
            selected:
                state.activeMode == EditorActiveMode.studyTape &&
                !state.readOnlyMode,
            isDark: isDark,
            onTap: () => onSelectNonPenMode(EditorActiveMode.studyTape),
          ),
        ),
        ToolbarIconAction(
          key: const Key('toolbar_elements_button'),
          icon: Icons.auto_awesome_mosaic_outlined,
          tooltip: l10n.toolbarElementsTooltip,
          enabled: !state.readOnlyMode,
          isDark: isDark,
          onTap: onOpenElements ?? () {},
        ),
        ToolbarIconAction(
          key: const Key('toolbar_insert_link_button'),
          icon: Icons.add_link_rounded,
          tooltip: l10n.toolbarInternalLinkTooltip,
          enabled: !state.readOnlyMode,
          isDark: isDark,
          onTap: onInsertInternalLink ?? () {},
        ),

        if (notebook.hasLassoClipboard)
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: ToolbarIconAction(
              key: const Key('toolbar_lasso_paste_button'),
              icon: Icons.content_paste_rounded,
              tooltip: l10n.lassoActionPaste,
              isDark: isDark,
              onTap: notebook.pasteLassoToCurrentPage,
            ),
          ),

        // Delete active lasso selection when present
        ListenableBuilder(
          listenable: canvasController.toolbarStateListenable,
          builder: (context, _) {
            final sel = canvasController.advancedLassoSelection;
            if (sel.isEmpty || !sel.hasUnlockedContent) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(left: 4),
              child: FilledButton.tonalIcon(
                onPressed: canvasController.deleteLassoSelection,
                icon: const Icon(Icons.delete_outline_rounded, size: 15),
                label: Text(
                  l10n.toolbarDeleteSelection(sel.totalCount),
                  style: const TextStyle(fontSize: 11.5),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF451A1A)
                      : const Color(0xFFFEE2E2),
                  foregroundColor: isDark
                      ? const Color(0xFFFCA5A5)
                      : const Color(0xFFB91C1C),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            );
          },
        ),

        ToolbarDivider(isDark: isDark),

        // Secondary page/input utilities (scrollable when narrow)
        ToolbarPalmRejectionPill(
          rejectTouchForDrawing: state.rejectTouchForDrawing,
          isDark: isDark,
          chipBg: chipBg,
          barBorder: barBorder,
          fgMuted: fgMuted,
          onTap: notifier.togglePalmRejection,
        ),
        const SizedBox(width: 2),
        ToolbarIconAction(
          key: const Key('toolbar_keep_screen_on_button'),
          icon: state.keepScreenOn
              ? Icons.wb_sunny_rounded
              : Icons.wb_sunny_outlined,
          tooltip: l10n.toolbarKeepScreenOnTooltip,
          active: state.keepScreenOn,
          isDark: isDark,
          onTap: notifier.toggleKeepScreenOn,
        ),
        ToolbarIconAction(
          icon: Icons.center_focus_strong_rounded,
          tooltip: l10n.toolbarFitPageTooltip,
          isDark: isDark,
          onTap: onResetZoom,
        ),
        ToolbarIconAction(
          icon: Icons.bug_report_outlined,
          tooltip: l10n.toolbarDiagnosticsTooltip,
          active: state.showDiagnostics,
          isDark: isDark,
          onTap: notifier.toggleDiagnostics,
        ),
        ToolbarIconAction(
          icon: Icons.delete_sweep_outlined,
          tooltip: l10n.toolbarClearPageTooltip,
          isDark: isDark,
          onTap: canvasController.clearPage,
        ),
      ],
    );
  }
}
