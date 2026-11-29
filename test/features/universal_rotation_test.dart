import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/lasso_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/rendering/lasso_screenshot_service.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

/// Minimal valid 1x1 red PNG image bytes for image rendering & PDF export tests.
final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Stroke _makeStroke({
  required String id,
  required double startX,
  required double startY,
  required double endX,
  required double endY,
  int steps = 8,
  bool isUniformShape = false,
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
      colorArgb: 0xFF1A1D24,
      baseWidth: 2.6,
      isUniformShape: isUniformShape,
    ),
    points: pts,
    zIndex: zIndex,
  );
}

void _dragLassoRotationHandle({
  required EditorPageSession page,
  required double deltaRadians,
  int pointerId = 10,
  double zoom = 1.0,
}) {
  const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);
  final cc = page.canvasController;
  final bounds = cc.advancedLassoSelection.bounds;
  final pivot = bounds.center;
  final handlePos = AdvancedLassoEngine.handlePosition(
    bounds,
    LassoHandleKind.rotateStem,
    zoom: zoom,
  );

  // Rotate handlePos around pivot by deltaRadians to build target drag point.
  final dx = handlePos.x - pivot.x;
  final dy = handlePos.y - pivot.y;
  final cosA = math.cos(deltaRadians);
  final sinA = math.sin(deltaRadians);
  final targetPos = Vec2(
    pivot.x + dx * cosA - dy * sinA,
    pivot.y + dx * sinA + dy * cosA,
  );

  cc.startPointer(
    pointerId: pointerId,
    pagePos: handlePos,
    pressure: 0.5,
    hasHardwarePressure: false,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: 1000,
    kind: PointerDeviceKind.mouse,
    toolState: lassoTool,
    zoom: zoom,
  );
  cc.updatePointer(
    pointerId: pointerId,
    pagePos: targetPos,
    pressure: 0.5,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: 10000,
    kind: PointerDeviceKind.mouse,
  );
  cc.endPointer(
    pointerId: pointerId,
    pagePos: targetPos,
    pressure: 0.0,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: 20000,
  );
}

