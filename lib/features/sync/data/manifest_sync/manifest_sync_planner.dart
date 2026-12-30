// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../domain/manifest_compatibility.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/notebook_tombstone.dart';
import '../../domain/page_order_merger.dart';
import '../sync_remote_lock_manager.dart';
import '../sync_state_store.dart';
import 'manifest_sync_models.dart';

/// Pure inspection output produced before syncing a single notebook against
/// remote tombstone and manifest payloads.
final class RemoteGuardInspection {
  const RemoteGuardInspection({
    required this.remoteTombstoneSkewed,
    required this.remoteManifestSkewed,
    required this.unsupportedFormat,
    required this.warnings,
    required this.logMessages,
  });

  final bool remoteTombstoneSkewed;
  final bool remoteManifestSkewed;
  final bool unsupportedFormat;
  final List<SyncWarning> warnings;
  final List<String> logMessages;
}

/// Pure, side-effect-free calculations for manifest diffing, HLC/revision
/// stamping, clock-skew & format compatibility checks, timestamp clamping, and
/// canonical merged manifest assembly.
abstract final class ManifestSyncPlanner {
  /// Builds the structured [SyncWarning] for a quarantined corrupt
  /// `sync_state.json`.
  static SyncWarning buildCorruptSyncStateWarning(
    SyncStateLoadResult stateLoad,
  ) {
    final quarantineLabel = stateLoad.quarantinedFileName ?? 'sync_state.json';
    final reasonCode =
        stateLoad.corruptionReasonCode ?? SyncStateCorruptionReason.readError;
    return SyncWarning(
      kind: SyncWarningKind.corruptSyncState,
      notebookId: '',
      message: 'sync_state_corrupt:${reasonCode.name}:$quarantineLabel',
      detailPath: stateLoad.quarantinedFilePath,
      corruptionReason: reasonCode,
      skippedEntriesCount: stateLoad.skippedEntriesCount,
    );
  }

  /// Builds the structured [SyncWarning] for a quarantined corrupt
  /// `sync_tombstones.json`.
  static SyncWarning buildCorruptTombstonesWarning(
    NotebookTombstoneLoadResult tombstoneLoad,
  ) {
    final quarantineLabel =
        tombstoneLoad.quarantinedFileName ?? 'sync_tombstones.json';
    final reasonCode = tombstoneLoad.skippedEntriesCount > 0
        ? SyncStateCorruptionReason.partialEntryCorruption
        : SyncStateCorruptionReason.invalidJson;
    return SyncWarning(
      kind: SyncWarningKind.corruptSyncState,
      notebookId: '',
      message: 'sync_tombstones_corrupt:${reasonCode.name}:$quarantineLabel',
      detailPath: tombstoneLoad.quarantinedFilePath,
      corruptionReason: reasonCode,
      skippedEntriesCount: tombstoneLoad.skippedEntriesCount,
    );
  }

  /// Builds the structured [SyncWarning] emitted when the remote sync lease is
  /// currently held by another device or lost in a race.
  static SyncWarning buildRemoteLockWarning(SyncLockAcquireResult lockAttempt) {
    final owner = lockAttempt.conflictOwnerDeviceId;
    return SyncWarning(
      kind: SyncWarningKind.remoteLockActive,
      notebookId: '',
      message: lockAttempt.wasRaceConflict
          ? (owner != null ? 'remote_lock_race:$owner' : 'remote_lock_race')
          : 'remote_lock_active:${owner ?? 'unknown'}',
      detailPath: SyncRemoteLock.remotePath,
      lockOwnerDeviceId: owner,
      lockExpiresAtUtc: lockAttempt.conflictExpiresAtUtc,
    );
  }

