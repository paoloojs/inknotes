import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/rendering/page_cache_budget.dart';
import 'package:ink_notes/features/editor/rendering/page_ink_cache.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';

void main() {
  group('Milestone 4: O(1) incremental live stroke baking', () {
    test(
        'long fountain & brush strokes bake incrementally in O(1) tail while committing full lossless points',
        () {
      for (final mode in const [
        EditorActiveMode.fountainPen,
        EditorActiveMode.brushPen,
      ]) {
        final ctrl = CanvasController();
        addTearDown(ctrl.dispose);

        final tool = EditorToolState(
          activeMode: mode,
          streamline: 0.0,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        ctrl.startPointer(
          pointerId: 1,
          pagePos: const Vec2(20, 200),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 0,
          kind: PointerDeviceKind.stylus,
          toolState: tool,
        );

        // Feed 450 continuous points along a smooth wave.
        const totalSamples = 450;
        for (var i = 1; i <= totalSamples; i++) {
          final x = 20.0 + i * 1.2;
          final y = 200.0 + math.sin(i * 0.12) * 28.0;
          final p = 0.35 + 0.45 * (0.5 + 0.5 * math.cos(i * 0.08));
          ctrl.updatePointer(
            pointerId: 1,
            pagePos: Vec2(x, y),
            pressure: p,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: i * 8000,
            kind: PointerDeviceKind.stylus,
          );
        }

        // Settled prefix must be baked into chunks; active tail stays bounded O(1).
        expect(ctrl.hasLiveBakedChunks, isTrue);
        expect(ctrl.liveBakedChunkCount, greaterThanOrEqualTo(6));
        expect(ctrl.liveTailPointCount, lessThanOrEqualTo(75));

        final bakedPic = ctrl.obtainLiveBakedPicture(isDarkBackground: false);
        expect(bakedPic, isNotNull);
        // Repeated call returns exact cached picture without re-recording.
        expect(
          identical(
            bakedPic,
            ctrl.obtainLiveBakedPicture(isDarkBackground: false),
          ),
          isTrue,
        );

        ctrl.endPointer(
          pointerId: 1,
          pagePos: const Vec2(20.0 + totalSamples * 1.2, 200.0),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: (totalSamples + 1) * 8000,
        );

        // Live bake cleared cleanly; full stroke committed losslessly.
        expect(ctrl.hasLiveBakedChunks, isFalse);
        expect(ctrl.document.strokeCount, 1);
        expect(ctrl.document.strokes.first.points.length, greaterThan(400));
      }
    });

    test(
        'translucent and patterned tools (highlighter, pencil, dashed) stay on integral path without chunk baking',
        () {
      final tools = <EditorToolState>[
        const EditorToolState(
          activeMode: EditorActiveMode.highlighter,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
        const EditorToolState(
          activeMode: EditorActiveMode.pencil,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
        const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          penLineType: StrokeLineType.dashed,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      ];

      for (final tool in tools) {
        final ctrl = CanvasController();
        addTearDown(ctrl.dispose);

        ctrl.startPointer(
          pointerId: 2,
          pagePos: const Vec2(20, 100),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 0,
          kind: PointerDeviceKind.stylus,
          toolState: tool,
        );
        for (var i = 1; i <= 160; i++) {
          ctrl.updatePointer(
            pointerId: 2,
            pagePos: Vec2(20.0 + i * 2.0, 100.0 + math.sin(i * 0.1) * 12.0),
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: i * 8000,
            kind: PointerDeviceKind.stylus,
          );
        }

        expect(ctrl.hasLiveBakedChunks, isFalse);
        expect(ctrl.liveBakedChunkCount, 0);

        ctrl.endPointer(
          pointerId: 2,
          pagePos: const Vec2(340, 100),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 161 * 8000,
        );
        expect(ctrl.document.strokeCount, 1);
      }
    });
  });

  group('Milestone 4: PageCacheBudget LRU eviction', () {
    test('evicts oldest unpinned PageInkCache pictures once budget is exceeded',
        () {
      final budget = PageCacheBudget(maxCachedPages: 3);
      final docs = List<PageInkDocument>.generate(
        6,
        (i) => PageInkDocument(
          initialStrokes: [
            Stroke(
              id: 'lru-s-$i',
              style: const StrokeStyle(
                toolType: InkToolType.ballpoint,
                colorArgb: 0xFF1A1D24,
                baseWidth: 2.0,
              ),
              points: const [
                StrokePoint(x: 20, y: 20),
                StrokePoint(x: 120, y: 60),
              ],
            ),
          ],
        ),
      );
      final caches = List<PageInkCache>.generate(
        6,
        (_) => PageInkCache(budget: budget),
      );
      addTearDown(() {
        for (final c in caches) {
          c.dispose();
        }
      });

      // Populate caches 0, 1, 2 -> at cap (3), 0 evictions.
      for (var i = 0; i < 3; i++) {
        caches[i].obtainPictures(docs[i]);
      }
      expect(budget.cachedCount, 3);
      expect(budget.evictionCount, 0);
      expect(caches[0].hasCachedPictures, isTrue);

      // Pin cache 0 (active page), then populate caches 3 and 4 -> evicts 1 & 2.
      budget.pin(caches[0]);
      caches[3].obtainPictures(docs[3]);
      caches[4].obtainPictures(docs[4]);

      expect(budget.cachedCount, 3);
      expect(budget.evictionCount, 2);
      expect(caches[0].hasCachedPictures, isTrue);
      expect(caches[1].hasCachedPictures, isFalse);
      expect(caches[2].hasCachedPictures, isFalse);
      expect(caches[3].hasCachedPictures, isTrue);
      expect(caches[4].hasCachedPictures, isTrue);

      // Re-accessing an evicted cache transparently rebuilds it.
      final prevRebuilds = caches[1].rebuildCount;
      caches[1].obtainPictures(docs[1]);
      expect(caches[1].hasCachedPictures, isTrue);
      expect(caches[1].rebuildCount, prevRebuilds + 1);
      expect(budget.cachedCount, 3);
    });
  });

  group('Milestone 4: 50-page lazy hydration, lastOpenedPageIndex & export', () {
    late Directory tempRoot;
    late AppDirectories dirs;
    late LocalDatabase db;
    late PageStorageService storage;
    late LibraryRepository repo;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('ink_notes_m4_test_');
      dirs = AppDirectories(overrideRootDir: tempRoot);
      final dbFile = await dirs.databaseFile();
      db = LocalDatabase.forTesting(NativeDatabase(dbFile));
      storage = PageStorageService(directories: dirs);
      repo = LibraryRepository(database: db, storage: storage);
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
        'opens 50-page notebook lazily (±2 window), restores lastOpenedPageIndex, duplicates unvisited page, and exports all annotations',
        () async {
      final notebook = await repo.createNotebook(title: 'Corso Analisi 50p');
      final starterPages = await repo.getActivePages(notebook.id);
      final pageIds = <String>[starterPages.first.id];

      // Create 49 additional pages (total 50).
      for (var i = 1; i < 50; i++) {
        final rec = await repo.insertPage(
          notebookId: notebook.id,
          pageIndex: i,
        );
        pageIds.add(rec.id);
      }

      // Annotate 5 sparse pages: 0, 12, 25, 37, 49 with ink + sidecar text.
      const annotatedIndices = <int>[0, 12, 25, 37, 49];
      for (final idx in annotatedIndices) {
        await repo.savePageInk(
          notebookId: notebook.id,
          pageId: pageIds[idx],
          strokes: [
            Stroke(
              id: 'sparse-stroke-$idx',
              style: const StrokeStyle(
                toolType: InkToolType.fountainPen,
                colorArgb: 0xFF1D4ED8,
                baseWidth: 2.5,
              ),
              points: [
                StrokePoint(x: 30, y: 40 + idx.toDouble(), pressure: 0.5),
                StrokePoint(x: 200, y: 80 + idx.toDouble(), pressure: 0.75),
              ],
            ),
          ],
        );
        await repo.savePageSidecar(
          notebookId: notebook.id,
          pageId: pageIds[idx],
          data: PageSidecarData(
            objects: [
              TextPageObject(
                id: 'sparse-text-$idx',
                x: 40,
                y: 120,
                width: 200,
                height: 60,
                text: 'Nota pagina ${idx + 1}',
              ),
            ],
          ),
        );
      }

      // 1. Open notebook -> hydrates ONLY active page + ±2 window (3 pages at index 0).
      final budget = PageCacheBudget(maxCachedPages: 6);
      final editor = NotebookEditorController(
        notebookId: notebook.id,
        repository: repo,
        cacheBudget: budget,
      );
      await editor.loadPersistedNotebook();
      expect(editor.pageCount, 50);
      expect(editor.currentPageIndex, 0);
      expect(editor.hydratedPageCount, 3); // pages 0, 1, 2
      expect(editor.pages[0].isHydrated, isTrue);
      expect(editor.pages[0].canvasController.document.strokeCount, 1);
      expect(editor.pages[25].isHydrated, isFalse);
      expect(editor.pages[49].isHydrated, isFalse);

      // 2. Navigate to page 25 -> hydrates window 23..27 on demand.
      editor.selectPage(25);
      await editor.ensureWindowLoaded(25);
      expect(editor.pages[25].isHydrated, isTrue);
      expect(editor.pages[25].canvasController.document.strokeCount, 1);
      expect(
        (editor.pages[25].objects.first as TextPageObject).text,
        'Nota pagina 26',
      );
      expect(editor.pages[49].isHydrated, isFalse);

      // 3. Duplicate unvisited page 49 -> forces hydration and clones ink & text.
      final dup = await editor.duplicatePageAsync(49);
      expect(dup, isNotNull);
      expect(editor.pages[49].isHydrated, isTrue);
      expect(dup!.canvasController.document.strokeCount, 1);
      expect((dup.objects.first as TextPageObject).text, 'Nota pagina 50');
      expect(editor.currentPageIndex, 50);

      await editor.flushPendingSaves();
      editor.dispose();

      // 4. Reopen notebook -> automatically restores lastOpenedPageIndex (50).
      final editor2 = NotebookEditorController(
        notebookId: notebook.id,
        repository: repo,
        cacheBudget: PageCacheBudget(maxCachedPages: 6),
      );
      await editor2.loadPersistedNotebook();
      expect(editor2.pageCount, 51);
      expect(editor2.currentPageIndex, 50);
      expect(editor2.pages[50].isHydrated, isTrue);
      expect(editor2.pages[12].isHydrated, isFalse);

      // 5. Export PDF without manually visiting pages 12 & 37 ->
      //    ensureAllPagesLoaded hydrates everything and exports all annotations.
      await editor2.ensureAllPagesLoaded();
      expect(editor2.hydratedPageCount, 51);
      expect(editor2.pages[12].canvasController.document.strokeCount, 1);
      expect(editor2.pages[37].canvasController.document.strokeCount, 1);

      final exportPages = <ExportablePageData>[
        for (final pg in editor2.pages) ExportablePageData.fromSession(pg),
      ];
      final pdfBytes = await const PdfExportService().buildPdfBytes(
        title: editor2.title,
        pages: exportPages,
      );
      expect(utf8.decode(pdfBytes.sublist(0, 5)), '%PDF-');
      expect(exportPages[12].strokes.length, 1);
      expect(exportPages[37].objects.length, 1);
      expect(exportPages[49].strokes.length, 1);

      editor2.dispose();
    });
  });
}
