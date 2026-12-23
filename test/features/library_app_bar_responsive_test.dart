// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_app_bar.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
  Locale locale = const Locale('en'),
  LocalDatabase? db,
  LibraryRepository? repo,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
      if (db != null) localDatabaseProvider.overrideWithValue(db),
      if (repo != null) libraryRepositoryProvider.overrideWithValue(repo),
    ],
    child: InkNotesApp(localeOverride: locale, home: child),
  );
}

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tempDir;
  late AppDirectories dirs;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ink_notes_appbar_resp_');
    dirs = AppDirectories(overrideRootDir: tempDir);
  });

  tearDown(() async {
    await _deleteTempDirSafely(tempDir);
  });

  for (final size in const <Size>[Size(360, 640), Size(384, 640)]) {
    testWidgets(
      'LibraryAppBar renders without overflow at ${size.width.toInt()}x${size.height.toInt()} and keeps Settings & overflow actions reachable',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final searchController = TextEditingController();
        addTearDown(searchController.dispose);

        var settingsTapped = 0;
        var backupsTapped = 0;
        var trashTapped = 0;
        var viewModeTapped = 0;
        var keepFoldersTapped = 0;
        var selectModeTapped = 0;
        var lastQuery = '';
        var clearTapped = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              appBar: LibraryAppBar(
                searchController: searchController,
                showingTrash: false,
                isBusy: false,
                trashCount: 0,
                viewMode: LibraryViewMode.grid,
                keepFoldersOnTop: true,
                selectionMode: false,
                onSearchChanged: (q) => lastQuery = q,
                onClearSearch: () {
                  searchController.clear();
                  clearTapped++;
                },
                onShowSettings: () => settingsTapped++,
                onShowBackups: () => backupsTapped++,
                onToggleTrash: () => trashTapped++,
                onToggleViewMode: () => viewModeTapped++,
                onToggleKeepFoldersOnTop: () => keepFoldersTapped++,
                onToggleSelectionMode: () => selectModeTapped++,
              ),
              body: const SizedBox.shrink(),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Settings icon remains directly visible and tappable on narrow screens
        // (required by Flow 4 E2E test on Nexus 4 384x640).
        expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pump();
        expect(settingsTapped, 1);

        // Expandable compact search opens, edits, and closes cleanly.
        await tester.tap(
          find.byKey(const Key('library_compact_search_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(TextField), 'calculus');
        await tester.pump();
        expect(lastQuery, 'calculus');

        await tester.tap(find.byKey(const Key('library_compact_search_close')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(clearTapped, 1);

        // Secondary actions live in the compact overflow menu with existing keys.
        final overflowMenu = find.byKey(
          const Key('library_app_bar_overflow_menu'),
        );
        expect(overflowMenu, findsOneWidget);

        Future<void> tapOverflowItem(Finder itemFinder) async {
          await tester.tap(overflowMenu);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(itemFinder, findsOneWidget);
          await tester.tap(itemFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await tapOverflowItem(
          find.byKey(const Key('library_keep_folders_on_top_toggle')),
        );
        expect(keepFoldersTapped, 1);

        await tapOverflowItem(
          find.byKey(const Key('library_view_mode_toggle')),
        );
        expect(viewModeTapped, 1);

        await tapOverflowItem(
          find.byKey(const Key('library_select_mode_button')),
        );
        expect(selectModeTapped, 1);

        await tapOverflowItem(find.byIcon(Icons.backup_outlined));
        expect(backupsTapped, 1);

        await tapOverflowItem(find.byIcon(Icons.delete_outline_rounded));
        expect(trashTapped, 1);
      },
    );

    testWidgets(
      'LibraryAppBar renders without overflow at ${size.width.toInt()}x${size.height.toInt()} with busy indicator, trash badge, selection mode, and trash view',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final searchController = TextEditingController(text: 'thermo');
        addTearDown(searchController.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              appBar: LibraryAppBar(
                searchController: searchController,
                showingTrash: false,
                isBusy: true,
                trashCount: 12,
                viewMode: LibraryViewMode.list,
                keepFoldersOnTop: true,
                selectionMode: true,
                onSearchChanged: (_) {},
                onClearSearch: () {},
                onShowSettings: () {},
                onShowBackups: () {},
                onToggleTrash: () {},
                onToggleViewMode: () {},
                onToggleKeepFoldersOnTop: () {},
                onToggleSelectionMode: () {},
              ),
              body: const SizedBox.shrink(),
            ),
            dirs: dirs,
            locale: const Locale('it'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              appBar: LibraryAppBar(
                searchController: searchController,
                showingTrash: true,
                isBusy: true,
                trashCount: 12,
                viewMode: LibraryViewMode.grid,
                keepFoldersOnTop: false,
                selectionMode: false,
                onSearchChanged: (_) {},
                onClearSearch: () {},
                onShowSettings: () {},
                onShowBackups: () {},
                onToggleTrash: () {},
                onToggleViewMode: () {},
                onToggleKeepFoldersOnTop: () {},
                onToggleSelectionMode: () {},
              ),
              body: const SizedBox.shrink(),
            ),
            dirs: dirs,
            locale: const Locale('it'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LibraryScreen renders without overflow at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final repo = LibraryRepository(
          database: db,
          storage: PageStorageService(directories: dirs),
        );
        try {
          await tester.runAsync(
            () => repo.createNotebook(title: 'Narrow Phone'),
          );

          await tester.pumpWidget(
            _wrapApp(const LibraryScreen(), dirs: dirs, db: db, repo: repo),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Narrow Phone'), findsOneWidget);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(db.close);
        }
      },
    );

    testWidgets(
      'EditorScreen renders without overflow at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_wrapApp(const EditorScreen(), dirs: dirs));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  }
}
