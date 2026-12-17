import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/document_model/page_conflict_metadata.dart';
import '../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../editor/domain/page_objects.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/notebook.dart';
import '../../library/domain/page_record.dart';
import '../domain/manifest_compatibility.dart';
import '../domain/notebook_manifest.dart';
import '../domain/notebook_tombstone.dart';
import '../domain/page_order_merger.dart';
import '../domain/sync_remote_provider.dart';
import 'sync_remote_lock_manager.dart';
import 'sync_state_store.dart';
import 'sync_streaming_transfer.dart';
import 'sync_tombstone_reconciler.dart';

export '../domain/page_order_merger.dart'
    show PageOrderMergeResult, PageOrderMerger;
export 'sync_remote_lock_manager.dart'
    show SyncLockAcquireResult, SyncRemoteLock, SyncRemoteLockManager;
export 'sync_state_store.dart'
    show SyncStateCorruptionReason, SyncStateLoadResult, SyncStateStore;
export 'sync_tombstone_reconciler.dart' show SyncTombstoneReconciler;

/// High-level lifecycle stage of an active [ManifestSyncEngine.syncWith] run.
enum SyncPhase {
  preparing,
  scanningLocal,
  fetchingRemote,
  syncingNotebooks,
  finalizing,
  cancelled,
  completed,
}

/// Immutable progress snapshot emitted during [ManifestSyncEngine.syncWith].
final class SyncProgress {
  const SyncProgress({
    required this.phase,
    this.processedNotebooks = 0,
    this.totalNotebooks = 0,
    this.processedPages = 0,
    this.totalPages = 0,
    this.currentNotebookTitle,
    this.detail,
  });

  final SyncPhase phase;
  final int processedNotebooks;
  final int totalNotebooks;
  final int processedPages;
  final int totalPages;
  final String? currentNotebookTitle;
  final String? detail;

  /// Monotonically advancing normalized progress fraction in `[0.0, 1.0]`.
  double? get fraction {
    switch (phase) {
      case SyncPhase.preparing:
        return 0.0;
      case SyncPhase.scanningLocal:
        if (totalNotebooks <= 0) return 0.15;
        final ratio = (processedNotebooks / totalNotebooks).clamp(0.0, 1.0);
        return 0.05 + ratio * 0.20;
      case SyncPhase.fetchingRemote:
        return 0.30;
      case SyncPhase.syncingNotebooks:
        if (totalNotebooks <= 0) return 0.90;
        final pageWeight = totalPages > 0 ? 1.0 : 0.0;
        final pageContribution = totalPages > 0
            ? (processedPages / totalPages).clamp(0.0, 1.0)
            : 0.0;
        final ratio =
            ((processedNotebooks + pageContribution) /
                    (totalNotebooks + pageWeight))
                .clamp(0.0, 1.0);
        return 0.35 + ratio * 0.60;
      case SyncPhase.finalizing:
        return 0.97;
      case SyncPhase.completed:
        return 1.0;
      case SyncPhase.cancelled:
        if (totalNotebooks <= 0) return null;
        return (processedNotebooks / totalNotebooks).clamp(0.0, 1.0);
    }
  }
}

/// Cooperative cancellation token for [ManifestSyncEngine.syncWith].
final class SyncCancellationToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  /// Whether cancellation has been requested.
  bool get isCancelled => _isCancelled;

  /// Requests cooperative cancellation and notifies registered listeners once.
  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  /// Registers [listener] to be invoked when [cancel] is called (or
  /// immediately if already cancelled).
  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

/// Category of non-fatal warning detected during a sync pass.
enum SyncWarningKind {
  clockSkewManifest,
  clockSkewTombstone,
  corruptSyncState,
  remoteLockActive,
  remotePageStillExists,
  manifestPreconditionFailed,
  unsupportedFormatVersion,
}

/// Non-fatal diagnostic warning emitted in [SyncReport.warnings].
///
/// User-visible UI text MUST be formatted in the presentation layer from the
/// structured metadata fields ([kind], [detailFileName], [corruptionReason],
/// [skippedEntriesCount], [lockOwnerDeviceId], [lockExpiresAtUtc], [pageId],
/// [skewDuration]) via `AppLocalizations` rather than displaying [message].
final class SyncWarning {
  const SyncWarning({
    required this.kind,
    required this.notebookId,
    required this.message,
    this.skewDuration,
    this.pageId,
    this.detailPath,
    this.corruptionReason,
    this.skippedEntriesCount,
    this.lockOwnerDeviceId,
    this.lockExpiresAtUtc,
    this.foundFormatVersion,
    this.maxSupportedFormatVersion,
  });

  final SyncWarningKind kind;
  final String notebookId;
  final String message;
  final Duration? skewDuration;
  final String? pageId;
  final String? detailPath;
  final SyncStateCorruptionReason? corruptionReason;
  final int? skippedEntriesCount;
  final String? lockOwnerDeviceId;
  final DateTime? lockExpiresAtUtc;
  final int? foundFormatVersion;
  final int? maxSupportedFormatVersion;

  /// Redacted basename of [detailPath] suitable for UI display and logging.
  String? get detailFileName =>
      detailPath != null ? p.basename(detailPath!) : null;
}

/// Describes a non-destructive conflict page copy created during a 3-way merge.
final class SyncConflictRecord {
  const SyncConflictRecord({
    required this.notebookId,
    required this.notebookTitle,
    required this.originalPageId,
    required this.conflictPageId,
    required this.originalPageIndex,
    this.originalOutlineTitle,
  });

  final String notebookId;
  final String notebookTitle;
  final String originalPageId;
  final String conflictPageId;
  final int originalPageIndex;
  final String? originalOutlineTitle;
}

/// Alias kept for convenience alongside [SyncReport].
typedef SyncResult = SyncReport;

/// Summary report returned after an on-demand sync run.
final class SyncReport {
  const SyncReport({
    required this.uploadedNotebooks,
    required this.downloadedNotebooks,
    this.deletedNotebooks = 0,
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflictsCreated,
    required this.errors,
    this.warnings = const <SyncWarning>[],
    this.cancelled = false,
    required this.completedAt,
  });

  final int uploadedNotebooks;
  final int downloadedNotebooks;
  final int deletedNotebooks;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflictsCreated;
  final List<String> errors;
  final List<SyncWarning> warnings;
  final bool cancelled;
  final DateTime completedAt;

  bool get hasErrors => errors.isNotEmpty;
  bool get hasConflicts => conflictsCreated.isNotEmpty;
  bool get hasWarnings => warnings.isNotEmpty;

  int get clockSkewWarningsCount => warnings
      .where(
        (w) =>
            w.kind == SyncWarningKind.clockSkewManifest ||
            w.kind == SyncWarningKind.clockSkewTombstone,
      )
      .length;

  bool get hasCorruptSyncStateWarning =>
      warnings.any((w) => w.kind == SyncWarningKind.corruptSyncState);

  bool get hasRemoteLockWarning =>
      warnings.any((w) => w.kind == SyncWarningKind.remoteLockActive);

  int get preservedLocalPagesCount => warnings
      .where((w) => w.kind == SyncWarningKind.remotePageStillExists)
      .length;

  int get manifestPreconditionWarningsCount => warnings
      .where((w) => w.kind == SyncWarningKind.manifestPreconditionFailed)
      .length;

  int get unsupportedFormatWarningsCount => warnings
      .where((w) => w.kind == SyncWarningKind.unsupportedFormatVersion)
      .length;

