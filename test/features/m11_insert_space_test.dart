import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/domain/space_cut.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_keyboard_shortcuts.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Stroke _makeRichStroke({
  required String id,
  required double startX,
  required double startY,
  required double endX,
  required double endY,
  int steps = 6,
  InkToolType toolType = InkToolType.fountainPen,
  int colorArgb = 0xFF2563EB,
  double baseWidth = 3.2,
  int zIndex = 0,
}) {
  final pts = <StrokePoint>[];
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    pts.add(
      StrokePoint(
        x: startX + (endX - startX) * t,
        y: startY + (endY - startY) * t,
        pressure: 0.25 + 0.65 * t,
        tiltX: -0.15 + 0.30 * t,
        tiltY: 0.20 - 0.10 * t,
        timestampMicros: 100000 + i * 8333,
      ),
    );
  }
  return Stroke(
    id: id,
    style: StrokeStyle(
      toolType: toolType,
      colorArgb: colorArgb,
      baseWidth: baseWidth,
      pressureSensitivity: 0.85,
      lineType: StrokeLineType.dashed,
    ),
    points: pts,
    zIndex: zIndex,
  );
}

void _performSpaceCutDrag(
  CanvasController controller, {
  required double cutY,
  required double endY,
  double x = 140.0,
  int pointerId = 1,
}) {
  const spaceTool = EditorToolState(activeMode: EditorActiveMode.insertSpace);
  controller.startPointer(
    pointerId: pointerId,
    pagePos: Vec2(x, cutY),
    pressure: 0.5,
    hasHardwarePressure: false,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: 1000,
    kind: PointerDeviceKind.mouse,
    toolState: spaceTool,
  );
  controller.updatePointer(
    pointerId: pointerId,
    pagePos: Vec2(x, endY),
    pressure: 0.5,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: 17000,
    kind: PointerDeviceKind.mouse,
  );
  controller.endPointer(
    pointerId: pointerId,
    pagePos: Vec2(x, endY),
    pressure: 0.5,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: 33000,
  );
}

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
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

