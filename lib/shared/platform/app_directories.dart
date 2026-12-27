// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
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
    final dir =
        _overrideRootDir ??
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

  Future<File> syncPreferencesFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'sync_preferences.json'));
  }

  Future<File> syncStateFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'sync_state.json'));
  }

  Future<File> syncTombstonesFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'sync_tombstones.json'));
  }

  Future<File> syncElementsStateFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'sync_elements_state.json'));
  }

  Future<File> syncElementsTombstonesFile() async {
    final root = await rootDir();
    return File(p.join(root.path, 'sync_elements_tombstones.json'));
  }

  Future<Directory> elementsDir() async {
    final root = await rootDir();
    final dir = Directory(p.join(root.path, 'elements'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> backupsDir() async {
    final root = await rootDir();
    final dir = Directory(p.join(root.path, 'backups'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> certsDir() async {
    final root = await rootDir();
    final dir = Directory(p.join(root.path, 'certs'));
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

  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:');
  static final RegExp _separatorPattern = RegExp(r'[/\\]+');

  Future<Directory> notebookDir(String notebookId) async {
    final normalizedId = normalizeRelativePath(notebookId);
    if (normalizedId.isEmpty ||
        normalizedId.contains('/') ||
        notebookId.contains('/') ||
        notebookId.contains(r'\')) {
      throw FormatException('Invalid notebookId: "$notebookId"');
    }
    final base = await notebooksDir();
    final candidatePath = p.join(base.path, normalizedId);
    if (!p.isWithin(p.canonicalize(base.path), p.canonicalize(candidatePath))) {
      throw FormatException(
        'Resolved notebook directory escapes notebooks root: "$notebookId"',
      );
    }
    final dir = Directory(candidatePath);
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
  /// ensuring cross-platform compatibility between Windows and Android/Unix
  /// while rejecting path-traversal, absolute, drive-prefixed, or NUL paths.
  static String normalizeRelativePath(String relPath) {
    if (relPath.contains('\u0000')) {
      throw FormatException(
        'Relative path must not contain NUL bytes: "$relPath"',
      );
    }
    if (_windowsDrivePrefix.hasMatch(relPath)) {
      throw FormatException(
        'Relative path must not start with a drive letter: "$relPath"',
      );
    }
    if (relPath.startsWith('/') || relPath.startsWith(r'\')) {
      throw FormatException('Relative path must not be absolute: "$relPath"');
    }
    final segments = <String>[];
    for (final segment in relPath.split(_separatorPattern)) {
      if (segment == '..') {
        throw FormatException(
          'Relative path must not contain parent traversal (".."): "$relPath"',
        );
      }
      if (segment.isEmpty || segment == '.') {
        continue;
      }
      segments.add(segment);
    }
    if (segments.isEmpty) return '';
    return p.posix.joinAll(segments);
  }

  /// Resolves a persisted relative path (accepting both canonical POSIX `/`
  /// and legacy Windows `\` separators) into an absolute [File] under [rootDir].
  ///
  /// Throws [FormatException] if [relPath] is absolute, contains `..`
  /// traversal, drive prefixes, NUL bytes, or resolves outside [rootDir].
  Future<File> resolveRelativeFile(String relPath) async {
    final normalized = normalizeRelativePath(relPath);
    final root = await rootDir();
    if (normalized.isEmpty) {
      return File(root.path);
    }
    final candidatePath = p.joinAll(<String>[
      root.path,
      ...p.posix.split(normalized),
    ]);
    if (!p.isWithin(p.canonicalize(root.path), p.canonicalize(candidatePath))) {
      throw FormatException('Resolved path escapes storage root: "$relPath"');
    }
    return File(candidatePath);
  }
}
