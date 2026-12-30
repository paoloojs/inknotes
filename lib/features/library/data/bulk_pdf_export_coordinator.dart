// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../domain/notebook.dart';
import 'library_repository.dart';
import 'notebook_export_helper.dart';
import 'pdf_export_service.dart';

/// Signature for saving a generated bulk-export ZIP archive via a platform save
/// dialog (returns the saved file path or content URI, or `null` if cancelled).
typedef BulkExportZipSaver = Future<String?> Function({
  required String fileName,
  required Uint8List bytes,
});

/// Outcome of a ZIP-packaged bulk PDF export (used on Android / SAF URIs).
final class BulkZipExportOutcome {
  const BulkZipExportOutcome({
    required this.result,
    required this.savedDestination,
    required this.wasCancelled,
  });

  final BulkPdfExportResult result;
  final String? savedDestination;
  final bool wasCancelled;
}

/// Coordinates bulk PDF export resolution, Android SAF ZIP packaging, and
/// guaranteed temporary directory cleanup.
abstract final class BulkPdfExportCoordinator {
  /// Returns `true` if [pathOrUri] is an Android SAF `content://` URI that
  /// cannot be passed to `dart:io Directory`.
  static bool isSafContentUri(String? pathOrUri) =>
      pathOrUri != null &&
      pathOrUri.trimLeft().toLowerCase().startsWith('content://');

  /// Returns `true` when bulk PDF export should package PDFs into a `.zip`
  /// saved via `FilePicker.saveFile` instead of writing directly to a folder.
  static bool shouldUseZipExport({bool? override}) =>
      override ?? Platform.isAndroid;

  /// Generates a cross-platform safe timestamped ZIP filename.
  static String defaultZipFileName({DateTime? now}) {
    final dt = (now ?? DateTime.now()).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'InkNotes_Export_'
        '${dt.year}${two(dt.month)}${two(dt.day)}_'
        '${two(dt.hour)}${two(dt.minute)}${two(dt.second)}.zip';
  }

  /// Resolves an immutable snapshot of [selectedIds] to active (non-trashed)
  /// [Notebook] records without holding a live iterator over UI selection state.
  static Future<List<Notebook>> resolveActiveSelectedNotebooks({
    required List<String> selectedIds,
    required List<Notebook> visibleNotebooks,
    required LibraryRepository repository,
  }) async {
    final visibleById = <String, Notebook>{
      for (final nb in visibleNotebooks)
        if (nb.deletedAt == null) nb.id: nb,
    };
    final selected = <Notebook>[];
    for (final id in selectedIds) {
      final fromVisible = visibleById[id];
      if (fromVisible != null) {
        selected.add(fromVisible);
      } else {
        final loaded = await repository.getNotebook(id);
        if (loaded != null && loaded.deletedAt == null) {
          selected.add(loaded);
        }
      }
    }
    return selected;
  }

  /// Exports [notebooks] into a temporary directory, packages all generated
  /// PDFs into a single `.zip` archive via `package:archive`, delivers the ZIP
  /// bytes to [saveZipBytes], and always removes the temporary directory in
  /// `finally`.
  static Future<BulkZipExportOutcome> exportNotebooksAsZip({
    required List<Notebook> notebooks,
    required LibraryRepository repository,
    required PdfExportService exportService,
    required PdfExportOptions options,
    required BulkExportZipSaver saveZipBytes,
    void Function(BulkPdfExportProgress progress)? onProgress,
    String? zipFileName,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('inknotes_bulk_pdf_');
    try {
      final result = await NotebookExportHelper.exportNotebooksToDirectory(
        notebooks: notebooks,
        destinationDirPath: tempDir.path,
        repository: repository,
        exportService: exportService,
        options: options,
        onProgress: onProgress,
      );

      if (result.exportedFiles.isEmpty) {
        return BulkZipExportOutcome(
          result: result,
          savedDestination: null,
          wasCancelled: false,
        );
      }

      final archive = Archive();
      for (final pdfFile in result.exportedFiles) {
        final pdfBytes = await pdfFile.readAsBytes();
        archive.addFile(ArchiveFile.bytes(p.basename(pdfFile.path), pdfBytes));
      }
      final zipBytes = ZipEncoder().encodeBytes(archive);
      final savedDestination = await saveZipBytes(
        fileName: zipFileName ?? defaultZipFileName(),
        bytes: zipBytes,
      );
      return BulkZipExportOutcome(
        result: result,
        savedDestination: savedDestination,
        wasCancelled: savedDestination == null,
      );
    } finally {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (error) {
        LocalLogService.instance.log(
          'Failed to clean up bulk PDF export temp directory: $error',
          level: LogLevel.warn,
          source: 'BulkPdfExportCoordinator',
        );
      }
    }
  }
}
