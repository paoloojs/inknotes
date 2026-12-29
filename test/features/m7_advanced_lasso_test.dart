// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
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
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/lasso_selection_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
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
  group(
    'Milestone 7: AdvancedLassoEngine modes, filters & Full Selection Only',
    () {
      test(
        'rectangular partial vs Full Selection Only for strokes and objects',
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
        },
      );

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

      test(
        'all 5 per-type filters selectively include/exclude each element kind',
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
        },
      );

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
    },
  );

  group('Milestone 7: Handles, 15° Snap Rotation, Auto-Flip & Viewport Clamping', () {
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

    test(
      'LassoFloatingToolbar.computeClampedPosition clamps on all 4 edges',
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
      },
    );
  });

  group('Milestone 7: Object Lock, Backwards-Compat JSON & Atomic Transforms', () {
    test(
      'PageSidecarData JSON round-trip preserves isLocked and legacy defaults',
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
        final roundTripped = PageSidecarData.decodeJson(
          lockedSidecar.encodeJson(),
        );
        expect(roundTripped.objects.length, equals(4));
        expect(roundTripped.objects.every((o) => o.isLocked), isTrue);
      },
    );

    test('locked object cannot be removed or dragged, but can be unlocked with Undo', () {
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

    test('unified 4-corner resize and 15° rotation commit ONE atomic Undo/Redo step', () {
      final page = EditorPageSession(id: 'p_transform');
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.document.addStroke(
        _makeStroke(id: 'st_1', startX: 100, startY: 100, endX: 200, endY: 100),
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
      expect(
        cc.document.strokes.first.bounds.width,
        closeTo(origStrokeW, 1e-2),
      );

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
    test(
      'Duplicate, Recolor, and Cross-Page Copy/Cut/Paste are atomic Undoable',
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
      },
    );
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

    test(
      'persists all 7 M7 Lasso settings and falls back cleanly on legacy JSON',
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
      },
    );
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
      },
    );
  });

  group('Cross-Page Lasso Drag, Transfer & Out-of-Bounds Clamping', () {
    test(
      'transfers strokes and PageObjects bidirectionally (P1->P2 and P2->P1) '
      'with exact coordinates, Undo/Redo, and dirty tracking on both pages',
      () async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_cross_lasso_',
        );
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final repo = LibraryRepository(
          database: db,
          storage: PageStorageService(directories: dirs),
        );
        final createdNb = await repo.createNotebook(title: 'CrossLassoNB');
        final notebook = NotebookEditorController(
          notebookId: createdNb.id,
          repository: repo,
          autosaveDebounce: const Duration(seconds: 30),
        );

        try {
          await notebook.loadPersistedNotebook();
          notebook.addBlankPage();
          notebook.selectPage(0);
          await notebook.flushPendingSaves();
          expect(notebook.hasDirtyPages, isFalse);

          final page0 = notebook.pages[0];
          final page1 = notebook.pages[1];
          final cc0 = page0.canvasController;
          final cc1 = page1.canvasController;

          final stroke = _makeStroke(
            id: 'xp_s1',
            startX: 100,
            startY: 700,
            endX: 180,
            endY: 740,
            zIndex: 1,
          );
          const shape = ShapePageObject(
            id: 'xp_shape',
            x: 110,
            y: 750,
            width: 80,
            height: 50,
            shapeKind: PresetShapeKind.square,
            strokeColorArgb: 0xFF1D4ED8,
          );
          const textObj = TextPageObject(
            id: 'xp_text',
            x: 200,
            y: 750,
            width: 90,
            height: 50,
            text: 'CrossPage',
            colorArgb: 0xFF1A1D24,
          );
          cc0.document.addStroke(stroke);
          page0.addObject(shape);
          page0.addObject(textObj);
          await notebook.flushPendingSaves();
          expect(notebook.hasDirtyPages, isFalse);

          cc0.setLassoSelection(
            strokeIds: const <String>['xp_s1'],
            objectIds: const <String>['xp_shape', 'xp_text'],
          );

          final doc0RevBefore = cc0.document.revision;
          final doc1RevBefore = cc1.document.revision;
          final sidecar0RevBefore = page0.sidecarRevision.value;
          final sidecar1RevBefore = page1.sidecarRevision.value;
          final navRevBefore = notebook.navigationRevision;

          // Transfer Page 0 -> Page 1 with vertical shift -600pt (lands at y=100..200).
          final transferred = notebook.transferLassoSelectionAcrossPages(
            sourcePageIndex: 0,
            targetPageIndex: 1,
            targetOffset: const Vec2(20, -600),
          );
          expect(transferred, isTrue);

          // Source page loses strokes + unlocked objects & clears selection.
          expect(cc0.document.strokeCount, equals(0));
          expect(page0.objects, isEmpty);
          expect(cc0.hasLassoSelection, isFalse);

          // Target page gains them at exact converted coordinates with fresh
          // UUIDs & activates selection.
          expect(cc1.document.strokeCount, equals(1));
          expect(page1.objects.length, equals(2));
          expect(cc1.hasLassoSelection, isTrue);
          expect(cc1.advancedLassoSelection.strokeIds.length, equals(1));
          final p1StrokeId = cc1.advancedLassoSelection.strokeIds.single;
          expect(p1StrokeId, isNot(equals('xp_s1')));

          final movedStroke = cc1.document.strokeById(p1StrokeId)!;
          expect(movedStroke.points.first.x, closeTo(120.0, 1e-3));
          expect(movedStroke.points.first.y, closeTo(100.0, 1e-3));
          expect(movedStroke.points.last.x, closeTo(200.0, 1e-3));
          expect(movedStroke.points.last.y, closeTo(140.0, 1e-3));

          final movedShape = page1.objects.whereType<ShapePageObject>().single;
          expect(movedShape.id, isNot(equals('xp_shape')));
          expect(movedShape.x, closeTo(130.0, 1e-3));
          expect(movedShape.y, closeTo(150.0, 1e-3));

          final movedText = page1.objects.whereType<TextPageObject>().single;
          expect(movedText.id, isNot(equals('xp_text')));
          expect(movedText.x, closeTo(220.0, 1e-3));
          expect(movedText.y, closeTo(150.0, 1e-3));
          expect(
            cc1.advancedLassoSelection.objectIds.toSet(),
            equals(<String>{movedShape.id, movedText.id}),
          );

          // Active page switches smoothly WITHOUT bumping navigationRevision.
          expect(notebook.currentPageIndex, equals(1));
          expect(notebook.navigationRevision, equals(navRevBefore));

          // Both pages are marked dirty (revisions & autosave hasDirtyPages).
          expect(cc0.document.revision, greaterThan(doc0RevBefore));
          expect(cc1.document.revision, greaterThan(doc1RevBefore));
          expect(page0.sidecarRevision.value, greaterThan(sidecar0RevBefore));
          expect(page1.sidecarRevision.value, greaterThan(sidecar1RevBefore));
          expect(notebook.hasDirtyPages, isTrue);

          // Transfer BACK from Page 1 -> Page 0 using active selection on Page 1.
          final backTransferred = notebook.transferLassoSelectionAcrossPages(
            sourcePageIndex: 1,
            targetPageIndex: 0,
            targetOffset: const Vec2(-10, 400),
          );
          expect(backTransferred, isTrue);
          expect(notebook.currentPageIndex, equals(0));
          expect(cc1.document.strokeCount, equals(0));
          expect(page1.objects, isEmpty);
          expect(cc0.document.strokeCount, equals(1));
          expect(page0.objects.length, equals(2));
          final backStroke = cc0.document.strokes.single;
          expect(backStroke.id, isNot(equals(p1StrokeId)));
          expect(backStroke.points.first.y, closeTo(500.0, 1e-3));
          final backShape = page0.objects.whereType<ShapePageObject>().single;
          expect(backShape.id, isNot(equals(movedShape.id)));
          expect(backShape.y, closeTo(550.0, 1e-3));

          // Clean Undo/Redo on Page 0 (reverts transfer-in, then restores).
          cc0.undo();
          expect(cc0.document.strokeCount, equals(0));
          expect(page0.objects, isEmpty);
          // Second Undo on Page 0 restores the original pre-transfer content!
          cc0.undo();
          expect(cc0.document.strokeCount, equals(1));
          expect(page0.objects.length, equals(2));
          expect(page0.objectById('xp_shape')!.y, closeTo(750.0, 1e-3));
          cc0.redo();
          expect(cc0.document.strokeCount, equals(0));
          expect(page0.objects, isEmpty);

          // Clean Undo/Redo on Page 1 (reverts transfer-out, then transfer-in).
          cc1.undo();
          expect(cc1.document.strokeCount, equals(1));
          expect(page1.objects.length, equals(2));
          expect(page1.objectById(movedShape.id)!.y, closeTo(150.0, 1e-3));
          cc1.undo();
          expect(cc1.document.strokeCount, equals(0));
          expect(page1.objects, isEmpty);
          cc1.redo();
          expect(cc1.document.strokeCount, equals(1));
          expect(page1.objects.length, equals(2));
        } finally {
          await notebook.flushPendingSaves();
          notebook.dispose();
          await db.close();
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );

    test(
      'locked objects stay untouched on source page while strokes and unlocked '
      'objects transfer cleanly',
      () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.selectPage(0);

        final page0 = notebook.pages[0];
        final page1 = notebook.pages[1];
        final cc0 = page0.canvasController;
        final cc1 = page1.canvasController;

        cc0.document.addStroke(
          _makeStroke(
            id: 'lk_s1',
            startX: 80,
            startY: 100,
            endX: 160,
            endY: 120,
          ),
        );
        const unlockedShape = ShapePageObject(
          id: 'lk_unlocked',
          x: 80,
          y: 140,
          width: 70,
          height: 50,
          shapeKind: PresetShapeKind.circle,
          strokeColorArgb: 0xFF2563EB,
        );
        const lockedNote = StickyNotePageObject(
          id: 'lk_locked',
          x: 160,
          y: 140,
          width: 80,
          height: 70,
          text: 'Keep me here',
          isLocked: true,
        );
        page0.addObject(unlockedShape);
        page0.addObject(lockedNote);

        // Locked-only selection must refuse transfer.
        cc0.setLassoSelection(objectIds: const <String>['lk_locked']);
        expect(
          notebook.transferLassoSelectionAcrossPages(
            sourcePageIndex: 0,
            targetPageIndex: 1,
            targetOffset: const Vec2(0, 10),
          ),
          isFalse,
        );
        expect(page0.objectById('lk_locked'), isNotNull);
        expect(page1.objects, isEmpty);

        // Mixed selection: stroke + unlocked shape transfer; locked note stays!
        cc0.setLassoSelection(
          strokeIds: const <String>['lk_s1'],
          objectIds: const <String>['lk_unlocked', 'lk_locked'],
        );
        expect(
          notebook.transferLassoSelectionAcrossPages(
            sourcePageIndex: 0,
            targetPageIndex: 1,
            targetOffset: const Vec2(30, 40),
          ),
          isTrue,
        );

        expect(cc0.document.strokeCount, equals(0));
        expect(page0.objects.length, equals(1));
        expect(page0.objectById('lk_locked'), isNotNull);
        expect(page0.objectById('lk_locked')!.x, closeTo(160.0, 1e-3));

        expect(cc1.document.strokeCount, equals(1));
        expect(page1.objects.length, equals(1));
        final transferredShape = page1.objects
            .whereType<ShapePageObject>()
            .single;
        expect(transferredShape.id, isNot(equals('lk_unlocked')));
        expect(transferredShape.x, closeTo(110.0, 1e-3));
        expect(transferredShape.y, closeTo(180.0, 1e-3));
        expect(page1.objects.whereType<StickyNotePageObject>(), isEmpty);
      },
    );

    test('out-of-bounds release clamps selection safely back inside non-whiteboard '
        'source page while whiteboard allows unbounded coordinates', () {
      const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);

      // 1. Bounded page: dragging completely off right & top edge clamps back inside.
      final page = EditorPageSession(id: 'p_clamp');
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.document.addStroke(
        _makeStroke(
          id: 'oob_s',
          startX: 100,
          startY: 100,
          endX: 180,
          endY: 140,
        ),
      );
      page.addObject(
        const ShapePageObject(
          id: 'oob_obj',
          x: 100,
          y: 150,
          width: 80,
          height: 50,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
        ),
      );
      cc.setLassoSelection(
        strokeIds: const <String>['oob_s'],
        objectIds: const <String>['oob_obj'],
      );

      final startCenter = cc.advancedLassoSelection.bounds.center;
      cc.startPointer(
        pointerId: 90,
        pagePos: startCenter,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      // Drag far off the right (+900) and top (-400) edges!
      cc.updatePointer(
        pointerId: 90,
        pagePos: startCenter + const Vec2(900, -400),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 10000,
        kind: PointerDeviceKind.mouse,
      );
      cc.endPointer(
        pointerId: 90,
        pagePos: startCenter + const Vec2(900, -400),
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 20000,
      );

      final finalBounds = cc.advancedLassoSelection.bounds;
      expect(finalBounds.left, greaterThanOrEqualTo(0.0));
      expect(finalBounds.top, greaterThanOrEqualTo(0.0));
      expect(finalBounds.right, lessThanOrEqualTo(page.width));
      expect(finalBounds.bottom, lessThanOrEqualTo(page.height));
      expect(page.objectById('oob_obj')!.x, greaterThanOrEqualTo(0.0));
      expect(
        page.objectById('oob_obj')!.x + page.objectById('oob_obj')!.width,
        lessThanOrEqualTo(page.width),
      );

      // Undo restores exact original pre-drag position!
      cc.undo();
      expect(page.objectById('oob_obj')!.x, closeTo(100.0, 1e-3));
      expect(page.objectById('oob_obj')!.y, closeTo(150.0, 1e-3));

      // 2. Infinite whiteboard: unbounded coordinates remain allowed!
      final wb = EditorPageSession(id: 'wb_unbounded', isWhiteboard: true);
      addTearDown(wb.dispose);
      final wbCc = wb.canvasController;
      final owner = Object();
      CrossPageLassoRegistry.bind(
        wbCc,
        CrossPageLassoHostBinding(owner: owner, isWhiteboard: true),
      );
      addTearDown(() => CrossPageLassoRegistry.unbind(wbCc, owner: owner));

      wbCc.document.addStroke(
        _makeStroke(id: 'wb_s', startX: 100, startY: 100, endX: 180, endY: 140),
      );
      wbCc.setLassoSelection(strokeIds: const <String>['wb_s']);
      final wbCenter = wbCc.advancedLassoSelection.bounds.center;
      wbCc.startPointer(
        pointerId: 91,
        pagePos: wbCenter,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.mouse,
        toolState: lassoTool,
      );
      wbCc.updatePointer(
        pointerId: 91,
        pagePos: wbCenter + const Vec2(1200, -500),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 10000,
        kind: PointerDeviceKind.mouse,
      );
      wbCc.endPointer(
        pointerId: 91,
        pagePos: wbCenter + const Vec2(1200, -500),
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 20000,
      );
      expect(
        wbCc.document.strokeById('wb_s')!.points.first.x,
        closeTo(1300.0, 1e-3),
      );
      expect(
        wbCc.document.strokeById('wb_s')!.points.first.y,
        closeTo(-400.0, 1e-3),
      );
    });

    testWidgets(
      'PageCanvasView live cross-page Lasso drag shows floating unclipped '
      'overlay and transfers strokes + objects from Page 0 to Page 1',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late final Directory tempDir;
        late final AppDirectories dirs;
        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('inknotes_cv_cross_');
          dirs = AppDirectories(overrideRootDir: tempDir);
        });
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.selectPage(0);

        final page0 = notebook.pages[0];
        final page1 = notebook.pages[1];
        page0.canvasController.document.addStroke(
          _makeStroke(
            id: 'cv_s1',
            startX: 120,
            startY: 700,
            endX: 220,
            endY: 740,
          ),
        );
        page0.addObject(
          const ShapePageObject(
            id: 'cv_shape',
            x: 120,
            y: 750,
            width: 80,
            height: 50,
            shapeKind: PresetShapeKind.square,
            strokeColorArgb: 0xFF1D4ED8,
          ),
        );
        page0.canvasController.setLassoSelection(
          strokeIds: const <String>['cv_s1'],
          objectIds: const <String>['cv_shape'],
        );

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);
        final canvasKey = GlobalKey<PageCanvasViewState>();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: InkNotesApp(
              home: Scaffold(
                body: SizedBox.expand(
                  child: ListenableBuilder(
                    listenable: notebook,
                    builder: (context, _) => PageCanvasView(
                      key: canvasKey,
                      notebookController: notebook,
                      templateRevision: notebook.templateRevision,
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PageCanvasView)),
        );
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.lasso);
        await tester.pump();

        final state = canvasKey.currentState!;
        final viewport = state.viewportController;
        final slot0 = viewport.layout.slots[0];
        final slot1 = viewport.layout.slots[1];
        final selCenterPage =
            page0.canvasController.advancedLassoSelection.bounds.center;

        // Compute exact viewport positions for drag start (Page 0) and drop (Page 1).
        final startViewport = viewport.stripToViewport(
          ViewportController.pageToStrip(selCenterPage, slot0),
        );
        final targetPagePos = const Vec2(200, 140);
        final endViewport = viewport.stripToViewport(
          ViewportController.pageToStrip(targetPagePos, slot1),
        );

        // Idle: floating cross-page overlay is NOT mounted.
        expect(find.byKey(const Key('cross_page_lasso_overlay')), findsNothing);

        final gesture = await tester.startGesture(
          startViewport,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();

        expect(page0.canvasController.isLassoTransforming, isTrue);

        // Mid-drag: floating overlay IS mounted and source page Layer 3 is suppressed.
        expect(
          find.byKey(const Key('cross_page_lasso_overlay')),
          findsOneWidget,
        );
        expect(
          CrossPageLassoRegistry.isOverlayPainting(page0.canvasController),
          isTrue,
        );

        // Drag smoothly across page gap onto Page 1: 0 committed-layer bumps during moves!
        final committedBeforeMoves =
            page0.canvasController.committedLayerVersion.value;
        for (var i = 1; i <= 6; i++) {
          final pos = Offset.lerp(startViewport, endViewport, i / 6)!;
          await gesture.moveTo(pos);
          await tester.pump();
        }
        expect(
          page0.canvasController.committedLayerVersion.value,
          equals(committedBeforeMoves),
        );

        // Release on Page 1 -> transfers cleanly and unmounts floating overlay!
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('cross_page_lasso_overlay')), findsNothing);
        expect(
          CrossPageLassoRegistry.isOverlayPainting(page0.canvasController),
          isFalse,
        );
        expect(notebook.currentPageIndex, equals(1));
        expect(page0.canvasController.document.strokeCount, equals(0));
        expect(page0.objects, isEmpty);
        expect(page1.canvasController.document.strokeCount, equals(1));
        expect(page1.objects.length, equals(1));
        expect(page1.canvasController.hasLassoSelection, isTrue);

        // Selection center landed at targetPagePos (200, 140) on Page 1!
        final landedCenter =
            page1.canvasController.advancedLassoSelection.bounds.center;
        expect(landedCenter.x, closeTo(targetPagePos.x, 1.5));
        expect(landedCenter.y, closeTo(targetPagePos.y, 1.5));

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'TwoPageSpreadView live cross-page Lasso drag transfers across spine '
      'from Left Page 0 to Right Page 1',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late final Directory tempDir;
        late final AppDirectories dirs;
        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('inknotes_sp_cross_');
          dirs = AppDirectories(overrideRootDir: tempDir);
        });
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.selectPage(0);

        final leftPage = notebook.pages[0];
        final rightPage = notebook.pages[1];
        leftPage.canvasController.document.addStroke(
          _makeStroke(
            id: 'sp_s1',
            startX: 380,
            startY: 200,
            endX: 480,
            endY: 260,
          ),
        );
        leftPage.addObject(
          const TextPageObject(
            id: 'sp_text',
            x: 380,
            y: 280,
            width: 100,
            height: 40,
            text: 'SpreadDrag',
            colorArgb: 0xFF1A1D24,
          ),
        );
        leftPage.canvasController.setLassoSelection(
          strokeIds: const <String>['sp_s1'],
          objectIds: const <String>['sp_text'],
        );

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: InkNotesApp(
              home: Scaffold(
                body: TwoPageSpreadView(
                  notebookController: notebook,
                  templateRevision: notebook.templateRevision,
                  zoomNotifier: zoomNotifier,
                  resolveImageFile: (_) async => null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(TwoPageSpreadView)),
        );
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.lasso);
        await tester.pump();

        final leftRect = tester.getRect(
          find.byKey(const Key('spread_left_page')),
        );
        final rightRect = tester.getRect(
          find.byKey(const Key('spread_right_page')),
        );

        // Selection center is around (430, 260) on A4 (595 x 842).
        final selCenter =
            leftPage.canvasController.advancedLassoSelection.bounds.center;
        final startGlobal = Offset(
          leftRect.left + (selCenter.x / leftPage.width) * leftRect.width,
          leftRect.top + (selCenter.y / leftPage.height) * leftRect.height,
        );
        final dropGlobal = rightRect.center;

        final gesture = await tester.startGesture(
          startGlobal,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();

        expect(
          find.byKey(const Key('spread_cross_page_lasso_overlay')),
          findsOneWidget,
        );

        for (var i = 1; i <= 5; i++) {
          await gesture.moveTo(Offset.lerp(startGlobal, dropGlobal, i / 5)!);
          await tester.pump();
        }

        await gesture.up();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('spread_cross_page_lasso_overlay')),
          findsNothing,
        );
        expect(notebook.currentPageIndex, equals(1));
        expect(leftPage.canvasController.document.strokeCount, equals(0));
        expect(leftPage.objects, isEmpty);
        expect(rightPage.canvasController.document.strokeCount, equals(1));
        expect(rightPage.objects.length, equals(1));
        expect(rightPage.canvasController.hasLassoSelection, isTrue);

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    test('CrossPageLassoGeometry maps rotated pages (90° CW -> 0°) with exact '
        'visual coordinate and orientation preservation', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      notebook.addBlankPage();
      notebook.selectPage(0);
      notebook.rotatePage90(0); // Page 0 is now 90° CW (visual 842 x 595).

      final layout = StripLayout.compute(
        notebook.pages,
        PageScrollDirection.vertical,
      );
      final slot0 = layout.slots[0];
      final slot1 = layout.slots[1];

      final p0ToWorld = CrossPageLassoGeometry.pageToWorldTransform(
        slotRect: Rect2D(
          slot0.rect.left,
          slot0.rect.top,
          slot0.rect.right,
          slot0.rect.bottom,
        ),
        pageWidth: slot0.page.width,
        pageHeight: slot0.page.height,
        rotationQuarterTurns: slot0.page.rotationQuarterTurns,
      );
      final worldToP1 = CrossPageLassoGeometry.worldToPageTransform(
        slotRect: Rect2D(
          slot1.rect.left,
          slot1.rect.top,
          slot1.rect.right,
          slot1.rect.bottom,
        ),
        pageWidth: slot1.page.width,
        pageHeight: slot1.page.height,
        rotationQuarterTurns: slot1.page.rotationQuarterTurns,
      );

      // Verify pageToWorld matches ViewportController.pageToStrip exactly!
      const samplePt = Vec2(120, 420);
      final expectedWorld = ViewportController.pageToStrip(samplePt, slot0);
      final mappedWorld = p0ToWorld.apply(samplePt);
      expect(mappedWorld.x, closeTo(expectedWorld.dx, 1e-6));
      expect(mappedWorld.y, closeTo(expectedWorld.dy, 1e-6));

      // Drag downward in world space by +700pt (which is +700 along Page 0's
      // logical +X axis because Page 0 is rotated 90° CW!).
      final dragOnP0 = Transform2D.translation(700, 0);
      final sourceToTarget = dragOnP0.compose(p0ToWorld).compose(worldToP1);

      final page0 = notebook.pages[0];
      final page1 = notebook.pages[1];
      page0.canvasController.document.addStroke(
        _makeStroke(
          id: 'rot_s1',
          startX: 120,
          startY: 400,
          endX: 180,
          endY: 400,
        ),
      );
      page0.addObject(
        const ShapePageObject(
          id: 'rot_shape',
          x: 120,
          y: 420,
          width: 80,
          height: 40,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1D4ED8,
        ),
      );
      page0.canvasController.setLassoSelection(
        strokeIds: const <String>['rot_s1'],
        objectIds: const <String>['rot_shape'],
      );

      expect(
        notebook.transferLassoSelectionAcrossPages(
          sourcePageIndex: 0,
          targetPageIndex: 1,
          sourceToTargetTransform: sourceToTarget,
        ),
        isTrue,
      );

      expect(page0.canvasController.document.strokeCount, equals(0));
      expect(page1.canvasController.document.strokeCount, equals(1));
      expect(page1.objects.length, equals(1));
      // On Page 0 (90° CW), an unrotated shape visually appeared rotated
      // +90° CW, so on unrotated Page 1 its rotationRadians becomes +90°
      // (+pi/2) to preserve the exact visual orientation!
      final transferredShape = page1.objects
          .whereType<ShapePageObject>()
          .single;
      expect(transferredShape.id, isNot(equals('rot_shape')));
      expect(transferredShape.rotationRadians, closeTo(math.pi * 0.5, 1e-4));
      // Stroke landed cleanly inside Page 1 bounds.
      final sBounds = page1.canvasController.document.strokes.single.bounds;
      expect(sBounds.left, greaterThanOrEqualTo(0.0));
      expect(sBounds.top, greaterThanOrEqualTo(0.0));
      expect(sBounds.right, lessThanOrEqualTo(page1.width));
      expect(sBounds.bottom, lessThanOrEqualTo(page1.height));
    });
  });
}
