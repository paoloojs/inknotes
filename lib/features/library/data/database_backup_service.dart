// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../../shared/platform/atomic_file_io.dart';
import 'local_database.dart';

/// Metadata for a verified local SQLite backup snapshot.
final class DatabaseBackupInfo {
  const DatabaseBackupInfo({
    required this.file,
    required this.createdAt,
    required this.sizeBytes,
  });

  final File file;
  final DateTime createdAt;
  final int sizeBytes;
}

/// Automatic local SQLite backup manager with header + `PRAGMA quick_check`
/// validation, atomic file placement, and retention rotation.
///
/// Uses SQLite's online `VACUUM INTO` statement when writing from a live
/// [LocalDatabase] so WAL transactions are safely folded into a single
/// consistent snapshot without blocking the UI. If `VACUUM INTO` fails, runs
/// `PRAGMA wal_checkpoint(TRUNCATE)` before falling back to a raw file copy.
final class DatabaseBackupService {
  DatabaseBackupService({
    required this._database,
    required this._directories,
    this.backupInterval = const Duration(hours: 6),
    this.maxBackups = 5,
    this.maxCheckpointAttempts = 4,
    this.checkpointRetryDelay = const Duration(milliseconds: 25),
    DateTime Function()? clock,
    LocalLogService? logService,
    this._vacuumIntoRunner,
    this._walCheckpointRunner,
  }) : _clock = clock ?? DateTime.now,
       _logService = logService ?? LocalLogService.instance;

  static const String _filePrefix = 'library_backup_';
  static const String _fileSuffix = '.sqlite';
  static const List<int> _sqliteHeader = <int>[
    0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
    0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
  ];

  final LocalDatabase _database;
  final AppDirectories _directories;
  final Duration backupInterval;
  final int maxBackups;
  final int maxCheckpointAttempts;
  final Duration checkpointRetryDelay;
  final DateTime Function() _clock;
  final LocalLogService _logService;
  final Future<void> Function(String escapedTempPath)? _vacuumIntoRunner;
  final Future<({int busy, int log, int checkpointed})?> Function()?
  _walCheckpointRunner;
  Future<void> _backupQueue = Future<void>.value();

