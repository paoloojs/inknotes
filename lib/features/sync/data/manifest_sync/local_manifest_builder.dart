// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../../core/logging/local_log_service.dart';
import '../../../../shared/platform/app_directories.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/notebook_tombstone.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'manifest_sync_security.dart';

/// Snapshot of active local notebooks and their freshly stamped manifests
/// produced by [LocalManifestBuilder.scanAndStampAllLocal].
final class LocalScanSnapshot {
  const LocalScanSnapshot({
    required this.notebooksById,
    required this.manifests,
    required this.errors,
    required this.failedNotebookIds,
  });

  final Map<String, Notebook> notebooksById;
  final Map<String, NotebookManifest> manifests;
  final List<String> errors;
  final Set<String> failedNotebookIds;
}

/// Builds local [NotebookManifest] snapshots using streaming SHA-256 hashing in
/// a background isolate and decodes remote manifest/tombstone JSON payloads off
/// the main isolate.
final class LocalManifestBuilder {
  const LocalManifestBuilder({
    required this._repository,
    required this._storage,
    required this._logger,
    this.logSource = 'ManifestSyncEngine',
  });

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final LocalLogService _logger;
  final String logSource;

  /// Scans all active local notebooks, builds and stamps their manifests in
  /// background isolates, and writes each `manifest.json` atomically.
  Future<LocalScanSnapshot> scanAndStampAllLocal({
    required Map<String, NotebookManifest> baseManifests,
    required String localNodeId,
    SyncCancellationToken? cancellationToken,
    void Function(int processed, int total, String? title)? onNotebookScanned,
  }) async {
    final localNotebooks = await _repository.getAllActiveNotebooks();
    final notebooksById = <String, Notebook>{};
    final manifests = <String, NotebookManifest>{};
    final errors = <String>[];
    final failedNotebookIds = <String>{};

    onNotebookScanned?.call(0, localNotebooks.length, null);

    for (var i = 0; i < localNotebooks.length; i++) {
      throwIfSyncCancelled(cancellationToken);
      final nb = localNotebooks[i];
      try {
        final rawManifest = await buildInIsolate(nb);
        final priorManifest =
            baseManifests[nb.id] ?? await readPriorLocalManifest(nb.id);
        final stamped = ManifestSyncPlanner.stampLocalManifest(
          rawManifest,
          base: baseManifests[nb.id],
          priorLocalManifest: priorManifest,
          nodeId: localNodeId,
        );
        await stamped.writeAtomicallyToLocal(_storage);
        notebooksById[nb.id] = nb;
        manifests[nb.id] = stamped;
      } on SyncCancelledException {
        rethrow;
      } on Object catch (e) {
        errors.add('Local manifest build failed for notebook ${nb.id}: $e');
        failedNotebookIds.add(nb.id);
      }
      onNotebookScanned?.call(i + 1, localNotebooks.length, nb.title);
    }

    return LocalScanSnapshot(
      notebooksById: notebooksById,
      manifests: manifests,
      errors: errors,
      failedNotebookIds: failedNotebookIds,
    );
  }

  /// Reads the previously persisted local `manifest.json` for [notebookId],
  /// recovering any orphan `.tmp` file first. Returns `null` if absent or
  /// unreadable.
  Future<NotebookManifest?> readPriorLocalManifest(String notebookId) async {
    try {
      final file = await _storage.resolveFile(
        PageStorageService.relativeManifestPath(notebookId),
      );
      await _storage.recoverOrphanTempFile(file);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      return NotebookManifest.decodeJson(raw);
    } on Object catch (e) {
      _logger.log(
        'Ignoring unreadable prior local manifest for notebook "$notebookId": $e',
        level: LogLevel.warn,
        source: logSource,
      );
      return null;
    }
  }

