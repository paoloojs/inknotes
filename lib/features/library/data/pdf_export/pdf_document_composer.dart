// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../../core/document_model/document_model.dart';
import '../../../../core/logging/local_log_service.dart';
import 'pdf_background_renderer.dart';
import 'pdf_export_dto.dart';
import 'pdf_objects_renderer.dart';
import 'pdf_stroke_renderer.dart';

/// Phase 2 background-isolate pure-Dart entrypoint for `package:pdf` document
/// assembly and serialization (`doc.save()`).
///
/// Strictly pure-Dart: zero `dart:ui`, Flutter widgets, `material_ui`, or
/// `pdfrx` imports exist in this module or any of its transitive imports.
Future<Uint8List> buildPdfBytesInIsolate(PdfBuildPayloadDto payload) async {
  final doc = pw.Document(title: payload.title, creator: 'InkNotes');

  final tileFormat = PdfPageFormat(
    payload.whiteboardTileWidthPt,
    payload.whiteboardTileHeightPt,
  );

  //Lazily create a single shared TrueType math font per PDF document so
  //multi-page notebooks embed the STIX Two Math subset only once.
  pw.Font? sharedMathTtfFont;
  var mathFontLoadFailed = false;

  PdfFont? resolveMathFont(pw.Context context) {
    if (mathFontLoadFailed) return null;
    final bytes = payload.mathFontBytes;
    if (bytes == null || bytes.isEmpty) return null;
    try {
      sharedMathTtfFont ??= pw.Font.ttf(ByteData.sublistView(bytes));
      return sharedMathTtfFont!.getFont(context);
    } catch (e) {
      mathFontLoadFailed = true;
      sharedMathTtfFont = null;
      LocalLogService.instance.log(
        'Failed to parse bundled math TTF font for PDF export: $e',
        level: LogLevel.warn,
        source: 'PdfDocumentComposer',
      );
      return null;
    }
  }

  for (final preparedPage in payload.pages) {
    switch (preparedPage) {
      case final RasterizedPdfPageDto rasterPage:
        final pageFormat = PdfPageFormat(
          rasterPage.widthPt,
          rasterPage.heightPt,
          marginAll: 0,
        );
        final memImg = pw.MemoryImage(rasterPage.pngBytes);
        doc.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: pw.EdgeInsets.zero,
            build: (context) {
              final quarterTurns =
                  ((rasterPage.rotationQuarterTurns % 4) + 4) % 4;
              if (quarterTurns != 0) {
                context.page.rotate = PdfPageRotation.values[quarterTurns];
              }
              return pw.SizedBox(
                width: rasterPage.widthPt,
                height: rasterPage.heightPt,
                child: pw.Image(memImg, fit: pw.BoxFit.fill),
              );
            },
          ),
        );

      case final VectorPdfPageDto vectorPage:
        final expandedPages = vectorPage.isWhiteboard
            ? expandWhiteboardDto(
                vectorPage,
                multiPageTiling: payload.whiteboardMultiPageTiling,
                tileFormat: tileFormat,
                overlapPt: payload.whiteboardTileOverlapPt,
              )
            : <VectorPdfPageDto>[vectorPage];

        for (final page in expandedPages) {
          _addVectorPdfPage(
            doc,
            page,
            payload,
            resolveMathFont: resolveMathFont,
          );
        }
    }
  }

  return doc.save();
}

