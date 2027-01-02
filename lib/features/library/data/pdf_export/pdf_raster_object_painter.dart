// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/document_model/document_model.dart';
import '../../../../core/text/bidi_text_utils.dart';
import '../../../../core/widgets/text_box_rich_style_helper.dart';
import 'pdf_export_dto.dart';

/// Stateless Flutter Canvas object painters used by [PdfRasterRenderer] when
/// flattening pages into high-resolution PNG rasters, with guaranteed
/// [TextPainter] disposal.
abstract final class PdfRasterObjectPainter {
  static void withObjectRotation(
    Canvas canvas,
    PageObject obj,
    VoidCallback draw,
  ) {
    if (!obj.rotationRadians.isFinite || obj.rotationRadians.abs() <= 1e-6) {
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
          painter.paint(canvas, Offset(sticky.x + 8.0, sticky.y + 10.0));
        } finally {
          painter.dispose();
        }
      }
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
    bool isDarkBackground,
  ) {
    if (!link.x.isFinite ||
        !link.y.isFinite ||
        !link.width.isFinite ||
        !link.height.isFinite ||
        link.width <= 1.0 ||
        link.height <= 1.0) {
      return;
    }

    withObjectRotation(canvas, link, () {
      final rect = Rect.fromLTWH(link.x, link.y, link.width, link.height);
      final radius = Radius.circular(
        math.max(0.5, math.min(10.0, math.min(link.width, link.height) * 0.48)),
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);
      final accentColor = Color(link.colorArgb | 0xFF000000);
      final fgColor = _resolveLinkForegroundColor(
        accentColor,
        isDarkBackground: isDarkBackground,
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = accentColor.withValues(
            alpha: isDarkBackground ? 0.22 : 0.12,
          ),
      );
      final borderW = math
          .min(1.2, math.min(link.width, link.height) * 0.15)
          .clamp(0.5, 1.2);
      if (link.width > borderW + 0.5 && link.height > borderW + 0.5) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect.deflate(borderW * 0.5),
            Radius.circular(math.max(0.25, radius.x - borderW * 0.5)),
          ),
          Paint()
            ..color = accentColor.withValues(
              alpha: isDarkBackground ? 0.78 : 0.65,
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = borderW,
        );
      }

      canvas.save();
      canvas.clipRRect(rrect);

      final padX = math.min(8.0, link.width * 0.12);
      var textLeft = link.x + padX;

      if (link.width >= 18.0 && link.height >= 10.0) {
        final iconR = math.min(
          8.5,
          math.min(link.height * 0.30, link.width * 0.22),
        );
        final iconCenter = Offset(
          link.x + padX + iconR,
          link.y + link.height * 0.5,
        );
        canvas.drawCircle(
          iconCenter,
          iconR,
          Paint()
            ..color = accentColor.withValues(
              alpha: isDarkBackground ? 0.30 : 0.18,
            ),
        );

        final d = iconR * 0.42;
        final arrowPaint = Paint()
          ..color = fgColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.75, iconR * 0.18)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final arrowPath = Path()
          ..moveTo(iconCenter.dx - d, iconCenter.dy + d)
          ..lineTo(iconCenter.dx + d, iconCenter.dy - d)
          ..moveTo(iconCenter.dx - d * 0.1, iconCenter.dy - d)
          ..lineTo(iconCenter.dx + d, iconCenter.dy - d)
          ..lineTo(iconCenter.dx + d, iconCenter.dy + d * 0.1);
        canvas.drawPath(arrowPath, arrowPaint);

        textLeft = iconCenter.dx + iconR + math.min(6.0, link.width * 0.06);
      }

      final availW = (link.x + link.width - padX) - textLeft;
      if (availW >= 6.0 && link.height >= 8.0) {
        final primaryText = formatInternalLinkPdfLabel(link);
        final subtitleText = formatInternalLinkPdfSubtitle(link);
        final showSubtitle =
            subtitleText != null &&
            subtitleText.isNotEmpty &&
            link.height >= 34.0 &&
            availW >= 24.0;

        if (showSubtitle) {
          final primarySize = math.min(11.0, math.max(7.0, link.height * 0.27));
          final subSize = math.min(8.5, math.max(6.0, primarySize * 0.78));
          final primaryPainter = _singleLinePainter(
            primaryText,
            fontSize: primarySize,
            color: fgColor,
            bold: true,
            height: 1.15,
            width: availW,
          );
          final subPainter = _singleLinePainter(
            subtitleText,
            fontSize: subSize,
            color: fgColor.withValues(alpha: 0.74),
            bold: false,
            height: 1.15,
            width: availW,
          );
          try {
            const gap = 1.0;
            final totalH = primaryPainter.height + gap + subPainter.height;
            final topY = link.y + (link.height - totalH) * 0.5;
            primaryPainter.paint(canvas, Offset(textLeft, topY));
            subPainter.paint(
              canvas,
              Offset(textLeft, topY + primaryPainter.height + gap),
            );
          } finally {
            primaryPainter.dispose();
            subPainter.dispose();
          }
        } else {
          final fontSize = math.min(11.5, math.max(6.5, link.height * 0.38));
          final painter = _singleLinePainter(
            primaryText,
            fontSize: fontSize,
            color: fgColor,
            bold: true,
            width: availW,
          );
          try {
            painter.paint(
              canvas,
              Offset(textLeft, link.y + (link.height - painter.height) * 0.5),
            );
          } finally {
            painter.dispose();
          }
        }
      }

      canvas.restore();
    });
  }

  static TextPainter _singleLinePainter(
    String text, {
    required double fontSize,
    required Color color,
    required bool bold,
    double? height,
    required double width,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        color: color,
        height: height,
      ),
    ),
    maxLines: 1,
    ellipsis: '…',
    textDirection: detectTextDirection(text),
  )..layout(minWidth: width, maxWidth: width);

  static Color _resolveLinkForegroundColor(
    Color accentColor, {
    required bool isDarkBackground,
  }) {
    final lum =
        0.299 * accentColor.r + 0.587 * accentColor.g + 0.114 * accentColor.b;
    if (isDarkBackground) {
      final m = lum < 0.55 ? 0.58 : 0.25;
      return Color.from(
        alpha: 1.0,
        red: accentColor.r + (0.97 - accentColor.r) * m,
        green: accentColor.g + (0.98 - accentColor.g) * m,
        blue: accentColor.b + (0.99 - accentColor.b) * m,
      );
    }
    return lum > 0.72
        ? Color.from(
            alpha: 1.0,
            red: accentColor.r * 0.45,
            green: accentColor.g * 0.45,
            blue: accentColor.b * 0.45,
          )
        : accentColor;
  }
}
