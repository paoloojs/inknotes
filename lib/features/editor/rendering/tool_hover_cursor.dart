// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';

/// Visual archetype rendered by [ToolHoverCursorPainter].
enum ToolHoverCursorKind { pen, highlighter, lasso }

/// Immutable viewport-space snapshot describing the hover cursor indicator for
/// Pen, Highlighter, and Lasso tools.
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
  });

  final Offset viewportPosition;
  final ToolHoverCursorKind kind;
  final double baseWidth;
  final double zoom;
  final int colorArgb;
  final bool isDarkBackground;
  final HighlighterTip highlighterTip;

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
          highlighterTip == other.highlighterTip);

  @override
  int get hashCode => Object.hash(
    viewportPosition,
    kind,
    baseWidth,
    zoom,
    colorArgb,
    isDarkBackground,
    highlighterTip,
  );
}

/// Pure geometry and color-resolution helpers for proportional hover cursors.
abstract final class ToolHoverCursorGeometry {
  /// Minimum readable screen diameter (in logical dp) for fine pen nibs.
  static const double minReadableDiameterDp = 4.0;

  /// Compact radius (in logical dp) for the Lasso hover ring/reticle.
  static const double lassoRingRadiusDp = 7.0;

  /// Chisel nib tilt angle matching `HighlighterTipGeometry.chiselAngleDegrees`.
  static const double chiselAngleRadians =
      HighlighterTipGeometry.chiselAngleDegrees * math.pi / 180.0;

  static const double _chiselThicknessRatio = 0.22;
  static const double _rectangleAspectRatio = 0.45;
  static const int _lassoAccentArgb = 0xFF2563EB;

  /// Returns whether [toolState] should display a proportional tool hover
  /// cursor (Pen, Highlighter, or Lasso — Eraser and Polyline keep their
  /// dedicated existing hover overlays).
  static bool supportsToolHover(EditorToolState toolState) {
    if (toolState.readOnlyMode) return false;
    return toolState.isPenActive ||
        toolState.activeMode == EditorActiveMode.highlighter ||
        toolState.activeMode == EditorActiveMode.lasso;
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
  /// highlighter hover cursor matching [tip].
  static ({double widthDp, double heightDp, double angleRadians})
  highlighterFootprintDp({
    required double baseWidth,
    required double zoom,
    required HighlighterTip tip,
  }) {
    final majorDp = scaledDiameterDp(baseWidth: baseWidth, zoom: zoom);
    return switch (tip) {
      HighlighterTip.round => (
        widthDp: majorDp,
        heightDp: majorDp,
        angleRadians: 0.0,
      ),
      HighlighterTip.chisel => (
        widthDp: math.max(2.4, majorDp * _chiselThicknessRatio),
        heightDp: majorDp,
        angleRadians: chiselAngleRadians,
      ),
      HighlighterTip.rectangle => (
        widthDp: math.max(3.2, majorDp * _rectangleAspectRatio),
        heightDp: majorDp,
        angleRadians: 0.0,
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
  }) {
    if (!supportsToolHover(toolState)) return null;
    final safeZoom = zoom.isFinite && zoom > 0.0 ? zoom : 1.0;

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
      );
    }

    return null;
  }
}

/// Ultra-lightweight `CustomPainter` rendering the proportional hover cursor
/// for Pen, Highlighter, and Lasso directly in viewport coordinates with zero
/// widget rebuilds.
final class ToolHoverCursorPainter extends CustomPainter {
  ToolHoverCursorPainter({required this.cursorListenable})
    : super(repaint: cursorListenable);

  final ValueListenable<ToolHoverCursorState?> cursorListenable;

  static const Color _darkRingColor = Color(0xFF0F172A);

  @override
  void paint(Canvas canvas, Size size) {
    final state = cursorListenable.value;
    if (state == null) return;
    final pos = state.viewportPosition;
    if (!pos.dx.isFinite || !pos.dy.isFinite) return;

    switch (state.kind) {
      case ToolHoverCursorKind.pen:
        _paintPenCursor(canvas, pos, state);
      case ToolHoverCursorKind.highlighter:
        _paintHighlighterCursor(canvas, pos, state);
      case ToolHoverCursorKind.lasso:
        _paintLassoCursor(canvas, pos, state);
    }
  }

