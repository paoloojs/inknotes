import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../shared/platform/app_directories.dart';
import '../domain/sync_remote_provider.dart';

/// Local folder-backed [SyncRemoteProvider] designed for Syncthing and
/// user-managed shared folders.
///
/// Strictly confines all paths inside [rootDirectory], blocks `.sqlite*`
/// databases, ignores Syncthing/staging temporary files, and performs atomic
/// `.tmp` + rename writes so external sync daemons never observe partial files.
final class LocalFolderSyncProvider implements SyncRemoteProvider {
  LocalFolderSyncProvider({required this._rootDirectory});

  LocalFolderSyncProvider.fromPath(String path)
    : _rootDirectory = Directory(path);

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
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final targetFile = _resolveSafeFile(relativePath);
    if (!await targetFile.parent.exists()) {
      await targetFile.parent.create(recursive: true);
    }
    final tmpFile = File('${targetFile.path}.tmp');
    await tmpFile.writeAsBytes(bytes, flush: true);
    await _replaceAtomically(tmpFile, targetFile);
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
        fileName.contains('.corrupt.')) {
      return true;
    }
    return false;
  }
}
