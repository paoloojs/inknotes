import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../editor/domain/page_objects.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/notebook.dart';
import '../../library/domain/page_record.dart';
import '../domain/notebook_manifest.dart';
import '../domain/notebook_tombstone.dart';
import '../domain/sync_remote_provider.dart';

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
}

/// Non-fatal diagnostic warning emitted in [SyncReport.warnings].
final class SyncWarning {
  const SyncWarning({
    required this.kind,
    required this.notebookId,
    required this.message,
    this.skewDuration,
    this.pageId,
    this.detailPath,
  });

  final SyncWarningKind kind;
  final String notebookId;
  final String message;
  final Duration? skewDuration;
  final String? pageId;
  final String? detailPath;
}

/// Describes a non-destructive conflict page copy created during a 3-way merge.
final class SyncConflictRecord {
  const SyncConflictRecord({
    required this.notebookId,
    required this.notebookTitle,
    required this.originalPageId,
    required this.conflictPageId,
    required this.conflictPageTitle,
  });

  final String notebookId;
  final String notebookTitle;
  final String originalPageId;
  final String conflictPageId;
  final String conflictPageTitle;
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
}

/// Result of loading `<root>/sync_state.json` via [SyncStateStore.loadWithReport].
final class SyncStateLoadResult {
  const SyncStateLoadResult({
    required this.manifests,
    this.wasCorrupted = false,
    this.quarantinedFilePath,
    this.corruptionReason,
    this.skippedEntriesCount = 0,
  });

  final Map<String, NotebookManifest> manifests;
  final bool wasCorrupted;
  final String? quarantinedFilePath;
  final String? corruptionReason;
  final int skippedEntriesCount;
}

/// Persists the last-synced base [NotebookManifest] snapshot per notebook in
/// `<root>/sync_state.json` to power deterministic 3-way page merges.
final class SyncStateStore {
  SyncStateStore({
    required this._storage,
    LocalLogService? logger,
    DateTime Function()? clock,
  }) : _logger = logger ?? LocalLogService.instance,
       _clock = clock ?? DateTime.now;

  final PageStorageService _storage;
  final LocalLogService _logger;
  final DateTime Function() _clock;

  Future<Map<String, NotebookManifest>> load() async {
    final result = await loadWithReport();
    return result.manifests;
  }

  /// Loads `sync_state.json`, logging and quarantining corrupt files as
  /// `sync_state.json.corrupt.<timestamp>` instead of silently swallowing
  /// parse/schema errors.
  Future<SyncStateLoadResult> loadWithReport() async {
    final file = await _storage.directories.syncStateFile();
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) {
      return SyncStateLoadResult(manifests: <String, NotebookManifest>{});
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        throw const FormatException('sync_state.json is empty.');
      }
      final parsed = await _parseSyncStateInIsolate(raw);
      if (parsed.skippedEntries.isNotEmpty) {
        final reason =
            'Skipped ${parsed.skippedEntries.length} corrupt notebook '
            'entr(ies) in sync_state.json: '
            '${parsed.skippedEntries.join('; ')}';
        final quarantinedPath = await _quarantineCorruptFile(file);
        _logger.log(
          '$reason (quarantined original as '
          '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}).',
          level: LogLevel.warn,
          source: 'SyncStateStore',
        );
        return SyncStateLoadResult(
          manifests: parsed.manifests,
          wasCorrupted: true,
          quarantinedFilePath: quarantinedPath,
          corruptionReason: reason,
          skippedEntriesCount: parsed.skippedEntries.length,
        );
      }
      return SyncStateLoadResult(manifests: parsed.manifests);
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: 'SyncStateStore');
      final quarantinedPath = await _quarantineCorruptFile(file);
      _logger.log(
        'Corrupt sync_state.json quarantined as '
        '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}; '
        'restarting sync from an empty baseline without deleting data.',
        level: LogLevel.warn,
        source: 'SyncStateStore',
      );
      return SyncStateLoadResult(
        manifests: <String, NotebookManifest>{},
        wasCorrupted: true,
        quarantinedFilePath: quarantinedPath,
        corruptionReason: e.toString(),
      );
    }
  }

  Future<String?> _quarantineCorruptFile(File file) async {
    if (!await file.exists()) return null;
    final stamp = _formatQuarantineStamp(_clock().toUtc());
    var candidatePath = '${file.path}.corrupt.$stamp';
    var counter = 1;
    while (await File(candidatePath).exists()) {
      candidatePath = '${file.path}.corrupt.$stamp.$counter';
      counter++;
    }
    final quarantineFile = File(candidatePath);
    try {
      await file.rename(quarantineFile.path);
      return quarantineFile.path;
    } on FileSystemException catch (renameErr, renameSt) {
      _logger.recordError(
        renameErr,
        renameSt,
        context: 'SyncStateStore.quarantine.rename',
      );
      try {
        await file.copy(quarantineFile.path);
        try {
          await file.delete();
        } on FileSystemException catch (delErr, delSt) {
          _logger.recordError(
            delErr,
            delSt,
            context: 'SyncStateStore.quarantine.delete',
          );
        }
        return quarantineFile.path;
      } on Object catch (copyErr, copySt) {
        _logger.recordError(
          copyErr,
          copySt,
          context: 'SyncStateStore.quarantine.copy',
        );
        return null;
      }
    }
  }

  static String _formatQuarantineStamp(DateTime utc) {
    String pad(int value, int width) => value.toString().padLeft(width, '0');
    return '${pad(utc.year, 4)}${pad(utc.month, 2)}${pad(utc.day, 2)}'
        'T${pad(utc.hour, 2)}${pad(utc.minute, 2)}${pad(utc.second, 2)}'
        '${pad(utc.millisecond, 3)}Z';
  }

  Future<void> save(Map<String, NotebookManifest> manifests) async {
    final file = await _storage.directories.syncStateFile();
    final snapshot = Map<String, NotebookManifest>.unmodifiable(manifests);
    final payload = await _encodeSyncStateInIsolate(snapshot);
    await _storage.writeStringAtomically(file, payload);
  }

  static Future<
    ({Map<String, NotebookManifest> manifests, List<String> skippedEntries})
  >
  _parseSyncStateInIsolate(String raw) =>
      Isolate.run(() => _parseSyncStateJson(raw));

  static Future<String> _encodeSyncStateInIsolate(
    Map<String, NotebookManifest> manifests,
  ) => Isolate.run(() => _encodeSyncStateJson(manifests));
}

