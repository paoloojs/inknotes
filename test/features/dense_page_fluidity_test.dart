import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/rendering/page_cache_budget.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_autosave_coordinator.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

const ui.Size _kA4Size = ui.Size(595.0, 842.0);
const ui.Rect _kA4Bounds = ui.Rect.fromLTWH(0.0, 0.0, 595.0, 842.0);

const List<int> _kPenColors = <int>[
  0xFF1A1D24,
  0xFF1D4ED8,
  0xFFDC2626,
  0xFF059669,
  0xFF7C3AED,
];

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

/// Thin proxy [CustomPainter] that counts actual [paint] invocations while
/// subscribing to the exact same repaint [Listenable] as its wrapped painter.
final class _CountingCustomPainter extends CustomPainter {
  _CountingCustomPainter({
    required this.delegate,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final CustomPainter delegate;
  int paintCount = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paintCount++;
    delegate.paint(canvas, size);
  }

  @override
  bool shouldRepaint(covariant _CountingCustomPainter oldDelegate) =>
      oldDelegate.delegate != delegate ||
      delegate.shouldRepaint(oldDelegate.delegate);
}

void _paintOnce(CustomPainter painter, {ui.Size size = _kA4Size}) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0.0, 0.0, size.width, size.height),
  );
  painter.paint(canvas, size);
  recorder.endRecording().dispose();
}

Stroke _makeLinearWaveStroke({
  required String id,
  required int zIndex,
  required double startX,
  required double startY,
  required double spanX,
  required int pointCount,
  required bool isHighlighter,
  double amplitude = 1.4,
  int colorIndex = 0,
}) {
  final pts = <StrokePoint>[];
  var ts = 100000 + zIndex * 50000;
  for (var j = 0; j < pointCount; j++) {
    final t = pointCount <= 1 ? 0.0 : j / (pointCount - 1);
    final x = startX + t * spanX;
    final y = startY + math.sin(t * math.pi * 2.0 + zIndex * 0.25) * amplitude;
    final pressure = (0.35 + 0.45 * math.sin(t * math.pi)).clamp(0.15, 0.95);
    pts.add(
      StrokePoint(
        x: x,
        y: y,
        pressure: pressure,
        timestampMicros: ts,
      ),
    );
    ts += 4000;
  }

  final toolType = isHighlighter
      ? InkToolType.highlighter
      : switch (zIndex % 3) {
          0 => InkToolType.fountainPen,
          1 => InkToolType.ballpoint,
          _ => InkToolType.pencil,
        };

  return Stroke(
    id: id,
    zIndex: zIndex,
    style: StrokeStyle(
      toolType: toolType,
      colorArgb: isHighlighter
          ? 0xFFFFE066
          : _kPenColors[colorIndex % _kPenColors.length],
      baseWidth: isHighlighter ? 12.0 : 2.2,
      opacity: isHighlighter
          ? 0.38
          : (toolType == InkToolType.pencil ? 0.62 : 1.0),
      smoothing: 0.35,
      streamline: 0.0,
      pressureSensitivity: 0.7,
    ),
    points: pts,
  );
}

