// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/inkpack_import_models.dart';

/// Pure helpers shared by `InkpackImportCommitter` for sidecar asset path
/// rewriting and deterministic parent-first folder ordering.
abstract final class InkpackImportHelpers {
  /// Rewrites sidecar image asset paths to [targetNotebookId] while preserving
  /// all page metadata including structured conflict fields.
  static PageSidecarData rewriteSidecarForImport(
    PageSidecarData sidecar, {
    required String targetNotebookId,
    required Set<String> availableAssetFileNames,
  }) {
    final rewrittenObjects = <PageObject>[
      for (final obj in sidecar.objects)
        if (obj is ImagePageObject)
          _rewriteImageObject(
            obj,
            targetNotebookId: targetNotebookId,
            availableAssetFileNames: availableAssetFileNames,
          )
        else
          obj,
    ];
    return PageSidecarData(
      objects: rewrittenObjects,
      rotationQuarterTurns: sidecar.rotationQuarterTurns,
      isBookmarked: sidecar.isBookmarked,
      outlineTitle: sidecar.outlineTitle,
      isConflictCopy: sidecar.isConflictCopy,
      conflictSourcePageIndex: sidecar.conflictSourcePageIndex,
    );
  }

  static ImagePageObject _rewriteImageObject(
    ImagePageObject obj, {
    required String targetNotebookId,
    required Set<String> availableAssetFileNames,
  }) {
    var rewrittenRelPath = '';
    if (obj.imageRelPath.isNotEmpty) {
      final normalized = _safeNormalizeRelPath(obj.imageRelPath);
      if (normalized.isNotEmpty) {
        final fileName = p.posix.basename(normalized);
        if (availableAssetFileNames.contains(fileName)) {
          rewrittenRelPath = PageStorageService.relativeImageAssetPath(
            targetNotebookId,
            fileName,
          );
        } else {
          rewrittenRelPath = normalized;
        }
      }
    }
    return ImagePageObject(
      id: obj.id,
      x: obj.x,
      y: obj.y,
      width: obj.width,
      height: obj.height,
      zIndex: obj.zIndex,
      isLocked: obj.isLocked,
      rotationRadians: obj.rotationRadians,
      imageRelPath: rewrittenRelPath,
      fallbackAbsPath: null,
    );
  }

  static String _safeNormalizeRelPath(String rawPath) {
    if (rawPath.isEmpty) return '';
    try {
      return AppDirectories.normalizeRelativePath(rawPath);
    } on FormatException {
      return '';
    }
  }

  /// Orders folders parent-first while tolerating orphan/cyclic parent IDs.
  static List<InkpackStagedFolder> sortFoldersTopologically(
    List<InkpackStagedFolder> folders,
  ) {
    final byId = <String, InkpackStagedFolder>{
      for (final f in folders) f.id: f,
    };
    final result = <InkpackStagedFolder>[];
    final visited = <String>{};
    final visiting = <String>{};

    void visit(InkpackStagedFolder folder) {
      if (visited.contains(folder.id) || !visiting.add(folder.id)) return;
      final parentId = folder.parentId;
      if (parentId != null && byId.containsKey(parentId)) {
        visit(byId[parentId]!);
      }
      visiting.remove(folder.id);
      visited.add(folder.id);
      result.add(folder);
    }

    for (final folder in folders) {
      visit(folder);
    }
    return result;
  }

  /// Case-insensitive path key used to match folder colors along a path.
  static String folderPathKey(List<String> segments) =>
      segments.map((s) => s.trim().toLowerCase()).join('\u001F');

  /// Copies [source] to [target] via a temporary sibling file + atomic rename.
  static Future<void> copyFileAtomically(
    File source,
    File target, {
    required LocalLogService logger,
    required String logSource,
  }) async {
    final tmpFile = PageStorageService.tempFileFor(target);
    try {
      await source.copy(tmpFile.path);
      try {
        await tmpFile.rename(target.path);
      } on FileSystemException {
        if (await target.exists()) {
          await target.delete();
        }
        await tmpFile.rename(target.path);
      }
    } finally {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } on FileSystemException catch (e) {
          logger.log(
            'Cleanup of staged temp file failed: ${e.message}',
            level: LogLevel.warn,
            source: logSource,
          );
        }
      }
    }
  }

  /// Best-effort recursive directory deletion with brief Windows handle retries.
  static Future<void> deleteDirectoryBestEffort(
    Directory dir, {
    required LocalLogService logger,
    required String logSource,
  }) async {
    if (!await dir.exists()) return;
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException catch (e) {
        if (attempt == 4) {
          logger.log(
            'Failed to clean up directory during inkpack commit: ${e.message}',
            level: LogLevel.warn,
            source: logSource,
          );
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }
}
