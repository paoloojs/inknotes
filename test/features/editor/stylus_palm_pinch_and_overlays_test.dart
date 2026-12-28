// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/domain/stylus_gesture_policy.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_screen_overlays.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_overlay_geometry.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapTestApp(Widget child, {required AppDirectories dirs}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(localeOverride: const Locale('en'), home: child),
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

final class _PinchRouterHarness {
  _PinchRouterHarness({
    EditorToolState initialToolState = const EditorToolState(
      activeMode: EditorActiveMode.ballpoint,
      rejectTouchForDrawing: true,
      palmCooldownMs: kDefaultPalmCooldownMs,
      multiFingerUndoRedoEnabled: true,
      holdToShapeEnabled: false,
      scribbleToEraseEnabled: false,
    ),
    int extraPages = 2,
  }) : toolState = initialToolState {
    notebook = NotebookEditorController();
    for (var i = 0; i < extraPages; i++) {
      notebook.addBlankPage();
    }
    notebook.selectPage(0);

    viewport = ViewportController(
      currentPageIndexProvider: () => notebook.currentPageIndex,
      onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
    );
    viewport.updateViewportSize(const Size(1280, 900));
    viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
    viewport.fitPageToViewport(0, ignoreLock: true);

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
    );
  }

  late final NotebookEditorController notebook;
  late final ViewportController viewport;
  late final InputRouter router;
  EditorToolState toolState;
  int clockMicros = 2000000;
  int _nextPointerId = 100;

  int allocatePointerId() => _nextPointerId++;

  void advanceMs(int ms) => clockMicros += ms * 1000;

  Offset pageLocalToViewport(Offset pageLocal) {
    final slot = viewport.layout.slots[notebook.currentPageIndex];
    final stripPos = slot.rect.topLeft + pageLocal;
    return viewport.stripToViewport(stripPos);
  }

  void drawStylusStroke({
    Offset startPage = const Offset(150, 200),
    Offset endPage = const Offset(270, 200),
  }) {
    final ptr = allocatePointerId();
    final start = pageLocalToViewport(startPage);
    final end = pageLocalToViewport(endPage);
    router.handlePointerDown(
      PointerDownEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        position: start,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    for (var step = 1; step <= 4; step++) {
      advanceMs(8);
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: ptr,
          kind: PointerDeviceKind.stylus,
          position: Offset.lerp(start, end, step / 4)!,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
    }
    advanceMs(8);
    router.handlePointerUp(
      PointerUpEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        position: end,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  void sendStylusHover(Offset viewportPos) {
    router.handlePointerHover(
      PointerHoverEvent(
        pointer: allocatePointerId(),
        kind: PointerDeviceKind.stylus,
        position: viewportPos,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  int get rejectedTouches => notebook
      .currentPage
      .canvasController
      .diagnostics
      .value
      .rejectedTouchEvents;

  void dispose() {
    router.dispose();
    viewport.dispose();
    notebook.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
    'Bug #7 — Instant 2-finger pinch after stylus & during stylus hover',
    () {
      test('promotes held 1st finger + 2nd finger to pinch-zoom with 0 ms cooldown delay and 0 rejected touches', () {
        final harness = _PinchRouterHarness();
        addTearDown(harness.dispose);

        // Stylus stroke finishes -> activates 1100 ms palm cooldown.
        harness.drawStylusStroke();
        expect(
          harness.notebook.currentPage.canvasController.document.strokeCount,
          1,
        );
        expect(harness.rejectedTouches, 0);

        final initialScale = harness.viewport.scale;
        final initialPan = harness.viewport.panOffset;

        // Within 50 ms: 1st finger lands -> held (must NOT pan or draw).
        harness.advanceMs(50);
        final f1 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(540, 440),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(10);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(542, 440),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(harness.viewport.panOffset, equals(initialPan));
        expect(harness.viewport.scale, closeTo(initialScale, 1e-6));

        // Within 30 ms of 1st finger: 2nd finger lands -> instant promotion!
        harness.advanceMs(20);
        final f2 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(660, 440),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        // Spread fingers apart in pinch-out -> viewport scale increases immediately.
        for (var step = 1; step <= 4; step++) {
          harness.advanceMs(16);
          harness.router.handlePointerMove(
            PointerMoveEvent(
              pointer: f1,
              kind: PointerDeviceKind.touch,
              position: Offset(542.0 - step * 18.0, 440.0),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.router.handlePointerMove(
            PointerMoveEvent(
              pointer: f2,
              kind: PointerDeviceKind.touch,
              position: Offset(660.0 + step * 18.0, 440.0),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
        }

        harness.advanceMs(16);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(470, 440),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(10);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(732, 440),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        expect(harness.viewport.scale, greaterThan(initialScale * 1.15));
        expect(harness.rejectedTouches, 0);
        expect(
          harness.notebook.currentPage.canvasController.document.strokeCount,
          1,
        );
      });

      test('continuous stylus PointerHover before and during 2-finger pinch never blocks or interrupts zoom', () {
        final harness = _PinchRouterHarness();
        addTearDown(harness.dispose);

        final hoverPos = harness.pageLocalToViewport(const Offset(240, 260));
        harness.sendStylusHover(hoverPos);
        final initialScale = harness.viewport.scale;

        harness.advanceMs(16);
        final f1 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(520, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        // Hover arrives between 1st and 2nd finger.
        harness.advanceMs(12);
        harness.sendStylusHover(hoverPos + const Offset(2, 0));

        harness.advanceMs(12);
        final f2 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(640, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        // Interleave continuous stylus hover events throughout the pinch.
        for (var step = 1; step <= 4; step++) {
          harness.advanceMs(8);
          harness.sendStylusHover(hoverPos + Offset(step * 2.0, 0));
          harness.advanceMs(8);
          harness.router.handlePointerMove(
            PointerMoveEvent(
              pointer: f1,
              kind: PointerDeviceKind.touch,
              position: Offset(520.0 - step * 16.0, 450.0),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.router.handlePointerMove(
            PointerMoveEvent(
              pointer: f2,
              kind: PointerDeviceKind.touch,
              position: Offset(640.0 + step * 16.0, 450.0),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
        }

        final scaleAfterPinch = harness.viewport.scale;
        expect(scaleAfterPinch, greaterThan(initialScale * 1.15));

        harness.advanceMs(10);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(456, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(10);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(704, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        // Hover immediately after pinch ends must NOT roll back zoom/pan.
        harness.advanceMs(20);
        harness.sendStylusHover(hoverPos + const Offset(10, 0));
        expect(harness.viewport.scale, closeTo(scaleAfterPinch, 1e-6));
        expect(harness.rejectedTouches, 0);
      });

      test('while stylus is physically down (stylusDown == true), 1 or 2 touch fingers stay strictly rejected', () {
        final harness = _PinchRouterHarness();
        addTearDown(harness.dispose);

        final stylusPtr = harness.allocatePointerId();
        final start = harness.pageLocalToViewport(const Offset(160, 220));
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: stylusPtr,
            kind: PointerDeviceKind.stylus,
            position: start,
            pressure: 0.6,
            pressureMin: 0.0,
            pressureMax: 1.0,
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(harness.router.isStylusDown, isTrue);

        final scaleBefore = harness.viewport.scale;
        final panBefore = harness.viewport.panOffset;

        // 2 touch fingers land and move while stylus is down -> both rejected.
        harness.advanceMs(16);
        final f1 = harness.allocatePointerId();
        final f2 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(500, 500),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(8);
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(620, 500),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(16);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(440, 500),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(680, 500),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(440, 500),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(680, 500),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        expect(harness.viewport.scale, closeTo(scaleBefore, 1e-6));
        expect(harness.viewport.panOffset, equals(panBefore));
        expect(harness.rejectedTouches, 2);

        // Finish stylus stroke cleanly.
        harness.advanceMs(16);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: stylusPtr,
            kind: PointerDeviceKind.stylus,
            position: start + const Offset(80, 0),
            pressure: 0.6,
            pressureMin: 0.0,
            pressureMax: 1.0,
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: stylusPtr,
            kind: PointerDeviceKind.stylus,
            position: start + const Offset(80, 0),
            pressure: 0.6,
            pressureMin: 0.0,
            pressureMax: 1.0,
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(harness.router.isStylusDown, isFalse);
        expect(
          harness.notebook.currentPage.canvasController.document.strokeCount,
          1,
        );
      });

      test('single finger during post-stylus cooldown (without 2nd finger) stays blocked and records rejected touch', () {
        final harness = _PinchRouterHarness();
        addTearDown(harness.dispose);

        harness.drawStylusStroke();
        final panBefore = harness.viewport.panOffset;
        final scaleBefore = harness.viewport.scale;

        harness.advanceMs(100);
        final palm = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: palm,
            kind: PointerDeviceKind.touch,
            position: const Offset(600, 600),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        for (var i = 1; i <= 4; i++) {
          harness.advanceMs(16);
          harness.router.handlePointerMove(
            PointerMoveEvent(
              pointer: palm,
              kind: PointerDeviceKind.touch,
              position: Offset(600, 600.0 - i * 35.0),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
        }
        harness.advanceMs(16);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: palm,
            kind: PointerDeviceKind.touch,
            position: const Offset(600, 460),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        expect(harness.viewport.panOffset, equals(panBefore));
        expect(harness.viewport.scale, closeTo(scaleBefore, 1e-6));
        expect(harness.viewport.isFlinging, isFalse);
        expect(harness.rejectedTouches, 1);
      });

      test('PalmFirstViewportRollback (250 ms) never rolls back a 2-finger pinch/pan when PointerHover arrives immediately after', () {
        final harness = _PinchRouterHarness();
        addTearDown(harness.dispose);

        // Start outside cooldown: 1st finger lands (arms rollback), 2nd finger joins within 20 ms -> invalidates rollback.
        final initialScale = harness.viewport.scale;
        final f1 = harness.allocatePointerId();
        final f2 = harness.allocatePointerId();

        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(560, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(
          harness.router.palmFirstRollbackController.hasActiveSnapshot,
          isTrue,
        );

        harness.advanceMs(20);
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(660, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(
          harness.router.palmFirstRollbackController.hasActiveSnapshot,
          isFalse,
        );

        // Small pinch + pan within 250 ms total elapsed time.
        harness.advanceMs(20);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(545, 435),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(675, 435),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        final scaleAfterPinch = harness.viewport.scale;
        final panAfterPinch = harness.viewport.panOffset;
        expect(scaleAfterPinch, greaterThan(initialScale));

        harness.advanceMs(20);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(545, 435),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(10);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(675, 435),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );

        // Stylus hover arrives at 90 ms (< 250 ms rollback window): must NOT roll back!
        harness.advanceMs(20);
        harness.sendStylusHover(
          harness.pageLocalToViewport(const Offset(250, 250)),
        );
        expect(harness.viewport.scale, closeTo(scaleAfterPinch, 1e-6));
        expect(harness.viewport.panOffset, equals(panAfterPinch));
      });

      test('Lock Zoom and 2-finger tap Undo continue working right after stylus without regression', () {
        final harness = _PinchRouterHarness();
        addTearDown(harness.dispose);

        // Draw 2 strokes.
        harness.drawStylusStroke(
          startPage: const Offset(140, 200),
          endPage: const Offset(240, 200),
        );
        harness.advanceMs(50);
        harness.drawStylusStroke(
          startPage: const Offset(140, 260),
          endPage: const Offset(240, 260),
        );
        expect(
          harness.notebook.currentPage.canvasController.document.strokeCount,
          2,
        );

        // Immediate 2-finger tap within 40 ms after stylus triggers Undo.
        harness.advanceMs(40);
        final t1 = harness.allocatePointerId();
        final t2 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: t1,
            kind: PointerDeviceKind.touch,
            position: const Offset(500, 420),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(15);
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: t2,
            kind: PointerDeviceKind.touch,
            position: const Offset(580, 420),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(40);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: t1,
            kind: PointerDeviceKind.touch,
            position: const Offset(501, 420),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(10);
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: t2,
            kind: PointerDeviceKind.touch,
            position: const Offset(581, 420),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(
          harness.notebook.currentPage.canvasController.document.strokeCount,
          1,
        );

        // With Lock Zoom enabled, promoted 2-finger drag pans without scaling.
        harness.viewport.setZoomLocked(true);
        final lockedScale = harness.viewport.scale;
        final panBeforeLocked = harness.viewport.panOffset;
        harness.advanceMs(30);
        final p1 = harness.allocatePointerId();
        final p2 = harness.allocatePointerId();
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: p1,
            kind: PointerDeviceKind.touch,
            position: const Offset(500, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(15);
        harness.router.handlePointerDown(
          PointerDownEvent(
            pointer: p2,
            kind: PointerDeviceKind.touch,
            position: const Offset(620, 450),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.advanceMs(16);
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: p1,
            kind: PointerDeviceKind.touch,
            position: const Offset(470, 410),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerMove(
          PointerMoveEvent(
            pointer: p2,
            kind: PointerDeviceKind.touch,
            position: const Offset(650, 410),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: p1,
            kind: PointerDeviceKind.touch,
            position: const Offset(470, 410),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        harness.router.handlePointerUp(
          PointerUpEvent(
            pointer: p2,
            kind: PointerDeviceKind.touch,
            position: const Offset(650, 410),
            timeStamp: Duration(microseconds: harness.clockMicros),
          ),
        );
        expect(harness.viewport.scale, closeTo(lockedScale, 1e-6));
        expect(harness.viewport.panOffset.dy, lessThan(panBeforeLocked.dy));
      });
    },
  );

  group('Bug #5 — Back-to-page pills respond immediately after stylus use', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_bug5_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async => _deleteTempDirSafely(tempDir));

    testWidgets(
      'internal link back pill and directional Back-to-page pill trigger on 1st finger tap immediately after stylus down/up and hover',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.addBlankPage();
        notebook.selectPage(0);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);
        final canvasKey = GlobalKey<PageCanvasViewState>();

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: Stack(
                children: [
                  Positioned.fill(
                    child: PageCanvasView(
                      key: canvasKey,
                      notebookController: notebook,
                      templateRevision: notebook.templateRevision,
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                    ),
                  ),
                  EditorInternalLinkBackOverlay(
                    notebookController: notebook,
                    onNavigateBack: notebook.navigateBack,
                  ),
                ],
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        // Jump from page 0 -> page 2 via an internal link so the back pill mounts.
        final link = InternalLinkPageObject(
          id: 'lnk-1',
          x: 100,
          y: 120,
          width: 140,
          height: 36,
          targetPageId: notebook.pages[2].id,
          targetPageIndex: 2,
          label: 'Go to Page 3',
        );
        await notebook.followInternalLink(link);
        await tester.pumpAndSettle();
        expect(notebook.currentPageIndex, 2);
        expect(
          find.byKey(const Key('internal_link_back_pill')),
          findsOneWidget,
        );

        // Perform a stylus stroke + hover on the canvas to activate palm cooldown.
        final canvasCenter = tester.getCenter(find.byType(PageCanvasView));
        final stylusGesture = await tester.startGesture(
          canvasCenter,
          kind: PointerDeviceKind.stylus,
        );
        await stylusGesture.moveTo(canvasCenter + const Offset(40, 0));
        await stylusGesture.up();
        await stylusGesture.moveTo(canvasCenter + const Offset(62, 2));
        await tester.pump(const Duration(milliseconds: 20));

        // Immediately tap `← Back to page 1` with finger (cooldown & hover active).
        final backPillCenter = tester.getCenter(
          find.byKey(const Key('internal_link_back_pill')),
        );
        final fingerTap = await tester.startGesture(
          backPillCenter,
          kind: PointerDeviceKind.touch,
        );
        await tester.pump(const Duration(milliseconds: 16));
        await fingerTap.up();
        await tester.pumpAndSettle();

        expect(notebook.currentPageIndex, 0);
        expect(find.byKey(const Key('internal_link_back_pill')), findsNothing);

        // Also test stylus tap with buttons == 0 (Android 16 tablet stylus) on internal link back pill.
        await notebook.followInternalLink(link);
        await tester.pumpAndSettle();
        expect(notebook.currentPageIndex, 2);
        final pillCenter2 = tester.getCenter(
          find.byKey(const Key('internal_link_back_pill')),
        );
        final stylusZeroBtnTap = await tester.startGesture(
          pillCenter2,
          kind: PointerDeviceKind.stylus,
          buttons: 0,
        );
        await tester.pump(const Duration(milliseconds: 16));
        await stylusZeroBtnTap.up();
        await tester.pumpAndSettle();
        expect(notebook.currentPageIndex, 0);

        // Now zoom in and pan far horizontally offscreen to show directional BackToPagePillOverlay.
        final viewport = canvasKey.currentState!.viewportController;
        viewport.zoomBy(2.0);
        viewport.panBy(const Offset(-1400, 0));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('back_to_page_pill')), findsOneWidget);

        // Refresh stylus cooldown + hover, then tap directional BackToPagePill immediately.
        await stylusGesture.down(canvasCenter);
        await stylusGesture.up();
        await stylusGesture.moveTo(canvasCenter + const Offset(70, 5));
        await tester.pump(const Duration(milliseconds: 20));

        final dirPillCenter = tester.getCenter(
          find.byKey(const Key('back_to_page_pill')),
        );
        final dirFingerTap = await tester.startGesture(
          dirPillCenter,
          kind: PointerDeviceKind.touch,
        );
        await tester.pump(const Duration(milliseconds: 16));
        await dirFingerTap.up();
        await tester.pumpAndSettle();

        expect(viewport.offscreenDirection.value, isNull);
        await stylusGesture.removePointer();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('Bug #8 — ZoomboxOverlay drag & resize priority over pen/palm/pan', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_bug8_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async => _deleteTempDirSafely(tempDir));

    test('ZoomboxOverlayGeometry enforces >= 44x44 dp hit targets across zoom levels', () {
      const pageSize = Size(595, 842);
      const target = Rect.fromLTWH(80, 120, 240, 100);
      for (final zoom in <double>[0.5, 0.75, 1.0, 2.0, 3.0]) {
        final dragHit = ZoomboxOverlayGeometry.dragHandleHitRect(
          target,
          pageSize,
          zoom,
        );
        final resizeHit = ZoomboxOverlayGeometry.resizeHandleHitRect(
          target,
          pageSize,
          zoom,
        );
        expect(dragHit.width * zoom, greaterThanOrEqualTo(44.0 - 1e-6));
        expect(dragHit.height * zoom, greaterThanOrEqualTo(44.0 - 1e-6));
        expect(resizeHit.width * zoom, greaterThanOrEqualTo(44.0 - 1e-6));
        expect(resizeHit.height * zoom, greaterThanOrEqualTo(44.0 - 1e-6));
      }
    });

    testWidgets(
      'stylus drag on === pill and resize handle moves/resizes Zoombox with 0 ink strokes while interior ink still works',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.selectPage(0);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        final zoombox = ZoomboxController(
          pageSize: Size(
            notebook.currentPage.width,
            notebook.currentPage.height,
          ),
          initialTargetRect: const Rect.fromLTWH(80, 140, 220, 100),
        )..setEnabled(true);
        addTearDown(zoombox.dispose);

        final canvasKey = GlobalKey<PageCanvasViewState>();

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: PageCanvasView(
                key: canvasKey,
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
                zoomboxController: zoombox,
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final page = notebook.currentPage;
        final initialRect = zoombox.targetRect;

        // 1. Stylus drag on top-center `===` drag pill -> moves targetRect, 0 strokes.
        final dragCenter = tester.getCenter(
          find.byKey(const Key('zoombox_overlay_drag_handle')),
        );
        final moveGesture = await tester.startGesture(
          dragCenter,
          kind: PointerDeviceKind.stylus,
        );
        for (var i = 1; i <= 4; i++) {
          await moveGesture.moveTo(dragCenter + Offset(i * 15.0, i * 10.0));
          await tester.pump(const Duration(milliseconds: 12));
        }
        await moveGesture.up();
        await tester.pumpAndSettle();

        expect(zoombox.targetRect.left, greaterThan(initialRect.left + 20.0));
        expect(zoombox.targetRect.top, greaterThan(initialRect.top + 15.0));
        expect(page.canvasController.document.strokeCount, 0);

        // 2. Stylus drag on bottom-right resize handle -> resizes targetRect, 0 strokes.
        final rectBeforeResize = zoombox.targetRect;
        final resizeCenter = tester.getCenter(
          find.byKey(const Key('zoombox_overlay_resize_handle')),
        );
        final resizeGesture = await tester.startGesture(
          resizeCenter,
          kind: PointerDeviceKind.stylus,
        );
        for (var i = 1; i <= 4; i++) {
          await resizeGesture.moveTo(resizeCenter + Offset(i * 14.0, i * 10.0));
          await tester.pump(const Duration(milliseconds: 12));
        }
        await resizeGesture.up();
        await tester.pumpAndSettle();

        expect(
          zoombox.targetRect.width,
          greaterThan(rectBeforeResize.width + 20.0),
        );
        expect(
          zoombox.targetRect.height,
          greaterThan(rectBeforeResize.height + 15.0),
        );
        expect(page.canvasController.document.strokeCount, 0);

        // 3. Writing inside the non-handle interior of the target frame still draws ink.
        final frameCenter = tester.getCenter(
          find.byKey(const Key('zoombox_target_frame')),
        );
        final inkGesture = await tester.startGesture(
          frameCenter - const Offset(20, 0),
          kind: PointerDeviceKind.stylus,
        );
        await inkGesture.moveTo(frameCenter + const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 12));
        await inkGesture.up();
        await tester.pumpAndSettle();

        expect(page.canvasController.document.strokeCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'finger drag on === pill and resize handle during post-stylus cooldown moves/resizes Zoombox with 0 viewport pan and 0 rejected touches',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.selectPage(0);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        final zoombox = ZoomboxController(
          pageSize: Size(
            notebook.currentPage.width,
            notebook.currentPage.height,
          ),
          initialTargetRect: const Rect.fromLTWH(80, 140, 220, 100),
        )..setEnabled(true);
        addTearDown(zoombox.dispose);

        final canvasKey = GlobalKey<PageCanvasViewState>();

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: PageCanvasView(
                key: canvasKey,
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
                zoomboxController: zoombox,
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final page = notebook.currentPage;
        final viewport = canvasKey.currentState!.viewportController;

        // Draw a quick stylus stroke elsewhere on the page to arm post-stylus cooldown.
        final frameRect = tester.getRect(
          find.byKey(const Key('zoombox_target_frame')),
        );
        final stylusStart = Offset(frameRect.center.dx, frameRect.bottom + 120);
        final stylusGesture = await tester.startGesture(
          stylusStart,
          kind: PointerDeviceKind.stylus,
        );
        await stylusGesture.moveTo(stylusStart + const Offset(60, 0));
        await tester.pump(const Duration(milliseconds: 12));
        await stylusGesture.up();
        await tester.pump(const Duration(milliseconds: 20));
        expect(page.canvasController.document.strokeCount, 1);

        final panBefore = viewport.panOffset;
        final rejectedBefore =
            page.canvasController.diagnostics.value.rejectedTouchEvents;
        final rectBeforeMove = zoombox.targetRect;

        // 1. Finger drag on `===` drag pill during active post-stylus cooldown.
        final dragCenter = tester.getCenter(
          find.byKey(const Key('zoombox_overlay_drag_handle')),
        );
        final fingerMove = await tester.startGesture(
          dragCenter,
          kind: PointerDeviceKind.touch,
        );
        for (var i = 1; i <= 4; i++) {
          await fingerMove.moveTo(dragCenter + Offset(i * 12.0, i * 10.0));
          await tester.pump(const Duration(milliseconds: 12));
        }
        await fingerMove.up();
        await tester.pumpAndSettle();

        expect(
          zoombox.targetRect.left,
          greaterThan(rectBeforeMove.left + 15.0),
        );
        expect(zoombox.targetRect.top, greaterThan(rectBeforeMove.top + 12.0));
        expect(viewport.panOffset, equals(panBefore));
        expect(
          page.canvasController.diagnostics.value.rejectedTouchEvents,
          rejectedBefore,
        );

        // 2. Finger drag on resize handle during active post-stylus cooldown.
        final rectBeforeResize = zoombox.targetRect;
        final resizeCenter = tester.getCenter(
          find.byKey(const Key('zoombox_overlay_resize_handle')),
        );
        final fingerResize = await tester.startGesture(
          resizeCenter,
          kind: PointerDeviceKind.touch,
        );
        for (var i = 1; i <= 4; i++) {
          await fingerResize.moveTo(resizeCenter + Offset(i * 12.0, i * 10.0));
          await tester.pump(const Duration(milliseconds: 12));
        }
        await fingerResize.up();
        await tester.pumpAndSettle();

        expect(
          zoombox.targetRect.width,
          greaterThan(rectBeforeResize.width + 15.0),
        );
        expect(
          zoombox.targetRect.height,
          greaterThan(rectBeforeResize.height + 12.0),
        );
        expect(viewport.panOffset, equals(panBefore));
        expect(
          page.canvasController.diagnostics.value.rejectedTouchEvents,
          rejectedBefore,
        );
        expect(page.canvasController.document.strokeCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'TwoPageSpreadView wires ZoomboxOverlay pointer claiming so stylus drag on === never draws ink',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.selectPage(0);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        final zoombox = ZoomboxController(
          pageSize: Size(
            notebook.currentPage.width,
            notebook.currentPage.height,
          ),
          initialTargetRect: const Rect.fromLTWH(80, 140, 220, 100),
        )..setEnabled(true);
        addTearDown(zoombox.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: TwoPageSpreadView(
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
                zoomboxController: zoombox,
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final initialRect = zoombox.targetRect;
        final dragCenter = tester.getCenter(
          find.byKey(const Key('zoombox_overlay_drag_handle')),
        );
        final gesture = await tester.startGesture(
          dragCenter,
          kind: PointerDeviceKind.stylus,
        );
        for (var i = 1; i <= 4; i++) {
          await gesture.moveTo(dragCenter + Offset(i * 12.0, i * 10.0));
          await tester.pump(const Duration(milliseconds: 12));
        }
        await gesture.up();
        await tester.pumpAndSettle();

        expect(zoombox.targetRect.left, greaterThan(initialRect.left + 15.0));
        expect(notebook.pages[0].canvasController.document.strokeCount, 0);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
