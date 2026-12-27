// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../../library/data/page_storage_service.dart';
import 'elements_sync_manifest.dart';
import 'sync_state_store.dart';

/// Result of loading `<root>/sync_elements_state.json`.
final class ElementsSyncStateLoadResult {
  const ElementsSyncStateLoadResult({
    required this.entries,
    this.wasCorrupted = false,
    this.quarantinedFilePath,
    this.corruptionReason,
    this.corruptionReasonCode,
    this.skippedEntriesCount = 0,
  });

  final Map<String, ElementsManifestEntry> entries;
  final bool wasCorrupted;
  final String? quarantinedFilePath;
  final String? corruptionReason;
  final SyncStateCorruptionReason? corruptionReasonCode;
  final int skippedEntriesCount;

  String? get quarantinedFileName =>
      quarantinedFilePath != null ? p.basename(quarantinedFilePath!) : null;
}

/// Strictly local persistence for the last-synced 3-way Elements baseline
/// (`<root>/sync_elements_state.json`) and safe `.corrupt.<timestamp>`
/// quarantine of damaged manifests/state files without touching local elements.
final class ElementsSyncStateStore {
  ElementsSyncStateStore({
    required this._storage,
    LocalLogService? logger,
    DateTime Function()? clock,
  }) : _logger = logger ?? LocalLogService.instance,
       _clock = clock ?? DateTime.now;

  static const String _logSource = 'ElementsSyncStateStore';

  final PageStorageService _storage;
  final LocalLogService _logger;
  final DateTime Function() _clock;

  Future<Map<String, ElementsManifestEntry>> load() async {
    final result = await loadWithReport();
    return result.entries;
  }

