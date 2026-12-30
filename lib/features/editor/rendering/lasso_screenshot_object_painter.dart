// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/text/bidi_text_utils.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../presentation/widgets/page_objects/text/rich_text_editing_controller.dart';
import 'latex_painter.dart';

/// Stateless helper painting world-space whiteboard backgrounds and interactive
/// [PageObject]s into offscreen `Canvas` recordings for [LassoScreenshotService].
abstract final class LassoScreenshotObjectPainter {
  /// Paints a world-anchored infinite whiteboard background + template over
  /// [worldRect] (handling arbitrary negative or distant positive coordinates).
  static void paintWhiteboardBackground(
    Canvas canvas, {
    required Rect worldRect,
    required PageStyle style,
  }) {
    canvas.drawRect(
      worldRect,
      Paint()..color = Color(style.backgroundColorArgb),
    );
    final lineColor = style.isDark
        ? const Color(0xFF475569).withValues(alpha: 0.55)
        : const Color(0xFFCBD5E1).withValues(alpha: 0.85);
    final dotColor = style.isDark
        ? const Color(0xFF64748B).withValues(alpha: 0.72)
        : const Color(0xFF94A3B8).withValues(alpha: 0.65);

    switch (style.template) {
      case PaperTemplate.blank:
        return;
      case PaperTemplate.dotted:
        const step = 22.0;
        final paint = Paint()
          ..color = dotColor
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;
        final minIx = (worldRect.left / step).floor();
        final maxIx = (worldRect.right / step).ceil();
        final minIy = (worldRect.top / step).floor();
        final maxIy = (worldRect.bottom / step).ceil();
        for (var iy = minIy; iy <= maxIy; iy++) {
          for (var ix = minIx; ix <= maxIx; ix++) {
            canvas.drawCircle(Offset(ix * step, iy * step), 1.0, paint);
          }
        }
      case PaperTemplate.grid:
        _paintWorldGrid(canvas, worldRect, step: 20.0, color: lineColor);
      case PaperTemplate.gridSmall:
        _paintWorldGrid(canvas, worldRect, step: 14.0, color: lineColor);
      case PaperTemplate.engineeringGrid:
        _paintWorldGrid(canvas, worldRect, step: 14.173, color: lineColor);
      case PaperTemplate.lined:
      case PaperTemplate.cornell:
        _paintWorldLines(canvas, worldRect, step: 24.0, color: lineColor);
      case PaperTemplate.linedWide:
        _paintWorldLines(canvas, worldRect, step: 32.0, color: lineColor);
      case PaperTemplate.hexagonal:
      case PaperTemplate.isometric:
        _paintWorldGrid(canvas, worldRect, step: 20.0, color: lineColor);
    }
  }

