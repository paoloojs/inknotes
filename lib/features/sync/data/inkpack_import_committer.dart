// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/logging/local_log_service.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/folder.dart';
import '../../library/domain/notebook.dart';
import '../../library/domain/page_record.dart';
import '../domain/inkpack_import_models.dart';
import 'inkpack_import_helpers.dart';

/// Transactional committer for validated `.inkpack` staging plans.
///
/// Guarantees all-or-nothing semantics across both filesystem and SQLite:
/// - Resolves per-notebook collision policies (`skip`, `overwrite`,
///   `importAsCopy`) cleanly without hardcoding localized suffixes in data.
/// - Preserves any existing directory for `overwrite` notebooks in a sibling
///   rollback backup before writing replacement files.
/// - Executes all folder, notebook, and page SQLite mutations inside a single
///   [LibraryRepository.runInTransaction] call.
/// - On any filesystem or database error mid-commit, rolls back the SQLite
///   transaction, deletes newly created directories, and restores all
///   overwritten directories intact.
final class InkpackImportCommitter {
  InkpackImportCommitter({
    required this._repository,
    required this._storage,
    required this._uuid,
    LocalLogService? logger,
  }) : _logger = logger ?? LocalLogService.instance;

  static const String _logSource = 'InkpackImportCommitter';

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;
  final LocalLogService _logger;

