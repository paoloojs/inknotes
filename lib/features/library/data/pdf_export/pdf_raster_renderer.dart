// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../../../../core/document_model/document_model.dart';
import '../../../editor/rendering/latex_painter.dart';
import '../../../editor/rendering/paper_template_painter.dart';
import '../../../editor/rendering/shape_object_painter.dart';
import '../../../editor/rendering/stroke_renderer.dart';
import 'exportable_page_data.dart';
import 'pdf_export_dto.dart';
import 'pdf_export_models.dart';
import 'pdf_raster_object_painter.dart';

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
    final (w, h) = computePdfBackdropPngDimensions(widthPt, heightPt);
    final rendered = await pdfPage.render(
      width: w,
      height: h,
      fullWidth: w.toDouble(),
      fullHeight: h.toDouble(),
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
        PdfRasterObjectPainter.withObjectRotation(canvas, obj, () {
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
            PdfRasterObjectPainter.paintTextObject(
              canvas,
              textObj,
              isDarkSurface,
            );
          case final StickyNotePageObject sticky:
            PdfRasterObjectPainter.paintStickyNote(canvas, sticky);
          case final EquationPageObject eq:
            _paintRasterEquationObject(canvas, eq, isDarkSurface);
          case final TapePageObject tape:
            PdfRasterObjectPainter.paintTapeObject(canvas, tape);
          case final InternalLinkPageObject link:
            PdfRasterObjectPainter.paintInternalLinkObject(
              canvas,
              link,
              isDarkSurface,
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

  static void _paintRasterEquationObject(
    Canvas canvas,
    EquationPageObject eq,
    bool isDarkBackground,
  ) {
    if (eq.latex.trim().isEmpty) return;
    PdfRasterObjectPainter.withObjectRotation(canvas, eq, () {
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
}
