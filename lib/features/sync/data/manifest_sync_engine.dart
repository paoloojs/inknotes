// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:uuid/uuid.dart';

import '../../../core/logging/local_log_service.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/notebook_manifest.dart';
import '../domain/notebook_tombstone.dart';
import '../domain/sync_remote_provider.dart';
import 'manifest_sync/local_manifest_builder.dart';
import 'manifest_sync/manifest_sync_models.dart';
import 'manifest_sync/manifest_sync_planner.dart';
import 'manifest_sync/notebook_merge_coordinator.dart';
import 'manifest_sync/notebook_sync_dispatcher.dart';
import 'manifest_sync/notebook_transfer_executor.dart';
import 'manifest_sync/page_conflict_copy_writer.dart';
import 'manifest_sync/page_merge_executor.dart';
import 'manifest_sync/remote_discovery_service.dart';
import 'manifest_sync/sync_payload_transfer.dart';
import 'sync_remote_lock_manager.dart';
import 'sync_state_store.dart';
import 'sync_tombstone_reconciler.dart';

export '../domain/page_order_merger.dart'
    show PageOrderMergeResult, PageOrderMerger;
export 'manifest_sync/manifest_sync_models.dart'
    show
        SyncCancellationToken,
        SyncConflictRecord,
        SyncPhase,
        SyncProgress,
        SyncReport,
        SyncResult,
        SyncWarning,
        SyncWarningKind;
export 'sync_remote_lock_manager.dart'
    show SyncLockAcquireResult, SyncRemoteLock, SyncRemoteLockManager;
export 'sync_state_store.dart'
    show SyncStateCorruptionReason, SyncStateLoadResult, SyncStateStore;
export 'sync_tombstone_reconciler.dart' show SyncTombstoneReconciler;

/// Pure-Dart, on-demand manifest-based 3-way sync engine.
///
/// Reconciles per-notebook manifests (`notebooks/<id>/manifest.json`), binary
/// `.ink` files, `.json` sidecars, image assets, and `source.pdf` files against
/// any [SyncRemoteProvider] while keeping `library.sqlite` strictly local.
final class ManifestSyncEngine {
  static const Duration defaultMaxClockSkew = Duration(minutes: 5);
  static const Duration defaultTombstoneRetention =
      NotebookTombstone.defaultRetention;
  static const Duration defaultRemoteLockTtl = SyncRemoteLock.defaultTtl;
  static const String _logSource = 'ManifestSyncEngine';

