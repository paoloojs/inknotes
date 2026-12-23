// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/library/presentation/widgets/trash_view.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations_en.dart';
import 'package:ink_notes/l10n/app_localizations_it.dart';
import 'package:ink_notes/l10n/l10n_helpers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Multilingual l10n (EN/IT) & language preference persistence', () {
    late Directory tempRoot;
    late AppDirectories dirs;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('ink_notes_l10n_test_');
      dirs = AppDirectories(overrideRootDir: tempRoot);
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        for (var attempt = 0; attempt < 5; attempt++) {
          try {
            await tempRoot.delete(recursive: true);
            break;
          } on FileSystemException {
            if (attempt == 4) break;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
    });

    test('EditorPreferencesStore persists language (en/it/system) in preferences.json and sanitizes invalid values', () async {
      final store = EditorPreferencesStore(directories: dirs);

      // Default is system.
      expect((await store.load()).language, AppLanguage.system);

      // Persist Italian and verify JSON payload + reload.
      await store.save(const EditorToolState(language: AppLanguage.it));
      final prefsFile = await dirs.preferencesFile();
      expect(await prefsFile.exists(), isTrue);
      final raw =
          jsonDecode(await prefsFile.readAsString()) as Map<String, dynamic>;
      expect(raw['language'], 'it');
      expect((await store.load()).language, AppLanguage.it);

      // Persist English and reload.
      await store.save(const EditorToolState(language: AppLanguage.en));
      expect((await store.load()).language, AppLanguage.en);

      // Invalid stored language falls back safely to system.
      await prefsFile.writeAsString('{"language": "xx_unknown"}', flush: true);
      expect((await store.load()).language, AppLanguage.system);
    });

    test(
      'EditorToolNotifier persists language change across simulated restarts',
      () async {
        final c1 = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        final n1 = c1.read(editorToolProvider.notifier);
        await n1.ensureLoaded();
        expect(c1.read(editorToolProvider).language, AppLanguage.system);

        n1.setLanguage(AppLanguage.it);
        await n1.flushSave();
        c1.dispose();

        // Fresh container simulating app restart.
        final c2 = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        addTearDown(c2.dispose);
        final n2 = c2.read(editorToolProvider.notifier);
        await n2.ensureLoaded();
        expect(c2.read(editorToolProvider).language, AppLanguage.it);
      },
    );

    testWidgets(
      'SettingsDialog switches live UI between English and Italian and persists choice to preferences.json',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              localDatabaseProvider.overrideWithValue(widgetDb),
              autoBackupTriggerProvider.overrideWith((_) async => null),
            ],
            child: const InkNotesApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Test binding defaults to en_US, so English fallback is active initially.
        expect(find.byTooltip('Create or import'), findsOneWidget);
        expect(find.text('New folder'), findsOneWidget);
        expect(find.text('Trash'), findsOneWidget);

        // Open Settings dialog.
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);
        expect(find.text('Language'), findsOneWidget);

        // Switch language to Italian via Settings selector -> UI updates live!
        final container = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold)),
        );
        await tester.tap(find.byKey(const Key('language_option_it')));
        await tester.pump();
        // Flush debounced preferences write inside runAsync before FakeAsync
        // advances past the 350ms debounce timer.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        expect(find.text('Impostazioni'), findsOneWidget);
        expect(find.text('Lingua'), findsOneWidget);

        // Close Settings dialog and verify Library screen is now in Italian.
        await tester.tap(find.text('Fatto'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Crea o importa'), findsOneWidget);
        expect(find.text('Nuova cartella'), findsOneWidget);
        expect(find.text('Cestino'), findsOneWidget);

        final persisted = await tester.runAsync(
          () => EditorPreferencesStore(directories: dirs).load(),
        );
        expect(persisted?.language, AppLanguage.it);

        // Switch back to English via Settings -> UI returns to English immediately.
        await tester.tap(find.byTooltip('Impostazioni'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('language_option_en')));
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Create or import'), findsOneWidget);
        expect(find.text('Trash'), findsOneWidget);

        final persistedEn = await tester.runAsync(
          () => EditorPreferencesStore(directories: dirs).load(),
        );
        expect(persistedEn?.language, AppLanguage.en);

        // Cleanly unmount widget tree & close Drift DB.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(widgetDb.close);
      },
    );

    test('LibraryRepository emits structured TrashItem metadata and l10n helpers format EN/IT labels', () async {
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = LibraryRepository(
        database: db,
        storage: PageStorageService(directories: dirs),
      );

      final folder = await repo.createFolder(name: 'Physics');
      await repo.softDeleteFolder(folder.id);

      final standardNb = await repo.createNotebook(title: 'Calculus');
      await repo.softDeleteNotebook(standardNb.id);

      final now = DateTime(2026, 6, 1, 10, 0);
      await repo.upsertNotebookRecord(
        Notebook(
          id: 'nb-pdf-trashed',
          title: 'Lecture Slides',
          sourcePdfRelPath: 'notebooks/nb-pdf-trashed/source.pdf',
          createdAt: now,
          updatedAt: now,
          deletedAt: now,
        ),
      );

      final activeNb = await repo.createNotebook(title: 'Mechanics');
      await repo.insertPage(notebookId: activeNb.id, pageIndex: 1);
      final thirdPage = await repo.insertPage(
        notebookId: activeNb.id,
        pageIndex: 2,
      );
      await repo.softDeletePage(thirdPage.id, activeNb.id);

      final items = await repo.watchTrashItems().first;
      expect(items.length, 4);

      final folderItem = items.singleWhere(
        (i) => i.kind == TrashItemKind.folder,
      );
      final standardItem = items.singleWhere(
        (i) => i.kind == TrashItemKind.notebook && !i.hasPdf,
      );
      final pdfItem = items.singleWhere(
        (i) => i.kind == TrashItemKind.notebook && i.hasPdf,
      );
      final pageItem = items.singleWhere((i) => i.kind == TrashItemKind.page);

      // Verify raw structured domain fields (zero hardcoded Italian strings).
      expect(folderItem.title, 'Physics');
      expect(folderItem.hasPdf, isFalse);
      expect(standardItem.title, 'Calculus');
      expect(standardItem.hasPdf, isFalse);
      expect(pdfItem.title, 'Lecture Slides');
      expect(pdfItem.hasPdf, isTrue);
      expect(pageItem.title, isNull);
      expect(pageItem.pageIndex, 2);
      expect(pageItem.parentNotebookId, activeNb.id);
      expect(pageItem.parentNotebookTitle, 'Mechanics');

      final en = AppLocalizationsEn();
      final it = AppLocalizationsIt();

      // English formatting.
      expect(localizedTrashTitle(en, folderItem), 'Physics');
      expect(localizedTrashSubtitle(en, folderItem), 'Folder');
      expect(localizedTrashTitle(en, standardItem), 'Calculus');
      expect(localizedTrashSubtitle(en, standardItem), 'Notebook');
      expect(localizedTrashTitle(en, pdfItem), 'Lecture Slides');
      expect(localizedTrashSubtitle(en, pdfItem), 'PDF Notebook');
      expect(localizedTrashTitle(en, pageItem), 'Page 3');
      expect(localizedTrashSubtitle(en, pageItem), 'From "Mechanics"');

      // Italian formatting.
      expect(localizedTrashTitle(it, folderItem), 'Physics');
      expect(localizedTrashSubtitle(it, folderItem), 'Cartella');
      expect(localizedTrashTitle(it, standardItem), 'Calculus');
      expect(localizedTrashSubtitle(it, standardItem), 'Quaderno');
      expect(localizedTrashTitle(it, pdfItem), 'Lecture Slides');
      expect(localizedTrashSubtitle(it, pdfItem), 'Quaderno PDF');
      expect(localizedTrashTitle(it, pageItem), 'Pagina 3');
      expect(localizedTrashSubtitle(it, pageItem), 'Da "Mechanics"');

      // LibrarySortOption localization in both EN and IT.
      expect(
        localizedSortOptionLabel(en, LibrarySortOption.modifiedDesc),
        'Date modified',
      );
      expect(
        localizedSortOptionLabel(en, LibrarySortOption.nameAsc),
        'Name (A-Z)',
      );
      expect(
        localizedSortOptionLabel(en, LibrarySortOption.typeAsc),
        'File type',
      );
      expect(
        localizedSortOptionLabel(it, LibrarySortOption.modifiedDesc),
        'Data di modifica',
      );
      expect(
        localizedSortOptionLabel(it, LibrarySortOption.nameAsc),
        'Nome (A-Z)',
      );
      expect(
        localizedSortOptionLabel(it, LibrarySortOption.typeAsc),
        'Tipo di file',
      );
    });

    testWidgets(
      'TrashView renders localized folder, notebook, PDF notebook, and page labels in EN and IT',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final deletedAt = DateTime(2026, 6, 1, 10, 0);
        final sampleItems = <TrashItem>[
          TrashItem(
            id: 'f1',
            kind: TrashItemKind.folder,
            title: 'Physics',
            deletedAt: deletedAt,
          ),
          TrashItem(
            id: 'n1',
            kind: TrashItemKind.notebook,
            title: 'Calculus',
            hasPdf: false,
            deletedAt: deletedAt,
          ),
          TrashItem(
            id: 'n2',
            kind: TrashItemKind.notebook,
            title: 'Slides',
            hasPdf: true,
            deletedAt: deletedAt,
          ),
          TrashItem(
            id: 'p1',
            kind: TrashItemKind.page,
            pageIndex: 1,
            deletedAt: deletedAt,
            parentNotebookId: 'active-nb',
            parentNotebookTitle: 'Mechanics',
          ),
        ];

        final messages = <String>[];

        Widget buildHarness(Locale locale) {
          return ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              localDatabaseProvider.overrideWithValue(widgetDb),
              autoBackupTriggerProvider.overrideWith((_) async => null),
            ],
            child: InkNotesApp(
              localeOverride: locale,
              home: Scaffold(
                body: TrashView(
                  trashAsync: AsyncValue.data(sampleItems),
                  formatDateTime: (_) => '2026-06-01',
                  onShowMessage: messages.add,
                ),
              ),
            ),
          );
        }

        // English locale.
        await tester.pumpWidget(buildHarness(const Locale('en')));
        await tester.pumpAndSettle();

        expect(find.text('Physics'), findsOneWidget);
        expect(find.text('Folder · Deleted on 2026-06-01'), findsOneWidget);
        expect(find.text('Calculus'), findsOneWidget);
        expect(find.text('Notebook · Deleted on 2026-06-01'), findsOneWidget);
        expect(find.text('Slides'), findsOneWidget);
        expect(
          find.text('PDF Notebook · Deleted on 2026-06-01'),
          findsOneWidget,
        );
        expect(find.text('Page 2'), findsOneWidget);
        expect(
          find.text('From "Mechanics" · Deleted on 2026-06-01'),
          findsOneWidget,
        );

        // Tap Restore on the trashed page (4th item) -> localized EN message.
        await tester.tap(find.text('Restore').last);
        await tester.pumpAndSettle();
        expect(messages.last, '"Page 2" restored.');

        // Italian locale.
        await tester.pumpWidget(buildHarness(const Locale('it')));
        await tester.pumpAndSettle();

        expect(find.text('Cartella · Eliminato il 2026-06-01'), findsOneWidget);
        expect(find.text('Quaderno · Eliminato il 2026-06-01'), findsOneWidget);
        expect(
          find.text('Quaderno PDF · Eliminato il 2026-06-01'),
          findsOneWidget,
        );
        expect(find.text('Pagina 2'), findsOneWidget);
        expect(
          find.text('Da "Mechanics" · Eliminato il 2026-06-01'),
          findsOneWidget,
        );

        // Tap Ripristina on the trashed page -> localized IT message.
        await tester.tap(find.text('Ripristina').last);
        await tester.pumpAndSettle();
        expect(messages.last, '"Pagina 2" ripristinato.');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(widgetDb.close);
      },
    );
  });
}