  /// Commits [plan] atomically into local storage and SQLite.
  Future<InkpackImportResult> commit(
    InkpackStagedPlan plan, {
    InkpackCollisionPolicy collisionPolicy =
        InkpackCollisionPolicy.importAsCopy,
    Map<String, InkpackCollisionPolicy>? collisionPoliciesByNotebookId,
    Future<void> Function(String notebookId, String stage)? onStageForTesting,
  }) async {
    final plannedCommits = <_PlannedNotebookCommit>[];
    var skippedCount = 0;
    var overwrittenCount = 0;
    var copiedCount = 0;

    // Phase 1: Decide collision actions (read-only against DB).
    for (final pkg in plan.notebooks) {
      final existing = await _repository.getNotebook(pkg.notebookId);
      final hasCollision = existing != null;
      final policy = hasCollision
          ? (collisionPoliciesByNotebookId?[pkg.notebookId] ?? collisionPolicy)
          : null;

      if (policy == InkpackCollisionPolicy.skip) {
        skippedCount++;
        continue;
      }

      final isOverwrite = policy == InkpackCollisionPolicy.overwrite;
      final isCopy = policy == InkpackCollisionPolicy.importAsCopy;
      final targetNotebookId = isCopy ? _uuid.v4() : pkg.notebookId;

      if (isOverwrite) {
        overwrittenCount++;
      } else if (isCopy) {
        copiedCount++;
      }

      final pageIdMap = <String, String>{
        for (final page in pkg.pages) page.id: isCopy ? _uuid.v4() : page.id,
      };

      plannedCommits.add(
        _PlannedNotebookCommit(
          pkg: pkg,
          targetNotebookId: targetNotebookId,
          isOverwrite: isOverwrite,
          isImportedCopy: isCopy,
          pageIdMap: pageIdMap,
        ),
      );
    }

    // If every notebook in a non-empty archive was skipped, avoid mutating
    // folders, files, or SQLite at all.
    if (plan.notebooks.isNotEmpty && plannedCommits.isEmpty) {
      return InkpackImportResult(
        importedNotebooks: const <Notebook>[],
        importedFoldersCount: 0,
        importedPagesCount: 0,
        renamedDueToCollisionCount: 0,
        skippedDueToCollisionCount: skippedCount,
        overwrittenDueToCollisionCount: 0,
        copiedDueToCollisionCount: 0,
      );
    }

    final fsActions = <_FsRollbackAction>[];
    final rollbackBackupDirs = <Directory>[];
    final notebooksRootDir = await _storage.directories.notebooksDir();

    try {
      // Phase 2: Stage/install all notebook files on disk with full rollback
      // tracking before touching SQLite.
      for (final item in plannedCommits) {
        await onStageForTesting?.call(item.pkg.notebookId, 'before_fs_install');
        await _installNotebookFilesWithRollbackTracking(
          item: item,
          notebooksRootDir: notebooksRootDir,
          fsActions: fsActions,
          rollbackBackupDirs: rollbackBackupDirs,
        );
        await onStageForTesting?.call(item.pkg.notebookId, 'after_fs_install');
      }

      // Phase 3: Commit all folder, notebook, and page rows inside one SQLite
      // transaction so any DB failure rolls back every row atomically.
      final dbResult = await _repository.runInTransaction(() async {
        final knownFolderIds = (await _repository.getAllActiveFolders())
            .map((f) => f.id)
            .toSet();
        var importedFoldersCount = 0;

        final folderColorByPathKey = <String, int>{};
        final orderedFolders = InkpackImportHelpers.sortFoldersTopologically(
          plan.folders,
        );
        final resolvedFolderByOrigId = <String, Folder>{};
        final folderPathByOrigId = <String, List<String>>{};

        for (final f in orderedFolders) {
          final parentResolved = f.parentId == null
              ? null
              : resolvedFolderByOrigId[f.parentId!];
          final parentPath = f.parentId == null
              ? const <String>[]
              : (folderPathByOrigId[f.parentId!] ?? const <String>[]);
          final currentPath = <String>[...parentPath, f.name.trim()];
          folderPathByOrigId[f.id] = currentPath;
          folderColorByPathKey[InkpackImportHelpers.folderPathKey(
                currentPath,
              )] =
              f.colorArgb;

          final ensured = await _repository.ensureFolderByName(
            f.name,
            parentId: parentResolved?.id,
            colorArgb: f.colorArgb,
          );
          if (knownFolderIds.add(ensured.id)) {
            importedFoldersCount++;
          }
          resolvedFolderByOrigId[f.id] = ensured;
        }

        final importedNotebooks = <Notebook>[];
        var importedPagesCount = 0;

        for (final item in plannedCommits) {
          final pkg = item.pkg;
          await onStageForTesting?.call(pkg.notebookId, 'before_db_notebook');

          String? targetFolderId;
          if (pkg.folderPath.isNotEmpty) {
            String? parentId;
            final walked = <String>[];
            for (final rawName in pkg.folderPath) {
              final name = rawName.trim();
              if (name.isEmpty) continue;
              walked.add(name);
              final colorArgb =
                  folderColorByPathKey[InkpackImportHelpers.folderPathKey(
                    walked,
                  )] ??
                  0xFF3B82F6;
              final folder = await _repository.ensureFolderByName(
                name,
                parentId: parentId,
                colorArgb: colorArgb,
              );
              if (knownFolderIds.add(folder.id)) {
                importedFoldersCount++;
              }
              parentId = folder.id;
            }
            targetFolderId = parentId;
          } else if (pkg.folderId != null &&
              resolvedFolderByOrigId.containsKey(pkg.folderId!)) {
            targetFolderId = resolvedFolderByOrigId[pkg.folderId!]!.id;
          }

          final targetSourcePdfRelPath = pkg.stagedSourcePdfPath != null
              ? PageStorageService.relativeSourcePdfPath(item.targetNotebookId)
              : null;

          final importedNotebook = Notebook(
            id: item.targetNotebookId,
            title: pkg.title,
            folderId: targetFolderId,
            notebookType: pkg.notebookType,
            coverColorArgb: pkg.coverColorArgb,
            defaultTemplate: pkg.defaultTemplate,
            defaultBackground: pkg.defaultBackground,
            sourcePdfRelPath: targetSourcePdfRelPath,
            isFavorite: pkg.isFavorite,
            isPinned: pkg.isPinned,
            isImportedCopy: item.isImportedCopy,
            createdAt: pkg.createdAt,
            updatedAt: pkg.updatedAt,
          );

          await _repository.upsertNotebookRecord(
            importedNotebook,
            removeTombstone: false,
          );

          if (item.isOverwrite) {
            await _repository.deletePagesForNotebookRecordsOnly(
              item.targetNotebookId,
            );
          }

          for (final page in pkg.pages) {
            final targetPageId = item.pageIdMap[page.id]!;
            await _repository.upsertPageRecord(
              PageRecord(
                id: targetPageId,
                notebookId: item.targetNotebookId,
                pageIndex: page.pageIndex,
                widthPt: page.widthPt,
                heightPt: page.heightPt,
                style: PageStyle(
                  template: page.templateType,
                  background: page.backgroundType,
                ),
                pdfPageNumber: page.pdfPageNumber,
                inkFileRelPath: PageStorageService.relativeInkPath(
                  item.targetNotebookId,
                  targetPageId,
                ),
                createdAt: page.createdAt,
                updatedAt: page.updatedAt,
              ),
            );
            importedPagesCount++;
          }

          importedNotebooks.add(importedNotebook);
        }

        return (
          notebooks: importedNotebooks,
          foldersCount: importedFoldersCount,
          pagesCount: importedPagesCount,
        );
      });

      // Phase 4: DB committed cleanly -> clear tombstones and discard rollback
      // backups.
      for (final nb in dbResult.notebooks) {
        await _repository.tombstoneStore.removeTombstone(nb.id);
      }
      for (final backupDir in rollbackBackupDirs) {
        await InkpackImportHelpers.deleteDirectoryBestEffort(
          backupDir,
          logger: _logger,
          logSource: _logSource,
        );
      }

      return InkpackImportResult(
        importedNotebooks: dbResult.notebooks,
        importedFoldersCount: dbResult.foldersCount,
        importedPagesCount: dbResult.pagesCount,
        renamedDueToCollisionCount: copiedCount,
        skippedDueToCollisionCount: skippedCount,
        overwrittenDueToCollisionCount: overwrittenCount,
        copiedDueToCollisionCount: copiedCount,
      );
    } on Object catch (e, st) {
      _logger.recordError(
        e,
        st,
        context: '$_logSource.commit (rolling back filesystem)',
      );
      await _rollbackFilesystem(fsActions);
      rethrow;
    }
  }