/// Lightweight JSON lease stored at [remotePath] to serialize concurrent sync
/// passes across devices with automatic stale-lock expiry ([defaultTtl]).
final class SyncRemoteLock {
  static const int currentSchemaVersion = 1;
  static const String remotePath = 'sync.lock.json';
  static const Duration defaultTtl = Duration(minutes: 5);

  const SyncRemoteLock({
    this.schemaVersion = currentSchemaVersion,
    required this.lockId,
    required this.ownerDeviceId,
    required this.acquiredAtUtcMs,
    required this.expiresAtUtcMs,
  });

  final int schemaVersion;
  final String lockId;
  final String ownerDeviceId;
  final int acquiredAtUtcMs;
  final int expiresAtUtcMs;

  DateTime get acquiredAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(acquiredAtUtcMs, isUtc: true);

  DateTime get expiresAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(expiresAtUtcMs, isUtc: true);

  bool isExpiredAt(DateTime nowUtc) =>
      nowUtc.toUtc().millisecondsSinceEpoch >= expiresAtUtcMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'lockId': lockId,
    'ownerDeviceId': ownerDeviceId,
    'acquiredAtUtcMs': acquiredAtUtcMs,
    'acquiredAt': acquiredAtUtc.toIso8601String(),
    'expiresAtUtcMs': expiresAtUtcMs,
    'expiresAt': expiresAtUtc.toIso8601String(),
  };

  String encodeJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  static SyncRemoteLock? tryDecodeBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) return null;
      final lockId = decoded['lockId'];
      final ownerDeviceId = decoded['ownerDeviceId'];
      final acquiredRaw = decoded['acquiredAtUtcMs'];
      final expiresRaw = decoded['expiresAtUtcMs'];
      if (lockId is! String || lockId.trim().isEmpty) return null;
      if (ownerDeviceId is! String || ownerDeviceId.trim().isEmpty) return null;
      if (acquiredRaw is! num || !acquiredRaw.isFinite) return null;
      if (expiresRaw is! num || !expiresRaw.isFinite) return null;
      final acquiredMs = acquiredRaw.toInt();
      final expiresMs = expiresRaw.toInt();
      if (acquiredMs < 0 || expiresMs < 0) return null;
      final schemaRaw = (decoded['schemaVersion'] as num?)?.toInt();
      return SyncRemoteLock(
        schemaVersion: (schemaRaw != null && schemaRaw > 0)
            ? schemaRaw
            : currentSchemaVersion,
        lockId: lockId.trim(),
        ownerDeviceId: ownerDeviceId.trim(),
        acquiredAtUtcMs: acquiredMs,
        expiresAtUtcMs: expiresMs,
      );
    } on Object {
      return null;
    }
  }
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
  }

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;
  late final SyncStateStore _stateStore;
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
      emitProgress(SyncPhase.preparing);
      _throwIfCancelled(cancellationToken);

      // 1. Load last-synced base snapshots, local deletion tombstones, and
      //    stable local node ID for deterministic HLC stamps.
      final stateLoad = await _stateStore.loadWithReport();
      if (stateLoad.wasCorrupted) {
        final quarantineLabel = stateLoad.quarantinedFilePath != null
            ? p.basename(stateLoad.quarantinedFilePath!)
            : 'sync_state.json';
        final msg =
            'Corrupt sync_state.json detected '
            '(${stateLoad.corruptionReason ?? 'invalid format'}); '
            'quarantined as "$quarantineLabel" and restarted safely from '
            'a clean baseline without losing local or remote data.';
        warnings.add(
          SyncWarning(
            kind: SyncWarningKind.corruptSyncState,
            notebookId: '',
            message: msg,
            detailPath: stateLoad.quarantinedFilePath,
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
        final lockAttempt = await _acquireRemoteLock(
          provider: provider,
          localNodeId: localNodeId,
          nowUtc: _clock().toUtc(),
          warnings: warnings,
        );
        if (!lockAttempt.acquired) {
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
          final stamped = _stampLocalManifest(
            rawManifest,
            base: baseManifests[nb.id],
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
      final remoteTombstones = <String, NotebookTombstone>{};
      final remoteFilesByNotebook = <String, List<String>>{};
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
            final bytes = await provider.downloadFile(normalized);
            if (bytes == null) continue;
            final parsed = await _decodeRemoteManifestInIsolate(bytes);
            if (parsed.notebookId != notebookId) {
              throw FormatException(
                'Manifest notebookId "${parsed.notebookId}" does not match '
                'directory "$notebookId".',
              );
            }
            remoteManifests[notebookId] = parsed;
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

        try {
          // Protect active local notebook from a future-skewed remote
          // tombstone (do NOT trash local notebook or poison tombstone store).
          if (remoteTombstoneSkewed && localTombstone == null) {
            if (remote == null) {
              // Preserve local notebook untouched and skip tombstone deletion.
              processedNotebooks++;
              emitProgress(SyncPhase.syncingNotebooks);
              continue;
            }
          }

          final effectiveTombstone = _newerTombstone(
            localTombstone,
            remoteTombstoneSkewed ? null : remoteTombstone,
          );

          if (effectiveTombstone != null) {
            final localIsNewerThanDeletion =
                local != null &&
                NotebookManifest.compareManifestToTombstone(
                      local,
                      effectiveTombstone,
                    ) >
                    0;
            // A future-skewed remote manifest cannot override a valid local
            // tombstone.
            final remoteIsNewerThanDeletion =
                remote != null &&
                !remoteManifestSkewed &&
                NotebookManifest.compareManifestToTombstone(
                      remote,
                      effectiveTombstone,
                    ) >
                    0;

            if (localIsNewerThanDeletion || remoteIsNewerThanDeletion) {
              // Newer modification wins over tombstone -> clear tombstone on
              // both sides and fall through to standard upload/download/merge.
              await _repository.tombstoneStore.removeTombstone(notebookId);
              if (remoteTombstone != null) {
                await provider.deleteFile(
                  NotebookTombstone.remotePathFor(notebookId),
                );
              }
            } else {
              // Tombstone wins.
              final remotePaths =
                  remoteFilesByNotebook[notebookId] ?? const <String>[];

              // Conservative pruning: only prune tombstones strictly older than
              // `_tombstoneRetention` (default 90 days) AFTER all active local
              // copies and remote notebook files have already been removed.
              if (local == null &&
                  remote == null &&
                  remotePaths.isEmpty &&
                  !remoteTombstoneSkewed &&
                  effectiveTombstone.isExpiredAt(
                    nowUtc,
                    retention: _tombstoneRetention,
                  )) {
                if (remoteTombstone != null) {
                  await provider.deleteFile(
                    NotebookTombstone.remotePathFor(notebookId),
                  );
                }
                await _repository.tombstoneStore.removeTombstone(notebookId);
                nextBaseState.remove(notebookId);
                _logger.log(
                  'Conservatively pruned expired tombstone for notebook '
                  '"$notebookId" (deleted at '
                  '${effectiveTombstone.deletedAtUtc.toIso8601String()}).',
                  level: LogLevel.info,
                  source: 'ManifestSyncEngine',
                );
                processedNotebooks++;
                emitProgress(SyncPhase.syncingNotebooks);
                continue;
              }

              // Safe tombstone ordering: ALWAYS persist/upload the tombstone
              // BEFORE deleting any remote notebook files so an interruption
              // mid-delete can never leave an unmarked empty remote that
              // resurrects the notebook on another device.
              if (remoteTombstone == null ||
                  (!remoteTombstoneSkewed &&
                      NotebookTombstone.compareOrder(
                            effectiveTombstone,
                            remoteTombstone,
                          ) >
                          0)) {
                _throwIfCancelled(cancellationToken);
                await provider.uploadFile(
                  NotebookTombstone.remotePathFor(notebookId),
                  Uint8List.fromList(
                    utf8.encode(effectiveTombstone.encodeJson()),
                  ),
                );
              }

              await _repository.tombstoneStore.upsertTombstone(
                effectiveTombstone,
              );

              var propagatedDeletion = false;
              if (remotePaths.isNotEmpty) {
                for (final path in remotePaths) {
                  _throwIfCancelled(cancellationToken);
                  await provider.deleteFile(path);
                }
                propagatedDeletion = true;
              } else if (remote != null) {
                _throwIfCancelled(cancellationToken);
                await provider.deleteFile(
                  PageStorageService.relativeManifestPath(notebookId),
                );
                propagatedDeletion = true;
              }

              if (local != null) {
                final movedToTrash = await _repository.softDeleteNotebook(
                  notebookId,
                );
                if (movedToTrash) {
                  propagatedDeletion = true;
                }
              }

              nextBaseState.remove(notebookId);

              if (propagatedDeletion) {
                deletedNotebooks++;
              }
              processedNotebooks++;
              emitProgress(SyncPhase.syncingNotebooks);
              continue;
            }
          }

          void onPageProcessed() {
            processedPages++;
            emitProgress(SyncPhase.syncingNotebooks);
          }

          if (local != null && remote == null) {
            // Case A: Local-only notebook -> upload everything to remote.
            final pagesUp = await _uploadWholeNotebook(
              provider: provider,
              local: local,
              cancellationToken: cancellationToken,
              onPageProcessed: onPageProcessed,
            );
            uploadedNotebooks++;
            uploadedPages += pagesUp;
            nextBaseState[notebookId] = local;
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
            uploadedPages += mergeResult.uploadedPages;
            downloadedPages += mergeResult.downloadedPages;
            conflictsCreated.addAll(mergeResult.conflicts);
            nextBaseState[notebookId] = mergeResult.canonicalManifest;
          }
        } on _SyncCancelledException {
          rethrow;
        } on Object catch (e) {
          errors.add('Sync failed for notebook $notebookId: $e');
        }

        processedNotebooks++;
        emitProgress(SyncPhase.syncingNotebooks);
      }

      // 5. Persist updated base snapshot atomically.
      emitProgress(SyncPhase.finalizing);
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
      if (acquiredLock != null) {
        await _releaseRemoteLock(provider: provider, lock: acquiredLock);
      }
    }
  }

  Future<({bool acquired, SyncRemoteLock? lock})> _acquireRemoteLock({
    required SyncRemoteProvider provider,
    required String localNodeId,
    required DateTime nowUtc,
    required List<SyncWarning> warnings,
  }) async {
    final conditional = provider is ConditionalSyncRemoteProvider
        ? provider
        : null;
    Uint8List? existingBytes;
    String? existingEtag;

    if (conditional != null) {
      final obj = await conditional.downloadFileWithEtag(
        SyncRemoteLock.remotePath,
      );
      existingBytes = obj?.bytes;
      existingEtag = obj?.etag;
    } else {
      existingBytes = await provider.downloadFile(SyncRemoteLock.remotePath);
    }

    var replacingExisting = false;
    if (existingBytes != null) {
      final existingLock = SyncRemoteLock.tryDecodeBytes(existingBytes);
      if (existingLock != null) {
        if (!existingLock.isExpiredAt(nowUtc)) {
          final msg =
              'Remote sync lock is currently held by device '
              '"${existingLock.ownerDeviceId}" until '
              '${existingLock.expiresAtUtc.toIso8601String()}; '
              'skipping sync pass to avoid concurrent corruption.';
          warnings.add(
            SyncWarning(
              kind: SyncWarningKind.remoteLockActive,
              notebookId: '',
              message: msg,
              detailPath: SyncRemoteLock.remotePath,
            ),
          );
          _logger.log(msg, level: LogLevel.warn, source: 'ManifestSyncEngine');
          return (acquired: false, lock: null);
        }
        replacingExisting = true;
        _logger.log(
          'Taking over expired remote sync lock held by '
          '"${existingLock.ownerDeviceId}" (expired at '
          '${existingLock.expiresAtUtc.toIso8601String()}).',
          level: LogLevel.warn,
          source: 'ManifestSyncEngine',
        );
      } else {
        replacingExisting = true;
        _logger.log(
          'Replacing malformed remote sync lock at '
          '"${SyncRemoteLock.remotePath}".',
          level: LogLevel.warn,
          source: 'ManifestSyncEngine',
        );
      }
    }

    final nowMs = nowUtc.millisecondsSinceEpoch;
    final newLock = SyncRemoteLock(
      lockId: _uuid.v4(),
      ownerDeviceId: localNodeId,
      acquiredAtUtcMs: nowMs,
      expiresAtUtcMs: nowMs + _remoteLockTtl.inMilliseconds,
    );
    final lockBytes = Uint8List.fromList(utf8.encode(newLock.encodeJson()));

    if (conditional != null) {
      final bool won;
      if (replacingExisting && existingEtag != null) {
        won = await conditional.uploadFileIfMatch(
          SyncRemoteLock.remotePath,
          lockBytes,
          ifMatchEtag: existingEtag,
        );
      } else if (!replacingExisting) {
        won = await conditional.uploadFileIfMatch(
          SyncRemoteLock.remotePath,
          lockBytes,
          ifNoneMatch: true,
        );
      } else {
        await provider.uploadFile(SyncRemoteLock.remotePath, lockBytes);
        won = true;
      }
      if (!won) {
        final msg =
            'Another device acquired the remote sync lock concurrently; '
            'skipping sync pass safely.';
        warnings.add(
          SyncWarning(
            kind: SyncWarningKind.remoteLockActive,
            notebookId: '',
            message: msg,
            detailPath: SyncRemoteLock.remotePath,
          ),
        );
        _logger.log(msg, level: LogLevel.warn, source: 'ManifestSyncEngine');
        return (acquired: false, lock: null);
      }
      return (acquired: true, lock: newLock);
    }

    await provider.uploadFile(SyncRemoteLock.remotePath, lockBytes);
    final verifyBytes = await provider.downloadFile(SyncRemoteLock.remotePath);
    if (verifyBytes != null) {
      final observed = SyncRemoteLock.tryDecodeBytes(verifyBytes);
      if (observed != null && observed.lockId != newLock.lockId) {
        final msg =
            'Remote sync lock was acquired concurrently by device '
            '"${observed.ownerDeviceId}"; skipping sync pass safely.';
        warnings.add(
          SyncWarning(
            kind: SyncWarningKind.remoteLockActive,
            notebookId: '',
            message: msg,
            detailPath: SyncRemoteLock.remotePath,
          ),
        );
        _logger.log(msg, level: LogLevel.warn, source: 'ManifestSyncEngine');
        return (acquired: false, lock: null);
      }
    }

    return (acquired: true, lock: newLock);
  }

  Future<void> _releaseRemoteLock({
    required SyncRemoteProvider provider,
    required SyncRemoteLock lock,
  }) async {
    try {
      final currentBytes = await provider.downloadFile(
        SyncRemoteLock.remotePath,
      );
      if (currentBytes == null) return;
      final currentLock = SyncRemoteLock.tryDecodeBytes(currentBytes);
      if (currentLock != null && currentLock.lockId != lock.lockId) {
        // Another device already took over after expiry; never delete its lock.
        return;
      }
      await provider.deleteFile(SyncRemoteLock.remotePath);
    } on Object catch (e, st) {
      _logger.recordError(
        e,
        st,
        context: 'ManifestSyncEngine.releaseRemoteLock',
      );
    }
  }

  static NotebookTombstone? _newerTombstone(
    NotebookTombstone? a,
    NotebookTombstone? b,
  ) {
    if (a == null) return b;
    if (b == null) return a;
    return NotebookTombstone.compareOrder(a, b) >= 0 ? a : b;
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

  static NotebookManifest _stampLocalManifest(
    NotebookManifest raw, {
    required NotebookManifest? base,
    required String nodeId,
  }) {
    final latestMs = raw.latestTimestampUtcMs;
    if (base != null &&
        !_hasManifestContentChanged(raw, base) &&
        latestMs <= base.maxPhysicalUtcMs) {
      return raw.copyWith(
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
    return raw.copyWith(hlc: nextHlc, revision: (base?.revision ?? 0) + 1);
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

  Future<int> _uploadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest local,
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
    await provider.uploadFile(
      PageStorageService.relativeManifestPath(notebookId),
      Uint8List.fromList(utf8.encode(local.encodeJson())),
    );
    return pagesUploaded;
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

    // Stage and validate all remote binaries in memory first so a bad hash,
    // corrupt `.ink`, or cancellation never leaves partial local files or
    // half-written SQLite rows.
    Uint8List? pdfBytes;
    if (remote.sourcePdfSha256 != null) {
      _throwIfCancelled(cancellationToken);
      pdfBytes = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
        expectedSha256: remote.sourcePdfSha256!,
      );
    }

    final stagedAssets = <String, Uint8List>{};
    for (final entry in remote.assetHashes.entries) {
      _throwIfCancelled(cancellationToken);
      final assetName = _extractSafeAssetFileName(notebookId, entry.key);
      final assetRelPath = PageStorageService.relativeImageAssetPath(
        notebookId,
        assetName,
      );
      stagedAssets[assetName] = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: assetRelPath,
        expectedSha256: entry.value,
      );
    }

    final sortedPages = List<ManifestPageEntry>.from(remote.pages)
      ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));

    final stagedPages = <_StagedRemotePage>[];
    for (final page in sortedPages) {
      _throwIfCancelled(cancellationToken);
      _validateSingleId(page.id, 'pageId');
      final payload = await _downloadAndValidatePagePayload(
        provider: provider,
        notebookId: notebookId,
        entry: page,
      );
      stagedPages.add(_StagedRemotePage(entry: page, payload: payload));
      onPageProcessed?.call();
    }

    // Final cancellation gate before committing atomically to disk & SQLite.
    _throwIfCancelled(cancellationToken);

    // All payloads verified -> commit atomically to filesystem & local SQLite.
    await _storage.directories.notebookDir(notebookId);
    if (pdfBytes != null) {
      final pdfFile = await _storage.resolveFile(
        PageStorageService.relativeSourcePdfPath(notebookId),
      );
      await _storage.writeBytesAtomically(pdfFile, pdfBytes);
    }

    if (stagedAssets.isNotEmpty) {
      await _storage.directories.notebookAssetsDir(notebookId);
      for (final asset in stagedAssets.entries) {
        final assetFile = await _storage.resolveFile(
          PageStorageService.relativeImageAssetPath(notebookId, asset.key),
        );
        await _storage.writeBytesAtomically(assetFile, asset.value);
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
      sourcePdfRelPath: pdfBytes != null
          ? PageStorageService.relativeSourcePdfPath(notebookId)
          : null,
      isFavorite: remote.isFavorite,
      isPinned: remote.isPinned,
      createdAt: safeCreatedAt,
      updatedAt: safeUpdatedAt,
    );
    await _repository.upsertNotebookRecord(notebook);

    final conflictIds = <String>{};
    for (var i = 0; i < stagedPages.length; i++) {
      final entry = stagedPages[i].entry;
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

    final builtLocal = await _buildLocalManifestInIsolate(notebook);
    final localToWrite = builtLocal.copyWith(
      hlc: effectiveHlc,
      revision: remote.revision ?? 1,
      pages: conflictIds.isEmpty
          ? null
          : <ManifestPageEntry>[
              for (final pEntry in builtLocal.pages)
                conflictIds.contains(pEntry.id)
                    ? pEntry.copyWith(isConflictCopy: true)
                    : pEntry,
            ],
    );
    await localToWrite.writeAtomicallyToLocal(_storage);

    final baseManifest = remoteClockSkewed ? localToWrite : remote;
    return (downloadedPages: stagedPages.length, baseManifest: baseManifest);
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
      final pdfBytes = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
        expectedSha256: remote.sourcePdfSha256!,
      );
      await _storage.directories.notebookDir(notebookId);
      final pdfFile = await _storage.resolveFile(
        PageStorageService.relativeSourcePdfPath(notebookId),
      );
      await _storage.writeBytesAtomically(pdfFile, pdfBytes);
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
        final bytes = await _downloadVerifiedBytes(
          provider: provider,
          relativePath: assetRelPath,
          expectedSha256: entry.value,
        );
        await _storage.directories.notebookAssetsDir(notebookId);
        final assetFile = await _storage.resolveFile(assetRelPath);
        await _storage.writeBytesAtomically(assetFile, bytes);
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

    // 4. Deterministic 3-way merge per page (content + pageIndex order).
    int comparePageEntries(ManifestPageEntry a, ManifestPageEntry b) {
      final idxCmp = a.pageIndex.compareTo(b.pageIndex);
      return idxCmp != 0 ? idxCmp : a.id.compareTo(b.id);
    }

    final baseSorted = base == null
        ? const <ManifestPageEntry>[]
        : (List<ManifestPageEntry>.from(base.pages)..sort(comparePageEntries));
    final localSorted = List<ManifestPageEntry>.from(local.pages)
      ..sort(comparePageEntries);
    final remoteSorted = List<ManifestPageEntry>.from(remote.pages)
      ..sort(comparePageEntries);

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

    // Reconcile page ordering across common surviving pages via 3-way diff on
    // `pageIndex` (falling back to deterministic HLC/revision ordering when
    // both sides reordered concurrently).
    final commonPageIds = <String>{
      for (final id in localPages.keys)
        if (remotePages.containsKey(id)) id,
    };
    final baseCommonOrder = <String>[
      for (final entry in baseSorted)
        if (commonPageIds.contains(entry.id)) entry.id,
    ];
    final localCommonOrder = <String>[
      for (final entry in localSorted)
        if (commonPageIds.contains(entry.id)) entry.id,
    ];
    final remoteCommonOrder = <String>[
      for (final entry in remoteSorted)
        if (commonPageIds.contains(entry.id)) entry.id,
    ];

    var useRemoteCommonOrder = false;
    if (!_stringListEquals(localCommonOrder, remoteCommonOrder) &&
        !remoteClockSkewed) {
      if (base != null && baseCommonOrder.length == commonPageIds.length) {
        final localOrderChanged = !_stringListEquals(
          localCommonOrder,
          baseCommonOrder,
        );
        final remoteOrderChanged = !_stringListEquals(
          remoteCommonOrder,
          baseCommonOrder,
        );
        if (!localOrderChanged && remoteOrderChanged) {
          useRemoteCommonOrder = true;
        } else if (localOrderChanged && remoteOrderChanged) {
          useRemoteCommonOrder =
              NotebookManifest.compareOrder(remote, local) > 0;
        }
      } else {
        useRemoteCommonOrder = NotebookManifest.compareOrder(remote, local) > 0;
      }
    }

    final orderedPageIds = <String>[];
    var localPageOrderMutated = false;
    if (useRemoteCommonOrder) {
      orderedPageIds.addAll(remoteCommonOrder);
      for (final entry in localSorted) {
        if (!commonPageIds.contains(entry.id)) {
          final insertAt = entry.pageIndex.clamp(0, orderedPageIds.length);
          orderedPageIds.insert(insertAt, entry.id);
        }
      }
      localPageOrderMutated = true;
    } else {
      for (final entry in localSorted) {
        orderedPageIds.add(entry.id);
      }
    }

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

    Future<void> reindexPagesDensely() async {
      final currentActive = await _repository.getActivePages(notebookId);
      final activeIds = <String>{for (final pg in currentActive) pg.id};
      final denseOrder = <String>[
        for (final id in orderedPageIds)
          if (activeIds.contains(id)) id,
        for (final pg in currentActive)
          if (!orderedPageIds.contains(pg.id)) pg.id,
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
            // local Trash if its remote `.ink` file still exists on the server.
            final remoteInkPath = PageStorageService.relativeInkPath(
              notebookId,
              pageId,
            );
            final remoteInkBytes = await provider.downloadFile(remoteInkPath);
            final remoteInkStillExists =
                remoteFilePaths.contains(remoteInkPath) ||
                remoteInkBytes != null;
            if (remoteInkStillExists) {
              final msg =
                  'Safety guard preserved local page "$pageId" in notebook '
                  '"$notebookId": remote ink file "$remoteInkPath" still '
                  'exists on the server despite being absent from the remote '
                  'manifest.';
              warnings.add(
                SyncWarning(
                  kind: SyncWarningKind.remotePageStillExists,
                  notebookId: notebookId,
                  pageId: pageId,
                  detailPath: remoteInkPath,
                  message: msg,
                ),
              );
              _logger.log(
                msg,
                level: LogLevel.warn,
                source: 'ManifestSyncEngine',
              );
              // Ensure companion sidecar is present on remote if local has one
              // so the preserved page remains readable from the healed manifest.
              if (l.sidecarSha256 != null) {
                final remoteSidecarPath =
                    PageStorageService.relativeSidecarPath(notebookId, pageId);
                if (!remoteFilePaths.contains(remoteSidecarPath) &&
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
              orderedPageIds.remove(pageId);
              localPageOrderMutated = true;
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
            final insertIndex = r.pageIndex.clamp(0, orderedPageIds.length);
            orderedPageIds.insert(insertIndex, pageId);
            localPageOrderMutated = true;
            await _repository.upsertPageRecord(
              PageRecord(
                id: pageId,
                notebookId: notebookId,
                pageIndex: insertIndex,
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
            // Deleted locally and unchanged remotely -> defer remote file
            // deletion until AFTER the updated canonical manifest is uploaded.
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
            // Identical page content -> nothing to transfer (pageIndex order
            // is handled by `orderedPageIds` + `reindexPagesDensely`).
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
            final targetIndex = orderedPageIds.indexOf(pageId);
            await _repository.upsertPageRecord(
              PageRecord(
                id: pageId,
                notebookId: notebookId,
                pageIndex: targetIndex >= 0
                    ? targetIndex
                    : (existingRecord?.pageIndex ?? r.pageIndex),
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
            final existingOutlineTitle = remoteSidecar.outlineTitle;
            final conflictTitle =
                (existingOutlineTitle != null &&
                    existingOutlineTitle.startsWith('[Conflict]'))
                ? existingOutlineTitle
                : '[Conflict] ${existingOutlineTitle ?? 'Page ${r.pageIndex + 1}'}';

            final conflictSidecar = PageSidecarData(
              objects: remoteSidecar.objects,
              rotationQuarterTurns: remoteSidecar.rotationQuarterTurns,
              isBookmarked: remoteSidecar.isBookmarked,
              outlineTitle: conflictTitle,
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

            final localPos = orderedPageIds.indexOf(pageId);
            final insertPos = localPos >= 0
                ? localPos + 1
                : orderedPageIds.length;
            orderedPageIds.insert(insertPos, conflictPageId);
            conflictPageIds.add(conflictPageId);
            localPageOrderMutated = true;

            await _repository.upsertPageRecord(
              PageRecord(
                id: conflictPageId,
                notebookId: notebookId,
                pageIndex: insertPos,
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
                conflictPageTitle: conflictTitle,
              ),
            );
          }
        }

        onPageProcessed?.call();
      }
    } on _SyncCancelledException {
      if (localPageOrderMutated) {
        await reindexPagesDensely();
      }
      rethrow;
    }

    // 5. Re-index active pages densely (0..N-1).
    await reindexPagesDensely();

    // 6. Rebuild canonical manifest with deterministic HLC & revision, persist
    //    locally, and upload to remote.
    final refreshedNotebook =
        await _repository.getNotebook(notebookId) ?? updatedNotebook;
    final rebuilt = await _buildLocalManifestInIsolate(refreshedNotebook);

    final mergedChanged =
        notebookRecordChanged ||
        localPageOrderMutated ||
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

    final canonicalManifest = rebuilt.copyWith(
      hlc: mergedHlc,
      revision: mergedRevision,
      pages: conflictPageIds.isEmpty
          ? null
          : <ManifestPageEntry>[
              for (final entry in rebuilt.pages)
                conflictPageIds.contains(entry.id)
                    ? entry.copyWith(isConflictCopy: true)
                    : entry,
            ],
    );

    await canonicalManifest.writeAtomicallyToLocal(_storage);
    await provider.uploadFile(
      PageStorageService.relativeManifestPath(notebookId),
      Uint8List.fromList(utf8.encode(canonicalManifest.encodeJson())),
    );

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
    );
  }

  static bool _stringListEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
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
  }) async {
    final file = await _storage.resolveFile(relativePath);
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    await provider.uploadFile(relativePath, bytes);
  }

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

  static Future<String> _computeSha256HexInIsolate(Uint8List bytes) =>
      Isolate.run(() => computeSha256Hex(bytes));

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

  Future<Uint8List> _downloadVerifiedBytes({
    required SyncRemoteProvider provider,
    required String relativePath,
    required String expectedSha256,
  }) async {
    final downloaded = await _downloadRawBytes(
      provider: provider,
      relativePath: relativePath,
    );
    final actualSha256 = await _computeSha256HexInIsolate(downloaded.bytes);
    if (actualSha256 != expectedSha256.toLowerCase()) {
      throw FormatException(
        'SHA-256 mismatch for "${downloaded.normalizedPath}" '
        '(expected $expectedSha256, got $actualSha256).',
      );
    }
    return downloaded.bytes;
  }

  Future<_ValidatedPagePayload> _downloadAndValidatePagePayload({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry entry,
  }) async {
    Uint8List? inkBytes;
    if (entry.inkSha256 != null) {
      final downloaded = await _downloadRawBytes(
        provider: provider,
        relativePath: PageStorageService.relativeInkPath(notebookId, entry.id),
      );
      await _verifyAndValidateInkInIsolate(
        bytes: downloaded.bytes,
        normalizedPath: downloaded.normalizedPath,
        expectedSha256: entry.inkSha256!,
      );
      inkBytes = downloaded.bytes;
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
    if (payload.inkBytes != null) {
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
  });

  final Uint8List? inkBytes;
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
  });

  final NotebookManifest canonicalManifest;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflicts;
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

({Map<String, NotebookManifest> manifests, List<String> skippedEntries})
_parseSyncStateJson(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('sync_state.json root must be a JSON object.');
  }
  final rawSchema = decoded['schemaVersion'];
  if (rawSchema != null &&
      (rawSchema is! num || !rawSchema.isFinite || rawSchema.toInt() <= 0)) {
    throw const FormatException(
      'sync_state.json has invalid "schemaVersion" field.',
    );
  }
  final rawNotebooks = decoded['notebooks'];
  if (rawNotebooks is! Map<String, Object?>) {
    throw const FormatException(
      'sync_state.json missing valid "notebooks" map.',
    );
  }
  final result = <String, NotebookManifest>{};
  final skipped = <String>[];
  for (final entry in rawNotebooks.entries) {
    final value = entry.value;
    if (value is! Map<String, Object?>) {
      skipped.add('${entry.key}: expected JSON object');
      continue;
    }
    try {
      final manifest = NotebookManifest.fromJson(value);
      result[manifest.notebookId] = manifest;
    } on Object catch (e) {
      skipped.add('${entry.key}: $e');
    }
  }
  return (manifests: result, skippedEntries: skipped);
}

String _encodeSyncStateJson(Map<String, NotebookManifest> manifests) {
  final sortedIds = manifests.keys.toList()..sort();
  return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'schemaVersion': 1,
    'notebooks': <String, Object?>{
      for (final id in sortedIds) id: manifests[id]!.toJson(),
    },
  });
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
