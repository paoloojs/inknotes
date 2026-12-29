// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/logging/local_log_service.dart';

/// Shared per-path mutex and crash-safe atomic file writer using unique
/// `<target>.<nonce>.tmp` staging files, optional `.bak` snapshots, and
/// Windows-safe rename/copy fallback.
abstract final class AtomicFileIo {
  static final Map<String, Future<void>> _locks = <String, Future<void>>{};
  static int _nonceCounter = 0;

  /// Canonical case-normalized path key for locking and path comparisons.
  static String canonicalPathKey(String filePath) {
    final canonical = p.canonicalize(filePath);
    return Platform.isWindows ? canonical.toLowerCase() : canonical;
  }

  /// Waits for any currently in-flight exclusive operation on [target] to
  /// finish without acquiring a new exclusive lock.
  static Future<void> waitForPendingLock(File target) async {
    final prev = _locks[canonicalPathKey(target.path)];
    if (prev != null) {
      try {
        await prev;
      } catch (_) {
        // Intentional: lock holder observes its own error.
      }
    }
  }

  /// Serializes asynchronous critical sections targeting the same canonical
  /// [target] path, eliminating concurrent `.tmp`/`.bak`/rename races.
  static Future<T> runSynchronized<T>(
    File target,
    Future<T> Function() action,
  ) async {
    final key = canonicalPathKey(target.path);
    final prev = _locks[key];
    final completer = Completer<void>();
    final current = completer.future;
    _locks[key] = current;
    if (prev != null) {
      try {
        await prev;
      } catch (_) {
        // Intentional: prior caller observes its own error; next queued op proceeds.
      }
    }
    try {
      return await action();
    } finally {
      if (identical(_locks[key], current)) {
        unawaited(_locks.remove(key));
      }
      completer.complete();
    }
  }

  /// Returns a collision-free temporary staging file `<target>.<nonce>.tmp`.
  static File createUniqueTempFile(File target) {
    final nonce = '${DateTime.now().microsecondsSinceEpoch}_${++_nonceCounter}';
    return File('${target.path}.$nonce.tmp');
  }

  /// Returns `true` if [candidateFileName] is a legacy `<target>.tmp` or
  /// nonce-tagged `<target>.<nonce>.tmp` staging file for [targetFileName]
  /// (excluding `.bak.*.tmp` and `.corrupt.*` files).
  static bool isTempFileForTarget(
    String candidateFileName,
    String targetFileName,
  ) {
    final lowerCandidate = Platform.isWindows
        ? candidateFileName.toLowerCase()
        : candidateFileName;
    final lowerTarget = Platform.isWindows
        ? targetFileName.toLowerCase()
        : targetFileName;
    if (lowerCandidate == '$lowerTarget.tmp') return true;
    if (!lowerCandidate.startsWith('$lowerTarget.') ||
        !lowerCandidate.endsWith('.tmp')) {
      return false;
    }
    final middle = lowerCandidate.substring(
      lowerTarget.length + 1,
      lowerCandidate.length - 4,
    );
    if (middle.isEmpty ||
        middle == 'bak' ||
        middle.startsWith('bak.') ||
        middle.startsWith('corrupt.')) {
      return false;
    }
    return !middle.contains('.');
  }

  /// Lists legacy `<target>.tmp` and crash-leftover `<target>.<nonce>.tmp`
  /// files in [target]'s parent directory, newest modified first.
  static Future<List<File>> listOrphanTempFiles(File target) async {
    final parent = target.parent;
    if (!parent.existsSync()) return const <File>[];
    final targetName = p.basename(target.path);
    final List<FileSystemEntity> entities;
    try {
      entities = parent.listSync(followLinks: false);
    } on FileSystemException {
      return const <File>[];
    }
    final candidates = <({File file, DateTime modified})>[];
    for (final entity in entities) {
      if (entity is! File) continue;
      if (!isTempFileForTarget(p.basename(entity.path), targetName)) continue;
      DateTime modified;
      try {
        modified = entity.statSync().modified;
      } on FileSystemException {
        modified = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      }
      candidates.add((file: entity, modified: modified));
    }
    candidates.sort((a, b) => b.modified.compareTo(a.modified));
    return <File>[for (final c in candidates) c.file];
  }

  /// Atomically writes [bytes] to [targetFile] using a unique staging file,
  /// optional `.bak` snapshot, and guaranteed `finally` temp cleanup.
  ///
  /// Caller must hold [runSynchronized] (or an equivalent lock) on [targetFile].
  static Future<void> writeBytesAtomicallyUnlocked(
    File targetFile,
    List<int> bytes, {
    bool createBackup = true,
    required String logSource,
  }) async {
    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final tmpFile = createUniqueTempFile(targetFile);
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      if (createBackup) {
        await createBackupIfExistsUnlocked(targetFile, logSource: logSource);
      }
      await replaceFile(tmpFile, targetFile);
    } finally {
      await deleteBestEffort(tmpFile, logSource: logSource);
    }
  }

  /// Atomically writes UTF-8 [content] to [targetFile] (caller holds lock).
  static Future<void> writeStringAtomicallyUnlocked(
    File targetFile,
    String content, {
    bool createBackup = true,
    required String logSource,
  }) => writeBytesAtomicallyUnlocked(
    targetFile,
    utf8.encode(content),
    createBackup: createBackup,
    logSource: logSource,
  );

  /// Creates/updates `<targetFile>.bak` atomically via a unique temp file.
  static Future<void> createBackupIfExistsUnlocked(
    File targetFile, {
    required String logSource,
  }) async {
    if (!await targetFile.exists()) return;
    final bakFile = File('${targetFile.path}.bak');
    final bakTmp = createUniqueTempFile(bakFile);
    try {
      await targetFile.copy(bakTmp.path);
      await replaceFile(bakTmp, bakFile);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: '$logSource.createBackupIfExists(${targetFile.path})',
      );
    } finally {
      await deleteBestEffort(bakTmp, logSource: logSource);
    }
  }

  /// Replaces [targetFile] with [tmpFile] using rename with Windows-safe
  /// delete+rename and copy+delete fallbacks.
  static Future<void> replaceFile(File tmpFile, File targetFile) async {
    try {
      await tmpFile.rename(targetFile.path);
    } on FileSystemException {
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      try {
        await tmpFile.rename(targetFile.path);
      } on FileSystemException {
        await tmpFile.copy(targetFile.path);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
    }
  }

  /// Deletes [file] if present, logging any unexpected cleanup error.
  static Future<void> deleteBestEffort(
    File file, {
    required String logSource,
  }) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      LocalLogService.instance.log(
        'Failed to clean up temp file: $e',
        level: LogLevel.warn,
        source: logSource,
      );
    }
  }
}
