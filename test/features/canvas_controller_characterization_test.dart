// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';

/// Tracks exact notification counts across all 4 [CanvasController] listenables.
final class _SignalCounts {
  _SignalCounts(this.controller) {
    controller.activeLayerListenable.addListener(_onActive);
    controller.laserLayerListenable.addListener(_onLaser);
    controller.toolbarStateListenable.addListener(_onToolbar);
    controller.committedLayerVersion.addListener(_onCommitted);
  }

  final CanvasController controller;
  int active = 0;
  int laser = 0;
  int toolbar = 0;
  int committed = 0;

  void _onActive() => active++;
  void _onLaser() => laser++;
  void _onToolbar() => toolbar++;
  void _onCommitted() => committed++;

  (int active, int laser, int toolbar, int committed) snapshot() =>
      (active, laser, toolbar, committed);

  void reset() {
    active = 0;
    laser = 0;
    toolbar = 0;
    committed = 0;
  }

  void dispose() {
    controller.activeLayerListenable.removeListener(_onActive);
    controller.laserLayerListenable.removeListener(_onLaser);
    controller.toolbarStateListenable.removeListener(_onToolbar);
    controller.committedLayerVersion.removeListener(_onCommitted);
  }
}

/// Deterministic FNV-1a 32-bit geometry & style hash of [doc.strokes],
/// intentionally excluding random stroke UUIDs.
String _docGeometryHash(PageInkDocument doc) {
  var h = 0x811c9dc5;
  void mix(int v) {
    h ^= (v & 0xFFFFFFFF);
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }

  mix(doc.strokeCount);
  for (final s in doc.strokes) {
    mix(s.style.toolType.index);
    mix(s.style.colorArgb);
    mix((s.style.baseWidth * 1000).round());
    mix((s.style.opacity * 1000).round());
    mix(s.style.isUniformShape ? 1 : 0);
    mix(s.style.colorFollowsTheme ? 1 : 0);
    mix(s.style.lineType.index);
    mix(s.zIndex);
    mix(s.points.length);
    for (final p in s.points) {
      mix((p.x * 100).round());
      mix((p.y * 100).round());
      mix((p.pressure * 1000).round());
    }
  }
  return h.toRadixString(16).padLeft(8, '0');
}

Stroke _seedStroke({
  required String id,
  required double startX,
  required double endX,
  required double y,
  int steps = 20,
  InkToolType toolType = InkToolType.ballpoint,
  int colorArgb = 0xFF1E293B,
  double baseWidth = 3.0,
  int zIndex = 0,
}) {
  final pts = <StrokePoint>[];
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    pts.add(
      StrokePoint(
        x: startX + (endX - startX) * t,
        y: y,
        pressure: 0.3 + 0.5 * t,
        tiltX: 0.1,
        tiltY: 0.2,
        timestampMicros: i * 8000,
      ),
    );
  }
  return Stroke(
    id: id,
    style: StrokeStyle(
      toolType: toolType,
      colorArgb: colorArgb,
      baseWidth: baseWidth,
      opacity: toolType == InkToolType.highlighter ? 0.38 : 1.0,
    ),
    points: pts,
    zIndex: zIndex,
  );
}

void _drawHorizontalGesture(
  CanvasController controller, {
  required EditorToolState toolState,
  int pointerId = 1,
  double startX = 40.0,
  double endX = 180.0,
  double y = 100.0,
  int steps = 10,
  bool hasHardwarePressure = true,
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  bool forceEraser = false,
  bool endGesture = true,
  double zoom = 1.0,
}) {
  controller.startPointer(
    pointerId: pointerId,
    pagePos: Vec2(startX, y),
    pressure: 0.4,
    hasHardwarePressure: hasHardwarePressure,
    tiltX: 0.05,
    tiltY: 0.05,
    timestampMicros: 1000,
    kind: kind,
    toolState: toolState,
    forceEraser: forceEraser,
    zoom: zoom,
  );
  for (var i = 1; i <= steps; i++) {
    final t = i / steps;
    controller.updatePointer(
      pointerId: pointerId,
      pagePos: Vec2(startX + (endX - startX) * t, y + (i.isEven ? 1.5 : -1.5)),
      pressure: 0.4 + 0.4 * t,
      tiltX: 0.05,
      tiltY: 0.05,
      timestampMicros: 1000 + i * 8000,
      kind: kind,
    );
  }
  if (endGesture) {
    controller.endPointer(
      pointerId: pointerId,
      pagePos: Vec2(endX, y),
      pressure: 0.0,
      tiltX: 0.05,
      tiltY: 0.05,
      timestampMicros: 1000 + (steps + 1) * 8000,
    );
  }
}

