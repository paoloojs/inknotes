import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';

/// Persistent deletion marker propagated across offline-first sync providers so
/// permanently deleted notebooks are not resurrected on subsequent sync runs.
final class NotebookTombstone {
  static const int currentSchemaVersion = 1;
  static const String remoteFileSuffix = '.tombstone.json';

  const NotebookTombstone({
    this.schemaVersion = currentSchemaVersion,
    required this.notebookId,
    required this.deletedAtUtcMs,
    required this.deviceId,
  });

  final int schemaVersion;
  final String notebookId;
  final int deletedAtUtcMs;
  final String deviceId;

  DateTime get deletedAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(deletedAtUtcMs, isUtc: true);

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
    final notebookId =
        fileName.substring(0, fileName.length - remoteFileSuffix.length);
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
      schemaVersion:
          (rawSchema != null && rawSchema > 0) ? rawSchema : currentSchemaVersion,
      notebookId: notebookId,
      deletedAtUtcMs: deletedAtUtcMs,
      deviceId: deviceId,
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
          other.deviceId == deviceId;

  @override
  int get hashCode =>
      Object.hash(schemaVersion, notebookId, deletedAtUtcMs, deviceId);
}

/// Atomic local store for notebook deletion tombstones persisted in
/// `<root>/sync_tombstones.json` (strictly local alongside `sync_state.json`).
final class NotebookTombstoneStore {
  NotebookTombstoneStore({
    required this._storage,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final PageStorageService _storage;
  final Uuid _uuid;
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
      return (
        deviceId: _uuid.v4(),
        tombstones: <String, NotebookTombstone>{},
      );
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return (
          deviceId: _uuid.v4(),
          tombstones: <String, NotebookTombstone>{},
        );
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return (
          deviceId: _uuid.v4(),
          tombstones: <String, NotebookTombstone>{},
        );
      }
      final rawDeviceId = decoded['deviceId'];
      final deviceId = (rawDeviceId is String && rawDeviceId.trim().isNotEmpty)
          ? rawDeviceId.trim()
          : _uuid.v4();

      final tombstones = <String, NotebookTombstone>{};
      final rawMap = decoded['tombstones'];
      if (rawMap is Map<String, Object?>) {
        for (final entry in rawMap.entries) {
          final value = entry.value;
          if (value is! Map<String, Object?>) continue;
          try {
            final parsed = NotebookTombstone.fromJson(value);
            tombstones[parsed.notebookId] = parsed;
          } on FormatException {
            // Skip malformed tombstone entry without breaking valid records.
          }
        }
      }
      return (deviceId: deviceId, tombstones: tombstones);
    } on Object {
      return (
        deviceId: _uuid.v4(),
        tombstones: <String, NotebookTombstone>{},
      );
    }
  }

  Future<void> _writeSnapshot(
    String deviceId,
    Map<String, NotebookTombstone> tombstones,
  ) async {
    final file = await _storage.directories.syncTombstonesFile();
    final sortedIds = tombstones.keys.toList()..sort();
    final payload = const JsonEncoder.withIndent('  ').convert(
      <String, Object?>{
        'schemaVersion': NotebookTombstone.currentSchemaVersion,
        'deviceId': deviceId,
        'tombstones': <String, Object?>{
          for (final id in sortedIds) id: tombstones[id]!.toJson(),
        },
      },
    );
    await _storage.writeStringAtomically(file, payload);
  }

  /// Loads all locally persisted tombstones keyed by `notebookId`.
  Future<Map<String, NotebookTombstone>> loadAll() => _serialized(() async {
        final snap = await _readSnapshot();
        return Map<String, NotebookTombstone>.unmodifiable(snap.tombstones);
      });

  /// Records a permanent local deletion tombstone for [notebookId].
  Future<NotebookTombstone> recordDeletion(
    String notebookId, {
    DateTime? deletedAtUtc,
  }) =>
      _serialized(() async {
        final snap = await _readSnapshot();
        final timestampMs =
            (deletedAtUtc ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
        final existing = snap.tombstones[notebookId];
        final effectiveMs = existing != null && existing.deletedAtUtcMs > timestampMs
            ? existing.deletedAtUtcMs
            : timestampMs;
        final tombstone = NotebookTombstone(
          notebookId: notebookId,
          deletedAtUtcMs: effectiveMs,
          deviceId: snap.deviceId,
        );
        snap.tombstones[notebookId] = tombstone;
        await _writeSnapshot(snap.deviceId, snap.tombstones);
        return tombstone;
      });

  /// Persists [tombstone] locally, keeping the newer timestamp if one already
  /// exists for the same notebook ID.
  Future<void> upsertTombstone(NotebookTombstone tombstone) =>
      _serialized(() async {
        final snap = await _readSnapshot();
        final existing = snap.tombstones[tombstone.notebookId];
        if (existing != null &&
            existing.deletedAtUtcMs >= tombstone.deletedAtUtcMs) {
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
}
