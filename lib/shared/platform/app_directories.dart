import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Platform-agnostic root paths for persistent local app storage.
///
/// Layout under `<AppSupportDir>/ink_notes/`:
/// - `library.sqlite`
/// - `preferences.json`
/// - `backups/library_backup_<timestamp>.sqlite`
/// - `notebooks/<notebook_id>/source.pdf`
/// - `notebooks/<notebook_id>/pages/<page_id>.ink`
final class AppDirectories {
  AppDirectories({this._overrideRootDir});

  final Directory? _overrideRootDir;
  Directory? _cachedRoot;

  Future<Directory> rootDir() async {
    if (_cachedRoot != null) return _cachedRoot!;
    final dir = _overrideRootDir ??
        Directory(
          p.join((await getApplicationSupportDirectory()).path, 'ink_notes'),
        );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedRoot = dir;
    return dir;
  }

  Future<File> databaseFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'library.sqlite'));
  }

  Future<File> preferencesFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'preferences.json'));
  }

  Future<Directory> backupsDir() async {
    final root = await rootDir();
    final dir = Directory(p.join(root.path, 'backups'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> notebooksDir() async {
    final root = await rootDir();
    final dir = Directory(p.join(root.path, 'notebooks'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> notebookDir(String notebookId) async {
    final base = await notebooksDir();
    final dir = Directory(p.join(base.path, notebookId));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> notebookPagesDir(String notebookId) async {
    final nbDir = await notebookDir(notebookId);
    final dir = Directory(p.join(nbDir.path, 'pages'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> notebookAssetsDir(String notebookId) async {
    final nbDir = await notebookDir(notebookId);
    final dir = Directory(p.join(nbDir.path, 'assets'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Normalizes a persisted relative path to canonical POSIX `/` separators,
  /// ensuring cross-platform compatibility between Windows and Android/Unix.
  static String normalizeRelativePath(String relPath) {
    final segments = relPath
        .split(RegExp(r'[/\\]+'))
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    if (segments.isEmpty) return '';
    return p.posix.joinAll(segments);
  }

  /// Resolves a persisted relative path (accepting both canonical POSIX `/`
  /// and legacy Windows `\` separators) into an absolute [File] under [rootDir].
  Future<File> resolveRelativeFile(String relPath) async {
    final root = await rootDir();
    final normalized = normalizeRelativePath(relPath);
    if (normalized.isEmpty) {
      return File(root.path);
    }
    return File(p.joinAll(<String>[root.path, ...p.posix.split(normalized)]));
  }
}
