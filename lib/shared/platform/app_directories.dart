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
  static final RegExp _windowsReservedDeviceName = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
    caseSensitive: false,
  );

  static bool _containsControlChar(String value) {
    for (var i = 0; i < value.length; i++) {
      if (value.codeUnitAt(i) < 0x20) return true;
    }
    return false;
  }

  /// Validates a single non-empty path segment against cross-platform and
  /// Windows NTFS hazards (`:`, ASCII control characters `< 0x20`, trailing
  /// dots/spaces, and reserved Windows device names with or without extension).
  static void validatePathSegment(
    String segment, {
    String label = 'path segment',
  }) {
    if (segment.isEmpty || segment == '.' || segment == '..') {
      throw FormatException('Invalid $label: "$segment"');
    }
    if (segment.contains('/') || segment.contains(r'\')) {
      throw FormatException('$label must not contain separators: "$segment"');
    }
    if (_containsControlChar(segment)) {
      throw FormatException(
        '$label must not contain control characters: "$segment"',
      );
    }
    if (segment.contains(':')) {
      throw FormatException('$label must not contain ":": "$segment"');
    }
    if (segment.endsWith('.') || segment.endsWith(' ')) {
      throw FormatException(
        '$label must not end with a dot or space: "$segment"',
      );
    }
    if (_windowsReservedDeviceName.hasMatch(segment)) {
      throw FormatException(
        '$label must not use a reserved Windows device name: "$segment"',
      );
    }
  }

  /// Validates that [value] is a canonical, safe single-segment identifier
  /// suitable for notebook IDs, page IDs, and asset filenames.
  static String validateSingleSegment(
    String value, {
    String label = 'identifier',
  }) {
    validatePathSegment(value, label: label);
    final normalized = normalizeRelativePath(value);
    if (normalized != value || normalized.contains('/')) {
      throw FormatException('Invalid $label: "$value"');
    }
    return normalized;
  }

  Future<Directory> notebookDir(String notebookId) async {
    final normalizedId = validateSingleSegment(notebookId, label: 'notebookId');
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
  /// while rejecting path-traversal, absolute, drive-prefixed, NTFS ADS (`:`),
  /// control characters (`< 0x20`), trailing dots/spaces, and Windows reserved
  /// device names.
  static String normalizeRelativePath(String relPath) {
    if (_containsControlChar(relPath)) {
      throw FormatException(
        'Relative path must not contain control characters: "$relPath"',
      );
    }
    if (_windowsDrivePrefix.hasMatch(relPath) || relPath.contains(':')) {
      throw FormatException(
        'Relative path must not contain drive letters or ":": "$relPath"',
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
      validatePathSegment(segment, label: 'relative path segment');
      segments.add(segment);
    }
    if (segments.isEmpty) return '';
    return p.posix.joinAll(segments);
  }

  /// Resolves a persisted relative path (accepting both canonical POSIX `/`
  /// and legacy Windows `\` separators) into an absolute [File] under [rootDir].
  ///
  /// Throws [FormatException] if [relPath] is empty/root-only, absolute,
  /// contains `..` traversal, drive prefixes, NTFS ADS (`:`), control chars,
  /// reserved Windows device names, or resolves outside [rootDir].
  Future<File> resolveRelativeFile(String relPath) async {
    final normalized = normalizeRelativePath(relPath);
    if (normalized.isEmpty) {
      throw FormatException(
        'Relative path must not be empty or refer to storage root: "$relPath"',
      );
    }
    final root = await rootDir();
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
