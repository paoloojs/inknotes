// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';

export 'tool_hover_cursor_painter.dart';

/// Visual archetype rendered by [ToolHoverCursorPainter].
enum ToolHoverCursorKind { pen, highlighter, lasso, laser }

/// Immutable viewport-space snapshot describing the hover cursor indicator for
/// Pen, Highlighter, Lasso, and Laser tools.
///
/// Driven exclusively through a `ValueNotifier<ToolHoverCursorState?>` wired
/// into [ToolHoverCursorPainter]'s `repaint` listenable so 120–240 Hz stylus
/// hover updates cause zero widget rebuilds and zero `setState()` calls.
final class ToolHoverCursorState {
  const ToolHoverCursorState({
    required this.viewportPosition,
    required this.kind,
    required this.baseWidth,
    required this.zoom,
    required this.colorArgb,
    required this.isDarkBackground,
    this.highlighterTip = HighlighterTip.round,
    this.pageRotationQuarterTurns = 0,
    this.pageIndex,
  });

  final Offset viewportPosition;
  final ToolHoverCursorKind kind;
  final double baseWidth;
  final double zoom;
  final int colorArgb;
  final bool isDarkBackground;
  final HighlighterTip highlighterTip;
  final int pageRotationQuarterTurns;
  final int? pageIndex;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ToolHoverCursorState &&
          viewportPosition == other.viewportPosition &&
          kind == other.kind &&
          baseWidth == other.baseWidth &&
          zoom == other.zoom &&
          colorArgb == other.colorArgb &&
          isDarkBackground == other.isDarkBackground &&
          highlighterTip == other.highlighterTip &&
          pageRotationQuarterTurns == other.pageRotationQuarterTurns &&
          pageIndex == other.pageIndex);

  @override
  int get hashCode => Object.hash(
    viewportPosition,
    kind,
    baseWidth,
    zoom,
    colorArgb,
    isDarkBackground,
    highlighterTip,
    pageRotationQuarterTurns,
    pageIndex,
  );
}

/// Pure geometry and color-resolution helpers for proportional hover cursors.
abstract final class ToolHoverCursorGeometry {
  /// Minimum readable screen diameter (in logical dp) for fine pen nibs.
  static const double minReadableDiameterDp = 4.0;

  /// Compact radius (in logical dp) for the Lasso hover ring/reticle.
  static const double lassoRingRadiusDp = 7.0;

  /// Compact radius (in logical dp) for the Laser hover reticle.
  static const double laserReticleRadiusDp = 5.0;

  /// Chisel nib tilt angle matching `HighlighterTipGeometry.chiselAngleDegrees`.
  static const double chiselAngleRadians =
      HighlighterTipGeometry.chiselAngleDegrees * math.pi / 180.0;

  static const double _chiselThicknessRatio = 0.22;
  static const double _rectangleAspectRatio = 0.45;
  static const int _lassoAccentArgb = 0xFF2563EB;
  static const int _laserAccentArgb = 0xFFEF4444;

  /// Returns whether [toolState] should display a proportional tool hover
  /// cursor (Pen, Highlighter, Lasso, or Laser — Eraser and Polyline keep
  /// their dedicated existing hover overlays).
  static bool supportsToolHover(EditorToolState toolState) {
    if (toolState.readOnlyMode) return false;
    return toolState.isPenActive ||
        toolState.activeMode == EditorActiveMode.highlighter ||
        toolState.activeMode == EditorActiveMode.lasso ||
        toolState.activeMode == EditorActiveMode.laser;
  }

  /// Computes the scaled hover diameter in viewport dp: `max(minDiameterDp, baseWidth * zoom)`.
  static double scaledDiameterDp({
    required double baseWidth,
    required double zoom,
    double minDiameterDp = minReadableDiameterDp,
  }) {
    final safeWidth = baseWidth.isFinite && baseWidth > 0.0 ? baseWidth : 0.0;
    final safeZoom = zoom.isFinite && zoom > 0.0 ? zoom : 1.0;
    final scaled = safeWidth * safeZoom;
    return math.max(minDiameterDp, scaled);
  }

