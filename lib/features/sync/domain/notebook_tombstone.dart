// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';

/// Pure-Dart, isolate-safe Hybrid Logical Clock (HLC) timestamp providing
/// deterministic total ordering across offline devices even when physical
/// clocks tie or drift.
final class HlcTimestamp implements Comparable<HlcTimestamp> {
  const HlcTimestamp({
    required this.physicalMs,
    this.logical = 0,
    required this.nodeId,
  }) : assert(physicalMs >= 0, 'physicalMs must be non-negative'),
       assert(logical >= 0, 'logical must be non-negative');

  final int physicalMs;
  final int logical;
  final String nodeId;

  DateTime get physicalUtc =>
      DateTime.fromMillisecondsSinceEpoch(physicalMs, isUtc: true);

  /// Generates a strictly monotonic local HLC tick given current wall-clock
  /// [nowUtcMs], local [nodeId], and optional [previous] HLC.
  factory HlcTimestamp.tick({
    required int nowUtcMs,
    required String nodeId,
    HlcTimestamp? previous,
  }) {
    final safeNow = nowUtcMs < 0 ? 0 : nowUtcMs;
    final cleanNode = nodeId.trim().isEmpty ? 'unknown' : nodeId.trim();
    if (previous == null || safeNow > previous.physicalMs) {
      return HlcTimestamp(physicalMs: safeNow, logical: 0, nodeId: cleanNode);
    }
    return HlcTimestamp(
      physicalMs: previous.physicalMs,
      logical: previous.logical + 1,
      nodeId: cleanNode,
    );
  }

  /// Advances a local HLC upon observing a [remote] HLC timestamp, optionally
  /// clamping [remote.physicalMs] to [maxPhysicalMs] so future clock skew
  /// cannot poison the local logical clock.
  factory HlcTimestamp.receive({
    required int nowUtcMs,
    required String nodeId,
    required HlcTimestamp remote,
    HlcTimestamp? local,
    int? maxPhysicalMs,
  }) {
    final safeNow = nowUtcMs < 0 ? 0 : nowUtcMs;
    final cleanNode = nodeId.trim().isEmpty ? 'unknown' : nodeId.trim();
    final clampedRemotePhys =
        maxPhysicalMs != null && remote.physicalMs > maxPhysicalMs
        ? (maxPhysicalMs < 0 ? 0 : maxPhysicalMs)
        : remote.physicalMs;
    final localPhys = local?.physicalMs ?? 0;

    var maxPhys = safeNow;
    if (localPhys > maxPhys) maxPhys = localPhys;
    if (clampedRemotePhys > maxPhys) maxPhys = clampedRemotePhys;

    final int nextLogical;
    if (local != null && maxPhys == localPhys && maxPhys == clampedRemotePhys) {
      final maxL = local.logical > remote.logical
          ? local.logical
          : remote.logical;
      nextLogical = maxL + 1;
    } else if (local != null && maxPhys == localPhys) {
      nextLogical = local.logical + 1;
    } else if (maxPhys == clampedRemotePhys) {
      nextLogical = remote.logical + 1;
    } else {
      nextLogical = 0;
    }

    return HlcTimestamp(
      physicalMs: maxPhys,
      logical: nextLogical,
      nodeId: cleanNode,
    );
  }

  /// Deterministic total order: `physicalMs` -> `logical` -> `nodeId`.
  @override
  int compareTo(HlcTimestamp other) {
    final physCmp = physicalMs.compareTo(other.physicalMs);
    if (physCmp != 0) return physCmp;
    final logCmp = logical.compareTo(other.logical);
    if (logCmp != 0) return logCmp;
    return nodeId.compareTo(other.nodeId);
  }

