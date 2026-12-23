// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/jump_to_page_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/notebook_search_bar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_thumbnails_drawer.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

Widget _wrapWithApp(
  Widget child, {
  required AppDirectories dirs,
  LibraryRepository? repo,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
      if (repo != null) libraryRepositoryProvider.overrideWithValue(repo),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('M9 — Sidecar outlineTitle & PdfReadingFilter persistence', () {
    test('PageSidecarData encodes/decodes outlineTitle and keeps legacy compat', () {
      const legacyJson =
          '{"version":1,"rotationQuarterTurns":1,"isBookmarked":true,"objects":[]}';
      final decodedLegacy = PageSidecarData.decodeJson(legacyJson);
      expect(decodedLegacy.rotationQuarterTurns, 1);
      expect(decodedLegacy.isBookmarked, isTrue);
      expect(decodedLegacy.outlineTitle, isNull);
      expect(decodedLegacy.hasOutlineTitle, isFalse);

      const withTitle = PageSidecarData(
        outlineTitle: '  Chapter 3 — Maxwell Equations  ',
      );
      expect(withTitle.isEmpty, isFalse);
      final encoded = withTitle.encodeJson();
      final decoded = PageSidecarData.decodeJson(encoded);
      expect(decoded.outlineTitle, 'Chapter 3 — Maxwell Equations');
      expect(decoded.hasOutlineTitle, isTrue);

      // Whitespace-only title normalizes to null and counts as empty.
      const blankTitle = PageSidecarData(outlineTitle: '   ');
      expect(blankTitle.hasOutlineTitle, isFalse);
      expect(blankTitle.isEmpty, isTrue);
      expect(
        PageSidecarData.decodeJson(blankTitle.encodeJson()).outlineTitle,
        isNull,
      );
    });

    test('PdfReadingFilter persists in EditorPreferencesStore with safe fallback', () async {
      final tmp = await Directory.systemTemp.createTemp('inknotes_m9_pref_');
      try {
        final dirs = AppDirectories(overrideRootDir: tmp);
        final store = EditorPreferencesStore(directories: dirs);

        // Legacy preferences JSON without pdfReadingFilter defaults to original.
        final legacyState = EditorPreferencesStore.fromJson(
          const <String, dynamic>{'version': 1, 'penWidth': 3.0},
        );
        expect(legacyState.pdfReadingFilter, PdfReadingFilter.original);

        // Unknown filter string falls back safely to original.
        expect(
          PdfReadingFilter.fromStorageName('unknown_mode'),
          PdfReadingFilter.original,
        );

        // Color matrix invariants: original = null, night & sepia = 4x5 matrix.
        expect(PdfReadingFilter.original.colorMatrix, isNull);
        expect(PdfReadingFilter.night.colorMatrix, hasLength(20));
        expect(PdfReadingFilter.sepia.colorMatrix, hasLength(20));

        // Round-trip save & load for night and sepia.
        for (final filter in const [
          PdfReadingFilter.night,
          PdfReadingFilter.sepia,
        ]) {
          await store.save(EditorToolState(pdfReadingFilter: filter));
          final loaded = await store.load();
          expect(loaded.pdfReadingFilter, filter);
        }
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('M9 — PDF TOC flattening, manual outline, Jump to Page & persistence', () {
    test(
      'PdfOutlineEntry.flattenNodes flattens nested TOC and skips empty/null',
      () {
        const nodes = <PdfOutlineNode>[
          PdfOutlineNode(
            title: '  Part I: Mechanics  ',
            dest: PdfDest(1, PdfDestCommand.fit, null),
            children: <PdfOutlineNode>[
              PdfOutlineNode(
                title: '1.1 Kinematics',
                dest: PdfDest(2, PdfDestCommand.fit, null),
                children: <PdfOutlineNode>[
                  PdfOutlineNode(
                    title: '1.1.1 Velocity',
                    dest: PdfDest(3, PdfDestCommand.fit, null),
                    children: <PdfOutlineNode>[],
                  ),
                ],
              ),
              PdfOutlineNode(
                title: '   ', // blank title ignored
                dest: PdfDest(4, PdfDestCommand.fit, null),
                children: <PdfOutlineNode>[],
              ),
              PdfOutlineNode(
                title: 'No destination',
                dest: null, // null dest ignored
                children: <PdfOutlineNode>[],
              ),
            ],
          ),
        ];

        final flat = PdfOutlineEntry.flattenNodes(nodes);
        expect(flat.length, 3);
        expect(flat[0].title, 'Part I: Mechanics');
        expect(flat[0].pdfPageNumber, 1);
        expect(flat[0].depth, 0);
        expect(flat[1].title, '1.1 Kinematics');
        expect(flat[1].pdfPageNumber, 2);
        expect(flat[1].depth, 1);
        expect(flat[2].title, '1.1.1 Velocity');
        expect(flat[2].pdfPageNumber, 3);
        expect(flat[2].depth, 2);

        // Empty PDF TOC returns empty list safely.
        expect(PdfOutlineEntry.flattenNodes(const <PdfOutlineNode>[]), isEmpty);
      },
    );

    test('manual outline, jumpToPageNumber bounds, and page reorder persist across reopen', () async {
      final tmp = await Directory.systemTemp.createTemp('inknotes_m9_repo_');
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      try {
        final dirs = AppDirectories(overrideRootDir: tmp);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        final nb = await repo.createNotebook(title: 'Physics Notes');
        final ctrl = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
          autosaveDebounce: const Duration(milliseconds: 20),
        );
        await ctrl.loadPersistedNotebook();

        ctrl.addBlankPage();
        ctrl.addBlankPage();
        expect(ctrl.pageCount, 3);

        // Set manual outline titles on pages 0 and 2.
        ctrl.setPageOutlineTitle(0, 'Introduction');
        ctrl.setPageOutlineTitle(2, 'Thermodynamics');
        expect(ctrl.manualOutlineItems.map((e) => (e.title, e.pageIndex)), [
          ('Introduction', 0),
          ('Thermodynamics', 2),
        ]);

        // Jump to page bounds check (1-based).
        expect(ctrl.jumpToPageNumber(0), isFalse);
        expect(ctrl.jumpToPageNumber(-5), isFalse);
        expect(ctrl.jumpToPageNumber(4), isFalse);
        expect(ctrl.jumpToPageNumber(2), isTrue);
        expect(ctrl.currentPageIndex, 1);

        // Reorder page 2 ('Thermodynamics') to index 0.
        final movedPageId = ctrl.pages[2].id;
        ctrl.movePage(2, 0);
        expect(ctrl.pages[0].id, movedPageId);
        expect(ctrl.manualOutlineItems.map((e) => (e.title, e.pageIndex)), [
          ('Thermodynamics', 0),
          ('Introduction', 1),
        ]);

        await ctrl.flushPendingSaves();
        ctrl.dispose();

        // Reopen from disk: verify reordered pages + persisted outline titles.
        final reopened = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );
        await reopened.loadPersistedNotebook();
        await reopened.ensureAllPagesLoaded();

        expect(reopened.pageCount, 3);
        expect(reopened.pages[0].id, movedPageId);
        expect(reopened.pages[0].outlineTitle, 'Thermodynamics');
        expect(reopened.pages[1].outlineTitle, 'Introduction');
        expect(reopened.pages[2].outlineTitle, isNull);
        reopened.dispose();
      } finally {
        await db.close();
        await tmp.delete(recursive: true);
      }
    });
  });

  group('M9 — Async In-Notebook Search Service', () {
    test('searches outline titles, text boxes, sticky notes & PDF text case-insensitively', () async {
      final ctrl = NotebookEditorController(title: 'Signals');
      ctrl.addBlankPage();
      ctrl.addBlankPage();

      ctrl.setPageOutlineTitle(0, 'Fourier Transform Overview');
      ctrl.pages[0].addObject(
        const TextPageObject(
          id: 'txt_1',
          x: 20,
          y: 20,
          width: 200,
          height: 40,
          text: 'The FOURIER integral decomposes time signals.',
        ),
      );
      ctrl.pages[1].addObject(
        const StickyNotePageObject(
          id: 'sticky_1',
          x: 30,
          y: 30,
          width: 140,
          height: 120,
          text: 'Remember fast fourier transform (FFT) complexity O(N log N)',
        ),
      );

      final service = NotebookSearchService(
        pdfTextExtractor: (page) async {
          if (page.id == ctrl.pages[2].id) {
            return 'Appendix: Discrete Fourier Series formulas and examples.';
          }
          return null;
        },
      );

      // Empty/whitespace query returns empty.
      expect(await service.search(notebook: ctrl, query: '   '), isEmpty);

      // Case-insensitive query finds all 4 sources in page order.
      final results = await service.search(notebook: ctrl, query: 'fourier');
      expect(results.length, 4);
      expect(results[0].kind, NotebookSearchMatchKind.outlineTitle);
      expect(results[0].pageIndex, 0);
      expect(results[1].kind, NotebookSearchMatchKind.textBox);
      expect(results[1].pageIndex, 0);
      expect(results[1].objectId, 'txt_1');
      expect(results[2].kind, NotebookSearchMatchKind.stickyNote);
      expect(results[2].pageIndex, 1);
      expect(results[2].objectId, 'sticky_1');
      expect(results[3].kind, NotebookSearchMatchKind.pdfText);
      expect(results[3].pageIndex, 2);

      // Highlight offsets match exact substring case-insensitively.
      for (final r in results) {
        final matched = r.snippet.substring(
          r.matchStart,
          r.matchStart + r.matchLength,
        );
        expect(matched.toLowerCase(), 'fourier');
      }

      // Non-matching query returns empty list.
      expect(
        await service.search(notebook: ctrl, query: 'nonexistent_xyz'),
        isEmpty,
      );

      // Cancellation aborts cleanly.
      expect(
        await service.search(
          notebook: ctrl,
          query: 'fourier',
          isCancelled: () => true,
        ),
        isEmpty,
      );

      ctrl.dispose();
    });

    test('searches unhydrated pages via sidecar JSON without hydrating .ink payloads', () async {
      final tmp = await Directory.systemTemp.createTemp('inknotes_m9_search_');
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      try {
        final dirs = AppDirectories(overrideRootDir: tmp);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);
        final nb = await repo.createNotebook(title: 'Long Book');

        // Seed 6 pages; put persisted ink strokes AND searchable sidecar objects
        // (outline title, TextPageObject, StickyNotePageObject, EquationPageObject,
        // InternalLinkPageObject) on page 5 (beyond the ±2 lazy hydration window
        // from page 0).
        final writer = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );
        await writer.loadPersistedNotebook();
        for (var i = 0; i < 5; i++) {
          writer.addBlankPage();
        }
        writer.pages[5].canvasController.document.addStroke(
          Stroke(
            id: 'far_ink_stroke',
            style: const StrokeStyle(
              toolType: InkToolType.ballpoint,
              colorArgb: 0xFF1A1D24,
              baseWidth: 2.5,
            ),
            points: const [
              StrokePoint(x: 20, y: 20),
              StrokePoint(x: 120, y: 40),
            ],
          ),
        );
        writer.pages[5].canvasController.bumpCommittedLayer();
        writer.setPageOutlineTitle(5, 'Laplace Criterion');
        writer.pages[5].addObject(
          const TextPageObject(
            id: 'far_txt',
            x: 10,
            y: 10,
            width: 180,
            height: 40,
            text: 'Stability via Laplace domain poles',
          ),
        );
        writer.pages[5].addObject(
          const StickyNotePageObject(
            id: 'far_sticky',
            x: 20,
            y: 60,
            width: 140,
            height: 120,
            text: 'Check Laplace ROC convergence',
          ),
        );
        writer.pages[5].addObject(
          const EquationPageObject(
            id: 'far_eq',
            x: 20,
            y: 200,
            width: 220,
            height: 50,
            latex: r'\mathcal{L}\{f(t)\} = \text{Laplace}(s)',
          ),
        );
        writer.pages[5].addObject(
          const InternalLinkPageObject(
            id: 'far_link',
            x: 20,
            y: 270,
            width: 180,
            height: 36,
            targetPageIndex: 0,
            label: 'See Laplace Proof',
          ),
        );
        writer.selectPage(0);
        await writer.flushPendingSaves();
        writer.dispose();

        // Reopen at page 0: page 5 starts unhydrated and has 0 strokes in RAM.
        final reader = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );
        try {
          await reader.loadPersistedNotebook();
          expect(reader.pages[5].isHydrated, isFalse);
          expect(reader.pages[5].canvasController.document.strokeCount, 0);
          final hydratedBeforeSearch = reader.hydratedPageCount;

          // Unsaved in-memory edit on already-hydrated page 0 must also be found.
          reader.pages[0].addObject(
            const TextPageObject(
              id: 'live_p0_txt',
              x: 10,
              y: 10,
              width: 160,
              height: 40,
              text: 'Draft Laplace intro',
            ),
          );

          final service = NotebookSearchService();
          final matches = await service.search(
            notebook: reader,
            query: 'laplace',
          );

          // Page 5 MUST remain unhydrated with zero loaded .ink strokes in memory!
          expect(reader.pages[5].isHydrated, isFalse);
          expect(reader.pages[5].canvasController.document.strokeCount, 0);
          expect(reader.hydratedPageCount, hydratedBeforeSearch);

          // Matches cover unsaved hydrated page 0 + all 5 sources on unhydrated page 5.
          expect(matches.length, 6);
          expect(matches[0].pageIndex, 0);
          expect(matches[0].objectId, 'live_p0_txt');
          expect(matches[0].kind, NotebookSearchMatchKind.textBox);

          final page5Matches = matches.where((m) => m.pageIndex == 5).toList();
          expect(page5Matches.length, 5);
          expect(
            page5Matches.map((m) => (m.kind, m.objectId)),
            containsAll(<(NotebookSearchMatchKind, String?)>[
              (NotebookSearchMatchKind.outlineTitle, null),
              (NotebookSearchMatchKind.textBox, 'far_txt'),
              (NotebookSearchMatchKind.stickyNote, 'far_sticky'),
              (NotebookSearchMatchKind.textBox, 'far_eq'),
              (NotebookSearchMatchKind.textBox, 'far_link'),
            ]),
          );

          // Navigating to the matched page hydrates its .ink strokes on demand.
          reader.selectPage(5);
          await reader.ensureWindowLoaded(5);
          expect(reader.pages[5].isHydrated, isTrue);
          expect(reader.pages[5].canvasController.document.strokeCount, 1);
          expect(
            reader.pages[5].canvasController.document.strokeById(
              'far_ink_stroke',
            ),
            isNotNull,
          );
        } finally {
          await reader.flushPendingSaves();
          reader.dispose();
        }
      } finally {
        await db.close();
        await tmp.delete(recursive: true);
      }
    });
  });

  group('M9 — Widget integration (3-tab sidebar, Go to Page, Search, Shortcuts)', () {
    testWidgets(
      '3-tab sidebar switches between Pages, Outline (manual + PDF TOC) and Bookmarks',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('inknotes_m9_side_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final dirs = AppDirectories(overrideRootDir: tmp);

        final ctrl = NotebookEditorController(title: 'Calculus');
        ctrl.addBlankPage();
        ctrl.addBlankPage();
        ctrl.selectPage(0);
        ctrl.toggleBookmark(2);
        ctrl.setPdfOutlineEntriesForTesting(const <PdfOutlineEntry>[
          PdfOutlineEntry(title: 'PDF Chapter 1', pdfPageNumber: 2, depth: 0),
          PdfOutlineEntry(title: 'PDF Section 1.1', pdfPageNumber: 3, depth: 1),
        ]);

        await tester.pumpWidget(
          _wrapWithApp(
            PageThumbnailsDrawer(
              notebookController: ctrl,
              resolveImageFile: (_) async => null,
              onImportPdf: () {},
              onEditPageTemplate: (_) {},
              onExportSinglePagePdf: (_) {},
              onClose: () {},
            ),
            dirs: dirs,
          ),
        );

        // Switch to Outline tab.
        await tester.tap(find.byKey(const Key('sidebar_tab_outline')));
        await tester.pumpAndSettle();

        // PDF TOC entries are visible and tapping jumps to the right page.
        expect(find.text('PDF Chapter 1'), findsOneWidget);
        expect(find.text('PDF Section 1.1'), findsOneWidget);

        await tester.tap(find.text('PDF Section 1.1'));
        await tester.pumpAndSettle();
        expect(ctrl.currentPageIndex, 2);

        // Add manual outline heading on current page (page 3).
        await tester.tap(
          find.byKey(const Key('outline_edit_current_page_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('outline_heading_text_field')),
          'Integration Summary',
        );
        await tester.tap(find.byKey(const Key('outline_heading_save_button')));
        await tester.pumpAndSettle();

        expect(ctrl.pages[2].outlineTitle, 'Integration Summary');
        expect(find.text('Integration Summary'), findsOneWidget);

        // Switch to Bookmarks tab -> shows bookmarked page 3.
        await tester.tap(find.byKey(const Key('sidebar_tab_bookmarks')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('bookmark_thumb_${ctrl.pages[2].id}')),
          findsOneWidget,
        );

        ctrl.dispose();
      },
    );

    testWidgets(
      'Go to Page dialog validates out-of-range input and jumps on valid page',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('inknotes_m9_jump_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final dirs = AppDirectories(overrideRootDir: tmp);
        final ctrl = NotebookEditorController(title: 'Linear Algebra');
        ctrl.addBlankPage();
        ctrl.addBlankPage();
        ctrl.selectPage(0);

        await tester.pumpWidget(
          _wrapWithApp(
            Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_jump'),
                onPressed: () =>
                    showJumpToPageDialog(ctx, notebookController: ctrl),
                child: const Text('Jump'),
              ),
            ),
            dirs: dirs,
          ),
        );

        await tester.tap(find.byKey(const Key('open_jump')));
        await tester.pumpAndSettle();

        // Out-of-range page 99 -> shows error, dialog stays open, page stays 0.
        await tester.enterText(
          find.byKey(const Key('jump_to_page_text_field')),
          '99',
        );
        await tester.tap(find.byKey(const Key('jump_to_page_confirm_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('jump_to_page_text_field')),
          findsOneWidget,
        );
        expect(ctrl.currentPageIndex, 0);

        // Valid page 3 -> jumps to index 2 and closes dialog.
        await tester.enterText(
          find.byKey(const Key('jump_to_page_text_field')),
          '3',
        );
        await tester.tap(find.byKey(const Key('jump_to_page_confirm_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('jump_to_page_text_field')), findsNothing);
        expect(ctrl.currentPageIndex, 2);

        ctrl.dispose();
      },
    );

    testWidgets(
      'NotebookSearchBar finds matches live, jumps on click, and closes on Escape',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('inknotes_m9_bar_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final dirs = AppDirectories(overrideRootDir: tmp);
        final ctrl = NotebookEditorController(title: 'Controls');
        ctrl.addBlankPage();
        ctrl.selectPage(0);
        ctrl.setPageOutlineTitle(1, 'Nyquist Stability Plot');

        var closed = false;
        NotebookSearchResult? selected;

        await tester.pumpWidget(
          _wrapWithApp(
            NotebookSearchBar(
              notebookController: ctrl,
              searchService: NotebookSearchService(),
              onSelectResult: (r) {
                selected = r;
                ctrl.selectPage(r.pageIndex);
              },
              onClose: () => closed = true,
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('notebook_search_text_field')),
          'nyquist',
        );
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('search_result_0')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('search_result_0')));
        await tester.pumpAndSettle();

        expect(selected, isNotNull);
        expect(ctrl.currentPageIndex, 1);

        // Escape inside search field invokes onClose.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(closed, isTrue);

        ctrl.dispose();
      },
    );

    testWidgets(
      'EditorScreen opens Search on Ctrl+F and Go to Page on Ctrl+G (including in Read-Only mode)',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tmp = Directory.systemTemp.createTempSync('inknotes_m9_ed_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final dirs = AppDirectories(overrideRootDir: tmp);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              screenWakeLockServiceProvider.overrideWithValue(
                const NoopScreenWakeLockService(),
              ),
            ],
            child: const InkNotesApp(
              localeOverride: Locale('en'),
              home: EditorScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enable Read-Only mode: navigation shortcuts Ctrl+F & Ctrl+G must still work!
        final readOnlyFinder = find.byKey(
          const Key('toolbar_read_only_button'),
        );
        await tester.ensureVisible(readOnlyFinder);
        await tester.pumpAndSettle();
        await tester.tap(readOnlyFinder);
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(EditorScreen)),
        );
        expect(container.read(editorToolProvider).readOnlyMode, isTrue);

        // Ctrl+F opens floating search bar.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('notebook_search_overlay')),
          findsOneWidget,
        );

        // Close search bar via close button.
        await tester.tap(find.byKey(const Key('notebook_search_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('notebook_search_overlay')), findsNothing);

        // Ctrl+G opens Go to page dialog.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyG);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyG);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('jump_to_page_text_field')),
          findsOneWidget,
        );
      },
    );
  });
}
