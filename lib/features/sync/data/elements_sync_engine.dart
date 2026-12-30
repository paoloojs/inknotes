// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import '../../elements/data/elements_repository.dart';
import '../../elements/domain/reusable_element.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/sync_remote_provider.dart';
import 'elements_sync_manifest.dart';
import 'elements_sync_state_store.dart';
import 'elements_sync_transfer.dart';
import 'manifest_sync/manifest_sync_models.dart';

/// Per-sync-pass summary counters for reusable elements synchronization.
final class ElementsSyncDelta {
  const ElementsSyncDelta({
    this.uploadedElements = 0,
    this.downloadedElements = 0,
    this.deletedElements = 0,
    this.conflictsCreated = 0,
  });

  final int uploadedElements;
  final int downloadedElements;
  final int deletedElements;
  final int conflictsCreated;
}

/// Transport-agnostic 3-way sync engine for the reusable Elements library
/// (`elements/manifest.json` + `elements/<id>.ink` + `elements/<id>.objects.json`).
///
/// Communicates exclusively through [SyncRemoteProvider] (and optionally
/// [ConditionalSyncRemoteProvider]) so Syncthing, WebDAV, and Google Drive
/// share identical semantics with zero provider-specific code.
final class ElementsSyncEngine {
  ElementsSyncEngine({
    required this._elementsRepository,
    required this._storage,
    this.tombstoneRetention = ElementTombstone.defaultRetention,
    DateTime Function()? clock,
    LocalLogService? logger,
  }) : _clock = clock ?? DateTime.now,
       _logger = logger ?? LocalLogService.instance {
    _stateStore = ElementsSyncStateStore(
      storage: _storage,
      logger: _logger,
      clock: _clock,
    );
    _transfer = ElementsSyncTransfer(
      elementsRepository: _elementsRepository,
      stateStore: _stateStore,
      logger: _logger,
    );
  }

  static const String _elementsScopeId = 'elements';

  final ElementsRepository _elementsRepository;
  final PageStorageService _storage;
  final Duration tombstoneRetention;
  final DateTime Function() _clock;
  final LocalLogService _logger;
  late final ElementsSyncStateStore _stateStore;
  late final ElementsSyncTransfer _transfer;

