// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/domain/stylus_gesture_policy.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:material_ui/material_ui.dart';

const EditorToolState _kLassoToolState = EditorToolState(
  activeMode: EditorActiveMode.lasso,
  lassoMode: LassoMode.freehand,
  holdToShapeEnabled: false,
  scribbleToEraseEnabled: false,
);

Stroke _makeStroke(String id, {double dx = 0.0, double dy = 0.0}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
  ),
  points: <StrokePoint>[
    StrokePoint(x: 100 + dx, y: 120 + dy, pressure: 0.6, timestampMicros: 0),
    StrokePoint(
      x: 220 + dx,
      y: 120 + dy,
      pressure: 0.6,
      timestampMicros: 16000,
    ),
    StrokePoint(
      x: 220 + dx,
      y: 180 + dy,
      pressure: 0.6,
      timestampMicros: 32000,
    ),
  ],
);

void _dragLasso({
  required EditorPageSession page,
  required Vec2 from,
  required Vec2 to,
  int pointerId = 1,
}) {
  final cc = page.canvasController;
  cc.startPointer(
    pointerId: pointerId,
    pagePos: from,
    pressure: 0.6,
    hasHardwarePressure: false,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: 1000,
    kind: PointerDeviceKind.stylus,
    toolState: _kLassoToolState,
    zoom: 1.0,
  );
  cc.updatePointer(
    pointerId: pointerId,
    pagePos: to,
    pressure: 0.6,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: 17000,
    kind: PointerDeviceKind.stylus,
  );
  cc.endPointer(
    pointerId: pointerId,
    pagePos: to,
    pressure: 0.6,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: 33000,
  );
}

void _rotateSelectionBy({
  required EditorPageSession page,
  required double deltaRadians,
  int pointerId = 10,
}) {
  final obb = page.canvasController.advancedLassoSelection.orientedBox!;
  final handleStart = obb.handlePosition(LassoHandleKind.rotateStem, zoom: 1.0);
  final pivot = obb.center;
  final rel = handleStart - pivot;
  final cosD = math.cos(deltaRadians);
  final sinD = math.sin(deltaRadians);
  final handleEnd = Vec2(
    pivot.x + rel.x * cosD - rel.y * sinD,
    pivot.y + rel.x * sinD + rel.y * cosD,
  );
  _dragLasso(
    page: page,
    from: handleStart,
    to: handleEnd,
    pointerId: pointerId,
  );
}

final class _StripRouterHarness {
  _StripRouterHarness({EditorToolState? toolState})
    : toolState =
          toolState ??
          const EditorToolState(
            activeMode: EditorActiveMode.fountainPen,
            rejectTouchForDrawing: true,
            palmCooldownMs: kDefaultPalmCooldownMs,
            multiFingerUndoRedoEnabled: true,
            holdToShapeEnabled: false,
            scribbleToEraseEnabled: false,
          ) {
    notebook = NotebookEditorController();
    notebook.addBlankPage();
    notebook.selectPage(0);

    viewport = ViewportController()
      ..updateLayout(notebook.pages, PageScrollDirection.vertical)
      ..updateViewportSize(const Size(1200, 900))
      ..fitPageToViewport(0, ignoreLock: true);

    router = InputRouter(
      viewport: viewport,
      notebook: notebook,
      readToolState: () => this.toolState,
      readSelectedObjectId: () => null,
      nowMicros: () => clockMicros,
      onMultiFingerUndo: () {
        undoCallCount++;
        notebook.currentPage.canvasController.undo();
      },
      onMultiFingerRedo: () {
        redoCallCount++;
        notebook.currentPage.canvasController.redo();
      },
    );
  }

  late final NotebookEditorController notebook;
  late final ViewportController viewport;
  late final InputRouter router;
  EditorToolState toolState;
  int clockMicros = 1000000;
  int _nextPointerId = 1;
  int undoCallCount = 0;
  int redoCallCount = 0;

  int nextPointer() => _nextPointerId++;

  void advanceMs(int ms) => clockMicros += ms * 1000;

  Offset pageToViewport(Offset pagePt) {
    final slot = viewport.layout.slots.first;
    final strip = ViewportController.pageToStrip(
      Vec2(pagePt.dx, pagePt.dy),
      slot,
    );
    return viewport.stripToViewport(strip);
  }

