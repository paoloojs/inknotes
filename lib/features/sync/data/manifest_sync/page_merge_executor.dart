// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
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
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'manifest_sync_security.dart';
import 'notebook_merge_helpers.dart';
import 'page_conflict_copy_writer.dart';
import 'sync_payload_transfer.dart';

export 'notebook_merge_helpers.dart'
    show PageMergeOutcome, ResolvedPageBlobPaths;

/// Performs deterministic per-page 3-way content reconciliation for a notebook
/// present on both local and remote sides.
final class PageMergeExecutor {
  const PageMergeExecutor({
    required this._repository,
    required this._storage,
    required this._lockManager,
    required this._payloadTransfer,
    required this._conflictWriter,
    required this._logger,
    this.logSource = 'ManifestSyncEngine',
  });

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final SyncRemoteLockManager _lockManager;
  final SyncPayloadTransfer _payloadTransfer;
  final PageConflictCopyWriter _conflictWriter;
  final LocalLogService _logger;
  final String logSource;

  /// Reconciles every page in the union of [local] and [remote] against [base].
  ///
  /// Preserves the anti-trash guard (never trashing a local page if any remote
  /// `.ink` or `.json` artifact still exists) and defers remote page file
  /// deletions until after the caller commits the canonical manifest.
  Future<PageMergeOutcome> mergePages({
    required SyncRemoteProvider provider,
    required Notebook updatedNotebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    required NotebookManifest? base,
    required Set<String> remoteFilePaths,
    required List<SyncWarning> warnings,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
    required Future<void> Function({
      required Set<String> survivingLocalIds,
      required Set<String> survivingRemoteIds,
      required Map<String, List<String>> newConflictCopiesByOriginal,
    })
    onCancelledWithLocalMutations,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = local.notebookId;
    final baseSorted = base == null
        ? const <ManifestPageEntry>[]
        : base.normalizedOrderedPages;
    final localSorted = local.normalizedOrderedPages;
    final remoteSorted = remote.normalizedOrderedPages;

    final basePages = <String, ManifestPageEntry>{
      for (final entry in baseSorted) entry.id: entry,
    };
    final localPages = <String, ManifestPageEntry>{
      for (final entry in localSorted) entry.id: entry,
    };
    final remotePages = <String, ManifestPageEntry>{
      for (final entry in remoteSorted) entry.id: entry,
    };
    final localPageRecords = <String, PageRecord>{
      for (final rec in await _repository.getActivePages(notebookId))
        rec.id: rec,
    };

    final survivingLocalIds = <String>{
      for (final entry in localSorted) entry.id,
    };
    final survivingRemoteIds = <String>{
      for (final entry in remoteSorted) entry.id,
    };
    final newConflictCopiesByOriginal = <String, List<String>>{};
    final conflictPageIds = <String>{
      for (final entry in localSorted)
        if (entry.isConflictCopy) entry.id,
      for (final entry in remoteSorted)
        if (entry.isConflictCopy) entry.id,
    };

    final unionPageIds = <String>[
      for (final entry in localSorted) entry.id,
      for (final entry in remoteSorted)
        if (!localPages.containsKey(entry.id)) entry.id,
    ];

    final deferredRemotePageDeletes = <String>[];
    final conflicts = <SyncConflictRecord>[];
    final stagedConflicts = <StagedConflictCopy>[];
    final resolvedRemoteBlobPaths = <String, ResolvedPageBlobPaths>{};
    var uploadedPages = 0;
    var downloadedPages = 0;
    var localPagesMutated = false;

    try {
      for (final pageId in unionPageIds) {
        throwIfSyncCancelled(cancellationToken);
        ManifestSyncSecurity.validateSingleId(pageId, 'pageId');
        final b = basePages[pageId];
        final l = localPages[pageId];
        final r = remotePages[pageId];

        if (l != null && r == null) {
          final outcome = await _reconcileLocalOnlyPage(
            provider: provider,
            notebookId: notebookId,
            pageId: pageId,
            localEntry: l,
            baseEntry: b,
            remoteFilePaths: remoteFilePaths,
            warnings: warnings,
            remoteClockSkewed: remoteClockSkewed,
          );
          if (outcome.uploaded) uploadedPages++;
          if (outcome.blobs != null) {
            resolvedRemoteBlobPaths[pageId] = outcome.blobs!;
          }
          if (outcome.softDeletedLocally) {
            survivingLocalIds.remove(pageId);
            localPagesMutated = true;
          }
        } else if (l == null && r != null) {
          if (b == null || r.contentHash != b.contentHash) {
            await _downloadAndUpsertRemotePage(
              provider: provider,
              notebookId: notebookId,
              pageId: pageId,
              remoteEntry: r,
              pageIndex: r.pageIndex,
              createdAt: ManifestSyncPlanner.clampTimestamp(
                remote.createdAt,
                nowUtc,
                clamp: remoteClockSkewed,
              ),
              updatedAt: ManifestSyncPlanner.clampTimestamp(
                r.updatedAt,
                nowUtc,
                clamp: remoteClockSkewed,
              ),
              cancellationToken: cancellationToken,
            );
            localPagesMutated = true;
            downloadedPages++;
          } else {
            survivingRemoteIds.remove(pageId);
            if (r.inkSha256 != null) {
              deferredRemotePageDeletes.add(
                SyncBlobPaths.resolveRemoteInkPath(notebookId, r),
              );
            }
            if (r.sidecarSha256 != null) {
              deferredRemotePageDeletes.add(
                SyncBlobPaths.resolveRemoteSidecarPath(notebookId, r),
              );
            }
          }
        } else if (l != null && r != null) {
          if (l.contentHash == r.contentHash) {
            // Identical page content -> preserve remote blob paths in caller.
          } else if (b != null && r.contentHash == b.contentHash) {
            final uploadRes = await _payloadTransfer.uploadLocalPageFiles(
              provider: provider,
              notebookId: notebookId,
              localEntry: l,
              remoteEntry: r,
            );
            resolvedRemoteBlobPaths[pageId] = (
              inkBlobPath: uploadRes.inkBlobPath,
              sidecarBlobPath: uploadRes.sidecarBlobPath,
            );
            deferredRemotePageDeletes.addAll(uploadRes.obsoleteRemotePaths);
            uploadedPages++;
          } else if (b != null &&
              l.contentHash == b.contentHash &&
              !remoteClockSkewed) {
            final existingRecord = localPageRecords[pageId];
            await _downloadAndUpsertRemotePage(
              provider: provider,
              notebookId: notebookId,
              pageId: pageId,
              remoteEntry: r,
              pageIndex: existingRecord?.pageIndex ?? r.pageIndex,
              createdAt: existingRecord?.createdAt ?? updatedNotebook.createdAt,
              updatedAt: r.updatedAt,
              cancellationToken: cancellationToken,
            );
            downloadedPages++;
          } else {
            final stageRes = await _conflictWriter.stageAndUploadConflictCopy(
              provider: provider,
              updatedNotebook: updatedNotebook,
              pageId: pageId,
              localEntry: l,
              remoteEntry: r,
              localPages: localPages,
              remotePages: remotePages,
              conflictPageIndex: localSorted.length + conflicts.length,
              nowUtc: nowUtc,
              remoteClockSkewed: remoteClockSkewed,
              cancellationToken: cancellationToken,
            );
            resolvedRemoteBlobPaths[pageId] = (
              inkBlobPath: stageRes.localUpload.inkBlobPath,
              sidecarBlobPath: stageRes.localUpload.sidecarBlobPath,
            );
            deferredRemotePageDeletes.addAll(
              stageRes.localUpload.obsoleteRemotePaths,
            );
            final staged = stageRes.stagedCopy;
            if (staged != null) {
              stagedConflicts.add(staged);
              newConflictCopiesByOriginal
                  .putIfAbsent(pageId, () => <String>[])
                  .add(staged.record.conflictPageId);
              conflictPageIds.add(staged.record.conflictPageId);
              conflicts.add(staged.record);
            } else if (stageRes.deduplicatedConflictPageId != null) {
              conflictPageIds.add(stageRes.deduplicatedConflictPageId!);
            }
          }
        }

        onPageProcessed?.call();
      }
    } on SyncCancelledException {
      if (localPagesMutated) {
        await onCancelledWithLocalMutations(
          survivingLocalIds: survivingLocalIds,
          survivingRemoteIds: survivingRemoteIds,
          newConflictCopiesByOriginal: const <String, List<String>>{},
        );
      }
      rethrow;
    }

    return PageMergeOutcome(
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
      conflicts: conflicts,
      stagedConflicts: stagedConflicts,
      resolvedRemoteBlobPaths: resolvedRemoteBlobPaths,
      survivingLocalIds: survivingLocalIds,
      survivingRemoteIds: survivingRemoteIds,
      newConflictCopiesByOriginal: newConflictCopiesByOriginal,
      conflictPageIds: conflictPageIds,
      deferredRemotePageDeletes: deferredRemotePageDeletes,
      localPagesMutated: localPagesMutated,
    );
  }

  Future<
    ({bool uploaded, bool softDeletedLocally, ResolvedPageBlobPaths? blobs})
  >
  _reconcileLocalOnlyPage({
    required SyncRemoteProvider provider,
    required String notebookId,
    required String pageId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry? baseEntry,
    required Set<String> remoteFilePaths,
    required List<SyncWarning> warnings,
    required bool remoteClockSkewed,
  }) async {
    if (baseEntry == null ||
        localEntry.contentHash != baseEntry.contentHash ||
        remoteClockSkewed) {
      final uploadRes = await _payloadTransfer.uploadLocalPageFiles(
        provider: provider,
        notebookId: notebookId,
        localEntry: localEntry,
        remoteEntry: null,
      );
      return (
        uploaded: true,
        softDeletedLocally: false,
        blobs: (
          inkBlobPath: uploadRes.inkBlobPath,
          sidecarBlobPath: uploadRes.sidecarBlobPath,
        ),
      );
    }

    final existingArtifactPath = await _lockManager
        .findExistingRemotePageArtifact(
          provider: provider,
          notebookId: notebookId,
          pageId: pageId,
          remoteFilePaths: remoteFilePaths,
          baseEntry: baseEntry,
        );
    if (existingArtifactPath != null) {
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.remotePageStillExists,
          notebookId: notebookId,
          pageId: pageId,
          detailPath: existingArtifactPath,
          message:
              'remote_page_still_exists:$notebookId:$pageId:$existingArtifactPath',
        ),
      );
      _logger.log(
        'Safety guard preserved local page "$pageId" in notebook '
        '"$notebookId": remote file "$existingArtifactPath" still '
        'exists on the server despite being absent from the remote '
        'manifest.',
        level: LogLevel.warn,
        source: logSource,
      );
      String? resolvedInkPath = baseEntry.inkBlobPath;
      if (existingArtifactPath.endsWith('.ink') &&
          existingArtifactPath !=
              PageStorageService.relativeInkPath(notebookId, pageId)) {
        resolvedInkPath = existingArtifactPath;
      }
      String? resolvedSidecarPath = baseEntry.sidecarBlobPath;
      if (localEntry.sidecarSha256 != null) {
        final legacySidecar = PageStorageService.relativeSidecarPath(
          notebookId,
          pageId,
        );
        final expectedSidecar = baseEntry.sidecarBlobPath ?? legacySidecar;
        if (!remoteFilePaths.contains(expectedSidecar) &&
            existingArtifactPath != expectedSidecar &&
            await provider.downloadFile(expectedSidecar) == null) {
          resolvedSidecarPath = SyncBlobPaths.pageSidecarBlobPath(
            notebookId,
            pageId,
            localEntry.sidecarSha256!,
          );
          await _payloadTransfer.uploadLocalFileIfExists(
            provider: provider,
            relativePath: legacySidecar,
            remoteRelativePath: resolvedSidecarPath,
          );
        }
      }
      return (
        uploaded: false,
        softDeletedLocally: false,
        blobs: (
          inkBlobPath: resolvedInkPath,
          sidecarBlobPath: resolvedSidecarPath,
        ),
      );
    }

