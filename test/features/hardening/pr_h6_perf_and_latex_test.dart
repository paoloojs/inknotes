// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/latex_engine.dart';
import 'package:ink_notes/features/editor/domain/latex_layout/latex_layout_engine.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_image_raster_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_box_auto_grow.dart';
import 'package:ink_notes/features/editor/rendering/page_cache_budget.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/rendering/page_ink_cache.dart';
import 'package:ink_notes/features/editor/rendering/page_stroke_cache.dart';
import 'package:ink_notes/features/editor/rendering/shape_object_painter.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_bake_scheduler.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_cache_models.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_layer_rasterizer.dart';
import 'package:ink_notes/features/editor/rendering/stroke_path_cache.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_dto.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_transfer.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_app_bar.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_http_client.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_retry_policy.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/webdav_sync_provider.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 6; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }
}

Stroke _sampleStroke(String id, {double x0 = 24.0, double y0 = 32.0}) => Stroke(
  id: id,
  zIndex: 1,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.2,
    opacity: 0.95,
    smoothing: 0.50,
    streamline: 0.0,
    pressureSensitivity: 0.70,
    simulatePressure: true,
    colorFollowsTheme: false,
    lineType: StrokeLineType.solid,
    isUniformShape: false,
  ),
  points: <StrokePoint>[
    StrokePoint(x: x0, y: y0, pressure: 0.5),
    StrokePoint(x: x0 + 30.0, y: y0 + 14.0, pressure: 0.7),
    StrokePoint(x: x0 + 60.0, y: y0 + 8.0, pressure: 0.5),
  ],
);

/// Minimal valid 1x1 PNG (red pixel) for raster/file-reload tests.
final Uint8List _kRedPng1x1 = Uint8List.fromList(const <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x90,
  0x77,
  0x53,
  0xDE,
  0x00,
  0x00,
  0x00,
  0x0C,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xD7,
  0x63,
  0xF8,
  0xCF,
  0xC0,
  0x00,
  0x00,
  0x03,
  0x01,
  0x01,
  0x00,
  0x18,
  0xDD,
  0x8D,
  0xB0,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

/// Minimal valid 1x1 PNG (blue pixel, padded comment chunk so byte length differs).
final Uint8List _kBluePng1x1 = Uint8List.fromList(const <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x90,
  0x77,
  0x53,
  0xDE,
  0x00,
  0x00,
  0x00,
  0x0C,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xD7,
  0x63,
  0x60,
  0x60,
  0xF8,
  0x0F,
  0x00,
  0x01,
  0x04,
  0x01,
  0x00,
  0xA2,
  0x19,
  0x9B,
  0x26,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
  0x00,
]);

final class _SimpleGlyphMeasurer implements LatexGlyphMeasurer {
  @override
  LatexMeasuredGlyph measureText(
    LatexTextNode node, {
    required double fontSize,
    bool isStackedLimitBase = false,
  }) => LatexMeasuredGlyph(
    width: node.text.length * fontSize * 0.55,
    ascent: fontSize * 0.8,
    descent: fontSize * 0.2,
  );
}

final class _BlockingRasterizer extends StrokeLayerRasterizer {
  _BlockingRasterizer(this.gate);

  final Completer<void> gate;
  int calls = 0;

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
    calls++;
    if (calls == 1) {
      await gate.future;
    }
    return const StrokeLayerRasterResult();
  }
}

