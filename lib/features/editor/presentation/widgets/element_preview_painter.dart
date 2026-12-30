// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../elements/domain/reusable_element.dart';
import '../../domain/page_objects.dart';
import '../../rendering/shape_object_painter.dart';

/// Lightweight vector preview painter for a normalized [ReusableElement].
final class ElementPreviewPainter extends CustomPainter {
  const ElementPreviewPainter({
    required this.element,
    required this.isDarkPaper,
  });

  final ReusableElement element;
  final bool isDarkPaper;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const pad = 8.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final srcW = math.max(1.0, element.width);
    final srcH = math.max(1.0, element.height);

    final scale = math.min(availW / srcW, availH / srcH);
    final drawW = srcW * scale;
    final drawH = srcH * scale;
    final dx = pad + (availW - drawW) * 0.5;
    final dy = pad + (availH - drawH) * 0.5;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    final invScale = 1.0 / math.max(1e-4, scale);

    // 1. Simplified stroke preview (highlighters first, then pens).
    for (final pass in const <bool>[true, false]) {
      for (final stroke in element.strokes) {
        if (stroke.isEmpty || stroke.style.isHighlighter != pass) continue;
        final pts = stroke.points;
        final baseColor = Color(
          stroke.style.resolvedColorArgb(isDarkBackground: isDarkPaper),
        );
        final color = pass ? baseColor.withValues(alpha: 0.35) : baseColor;
        final width = math.max(stroke.style.baseWidth, 1.3 * invScale);

        if (pts.length == 1) {
          canvas.drawCircle(
            Offset(pts.first.x, pts.first.y),
            math.max(width * 0.5, 1.2 * invScale),
            Paint()..color = color,
          );
          continue;
        }
        final path = Path()..moveTo(pts.first.x, pts.first.y);
        final step = pts.length > 48 ? (pts.length / 48).ceil() : 1;
        for (var i = step; i < pts.length - 1; i += step) {
          path.lineTo(pts[i].x, pts[i].y);
        }
        path.lineTo(pts.last.x, pts.last.y);

        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..isAntiAlias = true,
        );
      }
    }

    // 2. Simplified page object previews.
    for (final obj in element.objects) {
      final rect = Rect.fromLTWH(obj.x, obj.y, obj.width, obj.height);
      switch (obj) {
        case final ShapePageObject shape:
          ShapeVectorPainter.drawShapeObject(
            canvas,
            shape,
            bounds: rect,
            isDarkBackground: isDarkPaper,
            applyRotation: true,
          );
        case final StickyNotePageObject sticky:
          final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
          canvas.drawRRect(
            rrect,
            Paint()..color = Color(sticky.noteColor.fillArgb),
          );
          canvas.drawRRect(
            rrect,
            Paint()
              ..color = Color(sticky.noteColor.borderArgb)
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.2, 1.0 * invScale),
          );
        case final TextPageObject textObj:
          final textColor = Color(
            textObj.resolvedColorArgb(isDarkBackground: isDarkPaper),
          );
          final fill = textObj.backgroundColorValue != null
              ? Color(textObj.backgroundColorValue!)
              : textColor.withValues(alpha: 0.14);
          final border = textObj.borderColorValue != null
              ? Color(textObj.borderColorValue!)
              : textColor.withValues(alpha: 0.55);
          canvas.drawRect(rect, Paint()..color = fill);
          canvas.drawRect(
            rect,
            Paint()
              ..color = border
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, 0.9 * invScale),
          );
        case final EquationPageObject eq:
          final eqColor = Color(
            eq.resolvedColorArgb(isDarkBackground: isDarkPaper),
          );
          canvas.drawRect(
            rect,
            Paint()..color = eqColor.withValues(alpha: 0.14),
          );
          canvas.drawRect(
            rect,
            Paint()
              ..color = eqColor.withValues(alpha: 0.72)
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, 0.9 * invScale),
          );
        case ImagePageObject _:
          canvas.drawRect(
            rect,
            Paint()..color = const Color(0xFF0EA5E9).withValues(alpha: 0.22),
          );
          canvas.drawRect(
            rect,
            Paint()
              ..color = const Color(0xFF0284C7).withValues(alpha: 0.75)
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, 0.9 * invScale),
          );
        case final TapePageObject tape:
          final c = Color(tape.colorArgb);
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(6)),
            Paint()..color = c.withValues(alpha: tape.isRevealed ? 0.20 : 0.85),
          );
        case final InternalLinkPageObject link:
          final c = Color(link.colorArgb);
          final rr = RRect.fromRectAndRadius(rect, const Radius.circular(8));
          canvas.drawRRect(rr, Paint()..color = c.withValues(alpha: 0.22));
          canvas.drawRRect(
            rr,
            Paint()
              ..color = c
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.2, 1.0 * invScale),
          );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ElementPreviewPainter oldDelegate) =>
      oldDelegate.element.id != element.id ||
      oldDelegate.element.updatedAt != element.updatedAt ||
      oldDelegate.isDarkPaper != isDarkPaper;
}
