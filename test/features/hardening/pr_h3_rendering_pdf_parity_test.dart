// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/space_cut.dart';
import 'package:ink_notes/features/editor/presentation/widgets/canvas_hud_overlays.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_panel.dart';
import 'package:ink_notes/features/editor/rendering/geometry_tool_painter.dart';
import 'package:ink_notes/features/editor/rendering/lasso_screenshot_service.dart';
import 'package:ink_notes/features/editor/rendering/page_stroke_cache.dart';
import 'package:ink_notes/features/editor/rendering/paper_template_painter.dart';
import 'package:ink_notes/features/editor/rendering/pdf_page_layer.dart';
import 'package:ink_notes/features/editor/rendering/space_cut_overlay_painter.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_cache_models.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_layer_rasterizer.dart';
import 'package:ink_notes/features/editor/rendering/stroke_path_cache.dart';
import 'package:ink_notes/features/editor/rendering/tool_hover_cursor.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/library/data/bulk_pdf_export_coordinator.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    hide Notebook;
import 'package:ink_notes/features/library/data/notebook_export_helper.dart';
import 'package:ink_notes/features/library/data/page_storage_recovery.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_dto.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/data/pdf_import_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/presentation/widgets/pdf_password_dialog.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_updates_section.dart';
import 'package:ink_notes/features/updates/data/update_checker_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Stroke _makeStroke(String id, {double x = 20, double y = 30}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
  ),
  points: <StrokePoint>[
    StrokePoint(x: x, y: y, pressure: 0.5),
    StrokePoint(x: x + 60, y: y + 20, pressure: 0.7),
  ],
);

Future<ui.Image> _solidImage(int w, int h, Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = color,
  );
  final pic = recorder.endRecording();
  try {
    return await pic.toImage(w, h);
  } finally {
    pic.dispose();
  }
}

final class _ControlledRasterizer extends StrokeLayerRasterizer {
  _ControlledRasterizer();

  int activeBakes = 0;
  int maxConcurrentBakes = 0;
  final List<(int w, int h)> mergeRequestedSizes = <(int, int)>[];
  Completer<void>? holdNextFullBake;
  Completer<void>? fullBakeEntered;
  Completer<void>? holdNextMerge;
  Completer<void>? mergeEntered;

  @override
  Future<StrokeLayerRasterResult?> bakeFull({
    required List<Stroke> strokesSnapshot,
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
    StrokePathCache? pathCache,
  }) async {
    activeBakes++;
    if (activeBakes > maxConcurrentBakes) maxConcurrentBakes = activeBakes;
    try {
      fullBakeEntered?.complete();
      fullBakeEntered = null;
      final gate = holdNextFullBake;
      holdNextFullBake = null;
      if (gate != null) await gate.future;
      final img = await _solidImage(pixelWidth, pixelHeight, Colors.blue);
      return StrokeLayerRasterResult(pensImage: img);
    } finally {
      activeBakes--;
    }
  }

