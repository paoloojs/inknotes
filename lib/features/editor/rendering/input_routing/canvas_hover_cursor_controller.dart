// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/viewport_controller.dart';
import '../tool_hover_cursor.dart';

/// Shared hover-only cursor controller managing polyline rubber-band hover,
/// eraser hover previews, and proportional Pen / Highlighter / Lasso hover
/// cursors across pages with zero widget rebuilds.
final class CanvasHoverCursorController {
  EditorPageSession? _hoveredEraserPage;
  EditorPageSession? _hoveredPolylinePage;
  final ValueNotifier<ToolHoverCursorState?> _toolHover =
      ValueNotifier<ToolHoverCursorState?>(null);

  /// Viewport-space hover state for Pen, Highlighter, and Lasso tools, wired
  /// directly to [ToolHoverCursorPainter] so 120–240 Hz hover causes zero
  /// widget `setState()` rebuilds.
  ValueListenable<ToolHoverCursorState?> get toolHoverListenable => _toolHover;

  ToolHoverCursorState? get currentToolHover => _toolHover.value;

  /// Updates polyline, eraser, or proportional tool hover preview for [event]
  /// under [effectiveToolState], clearing stale hover state on page switches,
  /// read-only mode, panning, or exit.
  void updateHover({
    required PointerHoverEvent event,
    required EditorToolState effectiveToolState,
    required bool hasPages,
    required bool isMousePanning,
    required Offset Function(Offset viewportPos) viewportToSurface,
    required PageSlot? Function(Offset surfacePos, {required double edgeSlop})
    findSlot,
    required double Function(EditorToolState toolState) eraserEdgeSlop,
    double zoom = 1.0,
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
      clearToolHover();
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
    if (showEraserHover) {
      clearToolHover();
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
      return;
    }

    _clearEraserHoverOnly();

    if (!ToolHoverCursorGeometry.supportsToolHover(effectiveToolState)) {
      clearToolHover();
      return;
    }

    final surfacePos = viewportToSurface(event.localPosition);
    final targetSlot = findSlot(surfacePos, edgeSlop: 14.0);
    if (targetSlot == null) {
      clearToolHover();
      return;
    }

    final page = targetSlot.page;
    final effectiveDarkSurface =
        page.isDarkBackground ||
        (page.hasPdf &&
            effectiveToolState.pdfReadingFilter == PdfReadingFilter.night);
    final nextHover = ToolHoverCursorGeometry.fromToolState(
      viewportPosition: event.localPosition,
      toolState: effectiveToolState,
      zoom: zoom,
      isDarkBackground: effectiveDarkSurface,
    );
    if (_toolHover.value != nextHover) {
      _toolHover.value = nextHover;
    }
  }

  /// Hides only the proportional Pen / Highlighter / Lasso hover cursor (e.g.
  /// on `PointerDown` while actively writing).
  void clearToolHover() {
    if (_toolHover.value != null) {
      _toolHover.value = null;
    }
  }

  /// Clears any active hover-only eraser cursor, polyline rubber-band hover, or
  /// proportional tool hover cursor.
  void clear() {
    _clearEraserHoverOnly();
    _clearPolylineHoverOnly();
    clearToolHover();
  }

  void dispose() {
    clear();
    _toolHover.dispose();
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
