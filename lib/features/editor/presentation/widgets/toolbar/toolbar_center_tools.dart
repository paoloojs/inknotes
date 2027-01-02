// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/advanced_lasso.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/notebook_editor_controller.dart';
import '../eraser_settings_popover.dart';
import '../shape_settings_popover.dart';
import 'toolbar_icon_buttons.dart';
import 'toolbar_interaction_dispatcher.dart';
import 'toolbar_layout_metrics.dart';
import 'toolbar_pen_and_hub_buttons.dart';
import 'toolbar_popover_host.dart';

/// Center writing, editing, and smart-hub strip of the compact responsive
/// editor toolbar.
///
/// - **Landscape (`>= 840 dp`)**: shows all 3 quick pen slots (`1 · 2 · 3`).
/// - **Wide Landscape (`>= 1040 dp`)**: promotes configured STEM/insert slots
///   (default: Equation & Sticky Note) to first-level access.
/// - **Portrait (`< 840 dp`)**: compacts pens to 1 active slot + quick `1/2/3`
///   switcher without opening the pen popover.
/// - Always keeps Highlighter, Eraser, Lasso, Shapes, Text (`T`), the
///   "Insert & STEM" hub, and the sticky "Sheet & Study" hub at 1 tap.
class ToolbarCenterTools extends StatelessWidget {
  const ToolbarCenterTools({
    super.key,
    required this.notebook,
    required this.canvasController,
    required this.state,
    required this.metrics,
    required this.activePopover,
    required this.isDark,
    required this.fgPrimary,
    required this.onPenSlotTap,
    required this.onQuickCyclePenSlot,
    required this.onHighlighterTap,
    required this.onEraserTap,
    required this.onLassoTap,
    required this.onShapeTap,
    required this.onSelectTextTool,
    required this.onSelectStickyNote,
    required this.onToggleInsertHub,
    required this.onStudyHubPrimaryTap,
    required this.onStudyHubChevronTap,
    this.onInsertEquation,
  });

  final NotebookEditorController notebook;
  final CanvasController canvasController;
  final EditorToolState state;
  final ToolbarLayoutMetrics metrics;
  final ToolbarPopoverKind? activePopover;
  final bool isDark;
  final Color fgPrimary;
  final ValueChanged<int> onPenSlotTap;
  final VoidCallback onQuickCyclePenSlot;
  final VoidCallback onHighlighterTap;
  final VoidCallback onEraserTap;
  final VoidCallback onLassoTap;
  final VoidCallback onShapeTap;
  final VoidCallback onSelectTextTool;
  final VoidCallback onSelectStickyNote;
  final VoidCallback onToggleInsertHub;
  final VoidCallback onStudyHubPrimaryTap;
  final VoidCallback onStudyHubChevronTap;
  final VoidCallback? onInsertEquation;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final btnW = metrics.buttonWidth;
    final btnH = metrics.buttonHeight;
    final iconSz = metrics.iconSize;
    final enabled = !state.readOnlyMode;
    final pinnedSlots = state.toolbarPreferences.pinnedSlots;
    final promoteEquation =
        metrics.showPromotedInsertTools &&
        onInsertEquation != null &&
        pinnedSlots.contains(ToolbarSlotId.equation);
    final promoteStickyNote =
        metrics.showPromotedInsertTools &&
        pinnedSlots.contains(ToolbarSlotId.stickyNote);
    final activeSlotIdx = state.activePenSlotIndex.clamp(
      0,
      state.penSlots.length - 1,
    );

    final isInsertHubActive =
        activePopover == ToolbarPopoverKind.insertHub ||
        (enabled &&
            (state.activeMode == EditorActiveMode.internalLink ||
                (!promoteStickyNote &&
                    state.activeMode == EditorActiveMode.stickyNote)));

