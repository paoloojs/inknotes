// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../domain/editor_tool_state.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/editor_providers.dart';
import 'toolbar_popover_host.dart';

/// Stateless interaction dispatcher for [EditorToolbar] tool taps, pen-slot
/// cycling, and sticky Sheet & Study hub behavior.
final class ToolbarInteractionDispatcher {
  const ToolbarInteractionDispatcher._();

  /// Resolves the tool displayed on the sticky Sheet & Study hub button.
  static StudyHubTool resolveDisplayedStudyTool(
    EditorToolState state,
    bool isGeometryVisible,
  ) {
    if (state.readOnlyMode) {
      return state.toolbarPreferences.lastStudyHubTool;
    }
    if (isGeometryVisible &&
        state.toolbarPreferences.lastStudyHubTool == StudyHubTool.geometry) {
      return StudyHubTool.geometry;
    }
    return switch (state.activeMode) {
      EditorActiveMode.insertSpace => StudyHubTool.insertSpace,
      EditorActiveMode.studyTape => StudyHubTool.studyTape,
      EditorActiveMode.laser => StudyHubTool.laser,
      _ when isGeometryVisible => StudyHubTool.geometry,
      _ => state.toolbarPreferences.lastStudyHubTool,
    };
  }

  /// Returns whether [tool] is currently active on the canvas.
  static bool isStudyToolActive(
    StudyHubTool tool,
    EditorToolState state,
    bool isGeometryVisible,
  ) {
    if (state.readOnlyMode) return false;
    return switch (tool) {
      StudyHubTool.geometry => isGeometryVisible,
      StudyHubTool.insertSpace =>
        state.activeMode == EditorActiveMode.insertSpace,
      StudyHubTool.studyTape => state.activeMode == EditorActiveMode.studyTape,
      StudyHubTool.laser => state.activeMode == EditorActiveMode.laser,
    };
  }

  /// Activates a [StudyHubTool] and returns the next popover state (or `null`
  /// to close all popovers).
  static ToolbarPopoverKind? activateStudyHubTool(
    StudyHubTool tool,
    CanvasController canvasController,
    EditorToolNotifier notifier, {
    bool openGeometrySettings = false,
  }) {
    notifier.setLastStudyHubTool(tool);
    switch (tool) {
      case StudyHubTool.geometry:
        canvasController.geometryTool.setVisible(true);
        return openGeometrySettings ? ToolbarPopoverKind.geometry : null;
      case StudyHubTool.insertSpace:
        notifier.selectMode(EditorActiveMode.insertSpace);
        return null;
      case StudyHubTool.studyTape:
        notifier.selectMode(EditorActiveMode.studyTape);
        return null;
      case StudyHubTool.laser:
        notifier.selectMode(EditorActiveMode.laser);
        return null;
    }
  }

  /// Handles primary taps on the sticky Sheet & Study hub icon:
  /// - 1st tap when inactive activates the remembered sticky tool immediately,
  /// - 2nd tap when already active toggles the Study Hub chooser popover.
  static ToolbarPopoverKind? handleStudyHubPrimaryTap({
    required EditorToolState state,
    required CanvasController canvasController,
    required EditorToolNotifier notifier,
    required ToolbarPopoverKind? currentPopover,
  }) {
    if (state.readOnlyMode) return currentPopover;
    final isGeometryVisible = canvasController.geometryTool.isVisible;
    final targetTool = resolveDisplayedStudyTool(state, isGeometryVisible);
    if (isStudyToolActive(targetTool, state, isGeometryVisible)) {
      return currentPopover == ToolbarPopoverKind.studyHub
          ? null
          : ToolbarPopoverKind.studyHub;
    }
    return activateStudyHubTool(
      targetTool,
      canvasController,
      notifier,
      openGeometrySettings: targetTool == StudyHubTool.geometry,
    );
  }

  /// Handles picking a tool from inside the Study Hub chooser popover.
  static ToolbarPopoverKind? handleStudyHubPopoverPick({
    required StudyHubTool tool,
    required EditorToolState state,
    required CanvasController canvasController,
    required EditorToolNotifier notifier,
  }) {
    if (state.readOnlyMode) return null;
    if (tool == StudyHubTool.geometry &&
        canvasController.geometryTool.isVisible) {
      canvasController.geometryTool.setVisible(false);
      notifier.setLastStudyHubTool(StudyHubTool.geometry);
      return null;
    }
    return activateStudyHubTool(
      tool,
      canvasController,
      notifier,
      openGeometrySettings: tool == StudyHubTool.geometry,
    );
  }
}
