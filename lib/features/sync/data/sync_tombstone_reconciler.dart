// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/notebook_manifest.dart';
import '../domain/notebook_tombstone.dart';
import '../domain/sync_remote_provider.dart';

/// Action decided by [SyncTombstoneReconciler.reconcileNotebook].
enum TombstoneReconcileAction {
  /// No tombstone governs this notebook; proceed with normal sync.
  proceedNormal,

  /// Future-skewed remote tombstone was ignored to protect local data; skip.
  skipSkewProtected,

  /// Deletion or expired-tombstone pruning completed; skip normal sync.
  handledByTombstone,

  /// A newer modification beats the tombstone: run upload/download/merge FIRST,
  /// then call [SyncTombstoneReconciler.finalizeResurrection] only after the
  /// notebook transfer succeeds.
  resurrectAfterSync,
}

/// Outcome returned by [SyncTombstoneReconciler.reconcileNotebook].
final class TombstoneReconcileResult {
  const TombstoneReconcileResult({
    required this.action,
    this.propagatedDeletion = false,
    this.clearRemoteTombstoneOnResurrect = false,
    this.prunedExpired = false,
  });

  final TombstoneReconcileAction action;
  final bool propagatedDeletion;
  final bool clearRemoteTombstoneOnResurrect;
  final bool prunedExpired;
}

/// Reconciles local & remote [NotebookTombstone] markers with strict ordering
/// invariants:
///
/// 1. Deletion propagation: upload remote tombstone FIRST and await
///    confirmation -> upsert local tombstone -> delete remote `manifest.json`
///    FIRST -> delete remaining remote notebook files (`pages/*`, `assets/*`,
///    `source.pdf`) -> soft-delete local notebook to Trash.
/// 2. Resurrection: when a strictly newer local/remote edit beats a tombstone,
///    the notebook upload/download/merge MUST finish BEFORE clearing the remote
///    and local tombstone markers.
/// 3. Retention pruning: tombstones strictly older than [tombstoneRetention]
///    (default 90 days) are pruned conservatively only once all local and
///    remote notebook files are absent, sweeping expired local entries atomically
///    via [NotebookTombstoneStore.pruneExpired].
final class SyncTombstoneReconciler {
  const SyncTombstoneReconciler({
    required this._repository,
    required this._logger,
    required this._tombstoneRetention,
  });

  final LibraryRepository _repository;
  final LocalLogService _logger;
  final Duration _tombstoneRetention;

  /// Returns remote notebook paths ordered so `notebooks/<id>/manifest.json`
  /// is always deleted FIRST, followed by all remaining files in deterministic
  /// POSIX order.
  static List<String> orderRemoteDeletesForNotebook(
    String notebookId,
    List<String> remotePaths,
  ) {
    if (remotePaths.isEmpty) return const <String>[];
    final manifestPath = PageStorageService.relativeManifestPath(notebookId);
    final manifestFirst = <String>[];
    final rest = <String>[];
    for (final path in remotePaths) {
      if (path == manifestPath) {
        manifestFirst.add(path);
      } else {
        rest.add(path);
      }
    }
    rest.sort();
    return <String>[...manifestFirst, ...rest];
  }

  static NotebookTombstone? _newerTombstone(
    NotebookTombstone? a,
    NotebookTombstone? b,
  ) {
    if (a == null) return b;
    if (b == null) return a;
    return NotebookTombstone.compareOrder(a, b) >= 0 ? a : b;
  }

