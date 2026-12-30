// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/viewport_controller.dart';
import '../tool_hover_cursor.dart';
import 'cross_page_pointer_handoff.dart';

/// Shared hover-only cursor controller managing polyline rubber-band hover,
/// eraser hover previews, and proportional Pen / Highlighter / Lasso / Laser
/// hover cursors across multi-page surfaces with zero widget rebuilds.
final class CanvasHoverCursorController {
  EditorPageSession? _hoveredEraserPage;
  EditorPageSession? _hoveredPolylinePage;
  final ValueNotifier<ToolHoverCursorState?> _toolHover =
      ValueNotifier<ToolHoverCursorState?>(null);
  final ValueNotifier<int?> _hoveredPageIndex = ValueNotifier<int?>(null);

  /// Viewport-space hover state for Pen, Highlighter, Lasso, and Laser tools,
  /// wired directly to [ToolHoverCursorPainter] so 120–240 Hz hover causes
  /// zero widget `setState()` rebuilds.
  ValueListenable<ToolHoverCursorState?> get toolHoverListenable => _toolHover;

  ToolHoverCursorState? get currentToolHover => _toolHover.value;

  /// Dynamic page index currently under the hovering pointer (`null` when in a
  /// page gap, outside the strip/spread, read-only, panning, or exited).
  ValueListenable<int?> get hoveredPageIndexListenable => _hoveredPageIndex;

  int? get hoveredPageIndex => _hoveredPageIndex.value;

  /// Updates polyline, eraser, or proportional tool hover preview for [event]
  /// under [effectiveToolState], resolving the exact target page dynamically
  /// and clearing stale hover state across page boundaries, gaps, read-only
  /// mode, panning, or exit.
  void updateHover({
    required PointerHoverEvent event,
    required EditorToolState effectiveToolState,
    required bool hasPages,
    required bool isMousePanning,
    required Offset Function(Offset viewportPos) viewportToSurface,
    bool isWhiteboard = false,
    List<PageSlot>? slots,
    PageSlot? Function(Offset surfacePos, {required double edgeSlop})? findSlot,
    double Function(EditorToolState toolState)? eraserEdgeSlop,
    double zoom = 1.0,
  }) {
    if (!hasPages || effectiveToolState.readOnlyMode || isMousePanning) {
      clear();
      return;
    }

    final surfacePos = viewportToSurface(event.localPosition);
    final targetSlot = slots != null
        ? CrossPageBorderGeometry.findStrictSlot(
            slots,
            surfacePos,
            isWhiteboard: isWhiteboard,
          )
        : findSlot?.call(surfacePos, edgeSlop: 0.0);
    if (targetSlot == null) {
      clear();
      return;
    }

    _setHoveredPageIndex(targetSlot.index);
    final page = targetSlot.page;
    final rawPagePos = ViewportController.stripToPage(surfacePos, targetSlot);
    final pagePos = isWhiteboard || page.isWhiteboard
        ? rawPagePos
        : CrossPageBorderGeometry.clampToPage(
            rawPagePos,
            page.width,
            page.height,
          );

    final showPolylineHover =
        effectiveToolState.activeMode == EditorActiveMode.shape &&
        effectiveToolState.selectedShapeKind == PresetShapeKind.polyline;
    if (showPolylineHover) {
      _clearEraserHoverOnly();
      clearToolHover();
      if (_hoveredPolylinePage != null && _hoveredPolylinePage != page) {
        _clearPolylineHoverOnly();
      }
      _hoveredPolylinePage = page;
      if (!page.canvasController.isDisposed) {
        page.canvasController.polylineDraft.updateHover(pagePos);
      }
      return;
    }

    _clearPolylineHoverOnly();

    final showEraserHover =
        effectiveToolState.activeMode == EditorActiveMode.strokeEraser ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (showEraserHover) {
      clearToolHover();
      if (_hoveredEraserPage != null && _hoveredEraserPage != page) {
        _clearEraserHoverOnly();
      }
      _hoveredEraserPage = page;
      if (!page.canvasController.isDisposed) {
        page.canvasController.updateEraserHover(
          pagePos,
          radius: effectiveToolState.eraserRadius,
          mode: effectiveToolState.eraserMode,
        );
      }
      return;
    }

    _clearEraserHoverOnly();

    if (!ToolHoverCursorGeometry.supportsToolHover(effectiveToolState)) {
      clearToolHover();
      return;
    }

    final effectiveDarkSurface =
        page.isDarkBackground ||
        (page.hasPdf &&
            effectiveToolState.pdfReadingFilter == PdfReadingFilter.night);
    final nextHover = ToolHoverCursorGeometry.fromToolState(
      viewportPosition: event.localPosition,
      toolState: effectiveToolState,
      zoom: zoom,
      isDarkBackground: effectiveDarkSurface,
      pageRotationQuarterTurns: page.rotationQuarterTurns,
      pageIndex: targetSlot.index,
    );
    if (_toolHover.value != nextHover) {
      _toolHover.value = nextHover;
    }
  }

  /// Hides only the proportional Pen / Highlighter / Lasso / Laser hover
  /// cursor (e.g. on `PointerDown` while actively writing).
  void clearToolHover() {
    if (_toolHover.value != null) {
      _toolHover.value = null;
    }
  }

  /// Clears any active hover-only eraser cursor, polyline rubber-band hover,
  /// proportional tool hover cursor, and hovered page target.
  void clear() {
    _clearEraserHoverOnly();
    _clearPolylineHoverOnly();
    clearToolHover();
    _setHoveredPageIndex(null);
  }

  void dispose() {
    clear();
    _toolHover.dispose();
    _hoveredPageIndex.dispose();
  }

  void _setHoveredPageIndex(int? index) {
    if (_hoveredPageIndex.value != index) {
      _hoveredPageIndex.value = index;
    }
  }

  void _clearEraserHoverOnly() {
    final prev = _hoveredEraserPage;
    if (prev == null) return;
    _hoveredEraserPage = null;
    if (!prev.canvasController.isDisposed) {
      prev.canvasController.clearEraserHover();
    }
  }

  void _clearPolylineHoverOnly() {
    final prev = _hoveredPolylinePage;
    if (prev == null) return;
    _hoveredPolylinePage = null;
    if (!prev.canvasController.isDisposed) {
      prev.canvasController.polylineDraft.updateHover(null);
    }
  }
}