    return Row(
      key: const Key('toolbar_center_tools'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Pen slots: 3 slots in Landscape, 1 active + quick 1/2/3 switcher in Portrait
        if (metrics.showAllPenSlots)
          for (var i = 0; i < state.penSlots.length; i++)
            CompactPenSlotButton(
              key: Key('toolbar_pen_slot_${i + 1}'),
              slotNumber: i + 1,
              slot: state.penSlots[i],
              selected:
                  state.isPenActive && enabled && state.activePenSlotIndex == i,
              isPopoverOpen:
                  activePopover == ToolbarPopoverKind.pen &&
                  state.isPenActive &&
                  enabled &&
                  state.activePenSlotIndex == i,
              enabled: enabled,
              isDark: isDark,
              width: btnW >= 40 ? 40 : 37,
              height: btnH,
              onTap: () => onPenSlotTap(i),
            )
        else ...[
          KeyedSubtree(
            key: const Key('toolbar_compact_active_pen_slot'),
            child: CompactPenSlotButton(
              key: Key('toolbar_pen_slot_${activeSlotIdx + 1}'),
              slotNumber: activeSlotIdx + 1,
              slot: state.penSlots[activeSlotIdx],
              selected: state.isPenActive && enabled,
              isPopoverOpen:
                  activePopover == ToolbarPopoverKind.pen &&
                  state.isPenActive &&
                  enabled,
              enabled: enabled,
              isDark: isDark,
              width: btnW >= 40 ? 38 : 36,
              height: btnH,
              onTap: () => onPenSlotTap(activeSlotIdx),
            ),
          ),
          CompactPenQuickSwitcher(
            key: const Key('toolbar_pen_slot_quick_switch'),
            penSlots: state.penSlots,
            activeSlotIndex: activeSlotIdx,
            enabled: enabled,
            isDark: isDark,
            width: 20,
            height: btnH,
            onCycleSlot: onQuickCyclePenSlot,
          ),
        ],

        // 2. Highlighter (icon + live color bar)
        CompactToolbarIconButton(
          key: const Key('toolbar_highlighter_button'),
          icon: Icons.border_color_rounded,
          semanticLabel: l10n.toolbarHighlighter,
          tooltip: l10n.toolbarHighlighterTooltip,
          selected: state.activeMode == EditorActiveMode.highlighter && enabled,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.highlighter &&
              state.activeMode == EditorActiveMode.highlighter &&
              enabled,
          enabled: enabled,
          indicatorColor: Color(state.highlighterColorArgb),
          isDark: isDark,
          width: btnW,
          height: btnH,
          iconSize: iconSz - 1,
          onTap: onHighlighterTap,
        ),

        // 3. Eraser (vector icon with precision/whole-stroke accent)
        CompactToolbarIconButton(
          key: const Key('toolbar_eraser_button'),
          semanticLabel: l10n.toolbarEraser,
          tooltip: l10n.toolbarEraserTooltip(
            localizedEraserModeLabel(l10n, state.eraserMode),
          ),
          iconWidget: EraserVectorIcon(
            size: iconSz - 1,
            color: !enabled
                ? (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1))
                : (state.activeMode == EditorActiveMode.strokeEraser
                      ? Colors.white
                      : fgPrimary),
            accentColor: state.eraserMode == EraserMode.precision
                ? EraserSettingsPopover.precisionAccent
                : EraserSettingsPopover.wholeStrokeAccent,
          ),
          selected:
              state.activeMode == EditorActiveMode.strokeEraser && enabled,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.eraser &&
              state.activeMode == EditorActiveMode.strokeEraser &&
              enabled,
          enabled: enabled,
          isDark: isDark,
          width: btnW,
          height: btnH,
          onTap: onEraserTap,
        ),

        // 4. Lasso
        CompactToolbarIconButton(
          key: const Key('toolbar_lasso_button'),
          icon: state.lassoMode == LassoMode.rectangular
              ? Icons.crop_free_rounded
              : Icons.gesture_rounded,
          semanticLabel: l10n.toolbarLasso,
          tooltip: l10n.toolbarLassoTooltip(
            localizedLassoModeLabel(l10n, state.lassoMode),
          ),
          selected: state.activeMode == EditorActiveMode.lasso && enabled,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.lasso &&
              state.activeMode == EditorActiveMode.lasso &&
              enabled,
          enabled: enabled,
          isDark: isDark,
          width: btnW,
          height: btnH,
          iconSize: iconSz,
          onTap: onLassoTap,
        ),

        // 5. Shapes (active preset icon + stroke color micro-bar)
        CompactToolbarIconButton(
          key: const Key('toolbar_shape_button'),
          icon: ShapeSettingsPopover.iconFor(state.selectedShapeKind),
          semanticLabel: l10n.toolbarShapes,
          tooltip: l10n.toolbarShapesTooltip(
            localizedShapeKindLabel(l10n, state.selectedShapeKind),
          ),
          selected: state.activeMode == EditorActiveMode.shape && enabled,
          isPopoverOpen:
              activePopover == ToolbarPopoverKind.shape &&
              state.activeMode == EditorActiveMode.shape &&
              enabled,
          enabled: enabled,
          indicatorColor: state.shapeColorFollowsTheme
              ? (isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1A1D24))
              : Color(state.shapeColorArgb),
          isDark: isDark,
          width: btnW,
          height: btnH,
          iconSize: iconSz - 1,
          onTap: onShapeTap,
        ),

        // 6. Text (T)
        CompactToolbarIconButton(
          key: const Key('toolbar_text_button'),
          icon: Icons.text_fields_rounded,
          semanticLabel: l10n.toolbarText,
          tooltip: l10n.toolbarTextTooltip,
          selected: state.activeMode == EditorActiveMode.textBox && enabled,
          enabled: enabled,
          isDark: isDark,
          width: btnW,
          height: btnH,
          iconSize: iconSz,
          onTap: onSelectTextTool,
        ),

