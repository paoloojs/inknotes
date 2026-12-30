// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/document_model/document_model.dart';
import '../../../sync/domain/notebook_tombstone.dart';
import '../../domain/notebook.dart';
import '../local_database.dart' as db;
import '../page_storage_service.dart';
import 'library_page_store.dart';
import 'library_record_mapper.dart';
import 'library_repository_policies.dart';

/// Focused Drift + storage + tombstone store for `Notebooks`: reactive streams,
/// queries, CRUD, favorites/pinning/folder moves, soft-delete, restore, purge,
/// and batch image-to-notebook import.
final class LibraryNotebookStore {
  const LibraryNotebookStore({
    required db.LocalDatabase database,
    required this._storage,
    required this._tombstoneStore,
    required LibraryPageStore pageStore,
    required this._uuid,
  }) : _db = database,
       _pages = pageStore;

  final db.LocalDatabase _db;
  final PageStorageService _storage;
  final NotebookTombstoneStore _tombstoneStore;
  final LibraryPageStore _pages;
  final Uuid _uuid;

  Stream<List<Notebook>> watchNotebooks({
    String? folderId,
    bool allFolders = false,
    bool favoritesOnly = false,
    LibrarySortOption sort = LibrarySortOption.modifiedDesc,
    String searchQuery = '',
  }) {
    final trimmed = LibraryRepositoryPolicies.normalizeSearchQuery(searchQuery);
    final query = _db.select(_db.notebooks)
      ..where((n) {
        Expression<bool> cond = n.deletedAt.isNull();
        if (favoritesOnly) {
          cond = cond & n.isFavorite.equals(true);
        } else if (!allFolders) {
          final folderCond = folderId == null
              ? n.folderId.isNull()
              : n.folderId.equals(folderId);
          cond = cond & folderCond;
        }
        if (trimmed.isNotEmpty) {
          final escaped = LibraryRepositoryPolicies.escapeSqlLikePattern(
            trimmed,
          );
          cond = cond & n.title.lower().like('%$escaped%', escapeChar: r'\');
        }
        return cond;
      });

    switch (sort) {
      case LibrarySortOption.modifiedDesc:
        query.orderBy([
          (n) => OrderingTerm.desc(n.isPinned),
          (n) => OrderingTerm.desc(n.updatedAt),
        ]);
      case LibrarySortOption.nameAsc:
        query.orderBy([
          (n) => OrderingTerm.desc(n.isPinned),
          (n) => OrderingTerm.asc(n.title.lower()),
        ]);
      case LibrarySortOption.typeAsc:
        query.orderBy([
          (n) => OrderingTerm.desc(n.isPinned),
          (n) => OrderingTerm.asc(n.notebookType),
          (n) => OrderingTerm.asc(n.title.lower()),
        ]);
    }

    return query.watch().map((rows) {
      final mapped = rows.map(LibraryRecordMapper.mapNotebook).toList();
      return LibraryRepositoryPolicies.applyNotebookSort(mapped, sort);
    });
  }

  Stream<int> watchFavoritesCount() {
    final query = _db.select(_db.notebooks)
      ..where((n) => n.deletedAt.isNull() & n.isFavorite.equals(true));
    return query.watch().map((rows) => rows.length);
  }

  Future<List<Notebook>> getAllActiveNotebooks() async {
    final rows =
        await (_db.select(_db.notebooks)
              ..where((n) => n.deletedAt.isNull())
              ..orderBy([(n) => OrderingTerm.desc(n.updatedAt)]))
            .get();
    return rows.map(LibraryRecordMapper.mapNotebook).toList();
  }

  /// Returns all notebooks currently in the local Trash (`deletedAt != null`),
  /// ordered newest-deleted first.
  Future<List<Notebook>> getTrashedNotebooks() async {
    final rows =
        await (_db.select(_db.notebooks)
              ..where((n) => n.deletedAt.isNotNull())
              ..orderBy([(n) => OrderingTerm.desc(n.deletedAt)]))
            .get();
    return rows.map(LibraryRecordMapper.mapNotebook).toList();
  }

  /// Returns all notebook rows (both active and soft-deleted in Trash).
  Future<List<Notebook>> getAllNotebooksIncludingTrashed() async {
    final rows = await _db.select(_db.notebooks).get();
    return rows.map(LibraryRecordMapper.mapNotebook).toList();
  }

  Future<Notebook?> getNotebook(String notebookId) async {
    final row = await (_db.select(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).getSingleOrNull();
    return row == null ? null : LibraryRecordMapper.mapNotebook(row);
  }

  /// Upserts a [Notebook] row with its explicit ID (used by `.inkpack` restore
  /// and offline-first sync reconciliation).
  Future<void> upsertNotebookRecord(
    Notebook notebook, {
    bool removeTombstone = true,
  }) async {
    await _db
        .into(_db.notebooks)
        .insertOnConflictUpdate(
          LibraryRecordMapper.notebookUpsertCompanion(notebook),
        );
    if (removeTombstone && notebook.deletedAt == null) {
      await _tombstoneStore.removeTombstone(notebook.id);
    }
  }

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
  }) async {
    final now = DateTime.now();
    final notebookId = _uuid.v4();
    final normalizedTitle = LibraryRepositoryPolicies.normalizeEntityName(
      title,
    );

    await _db.transaction(() async {
      await _db
          .into(_db.notebooks)
          .insert(
            db.NotebooksCompanion.insert(
              id: notebookId,
              folderId: Value(folderId),
              title: normalizedTitle,
              notebookType: Value(notebookType.name),
              coverColorArgb: Value(coverColorArgb),
              defaultTemplate: Value(defaultTemplate.name),
              defaultBackground: Value(defaultBackground.name),
              createdAt: now,
              updatedAt: now,
            ),
          );

      if (createStarterPage) {
        final pageId = _uuid.v4();
        await _db
            .into(_db.pages)
            .insert(
              db.PagesCompanion.insert(
                id: pageId,
                notebookId: notebookId,
                pageIndex: 0,
                widthPt: Value(widthPt),
                heightPt: Value(heightPt),
                templateType: Value(defaultTemplate.name),
                backgroundType: Value(defaultBackground.name),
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

    return Notebook(
      id: notebookId,
      title: normalizedTitle,
      folderId: folderId,
      notebookType: notebookType,
      coverColorArgb: coverColorArgb,
      defaultTemplate: defaultTemplate,
      defaultBackground: defaultBackground,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> renameNotebook(String notebookId, String newTitle) async {
    await (_db.update(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).write(
      db.NotebooksCompanion(
        title: Value(LibraryRepositoryPolicies.normalizeEntityName(newTitle)),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> toggleFavorite(String notebookId, bool isFavorite) async {
    await (_db.update(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).write(
      db.NotebooksCompanion(
        isFavorite: Value(isFavorite),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> setNotebookPinned(
    String notebookId, {
    required bool isPinned,
  }) async {
    await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
        .write(db.NotebooksCompanion(isPinned: Value(isPinned)));
  }

  Future<bool> toggleNotebookPinned(String notebookId) {
    return _db.transaction(() async {
      final row = await (_db.select(
        _db.notebooks,
      )..where((n) => n.id.equals(notebookId))).getSingleOrNull();
      if (row == null) return false;
      final nextPinned = !row.isPinned;
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(isPinned: Value(nextPinned)));
      return nextPinned;
    });
  }

  Future<void> moveNotebookToFolder(String notebookId, String? folderId) async {
    await (_db.update(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).write(
      db.NotebooksCompanion(
        folderId: Value(folderId),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Moves an active notebook to the local Trash (`deletedAt != null`) without
  /// deleting its pages or on-disk files.
  ///
  /// Idempotent: returns `true` if the notebook was active and moved to Trash,
  /// or `false` if it does not exist or is already in Trash.
  Future<bool> softDeleteNotebook(String notebookId) async {
    final now = DateTime.now();
    final updatedRows =
        await (_db.update(
          _db.notebooks,
        )..where((n) => n.id.equals(notebookId) & n.deletedAt.isNull())).write(
          db.NotebooksCompanion(deletedAt: Value(now), updatedAt: Value(now)),
        );
    return updatedRows > 0;
  }

  Future<void> restoreNotebook(String notebookId) async {
    final now = DateTime.now();
    final nb = await (_db.select(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).getSingleOrNull();
    if (nb == null) return;

    // If parent folder was deleted, restore notebook to root.
    String? targetFolderId = nb.folderId;
    if (targetFolderId != null) {
      final folder = await (_db.select(
        _db.folders,
      )..where((f) => f.id.equals(targetFolderId!))).getSingleOrNull();
      if (folder == null || folder.deletedAt != null) {
        targetFolderId = null;
      }
    }

    // Ensure the restored notebook's persisted `updatedAt` (stored at 1-second
    // resolution in SQLite/Drift) is strictly newer than any recorded deletion
    // tombstone so a subsequent sync does not immediately re-trash it.
    final existingTombstone = (await _tombstoneStore.loadAll())[notebookId];
    final effectiveUpdatedAt =
        LibraryRepositoryPolicies.effectiveRestoreTimestamp(
          now,
          existingTombstone,
        );

    await (_db.update(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).write(
      db.NotebooksCompanion(
        folderId: Value(targetFolderId),
        deletedAt: const Value(null),
        updatedAt: Value(effectiveUpdatedAt),
      ),
    );
    await _tombstoneStore.removeTombstone(notebookId);
  }

  Future<void> purgeNotebook(
    String notebookId, {
    bool recordTombstone = true,
    DateTime? deletedAtUtc,
  }) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.pages,
      )..where((pg) => pg.notebookId.equals(notebookId))).go();
      await (_db.delete(
        _db.notebooks,
      )..where((n) => n.id.equals(notebookId))).go();
    });
    await _storage.deleteNotebookFiles(notebookId);
    if (recordTombstone) {
      await _tombstoneStore.recordDeletion(
        notebookId,
        deletedAtUtc: deletedAtUtc,
      );
    }
  }

  /// Creates a new notebook containing one page per image in [imagePaths],
  /// copying each image into the notebook's local `assets/` folder and saving
  /// an [ImagePageObject] in each page's `.json` sidecar.
  Future<Notebook> importImagesAsNotebook({
    required List<String> imagePaths,
    required String title,
    String? folderId,
    int coverColorArgb = 0xFF1D4ED8,
  }) async {
    if (imagePaths.isEmpty) {
      throw ArgumentError.value(
        imagePaths,
        'imagePaths',
        'At least one image path is required.',
      );
    }

    final notebook = await createNotebook(
      title: LibraryRepositoryPolicies.resolveImportedImagesTitle(title),
      folderId: folderId,
      coverColorArgb: coverColorArgb,
      defaultTemplate: PaperTemplate.blank,
      defaultBackground: PageBackground.white,
      createStarterPage: true,
    );

    try {
      final activePages = await _pages.getActivePages(notebook.id);
      final firstPage = activePages.first;

      for (var i = 0; i < imagePaths.length; i++) {
        final pageRecord = i == 0
            ? firstPage
            : await _pages.insertPage(
                notebookId: notebook.id,
                pageIndex: i,
                widthPt: firstPage.widthPt,
                heightPt: firstPage.heightPt,
                style: const PageStyle(
                  template: PaperTemplate.blank,
                  background: PageBackground.white,
                ),
              );

        final relPath = await _storage.copyImageAsset(
          notebookId: notebook.id,
          sourceFilePath: imagePaths[i],
        );

        final imageObject = ImagePageObject(
          id: _uuid.v4(),
          x: 48.0,
          y: 48.0,
          width: 499.0,
          height: 680.0,
          zIndex: 0,
          imageRelPath: relPath,
        );

        await _pages.savePageSidecar(
          notebookId: notebook.id,
          pageId: pageRecord.id,
          data: PageSidecarData(objects: <PageObject>[imageObject]),
        );
      }

      return notebook;
    } catch (_) {
      // Intentional rollback-and-rethrow: remove partial notebook before propagating error.
      await purgeNotebook(notebook.id, recordTombstone: false);
      rethrow;
    }
  }
}