void _addVectorPdfPage(
  pw.Document doc,
  VectorPdfPageDto page,
  PdfBuildPayloadDto payload, {
  required PdfFont? Function(pw.Context context) resolveMathFont,
}) {
  final pageFormat = PdfPageFormat(page.widthPt, page.heightPt, marginAll: 0);

  final pdfBackdrop = page.pdfBackdropPngBytes != null
      ? pw.MemoryImage(page.pdfBackdropPngBytes!)
      : null;

  final isDarkSurface =
      !page.hasPdf && payload.includeBackgroundColor && page.style.isDark;

  final effectiveObjects = applyStudyTapeMode(
    page.objects,
    payload.studyTapeMode,
  );
  final sortedObjects = List<PageObject>.of(effectiveObjects)
    ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

  final pdfImages = <String, pw.MemoryImage>{};
  for (final obj in sortedObjects) {
    if (obj is ImagePageObject) {
      final bytes = page.imageBytesByObjectId[obj.id];
      if (bytes != null && bytes.isNotEmpty) {
        pdfImages[obj.id] = pw.MemoryImage(bytes);
      }
    }
  }

  doc.addPage(
    pw.Page(
      pageFormat: pageFormat,
      margin: pw.EdgeInsets.zero,
      build: (context) {
        final quarterTurns = ((page.rotationQuarterTurns % 4) + 4) % 4;
        if (quarterTurns != 0) {
          context.page.rotate = PdfPageRotation.values[quarterTurns];
        }
        final hasEquations = sortedObjects.any((o) => o is EquationPageObject);
        final hasTapeLabels = sortedObjects.any(
          (o) =>
              o is TapePageObject &&
              !o.isRevealed &&
              (o.label?.trim().isNotEmpty ?? false),
        );
        final hasInternalLinks = sortedObjects.any(
          (o) => o is InternalLinkPageObject,
        );
        final eqMathFont = hasEquations ? resolveMathFont(context) : null;
        final eqRomanFont = hasEquations
            ? pw.Font.times().getFont(context)
            : null;
        final eqItalicFont = hasEquations
            ? pw.Font.timesItalic().getFont(context)
            : null;
        final helveticaFont = (hasTapeLabels || hasInternalLinks)
            ? pw.Font.helvetica().getFont(context)
            : null;
        final tapeLabelFont = hasTapeLabels ? helveticaFont : null;
        final linkLabelFont = hasInternalLinks
            ? pw.Font.helveticaBold().getFont(context)
            : null;
        final linkSubtitleFont = hasInternalLinks ? helveticaFont : null;
        return pw.Stack(
          overflow: pw.Overflow.clip,
          children: [
            if (pdfBackdrop != null)
              pw.Positioned.fill(
                child: pw.Image(pdfBackdrop, fit: pw.BoxFit.fill),
              ),

            // 1-2. Optional background color fill & vector paper template.
            pw.Positioned.fill(
              child: pw.CustomPaint(
                size: PdfPoint(page.widthPt, page.heightPt),
                painter: (PdfGraphics canvas, PdfPoint size) {
                  canvas.saveContext();
                  canvas.drawRect(0, 0, size.x, size.y);
                  canvas.clipPath();
                  PdfBackgroundRenderer.paintPageBackgroundAndTemplate(
                    canvas,
                    width: size.x,
                    height: size.y,
                    style: page.style,
                    hasPdf: page.hasPdf,
                    includeBackgroundColor: payload.includeBackgroundColor,
                    includeTemplate: payload.includeTemplate,
                    isDarkSurface: isDarkSurface,
                  );
                  canvas.restoreContext();
                },
              ),
            ),

            // 3. Persisted ImagePageObjects layered above background/template
            //    and strictly beneath ink and shapes (parity with editor &
            //    raster export).
            for (final obj in sortedObjects)
              if (obj is ImagePageObject)
                ?PdfObjectsRenderer.buildPositionedImageWidget(
                  obj,
                  pdfImages: pdfImages,
                ),

            // 4-6. Translucent highlighters, opaque pen ink, and vector shapes.
            pw.Positioned.fill(
              child: pw.CustomPaint(
                size: PdfPoint(page.widthPt, page.heightPt),
                painter: (PdfGraphics canvas, PdfPoint size) {
                  final h = size.y;
                  canvas.saveContext();
                  canvas.drawRect(0, 0, size.x, size.y);
                  canvas.clipPath();

                  // Pass 1: Translucent highlighters underneath pen ink.
                  for (final stroke in page.strokes) {
                    if (!stroke.style.isHighlighter) continue;
                    PdfStrokeRenderer.paintVectorStroke(
                      canvas,
                      stroke,
                      pageHeight: h,
                      isDarkBackground: isDarkSurface,
                    );
                  }

                  // Pass 2: Crisp vector pen strokes on top.
                  for (final stroke in page.strokes) {
                    if (stroke.style.isHighlighter) continue;
                    PdfStrokeRenderer.paintVectorStroke(
                      canvas,
                      stroke,
                      pageHeight: h,
                      isDarkBackground: isDarkSurface,
                    );
                  }

                  // Pass 3: Preset vector shapes.
                  for (final obj in sortedObjects) {
                    if (obj is ShapePageObject) {
                      PdfObjectsRenderer.paintShapeObject(
                        canvas,
                        obj,
                        pageHeight: h,
                        isDarkSurface: isDarkSurface,
                      );
                    }
                  }

                  canvas.restoreContext();
                },
              ),
            ),

            // 7. Foreground sticky notes, text boxes, equations, study tapes,
            //    and internal hyperlink pills (all honoring universal
            //    [PageObject.rotationRadians]).
            for (final obj in sortedObjects)
              ?PdfObjectsRenderer.buildPositionedObjectWidget(
                obj,
                pdfImages: pdfImages,
                eqRomanFont: eqRomanFont,
                eqItalicFont: eqItalicFont,
                eqMathFont: eqMathFont,
                tapeLabelFont: tapeLabelFont,
                linkLabelFont: linkLabelFont,
                linkSubtitleFont: linkSubtitleFont,
                isDarkSurface: isDarkSurface,
                includeImages: false,
              ),
          ],
        );
      },
    ),
  );
}
