// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_drag_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/cross_page_pointer_handoff.dart';
import 'package:ink_notes/features/editor/rendering/tool_hover_cursor.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:material_ui/material_ui.dart';

void _expectAllStrokePointsInBounds(EditorPageSession page) {
  for (final stroke in page.canvasController.document.strokes) {
    expect(stroke.points, isNotEmpty);
    for (final pt in stroke.points) {
      expect(
        pt.x,
        inInclusiveRange(0.0, page.width),
        reason: 'Point x=${pt.x} out of [0..${page.width}] on page ${page.id}',
      );
      expect(
        pt.y,
        inInclusiveRange(0.0, page.height),
        reason: 'Point y=${pt.y} out of [0..${page.height}] on page ${page.id}',
      );
    }
  }
}

void _expectAllLaserSamplesInBounds(EditorPageSession page) {
  for (final sample in page.canvasController.laserSamples) {
    expect(sample.position.x, inInclusiveRange(0.0, page.width));
    expect(sample.position.y, inInclusiveRange(0.0, page.height));
  }
}

/// Multi-page continuous strip harness (vertical or horizontal, or whiteboard).
final class _StripHarness {
  _StripHarness({
    required this.toolState,
    int pageCount = 2,
    PageScrollDirection scrollDirection = PageScrollDirection.vertical,
    NotebookType notebookType = NotebookType.notebook,
  }) {
    notebook = NotebookEditorController(notebookType: notebookType);
    if (notebookType != NotebookType.whiteboard) {
      for (var i = 1; i < pageCount; i++) {
        notebook.addBlankPage();
      }
    }
    notebook.selectPage(0);

    viewport = ViewportController(
      currentPageIndexProvider: () => notebook.currentPageIndex,
      onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
      isWhiteboard: notebookType == NotebookType.whiteboard,
    );
    viewport.updateViewportSize(const Size(1280, 900));
    viewport.updateLayout(notebook.pages, scrollDirection);
    if (notebookType == NotebookType.whiteboard) {
      viewport.fitToContent(null, animate: false);
    } else {
      viewport.fitPageToViewport(0, ignoreLock: true);
    }

    router = InputRouter(
      viewport: viewport,
      notebook: notebook,
      readToolState: () => toolState,
      readSelectedObjectId: () => selectedObjectId,
      onSelectObject: (id) => selectedObjectId = id,
      onEraseAutoDeselect: () => eraseAutoDeselectCount++,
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
  String? selectedObjectId;
  int eraseAutoDeselectCount = 0;
  int clockMicros = 1000000;
  int _nextPointerId = 10;

  int nextPointer() => _nextPointerId++;

  Offset pageToViewport(int pageIndex, Offset pageLocal) {
    final slot = viewport.layout.slots[pageIndex];
    final stripPos = ViewportController.pageToStrip(
      Vec2(pageLocal.dx, pageLocal.dy),
      slot,
    );
    return viewport.stripToViewport(stripPos);
  }

  Offset stripToViewport(Offset stripPos) => viewport.stripToViewport(stripPos);

  void sendStylusPath(
    List<Offset> viewportPoints, {
    double pressure = 0.65,
    int buttons = kPrimaryButton,
    PointerDeviceKind kind = PointerDeviceKind.stylus,
    void Function(int stepIndex)? onAfterStep,
  }) {
    final ptr = nextPointer();
    router.handlePointerDown(
      PointerDownEvent(
        pointer: ptr,
        kind: kind,
        buttons: buttons,
        position: viewportPoints.first,
        pressure: pressure,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    onAfterStep?.call(0);
    for (var i = 1; i < viewportPoints.length; i++) {
      clockMicros += 10000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: ptr,
          kind: kind,
          buttons: buttons,
          position: viewportPoints[i],
          pressure: pressure,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      onAfterStep?.call(i);
    }
    clockMicros += 10000;
    router.handlePointerUp(
      PointerUpEvent(
        pointer: ptr,
        kind: kind,
        buttons: 0,
        position: viewportPoints.last,
        pressure: pressure,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  void dispose() {
    router.dispose();
    viewport.dispose();
    notebook.dispose();
  }
}

/// Side-by-side two-page spread harness (`leftSlot` = page 0, `rightSlot` = page 1).
final class _SpreadHarness {
  _SpreadHarness({required this.toolState}) {
    notebook = NotebookEditorController();
    notebook.addBlankPage();
    notebook.selectPage(0);

    zoomNotifier = ValueNotifier<double>(1.0);
    sideButtons = StylusSideButtonController();
    camera = TwoPageSpreadCamera(
      zoomNotifier: zoomNotifier,
      onScheduleZoomUpdate: () {},
    );
    final p0 = notebook.pages[0];
    final p1 = notebook.pages[1];
    final spreadW = p0.width + TwoPageSpreadCamera.spineWidth + p1.width;
    camera.viewportSize = const Size(1400, 900);
    camera.spreadSize = Size(spreadW, p0.height);
    camera.leftSlot = PageSlot(
      index: 0,
      page: p0,
      rect: Rect.fromLTWH(0, 0, p0.width, p0.height),
    );
    camera.rightSlot = PageSlot(
      index: 1,
      page: p1,
      rect: Rect.fromLTWH(
        p0.width + TwoPageSpreadCamera.spineWidth,
        0,
        p1.width,
        p1.height,
      ),
    );
    camera.applyInitialFit();

    router = TwoPageSpreadInputRouter(
      camera: camera,
      readNotebook: () => notebook,
      readToolState: () => toolState,
      readSelectedObjectId: () => selectedObjectId,
      readStylusSideButtonController: () => sideButtons,
      onReturnToPreviousWritingTool: () => eraseAutoDeselectCount++,
      onSelectObject: (id) => selectedObjectId = id,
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
  String? selectedObjectId;
  int eraseAutoDeselectCount = 0;
  int clockMicros = 1000000;
  int _nextPointerId = 50;

  int nextPointer() => _nextPointerId++;

  Offset spreadToViewport(Offset spreadPos) =>
      spreadPos * camera.scale + camera.panOffset;

  Offset pageToViewport(int pageIndex, Offset pageLocal) {
    final slot = pageIndex == 0 ? camera.leftSlot! : camera.rightSlot!;
    return spreadToViewport(slot.rect.topLeft + pageLocal);
  }

  void sendStylusPath(
    List<Offset> viewportPoints, {
    double pressure = 0.65,
    int buttons = kPrimaryButton,
  }) {
    final ptr = nextPointer();
    router.handlePointerDown(
      PointerDownEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        buttons: buttons,
        position: viewportPoints.first,
        pressure: pressure,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    for (var i = 1; i < viewportPoints.length; i++) {
      clockMicros += 10000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: ptr,
          kind: PointerDeviceKind.stylus,
          buttons: buttons,
          position: viewportPoints[i],
          pressure: pressure,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
    }
    clockMicros += 10000;
    router.handlePointerUp(
      PointerUpEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        buttons: 0,
        position: viewportPoints.last,
        pressure: pressure,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  void dispose() {
    router.dispose();
    camera.dispose();
    sideButtons.dispose();
    zoomNotifier.dispose();
    notebook.dispose();
  }
}

void main() {
  group('1. CrossPageBorderGeometry — border intersection & clipping', () {
    test('vertical exit from Page 1, gap transit, and entry into Page 2 compute exact borders', () {
      const pageW = 595.0;
      const pageH = 842.0;
      const gap = StripLayout.defaultPageGap; // 28.0

      // Diagonal segment from Page 1 (200, 822) -> Page 2 local (268, 20),
      // which in strip space is (200, 822) -> (268, 890) (45 deg slope).
      final exitClip = CrossPageBorderGeometry.clipSegmentToPageBounds(
        a: const Vec2(200, 822),
        b: const Vec2(268, 842 + gap + 20),
        width: pageW,
        height: pageH,
      );
      expect(exitClip, isNotNull);
      expect(exitClip!.enterPoint, const Vec2(200, 822));
      expect(exitClip.exitPoint.x, closeTo(220.0, 1e-6));
      expect(exitClip.exitPoint.y, closeTo(842.0, 1e-6));
      expect(
        CrossPageBorderGeometry.isInsidePage(exitClip.exitPoint, pageW, pageH),
        isTrue,
      );

      // Same segment expressed in Page 2 local space: a=(200, -48), b=(268, 20).
      final enterClip = CrossPageBorderGeometry.clipSegmentToPageBounds(
        a: const Vec2(200, -(20 + gap)),
        b: const Vec2(268, 20),
        width: pageW,
        height: pageH,
      );
      expect(enterClip, isNotNull);
      expect(enterClip!.enterPoint.x, closeTo(248.0, 1e-6));
      expect(enterClip.enterPoint.y, closeTo(0.0, 1e-6));
      expect(enterClip.exitPoint, const Vec2(268, 20));
      expect(exitClip.tExit, lessThan(enterClip.tEnter));
      expect(
        CrossPageBorderGeometry.isInsidePage(
          enterClip.enterPoint,
          pageW,
          pageH,
        ),
        isTrue,
      );
    });

    test('horizontal left/right clipping for TwoPageSpreadView computes exact spine borders', () {
      const pageW = 595.0;
      const pageH = 842.0;
      const spine = TwoPageSpreadCamera.spineWidth; // 14.0

      // Left page (580, 400) -> Right page local (15, 400) across 14pt spine.
      final leftClip = CrossPageBorderGeometry.clipSegmentToPageBounds(
        a: const Vec2(580, 400),
        b: const Vec2(pageW + spine + 15, 400),
        width: pageW,
        height: pageH,
      );
      expect(leftClip, isNotNull);
      expect(leftClip!.exitPoint, const Vec2(595.0, 400.0));

      final rightClip = CrossPageBorderGeometry.clipSegmentToPageBounds(
        a: const Vec2(-(15 + spine), 400),
        b: const Vec2(15, 400),
        width: pageW,
        height: pageH,
      );
      expect(rightClip, isNotNull);
      expect(rightClip!.enterPoint, const Vec2(0.0, 400.0));
      expect(rightClip.exitPoint, const Vec2(15.0, 400.0));
    });

    test('segment entirely inside gap returns null and kinematics interpolate monotonically', () {
      final miss = CrossPageBorderGeometry.clipSegmentToPageBounds(
        a: const Vec2(100, 850),
        b: const Vec2(300, 860),
        width: 595.0,
        height: 842.0,
      );
      expect(miss, isNull);

      const s0 = PointerKinematicsSnapshot(
        surfacePos: Offset(200, 822),
        pressure: 0.4,
        tiltX: 0.1,
        tiltY: 0.2,
        timestampMicros: 1000000,
        rawPressure: 0.4,
        pressureMin: 0.0,
        pressureMax: 1.0,
      );
      const s1 = PointerKinematicsSnapshot(
        surfacePos: Offset(200, 862),
        pressure: 0.8,
        tiltX: 0.3,
        tiltY: 0.6,
        timestampMicros: 1010000,
        rawPressure: 0.8,
        pressureMin: 0.0,
        pressureMax: 1.0,
      );
      final mid = s0.lerpTo(s1, 0.5);
      expect(mid.pressure, closeTo(0.6, 1e-9));
      expect(mid.tiltX, closeTo(0.2, 1e-9));
      expect(mid.tiltY, closeTo(0.4, 1e-9));
      expect(mid.timestampMicros, 1005000);
    });
  });

  group('2. Pen cross-page handoff (vertical strip & two-page spread)', () {
    test('vertical Page 1 -> gap -> Page 2 creates 1 clean stroke per page with 0 ghost points and live activePageIndex', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final slot0 = h.viewport.layout.slots[0];
      final slot1 = h.viewport.layout.slots[1];
      final gapY = (slot0.rect.bottom + slot1.rect.top) * 0.5;

      final observedPages = <int>[];
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(200, 780)),
        h.pageToViewport(0, const Offset(200, 825)),
        h.stripToViewport(Offset(200, gapY)),
        h.pageToViewport(1, const Offset(200, 20)),
        h.pageToViewport(1, const Offset(200, 80)),
      ], onAfterStep: (_) => observedPages.add(h.notebook.currentPageIndex));

      expect(observedPages, <int>[0, 0, 0, 1, 1]);
      expect(h.notebook.currentPageIndex, 1);
      expect(p0.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);

      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);

      // Page 1 stroke ends right on the bottom border; Page 2 stroke starts on top border.
      expect(
        p0.canvasController.document.strokes.first.points.last.y,
        closeTo(p0.height, 1e-3),
      );
      expect(
        p1.canvasController.document.strokes.first.points.first.y,
        closeTo(0.0, 1e-3),
      );

      // Independent clean Undo/Redo on each page.
      p1.canvasController.undo();
      expect(p1.canvasController.document.strokeCount, 0);
      expect(p0.canvasController.document.strokeCount, 1);
      p0.canvasController.undo();
      expect(p0.canvasController.document.strokeCount, 0);
    });

    test('reverse direction (Page 2 -> Page 1) and back-and-forth (Page 1 -> Page 2 -> Page 1) stay clean', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      // Reverse: Page 2 -> gap -> Page 1.
      h.notebook.selectPage(1);
      h.sendStylusPath(<Offset>[
        h.pageToViewport(1, const Offset(180, 60)),
        h.pageToViewport(1, const Offset(180, 15)),
        h.stripToViewport(Offset(180, gapY)),
        h.pageToViewport(0, const Offset(180, 825)),
        h.pageToViewport(0, const Offset(180, 770)),
      ]);
      expect(h.notebook.currentPageIndex, 0);
      expect(p1.canvasController.document.strokeCount, 1);
      expect(p0.canvasController.document.strokeCount, 1);
      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);
      expect(
        p1.canvasController.document.strokes.first.points.last.y,
        closeTo(0.0, 1e-3),
      );
      expect(
        p0.canvasController.document.strokes.first.points.first.y,
        closeTo(p0.height, 1e-3),
      );

      // Back-and-forth in a single continuous gesture: Page 1 -> Page 2 -> Page 1.
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(300, 790)),
        h.pageToViewport(0, const Offset(300, 830)),
        h.stripToViewport(Offset(300, gapY)),
        h.pageToViewport(1, const Offset(300, 25)),
        h.pageToViewport(1, const Offset(330, 50)),
        h.pageToViewport(1, const Offset(330, 15)),
        h.stripToViewport(Offset(330, gapY)),
        h.pageToViewport(0, const Offset(330, 825)),
        h.pageToViewport(0, const Offset(330, 780)),
      ]);
      expect(h.notebook.currentPageIndex, 0);
      // Page 0: 1 (reverse) + 2 (out & return) = 3; Page 1: 1 (reverse) + 1 = 2.
      expect(p0.canvasController.document.strokeCount, 3);
      expect(p1.canvasController.document.strokeCount, 2);
      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);
    });

    test('fast jump skipping the gap and lift-in-gap both leave 0 out-of-bounds points', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      // Single move directly from Page 1 into Page 2 (no intermediate gap sample).
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(220, 810)),
        h.pageToViewport(1, const Offset(220, 30)),
      ]);
      expect(h.notebook.currentPageIndex, 1);
      expect(p0.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);
      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);

