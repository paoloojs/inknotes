// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../../../../core/document_model/document_model.dart';
import '../../../../core/text/bidi_text_utils.dart';
import '../../../editor/rendering/latex_painter.dart';
import '../../../editor/rendering/paper_template_painter.dart';
import '../../../../core/widgets/text_box_rich_style_helper.dart';
import '../../../editor/rendering/shape_object_painter.dart';
import '../../../editor/rendering/stroke_renderer.dart';
import 'exportable_page_data.dart';
import 'pdf_export_dto.dart';
import 'pdf_export_models.dart';

/// Phase 1 (main-isolate) Flutter & `pdfrx` rasterizer used to extract PDF
/// backdrop PNG bytes and optionally flatten entire pages to high-resolution
/// PNG rasters before transferring immutable bytes to the Phase 2 isolate.
abstract final class PdfRasterRenderer {
  /// Renders a `pdfrx` page into a Flutter [ui.Image] for rasterized page
  /// compositing. Caller owns and must dispose the returned image.
  static Future<ui.Image?> renderPdfBackdropUiImage(
    pdfrx.PdfDocument pdfDoc,
    int pageNumber,
    double widthPt,
    double heightPt,
    double rasterDpi,
  ) async {
    final idx = pageNumber - 1;
    if (idx < 0 || idx >= pdfDoc.pages.length) return null;
    final pdfPage = pdfDoc.pages[idx];
    final rawScale = (rasterDpi / 72.0).clamp(1.0, 3.0);
    final maxDim = math.max(widthPt, heightPt);
    final scale = (maxDim * rawScale > 2400.0) ? (2400.0 / maxDim) : rawScale;
    final targetW = math.max(1, (widthPt * scale).round());
    final targetH = math.max(1, (heightPt * scale).round());

    final rendered = await pdfPage.render(
      width: targetW,
      height: targetH,
      fullWidth: targetW.toDouble(),
      fullHeight: targetH.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (rendered == null) return null;
    try {
      return await rendered.createImage();
    } finally {
      rendered.dispose();
    }
  }

  /// Renders a `pdfrx` backdrop page directly into PNG bytes for vector PDF
  /// export in the background isolate.
  static Future<Uint8List?> renderPdfBackdropPngBytes(
    pdfrx.PdfDocument pdfDoc,
    int pageNumber,
    double widthPt,
    double heightPt,
  ) async {
    final idx = pageNumber - 1;
    if (idx < 0 || idx >= pdfDoc.pages.length) return null;
    final pdfPage = pdfDoc.pages[idx];
    final targetW = (widthPt * 2.0).round().clamp(1, 2400);
    final targetH = (heightPt * 2.0).round().clamp(1, 3400);

    final rendered = await pdfPage.render(
      width: targetW,
      height: targetH,
      fullWidth: targetW.toDouble(),
      fullHeight: targetH.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (rendered == null) return null;
    try {
      final uiImage = await rendered.createImage();
      try {
        final byteData = await uiImage.toByteData(
          format: ui.ImageByteFormat.png,
        );
        return byteData?.buffer.asUint8List();
      } finally {
        uiImage.dispose();
      }
    } finally {
      rendered.dispose();
    }
  }

  /// Flattens a single [page] (background, optional PDF backdrop, paper
  /// template, images, highlighters, pen strokes, vector shapes, text boxes,
  /// sticky notes, equations, and study tapes) into a PNG byte buffer.
  static Future<Uint8List?> renderRasterizedPagePng(
    ExportablePageData page,
    PdfExportOptions options,
    ui.Image? pdfBackdropImage,
  ) async {
    if (page.widthPt <= 0.0 || page.heightPt <= 0.0) return null;
    final rawScale = (options.rasterDpi / 72.0).clamp(1.0, 3.0);
    final maxDim = math.max(page.widthPt, page.heightPt);
    final scale = (maxDim * rawScale > 2400.0) ? (2400.0 / maxDim) : rawScale;
    final outW = math.max(1, (page.widthPt * scale).round());
    final outH = math.max(1, (page.heightPt * scale).round());

    final isDarkSurface =
        !page.hasPdf && options.includeBackgroundColor && page.style.isDark;
    final effectiveObjects = applyStudyTapeMode(
      page.objects,
      options.studyTapeMode,
    );
    final sortedObjects = List<PageObject>.of(effectiveObjects)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final decodedImages = <String, ui.Image>{};
    try {
      for (final obj in sortedObjects) {
        if (obj is! ImagePageObject) continue;
        final bytes = page.imageBytesByObjectId[obj.id];
        if (bytes == null || bytes.isEmpty) continue;
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          final frame = await codec.getNextFrame();
          decodedImages[obj.id] = frame.image;
        } finally {
          codec.dispose();
        }
      }

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      );
      canvas.scale(scale, scale);
      canvas.clipRect(Rect.fromLTWH(0, 0, page.widthPt, page.heightPt));

      final pageSize = Size(page.widthPt, page.heightPt);

      // 1-3. Paper background fill, optional PDF backdrop, and template.
      if (page.hasPdf) {
        canvas.drawRect(
          Rect.fromLTWH(0, 0, page.widthPt, page.heightPt),
          Paint()..color = Colors.white,
        );
        if (pdfBackdropImage != null) {
          canvas.drawImageRect(
            pdfBackdropImage,
            Rect.fromLTWH(
              0,
              0,
              pdfBackdropImage.width.toDouble(),
              pdfBackdropImage.height.toDouble(),
            ),
            Rect.fromLTWH(0, 0, page.widthPt, page.heightPt),
            Paint()..filterQuality = FilterQuality.high,
          );
        }
        if (options.includeTemplate &&
            page.style.template != PaperTemplate.blank) {
          PaperTemplatePainter(
            style: PageStyle(
              template: page.style.template,
              background: PageBackground.white,
            ),
            drawPaperFill: false,
          ).paint(canvas, pageSize);
        }
      } else {
        final surfaceBackground = options.includeBackgroundColor
            ? page.style.background
            : PageBackground.white;
        PaperTemplatePainter(
          style: PageStyle(
            template: options.includeTemplate
                ? page.style.template
                : PaperTemplate.blank,
            background: surfaceBackground,
          ),
          drawPaperFill: true,
        ).paint(canvas, pageSize);
      }

      // 4. Image rasters rendered beneath ink so annotations stay visible.
      for (final obj in sortedObjects) {
        if (obj is! ImagePageObject) continue;
        final img = decodedImages[obj.id];
        if (img == null) continue;
        _withRasterObjectRotation(canvas, obj, () {
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromLTWH(obj.x, obj.y, obj.width, obj.height),
            Paint()..filterQuality = FilterQuality.high,
          );
        });
      }

      // 5. Highlighters then pen strokes.
      StrokeRenderer.drawStrokes(
        canvas,
        page.strokes,
        isDarkBackground: isDarkSurface,
        clipBounds: Rect.fromLTWH(0, 0, page.widthPt, page.heightPt),
      );

      // 6-7. Shapes, text boxes, sticky notes, equations, study tapes, and
      //      internal hyperlink pills.
      for (final obj in sortedObjects) {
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
              isDarkBackground: isDarkSurface,
              applyRotation: true,
            );
          case final TextPageObject textObj:
            _paintRasterTextObject(canvas, textObj, isDarkSurface);
          case final StickyNotePageObject sticky:
            _paintRasterStickyNote(canvas, sticky);
          case final EquationPageObject eq:
            _paintRasterEquationObject(canvas, eq, isDarkSurface);
          case final TapePageObject tape:
            _paintRasterTapeObject(canvas, tape);
          case final InternalLinkPageObject link:
            _paintRasterInternalLinkObject(canvas, link, isDarkSurface);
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

  static void _withRasterObjectRotation(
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

  static void _paintRasterTextObject(
    Canvas canvas,
    TextPageObject textObj,
    bool isDarkBackground,
  ) {
    final hasBoxChrome =
        textObj.backgroundColorValue != null ||
        textObj.borderColorValue != null;
    if (textObj.text.isEmpty && !hasBoxChrome) return;
    _withRasterObjectRotation(canvas, textObj, () {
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

  static void _paintRasterStickyNote(
    Canvas canvas,
    StickyNotePageObject sticky,
  ) {
    _withRasterObjectRotation(canvas, sticky, () {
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
        painter.paint(canvas, Offset(sticky.x + 8.0, sticky.y + 10.0));
      }
    });
  }

  static void _paintRasterEquationObject(
    Canvas canvas,
    EquationPageObject eq,
    bool isDarkBackground,
  ) {
    if (eq.latex.trim().isEmpty) return;
    _withRasterObjectRotation(canvas, eq, () {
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

  static void _paintRasterTapeObject(Canvas canvas, TapePageObject tape) {
    _withRasterObjectRotation(canvas, tape, () {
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

  static void _paintRasterInternalLinkObject(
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

    _withRasterObjectRotation(canvas, link, () {
      final rect = Rect.fromLTWH(link.x, link.y, link.width, link.height);
      final maxR = math.min(
        10.0,
        math.min(link.width * 0.48, link.height * 0.48),
      );
      final radius = Radius.circular(math.max(0.5, maxR));
      final rrect = RRect.fromRectAndRadius(rect, radius);

      final accentColor = Color(link.colorArgb | 0xFF000000);
      final fgColor = _resolveRasterLinkForegroundColor(
        accentColor,
        isDarkBackground: isDarkBackground,
      );

      // 1. Translucent tinted fill.
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = accentColor.withValues(
            alpha: isDarkBackground ? 0.22 : 0.12,
          ),
      );

      // 2. Crisp rounded border.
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

      // 3. Vector link-jump arrow accent badge on the left when space permits.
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

        // North-east jump arrow (Flutter Canvas +Y points downward).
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

      // 4. Primary label + optional subtle cross-notebook subtitle.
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
          final primaryPainter = TextPainter(
            text: TextSpan(
              text: primaryText,
              style: TextStyle(
                fontSize: primarySize,
                fontWeight: FontWeight.w700,
                color: fgColor,
                height: 1.15,
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: detectTextDirection(primaryText),
          )..layout(minWidth: availW, maxWidth: availW);

          final subPainter = TextPainter(
            text: TextSpan(
              text: subtitleText,
              style: TextStyle(
                fontSize: subSize,
                fontWeight: FontWeight.w500,
                color: fgColor.withValues(alpha: 0.74),
                height: 1.15,
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: detectTextDirection(subtitleText),
          )..layout(minWidth: availW, maxWidth: availW);

          const gap = 1.0;
          final totalH = primaryPainter.height + gap + subPainter.height;
          final topY = link.y + (link.height - totalH) * 0.5;
          primaryPainter.paint(canvas, Offset(textLeft, topY));
          subPainter.paint(
            canvas,
            Offset(textLeft, topY + primaryPainter.height + gap),
          );
        } else {
          final fontSize = math.min(11.5, math.max(6.5, link.height * 0.38));
          final painter = TextPainter(
            text: TextSpan(
              text: primaryText,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
                color: fgColor,
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: detectTextDirection(primaryText),
          )..layout(minWidth: availW, maxWidth: availW);
          painter.paint(
            canvas,
            Offset(textLeft, link.y + (link.height - painter.height) * 0.5),
          );
        }
      }

      canvas.restore();
    });
  }

  static Color _resolveRasterLinkForegroundColor(
    Color accentColor, {
    required bool isDarkBackground,
  }) {
    final r = accentColor.r;
    final g = accentColor.g;
    final b = accentColor.b;
    final luminance = 0.299 * r + 0.587 * g + 0.114 * b;
    if (isDarkBackground) {
      final mix = luminance < 0.55 ? 0.58 : 0.25;
      return Color.from(
        alpha: 1.0,
        red: r + (0.97 - r) * mix,
        green: g + (0.98 - g) * mix,
        blue: b + (0.99 - b) * mix,
      );
    }
    if (luminance > 0.72) {
      return Color.from(
        alpha: 1.0,
        red: r * 0.45,
        green: g * 0.45,
        blue: b * 0.45,
      );
    }
    return accentColor;
  }
}
