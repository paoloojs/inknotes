// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/notebook_manifest.dart';

/// Structured classification of corruption encountered while reading
/// `<root>/sync_state.json`.
enum SyncStateCorruptionReason {
  emptyFile,
  invalidJson,
  invalidSchema,
  partialEntryCorruption,
  readError,
}

/// Result of loading `<root>/sync_state.json` via [SyncStateStore.loadWithReport].
final class SyncStateLoadResult {
  const SyncStateLoadResult({
    required this.manifests,
    this.wasCorrupted = false,
    this.quarantinedFilePath,
    this.corruptionReason,
    this.corruptionReasonCode,
    this.skippedEntriesCount = 0,
  });

  final Map<String, NotebookManifest> manifests;
  final bool wasCorrupted;
  final String? quarantinedFilePath;
  final String? corruptionReason;
  final SyncStateCorruptionReason? corruptionReasonCode;
  final int skippedEntriesCount;

  /// Redacted basename of the quarantined file safe to show in UI and logs.
  String? get quarantinedFileName =>
      quarantinedFilePath != null ? p.basename(quarantinedFilePath!) : null;
}

/// Persists the last-synced base [NotebookManifest] snapshot per notebook in
/// `<root>/sync_state.json` to power deterministic 3-way page merges.
///
/// Corrupt files are never silently reset: the original bytes are moved to
/// `sync_state.json.corrupt.<timestamp>`, logged via [LocalLogService], and
/// surfaced to callers via [SyncStateLoadResult]. On partial corruption,
/// surviving valid entries are immediately rewritten atomically so an aborted
/// or lock-skipped sync pass never loses the healthy baseline.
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
        throw const _SyncStateSchemaException(
          SyncStateCorruptionReason.emptyFile,
          'sync_state.json is empty.',
        );
      }
      final parsed = await _parseSyncStateInIsolate(raw);
      if (parsed.skippedEntries.isNotEmpty) {
        final reason =
            'Skipped ${parsed.skippedEntries.length} corrupt notebook '
            'entr(ies) in sync_state.json: '
            '${parsed.skippedEntries.join('; ')}';
        final quarantinedPath = await _quarantineCorruptFile(file);
        if (parsed.manifests.isNotEmpty) {
          await save(parsed.manifests);
        }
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
          corruptionReasonCode:
              SyncStateCorruptionReason.partialEntryCorruption,
          skippedEntriesCount: parsed.skippedEntries.length,
        );
      }
      return SyncStateLoadResult(manifests: parsed.manifests);
    } on Object catch (e, st) {
      final reasonCode = _classifyError(e);
      _logger.recordError(e, st, context: 'SyncStateStore');
      final quarantinedPath = await _quarantineCorruptFile(file);
      _logger.log(
        'Corrupt sync_state.json quarantined as '
        '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'} '
        '(reason: ${reasonCode.name}); restarting sync baseline safely.',
        level: LogLevel.warn,
        source: 'SyncStateStore',
      );
      return SyncStateLoadResult(
        manifests: <String, NotebookManifest>{},
        wasCorrupted: true,
        quarantinedFilePath: quarantinedPath,
        corruptionReason: e.toString(),
        corruptionReasonCode: reasonCode,
      );
    }
  }

  static SyncStateCorruptionReason _classifyError(Object error) {
    if (error is _SyncStateSchemaException) {
      return error.reason;
    }
    if (error is FormatException) {
      return SyncStateCorruptionReason.invalidJson;
    }
    return SyncStateCorruptionReason.readError;
  }

  Future<String?> _quarantineCorruptFile(File file) async {
    if (!await file.exists()) return null;
    final stamp = formatQuarantineStamp(_clock().toUtc());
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

  static String formatQuarantineStamp(DateTime utc) {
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

final class _SyncStateSchemaException implements Exception {
  const _SyncStateSchemaException(this.reason, this.message);

  final SyncStateCorruptionReason reason;
  final String message;

  @override
  String toString() => 'FormatException: $message';
}

({Map<String, NotebookManifest> manifests, List<String> skippedEntries})
_parseSyncStateJson(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, Object?>) {
    throw const _SyncStateSchemaException(
      SyncStateCorruptionReason.invalidSchema,
      'sync_state.json root must be a JSON object.',
    );
  }
  final rawSchema = decoded['schemaVersion'];
  if (rawSchema != null &&
      (rawSchema is! num || !rawSchema.isFinite || rawSchema.toInt() <= 0)) {
    throw const _SyncStateSchemaException(
      SyncStateCorruptionReason.invalidSchema,
      'sync_state.json has invalid "schemaVersion" field.',
    );
  }
  final rawNotebooks = decoded['notebooks'];
  if (rawNotebooks is! Map<String, Object?>) {
    throw const _SyncStateSchemaException(
      SyncStateCorruptionReason.invalidSchema,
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
