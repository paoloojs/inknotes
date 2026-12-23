// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:drift/drift.dart';

import '../../../../core/document_model/document_model.dart';
import '../../domain/folder.dart';
import '../../domain/notebook.dart';
import '../../domain/page_record.dart';
import '../local_database.dart' as db;
import 'library_repository_policies.dart';

/// Pure Drift-row <-> domain-entity mappers and upsert companion builders for
/// `Folders`, `Notebooks`, and `Pages`.
abstract final class LibraryRecordMapper {
  static Folder mapFolder(db.Folder row) => Folder(
    id: row.id,
    name: row.name,
    parentId: row.parentId,
    colorArgb: row.colorArgb,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
  );

  static Notebook mapNotebook(db.Notebook row) => Notebook(
    id: row.id,
    title: row.title,
    folderId: row.folderId,
    notebookType: NotebookType.fromStorageName(row.notebookType),
    coverColorArgb: row.coverColorArgb,
    defaultTemplate: PaperTemplate.fromStorageName(row.defaultTemplate),
    defaultBackground: PageBackground.fromStorageName(row.defaultBackground),
    sourcePdfRelPath: row.sourcePdfRelPath,
    isFavorite: row.isFavorite,
    isPinned: row.isPinned,
    isImportedCopy: row.isImportedCopy,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
  );

  static PageRecord mapPage(db.Page row) => PageRecord(
    id: row.id,
    notebookId: row.notebookId,
    pageIndex: row.pageIndex,
    widthPt: row.widthPt,
    heightPt: row.heightPt,
    style: PageStyle(
      template: PaperTemplate.fromStorageName(row.templateType),
      background: PageBackground.fromStorageName(row.backgroundType),
    ),
    pdfPageNumber: row.pdfPageNumber,
    inkFileRelPath: row.inkFileRelPath,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
  );

  static db.FoldersCompanion folderUpsertCompanion(Folder folder) =>
      db.FoldersCompanion.insert(
        id: folder.id,
        parentId: Value(folder.parentId),
        name: LibraryRepositoryPolicies.normalizeEntityName(folder.name),
        colorArgb: Value(folder.colorArgb),
        createdAt: folder.createdAt,
        updatedAt: folder.updatedAt,
        deletedAt: Value(folder.deletedAt),
      );

  static db.NotebooksCompanion notebookUpsertCompanion(Notebook notebook) =>
      db.NotebooksCompanion.insert(
        id: notebook.id,
        folderId: Value(notebook.folderId),
        title: LibraryRepositoryPolicies.normalizeEntityName(notebook.title),
        notebookType: Value(notebook.notebookType.name),
        coverColorArgb: Value(notebook.coverColorArgb),
        defaultTemplate: Value(notebook.defaultTemplate.name),
        defaultBackground: Value(notebook.defaultBackground.name),
        sourcePdfRelPath: Value(notebook.sourcePdfRelPath),
        isFavorite: Value(notebook.isFavorite),
        isPinned: Value(notebook.isPinned),
        isImportedCopy: Value(notebook.isImportedCopy),
        createdAt: notebook.createdAt,
        updatedAt: notebook.updatedAt,
        deletedAt: Value(notebook.deletedAt),
      );

  static db.PagesCompanion pageUpsertCompanion(PageRecord page) =>
      db.PagesCompanion.insert(
        id: page.id,
        notebookId: page.notebookId,
        pageIndex: page.pageIndex,
        widthPt: Value(page.widthPt),
        heightPt: Value(page.heightPt),
        templateType: Value(page.style.template.name),
        backgroundType: Value(page.style.background.name),
        pdfPageNumber: Value(page.pdfPageNumber),
        inkFileRelPath: page.inkFileRelPath,
        createdAt: page.createdAt,
        updatedAt: page.updatedAt,
        deletedAt: Value(page.deletedAt),
      );
}