  void drawStylusStroke({
    Offset startPage = const Offset(150, 200),
    Offset endPage = const Offset(280, 200),
  }) {
    final ptr = nextPointer();
    final start = pageToViewport(startPage);
    final mid = pageToViewport(Offset.lerp(startPage, endPage, 0.5)!);
    final end = pageToViewport(endPage);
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
    advanceMs(12);
    router.handlePointerMove(
      PointerMoveEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        position: mid,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    advanceMs(12);
    router.handlePointerMove(
      PointerMoveEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        position: end,
        pressure: 0.6,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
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
        pointer: nextPointer(),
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

  int get strokeCount =>
      notebook.currentPage.canvasController.document.strokeCount;

  void dispose() {
    router.dispose();
    viewport.dispose();
    notebook.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Universal LassoOrientedBox — all 5 selection types & operations', () {
    test('1 stroke rotated twice consecutively (30° then +45°) retains 75° OBB with coherent center and dimensions', () {
      final page = EditorPageSession(
        id: 'p_single_stroke',
        initialStrokes: <Stroke>[_makeStroke('s1')],
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.setLassoSelection(strokeIds: const <String>['s1']);
      final initialObb = cc.advancedLassoSelection.orientedBox;
      expect(initialObb, isNotNull);
      expect(initialObb!.rotationRadians, closeTo(0.0, 1e-6));
      final initCenter = initialObb.center;
      final initW = initialObb.unrotatedBounds.width;
      final initH = initialObb.unrotatedBounds.height;

      // First rotation: +30°.
      _rotateSelectionBy(
        page: page,
        deltaRadians: 30.0 * math.pi / 180.0,
        pointerId: 11,
      );
      final obb30 = cc.advancedLassoSelection.orientedBox!;
      expect(obb30.rotationRadians, closeTo(30.0 * math.pi / 180.0, 1e-5));
      expect(obb30.center.x, closeTo(initCenter.x, 1e-3));
      expect(obb30.center.y, closeTo(initCenter.y, 1e-3));
      expect(obb30.unrotatedBounds.width, closeTo(initW, 1e-3));
      expect(obb30.unrotatedBounds.height, closeTo(initH, 1e-3));

      // Second consecutive rotation: +45° -> cumulative 75°.
      _rotateSelectionBy(
        page: page,
        deltaRadians: 45.0 * math.pi / 180.0,
        pointerId: 12,
      );
      final obb75 = cc.advancedLassoSelection.orientedBox!;
      expect(obb75.rotationRadians, closeTo(75.0 * math.pi / 180.0, 1e-5));
      expect(obb75.center.x, closeTo(initCenter.x, 1e-3));
      expect(obb75.center.y, closeTo(initCenter.y, 1e-3));
      expect(obb75.unrotatedBounds.width, closeTo(initW, 1e-3));
      expect(obb75.unrotatedBounds.height, closeTo(initH, 1e-3));
    });

    test('N strokes rotated, dragged, and corner-resized preserve oriented OBB at every step and Undo/Redo cleanly', () {
      final page = EditorPageSession(
        id: 'p_multi_stroke',
        initialStrokes: <Stroke>[
          _makeStroke('s1'),
          _makeStroke('s2', dx: 40, dy: 90),
        ],
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.setLassoSelection(strokeIds: const <String>['s1', 's2']);
      final obb0 = cc.advancedLassoSelection.orientedBox!;
      expect(obb0.rotationRadians, closeTo(0.0, 1e-6));
      final w0 = obb0.unrotatedBounds.width;
      final h0 = obb0.unrotatedBounds.height;

      // 1. Rotate +30°.
      _rotateSelectionBy(
        page: page,
        deltaRadians: 30.0 * math.pi / 180.0,
        pointerId: 21,
      );
      final obbRot = cc.advancedLassoSelection.orientedBox!;
      expect(obbRot.rotationRadians, closeTo(30.0 * math.pi / 180.0, 1e-5));
      expect(obbRot.unrotatedBounds.width, closeTo(w0, 1e-3));
      expect(obbRot.unrotatedBounds.height, closeTo(h0, 1e-3));

      // 2. Drag by (+50, +35) -> center translates, orientation & size unchanged.
      final dragStart = obbRot.center;
      final dragEnd = dragStart + const Vec2(50, 35);
      _dragLasso(page: page, from: dragStart, to: dragEnd, pointerId: 22);
      final obbMoved = cc.advancedLassoSelection.orientedBox!;
      expect(obbMoved.rotationRadians, closeTo(30.0 * math.pi / 180.0, 1e-5));
      expect(obbMoved.center.x, closeTo(obbRot.center.x + 50.0, 1e-2));
      expect(obbMoved.center.y, closeTo(obbRot.center.y + 35.0, 1e-2));
      expect(obbMoved.unrotatedBounds.width, closeTo(w0, 1e-3));
      expect(obbMoved.unrotatedBounds.height, closeTo(h0, 1e-3));

      // 3. Corner resize along rotated diagonal -> orientation stays 30°, size grows.
      final brHandle = obbMoved.handlePosition(
        LassoHandleKind.bottomRight,
        zoom: 1.0,
      );
      final tlHandle = obbMoved.handlePosition(
        LassoHandleKind.topLeft,
        zoom: 1.0,
      );
      final diag = brHandle - tlHandle;
      final resizeTarget = tlHandle + diag * 1.35;
      _dragLasso(page: page, from: brHandle, to: resizeTarget, pointerId: 23);
      final obbResized = cc.advancedLassoSelection.orientedBox!;
      expect(obbResized.rotationRadians, closeTo(30.0 * math.pi / 180.0, 1e-5));
      expect(obbResized.unrotatedBounds.width, greaterThan(w0 * 1.25));
      expect(obbResized.unrotatedBounds.height, greaterThan(h0 * 1.25));

      // 4. Undo all 3 operations -> restores exact original stroke bounds.
      final resizedBounds = cc.document.strokeById('s1')!.bounds;
      cc.undo();
      cc.undo();
      cc.undo();
      expect(
        cc.document.strokeById('s1')!.bounds.left,
        closeTo(_makeStroke('s1').bounds.left, 1e-3),
      );
      cc.redo();
      cc.redo();
      cc.redo();
      expect(
        cc.document.strokeById('s1')!.bounds.left,
        closeTo(resizedBounds.left, 1e-3),
      );
    });

    test('Multiple PageObjects (TextBox + Shape) rotated 3 consecutive times stay compact & oriented without AABB inflation', () {
      const textBox = TextPageObject(
        id: 'multi_tb',
        x: 120,
        y: 160,
        width: 140,
        height: 60,
        text: 'Formula',
      );
      const shape = ShapePageObject(
        id: 'multi_shape',
        shapeKind: PresetShapeKind.triangle,
        x: 280,
        y: 150,
        width: 100,
        height: 80,
      );
      final page = EditorPageSession(
        id: 'p_multi_obj',
        initialObjects: const <PageObject>[textBox, shape],
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.setLassoSelection(
        objectIds: const <String>['multi_tb', 'multi_shape'],
      );
      final obb0 = cc.advancedLassoSelection.orientedBox!;
      expect(obb0.rotationRadians, closeTo(0.0, 1e-6));
      final w0 = obb0.unrotatedBounds.width; // 380 - 120 = 260
      final h0 = obb0.unrotatedBounds.height; // 230 - 150 = 80
      final c0 = obb0.center;

      // 3 consecutive rotations: +30° -> +30° -> +30° (cumulative 90°).
      for (var step = 1; step <= 3; step++) {
        _rotateSelectionBy(
          page: page,
          deltaRadians: 30.0 * math.pi / 180.0,
          pointerId: 30 + step,
        );
        final obb = cc.advancedLassoSelection.orientedBox!;
        expect(
          obb.rotationRadians,
          closeTo(step * 30.0 * math.pi / 180.0, 1e-4),
        );
        expect(obb.center.x, closeTo(c0.x, 1e-2));
        expect(obb.center.y, closeTo(c0.y, 1e-2));
        // Compact OBB dimensions stay 260 x 80 (never inflated AABB!).
        expect(obb.unrotatedBounds.width, closeTo(w0, 1e-2));
        expect(obb.unrotatedBounds.height, closeTo(h0, 1e-2));

        // Rotation handle hit-test succeeds at exact rotated stem tip.
        final stemPos = obb.handlePosition(
          LassoHandleKind.rotateStem,
          zoom: 1.0,
        );
        expect(
          LassoSelectionGeometry.hitTestHandle(
            selection: cc.advancedLassoSelection,
            pagePos: stemPos,
            zoom: 1.0,
          ),
          LassoHandleKind.rotateStem,
        );
      }
    });

    test('Mixed selection (strokes + StickyNote + Shape) supports rotation, drag, resize, duplicate, cross-page transfer, and Undo/Redo', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      notebook.addBlankPage();
      notebook.addBlankPage();
      notebook.selectPage(0);

      final p0 = notebook.pages[0];
      final p1 = notebook.pages[1];
      p0.canvasController.hydrateInitialStrokes(<Stroke>[
        _makeStroke('mix_s1', dx: 20, dy: 40),
      ]);
      p0.addObject(
        const StickyNotePageObject(
          id: 'mix_sticky',
          x: 130,
          y: 260,
          width: 110,
          height: 90,
          text: 'Note',
        ),
      );
      p0.addObject(
        const ShapePageObject(
          id: 'mix_rect',
          shapeKind: PresetShapeKind.triangle,
          x: 270,
          y: 250,
          width: 90,
          height: 80,
        ),
      );

      final cc0 = p0.canvasController;
      cc0.setLassoSelection(
        strokeIds: const <String>['mix_s1'],
        objectIds: const <String>['mix_sticky', 'mix_rect'],
      );
      final obb0 = cc0.advancedLassoSelection.orientedBox!;
      final w0 = obb0.unrotatedBounds.width;
      final h0 = obb0.unrotatedBounds.height;

      // Rotate +45°.
      _rotateSelectionBy(
        page: p0,
        deltaRadians: 45.0 * math.pi / 180.0,
        pointerId: 41,
      );
      final obb45 = cc0.advancedLassoSelection.orientedBox!;
      expect(obb45.rotationRadians, closeTo(45.0 * math.pi / 180.0, 1e-4));
      expect(obb45.unrotatedBounds.width, closeTo(w0, 1e-2));
      expect(obb45.unrotatedBounds.height, closeTo(h0, 1e-2));

      // Drag on same page -> preserves 45° OBB.
      _dragLasso(
        page: p0,
        from: obb45.center,
        to: obb45.center + const Vec2(24, -18),
        pointerId: 42,
      );
      expect(
        cc0.advancedLassoSelection.orientedBox!.rotationRadians,
        closeTo(45.0 * math.pi / 180.0, 1e-4),
      );

      // Corner resize -> preserves 45° OBB while scaling.
      final obbPreResize = cc0.advancedLassoSelection.orientedBox!;
      final tr = obbPreResize.handlePosition(
        LassoHandleKind.topRight,
        zoom: 1.0,
      );
      final bl = obbPreResize.handlePosition(
        LassoHandleKind.bottomLeft,
        zoom: 1.0,
      );
      _dragLasso(page: p0, from: tr, to: bl + (tr - bl) * 1.15, pointerId: 43);
      expect(
        cc0.advancedLassoSelection.orientedBox!.rotationRadians,
        closeTo(45.0 * math.pi / 180.0, 1e-4),
      );

      // Duplicate -> selects duplicates with same 45° OBB.
      expect(cc0.duplicateLassoSelection(), isTrue);
      expect(
        cc0.advancedLassoSelection.orientedBox!.rotationRadians,
        closeTo(45.0 * math.pi / 180.0, 1e-4),
      );

      // Cross-page transfer to page 1 -> target selection preserves 45° OBB.
      final transferred = notebook.transferLassoSelectionAcrossPages(
        sourcePageIndex: 0,
        targetPageIndex: 1,
        targetOffset: const Vec2(0, 0),
      );
      expect(transferred, isTrue);
      final targetSel = p1.canvasController.advancedLassoSelection;
      expect(targetSel.strokeIds.length, 1);
      expect(targetSel.objectIds.length, 2);
      expect(targetSel.orientedBox, isNotNull);
      expect(
        targetSel.orientedBox!.rotationRadians,
        closeTo(45.0 * math.pi / 180.0, 1e-4),
      );

      // Undo on target page removes transferred items; Redo restores them.
      p1.canvasController.undo();
      expect(p1.canvasController.document.strokeCount, 0);
      expect(p1.objects, isEmpty);
      p1.canvasController.redo();
      expect(p1.canvasController.document.strokeCount, 1);
      expect(p1.objects.length, 2);
    });

    test('Single PageObject OBB covers every subtype & LassoObbFitter handles horizontal/vertical flips', () {
      final objects = <PageObject>[
        const StickyNotePageObject(
          id: 'o_sticky',
          x: 60,
          y: 60,
          width: 100,
          height: 80,
          rotationRadians: 0.35,
        ),
        const TextPageObject(
          id: 'o_text',
          x: 200,
          y: 60,
          width: 120,
          height: 50,
          rotationRadians: -0.4,
        ),
        const ShapePageObject(
          id: 'o_shape',
          shapeKind: PresetShapeKind.triangle,
          x: 360,
          y: 60,
          width: 90,
          height: 90,
          rotationRadians: 0.5,
        ),
        const ImagePageObject(
          id: 'o_img',
          x: 60,
          y: 200,
          width: 120,
          height: 90,
          imageRelPath: 'assets/sample.png',
          rotationRadians: 0.25,
        ),
        const InternalLinkPageObject(
          id: 'o_link',
          x: 220,
          y: 200,
          width: 140,
          height: 36,
          targetPageId: 'p2',
          targetPageIndex: 1,
          label: 'Page 2',
          rotationRadians: -0.2,
        ),
        const TapePageObject(
          id: 'o_tape',
          x: 60,
          y: 340,
          width: 140,
          height: 32,
          rotationRadians: 0.6,
        ),
      ];
      final page = EditorPageSession(
        id: 'p_all_subtypes',
        initialObjects: objects,
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      for (final obj in objects) {
        cc.setLassoSelection(objectIds: <String>[obj.id]);
        final obb = cc.advancedLassoSelection.orientedBox;
        expect(obb, isNotNull);
        expect(obb!.rotationRadians, closeTo(obj.rotationRadians, 1e-6));
        expect(obb.unrotatedBounds, equals(obj.bounds));
      }

      // Reflection/flip preserves mirrored angle cleanly without 0° reset.
      const theta = 30.0 * math.pi / 180.0;
      final hFlip = Transform2D.scaleAround(-1.0, 1.0, const Vec2(200, 200));
      final vFlip = Transform2D.scaleAround(1.0, -1.0, const Vec2(200, 200));
      expect(
        LassoObbFitter.nextRotationForTransform(theta, hFlip),
        closeTo(-theta, 1e-6),
      );
      expect(
        LassoObbFitter.nextRotationForTransform(theta, vFlip),
        closeTo(-theta, 1e-6),
      );
    });
  });

  group('Zero phantom Undos during & after pinch-zoom', () {
    test('Real-video sequence: stylus stroke -> 40ms 1st finger held -> 30ms 2nd finger -> fast pinch out/in -> lift -> wait 1000ms => 0 Undos', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);

      h.drawStylusStroke();
      expect(h.strokeCount, 1);
      final scale0 = h.viewport.scale;

      // 40 ms after stylus lift: 1st finger lands (held).
      h.advanceMs(40);
      final f1 = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(520, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // 30 ms later: 2nd finger lands -> instant promotion.
      h.advanceMs(30);
      final f2 = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(640, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // Fast pinch-out then pinch-in (completes well under 300 ms!).
      h.advanceMs(16);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(660, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, greaterThan(scale0 * 1.1));

      h.advanceMs(16);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(514, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(646, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // Lift both fingers (total gesture duration ~100 ms < 300 ms!).
      h.advanceMs(16);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(514, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(12);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(646, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // Wait 1000 ms (covering any potential pending timer/hover activity).
      h.advanceMs(1000);
      h.sendStylusHover(h.pageToViewport(const Offset(240, 260)));

      expect(h.undoCallCount, 0);
      expect(h.strokeCount, 1);
      expect(h.notebook.currentPage.canvasController.canRedo, isFalse);
    });

    test('5 consecutive write -> fast pinch -> lift -> wait cycles with continuous stylus PointerHover => 0 Undos, 0 stalls, 0 scale spikes', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);
      final hoverBase = h.pageToViewport(const Offset(250, 260));

      for (var cycle = 0; cycle < 5; cycle++) {
        h.drawStylusStroke(
          startPage: Offset(120, 140.0 + cycle * 40.0),
          endPage: Offset(260, 140.0 + cycle * 40.0),
        );
        expect(h.strokeCount, cycle + 1);

        final scaleBefore = h.viewport.scale;
        h.advanceMs(35);
        h.sendStylusHover(hoverBase + Offset(cycle * 3.0, 0));

        final f1 = h.nextPointer();
        final f2 = h.nextPointer();
        h.router.handlePointerDown(
          PointerDownEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(520, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.advanceMs(15);
        h.sendStylusHover(hoverBase + Offset(cycle * 3.0 + 1, 0));
        h.advanceMs(15);
        h.router.handlePointerDown(
          PointerDownEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(640, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );

        var prevScale = scaleBefore;
        for (var step = 1; step <= 4; step++) {
          h.advanceMs(16);
          h.sendStylusHover(hoverBase + Offset(step * 2.0, 1));
          h.router.handlePointerMove(
            PointerMoveEvent(
              pointer: f1,
              kind: PointerDeviceKind.touch,
              position: Offset(520.0 - step * 8.0, 440.0),
              timeStamp: Duration(microseconds: h.clockMicros),
            ),
          );
          h.router.handlePointerMove(
            PointerMoveEvent(
              pointer: f2,
              kind: PointerDeviceKind.touch,
              position: Offset(640.0 + step * 8.0, 440.0),
              timeStamp: Duration(microseconds: h.clockMicros),
            ),
          );
          final currScale = h.viewport.scale;
          expect(currScale, greaterThanOrEqualTo(prevScale - 1e-6));
          // Ratio per step must be bounded & proportional (no explosive jump).
          expect(currScale / prevScale, lessThan(1.30));
          prevScale = currScale;
        }

        // Total span went from 120 px -> 184 px (ratio ~1.533, clamped at maxScale).
        final expectedScale = (scaleBefore * (184.0 / 120.0)).clamp(
          h.viewport.effectiveMinScale,
          ViewportController.maxScale,
        );
        expect(h.viewport.scale, closeTo(expectedScale, 0.03));

        h.advanceMs(16);
        h.router.handlePointerUp(
          PointerUpEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(488, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.advanceMs(12);
        h.router.handlePointerUp(
          PointerUpEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(672, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );

        // Reset scale back to 1.0 between cycles for consistent span tests.
        h.viewport.resetZoomInPlace();
        h.advanceMs(250);
        h.sendStylusHover(hoverBase);
      }

      expect(h.undoCallCount, 0);
      expect(h.strokeCount, 5);
      expect(h.rejectedTouches, 0);
    });

    test('Fast micro-pinch (>= 5% scale change, each finger < 14 px, < 150 ms) triggers 0 Undos', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);
      h.drawStylusStroke();
      h.advanceMs(2000); // Well outside palm cooldown.
      final scale0 = h.viewport.scale;

      final f1 = h.nextPointer();
      final f2 = h.nextPointer();
      // Initial span = 100 px.
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(550, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(15);
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(650, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // Each finger moves only 5 px outward (< 14 px slop!) -> span 110 px (+10% scale!).
      h.advanceMs(20);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(545, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(655, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, greaterThan(scale0 * 1.05));

      // Lift both within 80 ms total (< 150 ms).
      h.advanceMs(30);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(545, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(10);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(655, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      expect(h.undoCallCount, 0);
      expect(h.strokeCount, 1);
    });

    test('Clean stationary 2-finger tap triggers 1 Undo and clean stationary 3-finger tap triggers 1 Redo (non-regression)', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);
      h.drawStylusStroke();
      h.advanceMs(2000);
      expect(h.strokeCount, 1);

      // 2-finger stationary tap -> Undo.
      final p1 = h.nextPointer();
      final p2 = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: p1,
          kind: PointerDeviceKind.touch,
          position: const Offset(520, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(15);
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: p2,
          kind: PointerDeviceKind.touch,
          position: const Offset(600, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(45);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: p1,
          kind: PointerDeviceKind.touch,
          position: const Offset(521, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(10);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: p2,
          kind: PointerDeviceKind.touch,
          position: const Offset(601, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.undoCallCount, 1);
      expect(h.strokeCount, 0);

      // 3-finger stationary tap -> Redo.
      h.advanceMs(300);
      final r1 = h.nextPointer();
      final r2 = h.nextPointer();
      final r3 = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: r1,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(10);
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: r2,
          kind: PointerDeviceKind.touch,
          position: const Offset(560, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(10);
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: r3,
          kind: PointerDeviceKind.touch,
          position: const Offset(620, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(40);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: r1,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(10);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: r2,
          kind: PointerDeviceKind.touch,
          position: const Offset(560, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(10);
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: r3,
          kind: PointerDeviceKind.touch,
          position: const Offset(620, 420),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.redoCallCount, 1);
      expect(h.strokeCount, 1);
    });
  });

  group('Zero zoom spikes, zero stalls & TwoPageSpreadInputRouter parity', () {
    test('1st finger moves 40 px during cooldown hold before 2nd finger lands -> promotion baseline has 0 jump and proportional scaling', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);
      h.drawStylusStroke();
      final scale0 = h.viewport.scale;

      // 1st finger lands at (500, 440), then drifts +40 px right to (540, 440) while held.
      h.advanceMs(40);
      final f1 = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(20);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(540, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, closeTo(scale0, 1e-6));

      // 2nd finger lands at (640, 440) -> live span is 100 px (not 140 px!).
      h.advanceMs(15);
      final f2 = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(640, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // First move at unchanged live position -> scale MUST stay exactly scale0 (scaleDelta == 1.0)!
      h.advanceMs(16);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(540, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, closeTo(scale0, 1e-6));

      // Spread by +10 px each -> span 100 -> 120 => exact 1.2x scale (zero spike!).
      h.advanceMs(16);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(530, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(650, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, closeTo(scale0 * 1.2, 0.01));

      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: f1,
          kind: PointerDeviceKind.touch,
          position: const Offset(530, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.router.handlePointerUp(
        PointerUpEvent(
          pointer: f2,
          kind: PointerDeviceKind.touch,
          position: const Offset(650, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.undoCallCount, 0);
    });

    test('Two consecutive pinches during continuous stylus PointerHover (including 3rd palm contact & stuck stylus self-heal) zoom smoothly with 0 rejected touches', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);
      final hoverPos = h.pageToViewport(const Offset(240, 260));

      // Simulate a stylus PointerDown whose PointerUp was lost by the OS,
      // followed by stylus PointerHover proving the nib is physically lifted.
      final lostStylus = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: lostStylus,
          kind: PointerDeviceKind.stylus,
          position: hoverPos,
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.router.isStylusDown, isTrue);
      h.advanceMs(20);
      h.sendStylusHover(hoverPos + const Offset(4, 0));
      expect(h.router.isStylusDown, isFalse);

      // Two consecutive pinches under continuous hover.
      for (var pinch = 0; pinch < 2; pinch++) {
        final before = h.viewport.scale;
        h.advanceMs(30);
        h.sendStylusHover(hoverPos + Offset(pinch * 4.0, 2));

        final f1 = h.nextPointer();
        final f2 = h.nextPointer();
        h.router.handlePointerDown(
          PointerDownEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(520, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.advanceMs(16);
        h.router.handlePointerDown(
          PointerDownEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(620, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );

        // On the 2nd pinch, a stray 3rd contact lands — pinch MUST NOT stall!
        int? stray;
        if (pinch == 1) {
          h.advanceMs(10);
          stray = h.nextPointer();
          h.router.handlePointerDown(
            PointerDownEvent(
              pointer: stray,
              kind: PointerDeviceKind.touch,
              position: const Offset(200, 700),
              timeStamp: Duration(microseconds: h.clockMicros),
            ),
          );
        }

        h.advanceMs(16);
        h.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(490, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.router.handlePointerMove(
          PointerMoveEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(650, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        expect(h.viewport.scale, greaterThan(before * 1.15));

        h.advanceMs(16);
        h.router.handlePointerUp(
          PointerUpEvent(
            pointer: f1,
            kind: PointerDeviceKind.touch,
            position: const Offset(490, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        h.router.handlePointerUp(
          PointerUpEvent(
            pointer: f2,
            kind: PointerDeviceKind.touch,
            position: const Offset(650, 440),
            timeStamp: Duration(microseconds: h.clockMicros),
          ),
        );
        if (stray != null) {
          h.router.handlePointerUp(
            PointerUpEvent(
              pointer: stray,
              kind: PointerDeviceKind.touch,
              position: const Offset(200, 700),
              timeStamp: Duration(microseconds: h.clockMicros),
            ),
          );
        }
      }

      expect(h.rejectedTouches, 0);
      expect(h.undoCallCount, 0);
    });

    test('PointerCancel on a held finger during cooldown leaves zero orphan pointers for the next touch/pinch', () {
      final h = _StripRouterHarness();
      addTearDown(h.dispose);
      h.drawStylusStroke();
      final scale0 = h.viewport.scale;
      final pan0 = h.viewport.panOffset;

      // 1st finger enters cooldown hold and is then OS-cancelled.
      h.advanceMs(40);
      final cancelled = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: cancelled,
          kind: PointerDeviceKind.touch,
          position: const Offset(300, 300),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(16);
      h.router.handlePointerCancel(
        PointerCancelEvent(
          pointer: cancelled,
          kind: PointerDeviceKind.touch,
          position: const Offset(300, 300),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );

      // A lone finger landing afterward must stay held (NOT promoted against
      // the cancelled orphan!) and must NOT zoom or pan.
      h.advanceMs(20);
      final lone = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: lone,
          kind: PointerDeviceKind.touch,
          position: const Offset(600, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(16);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: lone,
          kind: PointerDeviceKind.touch,
          position: const Offset(660, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, closeTo(scale0, 1e-6));
      expect(h.viewport.panOffset, equals(pan0));

      // Now a 2nd finger joins -> promotes cleanly from (660,440) and (760,440).
      h.advanceMs(16);
      final second = h.nextPointer();
      h.router.handlePointerDown(
        PointerDownEvent(
          pointer: second,
          kind: PointerDeviceKind.touch,
          position: const Offset(760, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.advanceMs(16);
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: lone,
          kind: PointerDeviceKind.touch,
          position: const Offset(640, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      h.router.handlePointerMove(
        PointerMoveEvent(
          pointer: second,
          kind: PointerDeviceKind.touch,
          position: const Offset(780, 440),
          timeStamp: Duration(microseconds: h.clockMicros),
        ),
      );
      expect(h.viewport.scale, closeTo(scale0 * 1.4, 0.02));
      expect(h.undoCallCount, 0);
    });

    test('TwoPageSpreadInputRouter shares identical zero-spike pinch and zero-phantom-undo guarantees', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      notebook.addBlankPage();
      notebook.addBlankPage();
      notebook.selectPage(0);

      final zoomNotifier = ValueNotifier<double>(1.0);
      addTearDown(zoomNotifier.dispose);
      final camera =
          TwoPageSpreadCamera(
              zoomNotifier: zoomNotifier,
              onScheduleZoomUpdate: () {},
            )
            ..viewportSize = const Size(1400, 900)
            ..spreadSize = const Size(1204, 842)
            ..leftSlot = PageSlot(
              index: 0,
              page: notebook.pages[0],
              rect: const Rect.fromLTWH(0, 0, 595, 842),
            )
            ..rightSlot = PageSlot(
              index: 1,
              page: notebook.pages[1],
              rect: const Rect.fromLTWH(609, 0, 595, 842),
            )
            ..applyInitialFit();
      addTearDown(camera.dispose);

      final sideButtons = StylusSideButtonController();
      addTearDown(sideButtons.dispose);

      var clockMicros = 1000000;
      var undoCount = 0;
      const toolState = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        rejectTouchForDrawing: true,
        palmCooldownMs: kDefaultPalmCooldownMs,
        multiFingerUndoRedoEnabled: true,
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
        readMultiFingerUndo: () => () {
          undoCount++;
          notebook.currentPage.canvasController.undo();
        },
        readMultiFingerRedo: () => null,
        nowMicros: () => clockMicros,
      );
      addTearDown(router.dispose);

      // Draw a stylus stroke on the left page.
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: const Offset(300, 300),
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 16000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: const Offset(380, 300),
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 16000;
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: const Offset(380, 300),
          pressure: 0.6,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      expect(notebook.pages[0].canvasController.document.strokeCount, 1);

      // Immediate fast pinch within 40 ms after stylus with 1st finger moving 40 px in hold.
      final scale0 = camera.scale;
      clockMicros += 40000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(500, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 16000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(540, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 16000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(640, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      // Zero jump on first move at unchanged live span.
      clockMicros += 16000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(540, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      expect(camera.scale, closeTo(scale0, 1e-6));

      // Fast pinch out & lift within 120 ms -> zooms smoothly with 0 Undos.
      clockMicros += 16000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(520, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(660, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      expect(camera.scale, closeTo(scale0 * 1.4, 0.02));

      clockMicros += 16000;
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.touch,
          position: const Offset(520, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 3,
          kind: PointerDeviceKind.touch,
          position: const Offset(660, 440),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );

      expect(undoCount, 0);
      expect(notebook.pages[0].canvasController.document.strokeCount, 1);
    });
  });
}