void main() {
  group('Universal Rotation — Lasso Engine, Magnetic Snap & Toolbar Avoidance',
      () {
    test(
      'magneticSnapAngleRadians supports fluid continuous angles and snaps within ±4° of 15° steps',
      () {
        // Within ±4° of 15° increments -> snaps cleanly.
        expect(
          AdvancedLassoEngine.magneticSnapAngleRadians(13.0 * math.pi / 180.0),
          closeTo(15.0 * math.pi / 180.0, 1e-6),
        );
        expect(
          AdvancedLassoEngine.magneticSnapAngleRadians(48.0 * math.pi / 180.0),
          closeTo(45.0 * math.pi / 180.0, 1e-6),
        );
        expect(
          AdvancedLassoEngine.magneticSnapAngleRadians(-2.5 * math.pi / 180.0),
          closeTo(0.0, 1e-9),
        );

        // Outside ±4° of any 15° increment -> fluid continuous angle preserved.
        final freeAngle = 22.0 * math.pi / 180.0;
        expect(
          AdvancedLassoEngine.magneticSnapAngleRadians(freeAngle),
          closeTo(freeAngle, 1e-6),
        );
      },
    );

    test(
      'LassoFloatingToolbar.computeClampedPosition never overlaps rotation handle in any viewport position',
      () {
        const vp = Size(900, 650);
        final scenarios = <(String, Rect, Rect)>[
          (
            'center page, handle above',
            const Rect.fromLTWH(340, 240, 160, 120),
            const Rect.fromLTWH(400, 192, 40, 40),
          ),
          (
            'near top edge, handle flipped below',
            const Rect.fromLTWH(340, 90, 160, 100),
            const Rect.fromLTWH(400, 198, 40, 40),
          ),
          (
            'near bottom edge, handle above',
            const Rect.fromLTWH(340, 520, 160, 100),
            const Rect.fromLTWH(400, 472, 40, 40),
          ),
          (
            'near top-left corner, handle above',
            const Rect.fromLTWH(10, 130, 140, 80),
            const Rect.fromLTWH(60, 82, 40, 40),
          ),
          (
            'tall full-viewport selection, handle above',
            const Rect.fromLTWH(340, 120, 180, 490),
            const Rect.fromLTWH(410, 72, 40, 40),
          ),
        ];

        for (final (label, selRect, handleRect) in scenarios) {
          final origin = LassoFloatingToolbar.computeClampedPosition(
            selectionViewportRect: selRect,
            viewportSize: vp,
            avoidViewportRect: handleRect,
          );
          final toolbarRect = Rect.fromLTWH(
            origin.dx,
            origin.dy,
            LassoFloatingToolbar.estimatedWidth,
            LassoFloatingToolbar.estimatedHeight,
          );
          expect(
            toolbarRect.overlaps(handleRect),
            isFalse,
            reason:
                'Toolbar ($toolbarRect) must never overlap rotation handle ($handleRect) for "$label"',
          );
          expect(toolbarRect.left, greaterThanOrEqualTo(0.0));
          expect(toolbarRect.right, lessThanOrEqualTo(vp.width + 0.01));
          expect(
            toolbarRect.top,
            greaterThanOrEqualTo(LassoFloatingToolbar.topSafeInset - 0.01),
          );
          expect(toolbarRect.bottom, lessThanOrEqualTo(vp.height + 0.01));
        }
      },
    );

    test(
      'Lasso rotates freehand handwriting stroke and Hold-to-Shape stroke with bounds/cache update and atomic Undo/Redo',
      () {
        final page = EditorPageSession(id: 'p_strokes');
        addTearDown(page.dispose);
        final cc = page.canvasController;

        final handwriting = _makeStroke(
          id: 'freehand_1',
          startX: 140,
          startY: 220,
          endX: 280,
          endY: 220,
          isUniformShape: false,
          zIndex: 1,
        );
        final holdShape = _makeStroke(
          id: 'hold_shape_1',
          startX: 140,
          startY: 260,
          endX: 280,
          endY: 260,
          isUniformShape: true,
          zIndex: 2,
        );
        cc.document.addStroke(handwriting);
        cc.document.addStroke(holdShape);

        // Select both strokes via Lasso.
        cc.setLassoSelection(strokeIds: const ['freehand_1', 'hold_shape_1']);
        final origFreeFirst = cc.document.strokeById('freehand_1')!.points.first;
        final origHoldLast = cc.document.strokeById('hold_shape_1')!.points.last;
        final origBounds = cc.document.strokeById('freehand_1')!.bounds;
        final versionBefore = cc.committedLayerVersion.value;

        // Rotate 90° clockwise around selection center via rotation stem.
        _dragLassoRotationHandle(page: page, deltaRadians: math.pi / 2);

        final rotFree = cc.document.strokeById('freehand_1')!;
        final rotHold = cc.document.strokeById('hold_shape_1')!;
        expect(cc.committedLayerVersion.value, greaterThan(versionBefore));

        // Horizontal stroke rotated 90° becomes vertical (height > width).
        expect(rotFree.bounds.height, greaterThan(rotFree.bounds.width));
        expect(rotFree.bounds, isNot(equals(origBounds)));
        expect(rotHold.bounds.height, greaterThan(rotHold.bounds.width));
        expect(
          rotFree.points.first.position.distanceTo(origFreeFirst.position),
          greaterThan(40.0),
        );

        // ONE atomic Undo reverts BOTH strokes cleanly.
        cc.undo();
        final undoneFree = cc.document.strokeById('freehand_1')!;
        final undoneHold = cc.document.strokeById('hold_shape_1')!;
        expect(undoneFree.points.first.x, closeTo(origFreeFirst.x, 1e-3));
        expect(undoneFree.points.first.y, closeTo(origFreeFirst.y, 1e-3));
        expect(undoneHold.points.last.x, closeTo(origHoldLast.x, 1e-3));
        expect(undoneHold.points.last.y, closeTo(origHoldLast.y, 1e-3));

        // ONE atomic Redo reapplies rotation.
        cc.redo();
        expect(
          cc.document.strokeById('freehand_1')!.bounds.height,
          greaterThan(cc.document.strokeById('freehand_1')!.bounds.width),
        );
      },
    );

    test(
      'Lasso selects a previously placed ShapePageObject, rotates its rotationRadians, and supports Undo/Redo',
      () {
        final page = EditorPageSession(
          id: 'p_shape_lasso',
          initialObjects: const [
            ShapePageObject(
              id: 'placed_shape',
              x: 200,
              y: 240,
              width: 140,
              height: 80,
              shapeKind: PresetShapeKind.cuboid,
              rotationRadians: 0.0,
            ),
          ],
        );
        addTearDown(page.dispose);
        final cc = page.canvasController;
        const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);

        // Tap-to-select the shape using Lasso tool.
        cc.startPointer(
          pointerId: 1,
          pagePos: const Vec2(270, 280),
          pressure: 0.5,
          hasHardwarePressure: false,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000,
          kind: PointerDeviceKind.mouse,
          toolState: lassoTool,
        );
        cc.endPointer(
          pointerId: 1,
          pagePos: const Vec2(270, 280),
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 5000,
        );
        expect(cc.advancedLassoSelection.objectIds, equals(['placed_shape']));
        expect(cc.advancedLassoSelection.hasUnlockedContent, isTrue);

        // Rotate ~45° (snaps cleanly to 45° = pi/4).
        _dragLassoRotationHandle(
          page: page,
          deltaRadians: 46.0 * math.pi / 180.0,
          pointerId: 2,
        );

        final rotated = page.objectById('placed_shape') as ShapePageObject;
        expect(rotated.rotationRadians, closeTo(math.pi / 4, 1e-5));
        // Selection bounds refreshed to rotatedBounds (taller than original 80pt).
        expect(cc.advancedLassoSelection.bounds.height, greaterThan(110.0));

        // Undo restores 0.0, Redo restores pi/4.
        cc.undo();
        expect(
          (page.objectById('placed_shape') as ShapePageObject).rotationRadians,
          closeTo(0.0, 1e-6),
        );
        cc.redo();
        expect(
          (page.objectById('placed_shape') as ShapePageObject).rotationRadians,
          closeTo(math.pi / 4, 1e-5),
        );
      },
    );

    test(
      'Lasso rotates mixed selection (stroke + shape + text + sticky + image) around shared pivot while protecting locked objects',
      () {
        final page = EditorPageSession(
          id: 'p_mixed',
          initialObjects: const [
            ShapePageObject(
              id: 'mix_shape',
              x: 120,
              y: 160,
              width: 80,
              height: 60,
              shapeKind: PresetShapeKind.triangle,
            ),
            TextPageObject(
              id: 'mix_text',
              x: 240,
              y: 160,
              width: 100,
              height: 50,
              text: 'Title',
            ),
            StickyNotePageObject(
              id: 'mix_sticky',
              x: 120,
              y: 260,
              width: 90,
              height: 80,
              text: 'Memo',
            ),
            ImagePageObject(
              id: 'mix_image',
              x: 250,
              y: 260,
              width: 90,
              height: 70,
              imageRelPath: 'assets/sample.png',
            ),
            ShapePageObject(
              id: 'mix_locked',
              x: 180,
              y: 210,
              width: 40,
              height: 40,
              shapeKind: PresetShapeKind.circle,
              isLocked: true,
            ),
          ],
        );
        addTearDown(page.dispose);
        final cc = page.canvasController;
        cc.document.addStroke(
          _makeStroke(
            id: 'mix_stroke',
            startX: 130,
            startY: 130,
            endX: 320,
            endY: 130,
            zIndex: 1,
          ),
        );

        cc.setLassoSelection(
          strokeIds: const ['mix_stroke'],
          objectIds: const [
            'mix_shape',
            'mix_text',
            'mix_sticky',
            'mix_image',
            'mix_locked',
          ],
        );

        final pivot = cc.advancedLassoSelection.bounds.center;
        final origCenters = <String, Vec2>{
          for (final id in const [
            'mix_shape',
            'mix_text',
            'mix_sticky',
            'mix_image',
            'mix_locked',
          ])
            id: page.objectById(id)!.bounds.center,
        };
        final origStrokeFirst = cc.document.strokeById('mix_stroke')!.points.first;

        // Rotate 90° clockwise around mixed selection center.
        const angle = math.pi / 2;
        _dragLassoRotationHandle(page: page, deltaRadians: angle, pointerId: 5);

        final rotMatrix = Transform2D.rotationAround(angle, pivot);

        // Stroke points rotated around pivot.
        final rotStrokeFirst = cc.document.strokeById('mix_stroke')!.points.first;
        final expectedStrokeFirst = rotMatrix.apply(origStrokeFirst.position);
        expect(rotStrokeFirst.x, closeTo(expectedStrokeFirst.x, 1e-2));
        expect(rotStrokeFirst.y, closeTo(expectedStrokeFirst.y, 1e-2));

        // All 4 unlocked PageObjects orbited around pivot AND updated local rotationRadians.
        for (final id in const [
          'mix_shape',
          'mix_text',
          'mix_sticky',
          'mix_image',
        ]) {
          final obj = page.objectById(id)!;
          final expectedCenter = rotMatrix.apply(origCenters[id]!);
          expect(obj.bounds.center.x, closeTo(expectedCenter.x, 1e-2));
          expect(obj.bounds.center.y, closeTo(expectedCenter.y, 1e-2));
          expect(obj.rotationRadians, closeTo(angle, 1e-5));
        }

        // Locked object remained untouched.
        final locked = page.objectById('mix_locked')!;
        expect(locked.bounds.center.x, closeTo(origCenters['mix_locked']!.x, 1e-6));
        expect(locked.bounds.center.y, closeTo(origCenters['mix_locked']!.y, 1e-6));
        expect(locked.rotationRadians, closeTo(0.0, 1e-6));

        // ONE atomic Undo restores stroke + all 4 objects simultaneously.
        cc.undo();
        expect(
          cc.document.strokeById('mix_stroke')!.points.first.x,
          closeTo(origStrokeFirst.x, 1e-2),
        );
        for (final id in const [
          'mix_shape',
          'mix_text',
          'mix_sticky',
          'mix_image',
        ]) {
          final obj = page.objectById(id)!;
          expect(obj.bounds.center.x, closeTo(origCenters[id]!.x, 1e-2));
          expect(obj.bounds.center.y, closeTo(origCenters[id]!.y, 1e-2));
          expect(obj.rotationRadians, closeTo(0.0, 1e-6));
        }

        // ONE atomic Redo reapplies all of them.
        cc.redo();
        for (final id in const [
          'mix_shape',
          'mix_text',
          'mix_sticky',
          'mix_image',
        ]) {
          expect(page.objectById(id)!.rotationRadians, closeTo(angle, 1e-5));
        }
      },
    );
  });

  group('Universal Rotation — JSON Compatibility, Hit-Testing, Screenshot & PDF',
      () {
    test(
      'JSON round-trip preserves rotationRadians for Text, StickyNote, Image, and Shape with 0.0 legacy fallback',
      () {
        const legacyJson = '''
{
  "version": 1,
  "objects": [
    {"type":"shape","id":"s_old","x":10,"y":20,"width":80,"height":40,"shapeKind":"square"},
    {"type":"text","id":"t_old","x":10,"y":70,"width":100,"height":40,"text":"Legacy"},
    {"type":"image","id":"i_old","x":10,"y":120,"width":90,"height":60,"imageRelPath":"assets/a.png"},
    {"type":"sticky","id":"n_old","x":10,"y":190,"width":90,"height":90,"text":"Old","noteColor":"yellow"}
  ]
}
''';
        final legacyDecoded = PageSidecarData.decodeJson(legacyJson);
        expect(legacyDecoded.objects.length, 4);
        for (final obj in legacyDecoded.objects) {
          expect(obj.rotationRadians, 0.0);
          expect(obj.toJson().containsKey('rotationRadians'), isFalse);
        }

        final rotatedObjects = <PageObject>[
          const ShapePageObject(
            id: 's_rot',
            x: 20,
            y: 20,
            width: 100,
            height: 60,
            shapeKind: PresetShapeKind.hexagon,
            rotationRadians: 0.52,
          ),
          const TextPageObject(
            id: 't_rot',
            x: 150,
            y: 30,
            width: 140,
            height: 50,
            text: 'Rotated text',
            rotationRadians: -0.78,
          ),
          const StickyNotePageObject(
            id: 'n_rot',
            x: 60,
            y: 160,
            width: 120,
            height: 110,
            text: 'Rotated sticky',
            noteColor: StickyNoteColor.pink,
            rotationRadians: 1.05,
          ),
          const ImagePageObject(
            id: 'i_rot',
            x: 220,
            y: 160,
            width: 130,
            height: 90,
            imageRelPath: 'assets/pic.png',
            rotationRadians: -1.57,
          ),
        ];

        final encoded = PageSidecarData(objects: rotatedObjects).encodeJson();
        final decoded = PageSidecarData.decodeJson(encoded);
        expect(decoded.objects.length, 4);
        for (var i = 0; i < rotatedObjects.length; i++) {
          expect(decoded.objects[i].id, rotatedObjects[i].id);
          expect(
            decoded.objects[i].rotationRadians,
            closeTo(rotatedObjects[i].rotationRadians, 1e-9),
          );
        }
      },
    );

    test(
      'Oriented hit-testing (containsPoint & Lasso selectByTap) works for rotated Text, StickyNote, and Image',
      () {
        final emptyIndex = QuadTreeSpatialIndex(
          bounds: const Rect2D(0, 0, 794, 1123),
        );
        // Wide horizontal objects rotated 90° become tall vertical boxes.
        final objs = <PageObject>[
          const TextPageObject(
            id: 'rot_text',
            x: 100,
            y: 180,
            width: 200,
            height: 40,
            text: 'Vertical',
            rotationRadians: math.pi / 2,
          ),
          const StickyNotePageObject(
            id: 'rot_sticky',
            x: 360,
            y: 180,
            width: 200,
            height: 40,
            text: 'Vertical Note',
            rotationRadians: math.pi / 2,
          ),
          const ImagePageObject(
            id: 'rot_img',
            x: 100,
            y: 480,
            width: 200,
            height: 40,
            imageRelPath: 'assets/img.png',
            rotationRadians: math.pi / 2,
          ),
        ];

        for (final obj in objs) {
          final c = obj.bounds.center;
          // Inside rotated vertical span (c.x, c.y - 80).
          final hit = AdvancedLassoEngine.selectByTap(
            point: Vec2(c.x, c.y - 80),
            index: emptyIndex,
            objects: objs,
          );
          expect(hit.objectIds, equals([obj.id]));

          // Point inside old unrotated horizontal span (c.x - 80, c.y) now misses.
          final miss = AdvancedLassoEngine.selectByTap(
            point: Vec2(c.x - 80, c.y),
            index: emptyIndex,
            objects: objs,
          );
          expect(miss.objectIds, isEmpty);
        }
      },
    );

    test(
      'PdfExportService & LassoScreenshotService export rotated Text, StickyNote, Image, and Shape faithfully',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('ink_rot_export_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        final imgFile = File('${tempDir.path}/sample.png');
        await imgFile.writeAsBytes(_kSamplePngBytes, flush: true);

        final objects = <PageObject>[
          const ShapePageObject(
            id: 'exp_shape',
            x: 80,
            y: 80,
            width: 120,
            height: 90,
            shapeKind: PresetShapeKind.square,
            rotationRadians: math.pi / 6,
          ),
          const TextPageObject(
            id: 'exp_text',
            x: 240,
            y: 100,
            width: 150,
            height: 50,
            text: 'Rotated Heading',
            fontSize: 18,
            isBold: true,
            rotationRadians: -math.pi / 4,
          ),
          const StickyNotePageObject(
            id: 'exp_sticky',
            x: 90,
            y: 240,
            width: 140,
            height: 120,
            text: 'Rotated Sticky',
            noteColor: StickyNoteColor.blue,
            rotationRadians: math.pi / 3,
          ),
          ImagePageObject(
            id: 'exp_image',
            x: 280,
            y: 240,
            width: 140,
            height: 100,
            imageRelPath: 'sample.png',
            fallbackAbsPath: imgFile.path,
            rotationRadians: math.pi / 4,
          ),
        ];

        // 1. PDF export with rotated objects + embedded image bytes.
        const exporter = PdfExportService();
        final rotatedPdf = await exporter.buildPdfBytes(
          title: 'Universal Rotation Export',
          pages: [
            ExportablePageData(
              widthPt: 595,
              heightPt: 842,
              style: const PageStyle(template: PaperTemplate.blank),
              strokes: const <Stroke>[],
              objects: objects,
              imageBytesByObjectId: {'exp_image': _kSamplePngBytes},
            ),
          ],
        );
        expect(rotatedPdf.length, greaterThan(1000));
        expect(utf8.decode(rotatedPdf.sublist(0, 5)), '%PDF-');

        // Compare against unrotated export to verify rotation transforms are emitted.
        final unrotatedPdf = await exporter.buildPdfBytes(
          title: 'Universal Rotation Export',
          pages: [
            ExportablePageData(
              widthPt: 595,
              heightPt: 842,
              style: const PageStyle(template: PaperTemplate.blank),
              strokes: const <Stroke>[],
              objects: [for (final o in objects) o.copyWithRotation(0.0)],
              imageBytesByObjectId: {'exp_image': _kSamplePngBytes},
            ),
          ],
        );
        expect(rotatedPdf, isNot(equals(unrotatedPdf)));

        // 2. LassoScreenshotService renders rotated objects cleanly into PNG bytes.
        final page = EditorPageSession(
          id: 'p_shot',
          width: 595,
          height: 842,
          initialObjects: objects,
        );
        addTearDown(page.dispose);
        final png = await LassoScreenshotService.renderRegionPng(
          page: page,
          region: const Rect2D(50, 50, 460, 420),
          resolveImageFile: (_) async => imgFile,
          pixelRatio: 1.0,
        );
        expect(png, isNotNull);
        expect(png!.length, greaterThan(100));
        // PNG magic header: 89 50 4E 47
        expect(png.sublist(0, 4), equals(<int>[0x89, 0x50, 0x4E, 0x47]));
      },
    );
  });

  group('Universal Rotation — Direct PageObjectsLayer & PageCanvasView Widgets',
      () {
    testWidgets(
      'Direct selection enables rotation handle, live degree badge, Transform.rotate & atomic Undo/Redo for Text, StickyNote, and Image',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final page = EditorPageSession(
          id: 'p_direct_rot',
          width: 794,
          height: 1123,
          initialObjects: const [
            TextPageObject(
              id: 'txt-1',
              x: 240,
              y: 220,
              width: 160,
              height: 70,
              text: 'Hello World',
            ),
            StickyNotePageObject(
              id: 'stk-1',
              x: 240,
              y: 340,
              width: 150,
              height: 130,
              text: 'Reminder',
            ),
            ImagePageObject(
              id: 'img-1',
              x: 240,
              y: 520,
              width: 160,
              height: 110,
              imageRelPath: 'assets/demo.png',
            ),
          ],
        );
        addTearDown(page.dispose);

        String? selectedId;
        late StateSetter hostSetState;

        await tester.pumpWidget(
          ProviderScope(
            child: InkNotesApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    hostSetState = setState;
                    return SizedBox(
                      width: page.width,
                      height: page.height,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          PageImageRasterLayer(
                            page: page,
                            resolveImageFile: (_) async => null,
                          ),
                          PageObjectsLayer(
                            page: page,
                            selectedObjectId: selectedId,
                            interactive: true,
                            renderImageRasters: false,
                            resolveImageFile: (_) async => null,
                            onSelectObject: (id) =>
                                setState(() => selectedId = id),
                            onUpdateObject: page.updateObjectUndoable,
                            onLiveUpdateObject: page.updateObject,
                            onCommitObjectTransform: (before, after) =>
                                page.commitObjectUpdateUndoable(
                              before: before,
                              after: after,
                            ),
                            onDeleteObject: (id) {
                              page.removeObjectUndoable(id);
                              setState(() {
                                if (selectedId == id) selectedId = null;
                              });
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final id in const ['txt-1', 'stk-1', 'img-1']) {
          hostSetState(() => selectedId = id);
          await tester.pumpAndSettle();

          final handleFinder = find.byKey(ValueKey('rotate_handle_$id'));
          expect(
            handleFinder,
            findsOneWidget,
            reason: 'Unlocked $id must display dedicated rotation handle',
          );

          final handleCenter = tester.getCenter(handleFinder);
          final gesture = await tester.startGesture(
            handleCenter,
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveBy(const Offset(100, -70));
          await tester.pump();

          // Live degree badge visible while dragging.
          expect(find.byKey(ValueKey('rotate_badge_$id')), findsOneWidget);

          await gesture.up();
          await tester.pumpAndSettle();

          // Badge hides on release; rotation persisted.
          expect(find.byKey(ValueKey('rotate_badge_$id')), findsNothing);
          final rotatedAngle = page.objectById(id)!.rotationRadians;
          expect(
            rotatedAngle.abs(),
            greaterThan(0.25),
            reason: '$id must rotate when dragging its rotation handle',
          );

          // Atomic Undo restores 0.0, Redo restores rotatedAngle.
          page.canvasController.undo();
          await tester.pumpAndSettle();
          expect(page.objectById(id)!.rotationRadians, closeTo(0.0, 1e-6));

          page.canvasController.redo();
          await tester.pumpAndSettle();
          expect(
            page.objectById(id)!.rotationRadians,
            closeTo(rotatedAngle, 1e-6),
          );

          // Locking hides rotation handle cleanly.
          page.updateObject(page.objectById(id)!.copyWithLocked(true));
          await tester.pumpAndSettle();
          expect(handleFinder, findsNothing);
        }
      },
    );

    testWidgets(
      'PageCanvasView Lasso toolbar never blocks dragging the rotation handle on a selected ShapePageObject',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_lasso_rot_ui_'),
        );
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir!),
            ),
          ],
        );
        final notebook = NotebookEditorController();
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(() async {
          notebook.dispose();
          zoomNotifier.dispose();
          container.dispose();
          await tester.runAsync(() async {
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );
        // Switch to Lasso mode and place a ShapePageObject on page 0.
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.lasso);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        final page = notebook.currentPage;
        page.addObject(
          const ShapePageObject(
            id: 'canvas_shape',
            x: 200,
            y: 260,
            width: 140,
            height: 100,
            shapeKind: PresetShapeKind.square,
          ),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: InkNotesApp(
              home: Scaffold(
                body: SizedBox.expand(
                  child: PageCanvasView(
                    notebookController: notebook,
                    templateRevision: 0,
                    zoomNotifier: zoomNotifier,
                    resolveImageFile: (_) async => null,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select the placed shape via Lasso.
        page.canvasController.setLassoSelection(
          objectIds: const ['canvas_shape'],
        );
        await tester.pumpAndSettle();

        final toolbarFinder = find.byKey(const Key('lasso_floating_toolbar'));
        expect(toolbarFinder, findsOneWidget);

        // Compute screen-space position of the Lasso rotation handle.
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final viewport = canvasState.viewportController;
        final slot = viewport.layout.slots.first;
        final handlePagePos = AdvancedLassoEngine.handlePosition(
          page.canvasController.advancedLassoSelection.bounds,
          LassoHandleKind.rotateStem,
          zoom: viewport.scale,
        );
        final handleViewportRect = viewport.pageRectToViewport(
          Rect2D.fromCenter(handlePagePos, 1.0, 1.0),
          slot,
        );
        final canvasTopLeft = tester.getTopLeft(find.byType(PageCanvasView));
        final handleGlobal = canvasTopLeft + handleViewportRect.center;

        // Verify LassoFloatingToolbar does NOT cover the rotation handle!
        final toolbarGlobalRect = tester.getRect(toolbarFinder);
        expect(
          toolbarGlobalRect.contains(handleGlobal),
          isFalse,
          reason:
              'LassoFloatingToolbar ($toolbarGlobalRect) must not overlap rotation handle ($handleGlobal)',
        );

        // Drag the rotation handle directly on screen -> rotates the shape!
        final gesture = await tester.startGesture(
          handleGlobal,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pump();
        expect(page.canvasController.isLassoTransforming, isTrue);
        await gesture.moveBy(const Offset(110, 70));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        final rotatedShape = page.objectById('canvas_shape') as ShapePageObject;
        expect(
          rotatedShape.rotationRadians.abs(),
          greaterThan(0.3),
          reason:
              'Dragging the Lasso rotation handle in PageCanvasView must rotate the selected ShapePageObject',
        );

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
