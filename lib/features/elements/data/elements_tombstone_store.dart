// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../../shared/platform/atomic_file_io.dart';
import '../domain/element_tombstone.dart';

export '../domain/element_tombstone.dart'
    show ElementTombstone, ElementsTombstoneLoadResult;

/// Strictly local atomic store for reusable-element deletion tombstones in
/// `<root>/sync_elements_tombstones.json`.
///
/// Corrupt files are quarantined to `.corrupt.<timestamp>` and logged via
/// [LocalLogService] without touching local element payloads.
final class ElementsTombstoneStore {
  ElementsTombstoneStore({
    required this._directories,
    Uuid? uuid,
    LocalLogService? logger,
    DateTime Function()? clock,
  }) : _uuid = uuid ?? const Uuid(),
       _logger = logger ?? LocalLogService.instance,
       _clock = clock ?? DateTime.now;

  static const String _logSource = 'ElementsTombstoneStore';

  final AppDirectories _directories;
  final Uuid _uuid;
  final LocalLogService _logger;
  final DateTime Function() _clock;
  Future<void>? _writeLock;

  Future<ElementsTombstoneLoadResult> loadAllWithReport() =>
      _synchronized(() async {
        final loaded = await _readStateWithReport();
        return ElementsTombstoneLoadResult(
          tombstones: Map<String, ElementTombstone>.from(loaded.tombstones),
          wasCorrupted: loaded.wasCorrupted,
          quarantinedFilePath: loaded.quarantinedFilePath,
          corruptionReason: loaded.corruptionReason,
          skippedEntriesCount: loaded.skippedEntriesCount,
        );
      });

  Future<Map<String, ElementTombstone>> loadAll() async {
    final result = await loadAllWithReport();
    return result.tombstones;
  }

  Future<String> getOrCreateDeviceId() => _synchronized(() async {
    final state = await _readStateWithReport();
    if (state.deviceId != null && state.deviceId!.isNotEmpty) {
      return state.deviceId!;
    }
    final generated = _uuid.v4();
    await _writeState(deviceId: generated, tombstones: state.tombstones);
    return generated;
  });

  Future<ElementTombstone> recordDeletion(
    String elementId, {
    DateTime? deletedAt,
    String? deviceId,
  }) => _synchronized(() async {
    if (!ElementTombstone.isValidElementTombstoneId(elementId)) {
      throw FormatException('Invalid elementId for tombstone: "$elementId"');
    }
    final state = await _readStateWithReport();
    final resolvedDeviceId = (deviceId != null && deviceId.trim().isNotEmpty)
        ? deviceId.trim()
        : (state.deviceId != null && state.deviceId!.isNotEmpty
              ? state.deviceId!
              : _uuid.v4());
    final nowMs = (deletedAt ?? _clock()).toUtc().millisecondsSinceEpoch;
    final existing = state.tombstones[elementId];
    final nextMs = existing != null && existing.deletedAtUtcMs >= nowMs
        ? existing.deletedAtUtcMs + 1
        : nowMs;
    final tombstone = ElementTombstone(
      elementId: elementId,
      deletedAtUtcMs: nextMs,
      deviceId: resolvedDeviceId,
    );
    state.tombstones[elementId] = tombstone;
    await _writeState(deviceId: resolvedDeviceId, tombstones: state.tombstones);
    return tombstone;
  });

  Future<void> upsertTombstone(ElementTombstone tombstone) =>
      _synchronized(() async {
        final state = await _readStateWithReport();
        final existing = state.tombstones[tombstone.elementId];
        if (existing != null &&
            ElementTombstone.compareOrder(existing, tombstone) >= 0) {
          return;
        }
        final resolvedDeviceId =
            (state.deviceId != null && state.deviceId!.isNotEmpty)
            ? state.deviceId!
            : _uuid.v4();
        state.tombstones[tombstone.elementId] = tombstone;
        await _writeState(
          deviceId: resolvedDeviceId,
          tombstones: state.tombstones,
        );
      });