  /// Phase 1 (main isolate): reads local SQLite metadata, resolves paths, and
  /// recovers any orphan `.tmp` files.
  /// Phase 2 (background isolate): streams local files through SHA-256 and
  /// assembles the immutable [NotebookManifest].
  Future<NotebookManifest> buildInIsolate(Notebook notebook) async {
    final breadcrumb = await _repository.getFolderBreadcrumb(notebook.folderId);
    final folderPath = List<String>.unmodifiable(<String>[
      for (final folder in breadcrumb) folder.name,
    ]);

    final activePages = await _repository.getActivePages(notebook.id);
    final pageJobs = <_LocalPageHashJob>[];
    for (final page in activePages) {
      final inkRelPath = page.inkFileRelPath.isNotEmpty
          ? page.inkFileRelPath
          : PageStorageService.relativeInkPath(notebook.id, page.id);
      final inkFile = await _storage.resolveFile(inkRelPath);
      await _storage.recoverOrphanTempFile(inkFile);

      final sidecarFile = await _storage.resolveFile(
        PageStorageService.relativeSidecarPath(notebook.id, page.id),
      );
      await _storage.recoverOrphanTempFile(sidecarFile);

      pageJobs.add(
        _LocalPageHashJob(
          id: page.id,
          pageIndex: page.pageIndex,
          widthPt: page.widthPt,
          heightPt: page.heightPt,
          templateType: page.style.template.name,
          backgroundType: page.style.background.name,
          pdfPageNumber: page.pdfPageNumber,
          updatedAtUtcMicros: page.updatedAt.toUtc().microsecondsSinceEpoch,
          inkFilePath: inkFile.path,
          sidecarFilePath: sidecarFile.path,
        ),
      );
    }

    final pdfFile = await _storage.resolveFile(
      PageStorageService.relativeSourcePdfPath(notebook.id),
    );
    await _storage.recoverOrphanTempFile(pdfFile);

    final notebooksRoot = await _storage.directories.notebooksDir();
    final normalizedNbId = AppDirectories.normalizeRelativePath(notebook.id);
    final assetsPath = p.join(notebooksRoot.path, normalizedNbId, 'assets');
    final safeAssetsDirPath =
        p.isWithin(
          p.canonicalize(notebooksRoot.path),
          p.canonicalize(assetsPath),
        )
        ? assetsPath
        : null;

    final request = _LocalManifestBuildRequest(
      notebookId: notebook.id,
      title: notebook.title,
      folderPath: folderPath,
      notebookType: notebook.notebookType.name,
      coverColorArgb: notebook.coverColorArgb,
      defaultTemplate: notebook.defaultTemplate.name,
      defaultBackground: notebook.defaultBackground.name,
      isFavorite: notebook.isFavorite,
      isPinned: notebook.isPinned,
      createdAtUtcMicros: notebook.createdAt.toUtc().microsecondsSinceEpoch,
      updatedAtUtcMicros: notebook.updatedAt.toUtc().microsecondsSinceEpoch,
      sourcePdfFilePath: pdfFile.path,
      safeAssetsDirPath: safeAssetsDirPath,
      pages: List<_LocalPageHashJob>.unmodifiable(pageJobs),
    );

    return Isolate.run(() => _buildLocalManifestIsolateEntry(request));
  }

  /// Decodes a remote `manifest.json` UTF-8 byte buffer in a background
  /// isolate.
  static Future<NotebookManifest> decodeRemoteManifestInIsolate(
    Uint8List bytes,
  ) => Isolate.run(() => NotebookManifest.decodeJson(utf8.decode(bytes)));

  /// Decodes a remote `.tombstone.json` UTF-8 byte buffer in a background
  /// isolate.
  static Future<NotebookTombstone> decodeRemoteTombstoneInIsolate(
    Uint8List bytes,
  ) => Isolate.run(() => NotebookTombstone.decodeJson(utf8.decode(bytes)));
}

// -----------------------------------------------------------------------------
// Background-Isolate DTOs & Top-Level Entrypoints (100% pure-Dart sendable)
// -----------------------------------------------------------------------------

final class _LocalPageHashJob {
  const _LocalPageHashJob({
    required this.id,
    required this.pageIndex,
    required this.widthPt,
    required this.heightPt,
    required this.templateType,
    required this.backgroundType,
    required this.pdfPageNumber,
    required this.updatedAtUtcMicros,
    required this.inkFilePath,
    required this.sidecarFilePath,
  });