  bool get hasManifestPreconditionWarning =>
      manifestPreconditionWarningsCount > 0;
}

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
  }

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;
  late final SyncStateStore _stateStore;
  late final SyncTombstoneReconciler _tombstoneReconciler;
  late final SyncRemoteLockManager _lockManager;
  final Duration _maxClockSkew;
  final Duration _tombstoneRetention;
  final Duration _remoteLockTtl;
  final DateTime Function() _clock;
  final LocalLogService _logger;
  final String? _explicitNodeId;

  static void _throwIfCancelled(SyncCancellationToken? token) {
    if (token != null && token.isCancelled) {
      throw const _SyncCancelledException();
    }
  }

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

    Map<String, NotebookManifest>? nextBaseState;
    SyncRemoteLock? acquiredLock;

    try {
      if (provider case final SyncSessionCacheAware cacheAware) {
        cacheAware.beginSyncSession();
      }
      emitProgress(SyncPhase.preparing);
      _throwIfCancelled(cancellationToken);

      // 1. Load last-synced base snapshots, local deletion tombstones, and
      //    stable local node ID for deterministic HLC stamps.
      final stateLoad = await _stateStore.loadWithReport();
      if (stateLoad.wasCorrupted) {
        final quarantineLabel =
            stateLoad.quarantinedFileName ?? 'sync_state.json';
        final reasonCode =
            stateLoad.corruptionReasonCode ??
            SyncStateCorruptionReason.readError;
        warnings.add(
          SyncWarning(
            kind: SyncWarningKind.corruptSyncState,
            notebookId: '',
            message: 'sync_state_corrupt:${reasonCode.name}:$quarantineLabel',
            detailPath: stateLoad.quarantinedFilePath,
            corruptionReason: reasonCode,
            skippedEntriesCount: stateLoad.skippedEntriesCount,
          ),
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

      _throwIfCancelled(cancellationToken);

      // 1b. Acquire lightweight remote sync lease to guard against concurrent
      //     overlapping sync runs from another device.
      try {
        final lockAttempt = await _lockManager.acquire(
          provider: provider,
          localNodeId: localNodeId,
          nowUtc: _clock().toUtc(),
        );
        if (!lockAttempt.acquired) {
          final owner = lockAttempt.conflictOwnerDeviceId;
          warnings.add(
            SyncWarning(
              kind: SyncWarningKind.remoteLockActive,
              notebookId: '',
              message: lockAttempt.wasRaceConflict
                  ? (owner != null
                        ? 'remote_lock_race:$owner'
                        : 'remote_lock_race')
                  : 'remote_lock_active:${owner ?? 'unknown'}',
              detailPath: SyncRemoteLock.remotePath,
              lockOwnerDeviceId: owner,
              lockExpiresAtUtc: lockAttempt.conflictExpiresAtUtc,
            ),
          );
          emitProgress(SyncPhase.completed);
          return SyncReport(
            uploadedNotebooks: uploadedNotebooks,
            downloadedNotebooks: downloadedNotebooks,
            deletedNotebooks: deletedNotebooks,
            uploadedPages: uploadedPages,
            downloadedPages: downloadedPages,
            conflictsCreated: conflictsCreated,
            errors: errors,
            warnings: warnings,
            cancelled: false,
            completedAt: _clock().toUtc(),
          );
        }
        acquiredLock = lockAttempt.lock;
      } on _SyncCancelledException {
        rethrow;
      } on Object catch (e) {
        errors.add('Failed to acquire remote sync lock: $e');
        return SyncReport(
          uploadedNotebooks: uploadedNotebooks,
          downloadedNotebooks: downloadedNotebooks,
          deletedNotebooks: deletedNotebooks,
          uploadedPages: uploadedPages,
          downloadedPages: downloadedPages,
          conflictsCreated: conflictsCreated,
          errors: errors,
          warnings: warnings,
          completedAt: _clock().toUtc(),
        );
      }

      _throwIfCancelled(cancellationToken);

      // 2. Build local manifests for all active notebooks & write manifest.json.
      final localNotebooks = await _repository.getAllActiveNotebooks();
      final localNotebooksById = <String, Notebook>{};
      final localManifests = <String, NotebookManifest>{};

      emitProgress(
        SyncPhase.scanningLocal,
        processedNb: 0,
        totalNb: localNotebooks.length,
        processedPg: 0,
        totalPg: 0,
      );

      for (var i = 0; i < localNotebooks.length; i++) {
        _throwIfCancelled(cancellationToken);
        final nb = localNotebooks[i];
        try {
          final rawManifest = await _buildLocalManifestInIsolate(nb);
          final priorManifest =
              baseManifests[nb.id] ?? await _readPriorLocalManifest(nb.id);
          final stamped = _stampLocalManifest(
            rawManifest,
            base: baseManifests[nb.id],
            priorLocalManifest: priorManifest,
            nodeId: localNodeId,
          );
          await stamped.writeAtomicallyToLocal(_storage);
          localNotebooksById[nb.id] = nb;
          localManifests[nb.id] = stamped;
        } on _SyncCancelledException {
          rethrow;
        } on Object catch (e) {
          errors.add('Local manifest build failed for notebook ${nb.id}: $e');
          failedNotebookIds.add(nb.id);
        }
        emitProgress(
          SyncPhase.scanningLocal,
          processedNb: i + 1,
          totalNb: localNotebooks.length,
          processedPg: 0,
          totalPg: 0,
          notebookTitle: nb.title,
        );
      }

      _throwIfCancelled(cancellationToken);

      // 3. Discover & download remote manifests, tombstones, and file listings
      //    under `notebooks/`.
      emitProgress(
        SyncPhase.fetchingRemote,
        processedNb: 0,
        totalNb: 0,
        processedPg: 0,
        totalPg: 0,
      );

      final remoteManifests = <String, NotebookManifest>{};
      final remoteManifestEtags = <String, String?>{};
      final remoteTombstones = <String, NotebookTombstone>{};
      final remoteFilesByNotebook = <String, List<String>>{};
      final conditionalProvider = provider is ConditionalSyncRemoteProvider
          ? provider
          : null;
      try {
        final remoteFiles = await provider.listFiles(prefix: 'notebooks');
        for (final file in remoteFiles) {
          _throwIfCancelled(cancellationToken);
          final String normalized;
          try {
            normalized = AppDirectories.normalizeRelativePath(
              file.relativePath,
            );
          } on FormatException {
            continue;
          }
          if (normalized.isEmpty ||
              normalized.toLowerCase().contains('.sqlite')) {
            continue;
          }
          final segments = p.posix.split(normalized);
          if (segments.isEmpty || segments[0] != 'notebooks') {
            continue;
          }

          // Tombstone marker: `notebooks/<notebookId>.tombstone.json`.
          final tombstoneId = NotebookTombstone.parseNotebookIdFromRemotePath(
            normalized,
          );
          if (tombstoneId != null && _isValidSingleId(tombstoneId)) {
            try {
              final bytes = await provider.downloadFile(normalized);
              if (bytes == null) continue;
              final parsed = await _decodeRemoteTombstoneInIsolate(bytes);
              if (parsed.notebookId != tombstoneId) {
                throw FormatException(
                  'Tombstone notebookId "${parsed.notebookId}" does not match '
                  'file "$normalized".',
                );
              }
              remoteTombstones[tombstoneId] = parsed;
            } on _SyncCancelledException {
              rethrow;
            } on Object catch (e) {
              errors.add(
                'Remote tombstone load failed for notebook $tombstoneId: $e',
              );
              failedNotebookIds.add(tombstoneId);
            }
            continue;
          }

          if (segments.length < 3) {
            continue;
          }
          final notebookId = segments[1];
          if (!_isValidSingleId(notebookId)) {
            continue;
          }

          remoteFilesByNotebook
              .putIfAbsent(notebookId, () => <String>[])
              .add(normalized);

          if (segments.length != 3 || segments[2] != 'manifest.json') {
            continue;
          }

          try {
            Uint8List? bytes;
            String? manifestEtag;
            if (conditionalProvider != null) {
              final obj = await conditionalProvider.downloadFileWithEtag(
                normalized,
              );
              bytes = obj?.bytes;
              manifestEtag = obj?.etag;
            } else {
              bytes = await provider.downloadFile(normalized);
            }
            if (bytes == null) continue;
            final parsed = await _decodeRemoteManifestInIsolate(bytes);
            if (parsed.notebookId != notebookId) {
              throw FormatException(
                'Manifest notebookId "${parsed.notebookId}" does not match '
                'directory "$notebookId".',
              );
            }
            remoteManifests[notebookId] = parsed;
            remoteManifestEtags[notebookId] = manifestEtag;
          } on _SyncCancelledException {
            rethrow;
          } on Object catch (e) {
            errors.add(
              'Remote manifest load failed for notebook $notebookId: $e',
            );
            failedNotebookIds.add(notebookId);
          }
        }
      } on _SyncCancelledException {
        rethrow;
      } on Object catch (e) {
        errors.add('Failed to list remote manifests: $e');
        return SyncReport(
          uploadedNotebooks: uploadedNotebooks,
          downloadedNotebooks: downloadedNotebooks,
          deletedNotebooks: deletedNotebooks,
          uploadedPages: uploadedPages,
          downloadedPages: downloadedPages,
          conflictsCreated: conflictsCreated,
          errors: errors,
          warnings: warnings,
          completedAt: _clock().toUtc(),
        );
      }

      _throwIfCancelled(cancellationToken);

      // 4. Process union of local & remote notebooks and tombstones.
      final allNotebookIds = <String>{
        ...localManifests.keys,
        ...remoteManifests.keys,
        ...localTombstones.keys,
        ...remoteTombstones.keys,
      }.toList()..sort();

      totalNotebooks = allNotebookIds.length;
      totalPages = _estimateTotalPages(
        allNotebookIds: allNotebookIds,
        localManifests: localManifests,
        remoteManifests: remoteManifests,
      );

      emitProgress(SyncPhase.syncingNotebooks);

      final prunableLocalTombstoneIds = <String>{};

      for (final notebookId in allNotebookIds) {
        _throwIfCancelled(cancellationToken);

        final local = localManifests[notebookId];
        final remote = remoteManifests[notebookId];
        currentNotebookTitle = local?.title ?? remote?.title ?? notebookId;

        if (failedNotebookIds.contains(notebookId)) {
          processedNotebooks++;
          emitProgress(SyncPhase.syncingNotebooks);
          continue;
        }

        final base = baseManifests[notebookId];
        final localTombstone = localTombstones[notebookId];
        final remoteTombstone = remoteTombstones[notebookId];
        final nowUtc = _clock().toUtc();
        final nowUtcMs = nowUtc.millisecondsSinceEpoch;

        // Clock-skew inspection for remote tombstone and remote manifest.
        var remoteTombstoneSkewed = false;
        if (remoteTombstone != null) {
          final skewMs = remoteTombstone.maxPhysicalUtcMs - nowUtcMs;
          if (skewMs > _maxClockSkew.inMilliseconds) {
            remoteTombstoneSkewed = true;
            final skew = Duration(milliseconds: skewMs);
            final msg =
                'Clock skew detected: remote tombstone for notebook '
                '"$notebookId" is ${_formatSkewDuration(skew)} ahead of local '
                'clock (threshold: ${_formatSkewDuration(_maxClockSkew)}); '
                'local data was protected.';
            warnings.add(
              SyncWarning(
                kind: SyncWarningKind.clockSkewTombstone,
                notebookId: notebookId,
                message: msg,
                skewDuration: skew,
              ),
            );
            _logger.log(
              msg,
              level: LogLevel.warn,
              source: 'ManifestSyncEngine',
            );
          }
        }

        var remoteManifestSkewed = false;
        if (remote != null) {
          final skewMs = remote.maxPhysicalUtcMs - nowUtcMs;
          if (skewMs > _maxClockSkew.inMilliseconds) {
            remoteManifestSkewed = true;
            final skew = Duration(milliseconds: skewMs);
            final msg =
                'Clock skew detected: remote manifest for notebook '
                '"$notebookId" is ${_formatSkewDuration(skew)} ahead of local '
                'clock (threshold: ${_formatSkewDuration(_maxClockSkew)}); '
                'local edits were protected against silent overwrite.';
            warnings.add(
              SyncWarning(
                kind: SyncWarningKind.clockSkewManifest,
                notebookId: notebookId,
                message: msg,
                skewDuration: skew,
              ),
            );
            _logger.log(
              msg,
              level: LogLevel.warn,
              source: 'ManifestSyncEngine',
            );
          }
        }

        if (remote != null) {
          final compat = ManifestCompatibility.check(remote);
          if (!compat.isSupported) {
            final found =
                compat.foundVersion ??
                (NotebookManifest.currentReaderVersion + 1);
            final maxSupported =
                compat.maxSupportedVersion ??
                NotebookManifest.currentReaderVersion;
            final msg =
                'Unsupported remote manifest reader version '
                '($found > $maxSupported) for notebook "$notebookId"; skipped '
                'safely without modifying local or remote data.';
            warnings.add(
              SyncWarning(
                kind: SyncWarningKind.unsupportedFormatVersion,
                notebookId: notebookId,
                message: 'unsupported_manifest_version:$found:$maxSupported',
                foundFormatVersion: found,
                maxSupportedFormatVersion: maxSupported,
              ),
            );
            _logger.log(
              msg,
              level: LogLevel.warn,
              source: 'ManifestSyncEngine',
            );
            processedNotebooks++;
            emitProgress(SyncPhase.syncingNotebooks);
            continue;
          }
        }

        try {
          final tombstoneOutcome = await _tombstoneReconciler.reconcileNotebook(
            provider: provider,
            notebookId: notebookId,
            local: local,
            remote: remote,
            localTombstone: localTombstone,
            remoteTombstone: remoteTombstone,
            remoteTombstoneSkewed: remoteTombstoneSkewed,
            remoteManifestSkewed: remoteManifestSkewed,
            remotePaths: remoteFilesByNotebook[notebookId] ?? const <String>[],
            nowUtc: nowUtc,
            nextBaseState: nextBaseState,
            checkCancelled: () => _throwIfCancelled(cancellationToken),
          );

          if (tombstoneOutcome.action ==
              TombstoneReconcileAction.skipSkewProtected) {
            processedNotebooks++;
            emitProgress(SyncPhase.syncingNotebooks);
            continue;
          }

          if (tombstoneOutcome.action ==
              TombstoneReconcileAction.handledByTombstone) {
            if (tombstoneOutcome.prunedExpired) {
              prunableLocalTombstoneIds.add(notebookId);
            }
            if (tombstoneOutcome.propagatedDeletion) {
              deletedNotebooks++;
            }
            processedNotebooks++;
            emitProgress(SyncPhase.syncingNotebooks);
            continue;
          }

          final resurrectAfterSync =
              tombstoneOutcome.action ==
              TombstoneReconcileAction.resurrectAfterSync;

          void onPageProcessed() {
            processedPages++;
            emitProgress(SyncPhase.syncingNotebooks);
          }

          if (local != null && remote == null) {
            // Case A: Local-only notebook -> upload everything to remote.
            final uploadResult = await _uploadWholeNotebook(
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
                  checkCancelled: () => _throwIfCancelled(cancellationToken),
                );
              }
              uploadedNotebooks++;
              uploadedPages += uploadResult.uploadedPages;
              nextBaseState[notebookId] = local;
            }
          } else if (local == null && remote != null) {
            // Case B: Remote-only notebook -> download, verify, sanitize,
            // upsert.
            final downloadResult = await _downloadWholeNotebook(
              provider: provider,
              remote: remote,
              nowUtc: nowUtc,
              localNodeId: localNodeId,
              remoteClockSkewed: remoteManifestSkewed,
              cancellationToken: cancellationToken,
              onPageProcessed: onPageProcessed,
            );
            if (resurrectAfterSync) {
              await _tombstoneReconciler.finalizeResurrection(
                provider: provider,
                notebookId: notebookId,
                clearRemoteTombstone:
                    tombstoneOutcome.clearRemoteTombstoneOnResurrect,
                checkCancelled: () => _throwIfCancelled(cancellationToken),
              );
            }
            downloadedNotebooks++;
            downloadedPages += downloadResult.downloadedPages;
            nextBaseState[notebookId] = downloadResult.baseManifest;
          } else if (local != null && remote != null) {
            // Case C: Exists on both sides -> deterministic 3-way page merge.
            final mergeResult = await _mergeNotebook(
              provider: provider,
              localNotebook: localNotebooksById[notebookId]!,
              local: local,
              remote: remote,
              base: base,
              remoteManifestEtag: remoteManifestEtags[notebookId],
              remoteFilePaths:
                  (remoteFilesByNotebook[notebookId] ?? const <String>[])
                      .toSet(),
              warnings: warnings,
              localNodeId: localNodeId,
              nowUtc: nowUtc,
              remoteClockSkewed: remoteManifestSkewed,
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
                  checkCancelled: () => _throwIfCancelled(cancellationToken),
                );
              }
              uploadedPages += mergeResult.uploadedPages;
              downloadedPages += mergeResult.downloadedPages;
              conflictsCreated.addAll(mergeResult.conflicts);
              nextBaseState[notebookId] = mergeResult.canonicalManifest;
            }
          }
        } on _SyncCancelledException {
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
          _logger.log(msg, level: LogLevel.warn, source: 'ManifestSyncEngine');
        } on Object catch (e) {
          errors.add('Sync failed for notebook $notebookId: $e');
          failedNotebookIds.add(notebookId);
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
      return SyncReport(
        uploadedNotebooks: uploadedNotebooks,
        downloadedNotebooks: downloadedNotebooks,
        deletedNotebooks: deletedNotebooks,
        uploadedPages: uploadedPages,
        downloadedPages: downloadedPages,
        conflictsCreated: conflictsCreated,
        errors: errors,
        warnings: warnings,
        cancelled: false,
        completedAt: _clock().toUtc(),
      );
    } on _SyncCancelledException {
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
        source: 'ManifestSyncEngine',
      );
      emitProgress(SyncPhase.cancelled);
      return SyncReport(
        uploadedNotebooks: uploadedNotebooks,
        downloadedNotebooks: downloadedNotebooks,
        deletedNotebooks: deletedNotebooks,
        uploadedPages: uploadedPages,
        downloadedPages: downloadedPages,
        conflictsCreated: conflictsCreated,
        errors: errors,
        warnings: warnings,
        cancelled: true,
        completedAt: _clock().toUtc(),
      );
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

  static int _estimateTotalPages({
    required List<String> allNotebookIds,
    required Map<String, NotebookManifest> localManifests,
    required Map<String, NotebookManifest> remoteManifests,
  }) {
    var total = 0;
    for (final id in allNotebookIds) {
      final local = localManifests[id];
      final remote = remoteManifests[id];
      if (local != null && remote != null) {
        final union = <String>{
          for (final p in local.pages) p.id,
          for (final p in remote.pages) p.id,
        };
        total += union.length;
      } else if (local != null) {
        total += local.pages.length;
      } else if (remote != null) {
        total += remote.pages.length;
      }
    }
    return total;
  }

  Future<NotebookManifest?> _readPriorLocalManifest(String notebookId) async {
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
        source: 'ManifestSyncEngine',
      );
      return null;
    }
  }

  static NotebookManifest _stampLocalManifest(
    NotebookManifest raw, {
    required NotebookManifest? base,
    NotebookManifest? priorLocalManifest,
    required String nodeId,
  }) {
    final withOrder = PageOrderMerger.stampLocalOrderMetadata(
      raw: raw,
      prior: base ?? priorLocalManifest,
      nodeId: nodeId,
    );
    final latestMs = withOrder.latestTimestampUtcMs;
    if (base != null &&
        !_hasManifestContentChanged(withOrder, base) &&
        latestMs <= base.maxPhysicalUtcMs) {
      return withOrder.copyWith(
        hlc:
            base.hlc ??
            HlcTimestamp(physicalMs: latestMs, logical: 0, nodeId: nodeId),
        revision: base.revision ?? 1,
      );
    }
    final nextHlc = HlcTimestamp.tick(
      nowUtcMs: latestMs,
      nodeId: nodeId,
      previous: base?.hlc,
    );
    return withOrder.copyWith(
      hlc: nextHlc,
      revision: (base?.revision ?? 0) + 1,
    );
  }

  static bool _hasManifestContentChanged(
    NotebookManifest a,
    NotebookManifest b,
  ) {
    if (a.title != b.title ||
        a.notebookType != b.notebookType ||
        a.coverColorArgb != b.coverColorArgb ||
        a.defaultTemplate != b.defaultTemplate ||
        a.defaultBackground != b.defaultBackground ||
        a.sourcePdfSha256 != b.sourcePdfSha256 ||
        a.isFavorite != b.isFavorite ||
        a.isPinned != b.isPinned ||
        a.folderPath.length != b.folderPath.length ||
        a.assetHashes.length != b.assetHashes.length ||
        a.pages.length != b.pages.length) {
      return true;
    }
    for (var i = 0; i < a.folderPath.length; i++) {
      if (a.folderPath[i] != b.folderPath[i]) return true;
    }
    for (final entry in a.assetHashes.entries) {
      if (b.assetHashes[entry.key] != entry.value) return true;
    }
    for (var i = 0; i < a.pages.length; i++) {
      final pa = a.pages[i];
      final pb = b.pages[i];
      if (pa.id != pb.id ||
          pa.pageIndex != pb.pageIndex ||
          pa.combinedHash != pb.combinedHash) {
        return true;
      }
    }
    return false;
  }

  static DateTime _clampTimestamp(
    DateTime value,
    DateTime maxUtc, {
    required bool clamp,
  }) {
    final utc = value.toUtc();
    if (clamp && utc.isAfter(maxUtc)) {
      return maxUtc;
    }
    return utc;
  }

  static String _formatSkewDuration(Duration d) {
    final totalSeconds = d.inSeconds;
    if (totalSeconds >= 60) {
      final mins = totalSeconds ~/ 60;
      final secs = totalSeconds % 60;
      return secs == 0 ? '${mins}m' : '${mins}m ${secs}s';
    }
    return '${totalSeconds}s';
  }

  // ---------------------------------------------------------------------------
  // Case A: Local-only notebook upload
  // ---------------------------------------------------------------------------

  Future<({int uploadedPages, bool committed})> _uploadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest local,
    required List<SyncWarning> warnings,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = local.notebookId;

    if (local.sourcePdfSha256 != null) {
      _throwIfCancelled(cancellationToken);
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
    }

    for (final rawAssetKey in local.assetHashes.keys) {
      _throwIfCancelled(cancellationToken);
      final assetName = _extractSafeAssetFileName(notebookId, rawAssetKey);
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeImageAssetPath(
          notebookId,
          assetName,
        ),
      );
    }

    var pagesUploaded = 0;
    for (final page in local.pages) {
      _throwIfCancelled(cancellationToken);
      if (page.inkSha256 != null) {
        await _uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeInkPath(notebookId, page.id),
        );
      }
      if (page.sidecarSha256 != null) {
        await _uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeSidecarPath(
            notebookId,
            page.id,
          ),
        );
      }
      pagesUploaded++;
      onPageProcessed?.call();
    }

    _throwIfCancelled(cancellationToken);
    final manifestPath = PageStorageService.relativeManifestPath(notebookId);
    final committed = await _lockManager.uploadManifestConditionally(
      provider: provider,
      manifestPath: manifestPath,
      bytes: Uint8List.fromList(utf8.encode(local.encodeJson())),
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
        source: 'ManifestSyncEngine',
      );
    }
    return (uploadedPages: pagesUploaded, committed: committed);
  }

  // ---------------------------------------------------------------------------
  // Case B: Remote-only notebook download (validate everything before writing)
  // ---------------------------------------------------------------------------

  Future<({int downloadedPages, NotebookManifest baseManifest})>
  _downloadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest remote,
    required DateTime nowUtc,
    required String localNodeId,
    required bool remoteClockSkewed,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = remote.notebookId;
    _validateSingleId(notebookId, 'notebookId');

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
        _throwIfCancelled(cancellationToken);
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
        _throwIfCancelled(cancellationToken);
        final assetName = _extractSafeAssetFileName(notebookId, entry.key);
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

      final stagedPages = <_StagedRemotePage>[];
      for (final page in sortedPages) {
        _throwIfCancelled(cancellationToken);
        _validateSingleId(page.id, 'pageId');
        final payload = await _downloadAndValidatePagePayload(
          provider: provider,
          notebookId: notebookId,
          entry: page,
          stagingDir: stagingDir,
        );
        stagedPages.add(_StagedRemotePage(entry: page, payload: payload));
        onPageProcessed?.call();
      }

      // Final cancellation gate before committing atomically to disk & SQLite.
      _throwIfCancelled(cancellationToken);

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
          await _writePagePayloadAtomically(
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
        logSource: 'ManifestSyncEngine',
      );
    }

    // Recreate folder hierarchy in local SQLite.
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

    final safeCreatedAt = _clampTimestamp(
      remote.createdAt,
      nowUtc,
      clamp: remoteClockSkewed,
    );
    final safeUpdatedAt = _clampTimestamp(
      remote.updatedAt,
      nowUtc,
      clamp: remoteClockSkewed,
    );

    final notebook = Notebook(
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
    await _repository.upsertNotebookRecord(notebook);

    final conflictIds = <String>{};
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
          updatedAt: _clampTimestamp(
            entry.updatedAt,
            nowUtc,
            clamp: remoteClockSkewed,
          ),
        ),
      );
    }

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

    final builtLocal = await _buildLocalManifestInIsolate(notebook);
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

  // ---------------------------------------------------------------------------
  // Case C: 3-Way Merge when notebook exists on both local and remote
  // ---------------------------------------------------------------------------

  Future<_NotebookMergeResult> _mergeNotebook({
    required SyncRemoteProvider provider,
    required Notebook localNotebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    required NotebookManifest? base,
    required String? remoteManifestEtag,
    required Set<String> remoteFilePaths,
    required List<SyncWarning> warnings,
    required String localNodeId,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = local.notebookId;
    var uploadedPages = 0;
    var downloadedPages = 0;
    final conflicts = <SyncConflictRecord>[];
    var notebookRecordChanged = false;
    var updatedNotebook = localNotebook;

    // 1. Reconcile source.pdf.
    if (local.sourcePdfSha256 == null && remote.sourcePdfSha256 != null) {
      _throwIfCancelled(cancellationToken);
      await _storage.directories.notebookDir(notebookId);
      final pdfFile = await _storage.resolveFile(
        PageStorageService.relativeSourcePdfPath(notebookId),
      );
      await _downloadVerifiedFileAtomically(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
        expectedSha256: remote.sourcePdfSha256!,
        targetFile: pdfFile,
        stagingPrefix: 'merge_pdf_',
      );
      updatedNotebook = updatedNotebook.copyWith(
        sourcePdfRelPath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
      notebookRecordChanged = true;
    } else if (local.sourcePdfSha256 != null &&
        remote.sourcePdfSha256 == null) {
      _throwIfCancelled(cancellationToken);
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
    }

    // 2. Reconcile notebook-level metadata when remote changed and local did
    //    not — skipped when remote carries future clock skew so local metadata
    //    is never silently overwritten.
    if (base != null && !remoteClockSkewed) {
      if (local.title == base.title && remote.title != base.title) {
        updatedNotebook = updatedNotebook.copyWith(title: remote.title);
        notebookRecordChanged = true;
      }
      if (local.isFavorite == base.isFavorite &&
          remote.isFavorite != base.isFavorite) {
        updatedNotebook = updatedNotebook.copyWith(
          isFavorite: remote.isFavorite,
        );
        notebookRecordChanged = true;
      }
      if (local.isPinned == base.isPinned && remote.isPinned != base.isPinned) {
        updatedNotebook = updatedNotebook.copyWith(isPinned: remote.isPinned);
        notebookRecordChanged = true;
      }
      if (local.coverColorArgb == base.coverColorArgb &&
          remote.coverColorArgb != base.coverColorArgb) {
        updatedNotebook = updatedNotebook.copyWith(
          coverColorArgb: remote.coverColorArgb,
        );
        notebookRecordChanged = true;
      }
      if (local.defaultTemplate == base.defaultTemplate &&
          remote.defaultTemplate != base.defaultTemplate) {
        updatedNotebook = updatedNotebook.copyWith(
          defaultTemplate: PaperTemplate.fromStorageName(
            remote.defaultTemplate,
          ),
        );
        notebookRecordChanged = true;
      }
      if (local.defaultBackground == base.defaultBackground &&
          remote.defaultBackground != base.defaultBackground) {
        updatedNotebook = updatedNotebook.copyWith(
          defaultBackground: PageBackground.fromStorageName(
            remote.defaultBackground,
          ),
        );
        notebookRecordChanged = true;
      }
    }

    if (notebookRecordChanged) {
      await _repository.upsertNotebookRecord(updatedNotebook);
    }

    // 3. Reconcile assets bidirectionally (verify SHA-256 on downloads).
    final localAssets = <String, String>{};
    for (final entry in local.assetHashes.entries) {
      localAssets[_extractSafeAssetFileName(notebookId, entry.key)] =
          entry.value;
    }
    final remoteAssets = <String, String>{};
    for (final entry in remote.assetHashes.entries) {
      remoteAssets[_extractSafeAssetFileName(notebookId, entry.key)] =
          entry.value;
    }

    for (final entry in remoteAssets.entries) {
      if (!localAssets.containsKey(entry.key)) {
        _throwIfCancelled(cancellationToken);
        final assetRelPath = PageStorageService.relativeImageAssetPath(
          notebookId,
          entry.key,
        );
        await _storage.directories.notebookAssetsDir(notebookId);
        final assetFile = await _storage.resolveFile(assetRelPath);
        await _downloadVerifiedFileAtomically(
          provider: provider,
          relativePath: assetRelPath,
          expectedSha256: entry.value,
          targetFile: assetFile,
          stagingPrefix: 'merge_asset_',
        );
      }
    }
    for (final assetName in localAssets.keys) {
      if (!remoteAssets.containsKey(assetName)) {
        _throwIfCancelled(cancellationToken);
        await _uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeImageAssetPath(
            notebookId,
            assetName,
          ),
        );
      }
    }

    // 4. Deterministic 3-way merge per page (content + commutative page order).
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
    var localPagesMutated = false;

    Future<void> reindexPagesDensely(List<String> desiredOrder) async {
      final currentActive = await _repository.getActivePages(notebookId);
      final activeIds = <String>{for (final pg in currentActive) pg.id};
      final desiredSet = desiredOrder.toSet();
      final denseOrder = <String>[
        for (final id in desiredOrder)
          if (activeIds.contains(id)) id,
        for (final pg in currentActive)
          if (!desiredSet.contains(pg.id)) pg.id,
      ];
      final needsReorder =
          denseOrder.length != currentActive.length ||
          [
            for (var i = 0; i < denseOrder.length; i++)
              currentActive[i].id != denseOrder[i] ||
                  currentActive[i].pageIndex != i,
          ].any((changed) => changed);
      if (needsReorder && denseOrder.isNotEmpty) {
        await _repository.updatePageOrder(notebookId, denseOrder);
      }
    }

    PageOrderMergeResult computeOrderMerge() => PageOrderMerger.merge(
      base: base,
      local: local,
      remote: remote,
      survivingLocalIds: survivingLocalIds,
      survivingRemoteIds: survivingRemoteIds,
      newConflictCopiesByOriginal: newConflictCopiesByOriginal,
      localNodeId: localNodeId,
      nowUtc: nowUtc,
      remoteClockSkewed: remoteClockSkewed,
    );

    try {
      for (final pageId in unionPageIds) {
        _throwIfCancelled(cancellationToken);
        _validateSingleId(pageId, 'pageId');
        final b = basePages[pageId];
        final l = localPages[pageId];
        final r = remotePages[pageId];

        if (l != null && r == null) {
          // Only in local.
          if (b == null ||
              l.contentHash != b.contentHash ||
              remoteClockSkewed) {
            // Newly created locally, modified locally, or protected against
            // future-skewed remote deletion -> keep & upload.
            await _uploadLocalPageFiles(
              provider: provider,
              notebookId: notebookId,
              localEntry: l,
              remoteEntry: null,
            );
            uploadedPages++;
          } else {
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
                source: 'ManifestSyncEngine',
              );
              // Ensure companion sidecar is present on remote if local has one
              // so the preserved page remains readable from the healed manifest.
              if (l.sidecarSha256 != null) {
                final remoteSidecarPath =
                    PageStorageService.relativeSidecarPath(notebookId, pageId);
                if (!remoteFilePaths.contains(remoteSidecarPath) &&
                    existingArtifactPath != remoteSidecarPath &&
                    await provider.downloadFile(remoteSidecarPath) == null) {
                  await _uploadLocalFileIfExists(
                    provider: provider,
                    relativePath: remoteSidecarPath,
                  );
                }
              }
            } else {
              // Unchanged locally and verified deleted remotely -> soft-delete locally.
              await _repository.softDeletePage(pageId, notebookId);
              survivingLocalIds.remove(pageId);
              localPagesMutated = true;
            }
          }
        } else if (l == null && r != null) {
          // Only in remote.
          if (b == null || r.contentHash != b.contentHash) {
            // Newly created remotely or modified remotely -> download & upsert.
            final payload = await _downloadAndValidatePagePayload(
              provider: provider,
              notebookId: notebookId,
              entry: r,
            );
            _throwIfCancelled(cancellationToken);
            await _storage.directories.notebookPagesDir(notebookId);
            await _writePagePayloadAtomically(
              notebookId: notebookId,
              pageId: pageId,
              payload: payload,
            );
            localPagesMutated = true;
            await _repository.upsertPageRecord(
              PageRecord(
                id: pageId,
                notebookId: notebookId,
                pageIndex: r.pageIndex,
                widthPt: r.widthPt,
                heightPt: r.heightPt,
                style: PageStyle(
                  template: PaperTemplate.fromStorageName(r.templateType),
                  background: PageBackground.fromStorageName(r.backgroundType),
                ),
                pdfPageNumber: r.pdfPageNumber,
                inkFileRelPath: PageStorageService.relativeInkPath(
                  notebookId,
                  pageId,
                ),
                createdAt: _clampTimestamp(
                  remote.createdAt,
                  nowUtc,
                  clamp: remoteClockSkewed,
                ),
                updatedAt: _clampTimestamp(
                  r.updatedAt,
                  nowUtc,
                  clamp: remoteClockSkewed,
                ),
              ),
            );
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
          // Present in both local and remote.
          if (l.contentHash == r.contentHash) {
            // Identical page content -> nothing to transfer (page order is
            // reconciled via [PageOrderMerger] + [reindexPagesDensely]).
          } else if (b != null && r.contentHash == b.contentHash) {
            // Local-only modification -> upload local page to remote.
            await _uploadLocalPageFiles(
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
            final payload = await _downloadAndValidatePagePayload(
              provider: provider,
              notebookId: notebookId,
              entry: r,
            );
            _throwIfCancelled(cancellationToken);
            await _storage.directories.notebookPagesDir(notebookId);
            await _writePagePayloadAtomically(
              notebookId: notebookId,
              pageId: pageId,
              payload: payload,
            );
            final existingRecord = localPageRecords[pageId];
            await _repository.upsertPageRecord(
              PageRecord(
                id: pageId,
                notebookId: notebookId,
                pageIndex: existingRecord?.pageIndex ?? r.pageIndex,
                widthPt: r.widthPt,
                heightPt: r.heightPt,
                style: PageStyle(
                  template: PaperTemplate.fromStorageName(r.templateType),
                  background: PageBackground.fromStorageName(r.backgroundType),
                ),
                pdfPageNumber: r.pdfPageNumber,
                inkFileRelPath: PageStorageService.relativeInkPath(
                  notebookId,
                  pageId,
                ),
                createdAt:
                    existingRecord?.createdAt ?? updatedNotebook.createdAt,
                updatedAt: r.updatedAt,
              ),
            );
            downloadedPages++;
          } else {
            // CONFLICT (both modified, no common base, or remote clock-skewed):
            // Preserve local page untouched and create a non-destructive
            // `[Conflict]` page copy containing the remote version.
            final remotePayload = await _downloadAndValidatePagePayload(
              provider: provider,
              notebookId: notebookId,
              entry: r,
            );
            _throwIfCancelled(cancellationToken);

            final conflictPageId = _uuid.v4();
            final remoteSidecar =
                remotePayload.sidecar ?? PageSidecarData.empty;
            final cleanOutlineTitle = PageConflictMetadata.cleanOutlineTitle(
              isConflictCopy: true,
              rawOutlineTitle: remoteSidecar.outlineTitle,
            );
            final conflictSidecar = PageSidecarData(
              objects: remoteSidecar.objects,
              rotationQuarterTurns: remoteSidecar.rotationQuarterTurns,
              isBookmarked: remoteSidecar.isBookmarked,
              outlineTitle: cleanOutlineTitle,
              isConflictCopy: true,
              conflictSourcePageIndex: r.pageIndex,
            );
            final conflictSidecarBytes = Uint8List.fromList(
              utf8.encode(conflictSidecar.encodeJson()),
            );

            await _storage.directories.notebookPagesDir(notebookId);
            if (remotePayload.inkBytes != null) {
              final conflictInkFile = await _storage.resolveFile(
                PageStorageService.relativeInkPath(notebookId, conflictPageId),
              );
              await _storage.writeBytesAtomically(
                conflictInkFile,
                remotePayload.inkBytes!,
              );
            }
            final conflictSidecarFile = await _storage.resolveFile(
              PageStorageService.relativeSidecarPath(
                notebookId,
                conflictPageId,
              ),
            );
            await _storage.writeBytesAtomically(
              conflictSidecarFile,
              conflictSidecarBytes,
            );

            newConflictCopiesByOriginal
                .putIfAbsent(pageId, () => <String>[])
                .add(conflictPageId);
            conflictPageIds.add(conflictPageId);
            localPagesMutated = true;

            await _repository.upsertPageRecord(
              PageRecord(
                id: conflictPageId,
                notebookId: notebookId,
                pageIndex: localSorted.length + conflicts.length,
                widthPt: r.widthPt,
                heightPt: r.heightPt,
                style: PageStyle(
                  template: PaperTemplate.fromStorageName(r.templateType),
                  background: PageBackground.fromStorageName(r.backgroundType),
                ),
                pdfPageNumber: r.pdfPageNumber,
                inkFileRelPath: PageStorageService.relativeInkPath(
                  notebookId,
                  conflictPageId,
                ),
                createdAt: nowUtc,
                updatedAt: _clampTimestamp(
                  r.updatedAt,
                  nowUtc,
                  clamp: remoteClockSkewed,
                ),
              ),
            );

            // Upload local page (at original pageId) and the new conflict copy.
            await _uploadLocalPageFiles(
              provider: provider,
              notebookId: notebookId,
              localEntry: l,
              remoteEntry: r,
            );
            if (remotePayload.inkBytes != null) {
              await provider.uploadFile(
                PageStorageService.relativeInkPath(notebookId, conflictPageId),
                remotePayload.inkBytes!,
              );
            }
            await provider.uploadFile(
              PageStorageService.relativeSidecarPath(
                notebookId,
                conflictPageId,
              ),
              conflictSidecarBytes,
            );

            conflicts.add(
              SyncConflictRecord(
                notebookId: notebookId,
                notebookTitle: updatedNotebook.title,
                originalPageId: pageId,
                conflictPageId: conflictPageId,
                originalPageIndex: r.pageIndex,
                originalOutlineTitle: cleanOutlineTitle,
              ),
            );
          }
        }

        onPageProcessed?.call();
      }
    } on _SyncCancelledException {
      if (localPagesMutated) {
        await reindexPagesDensely(computeOrderMerge().orderedPageIds);
      }
      rethrow;
    }

    // 5. Merge page order deterministically & re-index active pages densely.
    final orderMerge = computeOrderMerge();
    await reindexPagesDensely(orderMerge.orderedPageIds);

    // 6. Rebuild canonical manifest with deterministic HLC, revision & page
    //    order metadata, persist locally, and upload to remote.
    final refreshedNotebook =
        await _repository.getNotebook(notebookId) ?? updatedNotebook;
    final rebuilt = await _buildLocalManifestInIsolate(refreshedNotebook);

    final mergedChanged =
        notebookRecordChanged ||
        localPagesMutated ||
        orderMerge.localOrderChanged ||
        deferredRemotePageDeletes.isNotEmpty ||
        uploadedPages > 0 ||
        downloadedPages > 0 ||
        conflicts.isNotEmpty ||
        _hasManifestContentChanged(rebuilt, local) ||
        _hasManifestContentChanged(rebuilt, remote);

    final HlcTimestamp mergedHlc;
    final int mergedRevision;
    final maxRevision = (local.revision ?? 0) > (remote.revision ?? 0)
        ? (local.revision ?? 0)
        : (remote.revision ?? 0);

    if (mergedChanged) {
      final remoteHlcForMerge =
          remote.hlc ??
          HlcTimestamp(
            physicalMs: remote.latestTimestampUtcMs,
            logical: 0,
            nodeId: 'remote',
          );
      mergedHlc = HlcTimestamp.receive(
        nowUtcMs: rebuilt.latestTimestampUtcMs,
        nodeId: localNodeId,
        remote: remoteHlcForMerge,
        local: local.hlc,
        maxPhysicalMs: remoteClockSkewed ? nowUtc.millisecondsSinceEpoch : null,
      );
      mergedRevision = maxRevision + 1;
    } else {
      final localHlc = local.hlc;
      final remoteHlc = remoteClockSkewed ? null : remote.hlc;
      if (localHlc != null && remoteHlc != null) {
        mergedHlc = localHlc.compareTo(remoteHlc) >= 0 ? localHlc : remoteHlc;
      } else {
        mergedHlc =
            localHlc ??
            remoteHlc ??
            HlcTimestamp(
              physicalMs: rebuilt.latestTimestampUtcMs,
              logical: 0,
              nodeId: localNodeId,
            );
      }
      mergedRevision = maxRevision > 0 ? maxRevision : 1;
    }

    final normalizedPages = rebuilt.normalizedOrderedPages;
    final canonicalManifest = rebuilt.copyWith(
      hlc: mergedHlc,
      revision: mergedRevision,
      pageOrder: <String>[for (final entry in normalizedPages) entry.id],
      pageOrderHlc: orderMerge.mergedPageOrderHlc,
      pages: conflictPageIds.isEmpty
          ? normalizedPages
          : <ManifestPageEntry>[
              for (final entry in normalizedPages)
                conflictPageIds.contains(entry.id)
                    ? entry.copyWith(isConflictCopy: true)
                    : entry,
            ],
    );

    final manifestPath = PageStorageService.relativeManifestPath(notebookId);
    final committed = await _lockManager.uploadManifestConditionally(
      provider: provider,
      manifestPath: manifestPath,
      bytes: Uint8List.fromList(utf8.encode(canonicalManifest.encodeJson())),
      expectedEtag: remoteManifestEtag,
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
        'Conditional manifest update failed (HTTP 412) for notebook '
        '"$notebookId"; skipping ${deferredRemotePageDeletes.length} deferred '
        'remote delete(s) and keeping prior sync baseline intact.',
        level: LogLevel.warn,
        source: 'ManifestSyncEngine',
      );
      return _NotebookMergeResult(
        canonicalManifest: canonicalManifest,
        uploadedPages: uploadedPages,
        downloadedPages: downloadedPages,
        conflicts: conflicts,
        committed: false,
      );
    }

    await canonicalManifest.writeAtomicallyToLocal(_storage);

    // Delete remotely-removed page files ONLY AFTER the updated canonical
    // manifest without those pages has been durably uploaded.
    for (final path in deferredRemotePageDeletes) {
      _throwIfCancelled(cancellationToken);
      await provider.deleteFile(path);
    }

    return _NotebookMergeResult(
      canonicalManifest: canonicalManifest,
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
      conflicts: conflicts,
      committed: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Transfer, Validation & Sanitization Helpers
  // ---------------------------------------------------------------------------

  Future<void> _uploadLocalPageFiles({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry? remoteEntry,
  }) async {
    final inkRelPath = PageStorageService.relativeInkPath(
      notebookId,
      localEntry.id,
    );
    if (localEntry.inkSha256 != null) {
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: inkRelPath,
      );
    } else if (remoteEntry?.inkSha256 != null) {
      await provider.deleteFile(inkRelPath);
    }

    final sidecarRelPath = PageStorageService.relativeSidecarPath(
      notebookId,
      localEntry.id,
    );
    if (localEntry.sidecarSha256 != null) {
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: sidecarRelPath,
      );
    } else if (remoteEntry?.sidecarSha256 != null) {
      await provider.deleteFile(sidecarRelPath);
    }
  }

  Future<void> _uploadLocalFileIfExists({
    required SyncRemoteProvider provider,
    required String relativePath,
  }) => SyncStreamingTransfer.uploadLocalFileIfExists(
    provider: provider,
    storage: _storage,
    relativePath: relativePath,
  );

  /// Phase 1 (main isolate): reads local SQLite metadata, resolves paths, and
  /// recovers any orphan `.tmp` files.
  /// Phase 2 (background isolate): streams local files through SHA-256 and
  /// assembles the immutable [NotebookManifest].
  Future<NotebookManifest> _buildLocalManifestInIsolate(
    Notebook notebook,
  ) async {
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

    return _runBuildLocalManifestIsolate(request);
  }

  static Future<NotebookManifest> _runBuildLocalManifestIsolate(
    _LocalManifestBuildRequest request,
  ) => Isolate.run(() => _buildLocalManifestIsolateEntry(request));

  static Future<NotebookManifest> _decodeRemoteManifestInIsolate(
    Uint8List bytes,
  ) => Isolate.run(() => NotebookManifest.decodeJson(utf8.decode(bytes)));

  static Future<NotebookTombstone> _decodeRemoteTombstoneInIsolate(
    Uint8List bytes,
  ) => Isolate.run(() => NotebookTombstone.decodeJson(utf8.decode(bytes)));

  static Future<void> _verifyAndValidateInkInIsolate({
    required Uint8List bytes,
    required String normalizedPath,
    required String expectedSha256,
  }) => Isolate.run(
    () => _verifyAndValidateInkSync(
      bytes: bytes,
      normalizedPath: normalizedPath,
      expectedSha256: expectedSha256,
    ),
  );

  static Future<({PageSidecarData data, Uint8List bytes})>
  _verifyAndSanitizeSidecarInIsolate({
    required Uint8List rawBytes,
    required String normalizedPath,
    required String expectedSha256,
    required String notebookId,
  }) => Isolate.run(
    () => _verifyAndSanitizeSidecarSync(
      rawBytes: rawBytes,
      normalizedPath: normalizedPath,
      expectedSha256: expectedSha256,
      notebookId: notebookId,
    ),
  );

  Future<({String normalizedPath, Uint8List bytes})> _downloadRawBytes({
    required SyncRemoteProvider provider,
    required String relativePath,
  }) async {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException(
        'Refusing to download prohibited path: "$relativePath"',
      );
    }
    final bytes = await provider.downloadFile(normalized);
    if (bytes == null) {
      throw FormatException('Missing remote file "$normalized".');
    }
    return (normalizedPath: normalized, bytes: bytes);
  }

  Future<void> _downloadVerifiedFileAtomically({
    required SyncRemoteProvider provider,
    required String relativePath,
    required String expectedSha256,
    required File targetFile,
    required String stagingPrefix,
  }) async {
    final stagingDir = await SyncStreamingTransfer.createStagingDir(
      _storage,
      prefix: stagingPrefix,
    );
    try {
      final staged = await SyncStreamingTransfer.downloadVerifiedToStagedFile(
        provider: provider,
        stagingDir: stagingDir,
        relativePath: relativePath,
        expectedSha256: expectedSha256,
        stagedFileName: 'payload.bin',
      );
      await SyncStreamingTransfer.installStagedFileAtomically(
        staged,
        targetFile,
      );
    } finally {
      await SyncStreamingTransfer.deleteStagingDirSafely(
        stagingDir,
        logger: _logger,
        logSource: 'ManifestSyncEngine',
      );
    }
  }

  Future<_ValidatedPagePayload> _downloadAndValidatePagePayload({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry entry,
    Directory? stagingDir,
  }) async {
    Uint8List? inkBytes;
    File? stagedInkFile;
    if (entry.inkSha256 != null) {
      final inkRelPath = PageStorageService.relativeInkPath(
        notebookId,
        entry.id,
      );
      if (stagingDir != null) {
        stagedInkFile =
            await SyncStreamingTransfer.downloadAndValidateInkToStagedFile(
              provider: provider,
              stagingDir: stagingDir,
              relativePath: inkRelPath,
              expectedSha256: entry.inkSha256!,
              stagedFileName: 'page_${entry.id}.ink',
            );
      } else {
        final downloaded = await _downloadRawBytes(
          provider: provider,
          relativePath: inkRelPath,
        );
        await _verifyAndValidateInkInIsolate(
          bytes: downloaded.bytes,
          normalizedPath: downloaded.normalizedPath,
          expectedSha256: entry.inkSha256!,
        );
        inkBytes = downloaded.bytes;
      }
    }

    Uint8List? sidecarBytes;
    PageSidecarData? sidecarData;
    if (entry.sidecarSha256 != null) {
      final downloaded = await _downloadRawBytes(
        provider: provider,
        relativePath: PageStorageService.relativeSidecarPath(
          notebookId,
          entry.id,
        ),
      );
      final validated = await _verifyAndSanitizeSidecarInIsolate(
        rawBytes: downloaded.bytes,
        normalizedPath: downloaded.normalizedPath,
        expectedSha256: entry.sidecarSha256!,
        notebookId: notebookId,
      );
      sidecarData = validated.data;
      sidecarBytes = validated.bytes;
    }

    return _ValidatedPagePayload(
      inkBytes: inkBytes,
      stagedInkFile: stagedInkFile,
      sidecarBytes: sidecarBytes,
      sidecar: sidecarData,
    );
  }

  Future<void> _writePagePayloadAtomically({
    required String notebookId,
    required String pageId,
    required _ValidatedPagePayload payload,
  }) async {
    final inkFile = await _storage.resolveFile(
      PageStorageService.relativeInkPath(notebookId, pageId),
    );
    if (payload.stagedInkFile != null) {
      await SyncStreamingTransfer.installStagedFileAtomically(
        payload.stagedInkFile!,
        inkFile,
      );
    } else if (payload.inkBytes != null) {
      await _storage.writeBytesAtomically(inkFile, payload.inkBytes!);
    } else if (await inkFile.exists()) {
      await _deleteFileWithCompanions(inkFile);
    }

    final sidecarFile = await _storage.resolveFile(
      PageStorageService.relativeSidecarPath(notebookId, pageId),
    );
    if (payload.sidecarBytes != null &&
        payload.sidecar != null &&
        !payload.sidecar!.isEmpty) {
      await _storage.writeBytesAtomically(sidecarFile, payload.sidecarBytes!);
    } else if (await sidecarFile.exists()) {
      await _deleteFileWithCompanions(sidecarFile);
    }
  }

  Future<void> _deleteFileWithCompanions(File target) async {
    for (final candidate in <File>[
      target,
      PageStorageService.backupFileFor(target),
      PageStorageService.tempFileFor(target),
    ]) {
      if (await candidate.exists()) {
        await candidate.delete();
      }
    }
  }

  /// Strips `fallbackAbsPath` on every [ImagePageObject] and confines
  /// `imageRelPath` strictly to `notebooks/<notebookId>/assets/<fileName>`.
  static ({PageSidecarData data, bool modified}) _sanitizeSidecar(
    String notebookId,
    PageSidecarData sidecar,
  ) {
    var modified = false;
    final sanitizedObjects = <PageObject>[];
    for (final obj in sidecar.objects) {
      if (obj is ImagePageObject) {
        final confinedRelPath = _sanitizeImageRelPath(
          notebookId,
          obj.imageRelPath,
        );
        if (obj.fallbackAbsPath != null ||
            confinedRelPath != obj.imageRelPath) {
          modified = true;
          sanitizedObjects.add(
            ImagePageObject(
              id: obj.id,
              x: obj.x,
              y: obj.y,
              width: obj.width,
              height: obj.height,
              zIndex: obj.zIndex,
              isLocked: obj.isLocked,
              rotationRadians: obj.rotationRadians,
              imageRelPath: confinedRelPath,
              fallbackAbsPath: null,
            ),
          );
        } else {
          sanitizedObjects.add(obj);
        }
      } else {
        sanitizedObjects.add(obj);
      }
    }
    if (!modified) {
      return (data: sidecar, modified: false);
    }
    return (
      data: PageSidecarData(
        objects: sanitizedObjects,
        rotationQuarterTurns: sidecar.rotationQuarterTurns,
        isBookmarked: sidecar.isBookmarked,
        outlineTitle: sidecar.outlineTitle,
        isConflictCopy: sidecar.isConflictCopy,
        conflictSourcePageIndex: sidecar.conflictSourcePageIndex,
      ),
      modified: true,
    );
  }

  static String _sanitizeImageRelPath(String notebookId, String rawPath) {
    if (rawPath.trim().isEmpty || rawPath.contains('\u0000')) {
      return '';
    }
    final segments = rawPath
        .split(RegExp(r'[/\\]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return '';
    final fileName = segments.last.trim();
    if (!_isValidSingleId(fileName) || fileName.contains(':')) {
      return '';
    }
    return AppDirectories.normalizeRelativePath(
      PageStorageService.relativeImageAssetPath(notebookId, fileName),
    );
  }

  String _extractSafeAssetFileName(String notebookId, String rawAssetKey) {
    final normalized = AppDirectories.normalizeRelativePath(rawAssetKey);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException('Invalid asset key: "$rawAssetKey"');
    }
    final segments = p.posix.split(normalized);
    if (segments.length == 1 && _isValidSingleId(segments[0])) {
      return segments[0];
    }
    if (segments.length == 2 &&
        segments[0] == 'assets' &&
        _isValidSingleId(segments[1])) {
      return segments[1];
    }
    if (segments.length == 4 &&
        segments[0] == 'notebooks' &&
        segments[1] == notebookId &&
        segments[2] == 'assets' &&
        _isValidSingleId(segments[3])) {
      return segments[3];
    }
    throw FormatException(
      'Asset key escapes notebook assets directory: "$rawAssetKey"',
    );
  }

  static bool _isValidSingleId(String value) {
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('\u0000') ||
        value.toLowerCase().contains('.sqlite')) {
      return false;
    }
    try {
      final normalized = AppDirectories.normalizeRelativePath(value);
      return normalized.isNotEmpty && !normalized.contains('/');
    } on FormatException {
      return false;
    }
  }

  static void _validateSingleId(String value, String label) {
    if (!_isValidSingleId(value)) {
      throw FormatException('Invalid $label: "$value"');
    }
  }
}