/// Generates a deterministic grid of mixed pen & highlighter strokes inside A4
/// bounds with strictly increasing `zIndex` values (`0..strokeCount-1`).
List<Stroke> _generateGridStrokes({
  required String idPrefix,
  required int columns,
  required int rows,
  required double originX,
  required double originY,
  required double colSpacing,
  required double rowSpacing,
  required double strokeSpanX,
  required int pointsPerStroke,
  int highlighterMinRow = 2,
  int highlighterStride = 10,
}) {
  final strokes = <Stroke>[];
  var z = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < columns; c++) {
      final isHl = r >= highlighterMinRow && (z % highlighterStride == 0);
      strokes.add(
        _makeLinearWaveStroke(
          id: '${idPrefix}_r${r}_c$c',
          zIndex: z,
          startX: originX + c * colSpacing,
          startY: originY + r * rowSpacing,
          spanX: strokeSpanX,
          pointCount: pointsPerStroke,
          isHighlighter: isHl,
          colorIndex: z,
        ),
      );
      z++;
    }
  }
  return strokes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Group 1 — Zero Committed-Layer Repaints During Active Gestures (350+ strokes)', () {
    testWidgets(
      'live pen writing, eraser hover & non-hitting drag, and lasso draw & drag '
      'cause 0 committed-layer repaints; lasso drag replays 1 cached Picture and '
      'does not dirty autosave on _beginTransform',
      (tester) async {
        // 360 mixed pen + highlighter strokes occupying y in [22..604], leaving
        // y in [700..820] guaranteed empty for non-hitting eraser & pen sweeps.
        final initialStrokes = _generateGridStrokes(
          idPrefix: 'g1',
          columns: 10,
          rows: 36,
          originX: 24.0,
          originY: 24.0,
          colSpacing: 52.0,
          rowSpacing: 16.5,
          strokeSpanX: 34.0,
          pointsPerStroke: 16,
        );
        expect(initialStrokes.length, 360);
        expect(
          initialStrokes.where((s) => s.style.isHighlighter).length,
          greaterThan(25),
        );

        final pageSession = EditorPageSession(
          id: 'page_fluidity_g1',
          initialStrokes: initialStrokes,
          cacheBudget: PageCacheBudget(),
        );
        final controller = pageSession.canvasController;

        // Wire a real persistent NotebookAutosaveCoordinator to verify that
        // Lasso _beginTransform does NOT mark the page dirty.
        late final Directory tempDir;
        late final LocalDatabase db;
        late final LibraryRepository repo;
        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('inknotes_g1_');
          final dirs = AppDirectories(overrideRootDir: tempDir);
          db = LocalDatabase.forTesting(NativeDatabase.memory());
          repo = LibraryRepository(
            database: db,
            storage: PageStorageService(directories: dirs),
          );
        });

        final saveStatus =
            ValueNotifier<NotebookSaveStatus>(NotebookSaveStatus.idle);
        final autosave = NotebookAutosaveCoordinator(
          notebookId: 'nb_fluidity_g1',
          repository: repo,
          debounce: const Duration(seconds: 2),
          saveStatus: saveStatus,
          isDisposed: () => false,
          getPages: () => <EditorPageSession>[pageSession],
          getCurrentPageIndex: () => 0,
          isPageHydrating: (_) => false,
          ensurePageLoaded: (_) async {},
        );
        autosave.attachPageListeners(pageSession);

        try {
          // Pre-bake GPU raster textures on the real async engine path.
          final baked = await tester.runAsync(
            () => controller.inkCache.strokeRasterCache.bakeNow(
              document: controller.document,
              logicalBounds: _kA4Bounds,
              zoomScale: 1.0,
              devicePixelRatio: 1.0,
            ),
          );
          expect(baked, isNotNull);
          expect(controller.inkCache.strokeRasterCache.fullBakeCount, 1);
          expect(controller.inkCache.strokeRasterCache.bakedStrokeCount, 360);

          final committedDelegate = CommittedInkPainter(
            controller: controller,
            useRasterCache: true,
          );
          final committedCounter = _CountingCustomPainter(
            delegate: committedDelegate,
            repaint: Listenable.merge(<Listenable>[
              controller.committedLayerVersion,
              controller.spaceCutActiveListenable,
              controller.inkCache.strokeRasterCache,
            ]),
          );

          final activeDelegate = ActiveOverlayPainter(
            controller: controller,
          );
          final activeCounter = _CountingCustomPainter(
            delegate: activeDelegate,
            repaint: controller.activeLayerListenable,
          );

          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                width: _kA4Size.width,
                height: _kA4Size.height,
                child: Stack(
                  children: <Widget>[
                    RepaintBoundary(
                      child: CustomPaint(
                        size: _kA4Size,
                        painter: committedCounter,
                      ),
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        size: _kA4Size,
                        painter: activeCounter,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

          expect(committedCounter.paintCount, 1);
          expect(activeCounter.paintCount, 1);

          // -----------------------------------------------------------------
          // 1. Live pen writing: startPointer + 40 updatePointer moves -> 0
          //    committed-layer repaints!
          // -----------------------------------------------------------------
          const penTool = EditorToolState(
            activeMode: EditorActiveMode.fountainPen,
            holdToShapeEnabled: false,
            scribbleToEraseEnabled: false,
          );
          final committedBeforePen = committedCounter.paintCount;
          final committedVerBeforePen = controller.committedLayerVersion.value;
          final activeBeforePen = activeCounter.paintCount;

          var tsMicros = 1000000;
          controller.startPointer(
            pointerId: 1,
            pagePos: const Vec2(40.0, 730.0),
            pressure: 0.6,
            hasHardwarePressure: true,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: penTool,
          );
          await tester.pump();

          for (var i = 1; i <= 40; i++) {
            tsMicros += 8000;
            controller.updatePointer(
              pointerId: 1,
              pagePos: Vec2(40.0 + i * 10.0, 730.0 + math.sin(i * 0.25) * 6.0),
              pressure: 0.55 + 0.2 * math.sin(i * 0.2),
              tiltX: 0.0,
              tiltY: 0.0,
              timestampMicros: tsMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
            await tester.pump();
          }

          expect(
            committedCounter.paintCount,
            committedBeforePen,
            reason: 'Live pen writing must trigger 0 committed-layer repaints '
                'across startPointer + 40 PointerMove frames',
          );
          expect(
            controller.committedLayerVersion.value,
            committedVerBeforePen,
          );
          expect(
            activeCounter.paintCount - activeBeforePen,
            greaterThanOrEqualTo(40),
          );

          // Cancel active pen stroke so the 360-stroke page and autosave remain
          // untouched for the next checks.
          controller.cancelPointer(1);
          await tester.pump();
          expect(committedCounter.paintCount, committedBeforePen);
          expect(autosave.hasDirtyPages, isFalse);

          // -----------------------------------------------------------------
          // 2. Eraser hover (x20) & non-hitting drag (x30) -> 0 committed-layer
          //    repaints!
          // -----------------------------------------------------------------
          final committedBeforeEraser = committedCounter.paintCount;
          final activeBeforeEraser = activeCounter.paintCount;

          for (var i = 0; i < 20; i++) {
            controller.updateEraserHover(
              Vec2(50.0 + i * 20.0, 770.0),
              radius: 10.0,
              mode: EraserMode.wholeStroke,
            );
            await tester.pump();
          }

          expect(
            committedCounter.paintCount,
            committedBeforeEraser,
            reason: '20 eraser hover moves must trigger 0 committed-layer repaints',
          );
          expect(
            activeCounter.paintCount - activeBeforeEraser,
            20,
          );

          const eraserTool = EditorToolState(
            activeMode: EditorActiveMode.strokeEraser,
            eraserMode: EraserMode.wholeStroke,
            eraserRadius: 10.0,
          );
          tsMicros += 16000;
          controller.startPointer(
            pointerId: 2,
            pagePos: const Vec2(40.0, 775.0),
            pressure: 0.5,
            hasHardwarePressure: true,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: eraserTool,
          );
          await tester.pump();

          for (var i = 1; i <= 30; i++) {
            tsMicros += 8000;
            controller.updatePointer(
              pointerId: 2,
              pagePos: Vec2(40.0 + i * 15.0, 775.0),
              pressure: 0.5,
              tiltX: 0.0,
              tiltY: 0.0,
              timestampMicros: tsMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
            await tester.pump();
          }

          tsMicros += 8000;
          controller.endPointer(
            pointerId: 2,
            pagePos: const Vec2(490.0, 775.0),
            pressure: 0.0,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
          );
          await tester.pump();

          expect(
            committedCounter.paintCount,
            committedBeforeEraser,
            reason: 'Non-hitting eraser drag (30 moves) must trigger 0 '
                'committed-layer repaints',
          );
          expect(controller.document.strokeCount, 360);
          expect(
            activeCounter.paintCount - activeBeforeEraser,
            greaterThanOrEqualTo(50),
          );

          // -----------------------------------------------------------------
          // 3a. Lasso freehand draw (40 updatePointer moves enclosing 100+
          //     strokes) -> 0 committed-layer repaints!
          // -----------------------------------------------------------------
          const lassoTool = EditorToolState(
            activeMode: EditorActiveMode.lasso,
            lassoMode: LassoMode.freehand,
          );
          final committedBeforeLassoDraw = committedCounter.paintCount;
          final activeBeforeLassoDraw = activeCounter.paintCount;

          // Build a 40-step closed loop enclosing rows 0..14 (150 strokes)
          // across x in [10..560], y in [10..275].
          final loopPoints = <Vec2>[];
          for (var i = 0; i < 10; i++) {
            loopPoints.add(Vec2(10.0 + i * 55.0, 10.0));
          }
          for (var i = 0; i < 10; i++) {
            loopPoints.add(Vec2(560.0, 10.0 + i * 26.5));
          }
          for (var i = 0; i < 10; i++) {
            loopPoints.add(Vec2(560.0 - i * 55.0, 275.0));
          }
          for (var i = 0; i < 10; i++) {
            loopPoints.add(Vec2(10.0, 275.0 - i * 26.5));
          }
          expect(loopPoints.length, 40);

          tsMicros += 16000;
          controller.startPointer(
            pointerId: 3,
            pagePos: const Vec2(10.0, 10.0),
            pressure: 0.5,
            hasHardwarePressure: true,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: lassoTool,
          );
          await tester.pump();

          for (var i = 0; i < loopPoints.length; i++) {
            tsMicros += 8000;
            controller.updatePointer(
              pointerId: 3,
              pagePos: loopPoints[i],
              pressure: 0.5,
              tiltX: 0.0,
              tiltY: 0.0,
              timestampMicros: tsMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
            await tester.pump();
          }

          expect(
            committedCounter.paintCount,
            committedBeforeLassoDraw,
            reason: 'Lasso freehand draw (40 moves) must trigger 0 '
                'committed-layer repaints',
          );
          expect(
            activeCounter.paintCount - activeBeforeLassoDraw,
            greaterThanOrEqualTo(40),
          );

          tsMicros += 8000;
          controller.endPointer(
            pointerId: 3,
            pagePos: loopPoints.last,
            pressure: 0.0,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
          );
          await tester.pump();

          expect(controller.hasLassoSelection, isTrue);
          expect(
            controller.advancedLassoSelection.strokeIds.length,
            greaterThanOrEqualTo(100),
          );
          expect(committedCounter.paintCount, committedBeforeLassoDraw);

          // -----------------------------------------------------------------
          // 3b. Lasso drag (40 updatePointer moves moving 100+ strokes):
          //     - _beginTransform MUST NOT mark page dirty in autosave
          //     - 0 committed-layer repaints across all 40 drag frames
          //     - inkCache.lassoPictureBuildCount == 1 across all 40 drag frames
          // -----------------------------------------------------------------
          final dragOrigin = controller.advancedLassoSelection.bounds.center;
          final docRevisionBeforeDrag = controller.document.revision;

          tsMicros += 16000;
          controller.startPointer(
            pointerId: 4,
            pagePos: dragOrigin,
            pressure: 0.5,
            hasHardwarePressure: true,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: lassoTool,
          );

          expect(controller.isLassoTransforming, isTrue);
          expect(
            controller.lassoDraggedStrokes.length,
            greaterThanOrEqualTo(100),
          );
          expect(controller.document.revision, docRevisionBeforeDrag);
          expect(
            autosave.hasDirtyPages,
            isFalse,
            reason: 'Lasso _beginTransform hides strokes visually without '
                'mutating document.revision and must NOT mark page dirty',
          );
          expect(saveStatus.value, NotebookSaveStatus.idle);

          // Pump the single initial _beginTransform frame (hides selected
          // strokes from committed layer once & builds the cached lasso
          // ui.Picture once).
          await tester.pump();
          expect(controller.inkCache.lassoPictureBuildCount, 1);

          final committedBeforeDragMoves = committedCounter.paintCount;
          final activeBeforeDragMoves = activeCounter.paintCount;

          for (var i = 1; i <= 40; i++) {
            tsMicros += 8000;
            controller.updatePointer(
              pointerId: 4,
              pagePos: Vec2(dragOrigin.x + i * 1.5, dragOrigin.y + i * 1.25),
              pressure: 0.5,
              tiltX: 0.0,
              tiltY: 0.0,
              timestampMicros: tsMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
            await tester.pump();
          }

          expect(
            committedCounter.paintCount,
            committedBeforeDragMoves,
            reason: 'All 40 Lasso drag moves must trigger 0 committed-layer '
                'repaints',
          );
          expect(
            activeCounter.paintCount - activeBeforeDragMoves,
            40,
            reason: 'ActiveOverlayPainter must repaint all 40 drag frames',
          );
          expect(
            controller.inkCache.lassoPictureBuildCount,
            1,
            reason: 'Dragged strokes must replay a single cached ui.Picture '
                'in O(1) across all 40 drag frames',
          );
          expect(autosave.hasDirtyPages, isFalse);
          expect(saveStatus.value, NotebookSaveStatus.idle);

          // Committing the transform mutates document.revision, which THEN
          // marks the page dirty for debounced autosave.
          tsMicros += 8000;
          controller.endPointer(
            pointerId: 4,
            pagePos: Vec2(dragOrigin.x + 60.0, dragOrigin.y + 50.0),
            pressure: 0.0,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
          );
          expect(autosave.hasDirtyPages, isTrue);
          autosave.cancelTimer();
        } finally {
          autosave.cancelTimer();
          autosave.detachPageListeners(pageSession);
          saveStatus.dispose();
          pageSession.dispose();
          await tester.runAsync(() async {
            await db.close();
            await _deleteTempDirSafely(tempDir);
          });
        }
      },
    );
  });

  group('Group 2 — O(1) Incremental Cache Update & Zero Full-Page Rebuild (350+ strokes)', () {
    test(
      'appending 5 pen strokes keeps fullBakeCount==1, preserves warm images, '
      'builds only +5 stroke paths, flushes via incremental merge, and a 20-hit '
      'eraser sweep causes +0 path rebuilds and 0 immediate full re-bakes',
      () async {
        // 10 cols x 35 rows = 350 strokes. Rows 0 & 1 are pen strokes at
        // y=22 and y=45 (23pt apart) so an eraser sweep hits exact 20 strokes.
        final initialStrokes = _generateGridStrokes(
          idPrefix: 'g2',
          columns: 10,
          rows: 35,
          originX: 20.0,
          originY: 22.0,
          colSpacing: 55.0,
          rowSpacing: 23.0,
          strokeSpanX: 35.0,
          pointsPerStroke: 20,
          highlighterMinRow: 2,
        );
        expect(initialStrokes.length, 350);

        final controller = CanvasController(
          initialStrokes: initialStrokes,
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(controller.dispose);

        final rasterCache = controller.inkCache.strokeRasterCache;
        final pathCache = controller.inkCache.pathCache;

        // 1. Initial full bake of 350 strokes.
        final initialSnapshot = await rasterCache.bakeNow(
          document: controller.document,
          logicalBounds: _kA4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(initialSnapshot, isNotNull);
        expect(initialSnapshot!.pensImage, isNotNull);
        expect(initialSnapshot.highlightersImage, isNotNull);
        expect(rasterCache.fullBakeCount, 1);
        expect(rasterCache.incrementalMergeCount, 0);
        expect(rasterCache.bakedStrokeCount, 350);
        expect(pathCache.buildCount, 350);

        final initialPensImage = initialSnapshot.pensImage;
        final initialHighlightersImage = initialSnapshot.highlightersImage;

        // 2. Append 5 new pen strokes one by one and paint via
        //    CommittedInkPainter (useRasterCache: true).
        final committedPainter = CommittedInkPainter(
          controller: controller,
          useRasterCache: true,
        );

        for (var k = 0; k < 5; k++) {
          controller.document.addStroke(
            _makeLinearWaveStroke(
              id: 'g2_appended_pen_$k',
              zIndex: 350 + k,
              startX: 30.0 + k * 100.0,
              startY: 826.0,
              spanX: 70.0,
              pointCount: 20,
              isHighlighter: false,
              colorIndex: k,
            ),
          );
          controller.bumpCommittedLayer();
          _paintOnce(committedPainter);
        }

        expect(
          rasterCache.fullBakeCount,
          1,
          reason: 'Appending 5 pen strokes must trigger ZERO full re-bakes',
        );

        final warmSnapshot = rasterCache.obtainOrSchedule(
          document: controller.document,
          logicalBounds: _kA4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(warmSnapshot, isNotNull);
        expect(warmSnapshot!.warmPens.length, 5);
        expect(warmSnapshot.warmHighlighters, isEmpty);
        expect(
          identical(warmSnapshot.pensImage, initialPensImage),
          isTrue,
          reason: 'Warm pens ui.Image must be preserved without re-baking',
        );
        expect(
          identical(warmSnapshot.highlightersImage, initialHighlightersImage),
          isTrue,
          reason: 'Warm highlighters ui.Image must be preserved untouched',
        );
        expect(
          pathCache.buildCount,
          355,
          reason: 'Only the 5 newly appended strokes should be tessellated '
              '(350 existing strokes must never be re-tessellated)',
        );

        // 3. Deterministically flush the incremental merge.
        final merged = await rasterCache.flushIncrementalMergeNow(
          document: controller.document,
        );
        expect(merged, isNotNull);
        expect(rasterCache.incrementalMergeCount, 1);
        expect(rasterCache.fullBakeCount, 1);
        expect(rasterCache.bakedStrokeCount, 355);
        expect(pathCache.buildCount, 355);

        // 4. Continuous eraser sweep hitting exact 20 strokes (rows 0 & 1) out
        //    of 355 while painting on every hit.
        const eraserTool = EditorToolState(
          activeMode: EditorActiveMode.strokeEraser,
          eraserMode: EraserMode.wholeStroke,
          eraserRadius: 6.0,
        );

        var tsMicros = 2000000;
        controller.startPointer(
          pointerId: 10,
          pagePos: const Vec2(10.0, 22.0),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: tsMicros,
          kind: ui.PointerDeviceKind.stylus,
          toolState: eraserTool,
        );

        var lastCount = controller.document.strokeCount;
        void stepEraser(double x, double y) {
          tsMicros += 4000;
          controller.updatePointer(
            pointerId: 10,
            pagePos: Vec2(x, y),
            pressure: 0.5,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
          );
          if (controller.document.strokeCount != lastCount) {
            lastCount = controller.document.strokeCount;
            // Paint committed layer (triggers debounced mutation check +
            // PageInkCache.obtainPictures vector fallback).
            _paintOnce(committedPainter);
          }
        }

        // Sweep row 0 (y = 22.0) left -> right (10 hits).
        for (var x = 15.0; x <= 575.0; x += 10.0) {
          stepEraser(x, 22.0);
        }
        // Step down in empty right margin (x = 575.0) to row 1 (y = 45.0).
        stepEraser(575.0, 33.5);
        stepEraser(575.0, 45.0);
        // Sweep row 1 (y = 45.0) right -> left (10 hits).
        for (var x = 565.0; x >= 10.0; x -= 10.0) {
          stepEraser(x, 45.0);
        }

        tsMicros += 4000;
        controller.endPointer(
          pointerId: 10,
          pagePos: const Vec2(10.0, 45.0),
          pressure: 0.0,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: tsMicros,
        );

        expect(
          controller.document.strokeCount,
          335,
          reason: 'Sweep across rows 0 & 1 should erase exact 20 of 355 strokes',
        );
        expect(
          pathCache.buildCount,
          355,
          reason: 'PageInkCache.obtainPictures must reuse all 335 remaining '
              'stroke geometries (+0 new StrokeOutlineBuilder builds)',
        );
        expect(
          rasterCache.fullBakeCount,
          1,
          reason: 'Rapid deletions during eraser sweep must be debounced with '
              'zero immediate full re-bakes',
        );
        expect(
          rasterCache.inFlightBakeCount,
          0,
          reason: 'Zero raster-thread toImage bakes should pile up during '
              'active eraser drag',
        );
      },
    );
  });

  group('Group 3 — Dense-Page Operation Benchmarks (520 strokes / 20,800 points)', () {
    List<Stroke> make520Strokes(String prefix) {
      // 13 cols x 40 rows = 520 strokes, 40 points each = 20,800 points.
      final strokes = _generateGridStrokes(
        idPrefix: prefix,
        columns: 13,
        rows: 40,
        originX: 16.0,
        originY: 18.0,
        colSpacing: 42.0,
        rowSpacing: 20.0,
        strokeSpanX: 28.0,
        pointsPerStroke: 40,
        highlighterMinRow: 2,
      );
      expect(strokes.length, 520);
      final totalPts =
          strokes.fold<int>(0, (sum, s) => sum + s.points.length);
      expect(totalPts, 20800);
      return strokes;
    }

    test(
      '1. Pen-up + incremental CommittedInkPainter paint (10 consecutive pen-ups on 520-stroke page)',
      () async {
        final strokes = make520Strokes('b1');
        final controller = CanvasController(
          initialStrokes: strokes,
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(controller.dispose);

        final rasterCache = controller.inkCache.strokeRasterCache;
        final pathCache = controller.inkCache.pathCache;
        final baked = await rasterCache.bakeNow(
          document: controller.document,
          logicalBounds: _kA4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(baked, isNotNull);
        expect(rasterCache.fullBakeCount, 1);
        expect(pathCache.buildCount, 520);

        final committedPainter = CommittedInkPainter(
          controller: controller,
          useRasterCache: true,
        );
        const penTool = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        const runs = 10;
        final sw = Stopwatch();
        var tsMicros = 3000000;

        for (var r = 0; r < runs; r++) {
          final baseX = 24.0 + r * 52.0;
          const baseY = 824.0;
          tsMicros += 16000;
          controller.startPointer(
            pointerId: 100 + r,
            pagePos: Vec2(baseX, baseY),
            pressure: 0.6,
            hasHardwarePressure: true,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: penTool,
          );
          for (var j = 1; j < 20; j++) {
            tsMicros += 4000;
            controller.updatePointer(
              pointerId: 100 + r,
              pagePos: Vec2(baseX + j * 2.0, baseY + math.sin(j * 0.4) * 2.0),
              pressure: 0.65,
              tiltX: 0.0,
              tiltY: 0.0,
              timestampMicros: tsMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
          }

          tsMicros += 4000;
          sw.start();
          controller.endPointer(
            pointerId: 100 + r,
            pagePos: Vec2(baseX + 40.0, baseY),
            pressure: 0.0,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
          );
          _paintOnce(committedPainter);
          sw.stop();
        }

        final totalMs = sw.elapsedMicroseconds / 1000.0;
        final avgMs = totalMs / runs;
        final pathBuildsDelta = pathCache.buildCount - 520;

        // ignore: avoid_print
        print(
          '[BENCH] pen_up_incremental_paint (520 strokes, 20800 pts, $runs runs): '
          'avg=${avgMs.toStringAsFixed(3)} ms, total=${totalMs.toStringAsFixed(2)} ms, '
          'fullBakeCount=${rasterCache.fullBakeCount}, pathBuilds=+$pathBuildsDelta',
        );

        expect(controller.document.strokeCount, 530);
        expect(rasterCache.fullBakeCount, 1);
        expect(pathBuildsDelta, runs);
        expect(avgMs, lessThan(50.0));
      },
    );

    test(
      '2. Continuous eraser sweep (25 stroke hits) + live PageInkCache rebuild on 520-stroke page',
      () {
        final strokes = make520Strokes('b2');
        final controller = CanvasController(
          initialStrokes: strokes,
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(controller.dispose);

        // Warm PageInkCache + StrokePathCache once before measuring sweep.
        controller.inkCache.obtainPictures(controller.document);
        final pathCache = controller.inkCache.pathCache;
        expect(pathCache.buildCount, 520);

        const eraserTool = EditorToolState(
          activeMode: EditorActiveMode.strokeEraser,
          eraserMode: EraserMode.wholeStroke,
          eraserRadius: 4.0,
        );

        var tsMicros = 4000000;
        controller.startPointer(
          pointerId: 200,
          pagePos: const Vec2(8.0, 18.0),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: tsMicros,
          kind: ui.PointerDeviceKind.stylus,
          toolState: eraserTool,
        );

        var lastCount = controller.document.strokeCount;
        var hitRebuilds = 0;
        final sw = Stopwatch();

        void sweepStep(double x, double y) {
          tsMicros += 4000;
          sw.start();
          controller.updatePointer(
            pointerId: 200,
            pagePos: Vec2(x, y),
            pressure: 0.5,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
          );
          if (controller.document.strokeCount != lastCount) {
            final delta = lastCount - controller.document.strokeCount;
            lastCount = controller.document.strokeCount;
            hitRebuilds += delta;
            controller.inkCache.obtainPictures(controller.document);
          }
          sw.stop();
        }

        // Row 0: 13 strokes (cols 0..12, x in [16..548], y = 18).
        for (var x = 12.0; x <= 572.0; x += 8.0) {
          sweepStep(x, 18.0);
        }
        // Step down in empty right margin (x = 572) to Row 1 (y = 38).
        sweepStep(572.0, 28.0);
        sweepStep(572.0, 38.0);
        // Row 1: cols 12..1 (12 strokes, stopping at x = 60, cleanly right of
        // col 0 whose right edge is x = 44).
        for (var x = 564.0; x >= 60.0; x -= 8.0) {
          sweepStep(x, 38.0);
        }

        tsMicros += 4000;
        controller.endPointer(
          pointerId: 200,
          pagePos: const Vec2(60.0, 38.0),
          pressure: 0.0,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: tsMicros,
        );

        final totalMs = sw.elapsedMicroseconds / 1000.0;
        final avgMs = totalMs / hitRebuilds;
        final extraPathBuilds = pathCache.buildCount - 520;

        // ignore: avoid_print
        print(
          '[BENCH] eraser_sweep_live_rebuild (520 strokes, 20800 pts, $hitRebuilds hits): '
          'avg=${avgMs.toStringAsFixed(3)} ms/hit, total=${totalMs.toStringAsFixed(2)} ms, '
          'extraPathBuilds=$extraPathBuilds',
        );

        expect(hitRebuilds, 25);
        expect(controller.document.strokeCount, 495);
        expect(extraPathBuilds, 0);
        expect(avgMs, lessThan(50.0));
      },
    );

    test(
      '3. Lasso drag (40 frames moving 150 selected strokes via ActiveOverlayPainter on 520-stroke page)',
      () {
        final strokes = make520Strokes('b3');
        final controller = CanvasController(
          initialStrokes: strokes,
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(controller.dispose);

        // Warm StrokePathCache via initial committed picture.
        controller.inkCache.obtainPictures(controller.document);

        final selectedIds =
            controller.document.strokes.take(150).map((s) => s.id).toList();
        controller.setLassoSelection(strokeIds: selectedIds);
        expect(controller.advancedLassoSelection.strokeIds.length, 150);

        const lassoTool = EditorToolState(
          activeMode: EditorActiveMode.lasso,
          lassoMode: LassoMode.freehand,
        );
        final startPos = controller.advancedLassoSelection.bounds.center;
        var tsMicros = 5000000;
        controller.startPointer(
          pointerId: 300,
          pagePos: startPos,
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: tsMicros,
          kind: ui.PointerDeviceKind.stylus,
          toolState: lassoTool,
        );
        expect(controller.isLassoTransforming, isTrue);
        expect(controller.lassoDraggedStrokes.length, 150);

        final overlayPainter = ActiveOverlayPainter(controller: controller);
        // Prime first drag paint (builds cached lasso ui.Picture once).
        _paintOnce(overlayPainter);
        expect(controller.inkCache.lassoPictureBuildCount, 1);

        const frames = 40;
        final sw = Stopwatch()..start();
        for (var f = 1; f <= frames; f++) {
          tsMicros += 8000;
          controller.updatePointer(
            pointerId: 300,
            pagePos: Vec2(startPos.x + f * 2.0, startPos.y + f * 1.5),
            pressure: 0.5,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: tsMicros,
            kind: ui.PointerDeviceKind.stylus,
          );
          _paintOnce(overlayPainter);
        }
        sw.stop();

        tsMicros += 8000;
        controller.endPointer(
          pointerId: 300,
          pagePos: Vec2(startPos.x + 80.0, startPos.y + 60.0),
          pressure: 0.0,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: tsMicros,
        );

        final totalMs = sw.elapsedMicroseconds / 1000.0;
        final avgMs = totalMs / frames;

        // ignore: avoid_print
        print(
          '[BENCH] lasso_drag_overlay (520 strokes, 150 selected, $frames frames): '
          'avg=${avgMs.toStringAsFixed(3)} ms/frame, total=${totalMs.toStringAsFixed(2)} ms, '
          'lassoPictureBuilds=${controller.inkCache.lassoPictureBuildCount}',
        );

        expect(controller.inkCache.lassoPictureBuildCount, 1);
        expect(avgMs, lessThan(20.0));
      },
    );

    test(
      '4. Undo + Redo on 520-stroke page + PageInkCache rebuild with 0 redundant path builds',
      () {
        final allStrokes = make520Strokes('b4');
        // Seed 519 initial strokes and add the 520th via addStroke so Undo &
        // Redo operate on a full 520-stroke (20,800-point) page.
        final controller = CanvasController(
          initialStrokes: allStrokes.sublist(0, 519),
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(controller.dispose);

        controller.document.addStroke(allStrokes.last);
        expect(controller.document.strokeCount, 520);
        expect(controller.canUndo, isTrue);

        controller.inkCache.obtainPictures(controller.document);
        final pathCache = controller.inkCache.pathCache;
        expect(pathCache.buildCount, 520);

        // Undo (520 -> 519) + PageInkCache rebuild: all 519 remaining strokes
        // are cache hits (+0 builds).
        final buildsBeforeUndo = pathCache.buildCount;
        final undoSw = Stopwatch()..start();
        controller.undo();
        controller.inkCache.obtainPictures(controller.document);
        undoSw.stop();
        final undoMs = undoSw.elapsedMicroseconds / 1000.0;
        final undoBuilds = pathCache.buildCount - buildsBeforeUndo;

        expect(controller.document.strokeCount, 519);
        expect(undoBuilds, 0);

        // Redo (519 -> 520) + PageInkCache rebuild: only the 1 restored stroke
        // is rebuilt after undo pruned it — 0 redundant builds for the 519
        // unchanged strokes!
        final buildsBeforeRedo = pathCache.buildCount;
        final redoSw = Stopwatch()..start();
        controller.redo();
        controller.inkCache.obtainPictures(controller.document);
        redoSw.stop();
        final redoMs = redoSw.elapsedMicroseconds / 1000.0;
        final redoBuilds = pathCache.buildCount - buildsBeforeRedo;
        final redundantBuilds = undoBuilds + (redoBuilds - 1);

        // ignore: avoid_print
        print(
          '[BENCH] undo_redo_rebuild (520 strokes, 20800 pts): '
          'undo=${undoMs.toStringAsFixed(3)} ms (+$undoBuilds builds), '
          'redo=${redoMs.toStringAsFixed(3)} ms (+$redoBuilds restored, '
          '$redundantBuilds redundant)',
        );

        expect(controller.document.strokeCount, 520);
        expect(redoBuilds, 1);
        expect(redundantBuilds, 0);
        expect(undoMs, lessThan(50.0));
        expect(redoMs, lessThan(50.0));
      },
    );

    test(
      '5. Autosave snapshot + PageStorageService.savePageStrokes (TransferableTypedData + Isolate.run ZLib) on 520-stroke page',
      () async {
        final tempDir =
            await Directory.systemTemp.createTemp('inknotes_fluidity_b5_');
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final storage = PageStorageService(directories: dirs);

        final strokes = make520Strokes('b5');
        final controller = CanvasController(
          initialStrokes: strokes,
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(controller.dispose);

        final snapshotSw = Stopwatch()..start();
        final snapshot = controller.document.strokes;
        snapshotSw.stop();
        final snapshotMs = snapshotSw.elapsedMicroseconds / 1000.0;

        final saveSw = Stopwatch()..start();
        final relPath = await storage.savePageStrokes(
          notebookId: 'bench_nb_520',
          pageId: 'bench_page_520',
          strokes: snapshot,
        );
        saveSw.stop();
        final saveMs = saveSw.elapsedMicroseconds / 1000.0;

        final reloaded = await storage.loadPageStrokes(relPath);
        final reloadedPts =
            reloaded.fold<int>(0, (sum, s) => sum + s.points.length);

        // ignore: avoid_print
        print(
          '[BENCH] autosave_snapshot_and_save (520 strokes, 20800 pts): '
          'snapshot=${snapshotMs.toStringAsFixed(4)} ms, '
          'save=${saveMs.toStringAsFixed(2)} ms, '
          'roundTripStrokes=${reloaded.length}, roundTripPts=$reloadedPts',
        );

        expect(reloaded.length, 520);
        expect(reloadedPts, 20800);
        expect(snapshotMs, lessThan(5.0));
        expect(saveMs, lessThan(2000.0));
      },
    );
  });
}
