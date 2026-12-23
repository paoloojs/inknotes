// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../sync/domain/notebook_tombstone.dart';
import '../../domain/folder.dart';
import '../local_database.dart' as db;
import 'library_notebook_store.dart';
import 'library_record_mapper.dart';
import 'library_repository_policies.dart';

/// Focused Drift store for `Folders`: hierarchy streams, queries, cycle-safe
/// breadcrumb resolution, CRUD, soft-delete, restore, and purge.
final class LibraryFolderStore {
  const LibraryFolderStore({
    required db.LocalDatabase database,
    required this._tombstoneStore,
    required LibraryNotebookStore notebookStore,
    required this._uuid,
  }) : _db = database,
       _notebooks = notebookStore;

  final db.LocalDatabase _db;
  final NotebookTombstoneStore _tombstoneStore;
  final LibraryNotebookStore _notebooks;
  final Uuid _uuid;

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
    return query.watch().map(
      (rows) => rows.map(LibraryRecordMapper.mapFolder).toList(),
    );
  }

  Stream<List<Folder>> watchAllActiveFolders() {
    final query = _db.select(_db.folders)
      ..where((f) => f.deletedAt.isNull())
      ..orderBy([(f) => OrderingTerm.asc(f.name)]);
    return query.watch().map(
      (rows) => rows.map(LibraryRecordMapper.mapFolder).toList(),
    );
  }

  Future<List<Folder>> getAllActiveFolders() async {
    final rows =
        await (_db.select(_db.folders)
              ..where((f) => f.deletedAt.isNull())
              ..orderBy([(f) => OrderingTerm.asc(f.name)]))
            .get();
    return rows.map(LibraryRecordMapper.mapFolder).toList();
  }

  Future<Folder?> getFolder(String folderId) async {
    final row = await (_db.select(
      _db.folders,
    )..where((f) => f.id.equals(folderId))).getSingleOrNull();
    return row == null ? null : LibraryRecordMapper.mapFolder(row);
  }

  /// Returns all folder rows (both active and soft-deleted in Trash).
  Future<List<Folder>> getAllFoldersIncludingTrashed() async {
    final rows = await _db.select(_db.folders).get();
    return rows.map(LibraryRecordMapper.mapFolder).toList();
  }

  /// Finds an active folder with the same [name] (case-insensitive) under
  /// [parentId], or creates a new one if absent.
  Future<Folder> ensureFolderByName(
    String name, {
    String? parentId,
    int colorArgb = 0xFF3B82F6,
  }) async {
    final trimmed = LibraryRepositoryPolicies.normalizeEntityName(name);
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
        return LibraryRecordMapper.mapFolder(row);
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
          LibraryRecordMapper.folderUpsertCompanion(folder),
        );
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
      trail.insert(0, LibraryRecordMapper.mapFolder(row));
      currentId = row.parentId;
    }
    return trail;
  }

  Future<Folder> createFolder({
    required String name,
    String? parentId,
    int colorArgb = 0xFF3B82F6,
  }) async {
    final now = DateTime.now();
    final id = _uuid.v4();
    final normalizedName = LibraryRepositoryPolicies.normalizeEntityName(name);
    await _db
        .into(_db.folders)
        .insert(
          db.FoldersCompanion.insert(
            id: id,
            parentId: Value(parentId),
            name: normalizedName,
            colorArgb: Value(colorArgb),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return Folder(
      id: id,
      name: normalizedName,
      parentId: parentId,
      colorArgb: colorArgb,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> renameFolder(String folderId, String newName) async {
    await (_db.update(_db.folders)..where((f) => f.id.equals(folderId))).write(
      db.FoldersCompanion(
        name: Value(LibraryRepositoryPolicies.normalizeEntityName(newName)),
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
        final effectiveUpdatedAt =
            LibraryRepositoryPolicies.effectiveRestoreTimestamp(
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
      await _notebooks.purgeNotebook(nb.id);
    }
    // Re-parent any child folders to root rather than orphaning them.
    await (_db.update(_db.folders)..where((f) => f.parentId.equals(folderId)))
        .write(const db.FoldersCompanion(parentId: Value(null)));
    await (_db.delete(_db.folders)..where((f) => f.id.equals(folderId))).go();
  }
}
