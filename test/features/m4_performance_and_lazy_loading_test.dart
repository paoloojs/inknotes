// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/rendering/page_cache_budget.dart';
import 'package:ink_notes/features/editor/rendering/page_ink_cache.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_autosave_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_hydration_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Milestone 4: O(1) incremental live stroke baking', () {
    test('long fountain & brush strokes bake incrementally in O(1) tail while committing full lossless points', () {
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

    test('translucent and patterned tools (highlighter, pencil, dashed) stay on integral path without chunk baking', () {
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
    test(
      'evicts oldest unpinned PageInkCache pictures once budget is exceeded',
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
      },
    );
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

    test('opens 50-page notebook lazily (±2 window), restores lastOpenedPageIndex, duplicates unvisited page, and exports all annotations', () async {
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

  group(
    'Sprint 1 (Task 1.1): Isolate-backed INK1 codec & concurrent autosave',
    () {
      late Directory tempRoot;
      late AppDirectories dirs;
      late LocalDatabase db;
      late PageStorageService storage;
      late LibraryRepository repo;

      Stroke buildRichStroke(
        String id, {
        required InkToolType toolType,
        int colorArgb = 0xFF1D4ED8,
        double baseWidth = 2.75,
        double opacity = 1.0,
        StrokeLineType lineType = StrokeLineType.solid,
        bool colorFollowsTheme = false,
        bool isUniformShape = false,
        bool simulatePressure = true,
        double pressureSensitivity = 0.72,
        int zIndex = 0,
        int pointCount = 32,
        double yOffset = 20.0,
      }) {
        return Stroke(
          id: id,
          zIndex: zIndex,
          style: StrokeStyle(
            toolType: toolType,
            colorArgb: colorArgb,
            baseWidth: baseWidth,
            opacity: opacity,
            smoothing: 0.55,
            streamline: 0.25,
            pressureSensitivity: pressureSensitivity,
            simulatePressure: simulatePressure,
            colorFollowsTheme: colorFollowsTheme,
            lineType: lineType,
            isUniformShape: isUniformShape,
          ),
          points: List<StrokePoint>.generate(
            pointCount,
            (i) => StrokePoint(
              x: 15.0 + i * 4.5,
              y: yOffset + math.sin(i * 0.25) * 18.0,
              pressure: 0.25 + 0.65 * (i / math.max(1, pointCount - 1)),
              tiltX: -0.35 + 0.7 * (i / math.max(1, pointCount - 1)),
              tiltY: 0.25 - 0.5 * (i / math.max(1, pointCount - 1)),
            ),
          ),
        );
      }

      setUp(() async {
        tempRoot = await Directory.systemTemp.createTemp(
          'ink_notes_s1_isolate_test_',
        );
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

      test('round-trips multi-tool INK1 strokes across Isolate.run and preserves 128 MB cap & .tmp validation', () async {
        final richStrokes = <Stroke>[
          buildRichStroke(
            's-fountain',
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.5,
            colorFollowsTheme: true,
            pressureSensitivity: 0.85,
            zIndex: 0,
            pointCount: 80,
            yOffset: 40,
          ),
          buildRichStroke(
            's-brush',
            toolType: InkToolType.brushPen,
            colorArgb: 0xFFB91C1C,
            baseWidth: 5.5,
            lineType: StrokeLineType.solid,
            zIndex: 1,
            pointCount: 64,
            yOffset: 100,
          ),
          buildRichStroke(
            's-highlighter',
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFACC15,
            baseWidth: 16.0,
            opacity: 0.35,
            simulatePressure: false,
            zIndex: 2,
            pointCount: 40,
            yOffset: 160,
          ),
          buildRichStroke(
            's-ballpoint-dashed',
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF047857,
            baseWidth: 1.75,
            lineType: StrokeLineType.dashed,
            isUniformShape: true,
            zIndex: 3,
            pointCount: 30,
            yOffset: 220,
          ),
          buildRichStroke(
            's-pencil-dotted',
            toolType: InkToolType.pencil,
            colorArgb: 0xFF334155,
            baseWidth: 3.0,
            opacity: 0.55,
            lineType: StrokeLineType.dotted,
            zIndex: 4,
            pointCount: 48,
            yOffset: 280,
          ),
        ];

        final relPath = await storage.savePageStrokes(
          notebookId: 'nb-isolate-rt',
          pageId: 'pg-rt',
          strokes: richStrokes,
        );

        // On-disk bytes remain exact ZLib + INK1 v3 readable by InkBinaryCodec.
        final file = await storage.resolveFile(relPath);
        final diskBytes = await file.readAsBytes();
        final directDecoded = InkBinaryCodec.decodeZlib(diskBytes);
        final isolateDecoded = await storage.loadPageStrokes(relPath);

        expect(isolateDecoded.length, richStrokes.length);
        expect(directDecoded.length, richStrokes.length);
        for (var i = 0; i < richStrokes.length; i++) {
          final expected = richStrokes[i];
          final actual = isolateDecoded[i];
          expect(actual.id, expected.id);
          expect(actual.zIndex, expected.zIndex);
          expect(actual.style.toolType, expected.style.toolType);
          expect(actual.style.colorArgb, expected.style.colorArgb);
          expect(
            actual.style.baseWidth,
            closeTo(expected.style.baseWidth, 1e-4),
          );
          expect(actual.style.opacity, closeTo(expected.style.opacity, 1e-4));
          expect(
            actual.style.pressureSensitivity,
            closeTo(expected.style.pressureSensitivity, 1e-4),
          );
          expect(
            actual.style.simulatePressure,
            expected.style.simulatePressure,
          );
          expect(
            actual.style.colorFollowsTheme,
            expected.style.colorFollowsTheme,
          );
          expect(actual.style.lineType, expected.style.lineType);
          expect(actual.style.isUniformShape, expected.style.isUniformShape);
          expect(actual.points.length, expected.points.length);
          for (var j = 0; j < expected.points.length; j++) {
            expect(actual.points[j].x, closeTo(expected.points[j].x, 1e-4));
            expect(actual.points[j].y, closeTo(expected.points[j].y, 1e-4));
            expect(
              actual.points[j].pressure,
              closeTo(expected.points[j].pressure, 1e-4),
            );
            expect(
              actual.points[j].tiltX,
              closeTo(expected.points[j].tiltX, 1e-4),
            );
            expect(
              actual.points[j].tiltY,
              closeTo(expected.points[j].tiltY, 1e-4),
            );
          }
        }

        // Bounded decompression cap propagates InkPayloadTooLargeException
        // across the isolate boundary without quarantining or mutating disk.
        final tooLarge = await storage.loadPageStrokesWithRecovery(
          relPath,
          maxDecompressedBytes: 128,
        );
        expect(tooLarge.payloadTooLarge, isTrue);
        expect(tooLarge.maxAllowedBytes, 128);
        expect(tooLarge.wasCorrupted, isFalse);
        expect(tooLarge.quarantinedCorruptPath, isNull);
        expect(await file.readAsBytes(), equals(diskBytes));

        // Orphan .tmp validation on isolate: oversized .tmp stays untouched,
        // corrupt .tmp is quarantined, valid .tmp is promoted.
        final orphanRelPath = PageStorageService.relativeInkPath(
          'nb-isolate-rt',
          'pg-orphan',
        );
        final orphanTarget = await storage.resolveFile(orphanRelPath);
        final orphanTmp = PageStorageService.tempFileFor(orphanTarget);

        await orphanTmp.writeAsBytes(diskBytes, flush: true);
        final oversizedTmpPromoted = await storage.recoverOrphanTempFile(
          orphanTarget,
          maxInkDecompressedBytes: 128,
        );
        expect(oversizedTmpPromoted, isFalse);
        expect(await orphanTmp.exists(), isTrue);
        expect(await orphanTarget.exists(), isFalse);

        // With normal cap, valid orphan .tmp promotes cleanly.
        final validTmpPromoted = await storage.recoverOrphanTempFile(
          orphanTarget,
        );
        expect(validTmpPromoted, isTrue);
        expect(await orphanTarget.exists(), isTrue);
        expect(await orphanTmp.exists(), isFalse);

        // Corrupt .tmp is quarantined without overwriting primary.
        await orphanTmp.writeAsBytes(
          Uint8List.fromList(const <int>[0x78, 0x9C, 0xFF, 0x00, 0xDE, 0xAD]),
          flush: true,
        );
        final corruptPromoted = await storage.recoverOrphanTempFile(
          orphanTarget,
        );
        expect(corruptPromoted, isFalse);
        expect(await orphanTmp.exists(), isFalse);
        final quarantined = orphanTarget.parent
            .listSync()
            .where(
              (e) => p.basename(e.path).startsWith('pg-orphan.ink.corrupt.'),
            )
            .toList();
        expect(quarantined.length, 1);
      });

      test('savePageStrokes freezes an immutable snapshot before awaiting isolate encode', () async {
        final mutableStrokes = <Stroke>[
          buildRichStroke(
            'snap-initial',
            toolType: InkToolType.ballpoint,
            pointCount: 40,
          ),
        ];

        final saveFuture = storage.savePageStrokes(
          notebookId: 'nb-snap',
          pageId: 'pg-snap',
          strokes: mutableStrokes,
        );

        // Mutate caller-owned list immediately on the main isolate while the
        // isolate encode is in flight.
        mutableStrokes.add(
          buildRichStroke(
            'snap-mutated-after-call',
            toolType: InkToolType.fountainPen,
            pointCount: 40,
          ),
        );
        mutableStrokes.clear();

        final relPath = await saveFuture;
        final loaded = await storage.loadPageStrokes(relPath);
        expect(loaded.map((s) => s.id).toList(), <String>['snap-initial']);
      });

      test('rapid back-to-back autosaves while mutating strokes have zero race conditions and persist the latest snapshot', () async {
        final notebook = await repo.createNotebook(title: 'Concurrent Burst');
        final pageRecord = (await repo.getActivePages(notebook.id)).single;

        final editor = NotebookEditorController(
          notebookId: notebook.id,
          repository: repo,
          autosaveDebounce: const Duration(milliseconds: 25),
        );
        addTearDown(editor.dispose);
        await editor.loadPersistedNotebook();

        final statusHistory = <NotebookSaveStatus>[];
        editor.saveStatus.addListener(() {
          statusHistory.add(editor.saveStatus.value);
        });

        final page = editor.currentPage;
        final flushFutures = <Future<void>>[];
        const totalBursts = 20;

        // Interleave heavy stroke mutations and unawaited flushPendingSaves()
        // calls so multiple isolate-backed saves overlap and coalesce cleanly.
        for (var i = 0; i < totalBursts; i++) {
          page.canvasController.document.addStroke(
            buildRichStroke(
              'burst-stroke-$i',
              toolType: InkToolType.values[i % InkToolType.values.length],
              pointCount: 60,
              yOffset: 20.0 + i * 12.0,
              zIndex: i,
            ),
          );
          page.canvasController.committedLayerVersion.value++;

          // Trigger overlapping flushes on every second stroke while keeping
          // mutations running synchronously on the main isolate.
          if (i.isOdd) {
            flushFutures.add(editor.flushPendingSaves());
          }
          if (i % 5 == 0) {
            page.addObject(
              TextPageObject(
                id: 'burst-text-$i',
                x: 30,
                y: 40.0 + i * 10,
                width: 160,
                height: 40,
                text: 'Note $i',
              ),
            );
          }
        }

        // Wait for all queued flushes and issue a final barrier flush.
        await Future.wait(flushFutures);
        await editor.flushPendingSaves();

        expect(editor.isSaving, isFalse);
        expect(editor.hasDirtyPages, isFalse);
        expect(editor.saveStatus.value, NotebookSaveStatus.saved);
        expect(statusHistory.last, NotebookSaveStatus.saved);

        // Verify persisted .ink file contains EVERY stroke in order with zero
        // lost strokes or out-of-order clobbering.
        final persistedStrokes = await storage.loadPageStrokes(
          pageRecord.inkFileRelPath,
        );
        expect(
          persistedStrokes.map((s) => s.id).toList(),
          List<String>.generate(totalBursts, (i) => 'burst-stroke-$i'),
        );

        final persistedSidecar = await storage.loadPageSidecar(
          notebookId: notebook.id,
          pageId: pageRecord.id,
        );
        expect(persistedSidecar.objects.length, 4);
      });

      test('edits arriving while an isolate-backed autosave is in flight stay dirty and flush via follow-up debounce', () async {
        final notebook = await repo.createNotebook(title: 'Mid-Flight Edits');
        final pageRecord = (await repo.getActivePages(notebook.id)).single;

        final editor = NotebookEditorController(
          notebookId: notebook.id,
          repository: repo,
          autosaveDebounce: const Duration(milliseconds: 250),
        );
        addTearDown(editor.dispose);
        await editor.loadPersistedNotebook();

        final page = editor.currentPage;
        page.canvasController.document.addStroke(
          buildRichStroke('first-wave', toolType: InkToolType.fountainPen),
        );
        page.canvasController.committedLayerVersion.value++;

        // Kick off Batch 1 without awaiting it yet.
        final firstFlush = editor.flushPendingSaves();

        // Immediately draw more strokes while Batch 1 is encoding on isolate.
        page.canvasController.document.addStroke(
          buildRichStroke('second-wave-a', toolType: InkToolType.brushPen),
        );
        page.canvasController.committedLayerVersion.value++;
        page.canvasController.document.addStroke(
          buildRichStroke('second-wave-b', toolType: InkToolType.highlighter),
        );
        page.canvasController.committedLayerVersion.value++;

        await firstFlush;
        // Newer strokes arrived after Batch 1's snapshot -> must remain dirty
        // (or already queued in-flight by the follow-up debounce) and not
        // falsely report saved until Batch 2 finishes writing.
        expect(editor.hasDirtyPages || editor.isSaving, isTrue);
        expect(editor.saveStatus.value, NotebookSaveStatus.saving);

        // Wait for debounce timer to trigger the follow-up save automatically.
        for (var attempt = 0; attempt < 150; attempt++) {
          if (editor.saveStatus.value == NotebookSaveStatus.saved &&
              !editor.isSaving &&
              !editor.hasDirtyPages) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(editor.hasDirtyPages, isFalse);
        expect(editor.saveStatus.value, NotebookSaveStatus.saved);

        final persisted = await storage.loadPageStrokes(
          pageRecord.inkFileRelPath,
        );
        expect(persisted.map((s) => s.id).toList(), <String>[
          'first-wave',
          'second-wave-a',
          'second-wave-b',
        ]);
      });

      test('NotebookHydrationCoordinator safely ignores disposed/removed pages and preserves concurrent edits during isolate hydration', () async {
        final notebook = await repo.createNotebook(title: 'Hydration Safety');
        final firstPageRec = (await repo.getActivePages(notebook.id)).single;
        final secondPageRec = await repo.insertPage(
          notebookId: notebook.id,
          pageIndex: 1,
        );

        await repo.savePageInk(
          notebookId: notebook.id,
          pageId: firstPageRec.id,
          strokes: <Stroke>[
            buildRichStroke('disk-p1', toolType: InkToolType.fountainPen),
          ],
        );
        await repo.savePageInk(
          notebookId: notebook.id,
          pageId: secondPageRec.id,
          strokes: <Stroke>[
            buildRichStroke('disk-p2', toolType: InkToolType.brushPen),
          ],
        );

        final budget = PageCacheBudget(maxCachedPages: 4);
        final hydration = NotebookHydrationCoordinator(cacheBudget: budget);
        addTearDown(hydration.dispose);

        final page1 = EditorPageSession(
          id: firstPageRec.id,
          inkFileRelPath: firstPageRec.inkFileRelPath,
          isHydrated: false,
          cacheBudget: budget,
        );
        final page2 = EditorPageSession(
          id: secondPageRec.id,
          inkFileRelPath: secondPageRec.inkFileRelPath,
          isHydrated: false,
          cacheBudget: budget,
        );
        final pages = <EditorPageSession>[page1, page2];
        addTearDown(() {
          for (final pg in pages) {
            pg.dispose();
          }
        });

        final saveStatus = ValueNotifier<NotebookSaveStatus>(
          NotebookSaveStatus.idle,
        );
        addTearDown(saveStatus.dispose);
        final autosave = NotebookAutosaveCoordinator(
          notebookId: notebook.id,
          repository: repo,
          debounce: const Duration(milliseconds: 500),
          saveStatus: saveStatus,
          isDisposed: () => false,
          getPages: () => pages,
          getCurrentPageIndex: () => 0,
          isPageHydrating: hydration.isHydrating,
          ensurePageLoaded: (idx) => hydration.ensurePageLoaded(
            index: idx,
            pages: pages,
            notebookId: notebook.id,
            repository: repo,
            isDisposed: () => false,
            onMetadataChanged: () {},
          ),
        );
        addTearDown(autosave.cancelTimer);
        autosave.attachPageListeners(page1);
        autosave.attachPageListeners(page2);

        // Start isolate-backed hydration for both pages simultaneously.
        final loadP1 = hydration.ensurePageLoaded(
          index: 0,
          pages: pages,
          notebookId: notebook.id,
          repository: repo,
          isDisposed: () => false,
          onMetadataChanged: () {},
        );
        final loadP2 = hydration.ensurePageLoaded(
          index: 1,
          pages: pages,
          notebookId: notebook.id,
          repository: repo,
          isDisposed: () => false,
          onMetadataChanged: () {},
        );

        // 1) Delete and dispose page 2 while its isolate decode is in flight.
        pages.removeAt(1);
        autosave.detachPageListeners(page2);
        page2.dispose();

        // 2) Draw a concurrent stroke on unhydrated page 1 while its isolate
        //    decode is still in flight.
        page1.canvasController.document.addStroke(
          buildRichStroke(
            'live-concurrent-p1',
            toolType: InkToolType.ballpoint,
          ),
        );
        page1.canvasController.committedLayerVersion.value++;

        // Neither hydration throws (disposed page2 is safely ignored).
        await Future.wait(<Future<void>>[loadP1, loadP2]);

        expect(page1.isHydrated, isTrue);
        expect(
          page1.canvasController.document.strokes.map((s) => s.id).toSet(),
          <String>{'disk-p1', 'live-concurrent-p1'},
        );
        expect(autosave.hasDirtyPages, isTrue);

        // Flushing saves both the hydrated disk stroke and the concurrent edit.
        await autosave.flushPendingSaves();
        final mergedPersisted = await storage.loadPageStrokes(
          firstPageRec.inkFileRelPath,
        );
        expect(mergedPersisted.map((s) => s.id).toSet(), <String>{
          'disk-p1',
          'live-concurrent-p1',
        });
      });
    },
  );
}
