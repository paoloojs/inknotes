// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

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
import 'toolbar_hub_popovers.dart';

/// Mutually-exclusive dropdown popovers hosted directly beneath [EditorToolbar].
enum ToolbarPopoverKind {
  pen,
  highlighter,
  eraser,
  lasso,
  shape,
  geometry,
  insertHub,
  studyHub,
  tuning,
}

/// Renders the currently active toolbar settings or hub popover (at most one
/// at a time) underneath the floating editor toolbar pill.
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
    required this.onSelectStickyNote,
    required this.onInsertPhoto,
    required this.onSelectStudyHubTool,
    required this.onConfigureGeometry,
    this.onInsertEquation,
    this.onOpenElements,
    this.onInsertInternalLink,
    this.onSelectInternalLinkTool,
    this.maxAvailableHeight,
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
  final VoidCallback onSelectStickyNote;
  final VoidCallback onInsertPhoto;
  final ValueChanged<StudyHubTool> onSelectStudyHubTool;
  final VoidCallback onConfigureGeometry;
  final VoidCallback? onInsertEquation;
  final VoidCallback? onOpenElements;
  final VoidCallback? onInsertInternalLink;
  final VoidCallback? onSelectInternalLinkTool;
  final double? maxAvailableHeight;

  /// Whether [kind] remains valid for [next] after an active-mode transition.
  static bool matchesToolState(ToolbarPopoverKind kind, EditorToolState next) =>
      switch (kind) {
        ToolbarPopoverKind.pen => next.isPenActive,
        ToolbarPopoverKind.highlighter =>
          next.activeMode == EditorActiveMode.highlighter,
        ToolbarPopoverKind.eraser =>
          next.activeMode == EditorActiveMode.strokeEraser,
        ToolbarPopoverKind.lasso => next.activeMode == EditorActiveMode.lasso,
        ToolbarPopoverKind.shape => next.activeMode == EditorActiveMode.shape,
        ToolbarPopoverKind.geometry ||
        ToolbarPopoverKind.insertHub ||
        ToolbarPopoverKind.studyHub ||
        ToolbarPopoverKind.tuning => false,
      };

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final maxPopoverHeight = math.max(
      120.0,
      maxAvailableHeight != null
          ? maxAvailableHeight! - 72.0
          : mq.size.height - mq.viewInsets.bottom - 84.0,
    );
    final popover = switch (activePopover) {
      ToolbarPopoverKind.pen when state.isPenActive && !state.readOnlyMode =>
        PenSettingsPopover(state: state, notifier: notifier, onClose: onClose),
      ToolbarPopoverKind.highlighter
          when state.activeMode == EditorActiveMode.highlighter &&
              !state.readOnlyMode =>
        HighlighterSettingsPopover(
          state: state,
          notifier: notifier,
          onClose: onClose,
        ),
      ToolbarPopoverKind.eraser
          when state.activeMode == EditorActiveMode.strokeEraser &&
              !state.readOnlyMode =>
        ListenableBuilder(
          listenable: canvasController.toolbarStateListenable,
          builder: (context, _) => EraserSettingsPopover(
            state: state,
            notifier: notifier,
            canClearPage: !canvasController.document.isEmpty,
            onClearPage: () {
              canvasController.clearPage();
              onClose();
            },
          ),
        ),
      ToolbarPopoverKind.lasso
          when state.activeMode == EditorActiveMode.lasso &&
              !state.readOnlyMode =>
        LassoSettingsPopover(state: state, notifier: notifier),
      ToolbarPopoverKind.shape
          when state.activeMode == EditorActiveMode.shape &&
              !state.readOnlyMode =>
        ShapeSettingsPopover(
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
      ToolbarPopoverKind.insertHub when !state.readOnlyMode =>
        InsertStemHubPopover(
          activeMode: state.activeMode,
          isDark: isDark,
          barBg: barBg,
          barBorder: barBorder,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onSelectStickyNote: onSelectStickyNote,
          onInsertPhoto: onInsertPhoto,
          onInsertEquation: onInsertEquation,
          onOpenElements: onOpenElements,
          onInsertInternalLink: onInsertInternalLink,
          onSelectInternalLinkTool: onSelectInternalLinkTool,
        ),
      ToolbarPopoverKind.studyHub when !state.readOnlyMode =>
        ValueListenableBuilder<bool>(
          valueListenable: canvasController.geometryTool.visibleListenable,
          builder: (context, isGeometryVisible, _) => StudySheetHubPopover(
            activeMode: state.activeMode,
            isGeometryVisible: isGeometryVisible,
            lastStudyHubTool: state.toolbarPreferences.lastStudyHubTool,
            isDark: isDark,
            barBg: barBg,
            barBorder: barBorder,
            fgPrimary: fgPrimary,
            fgMuted: fgMuted,
            onSelectTool: onSelectStudyHubTool,
            onConfigureGeometry: onConfigureGeometry,
          ),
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
      _ => null,
    };
    if (popover == null) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxPopoverHeight),
      child: popover,
    );
  }
}
