import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../domain/notebook.dart';
import '../domain/page_record.dart';
import 'library_repository.dart';
import 'pdf_export_service.dart';

/// Helper coordinating full-notebook vector PDF exports from persisted storage
/// (opening optional `source.pdf`, loading `.ink` + `.json` sidecars + images,
/// and disposing native PDF handles cleanly).
abstract final class NotebookExportHelper {
  /// Sanitizes a notebook title into a cross-platform safe `.pdf` filename.
  static String safePdfFileName(String title, {String fallback = 'quaderno'}) {
    final safe = title.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    return '${safe.isEmpty ? fallback : safe}.pdf';
  }

  /// Builds vector PDF bytes for all active [pages] of a persisted [notebook].
  static Future<Uint8List> buildPersistedNotebookPdfBytes({
    required Notebook notebook,
    required List<PageRecord> pages,
    required LibraryRepository repository,
    required PdfExportService exportService,
    required PdfExportOptions options,
  }) async {
    pdfrx.PdfDocument? pdfDoc;
    try {
      if (notebook.sourcePdfRelPath != null) {
        final pdfFile = await repository.storage.resolveFile(
          notebook.sourcePdfRelPath!,
        );
        if (await pdfFile.exists()) {
          await pdfrx.pdfrxFlutterInitialize();
          pdfDoc = await pdfrx.PdfDocument.openFile(pdfFile.path);
        }
      }

      final exportPages = <ExportablePageData>[];
      for (final pg in pages) {
        exportPages.add(
          await ExportablePageData.fromPersistedPage(
            page: pg,
            repository: repository,
            pdfDocument: pdfDoc,
            isWhiteboard: notebook.isWhiteboard,
          ),
        );
      }

      return await exportService.buildPdfBytes(
        title: notebook.title,
        pages: exportPages,
        options: options,
      );
    } finally {
      await pdfDoc?.dispose();
    }
  }
}