      // Lift inside the gap: closes Page 1 cleanly and creates nothing on Page 2.
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(260, 800)),
        h.pageToViewport(0, const Offset(260, 830)),
        h.stripToViewport(Offset(260, gapY)),
      ]);
      expect(p0.canvasController.document.strokeCount, 2);
      expect(p1.canvasController.document.strokeCount, 1);
      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);
    });

    test('TwoPageSpreadView hands off seamlessly Left -> Spine -> Right and Right -> Spine -> Left', () {
      final h = _SpreadHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final left = h.notebook.pages[0];
      final right = h.notebook.pages[1];
      final spineX = left.width + TwoPageSpreadCamera.spineWidth * 0.5;

      // Left -> Spine -> Right.
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(540, 300)),
        h.pageToViewport(0, const Offset(580, 300)),
        h.spreadToViewport(Offset(spineX, 300)),
        h.pageToViewport(1, const Offset(20, 300)),
        h.pageToViewport(1, const Offset(80, 300)),
      ]);
      expect(h.notebook.currentPageIndex, 1);
      expect(left.canvasController.document.strokeCount, 1);
      expect(right.canvasController.document.strokeCount, 1);
      _expectAllStrokePointsInBounds(left);
      _expectAllStrokePointsInBounds(right);
      expect(
        left.canvasController.document.strokes.first.points.last.x,
        closeTo(left.width, 1e-3),
      );
      expect(
        right.canvasController.document.strokes.first.points.first.x,
        closeTo(0.0, 1e-3),
      );

      // Right -> Spine -> Left.
      h.sendStylusPath(<Offset>[
        h.pageToViewport(1, const Offset(60, 420)),
        h.pageToViewport(1, const Offset(15, 420)),
        h.spreadToViewport(Offset(spineX, 420)),
        h.pageToViewport(0, const Offset(575, 420)),
        h.pageToViewport(0, const Offset(510, 420)),
      ]);
      expect(h.notebook.currentPageIndex, 0);
      expect(left.canvasController.document.strokeCount, 2);
      expect(right.canvasController.document.strokeCount, 2);
      _expectAllStrokePointsInBounds(left);
      _expectAllStrokePointsInBounds(right);
    });
  });

  group('3. Highlighter cross-page handoff', () {
    test('continuous highlighter sweep Page 1 -> gap -> Page 2 creates clean highlighter strokes with 0 ghost points', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.highlighter,
          highlighterWidth: 18.0,
          holdToShapeEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(250, 790)),
        h.pageToViewport(0, const Offset(250, 830)),
        h.stripToViewport(Offset(250, gapY)),
        h.pageToViewport(1, const Offset(250, 20)),
        h.pageToViewport(1, const Offset(250, 90)),
      ]);

      expect(h.notebook.currentPageIndex, 1);
      expect(p0.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);
      expect(
        p0.canvasController.document.strokes.first.style.isHighlighter,
        isTrue,
      );
      expect(
        p1.canvasController.document.strokes.first.style.isHighlighter,
        isTrue,
      );
      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);
    });
  });

  group('4. Eraser cross-page handoff (Whole-Stroke & Precision)', () {
    test('Whole-Stroke eraser erases across Page 1 -> gap -> Page 2 in one drag without premature auto-deselect', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      // Seed one horizontal stroke near Page 1 bottom and one near Page 2 top.
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(150, 800)),
        h.pageToViewport(0, const Offset(350, 800)),
      ]);
      h.sendStylusPath(<Offset>[
        h.pageToViewport(1, const Offset(150, 40)),
        h.pageToViewport(1, const Offset(350, 40)),
      ]);
      expect(p0.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);

      // Switch to Whole-Stroke eraser with eraserAutoDeselect enabled.
      h.toolState = const EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.wholeStroke,
        eraserRadius: 20.0,
        eraserAutoDeselect: true,
      );
      h.notebook.selectPage(0);

      // Single continuous drag from Page 1 across gap to Page 2.
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(250, 770)),
        h.pageToViewport(0, const Offset(250, 815)),
        h.stripToViewport(Offset(250, gapY)),
        h.pageToViewport(1, const Offset(250, 20)),
        h.pageToViewport(1, const Offset(250, 70)),
      ]);

      expect(h.notebook.currentPageIndex, 1);
      expect(p0.canvasController.document.strokeCount, 0);
      expect(p1.canvasController.document.strokeCount, 0);
      expect(p0.canvasController.eraserCursor, isNull);
      expect(p1.canvasController.eraserCursor, isNull);
      // Auto-deselect fires ONCE on final lift, never mid-drag on Page 1 exit.
      expect(h.eraseAutoDeselectCount, 1);

      // Undo restores each page cleanly.
      p0.canvasController.undo();
      p1.canvasController.undo();
      expect(p0.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);
    });

    test('Precision eraser splits/erases strokes continuously across Page 1 -> gap -> Page 2', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      // Draw long multi-point horizontal strokes on both pages so precision
      // eraser carves out the center and splits each into 2 fragments.
      h.sendStylusPath(<Offset>[
        for (var x = 100.0; x <= 400.0; x += 20.0)
          h.pageToViewport(0, Offset(x, 800)),
      ]);
      h.sendStylusPath(<Offset>[
        for (var x = 100.0; x <= 400.0; x += 20.0)
          h.pageToViewport(1, Offset(x, 40)),
      ]);
      expect(p0.canvasController.document.strokeCount, 1);
      expect(p1.canvasController.document.strokeCount, 1);

      h.toolState = const EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.precision,
        eraserRadius: 22.0,
      );
      h.notebook.selectPage(0);

      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(250, 770)),
        h.pageToViewport(0, const Offset(250, 825)),
        h.stripToViewport(Offset(250, gapY)),
        h.pageToViewport(1, const Offset(250, 15)),
        h.pageToViewport(1, const Offset(250, 75)),
      ]);

      expect(h.notebook.currentPageIndex, 1);
      // Both horizontal strokes were cleanly split in two by precision erasing.
      expect(p0.canvasController.document.strokeCount, 2);
      expect(p1.canvasController.document.strokeCount, 2);
      _expectAllStrokePointsInBounds(p0);
      _expectAllStrokePointsInBounds(p1);
    });

    test('TwoPageSpreadView erases seamlessly across Left -> Spine -> Right in one drag', () {
      final h = _SpreadHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(h.dispose);

      final left = h.notebook.pages[0];
      final right = h.notebook.pages[1];
      final spineX = left.width + TwoPageSpreadCamera.spineWidth * 0.5;

      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(550, 260)),
        h.pageToViewport(0, const Offset(550, 380)),
      ]);
      h.sendStylusPath(<Offset>[
        h.pageToViewport(1, const Offset(45, 260)),
        h.pageToViewport(1, const Offset(45, 380)),
      ]);
      expect(left.canvasController.document.strokeCount, 1);
      expect(right.canvasController.document.strokeCount, 1);

      h.toolState = const EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.wholeStroke,
        eraserRadius: 20.0,
      );
      h.notebook.selectPage(0);

      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(520, 320)),
        h.pageToViewport(0, const Offset(575, 320)),
        h.spreadToViewport(Offset(spineX, 320)),
        h.pageToViewport(1, const Offset(20, 320)),
        h.pageToViewport(1, const Offset(75, 320)),
      ]);

      expect(h.notebook.currentPageIndex, 1);
      expect(left.canvasController.document.strokeCount, 0);
      expect(right.canvasController.document.strokeCount, 0);
    });
  });

  group('5. Laser pointer cross-page handoff', () {
    test('continuous laser drag Page 1 -> gap -> Page 2 updates trail on Page 2 without freezing on Page 1', () {
      final h = _StripHarness(
        toolState: const EditorToolState(activeMode: EditorActiveMode.laser),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(200, 780)),
        h.pageToViewport(0, const Offset(200, 820)),
        h.stripToViewport(Offset(200, gapY)),
        h.pageToViewport(1, const Offset(200, 25)),
        h.pageToViewport(1, const Offset(200, 90)),
      ]);

      expect(h.notebook.currentPageIndex, 1);
      expect(p0.canvasController.laserSamples, isNotEmpty);
      expect(p1.canvasController.laserSamples, isNotEmpty);
      _expectAllLaserSamplesInBounds(p0);
      _expectAllLaserSamplesInBounds(p1);
      expect(p1.canvasController.laserSamples.first.isBreak, isTrue);
      expect(
        p1.canvasController.laserSamples.last.position.y,
        closeTo(90.0, 1e-3),
      );
    });

    test(
      'TwoPageSpreadView laser transfers trail across spine from Left to Right',
      () {
        final h = _SpreadHarness(
          toolState: const EditorToolState(activeMode: EditorActiveMode.laser),
        );
        addTearDown(h.dispose);

        final left = h.notebook.pages[0];
        final right = h.notebook.pages[1];
        final spineX = left.width + TwoPageSpreadCamera.spineWidth * 0.5;

        h.sendStylusPath(<Offset>[
          h.pageToViewport(0, const Offset(540, 350)),
          h.pageToViewport(0, const Offset(580, 350)),
          h.spreadToViewport(Offset(spineX, 350)),
          h.pageToViewport(1, const Offset(20, 350)),
          h.pageToViewport(1, const Offset(80, 350)),
        ]);

        expect(h.notebook.currentPageIndex, 1);
        expect(left.canvasController.laserSamples, isNotEmpty);
        expect(right.canvasController.laserSamples, isNotEmpty);
        _expectAllLaserSamplesInBounds(left);
        _expectAllLaserSamplesInBounds(right);
      },
    );
  });

  group('6. Multi-page PointerHover cursor resolution', () {
    test('PointerHover across Page 1 -> gap -> Page 2 updates target page and cursor for Pen, Highlighter, Eraser, Lasso, and Laser', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
        ),
      );
      addTearDown(h.dispose);

      final p0 = h.notebook.pages[0];
      final p1 = h.notebook.pages[1];
      final gapY =
          (h.viewport.layout.slots[0].rect.bottom +
              h.viewport.layout.slots[1].rect.top) *
          0.5;

      void sendHover(Offset vpPos) {
        h.clockMicros += 10000;
        h.router.handlePointerHover(
          PointerHoverEvent(
            pointer: 77,
            kind: PointerDeviceKind.stylus,
            position: vpPos,
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
      }

      // 1. Proportional viewport-overlay hover tools: Pen, Highlighter, Lasso, Laser.
      final overlayTools = <(EditorActiveMode, ToolHoverCursorKind)>[
        (EditorActiveMode.ballpoint, ToolHoverCursorKind.pen),
        (EditorActiveMode.highlighter, ToolHoverCursorKind.highlighter),
        (EditorActiveMode.lasso, ToolHoverCursorKind.lasso),
        (EditorActiveMode.laser, ToolHoverCursorKind.laser),
      ];
      for (final (mode, expectedKind) in overlayTools) {
        h.toolState = EditorToolState(activeMode: mode);

        sendHover(h.pageToViewport(0, const Offset(220, 780)));
        expect(h.router.hoveredPageIndex, 0);
        expect(h.router.toolHoverListenable.value?.kind, expectedKind);
        expect(h.router.toolHoverListenable.value?.pageIndex, 0);

        // Moving into the gap clears hover cleanly (no stuck cursor).
        sendHover(h.stripToViewport(Offset(220, gapY)));
        expect(h.router.hoveredPageIndex, isNull);
        expect(h.router.toolHoverListenable.value, isNull);

        // Entering Page 2 resolves target page 1 dynamically.
        sendHover(h.pageToViewport(1, const Offset(220, 60)));
        expect(h.router.hoveredPageIndex, 1);
        expect(h.router.toolHoverListenable.value?.kind, expectedKind);
        expect(h.router.toolHoverListenable.value?.pageIndex, 1);
      }

      // 2. Eraser hover clears Page 1 in gap and activates cleanly on Page 2.
      h.toolState = const EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserRadius: 16.0,
      );
      sendHover(h.pageToViewport(0, const Offset(220, 810)));
      expect(h.router.hoveredPageIndex, 0);
      expect(p0.canvasController.eraserCursor, isNotNull);
      expect(p1.canvasController.eraserCursor, isNull);

      sendHover(h.stripToViewport(Offset(220, gapY)));
      expect(h.router.hoveredPageIndex, isNull);
      expect(p0.canvasController.eraserCursor, isNull);
      expect(p1.canvasController.eraserCursor, isNull);

      sendHover(h.pageToViewport(1, const Offset(220, 45)));
      expect(h.router.hoveredPageIndex, 1);
      expect(p0.canvasController.eraserCursor, isNull);
      expect(p1.canvasController.eraserCursor, isNotNull);
      expect(p1.canvasController.eraserCursor!.y, closeTo(45.0, 1e-3));
    });

    test('TwoPageSpreadView PointerHover switches target page cleanly across spine', () {
      final h = _SpreadHarness(
        toolState: const EditorToolState(activeMode: EditorActiveMode.laser),
      );
      addTearDown(h.dispose);

      final spineX =
          h.notebook.pages[0].width + TwoPageSpreadCamera.spineWidth * 0.5;

      h.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 88,
          kind: PointerDeviceKind.stylus,
          position: h.pageToViewport(0, const Offset(520, 300)),
        ),
      );
      expect(h.router.hoveredPageIndex, 0);
      expect(
        h.router.toolHoverListenable.value?.kind,
        ToolHoverCursorKind.laser,
      );
      expect(h.router.toolHoverListenable.value?.pageIndex, 0);

      h.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 88,
          kind: PointerDeviceKind.stylus,
          position: h.spreadToViewport(Offset(spineX, 300)),
        ),
      );
      expect(h.router.hoveredPageIndex, isNull);
      expect(h.router.toolHoverListenable.value, isNull);

      h.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 88,
          kind: PointerDeviceKind.stylus,
          position: h.pageToViewport(1, const Offset(50, 300)),
        ),
      );
      expect(h.router.hoveredPageIndex, 1);
      expect(
        h.router.toolHoverListenable.value?.kind,
        ToolHoverCursorKind.laser,
      );
      expect(h.router.toolHoverListenable.value?.pageIndex, 1);
    });
  });

  group(
    '7. Single-page tool clamping (Shapes, Study Tape, Lasso draw, SpaceCut)',
    () {
      test('Shape drag past Page 1 border stays anchored on Page 1 with bounds clamped within [0..pageW, 0..pageH]', () {
        final h = _StripHarness(
          toolState: const EditorToolState(
            activeMode: EditorActiveMode.shape,
            selectedShapeKind: PresetShapeKind.square,
          ),
        );
        addTearDown(h.dispose);

        final p0 = h.notebook.pages[0];
        final p1 = h.notebook.pages[1];

        final ptr = h.nextPointer();
        h.router.handlePointerDown(
          PointerDownEvent(
            pointer: ptr,
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryButton,
            position: h.pageToViewport(0, const Offset(120, 720)),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.clockMicros += 10000;
        h.router.handlePointerMove(
          PointerMoveEvent(
            pointer: ptr,
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryButton,
            position: h.pageToViewport(1, const Offset(320, 150)),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );

        final preview = p0.canvasController.activeShapePreview;
        expect(preview, isNotNull);
        expect(preview!.x, inInclusiveRange(0.0, p0.width));
        expect(preview.y, inInclusiveRange(0.0, p0.height));
        expect(preview.x + preview.width, lessThanOrEqualTo(p0.width + 1e-6));
        expect(preview.y + preview.height, lessThanOrEqualTo(p0.height + 1e-6));

        h.clockMicros += 10000;
        h.router.handlePointerUp(
          PointerUpEvent(
            pointer: ptr,
            kind: PointerDeviceKind.stylus,
            buttons: 0,
            position: h.pageToViewport(1, const Offset(320, 150)),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );

        expect(h.notebook.currentPageIndex, 0);
        expect(p0.objects.length, 1);
        expect(p1.objects, isEmpty);
        final shape = p0.objects.first as ShapePageObject;
        expect(shape.x, inInclusiveRange(0.0, p0.width));
        expect(shape.y, inInclusiveRange(0.0, p0.height));
        expect(shape.x + shape.width, lessThanOrEqualTo(p0.width + 1e-6));
        expect(shape.y + shape.height, lessThanOrEqualTo(p0.height + 1e-6));
      });

      test(
        'Study Tape spawn and object drag stay clamped inside Page 1 bounds',
        () {
          final h = _StripHarness(
            toolState: const EditorToolState(
              activeMode: EditorActiveMode.studyTape,
            ),
          );
          addTearDown(h.dispose);

          final p0 = h.notebook.pages[0];
          final p1 = h.notebook.pages[1];

          // Tap right near Page 1's bottom-right corner.
          final tapVp = h.pageToViewport(
            0,
            Offset(p0.width - 5, p0.height - 5),
          );
          final ptr = h.nextPointer();
          h.router.handlePointerDown(
            PointerDownEvent(
              pointer: ptr,
              kind: PointerDeviceKind.stylus,
              buttons: kPrimaryButton,
              position: tapVp,
              timeStamp: Duration(microseconds: h.clockMicros),
            ),
          );
          h.clockMicros += 10000;
          h.router.handlePointerUp(
            PointerUpEvent(
              pointer: ptr,
              kind: PointerDeviceKind.stylus,
              buttons: 0,
              position: tapVp,
              timeStamp: Duration(microseconds: h.clockMicros),
            ),
          );

          expect(p0.objects.length, 1);
          expect(p1.objects, isEmpty);
          final tape = p0.objects.first as TapePageObject;
          expect(tape.x, inInclusiveRange(0.0, p0.width - tape.width));
          expect(tape.y, inInclusiveRange(0.0, p0.height - tape.height));

          // Dragging the tape far past Page 1's bottom edge keeps it reachable on Page 1.
          final moved = PageObjectItemGeometry.applyMoveDelta(
            object: tape,
            localDelta: const Offset(400, 600),
            isWhiteboard: false,
            pageWidth: p0.width,
            pageHeight: p0.height,
          );
          expect(
            moved.x,
            inInclusiveRange(
              0.0,
              p0.width - PageObjectItemGeometry.pageEdgeMarginPx,
            ),
          );
          expect(
            moved.y,
            inInclusiveRange(
              0.0,
              p0.height - PageObjectItemGeometry.pageEdgeMarginPx,
            ),
          );
        },
      );

      test('Lasso freehand draw clamps inside Page 1 while SpaceCut stays anchored on Page 1', () {
        final h = _StripHarness(
          toolState: const EditorToolState(
            activeMode: EditorActiveMode.lasso,
            lassoMode: LassoMode.freehand,
          ),
        );
        addTearDown(h.dispose);

        final p0 = h.notebook.pages[0];
        final ptr = h.nextPointer();
        h.router.handlePointerDown(
          PointerDownEvent(
            pointer: ptr,
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryButton,
            position: h.pageToViewport(0, const Offset(200, 790)),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.clockMicros += 10000;
        h.router.handlePointerMove(
          PointerMoveEvent(
            pointer: ptr,
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryButton,
            position: h.pageToViewport(1, const Offset(260, 120)),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );

        expect(p0.canvasController.lassoTrail, isNotEmpty);
        for (final pt in p0.canvasController.lassoTrail) {
          expect(pt.x, inInclusiveRange(0.0, p0.width));
          expect(pt.y, inInclusiveRange(0.0, p0.height));
        }
        expect(h.notebook.currentPageIndex, 0);

        h.router.handlePointerCancel(
          PointerCancelEvent(
            pointer: ptr,
            kind: PointerDeviceKind.stylus,
            position: h.pageToViewport(1, const Offset(260, 120)),
          ),
        );

        // SpaceCut remains strictly anchored to Page 1.
        h.toolState = const EditorToolState(
          activeMode: EditorActiveMode.insertSpace,
        );
        h.sendStylusPath(<Offset>[
          h.pageToViewport(0, const Offset(200, 750)),
          h.pageToViewport(1, const Offset(200, 100)),
        ]);
        expect(h.notebook.currentPageIndex, 0);
      });
    },
  );

  group('8. Whiteboard & single-page non-regression', () {
    test('infinite Whiteboard preserves negative and unbounded stroke & shape coordinates without clamping', () {
      final h = _StripHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
        notebookType: NotebookType.whiteboard,
      );
      addTearDown(h.dispose);

      final wb = h.notebook.pages.first;
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(-320, -180)),
        h.pageToViewport(0, const Offset(1400, 1150)),
      ]);
      expect(wb.canvasController.document.strokeCount, 1);
      final pts = wb.canvasController.document.strokes.first.points;
      expect(pts.first.x, lessThan(-250.0));
      expect(pts.first.y, lessThan(-120.0));
      expect(pts.last.x, greaterThan(1200.0));
      expect(pts.last.y, greaterThan(1000.0));

      // Unbounded Whiteboard shape also stays unclamped.
      h.toolState = const EditorToolState(
        activeMode: EditorActiveMode.shape,
        selectedShapeKind: PresetShapeKind.square,
      );
      h.sendStylusPath(<Offset>[
        h.pageToViewport(0, const Offset(-200, -150)),
        h.pageToViewport(0, const Offset(1200, 980)),
      ]);
      expect(wb.objects.length, 1);
      final shape = wb.objects.first as ShapePageObject;
      expect(shape.x, lessThan(-100.0));
      expect(shape.y, lessThan(-100.0));
      expect(shape.x + shape.width, greaterThan(1100.0));
    });
  });
}