  /// Runs one deterministic 3-way Elements sync pass against [provider].
  Future<ElementsSyncDelta> syncElements({
    required SyncRemoteProvider provider,
    required DateTime nowUtc,
    required List<SyncWarning> warnings,
    required List<String> errors,
    SyncCancellationToken? cancellationToken,
  }) async {
    throwIfSyncCancelled(cancellationToken);

    final baseline = await _transfer.loadLocalBaselineAndTombstones(warnings);
    final baseEntries = baseline.baseEntries;
    final localTombstones = baseline.localTombstones;
    final localSnapshots = await _transfer.scanLocalElements();
    throwIfSyncCancelled(cancellationToken);

    final remoteLoad = await _transfer.loadRemoteManifest(
      provider: provider,
      warnings: warnings,
      errors: errors,
    );
    if (remoteLoad.abortSync) {
      return const ElementsSyncDelta();
    }

    final remoteManifest = remoteLoad.manifest;
    final remoteEtag = remoteLoad.etag;
    if (remoteManifest == null &&
        localSnapshots.isEmpty &&
        localTombstones.isEmpty) {
      return const ElementsSyncDelta();
    }

    final remoteEntries =
        remoteManifest?.elementsById ?? const <String, ElementsManifestEntry>{};
    final remoteTombstones =
        remoteManifest?.tombstones ?? const <String, ElementTombstone>{};

    final allIds = <String>{
      ...localSnapshots.keys,
      ...remoteEntries.keys,
      ...baseEntries.keys,
      ...localTombstones.keys,
      ...remoteTombstones.keys,
    }.toList()..sort();

    final nextRemoteEntries = <String, ElementsManifestEntry>{};
    final nextRemoteTombstones = <String, ElementTombstone>{};
    final nextBaseEntries = Map<String, ElementsManifestEntry>.from(
      baseEntries,
    );
    final remoteFilesToDeleteAfterManifest = <String>[];
    final pendingLocalSaves = <ReusableElement>[];
    final pendingLocalDeletes = <String>[];
    final tombstonesToUpsertLocally = <ElementTombstone>[];
    final tombstonesToRemoveLocally = <String>{};

    var remoteManifestDirty = remoteManifest == null;
    var uploadedElements = 0;
    var downloadedElements = 0;
    var deletedElements = 0;
    var conflictsCreated = 0;

    for (final id in allIds) {
      throwIfSyncCancelled(cancellationToken);

      final local = localSnapshots[id];
      final remote = remoteEntries[id];
      final base = baseEntries[id];
      final localTombstone = localTombstones[id];
      final remoteTombstone = remoteTombstones[id];
      final effectiveTombstone = _newerTombstone(
        localTombstone,
        remoteTombstone,
      );

      var effectiveLocal = local;
      var effectiveRemote = remote;

      if (effectiveTombstone != null) {
        final localResurrects =
            local != null &&
            local.entry.updatedAt.millisecondsSinceEpoch >
                effectiveTombstone.deletedAtUtcMs;
        final remoteResurrects =
            remote != null &&
            remote.updatedAt.millisecondsSinceEpoch >
                effectiveTombstone.deletedAtUtcMs;

        if (!localResurrects && !remoteResurrects) {
          if (local == null &&
              remote == null &&
              effectiveTombstone.isExpiredAt(
                nowUtc,
                retention: tombstoneRetention,
              )) {
            if (remoteTombstone != null) remoteManifestDirty = true;
            if (localTombstone != null) tombstonesToRemoveLocally.add(id);
            nextBaseEntries.remove(id);
            continue;
          }

          nextRemoteTombstones[id] = effectiveTombstone;
          tombstonesToUpsertLocally.add(effectiveTombstone);
          if (remoteTombstone == null ||
              ElementTombstone.compareOrder(
                    effectiveTombstone,
                    remoteTombstone,
                  ) >
                  0) {
            remoteManifestDirty = true;
          }
          if (remote != null) {
            remoteManifestDirty = true;
            _queuePayloadDeletes(remote, remoteFilesToDeleteAfterManifest);
            deletedElements++;
          }
          if (local != null) {
            pendingLocalDeletes.add(id);
            if (remote == null) deletedElements++;
          }
          nextBaseEntries.remove(id);
          continue;
        }

        if (!localResurrects) effectiveLocal = null;
        if (!remoteResurrects) effectiveRemote = null;
        if (remoteTombstone != null) remoteManifestDirty = true;
        tombstonesToRemoveLocally.add(id);
      }

      if (effectiveLocal == null && effectiveRemote == null) {
        nextBaseEntries.remove(id);
        continue;
      }

      if (effectiveLocal != null && effectiveRemote == null) {
        final uploadedEntry = await _transfer.uploadLocalPayloads(
          provider,
          effectiveLocal,
        );
        nextRemoteEntries[id] = uploadedEntry;
        nextBaseEntries[id] = uploadedEntry;
        remoteManifestDirty = true;
        uploadedElements++;
        continue;
      }

      if (effectiveLocal == null && effectiveRemote != null) {
        final saved = await _transfer.downloadAndSaveRemoteElement(
          provider,
          effectiveRemote,
          errors,
        );
        if (saved == null) {
          nextRemoteEntries[id] = effectiveRemote;
          continue;
        }
        nextRemoteEntries[id] = effectiveRemote;
        nextBaseEntries[id] = saved.entry;
        downloadedElements++;
        continue;
      }

      final loc = effectiveLocal!;
      final rem = effectiveRemote!;
      if (loc.entry.contentSha256 == rem.contentSha256) {
        nextRemoteEntries[id] = rem;
        nextBaseEntries[id] = loc.entry;
        continue;
      }

      final localChanged =
          base == null || loc.entry.contentSha256 != base.contentSha256;
      final remoteChanged =
          base == null || rem.contentSha256 != base.contentSha256;

      if (localChanged && !remoteChanged) {
        final uploadedEntry = await _transfer.uploadLocalPayloads(
          provider,
          loc,
          previousRemote: rem,
        );
        _queueStalePayloadDeletes(
          rem,
          uploadedEntry,
          remoteFilesToDeleteAfterManifest,
        );
        nextRemoteEntries[id] = uploadedEntry;
        nextBaseEntries[id] = uploadedEntry;
        remoteManifestDirty = true;
        uploadedElements++;
        continue;
      }

      if (!localChanged && remoteChanged) {
        final saved = await _transfer.downloadAndSaveRemoteElement(
          provider,
          rem,
          errors,
        );
        if (saved == null) {
          nextRemoteEntries[id] = rem;
          continue;
        }
        nextRemoteEntries[id] = rem;
        nextBaseEntries[id] = saved.entry;
        downloadedElements++;
        continue;
      }

      // True offline conflict: deterministic winner by updatedAt (tie-break by
      // contentSha256) while preserving the losing variant under a
      // deterministic conflict-copy ID so zero data is ever lost. Local writes
      // are deferred until AFTER conditional manifest upload succeeds.
      final downloadedRemote = await _transfer.downloadVerifiedRemoteElement(
        provider,
        rem,
        errors,
      );
      if (downloadedRemote == null) {
        nextRemoteEntries[id] = rem;
        continue;
      }

      final localWins = _doesLocalWinConflict(loc.entry, rem);
      final loserElement = localWins ? downloadedRemote : loc.element;
      final loserHash = localWins ? rem.contentSha256 : loc.entry.contentSha256;
      final conflictId = ElementsManifestSecurity.conflictCopyElementId(
        id,
        loserHash,
      );
      final conflictElement = loserElement.copyWith(id: conflictId);
      final conflictSnap = _transfer.buildInMemorySnapshot(conflictElement);
      final uploadedConflictEntry = await _transfer.uploadLocalPayloads(
        provider,
        conflictSnap,
      );
      pendingLocalSaves.add(conflictElement);
      nextRemoteEntries[conflictId] = uploadedConflictEntry;
      nextBaseEntries[conflictId] = uploadedConflictEntry;

      if (localWins) {
        final uploadedWinner = await _transfer.uploadLocalPayloads(
          provider,
          loc,
          previousRemote: rem,
        );
        _queueStalePayloadDeletes(
          rem,
          uploadedWinner,
          remoteFilesToDeleteAfterManifest,
        );
        nextRemoteEntries[id] = uploadedWinner;
        nextBaseEntries[id] = uploadedWinner;
        uploadedElements++;
      } else {
        pendingLocalSaves.add(downloadedRemote);
        nextRemoteEntries[id] = rem;
        nextBaseEntries[id] = rem;
        downloadedElements++;
        uploadedElements++;
      }
      remoteManifestDirty = true;
      conflictsCreated++;
    }

    if (remoteManifestDirty) {
      throwIfSyncCancelled(cancellationToken);
      final nextManifest = ElementsManifest(
        updatedAt: nowUtc,
        elements: nextRemoteEntries.values,
        tombstones: nextRemoteTombstones,
      );
      final committed = await _transfer.uploadRemoteManifest(
        provider: provider,
        bytes: Uint8List.fromList(utf8.encode(nextManifest.encodeJson())),
        remoteExisted: remoteManifest != null,
        remoteEtag: remoteEtag,
      );
      if (!committed) {
        warnings.add(
          const SyncWarning(
            kind: SyncWarningKind.manifestPreconditionFailed,
            notebookId: _elementsScopeId,
            message: 'Remote elements/manifest.json changed concurrently; retry sync.',
          ),
        );
        return const ElementsSyncDelta();
      }
    }

    for (final element in pendingLocalSaves) {
      await _elementsRepository.saveElement(element, clearTombstone: false);
    }
    for (final id in pendingLocalDeletes) {
      await _elementsRepository.deleteElement(id, recordTombstone: false);
    }
    final activeRemotePaths = <String>{
      for (final entry in nextRemoteEntries.values) ...[
        if (entry.inkPath != null) entry.inkPath!,
        if (entry.objectsPath != null) entry.objectsPath!,
      ],
    };
    for (final path in remoteFilesToDeleteAfterManifest.toSet()) {
      if (activeRemotePaths.contains(path)) continue;
      throwIfSyncCancelled(cancellationToken);
      await provider.deleteFile(path);
    }
    for (final tombstone in tombstonesToUpsertLocally) {
      await _elementsRepository.tombstoneStore.upsertTombstone(tombstone);
    }
    for (final id in tombstonesToRemoveLocally) {
      await _elementsRepository.tombstoneStore.removeTombstone(id);
    }
    await _stateStore.save(nextBaseEntries);

    return ElementsSyncDelta(
      uploadedElements: uploadedElements,
      downloadedElements: downloadedElements,
      deletedElements: deletedElements,
      conflictsCreated: conflictsCreated,
    );
  }

