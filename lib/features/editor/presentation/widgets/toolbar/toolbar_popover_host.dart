import 'package:material_ui/material_ui.dart';

import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_model.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/editor_providers.dart';
import '../../../state/notebook_editor_controller.dart';
import '../eraser_settings_popover.dart';
import '../geometry_tool_popover.dart';
import '../highlighter_settings_popover.dart';
import '../lasso_settings_popover.dart';
import '../pen_settings_popover.dart';
import '../shape_settings_popover.dart';
import '../tool_tuning_panel.dart';

/// Mutually-exclusive dropdown popovers hosted directly beneath [EditorToolbar].
enum ToolbarPopoverKind {
  pen,
  highlighter,
  eraser,
  lasso,
  shape,
  geometry,
  tuning,
}

/// Renders the currently active toolbar settings popover (at most one at a
/// time) underneath the floating editor toolbar pill.
class ToolbarPopoverHost extends StatelessWidget {
  const ToolbarPopoverHost({
    super.key,
    required this.activePopover,
    required this.state,
    required this.notifier,
    required this.notebook,
    required this.activePage,
    required this.canvasController,
    required this.isDark,
    required this.barBg,
    required this.barBorder,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onClose,
  });

  final ToolbarPopoverKind? activePopover;
  final EditorToolState state;
  final EditorToolNotifier notifier;
  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final CanvasController canvasController;
  final bool isDark;
  final Color barBg;
  final Color barBorder;
  final Color fgPrimary;
  final Color fgMuted;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return switch (activePopover) {
      ToolbarPopoverKind.pen
          when state.isPenActive && !state.readOnlyMode =>
        PenSettingsPopover(
          state: state,
          notifier: notifier,
          onClose: onClose,
        ),
      ToolbarPopoverKind.highlighter
          when state.activeMode == EditorActiveMode.highlighter &&
              !state.readOnlyMode =>
        HighlighterSettingsPopover(
          state: state,
          notifier: notifier,
          onClose: onClose,
        ),
      ToolbarPopoverKind.eraser
          when state.activeMode == EditorActiveMode.strokeEraser =>
        EraserSettingsPopover(
          state: state,
          notifier: notifier,
          canClearPage: !canvasController.document.isEmpty,
          onClearPage: () {
            canvasController.clearPage();
            onClose();
          },
        ),
      ToolbarPopoverKind.lasso
          when state.activeMode == EditorActiveMode.lasso =>
        LassoSettingsPopover(
          state: state,
          notifier: notifier,
        ),
      ToolbarPopoverKind.shape => ShapeSettingsPopover(
          state: state,
          notifier: notifier,
          onClose: onClose,
        ),
      ToolbarPopoverKind.geometry when !state.readOnlyMode =>
        ValueListenableBuilder<bool>(
          valueListenable: canvasController.geometryTool.visibleListenable,
          builder: (context, isGeometryVisible, _) {
            if (!isGeometryVisible) return const SizedBox.shrink();
            return GeometryToolPopover(
              controller: canvasController.geometryTool,
              isDark: isDark,
              barBg: barBg,
              barBorder: barBorder,
              fgPrimary: fgPrimary,
              fgMuted: fgMuted,
              onClose: onClose,
            );
          },
        ),
      ToolbarPopoverKind.tuning => ToolTuningPanel(
          state: state,
          notifier: notifier,
          notebook: notebook,
          activePage: activePage,
          isDark: isDark,
          barBg: barBg,
          barBorder: barBorder,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
        ),
      _ => const SizedBox.shrink(),
    };
  }
}
