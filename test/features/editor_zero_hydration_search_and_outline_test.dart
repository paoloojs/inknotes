// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/native.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_thumbnails_drawer.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Stroke _makeStroke(String id, {double x = 20, double y = 30}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1E293B,
    baseWidth: 2.0,
  ),
  points: [
    StrokePoint(x: x, y: y, pressure: 0.5),
    StrokePoint(x: x + 60, y: y + 25, pressure: 0.7),
  ],
);

Widget _localizedApp(Locale locale, Widget child) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: child),
);

void main() {
  group('Zero-hydration search, Outline & Bookmarks', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'inknotes_zero_hydration_test_',
      );
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        for (var i = 0; i < 6; i++) {
          try {
            await tempRoot.delete(recursive: true);
            break;
          } on FileSystemException {
            if (i == 5) break;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
    });

    testWidgets(
      '1. Opening Outline & Bookmarks tabs and searching finds titles, bookmarks, conflict badges, and text while keeping unvisited pages unhydrated (0 .ink reads)',
      (tester) async {
        final dirs = AppDirectories(overrideRootDir: tempRoot);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        // Seed a 6-page notebook: pages 0..1 are in the active window around
        // page 0; pages 2..5 stay unhydrated on reopen.
        final nb = await repo.createNotebook(title: 'Signals & Systems');
        final page0 = (await repo.getActivePages(nb.id)).single;
        final pages = [page0];
        for (var i = 1; i < 6; i++) {
          pages.add(await repo.insertPage(notebookId: nb.id, pageIndex: i));
        }

        await tester.runAsync(() async {
          await repo.savePageInk(
            notebookId: nb.id,
            pageId: pages[0].id,
            strokes: [_makeStroke('s-p0')],
          );
          await repo.savePageInk(
            notebookId: nb.id,
            pageId: pages[4].id,
            strokes: [_makeStroke('s-p4')],
          );
          await repo.savePageSidecar(
            notebookId: nb.id,
            pageId: pages[3].id,
            data: PageSidecarData(
              outlineTitle: 'Fourier Analysis',
              isBookmarked: true,
              objects: const [
                TextPageObject(
                  id: 'txt-fourier',
                  x: 20,
                  y: 40,
                  width: 200,
                  height: 60,
                  text: 'Continuous-time Fourier transform proof',
                ),
              ],
            ),
          );
          await repo.savePageSidecar(
            notebookId: nb.id,
            pageId: pages[5].id,
            data: const PageSidecarData(
              isConflictCopy: true,
              conflictSourcePageIndex: 2,
              isBookmarked: true,
            ),
          );

          // Plant a poisoned .ink file on unvisited page 3. If anything reads
          // page 3's .ink payload, recovery will quarantine it and fire
          // onPageCorrupted!
          final poisonedInk = await storage.resolveFile(
            PageStorageService.relativeInkPath(nb.id, pages[3].id),
          );
          await poisonedInk.parent.create(recursive: true);
          await poisonedInk.writeAsBytes(const <int>[
            0xDE,
            0xAD,
            0xBE,
            0xEF,
            0x00,
            0x01,
          ], flush: true);
        });

        final ctrl = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );

        await tester.runAsync(() async {
          await ctrl.loadPersistedNotebook();
        });

        // Pages 3..5 start unhydrated (active window around page 0 has radius 2).
        for (var i = 3; i < 6; i++) {
          expect(ctrl.pages[i].isHydrated, isFalse);
        }

        await tester.pumpWidget(
          _localizedApp(
            const Locale('en'),
            SizedBox(
              width: 300,
              height: 640,
              child: PageThumbnailsDrawer(
                notebookController: ctrl,
                resolveImageFile: (_) async => null,
                onImportPdf: () {},
                onEditPageTemplate: (_) {},
                onExportSinglePagePdf: (_) {},
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Outline tab -> must load manual outline & conflict heading WITHOUT
        // hydrating .ink strokes on pages 3..5.
        await tester.tap(find.byKey(const Key('sidebar_tab_outline')));
        final sw = Stopwatch()..start();
        while (sw.elapsed < const Duration(seconds: 15) &&
            ctrl.bookmarkedCount < 2) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(find.text('Fourier Analysis'), findsOneWidget);
        expect(find.text('Conflict — Page 3'), findsOneWidget);

        // Tap Bookmarks tab -> must show both bookmarked far pages (index 3 & 5).
        await tester.tap(find.byKey(const Key('sidebar_tab_bookmarks')));
        await tester.pumpAndSettle();

        expect(ctrl.bookmarkedCount, 2);

        // Run NotebookSearchService across the entire notebook.
        final searchService = NotebookSearchService();
        final matches = await tester.runAsync(
          () => searchService.search(notebook: ctrl, query: 'Fourier'),
        );
        expect(matches, isNotNull);
        expect(matches!.length, 2);
        expect(matches.map((m) => m.kind).toSet(), {
          NotebookSearchMatchKind.outlineTitle,
          NotebookSearchMatchKind.textBox,
        });

        // CRITICAL INVARIANT: unvisited pages 3..5 MUST still be unhydrated
        // with ZERO .ink reads (poisoned .ink untouched, no quarantine files).
        for (var i = 3; i < 6; i++) {
          expect(
            ctrl.pages[i].isHydrated,
            isFalse,
            reason:
                'Page $i must remain unhydrated after Outline, Bookmarks, and Search',
          );
          expect(
            ctrl.pages[i].canvasController.document.strokes,
            isEmpty,
            reason: 'Page $i .ink strokes must not be loaded into RAM',
          );
        }
        expect(ctrl.lastCorruptionNotice.value, isNull);
        final pagesDir = Directory(
          p.join(tempRoot.path, 'notebooks', nb.id, 'pages'),
        );
        final corruptFiles = await tester.runAsync(
          () async => (await pagesDir.list().toList())
              .where((e) => p.basename(e.path).contains('.corrupt.'))
              .toList(),
        );
        expect(
          corruptFiles,
          isEmpty,
          reason: 'Zero .ink reads means poisoned .ink on unvisited page was never touched',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          ctrl.dispose();
          await db.close();
        });
      },
    );

    test('2. NotebookSearchService finds matches in embedded pdfOutlineItems without hydrating pages', () async {
      final dirs = AppDirectories(overrideRootDir: tempRoot);
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      addTearDown(db.close);

      final nb = await repo.createNotebook(title: 'Physics Textbook');
      final page0 = (await repo.getActivePages(nb.id)).single;
      final pages = [page0];
      for (var i = 1; i < 5; i++) {
        pages.add(await repo.insertPage(notebookId: nb.id, pageIndex: i));
      }
      await repo.savePageInk(
        notebookId: nb.id,
        pageId: pages[4].id,
        strokes: [_makeStroke('s-far')],
      );

      final ctrl = NotebookEditorController(
        notebookId: nb.id,
        repository: repo,
      );
      addTearDown(ctrl.dispose);
      await ctrl.loadPersistedNotebook();

      // Inject embedded PDF outline entries pointing to far unhydrated page 5 (1-based).
      ctrl.setPdfOutlineEntriesForTesting(const [
        PdfOutlineEntry(title: 'Chapter 1: Mechanics', pdfPageNumber: 1),
        PdfOutlineEntry(
          title: 'Chapter 5: Maxwell Equations',
          pdfPageNumber: 5,
          depth: 1,
        ),
      ]);

      expect(ctrl.pages[4].isHydrated, isFalse);

      final searchService = NotebookSearchService();
      final results = await searchService.search(
        notebook: ctrl,
        query: 'Maxwell',
      );

      expect(
        results,
        hasLength(1),
        reason: 'NotebookSearchService must search embedded PDF outline items',
      );
      expect(results.single.pageIndex, 4);
      expect(results.single.kind, NotebookSearchMatchKind.outlineTitle);
      expect(results.single.snippet, contains('Maxwell Equations'));
      expect(
        ctrl.pages[4].isHydrated,
        isFalse,
        reason: 'Searching PDF outline must not hydrate .ink strokes',
      );
    });

    test('3. PdfPage.loadText() failure is logged to LocalLogService without crashing search', () async {
      final logDir = Directory(p.join(tempRoot.path, 'logs_root'));
      final logger = LocalLogService(rootDirectory: logDir);

      final ctrl = NotebookEditorController();
      addTearDown(ctrl.dispose);
      ctrl.pages[0].outlineTitle = 'Laplace Transform';

      final searchService = NotebookSearchService(
        pdfTextExtractor: (_) async =>
            throw StateError('Simulated PDFium text extraction failure'),
      );

      // Register logger on LocalLogService.instance or verify via instance
      LocalLogService.instance.initializeSync(logDir);

      final results = await searchService.search(
        notebook: ctrl,
        query: 'Laplace',
      );

      expect(results, hasLength(1));
      expect(results.single.kind, NotebookSearchMatchKind.outlineTitle);

      final logContent = await logger.readLogs();
      expect(
        logContent,
        contains('Simulated PDFium text extraction failure'),
        reason:
            'PDF text extraction failures must be recorded via LocalLogService',
      );
    });
  });
}
