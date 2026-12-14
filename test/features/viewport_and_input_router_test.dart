import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('ViewportController coordinates, rotation, clamp, culling & fling', () {
    test('stripToPage maps 0°, 90°, 180°, and 270° rotations accurately', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final page = notebook.currentPage; // 595 x 842
      final w = page.width;
      final h = page.height;

      // 0°: visual (w x h) -> (vx, vy)
      page.rotationQuarterTurns = 0;
      final slot0 = PageSlot(
        index: 0,
        page: page,
        rect: Rect.fromLTWH(10, 20, page.visualWidth, page.visualHeight),
      );
      expect(
        ViewportController.stripToPage(const Offset(110, 70), slot0),
        const Vec2(100, 50),
      );

      // 90° CW: visual (h x w) -> (vy, h - vx)
      page.rotationQuarterTurns = 1;
      final slot90 = PageSlot(
        index: 0,
        page: page,
        rect: Rect.fromLTWH(10, 20, page.visualWidth, page.visualHeight),
      );
      final p90 = ViewportController.stripToPage(const Offset(110, 70), slot90);
      expect(p90.x, closeTo(50, 1e-6));
      expect(p90.y, closeTo(h - 100, 1e-6));

      // 180°: visual (w x h) -> (w - vx, h - vy)
      page.rotationQuarterTurns = 2;
      final slot180 = PageSlot(
        index: 0,
        page: page,
        rect: Rect.fromLTWH(10, 20, page.visualWidth, page.visualHeight),
      );
      final p180 = ViewportController.stripToPage(
        const Offset(110, 70),
        slot180,
      );
      expect(p180.x, closeTo(w - 100, 1e-6));
      expect(p180.y, closeTo(h - 50, 1e-6));

      // 270° CW: visual (h x w) -> (w - vy, vx)
      page.rotationQuarterTurns = 3;
      final slot270 = PageSlot(
        index: 0,
        page: page,
        rect: Rect.fromLTWH(10, 20, page.visualWidth, page.visualHeight),
      );
      final p270 = ViewportController.stripToPage(
        const Offset(110, 70),
        slot270,
      );
      expect(p270.x, closeTo(w - 50, 1e-6));
      expect(p270.y, closeTo(100, 1e-6));
    });

    test('anchors zoomAround to cursor, clamps pan, caches layout & buckets culling',
        () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      for (var i = 0; i < 11; i++) {
        notebook.addBlankPage();
      }
      notebook.selectPage(0);

      final zoomNotifier = ValueNotifier<double>(1.0);
      addTearDown(zoomNotifier.dispose);
      var syncedPageIndex = 0;

      final viewport = ViewportController(
        zoomNotifier: zoomNotifier,
        currentPageIndexProvider: () => syncedPageIndex,
        onActivePageChanged: (idx) => syncedPageIndex = idx,
      );
      addTearDown(viewport.dispose);

      viewport.updateViewportSize(const Size(1280, 800));
      expect(
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical),
        isTrue,
      );
      expect(viewport.layoutComputationCount, 1);

      // Re-calling updateLayout with unchanged pages/direction does NOT recompute.
      expect(
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical),
        isFalse,
      );
      expect(viewport.layoutComputationCount, 1);

      viewport.fitPageToViewport(0);
      expect(zoomNotifier.value, closeTo(viewport.scale, 1e-5));

      // Visible slots on a 12-page notebook are culled (far fewer than 12).
      final initialVisible = viewport.visibleSlots(activeIndex: 0);
      expect(initialVisible.length, lessThan(notebook.pageCount));
      expect(initialVisible.first.index, 0);

      // Anchored zoom keeps strip point under focal cursor invariant.
      const focal = Offset(640, 400);
      final stripBefore = viewport.viewportToStrip(focal);
      viewport.zoomAround(focal, 1.5);
      final stripAfter = viewport.viewportToStrip(focal);
      expect(stripAfter.dx, closeTo(stripBefore.dx, 0.5));
      expect(stripAfter.dy, closeTo(stripBefore.dy, 0.5));
      expect(zoomNotifier.value, closeTo(viewport.scale, 1e-5));

      // Small pan inside the same culling bucket notifies transform listeners
      // without bumping cullingRevision.
      var transformTicks = 0;
      viewport.addListener(() => transformTicks++);
      final cullingBefore = viewport.cullingRevision.value;
      viewport.panBy(const Offset(0, -5));
      expect(transformTicks, 1);
      expect(viewport.cullingRevision.value, cullingBefore);

      // Large pan crosses buckets, bumps cullingRevision, and advances active page.
      viewport.panBy(const Offset(0, -1500));
      expect(viewport.cullingRevision.value, greaterThan(cullingBefore));
      expect(syncedPageIndex, greaterThan(0));

      // Clamp prevents panning infinitely beyond top/bottom bounds.
      final clampedTop = ViewportController.clampPanOffset(
        raw: const Offset(0, 99999),
        stripSize: viewport.layout.stripSize,
        viewport: viewport.viewportSize,
        scale: viewport.scale,
      );
      expect(clampedTop.dy, lessThan(1000));
    });

    test('FrictionSimulation fling decelerates naturally and stops immediately on stopFling',
        () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      for (var i = 0; i < 6; i++) {
        notebook.addBlankPage();
      }
      notebook.selectPage(0);

      final viewport = ViewportController();
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1280, 800));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      // Below threshold velocity -> no fling.
      expect(viewport.startFling(const Offset(0, -50)), isFalse);
      expect(viewport.isFlinging, isFalse);

      // Fast upward swipe -> starts fling inertia and glides downward along strip.
      final y0 = viewport.panOffset.dy;
      expect(viewport.startFling(const Offset(0, -1800)), isTrue);
      expect(viewport.isFlinging, isTrue);

      viewport.stepFlingAt(0.05);
      final y1 = viewport.panOffset.dy;
      viewport.stepFlingAt(0.15);
      final y2 = viewport.panOffset.dy;
      expect(y1, lessThan(y0));
      expect(y2, lessThan(y1));

      // Interrupting via stopFling halts immediately.
      viewport.stopFling();
      expect(viewport.isFlinging, isFalse);
      expect(viewport.stepFlingAt(0.25), isFalse);
      expect(viewport.panOffset.dy, y2);
    });
  });

  group('InputRouter pointer routing, palm rejection, mouse pan & rotated ink',
      () {
    test(
        'routes stylus ink accurately on 90°, 180°, and 270° rotated pages',
        () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final viewport = ViewportController();
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1280, 900));

      const penTool = EditorToolState(
        activeMode: EditorActiveMode.ballpoint,
        holdToShapeEnabled: false,
        scribbleToEraseEnabled: false,
      );

      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => penTool,
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => false,
        isCtrlPressed: () => false,
        isShiftPressed: () => false,
      );
      addTearDown(router.dispose);

      for (final quarterTurns in const [1, 2, 3]) {
        final page = notebook.currentPage;
        page.canvasController.clearPage();
        page.rotationQuarterTurns = quarterTurns;
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        final slot = viewport.layout.slots.first;
        final startStrip = slot.rect.topLeft + const Offset(120, 90);
        final endStrip = slot.rect.topLeft + const Offset(220, 150);
        final startViewport = viewport.stripToViewport(startStrip);
        final endViewport = viewport.stripToViewport(endStrip);

        router.handlePointerDown(
          PointerDownEvent(
            pointer: quarterTurns,
            kind: PointerDeviceKind.stylus,
            position: startViewport,
            pressure: 0.6,
            pressureMin: 0.0,
            pressureMax: 1.0,
            timeStamp: const Duration(milliseconds: 10),
          ),
        );
        router.handlePointerMove(
          PointerMoveEvent(
            pointer: quarterTurns,
            kind: PointerDeviceKind.stylus,
            position: endViewport,
            pressure: 0.6,
            pressureMin: 0.0,
            pressureMax: 1.0,
            timeStamp: const Duration(milliseconds: 26),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: quarterTurns,
            kind: PointerDeviceKind.stylus,
            position: endViewport,
            pressure: 0.6,
            pressureMin: 0.0,
            pressureMax: 1.0,
            timeStamp: const Duration(milliseconds: 42),
          ),
        );

        expect(page.canvasController.document.strokeCount, 1);
        final stroke = page.canvasController.document.strokes.first;
        final expectedStart = ViewportController.stripToPage(startStrip, slot);
        expect(stroke.points.first.x, closeTo(expectedStart.x, 1.5));
        expect(stroke.points.first.y, closeTo(expectedStart.y, 1.5));
      }
    });

    test(
        'enforces palm rejection, triggers touch fling & stops on tap, supports mouse pan and Ctrl+Wheel zoom',
        () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      for (var i = 0; i < 4; i++) {
        notebook.addBlankPage();
      }
      notebook.selectPage(0);

      final viewport = ViewportController(
        currentPageIndexProvider: () => notebook.currentPageIndex,
        onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
      );
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1280, 800));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      var spacePressed = false;
      var ctrlPressed = false;
      var shiftPressed = false;
      var toolState = const EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        rejectTouchForDrawing: true,
      );

      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => toolState,
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => spacePressed,
        isCtrlPressed: () => ctrlPressed,
        isShiftPressed: () => shiftPressed,
      );
      addTearDown(router.dispose);

      // 1. Touch swipe with palm rejection ON -> pans, does NOT draw, starts fling on up.
      final panBeforeTouch = viewport.panOffset.dy;
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: Offset(600, 600),
          timeStamp: Duration(milliseconds: 0),
        ),
      );
      for (var step = 1; step <= 5; step++) {
        router.handlePointerMove(
          PointerMoveEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 600 - step * 40.0),
            timeStamp: Duration(milliseconds: step * 16),
          ),
        );
      }
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: Offset(600, 360),
          timeStamp: Duration(milliseconds: 96),
        ),
      );

      expect(notebook.currentPage.canvasController.document.strokeCount, 0);
      expect(
        notebook.pages.first.canvasController.diagnostics.value
            .rejectedTouchEvents,
        greaterThanOrEqualTo(1),
      );
      expect(viewport.panOffset.dy, lessThan(panBeforeTouch));
      expect(viewport.isFlinging, isTrue);

      // Next tap stops fling immediately!
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: Offset(600, 400),
          timeStamp: Duration(milliseconds: 140),
        ),
      );
      expect(viewport.isFlinging, isFalse);
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: Offset(600, 400),
          timeStamp: Duration(milliseconds: 160),
        ),
      );

      // 2. Space + Left mouse drag pans without drawing.
      spacePressed = true;
      final panBeforeMouse = viewport.panOffset;
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 3,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: Offset(500, 400),
        ),
      );
      expect(router.isMousePanning.value, isTrue);
      router.handlePointerMove(
        const PointerMoveEvent(
          pointer: 3,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: Offset(540, 350),
        ),
      );
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 3,
          kind: PointerDeviceKind.mouse,
          position: Offset(540, 350),
        ),
      );
      expect(router.isMousePanning.value, isFalse);
      expect(viewport.panOffset.dy, closeTo(panBeforeMouse.dy - 50, 1.0));
      expect(notebook.currentPage.canvasController.document.strokeCount, 0);
      spacePressed = false;

      // 3. Ctrl + Wheel zooms anchored around cursor.
      ctrlPressed = true;
      final scaleBefore = viewport.scale;
      const focal = Offset(700, 380);
      final stripPointBefore = viewport.viewportToStrip(focal);
      router.handlePointerSignal(
        const PointerScrollEvent(
          position: focal,
          scrollDelta: Offset(0, -120),
        ),
      );
      expect(viewport.scale, greaterThan(scaleBefore));
      final stripPointAfter = viewport.viewportToStrip(focal);
      expect(stripPointAfter.dx, closeTo(stripPointBefore.dx, 0.5));
      expect(stripPointAfter.dy, closeTo(stripPointBefore.dy, 0.5));
      ctrlPressed = false;

      // 4. Touch with palm rejection OFF: 1 finger draws, 2nd finger cancels stroke.
      toolState = toolState.copyWith(rejectTouchForDrawing: false);
      viewport.fitPageToViewport(0);
      final p0 = viewport.stripToViewport(
        viewport.layout.slots.first.rect.center,
      );
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: p0,
          timeStamp: const Duration(milliseconds: 200),
        ),
      );
      expect(
        notebook.pages.first.canvasController.isSessionActive,
        isTrue,
      );
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: p0 + const Offset(60, 0),
          timeStamp: const Duration(milliseconds: 210),
        ),
      );
      expect(
        notebook.pages.first.canvasController.isSessionActive,
        isFalse,
      );
    });

    test(
        'records rawPressure, pressureMin, pressureMax, and filteredPressure faithfully for Windows Ink events',
        () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final viewport = ViewportController();
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1280, 900));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      const penTool = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        holdToShapeEnabled: false,
        scribbleToEraseEnabled: false,
      );

      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => penTool,
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => false,
        isCtrlPressed: () => false,
        isShiftPressed: () => false,
      );
      addTearDown(router.dispose);

      final page = notebook.currentPage;
      final ctrl = page.canvasController;
      // Observe diagnostics so throttled PointerMove updates are recorded.
      void diagListener() {}
      ctrl.diagnostics.addListener(diagListener);
      addTearDown(() => ctrl.diagnostics.removeListener(diagListener));

      final slot = viewport.layout.slots.first;
      final p0 = viewport.stripToViewport(slot.rect.topLeft + const Offset(100, 100));
      final p1 = viewport.stripToViewport(slot.rect.topLeft + const Offset(150, 100));
      final p2 = viewport.stripToViewport(slot.rect.topLeft + const Offset(200, 100));

      router.handlePointerDown(
        PointerDownEvent(
          pointer: 50,
          kind: PointerDeviceKind.stylus,
          position: p0,
          pressure: 256.0,
          pressureMin: 0.0,
          pressureMax: 1024.0,
          timeStamp: const Duration(milliseconds: 0),
        ),
      );
      expect(ctrl.diagnostics.value.hasHardwarePressure, isTrue);
      expect(ctrl.diagnostics.value.rawPressure, closeTo(256.0, 1e-6));
      expect(ctrl.diagnostics.value.pressureMin, closeTo(0.0, 1e-6));
      expect(ctrl.diagnostics.value.pressureMax, closeTo(1024.0, 1e-6));
      expect(ctrl.diagnostics.value.lastPressure, closeTo(0.25, 1e-6));
      expect(ctrl.diagnostics.value.filteredPressure, greaterThan(0.0));

      // Move 1 (> 100ms later): pressure 512 in [0..1024] -> norm 0.5.
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 50,
          kind: PointerDeviceKind.stylus,
          position: p1,
          pressure: 512.0,
          pressureMin: 0.0,
          pressureMax: 1024.0,
          timeStamp: const Duration(milliseconds: 120),
        ),
      );
      expect(ctrl.diagnostics.value.rawPressure, closeTo(512.0, 1e-6));
      expect(ctrl.diagnostics.value.pressureMin, closeTo(0.0, 1e-6));
      expect(ctrl.diagnostics.value.pressureMax, closeTo(1024.0, 1e-6));
      expect(ctrl.diagnostics.value.lastPressure, closeTo(0.5, 1e-6));
      expect(
        ctrl.diagnostics.value.filteredPressure,
        closeTo(ctrl.activePoints.last.pressure, 1e-6),
      );

      // Move 2 (> 100ms later): driver reports out-of-range 2048 in [0..1024].
      // Raw telemetry must preserve 2048 faithfully while normalized clamps to 1.0.
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 50,
          kind: PointerDeviceKind.stylus,
          position: p2,
          pressure: 2048.0,
          pressureMin: 0.0,
          pressureMax: 1024.0,
          timeStamp: const Duration(milliseconds: 250),
        ),
      );
      expect(ctrl.diagnostics.value.rawPressure, closeTo(2048.0, 1e-6));
      expect(ctrl.diagnostics.value.pressureMin, closeTo(0.0, 1e-6));
      expect(ctrl.diagnostics.value.pressureMax, closeTo(1024.0, 1e-6));
      expect(ctrl.diagnostics.value.lastPressure, closeTo(1.0, 1e-6));
      expect(
        ctrl.diagnostics.value.filteredPressure,
        closeTo(ctrl.activePoints.last.pressure, 1e-6),
      );

      router.handlePointerUp(
        PointerUpEvent(
          pointer: 50,
          kind: PointerDeviceKind.stylus,
          position: p2,
          pressure: 0.0,
          pressureMin: 0.0,
          pressureMax: 1024.0,
          timeStamp: const Duration(milliseconds: 270),
        ),
      );
    });
  });

  testWidgets(
      'PageCanvasView handles 10+ page rapid wheel scroll and touch fling inertia smoothly',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const ProviderScope(child: InkNotesApp(home: EditorScreen())),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

    // Add 9 more pages (total 10 pages; active becomes 10/10).
    for (var i = 0; i < 9; i++) {
      await tester.tap(find.byTooltip(l10n.toolbarNewPage));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('10/10'), findsOneWidget);

    // Rapid mouse wheel scroll back up multiple pages updates active page cleanly.
    final wheelPointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      wheelPointer.hover(const Offset(720, 450)),
    );
    for (var i = 0; i < 20; i++) {
      await tester.sendEventToBinding(
        wheelPointer.scroll(const Offset(0, -240)),
      );
      await tester.pump(const Duration(milliseconds: 8));
    }
    await tester.pumpAndSettle();
    expect(find.text('10/10'), findsNothing);

    // Fast 1-finger touch fling downward (palm rejection is ON by default)
    // glides smoothly with inertia and settles without errors.
    await tester.flingFrom(
      const Offset(720, 300),
      const Offset(0, 260),
      1400,
    );
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('Cardinal scroll lock at fit zoom ("Scorrimento fisso")', () {
    test(
      'locks diagonal drags to dominant horizontal or vertical axis at fit zoom and constrains fling velocity',
      () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        for (var i = 0; i < 4; i++) {
          notebook.addBlankPage();
        }
        notebook.selectPage(0);

        final viewport = ViewportController(
          currentPageIndexProvider: () => notebook.currentPageIndex,
          onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
        );
        addTearDown(viewport.dispose);
        viewport.updateViewportSize(const Size(1280, 800));
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        expect(viewport.scale, closeTo(viewport.currentFitScale, 1e-6));

        const toolState = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          rejectTouchForDrawing: true,
          lockScrollAxisAtFitZoom: true,
        );

        final router = InputRouter(
          viewport: viewport,
          notebook: notebook,
          readToolState: () => toolState,
          readSelectedObjectId: () => null,
          onUnfocusText: () {},
          isSpacePressed: () => false,
          isCtrlPressed: () => false,
          isShiftPressed: () => false,
        );
        addTearDown(router.dispose);

        // 1. Horizontal-dominant diagonal drag (|dx| > |dy|) -> strictly horizontal (dy == 0).
        // Start with tiny sub-deadzone moves to verify zero lost distance on flush.
        final startHoriz = viewport.panOffset;
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 400),
            timeStamp: Duration(milliseconds: 0),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: Offset(603, 401), // dist ~3.16 < 5px deadzone
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        expect(viewport.panOffset, startHoriz);
        expect(router.scrollAxisLocker.lockedAxis, isNull);

        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: Offset(640, 415), // total (40, 15) -> locks horizontal
            timeStamp: Duration(milliseconds: 20),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: Offset(680, 445), // subsequent (+40, +30) -> projected (+40, 0)
            timeStamp: Duration(milliseconds: 36),
          ),
        );
        expect(router.scrollAxisLocker.lockedAxis, LockedScrollAxis.horizontal);
        expect(viewport.panOffset.dx, closeTo(startHoriz.dx + 80.0, 1e-6));
        expect(viewport.panOffset.dy, closeTo(startHoriz.dy, 1e-6));

        // Lift pointer -> fling velocity MUST stay strictly horizontal (dy == 0).
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: Offset(720, 475),
            timeStamp: Duration(milliseconds: 52),
          ),
        );
        expect(viewport.isFlinging, isTrue);
        final afterUp = viewport.panOffset;
        viewport.stepFlingAt(0.05);
        viewport.stepFlingAt(0.15);
        expect(viewport.panOffset.dx, greaterThan(afterUp.dx));
        expect(viewport.panOffset.dy, closeTo(afterUp.dy, 1e-6));
        viewport.stopFling();

        // 2. Vertical-dominant diagonal drag (|dy| > |dx|) -> strictly vertical (dx == 0).
        viewport.fitPageToViewport(0);
        final startVert = viewport.panOffset;
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 102,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 600),
            timeStamp: Duration(milliseconds: 200),
          ),
        );
        for (var step = 1; step <= 4; step++) {
          router.handlePointerMove(
            PointerMoveEvent(
              pointer: 102,
              kind: PointerDeviceKind.touch,
              position: Offset(600 + step * 10.0, 600 - step * 40.0),
              timeStamp: Duration(milliseconds: 200 + step * 16),
            ),
          );
        }
        expect(router.scrollAxisLocker.lockedAxis, LockedScrollAxis.vertical);
        expect(viewport.panOffset.dx, closeTo(startVert.dx, 1e-6));
        expect(viewport.panOffset.dy, closeTo(startVert.dy - 160.0, 1e-6));

        // Lift pointer -> vertical fling glides strictly vertically (dx == 0).
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 102,
            kind: PointerDeviceKind.touch,
            position: Offset(650, 400),
            timeStamp: Duration(milliseconds: 280),
          ),
        );
        expect(viewport.isFlinging, isTrue);
        final afterVertUp = viewport.panOffset;
        viewport.stepFlingAt(0.05);
        viewport.stepFlingAt(0.15);
        expect(viewport.panOffset.dx, closeTo(afterVertUp.dx, 1e-6));
        expect(viewport.panOffset.dy, lessThan(afterVertUp.dy));
        viewport.stopFling();

        // 3. Mouse middle-button pan at fit zoom also obeys cardinal lock.
        viewport.fitPageToViewport(0);
        final startMouse = viewport.panOffset;
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 103,
            kind: PointerDeviceKind.mouse,
            buttons: kMiddleMouseButton,
            position: Offset(500, 400),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 103,
            kind: PointerDeviceKind.mouse,
            buttons: kMiddleMouseButton,
            position: Offset(560, 420),
          ),
        );
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 103,
            kind: PointerDeviceKind.mouse,
            position: Offset(560, 420),
          ),
        );
        expect(viewport.panOffset.dx, closeTo(startMouse.dx + 60.0, 1e-6));
        expect(viewport.panOffset.dy, closeTo(startMouse.dy, 1e-6));

        // 4. 2-finger pure pan at fit zoom obeys cardinal lock too.
        viewport.fitPageToViewport(0);
        final startTwoFinger = viewport.panOffset;
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 104,
            kind: PointerDeviceKind.touch,
            position: Offset(500, 400),
          ),
        );
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 105,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 400),
          ),
        );
        // Move both fingers equally by (+20, -60) -> distance invariant (scaleDelta == 1.0).
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 104,
            kind: PointerDeviceKind.touch,
            position: Offset(520, 340),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 105,
            kind: PointerDeviceKind.touch,
            position: Offset(620, 340),
          ),
        );
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 104,
            kind: PointerDeviceKind.touch,
            position: Offset(520, 340),
          ),
        );
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 105,
            kind: PointerDeviceKind.touch,
            position: Offset(620, 340),
          ),
        );
        expect(viewport.panOffset.dx, closeTo(startTwoFinger.dx, 1e-6));
        expect(viewport.panOffset.dy, lessThan(startTwoFinger.dy));
      },
    );

    test(
      'resumes free 360° pan when zoomed in past fitScale + 0.02 and releases lock mid-pinch',
      () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final viewport = ViewportController(
          currentPageIndexProvider: () => notebook.currentPageIndex,
        );
        addTearDown(viewport.dispose);
        viewport.updateViewportSize(const Size(1280, 800));
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        const toolState = EditorToolState(
          rejectTouchForDrawing: true,
          lockScrollAxisAtFitZoom: true,
        );

        final router = InputRouter(
          viewport: viewport,
          notebook: notebook,
          readToolState: () => toolState,
          readSelectedObjectId: () => null,
          onUnfocusText: () {},
        );
        addTearDown(router.dispose);

        // Zoom in well past fitScale + 0.02.
        viewport.zoomBy(1.5);
        expect(
          viewport.scale,
          greaterThan(
            viewport.currentFitScale + CardinalScrollAxisLocker.fitScaleEpsilon,
          ),
        );

        final startZoomed = viewport.panOffset;
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 201,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 400),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 201,
            kind: PointerDeviceKind.touch,
            position: Offset(660, 435),
          ),
        );
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 201,
            kind: PointerDeviceKind.touch,
            position: Offset(660, 435),
          ),
        );

        // Both X and Y moved freely!
        expect(viewport.panOffset.dx, closeTo(startZoomed.dx + 60.0, 1e-6));
        expect(viewport.panOffset.dy, closeTo(startZoomed.dy + 35.0, 1e-6));

        // Mid-gesture pinch zoom past fitScale + 0.02 releases active lock cleanly.
        viewport.fitPageToViewport(0);
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 202,
            kind: PointerDeviceKind.touch,
            position: Offset(500, 400),
          ),
        );
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 203,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 400),
          ),
        );
        // Spread fingers apart to zoom past fitScale + 0.02.
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 203,
            kind: PointerDeviceKind.touch,
            position: Offset(640, 410),
          ),
        );
        expect(
          viewport.scale,
          greaterThan(
            viewport.currentFitScale + CardinalScrollAxisLocker.fitScaleEpsilon,
          ),
        );
        expect(router.scrollAxisLocker.lockedAxis, isNull);
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 202,
            kind: PointerDeviceKind.touch,
            position: Offset(500, 400),
          ),
        );
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 203,
            kind: PointerDeviceKind.touch,
            position: Offset(640, 410),
          ),
        );
      },
    );

    test(
      'keeps free 360° pan at fit zoom when disabled (default) and always on infinite whiteboard',
      () {
        // 1. Disabled by default -> free 360° pan at fit zoom.
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final viewport = ViewportController(
          currentPageIndexProvider: () => notebook.currentPageIndex,
        );
        addTearDown(viewport.dispose);
        viewport.updateViewportSize(const Size(1280, 800));
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        const defaultTool = EditorToolState(rejectTouchForDrawing: true);
        expect(defaultTool.lockScrollAxisAtFitZoom, isFalse);

        final router = InputRouter(
          viewport: viewport,
          notebook: notebook,
          readToolState: () => defaultTool,
          readSelectedObjectId: () => null,
          onUnfocusText: () {},
        );
        addTearDown(router.dispose);

        final startDefault = viewport.panOffset;
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 301,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 400),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 301,
            kind: PointerDeviceKind.touch,
            position: Offset(650, 430),
          ),
        );
        router.handlePointerUp(
          const PointerUpEvent(
            pointer: 301,
            kind: PointerDeviceKind.touch,
            position: Offset(650, 430),
          ),
        );
        expect(viewport.panOffset.dx, closeTo(startDefault.dx + 50.0, 1e-6));
        expect(viewport.panOffset.dy, closeTo(startDefault.dy + 30.0, 1e-6));

        // 2. Infinite Whiteboard ALWAYS allows free 360° pan even when preference is ON.
        final wbNotebook = NotebookEditorController(
          notebookType: NotebookType.whiteboard,
        );
        addTearDown(wbNotebook.dispose);
        final wbViewport = ViewportController(
          isWhiteboard: true,
          currentPageIndexProvider: () => wbNotebook.currentPageIndex,
        );
        addTearDown(wbViewport.dispose);
        wbViewport.updateViewportSize(const Size(1280, 800));
        wbViewport.updateLayout(wbNotebook.pages, PageScrollDirection.vertical);
        wbViewport.fitPageToViewport(0);

        const lockedTool = EditorToolState(
          rejectTouchForDrawing: true,
          lockScrollAxisAtFitZoom: true,
        );

        final wbRouter = InputRouter(
          viewport: wbViewport,
          notebook: wbNotebook,
          readToolState: () => lockedTool,
          readSelectedObjectId: () => null,
          onUnfocusText: () {},
        );
        addTearDown(wbRouter.dispose);

        final startWb = wbViewport.panOffset;
        wbRouter.handlePointerDown(
          const PointerDownEvent(
            pointer: 302,
            kind: PointerDeviceKind.touch,
            position: Offset(600, 400),
          ),
        );
        wbRouter.handlePointerMove(
          const PointerMoveEvent(
            pointer: 302,
            kind: PointerDeviceKind.touch,
            position: Offset(670, 425),
          ),
        );
        wbRouter.handlePointerUp(
          const PointerUpEvent(
            pointer: 302,
            kind: PointerDeviceKind.touch,
            position: Offset(670, 425),
          ),
        );
        expect(wbViewport.panOffset.dx, closeTo(startWb.dx + 70.0, 1e-6));
        expect(wbViewport.panOffset.dy, closeTo(startWb.dy + 25.0, 1e-6));
      },
    );

    test(
      'TwoPageSpreadCamera + TwoPageSpreadInputRouter respects cardinal lock at fit zoom and frees 360° when zoomed in',
      () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.selectPage(0);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);
        final camera = TwoPageSpreadCamera(
          zoomNotifier: zoomNotifier,
          onScheduleZoomUpdate: () {},
        );
        addTearDown(camera.dispose);

        final leftPage = notebook.pages[0];
        final rightPage = notebook.pages[1];
        camera.viewportSize = const Size(1400, 900);
        camera.spreadSize = Size(
          leftPage.visualWidth +
              TwoPageSpreadCamera.spineWidth +
              rightPage.visualWidth,
          leftPage.visualHeight,
        );
        camera.leftSlot = PageSlot(
          index: 0,
          page: leftPage,
          rect: Rect.fromLTWH(0, 0, leftPage.visualWidth, leftPage.visualHeight),
        );
        camera.rightSlot = PageSlot(
          index: 1,
          page: rightPage,
          rect: Rect.fromLTWH(
            leftPage.visualWidth + TwoPageSpreadCamera.spineWidth,
            0,
            rightPage.visualWidth,
            rightPage.visualHeight,
          ),
        );
        camera.fitSpreadToViewport(ignoreLock: true);
        expect(camera.scale, closeTo(camera.currentFitScale, 1e-6));

        final stylusSideButton = StylusSideButtonController();
        addTearDown(stylusSideButton.dispose);
        const lockedTool = EditorToolState(
          rejectTouchForDrawing: true,
          lockScrollAxisAtFitZoom: true,
        );

        final spreadRouter = TwoPageSpreadInputRouter(
          camera: camera,
          readNotebook: () => notebook,
          readToolState: () => lockedTool,
          readSelectedObjectId: () => null,
          readStylusSideButtonController: () => stylusSideButton,
          onReturnToPreviousWritingTool: () {},
          onSelectObject: (_) {},
          readMultiFingerUndo: () => null,
          readMultiFingerRedo: () => null,
        );
        addTearDown(spreadRouter.dispose);

        // 1. At fit zoom: horizontal-dominant drag locks strictly to X.
        final startHoriz = camera.panOffset;
        spreadRouter.handlePointerDown(
          const PointerDownEvent(
            pointer: 401,
            kind: PointerDeviceKind.touch,
            position: Offset(700, 450),
          ),
        );
        spreadRouter.handlePointerMove(
          const PointerMoveEvent(
            pointer: 401,
            kind: PointerDeviceKind.touch,
            position: Offset(765, 470),
          ),
        );
        spreadRouter.handlePointerUp(
          const PointerUpEvent(
            pointer: 401,
            kind: PointerDeviceKind.touch,
            position: Offset(765, 470),
          ),
        );
        expect(camera.panOffset.dx, closeTo(startHoriz.dx + 65.0, 1e-6));
        expect(camera.panOffset.dy, closeTo(startHoriz.dy, 1e-6));

        // 2. At fit zoom: vertical-dominant drag locks strictly to Y.
        camera.fitSpreadToViewport(ignoreLock: true);
        final startVert = camera.panOffset;
        spreadRouter.handlePointerDown(
          const PointerDownEvent(
            pointer: 402,
            kind: PointerDeviceKind.touch,
            position: Offset(700, 450),
          ),
        );
        spreadRouter.handlePointerMove(
          const PointerMoveEvent(
            pointer: 402,
            kind: PointerDeviceKind.touch,
            position: Offset(718, 390),
          ),
        );
        spreadRouter.handlePointerUp(
          const PointerUpEvent(
            pointer: 402,
            kind: PointerDeviceKind.touch,
            position: Offset(718, 390),
          ),
        );
        expect(camera.panOffset.dx, closeTo(startVert.dx, 1e-6));
        expect(camera.panOffset.dy, closeTo(startVert.dy - 60.0, 1e-6));

        // 3. When zoomed in past fitScale + 0.02: free 360° pan resumes.
        camera.zoomBy(1.6);
        expect(
          camera.scale,
          greaterThan(
            camera.currentFitScale + CardinalScrollAxisLocker.fitScaleEpsilon,
          ),
        );
        final startZoomed = camera.panOffset;
        spreadRouter.handlePointerDown(
          const PointerDownEvent(
            pointer: 403,
            kind: PointerDeviceKind.touch,
            position: Offset(700, 450),
          ),
        );
        spreadRouter.handlePointerMove(
          const PointerMoveEvent(
            pointer: 403,
            kind: PointerDeviceKind.touch,
            position: Offset(755, 490),
          ),
        );
        spreadRouter.handlePointerUp(
          const PointerUpEvent(
            pointer: 403,
            kind: PointerDeviceKind.touch,
            position: Offset(755, 490),
          ),
        );
        expect(camera.panOffset.dx, closeTo(startZoomed.dx + 55.0, 1e-6));
        expect(camera.panOffset.dy, closeTo(startZoomed.dy + 40.0, 1e-6));
      },
    );

    test(
      'EditorPreferencesStore persists lockScrollAxisAtFitZoom and defaults legacy JSON to false',
      () async {
        // Pure JSON round-trip (true / false / legacy missing key).
        const enabledState = EditorToolState(lockScrollAxisAtFitZoom: true);
        final encodedTrue = EditorPreferencesStore.toJson(enabledState);
        expect(encodedTrue['lockScrollAxisAtFitZoom'], isTrue);
        final decodedTrue = EditorPreferencesStore.fromJson(encodedTrue);
        expect(decodedTrue.lockScrollAxisAtFitZoom, isTrue);

        const disabledState = EditorToolState(lockScrollAxisAtFitZoom: false);
        final encodedFalse = EditorPreferencesStore.toJson(disabledState);
        expect(encodedFalse['lockScrollAxisAtFitZoom'], isFalse);
        final decodedFalse = EditorPreferencesStore.fromJson(encodedFalse);
        expect(decodedFalse.lockScrollAxisAtFitZoom, isFalse);

        final legacyJson = Map<String, dynamic>.from(encodedTrue)
          ..remove('lockScrollAxisAtFitZoom');
        final decodedLegacy = EditorPreferencesStore.fromJson(legacyJson);
        expect(decodedLegacy.lockScrollAxisAtFitZoom, isFalse);

        // Value equality & hashCode distinguish lockScrollAxisAtFitZoom.
        expect(
          const EditorToolState(lockScrollAxisAtFitZoom: true),
          equals(const EditorToolState(lockScrollAxisAtFitZoom: true)),
        );
        expect(
          const EditorToolState(lockScrollAxisAtFitZoom: true),
          isNot(equals(const EditorToolState(lockScrollAxisAtFitZoom: false))),
        );

        // Disk persistence via EditorToolNotifier.setLockScrollAxisAtFitZoom.
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_scroll_lock_pref_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final container = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        addTearDown(container.dispose);

        final notifier = container.read(editorToolProvider.notifier);
        await notifier.ensureLoaded();
        expect(
          container.read(editorToolProvider).lockScrollAxisAtFitZoom,
          isFalse,
        );

        notifier.setLockScrollAxisAtFitZoom(true);
        expect(
          container.read(editorToolProvider).lockScrollAxisAtFitZoom,
          isTrue,
        );
        await notifier.flushSave();

        final reloaded = await EditorPreferencesStore(directories: dirs).load();
        expect(reloaded.lockScrollAxisAtFitZoom, isTrue);
      },
    );
  });
}