    await _repository.softDeletePage(pageId, notebookId);
    return (uploaded: false, softDeletedLocally: true, blobs: null);
  }

  Future<void> _downloadAndUpsertRemotePage({
    required SyncRemoteProvider provider,
    required String notebookId,
    required String pageId,
    required ManifestPageEntry remoteEntry,
    required int pageIndex,
    required DateTime createdAt,
    required DateTime updatedAt,
    SyncCancellationToken? cancellationToken,
  }) async {
    final payload = await _payloadTransfer.downloadAndValidatePagePayload(
      provider: provider,
      notebookId: notebookId,
      entry: remoteEntry,
    );
    throwIfSyncCancelled(cancellationToken);
    await _storage.directories.notebookPagesDir(notebookId);
    await _payloadTransfer.writePagePayloadAtomically(
      notebookId: notebookId,
      pageId: pageId,
      payload: payload,
    );
    await _repository.upsertPageRecord(
      PageRecord(
        id: pageId,
        notebookId: notebookId,
        pageIndex: pageIndex,
        widthPt: remoteEntry.widthPt,
        heightPt: remoteEntry.heightPt,
        style: PageStyle(
          template: PaperTemplate.fromStorageName(remoteEntry.templateType),
          background: PageBackground.fromStorageName(
            remoteEntry.backgroundType,
          ),
        ),
        pdfPageNumber: remoteEntry.pdfPageNumber,
        inkFileRelPath: PageStorageService.relativeInkPath(notebookId, pageId),
        createdAt: createdAt,
        updatedAt: updatedAt,
      ),
    );
  }
}