void main() {
  group('CanvasController characterization — Pen & Highlighter strokes', () {
    final penCases = <(EditorActiveMode, String)>[
      (EditorActiveMode.ballpoint, '617ac03f'),
      (EditorActiveMode.fountainPen, '11b73132'),
      (EditorActiveMode.brushPen, '902abac5'),
      (EditorActiveMode.pencil, 'ee8f6da5'),
      (EditorActiveMode.highlighter, 'bc692831'),
    ];

    for (final (mode, expectedHash) in penCases) {
      test('${mode.name}: draw, notifications, diagnostics, undo/redo, cancel', () {
        final controller = CanvasController();
        final counts = _SignalCounts(controller);
        final toolState = EditorToolState(
          activeMode: mode,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        _drawHorizontalGesture(controller, toolState: toolState);

        final hashAfterDraw = _docGeometryHash(controller.document);
        expect(hashAfterDraw, expectedHash);
        expect(controller.document.strokeCount, 1);
        expect(controller.isSessionActive, isFalse);
        expect(controller.activePoints, isEmpty);
        expect(controller.activeOutline.isEmpty, isTrue);
        expect(controller.hasLiveBakedChunks, isFalse);

        // Exact notification counts: 1 start + 10 moves + 1 finish = 12 active,
        // 0 laser, 1 toolbar, 1 committed.
        expect(counts.snapshot(), (12, 0, 1, 1));

        // Exact diagnostics snapshot.
        final d = controller.diagnostics.value;
        expect(d.lastPointerKind, PointerDeviceKind.stylus);
        expect(d.lastPressure, 0.4);
        expect(d.hasHardwarePressure, isTrue);
        expect(d.lastStrokeRawPoints, 11);
        expect(d.lastStrokeCommittedPoints, 11);
        expect(d.strokeCount, 1);
        expect(d.cacheRebuilds, 1);

        // Undo
        counts.reset();
        controller.undo();
        expect(controller.document.strokeCount, 0);
        expect(counts.snapshot(), (0, 0, 1, 1));
        expect(controller.diagnostics.value.strokeCount, 0);

        // Redo
        counts.reset();
        controller.redo();
        expect(controller.document.strokeCount, 1);
        expect(_docGeometryHash(controller.document), hashAfterDraw);
        expect(counts.snapshot(), (0, 0, 1, 1));
        expect(controller.diagnostics.value.strokeCount, 1);

        // Cancel mid-stroke
        counts.reset();
        _drawHorizontalGesture(
          controller,
          toolState: toolState,
          pointerId: 2,
          y: 160.0,
          steps: 4,
          endGesture: false,
        );
        expect(controller.isSessionActive, isTrue);
        expect(controller.activePoints.length, 5);
        expect(controller.activeOutline.isEmpty, isFalse);
        expect(counts.snapshot(), (5, 0, 0, 0));

        counts.reset();
        controller.cancelPointer(2);
        expect(controller.isSessionActive, isFalse);
        expect(controller.activePointerId, isNull);
        expect(controller.activePoints, isEmpty);
        expect(controller.activeStyle, isNull);
        expect(controller.activeOutline.isEmpty, isTrue);
        expect(controller.document.strokeCount, 1);
        expect(_docGeometryHash(controller.document), hashAfterDraw);
        expect(counts.snapshot(), (1, 0, 0, 0));

        counts.dispose();
        controller.dispose();
      });
    }

    test('pinned deterministic geometry hashes per pen mode', () {
      final hashes = <EditorActiveMode, String>{};
      for (final mode in const <EditorActiveMode>[
        EditorActiveMode.ballpoint,
        EditorActiveMode.fountainPen,
        EditorActiveMode.brushPen,
        EditorActiveMode.pencil,
        EditorActiveMode.highlighter,
      ]) {
        final c = CanvasController();
        _drawHorizontalGesture(
          c,
          toolState: EditorToolState(
            activeMode: mode,
            holdToShapeEnabled: false,
            scribbleToEraseEnabled: false,
          ),
        );
        hashes[mode] = _docGeometryHash(c.document);
        c.dispose();
      }
      expect(
        hashes,
        equals(const <EditorActiveMode, String>{
          EditorActiveMode.ballpoint: '617ac03f',
          EditorActiveMode.fountainPen: '11b73132',
          EditorActiveMode.brushPen: '902abac5',
          EditorActiveMode.pencil: 'ee8f6da5',
          EditorActiveMode.highlighter: 'bc692831',
        }),
      );
    });
  });

  group('CanvasController characterization — Hold-to-Shape & Shape-Adjust', () {
    testWidgets(
      'triggers after 450ms stillness, adjusts, commits, undoes/redoes, and cancels cleanly',
      (tester) async {
        final controller = CanvasController();
        final counts = _SignalCounts(controller);
        const toolState = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          holdToShapeEnabled: true,
          scribbleToEraseEnabled: false,
        );

        // Draw a straight line (recognized as a line by HoldToShapeRecognizer).
        controller.startPointer(
          pointerId: 10,
          pagePos: const Vec2(50, 100),
          pressure: 0.6,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.stylus,
          toolState: toolState,
        );
        for (var i = 1; i <= 12; i++) {
          controller.updatePointer(
            pointerId: 10,
            pagePos: Vec2(50.0 + i * 12.0, 100.0),
            pressure: 0.6,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 1000 + i * 8000,
            kind: PointerDeviceKind.stylus,
          );
        }
        expect(controller.isAdjustingHoldShape, isFalse);
        expect(controller.recognizedShape, isNull);
        expect(counts.snapshot(), (13, 0, 0, 0));

        // Hold still for 450ms -> timer triggers shapeAdjust.
        counts.reset();
        await tester.pump(CanvasController.holdToShapeDuration);
        expect(controller.isAdjustingHoldShape, isTrue);
        expect(controller.recognizedShape, isNotNull);
        expect(controller.activeStyle!.isUniformShape, isTrue);
        expect(counts.snapshot(), (1, 0, 0, 0));

        // Drag to adjust endpoint.
        counts.reset();
        controller.updatePointer(
          pointerId: 10,
          pagePos: const Vec2(260, 140),
          pressure: 0.6,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 600000,
          kind: PointerDeviceKind.stylus,
        );
        expect(counts.snapshot(), (1, 0, 0, 0));

        // End gesture -> commits shape stroke.
        counts.reset();
        controller.endPointer(
          pointerId: 10,
          pagePos: const Vec2(260, 140),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 610000,
        );
        expect(controller.isSessionActive, isFalse);
        expect(controller.isAdjustingHoldShape, isFalse);
        expect(controller.recognizedShape, isNull);
        expect(controller.document.strokeCount, 1);
        expect(controller.document.strokes.single.style.isUniformShape, isTrue);
        expect(counts.snapshot(), (1, 0, 1, 1));
        expect(controller.diagnostics.value.lastStrokeRawPoints, 13);
        expect(controller.diagnostics.value.strokeCount, 1);

        final shapeHash = _docGeometryHash(controller.document);

        // Undo / Redo
        counts.reset();
        controller.undo();
        expect(controller.document.strokeCount, 0);
        expect(counts.snapshot(), (0, 0, 1, 1));

        counts.reset();
        controller.redo();
        expect(controller.document.strokeCount, 1);
        expect(_docGeometryHash(controller.document), shapeHash);
        expect(counts.snapshot(), (0, 0, 1, 1));

        // Cancel during shapeAdjust
        controller.startPointer(
          pointerId: 11,
          pagePos: const Vec2(50, 200),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.stylus,
          toolState: toolState,
        );
        for (var i = 1; i <= 10; i++) {
          controller.updatePointer(
            pointerId: 11,
            pagePos: Vec2(50.0 + i * 12.0, 200.0),
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 1000 + i * 8000,
            kind: PointerDeviceKind.stylus,
          );
        }
        await tester.pump(CanvasController.holdToShapeDuration);
        expect(controller.isAdjustingHoldShape, isTrue);

        counts.reset();
        controller.cancelPointer(11);
        expect(controller.isSessionActive, isFalse);
        expect(controller.isAdjustingHoldShape, isFalse);
        expect(controller.recognizedShape, isNull);
        expect(controller.document.strokeCount, 1);
        expect(counts.snapshot(), (1, 0, 0, 0));

        // Timer must NOT fire after cancel/end/dispose.
        controller.startPointer(
          pointerId: 12,
          pagePos: const Vec2(50, 300),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.stylus,
          toolState: toolState,
        );
        for (var i = 1; i <= 8; i++) {
          controller.updatePointer(
            pointerId: 12,
            pagePos: Vec2(50.0 + i * 12.0, 300.0),
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 1000 + i * 8000,
            kind: PointerDeviceKind.stylus,
          );
        }
        controller.cancelPointer(12);
        counts.reset();
        await tester.pump(const Duration(seconds: 1));
        expect(counts.snapshot(), (0, 0, 0, 0));
        expect(controller.isAdjustingHoldShape, isFalse);

        counts.dispose();
        controller.dispose();
      },
    );
  });

  group('CanvasController characterization — Scribble-to-Erase', () {
    void performScribble(
      CanvasController controller, {
      required EditorToolState toolState,
      int pointerId = 20,
    }) {
      // Dense zig-zag back-and-forth scribble across (60..140, 80..120).
      final pts = <Vec2>[
        const Vec2(60, 85),
        const Vec2(140, 90),
        const Vec2(62, 96),
        const Vec2(138, 102),
        const Vec2(64, 108),
        const Vec2(136, 114),
        const Vec2(66, 120),
        const Vec2(134, 100),
      ];
      controller.startPointer(
        pointerId: pointerId,
        pagePos: pts.first,
        pressure: 0.5,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.stylus,
        toolState: toolState,
      );
      var t = 1000;
      for (var i = 1; i < pts.length; i++) {
        final a = pts[i - 1];
        final b = pts[i];
        for (var s = 1; s <= 4; s++) {
          t += 5000;
          final f = s / 4;
          controller.updatePointer(
            pointerId: pointerId,
            pagePos: Vec2(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f),
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: t,
            kind: PointerDeviceKind.stylus,
          );
        }
      }
      controller.endPointer(
        pointerId: pointerId,
        pagePos: pts.last,
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: t + 5000,
      );
    }

    test('scribble erases strokes and shapes atomically with undo/redo', () {
      final controller = CanvasController(
        initialStrokes: <Stroke>[
          _seedStroke(id: 's1', startX: 50, endX: 150, y: 100, zIndex: 1),
        ],
      );
      final shapes = <PageObject>[
        const ShapePageObject(
          id: 'shape_1',
          x: 70,
          y: 80,
          width: 60,
          height: 40,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF000000,
        ),
      ];
      final bridge = controller.pageObjects;
      bridge.shapeTargetsProvider = () => <ScribbleShapeTarget>[
        for (final o in shapes)
          ScribbleShapeTarget(
            id: o.id,
            bounds: Rect2D(o.x, o.y, o.x + o.width, o.y + o.height),
          ),
      ];
      bridge.onRemoveShapesForUndo = (ids) {
        final idSet = ids.toSet();
        final removed = shapes.where((o) => idSet.contains(o.id)).toList();
        shapes.removeWhere((o) => idSet.contains(o.id));
        return removed;
      };
      bridge.onRestoreShapesForUndo = (restored) {
        shapes.addAll(restored);
      };

      final counts = _SignalCounts(controller);
      const toolState = EditorToolState(
        activeMode: EditorActiveMode.ballpoint,
        scribbleToEraseEnabled: true,
        scribbleEraseShapesAndHighlighters: true,
        holdToShapeEnabled: false,
      );

      performScribble(controller, toolState: toolState);

      expect(controller.document.strokeCount, 0);
      expect(shapes, isEmpty);
      expect(counts.snapshot(), (30, 0, 1, 1));
      expect(controller.diagnostics.value.strokeCount, 0);

      // Single atomic Undo restores BOTH stroke and shape!
      counts.reset();
      controller.undo();
      expect(controller.document.strokeCount, 1);
      expect(shapes.length, 1);
      expect(shapes.single.id, 'shape_1');
      expect(counts.snapshot(), (0, 0, 1, 1));

      // Redo removes BOTH again.
      counts.reset();
      controller.redo();
      expect(controller.document.strokeCount, 0);
      expect(shapes, isEmpty);
      expect(counts.snapshot(), (0, 0, 1, 1));

      counts.dispose();
      controller.dispose();
    });

    test('scribble erases strokes-only cleanly when no shapes hit', () {
      final controller = CanvasController(
        initialStrokes: <Stroke>[
          _seedStroke(id: 's1', startX: 50, endX: 150, y: 100, zIndex: 1),
        ],
      );
      final counts = _SignalCounts(controller);
      const toolState = EditorToolState(
        activeMode: EditorActiveMode.ballpoint,
        scribbleToEraseEnabled: true,
        scribbleEraseShapesAndHighlighters: false,
        holdToShapeEnabled: false,
      );

      performScribble(controller, toolState: toolState);
      expect(controller.document.strokeCount, 0);
      expect(counts.snapshot(), (30, 0, 1, 1));

      controller.undo();
      expect(controller.document.strokeCount, 1);
      controller.redo();
      expect(controller.document.strokeCount, 0);

      counts.dispose();
      controller.dispose();
    });
  });

  group('CanvasController characterization — Eraser (whole, precision, forced, hover)', () {
    test('whole-stroke eraser, notifications, callback, undo/redo, cancel', () {
      final controller = CanvasController(
        initialStrokes: <Stroke>[
          _seedStroke(id: 's1', startX: 40, endX: 160, y: 100, zIndex: 1),
          _seedStroke(id: 's2', startX: 40, endX: 160, y: 200, zIndex: 2),
        ],
      );
      final counts = _SignalCounts(controller);
      final callbacks = <(bool didErase, bool wasForced)>[];
      controller.pageObjects.onEraseGestureCompleted =
          ({required bool didErase, required bool wasForcedEraser}) {
            callbacks.add((didErase, wasForcedEraser));
          };

      // Hover updates when idle notify active layer.
      controller.updateEraserHover(
        const Vec2(50, 50),
        radius: 16.0,
        mode: EraserMode.wholeStroke,
      );
      expect(controller.eraserCursor, const Vec2(50, 50));
      expect(controller.eraserRadius, 16.0);
      expect(controller.eraserCursorMode, EraserMode.wholeStroke);
      expect(counts.snapshot(), (1, 0, 0, 0));

      counts.reset();
      controller.clearEraserHover();
      expect(controller.eraserCursor, isNull);
      expect(counts.snapshot(), (1, 0, 0, 0));

      // Clear when already null is a no-op (0 notifications).
      counts.reset();
      controller.clearEraserHover();
      expect(counts.snapshot(), (0, 0, 0, 0));

      // Whole-stroke erase across s1 only.
      const wholeEraserState = EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.wholeStroke,
        eraserRadius: 14.0,
      );
      counts.reset();
      controller.startPointer(
        pointerId: 30,
        pagePos: const Vec2(100, 95),
        pressure: 0.5,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.stylus,
        toolState: wholeEraserState,
      );
      expect(controller.isEraserActivelyDragging, isTrue);
      // Hover update while dragging must NOT double-notify activeLayer.
      controller.updateEraserHover(
        const Vec2(100, 100),
        radius: 14.0,
        mode: EraserMode.wholeStroke,
      );
      controller.updatePointer(
        pointerId: 30,
        pagePos: const Vec2(100, 105),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 9000,
        kind: PointerDeviceKind.stylus,
      );
      controller.endPointer(
        pointerId: 30,
        pagePos: const Vec2(100, 105),
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 17000,
      );

      expect(controller.document.strokeCount, 1);
      expect(controller.document.strokes.single.id, 's2');
      expect(controller.isEraserActivelyDragging, isFalse);
      expect(callbacks, equals(<(bool, bool)>[(true, false)]));
      // 1 start + 1 update + 1 finish = 3 active; 1 toolbar; 1 committed (on start hit).
      expect(counts.snapshot(), (3, 0, 1, 1));
      expect(controller.diagnostics.value.strokeCount, 1);

      // Undo / Redo
      counts.reset();
      controller.undo();
      expect(controller.document.strokeCount, 2);
      expect(counts.snapshot(), (0, 0, 1, 1));

      counts.reset();
      controller.redo();
      expect(controller.document.strokeCount, 1);
      expect(counts.snapshot(), (0, 0, 1, 1));

      // Cancel mid-erase restores transiently removed s2.
      counts.reset();
      controller.startPointer(
        pointerId: 31,
        pagePos: const Vec2(100, 200),
        pressure: 0.5,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 20000,
        kind: PointerDeviceKind.stylus,
        toolState: wholeEraserState,
      );
      expect(controller.document.strokeCount, 0);
      controller.cancelPointer(31);
      expect(controller.document.strokeCount, 1);
      expect(controller.document.strokes.single.id, 's2');
      expect(controller.isSessionActive, isFalse);
      // 1 start + 1 cancel = 2 active; 0 toolbar; 2 committed (transient remove + cancel restore).
      expect(counts.snapshot(), (2, 0, 0, 2));
      // Callback is NOT fired on cancelPointer.
      expect(callbacks.length, 1);

      counts.dispose();
      controller.dispose();
    });

    test(
      'precision partial eraser splits stroke & forced eraser sets flag',
      () {
        final controller = CanvasController(
          initialStrokes: <Stroke>[
            _seedStroke(id: 's_split', startX: 0, endX: 200, y: 100, zIndex: 1),
          ],
        );
        final counts = _SignalCounts(controller);
        final callbacks = <(bool didErase, bool wasForced)>[];
        controller.pageObjects.onEraseGestureCompleted =
            ({required bool didErase, required bool wasForcedEraser}) {
              callbacks.add((didErase, wasForcedEraser));
            };

        // Pen is selected, but forceEraser=true (inverted stylus tail) with precision mode.
        const penWithPrecisionEraser = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          eraserMode: EraserMode.precision,
          eraserRadius: 12.0,
        );

        controller.startPointer(
          pointerId: 32,
          pagePos: const Vec2(100, 100),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.invertedStylus,
          toolState: penWithPrecisionEraser,
          forceEraser: true,
        );
        controller.updatePointer(
          pointerId: 32,
          pagePos: const Vec2(104, 100),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 9000,
          kind: PointerDeviceKind.invertedStylus,
        );
        controller.endPointer(
          pointerId: 32,
          pagePos: const Vec2(104, 100),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 17000,
        );

        expect(controller.document.strokeCount, 2);
        expect(callbacks, equals(<(bool, bool)>[(true, true)]));
        expect(counts.snapshot(), (3, 0, 1, 2));
        final splitHash = _docGeometryHash(controller.document);

        // Single undo restores the original unsplit stroke.
        counts.reset();
        controller.undo();
        expect(controller.document.strokeCount, 1);
        expect(controller.document.strokes.single.id, 's_split');
        expect(counts.snapshot(), (0, 0, 1, 1));

        // Redo restores the 2 split fragments identically.
        counts.reset();
        controller.redo();
        expect(controller.document.strokeCount, 2);
        expect(_docGeometryHash(controller.document), splitHash);
        expect(counts.snapshot(), (0, 0, 1, 1));

        // Cancel mid-precision-erase removes transient fragments and restores originals.
        counts.reset();
        controller.startPointer(
          pointerId: 33,
          pagePos: const Vec2(40, 100),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 30000,
          kind: PointerDeviceKind.invertedStylus,
          toolState: penWithPrecisionEraser,
          forceEraser: true,
        );
        expect(controller.document.strokeCount, 3);
        controller.cancelPointer(33);
        expect(controller.document.strokeCount, 2);
        // Cancel removes transient fragments and re-inserts the restored left
        // fragment at the tail of document.strokes, producing a deterministic
        // geometry hash ('8603153f' vs pre-cancel '0013737f').
        expect(splitHash, '0013737f');
        expect(_docGeometryHash(controller.document), '8603153f');
        expect(counts.snapshot(), (2, 0, 0, 2));

        counts.dispose();
        controller.dispose();
      },
    );
  });

  group('CanvasController characterization — Laser pointer', () {
    testWidgets(
      'records trail, enforces cap, prunes on fade timer, cancels cleanly, and disposes timer',
      (tester) async {
        final controller = CanvasController();
        final counts = _SignalCounts(controller);
        const laserState = EditorToolState(activeMode: EditorActiveMode.laser);

        controller.startPointer(
          pointerId: 40,
          pagePos: const Vec2(50, 50),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.mouse,
          toolState: laserState,
        );
        // Move less than 3pt -> ignored (distanceSq < 9.0).
        controller.updatePointer(
          pointerId: 40,
          pagePos: const Vec2(51, 51),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 5000,
          kind: PointerDeviceKind.mouse,
        );
        // Move >= 3pt -> recorded.
        controller.updatePointer(
          pointerId: 40,
          pagePos: const Vec2(70, 50),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 10000,
          kind: PointerDeviceKind.mouse,
        );
        controller.endPointer(
          pointerId: 40,
          pagePos: const Vec2(70, 50),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 15000,
        );

        expect(controller.document.strokeCount, 0);
        expect(controller.laserSamples.length, 2);
        expect(controller.laserSamples.first.isBreak, isTrue);
        expect(controller.laserSamples.last.isBreak, isFalse);
        // Laser updates ONLY laserLayerListenable (0 active, 2 laser, 0 toolbar, 0 committed).
        expect(counts.snapshot(), (0, 2, 0, 0));

        // Periodic 16ms fade timer fires _pruneLaserTrail -> notifies laserLayerListenable.
        counts.reset();
        await tester.pump(const Duration(milliseconds: 16));
        expect(counts.snapshot(), (0, 1, 0, 0));

        // Explicit pruneExpiredLaserSamples drops samples older than laserLifetimeMs.
        final futureNow =
            controller.laserSamples.last.createdAtMs +
            CanvasController.laserLifetimeMs +
            100;
        controller.pruneExpiredLaserSamples(futureNow);
        expect(controller.laserSamples, isEmpty);

        // Next timer tick sees empty list and cancels the periodic timer itself.
        counts.reset();
        await tester.pump(const Duration(milliseconds: 16));
        expect(counts.snapshot(), (0, 1, 0, 0));
        counts.reset();
        await tester.pump(const Duration(milliseconds: 100));
        expect(counts.snapshot(), (0, 0, 0, 0));

        // Cancel mid-laser: does not erase trail, notifies activeLayer once per cancelPointer.
        counts.reset();
        controller.startPointer(
          pointerId: 41,
          pagePos: const Vec2(100, 100),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 20000,
          kind: PointerDeviceKind.mouse,
          toolState: laserState,
        );
        controller.cancelPointer(41);
        expect(controller.isSessionActive, isFalse);
        expect(controller.laserSamples.length, 1);
        expect(counts.snapshot(), (1, 1, 0, 0));

        // Dispose cancels active fade timer cleanly (no pending timer assertion!).
        counts.dispose();
        controller.dispose();
        await tester.pump(const Duration(seconds: 2));
      },
    );
  });

  group('CanvasController characterization — Preset Shape creation', () {
    test(
      'drag creates exact shape, tap creates default 110x90, cancel aborts',
      () {
        final controller = CanvasController();
        final counts = _SignalCounts(controller);
        final createdShapes = <ShapePageObject>[];
        controller.pageObjects.onShapeCreated = createdShapes.add;

        const shapeTool = EditorToolState(
          activeMode: EditorActiveMode.shape,
          selectedShapeKind: PresetShapeKind.circle,
          shapeColorArgb: 0xFFDC2626,
          shapeStrokeWidth: 3.5,
          shapeColorFollowsTheme: false,
        );

        // 1. Drag >= 12pt
        controller.startPointer(
          pointerId: 50,
          pagePos: const Vec2(100, 120),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.mouse,
          toolState: shapeTool,
        );
        expect(controller.activeShapePreview, isNotNull);
        controller.updatePointer(
          pointerId: 50,
          pagePos: const Vec2(220, 200),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 9000,
          kind: PointerDeviceKind.mouse,
        );
        expect(controller.activeShapePreview!.width, 120.0);
        expect(controller.activeShapePreview!.height, 80.0);
        controller.endPointer(
          pointerId: 50,
          pagePos: const Vec2(220, 200),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 17000,
        );

        expect(controller.activeShapePreview, isNull);
        expect(createdShapes.length, 1);
        expect(createdShapes.single.x, 100.0);
        expect(createdShapes.single.y, 120.0);
        expect(createdShapes.single.width, 120.0);
        expect(createdShapes.single.height, 80.0);
        expect(createdShapes.single.shapeKind, PresetShapeKind.circle);
        expect(createdShapes.single.strokeColorArgb, 0xFFDC2626);
        expect(createdShapes.single.strokeWidth, 3.5);
        expect(counts.snapshot(), (3, 0, 0, 0));

        // 2. Single tap (< 12pt) -> spawns default 110x90 centered at tap
        counts.reset();
        controller.startPointer(
          pointerId: 51,
          pagePos: const Vec2(200, 200),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 20000,
          kind: PointerDeviceKind.mouse,
          toolState: shapeTool,
        );
        controller.endPointer(
          pointerId: 51,
          pagePos: const Vec2(200, 200),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 25000,
        );
        expect(createdShapes.length, 2);
        expect(createdShapes[1].x, 145.0);
        expect(createdShapes[1].y, 155.0);
        expect(createdShapes[1].width, 110.0);
        expect(createdShapes[1].height, 90.0);
        expect(counts.snapshot(), (2, 0, 0, 0));

        // 3. Cancel mid-drag -> no callback, preview cleared
        counts.reset();
        controller.startPointer(
          pointerId: 52,
          pagePos: const Vec2(50, 50),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 30000,
          kind: PointerDeviceKind.mouse,
          toolState: shapeTool,
        );
        controller.updatePointer(
          pointerId: 52,
          pagePos: const Vec2(150, 150),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 35000,
          kind: PointerDeviceKind.mouse,
        );
        controller.cancelPointer(52);
        expect(controller.activeShapePreview, isNull);
        expect(controller.isSessionActive, isFalse);
        expect(createdShapes.length, 2);
        expect(counts.snapshot(), (3, 0, 0, 0));

        counts.dispose();
        controller.dispose();
      },
    );
  });

  group('CanvasController characterization — Lasso gestures (draw/drag/resize/rotate)', () {
    (CanvasController, List<PageObject>, _SignalCounts) makeLassoFixture() {
      final controller = CanvasController(
        initialStrokes: <Stroke>[
          _seedStroke(id: 'ls1', startX: 100, endX: 200, y: 150, zIndex: 1),
        ],
      );
      final objects = <PageObject>[
        const ShapePageObject(
          id: 'lo1',
          x: 110,
          y: 170,
          width: 80,
          height: 50,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1D4ED8,
        ),
        const TextPageObject(
          id: 'lo2',
          x: 110,
          y: 230,
          width: 80,
          height: 30,
          text: 'Hello',
          colorArgb: 0xFF111827,
        ),
      ];
      final bridge = controller.pageObjects;
      bridge.pageObjectsProvider = () => List<PageObject>.unmodifiable(objects);
      bridge.onAddObjectsForLasso = (added) => objects.addAll(added);
      bridge.onUpdateObjectsForLasso = (updated) {
        final byId = {for (final o in updated) o.id: o};
        for (var i = 0; i < objects.length; i++) {
          final repl = byId[objects[i].id];
          if (repl != null) objects[i] = repl;
        }
      };
      bridge.onRemoveObjectsForLasso = (ids) {
        final idSet = ids.toSet();
        final removed = objects.where((o) => idSet.contains(o.id)).toList();
        objects.removeWhere((o) => idSet.contains(o.id));
        return removed;
      };
      final counts = _SignalCounts(controller);
      return (controller, objects, counts);
    }

    test(
      'freehand draw, rectangular draw, tap-to-select, and cancel mid-draw',
      () {
        final (controller, _, counts) = makeLassoFixture();

        // 1. Freehand lasso draw enclosing ls1 + lo1.
        const freehandTool = EditorToolState(
          activeMode: EditorActiveMode.lasso,
          lassoMode: LassoMode.freehand,
        );
        final poly = <Vec2>[
          const Vec2(80, 120),
          const Vec2(220, 120),
          const Vec2(220, 235),
          const Vec2(80, 235),
        ];
        controller.startPointer(
          pointerId: 60,
          pagePos: poly.first,
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.mouse,
          toolState: freehandTool,
        );
        expect(controller.activeLassoDrawMode, LassoMode.freehand);
        for (var i = 1; i < poly.length; i++) {
          controller.updatePointer(
            pointerId: 60,
            pagePos: poly[i],
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 1000 + i * 8000,
            kind: PointerDeviceKind.mouse,
          );
        }
        expect(controller.lassoTrail.length, 4);
        controller.endPointer(
          pointerId: 60,
          pagePos: poly.last,
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 40000,
        );
        expect(controller.hasLassoSelection, isTrue);
        expect(controller.advancedLassoSelection.strokeIds, contains('ls1'));
        expect(controller.advancedLassoSelection.objectIds, contains('lo1'));
        expect(controller.lassoTrail, isEmpty);
        // 1 start + 3 moves + 1 finish = 5 active; 1 toolbar.
        expect(counts.snapshot(), (5, 0, 1, 0));

        // setLassoZoomHint notifies activeLayer when selection non-empty.
        counts.reset();
        controller.setLassoZoomHint(1.5);
        expect(controller.lassoZoomHint, 1.5);
        expect(counts.snapshot(), (1, 0, 0, 0));
        // Same zoom hint is a no-op.
        counts.reset();
        controller.setLassoZoomHint(1.5);
        expect(counts.snapshot(), (0, 0, 0, 0));

        // 2. Rectangular lasso draw + cancelPointer mid-draw
        const rectTool = EditorToolState(
          activeMode: EditorActiveMode.lasso,
          lassoMode: LassoMode.rectangular,
        );
        counts.reset();
        // Start outside existing selection bounds so it clears previous selection and begins draw.
        controller.startPointer(
          pointerId: 61,
          pagePos: const Vec2(10, 10),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 50000,
          kind: PointerDeviceKind.mouse,
          toolState: rectTool,
        );
        expect(controller.activeLassoDrawMode, LassoMode.rectangular);
        controller.updatePointer(
          pointerId: 61,
          pagePos: const Vec2(250, 260),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 58000,
          kind: PointerDeviceKind.mouse,
        );
        expect(controller.lassoRectPreview, isNotNull);
        controller.cancelPointer(61);
        expect(controller.lassoRectPreview, isNull);
        expect(controller.hasLassoSelection, isFalse);
        // clearLassoSelection (1 active, 1 toolbar) + start (1 active) + move (1 active) + cancel (1 active) = 4 active, 1 toolbar.
        expect(counts.snapshot(), (4, 0, 1, 0));

        // 3. Rectangular lasso draw completed
        counts.reset();
        controller.startPointer(
          pointerId: 62,
          pagePos: const Vec2(90, 140),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 60000,
          kind: PointerDeviceKind.mouse,
          toolState: rectTool,
        );
        controller.updatePointer(
          pointerId: 62,
          pagePos: const Vec2(210, 270),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 68000,
          kind: PointerDeviceKind.mouse,
        );
        controller.endPointer(
          pointerId: 62,
          pagePos: const Vec2(210, 270),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 76000,
        );
        expect(
          controller.advancedLassoSelection.strokeIds,
          equals(<String>['ls1']),
        );
        expect(
          controller.advancedLassoSelection.objectIds,
          containsAll(<String>['lo1', 'lo2']),
        );
        expect(counts.snapshot(), (3, 0, 1, 0));

        // 4. Tap-to-select (drag < tapSlopPt) on stroke ls1
        controller.clearLassoSelection();
        counts.reset();
        controller.startPointer(
          pointerId: 63,
          pagePos: const Vec2(150, 150),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 80000,
          kind: PointerDeviceKind.mouse,
          toolState: freehandTool,
        );
        controller.endPointer(
          pointerId: 63,
          pagePos: const Vec2(151, 150),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 84000,
        );
        expect(
          controller.advancedLassoSelection.strokeIds,
          equals(<String>['ls1']),
        );
        expect(counts.snapshot(), (2, 0, 1, 0));

        counts.dispose();
        controller.dispose();
      },
    );

    test('lassoDrag, lassoResize, lassoRotate: commit, undo/redo, identity snap, cancel', () {
      final (controller, objects, counts) = makeLassoFixture();
      const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);

      controller.setLassoSelection(
        strokeIds: const <String>['ls1'],
        objectIds: const <String>['lo1'],
      );
      final initialHash = _docGeometryHash(controller.document);
      final initialObjX = objects.first.x;

      // --- 1. lassoDrag ---
      counts.reset();
      final center = controller.advancedLassoSelection.bounds.center;
      controller.startPointer(
        pointerId: 70,
        pagePos: center,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      expect(controller.isLassoTransforming, isTrue);
      expect(controller.hiddenStrokeIds, contains('ls1'));
      controller.updatePointer(
        pointerId: 70,
        pagePos: center + const Vec2(40, 25),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 9000,
        kind: PointerDeviceKind.mouse,
      );
      expect(controller.lassoDragDelta, const Vec2(40, 25));
      expect(objects.first.x, closeTo(initialObjX + 40, 1e-3));

      controller.endPointer(
        pointerId: 70,
        pagePos: center + const Vec2(40, 25),
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 17000,
      );
      expect(controller.isLassoTransforming, isFalse);
      expect(controller.hiddenStrokeIds, isEmpty);
      expect(objects.first.x, closeTo(initialObjX + 40, 1e-3));
      // start(1 active, 1 toolbar, 1 committed) + move(1 active) + finish(1 active, 1 toolbar, 1 committed)
      expect(counts.snapshot(), (3, 0, 2, 2));

      final draggedHash = _docGeometryHash(controller.document);
      expect(draggedHash, isNot(initialHash));

      // Atomic undo restores both stroke and object!
      controller.undo();
      expect(_docGeometryHash(controller.document), initialHash);
      expect(objects.first.x, closeTo(initialObjX, 1e-3));

      controller.redo();
      expect(_docGeometryHash(controller.document), draggedHash);
      expect(objects.first.x, closeTo(initialObjX + 40, 1e-3));

      // --- 2. Cancel mid-drag restores object position ---
      controller.setLassoSelection(
        strokeIds: const <String>['ls1'],
        objectIds: const <String>['lo1'],
      );
      final draggedObjX = objects.first.x;
      final dragCenter = controller.advancedLassoSelection.bounds.center;
      counts.reset();
      controller.startPointer(
        pointerId: 71,
        pagePos: dragCenter,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 20000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      controller.updatePointer(
        pointerId: 71,
        pagePos: dragCenter + const Vec2(60, 0),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 28000,
        kind: PointerDeviceKind.mouse,
      );
      expect(objects.first.x, closeTo(draggedObjX + 60, 1e-3));
      controller.cancelPointer(71);
      expect(objects.first.x, closeTo(draggedObjX, 1e-3));
      expect(controller.hiddenStrokeIds, isEmpty);
      expect(controller.isLassoTransforming, isFalse);
      // start(1a,1t,1c) + move(1a) + cancel(1a,1t,1c)
      expect(counts.snapshot(), (3, 0, 2, 2));

      // --- 3. lassoResize (bottomRight handle) ---
      final boundsForResize = controller.advancedLassoSelection.bounds;
      final brHandle = Vec2(
        boundsForResize.right + AdvancedLassoEngine.framePaddingPt,
        boundsForResize.bottom + AdvancedLassoEngine.framePaddingPt,
      );
      counts.reset();
      controller.startPointer(
        pointerId: 72,
        pagePos: brHandle,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 30000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      expect(controller.isLassoTransforming, isTrue);
      controller.updatePointer(
        pointerId: 72,
        pagePos: brHandle + const Vec2(50, 30),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 38000,
        kind: PointerDeviceKind.mouse,
      );
      controller.endPointer(
        pointerId: 72,
        pagePos: brHandle + const Vec2(50, 30),
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 46000,
      );
      expect(counts.snapshot(), (3, 0, 2, 2));
      expect(
        controller.advancedLassoSelection.bounds.width,
        greaterThan(boundsForResize.width),
      );

      // --- 4. lassoRotate (rotateStem handle: non-identity + 0° identity snap) ---
      final bRot = controller.advancedLassoSelection.bounds;
      final rotHandle = Vec2(
        bRot.center.x,
        bRot.top -
            AdvancedLassoEngine.framePaddingPt -
            AdvancedLassoEngine.rotationStemScreenPx,
      );
      counts.reset();
      controller.startPointer(
        pointerId: 73,
        pagePos: rotHandle,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 50000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      expect(controller.lassoLiveRotationDegrees, 0.0);
      // Identity finish (no movement -> snaps back cleanly without pushing undo).
      controller.endPointer(
        pointerId: 73,
        pagePos: rotHandle,
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 55000,
      );
      expect(controller.lassoLiveRotationDegrees, isNull);
      expect(counts.snapshot(), (2, 0, 2, 2));

      // Non-identity 90° rotation
      final beforeRotHash = _docGeometryHash(controller.document);
      controller.startPointer(
        pointerId: 74,
        pagePos: rotHandle,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 60000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      controller.updatePointer(
        pointerId: 74,
        pagePos: Vec2(bRot.center.x + 120, bRot.center.y),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 68000,
        kind: PointerDeviceKind.mouse,
      );
      expect(controller.lassoLiveRotationDegrees, isNotNull);
      controller.endPointer(
        pointerId: 74,
        pagePos: Vec2(bRot.center.x + 120, bRot.center.y),
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 76000,
      );
      expect(_docGeometryHash(controller.document), isNot(beforeRotHash));

      counts.dispose();
      controller.dispose();
    });
  });

  group('CanvasController characterization — Lasso commands & clipboard', () {
    test('delete, duplicate, recolor, lock/unlock, copy, cut, paste + undo/redo & notification counts', () {
      final controller = CanvasController(
        initialStrokes: <Stroke>[
          _seedStroke(id: 'c1', startX: 40, endX: 140, y: 80, zIndex: 1),
          _seedStroke(
            id: 'c2',
            startX: 40,
            endX: 140,
            y: 120,
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFDE047,
            zIndex: 2,
          ),
        ],
      );
      final objects = <PageObject>[
        const ShapePageObject(
          id: 'co1',
          x: 50,
          y: 140,
          width: 70,
          height: 40,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF000000,
        ),
        const TextPageObject(
          id: 'co2',
          x: 50,
          y: 200,
          width: 90,
          height: 30,
          text: 'Note',
          colorArgb: 0xFF000000,
        ),
      ];
      final bridge = controller.pageObjects;
      bridge.pageObjectsProvider = () => List<PageObject>.unmodifiable(objects);
      bridge.onAddObjectsForLasso = (added) => objects.addAll(added);
      bridge.onUpdateObjectsForLasso = (updated) {
        final byId = {for (final o in updated) o.id: o};
        for (var i = 0; i < objects.length; i++) {
          final repl = byId[objects[i].id];
          if (repl != null) objects[i] = repl;
        }
      };
      bridge.onRemoveObjectsForLasso = (ids) {
        final idSet = ids.toSet();
        final removed = objects.where((o) => idSet.contains(o.id)).toList();
        objects.removeWhere((o) => idSet.contains(o.id));
        return removed;
      };
      final counts = _SignalCounts(controller);

      // Select all strokes and objects
      controller.setLassoSelection(
        strokeIds: const <String>['c1', 'c2'],
        objectIds: const <String>['co1', 'co2'],
      );
      expect(counts.snapshot(), (1, 0, 1, 0));

      // 1. Recolor
      counts.reset();
      expect(
        controller.recolorLassoSelection(0xFF16A34A, colorFollowsTheme: true),
        isTrue,
      );
      expect(counts.snapshot(), (0, 0, 1, 1));
      expect(controller.document.strokeById('c1')!.style.colorArgb, 0xFF16A34A);
      expect(
        controller.document.strokeById('c1')!.style.colorFollowsTheme,
        isTrue,
      );
      // Highlighter never sets colorFollowsTheme=true.
      expect(
        controller.document.strokeById('c2')!.style.colorFollowsTheme,
        isFalse,
      );
      expect((objects[0] as ShapePageObject).strokeColorArgb, 0xFF16A34A);
      expect((objects[1] as TextPageObject).colorArgb, 0xFF16A34A);
      controller.undo();
      expect(controller.document.strokeById('c1')!.style.colorArgb, 0xFF1E293B);
      expect((objects[0] as ShapePageObject).strokeColorArgb, 0xFF000000);
      controller.redo();
      expect(controller.document.strokeById('c1')!.style.colorArgb, 0xFF16A34A);

      // 2. Lock / Unlock objects
      controller.setLassoSelection(objectIds: const <String>['co1']);
      counts.reset();
      expect(controller.setLassoObjectsLocked(true), isTrue);
      expect(objects[0].isLocked, isTrue);
      expect(counts.snapshot(), (1, 0, 1, 0));
      // Locking again when already locked returns false with 0 notifications.
      counts.reset();
      expect(controller.setLassoObjectsLocked(true), isFalse);
      expect(counts.snapshot(), (0, 0, 0, 0));

      // Unlock
      expect(controller.setLassoObjectsLocked(false), isTrue);
      expect(objects[0].isLocked, isFalse);

      // 3. Duplicate
      controller.setLassoSelection(
        strokeIds: const <String>['c1'],
        objectIds: const <String>['co1'],
      );
      counts.reset();
      expect(controller.duplicateLassoSelection(), isTrue);
      expect(controller.document.strokeCount, 3);
      expect(objects.length, 3);
      // setLassoSelection(1a,1t) + final(1t,1c) => (1, 0, 2, 1)
      expect(counts.snapshot(), (1, 0, 2, 1));
      controller.undo();
      expect(controller.document.strokeCount, 2);
      expect(objects.length, 2);
      controller.redo();
      expect(controller.document.strokeCount, 3);
      expect(objects.length, 3);

      // 4. Copy + Paste (same page offset & cross-page edge clamping)
      // Note: undo/redo cleared selection, so re-select c1 & co1.
      expect(controller.hasLassoSelection, isFalse);
      controller.setLassoSelection(
        strokeIds: const <String>['c1'],
        objectIds: const <String>['co1'],
      );
      final clip = controller.copyLassoSelection();
      expect(clip, isNotNull);
      expect(clip!.strokes.length, 1);
      expect(clip.objects.length, 1);

      counts.reset();
      expect(
        controller.pasteLassoClipboard(clip, applySamePageOffset: true),
        isTrue,
      );
      expect(controller.document.strokeCount, 4);
      expect(objects.length, 4);
      expect(counts.snapshot(), (1, 0, 2, 1));

      // Paste with out-of-bounds clipboard and applySamePageOffset: false (clamps inside page).
      final farClip = LassoClipboardData(
        strokes: <Stroke>[
          _seedStroke(id: 'far', startX: 650, endX: 700, y: 900, zIndex: 1),
        ],
        objects: const <PageObject>[],
        bounds: const Rect2D(650, 895, 700, 905),
      );
      expect(
        controller.pasteLassoClipboard(farClip, applySamePageOffset: false),
        isTrue,
      );
      // dx = (595 - 8) - 700 = -113; dy = (842 - 8) - 905 = -71
      expect(
        controller.document.strokes.last.points.last.x,
        closeTo(587.0, 1e-6),
      );
      expect(
        controller.document.strokes.last.points.last.y,
        closeTo(829.0, 1e-6),
      );

      // Paste with negative out-of-bounds clipboard (clamps left/top to 8.0).
      final negClip = LassoClipboardData(
        strokes: <Stroke>[
          _seedStroke(id: 'neg', startX: -50, endX: -10, y: -20, zIndex: 1),
        ],
        objects: const <PageObject>[],
        bounds: const Rect2D(-50, -25, -10, -15),
      );
      expect(
        controller.pasteLassoClipboard(negClip, applySamePageOffset: false),
        isTrue,
      );
      expect(
        controller.document.strokes.last.points.first.x,
        closeTo(8.0, 1e-6),
      );
      expect(
        controller.document.strokes.last.points.first.y,
        closeTo(13.0, 1e-6),
      );

      // 5. Cut (copies & deletes atomically)
      controller.setLassoSelection(
        strokeIds: const <String>['c1'],
        objectIds: const <String>['co1'],
      );
      final countBeforeCut = controller.document.strokeCount;
      final objBeforeCut = objects.length;
      counts.reset();
      final cutClip = controller.cutLassoSelection();
      expect(cutClip, isNotNull);
      expect(controller.document.strokeCount, countBeforeCut - 1);
      expect(objects.length, objBeforeCut - 1);
      // clearLassoSelection(1a,1t) + deleteLassoSelection(1t,1c) => (1, 0, 2, 1)
      expect(counts.snapshot(), (1, 0, 2, 1));
      controller.undo();
      expect(controller.document.strokeCount, countBeforeCut);
      expect(objects.length, objBeforeCut);

      // 6. Delete strokes-only
      controller.setLassoSelection(strokeIds: const <String>['c2']);
      counts.reset();
      controller.deleteLassoSelection();
      expect(controller.document.strokeById('c2'), isNull);
      expect(counts.snapshot(), (1, 0, 2, 1));
      controller.undo();
      expect(controller.document.strokeById('c2'), isNotNull);

      counts.dispose();
      controller.dispose();
    });
  });

  group(
    'CanvasController characterization — Page ops & diagnostics throttling',
    () {
      test('hydrateInitialStrokes, clearPage, recordRejectedTouch, diagnostics throttle', () {
        final controller = CanvasController();
        final counts = _SignalCounts(controller);

        final s1 = _seedStroke(
          id: 'h1',
          startX: 10,
          endX: 50,
          y: 20,
          zIndex: 1,
        );
        controller.hydrateInitialStrokes(<Stroke>[s1]);
        expect(controller.document.strokeCount, 1);
        expect(controller.canUndo, isFalse);
        expect(counts.snapshot(), (0, 0, 0, 1));

        // Duplicate id is ignored
        counts.reset();
        controller.hydrateInitialStrokes(<Stroke>[s1]);
        expect(counts.snapshot(), (0, 0, 0, 0));

        // recordRejectedTouch
        controller.recordRejectedTouch();
        expect(controller.diagnostics.value.rejectedTouchEvents, 1);
        expect(
          controller.diagnostics.value.lastPointerKind,
          PointerDeviceKind.touch,
        );

        // notifyHistoryChanged
        counts.reset();
        controller.notifyHistoryChanged();
        expect(counts.snapshot(), (0, 0, 1, 0));

        // Diagnostics throttle: updates on PointerMove ONLY when observed and >= 100ms elapsed.
        var diagNotifications = 0;
        void diagListener() => diagNotifications++;
        controller.diagnostics.addListener(diagListener);

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );
        controller.startPointer(
          pointerId: 90,
          pagePos: const Vec2(20, 40),
          pressure: 0.3,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 100000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        expect(diagNotifications, 1);
        // +50ms -> throttled
        controller.updatePointer(
          pointerId: 90,
          pagePos: const Vec2(30, 40),
          pressure: 0.5,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 150000,
          kind: PointerDeviceKind.stylus,
        );
        expect(diagNotifications, 1);
        // +100ms -> fires!
        controller.updatePointer(
          pointerId: 90,
          pagePos: const Vec2(40, 40),
          pressure: 0.7,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 200000,
          kind: PointerDeviceKind.stylus,
        );
        expect(diagNotifications, 2);
        expect(controller.diagnostics.value.lastPressure, 0.7);
        controller.cancelPointer(90);
        controller.diagnostics.removeListener(diagListener);

        // clearPage + undo
        counts.reset();
        controller.clearPage();
        expect(controller.document.strokeCount, 0);
        expect(counts.snapshot(), (0, 0, 1, 1));
        controller.undo();
        expect(controller.document.strokeCount, 1);

        counts.dispose();
        controller.dispose();
      });
    },
  );
}