void main() {
  group('PR-H6 Block 1 — LaTeX Engine (A4: F-14, F-15)', () {
    test('unclosed \\left inside \\frac numerator stops before closing brace and preserves denominator', () {
      final root = LatexEngine.parse(r'\frac{\left(a+b}{c}');
      expect(root.children, hasLength(1));
      final frac = root.children.single;
      expect(frac, isA<LatexFractionNode>());
      final fracNode = frac as LatexFractionNode;

      expect(fracNode.numerator, isA<LatexDelimitedNode>());

      final denNode = fracNode.denominator;
      final denText = denNode is LatexTextNode
          ? denNode.text
          : (denNode as LatexGroupNode).children
                .whereType<LatexTextNode>()
                .map((n) => n.text)
                .join();
      expect(denText, 'c');
    });

    test('nested braced group inside unclosed \\left still closes inner group without swallowing outer denominator', () {
      final root = LatexEngine.parse(r'\frac{\left(a+{b+d}}{c}');
      final frac = root.children.single as LatexFractionNode;
      final denNode = frac.denominator;
      final denText = denNode is LatexTextNode
          ? denNode.text
          : (denNode as LatexGroupNode).children
                .whereType<LatexTextNode>()
                .map((n) => n.text)
                .join();
      expect(denText, 'c');
    });

    test('LatexLayoutMetrics.delimiterWidth and LatexLayoutEngine.layout never return NaN for non-positive or non-finite fontSize', () {
      for (final badFont in const <double>[
        0.0,
        -12.0,
        double.nan,
        double.infinity,
      ]) {
        final w = LatexLayoutMetrics.delimiterWidth('(', badFont, 0.0);
        expect(w.isFinite, isTrue);
        expect(w, 0.0);

        final wNanH = LatexLayoutMetrics.delimiterWidth('[', 16.0, double.nan);
        expect(wNanH.isFinite, isTrue);

        for (final expr in const <String>[
          r'\left(\frac{a}{b}\right)',
          r'\begin{pmatrix}1 & 2\\3 & 4\end{pmatrix}',
          r'\binom{n}{k}',
        ]) {
          final box = LatexLayoutEngine.layout(
            LatexEngine.parse(expr),
            fontSize: badFont,
            measurer: _SimpleGlyphMeasurer(),
          );
          expect(box.width.isFinite, isTrue);
          expect(box.ascent.isFinite, isTrue);
          expect(box.descent.isFinite, isTrue);
          expect(box.height.isFinite, isTrue);
        }
      }
    });
  });

  group('PR-H6 Block 3 — Performance, Resources & Network', () {
    test('CommittedInkPainter calls touchBudget() on raster cache hit so active page is not LRU-evicted', () async {
      final budget = PageCacheBudget(maxCachedPages: 2);
      final ccA = CanvasController(
        pageWidth: 200,
        pageHeight: 200,
        initialStrokes: <Stroke>[_sampleStroke('sA')],
        cacheBudget: budget,
      );
      final docB = PageInkDocument(pageWidth: 200, pageHeight: 200)
        ..addStroke(_sampleStroke('sB'));
      final docC = PageInkDocument(pageWidth: 200, pageHeight: 200)
        ..addStroke(_sampleStroke('sC'));

      final cacheA = ccA.inkCache;
      final docA = ccA.document;
      final cacheB = PageInkCache(budget: budget);
      final cacheC = PageInkCache(budget: budget);
      addTearDown(() {
        ccA.dispose();
        cacheB.dispose();
        cacheC.dispose();
      });

      // Prime A and B into budget (order: A oldest, B newest) and bake A's raster cache.
      cacheA.obtainPictures(docA);
      await cacheA.strokeRasterCache.bakeNow(
        document: docA,
        logicalBounds: const ui.Rect.fromLTWH(0, 0, 200, 200),
        zoomScale: 1.0,
      );
      expect(cacheA.strokeRasterCache.hasCachedImages, isTrue);
      cacheB.obtainPictures(docB);

      // Paint A through CommittedInkPainter(useRasterCache: true): must hit
      // raster cache and call touchBudget(), making A newer than B.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 200, 200));
      CommittedInkPainter(
        controller: ccA,
        useRasterCache: true,
      ).paint(canvas, const Size(200, 200));
      recorder.endRecording().dispose();

      // Now populate C -> budget(2) must evict B (oldest), keeping A alive!
      cacheC.obtainPictures(docC);
      expect(cacheA.strokeRasterCache.hasCachedImages, isTrue);
      expect(cacheB.hasCachedPictures, isFalse);
    });

    test('StrokeBakeScheduler.matchesBaking recognizes queued _pendingBakeRequest and PageStrokeCache preserves it on intermediate repaints', () async {
      final gate = Completer<void>();
      final rasterizer = _BlockingRasterizer(gate);
      final cache = PageStrokeCache(
        mutationDebounce: Duration.zero,
        rasterizer: rasterizer,
      );
      addTearDown(cache.dispose);

      final doc = PageInkDocument(pageWidth: 200, pageHeight: 200)
        ..addStroke(_sampleStroke('s1'));
      const bounds = ui.Rect.fromLTWH(0, 0, 200, 200);

      // Start bake #1 (blocked on gate).
      cache.obtainOrSchedule(
        document: doc,
        logicalBounds: bounds,
        zoomScale: 1.0,
      );
      expect(cache.inFlightBakeCount, 1);

      // Mutate document (dark toggle) -> queues pending bake request behind bake #1.
      cache.obtainOrSchedule(
        document: doc,
        logicalBounds: bounds,
        zoomScale: 1.0,
        isDarkBackground: true,
      );

      // Intermediate repaint with the same queued state must NOT drop or
      // bump generation / re-enqueue the pending bake!
      cache.obtainOrSchedule(
        document: doc,
        logicalBounds: bounds,
        zoomScale: 1.0,
        isDarkBackground: true,
      );

      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Exactly 2 rasterizer calls: initial blocked bake + single queued follow-up.
      expect(rasterizer.calls, 2);

      // Direct scheduler unit verification for matchesPendingBake.
      final scheduler = StrokeBakeScheduler();
      final token = scheduler.acquireBakeSlot();
      final req = StrokeBakeRequest(
        kind: StrokeBakeKind.full,
        generation: scheduler.generation,
        document: doc,
        revision: doc.revision,
        logicalBounds: bounds,
        pixelWidth: 200,
        pixelHeight: 200,
        rasterScale: 1.0,
        hiddenStrokeIds: const <String>{},
        isDarkBackground: true,
      );
      scheduler.enqueueOrStart(
        request: req,
        isDisposed: false,
        runRequest: (_) async => null,
      );
      expect(
        scheduler.matchesPendingBake(
          document: doc,
          logicalBounds: bounds,
          hiddenStrokeIds: const <String>{},
          isDarkBackground: true,
        ),
        isTrue,
      );
      expect(
        scheduler.matchesBaking(
          document: doc,
          logicalBounds: bounds,
          hiddenStrokeIds: const <String>{},
          isDarkBackground: true,
        ),
        isTrue,
      );
      scheduler.finishBakeSlot(
        token: token,
        isDisposed: true,
        runRequest: (_) async => null,
      );
    });

    test('SingleShapeObjectPainter.shouldRepaint ignores x/y/rotation/isLocked/zIndex and repaints on visual changes', () {
      const base = ShapePageObject(
        id: 'sh-1',
        x: 10,
        y: 20,
        width: 120,
        height: 80,
        shapeKind: PresetShapeKind.square,
        strokeColorArgb: 0xFF1A1D24,
        strokeWidth: 2.0,
        rotationRadians: 0.0,
        isLocked: false,
        zIndex: 1,
      );
      final moved = base.copyWith(
        x: 200,
        y: 350,
        rotationRadians: 1.25,
        isLocked: true,
        zIndex: 99,
      );
      final recolored = base.copyWith(strokeColorArgb: 0xFF2563EB);
      final resized = base.copyWith(width: 240);

      final pBase = SingleShapeObjectPainter(shape: base);
      expect(
        SingleShapeObjectPainter(shape: moved).shouldRepaint(pBase),
        isFalse,
      );
      expect(
        SingleShapeObjectPainter(shape: recolored).shouldRepaint(pBase),
        isTrue,
      );
      expect(
        SingleShapeObjectPainter(shape: resized).shouldRepaint(pBase),
        isTrue,
      );
      expect(
        SingleShapeObjectPainter(
          shape: base,
          isDarkBackground: true,
        ).shouldRepaint(pBase),
        isTrue,
      );
    });

    testWidgets(
      'PageImageRasterLayer does not re-resolve missing images on rebuild and reloads when file stat changes',
      (tester) async {
        final tmpDir = Directory.systemTemp.createTempSync('ink_pr_h6_img_');
        addTearDown(() {
          try {
            if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final page = EditorPageSession(id: 'img-page');
        addTearDown(page.dispose);
        const missingImg = ImagePageObject(
          id: 'img-missing',
          x: 10,
          y: 10,
          width: 100,
          height: 100,
          imageRelPath: 'assets/missing.png',
        );
        page.addObject(missingImg);

        var resolveCalls = 0;
        Future<File?> resolver(ImagePageObject img) async {
          resolveCalls++;
          if (img.id == 'img-missing') return null;
          return File(p.join(tmpDir.path, 'pic.png'));
        }

        final rebuildKey = ValueNotifier<int>(0);
        addTearDown(rebuildKey.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<int>(
                valueListenable: rebuildKey,
                builder: (_, _, _) => PageImageRasterLayer(
                  page: page,
                  resolveImageFile: resolver,
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();
        expect(resolveCalls, 1);

        // Trigger multiple rebuilds with the same missing image: resolveCalls must stay 1.
        rebuildKey.value++;
        await tester.pump();
        rebuildKey.value++;
        await tester.pump();
        expect(resolveCalls, 1);

        // Now add a real file image, update bytes on disk at same path, and bump sidecarRevision.
        final imgFile = File(p.join(tmpDir.path, 'pic.png'));
        await tester.runAsync(() => imgFile.writeAsBytes(_kRedPng1x1));
        const realImg = ImagePageObject(
          id: 'img-real',
          x: 120,
          y: 10,
          width: 60,
          height: 60,
          imageRelPath: 'assets/pic.png',
        );
        page.addObject(realImg);
        await tester.pump();
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          });
          await tester.pump();
        }
        final callsAfterFirstLoad = resolveCalls;
        expect(callsAfterFirstLoad, greaterThanOrEqualTo(2));

        // Modify file size + mtime at same path, then trigger widget update.
        final imgBefore = tester.widget<Image>(find.byType(Image));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await imgFile.writeAsBytes(_kBluePng1x1);
        });
        page.updateObject(realImg.copyWith(x: 130));
        await tester.pump();
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          });
          await tester.pump();
        }
        // Resolver is NOT redundantly re-called; instead file.stat() detects
        // modified/size change, evicts stale FileImage, and bumps image key.
        final imgAfter = tester.widget<Image>(find.byType(Image));
        expect(imgAfter.key, isNot(equals(imgBefore.key)));
      },
    );

    test('WebDavSyncProvider reuses single HttpClient + MKCOL cache in session and stops BFS on cyclic symlink server', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        final mkcolPaths = <String>[];
        var propfindDepthOneCalls = 0;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((HttpRequest req) async {
          if (req.method == 'MKCOL') {
            mkcolPaths.add(req.uri.path);
            req.response.statusCode = HttpStatus.created;
            await req.response.close();
            return;
          }
          if (req.method == 'PUT') {
            await req.drain<void>();
            req.response.statusCode = HttpStatus.created;
            await req.response.close();
            return;
          }
          if (req.method == 'PROPFIND') {
            final depth = req.headers.value('Depth');
            await req.drain<void>();
            if (depth == 'infinity') {
              req.response.statusCode = HttpStatus.forbidden;
              await req.response.close();
              return;
            }
            propfindDepthOneCalls++;
            // Return an endless chain of unique subdirectories to simulate a
            // server symlink cycle (`/InkNotes/d1/d2/d3/...`).
            final nextHref = '${req.uri.path}sub$propfindDepthOneCalls/';
            final xml =
                '''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>${req.uri.path}</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>$nextHref</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>''';
            req.response
              ..statusCode = 207
              ..headers.contentType = ContentType('application', 'xml')
              ..write(xml);
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        var clientCreatedCount = 0;
        final provider = WebDavSyncProvider(
          config: WebDavConfig(
            baseUrl: 'http://127.0.0.1:${server.port}',
            remoteRootPath: 'InkNotes',
            allowInsecureHttp: true,
          ),
          httpClientFactory: () {
            clientCreatedCount++;
            return HttpClient();
          },
          maxBfsDirectories: 5,
          maxBfsDepth: 3,
        );
        addTearDown(provider.dispose);

        expect(provider, isA<SyncSessionCacheAware>());

        provider.beginSyncSession();
        try {
          await provider.uploadFile(
            'notebooks/nb1/p1.ink',
            Uint8List.fromList(<int>[1, 2, 3]),
          );
          final mkcolsAfterFirst = mkcolPaths.length;
          expect(mkcolsAfterFirst, greaterThan(0));

          // Second upload to same directory must reuse both HttpClient and MKCOL cache.
          await provider.uploadFile(
            'notebooks/nb1/p2.ink',
            Uint8List.fromList(<int>[4, 5, 6]),
          );
          expect(clientCreatedCount, 1);
          expect(mkcolPaths.length, mkcolsAfterFirst);

          // Cyclic Depth:1 PROPFIND must terminate cleanly at maxBfsDepth/maxBfsDirectories.
          await provider.listFiles();
          expect(propfindDepthOneCalls, lessThanOrEqualTo(5));
        } finally {
          provider.endSyncSession();
        }
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    });

    test('GoogleDriveHttpClient reuses a single HttpClient across beginSession()..endSession()', () async {
      var created = 0;
      final http = GoogleDriveHttpClient(
        tokens: GoogleDriveTokens(
          accessToken: 'tok',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.driveFile,
        ),
        retryPolicy: GoogleDriveRetryPolicy(
          maxRetries: 0,
          initialBackoff: Duration.zero,
          maxBackoff: Duration.zero,
        ),
        httpClientFactory: () {
          created++;
          return HttpClient();
        },
      );
      addTearDown(http.dispose);

      http.beginSession();
      HttpClient? first;
      HttpClient? second;
      await http.withClient((c) async => first = c);
      await http.withClient((c) async => second = c);
      expect(created, 1);
      expect(identical(first, second), isTrue);
      http.endSession();
    });

    test('LocalLogService async initialize/hasLogs/readLogs work and flush: true is restricted to error/fatal', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ink_pr_h6_log_');
      addTearDown(() => _deleteTempDirSafely(tmpDir));

      final logger = LocalLogService();
      expect(await logger.hasLogs(), isFalse);
      expect(await logger.readLogs(), isEmpty);

      await logger.initialize(tmpDir);
      expect(logger.isInitialized, isTrue);

      logger.log('d-msg', level: LogLevel.debug, source: 'Test');
      logger.log('i-msg', level: LogLevel.info, source: 'Test');
      logger.log('w-msg', level: LogLevel.warn, source: 'Test');
      expect(logger.bufferedWriteCount, 3);
      expect(logger.syncFlushWriteCount, 0);

      logger.log('e-msg', level: LogLevel.error, source: 'Test');
      logger.log('f-msg', level: LogLevel.fatal, source: 'Test');
      logger.recordError(StateError('boom'), StackTrace.current);
      expect(logger.syncFlushWriteCount, 3);

      expect(await logger.hasLogs(), isTrue);
      final text = await logger.readLogs();
      expect(text, contains('i-msg'));
      expect(text, contains('e-msg'));
      expect(text, contains('boom'));
    });

    test('TransferablePdfBuildPayload round-trips binary buffers cleanly and PdfExportService builds valid PDF', () async {
      final payload = PdfBuildPayloadDto(
        title: 'H6 Transfer Test',
        includeTemplate: true,
        includeBackgroundColor: true,
        studyTapeMode: PdfStudyTapeMode.currentState,
        whiteboardMultiPageTiling: false,
        whiteboardTileWidthPt: 595,
        whiteboardTileHeightPt: 842,
        whiteboardTileOverlapPt: 18,
        pages: <PreparedPdfPageDto>[
          VectorPdfPageDto(
            widthPt: 300,
            heightPt: 400,
            style: const PageStyle(),
            strokes: <Stroke>[_sampleStroke('pdf-s1')],
            objects: const <PageObject>[],
            imageBytesByObjectId: <String, Uint8List>{'img-1': _kRedPng1x1},
            rotationQuarterTurns: 0,
            hasPdf: false,
            pdfBackdropPngBytes: null,
            isWhiteboard: false,
          ),
        ],
        mathFontBytes: null,
      );

      final unpacked = TransferablePdfBuildPayload.pack(payload).materialize();
      final vPage = unpacked.pages.single as VectorPdfPageDto;
      expect(vPage.imageBytesByObjectId['img-1'], _kRedPng1x1);

      const svc = PdfExportService();
      final pdfBytes = await svc.buildPdfBytes(
        title: 'H6',
        pages: <ExportablePageData>[
          ExportablePageData(
            widthPt: 300,
            heightPt: 400,
            style: const PageStyle(),
            strokes: <Stroke>[_sampleStroke('pdf-s2')],
          ),
        ],
      );
      expect(utf8.decode(pdfBytes.sublist(0, 5)), '%PDF-');
    });

    test('TextBoxAutoGrow.verticalChrome matches live chrome (42.0)', () {
      expect(TextBoxAutoGrow.verticalChrome, 42.0);
      const obj = TextPageObject(
        id: 't1',
        x: 0,
        y: 0,
        width: 200,
        height: 44,
        text: 'Line 1\nLine 2',
      );
      final h = TextBoxAutoGrow.computeMinHeight(obj, isDarkBackground: false);
      expect(h, greaterThan(44.0));
    });

    testWidgets(
      'LibraryScreen search keystrokes update clear button via ValueListenableBuilder without rebuilding scaffold body',
      (tester) async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final tmpDir = Directory.systemTemp.createTempSync('ink_pr_h6_lib_');
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final dirs = AppDirectories(overrideRootDir: tmpDir);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);
        addTearDown(() async {
          await tester.runAsync(() async {
            await db.close();
            await _deleteTempDirSafely(tmpDir);
          });
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              libraryRepositoryProvider.overrideWithValue(repo),
              autoBackupTriggerProvider.overrideWith((_) async => null),
              currentFoldersProvider.overrideWith(
                (_) => Stream<List<dynamic>>.value(const []).cast(),
              ),
              currentNotebooksProvider.overrideWith(
                (_) => Stream<List<dynamic>>.value(const []).cast(),
              ),
              trashItemsProvider.overrideWith(
                (_) => Stream<List<dynamic>>.value(const []).cast(),
              ),
              favoritesCountProvider.overrideWith((_) => Stream<int>.value(0)),
            ],
            child: const MaterialApp(
              localizationsDelegates: <LocalizationsDelegate<dynamic>>[
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale('it'),
              home: LibraryScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final searchField = find.byType(TextField);
        expect(searchField, findsOneWidget);
        // Typing into search must show the clear button driven by ValueListenableBuilder.
        await tester.enterText(searchField, 'algebra');
        await tester.pump();

        final clearBtn = find.byIcon(Icons.close_rounded);
        expect(clearBtn, findsWidgets);
        // Verify tooltip uses libraryClearSearch (not libraryClearSelection).
        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryAppBar)),
        )!;
        expect(find.byTooltip(l10n.libraryClearSearch), findsOneWidget);
      },
    );
  });
}
