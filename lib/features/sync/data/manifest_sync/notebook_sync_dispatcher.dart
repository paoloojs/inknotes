// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../../core/logging/local_log_service.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/notebook_tombstone.dart';
import '../../domain/sync_remote_provider.dart';
import '../sync_remote_lock_manager.dart';
import '../sync_tombstone_reconciler.dart';
import 'local_manifest_builder.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'notebook_merge_coordinator.dart';
import 'notebook_transfer_executor.dart';
import 'page_conflict_copy_writer.dart';
import 'page_merge_executor.dart';
import 'sync_payload_transfer.dart';

/// Per-notebook transfer and deletion counter deltas produced by
/// [NotebookSyncDispatcher.syncNotebook].
typedef NotebookSyncDelta = ({
  int uploadedNotebooks,
  int downloadedNotebooks,
  int deletedNotebooks,
  int uploadedPages,
  int downloadedPages,
});

/// Dispatches synchronization of a single notebook through remote guard checks,
/// tombstone reconciliation, Case A/B/C transfer or merge, resurrection
/// finalization, and error/format-version isolation.
final class NotebookSyncDispatcher {
  const NotebookSyncDispatcher({
    required this._tombstoneReconciler,
    required this._notebookTransfer,
    required this._notebookMerger,
    required this._maxClockSkew,
    required this._logger,
    this.logSource = 'ManifestSyncEngine',
  });

  /// Convenience factory that wires transfer, page-merge, and coordinator
  /// collaborators for [ManifestSyncEngine].
  factory NotebookSyncDispatcher.create({
    required LibraryRepository repository,
    required PageStorageService storage,
    required Uuid uuid,
    required SyncRemoteLockManager lockManager,
    required LocalManifestBuilder manifestBuilder,
    required SyncTombstoneReconciler tombstoneReconciler,
    required Duration maxClockSkew,
    required LocalLogService logger,
    String logSource = 'ManifestSyncEngine',
  }) {
    final payloadTransfer = SyncPayloadTransfer(
      storage: storage,
      logger: logger,
      logSource: logSource,
    );
    final notebookTransfer = NotebookTransferExecutor(
      repository: repository,
      storage: storage,
      lockManager: lockManager,
      manifestBuilder: manifestBuilder,
      payloadTransfer: payloadTransfer,
      logger: logger,
      logSource: logSource,
    );
    final conflictWriter = PageConflictCopyWriter(
      repository: repository,
      storage: storage,
      payloadTransfer: payloadTransfer,
    );
    final pageMerger = PageMergeExecutor(
      repository: repository,
      storage: storage,
      lockManager: lockManager,
      payloadTransfer: payloadTransfer,
      conflictWriter: conflictWriter,
      logger: logger,
      logSource: logSource,
    );
    final notebookMerger = NotebookMergeCoordinator(
      repository: repository,
      storage: storage,
      lockManager: lockManager,
      manifestBuilder: manifestBuilder,
      payloadTransfer: payloadTransfer,
      pageMerger: pageMerger,
      conflictWriter: conflictWriter,
      logger: logger,
      logSource: logSource,
    );
    return NotebookSyncDispatcher(
      tombstoneReconciler: tombstoneReconciler,
      notebookTransfer: notebookTransfer,
      notebookMerger: notebookMerger,
      maxClockSkew: maxClockSkew,
      logger: logger,
      logSource: logSource,
    );
  }

  static const NotebookSyncDelta _emptyDelta = (
    uploadedNotebooks: 0,
    downloadedNotebooks: 0,
    deletedNotebooks: 0,
    uploadedPages: 0,
    downloadedPages: 0,
  );

  final SyncTombstoneReconciler _tombstoneReconciler;
  final NotebookTransferExecutor _notebookTransfer;
  final NotebookMergeCoordinator _notebookMerger;
  final Duration _maxClockSkew;
  final LocalLogService _logger;
  final String logSource;

