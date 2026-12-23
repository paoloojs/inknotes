// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/notebook_search_bar.dart';
import 'package:ink_notes/features/editor/rendering/paper_template_painter.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/data/library_preferences_store.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/domain/page_size_preset.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_notebook_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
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
    child: InkNotesApp(localeOverride: const Locale('en'), home: child),
  );
}

void main() {
  group('M10 — Drift v2 -> v3 migration & pinned sorting', () {
    test('migrates v2 database additively to v3 with isPinned=false and sorts pinned first', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_m10_migration_',
      );
      LocalDatabase? db;
      try {
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final dbFile = await dirs.databaseFile();
        await dbFile.parent.create(recursive: true);

        // Seed a genuine Drift v2 schema (without is_pinned column) inside
        // NativeDatabase's pre-migration setup hook, so Drift sees
        // PRAGMA user_version = 2 and runs onUpgrade(from: 2, to: 3).
        final nowSec = DateTime(2026, 1, 10).millisecondsSinceEpoch ~/ 1000;
        db = LocalDatabase.forTesting(
          NativeDatabase(
            dbFile,
            setup: (rawDb) {
              if (rawDb.userVersion != 0) return;
              rawDb.execute('''
                CREATE TABLE folders (
                  id TEXT NOT NULL PRIMARY KEY,
                  parent_id TEXT NULL,
                  name TEXT NOT NULL,
                  color_argb INTEGER NOT NULL DEFAULT 4282069750,
                  created_at INTEGER NOT NULL,
                  updated_at INTEGER NOT NULL,
                  deleted_at INTEGER NULL
                );
              ''');
              rawDb.execute('''
                CREATE TABLE notebooks (
                  id TEXT NOT NULL PRIMARY KEY,
                  folder_id TEXT NULL,
                  title TEXT NOT NULL,
                  notebook_type TEXT NOT NULL DEFAULT 'notebook',
                  cover_color_argb INTEGER NOT NULL DEFAULT 4280166715,
                  default_template TEXT NOT NULL DEFAULT 'dotted',
                  default_background TEXT NOT NULL DEFAULT 'white',
                  source_pdf_rel_path TEXT NULL,
                  is_favorite INTEGER NOT NULL DEFAULT 0,
                  created_at INTEGER NOT NULL,
                  updated_at INTEGER NOT NULL,
                  deleted_at INTEGER NULL
                );
              ''');
              rawDb.execute('''
                CREATE TABLE pages (
                  id TEXT NOT NULL PRIMARY KEY,
                  notebook_id TEXT NOT NULL,
                  page_index INTEGER NOT NULL,
                  width_pt REAL NOT NULL DEFAULT 595.0,
                  height_pt REAL NOT NULL DEFAULT 842.0,
                  template_type TEXT NOT NULL DEFAULT 'dotted',
                  background_type TEXT NOT NULL DEFAULT 'white',
                  pdf_page_number INTEGER NULL,
                  ink_file_rel_path TEXT NOT NULL,
                  created_at INTEGER NOT NULL,
                  updated_at INTEGER NOT NULL,
                  deleted_at INTEGER NULL
                );
              ''');
              rawDb.execute('''
                INSERT INTO notebooks (id, title, created_at, updated_at)
                VALUES ('nb-legacy', 'Legacy Notes', $nowSec, $nowSec);
                ''');
              rawDb.execute('PRAGMA user_version = 2;');
            },
          ),
        );
        expect(db.schemaVersion, greaterThanOrEqualTo(3));
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        final migrated = await repo.getNotebook('nb-legacy');
        expect(migrated, isNotNull);
        expect(migrated!.title, 'Legacy Notes');
        expect(migrated.isPinned, isFalse);

        // Create a newer notebook, then pin the older legacy notebook.
        final newer = await repo.createNotebook(title: 'Alpha Newer');
        final pinnedState = await repo.toggleNotebookPinned('nb-legacy');
        expect(pinnedState, isTrue);

        // Pinned notebooks must sort first across every sort mode.
        for (final sort in LibrarySortOption.values) {
          final ordered = await repo.watchNotebooks(sort: sort).first;
          expect(ordered.map((n) => n.id).toList(), <String>[
            'nb-legacy',
            newer.id,
          ]);
          expect(ordered.first.isPinned, isTrue);
          expect(ordered.last.isPinned, isFalse);
        }

        // Unpin restores normal ordering.
        final unpinnedState = await repo.toggleNotebookPinned('nb-legacy');
        expect(unpinnedState, isFalse);
        final byName = await repo
            .watchNotebooks(sort: LibrarySortOption.nameAsc)
            .first;
        expect(byName.first.id, newer.id);
      } finally {
        await db?.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('M10 — LibraryPreferencesStore & PageSizePreset', () {
    test(
      'persists viewMode and keepFoldersOnTop atomically with safe fallback',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_m10_libprefs_',
        );
        try {
          final dirs = AppDirectories(overrideRootDir: tempDir);
          final store = LibraryPreferencesStore(directories: dirs);

          // Missing file -> defaults (grid, keepFoldersOnTop = true).
          final initial = await store.load();
          expect(initial.viewMode, LibraryViewMode.grid);
          expect(initial.keepFoldersOnTop, isTrue);

          // Save custom values and reload.
          const updated = LibraryPreferences(
            viewMode: LibraryViewMode.list,
            keepFoldersOnTop: false,
          );
          await store.save(updated);
          final reloaded = await store.load();
          expect(reloaded, updated);

          // Corrupt JSON falls back cleanly to defaults.
          final root = await dirs.rootDir();
          final file = File(p.join(root.path, 'library_preferences.json'));
          await file.writeAsString('{broken json!!!', flush: true);
          final recovered = await store.load();
          expect(recovered.viewMode, LibraryViewMode.grid);
          expect(recovered.keepFoldersOnTop, isTrue);
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );

    test('LibraryPreferencesNotifier persists Grid/List and keepFoldersOnTop across simulated restarts', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_m10_libnotifier_',
      );
      try {
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final c1 = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        final n1 = c1.read(libraryPreferencesProvider.notifier);
        await n1.ensureLoaded();
        expect(c1.read(libraryViewModeProvider), LibraryViewMode.grid);
        expect(c1.read(keepFoldersOnTopProvider), isTrue);

        await n1.toggleViewMode();
        await n1.toggleKeepFoldersOnTop();
        await n1.flushPendingSaves();
        expect(c1.read(libraryViewModeProvider), LibraryViewMode.list);
        expect(c1.read(keepFoldersOnTopProvider), isFalse);
        c1.dispose();

        // Fresh container simulates app restart and reloads persisted state.
        final c2 = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        addTearDown(c2.dispose);
        await c2.read(libraryPreferencesProvider.notifier).ensureLoaded();
        expect(c2.read(libraryViewModeProvider), LibraryViewMode.list);
        expect(c2.read(keepFoldersOnTopProvider), isFalse);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('PageSizePreset computes exact portrait and landscape dimensions', () {
      expect(PageSizePreset.a4.dimensionsFor(PageOrientation.portrait), (
        widthPt: 595.0,
        heightPt: 842.0,
      ));
      expect(PageSizePreset.a4.dimensionsFor(PageOrientation.landscape), (
        widthPt: 842.0,
        heightPt: 595.0,
      ));
      expect(PageSizePreset.a5.dimensionsFor(PageOrientation.portrait), (
        widthPt: 420.0,
        heightPt: 595.0,
      ));
      expect(PageSizePreset.a5.dimensionsFor(PageOrientation.landscape), (
        widthPt: 595.0,
        heightPt: 420.0,
      ));
      expect(PageSizePreset.usLetter.dimensionsFor(PageOrientation.portrait), (
        widthPt: 612.0,
        heightPt: 792.0,
      ));
      expect(PageSizePreset.usLetter.dimensionsFor(PageOrientation.landscape), (
        widthPt: 792.0,
        heightPt: 612.0,
      ));
      expect(
        PageSizePreset.widescreen.defaultOrientation,
        PageOrientation.landscape,
      );
      expect(
        PageSizePreset.widescreen.dimensionsFor(PageOrientation.landscape),
        (widthPt: 960.0, heightPt: 540.0),
      );
      expect(
        PageSizePreset.widescreen.dimensionsFor(PageOrientation.portrait),
        (widthPt: 540.0, heightPt: 960.0),
      );
    });

    test(
      'LibraryRepository.createNotebook stores custom page size & orientation',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_m10_pagesize_',
        );
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final repo = LibraryRepository(
          database: db,
          storage: PageStorageService(directories: dirs),
        );
        try {
          for (final entry in <(PageSizePreset, PageOrientation)>[
            (PageSizePreset.a4, PageOrientation.landscape),
            (PageSizePreset.a5, PageOrientation.portrait),
            (PageSizePreset.usLetter, PageOrientation.landscape),
            (PageSizePreset.widescreen, PageOrientation.landscape),
          ]) {
            final dims = entry.$1.dimensionsFor(entry.$2);
            final nb = await repo.createNotebook(
              title: '${entry.$1.name}-${entry.$2.name}',
              defaultTemplate: PaperTemplate.engineeringGrid,
              widthPt: dims.widthPt,
              heightPt: dims.heightPt,
            );
            final pages = await repo.getActivePages(nb.id);
            expect(pages, hasLength(1));
            expect(pages.first.widthPt, dims.widthPt);
            expect(pages.first.heightPt, dims.heightPt);
            expect(pages.first.style.template, PaperTemplate.engineeringGrid);
          }
        } finally {
          await db.close();
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );
  });

  group('M10 — STEM Vector Templates (Canvas & PDF export)', () {
    test(
      'PaperTemplate.fromStorageName round-trips new STEM templates safely',
      () {
        expect(
          PaperTemplate.fromStorageName('engineeringGrid'),
          PaperTemplate.engineeringGrid,
        );
        expect(
          PaperTemplate.fromStorageName('isometric'),
          PaperTemplate.isometric,
        );
        expect(PaperTemplate.fromStorageName('cornell'), PaperTemplate.cornell);
        expect(
          PaperTemplate.fromStorageName('unknown_future_template'),
          PaperTemplate.dotted,
        );
      },
    );

    test('PaperTemplatePainter paints engineeringGrid, isometric & cornell across all backgrounds and sizes', () {
      const stemTemplates = <PaperTemplate>[
        PaperTemplate.engineeringGrid,
        PaperTemplate.isometric,
        PaperTemplate.cornell,
      ];
      const sizes = <Size>[
        Size(595.0, 842.0), // A4 Portrait
        Size(842.0, 595.0), // A4 Landscape
        Size(960.0, 540.0), // 16:9 Widescreen
      ];

      for (final template in stemTemplates) {
        for (final bg in PageBackground.values) {
          for (final size in sizes) {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder);
            final painter = PaperTemplatePainter(
              style: PageStyle(template: template, background: bg),
            );
            painter.paint(canvas, size);
            final picture = recorder.endRecording();
            picture.dispose();
          }
        }
      }
    });

    test('PdfExportService renders vector PDF bytes for engineeringGrid, isometric & cornell', () async {
      const exporter = PdfExportService();
      final blankBytes = await exporter.buildPdfBytes(
        title: 'Blank',
        pages: const <ExportablePageData>[
          ExportablePageData(
            widthPt: 842.0,
            heightPt: 595.0,
            style: PageStyle(template: PaperTemplate.blank),
            strokes: [],
          ),
        ],
      );

      for (final template in const <PaperTemplate>[
        PaperTemplate.engineeringGrid,
        PaperTemplate.isometric,
        PaperTemplate.cornell,
      ]) {
        for (final bg in PageBackground.values) {
          final bytes = await exporter.buildPdfBytes(
            title: '${template.name}-${bg.name}',
            pages: <ExportablePageData>[
              ExportablePageData(
                widthPt: 842.0,
                heightPt: 595.0, // Landscape test
                style: PageStyle(template: template, background: bg),
                strokes: const [],
              ),
            ],
          );
          expect(bytes.length, greaterThan(blankBytes.length));
          // Valid PDF magic header "%PDF-".
          expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        }
      }
    });
  });

  group('M10 — LibraryScreen UI (Grid/List, Pinned, Keep Folders on Top, Create Dialog)', () {
    late Directory uiTempDir;
    late AppDirectories uiDirs;

    setUp(() async {
      uiTempDir = await Directory.systemTemp.createTemp('inknotes_m10_libui_');
      uiDirs = AppDirectories(overrideRootDir: uiTempDir);
    });

    tearDown(() async {
      if (await uiTempDir.exists()) {
        for (var attempt = 0; attempt < 5; attempt++) {
          try {
            await uiTempDir.delete(recursive: true);
            break;
          } on FileSystemException {
            if (attempt == 4) break;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
    });

    testWidgets(
      'toggles Grid/List view, Keep Folders on Top ordering, and displays Pinned badges',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final widgetRepo = LibraryRepository(
          database: widgetDb,
          storage: PageStorageService(directories: uiDirs),
        );

        await tester.pumpWidget(
          _wrapApp(const LibraryScreen(), dirs: uiDirs, db: widgetDb),
        );
        await tester.pumpAndSettle();

        await tester.runAsync(
          () => widgetRepo.createFolder(name: 'Physics Folder'),
        );
        await tester.pumpAndSettle();

        final nb1 = await tester.runAsync(
          () => widgetRepo.createNotebook(title: 'Pinned Calculus'),
        );
        final pinnedId = nb1!.id;
        await tester.pumpAndSettle();

        await tester.runAsync(() => widgetRepo.toggleNotebookPinned(pinnedId));
        await tester.pumpAndSettle();

        await tester.runAsync(
          () => widgetRepo.createNotebook(title: 'Regular Notes'),
        );
        await tester.pumpAndSettle();

        // Default is Grid view with Folders on top and Pinned badge visible.
        expect(find.byKey(const Key('library_grid_view')), findsOneWidget);
        expect(
          find.byKey(Key('notebook_pinned_badge_$pinnedId')),
          findsOneWidget,
        );
        final folderYOnTop = tester.getTopLeft(find.text('Physics Folder')).dy;
        final pinnedYOnTop = tester.getTopLeft(find.text('Pinned Calculus')).dy;
        expect(folderYOnTop, lessThan(pinnedYOnTop));

        // Toggle Keep Folders on Top OFF -> Pinned notebook moves above folders.
        await tester.tap(
          find.byKey(const Key('library_keep_folders_on_top_toggle')),
        );
        await tester.pumpAndSettle();

        final folderYBelow = tester.getTopLeft(find.text('Physics Folder')).dy;
        final pinnedYAbove = tester.getTopLeft(find.text('Pinned Calculus')).dy;
        expect(pinnedYAbove, lessThan(folderYBelow));

        // Toggle Grid -> List view.
        await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('library_list_view')), findsOneWidget);
        expect(
          find.byKey(Key('notebook_pinned_badge_$pinnedId')),
          findsOneWidget,
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(container.read(libraryViewModeProvider), LibraryViewMode.list);
        expect(container.read(keepFoldersOnTopProvider), isFalse);

        // Cleanly unmount widget tree and close Drift DB.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(widgetDb.close);
      },
    );

    testWidgets(
      'CreateNotebookDialog selects US Letter Landscape and Engineering 5x5 template',
      (tester) async {
        CreateNotebookResult? result;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showDialog<CreateNotebookResult>(
                        context: context,
                        builder: (_) => const CreateNotebookDialog(),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
            dirs: uiDirs,
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(CreateNotebookDialog)),
        )!;

        // Selecting 16:9 automatically switches orientation to Landscape.
        await tester.tap(find.byKey(const Key('page_size_chip_widescreen')));
        await tester.pumpAndSettle();
        expect(find.textContaining('960'), findsOneWidget);

        // Switch to US Letter + Landscape + Engineering 5x5.
        await tester.tap(find.byKey(const Key('page_size_chip_usLetter')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('orientation_chip_landscape')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(l10n.templateEngineeringGrid));
        await tester.tap(find.text(l10n.templateEngineeringGrid));
        await tester.pumpAndSettle();

        await tester.tap(find.text(l10n.commonCreate));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.pageSize, PageSizePreset.usLetter);
        expect(result!.orientation, PageOrientation.landscape);
        expect(result!.widthPt, 792.0);
        expect(result!.heightPt, 612.0);
        expect(result!.template, PaperTemplate.engineeringGrid);
      },
    );
  });

  group('M10 — Context-Aware Keyboard Shortcuts & ? Help Dialog', () {
    late Directory editorTempDir;

    setUp(() async {
      editorTempDir = await Directory.systemTemp.createTemp(
        'inknotes_m10_shortcuts_',
      );
    });

    tearDown(() async {
      if (await editorTempDir.exists()) {
        await editorTempDir.delete(recursive: true);
      }
    });

    testWidgets(
      'switches tools, toggles Zen/Search/Help on canvas, and suppresses shortcuts while EditableText has focus',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final dirs = AppDirectories(overrideRootDir: editorTempDir);
        await tester.pumpWidget(_wrapApp(const EditorScreen(), dirs: dirs));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(EditorScreen)),
        );

        // Single-key tool shortcuts on canvas.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.highlighter,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.strokeEraser,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.lasso,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.shape,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.textBox,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.pump();
        expect(container.read(editorToolProvider).isPenActive, isTrue);
        expect(container.read(editorToolProvider).activePenSlotIndex, 1);

        // F11 toggles Zen mode (hides EditorToolbar, shows exit button).
        expect(find.byType(EditorToolbar), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.f11);
        await tester.pumpAndSettle();
        expect(find.byType(EditorToolbar), findsNothing);
        expect(find.byKey(const Key('editor_exit_zen_button')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.f11);
        await tester.pumpAndSettle();
        expect(find.byType(EditorToolbar), findsOneWidget);

        // '?' opens the Keyboard Shortcuts Help dialog.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('shortcuts_help_dialog')), findsOneWidget);

        // Close help dialog.
        await tester.tap(find.byKey(const Key('shortcuts_help_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('shortcuts_help_dialog')), findsNothing);

        // Ctrl+F opens NotebookSearchBar and focuses its EditableText.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byType(NotebookSearchBar), findsOneWidget);

        // Tap the search TextField to ensure EditableText has primary focus.
        final searchField = find.descendant(
          of: find.byType(NotebookSearchBar),
          matching: find.byType(TextField),
        );
        await tester.tap(searchField);
        await tester.pump();

        // While EditableText is focused, tool keys and '?' MUST be suppressed.
        final modeBeforeTyping = container.read(editorToolProvider).activeMode;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();

        expect(container.read(editorToolProvider).activeMode, modeBeforeTyping);
        expect(find.byKey(const Key('shortcuts_help_dialog')), findsNothing);
      },
    );
  });
}
