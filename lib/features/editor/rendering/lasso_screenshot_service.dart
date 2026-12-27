// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/text/bidi_text_utils.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import 'latex_painter.dart';
import '../presentation/widgets/page_objects/text/rich_text_editing_controller.dart';
import 'paper_template_painter.dart';
import 'shape_object_painter.dart';
import 'stroke_renderer.dart';

/// Pure-Flutter offline renderer that captures a selected canvas region (paper
/// background, template, images, highlighters, ink strokes, shapes, text boxes,
/// and sticky notes) into a crisp high-resolution PNG byte buffer.
abstract final class LassoScreenshotService {
  static Future<Uint8List?> renderRegionPng({
    required EditorPageSession page,
    required Rect2D region,
    required Future<File?> Function(ImagePageObject img) resolveImageFile,
    double pixelRatio = 3.0,
    double padding = 10.0,
    String Function(int pageNumber)? pageLabelBuilder,
  }) async {
    if (region.isEmpty) return null;

    final crop = Rect2D(
      (region.left - padding).clamp(0.0, page.width),
      (region.top - padding).clamp(0.0, page.height),
      (region.right + padding).clamp(0.0, page.width),
      (region.bottom + padding).clamp(0.0, page.height),
    );
    if (crop.width < 2.0 || crop.height < 2.0) return null;

    // Cap output dimensions to stay memory-safe even on huge selections.
    final maxDim = math.max(crop.width, crop.height);
    final effectiveRatio = (maxDim * pixelRatio > 2400.0)
        ? (2400.0 / maxDim)
        : pixelRatio;
    final outW = math.max(1, (crop.width * effectiveRatio).round());
    final outH = math.max(1, (crop.height * effectiveRatio).round());

    // Pre-decode any intersecting ImagePageObjects asynchronously.
    final intersectingObjects = <PageObject>[
      for (final obj in page.objects)
        if (obj.rotatedBounds.overlaps(crop)) obj,
    ]..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final decodedImages = <String, ui.Image>{};
    try {
      for (final obj in intersectingObjects) {
        if (obj is! ImagePageObject) continue;
        final file = await resolveImageFile(obj);
        if (file == null || !await file.exists()) continue;
        final bytes = await file.readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        decodedImages[obj.id] = frame.image;
        codec.dispose();
      }

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      );

      canvas.scale(effectiveRatio, effectiveRatio);
      canvas.translate(-crop.left, -crop.top);

      // 1. Paper fill + ruling template.
      if (page.hasPdf) {
        canvas.drawRect(
          ui.Rect.fromLTRB(crop.left, crop.top, crop.right, crop.bottom),
          Paint()..color = Colors.white,
        );
      } else {
        PaperTemplatePainter(
          style: page.style,
          drawPaperFill: true,
        ).paint(canvas, Size(page.width, page.height));
      }

      // 2. Image rasters beneath ink.
      for (final obj in intersectingObjects) {
        if (obj is! ImagePageObject) continue;
        final img = decodedImages[obj.id];
        if (img == null) continue;
        _withObjectRotation(canvas, obj, () {
          canvas.drawImageRect(
            img,
            ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            ui.Rect.fromLTWH(obj.x, obj.y, obj.width, obj.height),
            Paint()..filterQuality = FilterQuality.high,
          );
        });
      }

      // 3. Committed highlighters then pen strokes intersecting crop.
      final visibleStrokes = <Stroke>[
        for (final s in page.canvasController.document.strokes)
          if (s.bounds.overlaps(crop)) s,
      ];
      final cropRect = ui.Rect.fromLTRB(
        crop.left,
        crop.top,
        crop.right,
        crop.bottom,
      );
      StrokeRenderer.drawHighlighters(
        canvas,
        visibleStrokes,
        isDarkBackground: page.isDarkBackground,
        clipBounds: cropRect,
      );
      StrokeRenderer.drawPenStrokes(
        canvas,
        visibleStrokes,
        isDarkBackground: page.isDarkBackground,
      );

      // 4. Shapes, Text boxes & Sticky notes above ink.
      for (final obj in intersectingObjects) {
        switch (obj) {
          case final ShapePageObject shape:
            ShapeVectorPainter.drawShapeObject(
              canvas,
              shape,
              bounds: Rect.fromLTWH(
                shape.x,
                shape.y,
                shape.width,
                shape.height,
              ),
              isDarkBackground: page.isDarkBackground,
              applyRotation: true,
            );
          case final TextPageObject textObj:
            _paintTextObject(canvas, textObj, page.isDarkBackground);
          case final StickyNotePageObject sticky:
            _paintStickyNote(canvas, sticky);
          case final EquationPageObject eq:
            _paintEquationObject(canvas, eq, page.isDarkBackground);
          case final TapePageObject tape:
            _paintTapeObject(canvas, tape);
          case final InternalLinkPageObject link:
            _paintInternalLinkObject(
              canvas,
              link,
              page.isDarkBackground,
              pageLabelBuilder: pageLabelBuilder,
            );
          case ImagePageObject _:
            break;
        }
      }

      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(outW, outH);
        try {
          final byteData = await image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          return byteData?.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      for (final img in decodedImages.values) {
        img.dispose();
      }
    }
  }

  static void _withObjectRotation(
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

  static void _paintTextObject(
    Canvas canvas,
    TextPageObject textObj,
    bool isDarkBackground,
  ) {
    final hasBoxChrome =
        textObj.backgroundColorValue != null ||
        textObj.borderColorValue != null;
    if (textObj.text.isEmpty && !hasBoxChrome) return;
    _withObjectRotation(canvas, textObj, () {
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
      )..layout(minWidth: maxW, maxWidth: maxW);
      canvas.save();
      canvas.clipRRect(rrect);
      painter.paint(canvas, Offset(textObj.x + 6.0, textObj.y + 6.0));
      canvas.restore();
    });
  }

  static void _paintStickyNote(Canvas canvas, StickyNotePageObject sticky) {
    _withObjectRotation(canvas, sticky, () {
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
        )..layout(minWidth: maxW, maxWidth: maxW);
        painter.paint(canvas, Offset(sticky.x + 8.0, sticky.y + 22.0));
      }
    });
  }

  static void _paintEquationObject(
    Canvas canvas,
    EquationPageObject eq,
    bool isDarkBackground,
  ) {
    if (eq.latex.trim().isEmpty) return;
    _withObjectRotation(canvas, eq, () {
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

  static void _paintTapeObject(Canvas canvas, TapePageObject tape) {
    _withObjectRotation(canvas, tape, () {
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
          )..layout(minWidth: maxW, maxWidth: maxW);
          painter.paint(
            canvas,
            Offset(tape.x + 8.0, tape.y + (tape.height - painter.height) * 0.5),
          );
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

  static void _paintInternalLinkObject(
    Canvas canvas,
    InternalLinkPageObject link,
    bool isDarkBackground, {
    String Function(int pageNumber)? pageLabelBuilder,
  }) {
    _withObjectRotation(canvas, link, () {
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
      )..layout(minWidth: maxW, maxWidth: maxW);
      painter.paint(
        canvas,
        Offset(link.x + 10.0, link.y + (link.height - painter.height) * 0.5),
      );
    });
  }
}