  final String id;
  final int pageIndex;
  final double widthPt;
  final double heightPt;
  final String templateType;
  final String backgroundType;
  final int? pdfPageNumber;
  final int updatedAtUtcMicros;
  final String inkFilePath;
  final String sidecarFilePath;
}

final class _LocalManifestBuildRequest {
  const _LocalManifestBuildRequest({
    required this.notebookId,
    required this.title,
    required this.folderPath,
    required this.notebookType,
    required this.coverColorArgb,
    required this.defaultTemplate,
    required this.defaultBackground,
    required this.isFavorite,
    required this.isPinned,
    required this.createdAtUtcMicros,
    required this.updatedAtUtcMicros,
    required this.sourcePdfFilePath,
    required this.safeAssetsDirPath,
    required this.pages,
  });

  final String notebookId;
  final String title;
  final List<String> folderPath;
  final String notebookType;
  final int coverColorArgb;
  final String defaultTemplate;
  final String defaultBackground;
  final bool isFavorite;
  final bool isPinned;
  final int createdAtUtcMicros;
  final int updatedAtUtcMicros;
  final String sourcePdfFilePath;
  final String? safeAssetsDirPath;
  final List<_LocalPageHashJob> pages;
}

/// Computes lowercase hex SHA-256 of [filePath] by streaming chunks so large
/// PDFs and images are never loaded wholly into RAM.
Future<String?> _hashFileStreaming(String filePath) async {
  final file = File(filePath);
  if (!await file.exists()) return null;
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

Future<NotebookManifest> _buildLocalManifestIsolateEntry(
  _LocalManifestBuildRequest request,
) async {
  final manifestPages = <ManifestPageEntry>[];
  for (final page in request.pages) {
    final inkSha256 = await _hashFileStreaming(page.inkFilePath);
    final sidecarSha256 = await _hashFileStreaming(page.sidecarFilePath);
    manifestPages.add(
      ManifestPageEntry(
        id: page.id,
        pageIndex: page.pageIndex,
        widthPt: page.widthPt,
        heightPt: page.heightPt,
        templateType: page.templateType,
        backgroundType: page.backgroundType,
        pdfPageNumber: page.pdfPageNumber,
        inkSha256: inkSha256,
        sidecarSha256: sidecarSha256,
        updatedAt: DateTime.fromMicrosecondsSinceEpoch(
          page.updatedAtUtcMicros,
          isUtc: true,
        ),
      ),
    );
  }

  final sourcePdfSha256 = await _hashFileStreaming(request.sourcePdfFilePath);

  final assetHashes = <String, String>{};
  final assetsDirPath = request.safeAssetsDirPath;
  if (assetsDirPath != null) {
    final assetsDir = Directory(assetsDirPath);
    if (await assetsDir.exists()) {
      final entries = <File>[];
      await for (final entity in assetsDir.list(
        recursive: false,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (ManifestSyncSecurity.shouldIgnoreSyncAssetFile(name)) continue;
        entries.add(entity);
      }
      entries.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
      for (final file in entries) {
        final name = p.basename(file.path);
        final digest = await _hashFileStreaming(file.path);
        if (digest != null) {
          assetHashes[name] = digest;
        }
      }
    }
  }

  return NotebookManifest(
    schemaVersion: NotebookManifest.currentSchemaVersion,
    notebookId: request.notebookId,
    title: request.title,
    folderPath: request.folderPath,
    notebookType: request.notebookType,
    coverColorArgb: request.coverColorArgb,
    defaultTemplate: request.defaultTemplate,
    defaultBackground: request.defaultBackground,
    sourcePdfSha256: sourcePdfSha256,
    isFavorite: request.isFavorite,
    isPinned: request.isPinned,
    createdAt: DateTime.fromMicrosecondsSinceEpoch(
      request.createdAtUtcMicros,
      isUtc: true,
    ),
    updatedAt: DateTime.fromMicrosecondsSinceEpoch(
      request.updatedAtUtcMicros,
      isUtc: true,
    ),
    pages: manifestPages,
    assetHashes: assetHashes,
  );
}