  /// Compares two optional HLC timestamps with backwards-compatible fallback to
  /// legacy UTC millisecond timestamps ([fallbackMsA] vs [fallbackMsB]) when
  /// either side lacks HLC metadata.
  static int compareOptional({
    required HlcTimestamp? a,
    required int fallbackMsA,
    required HlcTimestamp? b,
    required int fallbackMsB,
  }) {
    if (a != null && b != null) {
      return a.compareTo(b);
    }
    final physA = a?.physicalMs ?? fallbackMsA;
    final physB = b?.physicalMs ?? fallbackMsB;
    final physCmp = physA.compareTo(physB);
    if (physCmp != 0) return physCmp;
    if (a != null && a.logical > 0) return 1;
    if (b != null && b.logical > 0) return -1;
    return 0;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'physicalMs': physicalMs,
    'logical': logical,
    'nodeId': nodeId,
  };

  static HlcTimestamp? tryFromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final rawPhys = raw['physicalMs'];
    final int? phys;
    if (rawPhys is int) {
      phys = rawPhys;
    } else if (rawPhys is num && rawPhys.isFinite) {
      phys = rawPhys.toInt();
    } else {
      phys = null;
    }
    if (phys == null || phys < 0) return null;

    final rawLogical = raw['logical'];
    final int logical;
    if (rawLogical is int) {
      logical = rawLogical;
    } else if (rawLogical is num && rawLogical.isFinite) {
      logical = rawLogical.toInt();
    } else {
      logical = 0;
    }
    if (logical < 0) return null;

    final rawNode = raw['nodeId'];
    final nodeId = (rawNode is String && rawNode.trim().isNotEmpty)
        ? rawNode.trim()
        : 'unknown';

    return HlcTimestamp(physicalMs: phys, logical: logical, nodeId: nodeId);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HlcTimestamp &&
          other.physicalMs == physicalMs &&
          other.logical == logical &&
          other.nodeId == nodeId;

  @override
  int get hashCode => Object.hash(physicalMs, logical, nodeId);

  @override
  String toString() => 'HlcTimestamp($physicalMs:$logical@$nodeId)';
}

/// Persistent deletion marker propagated across offline-first sync providers so
/// permanently deleted notebooks are not resurrected on subsequent sync runs.
final class NotebookTombstone {
  static const int currentSchemaVersion = 1;
  static const String remoteFileSuffix = '.tombstone.json';

  /// Default conservative retention window before an already-propagated
  /// tombstone can be pruned from local/remote storage.
  static const Duration defaultRetention = Duration(days: 90);

  const NotebookTombstone({
    this.schemaVersion = currentSchemaVersion,
    required this.notebookId,
    required this.deletedAtUtcMs,
    required this.deviceId,
    this.hlc,
  });

  final int schemaVersion;
  final String notebookId;
  final int deletedAtUtcMs;
  final String deviceId;
  final HlcTimestamp? hlc;

  DateTime get deletedAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(deletedAtUtcMs, isUtc: true);

  /// Maximum physical UTC timestamp claimed by this tombstone across its
  /// legacy `deletedAtUtcMs` field and optional [hlc].
  int get maxPhysicalUtcMs {
    final hlcMs = hlc?.physicalMs;
    if (hlcMs != null && hlcMs > deletedAtUtcMs) {
      return hlcMs;
    }
    return deletedAtUtcMs;
  }

  /// Returns `true` when this tombstone is strictly older than [retention]
  /// relative to [nowUtc], using [maxPhysicalUtcMs] conservatively so a
  /// recently updated HLC physical clock is never pruned prematurely.
  bool isExpiredAt(DateTime nowUtc, {Duration retention = defaultRetention}) {
    final nowMs = nowUtc.toUtc().millisecondsSinceEpoch;
    return (nowMs - maxPhysicalUtcMs) > retention.inMilliseconds;
  }

  /// Deterministic ordering between two tombstones using HLC metadata when
  /// available, falling back cleanly to [deletedAtUtcMs] for legacy payloads.
  static int compareOrder(NotebookTombstone a, NotebookTombstone b) =>
      HlcTimestamp.compareOptional(
        a: a.hlc,
        fallbackMsA: a.deletedAtUtcMs,
        b: b.hlc,
        fallbackMsB: b.deletedAtUtcMs,
      );

