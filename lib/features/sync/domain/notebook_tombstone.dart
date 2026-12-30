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
import 'hlc_timestamp.dart';

export 'hlc_timestamp.dart' show HlcTimestamp;

/// Result of loading `<root>/sync_tombstones.json`, exposing quarantine
/// metadata so `ManifestSyncEngine` can warn the user when corruption occurred.
final class NotebookTombstoneLoadResult {
  const NotebookTombstoneLoadResult({
    required this.tombstones,
    this.wasCorrupted = false,
    this.quarantinedFilePath,
    this.corruptionReason,
    this.skippedEntriesCount = 0,
  });

  final Map<String, NotebookTombstone> tombstones;
  final bool wasCorrupted;
  final String? quarantinedFilePath;
  final String? corruptionReason;
  final int skippedEntriesCount;

  String? get quarantinedFileName =>
      quarantinedFilePath != null ? p.basename(quarantinedFilePath!) : null;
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

  Future<
    ({
      String deviceId,
      Map<String, NotebookTombstone> tombstones,
      bool wasCorrupted,
      String? quarantinedFilePath,
      String? corruptionReason,
      int skippedEntriesCount,
    })
  >
  _readSnapshot() async {
    final file = await _storage.directories.syncTombstonesFile();
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) {
      return (
        deviceId: _uuid.v4(),
        tombstones: <String, NotebookTombstone>{},
        wasCorrupted: false,
        quarantinedFilePath: null,
        corruptionReason: null,
        skippedEntriesCount: 0,
      );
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
        return (
          deviceId: deviceId,
          tombstones: tombstones,
          wasCorrupted: true,
          quarantinedFilePath: quarantinedPath,
          corruptionReason:
              'Skipped ${skippedEntries.length} corrupt tombstone entr(ies).',
          skippedEntriesCount: skippedEntries.length,
        );
      }
      return (
        deviceId: deviceId,
        tombstones: tombstones,
        wasCorrupted: false,
        quarantinedFilePath: null,
        corruptionReason: null,
        skippedEntriesCount: 0,
      );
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
      return (
        deviceId: _uuid.v4(),
        tombstones: <String, NotebookTombstone>{},
        wasCorrupted: true,
        quarantinedFilePath: quarantinedPath,
        corruptionReason: '$e',
        skippedEntriesCount: 0,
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

  /// Loads all locally persisted tombstones along with quarantine metadata if
  /// `sync_tombstones.json` was corrupt (parity with `ElementsTombstoneStore`).
  Future<NotebookTombstoneLoadResult> loadAllWithReport() =>
      _serialized(() async {
        final snap = await _readSnapshot();
        return NotebookTombstoneLoadResult(
          tombstones: Map<String, NotebookTombstone>.unmodifiable(
            snap.tombstones,
          ),
          wasCorrupted: snap.wasCorrupted,
          quarantinedFilePath: snap.quarantinedFilePath,
          corruptionReason: snap.corruptionReason,
          skippedEntriesCount: snap.skippedEntriesCount,
        );
      });

  /// Loads all locally persisted tombstones keyed by `notebookId`.
  Future<Map<String, NotebookTombstone>> loadAll() async =>
      (await loadAllWithReport()).tombstones;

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
