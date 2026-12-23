// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/viewport_controller.dart';

/// Shared hover-only cursor controller managing polyline rubber-band hover and
/// eraser hover previews across pages without widget rebuilds.
final class CanvasHoverCursorController {
  EditorPageSession? _hoveredEraserPage;
  EditorPageSession? _hoveredPolylinePage;

  /// Updates polyline or eraser hover preview for [event] under
  /// [effectiveToolState], clearing stale hover state on page switches or exit.
  void updateHover({
    required PointerHoverEvent event,
    required EditorToolState effectiveToolState,
    required bool hasPages,
    required bool isMousePanning,
    required Offset Function(Offset viewportPos) viewportToSurface,
    required PageSlot? Function(Offset surfacePos, {required double edgeSlop})
    findSlot,
    required double Function(EditorToolState toolState) eraserEdgeSlop,
  }) {
    if (!hasPages || effectiveToolState.readOnlyMode || isMousePanning) {
      clear();
      return;
    }

    final showPolylineHover =
        effectiveToolState.activeMode == EditorActiveMode.shape &&
        effectiveToolState.selectedShapeKind == PresetShapeKind.polyline;
    if (showPolylineHover) {
      _clearEraserHoverOnly();
      final surfacePos = viewportToSurface(event.localPosition);
      final targetSlot = findSlot(surfacePos, edgeSlop: 14.0);
      if (targetSlot == null) {
        _clearPolylineHoverOnly();
        return;
      }
      final page = targetSlot.page;
      if (_hoveredPolylinePage != null && _hoveredPolylinePage != page) {
        _hoveredPolylinePage!.canvasController.polylineDraft.updateHover(null);
      }
      _hoveredPolylinePage = page;
      final pagePos = ViewportController.stripToPage(surfacePos, targetSlot);
      page.canvasController.polylineDraft.updateHover(pagePos);
      return;
    }

    _clearPolylineHoverOnly();

    final showEraserHover =
        effectiveToolState.activeMode == EditorActiveMode.strokeEraser ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (!showEraserHover) {
      _clearEraserHoverOnly();
      return;
    }

    final surfacePos = viewportToSurface(event.localPosition);
    final targetSlot = findSlot(
      surfacePos,
      edgeSlop: eraserEdgeSlop(effectiveToolState),
    );
    if (targetSlot == null) {
      _clearEraserHoverOnly();
      return;
    }

    final page = targetSlot.page;
    if (_hoveredEraserPage != null && _hoveredEraserPage != page) {
      _hoveredEraserPage!.canvasController.clearEraserHover();
    }
    _hoveredEraserPage = page;
    final pagePos = ViewportController.stripToPage(surfacePos, targetSlot);
    page.canvasController.updateEraserHover(
      pagePos,
      radius: effectiveToolState.eraserRadius,
      mode: effectiveToolState.eraserMode,
    );
  }

  /// Clears any active hover-only eraser cursor or polyline rubber-band hover.
  void clear() {
    _clearEraserHoverOnly();
    _clearPolylineHoverOnly();
  }

  void _clearEraserHoverOnly() {
    final prev = _hoveredEraserPage;
    if (prev == null) return;
    _hoveredEraserPage = null;
    prev.canvasController.clearEraserHover();
  }

  void _clearPolylineHoverOnly() {
    final prev = _hoveredPolylinePage;
    if (prev == null) return;
    _hoveredPolylinePage = null;
    prev.canvasController.polylineDraft.updateHover(null);
  }
}