  /// Reconciles one notebook ([notebookId]) and updates [nextBaseState],
  /// [warnings], [errors], [failedNotebookIds], [prunableLocalTombstoneIds],
  /// and [conflictsCreated] in place.
  Future<NotebookSyncDelta> syncNotebook({
    required SyncRemoteProvider provider,
    required String notebookId,
    required Notebook? localNotebook,
    required NotebookManifest? local,
    required NotebookManifest? remote,
    required NotebookManifest? base,
    required String? remoteManifestEtag,
    required NotebookTombstone? localTombstone,
    required NotebookTombstone? remoteTombstone,
    required List<String> remotePaths,
    required DateTime nowUtc,
    required String localNodeId,
    required Map<String, NotebookManifest> nextBaseState,
    required List<SyncWarning> warnings,
    required List<String> errors,
    required Set<String> failedNotebookIds,
    required Set<String> prunableLocalTombstoneIds,
    required List<SyncConflictRecord> conflictsCreated,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final guards = ManifestSyncPlanner.inspectRemoteGuards(
      notebookId: notebookId,
      remote: remote,
      remoteTombstone: remoteTombstone,
      nowUtc: nowUtc,
      maxClockSkew: _maxClockSkew,
    );
    warnings.addAll(guards.warnings);
    for (final msg in guards.logMessages) {
      _logger.log(msg, level: LogLevel.warn, source: logSource);
    }
    if (guards.unsupportedFormat) {
      return _emptyDelta;
    }

    var uploadedNotebooks = 0;
    var downloadedNotebooks = 0;
    var deletedNotebooks = 0;
    var uploadedPages = 0;
    var downloadedPages = 0;

    try {
      final tombstoneOutcome = await _tombstoneReconciler.reconcileNotebook(
        provider: provider,
        notebookId: notebookId,
        local: local,
        remote: remote,
        localTombstone: localTombstone,
        remoteTombstone: remoteTombstone,
        remoteTombstoneSkewed: guards.remoteTombstoneSkewed,
        remoteManifestSkewed: guards.remoteManifestSkewed,
        remotePaths: remotePaths,
        nowUtc: nowUtc,
        nextBaseState: nextBaseState,
        checkCancelled: () => throwIfSyncCancelled(cancellationToken),
      );

      if (tombstoneOutcome.action ==
          TombstoneReconcileAction.skipSkewProtected) {
        return _emptyDelta;
      }

      if (tombstoneOutcome.action ==
          TombstoneReconcileAction.handledByTombstone) {
        if (tombstoneOutcome.prunedExpired) {
          prunableLocalTombstoneIds.add(notebookId);
        }
        if (tombstoneOutcome.propagatedDeletion) {
          deletedNotebooks++;
        }
        return (
          uploadedNotebooks: 0,
          downloadedNotebooks: 0,
          deletedNotebooks: deletedNotebooks,
          uploadedPages: 0,
          downloadedPages: 0,
        );
      }

      final resurrectAfterSync =
          tombstoneOutcome.action ==
          TombstoneReconcileAction.resurrectAfterSync;

      if (local != null && remote == null) {
        // Case A: Local-only notebook -> upload everything to remote.
        final uploadResult = await _notebookTransfer.uploadWholeNotebook(
          provider: provider,
          local: local,
          warnings: warnings,
          cancellationToken: cancellationToken,
          onPageProcessed: onPageProcessed,
        );
        if (uploadResult.committed) {
          if (resurrectAfterSync) {
            await _tombstoneReconciler.finalizeResurrection(
              provider: provider,
              notebookId: notebookId,
              clearRemoteTombstone:
                  tombstoneOutcome.clearRemoteTombstoneOnResurrect,
              checkCancelled: () => throwIfSyncCancelled(cancellationToken),
            );
          }
          uploadedNotebooks++;
          uploadedPages += uploadResult.uploadedPages;
          nextBaseState[notebookId] = uploadResult.uploadedManifest;
        }
      } else if (local == null && remote != null) {
        // Case B: Remote-only notebook -> download, verify, sanitize, upsert.
        final downloadResult = await _notebookTransfer.downloadWholeNotebook(
          provider: provider,
          remote: remote,
          nowUtc: nowUtc,
          localNodeId: localNodeId,
          remoteClockSkewed: guards.remoteManifestSkewed,
          cancellationToken: cancellationToken,
          onPageProcessed: onPageProcessed,
        );
        if (resurrectAfterSync) {
          await _tombstoneReconciler.finalizeResurrection(
            provider: provider,
            notebookId: notebookId,
            clearRemoteTombstone:
                tombstoneOutcome.clearRemoteTombstoneOnResurrect,
            checkCancelled: () => throwIfSyncCancelled(cancellationToken),
          );
        }
        downloadedNotebooks++;
        downloadedPages += downloadResult.downloadedPages;
        nextBaseState[notebookId] = downloadResult.baseManifest;
      } else if (local != null && remote != null) {
        // Case C: Exists on both sides -> deterministic 3-way page merge.
        final mergeResult = await _notebookMerger.mergeNotebook(
          provider: provider,
          localNotebook: localNotebook!,
          local: local,
          remote: remote,
          base: base,
          remoteManifestEtag: remoteManifestEtag,
          remoteFilePaths: remotePaths.toSet(),
          warnings: warnings,
          localNodeId: localNodeId,
          nowUtc: nowUtc,
          remoteClockSkewed: guards.remoteManifestSkewed,
          cancellationToken: cancellationToken,
          onPageProcessed: onPageProcessed,
        );
        if (mergeResult.committed) {
          if (resurrectAfterSync) {
            await _tombstoneReconciler.finalizeResurrection(
              provider: provider,
              notebookId: notebookId,
              clearRemoteTombstone:
                  tombstoneOutcome.clearRemoteTombstoneOnResurrect,
              checkCancelled: () => throwIfSyncCancelled(cancellationToken),
            );
          }
          uploadedPages += mergeResult.uploadedPages;
          downloadedPages += mergeResult.downloadedPages;
          conflictsCreated.addAll(mergeResult.conflicts);
          nextBaseState[notebookId] = mergeResult.canonicalManifest;
        }
      }
    } on SyncCancelledException {
      rethrow;
    } on UnsupportedFormatVersionException catch (e) {
      final msg =
          'Skipped notebook "$notebookId" because a remote payload uses '
          'newer ${e.formatName} format v${e.foundVersion} '
          '(max supported v${e.maxSupportedVersion}); local and remote '
          'files were left untouched.';
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.unsupportedFormatVersion,
          notebookId: notebookId,
          message:
              'unsupported_format_version:${e.formatName}:${e.foundVersion}:${e.maxSupportedVersion}',
          foundFormatVersion: e.foundVersion,
          maxSupportedFormatVersion: e.maxSupportedVersion,
        ),
      );
      _logger.log(msg, level: LogLevel.warn, source: logSource);
    } on Object catch (e) {
      errors.add('Sync failed for notebook $notebookId: $e');
      failedNotebookIds.add(notebookId);
    }

    return (
      uploadedNotebooks: uploadedNotebooks,
      downloadedNotebooks: downloadedNotebooks,
      deletedNotebooks: deletedNotebooks,
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
    );
  }
}
