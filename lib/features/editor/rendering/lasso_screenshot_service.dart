// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import 'lasso_screenshot_object_painter.dart';
import 'paper_template_painter.dart';
import 'shape_object_painter.dart';
import 'stroke_renderer.dart';

/// Pure-Flutter offline renderer that captures a selected canvas region (PDF
/// backdrop, paper/whiteboard background, template, images, highlighters, ink
/// strokes, shapes, text boxes, equations, study tapes, internal links, and
/// sticky notes) into a crisp high-resolution PNG byte buffer honoring page
/// rotation.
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

    final crop = page.isWhiteboard
        ? Rect2D(
            region.left - padding,
            region.top - padding,
            region.right + padding,
            region.bottom + padding,
          )
        : Rect2D(
            (region.left - padding).clamp(0.0, page.width),
            (region.top - padding).clamp(0.0, page.height),
            (region.right + padding).clamp(0.0, page.width),
            (region.bottom + padding).clamp(0.0, page.height),
          );
    if (!crop.left.isFinite ||
        !crop.top.isFinite ||
        !crop.right.isFinite ||
        !crop.bottom.isFinite ||
        crop.width < 2.0 ||
        crop.height < 2.0) {
      return null;
    }

    // Cap output dimensions to stay memory-safe even on huge selections.
    final maxDim = math.max(crop.width, crop.height);
    final effectiveRatio = (maxDim * pixelRatio > 2400.0)
        ? (2400.0 / maxDim)
        : pixelRatio;
    final outW = math.max(1, (crop.width * effectiveRatio).round());
    final outH = math.max(1, (crop.height * effectiveRatio).round());

    final quarterTurns = page.isWhiteboard
        ? 0
        : ((page.rotationQuarterTurns % 4) + 4) % 4;
    final finalW = quarterTurns.isOdd ? outH : outW;
    final finalH = quarterTurns.isOdd ? outW : outH;

    // Pre-decode any intersecting ImagePageObjects and optional PDF backdrop.
    final intersectingObjects = <PageObject>[
      for (final obj in page.objects)
        if (obj.rotatedBounds.overlaps(crop)) obj,
    ]..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final decodedImages = <String, ui.Image>{};
    ui.Image? pdfBackdropImage;
    try {
      if (page.hasPdf &&
          page.pdfDocument != null &&
          page.pdfPageNumber != null) {
        pdfBackdropImage = await _renderPdfBackdropImage(
          page,
          effectiveRatio: effectiveRatio,
        );
      }

      for (final obj in intersectingObjects) {
        if (obj is! ImagePageObject) continue;
        final file = await resolveImageFile(obj);
        if (file == null || !await file.exists()) continue;
        final bytes = await file.readAsBytes();
        final decoded = await _decodeCappedImage(bytes, maxDimension: 2400);
        if (decoded != null) {
          decodedImages[obj.id] = decoded;
        }
      }

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        ui.Rect.fromLTWH(0, 0, finalW.toDouble(), finalH.toDouble()),
      );

      switch (quarterTurns) {
        case 1:
          canvas.translate(outH.toDouble(), 0.0);
          canvas.rotate(math.pi / 2.0);
        case 2:
          canvas.translate(outW.toDouble(), outH.toDouble());
          canvas.rotate(math.pi);
        case 3:
          canvas.translate(0.0, outW.toDouble());
          canvas.rotate(-math.pi / 2.0);
        default:
          break;
      }

      canvas.scale(effectiveRatio, effectiveRatio);
      canvas.translate(-crop.left, -crop.top);

      final cropRect = ui.Rect.fromLTRB(
        crop.left,
        crop.top,
        crop.right,
        crop.bottom,
      );

      // 1. Paper / Whiteboard / PDF backdrop + optional template.
      if (page.isWhiteboard) {
        LassoScreenshotObjectPainter.paintWhiteboardBackground(
          canvas,
          worldRect: cropRect,
          style: page.style,
        );
      } else if (page.hasPdf) {
        canvas.drawRect(cropRect, Paint()..color = Colors.white);
        if (pdfBackdropImage != null) {
          canvas.drawImageRect(
            pdfBackdropImage,
            ui.Rect.fromLTWH(
              0,
              0,
              pdfBackdropImage.width.toDouble(),
              pdfBackdropImage.height.toDouble(),
            ),
            ui.Rect.fromLTWH(0, 0, page.width, page.height),
            Paint()..filterQuality = FilterQuality.high,
          );
        }
        if (page.style.template != PaperTemplate.blank) {
          PaperTemplatePainter(
            style: page.style,
            drawPaperFill: false,
          ).paint(canvas, Size(page.width, page.height));
        }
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
        LassoScreenshotObjectPainter.withObjectRotation(canvas, obj, () {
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

      // 4. Shapes, Text boxes, Sticky notes, Equations, Study Tapes & Links.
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
            LassoScreenshotObjectPainter.paintTextObject(
              canvas,
              textObj,
              page.isDarkBackground,
            );
          case final StickyNotePageObject sticky:
            LassoScreenshotObjectPainter.paintStickyNote(canvas, sticky);
          case final EquationPageObject eq:
            LassoScreenshotObjectPainter.paintEquationObject(
              canvas,
              eq,
              page.isDarkBackground,
            );
          case final TapePageObject tape:
            LassoScreenshotObjectPainter.paintTapeObject(canvas, tape);
          case final InternalLinkPageObject link:
            LassoScreenshotObjectPainter.paintInternalLinkObject(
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
        final image = await picture.toImage(finalW, finalH);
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
      pdfBackdropImage?.dispose();
      for (final img in decodedImages.values) {
        img.dispose();
      }
    }
  }

  static Future<ui.Image?> _renderPdfBackdropImage(
    EditorPageSession page, {
    required double effectiveRatio,
  }) async {
    final pdfDoc = page.pdfDocument;
    final pageNumber = page.pdfPageNumber;
    if (pdfDoc == null || pageNumber == null) return null;
    final idx = pageNumber - 1;
    if (idx < 0 || idx >= pdfDoc.pages.length) return null;

    final maxPageDim = math.max(1.0, math.max(page.width, page.height));
    final pdfScale = math.min(effectiveRatio, 2400.0 / maxPageDim);
    final targetW = math.max(1, (page.width * pdfScale).round());
    final targetH = math.max(1, (page.height * pdfScale).round());

    final rendered = await pdfDoc.pages[idx].render(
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

  static Future<ui.Image?> _decodeCappedImage(
    Uint8List bytes, {
    required int maxDimension,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final srcW = descriptor.width;
      final srcH = descriptor.height;
      int? targetW;
      int? targetH;
      if (srcW > maxDimension || srcH > maxDimension) {
        if (srcW >= srcH) {
          targetW = maxDimension;
          targetH = math.max(1, (srcH * maxDimension / srcW).round());
        } else {
          targetH = maxDimension;
          targetW = math.max(1, (srcW * maxDimension / srcH).round());
        }
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
