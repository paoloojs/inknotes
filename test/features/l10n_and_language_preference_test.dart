import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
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

    test(
        'EditorPreferencesStore persists language (en/it/system) in preferences.json and sanitizes invalid values',
        () async {
      final store = EditorPreferencesStore(directories: dirs);

      // Default is system.
      expect((await store.load()).language, AppLanguage.system);

      // Persist Italian and verify JSON payload + reload.
      await store.save(const EditorToolState(language: AppLanguage.it));
      final prefsFile = await dirs.preferencesFile();
      expect(await prefsFile.exists(), isTrue);
      final raw = jsonDecode(await prefsFile.readAsString()) as Map<String, dynamic>;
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
    });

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
    });
  });
}