  /// Estimates the total number of pages across all local and remote notebooks
  /// for progress reporting.
  static int estimateTotalPages({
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

  /// Stamps deterministic page-order metadata, HLC timestamp, and revision on a
  /// freshly built local manifest relative to [base] / [priorLocalManifest].
  static NotebookManifest stampLocalManifest(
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
        !hasManifestContentChanged(withOrder, base) &&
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

  /// Returns `true` if any user-visible metadata, folder path, asset hash, page
  /// order, or page content hash differs between [a] and [b].
  static bool hasManifestContentChanged(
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

  /// Clamps [value] (converted to UTC) to [maxUtc] when [clamp] is `true`.
  static DateTime clampTimestamp(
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

  /// Formats a positive clock-skew duration as `Xs`, `Xm`, or `Xm Ys`.
  static String formatSkewDuration(Duration d) {
    final totalSeconds = d.inSeconds;
    if (totalSeconds >= 60) {
      final mins = totalSeconds ~/ 60;
      final secs = totalSeconds % 60;
      return secs == 0 ? '${mins}m' : '${mins}m ${secs}s';
    }
    return '${totalSeconds}s';
  }

  /// Evaluates future clock-skew guards (remote tombstone & remote manifest)
  /// and reader-version compatibility for [notebookId].
  static RemoteGuardInspection inspectRemoteGuards({
    required String notebookId,
    required NotebookManifest? remote,
    required NotebookTombstone? remoteTombstone,
    required DateTime nowUtc,
    required Duration maxClockSkew,
  }) {
    final nowUtcMs = nowUtc.millisecondsSinceEpoch;
    final warnings = <SyncWarning>[];
    final logMessages = <String>[];

    var remoteTombstoneSkewed = false;
    if (remoteTombstone != null) {
      final skewMs = remoteTombstone.maxPhysicalUtcMs - nowUtcMs;
      if (skewMs > maxClockSkew.inMilliseconds) {
        remoteTombstoneSkewed = true;
        final skew = Duration(milliseconds: skewMs);
        final msg =
            'Clock skew detected: remote tombstone for notebook '
            '"$notebookId" is ${formatSkewDuration(skew)} ahead of local '
            'clock (threshold: ${formatSkewDuration(maxClockSkew)}); '
            'local data was protected.';
        warnings.add(
          SyncWarning(
            kind: SyncWarningKind.clockSkewTombstone,
            notebookId: notebookId,
            message: msg,
            skewDuration: skew,
          ),
        );
        logMessages.add(msg);
      }
    }

    var remoteManifestSkewed = false;
    if (remote != null) {
      final skewMs = remote.maxPhysicalUtcMs - nowUtcMs;
      if (skewMs > maxClockSkew.inMilliseconds) {
        remoteManifestSkewed = true;
        final skew = Duration(milliseconds: skewMs);
        final msg =
            'Clock skew detected: remote manifest for notebook '
            '"$notebookId" is ${formatSkewDuration(skew)} ahead of local '
            'clock (threshold: ${formatSkewDuration(maxClockSkew)}); '
            'local edits were protected against silent overwrite.';
        warnings.add(
          SyncWarning(
            kind: SyncWarningKind.clockSkewManifest,
            notebookId: notebookId,
            message: msg,
            skewDuration: skew,
          ),
        );
        logMessages.add(msg);
      }
    }

    var unsupportedFormat = false;
    if (remote != null) {
      final compat = ManifestCompatibility.check(remote);
      if (!compat.isSupported) {
        unsupportedFormat = true;
        final found =
            compat.foundVersion ?? (NotebookManifest.currentReaderVersion + 1);
        final maxSupported =
            compat.maxSupportedVersion ?? NotebookManifest.currentReaderVersion;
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
        logMessages.add(msg);
      }
    }

    return RemoteGuardInspection(
      remoteTombstoneSkewed: remoteTombstoneSkewed,
      remoteManifestSkewed: remoteManifestSkewed,
      unsupportedFormat: unsupportedFormat,
      warnings: warnings,
      logMessages: logMessages,
    );
  }

  /// Computes deterministic merged HLC, revision, page order, and conflict copy
  /// metadata for a reconciled notebook manifest.
  static NotebookManifest buildMergedCanonicalManifest({
    required NotebookManifest rebuilt,
    required NotebookManifest local,
    required NotebookManifest remote,
    required PageOrderMergeResult orderMerge,
    required Set<String> conflictPageIds,
    required bool notebookRecordChanged,
    required bool localPagesMutated,
    required bool hasDeferredRemotePageDeletes,
    required int uploadedPages,
    required int downloadedPages,
    required bool hasConflicts,
    required String localNodeId,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
  }) {
    final mergedChanged =
        notebookRecordChanged ||
        localPagesMutated ||
        orderMerge.localOrderChanged ||
        hasDeferredRemotePageDeletes ||
        uploadedPages > 0 ||
        downloadedPages > 0 ||
        hasConflicts ||
        hasManifestContentChanged(rebuilt, local) ||
        hasManifestContentChanged(rebuilt, remote);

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
    return rebuilt.copyWith(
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
  }
}
