import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdf/pdf.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../editor/domain/page_objects.dart';
import 'pdf_export/exportable_page_data.dart';
import 'pdf_export/pdf_document_composer.dart';
import 'pdf_export/pdf_export_dto.dart';
import 'pdf_export/pdf_export_models.dart';
import 'pdf_export/pdf_raster_renderer.dart';

export 'pdf_export/exportable_page_data.dart';
export 'pdf_export/pdf_export_models.dart';

/// Pure-Dart vector PDF exporter (`package:pdf`) supporting smooth Bézier
/// strokes, dashed/dotted styles, adaptive colors, optional vector paper
/// templates, and annotated PDF background pages.
final class PdfExportService {
  const PdfExportService();

  /// Margin in PostScript points added around whiteboard content bounds on export.
  static const double whiteboardExportMarginPt = kWhiteboardExportMarginPt;

  /// Normalizes an unbounded whiteboard [page] into a tight bounding-box PDF
  /// page with [marginPt] padding on each side, translating all strokes and
  /// objects from arbitrary negative/positive coordinates into positive PDF space.
  static ExportablePageData prepareWhiteboardPageForExport(
    ExportablePageData page, {
    double marginPt = whiteboardExportMarginPt,
  }) {
    final prepared = prepareVectorWhiteboardPage(
      _toWhiteboardDto(page),
      marginPt: marginPt,
    );
    return _fromWhiteboardDto(prepared);
  }

  /// Splits an unbounded whiteboard [page] into content-aware printable tiles
  /// of size [tileFormat] with [overlapPt] edge overlap, skipping completely
  /// empty tiles. If the padded whiteboard fits within a single tile, falls
  /// back to [prepareWhiteboardPageForExport].
  static List<ExportablePageData> tileWhiteboardPageForExport(
    ExportablePageData page, {
    PdfPageFormat tileFormat = PdfPageFormat.a4,
    double overlapPt = 18.0,
    double marginPt = whiteboardExportMarginPt,
  }) {
    final tiles = tileVectorWhiteboardPage(
      _toWhiteboardDto(page),
      tileFormat: tileFormat,
      overlapPt: overlapPt,
      marginPt: marginPt,
    );
    return <ExportablePageData>[
      for (final tile in tiles) _fromWhiteboardDto(tile),
    ];
  }

  /// Generates the exported PDF bytes in memory.
  ///
  /// Phase 1 (main isolate): resolves Flutter/`pdfrx`-dependent resources
  /// (PDF backdrop PNG bytes and optional Flutter-rasterized page PNG bytes)
  /// and snapshots all page data into a pure-Dart immutable DTO.
  ///
  /// Phase 2 (background isolate via [Isolate.run]): constructs the
  /// `package:pdf` document (including vector templates, Bézier ink strokes,
  /// STEM shapes, LaTeX equations, images, sticky notes, and whiteboard tiling)
  /// and executes `doc.save()` completely off the UI thread.
  Future<Uint8List> buildPdfBytes({
    required String title,
    required List<ExportablePageData> pages,
    PdfExportOptions options = const PdfExportOptions(),
  }) async {
    final preparedPages = <PreparedPdfPageDto>[];

    for (final rawPage in pages) {
      if (options.rasterizePages) {
        final expandedPages = rawPage.isWhiteboard
            ? (options.whiteboardMultiPageTiling
                ? tileWhiteboardPageForExport(
                    rawPage,
                    tileFormat: options.whiteboardTileFormat,
                    overlapPt: options.whiteboardTileOverlapPt,
                  )
                : <ExportablePageData>[prepareWhiteboardPageForExport(rawPage)])
            : <ExportablePageData>[rawPage];

        for (final page in expandedPages) {
          ui.Image? pdfBackdropImage;
          Uint8List? pngBytes;
          try {
            if (page.hasPdf) {
              pdfBackdropImage =
                  await PdfRasterRenderer.renderPdfBackdropUiImage(
                page.pdfDocument!,
                page.pdfPageNumber!,
                page.widthPt,
                page.heightPt,
                options.rasterDpi,
              );
            }
            pngBytes = await PdfRasterRenderer.renderRasterizedPagePng(
              page,
              options,
              pdfBackdropImage,
            );
          } finally {
            pdfBackdropImage?.dispose();
          }

          if (pngBytes != null) {
            preparedPages.add(
              RasterizedPdfPageDto(
                widthPt: page.widthPt,
                heightPt: page.heightPt,
                rotationQuarterTurns: page.rotationQuarterTurns,
                pngBytes: pngBytes,
              ),
            );
            continue;
          }

          preparedPages.add(await _prepareVectorPageDto(page));
        }
        continue;
      }

      preparedPages.add(await _prepareVectorPageDto(rawPage));
    }

    final payload = PdfBuildPayloadDto(
      title: title,
      includeTemplate: options.includeTemplate,
      includeBackgroundColor: options.includeBackgroundColor,
      studyTapeMode: options.studyTapeMode,
      whiteboardMultiPageTiling: options.whiteboardMultiPageTiling,
      whiteboardTileWidthPt: options.whiteboardTileFormat.width,
      whiteboardTileHeightPt: options.whiteboardTileFormat.height,
      whiteboardTileOverlapPt: options.whiteboardTileOverlapPt,
      pages: List<PreparedPdfPageDto>.unmodifiable(preparedPages),
    );

    return _runBuildPdfBytesIsolate(payload);
  }