  Future<bool> removeTombstone(String elementId) => _synchronized(() async {
    final state = await _readStateWithReport();
    if (!state.tombstones.containsKey(elementId)) return false;
    state.tombstones.remove(elementId);
    final resolvedDeviceId =
        (state.deviceId != null && state.deviceId!.isNotEmpty)
        ? state.deviceId!
        : _uuid.v4();
    await _writeState(deviceId: resolvedDeviceId, tombstones: state.tombstones);
    return true;
  });

  Future<List<String>> pruneExpired({
    required DateTime nowUtc,
    Duration retention = ElementTombstone.defaultRetention,
    Set<String> protectedElementIds = const <String>{},
  }) => _synchronized(() async {
    final state = await _readStateWithReport();
    final pruned = <String>[];
    for (final entry in state.tombstones.entries.toList()) {
      if (protectedElementIds.contains(entry.key)) continue;
      if (entry.value.isExpiredAt(nowUtc, retention: retention)) {
        state.tombstones.remove(entry.key);
        pruned.add(entry.key);
      }
    }
    if (pruned.isNotEmpty) {
      final resolvedDeviceId =
          (state.deviceId != null && state.deviceId!.isNotEmpty)
          ? state.deviceId!
          : _uuid.v4();
      await _writeState(
        deviceId: resolvedDeviceId,
        tombstones: state.tombstones,
      );
      pruned.sort();
    }
    return pruned;
  });

  Future<T> _synchronized<T>(Future<T> Function() action) async {
    final prev = _writeLock;
    final completer = Completer<void>();
    _writeLock = completer.future;
    if (prev != null) {
      await prev.catchError((_) {});
    }
    try {
      return await action();
    } finally {
      completer.complete();
    }
  }

  File _backupFileFor(File file) => File('${file.path}.bak');