  /// Evaluates and executes tombstone logic for a single [notebookId].
  Future<TombstoneReconcileResult> reconcileNotebook({
    required SyncRemoteProvider provider,
    required String notebookId,
    required NotebookManifest? local,
    required NotebookManifest? remote,
    required NotebookTombstone? localTombstone,
    required NotebookTombstone? remoteTombstone,
    required bool remoteTombstoneSkewed,
    required bool remoteManifestSkewed,
    required List<String> remotePaths,
    required DateTime nowUtc,
    required Map<String, NotebookManifest> nextBaseState,
    required void Function() checkCancelled,
  }) async {
    // Protect active local notebook from a future-skewed remote tombstone
    // (do NOT trash local notebook or poison tombstone store).
    if (remoteTombstoneSkewed && localTombstone == null && remote == null) {
      return const TombstoneReconcileResult(
        action: TombstoneReconcileAction.skipSkewProtected,
      );
    }

    final effectiveTombstone = _newerTombstone(
      localTombstone,
      remoteTombstoneSkewed ? null : remoteTombstone,
    );
    if (effectiveTombstone == null) {
      return const TombstoneReconcileResult(
        action: TombstoneReconcileAction.proceedNormal,
      );
    }

    final localIsNewerThanDeletion =
        local != null &&
        NotebookManifest.compareManifestToTombstone(local, effectiveTombstone) >
            0;
    // A future-skewed remote manifest cannot override a valid local tombstone.
    final remoteIsNewerThanDeletion =
        remote != null &&
        !remoteManifestSkewed &&
        NotebookManifest.compareManifestToTombstone(
              remote,
              effectiveTombstone,
            ) >
            0;

    if (localIsNewerThanDeletion || remoteIsNewerThanDeletion) {
      // Defer clearing the tombstone until AFTER the notebook upload/download/
      // merge completes so a mid-upload failure never leaves an unmarked empty
      // remote.
      return TombstoneReconcileResult(
        action: TombstoneReconcileAction.resurrectAfterSync,
        clearRemoteTombstoneOnResurrect: remoteTombstone != null,
      );
    }

    // Conservative pruning: only prune tombstones strictly older than
    // `_tombstoneRetention` (default 90 days) AFTER all active local copies
    // and remote notebook files have already been removed.
    if (local == null &&
        remote == null &&
        remotePaths.isEmpty &&
        !remoteTombstoneSkewed &&
        effectiveTombstone.isExpiredAt(
          nowUtc,
          retention: _tombstoneRetention,
        )) {
      if (remoteTombstone != null) {
        checkCancelled();
        await provider.deleteFile(NotebookTombstone.remotePathFor(notebookId));
      }
      nextBaseState.remove(notebookId);
      // Local removal is finalized atomically in [pruneExpiredLocalTombstones],
      // while removing remote-only expired tombstones logs immediately here.
      if (localTombstone == null) {
        _logger.log(
          'Conservatively pruned expired tombstone for notebook '
          '"$notebookId" (deleted at '
          '${effectiveTombstone.deletedAtUtc.toIso8601String()}).',
          level: LogLevel.info,
          source: 'SyncTombstoneReconciler',
        );
      }
      return const TombstoneReconcileResult(
        action: TombstoneReconcileAction.handledByTombstone,
        prunedExpired: true,
      );
    }

    // Safe tombstone ordering: ALWAYS upload and confirm the remote tombstone
    // BEFORE deleting any remote notebook files so an interruption mid-delete
    // can never leave an unmarked empty remote that resurrects the notebook.
    if (remoteTombstone == null ||
        (!remoteTombstoneSkewed &&
            NotebookTombstone.compareOrder(
                  effectiveTombstone,
                  remoteTombstone,
                ) >
                0)) {
      checkCancelled();
      await provider.uploadFile(
        NotebookTombstone.remotePathFor(notebookId),
        Uint8List.fromList(utf8.encode(effectiveTombstone.encodeJson())),
      );
    }

    await _repository.tombstoneStore.upsertTombstone(effectiveTombstone);

    var propagatedDeletion = false;
    final orderedDeletes = orderRemoteDeletesForNotebook(
      notebookId,
      remotePaths,
    );
    if (orderedDeletes.isNotEmpty) {
      for (final path in orderedDeletes) {
        checkCancelled();
        await provider.deleteFile(path);
      }
      propagatedDeletion = true;
    } else if (remote != null) {
      checkCancelled();
      await provider.deleteFile(
        PageStorageService.relativeManifestPath(notebookId),
      );
      propagatedDeletion = true;
    }

    if (local != null) {
      final movedToTrash = await _repository.softDeleteNotebook(notebookId);
      if (movedToTrash) {
        propagatedDeletion = true;
      }
    }

    nextBaseState.remove(notebookId);

    return TombstoneReconcileResult(
      action: TombstoneReconcileAction.handledByTombstone,
      propagatedDeletion: propagatedDeletion,
    );
  }

  /// Clears local & remote tombstone markers ONLY AFTER the resurrected
  /// notebook has been durably uploaded/downloaded/merged.
  Future<void> finalizeResurrection({
    required SyncRemoteProvider provider,
    required String notebookId,
    required bool clearRemoteTombstone,
    required void Function() checkCancelled,
  }) async {
    if (clearRemoteTombstone) {
      checkCancelled();
      await provider.deleteFile(NotebookTombstone.remotePathFor(notebookId));
    }
    await _repository.tombstoneStore.removeTombstone(notebookId);
  }

  /// Conservatively sweeps all expired local tombstones in a single atomic
  /// store update via [NotebookTombstoneStore.pruneExpired], strictly skipping
  /// every ID in [protectedNotebookIds].
  Future<List<String>> pruneExpiredLocalTombstones({
    required DateTime nowUtc,
    required Set<String> protectedNotebookIds,
  }) async {
    final prunedIds = await _repository.tombstoneStore.pruneExpired(
      nowUtc: nowUtc,
      retention: _tombstoneRetention,
      protectedNotebookIds: protectedNotebookIds,
    );
    for (final notebookId in prunedIds) {
      _logger.log(
        'Conservatively pruned expired tombstone for notebook "$notebookId".',
        level: LogLevel.info,
        source: 'SyncTombstoneReconciler',
      );
    }
    return prunedIds;
  }
}
