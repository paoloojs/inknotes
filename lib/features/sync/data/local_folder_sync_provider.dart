// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../shared/platform/app_directories.dart';
import '../domain/sync_remote_provider.dart';

/// Local folder-backed [ConditionalSyncRemoteProvider] designed for Syncthing
/// and user-managed shared folders.
///
/// Strictly confines all paths inside [rootDirectory], blocks `.sqlite*`
/// databases, ignores Syncthing/staging/sentinel temporary files, and performs
/// atomic `.tmp` + rename writes (guarded by an exclusive `.inklock` sentinel
/// on conditional writes) so external sync daemons never observe partial files.
final class LocalFolderSyncProvider
    implements ConditionalSyncRemoteProvider, StreamingSyncRemoteProvider {
  LocalFolderSyncProvider({required this._rootDirectory});

  LocalFolderSyncProvider.fromPath(String path)
    : _rootDirectory = Directory(path);

  static const Duration _staleSentinelTtl = Duration(seconds: 30);
  static const int _maxSentinelAttempts = 40;
  static final Random _random = Random();

  final Directory _rootDirectory;

  Directory get rootDirectory => _rootDirectory;

  @override
  String get providerId => 'syncthing_folder';

  File _resolveSafeFile(String relativePath) {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (normalized.isEmpty) {
      throw FormatException(
        'Sync relative path must not be empty: "$relativePath"',
      );
    }
    if (normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException(
        'SQLite database files must never be synced: "$relativePath"',
      );
    }
    final candidatePath = p.joinAll(<String>[
      _rootDirectory.path,
      ...p.posix.split(normalized),
    ]);
    if (!p.isWithin(
      p.canonicalize(_rootDirectory.path),
      p.canonicalize(candidatePath),
    )) {
      throw FormatException(
        'Resolved sync file escapes root directory: "$relativePath"',
      );
    }
    return File(candidatePath);
  }

  Directory _resolveSafeDirectory(String prefix) {
    if (prefix.trim().isEmpty) {
      return _rootDirectory;
    }
    final normalized = AppDirectories.normalizeRelativePath(prefix);
    if (normalized.isEmpty) {
      return _rootDirectory;
    }
    if (normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException(
        'SQLite paths are prohibited in sync prefix: "$prefix"',
      );
    }
    final candidatePath = p.joinAll(<String>[
      _rootDirectory.path,
      ...p.posix.split(normalized),
    ]);
    if (!p.isWithin(
      p.canonicalize(_rootDirectory.path),
      p.canonicalize(candidatePath),
    )) {
      throw FormatException(
        'Resolved sync directory escapes root directory: "$prefix"',
      );
    }
    return Directory(candidatePath);
  }

  @override
  Future<SyncConnectionResult> testConnection() async {
    try {
      if (!await _rootDirectory.exists()) {
        await _rootDirectory.create(recursive: true);
      }
      final probe = File(p.join(_rootDirectory.path, '.inknotes_probe'));
      await probe.writeAsString('ok', flush: true);
      if (await probe.exists()) {
        await probe.delete();
      }
      return const SyncConnectionResult(ok: true, message: 'OK');
    } on Object catch (e) {
      return SyncConnectionResult(ok: false, message: e.toString());
    }
  }

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) async {
    final targetDir = _resolveSafeDirectory(prefix);
    if (!await targetDir.exists()) {
      return const <SyncRemoteFile>[];
    }

    final canonicalRoot = p.canonicalize(_rootDirectory.path);
    final results = <SyncRemoteFile>[];

    await for (final entity in targetDir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final canonicalEntity = p.canonicalize(entity.path);
      if (!p.isWithin(canonicalRoot, canonicalEntity)) {
        continue;
      }

      final relRaw = p.relative(entity.path, from: _rootDirectory.path);
      final String relPosix;
      try {
        relPosix = AppDirectories.normalizeRelativePath(relRaw);
      } on FormatException {
        continue;
      }
      if (relPosix.isEmpty || _shouldIgnoreRelativePath(relPosix)) {
        continue;
      }

      final stat = await entity.stat();
      results.add(
        SyncRemoteFile(
          relativePath: relPosix,
          sizeBytes: stat.size,
          modifiedAt: stat.modified.toUtc(),
          etag: '${stat.size}-${stat.modified.millisecondsSinceEpoch}',
        ),
      );
    }

    results.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return results;
  }

  @override
  Future<Uint8List?> downloadFile(String relativePath) async {
    final file = _resolveSafeFile(relativePath);
    if (!await file.exists()) {
      return null;
    }
    return file.readAsBytes();
  }

  @override
  Future<bool> downloadFileToFile(
    String relativePath,
    File destinationFile,
  ) async {
    final sourceFile = _resolveSafeFile(relativePath);
    if (!await sourceFile.exists()) {
      return false;
    }
    if (!await destinationFile.parent.exists()) {
      await destinationFile.parent.create(recursive: true);
    }
    final tmpFile = _uniqueTempFile(destinationFile);
    try {
      await sourceFile.copy(tmpFile.path);
      await _replaceAtomically(tmpFile, destinationFile);
      return true;
    } on Object {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } on FileSystemException {
          // Best-effort cleanup of temp file.
        }
      }
      rethrow;
    }
  }

  @override
  Future<SyncRemoteObject?> downloadFileWithEtag(String relativePath) async {
    final file = _resolveSafeFile(relativePath);
    if (!await file.exists()) {
      return null;
    }
    final bytes = await file.readAsBytes();
    return SyncRemoteObject(bytes: bytes, etag: _computeContentEtag(bytes));
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final targetFile = _resolveSafeFile(relativePath);
    if (!await targetFile.parent.exists()) {
      await targetFile.parent.create(recursive: true);
    }
    final tmpFile = _uniqueTempFile(targetFile);
    await tmpFile.writeAsBytes(bytes, flush: true);
    await _replaceAtomically(tmpFile, targetFile);
  }

  @override
  Future<void> uploadFileFromFile(String relativePath, File sourceFile) async {
    final targetFile = _resolveSafeFile(relativePath);
    if (!await targetFile.parent.exists()) {
      await targetFile.parent.create(recursive: true);
    }
    final tmpFile = _uniqueTempFile(targetFile);
    try {
      await sourceFile.copy(tmpFile.path);
      await _replaceAtomically(tmpFile, targetFile);
    } on Object {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } on FileSystemException {
          // Best-effort cleanup of temp file.
        }
      }
      rethrow;
    }
  }

  @override
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  }) async {
    final targetFile = _resolveSafeFile(relativePath);
    if (!await targetFile.parent.exists()) {
      await targetFile.parent.create(recursive: true);
    }

    final sentinel = await _acquireExclusiveSentinel(targetFile);
    if (sentinel == null) {
      return false;
    }
    try {
      final exists = await targetFile.exists();
      if (ifNoneMatch && exists) {
        return false;
      }
      if (ifMatchEtag != null) {
        if (!exists) return false;
        final currentBytes = await targetFile.readAsBytes();
        final currentEtag = _computeContentEtag(currentBytes);
        if (currentEtag != ifMatchEtag.trim()) {
          return false;
        }
      }
      final tmpFile = _uniqueTempFile(targetFile);
      await tmpFile.writeAsBytes(bytes, flush: true);
      await _replaceAtomically(tmpFile, targetFile);
      return true;
    } finally {
      try {
        if (await sentinel.exists()) {
          await sentinel.delete();
        }
      } on FileSystemException {
        // Best-effort cleanup of exclusive sentinel; stale TTL recovers orphans.
      }
    }
  }

  static String _computeContentEtag(Uint8List bytes) =>
      '"${sha256.convert(bytes)}"';

  static File _uniqueTempFile(File targetFile) {
    final nonce = _random.nextInt(1 << 20).toRadixString(16);
    return File(
      '${targetFile.path}.${DateTime.now().microsecondsSinceEpoch}.$nonce.tmp',
    );
  }

  Future<File?> _acquireExclusiveSentinel(File targetFile) async {
    final sentinel = File('${targetFile.path}.inklock');
    for (var attempt = 0; attempt < _maxSentinelAttempts; attempt++) {
      try {
        await sentinel.create(exclusive: true);
        return sentinel;
      } on FileSystemException {
        try {
          if (await sentinel.exists()) {
            final stat = await sentinel.stat();
            final age = DateTime.now().difference(stat.modified);
            if (age > _staleSentinelTtl) {
              await sentinel.delete();
              continue;
            }
          }
        } on FileSystemException {
          // Concurrent holder deleted or rotated the sentinel; retry below.
        }
        final delayMs = (attempt + 1) * 5;
        await Future<void>.delayed(
          Duration(milliseconds: delayMs > 50 ? 50 : delayMs),
        );
      }
    }
    return null;
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    final file = _resolveSafeFile(relativePath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _replaceAtomically(File tmpFile, File targetFile) async {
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

  static bool _shouldIgnoreRelativePath(String relPosix) {
    final lower = relPosix.toLowerCase();
    if (lower.contains('.sqlite')) return true;

    final segments = p.posix.split(relPosix);
    for (final segment in segments) {
      final segLower = segment.toLowerCase();
      if (segLower.startsWith('.syncthing.') ||
          segLower == '.stversions' ||
          segLower == '.stfolder' ||
          segLower == '.stignore' ||
          segLower == '.inknotes_probe') {
        return true;
      }
    }

    final fileName = segments.last.toLowerCase();
    if (fileName.endsWith('.tmp') ||
        fileName.endsWith('.bak') ||
        fileName.endsWith('.inklock') ||
        fileName.contains('.corrupt.')) {
      return true;
    }
    return false;
  }
}
