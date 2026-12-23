// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import '../../domain/page_record.dart';
import '../local_database.dart' as db;
import 'library_folder_store.dart';
import 'library_notebook_store.dart';
import 'library_page_store.dart';
import 'library_record_mapper.dart';
import 'library_repository_policies.dart';

/// Focused coordinator for unified local Trash streaming (`watchTrashItems`)
/// and full Trash purge (`emptyTrash`).
final class LibraryTrashStore {
  const LibraryTrashStore({
    required db.LocalDatabase database,
    required LibraryFolderStore folderStore,
    required LibraryNotebookStore notebookStore,
    required LibraryPageStore pageStore,
  }) : _db = database,
       _folders = folderStore,
       _notebooks = notebookStore,
       _pages = pageStore;

  final db.LocalDatabase _db;
  final LibraryFolderStore _folders;
  final LibraryNotebookStore _notebooks;
  final LibraryPageStore _pages;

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
      final items = LibraryRepositoryPolicies.buildTrashItems(
        deletedFolders: latestFolders.map(LibraryRecordMapper.mapFolder),
        allNotebooks: latestNotebooks.map(LibraryRecordMapper.mapNotebook),
        deletedPages: latestPages.map(LibraryRecordMapper.mapPage),
      );
      if (lastEmitted != null &&
          LibraryRepositoryPolicies.trashItemListsEqual(lastEmitted!, items)) {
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

  /// Permanently purges every soft-deleted notebook, page, and folder.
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
      await _notebooks.purgeNotebook(nb.id);
    }
    for (final pg in deletedPages) {
      await _pages.purgePage(pg.id);
    }
    for (final f in deletedFolders) {
      await _folders.purgeFolder(f.id);
    }
  }
}
