import 'dart:io';

import 'package:path/path.dart' as p;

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

/// Automatic local SQLite backup manager with header validation, atomic file
/// placement, and retention rotation.
///
/// Uses SQLite's online `VACUUM INTO` statement when writing from a live
/// [LocalDatabase] so WAL transactions are safely folded into a single
/// consistent snapshot without blocking the UI.
final class DatabaseBackupService {
  DatabaseBackupService({
    required this._database,
    required this._directories,
    this.backupInterval = const Duration(hours: 6),
    this.maxBackups = 5,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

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

    if (await tmpFile.exists()) {
      await tmpFile.delete();
    }

    try {
      final escapedPath = tmpFile.path.replaceAll("'", "''");
      await _database.customStatement("VACUUM INTO '$escapedPath';");
    } catch (_) {
      // Fallback: copy raw sqlite file if VACUUM INTO is unavailable.
      final dbFile = await _directories.databaseFile();
      if (!await dbFile.exists()) return null;
      await dbFile.copy(tmpFile.path);
    }

    if (!await _isValidSqliteFile(tmpFile)) {
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
      return null;
    }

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
      if (!await _isValidSqliteFile(entity)) continue;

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

  Future<void> _rotateOldBackups() async {
    final backups = await listValidBackups();
    if (backups.length <= maxBackups) return;
    for (final stale in backups.skip(maxBackups)) {
      if (await stale.file.exists()) {
        await stale.file.delete();
      }
    }
  }

  static Future<bool> _isValidSqliteFile(File file) async {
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