  static ElementTombstone? _newerTombstone(
    ElementTombstone? a,
    ElementTombstone? b,
  ) {
    if (a == null) return b;
    if (b == null) return a;
    return ElementTombstone.compareOrder(a, b) >= 0 ? a : b;
  }

  static bool _doesLocalWinConflict(
    ElementsManifestEntry local,
    ElementsManifestEntry remote,
  ) {
    final byUpdated = local.updatedAt.compareTo(remote.updatedAt);
    if (byUpdated != 0) return byUpdated > 0;
    return local.contentSha256.compareTo(remote.contentSha256) >= 0;
  }

  static void _queuePayloadDeletes(
    ElementsManifestEntry entry,
    List<String> target,
  ) {
    if (entry.inkPath != null) target.add(entry.inkPath!);
    if (entry.objectsPath != null) target.add(entry.objectsPath!);
  }

  static void _queueStalePayloadDeletes(
    ElementsManifestEntry previous,
    ElementsManifestEntry next,
    List<String> target,
  ) {
    if (previous.inkPath != null && previous.inkPath != next.inkPath) {
      target.add(previous.inkPath!);
    }
    if (previous.objectsPath != null &&
        previous.objectsPath != next.objectsPath) {
      target.add(previous.objectsPath!);
    }
  }
}
