// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:uuid/uuid.dart';

import '../../editor/domain/editor_tool_state.dart';
import '../domain/notebook.dart';
import 'local_database.dart' as db;
import 'page_storage_service.dart';
import 'pdf_password_store.dart';

/// Handles local PDF ingestion into InkNotes' private notebook storage
/// (`source.pdf` + transactional per-page Drift records).
final class PdfImportService {
  const PdfImportService({
    required db.LocalDatabase database,
    required this._storage,
    this._passwordStore,
  }) : _db = database;

  static const Uuid _uuid = Uuid();

  final db.LocalDatabase _db;
  final PageStorageService _storage;
  final PdfPasswordStore? _passwordStore;

  /// Imports a local PDF file by copying it into the notebook's private
  /// `source.pdf` storage and creating one persisted page record per PDF page.
  Future<Notebook> importPdfAsNotebook({
    required String sourcePdfPath,
    String? folderId,
    int coverColorArgb = 0xFFB91C1C,
  }) async {
    await pdfrxFlutterInitialize();
    final notebookId = _uuid.v4();
    final now = DateTime.now();
    final title = p.basenameWithoutExtension(sourcePdfPath);

    final relPdfPath = await _storage.copySourcePdf(
      notebookId: notebookId,
      sourceFilePath: sourcePdfPath,
    );
    final localPdfFile = await _storage.resolveFile(relPdfPath);

    final passwordProvider = _passwordStore?.createPasswordProvider(
      filePath: localPdfFile.path,
      aliasPath: sourcePdfPath,
      documentTitle: title,
    );

    final PdfDocument pdfDoc;
    try {
      pdfDoc = await PdfDocument.openFile(
        localPdfFile.path,
        passwordProvider: passwordProvider,
      );
    } catch (_) {
      // Intentional rollback-and-rethrow: clean up copied notebook files before propagating error.
      await _storage.deleteNotebookFiles(notebookId);
      rethrow;
    }
    var committed = false;
    try {
      if (pdfDoc.pages.isEmpty) {
        throw const FormatException(
          'Il file PDF selezionato non contiene pagine.',
        );
      }

      await _db.transaction(() async {
        await _db
            .into(_db.notebooks)
            .insert(
              db.NotebooksCompanion.insert(
                id: notebookId,
                folderId: Value(folderId),
                title: title,
                coverColorArgb: Value(coverColorArgb),
                defaultTemplate: Value(PaperTemplate.blank.name),
                defaultBackground: Value(PageBackground.white.name),
                sourcePdfRelPath: Value(relPdfPath),
                createdAt: now,
                updatedAt: now,
              ),
            );

        for (var i = 0; i < pdfDoc.pages.length; i++) {
          final pdfPage = pdfDoc.pages[i];
          final pageId = _uuid.v4();
          await _db
              .into(_db.pages)
              .insert(
                db.PagesCompanion.insert(
                  id: pageId,
                  notebookId: notebookId,
                  pageIndex: i,
                  widthPt: Value(pdfPage.width),
                  heightPt: Value(pdfPage.height),
                  templateType: Value(PaperTemplate.blank.name),
                  backgroundType: Value(PageBackground.white.name),
                  pdfPageNumber: Value(i + 1),
                  inkFileRelPath: PageStorageService.relativeInkPath(
                    notebookId,
                    pageId,
                  ),
                  createdAt: now,
                  updatedAt: now,
                ),
              );
        }
      });

      committed = true;
      return Notebook(
        id: notebookId,
        title: title,
        folderId: folderId,
        coverColorArgb: coverColorArgb,
        defaultTemplate: PaperTemplate.blank,
        defaultBackground: PageBackground.white,
        sourcePdfRelPath: relPdfPath,
        createdAt: now,
        updatedAt: now,
      );
    } finally {
      try {
        await pdfDoc.dispose();
      } finally {
        if (!committed) {
          await _storage.deleteNotebookFiles(notebookId);
        }
      }
    }
  }

  /// Copies [sourcePdfPath] into an existing notebook's local `source.pdf` and
  /// links it to the notebook record.
  Future<String> copyPdfForNotebook({
    required String notebookId,
    required String sourcePdfPath,
  }) async {
    final relPath = await _storage.copySourcePdf(
      notebookId: notebookId,
      sourceFilePath: sourcePdfPath,
    );
    await (_db.update(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).write(
      db.NotebooksCompanion(
        sourcePdfRelPath: Value(relPath),
        updatedAt: Value(DateTime.now()),
      ),
    );
    return relPath;
  }
}