  ManifestSyncEngine({
    required this._repository,
    required this._storage,
    Uuid? uuid,
    Duration maxClockSkew = defaultMaxClockSkew,
    Duration tombstoneRetention = defaultTombstoneRetention,
    Duration remoteLockTtl = defaultRemoteLockTtl,
    DateTime Function()? clock,
    LocalLogService? logger,
    String? nodeId,
  }) : assert(!maxClockSkew.isNegative, 'maxClockSkew must be non-negative'),
       assert(
         !tombstoneRetention.isNegative,
         'tombstoneRetention must be non-negative',
       ),
       assert(remoteLockTtl > Duration.zero, 'remoteLockTtl must be positive'),
       _uuid = uuid ?? const Uuid(),
       _maxClockSkew = maxClockSkew,
       _tombstoneRetention = tombstoneRetention,
       _remoteLockTtl = remoteLockTtl,
       _clock = clock ?? DateTime.now,
       _logger = logger ?? LocalLogService.instance,
       _explicitNodeId = nodeId {
    _stateStore = SyncStateStore(
      storage: _storage,
      logger: _logger,
      clock: _clock,
    );
    _tombstoneReconciler = SyncTombstoneReconciler(
      repository: _repository,
      logger: _logger,
      tombstoneRetention: _tombstoneRetention,
    );
    _lockManager = SyncRemoteLockManager(
      uuid: _uuid,
      logger: _logger,
      lockTtl: _remoteLockTtl,
    );
    _manifestBuilder = LocalManifestBuilder(
      repository: _repository,
      storage: _storage,
      logger: _logger,
      logSource: _logSource,
    );
    final payloadTransfer = SyncPayloadTransfer(
      storage: _storage,
      logger: _logger,
      logSource: _logSource,
    );
    _remoteDiscovery = const RemoteDiscoveryService();
    final notebookTransfer = NotebookTransferExecutor(
      repository: _repository,
      storage: _storage,
      lockManager: _lockManager,
      manifestBuilder: _manifestBuilder,
      payloadTransfer: payloadTransfer,
      logger: _logger,
      logSource: _logSource,
    );
    final conflictWriter = PageConflictCopyWriter(
      repository: _repository,
      storage: _storage,
      payloadTransfer: payloadTransfer,
      uuid: _uuid,
    );
    final pageMerger = PageMergeExecutor(
      repository: _repository,
      storage: _storage,
      lockManager: _lockManager,
      payloadTransfer: payloadTransfer,
      conflictWriter: conflictWriter,
      logger: _logger,
      logSource: _logSource,
    );
    final notebookMerger = NotebookMergeCoordinator(
      repository: _repository,
      storage: _storage,
      lockManager: _lockManager,
      manifestBuilder: _manifestBuilder,
      payloadTransfer: payloadTransfer,
      pageMerger: pageMerger,
      logger: _logger,
      logSource: _logSource,
    );
    _notebookDispatcher = NotebookSyncDispatcher(
      tombstoneReconciler: _tombstoneReconciler,
      notebookTransfer: notebookTransfer,
      notebookMerger: notebookMerger,
      maxClockSkew: _maxClockSkew,
      logger: _logger,
      logSource: _logSource,
    );
  }

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;
  late final SyncStateStore _stateStore;
  late final SyncTombstoneReconciler _tombstoneReconciler;
  late final SyncRemoteLockManager _lockManager;
  late final LocalManifestBuilder _manifestBuilder;
  late final RemoteDiscoveryService _remoteDiscovery;
  late final NotebookSyncDispatcher _notebookDispatcher;
  final Duration _maxClockSkew;
  final Duration _tombstoneRetention;
  final Duration _remoteLockTtl;
  final DateTime Function() _clock;
  final LocalLogService _logger;
  final String? _explicitNodeId;