  Future<void> _installNotebookFilesWithRollbackTracking({
    required _PlannedNotebookCommit item,
    required Directory notebooksRootDir,
    required List<_FsRollbackAction> fsActions,
    required List<Directory> rollbackBackupDirs,
  }) async {
    final pkg = item.pkg;
    final targetDir = Directory(
      p.join(notebooksRootDir.path, item.targetNotebookId),
    );
    final existedBefore = await targetDir.exists();

    if (item.isOverwrite && existedBefore) {
      final backupDir = Directory(
        p.join(
          notebooksRootDir.path,
          '.inkpack_rollback_${item.targetNotebookId}_${_uuid.v4()}',
        ),
      );
      await targetDir.rename(backupDir.path);
      rollbackBackupDirs.add(backupDir);
      fsActions.add(
        _FsRollbackAction(targetDir: targetDir, restoreFromDir: backupDir),
      );
    } else if (!existedBefore) {
      fsActions.add(_FsRollbackAction(targetDir: targetDir));
    }

    final needsNotebookDir =
        pkg.stagedSourcePdfPath != null ||
        pkg.stagedAssetsByFileName.isNotEmpty ||
        pkg.pages.any((pg) => pg.stagedInkPath != null || pg.sidecar != null);
    if (!needsNotebookDir) return;

    await targetDir.create(recursive: true);

    if (pkg.stagedSourcePdfPath != null) {
      final pdfFile = File(p.join(targetDir.path, 'source.pdf'));
      await InkpackImportHelpers.copyFileAtomically(
        File(pkg.stagedSourcePdfPath!),
        pdfFile,
        logger: _logger,
        logSource: _logSource,
      );
    }

    if (pkg.stagedAssetsByFileName.isNotEmpty) {
      final assetsDir = Directory(p.join(targetDir.path, 'assets'));
      await assetsDir.create(recursive: true);
      for (final entry in pkg.stagedAssetsByFileName.entries) {
        final assetFile = File(p.join(assetsDir.path, entry.key));
        await InkpackImportHelpers.copyFileAtomically(
          File(entry.value),
          assetFile,
          logger: _logger,
          logSource: _logSource,
        );
      }
    }

    final availableAssetNames = pkg.stagedAssetsByFileName.keys.toSet();
    final hasPageFiles = pkg.pages.any(
      (pg) => pg.stagedInkPath != null || pg.sidecar != null,
    );
    if (!hasPageFiles) return;

    final pagesDir = Directory(p.join(targetDir.path, 'pages'));
    await pagesDir.create(recursive: true);
    for (final page in pkg.pages) {
      final targetPageId = item.pageIdMap[page.id]!;
      if (page.stagedInkPath != null) {
        final inkFile = File(p.join(pagesDir.path, '$targetPageId.ink'));
        await InkpackImportHelpers.copyFileAtomically(
          File(page.stagedInkPath!),
          inkFile,
          logger: _logger,
          logSource: _logSource,
        );
      }
      if (page.sidecar != null) {
        final rewritten = InkpackImportHelpers.rewriteSidecarForImport(
          page.sidecar!,
          targetNotebookId: item.targetNotebookId,
          availableAssetFileNames: availableAssetNames,
        );
        if (!rewritten.isEmpty) {
          final sidecarFile = File(p.join(pagesDir.path, '$targetPageId.json'));
          await _storage.writeStringAtomically(
            sidecarFile,
            rewritten.encodeJson(),
            createBackup: false,
          );
        }
      }
    }
  }

  Future<void> _rollbackFilesystem(List<_FsRollbackAction> actions) async {
    for (final action in actions.reversed) {
      try {
        await InkpackImportHelpers.deleteDirectoryBestEffort(
          action.targetDir,
          logger: _logger,
          logSource: _logSource,
        );
        final backup = action.restoreFromDir;
        if (backup != null && await backup.exists()) {
          await backup.rename(action.targetDir.path);
        }
      } on Object catch (e, st) {
        _logger.recordError(e, st, context: '$_logSource._rollbackFilesystem');
      }
    }
  }
}

final class _PlannedNotebookCommit {
  const _PlannedNotebookCommit({
    required this.pkg,
    required this.targetNotebookId,
    required this.isOverwrite,
    required this.isImportedCopy,
    required this.pageIdMap,
  });

  final InkpackStagedNotebook pkg;
  final String targetNotebookId;
  final bool isOverwrite;
  final bool isImportedCopy;
  final Map<String, String> pageIdMap;
}

final class _FsRollbackAction {
  const _FsRollbackAction({required this.targetDir, this.restoreFromDir});

  final Directory targetDir;
  final Directory? restoreFromDir;
}
