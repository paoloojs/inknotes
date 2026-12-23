// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';

/// Display layout mode for the Library screen.
enum LibraryViewMode {
  grid,
  list;

  static LibraryViewMode fromStorageName(String? value) {
    if (value == null) return LibraryViewMode.grid;
    for (final mode in LibraryViewMode.values) {
      if (mode.name == value) return mode;
    }
    return LibraryViewMode.grid;
  }
}

/// User-configurable Library presentation preferences persisted locally.
final class LibraryPreferences {
  const LibraryPreferences({
    this.viewMode = LibraryViewMode.grid,
    this.keepFoldersOnTop = true,
  });

  final LibraryViewMode viewMode;
  final bool keepFoldersOnTop;

  LibraryPreferences copyWith({
    LibraryViewMode? viewMode,
    bool? keepFoldersOnTop,
  }) => LibraryPreferences(
    viewMode: viewMode ?? this.viewMode,
    keepFoldersOnTop: keepFoldersOnTop ?? this.keepFoldersOnTop,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'viewMode': viewMode.name,
    'keepFoldersOnTop': keepFoldersOnTop,
  };

  factory LibraryPreferences.fromJson(Map<String, Object?> json) {
    final rawViewMode = json['viewMode'];
    final rawKeepFoldersOnTop = json['keepFoldersOnTop'];
    return LibraryPreferences(
      viewMode: LibraryViewMode.fromStorageName(
        rawViewMode is String ? rawViewMode : null,
      ),
      keepFoldersOnTop: rawKeepFoldersOnTop is bool
          ? rawKeepFoldersOnTop
          : true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryPreferences &&
          runtimeType == other.runtimeType &&
          viewMode == other.viewMode &&
          keepFoldersOnTop == other.keepFoldersOnTop;

  @override
  int get hashCode => Object.hash(viewMode, keepFoldersOnTop);
}

/// Lightweight atomic JSON persistence for [LibraryPreferences] stored at
/// `<root>/library_preferences.json`, isolated from `settings.json` and
/// `preferences.json`.
class LibraryPreferencesStore {
  const LibraryPreferencesStore({required this._directories});

  static const int currentVersion = 1;
  static const String fileName = 'library_preferences.json';

  final AppDirectories _directories;

  Future<File> _preferencesFile() async {
    final root = await _directories.rootDir();
    return File(p.join(root.path, fileName));
  }

  /// Loads persisted library preferences or returns defaults on any error.
  Future<LibraryPreferences> load() async {
    try {
      final file = await _preferencesFile();
      if (!await file.exists()) {
        return const LibraryPreferences();
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return const LibraryPreferences();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return const LibraryPreferences();
      }
      return LibraryPreferences.fromJson(decoded);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'LibraryPreferencesStore.load',
      );
      return const LibraryPreferences();
    }
  }

  /// Atomically writes [prefs] to `<root>/library_preferences.json` via
  /// temp-file swap.
  Future<void> save(LibraryPreferences prefs) async {
    try {
      final file = await _preferencesFile();
      final parent = file.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      final encoded = const JsonEncoder.withIndent('  ').convert(
        <String, Object?>{'version': currentVersion, ...prefs.toJson()},
      );
      final tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(encoded, flush: true);
      try {
        await tmpFile.rename(file.path);
      } on FileSystemException {
        // Fallback on platforms where rename over an existing file can fail.
        await file.writeAsString(encoded, flush: true);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'LibraryPreferencesStore.save',
      );
    }
  }
}