  /// Canonical POSIX remote path (`notebooks/<notebookId>.tombstone.json`).
  static String remotePathFor(String notebookId) {
    final normalizedId = _validateNotebookId(notebookId);
    return p.posix.join('notebooks', '$normalizedId$remoteFileSuffix');
  }

  /// Extracts the `notebookId` from a normalized remote path matching
  /// `notebooks/<notebookId>.tombstone.json`, or returns `null` otherwise.
  static String? parseNotebookIdFromRemotePath(String normalizedRelativePath) {
    final segments = p.posix.split(normalizedRelativePath);
    if (segments.length != 2 || segments[0] != 'notebooks') {
      return null;
    }
    final fileName = segments[1];
    if (!fileName.endsWith(remoteFileSuffix) ||
        fileName.length <= remoteFileSuffix.length) {
      return null;
    }
    final notebookId = fileName.substring(
      0,
      fileName.length - remoteFileSuffix.length,
    );
    try {
      return _validateNotebookId(notebookId);
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'notebookId': notebookId,
    'deletedAtUtcMs': deletedAtUtcMs,
    'deletedAt': deletedAtUtc.toIso8601String(),
    'deviceId': deviceId,
    if (hlc != null) 'hlc': hlc!.toJson(),
  };

  String encodeJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory NotebookTombstone.fromJson(Map<String, Object?> json) {
    final rawId = json['notebookId'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw const FormatException('NotebookTombstone missing "notebookId".');
    }
    final notebookId = _validateNotebookId(rawId.trim());

    int? deletedAtUtcMs;
    final rawMs = json['deletedAtUtcMs'];
    if (rawMs is int) {
      deletedAtUtcMs = rawMs;
    } else if (rawMs is num && rawMs.isFinite) {
      deletedAtUtcMs = rawMs.toInt();
    } else if (json['deletedAt'] is String) {
      final parsed = DateTime.tryParse(json['deletedAt']! as String);
      if (parsed != null) {
        deletedAtUtcMs = parsed.toUtc().millisecondsSinceEpoch;
      }
    }
    if (deletedAtUtcMs == null || deletedAtUtcMs < 0) {
      throw const FormatException(
        'NotebookTombstone missing valid "deletedAtUtcMs".',
      );
    }

    final rawDeviceId = json['deviceId'];
    final deviceId = (rawDeviceId is String && rawDeviceId.trim().isNotEmpty)
        ? rawDeviceId.trim()
        : 'unknown';

    final rawSchema = (json['schemaVersion'] as num?)?.toInt();

    return NotebookTombstone(
      schemaVersion: (rawSchema != null && rawSchema > 0)
          ? rawSchema
          : currentSchemaVersion,
      notebookId: notebookId,
      deletedAtUtcMs: deletedAtUtcMs,
      deviceId: deviceId,
      hlc: HlcTimestamp.tryFromJson(json['hlc']),
    );
  }

  static NotebookTombstone decodeJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'NotebookTombstone JSON root must be an object.',
      );
    }
    return NotebookTombstone.fromJson(decoded);
  }

  static String _validateNotebookId(String rawId) {
    final normalized = AppDirectories.normalizeRelativePath(rawId);
    if (normalized.isEmpty ||
        normalized.contains('/') ||
        rawId.contains('/') ||
        rawId.contains(r'\') ||
        normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException('Invalid tombstone notebookId: "$rawId"');
    }
    return normalized;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotebookTombstone &&
          other.schemaVersion == schemaVersion &&
          other.notebookId == notebookId &&
          other.deletedAtUtcMs == deletedAtUtcMs &&
          other.deviceId == deviceId &&
          other.hlc == hlc;

  @override
  int get hashCode =>
      Object.hash(schemaVersion, notebookId, deletedAtUtcMs, deviceId, hlc);
}

/// Atomic local store for notebook deletion tombstones persisted in
/// `<root>/sync_tombstones.json` (strictly local alongside `sync_state.json`).
final class NotebookTombstoneStore {
  NotebookTombstoneStore({
    required this._storage,
    Uuid? uuid,
    LocalLogService? logger,
    DateTime Function()? clock,
  }) : _uuid = uuid ?? const Uuid(),
       _logger = logger ?? LocalLogService.instance,
       _clock = clock ?? DateTime.now;

  final PageStorageService _storage;
  final Uuid _uuid;
  final LocalLogService _logger;
  final DateTime Function() _clock;
  Future<void> _writeChain = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _writeChain = _writeChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<({String deviceId, Map<String, NotebookTombstone> tombstones})>
  _readSnapshot() async {
    final file = await _storage.directories.syncTombstonesFile();
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) {
      return (deviceId: _uuid.v4(), tombstones: <String, NotebookTombstone>{});
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        throw const FormatException('sync_tombstones.json is empty.');
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        throw const FormatException(
          'sync_tombstones.json root must be a JSON object.',
        );
      }
      final rawDeviceId = decoded['deviceId'];
      final deviceId = (rawDeviceId is String && rawDeviceId.trim().isNotEmpty)
          ? rawDeviceId.trim()
          : _uuid.v4();

      final tombstones = <String, NotebookTombstone>{};
      final skippedEntries = <String>[];
      final rawMap = decoded['tombstones'];
      if (rawMap != null && rawMap is! Map<String, Object?>) {
        throw const FormatException(
          'sync_tombstones.json has invalid "tombstones" field.',
        );
      }
      if (rawMap is Map<String, Object?>) {
        for (final entry in rawMap.entries) {
          final value = entry.value;
          if (value is! Map<String, Object?>) {
            skippedEntries.add('${entry.key}: expected JSON object');
            continue;
          }
          try {
            final parsed = NotebookTombstone.fromJson(value);
            tombstones[parsed.notebookId] = parsed;
          } on FormatException catch (e) {
            skippedEntries.add('${entry.key}: ${e.message}');
          }
        }
      }
      if (skippedEntries.isNotEmpty) {
        final quarantinedPath = await _quarantineCorruptFile(file);
        await _writeSnapshot(deviceId, tombstones);
        _logger.log(
          'Skipped ${skippedEntries.length} corrupt tombstone entr(ies) in '
          'sync_tombstones.json (quarantined original as '
          '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}).',
          level: LogLevel.warn,
          source: 'NotebookTombstoneStore',
        );
      }
      return (deviceId: deviceId, tombstones: tombstones);
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: 'NotebookTombstoneStore');
      final quarantinedPath = await _quarantineCorruptFile(file);
      _logger.log(
        'Corrupt sync_tombstones.json quarantined as '
        '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}; '
        'falling back to empty tombstone store.',
        level: LogLevel.warn,
        source: 'NotebookTombstoneStore',
      );
      return (deviceId: _uuid.v4(), tombstones: <String, NotebookTombstone>{});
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
        context: 'NotebookTombstoneStore.quarantine.rename',
      );
      try {
        await file.copy(quarantineFile.path);
        try {
          await file.delete();
        } on FileSystemException catch (delErr, delSt) {
          _logger.recordError(
            delErr,
            delSt,
            context: 'NotebookTombstoneStore.quarantine.delete',
          );
        }
        return quarantineFile.path;
      } on Object catch (copyErr, copySt) {
        _logger.recordError(
          copyErr,
          copySt,
          context: 'NotebookTombstoneStore.quarantine.copy',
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

  Future<void> _writeSnapshot(
    String deviceId,
    Map<String, NotebookTombstone> tombstones,
  ) async {
    final file = await _storage.directories.syncTombstonesFile();
    final sortedIds = tombstones.keys.toList()..sort();
    final payload = const JsonEncoder.withIndent('  ')
        .convert(<String, Object?>{
          'schemaVersion': NotebookTombstone.currentSchemaVersion,
          'deviceId': deviceId,
          'tombstones': <String, Object?>{
            for (final id in sortedIds) id: tombstones[id]!.toJson(),
          },
        });
    await _storage.writeStringAtomically(file, payload);
  }

  /// Returns the stable local device identifier, generating and persisting one
  /// on first call so HLC stamps across manifests and tombstones share the
  /// same node ID.
  Future<String> getOrCreateDeviceId() => _serialized(() async {
    final file = await _storage.directories.syncTombstonesFile();
    final existed = await file.exists();
    final snap = await _readSnapshot();
    if (!existed) {
      await _writeSnapshot(snap.deviceId, snap.tombstones);
    }
    return snap.deviceId;
  });

  /// Loads all locally persisted tombstones keyed by `notebookId`.
  Future<Map<String, NotebookTombstone>> loadAll() => _serialized(() async {
    final snap = await _readSnapshot();
    return Map<String, NotebookTombstone>.unmodifiable(snap.tombstones);
  });

  /// Records a permanent local deletion tombstone for [notebookId].
  Future<NotebookTombstone> recordDeletion(
    String notebookId, {
    DateTime? deletedAtUtc,
  }) => _serialized(() async {
    final snap = await _readSnapshot();
    final timestampMs = (deletedAtUtc ?? DateTime.now())
        .toUtc()
        .millisecondsSinceEpoch;
    final existing = snap.tombstones[notebookId];
    final effectiveMs =
        existing != null && existing.deletedAtUtcMs > timestampMs
        ? existing.deletedAtUtcMs
        : timestampMs;
    final nextHlc = HlcTimestamp.tick(
      nowUtcMs: effectiveMs,
      nodeId: snap.deviceId,
      previous: existing?.hlc,
    );
    final tombstone = NotebookTombstone(
      notebookId: notebookId,
      deletedAtUtcMs: effectiveMs,
      deviceId: snap.deviceId,
      hlc: nextHlc,
    );
    snap.tombstones[notebookId] = tombstone;
    await _writeSnapshot(snap.deviceId, snap.tombstones);
    return tombstone;
  });

  /// Persists [tombstone] locally, keeping the newer entry according to
  /// deterministic HLC / timestamp ordering if one already exists for the same
  /// notebook ID.
  Future<void> upsertTombstone(NotebookTombstone tombstone) =>
      _serialized(() async {
        final snap = await _readSnapshot();
        final existing = snap.tombstones[tombstone.notebookId];
        if (existing != null &&
            NotebookTombstone.compareOrder(existing, tombstone) >= 0) {
          return;
        }
        snap.tombstones[tombstone.notebookId] = tombstone;
        await _writeSnapshot(snap.deviceId, snap.tombstones);
      });

  /// Removes any local tombstone for [notebookId] (e.g. upon restore or
  /// recreation with the same ID).
  Future<void> removeTombstone(String notebookId) => _serialized(() async {
    final snap = await _readSnapshot();
    if (!snap.tombstones.containsKey(notebookId)) {
      return;
    }
    snap.tombstones.remove(notebookId);
    await _writeSnapshot(snap.deviceId, snap.tombstones);
  });

  /// Conservatively prunes locally stored tombstones strictly older than
  /// [retention] relative to [nowUtc], skipping any IDs in
  /// [protectedNotebookIds]. Returns the sorted list of pruned notebook IDs.
  Future<List<String>> pruneExpired({
    required DateTime nowUtc,
    Duration retention = NotebookTombstone.defaultRetention,
    Set<String> protectedNotebookIds = const <String>{},
  }) => _serialized(() async {
    final snap = await _readSnapshot();
    final pruned = <String>[];
    for (final entry in snap.tombstones.entries) {
      if (protectedNotebookIds.contains(entry.key)) continue;
      if (entry.value.isExpiredAt(nowUtc, retention: retention)) {
        pruned.add(entry.key);
      }
    }
    if (pruned.isEmpty) {
      return const <String>[];
    }
    pruned.sort();
    for (final id in pruned) {
      snap.tombstones.remove(id);
    }
    await _writeSnapshot(snap.deviceId, snap.tombstones);
    return pruned;
  });
}