  /// Loads `sync_elements_state.json`, quarantining corrupt files to
  /// `sync_elements_state.json.corrupt.<timestamp>` and logging via
  /// [LocalLogService] without ever deleting local elements.
  Future<ElementsSyncStateLoadResult> loadWithReport() async {
    final file = await _storage.directories.syncElementsStateFile();
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) {
      return ElementsSyncStateLoadResult(
        entries: <String, ElementsManifestEntry>{},
      );
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        throw const _ElementsStateSchemaException(
          SyncStateCorruptionReason.emptyFile,
          'sync_elements_state.json is empty.',
        );
      }
      final parsed = _parseStateJson(raw);
      if (parsed.skippedEntries.isNotEmpty) {
        final reason =
            'Skipped ${parsed.skippedEntries.length} corrupt element '
            'entr(ies) in sync_elements_state.json: '
            '${parsed.skippedEntries.join('; ')}';
        final quarantinedPath = await _quarantineFile(file);
        if (parsed.entries.isNotEmpty) {
          await save(parsed.entries);
        }
        _logger.log(
          '$reason (quarantined original as '
          '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'}).',
          level: LogLevel.warn,
          source: _logSource,
        );
        return ElementsSyncStateLoadResult(
          entries: parsed.entries,
          wasCorrupted: true,
          quarantinedFilePath: quarantinedPath,
          corruptionReason: reason,
          corruptionReasonCode:
              SyncStateCorruptionReason.partialEntryCorruption,
          skippedEntriesCount: parsed.skippedEntries.length,
        );
      }
      return ElementsSyncStateLoadResult(entries: parsed.entries);
    } on Object catch (e, st) {
      final reasonCode = _classifyError(e);
      _logger.recordError(e, st, context: _logSource);
      final quarantinedPath = await _quarantineFile(file);
      _logger.log(
        'Corrupt sync_elements_state.json quarantined as '
        '${quarantinedPath != null ? p.basename(quarantinedPath) : 'unavailable'} '
        '(reason: ${reasonCode.name}); restarting elements baseline safely.',
        level: LogLevel.warn,
        source: _logSource,
      );
      return ElementsSyncStateLoadResult(
        entries: <String, ElementsManifestEntry>{},
        wasCorrupted: true,
        quarantinedFilePath: quarantinedPath,
        corruptionReason: e.toString(),
        corruptionReasonCode: reasonCode,
      );
    }
  }

  Future<void> save(Map<String, ElementsManifestEntry> entries) async {
    final file = await _storage.directories.syncElementsStateFile();
    final sortedIds = entries.keys.toList()..sort();
    final payload = const JsonEncoder.withIndent('  ')
        .convert(<String, Object?>{
          'schemaVersion': ElementsManifest.currentSchemaVersion,
          'elements': <String, Object?>{
            for (final id in sortedIds) id: entries[id]!.toJson(),
          },
        });
    await _storage.writeStringAtomically(file, payload);
  }

  /// Writes corrupt `elements/manifest.json` bytes to a quarantined diagnostic
  /// file under `<root>/elements/manifest.json.corrupt.<timestamp>` and logs
  /// the event via [LocalLogService] without modifying any local elements.
  Future<String?> quarantineCorruptManifestBytes(
    Uint8List rawBytes, {
    required String reason,
  }) async {
    try {
      final dir = await _storage.directories.elementsDir();
      final basePath = p.join(dir.path, 'manifest.json');
      final stamp = SyncStateStore.formatQuarantineStamp(_clock().toUtc());
      var candidatePath = '$basePath.corrupt.$stamp';
      var counter = 1;
      while (await File(candidatePath).exists()) {
        candidatePath = '$basePath.corrupt.$stamp.$counter';
        counter++;
      }
      final quarantineFile = File(candidatePath);
      await quarantineFile.writeAsBytes(rawBytes, flush: true);
      _logger.log(
        'Quarantined corrupt elements/manifest.json as '
        '${p.basename(quarantineFile.path)}: $reason',
        level: LogLevel.warn,
        source: _logSource,
      );
      return quarantineFile.path;
    } on Object catch (e, st) {
      _logger.recordError(
        e,
        st,
        context: '$_logSource.quarantineCorruptManifestBytes',
      );
      return null;
    }
  }

  static SyncStateCorruptionReason _classifyError(Object error) {
    if (error is _ElementsStateSchemaException) return error.reason;
    if (error is FormatException) return SyncStateCorruptionReason.invalidJson;
    return SyncStateCorruptionReason.readError;
  }

  Future<String?> _quarantineFile(File file) async {
    if (!await file.exists()) return null;
    final stamp = SyncStateStore.formatQuarantineStamp(_clock().toUtc());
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
        context: '$_logSource.quarantine.rename',
      );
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

  static ({
    Map<String, ElementsManifestEntry> entries,
    List<String> skippedEntries,
  })
  _parseStateJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const _ElementsStateSchemaException(
        SyncStateCorruptionReason.invalidSchema,
        'sync_elements_state.json root must be a JSON object.',
      );
    }
    final rawSchema = decoded['schemaVersion'];
    if (rawSchema != null &&
        (rawSchema is! num || !rawSchema.isFinite || rawSchema.toInt() <= 0)) {
      throw const _ElementsStateSchemaException(
        SyncStateCorruptionReason.invalidSchema,
        'sync_elements_state.json has invalid "schemaVersion" field.',
      );
    }
    final rawElements = decoded['elements'];
    if (rawElements is! Map<String, Object?>) {
      throw const _ElementsStateSchemaException(
        SyncStateCorruptionReason.invalidSchema,
        'sync_elements_state.json missing valid "elements" map.',
      );
    }
    final result = <String, ElementsManifestEntry>{};
    final skipped = <String>[];
    for (final entry in rawElements.entries) {
      final value = entry.value;
      if (value is! Map<String, Object?>) {
        skipped.add('${entry.key}: expected JSON object');
        continue;
      }
      try {
        final parsed = ElementsManifestEntry.fromJson(value);
        if (parsed.id != entry.key) {
          skipped.add('${entry.key}: mismatched id "${parsed.id}"');
          continue;
        }
        result[parsed.id] = parsed;
      } on Object catch (e) {
        skipped.add('${entry.key}: $e');
      }
    }
    return (entries: result, skippedEntries: skipped);
  }
}

final class _ElementsStateSchemaException implements Exception {
  const _ElementsStateSchemaException(this.reason, this.message);

  final SyncStateCorruptionReason reason;
  final String message;

  @override
  String toString() => 'FormatException: $message';
}
