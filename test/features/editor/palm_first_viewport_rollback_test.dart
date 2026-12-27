// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/palm_first_viewport_rollback_controller.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Matrix4 _cameraMatrix(double tx, double ty, [double scale = 1.0]) =>
    Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);

void _expectMatrixClose(Matrix4 actual, Matrix4 expected, {double eps = 1e-6}) {
  for (var i = 0; i < 16; i++) {
    expect(actual.storage[i], closeTo(expected.storage[i], eps));
  }
}

final class _SinglePageHarness {
  _SinglePageHarness({
    bool isWhiteboard = false,
    EditorToolState initialToolState = const EditorToolState(
      activeMode: EditorActiveMode.ballpoint,
      rejectTouchForDrawing: true,
      readOnlyMode: false,
      holdToShapeEnabled: false,
      scribbleToEraseEnabled: false,
    ),
    int extraPages = 1,
    VoidCallback? onMultiFingerUndo,
  }) : toolState = initialToolState {
    notebook = NotebookEditorController(
      notebookType: isWhiteboard
          ? NotebookType.whiteboard
          : NotebookType.notebook,
    );
    if (!isWhiteboard) {
      for (var i = 0; i < extraPages; i++) {
        notebook.addBlankPage();
      }
    }
    notebook.selectPage(0);

    viewport = ViewportController(
      isWhiteboard: isWhiteboard,
      currentPageIndexProvider: () => notebook.currentPageIndex,
      onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
    );
    viewport.updateViewportSize(const Size(1280, 900));
    viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
    if (isWhiteboard) {
      viewport.fitToContent(null, animate: false);
    } else {
      viewport.fitPageToViewport(0, ignoreLock: true);
    }

    router = InputRouter(
      viewport: viewport,
      notebook: notebook,
      readToolState: () => toolState,
      readSelectedObjectId: () => null,
      onUnfocusText: () {},
      isSpacePressed: () => false,
      isCtrlPressed: () => false,
      isShiftPressed: () => false,
      nowMicros: () => clockMicros,
      onMultiFingerUndo: onMultiFingerUndo,
    );
  }

  late final NotebookEditorController notebook;
  late final ViewportController viewport;
  late final InputRouter router;
  EditorToolState toolState;
  int clockMicros = 1000000;

  void advanceMs(int ms) => clockMicros += ms * 1000;

  void dispose() {
    router.dispose();
    viewport.dispose();
    notebook.dispose();
  }
}

final class _SpreadHarness {
  _SpreadHarness({
    EditorToolState initialToolState = const EditorToolState(
      activeMode: EditorActiveMode.ballpoint,
      rejectTouchForDrawing: true,
      readOnlyMode: false,
      holdToShapeEnabled: false,
      scribbleToEraseEnabled: false,
    ),
  }) : toolState = initialToolState {
    notebook = NotebookEditorController();
    notebook.addBlankPage();
    notebook.selectPage(0);

    zoomNotifier = ValueNotifier<double>(1.0);
    sideButtons = StylusSideButtonController();
    camera = TwoPageSpreadCamera(
      zoomNotifier: zoomNotifier,
      onScheduleZoomUpdate: () {},
    );
    final leftPage = notebook.pages[0];
    final rightPage = notebook.pages[1];
    final spreadW =
        leftPage.visualWidth +
        TwoPageSpreadCamera.spineWidth +
        rightPage.visualWidth;
    final spreadH = leftPage.visualHeight;
    camera
      ..viewportSize = const Size(1280, 900)
      ..spreadSize = Size(spreadW, spreadH)
      ..leftSlot = PageSlot(
        index: 0,
        page: leftPage,
        rect: Rect.fromLTWH(0, 0, leftPage.visualWidth, leftPage.visualHeight),
      )
      ..rightSlot = PageSlot(
        index: 1,
        page: rightPage,
        rect: Rect.fromLTWH(
          leftPage.visualWidth + TwoPageSpreadCamera.spineWidth,
          0,
          rightPage.visualWidth,
          rightPage.visualHeight,
        ),
      )
      ..applyInitialFit();

    router = TwoPageSpreadInputRouter(
      camera: camera,
      readNotebook: () => notebook,
      readToolState: () => toolState,
      readSelectedObjectId: () => null,
      readStylusSideButtonController: () => sideButtons,
      onReturnToPreviousWritingTool: () {},
      onSelectObject: (_) {},
      readMultiFingerUndo: () => null,
      readMultiFingerRedo: () => null,
      nowMicros: () => clockMicros,
    );
  }

