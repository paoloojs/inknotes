// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:uuid/uuid.dart';

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../sync/domain/notebook_tombstone.dart';
import '../domain/folder.dart';
import '../domain/notebook.dart';
import '../domain/page_record.dart';
import 'local_database.dart' as db;
import 'page_storage_service.dart';
import 'pdf_import_service.dart';
import 'pdf_password_store.dart';
import 'repository/library_folder_store.dart';
import 'repository/library_notebook_store.dart';
import 'repository/library_page_store.dart';
import 'repository/library_repository_policies.dart';
import 'repository/library_trash_store.dart';

export 'repository/library_repository_policies.dart' show LibrarySortOption;

/// Transactional repository facade coordinating Drift SQLite metadata
/// (`folders`, `notebooks`, `pages` with `deletedAt` soft-delete) and atomic
/// filesystem storage (`.ink` binary blobs, sidecars, and copied `source.pdf`).
final class LibraryRepository {
  LibraryRepository({
    required db.LocalDatabase database,
    required this._storage,
    PdfPasswordStore? pdfPasswordStore,
  }) : _db = database,
       _pdfPasswordStore = pdfPasswordStore ?? PdfPasswordStore() {
    _pdfImport = PdfImportService(
      database: _db,
      storage: _storage,
      passwordStore: _pdfPasswordStore,
    );
    _pages = LibraryPageStore(database: _db, storage: _storage, uuid: _uuid);
    _notebooks = LibraryNotebookStore(
      database: _db,
      storage: _storage,
      tombstoneStore: _tombstoneStore,
      pageStore: _pages,
      uuid: _uuid,
    );
    _folders = LibraryFolderStore(
      database: _db,
      tombstoneStore: _tombstoneStore,
      notebookStore: _notebooks,
      uuid: _uuid,
    );
    _trash = LibraryTrashStore(
      database: _db,
      folderStore: _folders,
      notebookStore: _notebooks,
      pageStore: _pages,
    );
  }

  static const Uuid _uuid = Uuid();

  final db.LocalDatabase _db;
  final PageStorageService _storage;
  final PdfPasswordStore _pdfPasswordStore;
  late final PdfImportService _pdfImport;
  late final NotebookTombstoneStore _tombstoneStore = NotebookTombstoneStore(
    storage: _storage,
  );
  late final LibraryPageStore _pages;
  late final LibraryNotebookStore _notebooks;
  late final LibraryFolderStore _folders;
  late final LibraryTrashStore _trash;

  db.LocalDatabase get database => _db;
  PageStorageService get storage => _storage;
  PdfPasswordStore get pdfPasswordStore => _pdfPasswordStore;
  NotebookTombstoneStore get tombstoneStore => _tombstoneStore;

  // --- Reactive Streams (.watch()) ---

  Stream<List<Folder>> watchFolders({String? parentId}) =>
      _folders.watchFolders(parentId: parentId);

  Stream<List<Folder>> watchAllActiveFolders() =>
      _folders.watchAllActiveFolders();

  Stream<List<Notebook>> watchNotebooks({
    String? folderId,
    bool allFolders = false,
    bool favoritesOnly = false,
    LibrarySortOption sort = LibrarySortOption.modifiedDesc,
    String searchQuery = '',
  }) => _notebooks.watchNotebooks(
    folderId: folderId,
    allFolders: allFolders,
    favoritesOnly: favoritesOnly,
    sort: sort,
    searchQuery: searchQuery,
  );

  Stream<int> watchFavoritesCount() => _notebooks.watchFavoritesCount();

  Stream<List<PageRecord>> watchPages(String notebookId) =>
      _pages.watchPages(notebookId);

  /// Watches all soft-deleted folders, notebooks, and standalone deleted pages
  /// (pages whose parent notebook is still active), sorted newest-deleted first.
  Stream<List<TrashItem>> watchTrashItems() => _trash.watchTrashItems();

  // --- Queries & Transactional Record Upserts ---

  Future<List<Folder>> getAllActiveFolders() => _folders.getAllActiveFolders();

  Future<Folder?> getFolder(String folderId) => _folders.getFolder(folderId);

  Future<List<Notebook>> getAllActiveNotebooks() =>
      _notebooks.getAllActiveNotebooks();

  /// Returns all notebooks currently in the local Trash (`deletedAt != null`),
  /// ordered newest-deleted first.
  Future<List<Notebook>> getTrashedNotebooks() =>
      _notebooks.getTrashedNotebooks();

  /// Returns all folder rows (both active and soft-deleted in Trash).
  Future<List<Folder>> getAllFoldersIncludingTrashed() =>
      _folders.getAllFoldersIncludingTrashed();

