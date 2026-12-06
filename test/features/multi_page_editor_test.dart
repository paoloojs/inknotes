import 'dart:ui' show PointerDeviceKind;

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
import 'package:ink_notes/l10n/app_localizations.dart';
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

    test('Highlighter, StrokeEraser, and Lasso work independently on page 2', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);

      // Add page 2 and switch to it.
      notebook.addBlankPage(template: PaperTemplate.blank);
      final ctrl = notebook.currentPage.canvasController;

      // 1. Draw highlighter stroke via CanvasController gesture pipeline.
      const hlTool = EditorToolState(activeMode: EditorActiveMode.highlighter);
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
      const penTool = EditorToolState(activeMode: EditorActiveMode.fountainPen);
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
      for (final p in const [
        Vec2(140, 180),
        Vec2(140, 220),
        Vec2(40, 220),
      ]) {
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
      final movedPen = ctrl.document.strokes
          .firstWhere((s) => !s.style.isHighlighter);
      expect(movedPen.points.first.y, closeTo(240, 3.0));

      // 4. Erase the highlighter with StrokeEraser.
      const eraserTool =
          EditorToolState(activeMode: EditorActiveMode.strokeEraser);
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
    });

    test('Scribble-to-erase erases underlying stroke with Undo/Redo & Laser is ephemeral',
        () {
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
          points: const [StrokePoint(x: 40, y: 100), StrokePoint(x: 160, y: 100)],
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

    test('Preset shapes, page objects sidecar JSON, and advanced page menu actions',
        () {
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
      expect((decoded.objects[0] as ShapePageObject).shapeKind,
          PresetShapeKind.diamond);
      expect((decoded.objects[1] as TextPageObject).isBold, isTrue);
      expect((decoded.objects[2] as StickyNotePageObject).noteColor,
          StickyNoteColor.pink);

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

  testWidgets('Text box mini-toolbar buttons receive clicks and stay selected',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const ProviderScope(child: InkNotesApp(home: EditorScreen())),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

    // Activate Text tool and click on the page to create a text box.
    final textToolFinder = find.text(l10n.toolbarText);
    await tester.ensureVisible(textToolFinder);
    await tester.pumpAndSettle();
    await tester.tap(textToolFinder);
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(720, 420));
    await tester.pumpAndSettle();

    // Mini-toolbar should show initial font size 16 and clickable controls.
    expect(find.text('16'), findsOneWidget);

    // Click '+' (Increase font size) -> font size updates to 18 without losing toolbar.
    await tester.tap(find.byTooltip(l10n.objectFontIncrease));
    await tester.pumpAndSettle();
    expect(find.text('18'), findsOneWidget);

    // Click Bold & Center align -> toolbar remains interactive and open.
    await tester.tap(find.byTooltip(l10n.objectBold));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.objectAlignCenter));
    await tester.pumpAndSettle();
    expect(find.text('18'), findsOneWidget);

    // Click Trash (Delete object) -> removes text box and toolbar.
    await tester.tap(find.byTooltip(l10n.objectDelete));
    await tester.pumpAndSettle();
    expect(find.text('18'), findsNothing);
  });

  testWidgets('Continuous scroll updates active page indicator across pages',
      (WidgetTester tester) async {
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
    await tester.sendEventToBinding(
      testPointer.hover(const Offset(720, 450)),
    );
    for (var i = 0; i < 10; i++) {
      await tester.sendEventToBinding(
        testPointer.scroll(const Offset(0, -140)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
  });

  testWidgets('EditorScreen adds pages, opens thumbnails drawer, and switches pages',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const ProviderScope(child: InkNotesApp(home: EditorScreen())),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

    expect(find.text('1/1'), findsOneWidget);

    // Opt-in diagnostics bar to inspect stroke counts across pages.
    final diagToggle = find.byTooltip(l10n.toolbarDiagnosticsTooltip);
    await tester.ensureVisible(diagToggle);
    await tester.pumpAndSettle();
    await tester.tap(diagToggle);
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
  });

  group('Milestone 2: unified PageObject Undo/Redo, Auto Shapes & zoom handles',
      () {
    test(
        'add -> move -> resize -> delete on PageObject undoes and redoes step-by-step',
        () {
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

    test('Shape tool defaults to Auto adaptive color and resize handles scale cleanly',
        () {
      const defaults = EditorToolState();
      expect(defaults.shapeColorFollowsTheme, isTrue);
      expect(defaults.shapeColorArgb, 0xFF1A1D24);

      // Handle hit box stays ~28 screen px at both 50% and 300% zoom.
      expect(PageObjectsLayer.resizeHitSizeForZoom(0.5) * 0.5, closeTo(28.0, 0.5));
      expect(PageObjectsLayer.resizeHitSizeForZoom(1.0) * 1.0, closeTo(28.0, 0.5));
      expect(PageObjectsLayer.resizeHitSizeForZoom(3.0) * 3.0, closeTo(28.0, 0.5));
      expect(
        PageObjectsLayer.resizeVisualDiameterForZoom(0.5) * 0.5,
        closeTo(16.0, 0.5),
      );
      expect(
        PageObjectsLayer.resizeVisualDiameterForZoom(3.0) * 3.0,
        closeTo(16.0, 0.5),
      );
    });
  });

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
    final textToolFinder = find.text(l10n.toolbarText);
    await tester.ensureVisible(textToolFinder);
    await tester.pumpAndSettle();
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

    // Type directly into the focused TextField and use mini-toolbar controls.
    await tester.enterText(textFieldFinder, 'Equazione M2');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.objectFontIncrease));
    await tester.pumpAndSettle();
    expect(find.text('18'), findsOneWidget);
    expect(find.text('Equazione M2'), findsOneWidget);

    // 4. Start dragging via the dedicated drag handle -> mini-toolbar disappears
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
    expect(find.byTooltip(l10n.objectFontIncrease), findsNothing);
    await moveGesture.up();
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.objectFontIncrease), findsOneWidget);

    // 5. Delete via mini-toolbar, then Undo via toolbar button -> restored!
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
    final stickyToolFinder = find.text(l10n.toolbarStickyNote);
    await tester.ensureVisible(stickyToolFinder);
    await tester.pumpAndSettle();
    await tester.tap(stickyToolFinder);
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(600, 320));
    await tester.pumpAndSettle();

    final stickyTf = tester.widget<TextField>(find.byType(TextField));
    expect(stickyTf.decoration?.filled, isFalse);
    expect(stickyTf.decoration?.fillColor, Colors.transparent);
    expect(stickyTf.decoration?.isCollapsed, isTrue);
    expect(stickyTf.style?.color, const Color(0xFF0F172A));
  });
}
