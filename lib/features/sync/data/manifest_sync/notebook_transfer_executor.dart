// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../../core/logging/local_log_service.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../../library/domain/page_record.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/sync_blob_paths.dart';
import '../../domain/sync_remote_provider.dart';
import '../sync_remote_lock_manager.dart';
import '../sync_streaming_transfer.dart';
import 'local_manifest_builder.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'manifest_sync_security.dart';
import 'sync_payload_transfer.dart';

/// Executes whole-notebook sync transfers:
/// - **Case A:** Uploading a local-only notebook to the remote provider.
/// - **Case B:** Staging, verifying, and atomically installing a remote-only
///   notebook into local storage and SQLite.
final class NotebookTransferExecutor {
  const NotebookTransferExecutor({
    required this._repository,
    required this._storage,
    required this._lockManager,
    required this._manifestBuilder,
    required this._payloadTransfer,
    required this._logger,
    this.logSource = 'ManifestSyncEngine',
  });

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final SyncRemoteLockManager _lockManager;
  final LocalManifestBuilder _manifestBuilder;
  final SyncPayloadTransfer _payloadTransfer;
  final LocalLogService _logger;
  final String logSource;

  /// Uploads a local-only notebook (`source.pdf`, image assets, page `.ink` and
  /// `.json` sidecars to immutable content-addressed keys, and finally
  /// `manifest.json` with `If-None-Match: *`).
  Future<
    ({int uploadedPages, bool committed, NotebookManifest uploadedManifest})
  >
  uploadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest local,
    required List<SyncWarning> warnings,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = local.notebookId;

    if (local.sourcePdfSha256 != null) {
      throwIfSyncCancelled(cancellationToken);
      await _payloadTransfer.uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
    }

