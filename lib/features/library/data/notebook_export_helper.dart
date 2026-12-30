// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../domain/notebook.dart';
import '../domain/page_record.dart';
import 'library_repository.dart';
import 'pdf_export_service.dart';

/// Progress snapshot emitted during bulk PDF export of multiple notebooks.
final class BulkPdfExportProgress {
  const BulkPdfExportProgress({
    required this.completedCount,
    required this.totalCount,
    required this.currentNotebookTitle,
  });

  final int completedCount;
  final int totalCount;
  final String currentNotebookTitle;

  double get fraction =>
      totalCount <= 0 ? 0.0 : (completedCount / totalCount).clamp(0.0, 1.0);
}

/// Aggregated result of exporting multiple notebooks to a destination folder.
final class BulkPdfExportResult {
  const BulkPdfExportResult({
    required this.exportedFiles,
    required this.failedNotebooks,
  });

  final List<File> exportedFiles;
  final Map<String, Object> failedNotebooks;

  int get successCount => exportedFiles.length;
  int get failureCount => failedNotebooks.length;
}

/// Helper coordinating full-notebook and bulk vector/rasterized PDF exports
/// from persisted storage (opening optional `source.pdf`, loading `.ink` +
/// `.json` sidecars + images, and disposing native PDF handles cleanly).
abstract final class NotebookExportHelper {
  /// Sanitizes a notebook title into a cross-platform safe `.pdf` filename.
  static String safePdfFileName(String title, {String fallback = 'quaderno'}) {
    final safe = title.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    return '${safe.isEmpty ? fallback : safe}.pdf';
  }

  /// Builds PDF bytes for active [pages] of a persisted [notebook].
  ///
  /// When [applyPageRangeFilter] is true, filters [pages] according to
  /// [PdfExportOptions.pageRangeMode] (loading sidecars when
  /// [PdfPageRangeMode.bookmarked] is selected).
  static Future<Uint8List> buildPersistedNotebookPdfBytes({
    required Notebook notebook,
    required List<PageRecord> pages,
    required LibraryRepository repository,
    required PdfExportService exportService,
    required PdfExportOptions options,
    bool applyPageRangeFilter = false,
    int currentPageIndex = 0,
  }) async {
    var targetPages = pages;
    if (applyPageRangeFilter && pages.isNotEmpty) {
      final bookmarkedIndices = <int>{};
      if (options.pageRangeMode == PdfPageRangeMode.bookmarked) {
        for (var i = 0; i < pages.length; i++) {
          final sidecar = await repository.loadPageSidecar(
            notebookId: pages[i].notebookId,
            pageId: pages[i].id,
          );
          if (sidecar.isBookmarked) {
            bookmarkedIndices.add(i);
          }
        }
      }
      final selectedIndices = PdfPageRangeParser.resolvePageIndices(
        options: options,
        pageCount: pages.length,
        currentPageIndex: currentPageIndex,
        bookmarkedPageIndices: bookmarkedIndices,
      );
      targetPages = <PageRecord>[for (final idx in selectedIndices) pages[idx]];
    }

    pdfrx.PdfDocument? pdfDoc;
    try {
      if (notebook.sourcePdfRelPath != null) {
        final pdfFile = await repository.storage.resolveFile(
          notebook.sourcePdfRelPath!,
        );
        if (await pdfFile.exists()) {
          await pdfrx.pdfrxFlutterInitialize();
          pdfDoc = await pdfrx.PdfDocument.openFile(
            pdfFile.path,
            passwordProvider: repository.pdfPasswordStore
                .createPasswordProvider(
                  filePath: pdfFile.path,
                  documentTitle: notebook.title,
                ),
          );
        }
      }

      final exportPages = <ExportablePageData>[];
      for (final pg in targetPages) {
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

  /// Exports each notebook in [notebooks] into [destinationDirPath] using
  /// atomic `.tmp -> rename` writes and deterministic filename deduplication
  /// (`title.pdf`, `title (2).pdf`, ...). Per-notebook failures are collected
  /// into [BulkPdfExportResult.failedNotebooks] without aborting the batch.
  static Future<BulkPdfExportResult> exportNotebooksToDirectory({
    required List<Notebook> notebooks,
    required String destinationDirPath,
    required LibraryRepository repository,
    required PdfExportService exportService,
    required PdfExportOptions options,
    void Function(BulkPdfExportProgress progress)? onProgress,
  }) async {
    final dir = Directory(destinationDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final exportedFiles = <File>[];
    final failedNotebooks = <String, Object>{};
    final usedNamesLower = <String>{};
    final total = notebooks.length;

    Future<File> resolveUniqueFile(String notebookTitle) async {
      final baseFileName = safePdfFileName(notebookTitle);
      final stem = baseFileName.endsWith('.pdf')
          ? baseFileName.substring(0, baseFileName.length - 4)
          : baseFileName;
      var candidateName = baseFileName;
      var suffix = 2;
      while (true) {
        final lower = candidateName.toLowerCase();
        final candidatePath = p.join(dir.path, candidateName);
        if (!usedNamesLower.contains(lower) &&
            !await File(candidatePath).exists()) {
          usedNamesLower.add(lower);
          return File(candidatePath);
        }
        candidateName = '$stem ($suffix).pdf';
        suffix++;
      }
    }

    String resolveUniqueFailureKey(Notebook nb) {
      final base = nb.title.trim().isEmpty ? nb.id : nb.title;
      if (!failedNotebooks.containsKey(base)) return base;
      final withId = '$base (${nb.id})';
      if (!failedNotebooks.containsKey(withId)) return withId;
      var suffix = 2;
      while (failedNotebooks.containsKey('$base ($suffix)')) {
        suffix++;
      }
      return '$base ($suffix)';
    }

    for (var i = 0; i < total; i++) {
      final nb = notebooks[i];
      onProgress?.call(
        BulkPdfExportProgress(
          completedCount: i,
          totalCount: total,
          currentNotebookTitle: nb.title,
        ),
      );
      try {
        final pages = await repository.getActivePages(nb.id);
        if (pages.isEmpty) {
          failedNotebooks[resolveUniqueFailureKey(nb)] = StateError(
            'Notebook has no active pages',
          );
          continue;
        }
        final bytes = await buildPersistedNotebookPdfBytes(
          notebook: nb,
          pages: pages,
          repository: repository,
          exportService: exportService,
          options: options,
        );
        final destFile = await resolveUniqueFile(nb.title);
        final tmpFile = File('${destFile.path}.tmp');
        await tmpFile.writeAsBytes(bytes, flush: true);
        if (await destFile.exists()) {
          await destFile.delete();
        }
        final written = await tmpFile.rename(destFile.path);
        exportedFiles.add(written);
      } catch (e) {
        failedNotebooks[resolveUniqueFailureKey(nb)] = e;
      }
    }

    onProgress?.call(
      BulkPdfExportProgress(
        completedCount: total,
        totalCount: total,
        currentNotebookTitle: notebooks.isNotEmpty ? notebooks.last.title : '',
      ),
    );

    return BulkPdfExportResult(
      exportedFiles: List<File>.unmodifiable(exportedFiles),
      failedNotebooks: Map<String, Object>.unmodifiable(failedNotebooks),
    );
  }
}