  late final NotebookEditorController notebook;
  late final ValueNotifier<double> zoomNotifier;
  late final StylusSideButtonController sideButtons;
  late final TwoPageSpreadCamera camera;
  late final TwoPageSpreadInputRouter router;
  EditorToolState toolState;
  int clockMicros = 2000000;

  void advanceMs(int ms) => clockMicros += ms * 1000;

  void dispose() {
    router.dispose();
    camera.dispose();
    sideButtons.dispose();
    zoomNotifier.dispose();
    notebook.dispose();
  }
}

void main() {
  group('PalmFirstViewportRollbackController — deterministic unit tests', () {
    test('rolls back on stylus hover within 250 ms with displacement < 85 px and is one-shot', () {
      var nowMicros = 1000000;
      final controller = PalmFirstViewportRollbackController(
        nowMicros: () => nowMicros,
      );

      final initialMatrix = _cameraMatrix(120.0, 80.0, 1.25);
      expect(
        controller.onSingleTouchStart(
          pointerId: 10,
          startPosition: const Offset(300, 400),
          currentMatrix: initialMatrix,
          palmRejectEnabled: true,
          readOnlyMode: false,
        ),
        isTrue,
      );
      expect(controller.hasActiveSnapshot, isTrue);

      // Mutating caller matrix must not corrupt stored immutable snapshot.
      initialMatrix.translateByDouble(999.0, 999.0, 0, 1);

      nowMicros += 60000; // +60 ms
      final movedMatrix = _cameraMatrix(160.0, 80.0, 1.25); // 40 px pan
      controller.onSingleTouchMove(
        pointerId: 10,
        currentPosition: const Offset(340, 400),
        currentMatrix: movedMatrix,
      );
      expect(controller.hasActiveSnapshot, isTrue);
      expect(controller.activeSnapshot!.maxDisplacementPx, closeTo(40.0, 1e-6));

      // Stylus hover at exact 250 ms boundary rolls back cleanly.
      nowMicros += 190000; // total = 250 ms
      final decision = controller.consumeRollbackOnStylus(
        kind: PointerDeviceKind.stylus,
        currentMatrix: movedMatrix,
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      expect(decision, isNotNull);
      expect(decision!.abortedTouchPointerId, 10);
      expect(decision.elapsedMicros, 250000);
      expect(decision.displacementPx, closeTo(40.0, 1e-6));
      expect(decision.wasTouchActive, isTrue);
      _expectMatrixClose(
        decision.snapshotMatrix,
        _cameraMatrix(120.0, 80.0, 1.25),
      );

      // Strictly one-shot: snapshot consumed and subsequent stylus arrival is a no-op.
      expect(controller.hasActiveSnapshot, isFalse);
      expect(
        controller.consumeRollbackOnStylus(
          kind: PointerDeviceKind.stylus,
          currentMatrix: movedMatrix,
          palmRejectEnabled: true,
          readOnlyMode: false,
        ),
        isNull,
      );
    });

    test('rolls back on stylus down including post-PointerUp fling drift < 85 px and rejects >= 85 px fling drift', () {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final controller = PalmFirstViewportRollbackController(now: () => now);

      // Case A: 30 px touch pan + 25 px post-lift fling = 55 px (< 85 px) -> rolls back.
      final snapA = _cameraMatrix(50.0, 200.0, 1.0);
      controller.onSingleTouchStart(
        pointerId: 1,
        startPosition: const Offset(400, 400),
        currentMatrix: snapA,
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      now = now.add(const Duration(milliseconds: 40));
      final afterPanA = _cameraMatrix(50.0, 170.0, 1.0); // 30 px
      controller.onSingleTouchMove(
        pointerId: 1,
        currentPosition: const Offset(400, 370),
        currentMatrix: afterPanA,
      );
      now = now.add(const Duration(milliseconds: 10));
      controller.onSingleTouchEnd(pointerId: 1, currentMatrix: afterPanA);
      expect(controller.hasActiveSnapshot, isTrue);

      now = now.add(const Duration(milliseconds: 100)); // total = 150 ms
      final afterFlingA = _cameraMatrix(50.0, 145.0, 1.0); // 55 px total
      final decisionA = controller.consumeRollbackOnStylus(
        kind: PointerDeviceKind.invertedStylus,
        currentMatrix: afterFlingA,
        palmRejectEnabled: true,
        readOnlyMode: false,
        isFlinging: true,
      );
      expect(decisionA, isNotNull);
      expect(decisionA!.displacementPx, closeTo(55.0, 1e-6));
      expect(decisionA.wasTouchActive, isFalse);
      _expectMatrixClose(decisionA.snapshotMatrix, snapA);

      // Case B: 30 px touch pan + 60 px post-lift fling = 90 px (>= 85 px) -> NO rollback.
      final snapB = _cameraMatrix(50.0, 200.0, 1.0);
      controller.onSingleTouchStart(
        pointerId: 2,
        startPosition: const Offset(400, 400),
        currentMatrix: snapB,
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      now = now.add(const Duration(milliseconds: 40));
      final afterPanB = _cameraMatrix(50.0, 170.0, 1.0);
      controller.onSingleTouchMove(
        pointerId: 2,
        currentPosition: const Offset(400, 370),
        currentMatrix: afterPanB,
      );
      controller.onSingleTouchEnd(pointerId: 2, currentMatrix: afterPanB);
      now = now.add(const Duration(milliseconds: 80)); // total = 120 ms
      final afterFlingB = _cameraMatrix(50.0, 110.0, 1.0); // 90 px total
      expect(
        controller.consumeRollbackOnStylus(
          kind: PointerDeviceKind.stylus,
          currentMatrix: afterFlingB,
          palmRejectEnabled: true,
          readOnlyMode: false,
          isFlinging: true,
        ),
        isNull,
      );
      expect(controller.hasActiveSnapshot, isFalse);
    });

    test('invalidates when displacement reaches 85.0 px or 120 px', () {
      var nowMicros = 500000;
      final controller = PalmFirstViewportRollbackController(
        nowMicros: () => nowMicros,
      );

      // Exact 85.0 px boundary -> invalidated immediately.
      controller.onSingleTouchStart(
        pointerId: 1,
        startPosition: const Offset(100, 100),
        currentMatrix: _cameraMatrix(0, 0),
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      nowMicros += 50000;
      controller.onSingleTouchMove(
        pointerId: 1,
        currentPosition: const Offset(185.0, 100),
        currentMatrix: _cameraMatrix(85.0, 0),
      );
      expect(controller.hasActiveSnapshot, isFalse);
      expect(
        controller.consumeRollbackOnStylus(
          kind: PointerDeviceKind.stylus,
          currentMatrix: _cameraMatrix(85.0, 0),
          palmRejectEnabled: true,
          readOnlyMode: false,
        ),
        isNull,
      );

      // Intentional 120 px pan -> invalidated.
      controller.onSingleTouchStart(
        pointerId: 2,
        startPosition: const Offset(100, 100),
        currentMatrix: _cameraMatrix(0, 0),
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      nowMicros += 50000;
      controller.onSingleTouchMove(
        pointerId: 2,
        currentPosition: const Offset(100, 220),
        currentMatrix: _cameraMatrix(0, 120),
      );
      expect(controller.hasActiveSnapshot, isFalse);
    });

    test('expires when stylus arrives after > 250 ms (251 ms)', () {
      var nowMicros = 1000000;
      final controller = PalmFirstViewportRollbackController(
        nowMicros: () => nowMicros,
      );

      controller.onSingleTouchStart(
        pointerId: 1,
        startPosition: const Offset(200, 200),
        currentMatrix: _cameraMatrix(10, 20),
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      nowMicros += 50000;
      final shifted = _cameraMatrix(40, 20);
      controller.onSingleTouchMove(
        pointerId: 1,
        currentPosition: const Offset(230, 200),
        currentMatrix: shifted,
      );

      nowMicros += 201000; // total = 251 ms
      expect(
        controller.consumeRollbackOnStylus(
          kind: PointerDeviceKind.stylus,
          currentMatrix: shifted,
          palmRejectEnabled: true,
          readOnlyMode: false,
        ),
        isNull,
      );
      expect(controller.hasActiveSnapshot, isFalse);
    });

    test('invalidates immediately when a 2nd finger joins (pinch-zoom or 2-finger tap)', () {
      var nowMicros = 1000000;
      final controller = PalmFirstViewportRollbackController(
        nowMicros: () => nowMicros,
      );

      controller.onSingleTouchStart(
        pointerId: 1,
        startPosition: const Offset(200, 200),
        currentMatrix: _cameraMatrix(10, 20),
        palmRejectEnabled: true,
        readOnlyMode: false,
      );
      expect(controller.hasActiveSnapshot, isTrue);

      nowMicros += 20000;
      controller.onMultiTouchDetected();
      expect(controller.hasActiveSnapshot, isFalse);

      nowMicros += 30000;
      expect(
        controller.consumeRollbackOnStylus(
          kind: PointerDeviceKind.stylus,
          currentMatrix: _cameraMatrix(25, 20),
          palmRejectEnabled: true,
          readOnlyMode: false,
        ),
        isNull,
      );
    });

    test('stays completely disabled when palmRejectEnabled == false or readOnlyMode == true', () {
      var nowMicros = 1000000;
      final controller = PalmFirstViewportRollbackController(
        nowMicros: () => nowMicros,
      );

      // palmRejectEnabled == false -> no snapshot.
      expect(
        controller.onSingleTouchStart(
          pointerId: 1,
          startPosition: const Offset(200, 200),
          currentMatrix: _cameraMatrix(0, 0),
          palmRejectEnabled: false,
          readOnlyMode: false,
        ),
        isFalse,
      );
      expect(controller.hasActiveSnapshot, isFalse);

      // readOnlyMode == true -> no snapshot.
      expect(
        controller.onSingleTouchStart(
          pointerId: 2,
          startPosition: const Offset(200, 200),
          currentMatrix: _cameraMatrix(0, 0),
          palmRejectEnabled: true,
          readOnlyMode: true,
        ),
        isFalse,
      );
      expect(controller.hasActiveSnapshot, isFalse);

      // Snapshot armed while enabled, then readOnlyMode toggled ON before stylus -> no rollback.
      expect(
        controller.onSingleTouchStart(
          pointerId: 3,
          startPosition: const Offset(200, 200),
          currentMatrix: _cameraMatrix(0, 0),
          palmRejectEnabled: true,
          readOnlyMode: false,
        ),
        isTrue,
      );
      nowMicros += 40000;
      final shifted = _cameraMatrix(25, 0);
      controller.onSingleTouchMove(
        pointerId: 3,
        currentPosition: const Offset(225, 200),
        currentMatrix: shifted,
      );
      nowMicros += 40000;
      expect(
        controller.consumeRollbackOnStylus(
          kind: PointerDeviceKind.stylus,
          currentMatrix: shifted,
          palmRejectEnabled: true,
          readOnlyMode: true,
        ),
        isNull,
      );
      expect(controller.hasActiveSnapshot, isFalse);
    });
  });

  group('ViewportController + InputRouter integration (single-page & whiteboard)', () {
    test('touch down -> move (35 px) -> stylus hover at 100 ms restores exact matrix and ignores residual palm move/up', () {
      for (final isWhiteboard in const <bool>[false, true]) {
        final harness = _SinglePageHarness(isWhiteboard: isWhiteboard);
        addTearDown(harness.dispose);

        final snapshotMatrix = Matrix4.copy(harness.viewport.transformMatrix);
        const startPos = Offset(480, 420);

        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: startPos,
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        harness.advanceMs(50);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: startPos + const Offset(35, 0),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(
          (harness.viewport.panOffset.dx - snapshotMatrix.storage[12]).abs(),
          closeTo(35.0, 1e-6),
        );

        // Stylus hover at 100 ms triggers rollback & aborts touch pan.
        harness.advanceMs(50);
        harness.router.handlePointerHover(
          PointerHoverEvent(
            pointer: 2,
            kind: PointerDeviceKind.stylus,
            position: const Offset(600, 420),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        _expectMatrixClose(harness.viewport.transformMatrix, snapshotMatrix);

        // Residual palm move and lift must be completely ignored (no pan, no fling).
        harness.advanceMs(20);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: startPos + const Offset(95, -40),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(20);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: startPos + const Offset(95, -40),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        expect(harness.viewport.isFlinging, isFalse);
        _expectMatrixClose(harness.viewport.transformMatrix, snapshotMatrix);
      }
    });

    test('touch down -> move (30 px) -> up (starts fling) -> stylus down at 150 ms stops fling, restores snapshot, and maps stylus point on restored matrix', () {
      final harness = _SinglePageHarness();
      addTearDown(harness.dispose);

      final snapshotMatrix = Matrix4.copy(harness.viewport.transformMatrix);
      final slot = harness.viewport.layout.slots.first;
      const touchStart = Offset(500, 450);

      // Fast short 30 px upward palm flick over 30 ms (~1000 px/s -> starts fling).
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(15);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart + const Offset(0, -15),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(15);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart + const Offset(0, -30),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(10);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart + const Offset(0, -30),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      expect(harness.viewport.isFlinging, isTrue);
      // Advance fling briefly so camera drifts an extra ~20-35 px (total still < 85 px).
      harness.viewport.stepFlingAt(0.03);
      final totalDriftBeforeStylus =
          (harness.viewport.panOffset -
                  Offset(
                    snapshotMatrix.storage[12],
                    snapshotMatrix.storage[13],
                  ))
              .distance;
      expect(totalDriftBeforeStylus, greaterThan(30.0));
      expect(totalDriftBeforeStylus, lessThan(85.0));

      // Compute expected page coordinate under the RESTORED snapshot matrix.
      final stylusViewportDown = harness.viewport.stripToViewport(
        slot.rect.topLeft + const Offset(180, 220),
      );
      final expectedStripOnRestored =
          (stylusViewportDown -
              Offset(snapshotMatrix.storage[12], snapshotMatrix.storage[13])) /
          snapshotMatrix.storage[0];
      final expectedPagePosOnRestored = ViewportController.stripToPage(
        expectedStripOnRestored,
        slot,
      );

      // Stylus lands at 150 ms from touch start.
      harness.advanceMs(110); // 15 + 15 + 10 + 110 = 150 ms
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: stylusViewportDown,
          pressure: 0.65,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(10);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: stylusViewportDown + const Offset(40, 0),
          pressure: 0.65,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(10);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: stylusViewportDown + const Offset(40, 0),
          pressure: 0.65,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      expect(harness.viewport.isFlinging, isFalse);
      _expectMatrixClose(harness.viewport.transformMatrix, snapshotMatrix);

      final strokes =
          harness.notebook.currentPage.canvasController.document.strokes;
      expect(strokes.length, 1);
      final firstPoint = strokes.first.points.first;
      expect(firstPoint.x, closeTo(expectedPagePosOnRestored.x, 0.5));
      expect(firstPoint.y, closeTo(expectedPagePosOnRestored.y, 0.5));
    });

    test('intentional 120 px touch pan + stylus down at 100 ms preserves pan without rollback', () {
      final harness = _SinglePageHarness();
      addTearDown(harness.dispose);

      final initialPan = harness.viewport.panOffset;
      const startPos = Offset(500, 450);

      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: startPos,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(40);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: startPos + const Offset(0, -120),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(20);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: startPos + const Offset(0, -120),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      // Stop any fling cleanly before measuring pan or let stylus stop it.
      harness.viewport.stopFling();
      final panAfterIntentionalScroll = harness.viewport.panOffset;
      expect(
        (panAfterIntentionalScroll - initialPan).distance,
        closeTo(120.0, 1e-6),
      );

      // Stylus arrives at 100 ms -> must NOT roll back intentional 120 px pan.
      harness.advanceMs(40);
      final stylusPos = const Offset(640, 450);
      final expectedPagePos = ViewportController.stripToPage(
        harness.viewport.viewportToStrip(stylusPos),
        harness.viewport.layout.slots.first,
      );
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: stylusPos,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(10);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: stylusPos + const Offset(10, 0),
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      expect(
        harness.viewport.panOffset.dx,
        closeTo(panAfterIntentionalScroll.dx, 1e-6),
      );
      expect(
        harness.viewport.panOffset.dy,
        closeTo(panAfterIntentionalScroll.dy, 1e-6),
      );
      final stroke =
          harness.notebook.currentPage.canvasController.document.strokes.first;
      expect(stroke.points.first.x, closeTo(expectedPagePos.x, 0.5));
      expect(stroke.points.first.y, closeTo(expectedPagePos.y, 0.5));
    });

    test('preserves 2-finger pinch-zoom and 2-finger tap undo without triggering rollback', () {
      var undoCalls = 0;
      final harness = _SinglePageHarness(onMultiFingerUndo: () => undoCalls++);
      addTearDown(harness.dispose);

      // 2-finger pinch zoom -> invalidates palm snapshot immediately.
      final initialScale = harness.viewport.scale;
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: const Offset(400, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(10);
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(600, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      expect(
        harness.router.palmFirstRollbackController.hasActiveSnapshot,
        isFalse,
      );

      harness.advanceMs(20);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(660, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      expect(harness.viewport.scale, greaterThan(initialScale));
      final matrixAfterPinch = Matrix4.copy(harness.viewport.transformMatrix);

      harness.advanceMs(20);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: const Offset(400, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(660, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      // Stylus hover immediately after pinch must NOT roll back zoom.
      harness.advanceMs(20);
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 3,
          kind: PointerDeviceKind.stylus,
          position: const Offset(500, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(harness.viewport.transformMatrix, matrixAfterPinch);

      // Move past M16 cooldown and verify 2-finger tap Undo still fires cleanly.
      harness.advanceMs(1500);
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 4,
          kind: PointerDeviceKind.touch,
          position: const Offset(420, 420),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(10);
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 5,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 420),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(50);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 4,
          kind: PointerDeviceKind.touch,
          position: const Offset(421, 421),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 5,
          kind: PointerDeviceKind.touch,
          position: const Offset(501, 421),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      expect(undoCalls, 1);
    });

    test('OS palm PointerCancel right before stylus arrival still rolls back accidental < 85 px shift', () {
      final harness = _SinglePageHarness();
      addTearDown(harness.dispose);

      final snapshotMatrix = Matrix4.copy(harness.viewport.transformMatrix);
      const startPos = Offset(480, 420);

      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: startPos,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(40);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: startPos + const Offset(28, 12),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(20);
      harness.router.handlePointerCancel(
        PointerCancelEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: startPos + const Offset(28, 12),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      expect(
        (harness.viewport.panOffset -
                Offset(snapshotMatrix.storage[12], snapshotMatrix.storage[13]))
            .distance,
        greaterThan(25.0),
      );

      harness.advanceMs(30); // total = 90 ms <= 250 ms
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: const Offset(520, 420),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(harness.viewport.transformMatrix, snapshotMatrix);
    });
  });

  group('TwoPageSpreadInputRouter & TwoPageSpreadView parity', () {
    test('rolls back accidental < 85 px palm pan within 250 ms on stylus hover and stylus down', () {
      final harness = _SpreadHarness();
      addTearDown(harness.dispose);

      // 1. Stylus hover rollback + residual palm move/up ignored.
      final snapHover = Matrix4.copy(harness.camera.transformNotifier.value);
      const touchStart = Offset(400, 400);
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(50);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart + const Offset(40, 10),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      expect(harness.camera.isInteracting.value, isTrue);
      expect(
        (harness.camera.panOffset -
                Offset(snapHover.storage[12], snapHover.storage[13]))
            .distance,
        greaterThan(35.0),
      );

      harness.advanceMs(50); // total = 100 ms
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: const Offset(460, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(harness.camera.transformNotifier.value, snapHover);
      expect(harness.camera.isInteracting.value, isFalse);

      // Residual palm move/up ignored cleanly.
      harness.advanceMs(20);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart + const Offset(90, 30),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: touchStart + const Offset(90, 30),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(harness.camera.transformNotifier.value, snapHover);

      // 2. Move past M16 cooldown, test stylus down rollback & restored coordinate mapping.
      harness.advanceMs(1500);
      final snapDown = Matrix4.copy(harness.camera.transformNotifier.value);
      final leftSlot = harness.camera.leftSlot!;
      final targetViewport =
          (leftSlot.rect.topLeft + const Offset(150, 200)) *
              harness.camera.scale +
          harness.camera.panOffset;
      final expectedPagePos = ViewportController.stripToPage(
        harness.camera.viewportToSpread(targetViewport),
        leftSlot,
      );

      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 500),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(60);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(530, 520),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(60); // total = 120 ms
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 4,
          kind: PointerDeviceKind.stylus,
          position: targetViewport,
          pressure: 0.7,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(15);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 4,
          kind: PointerDeviceKind.stylus,
          position: targetViewport + const Offset(25, 0),
          pressure: 0.7,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(15);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 4,
          kind: PointerDeviceKind.stylus,
          position: targetViewport + const Offset(25, 0),
          pressure: 0.7,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      _expectMatrixClose(harness.camera.transformNotifier.value, snapDown);
      final strokes =
          harness.notebook.pages[0].canvasController.document.strokes;
      expect(strokes.length, 1);
      expect(strokes.first.points.first.x, closeTo(expectedPagePos.x, 0.5));
      expect(strokes.first.points.first.y, closeTo(expectedPagePos.y, 0.5));
    });

    test('does not roll back on TwoPageSpreadInputRouter for >= 85 px pan, > 250 ms delay, or readOnlyMode', () {
      final harness = _SpreadHarness();
      addTearDown(harness.dispose);

      // Intentional >= 85 px pan (110 px) -> kept.
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: const Offset(400, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(50);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: const Offset(510, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      final afterLargePan = Matrix4.copy(
        harness.camera.transformNotifier.value,
      );
      harness.advanceMs(40); // total = 90 ms
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: const Offset(520, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(harness.camera.transformNotifier.value, afterLargePan);
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.touch,
          position: const Offset(510, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      // > 250 ms delay (251 ms) -> kept.
      harness.advanceMs(1500);
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(400, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(40);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(430, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      final afterDelayedPan = Matrix4.copy(
        harness.camera.transformNotifier.value,
      );
      harness.advanceMs(211); // total = 251 ms
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 4,
          kind: PointerDeviceKind.stylus,
          position: const Offset(460, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(
        harness.camera.transformNotifier.value,
        afterDelayedPan,
      );
      harness.router.handlePointerUp(
        PointerUpEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(430, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );

      // readOnlyMode == true -> kept.
      harness.advanceMs(1500);
      harness.toolState = harness.toolState.copyWith(readOnlyMode: true);
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 5,
          kind: PointerDeviceKind.touch,
          position: const Offset(400, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      harness.advanceMs(40);
      harness.router.handlePointerMove(
        PointerMoveEvent(
          pointer: 5,
          kind: PointerDeviceKind.touch,
          position: const Offset(425, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      final afterReadOnlyPan = Matrix4.copy(
        harness.camera.transformNotifier.value,
      );
      harness.advanceMs(40); // total = 80 ms
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 6,
          kind: PointerDeviceKind.stylus,
          position: const Offset(460, 400),
          timeStamp: Duration(microseconds: harness.clockMicros),
        ),
      );
      _expectMatrixClose(
        harness.camera.transformNotifier.value,
        afterReadOnlyPan,
      );
    });

    testWidgets(
      'TwoPageSpreadView widget rolls back accidental < 85 px palm pan when stylus lands within 250 ms',
      (WidgetTester tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_notes_palm_spread_'),
        );
        addTearDown(() async {
          if (tempDir != null && await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final notebook = NotebookEditorController();
        notebook.addBlankPage();
        notebook.selectPage(0);
        addTearDown(notebook.dispose);
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: InkNotesApp(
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

        final transformFinder = find.descendant(
          of: find.byType(TwoPageSpreadView),
          matching: find.byWidgetPredicate(
            (w) => w is Transform && w.alignment == Alignment.topLeft,
          ),
        );
        final initialMatrix = Matrix4.copy(
          tester.widget<Transform>(transformFinder.first).transform,
        );

        final touch = await tester.startGesture(
          const Offset(360, 420),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump(const Duration(milliseconds: 40));
        await touch.moveBy(const Offset(32, 0));
        await tester.pump(const Duration(milliseconds: 40));

        final shiftedMatrix = Matrix4.copy(
          tester.widget<Transform>(transformFinder.first).transform,
        );
        expect(
          (shiftedMatrix.storage[12] - initialMatrix.storage[12]).abs(),
          closeTo(32.0, 1.0),
        );

        // Stylus lands at 120 ms from touch start -> rolls back transform & draws.
        await tester.pump(const Duration(milliseconds: 40));
        final stylus = await tester.startGesture(
          const Offset(360, 420),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pump(const Duration(milliseconds: 16));
        await stylus.moveBy(const Offset(45, 10));
        await tester.pump(const Duration(milliseconds: 16));
        await stylus.up();
        await touch.moveBy(const Offset(50, 0));
        await touch.up();
        await tester.pump();

        final finalMatrix = tester
            .widget<Transform>(transformFinder.first)
            .transform;
        _expectMatrixClose(finalMatrix, initialMatrix, eps: 1e-3);
        expect(
          notebook.pages[0].canvasController.document.strokeCount +
              notebook.pages[1].canvasController.document.strokeCount,
          greaterThanOrEqualTo(1),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
