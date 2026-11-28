import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/lasso_floating_toolbar.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Stroke _makeStroke({
  required String id,
  required double startX,
  required double startY,
  required double endX,
  required double endY,
  int steps = 8,
  int colorArgb = 0xFF1A1D24,
  int zIndex = 0,
}) {
  final pts = <StrokePoint>[];
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    pts.add(
      StrokePoint(
        x: startX + (endX - startX) * t,
        y: startY + (endY - startY) * t,
        pressure: 0.6,
        timestampMicros: i * 8000,
      ),
    );
  }
  return Stroke(
    id: id,
    style: StrokeStyle(
      toolType: InkToolType.ballpoint,
      colorArgb: colorArgb,
      baseWidth: 2.6,
    ),
    points: pts,
    zIndex: zIndex,
  );
}

void main() {
  group('Milestone 7: AdvancedLassoEngine modes, filters & Full Selection Only',
      () {
    test('rectangular partial vs Full Selection Only for strokes and objects',
        () {
      final doc = PageInkDocument();
      // Fully inside [50..200, 50..200]
      doc.addStroke(
        _makeStroke(
          id: 's_inside',
          startX: 80,
          startY: 80,
          endX: 160,
          endY: 140,
        ),
      );
      // Starts inside (150,100) and exits outside to (260,100)
      doc.addStroke(
        _makeStroke(
          id: 's_partial',
          startX: 150,
          startY: 100,
          endX: 260,
          endY: 100,
        ),
      );

      final objects = <PageObject>[
        const ShapePageObject(
          id: 'obj_inside',
          x: 70,
          y: 70,
          width: 60,
          height: 50,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
          strokeWidth: 2.0,
        ),
        const TextPageObject(
          id: 'obj_partial',
          x: 170,
          y: 120,
          width: 90,
          height: 50,
          text: 'Hello',
          colorArgb: 0xFF1A1D24,
          fontSize: 16,
        ),
      ];

      const rect = Rect2D(50, 50, 200, 200);

      // Partial mode (default): selects both inside and partially intersecting.
      final partialSel = AdvancedLassoEngine.selectRectangular(
        rect: rect,
        index: doc.spatialIndex,
        objects: objects,
        filter: const LassoFilterConfig(fullSelectionOnly: false),
      );
      expect(
        partialSel.strokeIds.toSet(),
        equals(<String>{'s_inside', 's_partial'}),
      );
      expect(
        partialSel.objectIds.toSet(),
        equals(<String>{'obj_inside', 'obj_partial'}),
      );

      // Full Selection Only: selects ONLY completely enclosed items.
      final fullSel = AdvancedLassoEngine.selectRectangular(
        rect: rect,
        index: doc.spatialIndex,
        objects: objects,
        filter: const LassoFilterConfig(fullSelectionOnly: true),
      );
      expect(fullSel.strokeIds, equals(<String>['s_inside']));
      expect(fullSel.objectIds, equals(<String>['obj_inside']));
    });

    test('freehand polygon partial vs Full Selection Only', () {
      final doc = PageInkDocument();
      doc.addStroke(
        _makeStroke(
          id: 's_in',
          startX: 120,
          startY: 120,
          endX: 170,
          endY: 160,
        ),
      );
      doc.addStroke(
        _makeStroke(
          id: 's_cross',
          startX: 150,
          startY: 150,
          endX: 280,
          endY: 150,
        ),
      );

      const poly = <Vec2>[
        Vec2(100, 100),
        Vec2(200, 100),
        Vec2(200, 200),
        Vec2(100, 200),
      ];

      final partial = AdvancedLassoEngine.selectFreehand(
        polygon: poly,
        index: doc.spatialIndex,
        objects: const <PageObject>[],
        filter: const LassoFilterConfig(fullSelectionOnly: false),
      );
      expect(partial.strokeIds.toSet(), equals(<String>{'s_in', 's_cross'}));

      final full = AdvancedLassoEngine.selectFreehand(
        polygon: poly,
        index: doc.spatialIndex,
        objects: const <PageObject>[],
        filter: const LassoFilterConfig(fullSelectionOnly: true),
      );
      expect(full.strokeIds, equals(<String>['s_in']));
    });

    test('all 5 per-type filters selectively include/exclude each element kind',
        () {
      final doc = PageInkDocument()
        ..addStroke(
          _makeStroke(
            id: 'ink_1',
            startX: 60,
            startY: 60,
            endX: 120,
            endY: 60,
          ),
        );
      final objects = <PageObject>[
        const ShapePageObject(
          id: 'shape_1',
          x: 60,
          y: 70,
          width: 60,
          height: 40,
          shapeKind: PresetShapeKind.circle,
          strokeColorArgb: 0xFF1A1D24,
          strokeWidth: 2.0,
        ),
        const TextPageObject(
          id: 'text_1',
          x: 60,
          y: 120,
          width: 80,
          height: 30,
          text: 'Note',
          colorArgb: 0xFF1A1D24,
          fontSize: 14,
        ),
        const ImagePageObject(
          id: 'img_1',
          x: 60,
          y: 160,
          width: 60,
          height: 40,
          imageRelPath: 'assets/a.png',
        ),
        const StickyNotePageObject(
          id: 'sticky_1',
          x: 60,
          y: 210,
          width: 70,
          height: 50,
          text: 'Memo',
          noteColor: StickyNoteColor.yellow,
        ),
      ];
      const allRect = Rect2D(40, 40, 200, 300);

      // Ink only
      final inkOnly = AdvancedLassoEngine.selectRectangular(
        rect: allRect,
        index: doc.spatialIndex,
        objects: objects,
        filter: const LassoFilterConfig(
          includeInk: true,
          includeShapes: false,
          includeText: false,
          includeImages: false,
          includeStickyNotes: false,
        ),
      );
      expect(inkOnly.strokeIds, equals(<String>['ink_1']));
      expect(inkOnly.objectIds, isEmpty);

      // Shapes + Sticky Notes only
      final shapesAndSticky = AdvancedLassoEngine.selectRectangular(
        rect: allRect,
        index: doc.spatialIndex,
        objects: objects,
        filter: const LassoFilterConfig(
          includeInk: false,
          includeShapes: true,
          includeText: false,
          includeImages: false,
          includeStickyNotes: true,
        ),
      );
      expect(shapesAndSticky.strokeIds, isEmpty);
      expect(
        shapesAndSticky.objectIds.toSet(),
        equals(<String>{'shape_1', 'sticky_1'}),
      );

      // Text + Images only
      final textAndImg = AdvancedLassoEngine.selectRectangular(
        rect: allRect,
        index: doc.spatialIndex,
        objects: objects,
        filter: const LassoFilterConfig(
          includeInk: false,
          includeShapes: false,
          includeText: true,
          includeImages: true,
          includeStickyNotes: false,
        ),
      );
      expect(textAndImg.strokeIds, isEmpty);
      expect(
        textAndImg.objectIds.toSet(),
        equals(<String>{'text_1', 'img_1'}),
      );
    });

    test('tap-to-select hits strokes, objects, and locked objects', () {
      final doc = PageInkDocument()
        ..addStroke(
          _makeStroke(
            id: 'tap_stroke',
            startX: 40,
            startY: 50,
            endX: 160,
            endY: 50,
          ),
        );
      const lockedShape = ShapePageObject(
        id: 'locked_box',
        x: 200,
        y: 200,
        width: 80,
        height: 60,
        shapeKind: PresetShapeKind.square,
        strokeColorArgb: 0xFF1A1D24,
        strokeWidth: 2.0,
        isLocked: true,
      );

      final hitStroke = AdvancedLassoEngine.selectByTap(
        point: const Vec2(100, 54),
        index: doc.spatialIndex,
        objects: const <PageObject>[lockedShape],
        filter: const LassoFilterConfig(),
      );
      expect(hitStroke.strokeIds, equals(<String>['tap_stroke']));
      expect(hitStroke.objectIds, isEmpty);

      // Direct tap CAN select a locked object so the user can unlock it!
      final hitLocked = AdvancedLassoEngine.selectByTap(
        point: const Vec2(240, 230),
        index: doc.spatialIndex,
        objects: const <PageObject>[lockedShape],
        filter: const LassoFilterConfig(),
      );
      expect(hitLocked.objectIds, equals(<String>['locked_box']));
      expect(hitLocked.allObjectsLocked, isTrue);
      expect(hitLocked.hasUnlockedContent, isFalse);

      // Marquee selection MUST skip locked objects.
      final marquee = AdvancedLassoEngine.selectRectangular(
        rect: const Rect2D(180, 180, 320, 300),
        index: doc.spatialIndex,
        objects: const <PageObject>[lockedShape],
        filter: const LassoFilterConfig(),
      );
      expect(marquee.isEmpty, isTrue);
    });
  });

  group('Milestone 7: Handles, 15° Snap Rotation, Auto-Flip & Viewport Clamping',
      () {
    test('rotation stem flips downward when bounds.top < 36pt', () {
      const nearTop = Rect2D(100, 20, 220, 100);
      const safeMid = Rect2D(100, 80, 220, 160);

      expect(AdvancedLassoEngine.shouldFlipRotationStemDown(nearTop), isTrue);
      expect(AdvancedLassoEngine.shouldFlipRotationStemDown(safeMid), isFalse);

      final flippedPos = AdvancedLassoEngine.handlePosition(
        nearTop,
        LassoHandleKind.rotateStem,
        zoom: 1.0,
      );
      expect(flippedPos.y, greaterThan(nearTop.bottom));

      final normalPos = AdvancedLassoEngine.handlePosition(
        safeMid,
        LassoHandleKind.rotateStem,
        zoom: 1.0,
      );
      expect(normalPos.y, lessThan(safeMid.top));
    });

    test('handle radius & stem length stay zoom-invariant across 50%–300%', () {
      for (final zoom in const <double>[0.5, 1.0, 2.0, 3.0]) {
        final rPage = AdvancedLassoEngine.handleVisualRadiusForZoom(zoom);
        final stemPage = AdvancedLassoEngine.rotationStemLengthForZoom(zoom);
        // Screen-space size = pageSize * zoom must stay constant!
        expect(
          rPage * zoom,
          closeTo(AdvancedLassoEngine.handleVisualScreenPx * 0.5, 1e-4),
        );
        expect(
          stemPage * zoom,
          closeTo(AdvancedLassoEngine.rotationStemScreenPx, 1e-4),
        );
      }
    });

    test('snapAngleRadians snaps cleanly to exact 15° increments', () {
      expect(
        AdvancedLassoEngine.snapAngleRadians(14.0 * math.pi / 180.0),
        closeTo(15.0 * math.pi / 180.0, 1e-6),
      );
      expect(
        AdvancedLassoEngine.snapAngleRadians(47.0 * math.pi / 180.0),
        closeTo(45.0 * math.pi / 180.0, 1e-6),
      );
      expect(
        AdvancedLassoEngine.snapAngleRadians(-88.0 * math.pi / 180.0),
        closeTo(-90.0 * math.pi / 180.0, 1e-6),
      );
    });

    test('LassoFloatingToolbar.computeClampedPosition clamps on all 4 edges',
        () {
      const vp = Size(800, 600);

      // Near top edge: flips below selection and never overlaps top toolbar.
      final topPos = LassoFloatingToolbar.computeClampedPosition(
        selectionViewportRect: const Rect.fromLTWH(300, 40, 120, 60),
        viewportSize: vp,
      );
      expect(topPos.dy, greaterThanOrEqualTo(100.0));

      // Off left edge: clamped to margin.
      final leftPos = LassoFloatingToolbar.computeClampedPosition(
        selectionViewportRect: const Rect.fromLTWH(-40, 260, 80, 80),
        viewportSize: vp,
      );
      expect(leftPos.dx, equals(LassoFloatingToolbar.edgeMargin));

      // Off right edge: clamped inside right bound.
      final rightPos = LassoFloatingToolbar.computeClampedPosition(
        selectionViewportRect: const Rect.fromLTWH(760, 260, 80, 80),
        viewportSize: vp,
      );
      expect(
        rightPos.dx + LassoFloatingToolbar.estimatedWidth,
        lessThanOrEqualTo(vp.width - LassoFloatingToolbar.edgeMargin + 0.01),
      );

      // Off bottom edge: stays inside bottom bound.
      final bottomPos = LassoFloatingToolbar.computeClampedPosition(
        selectionViewportRect: const Rect.fromLTWH(300, 580, 120, 80),
        viewportSize: vp,
      );
      expect(
        bottomPos.dy + LassoFloatingToolbar.estimatedHeight,
        lessThanOrEqualTo(vp.height - LassoFloatingToolbar.edgeMargin + 0.01),
      );
    });
  });

  group('Milestone 7: Object Lock, Backwards-Compat JSON & Atomic Transforms',
      () {
    test('PageSidecarData JSON round-trip preserves isLocked and legacy defaults',
        () {
      // Legacy JSON without any isLocked key must decode with isLocked == false.
      const legacyJson = '''
{
  "version": 1,
  "objects": [
    {"type":"shape","id":"s1","x":10,"y":20,"width":80,"height":40,"shapeKind":"square","strokeColorArgb":4279901476,"strokeWidth":2.0},
    {"type":"text","id":"t1","x":10,"y":70,"width":100,"height":40,"text":"Legacy","colorArgb":4279901476,"fontSize":16},
    {"type":"image","id":"i1","x":10,"y":120,"width":90,"height":60,"imageRelPath":"img/a.png"},
    {"type":"sticky","id":"n1","x":10,"y":190,"width":90,"height":90,"text":"Old","noteColor":"yellow"}
  ]
}
''';
      final decodedLegacy = PageSidecarData.decodeJson(legacyJson);
      expect(decodedLegacy.objects.length, equals(4));
      expect(decodedLegacy.objects.every((o) => !o.isLocked), isTrue);

      // Round-trip with isLocked == true on all 4 types.
      final lockedSidecar = PageSidecarData(
        objects: [
          for (final o in decodedLegacy.objects) o.copyWithLocked(true),
        ],
      );
      final roundTripped =
          PageSidecarData.decodeJson(lockedSidecar.encodeJson());
      expect(roundTripped.objects.length, equals(4));
      expect(roundTripped.objects.every((o) => o.isLocked), isTrue);
    });

    test('locked object cannot be removed or dragged, but can be unlocked with Undo',
        () {
      final page = EditorPageSession(id: 'p_lock');
      addTearDown(page.dispose);

      const shape = ShapePageObject(
        id: 'sh_1',
        x: 100,
        y: 100,
        width: 100,
        height: 80,
        shapeKind: PresetShapeKind.square,
        strokeColorArgb: 0xFF1A1D24,
        strokeWidth: 2.0,
      );
      page.addObject(shape);
      final cc = page.canvasController;

      // Tap-select and lock via Lasso.
      cc.setLassoSelection(objectIds: const <String>['sh_1']);
      cc.setLassoObjectsLocked(true);
      expect(page.objectById('sh_1')!.isLocked, isTrue);

      // Direct removal guard refuses to delete locked object.
      page.removeObjectUndoable('sh_1');
      expect(page.objectById('sh_1'), isNotNull);

      // Lasso delete refuses to delete locked object.
      cc.deleteLassoSelection();
      expect(page.objectById('sh_1'), isNotNull);

      // Unlock via Lasso action -> Undo restores locked state, Redo unlocks.
      cc.setLassoObjectsLocked(false);
      expect(page.objectById('sh_1')!.isLocked, isFalse);

      cc.undo();
      expect(page.objectById('sh_1')!.isLocked, isTrue);

      cc.redo();
      expect(page.objectById('sh_1')!.isLocked, isFalse);
    });

    test('unified 4-corner resize and 15° rotation commit ONE atomic Undo/Redo step',
        () {
      final page = EditorPageSession(id: 'p_transform');
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.document.addStroke(
        _makeStroke(
          id: 'st_1',
          startX: 100,
          startY: 100,
          endX: 200,
          endY: 100,
        ),
      );
      page.addObject(
        const ShapePageObject(
          id: 'ob_1',
          x: 100,
          y: 120,
          width: 100,
          height: 80,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
          strokeWidth: 2.0,
        ),
      );

      const lassoTool = EditorToolState(
        activeMode: EditorActiveMode.lasso,
        lassoMode: LassoMode.rectangular,
      );

      // Rectangular select both stroke and object.
      cc.startPointer(
        pointerId: 1,
        pagePos: const Vec2(80, 80),
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
        zoom: 1.0,
      );
      cc.updatePointer(
        pointerId: 1,
        pagePos: const Vec2(220, 220),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 10000,
        kind: PointerDeviceKind.mouse,
      );
      cc.endPointer(
        pointerId: 1,
        pagePos: const Vec2(220, 220),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 20000,
      );

      expect(cc.advancedLassoSelection.strokeIds, equals(<String>['st_1']));
      expect(cc.advancedLassoSelection.objectIds, equals(<String>['ob_1']));

      final origBounds = cc.advancedLassoSelection.bounds;
      final origObjW = page.objectById('ob_1')!.width;
      final origStrokeW = cc.document.strokes.first.bounds.width;

      // Drag bottom-right corner outward to scale up.
      final brHandle = AdvancedLassoEngine.handlePosition(
        origBounds,
        LassoHandleKind.bottomRight,
        zoom: 1.0,
      );
      cc.startPointer(
        pointerId: 2,
        pagePos: brHandle,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 30000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
        zoom: 1.0,
      );
      cc.updatePointer(
        pointerId: 2,
        pagePos: Vec2(brHandle.x + 60, brHandle.y + 60),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 40000,
        kind: PointerDeviceKind.mouse,
      );
      cc.endPointer(
        pointerId: 2,
        pagePos: Vec2(brHandle.x + 60, brHandle.y + 60),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 50000,
      );

      final scaledObjW = page.objectById('ob_1')!.width;
      expect(scaledObjW, greaterThan(origObjW + 30.0));
      expect(
        cc.document.strokes.first.bounds.width,
        greaterThan(origStrokeW + 30.0),
      );

      // ONE Undo reverts BOTH stroke and object to original size!
      cc.undo();
      expect(page.objectById('ob_1')!.width, closeTo(origObjW, 1e-3));
      expect(cc.document.strokes.first.bounds.width, closeTo(origStrokeW, 1e-2));

      // ONE Redo reapplies BOTH!
      cc.redo();
      expect(page.objectById('ob_1')!.width, closeTo(scaledObjW, 1e-3));

      // Re-select after redo (undo/redo clears stale selection boxes).
      cc.setLassoSelection(
        strokeIds: const <String>['st_1'],
        objectIds: const <String>['ob_1'],
      );
      // Now drag the rotation stem 90° clockwise and verify 15° snap + Undo!
      final selAfterResize = cc.advancedLassoSelection;
      final rotHandle = AdvancedLassoEngine.handlePosition(
        selAfterResize.bounds,
        LassoHandleKind.rotateStem,
        zoom: 1.0,
      );
      final center = selAfterResize.bounds.center;
      final strokeFirstBeforeRot = cc.document.strokes.first.points.first;

      cc.startPointer(
        pointerId: 3,
        pagePos: rotHandle,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 60000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
        zoom: 1.0,
      );
      // Move pointer 90° clockwise from top (to the right of center).
      cc.updatePointer(
        pointerId: 3,
        pagePos: Vec2(center.x + 120, center.y),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 70000,
        kind: PointerDeviceKind.mouse,
      );
      expect(cc.lassoLiveRotationDegrees, closeTo(90.0, 1e-3));
      cc.endPointer(
        pointerId: 3,
        pagePos: Vec2(center.x + 120, center.y),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 80000,
      );

      final strokeFirstAfterRot = cc.document.strokes.first.points.first;
      expect(
        (strokeFirstAfterRot.x - strokeFirstBeforeRot.x).abs() +
            (strokeFirstAfterRot.y - strokeFirstBeforeRot.y).abs(),
        greaterThan(20.0),
      );

      // ONE Undo reverts rotation cleanly.
      cc.undo();
      expect(
        cc.document.strokes.first.points.first.x,
        closeTo(strokeFirstBeforeRot.x, 1e-2),
      );
      expect(
        cc.document.strokes.first.points.first.y,
        closeTo(strokeFirstBeforeRot.y, 1e-2),
      );
    });
  });

  group('Milestone 7: Duplicate, Recolor & Cross-Page Cut/Copy/Paste', () {
    test('Duplicate, Recolor, and Cross-Page Copy/Cut/Paste are atomic Undoable',
        () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);

      // Add a 2nd page (moves current index to 1) then return to page 0.
      notebook.addBlankPage();
      notebook.previousPage();
      expect(notebook.currentPageIndex, equals(0));

      final page0 = notebook.pages[0];
      final page1 = notebook.pages[1];
      final cc0 = page0.canvasController;
      final cc1 = page1.canvasController;

      final stroke = _makeStroke(
        id: 'orig_s',
        startX: 100,
        startY: 100,
        endX: 180,
        endY: 120,
        colorArgb: 0xFF1A1D24,
      );
      const shape = ShapePageObject(
        id: 'orig_shape',
        x: 100,
        y: 140,
        width: 80,
        height: 50,
        shapeKind: PresetShapeKind.square,
        strokeColorArgb: 0xFF1A1D24,
        strokeWidth: 2.0,
      );
      const textObj = TextPageObject(
        id: 'orig_text',
        x: 100,
        y: 200,
        width: 90,
        height: 30,
        text: 'Formula',
        colorArgb: 0xFF1A1D24,
        fontSize: 16,
      );
      cc0.document.addStroke(stroke);
      page0.addObject(shape);
      page0.addObject(textObj);

      cc0.setLassoSelection(
        strokeIds: const <String>['orig_s'],
        objectIds: const <String>['orig_shape', 'orig_text'],
      );

      // 1. Recolor all selected strokes, shapes, and text in 1 atomic step.
      const crimson = 0xFFDC2626;
      cc0.recolorLassoSelection(crimson);
      expect(cc0.document.strokes.single.style.colorArgb, equals(crimson));
      expect(
        (page0.objectById('orig_shape') as ShapePageObject).strokeColorArgb,
        equals(crimson),
      );
      expect(
        (page0.objectById('orig_text') as TextPageObject).colorArgb,
        equals(crimson),
      );

      cc0.undo();
      expect(cc0.document.strokes.single.style.colorArgb, equals(0xFF1A1D24));
      expect(
        (page0.objectById('orig_shape') as ShapePageObject).strokeColorArgb,
        equals(0xFF1A1D24),
      );
      cc0.redo();
      expect(cc0.document.strokes.single.style.colorArgb, equals(crimson));

      // Re-select after redo before testing Duplicate.
      cc0.setLassoSelection(
        strokeIds: const <String>['orig_s'],
        objectIds: const <String>['orig_shape', 'orig_text'],
      );

      // 2. Duplicate clones with smart offset in 1 atomic Undo step.
      expect(cc0.duplicateLassoSelection(), isTrue);
      expect(cc0.document.strokeCount, equals(2));
      expect(page0.objects.length, equals(4));
      expect(cc0.advancedLassoSelection.strokeIds.length, equals(1));
      expect(cc0.advancedLassoSelection.objectIds.length, equals(2));

      cc0.undo();
      expect(cc0.document.strokeCount, equals(1));
      expect(page0.objects.length, equals(2));

      // 3. Cross-page Copy from Page 0 -> Paste into Page 1.
      cc0.setLassoSelection(
        strokeIds: const <String>['orig_s'],
        objectIds: const <String>['orig_shape', 'orig_text'],
      );
      expect(notebook.copyCurrentPageLasso(), isTrue);
      expect(notebook.hasLassoClipboard, isTrue);

      notebook.nextPage();
      expect(notebook.currentPageIndex, equals(1));
      expect(notebook.pasteLassoToCurrentPage(), isTrue);
      expect(cc1.document.strokeCount, equals(1));
      expect(page1.objects.length, equals(2));
      expect(cc1.advancedLassoSelection.totalCount, equals(3));

      // Atomic Undo on Page 1 removes all pasted strokes + objects in 1 step!
      cc1.undo();
      expect(cc1.document.strokeCount, equals(0));
      expect(page1.objects, isEmpty);

      // 4. Cross-page Cut from Page 0 -> Paste into Page 1.
      notebook.previousPage();
      expect(notebook.currentPageIndex, equals(0));
      cc0.setLassoSelection(
        strokeIds: const <String>['orig_s'],
        objectIds: const <String>['orig_shape'],
      );
      expect(notebook.cutCurrentPageLasso(), isTrue);
      expect(cc0.document.strokeCount, equals(0));
      expect(page0.objects.length, equals(1)); // Only orig_text remains

      notebook.nextPage();
      expect(notebook.pasteLassoToCurrentPage(), isTrue);
      expect(cc1.document.strokeCount, equals(1));
      expect(page1.objects.length, equals(1));
    });
  });

  group('Milestone 7: Lasso Preferences Persistence', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ink_notes_m7_prefs_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists all 7 M7 Lasso settings and falls back cleanly on legacy JSON',
        () async {
      final container1 = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
      );
      final notifier1 = container1.read(editorToolProvider.notifier);
      await notifier1.ensureLoaded();

      notifier1.setLassoMode(LassoMode.rectangular);
      notifier1.setLassoFullSelectionOnly(true);
      notifier1.setLassoFilterInk(false);
      notifier1.setLassoFilterShapes(true);
      notifier1.setLassoFilterText(false);
      notifier1.setLassoFilterImages(false);
      notifier1.setLassoFilterStickyNotes(true);
      await notifier1.flushSave();
      container1.dispose();

      final container2 = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
      );
      addTearDown(container2.dispose);
      final notifier2 = container2.read(editorToolProvider.notifier);
      await notifier2.ensureLoaded();

      final restored = container2.read(editorToolProvider);
      expect(restored.lassoMode, equals(LassoMode.rectangular));
      expect(restored.lassoFullSelectionOnly, isTrue);
      expect(restored.lassoFilterInk, isFalse);
      expect(restored.lassoFilterShapes, isTrue);
      expect(restored.lassoFilterText, isFalse);
      expect(restored.lassoFilterImages, isFalse);
      expect(restored.lassoFilterStickyNotes, isTrue);

      // Legacy preferences JSON without M7 keys falls back to safe defaults.
      final file = await dirs.preferencesFile();
      await file.writeAsString(
        '{"version":1,"activeMode":"fountainPen"}',
        flush: true,
      );
      final legacy = await EditorPreferencesStore(directories: dirs).load();
      expect(legacy.lassoMode, equals(LassoMode.freehand));
      expect(legacy.lassoFullSelectionOnly, isFalse);
      expect(legacy.lassoFilterInk, isTrue);
      expect(legacy.lassoFilterShapes, isTrue);
      expect(legacy.lassoFilterText, isTrue);
      expect(legacy.lassoFilterImages, isTrue);
      expect(legacy.lassoFilterStickyNotes, isTrue);
    });
  });

  group('Milestone 7: Lasso Popover & Floating Toolbar Widget Integration', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ink_notes_m7_widget_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets(
        '2nd tap opens LassoSettingsPopover and active selection shows LassoFloatingToolbar',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
          child: const InkNotesApp(home: EditorScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold)),
      );

      final lassoBtn = find.byKey(const Key('toolbar_lasso_button'));
      expect(lassoBtn, findsOneWidget);

      // 1st tap: activates Lasso without opening popover.
      await tester.tap(lassoBtn);
      await tester.pump();
      expect(
        container.read(editorToolProvider).activeMode,
        equals(EditorActiveMode.lasso),
      );
      expect(find.byKey(const Key('lasso_settings_popover')), findsNothing);

      // 2nd tap: opens Lasso settings popover.
      await tester.tap(lassoBtn);
      await tester.pump();
      expect(find.byKey(const Key('lasso_settings_popover')), findsOneWidget);

      // Switch to Rectangular mode & toggle filters + Full Selection Only.
      await tester.tap(find.byKey(const Key('lasso_mode_rectangular')));
      await tester.pump();
      expect(
        container.read(editorToolProvider).lassoMode,
        equals(LassoMode.rectangular),
      );

      await tester.tap(find.byKey(const Key('lasso_filter_shapes')));
      await tester.pump();
      expect(container.read(editorToolProvider).lassoFilterShapes, isFalse);

      await tester.tap(find.byKey(const Key('lasso_full_selection_switch')));
      await tester.pump();
      expect(
        container.read(editorToolProvider).lassoFullSelectionOnly,
        isTrue,
      );

      // Close popover.
      await tester.tap(lassoBtn);
      await tester.pump();
      expect(find.byKey(const Key('lasso_settings_popover')), findsNothing);

      // Flush preferences save from the EditorScreen ProviderScope before
      // mounting the standalone LassoFloatingToolbar test harness.
      await tester.runAsync(
        () => container.read(editorToolProvider.notifier).flushSave(),
      );
      await tester.pumpAndSettle();

      // Verify LassoFloatingToolbar rendering & actions directly.
      var duplicated = false;
      int? recoloredArgb;
      var deleted = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
          child: InkNotesApp(
            home: Scaffold(
              body: Center(
                child: LassoFloatingToolbar(
                  selection: AdvancedLassoSelection(
                    strokeIds: const <String>['s1'],
                    objectIds: const <String>['o1'],
                    bounds: const Rect2D(100, 100, 220, 200),
                  ),
                  hasClipboard: true,
                  onDuplicate: () => duplicated = true,
                  onRecolor: (argb, {colorFollowsTheme = false}) =>
                      recoloredArgb = argb,
                  onToggleLock: (_) {},
                  onScreenshot: () {},
                  onCut: () {},
                  onCopy: () {},
                  onPaste: () {},
                  onDelete: () => deleted = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('lasso_floating_toolbar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('lasso_action_duplicate')));
      await tester.pump();
      expect(duplicated, isTrue);

      await tester.tap(find.byKey(const Key('lasso_action_recolor')));
      await tester.pump();
      final swatchKey = ValueKey(
        'lasso_recolor_${EditorToolState.penPalette.first.toRadixString(16)}',
      );
      await tester.tap(find.byKey(swatchKey));
      await tester.pump();
      expect(recoloredArgb, equals(EditorToolState.penPalette.first));

      await tester.tap(find.byKey(const Key('lasso_action_delete')));
      await tester.pump();
      expect(deleted, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });
}
