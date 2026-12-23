// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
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
    DateTime Function()? clock,
    LocalLogService? logService,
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
  final DateTime Function() _clock;
  final LocalLogService _logService;

  /// Creates a new backup if [force] is true or if no valid backup has been
  /// created within [backupInterval]. Automatically rotates backups older than
  /// [maxBackups].
  Future<DatabaseBackupInfo?> createBackupIfDue({bool force = false}) async {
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
    final tmpFile = File(p.join(backupsDir.path, '$finalName.tmp'));
    final finalFile = File(p.join(backupsDir.path, finalName));

    await _deleteFileAndSidecars(tmpFile);

    try {
      final escapedPath = tmpFile.path.replaceAll("'", "''");
      await _database.customStatement("VACUUM INTO '$escapedPath';");
    } catch (vacuumError) {
      _logService.log(
        'VACUUM INTO failed ($vacuumError); falling back to WAL-checkpointed '
        'file copy.',
        level: LogLevel.warn,
        source: 'DatabaseBackupService',
      );

      // Flush WAL frames into the main SQLite file before copying so the
      // fallback snapshot does not miss committed WAL transactions.
      try {
        final checkpointRows = await _database
            .customSelect('PRAGMA wal_checkpoint(TRUNCATE);')
            .get();
        if (checkpointRows.isNotEmpty) {
          final rowData = checkpointRows.first.data;
          final busy =
              rowData['busy'] ??
              (rowData.isNotEmpty ? rowData.values.first : null);
          if (busy is int && busy != 0) {
            _logService.log(
              'PRAGMA wal_checkpoint(TRUNCATE) reported busy=$busy before '
              'fallback backup copy.',
              level: LogLevel.warn,
              source: 'DatabaseBackupService',
            );
          }
        }
      } catch (checkpointError, checkpointStack) {
        _logService.recordError(
          checkpointError,
          checkpointStack,
          context: 'DatabaseBackupService.walCheckpoint',
        );
      }

      // Discard any partial temp file left behind by a failed VACUUM INTO.
      await _deleteFileAndSidecars(tmpFile);

      final dbFile = await _directories.databaseFile();
      if (!await dbFile.exists()) return null;
      await dbFile.copy(tmpFile.path);
    }

    if (!await validateBackupFile(tmpFile)) {
      await _deleteFileAndSidecars(tmpFile);
      return null;
    }

    await _deleteSidecars(tmpFile);

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    await tmpFile.rename(finalFile.path);

    await _rotateOldBackups();

    final stat = await finalFile.stat();
    return DatabaseBackupInfo(
      file: finalFile,
      createdAt: now,
      sizeBytes: stat.size,
    );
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

  Future<void> _rotateOldBackups() async {
    final backups = await listValidBackups();
    if (backups.length <= maxBackups) return;
    for (final stale in backups.skip(maxBackups)) {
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
