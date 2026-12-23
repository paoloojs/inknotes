// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_thumbnails_drawer.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('NotebookEditorController multi-page isolation', () {
    test('isolates strokes, Undo/Redo, and templates across pages', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);

      expect(notebook.pageCount, 1);
      expect(notebook.currentPageIndex, 0);

      // Draw a stroke on page 1 and set template to lined.
      final p1 = notebook.currentPage;
      notebook.setCurrentPageTemplate(PaperTemplate.lined);
      p1.canvasController.document.addStroke(
        Stroke(
          id: 'p1-s1',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 3.0,
          ),
          points: const [StrokePoint(x: 20, y: 20), StrokePoint(x: 80, y: 80)],
        ),
      );
      expect(p1.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.canUndo, isTrue);

      // Add page 2 and set template to grid.
      final p2 = notebook.addBlankPage(template: PaperTemplate.grid);
      expect(notebook.pageCount, 2);
      expect(notebook.currentPageIndex, 1);
      expect(p2.template, PaperTemplate.grid);
      expect(p2.canvasController.document.strokeCount, 0);
      expect(p2.canvasController.canUndo, isFalse);

      // Draw a pen stroke + highlighter on page 2, then test Undo on page 2 only.
      p2.canvasController.document.addStroke(
        Stroke(
          id: 'p2-pen',
          style: const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.5,
          ),
          points: const [StrokePoint(x: 40, y: 50), StrokePoint(x: 160, y: 50)],
        ),
      );
      p2.canvasController.document.addStroke(
        Stroke(
          id: 'p2-hl',
          style: const StrokeStyle(
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFFE066,
            baseWidth: 16.0,
            opacity: 0.38,
          ),
          points: const [StrokePoint(x: 40, y: 50), StrokePoint(x: 160, y: 50)],
        ),
      );
      expect(p2.canvasController.document.strokeCount, 2);

      // Undo on page 2 removes only page 2's highlighter; page 1 is untouched.
      p2.canvasController.undo();
      expect(p2.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);
      expect(p1.template, PaperTemplate.lined);

      // Redo restores page 2's highlighter.
      p2.canvasController.redo();
      expect(p2.canvasController.document.strokeCount, 2);

      // Deleting page 2 returns safely to page 1.
      notebook.deletePage(1);
      expect(notebook.pageCount, 1);
      expect(notebook.currentPageIndex, 0);
      expect(notebook.currentPage.canvasController.document.strokeCount, 1);
    });

    test(
      'Highlighter, StrokeEraser, and Lasso work independently on page 2',
      () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);

        // Add page 2 and switch to it.
        notebook.addBlankPage(template: PaperTemplate.blank);
        final ctrl = notebook.currentPage.canvasController;

        // 1. Draw highlighter stroke via CanvasController gesture pipeline.
        const hlTool = EditorToolState(
          activeMode: EditorActiveMode.highlighter,
        );
        ctrl.startPointer(
          pointerId: 1,
          pagePos: const Vec2(50, 100),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 0,
          kind: PointerDeviceKind.stylus,
          toolState: hlTool,
        );
        ctrl.updatePointer(
          pointerId: 1,
          pagePos: const Vec2(150, 100),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 16000,
          kind: PointerDeviceKind.stylus,
        );
        ctrl.endPointer(
          pointerId: 1,
          pagePos: const Vec2(150, 100),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 32000,
        );
        expect(ctrl.document.strokeCount, 1);
        expect(ctrl.document.strokes.first.style.isHighlighter, isTrue);

        // 2. Draw a pen stroke below it.
        const penTool = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
        );
        ctrl.startPointer(
          pointerId: 2,
          pagePos: const Vec2(60, 200),
          pressure: 0.6,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 50000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        ctrl.updatePointer(
          pointerId: 2,
          pagePos: const Vec2(120, 200),
          pressure: 0.8,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 66000,
          kind: PointerDeviceKind.stylus,
        );
        ctrl.endPointer(
          pointerId: 2,
          pagePos: const Vec2(120, 200),
          pressure: 0.7,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 82000,
        );
        expect(ctrl.document.strokeCount, 2);

        // 3. Lasso-select the pen stroke and drag it down by +40 pt.
        const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);
        ctrl.startPointer(
          pointerId: 3,
          pagePos: const Vec2(40, 180),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 100000,
          kind: PointerDeviceKind.stylus,
          toolState: lassoTool,
        );
        for (final p in const [Vec2(140, 180), Vec2(140, 220), Vec2(40, 220)]) {
          ctrl.updatePointer(
            pointerId: 3,
            pagePos: p,
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 110000,
            kind: PointerDeviceKind.stylus,
          );
        }
        ctrl.endPointer(
          pointerId: 3,
          pagePos: const Vec2(40, 220),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 120000,
        );
        expect(ctrl.hasLassoSelection, isTrue);
        expect(ctrl.lassoSelection.strokeIds.length, 1);

        // Drag selected stroke by (0, +40).
        ctrl.startPointer(
          pointerId: 4,
          pagePos: const Vec2(90, 200),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 130000,
          kind: PointerDeviceKind.stylus,
          toolState: lassoTool,
        );
        ctrl.updatePointer(
          pointerId: 4,
          pagePos: const Vec2(90, 240),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 146000,
          kind: PointerDeviceKind.stylus,
        );
        ctrl.endPointer(
          pointerId: 4,
          pagePos: const Vec2(90, 240),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 162000,
        );
        final movedPen = ctrl.document.strokes.firstWhere(
          (s) => !s.style.isHighlighter,
        );
        expect(movedPen.points.first.y, closeTo(240, 3.0));

        // 4. Erase the highlighter with StrokeEraser.
        const eraserTool = EditorToolState(
          activeMode: EditorActiveMode.strokeEraser,
        );
        ctrl.startPointer(
          pointerId: 5,
          pagePos: const Vec2(100, 80),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 180000,
          kind: PointerDeviceKind.stylus,
          toolState: eraserTool,
        );
        ctrl.updatePointer(
          pointerId: 5,
          pagePos: const Vec2(100, 120),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 196000,
          kind: PointerDeviceKind.stylus,
        );
        ctrl.endPointer(
          pointerId: 5,
          pagePos: const Vec2(100, 120),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 212000,
        );
        expect(ctrl.document.strokeCount, 1);
        expect(ctrl.document.strokes.first.style.isHighlighter, isFalse);

        // Page 1 remains completely unaffected (0 strokes).
        expect(notebook.pages[0].canvasController.document.strokeCount, 0);
      },
    );

    test('Scribble-to-erase erases underlying stroke with Undo/Redo & Laser is ephemeral', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final ctrl = notebook.currentPage.canvasController;

      // Seed one target stroke.
      ctrl.document.addStroke(
        Stroke(
          id: 'under-1',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 3.0,
          ),
          points: const [
            StrokePoint(x: 40, y: 100),
            StrokePoint(x: 160, y: 100),
          ],
        ),
      );
      expect(ctrl.document.strokeCount, 1);

      // Draw a rapid back-and-forth scribble over y=100 with scribbleToEraseEnabled.
      const penWithScribble = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        scribbleToEraseEnabled: true,
        holdToShapeEnabled: false,
      );
      final scribblePts = const <Vec2>[
        Vec2(50, 88),
        Vec2(80, 92),
        Vec2(110, 96),
        Vec2(140, 98),
        Vec2(110, 102),
        Vec2(80, 104),
        Vec2(52, 106),
        Vec2(82, 108),
        Vec2(112, 110),
        Vec2(142, 112),
        Vec2(110, 114),
        Vec2(60, 116),
        Vec2(100, 118),
        Vec2(140, 120),
      ];
      ctrl.startPointer(
        pointerId: 10,
        pagePos: scribblePts.first,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 0,
        kind: PointerDeviceKind.stylus,
        toolState: penWithScribble,
      );
      for (var i = 1; i < scribblePts.length - 1; i++) {
        ctrl.updatePointer(
          pointerId: 10,
          pagePos: scribblePts[i],
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: i * 8000,
          kind: PointerDeviceKind.stylus,
        );
      }
      ctrl.endPointer(
        pointerId: 10,
        pagePos: scribblePts.last,
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: scribblePts.length * 8000,
      );

      // Underlying stroke was erased, and the scribble itself was NOT saved.
      expect(ctrl.document.strokeCount, 0);
      expect(ctrl.canUndo, isTrue);

      // Undo restores the erased stroke.
      ctrl.undo();
      expect(ctrl.document.strokeCount, 1);
      expect(ctrl.document.strokes.first.id, 'under-1');

      // Now also add a preset ShapePageObject overlapping y=100 and scribble-erase BOTH
      // the stroke and the shape in ONE undoable step!
      final page = notebook.currentPage;
      page.addObject(
        const ShapePageObject(
          id: 'shape-under',
          x: 60,
          y: 75,
          width: 90,
          height: 60,
          shapeKind: PresetShapeKind.square,
        ),
      );
      expect(page.objects.length, 1);

      // With scribbleEraseShapesAndHighlighters = false, shape is spared while stroke is erased.
      const penNoShapes = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        scribbleToEraseEnabled: true,
        scribbleEraseShapesAndHighlighters: false,
        holdToShapeEnabled: false,
      );
      ctrl.startPointer(
        pointerId: 12,
        pagePos: scribblePts.first,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 300000,
        kind: PointerDeviceKind.stylus,
        toolState: penNoShapes,
      );
      for (var i = 1; i < scribblePts.length - 1; i++) {
        ctrl.updatePointer(
          pointerId: 12,
          pagePos: scribblePts[i],
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 300000 + i * 8000,
          kind: PointerDeviceKind.stylus,
        );
      }
      ctrl.endPointer(
        pointerId: 12,
        pagePos: scribblePts.last,
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 300000 + scribblePts.length * 8000,
      );
      expect(ctrl.document.strokeCount, 0);
      expect(page.objects.length, 1);

      // Undo restores the stroke; now scribble with scribbleEraseShapesAndHighlighters = true.
      ctrl.undo();
      expect(ctrl.document.strokeCount, 1);
      expect(page.objects.length, 1);

      ctrl.startPointer(
        pointerId: 13,
        pagePos: scribblePts.first,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 400000,
        kind: PointerDeviceKind.stylus,
        toolState: penWithScribble,
      );
      for (var i = 1; i < scribblePts.length - 1; i++) {
        ctrl.updatePointer(
          pointerId: 13,
          pagePos: scribblePts[i],
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 400000 + i * 8000,
          kind: PointerDeviceKind.stylus,
        );
      }
      ctrl.endPointer(
        pointerId: 13,
        pagePos: scribblePts.last,
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 400000 + scribblePts.length * 8000,
      );
      expect(ctrl.document.strokeCount, 0);
      expect(page.objects, isEmpty);

      // Single Undo restores BOTH the stroke and the preset shape together!
      ctrl.undo();
      expect(ctrl.document.strokeCount, 1);
      expect(page.objects.length, 1);
      expect(page.objects.first.id, 'shape-under');

      // Single Redo removes BOTH again!
      ctrl.redo();
      expect(ctrl.document.strokeCount, 0);
      expect(page.objects, isEmpty);

      // Restore stroke for laser assertion below.
      ctrl.undo();
      expect(ctrl.document.strokeCount, 1);

      // Laser pointer draws ephemeral trail without mutating document strokes.
      const laserTool = EditorToolState(activeMode: EditorActiveMode.laser);
      ctrl.startPointer(
        pointerId: 11,
        pagePos: const Vec2(20, 20),
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 200000,
        kind: PointerDeviceKind.mouse,
        toolState: laserTool,
      );
      ctrl.updatePointer(
        pointerId: 11,
        pagePos: const Vec2(120, 80),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 216000,
        kind: PointerDeviceKind.mouse,
      );
      ctrl.endPointer(
        pointerId: 11,
        pagePos: const Vec2(180, 120),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 232000,
      );
      expect(ctrl.laserSamples, isNotEmpty);
      expect(ctrl.document.strokeCount, 1);

      // Prolonged laser waving caps buffer to CanvasController.maxLaserSamples.
      for (var i = 0; i < 200; i++) {
        ctrl.startPointer(
          pointerId: 100 + i,
          pagePos: Vec2(20.0 + (i % 40) * 10.0, 20.0 + (i ~/ 40) * 12.0),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 300000 + i * 8000,
          kind: PointerDeviceKind.mouse,
          toolState: laserTool,
        );
        ctrl.endPointer(
          pointerId: 100 + i,
          pagePos: Vec2(25.0 + (i % 40) * 10.0, 20.0 + (i ~/ 40) * 12.0),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 304000 + i * 8000,
        );
      }
      expect(
        ctrl.laserSamples.length,
        lessThanOrEqualTo(CanvasController.maxLaserSamples),
      );
    });

    test('Preset shapes, page objects sidecar JSON, and advanced page menu actions', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);

      // Add a shape, text box, and sticky note on page 1.
      final p1 = notebook.currentPage;
      p1.addObject(
        const ShapePageObject(
          id: 'sh-1',
          x: 40,
          y: 40,
          width: 120,
          height: 80,
          shapeKind: PresetShapeKind.diamond,
          strokeColorArgb: 0xFFDC2626,
          strokeWidth: 3.0,
        ),
      );
      p1.addObject(
        const TextPageObject(
          id: 'tx-1',
          x: 60,
          y: 160,
          width: 200,
          height: 60,
          text: 'Titolo appunti',
          fontSize: 20,
          isBold: true,
          align: TextObjectAlign.center,
        ),
      );
      p1.addObject(
        const StickyNotePageObject(
          id: 'st-1',
          x: 300,
          y: 160,
          width: 150,
          height: 140,
          text: 'Ricorda esame',
          noteColor: StickyNoteColor.pink,
        ),
      );

      // Rotate page 1 (90°) and bookmark it.
      notebook.rotatePage90(0);
      notebook.toggleBookmark(0);
      expect(p1.rotationQuarterTurns, 1);
      expect(p1.visualWidth, p1.height);
      expect(p1.visualHeight, p1.width);
      expect(p1.isBookmarked, isTrue);
      expect(notebook.bookmarkedCount, 1);

      // Verify PageSidecarData JSON round-trip.
      final encoded = p1.toSidecarData().encodeJson();
      final decoded = PageSidecarData.decodeJson(encoded);
      expect(decoded.rotationQuarterTurns, 1);
      expect(decoded.isBookmarked, isTrue);
      expect(decoded.objects.length, 3);
      expect(
        (decoded.objects[0] as ShapePageObject).shapeKind,
        PresetShapeKind.diamond,
      );
      expect((decoded.objects[1] as TextPageObject).isBold, isTrue);
      expect(
        (decoded.objects[2] as StickyNotePageObject).noteColor,
        StickyNoteColor.pink,
      );

      // Duplicate page 1 -> new page gets cloned objects & rotation.
      final dup = notebook.duplicatePage(0)!;
      expect(notebook.pageCount, 2);
      expect(dup.objects.length, 3);
      expect(dup.rotationQuarterTurns, 1);
      expect(dup.objects.first.id, isNot(p1.objects.first.id));

      // Verify shape palette includes White & adaptive ShapePageObject color.
      expect(EditorToolState.shapePalette, contains(0xFFFFFFFF));
      const adaptiveShape = ShapePageObject(
        id: 'sh-auto',
        x: 10,
        y: 10,
        width: 80,
        height: 80,
        shapeKind: PresetShapeKind.circle,
        colorFollowsTheme: true,
      );
      expect(
        adaptiveShape.resolvedStrokeColorArgb(isDarkBackground: true),
        0xFFF1F5F9,
      );
      expect(
        adaptiveShape.resolvedStrokeColorArgb(isDarkBackground: false),
        0xFF1A1D24,
      );

      // Add page before index 0 & after index 1.
      notebook.addPageBefore(0);
      expect(notebook.pageCount, 3);
      expect(notebook.currentPageIndex, 0);

      notebook.addPageAfter(1);
      expect(notebook.pageCount, 4);
      expect(notebook.currentPageIndex, 2);
    });
  });

  testWidgets(
    'Text box mini-toolbar buttons receive clicks and stay selected',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const ProviderScope(child: InkNotesApp(home: EditorScreen())),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

      // Activate Text tool and click on the page to create a text box.
      final textToolFinder = find.byKey(const Key('toolbar_text_button'));
      await tester.tap(textToolFinder);
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(720, 420));
      await tester.pumpAndSettle();

      // Floating text bar should show initial font size badge 16.
      expect(find.text('16'), findsOneWidget);

      // Open Font Size sub-pill & click '+' -> font size updates to 18 without losing toolbar.
      await tester.tap(find.byTooltip(l10n.textBarFontSizeTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.objectFontIncrease));
      await tester.pumpAndSettle();
      expect(find.text('18'), findsWidgets);

      // Open Format sub-pill -> Bold & Alignment sub-pill -> Center align.
      await tester.tap(find.byTooltip(l10n.textBarFormatTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.objectBold));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.textBarAlignmentTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.objectAlignCenter));
      await tester.pumpAndSettle();
      expect(find.text('18'), findsOneWidget);

      // Open More (•••) -> Click Trash (Delete object) -> removes text box and toolbar.
      await tester.tap(find.byTooltip(l10n.textBarMoreTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.objectDelete));
      await tester.pumpAndSettle();
      expect(find.text('18'), findsNothing);
    },
  );

  testWidgets('Continuous scroll updates active page indicator across pages', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const ProviderScope(child: InkNotesApp(home: EditorScreen())),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

    // Add page 2 (active page becomes 2/2).
    await tester.tap(find.byTooltip(l10n.toolbarNewPage));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);

    // Scroll back up with mouse wheel -> viewport transitions smoothly back to page 1.
    final testPointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(testPointer.hover(const Offset(720, 450)));
    for (var i = 0; i < 10; i++) {
      await tester.sendEventToBinding(
        testPointer.scroll(const Offset(0, -140)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
  });

  testWidgets(
    'EditorScreen adds pages, opens thumbnails drawer, and switches pages',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const ProviderScope(child: InkNotesApp(home: EditorScreen())),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

      expect(find.text('1/1'), findsOneWidget);

      // Opt-in diagnostics bar via Document Overflow menu to inspect stroke counts across pages.
      await tester.tap(find.byKey(const Key('toolbar_overflow_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('overflow_menu_diagnostics')));
      await tester.pumpAndSettle();

      // Scroll toolbar back to the far left so thumbnails & new page are visible.
      await tester.ensureVisible(find.byTooltip(l10n.toolbarPageThumbnails));
      await tester.pumpAndSettle();

      // Draw one stroke on page 1 with stylus.
      final g = await tester.startGesture(
        const Offset(720, 420),
        kind: PointerDeviceKind.stylus,
      );
      await g.moveBy(const Offset(80, 40));
      await g.up();
      await tester.pump();
      expect(find.text(l10n.diagStrokes(1)), findsOneWidget);

      // Add a new page from the toolbar.
      await tester.tap(find.byTooltip(l10n.toolbarNewPage));
      await tester.pumpAndSettle();
      expect(find.text('2/2'), findsOneWidget);
      expect(find.text(l10n.diagStrokes(0)), findsOneWidget);

      // Open the thumbnails side drawer and jump back to page 1.
      await tester.tap(find.byTooltip(l10n.toolbarPageThumbnails));
      await tester.pumpAndSettle();
      expect(find.text(l10n.thumbnailsPageCount(2)), findsOneWidget);

      await tester.tap(
        find
            .descendant(
              of: find.byType(PageThumbnailsDrawer),
              matching: find.text('1'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);
      expect(find.text(l10n.diagStrokes(1)), findsOneWidget);
    },
  );

  group(
    'Milestone 2: unified PageObject Undo/Redo, Auto Shapes & zoom handles',
    () {
      test('add -> move -> resize -> delete on PageObject undoes and redoes step-by-step', () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final page = notebook.currentPage;
        final ctrl = page.canvasController;

        const initial = ShapePageObject(
          id: 'undo-shape',
          x: 40,
          y: 50,
          width: 100,
          height: 80,
          shapeKind: PresetShapeKind.square,
          colorFollowsTheme: true,
        );

        // 1. Add
        page.addObjectUndoable(initial);
        expect(page.objects.length, 1);
        expect(ctrl.canUndo, isTrue);

        // 2. Move (live frames + single commit)
        final moved = initial.copyWithRect(x: 160, y: 140);
        page.updateObject(initial.copyWithRect(x: 100, y: 95));
        page.updateObject(moved);
        page.commitObjectUpdateUndoable(before: initial, after: moved);

        // 3. Resize (live frames + single commit)
        final resized = moved.copyWithRect(width: 220, height: 150);
        page.updateObject(moved.copyWithRect(width: 180, height: 120));
        page.updateObject(resized);
        page.commitObjectUpdateUndoable(before: moved, after: resized);

        // 4. Delete
        page.removeObjectUndoable(initial.id);
        expect(page.objects, isEmpty);

        // Press Undo 4 times and verify exact restoration at every step.
        ctrl.undo();
        expect(page.objects.length, 1);
        expect(page.objects.first.width, 220);
        expect(page.objects.first.height, 150);
        expect(page.objects.first.x, 160);
        expect(page.objects.first.y, 140);

        ctrl.undo();
        expect(page.objects.first.width, 100);
        expect(page.objects.first.height, 80);
        expect(page.objects.first.x, 160);
        expect(page.objects.first.y, 140);

        ctrl.undo();
        expect(page.objects.first.x, 40);
        expect(page.objects.first.y, 50);

        ctrl.undo();
        expect(page.objects, isEmpty);
        expect(ctrl.canUndo, isFalse);

        // Press Redo 4 times and verify exact replay.
        ctrl.redo();
        expect(page.objects.length, 1);
        expect(page.objects.first.x, 40);
        ctrl.redo();
        expect(page.objects.first.x, 160);
        ctrl.redo();
        expect(page.objects.first.width, 220);
        ctrl.redo();
        expect(page.objects, isEmpty);
        expect(ctrl.canRedo, isFalse);
      });

      test('consecutive text edits coalesce into one Undo/Redo step', () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final page = notebook.currentPage;
        final ctrl = page.canvasController;

        const box = TextPageObject(
          id: 'tb-coalesce',
          x: 50,
          y: 60,
          width: 200,
          height: 68,
        );
        page.addObjectUndoable(box);

        page.updateObjectUndoable(
          box.copyWith(text: 'C'),
          coalesceKey: 'text_${box.id}',
        );
        page.updateObjectUndoable(
          box.copyWith(text: 'Ci'),
          coalesceKey: 'text_${box.id}',
        );
        page.updateObjectUndoable(
          box.copyWith(text: 'Ciao'),
          coalesceKey: 'text_${box.id}',
        );

        expect((page.objectById(box.id)! as TextPageObject).text, 'Ciao');

        // Single undo reverts entire typed burst back to ''.
        ctrl.undo();
        expect((page.objectById(box.id)! as TextPageObject).text, '');

        // Second undo removes the TextPageObject itself.
        ctrl.undo();
        expect(page.objects, isEmpty);

        // Redo brings back empty box, then 'Ciao'.
        ctrl.redo();
        expect((page.objectById(box.id)! as TextPageObject).text, '');
        ctrl.redo();
        expect((page.objectById(box.id)! as TextPageObject).text, 'Ciao');
      });

      test('Shape tool defaults to Auto adaptive color and resize handles scale cleanly', () {
        const defaults = EditorToolState();
        expect(defaults.shapeColorFollowsTheme, isTrue);
        expect(defaults.shapeColorArgb, 0xFF1A1D24);

        // Handle hit box stays ~28 screen px at both 50% and 300% zoom.
        expect(
          PageObjectsLayer.resizeHitSizeForZoom(0.5) * 0.5,
          closeTo(28.0, 0.5),
        );
        expect(
          PageObjectsLayer.resizeHitSizeForZoom(1.0) * 1.0,
          closeTo(28.0, 0.5),
        );
        expect(
          PageObjectsLayer.resizeHitSizeForZoom(3.0) * 3.0,
          closeTo(28.0, 0.5),
        );
        expect(
          PageObjectsLayer.resizeVisualDiameterForZoom(0.5) * 0.5,
          closeTo(16.0, 0.5),
        );
        expect(
          PageObjectsLayer.resizeVisualDiameterForZoom(3.0) * 3.0,
          closeTo(16.0, 0.5),
        );
      });
    },
  );

  testWidgets(
    'TextBox & StickyNote defer tap-vs-drag, use transparent high-contrast TextFields, suppress mini-toolbar on drag, and support Undo',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const ProviderScope(child: InkNotesApp(home: EditorScreen())),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

      // Activate Text tool.
      final textToolFinder = find.byKey(const Key('toolbar_text_button'));
      await tester.tap(textToolFinder);
      await tester.pumpAndSettle();

      // 1. Drag > 15px on empty paper -> MUST NOT spawn a TextBox.
      final dragGesture = await tester.startGesture(
        const Offset(700, 400),
        kind: PointerDeviceKind.mouse,
      );
      await dragGesture.moveBy(const Offset(40, 25));
      await dragGesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);

      // 2. Two-finger touch pinch -> MUST NOT spawn a TextBox.
      final f1 = await tester.startGesture(
        const Offset(680, 420),
        kind: PointerDeviceKind.touch,
      );
      final f2 = await tester.startGesture(
        const Offset(760, 420),
        kind: PointerDeviceKind.touch,
      );
      await f1.moveBy(const Offset(-20, 0));
      await f2.moveBy(const Offset(20, 0));
      await f1.up();
      await f2.up();
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);

      // 3. Clean tap on empty paper -> spawns TextBox with transparent TextField
      //    and immediate focus even under Dark Theme.
      await tester.tapAt(const Offset(720, 420));
      await tester.pumpAndSettle();

      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);
      final tf = tester.widget<TextField>(textFieldFinder);
      expect(tf.decoration?.filled, isFalse);
      expect(tf.decoration?.fillColor, Colors.transparent);
      expect(tf.decoration?.border, InputBorder.none);
      expect(tf.decoration?.isCollapsed, isTrue);
      expect(tf.style?.color, const Color(0xFF1A1D24));
      expect(tf.focusNode?.hasFocus, isTrue);

      // Type directly into the focused TextField and use floating bar controls.
      await tester.enterText(textFieldFinder, 'Equazione M2');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.textBarFontSizeTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.objectFontIncrease));
      await tester.pumpAndSettle();
      expect(find.text('18'), findsWidgets);
      expect(find.text('Equazione M2'), findsOneWidget);
      // Close the font-size sub-pill so the top drag handle is unobstructed.
      await tester.tap(find.byTooltip(l10n.textBarFontSizeTooltip));
      await tester.pumpAndSettle();

      // 4. Start dragging via the dedicated drag handle -> floating bar disappears
      //    while transforming and reappears on release.
      final dragHandleFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('drag_handle_'),
      );
      expect(dragHandleFinder, findsOneWidget);
      final handleCenter = tester.getCenter(dragHandleFinder);
      final moveGesture = await tester.startGesture(handleCenter);
      await moveGesture.moveBy(const Offset(35, 25));
      await tester.pump();
      expect(find.byTooltip(l10n.textBarFontSizeTooltip), findsNothing);
      await moveGesture.up();
      await tester.pumpAndSettle();
      expect(find.byTooltip(l10n.textBarFontSizeTooltip), findsOneWidget);

      // 5. Delete via More (•••) menu, then Undo via toolbar button -> restored!
      await tester.tap(find.byTooltip(l10n.textBarMoreTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.objectDelete));
      await tester.pumpAndSettle();
      expect(find.text('Equazione M2'), findsNothing);

      final undoFinder = find.byKey(const Key('toolbar_undo_button'));
      await tester.ensureVisible(undoFinder);
      await tester.pumpAndSettle();
      await tester.tap(undoFinder);
      await tester.pumpAndSettle();
      expect(find.text('Equazione M2'), findsOneWidget);

      // 6. Switch to StickyNote tool -> tap spawns high-contrast dark-ink TextField
      //    with transparent background (no dark theme fill bleeding through).
      final stickyToolFinder = find.byKey(
        const Key('toolbar_sticky_note_button'),
      );
      await tester.tap(stickyToolFinder);
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(600, 320));
      await tester.pumpAndSettle();

      final stickyTf = tester.widget<TextField>(find.byType(TextField));
      expect(stickyTf.decoration?.filled, isFalse);
      expect(stickyTf.decoration?.fillColor, Colors.transparent);
      expect(stickyTf.decoration?.isCollapsed, isTrue);
      expect(stickyTf.style?.color, const Color(0xFF0F172A));
    },
  );

  group('New page dimension & orientation inheritance', () {
    test('addBlankPage inherits non-A4 and PDF-like page dimensions in memory and Drift after reload', () async {
      final tmp = await Directory.systemTemp.createTemp('inknotes_page_size_');
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      try {
        final dirs = AppDirectories(overrideRootDir: tmp);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        // 1. A5 notebook (420 x 595 pt)
        final a5Nb = await repo.createNotebook(
          title: 'A5 Field Notes',
          widthPt: 420.0,
          heightPt: 595.0,
        );
        final a5Ctrl = NotebookEditorController(
          notebookId: a5Nb.id,
          repository: repo,
        );
        await a5Ctrl.loadPersistedNotebook();
        expect(a5Ctrl.pages.single.width, 420.0);
        expect(a5Ctrl.pages.single.height, 595.0);

        final a5Page2 = a5Ctrl.addBlankPage();
        expect(a5Page2.width, 420.0);
        expect(a5Page2.height, 595.0);
        expect(a5Page2.rotationQuarterTurns, 0);
        await a5Ctrl.flushPendingSaves();
        a5Ctrl.dispose();

        // Reload A5 notebook from Drift and verify exact persisted dimensions.
        final a5Reloaded = NotebookEditorController(
          notebookId: a5Nb.id,
          repository: repo,
        );
        await a5Reloaded.loadPersistedNotebook();
        expect(a5Reloaded.pageCount, 2);
        for (final pg in a5Reloaded.pages) {
          expect(pg.width, 420.0);
          expect(pg.height, 595.0);
        }
        a5Reloaded.dispose();

        // 2. 16:9 slide PDF-like notebook (720 x 405 pt)
        final slideNb = await repo.createNotebook(
          title: 'Lecture Slides',
          createStarterPage: false,
        );
        await repo.insertPage(
          notebookId: slideNb.id,
          pageIndex: 0,
          widthPt: 720.0,
          heightPt: 405.0,
          pdfPageNumber: 1,
        );
        final slideCtrl = NotebookEditorController(
          notebookId: slideNb.id,
          repository: repo,
        );
        await slideCtrl.loadPersistedNotebook();
        final slideAdded = slideCtrl.addBlankPage();
        expect(slideAdded.width, 720.0);
        expect(slideAdded.height, 405.0);
        await slideCtrl.flushPendingSaves();
        slideCtrl.dispose();

        final slideRecords = await repo.getActivePages(slideNb.id);
        expect(slideRecords.length, 2);
        expect(slideRecords[0].widthPt, 720.0);
        expect(slideRecords[0].heightPt, 405.0);
        expect(slideRecords[1].widthPt, 720.0);
        expect(slideRecords[1].heightPt, 405.0);
      } finally {
        await db.close();
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      }
    });

    test('addBlankPage inherits rotated page visual dimensions cleanly and persists across reload', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'inknotes_page_rot_size_',
      );
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      try {
        final dirs = AppDirectories(overrideRootDir: tmp);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        final nb = await repo.createNotebook(
          title: 'Rotated Notes',
          widthPt: 595.0,
          heightPt: 842.0,
        );
        final ctrl = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );
        await ctrl.loadPersistedNotebook();

        // Rotate page 0 by 90° -> visual size becomes 842 x 595.
        ctrl.rotatePage90(0);
        expect(ctrl.pages[0].rotationQuarterTurns, 1);
        expect(ctrl.pages[0].visualWidth, 842.0);
        expect(ctrl.pages[0].visualHeight, 595.0);

        // Newly added page inherits visual landscape 842 x 595 upright (0°).
        final added = ctrl.addBlankPage();
        expect(added.width, 842.0);
        expect(added.height, 595.0);
        expect(added.visualWidth, 842.0);
        expect(added.visualHeight, 595.0);
        expect(added.rotationQuarterTurns, 0);

        await ctrl.flushPendingSaves();
        ctrl.dispose();

        // Reload from Drift & sidecar: both pages match visually (842 x 595).
        final reloaded = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );
        await reloaded.loadPersistedNotebook();
        await reloaded.ensureAllPagesLoaded();
        expect(reloaded.pageCount, 2);
        expect(reloaded.pages[0].visualWidth, 842.0);
        expect(reloaded.pages[0].visualHeight, 595.0);
        expect(reloaded.pages[1].width, 842.0);
        expect(reloaded.pages[1].height, 595.0);
        expect(reloaded.pages[1].visualWidth, 842.0);
        expect(reloaded.pages[1].visualHeight, 595.0);
        expect(reloaded.pages[1].rotationQuarterTurns, 0);
        reloaded.dispose();
      } finally {
        await db.close();
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      }
    });

    test('afterCurrent: false, addPageBefore, addPageAfter, and last-page delete replacement preserve reference dimensions', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'inknotes_page_ops_size_',
      );
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      try {
        final dirs = AppDirectories(overrideRootDir: tmp);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        // Seed a mixed-size notebook: page 0 = A5 (420x595), page 1 = 16:9 (720x405).
        final nb = await repo.createNotebook(
          title: 'Mixed Sizes',
          widthPt: 420.0,
          heightPt: 595.0,
        );
        await repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
          widthPt: 720.0,
          heightPt: 405.0,
        );

        final ctrl = NotebookEditorController(
          notebookId: nb.id,
          repository: repo,
        );
        await ctrl.loadPersistedNotebook();
        expect(ctrl.currentPageIndex, 0);

        // 1. afterCurrent: false appends at the end inheriting pages.last (720x405).
        final appended = ctrl.addBlankPage(afterCurrent: false);
        expect(ctrl.currentPageIndex, 2);
        expect(appended.width, 720.0);
        expect(appended.height, 405.0);

        // 2. addPageBefore(0) inserts at 0 inheriting pages.first (420x595).
        final beforeFirst = ctrl.addPageBefore(0);
        expect(ctrl.currentPageIndex, 0);
        expect(beforeFirst.width, 420.0);
        expect(beforeFirst.height, 595.0);

        // Current layout: [0:420x595, 1:420x595, 2:720x405, 3:720x405]
        // 3. addPageAfter(2) inserts at 3 inheriting pages[2] (720x405).
        final afterTwo = ctrl.addPageAfter(2);
        expect(ctrl.currentPageIndex, 3);
        expect(afterTwo.width, 720.0);
        expect(afterTwo.height, 405.0);

        // 4. addPageBefore(2) inserts at 2 inheriting preceding pages[1] (420x595).
        final beforeTwo = ctrl.addPageBefore(2);
        expect(ctrl.currentPageIndex, 2);
        expect(beforeTwo.width, 420.0);
        expect(beforeTwo.height, 595.0);

        await ctrl.flushPendingSaves();
        ctrl.dispose();

        // 5. Deleting the last remaining custom-sized (and rotated) page keeps
        //    its visual dimensions in memory AND in Drift after reload.
        final soloNb = await repo.createNotebook(
          title: 'Solo Custom',
          widthPt: 420.0,
          heightPt: 595.0,
        );
        final soloCtrl = NotebookEditorController(
          notebookId: soloNb.id,
          repository: repo,
        );
        await soloCtrl.loadPersistedNotebook();
        soloCtrl.rotatePage90(0); // visual 595 x 420
        expect(soloCtrl.pages.single.visualWidth, 595.0);
        expect(soloCtrl.pages.single.visualHeight, 420.0);

        soloCtrl.deletePage(0);
        expect(soloCtrl.pageCount, 1);
        expect(soloCtrl.currentPage.width, 595.0);
        expect(soloCtrl.currentPage.height, 420.0);
        expect(soloCtrl.currentPage.rotationQuarterTurns, 0);

        await soloCtrl.flushPendingSaves();
        soloCtrl.dispose();

        final soloReloaded = NotebookEditorController(
          notebookId: soloNb.id,
          repository: repo,
        );
        await soloReloaded.loadPersistedNotebook();
        expect(soloReloaded.pageCount, 1);
        expect(soloReloaded.pages.single.width, 595.0);
        expect(soloReloaded.pages.single.height, 420.0);
        soloReloaded.dispose();
      } finally {
        await db.close();
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      }
    });

    test(
      'explicit width and height overrides take precedence over inherited size',
      () {
        final notebook = NotebookEditorController(
          initialPageWidth: 420.0,
          initialPageHeight: 595.0,
        );
        addTearDown(notebook.dispose);

        expect(notebook.currentPage.width, 420.0);
        expect(notebook.currentPage.height, 595.0);

        // Default add inherits 420 x 595.
        final inherited = notebook.addBlankPage();
        expect(inherited.width, 420.0);
        expect(inherited.height, 595.0);

        // Explicit width & height override both dimensions.
        final explicitBoth = notebook.addBlankPage(width: 612.0, height: 792.0);
        expect(explicitBoth.width, 612.0);
        expect(explicitBoth.height, 792.0);

        // Partial override (only width) keeps reference page's height (792.0).
        final explicitWidthOnly = notebook.addBlankPage(width: 500.0);
        expect(explicitWidthOnly.width, 500.0);
        expect(explicitWidthOnly.height, 792.0);
      },
    );
  });
}