  void _paintPenCursor(Canvas canvas, Offset center, ToolHoverCursorState s) {
    final diameter = ToolHoverCursorGeometry.scaledDiameterDp(
      baseWidth: s.baseWidth,
      zoom: s.zoom,
    );
    final radius = diameter * 0.5;
    final penColor = Color(s.colorArgb);

    // Subtle hint of active pen ink color inside the nib footprint.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = penColor.withValues(alpha: 0.24)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Dual high-contrast outline (outer dark + inner light) so the ring stays
    // razor-sharp over both light paper and dark paper / PDFs.
    canvas.drawCircle(
      center,
      radius + 0.65,
      Paint()
        ..color = _darkRingColor.withValues(alpha: 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center,
      math.max(0.8, radius - 0.35),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05
        ..isAntiAlias = true,
    );

    // Subtle colored ring on larger nibs so ink color reads at a glance.
    if (diameter >= 9.0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = penColor.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..isAntiAlias = true,
      );
    }
  }

  void _paintHighlighterCursor(
    Canvas canvas,
    Offset center,
    ToolHoverCursorState s,
  ) {
    final fp = ToolHoverCursorGeometry.highlighterFootprintDp(
      baseWidth: s.baseWidth,
      zoom: s.zoom,
      tip: s.highlighterTip,
    );
    final tint = Color(s.colorArgb);
    final fillPaint = Paint()
      ..color = tint.withValues(alpha: s.isDarkBackground ? 0.42 : 0.50)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final outerStroke = Paint()
      ..color = _darkRingColor.withValues(alpha: 0.76)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..isAntiAlias = true;
    final innerStroke = Paint()
      ..color = Colors.white.withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..isAntiAlias = true;

    if (s.highlighterTip == HighlighterTip.round) {
      final radius = fp.heightDp * 0.5;
      canvas.drawCircle(center, radius, fillPaint);
      canvas.drawCircle(center, radius + 0.6, outerStroke);
      canvas.drawCircle(center, math.max(1.0, radius - 0.4), innerStroke);
      return;
    }

    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (fp.angleRadians != 0.0) {
      canvas.rotate(fp.angleRadians);
    }
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: fp.widthDp,
      height: fp.heightDp,
    );
    final outerRect = rect.inflate(0.55);
    final innerRect = rect.deflate(0.35);
    canvas.drawRect(rect, fillPaint);
    canvas.drawRect(outerRect, outerStroke);
    if (innerRect.width > 0.6 && innerRect.height > 0.6) {
      canvas.drawRect(innerRect, innerStroke);
    }
    canvas.restore();
  }

  void _paintLassoCursor(Canvas canvas, Offset center, ToolHoverCursorState s) {
    const r = ToolHoverCursorGeometry.lassoRingRadiusDp;
    final accent = Color(s.colorArgb);

    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = accent.withValues(alpha: 0.09)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // High-contrast halo + segmented dashed blue ring (matching Lasso marquee).
    canvas.drawCircle(
      center,
      r + 0.6,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..isAntiAlias = true,
    );

    const dashCount = 6;
    const step = (math.pi * 2.0) / dashCount;
    const sweep = step * 0.56;
    final dashPaint = Paint()
      ..color = accent.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final arcRect = Rect.fromCircle(center: center, radius: r);
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(arcRect, i * step, sweep, false, dashPaint);
    }

    // Compact dual-contrast 2.2 dp center reticle.
    const crossHalf = 2.2;
    final haloPaint = Paint()
      ..color = _darkRingColor.withValues(alpha: 0.85)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final corePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.95)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(center.dx - crossHalf, center.dy),
      Offset(center.dx + crossHalf, center.dy),
      haloPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - crossHalf),
      Offset(center.dx, center.dy + crossHalf),
      haloPaint,
    );
    canvas.drawLine(
      Offset(center.dx - crossHalf, center.dy),
      Offset(center.dx + crossHalf, center.dy),
      corePaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - crossHalf),
      Offset(center.dx, center.dy + crossHalf),
      corePaint,
    );
  }

  @override
  bool shouldRepaint(covariant ToolHoverCursorPainter oldDelegate) =>
      oldDelegate.cursorListenable != cursorListenable;
}

/// Zero-rebuild overlay wrapper mounting [ToolHoverCursorPainter] inside an
/// isolated [RepaintBoundary] and [IgnorePointer].
class ToolHoverCursorOverlay extends StatelessWidget {
  const ToolHoverCursorOverlay({super.key, required this.cursorListenable});

  final ValueListenable<ToolHoverCursorState?> cursorListenable;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: ToolHoverCursorPainter(
                cursorListenable: cursorListenable,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
