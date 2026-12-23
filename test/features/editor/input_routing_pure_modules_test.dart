// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/domain/stylus_gesture_policy.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/canvas_hover_cursor_controller.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/page_object_routing_helper.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/palm_rejection_arbiter.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/viewport_navigation_handler.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('PalmRejectionArbiter — cooldown, stylus priority, multi-touch & reset', () {
    test('enforces post-stylus cooldown boundaries, monotonic timestamps & 0ms disable', () {
      final arbiter = PalmRejectionArbiter();
      expect(arbiter.isStylusDown, isFalse);
      expect(
        arbiter.shouldSuppressTouchDown(1000000, palmCooldownMs: 1100),
        isFalse,
      );

      arbiter.recordStylusActivity(2000000);
      // Non-monotonic older timestamp does not rewind cooldown anchor.
      arbiter.recordStylusActivity(1500000);
      expect(arbiter.cooldownTracker.lastStylusMicros, 2000000);

      // Inside 1100ms cooldown -> suppressed as palm regardless of rejectTouch.
      expect(
        arbiter.classifyTouchDown(
          nowMicros: 3099999,
          palmCooldownMs: 1100,
          rejectTouchForDrawing: false,
        ),
        TouchDownDecision.suppressAsPalm,
      );

      // Exact boundary (1100ms) -> allowed (routes to nav or draws).
      expect(
        arbiter.classifyTouchDown(
          nowMicros: 3100000,
          palmCooldownMs: 1100,
          rejectTouchForDrawing: true,
        ),
        TouchDownDecision.routeToNavigation,
      );
      expect(
        arbiter.classifyTouchDown(
          nowMicros: 3100000,
          palmCooldownMs: 1100,
          rejectTouchForDrawing: false,
        ),
        TouchDownDecision.allowDrawing,
      );

      // Cooldown disabled (0ms) -> never suppresses when stylus is not down.
      expect(
        arbiter.classifyTouchDown(
          nowMicros: 2000010,
          palmCooldownMs: 0,
          rejectTouchForDrawing: false,
        ),
        TouchDownDecision.allowDrawing,
      );
    });

    test('prioritizes active stylus lock over touch down, navigation, spawn & fling', () {
      final arbiter = PalmRejectionArbiter();
      arbiter.engageStylusLock();

      expect(arbiter.isStylusDown, isTrue);
      expect(arbiter.shouldSuppressTouchNavigation, isTrue);
      expect(
        arbiter.classifyTouchDown(
          nowMicros: 5000000,
          palmCooldownMs: 0,
          rejectTouchForDrawing: false,
        ),
        TouchDownDecision.suppressAsPalm,
      );
      expect(arbiter.shouldCancelPendingSpawnOnTouch(1), isTrue);
      expect(
        arbiter.canStartTouchFling(wasTouchPan: true, remainingTouchCount: 0),
        isFalse,
      );

      // Preempts stale pointer IDs only when a different pointer arrives.
      expect(
        arbiter.shouldPreemptActivePointer(
          activePointerId: 7,
          incomingStylusPointerId: 8,
        ),
        isTrue,
      );
      expect(
        arbiter.shouldPreemptActivePointer(
          activePointerId: 7,
          incomingStylusPointerId: 7,
        ),
        isFalse,
      );
      expect(
        arbiter.shouldPreemptActivePointer(
          activePointerId: null,
          incomingStylusPointerId: 8,
        ),
        isFalse,
      );

      // Releasing stylus lock re-enables touch fling & navigation.
      arbiter.releaseStylusLock();
      expect(arbiter.isStylusDown, isFalse);
      expect(arbiter.shouldSuppressTouchNavigation, isFalse);
      expect(
        arbiter.canStartTouchFling(wasTouchPan: true, remainingTouchCount: 0),
        isTrue,
      );
      expect(
        arbiter.canStartTouchFling(wasTouchPan: true, remainingTouchCount: 1),
        isFalse,
      );
    });

    test('flags multi-touch preemption and distinguishes resetCooldown vs full reset', () {
      final arbiter = PalmRejectionArbiter();
      expect(arbiter.shouldCancelDrawingForMultiTouch(0), isFalse);
      expect(arbiter.shouldCancelDrawingForMultiTouch(1), isFalse);
      expect(arbiter.shouldCancelDrawingForMultiTouch(2), isTrue);
      expect(arbiter.shouldCancelDrawingForMultiTouch(3), isTrue);

      expect(arbiter.shouldCancelPendingSpawnOnTouch(1), isFalse);
      expect(arbiter.shouldCancelPendingSpawnOnTouch(2), isTrue);

      arbiter.recordStylusActivity(1000000);
      arbiter.engageStylusLock();

      // resetCooldown clears timestamp while preserving active stylus lock.
      arbiter.resetCooldown();
      expect(arbiter.cooldownTracker.lastStylusMicros, isNull);
      expect(arbiter.isStylusDown, isTrue);

      // Full reset clears both active stylus lock and cooldown timestamp.
      arbiter.recordStylusActivity(2000000);
      arbiter.reset();
      expect(arbiter.isStylusDown, isFalse);
      expect(arbiter.cooldownTracker.lastStylusMicros, isNull);
      expect(
        arbiter.shouldSuppressTouchDown(2000010, palmCooldownMs: 1100),
        isFalse,
      );
    });

    test('classifies stylus device kinds, hardware pressure & normalizes pressure bounds', () {
      expect(
        PalmRejectionArbiter.isStylusKind(PointerDeviceKind.stylus),
        isTrue,
      );
      expect(
        PalmRejectionArbiter.isStylusKind(PointerDeviceKind.invertedStylus),
        isTrue,
      );
      expect(
        PalmRejectionArbiter.isStylusKind(PointerDeviceKind.touch),
        isFalse,
      );
      expect(
        PalmRejectionArbiter.isStylusKind(PointerDeviceKind.mouse),
        isFalse,
      );

      const stylusEvent = PointerDownEvent(
        pointer: 1,
        kind: PointerDeviceKind.stylus,
        pressure: 512,
        pressureMin: 0,
        pressureMax: 1024,
      );
      expect(PalmRejectionArbiter.hasHardwarePressure(stylusEvent), isTrue);
      expect(
        PalmRejectionArbiter.normalizePressure(stylusEvent),
        closeTo(0.5, 1e-9),
      );

      const ultraLightStylus = PointerDownEvent(
        pointer: 2,
        kind: PointerDeviceKind.stylus,
        pressure: 1,
        pressureMin: 0,
        pressureMax: 4096,
      );
      expect(
        PalmRejectionArbiter.normalizePressure(ultraLightStylus),
        closeTo(0.05, 1e-9),
      );

      const saturatedStylus = PointerDownEvent(
        pointer: 3,
        kind: PointerDeviceKind.invertedStylus,
        pressure: 2048,
        pressureMin: 0,
        pressureMax: 1024,
      );
      expect(PalmRejectionArbiter.hasHardwarePressure(saturatedStylus), isTrue);
      expect(
        PalmRejectionArbiter.normalizePressure(saturatedStylus),
        closeTo(1.0, 1e-9),
      );

      const mouseEvent = PointerDownEvent(
        pointer: 4,
        kind: PointerDeviceKind.mouse,
        pressure: 1.0,
        pressureMin: 0.0,
        pressureMax: 1.0,
      );
      expect(PalmRejectionArbiter.hasHardwarePressure(mouseEvent), isFalse);

      const zeroPressureEvent = PointerDownEvent(
        pointer: 5,
        kind: PointerDeviceKind.stylus,
        pressure: 0.0,
        pressureMin: 0.0,
        pressureMax: 1.0,
      );
      expect(
        PalmRejectionArbiter.normalizePressure(zeroPressureEvent),
        closeTo(0.5, 1e-9),
      );
    });
  });

  group('TouchVelocityTracker & CanvasNavigationGestureHandler', () {
    test('TouchVelocityTracker computes swipe velocity and suppresses pauses or tiny dt', () {
      final tracker = TouchVelocityTracker();
      expect(tracker.getPixelsPerSecond(), Offset.zero);

      tracker.addPosition(const Duration(milliseconds: 0), Offset.zero);
      expect(tracker.getPixelsPerSecond(), Offset.zero);

      // dt < 4ms -> zero velocity.
      tracker.addPosition(
        const Duration(milliseconds: 2),
        const Offset(0, -10),
      );
      expect(tracker.getPixelsPerSecond(), Offset.zero);

      // Steady upward swipe: -200px in 100ms => -2000 px/s.
      final swipe = TouchVelocityTracker()
        ..addPosition(const Duration(milliseconds: 0), const Offset(0, 400))
        ..addPosition(const Duration(milliseconds: 50), const Offset(0, 300))
        ..addPosition(const Duration(milliseconds: 100), const Offset(0, 200));
      final vel = swipe.getPixelsPerSecond();
      expect(vel.dx, closeTo(0.0, 1e-6));
      expect(vel.dy, closeTo(-2000.0, 1e-6));

      // Finger paused for > 60ms before lift -> zero velocity.
      swipe.addPosition(
        const Duration(milliseconds: 180),
        const Offset(0, 200),
      );
      expect(swipe.getPixelsPerSecond(), Offset.zero);
    });

    test('CanvasNavigationGestureHandler tracks mouse pan, 2-finger pinch & wheel signals', () {
      var mouseBegins = 0;
      var mouseEnds = 0;
      var touchBegins = 0;
      var touchEnds = 0;
      final nav = CanvasNavigationGestureHandler(
        trackFlingVelocity: true,
        onBeginMouseInteraction: () => mouseBegins++,
        onEndMouseInteraction: () => mouseEnds++,
        onBeginTouchInteraction: () => touchBegins++,
        onEndTouchInteraction: () => touchEnds++,
      );
      addTearDown(nav.dispose);

      // Mouse pan lifecycle.
      nav.beginMousePan(1, const Offset(100, 100));
      expect(nav.isMousePanning.value, isTrue);
      expect(mouseBegins, 1);

      Offset panned = Offset.zero;
      final consumed = nav.handleMousePanMove(
        const PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.mouse,
          position: Offset(130, 120),
        ),
        lockScrollAxisAtFitZoom: false,
        isWhiteboard: false,
        currentScale: 1.0,
        fitScale: 1.0,
        onPanBy: (d) => panned += d,
      );
      expect(consumed, isTrue);
      expect(panned, const Offset(30, 20));
      expect(nav.endMousePanIfMatching(1), isTrue);
      expect(nav.isMousePanning.value, isFalse);
      expect(mouseEnds, 1);

      // 2-finger pinch zoom math.
      nav.registerTouchPointer(
        10,
        const Offset(200, 200),
        timeStamp: const Duration(milliseconds: 0),
        beginInteraction: true,
      );
      nav.registerTouchPointer(
        11,
        const Offset(300, 200),
        timeStamp: const Duration(milliseconds: 10),
      );
      expect(touchBegins, 1);

      double? observedScaleDelta;
      nav.handleTouchNavigationMove(
        const PointerMoveEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(315, 200),
          timeStamp: Duration(milliseconds: 26),
        ),
        lockScrollAxisAtFitZoom: false,
        isWhiteboard: false,
        currentScale: 1.0,
        fitScale: 1.0,
        minScale: 0.25,
        maxScale: 5.0,
        isZoomLocked: false,
        onPanBy: (_) {},
        onPinchZoom:
            ({required prevCenter, required nextCenter, required scaleDelta}) {
              observedScaleDelta = scaleDelta;
            },
      );
      expect(observedScaleDelta, closeTo(1.15, 1e-6));

      nav.clearTouchPointers();
      expect(nav.hasTouchPointers, isFalse);
      expect(touchEnds, 1);

      // PointerSignalEvent: Ctrl+Wheel zooms unless zoom-locked.
      double? zoomFactor;
      Offset? scrolled;
      nav.handlePointerSignal(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(0, -100),
        ),
        isCtrlPressed: true,
        isShiftPressed: false,
        isZoomLocked: false,
        onZoomAround: (_, factor) => zoomFactor = factor,
        onScroll: (delta, _) => scrolled = delta,
      );
      expect(zoomFactor, greaterThan(1.0));
      expect(scrolled, isNull);

      zoomFactor = null;
      nav.handlePointerSignal(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(0, -100),
        ),
        isCtrlPressed: true,
        isShiftPressed: true,
        isZoomLocked: true,
        onZoomAround: (_, factor) => zoomFactor = factor,
        onScroll: (delta, _) => scrolled = delta,
      );
      expect(zoomFactor, isNull);
      expect(scrolled, const Offset(0, -100));
    });
  });

  group('DeferredTapSpawnController & CanvasHoverCursorController', () {
    test('DeferredTapSpawnController distinguishes clean tap from drag & multi-touch', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final page = notebook.currentPage;
      final slot = PageSlot(
        index: 0,
        page: page,
        rect: Rect.fromLTWH(0, 0, page.width, page.height),
      );

      expect(
        DeferredTapSpawnController.isTapSpawnMode(EditorActiveMode.textBox),
        isTrue,
      );
      expect(
        DeferredTapSpawnController.isTapSpawnMode(EditorActiveMode.stickyNote),
        isTrue,
      );
      expect(
        DeferredTapSpawnController.isTapSpawnMode(EditorActiveMode.studyTape),
        isTrue,
      );
      expect(
        DeferredTapSpawnController.isTapSpawnMode(EditorActiveMode.fountainPen),
        isFalse,
      );

      final controller = DeferredTapSpawnController();
      controller.begin(
        pointerId: 1,
        startLocalPos: const Offset(100, 100),
        slot: slot,
        pagePos: const Vec2(100, 100),
      );
      expect(controller.hasPendingSpawn, isTrue);

      // Small touch move stays within slop.
      expect(
        controller.handleMove(
          pointerId: 1,
          localPosition: const Offset(104, 103),
          isTouch: true,
          activeTouchCount: 1,
        ),
        PendingSpawnMoveOutcome.holdWithinSlop,
      );

      // Clean PointerUp yields target.
      final cleanUp = controller.consumeOnUp(
        pointerId: 1,
        localPosition: const Offset(105, 104),
        hasRemainingTouchPointers: false,
      );
      expect(cleanUp.matched, isTrue);
      expect(cleanUp.target, isNotNull);
      expect(controller.hasPendingSpawn, isFalse);

      // Dragging past slop cancels spawn.
      controller.begin(
        pointerId: 2,
        startLocalPos: const Offset(100, 100),
        slot: slot,
        pagePos: const Vec2(100, 100),
      );
      expect(
        controller.handleMove(
          pointerId: 2,
          localPosition: const Offset(115, 100),
          isTouch: true,
          activeTouchCount: 1,
        ),
        PendingSpawnMoveOutcome.canceled,
      );
      expect(controller.hasPendingSpawn, isFalse);

      // Multi-touch cancels spawn immediately.
      controller.begin(
        pointerId: 3,
        startLocalPos: const Offset(100, 100),
        slot: slot,
        pagePos: const Vec2(100, 100),
      );
      expect(
        controller.handleMove(
          pointerId: 3,
          localPosition: const Offset(101, 101),
          isTouch: true,
          activeTouchCount: 2,
        ),
        PendingSpawnMoveOutcome.canceled,
      );
      expect(controller.hasPendingSpawn, isFalse);
    });

    test('CanvasHoverCursorController updates and clears eraser and polyline hovers across pages', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      notebook.addBlankPage();
      final p0 = notebook.pages[0];
      final p1 = notebook.pages[1];
      final s0 = PageSlot(
        index: 0,
        page: p0,
        rect: Rect.fromLTWH(0, 0, p0.width, p0.height),
      );
      final s1 = PageSlot(
        index: 1,
        page: p1,
        rect: Rect.fromLTWH(p0.width + 20, 0, p1.width, p1.height),
      );
      PageSlot? findSlot(Offset pos, {required double edgeSlop}) {
        if (s0.rect.inflate(edgeSlop).contains(pos)) return s0;
        if (s1.rect.inflate(edgeSlop).contains(pos)) return s1;
        return null;
      }

      final hover = CanvasHoverCursorController();
      const eraserTool = EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserRadius: 18.0,
      );

      // Hover on page 0 activates eraser hover on page 0.
      hover.updateHover(
        event: const PointerHoverEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: Offset(100, 100),
        ),
        effectiveToolState: eraserTool,
        hasPages: true,
        isMousePanning: false,
        viewportToSurface: (p) => p,
        findSlot: findSlot,
        eraserEdgeSlop: (_) => 14.0,
      );
      expect(p0.canvasController.eraserCursor, const Vec2(100, 100));

      // Moving to page 1 clears page 0 hover and activates page 1 hover.
      hover.updateHover(
        event: PointerHoverEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: Offset(p0.width + 60, 120),
        ),
        effectiveToolState: eraserTool,
        hasPages: true,
        isMousePanning: false,
        viewportToSurface: (p) => p,
        findSlot: findSlot,
        eraserEdgeSlop: (_) => 14.0,
      );
      expect(p0.canvasController.eraserCursor, isNull);
      expect(p1.canvasController.eraserCursor, const Vec2(40, 120));

      // Switching to polyline mode clears eraser hover and updates polyline hover.
      const polylineTool = EditorToolState(
        activeMode: EditorActiveMode.shape,
        selectedShapeKind: PresetShapeKind.polyline,
      );
      p0.canvasController.polylineDraft.addVertex(
        const Vec2(40, 40),
        polylineTool,
      );
      hover.updateHover(
        event: const PointerHoverEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: Offset(80, 90),
        ),
        effectiveToolState: polylineTool,
        hasPages: true,
        isMousePanning: false,
        viewportToSurface: (p) => p,
        findSlot: findSlot,
        eraserEdgeSlop: (_) => 14.0,
      );
      expect(p1.canvasController.eraserCursor, isNull);
      expect(p0.canvasController.polylineDraft.hoverPoint, const Vec2(80, 90));

      // clear() removes all active hover previews.
      hover.clear();
      expect(p0.canvasController.polylineDraft.hoverPoint, isNull);
    });
  });

  group('TwoPageSpreadInputRouter shared palm-rejection parity', () {
    test('suppresses touch during post-stylus cooldown and accepts touch navigation after cooldown expires', () {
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

      final left = notebook.pages[0];
      final right = notebook.pages[1];
      camera.viewportSize = const Size(1400, 900);
      camera.spreadSize = Size(
        left.visualWidth + TwoPageSpreadCamera.spineWidth + right.visualWidth,
        left.visualHeight,
      );
      camera.leftSlot = PageSlot(
        index: 0,
        page: left,
        rect: Rect.fromLTWH(0, 0, left.visualWidth, left.visualHeight),
      );
      camera.rightSlot = PageSlot(
        index: 1,
        page: right,
        rect: Rect.fromLTWH(
          left.visualWidth + TwoPageSpreadCamera.spineWidth,
          0,
          right.visualWidth,
          right.visualHeight,
        ),
      );
      camera.fitSpreadToViewport(ignoreLock: true);

      final sideButtons = StylusSideButtonController();
      addTearDown(sideButtons.dispose);
      const toolState = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        rejectTouchForDrawing: true,
        palmCooldownMs: kDefaultPalmCooldownMs,
        holdToShapeEnabled: false,
        scribbleToEraseEnabled: false,
      );

      final router = TwoPageSpreadInputRouter(
        camera: camera,
        readNotebook: () => notebook,
        readToolState: () => toolState,
        readSelectedObjectId: () => null,
        readStylusSideButtonController: () => sideButtons,
        onReturnToPreviousWritingTool: () {},
        onSelectObject: (_) {},
        readMultiFingerUndo: () => null,
        readMultiFingerRedo: () => null,
      );
      addTearDown(router.dispose);

      // 1. Stylus hover at t = 1000ms refreshes shared palm cooldown.
      router.handlePointerHover(
        const PointerHoverEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: Offset(400, 400),
          timeStamp: Duration(milliseconds: 1000),
        ),
      );

      // 2. Touch pan at t = 1500ms (within 1100ms cooldown) -> suppressed.
      final panBeforeSuppressed = camera.panOffset;
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: Offset(500, 400),
          timeStamp: Duration(milliseconds: 1500),
        ),
      );
      router.handlePointerMove(
        const PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: Offset(580, 400),
          timeStamp: Duration(milliseconds: 1520),
        ),
      );
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: Offset(580, 400),
          timeStamp: Duration(milliseconds: 1540),
        ),
      );
      expect(camera.panOffset, panBeforeSuppressed);
      expect(
        left.canvasController.diagnostics.value.rejectedTouchEvents,
        greaterThanOrEqualTo(1),
      );

      // 3. Touch pan at t = 2200ms (>= 1100ms after stylus) -> pans normally.
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: Offset(500, 400),
          timeStamp: Duration(milliseconds: 2200),
        ),
      );
      router.handlePointerMove(
        const PointerMoveEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: Offset(580, 400),
          timeStamp: Duration(milliseconds: 2220),
        ),
      );
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: Offset(580, 400),
          timeStamp: Duration(milliseconds: 2240),
        ),
      );
      expect(camera.panOffset.dx, closeTo(panBeforeSuppressed.dx + 80, 1e-6));
    });
  });
}
