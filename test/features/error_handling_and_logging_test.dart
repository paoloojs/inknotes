// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_image_raster_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_item.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_pdf_coordinator.dart';
import 'package:ink_notes/features/elements/data/elements_repository.dart';
import 'package:ink_notes/features/library/data/library_preferences_store.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_grid_view.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_list_view.dart';
import 'package:ink_notes/features/library/presentation/widgets/notebook_card.dart'
    show NotebookCardAction;
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

final class _ThrowingPdfDocument implements PdfDocument {
  @override
  Future<void> dispose() async {
    throw StateError('Simulated PdfDocument.dispose failure');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ThrowingOutputFileStream implements OutputFileStream {
  @override
  Future<void> clear() async {
    throw const FileSystemException('Simulated OutputFileStream.clear failure');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FlakyLibraryPreferencesStore extends LibraryPreferencesStore {
  _FlakyLibraryPreferencesStore({required super.directories});

  int saveCalls = 0;
  final List<LibraryPreferences> succeededSaves = <LibraryPreferences>[];

  @override
  Future<LibraryPreferences> load() async => const LibraryPreferences();

  @override
  Future<void> save(LibraryPreferences prefs) async {
    saveCalls++;
    if (saveCalls == 1) {
      throw const FileSystemException('Simulated first prefs save failure');
    }
    succeededSaves.add(prefs);
  }
}

Future<void> _deleteDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var i = 0; i < 6; i++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (i == 5) return;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tempRoot;
  late Directory logRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('inknotes_step4_err_');
    logRoot = Directory(p.join(tempRoot.path, 'diag_logs'));
    await logRoot.create(recursive: true);
    LocalLogService.instance.initializeSync(logRoot);
  });

  tearDown(() async {
    await _deleteDirSafely(tempRoot);
  });

  group('Step 4: all 5 discarded_futures error-handling sites', () {
    test('Site 1: NotebookPdfCoordinator.dispose() catches async pdfDoc.dispose() failure with zero unhandled zone errors and logs to LocalLogService', () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(
        () async {
          final coordinator = NotebookPdfCoordinator();
          coordinator.attachOwnedPdfDocumentForTest(_ThrowingPdfDocument());
          coordinator.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        },
        (error, _) {
          zoneErrors.add(error);
        },
      );

      expect(zoneErrors, isEmpty);
      final logs = LocalLogService.instance.readLogsSync();
      expect(logs, contains('NotebookPdfCoordinator.dispose'));
      expect(logs, contains('Simulated PdfDocument.dispose failure'));
    });

    test('Site 2: _BoundedHashingFileOutputStream.clear() catches async failure with zero unhandled zone errors and logs to LocalLogService', () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(
        () async {
          final stream = createBoundedHashingOutputStreamForTest(
            fileOut: _ThrowingOutputFileStream(),
            maxBytes: 1024,
          );
          stream.clear();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        },
        (error, _) {
          zoneErrors.add(error);
        },
      );

      expect(zoneErrors, isEmpty);
      final logs = LocalLogService.instance.readLogsSync();
      expect(
        logs,
        contains('InkpackService._BoundedHashingFileOutputStream.clear'),
      );
      expect(logs, contains('Simulated OutputFileStream.clear failure'));
    });

    testWidgets(
      'Site 3: PageImageRasterLayer and PageObjectItem catch resolveImageFile errors and log to LocalLogService',
      (tester) async {
        const imgObj = ImagePageObject(
          id: 'img-err-1',
          x: 10,
          y: 10,
          width: 120,
          height: 80,
          imageRelPath: 'notebooks/n1/assets/missing.png',
        );
        final page = EditorPageSession(id: 'pg-err-1', width: 595, height: 842)
          ..addObject(imgObj);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 400,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: PageImageRasterLayer(
                        page: page,
                        resolveImageFile: (_) async {
                          throw const FileSystemException(
                            'Simulated raster resolve failure',
                          );
                        },
                      ),
                    ),
                    PageObjectItem(
                      object: imgObj,
                      page: page,
                      isSelected: false,
                      isThumbnail: false,
                      renderImageRaster: true,
                      resolveImageFile: (_) async {
                        throw const FileSystemException(
                          'Simulated item resolve failure',
                        );
                      },
                      tapRegionGroupId: 'grp',
                      onSelect: () {},
                      onDragStart: () {},
                      onLiveUpdate: (_) {},
                      onDragEnd: () {},
                      onTextChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final logs = LocalLogService.instance.readLogsSync();
        expect(logs, contains('PageImageRasterLayer.resolveImageFile'));
        expect(logs, contains('Simulated raster resolve failure'));
        expect(logs, contains('PageObjectItem.resolveImageFile'));
        expect(logs, contains('Simulated item resolve failure'));
      },
    );

    testWidgets(
      'Site 4: LibraryGridView and LibraryListView catch toggleFavorite and toggleNotebookPinned failures and log to LocalLogService',
      (tester) async {
        final dirs = AppDirectories(overrideRootDir: tempRoot);
        final storage = PageStorageService(directories: dirs);

        Future<void> testView({
          required Widget Function() buildView,
          required String expectedPrefix,
        }) async {
          final db = LocalDatabase.forTesting(NativeDatabase.memory());
          final repo = LibraryRepository(database: db, storage: storage);
          await tester.runAsync(() async {
            await repo.createNotebook(title: 'Faulty Toggle NB');
          });

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDirectoriesProvider.overrideWithValue(dirs),
                localDatabaseProvider.overrideWithValue(db),
                pageStorageServiceProvider.overrideWithValue(storage),
                libraryRepositoryProvider.overrideWithValue(repo),
              ],
              child: MaterialApp(
                locale: const Locale('en'),
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: Scaffold(body: buildView()),
              ),
            ),
          );
          final starFinder = find.byIcon(Icons.star_border_rounded);
          final sw = Stopwatch()..start();
          while (sw.elapsed < const Duration(seconds: 15) &&
              starFinder.evaluate().isEmpty) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump();
          }

