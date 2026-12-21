import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../sync/domain/notebook_tombstone.dart';
import '../domain/folder.dart';
import '../domain/notebook.dart';
import '../domain/page_record.dart';
import 'local_database.dart' as db;
import 'page_storage_service.dart';
import 'pdf_import_service.dart';
import 'pdf_password_store.dart';

/// Sorting criteria for notebooks in the Library screen.
enum LibrarySortOption { modifiedDesc, nameAsc, typeAsc }

/// Transactional repository coordinating Drift SQLite metadata (`folders`,
/// `notebooks`, `pages` with `deletedAt` soft-delete) and atomic filesystem
/// storage (`.ink` binary blobs + copied `source.pdf`).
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
  }

  static const Uuid _uuid = Uuid();

  final db.LocalDatabase _db;
  final PageStorageService _storage;
  final PdfPasswordStore _pdfPasswordStore;
  late final PdfImportService _pdfImport;
  late final NotebookTombstoneStore _tombstoneStore = NotebookTombstoneStore(
    storage: _storage,
  );

  db.LocalDatabase get database => _db;
  PageStorageService get storage => _storage;
  PdfPasswordStore get pdfPasswordStore => _pdfPasswordStore;
  NotebookTombstoneStore get tombstoneStore => _tombstoneStore;

  // --- Reactive Streams (.watch()) ---

  Stream<List<Folder>> watchFolders({String? parentId}) {
    final query = _db.select(_db.folders)
      ..where((f) {
        final notDeleted = f.deletedAt.isNull();
        final parentMatch = parentId == null
            ? f.parentId.isNull()
            : f.parentId.equals(parentId);
        return notDeleted & parentMatch;
      })
      ..orderBy([(f) => OrderingTerm.asc(f.name)]);
    return query.watch().map((rows) => rows.map(_mapFolder).toList());
  }

  Stream<List<Folder>> watchAllActiveFolders() {
    final query = _db.select(_db.folders)
      ..where((f) => f.deletedAt.isNull())
      ..orderBy([(f) => OrderingTerm.asc(f.name)]);
    return query.watch().map((rows) => rows.map(_mapFolder).toList());
  }

  static int _fileTypeSortRank(Notebook nb) {
    if (nb.hasPdf) return 2;
    if (nb.isWhiteboard) return 1;
    return 0;
  }

  Stream<List<Notebook>> watchNotebooks({
    String? folderId,
    bool allFolders = false,
    bool favoritesOnly = false,
    LibrarySortOption sort = LibrarySortOption.modifiedDesc,
    String searchQuery = '',
  }) {
    final trimmed = searchQuery.trim().toLowerCase();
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
          cond = cond & n.title.lower().like('%$trimmed%');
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
      final mapped = rows.map(_mapNotebook).toList();
      if (sort == LibrarySortOption.typeAsc) {
        // Group pinned notebooks first, then deterministically by file type
        // (Notebook -> Whiteboard -> PDF) and case-insensitive title.
        mapped.sort((a, b) {
          final pinCmp = (b.isPinned ? 1 : 0).compareTo(a.isPinned ? 1 : 0);
          if (pinCmp != 0) return pinCmp;
          final rankCmp = _fileTypeSortRank(a).compareTo(_fileTypeSortRank(b));
          if (rankCmp != 0) return rankCmp;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      }
      return mapped;
    });
  }

  Stream<int> watchFavoritesCount() {
    final query = _db.select(_db.notebooks)
      ..where((n) => n.deletedAt.isNull() & n.isFavorite.equals(true));
    return query.watch().map((rows) => rows.length);
  }

  Stream<List<PageRecord>> watchPages(String notebookId) {
    final query = _db.select(_db.pages)
      ..where((pg) => pg.notebookId.equals(notebookId) & pg.deletedAt.isNull())
      ..orderBy([(pg) => OrderingTerm.asc(pg.pageIndex)]);
    return query.watch().map((rows) => rows.map(_mapPage).toList());
  }

  static bool _trashItemListsEqual(List<TrashItem> a, List<TrashItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.id != right.id ||
          left.kind != right.kind ||
          left.title != right.title ||
          left.hasPdf != right.hasPdf ||
          left.pageIndex != right.pageIndex ||
          left.deletedAt != right.deletedAt ||
          left.parentNotebookId != right.parentNotebookId ||
          left.parentNotebookTitle != right.parentNotebookTitle) {
        return false;
      }
    }
    return true;
  }

  /// Watches all soft-deleted folders, notebooks, and standalone deleted pages
  /// (pages whose parent notebook is still active), sorted newest-deleted first.
  Stream<List<TrashItem>> watchTrashItems() {
    final controller = StreamController<List<TrashItem>>.broadcast();
    List<db.Folder> latestFolders = const [];
    List<db.Notebook> latestNotebooks = const [];
    List<db.Page> latestPages = const [];
    List<TrashItem>? lastEmitted;
    var hasFolders = false;
    var hasNotebooks = false;
    var hasPages = false;

    void emit() {
      if (controller.isClosed || !hasFolders || !hasNotebooks || !hasPages) {
        return;
      }
      final activeNotebooksById = latestPages.isEmpty
          ? const <String, db.Notebook>{}
          : <String, db.Notebook>{
              for (final nb in latestNotebooks)
                if (nb.deletedAt == null) nb.id: nb,
            };
      final items = <TrashItem>[];

      for (final f in latestFolders) {
        if (f.deletedAt == null) continue;
        items.add(
          TrashItem(
            id: f.id,
            kind: TrashItemKind.folder,
            title: f.name,
            deletedAt: f.deletedAt!,
          ),
        );
      }

      for (final nb in latestNotebooks) {
        if (nb.deletedAt == null) continue;
        items.add(
          TrashItem(
            id: nb.id,
            kind: TrashItemKind.notebook,
            title: nb.title,
            hasPdf:
                nb.sourcePdfRelPath != null && nb.sourcePdfRelPath!.isNotEmpty,
            deletedAt: nb.deletedAt!,
          ),
        );
      }

      for (final pg in latestPages) {
        if (pg.deletedAt == null) continue;
        final parent = activeNotebooksById[pg.notebookId];
        // Hide pages belonging to a notebook that is itself in Trash to keep
        // the Trash list clean and avoid confusing duplicate entries.
        if (parent == null) continue;
        items.add(
          TrashItem(
            id: pg.id,
            kind: TrashItemKind.page,
            pageIndex: pg.pageIndex,
            deletedAt: pg.deletedAt!,
            parentNotebookId: parent.id,
            parentNotebookTitle: parent.title,
          ),
        );
      }

      items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
      if (lastEmitted != null && _trashItemListsEqual(lastEmitted!, items)) {
        return;
      }
      lastEmitted = items;
      controller.add(items);
    }

    StreamSubscription<List<db.Folder>>? subF;
    StreamSubscription<List<db.Notebook>>? subN;
    StreamSubscription<List<db.Page>>? subP;

    controller.onListen = () {
      lastEmitted = null;
      subF = (_db.select(_db.folders)..where((f) => f.deletedAt.isNotNull()))
          .watch()
          .listen((rows) {
            latestFolders = rows;
            hasFolders = true;
            emit();
          });
      subN = _db.select(_db.notebooks).watch().listen((rows) {
        latestNotebooks = rows;
        hasNotebooks = true;
        emit();
      });
      subP = (_db.select(_db.pages)..where((pg) => pg.deletedAt.isNotNull()))
          .watch()
          .listen((rows) {
            latestPages = rows;
            hasPages = true;
            emit();
          });
    };

    controller.onCancel = () async {
      await subF?.cancel();
      await subN?.cancel();
      await subP?.cancel();
    };

    return controller.stream;
  }

  // --- Queries ---

  Future<List<Folder>> getAllActiveFolders() async {
    final rows =
        await (_db.select(_db.folders)
              ..where((f) => f.deletedAt.isNull())
              ..orderBy([(f) => OrderingTerm.asc(f.name)]))
            .get();
    return rows.map(_mapFolder).toList();
  }

  Future<Folder?> getFolder(String folderId) async {
    final row = await (_db.select(
      _db.folders,
    )..where((f) => f.id.equals(folderId))).getSingleOrNull();
    return row == null ? null : _mapFolder(row);
  }

  Future<List<Notebook>> getAllActiveNotebooks() async {
    final rows =
        await (_db.select(_db.notebooks)
              ..where((n) => n.deletedAt.isNull())
              ..orderBy([(n) => OrderingTerm.desc(n.updatedAt)]))
            .get();
    return rows.map(_mapNotebook).toList();
  }

  /// Returns all notebooks currently in the local Trash (`deletedAt != null`),
  /// ordered newest-deleted first.
  Future<List<Notebook>> getTrashedNotebooks() async {
    final rows =
        await (_db.select(_db.notebooks)
              ..where((n) => n.deletedAt.isNotNull())
              ..orderBy([(n) => OrderingTerm.desc(n.deletedAt)]))
            .get();
    return rows.map(_mapNotebook).toList();
  }

  /// Returns all folder rows (both active and soft-deleted in Trash).
  Future<List<Folder>> getAllFoldersIncludingTrashed() async {
    final rows = await _db.select(_db.folders).get();
    return rows.map(_mapFolder).toList();
  }

  /// Returns all notebook rows (both active and soft-deleted in Trash).
  Future<List<Notebook>> getAllNotebooksIncludingTrashed() async {
    final rows = await _db.select(_db.notebooks).get();
    return rows.map(_mapNotebook).toList();
  }

  /// Returns all page rows (both active and soft-deleted in Trash).
  Future<List<PageRecord>> getAllPagesIncludingTrashed() async {
    final rows = await _db.select(_db.pages).get();
    return rows.map(_mapPage).toList();
  }

  /// Finds an active folder with the same [name] (case-insensitive) under
  /// [parentId], or creates a new one if absent.
  Future<Folder> ensureFolderByName(
    String name, {
    String? parentId,
    int colorArgb = 0xFF3B82F6,
  }) async {
    final trimmed = name.trim();
    final existing =
        await (_db.select(_db.folders)..where((f) {
              final notDeleted = f.deletedAt.isNull();
              final parentMatch = parentId == null
                  ? f.parentId.isNull()
                  : f.parentId.equals(parentId);
              return notDeleted & parentMatch;
            }))
            .get();
    final targetLower = trimmed.toLowerCase();
    for (final row in existing) {
      if (row.name.trim().toLowerCase() == targetLower) {
        return _mapFolder(row);
      }
    }
    return createFolder(
      name: trimmed,
      parentId: parentId,
      colorArgb: colorArgb,
    );
  }

  /// Upserts a [Folder] row with its explicit ID (used by `.inkpack` restore
  /// and offline-first sync reconciliation).
  Future<void> upsertFolderRecord(Folder folder) async {
    await _db
        .into(_db.folders)
        .insertOnConflictUpdate(
          db.FoldersCompanion.insert(
            id: folder.id,
            parentId: Value(folder.parentId),
            name: folder.name.trim(),
            colorArgb: Value(folder.colorArgb),
            createdAt: folder.createdAt,
            updatedAt: folder.updatedAt,
            deletedAt: Value(folder.deletedAt),
          ),
        );
  }

  /// Runs [action] inside a single Drift SQLite transaction so multi-table
  /// mutations commit atomically or roll back completely on any error.
  Future<T> runInTransaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  /// Upserts a [Notebook] row with its explicit ID (used by `.inkpack` restore
  /// and offline-first sync reconciliation).
  Future<void> upsertNotebookRecord(
    Notebook notebook, {
    bool removeTombstone = true,
  }) async {
    await _db
        .into(_db.notebooks)
        .insertOnConflictUpdate(
          db.NotebooksCompanion.insert(
            id: notebook.id,
            folderId: Value(notebook.folderId),
            title: notebook.title.trim(),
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
          ),
        );
    if (removeTombstone && notebook.deletedAt == null) {
      await _tombstoneStore.removeTombstone(notebook.id);
    }
  }

  /// Upserts a [PageRecord] row with its explicit ID (used by `.inkpack`
  /// restore and offline-first sync reconciliation).
  Future<void> upsertPageRecord(PageRecord page) async {
    await _db
        .into(_db.pages)
        .insertOnConflictUpdate(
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
          ),
        );
  }

  /// Deletes a single page row in SQLite without deleting files (used during
  /// sync reconciliation when files are managed separately).
  Future<void> deletePageRecordOnly(String pageId) async {
    await (_db.delete(_db.pages)..where((pg) => pg.id.equals(pageId))).go();
  }

  /// Deletes all page rows belonging to [notebookId] in SQLite without touching
  /// files on disk (used inside transactional `.inkpack` overwrite commits).
  Future<void> deletePagesForNotebookRecordsOnly(String notebookId) async {
    await (_db.delete(
      _db.pages,
    )..where((pg) => pg.notebookId.equals(notebookId))).go();
  }

  Future<Notebook?> getNotebook(String notebookId) async {
    final row = await (_db.select(
      _db.notebooks,
    )..where((n) => n.id.equals(notebookId))).getSingleOrNull();
    return row == null ? null : _mapNotebook(row);
  }

  Future<List<PageRecord>> getActivePages(String notebookId) async {
    final rows =
        await (_db.select(_db.pages)
              ..where(
                (pg) =>
                    pg.notebookId.equals(notebookId) & pg.deletedAt.isNull(),
              )
              ..orderBy([(pg) => OrderingTerm.asc(pg.pageIndex)]))
            .get();
    return rows.map(_mapPage).toList();
  }

  Future<List<Folder>> getFolderBreadcrumb(String? folderId) async {
    final trail = <Folder>[];
    var currentId = folderId;
    final visited = <String>{};
    while (currentId != null && visited.add(currentId)) {
      final row = await (_db.select(
        _db.folders,
      )..where((f) => f.id.equals(currentId!))).getSingleOrNull();
      if (row == null) break;
      trail.insert(0, _mapFolder(row));
      currentId = row.parentId;
    }
    return trail;
  }

  Future<Map<String, int>> getActivePageCountsByNotebook() async {
    final rows = await (_db.select(
      _db.pages,
    )..where((pg) => pg.deletedAt.isNull())).get();
    final counts = <String, int>{};
    for (final r in rows) {
      counts[r.notebookId] = (counts[r.notebookId] ?? 0) + 1;
    }
    return counts;
  }

  // --- Folder CRUD + Soft Delete ---

  Future<Folder> createFolder({
    required String name,
    String? parentId,
    int colorArgb = 0xFF3B82F6,
  }) async {
    final now = DateTime.now();
    final id = _uuid.v4();
    await _db
        .into(_db.folders)
        .insert(
          db.FoldersCompanion.insert(
            id: id,
            parentId: Value(parentId),
            name: name.trim(),
            colorArgb: Value(colorArgb),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return Folder(
      id: id,
      name: name.trim(),
      parentId: parentId,
      colorArgb: colorArgb,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> renameFolder(String folderId, String newName) async {
    await (_db.update(_db.folders)..where((f) => f.id.equals(folderId))).write(
      db.FoldersCompanion(
        name: Value(newName.trim()),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> softDeleteFolder(String folderId) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(
        _db.folders,
      )..where((f) => f.id.equals(folderId))).write(
        db.FoldersCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      // Soft-delete direct notebooks inside the folder so Trash stays coherent.
      await (_db.update(_db.notebooks)
            ..where((n) => n.folderId.equals(folderId) & n.deletedAt.isNull()))
          .write(
            db.NotebooksCompanion(deletedAt: Value(now), updatedAt: Value(now)),
          );
    });
  }

  Future<void> restoreFolder(String folderId) async {
    final now = DateTime.now();
    final tombstones = await _tombstoneStore.loadAll();
    final notebooksInFolder = await (_db.select(
      _db.notebooks,
    )..where((n) => n.folderId.equals(folderId))).get();

    await _db.transaction(() async {
      await (_db.update(
        _db.folders,
      )..where((f) => f.id.equals(folderId))).write(
        db.FoldersCompanion(
          deletedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );
      for (final nb in notebooksInFolder) {
        final effectiveUpdatedAt = _effectiveRestoreTimestamp(
          now,
          tombstones[nb.id],
        );
        await (_db.update(
          _db.notebooks,
        )..where((n) => n.id.equals(nb.id))).write(
          db.NotebooksCompanion(
            deletedAt: const Value(null),
            updatedAt: Value(effectiveUpdatedAt),
          ),
        );
      }
    });
    for (final nb in notebooksInFolder) {
      await _tombstoneStore.removeTombstone(nb.id);
    }
  }

  Future<void> purgeFolder(String folderId) async {
    final notebooksInFolder = await (_db.select(
      _db.notebooks,
    )..where((n) => n.folderId.equals(folderId))).get();
    for (final nb in notebooksInFolder) {
      await purgeNotebook(nb.id);
    }
    // Re-parent any child folders to root rather than orphaning them.
    await (_db.update(_db.folders)..where((f) => f.parentId.equals(folderId)))
        .write(const db.FoldersCompanion(parentId: Value(null)));
    await (_db.delete(_db.folders)..where((f) => f.id.equals(folderId))).go();
  }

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
  }) async {
    final now = DateTime.now();
    final notebookId = _uuid.v4();

    await _db.transaction(() async {
      await _db
          .into(_db.notebooks)
          .insert(
            db.NotebooksCompanion.insert(
              id: notebookId,
              folderId: Value(folderId),
              title: title.trim(),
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
      title: title.trim(),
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
        title: Value(newTitle.trim()),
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
    final effectiveUpdatedAt = _effectiveRestoreTimestamp(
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

  static DateTime _effectiveRestoreTimestamp(
    DateTime now,
    NotebookTombstone? tombstone,
  ) {
    if (tombstone == null) return now;
    final nowTruncatedSecMs =
        (now.toUtc().millisecondsSinceEpoch ~/ 1000) * 1000;
    if (nowTruncatedSecMs > tombstone.deletedAtUtcMs) {
      return now;
    }
    final minRestoredMs = ((tombstone.deletedAtUtcMs ~/ 1000) + 1) * 1000;
    return DateTime.fromMillisecondsSinceEpoch(
      minRestoredMs,
      isUtc: true,
    ).toLocal();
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

  // --- PDF Local Copy & Import (delegated to PdfImportService) ---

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
  }) async {
    if (imagePaths.isEmpty) {
      throw ArgumentError.value(
        imagePaths,
        'imagePaths',
        'At least one image path is required.',
      );
    }

    final trimmedTitle = title.trim();
    final notebook = await createNotebook(
      title: trimmedTitle.isEmpty ? 'Shared Images' : trimmedTitle,
      folderId: folderId,
      coverColorArgb: coverColorArgb,
      defaultTemplate: PaperTemplate.blank,
      defaultBackground: PageBackground.white,
      createStarterPage: true,
    );

    try {
      final activePages = await getActivePages(notebook.id);
      final firstPage = activePages.first;

      for (var i = 0; i < imagePaths.length; i++) {
        final pageRecord = i == 0
            ? firstPage
            : await insertPage(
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

        await savePageSidecar(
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

  // --- Page CRUD, Reordering, Style & Ink Persistence ---

  Future<PageRecord> insertPage({
    required String notebookId,
    String? pageId,
    required int pageIndex,
    double widthPt = 595.0,
    double heightPt = 842.0,
    PageStyle style = const PageStyle(),
    int? pdfPageNumber,
  }) async {
    final now = DateTime.now();
    final id = pageId ?? _uuid.v4();
    final relPath = PageStorageService.relativeInkPath(notebookId, id);

    await _db.transaction(() async {
      // Shift following pages forward so `pageIndex` stays densely ordered.
      final existing =
          await (_db.select(_db.pages)
                ..where(
                  (pg) =>
                      pg.notebookId.equals(notebookId) &
                      pg.deletedAt.isNull() &
                      pg.pageIndex.isBiggerOrEqualValue(pageIndex),
                )
                ..orderBy([(pg) => OrderingTerm.desc(pg.pageIndex)]))
              .get();

      for (final pg in existing) {
        await (_db.update(_db.pages)..where((p0) => p0.id.equals(pg.id))).write(
          db.PagesCompanion(pageIndex: Value(pg.pageIndex + 1)),
        );
      }

      await _db
          .into(_db.pages)
          .insert(
            db.PagesCompanion.insert(
              id: id,
              notebookId: notebookId,
              pageIndex: pageIndex,
              widthPt: Value(widthPt),
              heightPt: Value(heightPt),
              templateType: Value(style.template.name),
              backgroundType: Value(style.background.name),
              pdfPageNumber: Value(pdfPageNumber),
              inkFileRelPath: relPath,
              createdAt: now,
              updatedAt: now,
            ),
          );

      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });

    return PageRecord(
      id: id,
      notebookId: notebookId,
      pageIndex: pageIndex,
      widthPt: widthPt,
      heightPt: heightPt,
      style: style,
      pdfPageNumber: pdfPageNumber,
      inkFileRelPath: relPath,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> updatePageStyle(
    String pageId,
    String notebookId,
    PageStyle style,
  ) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(
          templateType: Value(style.template.name),
          backgroundType: Value(style.background.name),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> updatePageOrder(
    String notebookId,
    List<String> orderedPageIds,
  ) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      for (var i = 0; i < orderedPageIds.length; i++) {
        await (_db.update(_db.pages)
              ..where((pg) => pg.id.equals(orderedPageIds[i])))
            .write(db.PagesCompanion(pageIndex: Value(i)));
      }
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> softDeletePage(String pageId, String notebookId) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      await _reindexActivePages(notebookId);
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> restorePage(String pageId) async {
    final row = await (_db.select(
      _db.pages,
    )..where((pg) => pg.id.equals(pageId))).getSingleOrNull();
    if (row == null) return;

    final now = DateTime.now();
    await _db.transaction(() async {
      final activeCount =
          (await (_db.select(_db.pages)..where(
                    (pg) =>
                        pg.notebookId.equals(row.notebookId) &
                        pg.deletedAt.isNull(),
                  ))
                  .get())
              .length;
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(
          deletedAt: const Value(null),
          pageIndex: Value(activeCount),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(_db.notebooks)
            ..where((n) => n.id.equals(row.notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> purgePage(String pageId) async {
    final row = await (_db.select(
      _db.pages,
    )..where((pg) => pg.id.equals(pageId))).getSingleOrNull();
    if (row == null) return;

    await (_db.delete(_db.pages)..where((pg) => pg.id.equals(pageId))).go();
    await _storage.deletePageFile(row.inkFileRelPath);
  }

  Future<void> emptyTrash() async {
    final deletedFolders = await (_db.select(
      _db.folders,
    )..where((f) => f.deletedAt.isNotNull())).get();
    final deletedNotebooks = await (_db.select(
      _db.notebooks,
    )..where((n) => n.deletedAt.isNotNull())).get();
    final deletedPages = await (_db.select(
      _db.pages,
    )..where((pg) => pg.deletedAt.isNotNull())).get();

    for (final nb in deletedNotebooks) {
      await purgeNotebook(nb.id);
    }
    for (final pg in deletedPages) {
      await purgePage(pg.id);
    }
    for (final f in deletedFolders) {
      await purgeFolder(f.id);
    }
  }

  /// Atomically writes a page's strokes to its `.ink` file and bumps timestamps.
  Future<void> savePageInk({
    required String notebookId,
    required String pageId,
    required List<Stroke> strokes,
  }) async {
    final relPath = await _storage.savePageStrokes(
      notebookId: notebookId,
      pageId: pageId,
      strokes: strokes,
    );
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(
          inkFileRelPath: Value(relPath),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<List<Stroke>> loadPageInk(PageRecord page) =>
      _storage.loadPageStrokes(page.inkFileRelPath);

  Future<void> savePageSidecar({
    required String notebookId,
    required String pageId,
    required PageSidecarData data,
  }) async {
    await _storage.savePageSidecar(
      notebookId: notebookId,
      pageId: pageId,
      data: data,
    );
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(updatedAt: Value(now)),
      );
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<PageSidecarData> loadPageSidecar({
    required String notebookId,
    required String pageId,
  }) => _storage.loadPageSidecar(notebookId: notebookId, pageId: pageId);

  Future<String> copyImageForNotebook({
    required String notebookId,
    required String sourceImagePath,
  }) => _storage.copyImageAsset(
    notebookId: notebookId,
    sourceFilePath: sourceImagePath,
  );

  Future<void> _reindexActivePages(String notebookId) async {
    final active =
        await (_db.select(_db.pages)
              ..where(
                (pg) =>
                    pg.notebookId.equals(notebookId) & pg.deletedAt.isNull(),
              )
              ..orderBy([(pg) => OrderingTerm.asc(pg.pageIndex)]))
            .get();
    for (var i = 0; i < active.length; i++) {
      if (active[i].pageIndex != i) {
        await (_db.update(_db.pages)..where((pg) => pg.id.equals(active[i].id)))
            .write(db.PagesCompanion(pageIndex: Value(i)));
      }
    }
  }

  // --- Mappers ---

  static Folder _mapFolder(db.Folder row) => Folder(
    id: row.id,
    name: row.name,
    parentId: row.parentId,
    colorArgb: row.colorArgb,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
  );

  static Notebook _mapNotebook(db.Notebook row) => Notebook(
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

  static PageRecord _mapPage(db.Page row) => PageRecord(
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
}