  /// Returns all notebook rows (both active and soft-deleted in Trash).
  Future<List<Notebook>> getAllNotebooksIncludingTrashed() =>
      _notebooks.getAllNotebooksIncludingTrashed();

  /// Returns all page rows (both active and soft-deleted in Trash).
  Future<List<PageRecord>> getAllPagesIncludingTrashed() =>
      _pages.getAllPagesIncludingTrashed();

  /// Finds an active folder with the same [name] (case-insensitive) under
  /// [parentId], or creates a new one if absent.
  Future<Folder> ensureFolderByName(
    String name, {
    String? parentId,
    int colorArgb = 0xFF3B82F6,
  }) => _folders.ensureFolderByName(
    name,
    parentId: parentId,
    colorArgb: colorArgb,
  );

  /// Upserts a [Folder] row with its explicit ID (used by `.inkpack` restore
  /// and offline-first sync reconciliation).
  Future<void> upsertFolderRecord(Folder folder) =>
      _folders.upsertFolderRecord(folder);

  /// Runs [action] inside a single Drift SQLite transaction so multi-table
  /// mutations commit atomically or roll back completely on any error.
  Future<T> runInTransaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  /// Upserts a [Notebook] row with its explicit ID (used by `.inkpack` restore
  /// and offline-first sync reconciliation).
  Future<void> upsertNotebookRecord(
    Notebook notebook, {
    bool removeTombstone = true,
  }) => _notebooks.upsertNotebookRecord(
    notebook,
    removeTombstone: removeTombstone,
  );

  /// Upserts a [PageRecord] row with its explicit ID (used by `.inkpack`
  /// restore and offline-first sync reconciliation).
  Future<void> upsertPageRecord(PageRecord page) =>
      _pages.upsertPageRecord(page);

  /// Deletes a single page row in SQLite without deleting files (used during
  /// sync reconciliation when files are managed separately).
  Future<void> deletePageRecordOnly(String pageId) =>
      _pages.deletePageRecordOnly(pageId);

  /// Deletes all page rows belonging to [notebookId] in SQLite without touching
  /// files on disk (used inside transactional `.inkpack` overwrite commits).
  Future<void> deletePagesForNotebookRecordsOnly(String notebookId) =>
      _pages.deletePagesForNotebookRecordsOnly(notebookId);

  Future<Notebook?> getNotebook(String notebookId) =>
      _notebooks.getNotebook(notebookId);

  Future<List<PageRecord>> getActivePages(String notebookId) =>
      _pages.getActivePages(notebookId);

  Future<List<Folder>> getFolderBreadcrumb(String? folderId) =>
      _folders.getFolderBreadcrumb(folderId);

  Future<Map<String, int>> getActivePageCountsByNotebook() =>
      _pages.getActivePageCountsByNotebook();

  // --- Folder CRUD + Soft Delete ---

  Future<Folder> createFolder({
    required String name,
    String? parentId,
    int colorArgb = 0xFF3B82F6,
  }) => _folders.createFolder(
    name: name,
    parentId: parentId,
    colorArgb: colorArgb,
  );

  Future<void> renameFolder(String folderId, String newName) =>
      _folders.renameFolder(folderId, newName);

  Future<void> softDeleteFolder(String folderId) =>
      _folders.softDeleteFolder(folderId);

  Future<void> restoreFolder(String folderId) =>
      _folders.restoreFolder(folderId);

  Future<void> purgeFolder(String folderId) => _folders.purgeFolder(folderId);

  // --- Notebook CRUD + Soft Delete ---

  Future<Notebook> createNotebook({
    required String title,
    String? folderId,
    NotebookType notebookType = NotebookType.notebook,
    int coverColorArgb = 0xFF1E293B,
    PaperTemplate defaultTemplate = PaperTemplate.dotted,
    PageBackground defaultBackground = PageBackground.white,
    double widthPt = 595.0,
    double heightPt = 842.0,
    bool createStarterPage = true,
  }) => _notebooks.createNotebook(
    title: title,
    folderId: folderId,
    notebookType: notebookType,
    coverColorArgb: coverColorArgb,
    defaultTemplate: defaultTemplate,
    defaultBackground: defaultBackground,
    widthPt: widthPt,
    heightPt: heightPt,
    createStarterPage: createStarterPage,
  );

  Future<void> renameNotebook(String notebookId, String newTitle) =>
      _notebooks.renameNotebook(notebookId, newTitle);

  Future<void> toggleFavorite(String notebookId, bool isFavorite) =>
      _notebooks.toggleFavorite(notebookId, isFavorite);

  Future<void> setNotebookPinned(String notebookId, {required bool isPinned}) =>
      _notebooks.setNotebookPinned(notebookId, isPinned: isPinned);

  Future<bool> toggleNotebookPinned(String notebookId) =>
      _notebooks.toggleNotebookPinned(notebookId);

