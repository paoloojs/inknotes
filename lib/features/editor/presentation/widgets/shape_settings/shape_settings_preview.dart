// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/ink_engine/ink_engine.dart';
import '../../../domain/page_objects.dart';
import '../../../rendering/shape_object_painter.dart';

/// Maps a [PresetShapeKind] to its Material toolbar icon.
IconData shapeIconForKind(PresetShapeKind kind) => switch (kind) {
  PresetShapeKind.line => Icons.show_chart_rounded,
  PresetShapeKind.arrow => Icons.arrow_forward_rounded,
  PresetShapeKind.parabola => Icons.timeline_rounded,
  PresetShapeKind.square => Icons.crop_square_rounded,
  PresetShapeKind.roundedRect => Icons.rounded_corner_rounded,
  PresetShapeKind.circle => Icons.circle_outlined,
  PresetShapeKind.triangle => Icons.change_history_rounded,
  PresetShapeKind.rightTriangle => Icons.signal_cellular_0_bar_rounded,
  PresetShapeKind.diamond => Icons.diamond_outlined,
  PresetShapeKind.pentagon => Icons.pentagon_outlined,
  PresetShapeKind.hexagon => Icons.hexagon_outlined,
  PresetShapeKind.cartesianAxes => Icons.stacked_line_chart_rounded,
  PresetShapeKind.cuboid => Icons.view_in_ar_rounded,
  PresetShapeKind.squarePyramid => Icons.details_rounded,
  PresetShapeKind.triangularPrism => Icons.change_history_rounded,
  PresetShapeKind.sphere => Icons.language_rounded,
  PresetShapeKind.cone => Icons.filter_list_rounded,
  PresetShapeKind.cylinder => Icons.storage_rounded,
  PresetShapeKind.hollowCylinder => Icons.donut_large_rounded,
  PresetShapeKind.paraboloid => Icons.architecture_rounded,
  PresetShapeKind.frustum => Icons.category_outlined,
  PresetShapeKind.vector => Icons.north_east_rounded,
  PresetShapeKind.curlyBracket => Icons.data_object_rounded,
  PresetShapeKind.polyline => Icons.polyline_rounded,
};

/// Returns the initial 2D (`0`) or 3D (`1`) pager page index for [kind].
int initialShapeGridPageForKind(PresetShapeKind kind) => kind.is3D ? 1 : 0;

/// Resolves the preview stroke ARGB color so dark-ink and adaptive-ink shapes
/// remain legible on the dark popover preview canvas.
int resolveShapePreviewStrokeArgb({
  required bool followsTheme,
  required int strokeColorArgb,
}) {
  if (followsTheme || strokeColorArgb == 0xFF1A1D24) {
    return 0xFFF1F5F9;
  }
  return strokeColorArgb;
}

/// Computes the responsive maximum popover width clamped to `[240.0, 420.0]`.
double computeShapePopoverMaxWidth(double viewportWidth) =>
    (viewportWidth - 24).clamp(240.0, 420.0);

/// Live preview card rendered at the top of the shape settings popover.
class ShapeLivePreviewCard extends StatelessWidget {
  const ShapeLivePreviewCard({
    super.key,
    required this.kind,
    required this.strokeColorArgb,
    required this.strokeWidth,
    required this.fillColorArgb,
    required this.lineStyle,
    required this.cartesianAxesMode,
    required this.bracketOrientation,
    required this.polylineClosed,
  });

  final PresetShapeKind kind;
  final int strokeColorArgb;
  final double strokeWidth;
  final int? fillColorArgb;
  final StrokeLineType lineStyle;
  final CartesianAxesMode cartesianAxesMode;
  final CurlyBracketOrientation bracketOrientation;
  final bool polylineClosed;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('shape_live_preview'),
      height: 62,
      decoration: BoxDecoration(
        color: const Color(0xFF0E131B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF242D3E)),
      ),
      child: Center(
        child: SizedBox(
          width: 112,
          height: 48,
          child: CustomPaint(
            painter: ShapeMiniPainter(
              kind: kind,
              strokeColorArgb: strokeColorArgb,
              strokeWidth: strokeWidth,
              fillColorArgb: fillColorArgb,
              lineStyle: lineStyle,
              cartesianAxesMode: cartesianAxesMode,
              bracketOrientation: bracketOrientation,
              polylineClosed: polylineClosed,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact vector painter used by the live preview card and shape grid tiles.
class ShapeMiniPainter extends CustomPainter {
  const ShapeMiniPainter({
    required this.kind,
    required this.strokeColorArgb,
    required this.strokeWidth,
    this.fillColorArgb,
    this.lineStyle = StrokeLineType.solid,
    this.cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    this.bracketOrientation = CurlyBracketOrientation.left,
    this.polylineClosed = false,
  });

  final PresetShapeKind kind;
  final int strokeColorArgb;
  final double strokeWidth;
  final int? fillColorArgb;
  final StrokeLineType lineStyle;
  final CartesianAxesMode cartesianAxesMode;
  final CurlyBracketOrientation bracketOrientation;
  final bool polylineClosed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1.0 || size.height <= 1.0) return;
    ShapeVectorPainter.drawShape(
      canvas,
      bounds: Offset.zero & size,
      kind: kind,
      strokeColorArgb: strokeColorArgb,
      strokeWidth: strokeWidth,
      fillColorArgb: fillColorArgb,
      lineStyle: lineStyle,
      cartesianAxesMode: cartesianAxesMode,
      bracketOrientation: bracketOrientation,
      polylineClosed: polylineClosed,
    );
  }

  @override
  bool shouldRepaint(covariant ShapeMiniPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.strokeColorArgb != strokeColorArgb ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.fillColorArgb != fillColorArgb ||
      oldDelegate.lineStyle != lineStyle ||
      oldDelegate.cartesianAxesMode != cartesianAxesMode ||
      oldDelegate.bracketOrientation != bracketOrientation ||
      oldDelegate.polylineClosed != polylineClosed;
}