  @override
  Future<StrokeLayerRasterResult?> bakeIncrementalMerge({
    required ui.Image? baseHighlightersImage,
    required ui.Image? basePensImage,
    required List<Stroke> mergeHighlighters,
    required List<Stroke> mergePens,
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    required bool isDarkBackground,
    StrokePathCache? pathCache,
  }) async {
    activeBakes++;
    if (activeBakes > maxConcurrentBakes) maxConcurrentBakes = activeBakes;
    mergeRequestedSizes.add((pixelWidth, pixelHeight));
    try {
      mergeEntered?.complete();
      mergeEntered = null;
      final gate = holdNextMerge;
      holdNextMerge = null;
      if (gate != null) await gate.future;
      return await super.bakeIncrementalMerge(
        baseHighlightersImage: baseHighlightersImage,
        basePensImage: basePensImage,
        mergeHighlighters: mergeHighlighters,
        mergePens: mergePens,
        logicalBounds: logicalBounds,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        isDarkBackground: isDarkBackground,
        pathCache: pathCache,
      );
    } finally {
      activeBakes--;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PR-H3 Block 1: Stroke Raster Cache & PdfPageLayer', () {
    const a4 = ui.Rect.fromLTWH(0, 0, 595, 842);

    test(
      'P1-01: incrementalMerge queued during post-zoom full bake uses live '
      'post-zoom dimensions and rasterizer rejects mismatched baseImage',
      () async {
        final rasterizer = _ControlledRasterizer();
        final cache = PageStrokeCache(
          enableIncrementalAppend: true,
          maxWarmStrokes: 1,
          zoomDebounce: Duration.zero,
          incrementalMergeDebounce: Duration.zero,
          rasterizer: rasterizer,
        );
        addTearDown(cache.dispose);

        final doc = PageInkDocument();
        doc.addStroke(_makeStroke('s1'));
        await cache.bakeNow(document: doc, logicalBounds: a4, zoomScale: 1.0);
        expect(cache.cachedPixelWidth, 595);
        expect(cache.cachedPixelHeight, 842);

        // Start a 2.0x full bake and hold it in flight.
        final fullGate = Completer<void>();
        final fullEntered = Completer<void>();
        rasterizer.holdNextFullBake = fullGate;
        rasterizer.fullBakeEntered = fullEntered;

        cache.obtainOrSchedule(
          document: doc,
          logicalBounds: a4,
          zoomScale: 2.0,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await fullEntered.future;

        // Append a stroke while the 2.0x full bake is still in flight ->
        // incremental merge queues behind the active full bake.
        doc.addStroke(_makeStroke('s2', x: 80));
        cache.obtainOrSchedule(
          document: doc,
          logicalBounds: a4,
          zoomScale: 2.0,
        );

        // Release the 2.0x full bake and let the queued incremental merge run.
        fullGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(cache.cachedPixelWidth, 1190);
        expect(cache.cachedPixelHeight, 1684);
        expect(cache.bakedStrokeCount, 2);
        if (rasterizer.mergeRequestedSizes.isNotEmpty) {
          expect(rasterizer.mergeRequestedSizes.last, (1190, 1684));
        }

        // Direct guard: mismatched baseImage dimensions return null cleanly.
        final smallBase = await _solidImage(100, 100, Colors.red);
        addTearDown(smallBase.dispose);
        final mismatch = await const StrokeLayerRasterizer()
            .bakeIncrementalMerge(
              baseHighlightersImage: null,
              basePensImage: smallBase,
              mergeHighlighters: const <Stroke>[],
              mergePens: <Stroke>[_makeStroke('s3')],
              logicalBounds: a4,
              pixelWidth: 200,
              pixelHeight: 200,
              isDarkBackground: false,
            );
        expect(mismatch, isNull);
      },
    );

    test('P1-02: invalidate() during in-flight bake preserves 1-slot serialization', () async {
      final rasterizer = _ControlledRasterizer();
      final cache = PageStrokeCache(
        mutationDebounce: Duration.zero,
        rasterizer: rasterizer,
      );
      addTearDown(cache.dispose);

      final doc = PageInkDocument()..addStroke(_makeStroke('s1'));
      final gate1 = Completer<void>();
      final entered1 = Completer<void>();
      rasterizer.holdNextFullBake = gate1;
      rasterizer.fullBakeEntered = entered1;

      cache.obtainOrSchedule(document: doc, logicalBounds: a4, zoomScale: 1.0);
      await entered1.future;
      expect(cache.inFlightBakeCount, 1);

      // Invalidate while bake #1 is still running -> slot stays locked.
      cache.invalidate();
      expect(cache.inFlightBakeCount, 1);

      // Request bake #2 while bake #1 is still in flight -> must queue, not overlap.
      cache.obtainOrSchedule(document: doc, logicalBounds: a4, zoomScale: 1.0);
      expect(rasterizer.maxConcurrentBakes, 1);

      gate1.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(rasterizer.maxConcurrentBakes, 1);
      expect(cache.hasCachedImages, isTrue);
      expect(cache.inFlightBakeCount, 0);
    });

    test(
      'P1-03: Undo of tail stroke during in-flight incremental merge discards '
      'stale texture without corrupting base snapshot',
      () async {
        final rasterizer = _ControlledRasterizer();
        final cache = PageStrokeCache(
          enableIncrementalAppend: true,
          maxWarmStrokes: 1,
          incrementalMergeDebounce: Duration.zero,
          rasterizer: rasterizer,
        );
        addTearDown(cache.dispose);

        final doc = PageInkDocument()..addStroke(_makeStroke('s1'));
        await cache.bakeNow(document: doc, logicalBounds: a4, zoomScale: 1.0);
        expect(cache.bakedStrokeCount, 1);

        final mergeGate = Completer<void>();
        final mergeEntered = Completer<void>();
        rasterizer.holdNextMerge = mergeGate;
        rasterizer.mergeEntered = mergeEntered;

        doc.addStroke(_makeStroke('s2', x: 100));
        cache.obtainOrSchedule(
          document: doc,
          logicalBounds: a4,
          zoomScale: 1.0,
        );
        await mergeEntered.future;

        // Undo s2 while incremental merge is in flight!
        expect(doc.undo(), isTrue);
        expect(doc.strokeCount, 1);

        mergeGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Base snapshot stays valid with bakedStrokeCount == 1; stale merge discarded.
        expect(cache.hasCachedImages, isTrue);
        expect(cache.bakedStrokeCount, 1);
        expect(cache.incrementalMergeCount, 0);
      },
    );

    test('P1-04: PdfPageLayer caps GPU texture edge <= 3072 px on 10000x7000 pt CAD page', () {
      final scale = PdfPageLayer.computeDesiredRenderScale(
        pageWidth: 10000.0,
        pageHeight: 7000.0,
        zoom: 3.0,
        devicePixelRatio: 2.0,
        isThumbnail: false,
      );
      expect((10000.0 * scale).round(), lessThanOrEqualTo(3072));
      expect((7000.0 * scale).round(), lessThanOrEqualTo(3072));
      expect(scale, greaterThan(0.05));
    });
  });

  group('PR-H3 Block 2: PDF export/import, Bulk SAF ZIP & Privacy', () {
    test('P0/P1: Vector PDF export sanitizes StickyNote non-Latin-1 glyphs and '
        'layers ImagePageObject beneath vector ink', () async {
      final pngImg = await _solidImage(16, 16, const Color(0xFF00AA55));
      final pngByteData = await pngImg.toByteData(
        format: ui.ImageByteFormat.png,
      );
      pngImg.dispose();
      final pngBytes = pngByteData!.buffer.asUint8List();

      final page = ExportablePageData(
        widthPt: 595,
        heightPt: 842,
        style: const PageStyle(template: PaperTemplate.blank),
        strokes: <Stroke>[
          Stroke(
            id: 'ink1',
            style: const StrokeStyle(
              toolType: InkToolType.fountainPen,
              colorArgb: 0xFFCC1122,
              baseWidth: 2.5,
            ),
            points: const <StrokePoint>[
              StrokePoint(x: 50, y: 60, pressure: 0.5),
              StrokePoint(x: 110, y: 80, pressure: 0.7),
            ],
          ),
        ],
        objects: <PageObject>[
          const ImagePageObject(
            id: 'img1',
            x: 40,
            y: 40,
            width: 120,
            height: 120,
            zIndex: 10,
            imageRelPath: 'img.png',
          ),
          const StickyNotePageObject(
            id: 'note1',
            x: 200,
            y: 80,
            width: 180,
            height: 120,
            zIndex: 20,
            text: 'Prezzo €10 — “α → β” …\nRiga 2 😀',
          ),
        ],
        imageBytesByObjectId: <String, Uint8List>{'img1': pngBytes},
      );

      final pdfBytes = await const PdfExportService().buildPdfBytes(
        title: 'Hardening StickyNote & Image Layer',
        pages: <ExportablePageData>[page],
      );
      expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');

      // Verify ImagePageObject XObject (/x... Do) is emitted BEFORE vector ink
      // stroke color/path operators in the PDF page content stream.
      final latin1Str = latin1.decode(pdfBytes, allowInvalid: true);
      expect(
        latin1Str.contains('/Subtype/Image') ||
            latin1Str.contains('/Subtype /Image'),
        isTrue,
      );
      final decompressedStreams = <String>[];
      var cursor = 0;
      while (true) {
        final sIdx = latin1Str.indexOf('stream\n', cursor);
        if (sIdx < 0) break;
        final contentStart = sIdx + 7;
        final eIdx = latin1Str.indexOf('endstream', contentStart);
        if (eIdx < 0) break;
        cursor = eIdx + 9;
        var rawSlice = pdfBytes.sublist(contentStart, eIdx);
        while (rawSlice.isNotEmpty &&
            (rawSlice.last == 10 || rawSlice.last == 13)) {
          rawSlice = rawSlice.sublist(0, rawSlice.length - 1);
        }
        try {
          final decoded = zlib.decode(rawSlice);
          decompressedStreams.add(latin1.decode(decoded, allowInvalid: true));
        } catch (_) {
          // Non-FlateDecode stream (e.g. raw image payload); skip.
        }
      }
      final pageStream = decompressedStreams.firstWhere(
        (s) => s.contains(' Do') && s.contains('0.8 '),
        orElse: () => '',
      );
      expect(pageStream, isNotEmpty);
      final imageDrawIdx = pageStream.indexOf(' Do');
      final inkColorIdx = pageStream.indexOf('0.8 ');
      expect(imageDrawIdx, greaterThanOrEqualTo(0));
      expect(inkColorIdx, greaterThan(imageDrawIdx));
    });

    test('P1: computePdfBackdropPngDimensions preserves aspect ratio on 2000x800 pt', () {
      final (w, h) = computePdfBackdropPngDimensions(2000.0, 800.0);
      expect(w, 2400);
      expect(h, 960);
      expect(w / h, closeTo(2000.0 / 800.0, 1e-3));
    });

    test(
      'P1: NotebookExportHelper disambiguates homonymous failed notebooks & '
      'BulkPdfExportCoordinator filters trashed notebooks and exports ZIP',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'inknotes_pr_h3_bulk_',
        );
        addTearDown(() async {
          if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
        });
        final dirs = AppDirectories(overrideRootDir: tempRoot);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = LibraryRepository(
          database: db,
          storage: PageStorageService(directories: dirs),
        );

        final f1 = await repo.createFolder(name: 'Folder A');
        final f2 = await repo.createFolder(name: 'Folder B');
        final nb1 = await repo.createNotebook(
          title: 'SameTitle',
          folderId: f1.id,
        );
        final nb2 = await repo.createNotebook(
          title: 'SameTitle',
          folderId: f2.id,
        );
        final trashed = await repo.createNotebook(title: 'TrashedNb');
        await repo.softDeleteNotebook(trashed.id);

        // Make both homonymous notebooks fail (0 active pages).
        for (final nb in <Notebook>[nb1, nb2]) {
          final pages = await repo.getActivePages(nb.id);
          for (final pg in pages) {
            await repo.softDeletePage(pg.id, nb.id);
          }
        }

        final exportDir = Directory(p.join(tempRoot.path, 'out'));
        final failResult =
            await NotebookExportHelper.exportNotebooksToDirectory(
              notebooks: <Notebook>[nb1, nb2],
              destinationDirPath: exportDir.path,
              repository: repo,
              exportService: const PdfExportService(),
              options: const PdfExportOptions(),
            );
        expect(failResult.failureCount, 2);
        expect(failResult.failedNotebooks.length, 2);

        // Active selection resolver filters trashed notebooks cleanly.
        final validNb = await repo.createNotebook(title: 'ValidExport');
        final resolved =
            await BulkPdfExportCoordinator.resolveActiveSelectedNotebooks(
              selectedIds: <String>[validNb.id, trashed.id],
              visibleNotebooks: const <Notebook>[],
              repository: repo,
            );
        expect(resolved.map((n) => n.id).toList(), <String>[validNb.id]);

        // Android / SAF ZIP export packages PDFs cleanly and never calls Directory('content://...').
        expect(
          BulkPdfExportCoordinator.isSafContentUri(
            'content://com.android.externalstorage.documents/tree/primary',
          ),
          isTrue,
        );
        Uint8List? capturedZip;
        String? capturedFileName;
        final zipOutcome = await BulkPdfExportCoordinator.exportNotebooksAsZip(
          notebooks: <Notebook>[validNb],
          repository: repo,
          exportService: const PdfExportService(),
          options: const PdfExportOptions(),
          saveZipBytes: ({required fileName, required bytes}) async {
            capturedFileName = fileName;
            capturedZip = bytes;
            return 'content://saved/$fileName';
          },
        );
        expect(zipOutcome.wasCancelled, isFalse);
        expect(zipOutcome.result.successCount, 1);
        expect(capturedFileName, endsWith('.zip'));
        expect(capturedZip, isNotNull);
        final decodedArchive = ZipDecoder().decodeBytes(capturedZip!);
        expect(decodedArchive.files, hasLength(1));
        expect(decodedArchive.files.single.name, 'ValidExport.pdf');
      },
    );

    test('P1: PdfImportService cleans up source.pdf after dispose on DB/0-page failure', () async {
      final tempRoot = await Directory.systemTemp.createTemp(
        'inknotes_pr_h3_pdf_import_',
      );
      addTearDown(() async {
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });
      final dirs = AppDirectories(overrideRootDir: tempRoot);
      final storage = PageStorageService(directories: dirs);
      final db = LocalDatabase.forTesting(NativeDatabase.memory());

      // Create a valid 1-page PDF, then close DB before import so transaction throws!
      final samplePdfBytes = await const PdfExportService().buildPdfBytes(
        title: 'RollbackTest',
        pages: <ExportablePageData>[
          ExportablePageData(
            widthPt: 200,
            heightPt: 200,
            style: const PageStyle(template: PaperTemplate.blank),
            strokes: const <Stroke>[],
            objects: const <PageObject>[],
          ),
        ],
      );
      final sourcePdf = File(p.join(tempRoot.path, 'rollback.pdf'));
      await sourcePdf.writeAsBytes(samplePdfBytes, flush: true);

      await db.close();
      final importer = PdfImportService(database: db, storage: storage);
      await expectLater(
        importer.importPdfAsNotebook(sourcePdfPath: sourcePdf.path),
        throwsA(anything),
      );

      // Notebook directory must be cleanly removed after pdfDoc.dispose()!
      final notebooksDir = await dirs.notebooksDir();
      final leftover = notebooksDir.existsSync()
          ? notebooksDir.listSync()
          : <FileSystemEntity>[];
      expect(leftover, isEmpty);
    });

    testWidgets(
      'P1: PdfPasswordDialog disables keyboard learning/suggestions and '
      'SettingsUpdatesSection reports launchUrl=false',
      (WidgetTester tester) async {
        final logDir = Directory.systemTemp.createTempSync(
          'inknotes_log_pr_h3_',
        );
        final logService = LocalLogService(rootDirectory: logDir);
        addTearDown(() {
          if (logDir.existsSync()) {
            try {
              logDir.deleteSync(recursive: true);
            } on FileSystemException {
              // Ignore transient Windows file handle during teardown.
            }
          }
        });

        await tester.pumpWidget(
          ProviderScope(
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const PdfPasswordDialog(documentTitle: 'Secret.pdf'),
                      SettingsUpdatesSection(
                        currentVersion: '1.0.3',
                        logService: logService,
                        onCheckForUpdates: (_) async =>
                            UpdateCheckResult.updateAvailable(
                              currentVersion: '1.0.3',
                              latestVersion: '1.0.4',
                              releaseUrl: Uri.parse(
                                'https://example.com/release',
                              ),
                            ),
                        onLaunchReleaseUrl: (_) async => false,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tf = tester.widget<TextField>(
          find.byKey(const Key('pdf_password_input')),
        );
        expect(tf.autocorrect, isFalse);
        expect(tf.enableSuggestions, isFalse);
        expect(tf.enableIMEPersonalizedLearning, isFalse);
        expect(tf.keyboardType, TextInputType.visiblePassword);

        await tester.tap(
          find.byKey(const Key('settings_check_updates_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_open_release_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_release_url_launch_error')),
          findsOneWidget,
        );
      },
    );
  });

  group('PR-H3 Block 3: View Parity (Whiteboard, Lasso, Cursor, Paper, Spread, Zoombox)', () {
    test('Whiteboard unbounded GeometryToolController, SpaceCut & GeometryToolPainter zoom', () {
      final cc = CanvasController(isWhiteboard: true);
      addTearDown(cc.dispose);

      // GeometryToolController allows negative & > (595, 842) centers.
      cc.geometryTool.setVisible(true, center: const Vec2(-400, -300));
      expect(cc.geometryTool.state.center, const Vec2(-400, -300));
      cc.geometryTool.moveTo(const Vec2(1200, 1500));
      expect(cc.geometryTool.state.center, const Vec2(1200, 1500));

      // SpaceCutEngine unbounded works at negative coordinates.
      final negStroke = _makeStroke('neg', x: -200, y: -150);
      final plan = SpaceCutEngine.computePlan(
        cutY: -200,
        rawDeltaY: -80,
        strokes: <Stroke>[negStroke],
        objects: const <PageObject>[],
        unbounded: true,
      );
      expect(plan.beforeStrokes, hasLength(1));
      expect(plan.deltaY, -80.0);
      expect(plan.isClamped, isFalse);

      // GeometryToolPainter repaints when zoomNotifier notifies.
      final zoomNotifier = ValueNotifier<double>(1.0);
      addTearDown(zoomNotifier.dispose);
      final painter = GeometryToolPainter(
        controller: cc.geometryTool,
        isDarkBackground: false,
        readZoom: () => zoomNotifier.value,
        zoomListenable: zoomNotifier,
        unbounded: true,
        formatCm: (v) => '$v cm',
        formatDeg: (v) => '$v°',
      );
      var repaints = 0;
      painter.addListener(() => repaints++);
      zoomNotifier.value = 2.0;
      expect(repaints, 1);

      // SpaceCutOverlayPainter accepts explicit visibleWorldRect.
      final scPainter = SpaceCutOverlayPainter(
        controller: cc,
        isDarkBackground: false,
        readZoom: () => 1.0,
        visibleWorldRect: const Rect.fromLTRB(-500, -400, 1200, 1000),
        formatDeltaLabel: (d) => '$d pt',
      );
      expect(scPainter.visibleWorldRect, isNotNull);
    });

    test('P1-05: LassoScreenshotService handles Whiteboard out-of-origin, '
        'rotated page dimensions, and long StickyNote text', () async {
      // 1. Whiteboard negative coordinates.
      final wbPage = EditorPageSession(
        id: 'wb1',
        isWhiteboard: true,
        style: const PageStyle(
          template: PaperTemplate.grid,
          background: PageBackground.cream,
        ),
        initialStrokes: <Stroke>[_makeStroke('wb_s1', x: -260, y: -220)],
      );
      addTearDown(wbPage.dispose);
      final wbPng = await LassoScreenshotService.renderRegionPng(
        page: wbPage,
        region: const Rect2D(-280, -240, -180, -140),
        resolveImageFile: (_) async => null,
        pixelRatio: 1.0,
      );
      expect(wbPng, isNotNull);
      expect(wbPng!.length, greaterThan(32));

      // 2. Rotated page (90° CW -> swaps output width and height) + long StickyNote.
      final rotPage = EditorPageSession(
        id: 'rot1',
        width: 400,
        height: 200,
        rotationQuarterTurns: 1,
        initialObjects: <PageObject>[
          StickyNotePageObject(
            id: 'sn1',
            x: 20,
            y: 20,
            width: 100,
            height: 60,
            zIndex: 1,
            text: List<String>.filled(40, 'Overflowing sticky text').join(' '),
          ),
        ],
      );
      addTearDown(rotPage.dispose);
      final rotPng = await LassoScreenshotService.renderRegionPng(
        page: rotPage,
        region: const Rect2D(10, 10, 210, 90), // 200x80 -> with pad 10: 220x100
        resolveImageFile: (_) async => null,
        pixelRatio: 1.0,
        padding: 10.0,
        pageLabelBuilder: (n) => 'Pagina $n',
      );
      expect(rotPng, isNotNull);
      final codec = await ui.instantiateImageCodec(rotPng!);
      final frame = await codec.getNextFrame();
      addTearDown(() {
        frame.image.dispose();
        codec.dispose();
      });
      // Unrotated crop is 220x100 -> 90° CW rotated PNG is 100x220!
      expect(frame.image.width, 100);
      expect(frame.image.height, 220);
    });

    test('P1-08 & P1-09: ToolHoverCursor rotates chisel/rect tips with page '
        'rotation & PaperTemplatePainter respects drawPaperFill: false on dark style', () async {
      final fp0 = ToolHoverCursorGeometry.highlighterFootprintDp(
        baseWidth: 20.0,
        zoom: 1.0,
        tip: HighlighterTip.chisel,
        pageRotationQuarterTurns: 0,
      );
      final fp1 = ToolHoverCursorGeometry.highlighterFootprintDp(
        baseWidth: 20.0,
        zoom: 1.0,
        tip: HighlighterTip.chisel,
        pageRotationQuarterTurns: 1,
      );
      expect(fp1.angleRadians - fp0.angleRadians, closeTo(math.pi / 2, 1e-6));

      final rectFp1 = ToolHoverCursorGeometry.highlighterFootprintDp(
        baseWidth: 20.0,
        zoom: 1.0,
        tip: HighlighterTip.rectangle,
        pageRotationQuarterTurns: 1,
      );
      expect(rectFp1.angleRadians, closeTo(math.pi / 2, 1e-6));

      // PaperTemplatePainter with drawPaperFill: false + dark style must
      // render identical light-paper grid pixels as white style + drawPaperFill: false.
      Future<Uint8List> renderTemplate(PageBackground bg) async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, const Rect.fromLTWH(0, 0, 120, 120));
        PaperTemplatePainter(
          style: PageStyle(template: PaperTemplate.grid, background: bg),
          drawPaperFill: false,
        ).paint(canvas, const Size(120, 120));
        final pic = recorder.endRecording();
        final img = await pic.toImage(120, 120);
        final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        img.dispose();
        pic.dispose();
        return bd!.buffer.asUint8List();
      }

      final darkNoFill = await renderTemplate(PageBackground.dark);
      final whiteNoFill = await renderTemplate(PageBackground.white);
      expect(darkNoFill, whiteNoFill);
    });

    testWidgets(
      'TwoPageSpreadView mounts CanvasLassoToolbarOverlay and PolylineDraftPillOverlay',
      (WidgetTester tester) async {
        final notebook = NotebookEditorController()..addBlankPage();
        notebook.pages.first.canvasController.document.addStroke(
          _makeStroke('s1'),
        );
        addTearDown(notebook.dispose);
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: TwoPageSpreadView(
                  notebookController: notebook,
                  templateRevision: 0,
                  zoomNotifier: zoomNotifier,
                  resolveImageFile: (_) async => null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CanvasLassoToolbarOverlay), findsAtLeastNWidgets(1));

        // Activate a polyline draft on page 1 -> PolylineDraftPillOverlay appears.
        notebook.pages.first.canvasController.polylineDraft.addVertex(
          const Vec2(50, 50),
          const EditorToolState(
            activeMode: EditorActiveMode.shape,
            selectedShapeKind: PresetShapeKind.polyline,
          ),
        );
        await tester.pump();
        expect(find.byType(PolylineDraftPillOverlay), findsOneWidget);
        expect(find.byKey(const Key('polyline_draft_pill')), findsOneWidget);
      },
    );

    testWidgets(
      'ZoomboxPanel filters non-drawing object tools, commits Shapes on virgin '
      'page, honors page rotation, anchors auto-advance to contentRect, and '
      'fires onEraseAutoDeselect once',
      (WidgetTester tester) async {
        // 1. Rotation coordinate mapping & contentRect auto-advance check.
        final zbCtrl = ZoomboxController(
          pageSize: const Size(595, 842),
          initialTargetRect: const Rect.fromLTWH(100, 100, 200, 100),
        )..setEnabled(true);
        addTearDown(zbCtrl.dispose);

        // Under pillarboxing (wide panel 800x200 with 90° rotated 100x200 target):
        // visual target is 100x200 -> contentRect is 100x200 centered at x=350..450!
        const widePanel = Size(800, 200);
        final rotContent = zbCtrl.computePanelContentRect(
          widePanel,
          rotationQuarterTurns: 1,
        );
        expect(rotContent.left, closeTo(350.0, 1e-3));
        expect(rotContent.right, closeTo(450.0, 1e-3));
        // Point in empty right pillarbox gutter (x=780) is NOT in auto-advance zone!
        expect(
          zbCtrl.isPointInAutoAdvanceZone(
            const Offset(780, 100),
            widePanel,
            rotationQuarterTurns: 1,
          ),
          isFalse,
        );
        // Point inside rightmost 22% of contentRect (x=440, y=100) IS in auto-advance zone!
        expect(
          zbCtrl.isPointInAutoAdvanceZone(
            const Offset(440, 100),
            widePanel,
            rotationQuarterTurns: 1,
          ),
          isTrue,
        );
        // Round-trip panelToPage <-> pageToPanel with 90° rotation.
        final mappedPage = zbCtrl.panelToPage(
          const Offset(400, 150),
          widePanel,
          rotationQuarterTurns: 1,
        );
        final mappedBack = zbCtrl.pageToPanel(
          mappedPage,
          widePanel,
          rotationQuarterTurns: 1,
        );
        expect(mappedBack.dx, closeTo(400.0, 1e-4));
        expect(mappedBack.dy, closeTo(150.0, 1e-4));

        // 2. Widget checks: TextBox tool draws 0 ink, Shape tool saves on virgin page,
        //    and Eraser fires onEraseAutoDeselect strictly once.
        final page = EditorPageSession(
          id: 'zb_page',
          initialStrokes: <Stroke>[_makeStroke('erase_me', x: 120, y: 120)],
        );
        addTearDown(page.dispose);
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);
        var autoDeselectCalls = 0;

        const labels = ZoomboxPanelLabels(
          title: 'Zoom',
          moveLeftTooltip: 'Left',
          moveRightTooltip: 'Right',
          carriageReturnTooltip: 'CR',
          autoAdvanceTooltip: 'Auto',
          autoAdvanceLabel: 'Auto',
          zoomOutTooltip: '-',
          zoomInTooltip: '+',
          closeTooltip: 'X',
        );

        Future<void> mountWithTool(EditorToolState ts) async {
          await tester.pumpWidget(
            ProviderScope(
              child: InkNotesApp(
                localeOverride: const Locale('en'),
                home: Scaffold(
                  body: SizedBox(
                    width: 600,
                    height: 300,
                    child: ZoomboxPanel(
                      controller: zbCtrl,
                      page: page,
                      toolState: ts,
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                      labels: labels,
                      onClose: () {},
                      onEraseAutoDeselect: () => autoDeselectCalls++,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
        }

        // Non-drawing object tool (TextBox) -> must NOT draw spurious ink!
        await mountWithTool(
          const EditorToolState(activeMode: EditorActiveMode.textBox),
        );
        final surface = find.byKey(const Key('zoombox_writing_surface'));
        final rect = tester.getRect(surface);
        final g1 = await tester.startGesture(
          rect.center - const Offset(30, 0),
          kind: PointerDeviceKind.stylus,
        );
        await g1.moveBy(const Offset(60, 10));
        await g1.up();
        await tester.pump();
        expect(page.canvasController.document.strokeCount, 1);

        // Shape tool on untouched virgin page -> commits a ShapePageObject!
        await mountWithTool(
          const EditorToolState(
            activeMode: EditorActiveMode.shape,
            selectedShapeKind: PresetShapeKind.square,
          ),
        );
        final g2 = await tester.startGesture(
          rect.center - const Offset(40, 20),
          kind: PointerDeviceKind.stylus,
        );
        await g2.moveBy(const Offset(80, 40));
        await g2.up();
        await tester.pump();
        expect(page.objects.whereType<ShapePageObject>(), hasLength(1));

        // Eraser with auto-deselect -> fires callback strictly ONCE (no double trigger).
        await mountWithTool(
          const EditorToolState(
            activeMode: EditorActiveMode.strokeEraser,
            eraserAutoDeselect: true,
          ),
        );
        final g3 = await tester.startGesture(
          rect.center,
          kind: PointerDeviceKind.stylus,
        );
        await g3.moveBy(const Offset(20, 0));
        await g3.up();
        await tester.pump();
        expect(autoDeselectCalls, 1);
      },
    );
  });

  group('PR-H3 Block 5: PageStorageRecovery quarantine fallback', () {
    test('moveToQuarantine relocates corrupt file cleanly', () async {
      final dir = await Directory.systemTemp.createTemp('inknotes_quarantine_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final target = File(p.join(dir.path, 'page1.ink'));
      await target.writeAsBytes(const <int>[1, 2, 3], flush: true);

      final quarantined = await PageStorageRecovery.moveToQuarantine(
        target,
        target: target,
      );
      expect(await File(quarantined).exists(), isTrue);
      expect(await target.exists(), isFalse);
      expect(await File(quarantined).readAsBytes(), const <int>[1, 2, 3]);
    });
  });
}