        // 7. Promoted STEM/Insert tools on Wide Landscape (>= 1040 dp)
        if (promoteEquation || promoteStickyNote)
          CompactToolbarDivider(
            isDark: isDark,
            horizontalMargin: metrics.dividerHorizontalMargin,
          ),
        if (promoteEquation)
          CompactToolbarIconButton(
            key: const Key('toolbar_equation_button'),
            icon: Icons.functions_rounded,
            semanticLabel: l10n.toolbarEquation,
            tooltip: l10n.toolbarEquationTooltip,
            enabled: enabled,
            isDark: isDark,
            width: btnW,
            height: btnH,
            iconSize: iconSz,
            onTap: onInsertEquation!,
          ),
        if (promoteStickyNote)
          CompactToolbarIconButton(
            key: const Key('toolbar_sticky_note_button'),
            icon: Icons.sticky_note_2_outlined,
            semanticLabel: l10n.toolbarStickyNote,
            tooltip: l10n.toolbarStickyNoteTooltip,
            selected:
                state.activeMode == EditorActiveMode.stickyNote && enabled,
            enabled: enabled,
            isDark: isDark,
            width: btnW,
            height: btnH,
            iconSize: iconSz,
            onTap: onSelectStickyNote,
          ),

        // 8. Hub "Insert & STEM" (+ / Σ)
        CompactToolbarIconButton(
          key: const Key('toolbar_insert_hub_button'),
          icon: Icons.add_box_outlined,
          semanticLabel: l10n.toolbarInsertHubLabel,
          tooltip: l10n.toolbarInsertHubTooltip,
          selected: isInsertHubActive,
          subtleActiveFill:
              activePopover == ToolbarPopoverKind.insertHub &&
              state.activeMode != EditorActiveMode.stickyNote,
          isPopoverOpen: activePopover == ToolbarPopoverKind.insertHub,
          showCornerChevron: true,
          enabled: enabled,
          isDark: isDark,
          width: btnW,
          height: btnH,
          iconSize: iconSz,
          onTap: onToggleInsertHub,
        ),

        const SizedBox(width: 2),

        // 9. Sticky Hub "Sheet & Study" (Ruler / Insert Space / Study Tape / Laser)
        ValueListenableBuilder<bool>(
          valueListenable: canvasController.geometryTool.visibleListenable,
          builder: (context, isGeometryVisible, _) {
            final displayed =
                ToolbarInteractionDispatcher.resolveDisplayedStudyTool(
                  state,
                  isGeometryVisible,
                );
            final isActive = ToolbarInteractionDispatcher.isStudyToolActive(
              displayed,
              state,
              isGeometryVisible,
            );
            return CompactStudyHubButton(
              displayedTool: displayed,
              isToolActive: isActive,
              isChooserOpen:
                  activePopover == ToolbarPopoverKind.studyHub ||
                  activePopover == ToolbarPopoverKind.geometry,
              isDark: isDark,
              enabled: enabled,
              primaryWidth: btnW >= 40 ? 38 : 33,
              chevronWidth: btnW >= 40 ? 16 : 13,
              height: btnH,
              iconSize: iconSz - 1,
              onPrimaryTap: onStudyHubPrimaryTap,
              onChevronTap: onStudyHubChevronTap,
            );
          },
        ),

        // Contextual Lasso Paste / Delete Selection actions (only when active)
        if (notebook.hasLassoClipboard && enabled)
          CompactToolbarIconButton(
            key: const Key('toolbar_lasso_paste_button'),
            icon: Icons.content_paste_rounded,
            tooltip: l10n.lassoActionPaste,
            isDark: isDark,
            width: btnW,
            height: btnH,
            iconSize: iconSz - 1,
            onTap: notebook.pasteLassoToCurrentPage,
          ),
        ListenableBuilder(
          listenable: canvasController.toolbarStateListenable,
          builder: (context, _) {
            final sel = canvasController.advancedLassoSelection;
            if (sel.isEmpty || !sel.hasUnlockedContent || !enabled) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(left: 2),
              child: CompactToolbarIconButton(
                key: const Key('toolbar_delete_selection_button'),
                icon: Icons.delete_outline_rounded,
                tooltip: l10n.toolbarDeleteSelection(sel.totalCount),
                selected: true,
                activeFillColor: isDark
                    ? const Color(0xFF451A1A)
                    : const Color(0xFFFEE2E2),
                activeForegroundColor: isDark
                    ? const Color(0xFFFCA5A5)
                    : const Color(0xFFB91C1C),
                isDark: isDark,
                width: btnW,
                height: btnH,
                iconSize: iconSz - 1,
                onTap: canvasController.deleteLassoSelection,
              ),
            );
          },
        ),
      ],
    );
  }
}