  /// Runs one complete, deterministic sync pass against [provider].
  ///
  /// Supports optional incremental [onProgress] reporting and cooperative
  /// cancellation via [cancellationToken].
  Future<SyncReport> syncWith(
    SyncRemoteProvider provider, {
    void Function(SyncProgress progress)? onProgress,
    SyncCancellationToken? cancellationToken,
  }) async {
    var uploadedNotebooks = 0;
    var downloadedNotebooks = 0;
    var deletedNotebooks = 0;
    var uploadedPages = 0;
    var downloadedPages = 0;
    final conflictsCreated = <SyncConflictRecord>[];
    final errors = <String>[];
    final warnings = <SyncWarning>[];
    final failedNotebookIds = <String>{};

    var processedNotebooks = 0;
    var totalNotebooks = 0;
    var processedPages = 0;
    var totalPages = 0;
    String? currentNotebookTitle;

    void emitProgress(
      SyncPhase phase, {
      int? processedNb,
      int? totalNb,
      int? processedPg,
      int? totalPg,
      String? notebookTitle,
      String? detail,
    }) {
      onProgress?.call(
        SyncProgress(
          phase: phase,
          processedNotebooks: processedNb ?? processedNotebooks,
          totalNotebooks: totalNb ?? totalNotebooks,
          processedPages: processedPg ?? processedPages,
          totalPages: totalPg ?? totalPages,
          currentNotebookTitle: notebookTitle ?? currentNotebookTitle,
          detail: detail,
        ),
      );
    }

    SyncReport buildReport({bool cancelled = false}) => SyncReport(
      uploadedNotebooks: uploadedNotebooks,
      downloadedNotebooks: downloadedNotebooks,
      deletedNotebooks: deletedNotebooks,
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
      conflictsCreated: conflictsCreated,
      errors: errors,
      warnings: warnings,
      cancelled: cancelled,
      completedAt: _clock().toUtc(),
    );

    Map<String, NotebookManifest>? nextBaseState;
    SyncRemoteLock? acquiredLock;

    try {
      if (provider case final SyncSessionCacheAware cacheAware) {
        cacheAware.beginSyncSession();
      }
      emitProgress(SyncPhase.preparing);
      throwIfSyncCancelled(cancellationToken);

      // 1. Load last-synced base snapshots, local deletion tombstones, and
      //    stable local node ID for deterministic HLC stamps.
      final stateLoad = await _stateStore.loadWithReport();
      if (stateLoad.wasCorrupted) {
        warnings.add(
          ManifestSyncPlanner.buildCorruptSyncStateWarning(stateLoad),
        );
      }
      final baseManifests = stateLoad.manifests;
      nextBaseState = Map<String, NotebookManifest>.from(baseManifests);
      final localTombstones = await _repository.tombstoneStore.loadAll();
      final explicitNodeId = _explicitNodeId;
      final localNodeId =
          (explicitNodeId != null && explicitNodeId.trim().isNotEmpty)
          ? explicitNodeId.trim()
          : await _repository.tombstoneStore.getOrCreateDeviceId();

      throwIfSyncCancelled(cancellationToken);

      // 1b. Acquire lightweight remote sync lease to guard against concurrent
      //     overlapping sync runs from another device.
      try {
        final lockAttempt = await _lockManager.acquire(
          provider: provider,
          localNodeId: localNodeId,
          nowUtc: _clock().toUtc(),
        );
        if (!lockAttempt.acquired) {
          warnings.add(ManifestSyncPlanner.buildRemoteLockWarning(lockAttempt));
          emitProgress(SyncPhase.completed);
          return buildReport();
        }
        acquiredLock = lockAttempt.lock;
      } on SyncCancelledException {
        rethrow;
      } on Object catch (e) {
        errors.add('Failed to acquire remote sync lock: $e');
        return buildReport();
      }

      throwIfSyncCancelled(cancellationToken);

      // 2. Build local manifests for all active notebooks & write manifest.json.
      final localScan = await _manifestBuilder.scanAndStampAllLocal(
        baseManifests: baseManifests,
        localNodeId: localNodeId,
        cancellationToken: cancellationToken,
        onNotebookScanned: (processed, total, title) {
          emitProgress(
            SyncPhase.scanningLocal,
            processedNb: processed,
            totalNb: total,
            processedPg: 0,
            totalPg: 0,
            notebookTitle: title,
          );
        },
      );
      errors.addAll(localScan.errors);
      failedNotebookIds.addAll(localScan.failedNotebookIds);
      final localNotebooksById = localScan.notebooksById;
      final localManifests = localScan.manifests;

      throwIfSyncCancelled(cancellationToken);

      // 3. Discover & download remote manifests, tombstones, and file listings
      //    under `notebooks/`.
      emitProgress(
        SyncPhase.fetchingRemote,
        processedNb: 0,
        totalNb: 0,
        processedPg: 0,
        totalPg: 0,
      );

      final RemoteDiscoverySnapshot discovery;
      try {
        discovery = await _remoteDiscovery.discover(
          provider: provider,
          cancellationToken: cancellationToken,
        );
      } on SyncCancelledException {
        rethrow;
      } on Object catch (e) {
        errors.add('Failed to list remote manifests: $e');
        return buildReport();
      }
      errors.addAll(discovery.errors);
      failedNotebookIds.addAll(discovery.failedNotebookIds);
      final remoteManifests = discovery.remoteManifests;
      final remoteManifestEtags = discovery.remoteManifestEtags;
      final remoteTombstones = discovery.remoteTombstones;
      final remoteFilesByNotebook = discovery.remoteFilesByNotebook;

      throwIfSyncCancelled(cancellationToken);

      // 4. Process union of local & remote notebooks and tombstones.
      final allNotebookIds = <String>{
        ...localManifests.keys,
        ...remoteManifests.keys,
        ...localTombstones.keys,
        ...remoteTombstones.keys,
      }.toList()..sort();

      totalNotebooks = allNotebookIds.length;
      totalPages = ManifestSyncPlanner.estimateTotalPages(
        allNotebookIds: allNotebookIds,
        localManifests: localManifests,
        remoteManifests: remoteManifests,
      );

      emitProgress(SyncPhase.syncingNotebooks);

      final prunableLocalTombstoneIds = <String>{};

      for (final notebookId in allNotebookIds) {
        throwIfSyncCancelled(cancellationToken);

        final local = localManifests[notebookId];
        final remote = remoteManifests[notebookId];
        currentNotebookTitle = local?.title ?? remote?.title ?? notebookId;

        if (!failedNotebookIds.contains(notebookId)) {
          final delta = await _notebookDispatcher.syncNotebook(
            provider: provider,
            notebookId: notebookId,
            localNotebook: localNotebooksById[notebookId],
            local: local,
            remote: remote,
            base: baseManifests[notebookId],
            remoteManifestEtag: remoteManifestEtags[notebookId],
            localTombstone: localTombstones[notebookId],
            remoteTombstone: remoteTombstones[notebookId],
            remotePaths: remoteFilesByNotebook[notebookId] ?? const <String>[],
            nowUtc: _clock().toUtc(),
            localNodeId: localNodeId,
            nextBaseState: nextBaseState,
            warnings: warnings,
            errors: errors,
            failedNotebookIds: failedNotebookIds,
            prunableLocalTombstoneIds: prunableLocalTombstoneIds,
            conflictsCreated: conflictsCreated,
            cancellationToken: cancellationToken,
            onPageProcessed: () {
              processedPages++;
              emitProgress(SyncPhase.syncingNotebooks);
            },
          );
          uploadedNotebooks += delta.uploadedNotebooks;
          downloadedNotebooks += delta.downloadedNotebooks;
          deletedNotebooks += delta.deletedNotebooks;
          uploadedPages += delta.uploadedPages;
          downloadedPages += delta.downloadedPages;
        }

        processedNotebooks++;
        emitProgress(SyncPhase.syncingNotebooks);
      }

      // 5. Conservatively prune verified expired local tombstones in a single
      //    atomic write and persist updated base snapshot.
      emitProgress(SyncPhase.finalizing);
      if (prunableLocalTombstoneIds.isNotEmpty) {
        final protectedTombstoneIds = <String>{
          ...localManifests.keys,
          ...remoteManifests.keys,
          ...remoteFilesByNotebook.keys,
          ...failedNotebookIds,
          for (final id in allNotebookIds)
            if (!prunableLocalTombstoneIds.contains(id)) id,
        };
        await _tombstoneReconciler.pruneExpiredLocalTombstones(
          nowUtc: _clock().toUtc(),
          protectedNotebookIds: protectedTombstoneIds,
        );
      }
      await _stateStore.save(nextBaseState);

      emitProgress(SyncPhase.completed);
      return buildReport();
    } on SyncCancelledException {
      // Persist consistent base state for notebooks that finished cleanly
      // before cancellation.
      if (nextBaseState != null) {
        try {
          await _stateStore.save(nextBaseState);
        } on Object catch (e) {
          errors.add('Failed to persist sync state on cancellation: $e');
        }
      }
      _logger.log(
        'Sync cancelled after processing $processedNotebooks/$totalNotebooks notebooks.',
        level: LogLevel.info,
        source: _logSource,
      );
      emitProgress(SyncPhase.cancelled);
      return buildReport(cancelled: true);
    } finally {
      try {
        if (acquiredLock != null) {
          await _lockManager.release(provider: provider, lock: acquiredLock);
        }
      } finally {
        if (provider case final SyncSessionCacheAware cacheAware) {
          cacheAware.endSyncSession();
        }
      }
    }
  }
}
