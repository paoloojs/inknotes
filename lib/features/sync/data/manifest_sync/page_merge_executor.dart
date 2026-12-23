// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/logging/local_log_service.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../../library/domain/page_record.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/sync_remote_provider.dart';
import '../sync_remote_lock_manager.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'manifest_sync_security.dart';
import 'page_conflict_copy_writer.dart';
import 'sync_payload_transfer.dart';

/// Aggregated result of a per-page 3-way reconciliation pass inside a notebook.
final class PageMergeOutcome {
  const PageMergeOutcome({
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflicts,
    required this.survivingLocalIds,
    required this.survivingRemoteIds,
    required this.newConflictCopiesByOriginal,
    required this.conflictPageIds,
    required this.deferredRemotePageDeletes,
    required this.localPagesMutated,
  });

  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflicts;
  final Set<String> survivingLocalIds;
  final Set<String> survivingRemoteIds;
  final Map<String, List<String>> newConflictCopiesByOriginal;
  final Set<String> conflictPageIds;
  final List<String> deferredRemotePageDeletes;
  final bool localPagesMutated;
}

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
          if (outcome.softDeletedLocally) {
            survivingLocalIds.remove(pageId);
            localPagesMutated = true;
          }
        } else if (l == null && r != null) {
          if (b == null || r.contentHash != b.contentHash) {
            await _downloadNewRemotePage(
              provider: provider,
              notebookId: notebookId,
              pageId: pageId,
              remoteEntry: r,
              remoteCreatedAt: remote.createdAt,
              nowUtc: nowUtc,
              remoteClockSkewed: remoteClockSkewed,
              cancellationToken: cancellationToken,
            );
            localPagesMutated = true;
            downloadedPages++;
          } else {
            // Deleted locally and unchanged remotely -> exclude from surviving
            // remote pages and defer remote file deletion until AFTER the
            // updated canonical manifest is uploaded.
            survivingRemoteIds.remove(pageId);
            deferredRemotePageDeletes.add(
              PageStorageService.relativeInkPath(notebookId, pageId),
            );
            deferredRemotePageDeletes.add(
              PageStorageService.relativeSidecarPath(notebookId, pageId),
            );
          }
        } else if (l != null && r != null) {
          if (l.contentHash == r.contentHash) {
            // Identical page content -> nothing to transfer (page order is
            // reconciled via PageOrderMerger + dense re-indexing).
          } else if (b != null && r.contentHash == b.contentHash) {
            // Local-only modification -> upload local page to remote.
            await _payloadTransfer.uploadLocalPageFiles(
              provider: provider,
              notebookId: notebookId,
              localEntry: l,
              remoteEntry: r,
            );
            uploadedPages++;
          } else if (b != null &&
              l.contentHash == b.contentHash &&
              !remoteClockSkewed) {
            // Remote-only modification (non-skewed) -> download & update SQLite.
            await _downloadUpdatedRemotePage(
              provider: provider,
              notebookId: notebookId,
              pageId: pageId,
              remoteEntry: r,
              existingRecord: localPageRecords[pageId],
              fallbackCreatedAt: updatedNotebook.createdAt,
              cancellationToken: cancellationToken,
            );
            downloadedPages++;
          } else {
            // CONFLICT (both modified, no common base, or remote clock-skewed):
            // Preserve local page untouched and create a non-destructive
            // conflict page copy containing the remote version.
            final conflictRecord = await _conflictWriter
                .createAndUploadConflictCopy(
                  provider: provider,
                  updatedNotebook: updatedNotebook,
                  pageId: pageId,
                  localEntry: l,
                  remoteEntry: r,
                  conflictPageIndex: localSorted.length + conflicts.length,
                  nowUtc: nowUtc,
                  remoteClockSkewed: remoteClockSkewed,
                  cancellationToken: cancellationToken,
                );
            newConflictCopiesByOriginal
                .putIfAbsent(pageId, () => <String>[])
                .add(conflictRecord.conflictPageId);
            conflictPageIds.add(conflictRecord.conflictPageId);
            localPagesMutated = true;
            conflicts.add(conflictRecord);
          }
        }

        onPageProcessed?.call();
      }
    } on SyncCancelledException {
      if (localPagesMutated) {
        await onCancelledWithLocalMutations(
          survivingLocalIds: survivingLocalIds,
          survivingRemoteIds: survivingRemoteIds,
          newConflictCopiesByOriginal: newConflictCopiesByOriginal,
        );
      }
      rethrow;
    }

    return PageMergeOutcome(
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
      conflicts: conflicts,
      survivingLocalIds: survivingLocalIds,
      survivingRemoteIds: survivingRemoteIds,
      newConflictCopiesByOriginal: newConflictCopiesByOriginal,
      conflictPageIds: conflictPageIds,
      deferredRemotePageDeletes: deferredRemotePageDeletes,
      localPagesMutated: localPagesMutated,
    );
  }

  Future<({bool uploaded, bool softDeletedLocally})> _reconcileLocalOnlyPage({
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
      // Newly created locally, modified locally, or protected against
      // future-skewed remote deletion -> keep & upload.
      await _payloadTransfer.uploadLocalPageFiles(
        provider: provider,
        notebookId: notebookId,
        localEntry: localEntry,
        remoteEntry: null,
      );
      return (uploaded: true, softDeletedLocally: false);
    }

    // Explicit anti-data-loss safety guard: NEVER move a local page to
    // local Trash if ANY remote payload (`.ink` OR `.json` sidecar)
    // still exists on the server.
    final existingArtifactPath = await _lockManager
        .findExistingRemotePageArtifact(
          provider: provider,
          notebookId: notebookId,
          pageId: pageId,
          remoteFilePaths: remoteFilePaths,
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
      // Ensure companion sidecar is present on remote if local has one
      // so the preserved page remains readable from the healed manifest.
      if (localEntry.sidecarSha256 != null) {
        final remoteSidecarPath = PageStorageService.relativeSidecarPath(
          notebookId,
          pageId,
        );
        if (!remoteFilePaths.contains(remoteSidecarPath) &&
            existingArtifactPath != remoteSidecarPath &&
            await provider.downloadFile(remoteSidecarPath) == null) {
          await _payloadTransfer.uploadLocalFileIfExists(
            provider: provider,
            relativePath: remoteSidecarPath,
          );
        }
      }
      return (uploaded: false, softDeletedLocally: false);
    }

    // Unchanged locally and verified deleted remotely -> soft-delete locally.
    await _repository.softDeletePage(pageId, notebookId);
    return (uploaded: false, softDeletedLocally: true);
  }

  Future<void> _downloadNewRemotePage({
    required SyncRemoteProvider provider,
    required String notebookId,
    required String pageId,
    required ManifestPageEntry remoteEntry,
    required DateTime remoteCreatedAt,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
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
        pageIndex: remoteEntry.pageIndex,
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
        createdAt: ManifestSyncPlanner.clampTimestamp(
          remoteCreatedAt,
          nowUtc,
          clamp: remoteClockSkewed,
        ),
        updatedAt: ManifestSyncPlanner.clampTimestamp(
          remoteEntry.updatedAt,
          nowUtc,
          clamp: remoteClockSkewed,
        ),
      ),
    );
  }

  Future<void> _downloadUpdatedRemotePage({
    required SyncRemoteProvider provider,
    required String notebookId,
    required String pageId,
    required ManifestPageEntry remoteEntry,
    required PageRecord? existingRecord,
    required DateTime fallbackCreatedAt,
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
        pageIndex: existingRecord?.pageIndex ?? remoteEntry.pageIndex,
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
        createdAt: existingRecord?.createdAt ?? fallbackCreatedAt,
        updatedAt: remoteEntry.updatedAt,
      ),
    );
  }
}
