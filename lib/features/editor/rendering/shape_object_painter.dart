import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/page_objects.dart';

/// Pure Flutter vector painter for [ShapePageObject] (square, circle, triangle,
/// diamond, arrow), used both for live drag preview and persisted page shapes.
abstract final class ShapeVectorPainter {
  static void drawShape(
    Canvas canvas, {
    required Rect bounds,
    required PresetShapeKind kind,
    required int strokeColorArgb,
    required double strokeWidth,
    int? fillColorArgb,
  }) {
    if (bounds.width < 1.0 && bounds.height < 1.0) return;

    final strokePaint = Paint()
      ..color = Color(strokeColorArgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final fillPaint = fillColorArgb != null
        ? (Paint()
          ..color = Color(fillColorArgb)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true)
        : null;

    final inset = (strokeWidth * 0.5).clamp(0.5, 12.0);
    final r = Rect.fromLTRB(
      bounds.left + inset,
      bounds.top + inset,
      math.max(bounds.left + inset + 1.0, bounds.right - inset),
      math.max(bounds.top + inset + 1.0, bounds.bottom - inset),
    );

    switch (kind) {
      case PresetShapeKind.square:
        final rr = RRect.fromRectAndRadius(r, const Radius.circular(2));
        if (fillPaint != null) canvas.drawRRect(rr, fillPaint);
        canvas.drawRRect(rr, strokePaint);

      case PresetShapeKind.circle:
        if (fillPaint != null) canvas.drawOval(r, fillPaint);
        canvas.drawOval(r, strokePaint);

      case PresetShapeKind.triangle:
        final path = Path()
          ..moveTo(r.center.dx, r.top)
          ..lineTo(r.right, r.bottom)
          ..lineTo(r.left, r.bottom)
          ..close();
        if (fillPaint != null) canvas.drawPath(path, fillPaint);
        canvas.drawPath(path, strokePaint);

      case PresetShapeKind.diamond:
        final path = Path()
          ..moveTo(r.center.dx, r.top)
          ..lineTo(r.right, r.center.dy)
          ..lineTo(r.center.dx, r.bottom)
          ..lineTo(r.left, r.center.dy)
          ..close();
        if (fillPaint != null) canvas.drawPath(path, fillPaint);
        canvas.drawPath(path, strokePaint);

      case PresetShapeKind.arrow:
        final start = Offset(r.left, r.center.dy);
        final end = Offset(r.right, r.center.dy);
        final headLen =
            math.min(math.max(10.0, strokeWidth * 4.5), r.width * 0.42);
        final headHalf =
            math.min(math.max(8.0, strokeWidth * 3.4), r.height * 0.45);
        final path = Path()
          ..moveTo(start.dx, start.dy)
          ..lineTo(end.dx, end.dy)
          ..moveTo(end.dx - headLen, end.dy - headHalf)
          ..lineTo(end.dx, end.dy)
          ..lineTo(end.dx - headLen, end.dy + headHalf);
        canvas.drawPath(path, strokePaint);
    }
  }
}

/// CustomPainter wrapper for a single [ShapePageObject] inside `PageObjectsLayer`.
final class SingleShapeObjectPainter extends CustomPainter {
  const SingleShapeObjectPainter({
    required this.shape,
    this.isDarkBackground = false,
  });

  final ShapePageObject shape;
  final bool isDarkBackground;

  @override
  void paint(Canvas canvas, Size size) {
    ShapeVectorPainter.drawShape(
      canvas,
      bounds: Offset.zero & size,
      kind: shape.shapeKind,
      strokeColorArgb:
          shape.resolvedStrokeColorArgb(isDarkBackground: isDarkBackground),
      strokeWidth: shape.strokeWidth,
      fillColorArgb: shape.fillColorArgb,
    );
  }

  @override
  bool shouldRepaint(covariant SingleShapeObjectPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.isDarkBackground != isDarkBackground;
}
