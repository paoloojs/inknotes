// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../features/library/state/library_providers.dart';

/// Persists and manages the application [ThemeMode] (defaults to [ThemeMode.dark]).
final class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    unawaited(_loadPersisted());
    return ThemeMode.dark;
  }

  Future<void> _loadPersisted() async {
    try {
      final file = await _settingsFile();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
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
      // Keep default dark theme if preferences file is unavailable.
      if (kDebugMode) {
        debugPrint('ThemeModeNotifier._loadPersisted failed: $e\n$st');
      }
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (state == mode) return;
    state = mode;
    try {
      final file = await _settingsFile();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode(<String, Object?>{'themeMode': mode.name}),
        flush: true,
      );
      if (await file.exists()) {
        await file.delete();
      }
      await tmp.rename(file.path);
    } catch (e, st) {
      // Non-fatal: theme still updates in memory for current session.
      if (kDebugMode) {
        debugPrint('ThemeModeNotifier.setThemeMode($mode) failed: $e\n$st');
      }
    }
  }

  Future<File> _settingsFile() async {
    final dirs = ref.read(appDirectoriesProvider);
    final root = await dirs.rootDir();
    return File(p.join(root.path, 'settings.json'));
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