  /// Writes the exported PDF atomically to [destinationPath].
  Future<File> exportToFile({
    required String title,
    required List<ExportablePageData> pages,
    required String destinationPath,
    PdfExportOptions options = const PdfExportOptions(),
  }) async {
    final bytes = await buildPdfBytes(
      title: title,
      pages: pages,
      options: options,
    );
    final file = File(destinationPath);
    final tmp = File('$destinationPath.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    return tmp.rename(file.path);
  }

  /// Phase 1 helper: extracts any `pdfrx` backdrop into raw PNG bytes on the
  /// main isolate and snapshots immutable pure-Dart page data for isolate
  /// transfer (zero `ui.Image`, `pdfrx.PdfDocument`, or mutable collections).
  Future<VectorPdfPageDto> _prepareVectorPageDto(
    ExportablePageData page,
  ) async {
    Uint8List? pdfBackdropPngBytes;
    if (!page.isWhiteboard && page.hasPdf) {
      pdfBackdropPngBytes = await PdfRasterRenderer.renderPdfBackdropPngBytes(
        page.pdfDocument!,
        page.pdfPageNumber!,
        page.widthPt,
        page.heightPt,
      );
    }

    return VectorPdfPageDto(
      widthPt: page.widthPt,
      heightPt: page.heightPt,
      style: page.style,
      strokes: List<Stroke>.unmodifiable(page.strokes),
      objects: List<PageObject>.unmodifiable(page.objects),
      imageBytesByObjectId:
          Map<String, Uint8List>.unmodifiable(page.imageBytesByObjectId),
      rotationQuarterTurns: page.rotationQuarterTurns,
      hasPdf: page.hasPdf,
      pdfBackdropPngBytes: pdfBackdropPngBytes,
      isWhiteboard: page.isWhiteboard,
    );
  }

  static Future<Uint8List> _runBuildPdfBytesIsolate(
    PdfBuildPayloadDto payload,
  ) =>
      Isolate.run(() => buildPdfBytesInIsolate(payload));

  static VectorPdfPageDto _toWhiteboardDto(ExportablePageData page) =>
      VectorPdfPageDto(
        widthPt: page.widthPt,
        heightPt: page.heightPt,
        style: page.style,
        strokes: page.strokes,
        objects: page.objects,
        imageBytesByObjectId: page.imageBytesByObjectId,
        rotationQuarterTurns: page.rotationQuarterTurns,
        hasPdf: false,
        pdfBackdropPngBytes: null,
        isWhiteboard: page.isWhiteboard,
      );

  static ExportablePageData _fromWhiteboardDto(VectorPdfPageDto dto) =>
      ExportablePageData(
        widthPt: dto.widthPt,
        heightPt: dto.heightPt,
        style: dto.style,
        strokes: dto.strokes,
        objects: dto.objects,
        imageBytesByObjectId: dto.imageBytesByObjectId,
        rotationQuarterTurns: dto.rotationQuarterTurns,
        isWhiteboard: dto.isWhiteboard,
      );
}