  /// Creates a new backup if [force] is true or if no valid backup has been
  /// created within [backupInterval]. Serialized via an in-memory queue so
  /// concurrent calls never collide on temporary files. Automatically rotates
  /// backups older than [maxBackups] without repeating `PRAGMA quick_check`.
  Future<DatabaseBackupInfo?> createBackupIfDue({bool force = false}) {
    final completer = Completer<DatabaseBackupInfo?>();
    _backupQueue = _backupQueue.then((_) async {
      try {
        completer.complete(await _createBackupIfDueLocked(force: force));
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<DatabaseBackupInfo?> _createBackupIfDueLocked({
    required bool force,
  }) async {
    final existing = await listValidBackups();
    final now = _clock();

    if (!force && existing.isNotEmpty) {
      final elapsed = now.difference(existing.first.createdAt);
      if (elapsed < backupInterval) {
        return null;
      }
    }

    final backupsDir = await _directories.backupsDir();
    final stamp = now.toUtc().millisecondsSinceEpoch;
    final finalName = '$_filePrefix$stamp$_fileSuffix';
    final finalFile = File(p.join(backupsDir.path, finalName));
    final tmpFile = AtomicFileIo.createUniqueTempFile(finalFile);

    await _deleteFileAndSidecars(tmpFile);

    try {
      final escapedPath = tmpFile.path.replaceAll("'", "''");
      final customVacuum = _vacuumIntoRunner;
      if (customVacuum != null) {
        await customVacuum(escapedPath);
      } else {
        await _database.customStatement("VACUUM INTO '$escapedPath';");
      }
    } catch (vacuumError) {
      _logService.log(
        'VACUUM INTO failed ($vacuumError); falling back to WAL-checkpointed '
        'file copy.',
        level: LogLevel.warn,
        source: 'DatabaseBackupService',
      );

      // Discard any partial temp file left behind by a failed VACUUM INTO.
      await _deleteFileAndSidecars(tmpFile);

      final checkpointComplete = await _runTruncateCheckpointWithRetry();
      if (!checkpointComplete) {
        _logService.log(
          'Aborting fallback SQLite backup copy because WAL checkpoint did '
          'not complete cleanly (busy or uncheckpointed frames remaining).',
          level: LogLevel.warn,
          source: 'DatabaseBackupService',
        );
        return null;
      }

      final dbFile = await _directories.databaseFile();
      if (!await dbFile.exists()) return null;
      await dbFile.copy(tmpFile.path);
    }

    if (!await validateBackupFile(tmpFile)) {
      await _deleteFileAndSidecars(tmpFile);
      return null;
    }

    await _deleteSidecars(tmpFile);

    try {
      await AtomicFileIo.replaceFile(tmpFile, finalFile);
    } finally {
      await _deleteFileAndSidecars(tmpFile);
    }

    final stat = await finalFile.stat();
    final createdInfo = DatabaseBackupInfo(
      file: finalFile,
      createdAt: now,
      sizeBytes: stat.size,
    );

    final combinedValid = <DatabaseBackupInfo>[
      createdInfo,
      for (final backup in existing)
        if (backup.file.path != finalFile.path) backup,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await _rotateOldBackups(combinedValid);

    return createdInfo;
  }

  Future<bool> _runTruncateCheckpointWithRetry() async {
    final attempts = maxCheckpointAttempts < 1 ? 1 : maxCheckpointAttempts;
    for (var attempt = 0; attempt < attempts; attempt++) {
      try {
        final result = await _executeWalCheckpointTruncate();
        if (result != null &&
            result.busy == 0 &&
            result.log == result.checkpointed) {
          return true;
        }
        _logService.log(
          'PRAGMA wal_checkpoint(TRUNCATE) incomplete '
          '(attempt ${attempt + 1}/$attempts: '
          'busy=${result?.busy}, log=${result?.log}, '
          'checkpointed=${result?.checkpointed}).',
          level: LogLevel.warn,
          source: 'DatabaseBackupService',
        );
      } catch (checkpointError, checkpointStack) {
        _logService.recordError(
          checkpointError,
          checkpointStack,
          context: 'DatabaseBackupService.walCheckpoint',
        );
      }
      if (attempt + 1 < attempts && checkpointRetryDelay > Duration.zero) {
        await Future<void>.delayed(checkpointRetryDelay * (1 << attempt));
      }
    }
    return false;
  }

  Future<({int busy, int log, int checkpointed})?>
  _executeWalCheckpointTruncate() async {
    final customRunner = _walCheckpointRunner;
    if (customRunner != null) {
      return customRunner();
    }
    final rows = await _database
        .customSelect('PRAGMA wal_checkpoint(TRUNCATE);')
        .get();
    if (rows.isEmpty) return null;
    final rowData = rows.first.data;
    final values = rowData.values.toList();
    int? asInt(Object? raw) =>
        raw is int ? raw : (raw is num ? raw.toInt() : null);
    final busy = asInt(
      rowData['busy'] ?? (values.isNotEmpty ? values[0] : null),
    );
    final log = asInt(rowData['log'] ?? (values.length > 1 ? values[1] : null));
    final checkpointed = asInt(
      rowData['checkpointed'] ?? (values.length > 2 ? values[2] : null),
    );
    if (busy == null || log == null || checkpointed == null) return null;
    return (busy: busy, log: log, checkpointed: checkpointed);
  }

  /// Lists all valid local backup snapshots ordered newest-first.
  Future<List<DatabaseBackupInfo>> listValidBackups() async {
    final backupsDir = await _directories.backupsDir();
    if (!await backupsDir.exists()) return const <DatabaseBackupInfo>[];

    final valid = <DatabaseBackupInfo>[];
    await for (final entity in backupsDir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.startsWith(_filePrefix) || !name.endsWith(_fileSuffix)) {
        continue;
      }
      if (!await validateBackupFile(entity)) continue;

      final stat = await entity.stat();
      final tsPart = name.substring(
        _filePrefix.length,
        name.length - _fileSuffix.length,
      );
      final millis = int.tryParse(tsPart);
      final createdAt = millis != null
          ? DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toLocal()
          : stat.modified;

      valid.add(
        DatabaseBackupInfo(
          file: entity,
          createdAt: createdAt,
          sizeBytes: stat.size,
        ),
      );
    }

    valid.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return valid;
  }

  /// Validates that [file] has a valid SQLite 3 header and passes
  /// `PRAGMA quick_check` with a single `'ok'` row.
  Future<bool> validateBackupFile(File file) async {
    if (!await _hasValidSqliteHeader(file)) {
      _logService.log(
        'Rejected SQLite backup "${p.basename(file.path)}": invalid or missing '
        'SQLite file header.',
        level: LogLevel.error,
        source: 'DatabaseBackupService',
      );
      return false;
    }

    return _passesQuickCheck(file);
  }

  Future<void> _rotateOldBackups(List<DatabaseBackupInfo> validBackups) async {
    if (validBackups.length <= maxBackups) return;
    for (final stale in validBackups.skip(maxBackups)) {
      if (await stale.file.exists()) {
        await stale.file.delete();
      }
    }
  }

  Future<bool> _passesQuickCheck(File file) async {
    final executor = NativeDatabase(
      file,
      enableMigrations: false,
      cachePreparedStatements: false,
      setup: (rawDb) {
        rawDb.execute('PRAGMA query_only = ON;');
      },
    );
    try {
      await executor.ensureOpen(const _BackupVerificationUser());
      final rows = await executor.runSelect(
        'PRAGMA quick_check;',
        const <Object?>[],
      );
      if (rows.length != 1 || rows.first.length != 1) {
        final summary = rows
            .map((row) => row.values.join(', '))
            .where((line) => line.isNotEmpty)
            .join(' | ');
        _logService.log(
          'SQLite PRAGMA quick_check failed for "${p.basename(file.path)}": '
          '${summary.isEmpty ? 'empty result' : summary}',
          level: LogLevel.error,
          source: 'DatabaseBackupService',
        );
        return false;
      }

      final result = rows.first.values.first;
      final isOk = result is String && result.trim().toLowerCase() == 'ok';
      if (!isOk) {
        _logService.log(
          'SQLite PRAGMA quick_check failed for "${p.basename(file.path)}": '
          '$result',
          level: LogLevel.error,
          source: 'DatabaseBackupService',
        );
      }
      return isOk;
    } catch (error, stackTrace) {
      _logService.recordError(
        error,
        stackTrace,
        context: 'DatabaseBackupService.quickCheck(${p.basename(file.path)})',
      );
      return false;
    } finally {
      try {
        await executor.close();
      } catch (closeError, closeStack) {
        _logService.recordError(
          closeError,
          closeStack,
          context: 'DatabaseBackupService.quickCheckClose',
        );
      }
    }
  }

  static Future<void> _deleteSidecars(File baseFile) async {
    for (final suffix in const <String>['-wal', '-shm']) {
      final sidecar = File('${baseFile.path}$suffix');
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
  }

  static Future<void> _deleteFileAndSidecars(File file) async {
    await _deleteSidecars(file);
    if (await file.exists()) {
      await file.delete();
    }
  }

  static Future<bool> _hasValidSqliteHeader(File file) async {
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len < _sqliteHeader.length) return false;
    final raf = await file.open();
    try {
      final header = await raf.read(_sqliteHeader.length);
      if (header.length < _sqliteHeader.length) return false;
      for (var i = 0; i < _sqliteHeader.length; i++) {
        if (header[i] != _sqliteHeader[i]) return false;
      }
      return true;
    } finally {
      await raf.close();
    }
  }
}

final class _BackupVerificationUser implements QueryExecutorUser {
  const _BackupVerificationUser();

  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}
