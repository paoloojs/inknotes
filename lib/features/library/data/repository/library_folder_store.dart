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
      final allFolders = await _db.select(_db.folders).get();
      final childrenByParent = <String, List<String>>{};
      final folderById = <String, db.Folder>{};
      for (final f in allFolders) {
        folderById[f.id] = f;
        final pid = f.parentId;
        if (pid != null) {
          childrenByParent.putIfAbsent(pid, () => <String>[]).add(f.id);
        }
      }

      // Cycle-safe BFS collecting folderId and all descendant folder IDs.
      final subtreeIds = <String>{folderId};
      final stack = <String>[folderId];
      while (stack.isNotEmpty) {
        final current = stack.removeLast();
        for (final childId in childrenByParent[current] ?? const <String>[]) {
          if (subtreeIds.add(childId)) {
            stack.add(childId);
          }
        }
      }

      // Ensure our batch deletedAt timestamp is strictly newer (at SQLite's
      // 1-second timestamp precision) than any item already trashed in this
      // subtree so restoring this folder never resurrects individually trashed
      // children.
      var maxExistingDeletedSec = -1;
      for (final id in subtreeIds) {
        final deleted = folderById[id]?.deletedAt;
        if (deleted != null) {
          final sec = deleted.toUtc().millisecondsSinceEpoch ~/ 1000;
          if (sec > maxExistingDeletedSec) maxExistingDeletedSec = sec;
        }
      }
      final existingTrashedNotebooks =
          await (_db.select(_db.notebooks)..where(
                (n) => n.folderId.isIn(subtreeIds) & n.deletedAt.isNotNull(),
              ))
              .get();
      for (final nb in existingTrashedNotebooks) {
        final sec = nb.deletedAt!.toUtc().millisecondsSinceEpoch ~/ 1000;
        if (sec > maxExistingDeletedSec) maxExistingDeletedSec = sec;
      }

      var effectiveNow = now;
      final nowSec = now.toUtc().millisecondsSinceEpoch ~/ 1000;
      if (maxExistingDeletedSec >= 0 && nowSec <= maxExistingDeletedSec) {
        effectiveNow = DateTime.fromMillisecondsSinceEpoch(
          (maxExistingDeletedSec + 1) * 1000,
          isUtc: true,
        ).toLocal();
      }

      await (_db.update(
        _db.folders,
      )..where((f) => f.id.isIn(subtreeIds) & f.deletedAt.isNull())).write(
        db.FoldersCompanion(
          deletedAt: Value(effectiveNow),
          updatedAt: Value(effectiveNow),
        ),
      );
      await (_db.update(_db.notebooks)
            ..where((n) => n.folderId.isIn(subtreeIds) & n.deletedAt.isNull()))
          .write(
            db.NotebooksCompanion(
              deletedAt: Value(effectiveNow),
              updatedAt: Value(effectiveNow),
            ),
          );
    });
  }

  Future<void> restoreFolder(String folderId) async {
    final now = DateTime.now();
    final tombstones = await _tombstoneStore.loadAll();
    final restoredNotebookIds = <String>[];

    await _db.transaction(() async {
      final target = await (_db.select(
        _db.folders,
      )..where((f) => f.id.equals(folderId))).getSingleOrNull();
      if (target == null) return;

      // Mirror restoreNotebook: if parent folder is missing or still in Trash,
      // re-parent the restored folder to root so it does not become orphaned.
      String? targetParentId = target.parentId;
      if (targetParentId != null) {
        final parent = await (_db.select(
          _db.folders,
        )..where((f) => f.id.equals(targetParentId!))).getSingleOrNull();
        if (parent == null || parent.deletedAt != null) {
          targetParentId = null;
        }
      }

      final targetDeletedAt = target.deletedAt;
      final restoredFolderIds = <String>{folderId};

      if (targetDeletedAt != null) {
        final allFolders = await _db.select(_db.folders).get();
        final childrenByParent = <String, List<db.Folder>>{};
        for (final f in allFolders) {
          final pid = f.parentId;
          if (pid != null) {
            childrenByParent.putIfAbsent(pid, () => <db.Folder>[]).add(f);
          }
        }

        // Cycle-safe traversal restoring ONLY descendant folders that were
        // soft-deleted together with this folder (identical deletedAt).
        final stack = <String>[folderId];
        while (stack.isNotEmpty) {
          final current = stack.removeLast();
          for (final child
              in childrenByParent[current] ?? const <db.Folder>[]) {
            if (child.deletedAt == targetDeletedAt &&
                restoredFolderIds.add(child.id)) {
              stack.add(child.id);
            }
          }
        }
      }

      await (_db.update(
        _db.folders,
      )..where((f) => f.id.equals(folderId))).write(
        db.FoldersCompanion(
          parentId: Value(targetParentId),
          deletedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );

      final descendantFolderIds = restoredFolderIds
          .where((id) => id != folderId)
          .toSet();
      if (descendantFolderIds.isNotEmpty) {
        await (_db.update(
          _db.folders,
        )..where((f) => f.id.isIn(descendantFolderIds))).write(
          db.FoldersCompanion(
            deletedAt: const Value(null),
            updatedAt: Value(now),
          ),
        );
      }

      if (targetDeletedAt != null) {
        final notebooksInSubtree =
            await (_db.select(_db.notebooks)..where(
                  (n) =>
                      n.folderId.isIn(restoredFolderIds) &
                      n.deletedAt.equals(targetDeletedAt),
                ))
                .get();
        for (final nb in notebooksInSubtree) {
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
          restoredNotebookIds.add(nb.id);
        }
      }
    });

    for (final nbId in restoredNotebookIds) {
      await _tombstoneStore.removeTombstone(nbId);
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