          // Close DB so toggleFavorite / toggleNotebookPinned fail asynchronously.
          await tester.runAsync(db.close);

          final star = find.byIcon(Icons.star_border_rounded).first;
          await tester.tap(star);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final menu = find.byType(PopupMenuButton<NotebookCardAction>).first;
          await tester.tap(menu);
          await tester.pumpAndSettle();
          final pinItem = find.byIcon(Icons.push_pin_rounded).first;
          await tester.tap(pinItem);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final logs = LocalLogService.instance.readLogsSync();
          expect(logs, contains('$expectedPrefix.toggleFavorite'));
          expect(logs, contains('$expectedPrefix.toggleNotebookPinned'));

          await tester.pumpWidget(const SizedBox.shrink());
        }

        await testView(
          buildView: () => LibraryGridView(
            isBusy: false,
            formatDateTime: (_) => 'now',
            templateLabel: (_) => 'Blank',
            onCreateFolder: () {},
            onCreateNotebook: () {},
            onImportPdf: () {},
            onOpenNotebook: (_) {},
            onMoveNotebook: (_) {},
            onRenameNotebook: (_) {},
            onExportNotebookPdf: (_) {},
            onMoveNotebookToTrash: (_) async {},
            onRenameFolder: (_) {},
            onDeleteFolder: (_) async {},
          ),
          expectedPrefix: 'LibraryGridView',
        );

        await testView(
          buildView: () => LibraryListView(
            isBusy: false,
            formatDateTime: (_) => 'now',
            templateLabel: (_) => 'Blank',
            onCreateFolder: () {},
            onCreateNotebook: () {},
            onImportPdf: () {},
            onOpenNotebook: (_) {},
            onMoveNotebook: (_) {},
            onRenameNotebook: (_) {},
            onExportNotebookPdf: (_) {},
            onMoveNotebookToTrash: (_) async {},
            onRenameFolder: (_) {},
            onDeleteFolder: (_) async {},
          ),
          expectedPrefix: 'LibraryListView',
        );
      },
    );

    test('Site 5: LibraryPreferencesNotifier._enqueueSave logs first save failure with zero unhandled zone errors and executes subsequent save', () async {
      final dirs = AppDirectories(overrideRootDir: tempRoot);
      final flakyStore = _FlakyLibraryPreferencesStore(directories: dirs);
      final zoneErrors = <Object>[];

      await runZonedGuarded(
        () async {
          final container = ProviderContainer(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              libraryPreferencesStoreProvider.overrideWithValue(flakyStore),
            ],
          );
          addTearDown(container.dispose);

          final notifier = container.read(libraryPreferencesProvider.notifier);
          await notifier.ensureLoaded();

          // First save throws inside flakyStore; must not escape unhandled.
          unawaited(notifier.setViewMode(LibraryViewMode.list));
          // Second save must still run after the first failure.
          await notifier.setKeepFoldersOnTop(false);
        },
        (error, _) {
          zoneErrors.add(error);
        },
      );

      expect(zoneErrors, isEmpty);
      expect(flakyStore.saveCalls, 2);
      expect(flakyStore.succeededSaves, hasLength(1));
      expect(flakyStore.succeededSaves.single.viewMode, LibraryViewMode.list);
      expect(flakyStore.succeededSaves.single.keepFoldersOnTop, isFalse);

      final logs = LocalLogService.instance.readLogsSync();
      expect(logs, contains('LibraryPreferencesNotifier._enqueueSave'));
      expect(logs, contains('Simulated first prefs save failure'));
    });
  });

  group('Step 4: LocalLogService routing in data/ and state/', () {
    test('PageStorageService, ElementsRepository, and *PreferencesStore log load/corruption failures to LocalLogService', () async {
      final dirs = AppDirectories(overrideRootDir: tempRoot);
      final storage = PageStorageService(directories: dirs);

      // 1. Corrupt sidecar JSON -> PageStorageService logs to LocalLogService.
      await dirs.notebookPagesDir('nb-log');
      final sidecarFile = await storage.resolveFile(
        PageStorageService.relativeSidecarPath('nb-log', 'p-bad'),
      );
      await sidecarFile.writeAsString('{corrupt-json', flush: true);
      final loadedSidecar = await storage.loadPageSidecar(
        notebookId: 'nb-log',
        pageId: 'p-bad',
      );
      expect(loadedSidecar.isEmpty, isTrue);

      // 2. Corrupt elements index -> ElementsRepository logs to LocalLogService.
      final elementsRepo = ElementsRepository(directories: dirs);
      final elementsDir = await elementsRepo.elementsDir();
      await File(p.join(elementsDir.path, 'index.json'))
          .writeAsString('{broken-elements-index', flush: true);
      final elements = await elementsRepo.listElements();
      expect(elements, isEmpty);

      // 3. Corrupt *PreferencesStore files -> each logs to LocalLogService.
      final rootDir = await dirs.rootDir();
      await File(p.join(rootDir.path, 'library_preferences.json'))
          .writeAsString('{bad-lib-prefs', flush: true);
      await LibraryPreferencesStore(directories: dirs).load();

      await File(p.join(rootDir.path, 'preferences.json'))
          .writeAsString('{bad-editor-prefs', flush: true);
      await EditorPreferencesStore(directories: dirs).load();

      await File(p.join(rootDir.path, 'sync_preferences.json'))
          .writeAsString('{bad-sync-prefs', flush: true);
      await SyncPreferencesStore(directories: dirs).load();

      expect(editorToolProvider, isNotNull);

      final logs = LocalLogService.instance.readLogsSync();
      expect(logs, contains('PageStorageService'));
      expect(logs, contains('ElementsRepository'));
      expect(logs, contains('LibraryPreferencesStore'));
      expect(logs, contains('EditorPreferencesStore'));
      expect(logs, contains('SyncPreferencesStore'));
    });
  });
}