void main() {
  group('M11 — SpaceCutEngine opening, compacting & locked objects', () {
    test(
      '1. Opening space (deltaY > 0) shifts strokes and all 4 PageObject types below cutY while preserving metadata and keeping above-cut items stationary',
      () {
        const cutY = 200.0;
        const deltaY = 85.0;

        final strokeAbove = _makeRichStroke(
          id: 's_above',
          startX: 40,
          startY: 50,
          endX: 160,
          endY: 120,
          zIndex: 0,
        );
        final strokeStraddling = _makeRichStroke(
          id: 's_straddle',
          startX: 60,
          startY: 185,
          endX: 160,
          endY: 230,
          zIndex: 1,
        );
        final strokeBelow = _makeRichStroke(
          id: 's_below',
          startX: 80,
          startY: 240,
          endX: 220,
          endY: 310,
          zIndex: 2,
        );

        const textAbove = TextPageObject(
          id: 'txt_above',
          x: 40,
          y: 60,
          width: 140,
          height: 45,
          zIndex: 0,
          text: 'Header',
          fontSize: 18.0,
          isBold: true,
        );
        const textBelow = TextPageObject(
          id: 'txt_below',
          x: 50,
          y: 230,
          width: 180,
          height: 55,
          zIndex: 1,
          text: 'Theorem 1',
          fontSize: 17.5,
          isBold: true,
          isItalic: true,
          align: TextObjectAlign.center,
          colorArgb: 0xFFDC2626,
          colorFollowsTheme: false,
        );
        const shapeBelow = ShapePageObject(
          id: 'shp_below',
          x: 260,
          y: 260,
          width: 90,
          height: 70,
          zIndex: 2,
          rotationRadians: math.pi / 6,
          shapeKind: PresetShapeKind.cylinder,
          strokeColorArgb: 0xFF059669,
          strokeWidth: 3.0,
          fillColorArgb: 0x44059669,
          colorFollowsTheme: false,
          lineStyle: StrokeLineType.dotted,
        );
        const stickyBelow = StickyNotePageObject(
          id: 'stk_below',
          x: 70,
          y: 350,
          width: 150,
          height: 120,
          zIndex: 3,
          text: 'Check boundary conditions',
          noteColor: StickyNoteColor.blue,
          fontSize: 15.0,
        );
        const imageBelow = ImagePageObject(
          id: 'img_below',
          x: 300,
          y: 380,
          width: 200,
          height: 140,
          zIndex: 4,
          imageRelPath: 'notebooks/nb1/assets/diagram.png',
          fallbackAbsPath: '/tmp/diagram.png',
        );

        final strokes = <Stroke>[strokeAbove, strokeStraddling, strokeBelow];
        final objects = <PageObject>[
          textAbove,
          textBelow,
          shapeBelow,
          stickyBelow,
          imageBelow,
        ];

        // Verify classification predicates directly.
        expect(SpaceCutEngine.isStrokeBelowCut(strokeAbove, cutY), isFalse);
        expect(
          SpaceCutEngine.isStrokeBelowCut(strokeStraddling, cutY),
          isFalse,
        );
        expect(SpaceCutEngine.isStrokeBelowCut(strokeBelow, cutY), isTrue);
        expect(SpaceCutEngine.isObjectBelowCut(textAbove, cutY), isFalse);
        expect(SpaceCutEngine.isObjectBelowCut(textBelow, cutY), isTrue);
        expect(SpaceCutEngine.isObjectBelowCut(shapeBelow, cutY), isTrue);
        expect(SpaceCutEngine.isObjectBelowCut(stickyBelow, cutY), isTrue);
        expect(SpaceCutEngine.isObjectBelowCut(imageBelow, cutY), isTrue);

        final plan = SpaceCutEngine.computePlan(
          cutY: cutY,
          rawDeltaY: deltaY,
          strokes: strokes,
          objects: objects,
        );

        expect(plan.cutY, cutY);
        expect(plan.rawDeltaY, deltaY);
        expect(plan.deltaY, deltaY);
        expect(plan.isClamped, isFalse);
        expect(plan.hasAffectedItems, isTrue);
        expect(plan.isEffective, isTrue);
        expect(plan.affectedStrokeIds.toSet(), equals(<String>{'s_below'}));
        expect(
          plan.affectedObjectIds.toSet(),
          equals(<String>{'txt_below', 'shp_below', 'stk_below', 'img_below'}),
        );

        // Shifted stroke preserves every point metadata field and style.
        expect(plan.beforeStrokes, hasLength(1));
        expect(plan.afterStrokes, hasLength(1));
        final movedStroke = plan.afterStrokes.single;
        expect(movedStroke.id, strokeBelow.id);
        expect(movedStroke.style, strokeBelow.style);
        expect(movedStroke.zIndex, strokeBelow.zIndex);
        expect(movedStroke.points.length, strokeBelow.points.length);
        for (var i = 0; i < strokeBelow.points.length; i++) {
          final orig = strokeBelow.points[i];
          final shifted = movedStroke.points[i];
          expect(shifted.x, closeTo(orig.x, 1e-9));
          expect(shifted.y, closeTo(orig.y + deltaY, 1e-9));
          expect(shifted.pressure, orig.pressure);
          expect(shifted.tiltX, orig.tiltX);
          expect(shifted.tiltY, orig.tiltY);
          expect(shifted.timestampMicros, orig.timestampMicros);
        }

        // All 4 PageObject types shift by +deltaY and preserve all properties.
        final byId = <String, PageObject>{
          for (final obj in plan.afterObjects) obj.id: obj,
        };
        expect(byId.containsKey('txt_above'), isFalse);

        final movedText = byId['txt_below'] as TextPageObject;
        expect(movedText.x, textBelow.x);
        expect(movedText.y, closeTo(textBelow.y + deltaY, 1e-9));
        expect(movedText.width, textBelow.width);
        expect(movedText.height, textBelow.height);
        expect(movedText.text, textBelow.text);
        expect(movedText.fontSize, textBelow.fontSize);
        expect(movedText.isBold, textBelow.isBold);
        expect(movedText.isItalic, textBelow.isItalic);
        expect(movedText.align, textBelow.align);
        expect(movedText.colorArgb, textBelow.colorArgb);
        expect(movedText.colorFollowsTheme, textBelow.colorFollowsTheme);

        final movedShape = byId['shp_below'] as ShapePageObject;
        expect(movedShape.x, shapeBelow.x);
        expect(movedShape.y, closeTo(shapeBelow.y + deltaY, 1e-9));
        expect(movedShape.rotationRadians, shapeBelow.rotationRadians);
        expect(movedShape.shapeKind, shapeBelow.shapeKind);
        expect(movedShape.strokeColorArgb, shapeBelow.strokeColorArgb);
        expect(movedShape.strokeWidth, shapeBelow.strokeWidth);
        expect(movedShape.fillColorArgb, shapeBelow.fillColorArgb);
        expect(movedShape.lineStyle, shapeBelow.lineStyle);

        final movedSticky = byId['stk_below'] as StickyNotePageObject;
        expect(movedSticky.x, stickyBelow.x);
        expect(movedSticky.y, closeTo(stickyBelow.y + deltaY, 1e-9));
        expect(movedSticky.text, stickyBelow.text);
        expect(movedSticky.noteColor, stickyBelow.noteColor);
        expect(movedSticky.fontSize, stickyBelow.fontSize);

        final movedImage = byId['img_below'] as ImagePageObject;
        expect(movedImage.x, imageBelow.x);
        expect(movedImage.y, closeTo(imageBelow.y + deltaY, 1e-9));
        expect(movedImage.width, imageBelow.width);
        expect(movedImage.height, imageBelow.height);
        expect(movedImage.imageRelPath, imageBelow.imageRelPath);
        expect(movedImage.fallbackAbsPath, imageBelow.fallbackAbsPath);

        // Preview state projection matches the plan.
        final preview = plan.toPreviewState();
        expect(preview.cutY, cutY);
        expect(preview.deltaY, deltaY);
        expect(preview.currentY, closeTo(cutY + deltaY, 1e-9));
        expect(preview.isClamped, isFalse);
        expect(preview.hasAffectedItems, isTrue);
        expect(preview.affectedCount, 5);
      },
    );

    test(
      '2. Compacting space (deltaY < 0) clamps safely against stationary elements above cutY and against y = 0',
      () {
        const cutY = 200.0;
        final stationaryStroke = _makeRichStroke(
          id: 's_top',
          startX: 50,
          startY: 60,
          endX: 180,
          endY: 110,
          baseWidth: 2.0,
        );
        const stationaryObj = ShapePageObject(
          id: 'obj_top',
          x: 220,
          y: 70,
          width: 80,
          height: 50, // bottom = 120
          shapeKind: PresetShapeKind.square,
        );
        final movingStroke = _makeRichStroke(
          id: 's_low',
          startX: 50,
          startY: 240,
          endX: 180,
          endY: 280,
          baseWidth: 2.0,
        );
        const movingObj = TextPageObject(
          id: 'obj_low',
          x: 220,
          y: 250,
          width: 120,
          height: 40,
          text: 'Move up',
        );

        final allStrokes = <Stroke>[stationaryStroke, movingStroke];
        final allObjects = <PageObject>[stationaryObj, movingObj];

        // Moderate upward compacting within available whitespace is NOT clamped.
        final gentlePlan = SpaceCutEngine.computePlan(
          cutY: cutY,
          rawDeltaY: -30.0,
          strokes: allStrokes,
          objects: allObjects,
        );
        expect(gentlePlan.isClamped, isFalse);
        expect(gentlePlan.deltaY, closeTo(-30.0, 1e-9));
        expect(
          gentlePlan.afterStrokes.single.points.first.y,
          closeTo(210.0, 1e-9),
        );
        expect(gentlePlan.afterObjects.single.y, closeTo(220.0, 1e-9));

        // Excessive upward drag clamps safely so no element lands at y < 0 or
        // overlaps stationary elements strictly above cutY.
        final clampedPlan = SpaceCutEngine.computePlan(
          cutY: cutY,
          rawDeltaY: -500.0,
          strokes: allStrokes,
          objects: allObjects,
        );
        expect(clampedPlan.isClamped, isTrue);
        expect(clampedPlan.deltaY, lessThan(0.0));
        expect(clampedPlan.deltaY, greaterThan(-500.0));
        expect(clampedPlan.deltaY, closeTo(clampedPlan.minAllowedDeltaY, 1e-9));

        final stationaryMaxBottom = math.max(
          stationaryStroke.bounds.bottom,
          stationaryObj.rotatedBounds.bottom,
        );
        for (final s in clampedPlan.afterStrokes) {
          expect(s.bounds.top, greaterThanOrEqualTo(0.0));
          expect(
            s.bounds.top,
            greaterThanOrEqualTo(stationaryMaxBottom - 1e-6),
          );
          for (final pt in s.points) {
            expect(pt.y, greaterThanOrEqualTo(0.0));
          }
        }
        for (final obj in clampedPlan.afterObjects) {
          expect(obj.y, greaterThanOrEqualTo(0.0));
          expect(obj.rotatedBounds.top, greaterThanOrEqualTo(0.0));
          expect(
            obj.rotatedBounds.top,
            greaterThanOrEqualTo(stationaryMaxBottom - 1e-6),
          );
        }

        // With NO stationary items above cutY, excessive upward drag still
        // clamps so no stroke or object ever lands at y < 0.
        final topBoundaryPlan = SpaceCutEngine.computePlan(
          cutY: 120.0,
          rawDeltaY: -400.0,
          strokes: <Stroke>[movingStroke],
          objects: const <PageObject>[movingObj],
        );
        expect(topBoundaryPlan.isClamped, isTrue);
        expect(topBoundaryPlan.deltaY, lessThan(0.0));
        expect(topBoundaryPlan.deltaY, greaterThan(-400.0));
        for (final s in topBoundaryPlan.afterStrokes) {
          expect(s.bounds.top, greaterThanOrEqualTo(0.0));
          for (final pt in s.points) {
            expect(pt.y, greaterThanOrEqualTo(0.0));
          }
        }
        for (final obj in topBoundaryPlan.afterObjects) {
          expect(obj.y, greaterThanOrEqualTo(0.0));
          expect(obj.rotatedBounds.top, greaterThanOrEqualTo(0.0));
        }

        // Direct clampDeltaY contract check.
        final clampedPair = SpaceCutEngine.clampDeltaY(
          -200.0,
          minAllowedDeltaY: -60.0,
        );
        expect(clampedPair.deltaY, -60.0);
        expect(clampedPair.isClamped, isTrue);

        final unclampedPair = SpaceCutEngine.clampDeltaY(
          -40.0,
          minAllowedDeltaY: -60.0,
        );
        expect(unclampedPair.deltaY, -40.0);
        expect(unclampedPair.isClamped, isFalse);
      },
    );

    test(
      '3. Locked PageObjects below cutY stay stationary and are excluded from affectedObjectIds',
      () {
        const lockedShape = ShapePageObject(
          id: 'locked_shape',
          x: 60,
          y: 260,
          width: 100,
          height: 80,
          isLocked: true,
          shapeKind: PresetShapeKind.square,
        );
        const lockedImage = ImagePageObject(
          id: 'locked_image',
          x: 200,
          y: 300,
          width: 150,
          height: 110,
          isLocked: true,
          imageRelPath: 'notebooks/nb1/assets/ref.png',
        );
        const unlockedText = TextPageObject(
          id: 'unlocked_text',
          x: 80,
          y: 280,
          width: 120,
          height: 40,
          isLocked: false,
          text: 'Moves freely',
        );

        expect(SpaceCutEngine.isObjectBelowCut(lockedShape, 200.0), isFalse);
        expect(SpaceCutEngine.isObjectBelowCut(lockedImage, 200.0), isFalse);
        expect(SpaceCutEngine.isObjectBelowCut(unlockedText, 200.0), isTrue);

        final page = EditorPageSession(
          id: 'page-locked-test',
          initialObjects: const <PageObject>[
            lockedShape,
            lockedImage,
            unlockedText,
          ],
        );
        addTearDown(page.dispose);

        final plan = SpaceCutEngine.computePlan(
          cutY: 200.0,
          rawDeltaY: 90.0,
          strokes: page.canvasController.document.strokes,
          objects: page.objects,
        );
        expect(plan.affectedObjectIds.toSet(), equals(<String>{'unlocked_text'}));
        expect(plan.affectedObjectIds, isNot(contains('locked_shape')));
        expect(plan.affectedObjectIds, isNot(contains('locked_image')));

        // Also verify end-to-end gesture leaves locked objects untouched.
        _performSpaceCutDrag(
          page.canvasController,
          cutY: 200.0,
          endY: 290.0,
        );
        expect(page.objectById('locked_shape')!.y, 260.0);
        expect(page.objectById('locked_image')!.y, 300.0);
        expect(page.objectById('unlocked_text')!.y, closeTo(370.0, 1e-9));
      },
    );
  });

  group('M11 — EditorPageSession, PDF preservation, Atomic Undo/Redo & SpatialIndex',
      () {
    test(
      '4. PDF background metadata (pdfPageNumber, width, height) remains untouched when SpaceCut shifts ink & objects',
      () {
        final strokeBelow = _makeRichStroke(
          id: 'pdf_s1',
          startX: 90,
          startY: 300,
          endX: 250,
          endY: 340,
        );
        const noteBelow = StickyNotePageObject(
          id: 'pdf_note1',
          x: 100,
          y: 360,
          width: 140,
          height: 90,
          text: 'Annotation on PDF page 3',
        );
        final page = EditorPageSession(
          id: 'pdf-backed-page',
          width: 612.0,
          height: 792.0,
          pdfPageNumber: 3,
          initialStrokes: <Stroke>[strokeBelow],
          initialObjects: const <PageObject>[noteBelow],
        );
        addTearDown(page.dispose);

        _performSpaceCutDrag(
          page.canvasController,
          cutY: 220.0,
          endY: 320.0,
        );

        expect(
          page.canvasController.document.strokeById('pdf_s1')!.points.first.y,
          closeTo(400.0, 1e-9),
        );
        expect(page.objectById('pdf_note1')!.y, closeTo(460.0, 1e-9));

        // PDF page identity and page dimensions stay completely unchanged.
        expect(page.pdfPageNumber, 3);
        expect(page.width, 612.0);
        expect(page.height, 792.0);
        expect(page.canvasController.document.pageWidth, 612.0);
        expect(page.canvasController.document.pageHeight, 792.0);

        page.canvasController.undo();
        expect(page.pdfPageNumber, 3);
        expect(page.width, 612.0);
        expect(page.height, 792.0);
      },
    );

    test(
      '5. SpaceCut commits strokes and PageObjects in a single atomic Undo/Redo step and rebuilds PageInkCache cleanly',
      () {
        // Verify SpaceCutCommand is exported from core ink_engine barrel.
        expect(SpaceCutCommand, isNotNull);

        final strokeAbove = _makeRichStroke(
          id: 'atomic_s_above',
          startX: 50,
          startY: 60,
          endX: 160,
          endY: 90,
        );
        final strokeBelow = _makeRichStroke(
          id: 'atomic_s_below',
          startX: 50,
          startY: 260,
          endX: 180,
          endY: 300,
        );
        const objAbove = TextPageObject(
          id: 'atomic_obj_above',
          x: 60,
          y: 70,
          width: 120,
          height: 40,
          text: 'Stays put',
        );
        const objBelow = ShapePageObject(
          id: 'atomic_obj_below',
          x: 200,
          y: 280,
          width: 100,
          height: 60,
          shapeKind: PresetShapeKind.diamond,
        );

        final page = EditorPageSession(
          id: 'atomic-undo-page',
          initialStrokes: <Stroke>[strokeAbove, strokeBelow],
          initialObjects: const <PageObject>[objAbove, objBelow],
        );
        addTearDown(page.dispose);

        final controller = page.canvasController;
        final doc = controller.document;

        // Warm PageInkCache before SpaceCut.
        controller.inkCache.obtainPictures(doc);
        final rebuildsInitial = controller.inkCache.rebuildCount;
        expect(rebuildsInitial, 1);
        expect(controller.canUndo, isFalse);
        expect(controller.canRedo, isFalse);

        // Execute SpaceCut drag (+80 pt below cutY = 200).
        _performSpaceCutDrag(controller, cutY: 200.0, endY: 280.0);

        expect(controller.canUndo, isTrue);
        expect(controller.canRedo, isFalse);
        expect(doc.strokeById('atomic_s_above')!.points.first.y, 60.0);
        expect(
          doc.strokeById('atomic_s_below')!.points.first.y,
          closeTo(340.0, 1e-9),
        );
        expect(page.objectById('atomic_obj_above')!.y, 70.0);
        expect(page.objectById('atomic_obj_below')!.y, closeTo(360.0, 1e-9));

        // Cache rebuilds cleanly on updated document revision.
        controller.inkCache.obtainPictures(doc);
        final rebuildsAfterCommit = controller.inkCache.rebuildCount;
        expect(rebuildsAfterCommit, greaterThan(rebuildsInitial));

        // Single Undo restores BOTH strokes and PageObjects atomically.
        controller.undo();
        expect(controller.canUndo, isFalse);
        expect(controller.canRedo, isTrue);
        expect(
          doc.strokeById('atomic_s_below')!.points.first.y,
          closeTo(260.0, 1e-9),
        );
        expect(page.objectById('atomic_obj_below')!.y, closeTo(280.0, 1e-9));
        expect(doc.strokeById('atomic_s_above')!.points.first.y, 60.0);
        expect(page.objectById('atomic_obj_above')!.y, 70.0);

        controller.inkCache.obtainPictures(doc);
        final rebuildsAfterUndo = controller.inkCache.rebuildCount;
        expect(rebuildsAfterUndo, greaterThan(rebuildsAfterCommit));

        // Single Redo reapplies BOTH strokes and PageObjects atomically.
        controller.redo();
        expect(controller.canUndo, isTrue);
        expect(controller.canRedo, isFalse);
        expect(
          doc.strokeById('atomic_s_below')!.points.first.y,
          closeTo(340.0, 1e-9),
        );
        expect(page.objectById('atomic_obj_below')!.y, closeTo(360.0, 1e-9));

        controller.inkCache.obtainPictures(doc);
        expect(controller.inkCache.rebuildCount, greaterThan(rebuildsAfterUndo));

        // Direct PageInkDocument.executeSpaceCut side-effect callback contract.
        final pureDoc = PageInkDocument(initialStrokes: <Stroke>[strokeBelow]);
        final shifted = SpaceCutEngine.shiftStrokeY(strokeBelow, 50.0);
        var sideEffectState = 'original';
        pureDoc.executeSpaceCut(
          beforeStrokes: <Stroke>[strokeBelow],
          afterStrokes: <Stroke>[shifted],
          onApplySideEffects: () => sideEffectState = 'shifted',
          onRevertSideEffects: () => sideEffectState = 'reverted',
        );
        expect(sideEffectState, 'shifted');
        expect(
          pureDoc.strokeById('atomic_s_below')!.points.first.y,
          closeTo(310.0, 1e-9),
        );
        expect(pureDoc.undo(), isTrue);
        expect(sideEffectState, 'reverted');
        expect(
          pureDoc.strokeById('atomic_s_below')!.points.first.y,
          closeTo(260.0, 1e-9),
        );
        expect(pureDoc.redo(), isTrue);
        expect(sideEffectState, 'shifted');
        expect(
          pureDoc.strokeById('atomic_s_below')!.points.first.y,
          closeTo(310.0, 1e-9),
        );
      },
    );

    test(
      '6. SpatialIndex (QuadTree) stays coherent after +120 pt shift, undo, and redo',
      () {
        final targetStroke = _makeRichStroke(
          id: 'quad_target',
          startX: 100,
          startY: 260,
          endX: 220,
          endY: 260,
          baseWidth: 2.5,
        );
        final page = EditorPageSession(
          id: 'spatial-coherence-page',
          initialStrokes: <Stroke>[targetStroke],
        );
        addTearDown(page.dispose);

        final controller = page.canvasController;
        final index = controller.document.spatialIndex;

        const oldPoint = Vec2(160, 260);
        const newPoint = Vec2(160, 380); // +120 pt

        // Before SpaceCut: hit at OLD, miss at NEW.
        expect(
          index.hitTestPoint(oldPoint, 6.0).map((s) => s.id),
          contains('quad_target'),
        );
        expect(index.hitTestPoint(newPoint, 6.0), isEmpty);

        // Shift down by +120 pt.
        _performSpaceCutDrag(controller, cutY: 200.0, endY: 320.0);

        // After SpaceCut: miss at OLD, hit at NEW.
        expect(index.hitTestPoint(oldPoint, 6.0), isEmpty);
        expect(
          index.hitTestPoint(newPoint, 6.0).map((s) => s.id),
          contains('quad_target'),
        );

        // After Undo: hit at OLD again, miss at NEW.
        controller.undo();
        expect(
          index.hitTestPoint(oldPoint, 6.0).map((s) => s.id),
          contains('quad_target'),
        );
        expect(index.hitTestPoint(newPoint, 6.0), isEmpty);

        // After Redo: miss at OLD, hit at NEW again.
        controller.redo();
        expect(index.hitTestPoint(oldPoint, 6.0), isEmpty);
        expect(
          index.hitTestPoint(newPoint, 6.0).map((s) => s.id),
          contains('quad_target'),
        );
      },
    );

    test(
      '7. Live drag exposes preview with zero model mutation; cancelPointer and micro-drags (< 2.0 pt) do not commit',
      () {
        expect(SpaceCutEngine.minCommitDeltaY, 2.0);

        final strokeAbove = _makeRichStroke(
          id: 'live_above',
          startX: 40,
          startY: 50,
          endX: 140,
          endY: 80,
        );
        final strokeBelow = _makeRichStroke(
          id: 'live_below',
          startX: 60,
          startY: 260,
          endX: 180,
          endY: 290,
        );
        const objBelow = TextPageObject(
          id: 'live_obj_below',
          x: 90,
          y: 310,
          width: 140,
          height: 50,
          text: 'Unmutated until commit',
        );

        final page = EditorPageSession(
          id: 'cancel-and-microdrag-page',
          initialStrokes: <Stroke>[strokeAbove, strokeBelow],
          initialObjects: const <PageObject>[objBelow],
        );
        addTearDown(page.dispose);

        final controller = page.canvasController;
        final doc = controller.document;
        final initialDocRevision = doc.revision;
        final initialSidecarRevision = page.sidecarRevision.value;
        const spaceTool =
            EditorToolState(activeMode: EditorActiveMode.insertSpace);

        // Start drag at cutY = 200.
        controller.startPointer(
          pointerId: 10,
          pagePos: const Vec2(120, 200),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.stylus,
          toolState: spaceTool,
        );

        expect(controller.spaceCutActiveListenable.value, isTrue);
        expect(controller.spaceCutPreview.value, isNotNull);
        expect(controller.spaceCutPreview.value!.cutY, 200.0);
        expect(controller.spaceCutPreview.value!.deltaY, 0.0);
        expect(
          controller.spaceCutPreview.value!.affectedStrokeIds.toSet(),
          equals(<String>{'live_below'}),
        );
        expect(
          controller.spaceCutPreview.value!.affectedObjectIds.toSet(),
          equals(<String>{'live_obj_below'}),
        );
        expect(
          controller.spaceCutAffectedStrokes.map((s) => s.id).toSet(),
          equals(<String>{'live_below'}),
        );

        // Drag downward by +75 pt -> preview updates, model stays unmutated.
        controller.updatePointer(
          pointerId: 10,
          pagePos: const Vec2(120, 275),
          pressure: 0.5,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 16000,
          kind: PointerDeviceKind.stylus,
        );
        final downPreview = controller.spaceCutPreview.value!;
        expect(downPreview.cutY, 200.0);
        expect(downPreview.deltaY, closeTo(75.0, 1e-9));
        expect(downPreview.currentY, closeTo(275.0, 1e-9));
        expect(downPreview.isClamped, isFalse);
        expect(downPreview.hasAffectedItems, isTrue);
        expect(downPreview.affectedCount, 2);

        // Drag excessively upward -> preview clamps live, model still unmutated.
        controller.updatePointer(
          pointerId: 10,
          pagePos: const Vec2(120, -250),
          pressure: 0.5,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 32000,
          kind: PointerDeviceKind.stylus,
        );
        final clampedPreview = controller.spaceCutPreview.value!;
        expect(clampedPreview.isClamped, isTrue);
        expect(
          clampedPreview.deltaY,
          closeTo(clampedPreview.minAllowedDeltaY, 1e-9),
        );

        // Assert zero live mutation before commit.
        expect(doc.strokeById('live_below')!.points.first.y, 260.0);
        expect(page.objectById('live_obj_below')!.y, 310.0);
        expect(doc.revision, initialDocRevision);
        expect(page.sidecarRevision.value, initialSidecarRevision);
        expect(controller.canUndo, isFalse);

        // Cancel clears preview cleanly without mutating or pushing Undo.
        controller.cancelPointer(10);
        expect(controller.spaceCutPreview.value, isNull);
        expect(controller.spaceCutActiveListenable.value, isFalse);
        expect(controller.spaceCutAffectedStrokes, isEmpty);
        expect(controller.canUndo, isFalse);
        expect(doc.strokeById('live_below')!.points.first.y, 260.0);
        expect(page.objectById('live_obj_below')!.y, 310.0);

        // Tap (0.0 pt) -> no commit.
        _performSpaceCutDrag(controller, cutY: 200.0, endY: 200.0, pointerId: 11);
        expect(controller.canUndo, isFalse);
        expect(controller.spaceCutPreview.value, isNull);
        expect(doc.strokeById('live_below')!.points.first.y, 260.0);
        expect(page.objectById('live_obj_below')!.y, 310.0);

        // Positive micro-drag (+1.5 pt < 2.0 pt) -> no commit.
        _performSpaceCutDrag(controller, cutY: 200.0, endY: 201.5, pointerId: 12);
        expect(controller.canUndo, isFalse);
        expect(controller.spaceCutPreview.value, isNull);
        expect(doc.strokeById('live_below')!.points.first.y, 260.0);
        expect(page.objectById('live_obj_below')!.y, 310.0);

        // Negative micro-drag (-1.5 pt, |-1.5| < 2.0 pt) -> no commit.
        _performSpaceCutDrag(controller, cutY: 200.0, endY: 198.5, pointerId: 13);
        expect(controller.canUndo, isFalse);
        expect(controller.spaceCutPreview.value, isNull);
        expect(doc.strokeById('live_below')!.points.first.y, 260.0);
        expect(page.objectById('live_obj_below')!.y, 310.0);
      },
    );
  });

  group('M11 — Preferences round-trip, Toolbar, Shortcut (I) & Help Dialog', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inknotes_m11_spacecut_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test(
      '8a. EditorPreferencesStore round-trips EditorActiveMode.insertSpace and loads legacy JSON safely',
      () async {
        const state = EditorToolState(activeMode: EditorActiveMode.insertSpace);
        final json = EditorPreferencesStore.toJson(state);
        expect(json['activeMode'], 'insertSpace');

        final fromMap = EditorPreferencesStore.fromJson(json);
        expect(fromMap.activeMode, EditorActiveMode.insertSpace);

        // Disk persistence round-trip.
        final store = EditorPreferencesStore(directories: dirs);
        await store.save(state);
        final reloaded = await store.load();
        expect(reloaded.activeMode, EditorActiveMode.insertSpace);

        // Legacy JSON without insertSpace loads cleanly.
        final legacy = EditorPreferencesStore.fromJson(<String, dynamic>{
          'version': 1,
          'activeMode': 'ballpoint',
          'penWidth': 3.0,
        });
        expect(legacy.activeMode, EditorActiveMode.ballpoint);
        expect(legacy.penWidth, 3.0);

        // Empty legacy map falls back to defaults without throwing.
        final emptyLegacy = EditorPreferencesStore.fromJson(<String, dynamic>{});
        expect(emptyLegacy.activeMode, const EditorToolState().activeMode);
      },
    );

    testWidgets(
      '8b. Toolbar button, keyboard shortcut I, Read-Only guard, and ShortcutsHelpDialog work end-to-end',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapApp(const EditorScreen(), dirs: dirs),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(EditorScreen)),
        );

        // Tap the Insert Space toolbar button.
        final spaceBtn = find.byKey(const Key('toolbar_insert_space_button'));
        expect(spaceBtn, findsOneWidget);
        await tester.ensureVisible(spaceBtn);
        await tester.pumpAndSettle();
        await tester.tap(spaceBtn);
        await tester.pump();

        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.insertSpace,
        );

        // Switch back to Pen Slot 1, then activate Insert Space via key 'I'.
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.pump();
        expect(container.read(editorToolProvider).isPenActive, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.insertSpace,
        );

        // In Read-Only mode, key 'I' is suppressed.
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.pump();
        container.read(editorToolProvider.notifier).setReadOnlyMode(true);
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          isNot(EditorActiveMode.insertSpace),
        );

        container.read(editorToolProvider.notifier).setReadOnlyMode(false);
        await tester.pump();

        // Open ShortcutsHelpDialog via '?' and verify localized Insert Space
        // label + 'I' keycap are displayed.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();

        final dialogFinder = find.byType(ShortcutsHelpDialog);
        expect(dialogFinder, findsOneWidget);
        final l10n = AppLocalizations.of(tester.element(dialogFinder))!;
        expect(find.text(l10n.shortcutInsertSpace), findsOneWidget);
        expect(
          find.descendant(of: dialogFinder, matching: find.text('I')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('shortcuts_help_close_button')));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '8c. EditorKeyboardShortcutsHandler handles keyI normally and suppresses it when EditableText has focus or in Read-Only mode',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        var readOnly = false;
        EditorActiveMode? selectedMode;
        late BuildContext capturedContext;

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) {
                capturedContext = context;
                return Scaffold(
                  body: Center(
                    child: TextField(focusNode: focusNode),
                  ),
                );
              },
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final handler = EditorKeyboardShortcutsHandler(
          getContext: () => capturedContext,
          isMounted: () => true,
          isReadOnly: () => readOnly,
          onSelectPenSlot: (_) {},
          onSelectToolMode: (mode) => selectedMode = mode,
          onUndo: () {},
          onRedo: () {},
          onCopy: () {},
          onCut: () {},
          onPaste: () {},
          onDelete: () {},
          onEscape: () {},
          onPreviousPage: () {},
          onNextPage: () {},
          onToggleSearch: () {},
          onGoToPage: () {},
          onZoomIn: () {},
          onZoomOut: () {},
          onZoomReset: () {},
          onToggleZenMode: () {},
          onShowShortcutsHelp: () {},
          isControlPressed: () => false,
          isMetaPressed: () => false,
          isShiftPressed: () => false,
          isAltPressed: () => false,
        );

        const keyIEvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyI,
          logicalKey: LogicalKeyboardKey.keyI,
          timeStamp: Duration.zero,
        );

        // Without EditableText focus -> handled, selects insertSpace.
        expect(handler.handleKeyEvent(keyIEvent), isTrue);
        expect(selectedMode, EditorActiveMode.insertSpace);

        // In Read-Only mode -> suppressed.
        selectedMode = null;
        readOnly = true;
        expect(handler.handleKeyEvent(keyIEvent), isFalse);
        expect(selectedMode, isNull);
        readOnly = false;

        // With EditableText (TextField) focused -> suppressed.
        focusNode.requestFocus();
        await tester.pump();
        selectedMode = null;
        expect(handler.handleKeyEvent(keyIEvent), isFalse);
        expect(selectedMode, isNull);
      },
    );
  });
}
