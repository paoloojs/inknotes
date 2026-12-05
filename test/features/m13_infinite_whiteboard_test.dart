import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_keyboard_shortcuts.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_notebook_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Stroke _makeStroke({
  required String id,
  required double startX,
  required double startY,
  required double endX,
  required double endY,
  int steps = 6,
  InkToolType toolType = InkToolType.ballpoint,
  int colorArgb = 0xFF1D4ED8,
  double baseWidth = 2.8,
  int zIndex = 0,
}) {
  final pts = <StrokePoint>[];
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    pts.add(
      StrokePoint(
        x: startX + (endX - startX) * t,
        y: startY + (endY - startY) * t,
        pressure: 0.35 + 0.50 * t,
        tiltX: -0.10 + 0.20 * t,
        tiltY: 0.12 - 0.08 * t,
        timestampMicros: 50000 + i * 8000,
      ),
    );
  }
  return Stroke(
    id: id,
    style: StrokeStyle(
      toolType: toolType,
      colorArgb: colorArgb,
      baseWidth: baseWidth,
      pressureSensitivity: 0.8,
    ),
    points: pts,
    zIndex: zIndex,
  );
}

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
  );
}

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

void main() {
  group('M13 — Persistence & Library (Infinite Whiteboard)', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inknotes_m13_library_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test(
      '1a. LibraryRepository persists NotebookType.whiteboard to Drift DB and round-trips isWhiteboard == true',
      () async {
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final repo = LibraryRepository(
          database: db,
          storage: PageStorageService(directories: dirs),
        );
        try {
          final created = await repo.createNotebook(
            title: 'Architecture Whiteboard',
            notebookType: NotebookType.whiteboard,
            defaultTemplate: PaperTemplate.grid,
            defaultBackground: PageBackground.dark,
          );
          expect(created.notebookType, NotebookType.whiteboard);
          expect(created.isWhiteboard, isTrue);

          final reloaded = await repo.getNotebook(created.id);
          expect(reloaded, isNotNull);
          expect(reloaded!.id, created.id);
          expect(reloaded.title, 'Architecture Whiteboard');
          expect(reloaded.notebookType, NotebookType.whiteboard);
          expect(reloaded.isWhiteboard, isTrue);
          expect(reloaded.defaultTemplate, PaperTemplate.grid);
          expect(reloaded.defaultBackground, PageBackground.dark);

          final pages = await repo.getActivePages(created.id);
          expect(pages, hasLength(1));

          // Standard notebook remains non-whiteboard.
          final standard = await repo.createNotebook(
            title: 'Standard Calculus',
            notebookType: NotebookType.notebook,
          );
          final reloadedStd = await repo.getNotebook(standard.id);
          expect(reloadedStd, isNotNull);
          expect(reloadedStd!.notebookType, NotebookType.notebook);
          expect(reloadedStd.isWhiteboard, isFalse);
        } finally {
          await db.close();
        }
      },
    );

    testWidgets(
      '1b. CreateNotebookDialog hides page size/orientation for whiteboard, shows hint, and returns NotebookType.whiteboard',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        CreateNotebookResult? result;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showDialog<CreateNotebookResult>(
                        context: context,
                        builder: (_) => const CreateNotebookDialog(),
                      );
                    },
                    child: const Text('Open Dialog'),
                  ),
                ),
              ),
            ),
            dirs: dirs,
          ),
        );

        await tester.tap(find.text('Open Dialog'));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(CreateNotebookDialog)),
        )!;

        // Default selection is standard Notebook: page size & orientation are visible.
        expect(find.byKey(const Key('notebook_type_chip_notebook')), findsOneWidget);
        expect(
          find.byKey(const Key('notebook_type_chip_whiteboard')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('page_size_chip_a4')), findsOneWidget);
        expect(
          find.byKey(const Key('orientation_chip_portrait')),
          findsOneWidget,
        );
        expect(find.text(l10n.whiteboardCanvasHint), findsNothing);

        // Select Infinite Whiteboard chip.
        await tester.tap(find.byKey(const Key('notebook_type_chip_whiteboard')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('page_size_chip_a4')), findsNothing);
        expect(
          find.byKey(const Key('orientation_chip_portrait')),
          findsNothing,
        );
        expect(find.text(l10n.whiteboardCanvasHint), findsOneWidget);

        // Submit the dialog and verify CreateNotebookResult.
        await tester.tap(find.text(l10n.commonCreate));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.notebookType, NotebookType.whiteboard);
        expect(result!.isWhiteboard, isTrue);
      },
    );
  });

  group(
    'M13 — Negative & Distant Positive Coordinates, INK1 v3 Codec, QuadTree & StrokeEraser',
    () {
      test(
        '2a. INK1 v3 codec and PageObject JSON preserve negative & distant positive coordinates losslessly',
        () {
          final negStroke = _makeStroke(
            id: 'wb_neg',
            startX: -1200.0,
            startY: -800.0,
            endX: -1020.0,
            endY: -710.0,
            zIndex: 0,
          );
          final posStroke = _makeStroke(
            id: 'wb_pos',
            startX: 3200.0,
            startY: 1900.0,
            endX: 3380.0,
            endY: 2040.0,
            zIndex: 1,
          );
          final spanningStroke = _makeStroke(
            id: 'wb_span',
            startX: -1500.0,
            startY: -900.0,
            endX: 200.0,
            endY: 200.0,
            steps: 8,
            zIndex: 2,
          );

          final encoded = InkBinaryCodec.encode(<Stroke>[
            negStroke,
            posStroke,
            spanningStroke,
          ]);
          final decoded = InkBinaryCodec.decode(encoded);

          expect(decoded, hasLength(3));
          for (var sIdx = 0; sIdx < 3; sIdx++) {
            final orig = <Stroke>[negStroke, posStroke, spanningStroke][sIdx];
            final roundTripped = decoded[sIdx];
            expect(roundTripped.id, orig.id);
            expect(roundTripped.points.length, orig.points.length);
            for (var i = 0; i < orig.points.length; i++) {
              expect(roundTripped.points[i].x, closeTo(orig.points[i].x, 1e-3));
              expect(roundTripped.points[i].y, closeTo(orig.points[i].y, 1e-3));
              expect(
                roundTripped.points[i].pressure,
                closeTo(orig.points[i].pressure, 1e-3),
              );
            }
          }

          // Negative-coordinate PageObjects serialize and deserialize cleanly.
          const objects = <PageObject>[
            TextPageObject(
              id: 'neg_text',
              x: -1240.0,
              y: -860.0,
              width: 180.0,
              height: 50.0,
              text: 'Negative quadrant title',
            ),
            ShapePageObject(
              id: 'neg_shape',
              x: -950.0,
              y: -620.0,
              width: 120.0,
              height: 90.0,
              shapeKind: PresetShapeKind.square,
            ),
            StickyNotePageObject(
              id: 'neg_sticky',
              x: -720.0,
              y: -480.0,
              width: 150.0,
              height: 120.0,
              text: 'Negative sticky note',
            ),
          ];

          for (final obj in objects) {
            final parsed = PageObject.fromJson(obj.toJson());
            expect(parsed, isNotNull);
            expect(parsed!.id, obj.id);
            expect(parsed.x, closeTo(obj.x, 1e-9));
            expect(parsed.y, closeTo(obj.y, 1e-9));
            expect(parsed.width, closeTo(obj.width, 1e-9));
            expect(parsed.height, closeTo(obj.height, 1e-9));
          }
        },
      );

      test(
        '2b. PageInkDocument + QuadTreeSpatialIndex full-containment expansion hits negative, distant positive & spanning strokes and StrokeEraser erases at negative coords',
        () {
          final negStroke = _makeStroke(
            id: 'neg_stroke',
            startX: -1200.0,
            startY: -800.0,
            endX: -1080.0,
            endY: -760.0,
            zIndex: 0,
          );
          final posStroke = _makeStroke(
            id: 'pos_stroke',
            startX: 3200.0,
            startY: 1900.0,
            endX: 3340.0,
            endY: 1980.0,
            zIndex: 1,
          );
          final spanningStroke = _makeStroke(
            id: 'spanning_stroke',
            startX: -1500.0,
            startY: -900.0,
            endX: 200.0,
            endY: 200.0,
            steps: 10,
            zIndex: 2,
          );

          // PageInkDocument default QuadTree root starts at (-595, -842, 1190, 1684):
          // spanningStroke overlaps the initial root around (200, 200) while extending
          // far past its top-left corner to (-1500, -900).
          final doc = PageInkDocument(
            initialStrokes: <Stroke>[negStroke, posStroke, spanningStroke],
          );
          final index = doc.spatialIndex;

          // hitTestPoint at negative, distant positive, and both ends of spanning stroke.
          expect(
            index.hitTestPoint(const Vec2(-1200.0, -800.0), 8.0).map((s) => s.id),
            contains('neg_stroke'),
          );
          expect(
            index.hitTestPoint(const Vec2(3200.0, 1900.0), 8.0).map((s) => s.id),
            contains('pos_stroke'),
          );
          expect(
            index.hitTestPoint(const Vec2(-1500.0, -900.0), 8.0).map((s) => s.id),
            contains('spanning_stroke'),
          );
          expect(
            index.hitTestPoint(const Vec2(-650.0, -350.0), 8.0).map((s) => s.id),
            contains('spanning_stroke'),
          );
          expect(
            index.hitTestPoint(const Vec2(200.0, 200.0), 8.0).map((s) => s.id),
            contains('spanning_stroke'),
          );

          // queryRect at negative, distant positive, and spanning far-negative corner.
          expect(
            index
                .queryRect(const Rect2D(-1250.0, -850.0, -1050.0, -720.0))
                .map((s) => s.id),
            contains('neg_stroke'),
          );
          expect(
            index
                .queryRect(const Rect2D(3150.0, 1850.0, 3400.0, 2020.0))
                .map((s) => s.id),
            contains('pos_stroke'),
          );
          expect(
            index
                .queryRect(const Rect2D(-1540.0, -940.0, -1460.0, -860.0))
                .map((s) => s.id),
            contains('spanning_stroke'),
          );

          // Direct QuadTreeSpatialIndex.insert full-containment expansion check
          // with a tight positive-only initial root (0, 0, 595, 842).
          final tightTree = QuadTreeSpatialIndex(
            bounds: const Rect2D(0.0, 0.0, 595.0, 842.0),
          );
          tightTree.insert(spanningStroke);
          expect(
            tightTree
                .hitTestPoint(const Vec2(-1500.0, -900.0), 8.0)
                .map((s) => s.id),
            contains('spanning_stroke'),
          );
          expect(
            tightTree
                .queryRect(const Rect2D(-1520.0, -920.0, -1480.0, -880.0))
                .map((s) => s.id),
            contains('spanning_stroke'),
          );

          // StrokeEraser cleanly erases the stroke at (-1200, -800).
          const eraser = StrokeEraser(radius: 12.0);
          final eraseStep = eraser.erasePoint(
            const Vec2(-1200.0, -800.0),
            doc.spatialIndex,
          );
          expect(eraseStep.hasChanges, isTrue);
          expect(eraseStep.removedStrokeIds, contains('neg_stroke'));

          doc.removeStrokes(eraseStep.removedStrokeIds);
          expect(doc.strokeById('neg_stroke'), isNull);
          expect(
            doc.spatialIndex
                .hitTestPoint(const Vec2(-1200.0, -800.0), 8.0)
                .map((s) => s.id),
            isNot(contains('neg_stroke')),
          );
          expect(doc.strokeById('pos_stroke'), isNotNull);
          expect(doc.strokeById('spanning_stroke'), isNotNull);
        },
      );
    },
  );

  group('M13 — Viewport 15%–500%, Free Unbounded Pan & fitToContent', () {
    test(
      '3a. Whiteboard viewport clamps zoom to 0.15–5.0 while standard notebook stays clamped at 0.4',
      () {
        expect(ViewportController.whiteboardMinScale, 0.15);
        expect(ViewportController.maxScale, 5.0);
        expect(ViewportController.minScale, 0.4);

        final wb = ViewportController(isWhiteboard: true);
        addTearDown(wb.dispose);
        wb.updateViewportSize(const Size(1280, 800));

        expect(wb.isWhiteboard, isTrue);
        expect(wb.effectiveMinScale, 0.15);

        wb.zoomBy(0.01);
        expect(wb.scale, closeTo(0.15, 1e-6));

        wb.zoomBy(100.0);
        expect(wb.scale, closeTo(5.0, 1e-6));

        // Pinch zoom also respects 0.15–5.0 bounds.
        wb.pinchZoom(
          prevCenter: const Offset(640, 400),
          nextCenter: const Offset(640, 400),
          scaleDelta: 0.005,
        );
        expect(wb.scale, closeTo(0.15, 1e-6));

        wb.pinchZoom(
          prevCenter: const Offset(640, 400),
          nextCenter: const Offset(640, 400),
          scaleDelta: 80.0,
        );
        expect(wb.scale, closeTo(5.0, 1e-6));

        // Standard notebook remains clamped at 0.4 until switched to whiteboard.
        final std = ViewportController(isWhiteboard: false);
        addTearDown(std.dispose);
        std.updateViewportSize(const Size(1280, 800));

        expect(std.isWhiteboard, isFalse);
        expect(std.effectiveMinScale, 0.4);
        std.zoomBy(0.01);
        expect(std.scale, closeTo(0.4, 1e-6));

        std.setWhiteboardMode(true);
        expect(std.isWhiteboard, isTrue);
        expect(std.effectiveMinScale, 0.15);
        std.zoomBy(0.01);
        expect(std.scale, closeTo(0.15, 1e-6));
      },
    );

    test(
      '3b. Whiteboard panBy is never clamped, visibleWorldRect reflects world coordinates, and fitToContent / centerWorldPoint frame accurately',
      () {
        final page = EditorPageSession(id: 'wb-pan-page');
        addTearDown(page.dispose);

        final wb = ViewportController(isWhiteboard: true);
        addTearDown(wb.dispose);
        wb.updateViewportSize(const Size(1280, 800));
        wb.updateLayout(<EditorPageSession>[page], PageScrollDirection.vertical);

        // Huge positive pan moves viewport deep into negative world coordinates.
        wb.panBy(const Offset(5000.0, 4000.0));
        expect(wb.panOffset.dx, closeTo(5000.0, 1e-6));
        expect(wb.panOffset.dy, closeTo(4000.0, 1e-6));

        final negWorld = wb.visibleWorldRect;
        expect(negWorld.left, closeTo(-5000.0, 1e-3));
        expect(negWorld.top, closeTo(-4000.0, 1e-3));
        expect(negWorld.right, closeTo(-3720.0, 1e-3));
        expect(negWorld.bottom, closeTo(-3200.0, 1e-3));

        // Huge negative pan moves viewport deep into positive world coordinates.
        wb.panBy(const Offset(-12000.0, -9000.0));
        expect(wb.panOffset.dx, closeTo(-7000.0, 1e-6));
        expect(wb.panOffset.dy, closeTo(-5000.0, 1e-6));

        final posWorld = wb.visibleWorldRect;
        expect(posWorld.left, closeTo(7000.0, 1e-3));
        expect(posWorld.top, closeTo(5000.0, 1e-3));
        expect(posWorld.right, closeTo(8280.0, 1e-3));
        expect(posWorld.bottom, closeTo(5800.0, 1e-3));

        // fitToContent encloses the entire wide content rect within [0.15, 5.0].
        const contentBounds = Rect.fromLTRB(-1200.0, -800.0, 3200.0, 1900.0);
        wb.fitToContent(contentBounds, animate: false);
        expect(wb.scale, inInclusiveRange(0.15, 5.0));

        final fittedWorld = wb.visibleWorldRect;
        expect(fittedWorld.left, lessThanOrEqualTo(contentBounds.left + 1e-3));
        expect(fittedWorld.top, lessThanOrEqualTo(contentBounds.top + 1e-3));
        expect(
          fittedWorld.right,
          greaterThanOrEqualTo(contentBounds.right - 1e-3),
        );
        expect(
          fittedWorld.bottom,
          greaterThanOrEqualTo(contentBounds.bottom - 1e-3),
        );

        // fitToContent(null) centers world origin (0, 0) at scale == 1.0.
        wb.fitToContent(null, animate: false);
        expect(wb.scale, closeTo(1.0, 1e-6));
        expect(wb.visibleWorldRect.center.dx, closeTo(0.0, 1e-3));
        expect(wb.visibleWorldRect.center.dy, closeTo(0.0, 1e-3));

        // centerWorldPoint moves visibleWorldRect.center directly to target.
        wb.centerWorldPoint(const Offset(-1200.0, -800.0));
        expect(wb.visibleWorldRect.center.dx, closeTo(-1200.0, 1e-3));
        expect(wb.visibleWorldRect.center.dy, closeTo(-800.0, 1e-3));
      },
    );
  });

  group('M13 — Bounding-Box Whiteboard PDF Export', () {
    test(
      '4a. prepareWhiteboardPageForExport shifts negative/positive content into positive page space (>= 36 pt) and buildPdfBytes produces valid %PDF-',
      () async {
        expect(PdfExportService.whiteboardExportMarginPt, 36.0);

        final negStroke = _makeStroke(
          id: 'exp_neg',
          startX: -1200.0,
          startY: -800.0,
          endX: -1080.0,
          endY: -740.0,
          baseWidth: 2.0,
        );
        final posStroke = _makeStroke(
          id: 'exp_pos',
          startX: 3100.0,
          startY: 1840.0,
          endX: 3200.0,
          endY: 1900.0,
          baseWidth: 2.0,
        );
        const negText = TextPageObject(
          id: 'exp_neg_text',
          x: -1180.0,
          y: -790.0,
          width: 180.0,
          height: 55.0,
          text: 'Negative quadrant note',
        );

        final strokes = <Stroke>[negStroke, posStroke];
        const objects = <PageObject>[negText];

        final contentBounds = ExportablePageData.computeContentBounds(
          strokes: strokes,
          objects: objects,
        );
        expect(contentBounds, isNotNull);
        expect(contentBounds!.left, lessThanOrEqualTo(-1200.0));
        expect(contentBounds.top, lessThanOrEqualTo(-800.0));
        expect(contentBounds.right, greaterThanOrEqualTo(3200.0));
        expect(contentBounds.bottom, greaterThanOrEqualTo(1900.0));

        final rawPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: const PageStyle(template: PaperTemplate.grid),
          strokes: strokes,
          objects: objects,
          isWhiteboard: true,
        );

        final prepared = PdfExportService.prepareWhiteboardPageForExport(rawPage);
        expect(prepared.widthPt, closeTo(contentBounds.width + 72.0, 1.0));
        expect(prepared.heightPt, closeTo(contentBounds.height + 72.0, 1.0));
        expect(prepared.strokes, hasLength(2));
        expect(prepared.objects, hasLength(1));

        for (final s in prepared.strokes) {
          for (final pt in s.points) {
            expect(pt.x, greaterThanOrEqualTo(36.0 - 1e-3));
            expect(pt.y, greaterThanOrEqualTo(36.0 - 1e-3));
            expect(pt.x, lessThanOrEqualTo(prepared.widthPt - 36.0 + 1e-3));
            expect(pt.y, lessThanOrEqualTo(prepared.heightPt - 36.0 + 1e-3));
          }
        }
        for (final obj in prepared.objects) {
          expect(obj.x, greaterThanOrEqualTo(36.0 - 1e-3));
          expect(obj.y, greaterThanOrEqualTo(36.0 - 1e-3));
          expect(
            obj.x + obj.width,
            lessThanOrEqualTo(prepared.widthPt - 36.0 + 1e-3),
          );
          expect(
            obj.y + obj.height,
            lessThanOrEqualTo(prepared.heightPt - 36.0 + 1e-3),
          );
        }

        final pdfBytes = await const PdfExportService().buildPdfBytes(
          title: 'Whiteboard Export',
          pages: <ExportablePageData>[rawPage],
        );
        expect(pdfBytes, isNotEmpty);
        expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
      },
    );

    test(
      '4b. Empty whiteboard falls back to A4 (595 x 842 pt) and exports valid %PDF- bytes',
      () async {
        expect(
          ExportablePageData.computeContentBounds(
            strokes: const <Stroke>[],
            objects: const <PageObject>[],
          ),
          isNull,
        );

        const emptyWhiteboard = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.dotted),
          strokes: <Stroke>[],
          objects: <PageObject>[],
          isWhiteboard: true,
        );

        final prepared =
            PdfExportService.prepareWhiteboardPageForExport(emptyWhiteboard);
        expect(prepared.widthPt, closeTo(595.0, 1e-6));
        expect(prepared.heightPt, closeTo(842.0, 1e-6));

        final pdfBytes = await const PdfExportService().buildPdfBytes(
          title: 'Empty Whiteboard',
          pages: const <ExportablePageData>[emptyWhiteboard],
        );
        expect(pdfBytes, isNotEmpty);
        expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
      },
    );
  });

  group('M13 — Whiteboard Editor UI & Context-Aware Shortcuts (F & M)', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inknotes_m13_editor_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    testWidgets(
      '5a. EditorScreen in whiteboard mode hides sidebar, toggles minimap via button & M, executes Fit-to-Content via button & F, and lists F/M in ShortcutsHelpDialog',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapApp(
            const EditorScreen(initialNotebookType: NotebookType.whiteboard),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        // Page thumbnails sidebar button is absent on infinite whiteboard.
        expect(find.byKey(const Key('toolbar_sidebar_button')), findsNothing);

        // Fit-to-content and minimap toggle buttons are mounted.
        final fitBtn = find.byKey(const Key('whiteboard_fit_to_content_button'));
        final minimapToggle = find.byKey(const Key('whiteboard_minimap_toggle'));
        expect(fitBtn, findsOneWidget);
        expect(minimapToggle, findsOneWidget);

        // Minimap is initially hidden.
        expect(find.byKey(const Key('whiteboard_minimap')), findsNothing);

        // Tapping minimap toggle shows minimap.
        await tester.ensureVisible(minimapToggle);
        await tester.pumpAndSettle();
        await tester.tap(minimapToggle);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('whiteboard_minimap')), findsOneWidget);

        // Pressing 'M' hides minimap, and pressing 'M' again shows it.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('whiteboard_minimap')), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('whiteboard_minimap')), findsOneWidget);

        // Tapping Fit-to-Content button and pressing 'F' execute cleanly.
        await tester.ensureVisible(fitBtn);
        await tester.pumpAndSettle();
        await tester.tap(fitBtn);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();

        // Open ShortcutsHelpDialog via '?' and verify F & M entries are shown.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();

        final dialogFinder = find.byType(ShortcutsHelpDialog);
        expect(dialogFinder, findsOneWidget);
        final l10n = AppLocalizations.of(tester.element(dialogFinder))!;
        expect(find.text(l10n.shortcutFitToContent), findsOneWidget);
        expect(find.text(l10n.shortcutToggleMinimap), findsOneWidget);
        expect(
          find.descendant(of: dialogFinder, matching: find.text('F')),
          findsAtLeastNWidgets(1),
        );
        expect(
          find.descendant(of: dialogFinder, matching: find.text('M')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('shortcuts_help_close_button')));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '5b. EditorKeyboardShortcutsHandler fires keyF and keyM normally and suppresses both when EditableText has focus',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        var fitCount = 0;
        var minimapCount = 0;
        var searchCount = 0;
        var ctrlPressed = false;
        late BuildContext capturedContext;

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) {
                capturedContext = context;
                return Scaffold(
                  body: Center(
                    child: TextField(focusNode: focusNode),
                  ),
                );
              },
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final handler = EditorKeyboardShortcutsHandler(
          getContext: () => capturedContext,
          isMounted: () => true,
          isReadOnly: () => false,
          onSelectPenSlot: (_) {},
          onSelectToolMode: (_) {},
          onUndo: () {},
          onRedo: () {},
          onCopy: () {},
          onCut: () {},
          onPaste: () {},
          onDelete: () {},
          onEscape: () {},
          onPreviousPage: () {},
          onNextPage: () {},
          onToggleSearch: () => searchCount++,
          onGoToPage: () {},
          onZoomIn: () {},
          onZoomOut: () {},
          onZoomReset: () {},
          onToggleZenMode: () {},
          onShowShortcutsHelp: () {},
          onFitToContent: () => fitCount++,
          onToggleMinimap: () => minimapCount++,
          isControlPressed: () => ctrlPressed,
          isMetaPressed: () => false,
          isShiftPressed: () => false,
          isAltPressed: () => false,
        );

        const keyFEvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyF,
          logicalKey: LogicalKeyboardKey.keyF,
          timeStamp: Duration.zero,
        );
        const keyMEvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyM,
          logicalKey: LogicalKeyboardKey.keyM,
          timeStamp: Duration.zero,
        );

        // Normal editor state -> F and M invoke their callbacks.
        expect(handler.handleKeyEvent(keyFEvent), isTrue);
        expect(fitCount, 1);
        expect(searchCount, 0);

        expect(handler.handleKeyEvent(keyMEvent), isTrue);
        expect(minimapCount, 1);

        // Ctrl+F still routes to search, not fit-to-content.
        ctrlPressed = true;
        expect(handler.handleKeyEvent(keyFEvent), isTrue);
        expect(searchCount, 1);
        expect(fitCount, 1);
        ctrlPressed = false;

        // With EditableText (TextField) focused -> both F and M are strictly suppressed.
        focusNode.requestFocus();
        await tester.pump();
        expect(handler.handleKeyEvent(keyFEvent), isFalse);
        expect(handler.handleKeyEvent(keyMEvent), isFalse);
        expect(fitCount, 1);
        expect(minimapCount, 1);
      },
    );
  });
}