  /// Computes the viewport-space footprint dimensions and rotation angle for a
  /// highlighter hover cursor matching [tip] and [pageRotationQuarterTurns].
  static ({double widthDp, double heightDp, double angleRadians})
  highlighterFootprintDp({
    required double baseWidth,
    required double zoom,
    required HighlighterTip tip,
    int pageRotationQuarterTurns = 0,
  }) {
    final majorDp = scaledDiameterDp(baseWidth: baseWidth, zoom: zoom);
    final quarterTurns = ((pageRotationQuarterTurns % 4) + 4) % 4;
    final pageRotRad = quarterTurns * (math.pi / 2.0);
    return switch (tip) {
      HighlighterTip.round => (
        widthDp: majorDp,
        heightDp: majorDp,
        angleRadians: 0.0,
      ),
      HighlighterTip.chisel => (
        widthDp: math.max(2.4, majorDp * _chiselThicknessRatio),
        heightDp: majorDp,
        angleRadians: chiselAngleRadians + pageRotRad,
      ),
      HighlighterTip.rectangle => (
        widthDp: math.max(3.2, majorDp * _rectangleAspectRatio),
        heightDp: majorDp,
        angleRadians: pageRotRad,
      ),
    };
  }

  /// Resolves the active pen preview color, honoring adaptive theme/paper ink.
  static int resolvePenPreviewColorArgb({
    required EditorToolState toolState,
    required bool isDarkBackground,
  }) {
    if (toolState.penColorFollowsTheme) {
      return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
    }
    return 0xFF000000 | (toolState.penColorArgb & 0x00FFFFFF);
  }

  /// Resolves the OKLCH-calibrated highlighter tint matching the canvas
  /// compositor for [isDarkBackground].
  static int resolveHighlighterPreviewColorArgb({
    required EditorToolState toolState,
    required bool isDarkBackground,
  }) => OklchHighlighterColor.calibrateTintArgb(
    toolState.highlighterColorArgb,
    isDarkBackground: isDarkBackground,
  );

  /// Builds a [ToolHoverCursorState] for [toolState] at [viewportPosition], or
  /// returns `null` when read-only or when the active tool does not use the
  /// proportional tool hover cursor.
  static ToolHoverCursorState? fromToolState({
    required Offset viewportPosition,
    required EditorToolState toolState,
    required double zoom,
    required bool isDarkBackground,
    int pageRotationQuarterTurns = 0,
    int? pageIndex,
  }) {
    if (!supportsToolHover(toolState)) return null;
    final safeZoom = zoom.isFinite && zoom > 0.0 ? zoom : 1.0;
    final normalizedTurns = ((pageRotationQuarterTurns % 4) + 4) % 4;

    if (toolState.isPenActive) {
      final style = toolState.toStrokeStyle();
      return ToolHoverCursorState(
        viewportPosition: viewportPosition,
        kind: ToolHoverCursorKind.pen,
        baseWidth: style.baseWidth,
        zoom: safeZoom,
        colorArgb: resolvePenPreviewColorArgb(
          toolState: toolState,
          isDarkBackground: isDarkBackground,
        ),
        isDarkBackground: isDarkBackground,
        pageRotationQuarterTurns: normalizedTurns,
        pageIndex: pageIndex,
      );
    }

    if (toolState.activeMode == EditorActiveMode.highlighter) {
      return ToolHoverCursorState(
        viewportPosition: viewportPosition,
        kind: ToolHoverCursorKind.highlighter,
        baseWidth: toolState.highlighterWidth,
        zoom: safeZoom,
        colorArgb: resolveHighlighterPreviewColorArgb(
          toolState: toolState,
          isDarkBackground: isDarkBackground,
        ),
        isDarkBackground: isDarkBackground,
        highlighterTip: toolState.highlighterTip,
        pageRotationQuarterTurns: normalizedTurns,
        pageIndex: pageIndex,
      );
    }

    if (toolState.activeMode == EditorActiveMode.lasso) {
      return ToolHoverCursorState(
        viewportPosition: viewportPosition,
        kind: ToolHoverCursorKind.lasso,
        baseWidth: lassoRingRadiusDp * 2.0,
        zoom: safeZoom,
        colorArgb: _lassoAccentArgb,
        isDarkBackground: isDarkBackground,
        pageRotationQuarterTurns: normalizedTurns,
        pageIndex: pageIndex,
      );
    }

    if (toolState.activeMode == EditorActiveMode.laser) {
      return ToolHoverCursorState(
        viewportPosition: viewportPosition,
        kind: ToolHoverCursorKind.laser,
        baseWidth: laserReticleRadiusDp * 2.0,
        zoom: safeZoom,
        colorArgb: _laserAccentArgb,
        isDarkBackground: isDarkBackground,
        pageRotationQuarterTurns: normalizedTurns,
        pageIndex: pageIndex,
      );
    }

    return null;
  }
}