    for (final rawAssetKey in local.assetHashes.keys) {
      throwIfSyncCancelled(cancellationToken);
      final assetName = ManifestSyncSecurity.extractSafeAssetFileName(
        notebookId,
        rawAssetKey,
      );
      await _payloadTransfer.uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeImageAssetPath(
          notebookId,
          assetName,
        ),
      );
    }

    var pagesUploaded = 0;
    final uploadedPages = <ManifestPageEntry>[];
    for (final page in local.pages) {
      throwIfSyncCancelled(cancellationToken);
      String? inkBlobPath;
      if (page.inkSha256 != null) {
        inkBlobPath = SyncBlobPaths.pageInkBlobPath(
          notebookId,
          page.id,
          page.inkSha256!,
        );
        await _payloadTransfer.uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeInkPath(notebookId, page.id),
          remoteRelativePath: inkBlobPath,
        );
      }
      String? sidecarBlobPath;
      if (page.sidecarSha256 != null) {
        sidecarBlobPath = SyncBlobPaths.pageSidecarBlobPath(
          notebookId,
          page.id,
          page.sidecarSha256!,
        );
        await _payloadTransfer.uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeSidecarPath(
            notebookId,
            page.id,
          ),
          remoteRelativePath: sidecarBlobPath,
        );
      }
      uploadedPages.add(
        page.copyWith(
          inkBlobPath: inkBlobPath,
          clearInkBlobPath: inkBlobPath == null,
          sidecarBlobPath: sidecarBlobPath,
          clearSidecarBlobPath: sidecarBlobPath == null,
        ),
      );
      pagesUploaded++;
      onPageProcessed?.call();
    }

    final uploadedManifest = local.copyWith(pages: uploadedPages);
    throwIfSyncCancelled(cancellationToken);
    final manifestPath = PageStorageService.relativeManifestPath(notebookId);
    final committed = await _lockManager.uploadManifestConditionally(
      provider: provider,
      manifestPath: manifestPath,
      bytes: Uint8List.fromList(utf8.encode(uploadedManifest.encodeJson())),
      ifNoneMatch: true,
    );
    if (!committed) {
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.manifestPreconditionFailed,
          notebookId: notebookId,
          detailPath: manifestPath,
          message: 'manifest_precondition_failed:$notebookId',
        ),
      );
      _logger.log(
        'Conditional manifest creation failed (HTTP 412) for notebook '
        '"$notebookId"; skipping commit safely for next sync merge.',
        level: LogLevel.warn,
        source: logSource,
      );
    } else {
      await uploadedManifest.writeAtomicallyToLocal(_storage);
    }
    return (
      uploadedPages: pagesUploaded,
      committed: committed,
      uploadedManifest: uploadedManifest,
    );
  }

  /// Downloads, verifies (SHA-256 + `INK1` + sidecar sanitization), and
  /// atomically installs a remote-only notebook into local storage and SQLite.
  Future<({int downloadedPages, NotebookManifest baseManifest})>
  downloadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest remote,
    required DateTime nowUtc,
    required String localNodeId,
    required bool remoteClockSkewed,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = remote.notebookId;
    ManifestSyncSecurity.validateSingleId(notebookId, 'notebookId');

    final hasSourcePdf = remote.sourcePdfSha256 != null;
    final sortedPages = remote.normalizedOrderedPages;

    // Stage and validate all remote binaries on disk inside an isolated
    // staging directory so large PDFs/assets never buffer in RAM and a bad
    // hash, corrupt `.ink`, or cancellation never leaves partial local files
    // or half-written SQLite rows.
    final stagingDir = await SyncStreamingTransfer.createStagingDir(
      _storage,
      prefix: 'nb_${notebookId}_',
    );
    try {
      File? stagedPdfFile;
      if (hasSourcePdf) {
        throwIfSyncCancelled(cancellationToken);
        stagedPdfFile =
            await SyncStreamingTransfer.downloadVerifiedToStagedFile(
              provider: provider,
              stagingDir: stagingDir,
              relativePath: PageStorageService.relativeSourcePdfPath(
                notebookId,
              ),
              expectedSha256: remote.sourcePdfSha256!,
              stagedFileName: 'source.pdf',
            );
      }

      final stagedAssets = <String, File>{};
      var assetIndex = 0;
      for (final entry in remote.assetHashes.entries) {
        throwIfSyncCancelled(cancellationToken);
        final assetName = ManifestSyncSecurity.extractSafeAssetFileName(
          notebookId,
          entry.key,
        );
        final assetRelPath = PageStorageService.relativeImageAssetPath(
          notebookId,
          assetName,
        );
        stagedAssets[assetName] =
            await SyncStreamingTransfer.downloadVerifiedToStagedFile(
              provider: provider,
              stagingDir: stagingDir,
              relativePath: assetRelPath,
              expectedSha256: entry.value,
              stagedFileName: 'asset_${assetIndex++}.bin',
            );
      }

      final stagedPages = <StagedRemotePage>[];
      for (final page in sortedPages) {
        throwIfSyncCancelled(cancellationToken);
        ManifestSyncSecurity.validateSingleId(page.id, 'pageId');
        final payload = await _payloadTransfer.downloadAndValidatePagePayload(
          provider: provider,
          notebookId: notebookId,
          entry: page,
          stagingDir: stagingDir,
        );
        stagedPages.add(StagedRemotePage(entry: page, payload: payload));
        onPageProcessed?.call();
      }

      // Final cancellation gate before committing atomically to disk & SQLite.
      throwIfSyncCancelled(cancellationToken);

      // All payloads verified -> commit atomically to filesystem & local SQLite.
      await _storage.directories.notebookDir(notebookId);
      if (stagedPdfFile != null) {
        final pdfFile = await _storage.resolveFile(
          PageStorageService.relativeSourcePdfPath(notebookId),
        );
        await SyncStreamingTransfer.installStagedFileAtomically(
          stagedPdfFile,
          pdfFile,
        );
      }

      if (stagedAssets.isNotEmpty) {
        await _storage.directories.notebookAssetsDir(notebookId);
        for (final asset in stagedAssets.entries) {
          final assetFile = await _storage.resolveFile(
            PageStorageService.relativeImageAssetPath(notebookId, asset.key),
          );
          await SyncStreamingTransfer.installStagedFileAtomically(
            asset.value,
            assetFile,
          );
        }
      }

      if (stagedPages.isNotEmpty) {
        await _storage.directories.notebookPagesDir(notebookId);
        for (final staged in stagedPages) {
          await _payloadTransfer.writePagePayloadAtomically(
            notebookId: notebookId,
            pageId: staged.entry.id,
            payload: staged.payload,
          );
        }
      }
    } finally {
      await SyncStreamingTransfer.deleteStagingDirSafely(
        stagingDir,
        logger: _logger,
        logSource: logSource,
      );
    }

    final safeCreatedAt = ManifestSyncPlanner.clampTimestamp(
      remote.createdAt,
      nowUtc,
      clamp: remoteClockSkewed,
    );
    final safeUpdatedAt = ManifestSyncPlanner.clampTimestamp(
      remote.updatedAt,
      nowUtc,
      clamp: remoteClockSkewed,
    );

    final conflictIds = <String>{};
    late final Notebook notebook;
    await _repository.runInTransaction(() async {
      String? folderId;
      for (final segment in remote.folderPath) {
        final trimmed = segment.trim();
        if (trimmed.isEmpty) continue;
        final folder = await _repository.ensureFolderByName(
          trimmed,
          parentId: folderId,
        );
        folderId = folder.id;
      }

      notebook = Notebook(
        id: notebookId,
        title: remote.title.trim().isEmpty ? 'Untitled' : remote.title.trim(),
        folderId: folderId,
        notebookType: NotebookType.fromStorageName(remote.notebookType),
        coverColorArgb: remote.coverColorArgb,
        defaultTemplate: PaperTemplate.fromStorageName(remote.defaultTemplate),
        defaultBackground: PageBackground.fromStorageName(
          remote.defaultBackground,
        ),
        sourcePdfRelPath: hasSourcePdf
            ? PageStorageService.relativeSourcePdfPath(notebookId)
            : null,
        isFavorite: remote.isFavorite,
        isPinned: remote.isPinned,
        createdAt: safeCreatedAt,
        updatedAt: safeUpdatedAt,
      );
      await _repository.upsertNotebookRecord(notebook, removeTombstone: false);

      for (var i = 0; i < sortedPages.length; i++) {
        final entry = sortedPages[i];
        if (entry.isConflictCopy) conflictIds.add(entry.id);
        await _repository.upsertPageRecord(
          PageRecord(
            id: entry.id,
            notebookId: notebookId,
            pageIndex: i,
            widthPt: entry.widthPt,
            heightPt: entry.heightPt,
            style: PageStyle(
              template: PaperTemplate.fromStorageName(entry.templateType),
              background: PageBackground.fromStorageName(entry.backgroundType),
            ),
            pdfPageNumber: entry.pdfPageNumber,
            inkFileRelPath: PageStorageService.relativeInkPath(
              notebookId,
              entry.id,
            ),
            createdAt: safeCreatedAt,
            updatedAt: ManifestSyncPlanner.clampTimestamp(
              entry.updatedAt,
              nowUtc,
              clamp: remoteClockSkewed,
            ),
          ),
        );
      }
    });
    await _repository.tombstoneStore.removeTombstone(notebookId);

    final effectiveHlc = remoteClockSkewed
        ? HlcTimestamp(
            physicalMs: nowUtc.millisecondsSinceEpoch,
            logical: 0,
            nodeId: localNodeId,
          )
        : remote.hlc;
    final effectiveOrderHlc = remoteClockSkewed
        ? HlcTimestamp(
            physicalMs: nowUtc.millisecondsSinceEpoch,
            logical: 0,
            nodeId: localNodeId,
          )
        : (remote.pageOrderHlc ??
              remote.hlc ??
              HlcTimestamp(
                physicalMs: safeUpdatedAt.millisecondsSinceEpoch,
                logical: 0,
                nodeId: localNodeId,
              ));

    final builtLocal = await _manifestBuilder.buildInIsolate(notebook);
    final orderedPages = builtLocal.normalizedOrderedPages;
    final localToWrite = builtLocal.copyWith(
      hlc: effectiveHlc,
      revision: remote.revision ?? 1,
      pageOrder: <String>[for (final pEntry in orderedPages) pEntry.id],
      pageOrderHlc: effectiveOrderHlc,
      pages: conflictIds.isEmpty
          ? orderedPages
          : <ManifestPageEntry>[
              for (final pEntry in orderedPages)
                conflictIds.contains(pEntry.id)
                    ? pEntry.copyWith(isConflictCopy: true)
                    : pEntry,
            ],
    );
    await localToWrite.writeAtomicallyToLocal(_storage);

    final baseManifest = remoteClockSkewed ? localToWrite : remote;
    return (downloadedPages: sortedPages.length, baseManifest: baseManifest);
  }
}