final class _SyncCancelledException implements Exception {
  const _SyncCancelledException();
}

final class _ValidatedPagePayload {
  const _ValidatedPagePayload({
    required this.inkBytes,
    required this.sidecarBytes,
    required this.sidecar,
    this.stagedInkFile,
  });

  final Uint8List? inkBytes;
  final File? stagedInkFile;
  final Uint8List? sidecarBytes;
  final PageSidecarData? sidecar;
}

final class _StagedRemotePage {
  const _StagedRemotePage({required this.entry, required this.payload});

  final ManifestPageEntry entry;
  final _ValidatedPagePayload payload;
}

final class _NotebookMergeResult {
  const _NotebookMergeResult({
    required this.canonicalManifest,
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflicts,
    this.committed = true,
  });

  final NotebookManifest canonicalManifest;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflicts;
  final bool committed;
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

bool _shouldIgnoreSyncAssetFile(String fileName) {
  final lower = fileName.toLowerCase();
  return fileName.isEmpty ||
      fileName.startsWith('.syncthing.') ||
      lower.endsWith('.tmp') ||
      lower.endsWith('.bak') ||
      lower.contains('.corrupt.') ||
      lower.contains('.sqlite');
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
        if (_shouldIgnoreSyncAssetFile(name)) continue;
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

void _verifyAndValidateInkSync({
  required Uint8List bytes,
  required String normalizedPath,
  required String expectedSha256,
}) {
  final actualSha256 = computeSha256Hex(bytes);
  if (actualSha256 != expectedSha256.toLowerCase()) {
    throw FormatException(
      'SHA-256 mismatch for "$normalizedPath" '
      '(expected $expectedSha256, got $actualSha256).',
    );
  }
  // Validate bounded ZLib + INK1 binary integrity before trusting payload.
  InkBinaryCodec.decodeZlib(bytes);
}

({PageSidecarData data, Uint8List bytes}) _verifyAndSanitizeSidecarSync({
  required Uint8List rawBytes,
  required String normalizedPath,
  required String expectedSha256,
  required String notebookId,
}) {
  final actualSha256 = computeSha256Hex(rawBytes);
  if (actualSha256 != expectedSha256.toLowerCase()) {
    throw FormatException(
      'SHA-256 mismatch for "$normalizedPath" '
      '(expected $expectedSha256, got $actualSha256).',
    );
  }
  final parsed = PageSidecarData.decodeJson(utf8.decode(rawBytes));
  final sanitized = ManifestSyncEngine._sanitizeSidecar(notebookId, parsed);
  final bytes = sanitized.modified
      ? Uint8List.fromList(utf8.encode(sanitized.data.encodeJson()))
      : rawBytes;
  return (data: sanitized.data, bytes: bytes);
}