  Future<
    ({
      String? deviceId,
      Map<String, ElementTombstone> tombstones,
      List<String> skipped,
    })
  >
  _parseStateFile(File file) async {
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) {
      throw const FormatException('sync_elements_tombstones.json is empty.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'sync_elements_tombstones.json root must be a JSON object.',
      );
    }
    final rawDeviceId = decoded['deviceId'];
    final deviceId = (rawDeviceId is String && rawDeviceId.trim().isNotEmpty)
        ? rawDeviceId.trim()
        : null;
    final rawMap = decoded['tombstones'];
    if (rawMap is! Map<String, Object?>) {
      throw const FormatException(
        'sync_elements_tombstones.json missing valid "tombstones" map.',
      );
    }
    final tombstones = <String, ElementTombstone>{};
    final skipped = <String>[];
    for (final entry in rawMap.entries) {
      final value = entry.value;
      if (value is! Map<String, Object?>) {
        skipped.add(entry.key);
        continue;
      }
      try {
        final parsed = ElementTombstone.fromJson(value);
        if (parsed.elementId != entry.key) {
          skipped.add(entry.key);
          continue;
        }
        tombstones[parsed.elementId] = parsed;
      } on Object catch (e) {
        skipped.add('${entry.key}: $e');
      }
    }
    return (deviceId: deviceId, tombstones: tombstones, skipped: skipped);
  }

  Future<
    ({
      String? deviceId,
      Map<String, ElementTombstone> tombstones,
      List<String> skipped,
    })?
  >
  _tryRestoreFromBackup(File file) async {
    final bak = _backupFileFor(file);
    if (!await bak.exists() || await bak.length() == 0) return null;
    try {
      final parsed = await _parseStateFile(bak);
      await _writeState(
        deviceId: parsed.deviceId ?? _uuid.v4(),
        tombstones: parsed.tombstones,
        createBackup: false,
      );
      return parsed;
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: '$_logSource.restoreBackup');
      return null;
    }
  }

  Future<
    ({
      String? deviceId,
      Map<String, ElementTombstone> tombstones,
      bool wasCorrupted,
      String? quarantinedFilePath,
      String? corruptionReason,
      int skippedEntriesCount,
    })
  >
  _readStateWithReport() async {
    final file = await _directories.syncElementsTombstonesFile();
    if (!await file.exists()) {
      final restored = await _tryRestoreFromBackup(file);
      if (restored != null) {
        _logger.log(
          'Restored missing sync_elements_tombstones.json from .bak backup.',
          level: LogLevel.warn,
          source: _logSource,
        );
        return (
          deviceId: restored.deviceId,
          tombstones: restored.tombstones,
          wasCorrupted: false,
          quarantinedFilePath: null,
          corruptionReason: null,
          skippedEntriesCount: restored.skipped.length,
        );
      }
      return (
        deviceId: null,
        tombstones: <String, ElementTombstone>{},
        wasCorrupted: false,
        quarantinedFilePath: null,
        corruptionReason: null,
        skippedEntriesCount: 0,
      );
    }

    try {
      final parsed = await _parseStateFile(file);
      if (parsed.skipped.isNotEmpty) {
        final quarantinedPath = await _quarantineFile(file);
        if (parsed.tombstones.isNotEmpty || parsed.deviceId != null) {
          await _writeState(
            deviceId: parsed.deviceId ?? _uuid.v4(),
            tombstones: parsed.tombstones,
          );
        }
        final reason =
            'Skipped ${parsed.skipped.length} corrupt element tombstone entr(ies).';
        _logger.log(
          '$reason Quarantined original as '
          '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}.',
          level: LogLevel.warn,
          source: _logSource,
        );
        return (
          deviceId: parsed.deviceId,
          tombstones: parsed.tombstones,
          wasCorrupted: true,
          quarantinedFilePath: quarantinedPath,
          corruptionReason: reason,
          skippedEntriesCount: parsed.skipped.length,
        );
      }
      return (
        deviceId: parsed.deviceId,
        tombstones: parsed.tombstones,
        wasCorrupted: false,
        quarantinedFilePath: null,
        corruptionReason: null,
        skippedEntriesCount: 0,
      );
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: _logSource);
      final quarantinedPath = await _quarantineFile(file);
      final restored = await _tryRestoreFromBackup(file);
      _logger.log(
        'Corrupt sync_elements_tombstones.json quarantined as '
        '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}'
        '${restored != null ? ' and restored from .bak backup.' : '.'}',
        level: LogLevel.warn,
        source: _logSource,
      );
      return (
        deviceId: restored?.deviceId,
        tombstones: restored?.tombstones ?? <String, ElementTombstone>{},
        wasCorrupted: true,
        quarantinedFilePath: quarantinedPath,
        corruptionReason: e.toString(),
        skippedEntriesCount: restored?.skipped.length ?? 0,
      );
    }
  }

  Future<void> _writeState({
    required String deviceId,
    required Map<String, ElementTombstone> tombstones,
    bool createBackup = true,
  }) async {
    final file = await _directories.syncElementsTombstonesFile();
    final sortedIds = tombstones.keys.toList()..sort();
    final payload = const JsonEncoder.withIndent('  ')
        .convert(<String, Object?>{
          'schemaVersion': ElementTombstone.currentSchemaVersion,
          'deviceId': deviceId,
          'tombstones': <String, Object?>{
            for (final id in sortedIds) id: tombstones[id]!.toJson(),
          },
        });
    await AtomicFileIo.writeStringAtomicallyUnlocked(
      file,
      payload,
      createBackup: createBackup,
      logSource: _logSource,
    );
  }

  Future<String?> _quarantineFile(File file) async {
    if (!await file.exists()) return null;
    final utc = _clock().toUtc();
    String pad(int v, int w) => v.toString().padLeft(w, '0');
    final stamp =
        '${pad(utc.year, 4)}${pad(utc.month, 2)}${pad(utc.day, 2)}'
        'T${pad(utc.hour, 2)}${pad(utc.minute, 2)}${pad(utc.second, 2)}'
        '${pad(utc.millisecond, 3)}Z';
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
    } on FileSystemException catch (e, st) {
      _logger.recordError(e, st, context: '$_logSource.quarantine.rename');
      try {
        await file.copy(quarantineFile.path);
        try {
          await file.delete();
        } on FileSystemException catch (delErr, delSt) {
          _logger.recordError(
            delErr,
            delSt,
            context: '$_logSource.quarantine.delete',
          );
        }
        return quarantineFile.path;
      } on Object catch (copyErr, copySt) {
        _logger.recordError(
          copyErr,
          copySt,
          context: '$_logSource.quarantine.copy',
        );
        return null;
      }
    }
  }
}
