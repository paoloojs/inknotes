// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/local_log_service.dart';
import '../../features/library/state/library_providers.dart';
import '../platform/app_directories.dart';
import '../platform/atomic_file_io.dart';

/// Persists and manages the application [ThemeMode] (defaults to [ThemeMode.dark]).
final class ThemeModeNotifier extends Notifier<ThemeMode> {
  static const String _logSource = 'ThemeModeNotifier';

  bool _hasUserMutated = false;
  Future<void>? _loadFuture;
  Future<void> _saveQueue = Future<void>.value();

  @override
  ThemeMode build() {
    _hasUserMutated = false;
    _saveQueue = Future<void>.value();
    final dirs = ref.watch(appDirectoriesProvider);
    final future = _loadPersisted(dirs);
    _loadFuture = future;
    unawaited(future);
    return ThemeMode.dark;
  }

  /// Waits for initial persisted theme hydration from `<root>/settings.json`.
  Future<void> ensureLoaded() => _loadFuture ?? Future<void>.value();

  /// Waits for any queued atomic writes to `<root>/settings.json` to complete.
  Future<void> flushPendingSaves() => _saveQueue;

  Future<void> _loadPersisted(AppDirectories dirs) async {
    try {
      final file = await _settingsFile(dirs);
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (!ref.mounted || _hasUserMutated) return;
      if (decoded is Map<String, dynamic>) {
        final raw = decoded['themeMode'] as String?;
        final parsed = switch (raw) {
          'light' => ThemeMode.light,
          'system' => ThemeMode.system,
          'dark' => ThemeMode.dark,
          _ => null,
        };
        if (parsed != null && state != parsed) {
          state = parsed;
        }
      }
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: '$_logSource._loadPersisted',
      );
    }
  }

  Future<void> setThemeMode(ThemeMode mode) {
    final firstMutation = !_hasUserMutated;
    _hasUserMutated = true;
    if (state == mode && !firstMutation) {
      return _saveQueue;
    }
    state = mode;
    final dirs = ref.read(appDirectoriesProvider);
    final completer = Completer<void>();
    _saveQueue = _saveQueue.then((_) async {
      try {
        final file = await _settingsFile(dirs);
        final payload = jsonEncode(<String, Object?>{'themeMode': mode.name});
        await AtomicFileIo.runSynchronized(
          file,
          () => AtomicFileIo.writeStringAtomicallyUnlocked(
            file,
            payload,
            createBackup: false,
            logSource: _logSource,
          ),
        );
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: '$_logSource.setThemeMode(${mode.name})',
        );
      } finally {
        completer.complete();
      }
    });
    return completer.future;
  }

  static Future<File> _settingsFile(AppDirectories dirs) async {
    final root = await dirs.rootDir();
    return File(p.join(root.path, 'settings.json'));
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