  static void _paintWorldGrid(
    Canvas canvas,
    Rect worldRect, {
    required double step,
    required Color color,
  }) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.65
      ..isAntiAlias = true;
    final minIx = (worldRect.left / step).floor();
    final maxIx = (worldRect.right / step).ceil();
    for (var ix = minIx; ix <= maxIx; ix++) {
      final x = ix * step;
      canvas.drawLine(
        Offset(x, worldRect.top),
        Offset(x, worldRect.bottom),
        paint,
      );
    }
    _paintWorldLines(canvas, worldRect, step: step, color: color);
  }

  static void _paintWorldLines(
    Canvas canvas,
    Rect worldRect, {
    required double step,
    required Color color,
  }) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.70
      ..isAntiAlias = true;
    final minIy = (worldRect.top / step).floor();
    final maxIy = (worldRect.bottom / step).ceil();
    for (var iy = minIy; iy <= maxIy; iy++) {
      final y = iy * step;
      canvas.drawLine(
        Offset(worldRect.left, y),
        Offset(worldRect.right, y),
        paint,
      );
    }
  }

  static void withObjectRotation(
    Canvas canvas,
    PageObject obj,
    VoidCallback draw,
  ) {
    if (obj.rotationRadians.abs() <= 1e-6) {
      draw();
      return;
    }
    final cx = obj.x + obj.width * 0.5;
    final cy = obj.y + obj.height * 0.5;
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(obj.rotationRadians);
    canvas.translate(-cx, -cy);
    draw();
    canvas.restore();
  }

  static void paintTextObject(
    Canvas canvas,
    TextPageObject textObj,
    bool isDarkBackground,
  ) {
    final hasBoxChrome =
        textObj.backgroundColorValue != null ||
        textObj.borderColorValue != null;
    if (textObj.text.isEmpty && !hasBoxChrome) return;
    withObjectRotation(canvas, textObj, () {
      final rect = Rect.fromLTWH(
        textObj.x,
        textObj.y,
        textObj.width,
        textObj.height,
      );
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
      if (textObj.backgroundColorValue != null) {
        canvas.drawRRect(
          rrect,
          Paint()..color = Color(textObj.backgroundColorValue!),
        );
      }
      if (textObj.borderColorValue != null) {
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = Color(textObj.borderColorValue!)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      if (textObj.text.isEmpty) return;
      final maxW = math.max(8.0, textObj.width - 12.0);
      final dir = TextBoxRichStyleHelper.resolveTextDirection(textObj);
      final painter = TextPainter(
        text: TextBoxRichStyleHelper.buildRichTextSpan(
          textObj,
          isDarkBackground: isDarkBackground,
        ),
        textAlign: TextBoxRichStyleHelper.resolveTextAlign(
          textObj.align,
          textDirection: dir,
        ),
        textDirection: dir,
      );
      try {
        painter.layout(minWidth: maxW, maxWidth: maxW);
        canvas.save();
        canvas.clipRRect(rrect);
        painter.paint(canvas, Offset(textObj.x + 6.0, textObj.y + 6.0));
        canvas.restore();
      } finally {
        painter.dispose();
      }
    });
  }

  static void paintStickyNote(Canvas canvas, StickyNotePageObject sticky) {
    withObjectRotation(canvas, sticky, () {
      final rect = Rect.fromLTWH(
        sticky.x,
        sticky.y,
        sticky.width,
        sticky.height,
      );
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
      canvas.drawRRect(
        rrect,
        Paint()..color = Color(sticky.noteColor.fillArgb),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = Color(sticky.noteColor.borderArgb).withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      if (sticky.text.isNotEmpty) {
        final maxW = math.max(8.0, sticky.width - 16.0);
        final painter = TextPainter(
          text: TextSpan(
            text: sticky.text,
            style: TextStyle(
              fontSize: sticky.fontSize,
              color: const Color(0xFF0F172A),
              height: 1.32,
            ),
          ),
          textDirection: detectTextDirection(sticky.text),
        );
        try {
          painter.layout(minWidth: maxW, maxWidth: maxW);
          canvas.save();
          canvas.clipRRect(rrect);
          painter.paint(canvas, Offset(sticky.x + 8.0, sticky.y + 22.0));
          canvas.restore();
        } finally {
          painter.dispose();
        }
      }
    });
  }

  static void paintEquationObject(
    Canvas canvas,
    EquationPageObject eq,
    bool isDarkBackground,
  ) {
    if (eq.latex.trim().isEmpty) return;
    withObjectRotation(canvas, eq, () {
      final bounds = Rect.fromLTWH(
        eq.x + 6.0,
        eq.y + 6.0,
        math.max(4.0, eq.width - 12.0),
        math.max(4.0, eq.height - 12.0),
      );
      LatexCanvasRenderer.paint(
        canvas,
        bounds,
        latex: eq.latex,
        fontSize: eq.fontSizePt,
        color: Color(eq.resolvedColorArgb(isDarkBackground: isDarkBackground)),
      );
    });
  }

  static void paintTapeObject(Canvas canvas, TapePageObject tape) {
    withObjectRotation(canvas, tape, () {
      final rect = Rect.fromLTWH(tape.x, tape.y, tape.width, tape.height);
      final radius = Radius.circular(
        math.min(6.0, math.min(tape.width, tape.height) * 0.25),
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);
      final baseColor = Color(tape.colorArgb);
      final isDarkFill =
          ThemeData.estimateBrightnessForColor(baseColor) == Brightness.dark;
      final fgColor = isDarkFill ? Colors.white : const Color(0xFF0F172A);

      if (!tape.isRevealed) {
        canvas.drawRRect(
          rrect,
          Paint()..color = baseColor.withValues(alpha: 0.94),
        );
        canvas.save();
        canvas.clipRRect(rrect);
        final hatchPaint = Paint()
          ..color = fgColor.withValues(alpha: 0.13)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..isAntiAlias = true;
        const step = 10.0;
        for (var dx = -tape.height; dx < tape.width + tape.height; dx += step) {
          canvas.drawLine(
            Offset(tape.x + dx, tape.y + tape.height),
            Offset(tape.x + dx + tape.height, tape.y),
            hatchPaint,
          );
        }
        canvas.restore();

        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(0.75), radius),
          Paint()
            ..color = Color.lerp(
              baseColor,
              fgColor,
              0.28,
            )!.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );

        final labelText = tape.label?.trim() ?? '';
        if (labelText.isNotEmpty) {
          final maxW = math.max(8.0, tape.width - 16.0);
          final painter = TextPainter(
            text: TextSpan(
              text: labelText,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: fgColor.withValues(alpha: 0.90),
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: detectTextDirection(labelText),
          );
          try {
            painter.layout(minWidth: maxW, maxWidth: maxW);
            painter.paint(
              canvas,
              Offset(
                tape.x + 8.0,
                tape.y + (tape.height - painter.height) * 0.5,
              ),
            );
          } finally {
            painter.dispose();
          }
        }
        return;
      }

      canvas.drawRRect(
        rrect,
        Paint()..color = baseColor.withValues(alpha: 0.10),
      );
      final borderPath = Path()
        ..addRRect(RRect.fromRectAndRadius(rect.deflate(0.75), radius));
      final dashedPath = Path();
      const dashLen = 5.0;
      const gapLen = 3.5;
      for (final metric in borderPath.computeMetrics()) {
        var dist = 0.0;
        while (dist < metric.length) {
          final next = math.min(dist + dashLen, metric.length);
          dashedPath.addPath(metric.extractPath(dist, next), Offset.zero);
          dist += dashLen + gapLen;
        }
      }
      canvas.drawPath(
        dashedPath,
        Paint()
          ..color = baseColor.withValues(alpha: 0.58)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round,
      );
    });
  }

  static void paintInternalLinkObject(
    Canvas canvas,
    InternalLinkPageObject link,
    bool isDarkBackground, {
    String Function(int pageNumber)? pageLabelBuilder,
  }) {
    withObjectRotation(canvas, link, () {
      final rect = Rect.fromLTWH(link.x, link.y, link.width, link.height);
      final radius = Radius.circular(
        math.min(10.0, math.min(link.width, link.height) * 0.45),
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);
      final accent = Color(link.colorArgb);

      canvas.drawRRect(
        rrect,
        Paint()
          ..color = accent.withValues(alpha: isDarkBackground ? 0.24 : 0.13),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.75), radius),
        Paint()
          ..color = accent.withValues(alpha: 0.78)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..isAntiAlias = true,
      );

      final pageNumber = (link.targetPageIndex ?? 0) + 1;
      final label = link.label.trim().isNotEmpty
          ? link.label.trim()
          : (pageLabelBuilder != null
                ? pageLabelBuilder(pageNumber)
                : 'p. $pageNumber');
      final fg = isDarkBackground
          ? Color.lerp(accent, Colors.white, 0.55)!
          : Color.lerp(accent, const Color(0xFF0F172A), 0.25)!;
      final maxW = math.max(8.0, link.width - 20.0);
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: fg,
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: detectTextDirection(label),
      );
      try {
        painter.layout(minWidth: maxW, maxWidth: maxW);
        canvas.save();
        canvas.clipRRect(rrect);
        painter.paint(
          canvas,
          Offset(link.x + 10.0, link.y + (link.height - painter.height) * 0.5),
        );
        canvas.restore();
      } finally {
        painter.dispose();
      }
    });
  }
}