  Future<void> moveNotebookToFolder(String notebookId, String? folderId) =>
      _notebooks.moveNotebookToFolder(notebookId, folderId);

  /// Moves an active notebook to the local Trash (`deletedAt != null`) without
  /// deleting its pages or on-disk files.
  ///
  /// Idempotent: returns `true` if the notebook was active and moved to Trash,
  /// or `false` if it does not exist or is already in Trash.
  Future<bool> softDeleteNotebook(String notebookId) =>
      _notebooks.softDeleteNotebook(notebookId);

  Future<void> restoreNotebook(String notebookId) =>
      _notebooks.restoreNotebook(notebookId);

  Future<void> purgeNotebook(
    String notebookId, {
    bool recordTombstone = true,
    DateTime? deletedAtUtc,
  }) => _notebooks.purgeNotebook(
    notebookId,
    recordTombstone: recordTombstone,
    deletedAtUtc: deletedAtUtc,
  );

  // --- PDF & Image Import ---

  /// Imports a local PDF file by copying it into the notebook's private
  /// `source.pdf` storage and creating one persisted [PageRecord] per PDF page.
  Future<Notebook> importPdfAsNotebook({
    required String sourcePdfPath,
    String? folderId,
    int coverColorArgb = 0xFFB91C1C,
  }) => _pdfImport.importPdfAsNotebook(
    sourcePdfPath: sourcePdfPath,
    folderId: folderId,
    coverColorArgb: coverColorArgb,
  );

  /// Copies [sourcePdfPath] into an existing notebook's local `source.pdf` and
  /// links it to the notebook record.
  Future<String> copyPdfForNotebook({
    required String notebookId,
    required String sourcePdfPath,
  }) => _pdfImport.copyPdfForNotebook(
    notebookId: notebookId,
    sourcePdfPath: sourcePdfPath,
  );

  /// Creates a new notebook containing one page per image in [imagePaths],
  /// copying each image into the notebook's local `assets/` folder and saving
  /// an [ImagePageObject] in each page's `.json` sidecar.
  Future<Notebook> importImagesAsNotebook({
    required List<String> imagePaths,
    required String title,
    String? folderId,
    int coverColorArgb = 0xFF1D4ED8,
  }) => _notebooks.importImagesAsNotebook(
    imagePaths: imagePaths,
    title: title,
    folderId: folderId,
    coverColorArgb: coverColorArgb,
  );

  // --- Page CRUD, Reordering, Style & Ink Persistence ---

  Future<PageRecord> insertPage({
    required String notebookId,
    String? pageId,
    required int pageIndex,
    double widthPt = 595.0,
    double heightPt = 842.0,
    PageStyle style = const PageStyle(),
    int? pdfPageNumber,
  }) => _pages.insertPage(
    notebookId: notebookId,
    pageId: pageId,
    pageIndex: pageIndex,
    widthPt: widthPt,
    heightPt: heightPt,
    style: style,
    pdfPageNumber: pdfPageNumber,
  );

  Future<void> updatePageStyle(
    String pageId,
    String notebookId,
    PageStyle style,
  ) => _pages.updatePageStyle(pageId, notebookId, style);

  Future<void> updatePageOrder(
    String notebookId,
    List<String> orderedPageIds,
  ) => _pages.updatePageOrder(notebookId, orderedPageIds);

  Future<void> softDeletePage(String pageId, String notebookId) =>
      _pages.softDeletePage(pageId, notebookId);

  Future<void> restorePage(String pageId) => _pages.restorePage(pageId);

  Future<void> purgePage(String pageId) => _pages.purgePage(pageId);

  Future<void> emptyTrash() => _trash.emptyTrash();

  /// Atomically writes a page's strokes to its `.ink` file and bumps timestamps.
  Future<void> savePageInk({
    required String notebookId,
    required String pageId,
    required List<Stroke> strokes,
  }) => _pages.savePageInk(
    notebookId: notebookId,
    pageId: pageId,
    strokes: strokes,
  );

  Future<List<Stroke>> loadPageInk(PageRecord page) => _pages.loadPageInk(page);

  Future<void> savePageSidecar({
    required String notebookId,
    required String pageId,
    required PageSidecarData data,
  }) => _pages.savePageSidecar(
    notebookId: notebookId,
    pageId: pageId,
    data: data,
  );

  Future<PageSidecarData> loadPageSidecar({
    required String notebookId,
    required String pageId,
  }) => _pages.loadPageSidecar(notebookId: notebookId, pageId: pageId);

  Future<String> copyImageForNotebook({
    required String notebookId,
    required String sourceImagePath,
  }) => _pages.copyImageForNotebook(
    notebookId: notebookId,
    sourceImagePath: sourceImagePath,
  );
}
