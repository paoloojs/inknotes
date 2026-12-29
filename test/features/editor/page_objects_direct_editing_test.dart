// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/lasso_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/object_mini_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_actions.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_handle_geometry.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Future<({Directory tempDir, ProviderContainer container})> _mountEditor(
  WidgetTester tester, {
  Size surfaceSize = const Size(1280, 860),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final tempDir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('ink_direct_edit_'),
  );
  final container = ProviderContainer(
    overrides: [
      appDirectoriesProvider.overrideWithValue(
        AppDirectories(overrideRootDir: tempDir!),
      ),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await tester.runAsync(() async {
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      }
    });
  });

  await tester.runAsync(
    () => container.read(editorToolProvider.notifier).ensureLoaded(),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const InkNotesApp(home: EditorScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (tempDir: tempDir, container: container);
}

Future<void> _tapWithDevice(
  WidgetTester tester,
  Offset globalPos, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  int buttons = 0,
}) async {
  final gesture = await tester.createGesture(kind: kind, buttons: buttons);
  await gesture.down(globalPos);
  await tester.pump();
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

Future<void> _dragWithDevice(
  WidgetTester tester,
  Offset startGlobal,
  Offset delta, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  int buttons = 0,
}) async {
  final gesture = await tester.createGesture(kind: kind, buttons: buttons);
  await gesture.down(startGlobal);
  await tester.pump();
  await gesture.moveBy(delta * 0.5);
  await tester.pump();
  await gesture.moveBy(delta * 0.5);
  await tester.pump();
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
}

Offset _pageToGlobal(
  WidgetTester tester,
  PageCanvasViewState canvasState,
  Vec2 pagePos,
) {
  final viewport = canvasState.viewportController;
  final slot = viewport.layout.slots.first;
  final vpOffset = viewport.stripToViewport(
    ViewportController.pageToStrip(pagePos, slot),
  );
  return tester.getTopLeft(find.byType(PageCanvasView)) + vpOffset;
}

Stroke _makeTestStroke(String id) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
  ),
  points: const <StrokePoint>[
    StrokePoint(x: 60, y: 60, pressure: 0.6, timestampMicros: 0),
    StrokePoint(x: 140, y: 80, pressure: 0.6, timestampMicros: 16000),
  ],
);

void main() {
  group(
    'P0-1: Zoom-invariant 44x44 dp handles & out-of-bounds hit-testing',
    () {
      test('interactiveHandleHitSizeForZoom and rotateHandleHitSizeForZoom guarantee >= 44 dp across 50%-300%', () {
        for (final zoom in const <double>[0.5, 0.75, 1.0, 1.5, 2.0, 3.0]) {
          final handleScreenDp =
              PageObjectHandleGeometry.interactiveHandleHitSizeForZoom(zoom) *
              zoom;
          final rotateScreenDp =
              PageObjectHandleGeometry.rotateHandleHitSizeForZoom(zoom) * zoom;
          expect(
            handleScreenDp,
            greaterThanOrEqualTo(43.9),
            reason:
                'Resize handle touch area at ${zoom * 100}% must be >= 44dp',
          );
          expect(
            rotateScreenDp,
            greaterThanOrEqualTo(47.9),
            reason:
                'Rotate handle touch area at ${zoom * 100}% must be >= 48dp',
          );
        }
      });

      testWidgets(
        'Post-creation direct editing of Shape, StickyNote, and TextBox hits handles & mini-toolbar outside object bounds without spawning duplicates or switching to Lasso',
        (tester) async {
          final env = await _mountEditor(tester);
          final container = env.container;
          final canvasState = tester.state<PageCanvasViewState>(
            find.byType(PageCanvasView),
          );
          final page = canvasState.widget.notebookController.currentPage;

          // 1. Place a Shape via drag-create (Shape tool active) -> immediately selected.
          container
              .read(editorToolProvider.notifier)
              .selectMode(EditorActiveMode.shape);
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).flushSave(),
          );
          await tester.pump();

          final shapeStart = _pageToGlobal(
            tester,
            canvasState,
            const Vec2(140, 180),
          );
          await _dragWithDevice(
            tester,
            shapeStart,
            const Offset(120, 90),
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
          );
          await tester.pumpAndSettle();

          expect(page.objects.whereType<ShapePageObject>().length, 1);
          final shape = page.objects.whereType<ShapePageObject>().single;
          expect(
            find.byKey(Key('shape_floating_toolbar_${shape.id}')),
            findsOneWidget,
          );

          // Verify handle hit-box rendered at >= 44 dp touch size (scaled by viewport).
          final hitBoxFinder = find.byKey(
            ValueKey('hit_resize_handle_${shape.id}'),
          );
          expect(hitBoxFinder, findsOneWidget);
          final hitBoxRect = tester.getRect(hitBoxFinder);
          expect(hitBoxRect.width, greaterThanOrEqualTo(43.5));
          expect(hitBoxRect.height, greaterThanOrEqualTo(43.5));

          // Drag rotation handle (located OUTSIDE the shape bounding rect) without switching to Lasso.
          final rotHandleFinder = find.byKey(
            ValueKey('rotate_handle_${shape.id}'),
          );
          expect(rotHandleFinder, findsOneWidget);
          final shapeRect = tester.getRect(
            find.byKey(ValueKey('obj_${shape.id}')),
          );
          final rotCenter = tester.getCenter(rotHandleFinder);
          expect(
            shapeRect.contains(rotCenter),
            isFalse,
            reason: 'Rotation handle must lie outside the object bounding box',
          );

          await _dragWithDevice(
            tester,
            rotCenter,
            const Offset(80, -50),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(page.objects.whereType<ShapePageObject>().length, 1);
          expect(
            page.objectById(shape.id)!.rotationRadians.abs(),
            greaterThan(0.2),
          );

          // Drag right-edge side resize handle -> widens shape without spawning a 2nd shape.
          final rightHandle = find.byKey(
            ValueKey('resize_handle_r_${shape.id}'),
          );
          expect(rightHandle, findsOneWidget);
          final widthBeforeSideDrag = page.objectById(shape.id)!.width;
          await _dragWithDevice(
            tester,
            tester.getCenter(rightHandle),
            const Offset(40, 0),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(page.objects.whereType<ShapePageObject>().length, 1);
          expect(
            page.objectById(shape.id)!.width,
            isNot(closeTo(widthBeforeSideDrag, 1.0)),
          );

          // 2. Place a StickyNote via tap-spawn (StickyNote tool active) -> immediately selected & editable.
          container
              .read(editorToolProvider.notifier)
              .selectMode(EditorActiveMode.stickyNote);
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).flushSave(),
          );
          await tester.pump();

          await _tapWithDevice(
            tester,
            _pageToGlobal(tester, canvasState, const Vec2(400, 320)),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();

          expect(page.objects.whereType<StickyNotePageObject>().length, 1);
          final sticky = page.objects.whereType<StickyNotePageObject>().single;
          expect(
            find.byKey(ValueKey('object_mini_toolbar_${sticky.id}')),
            findsOneWidget,
          );

          // Tap StickyNote color swatch on mini-toolbar (outside sticky rect) -> changes color, no 2nd sticky!
          final blueSwatch = find.byKey(
            ValueKey('sticky_color_${StickyNoteColor.blue.name}_${sticky.id}'),
          );
          expect(blueSwatch, findsOneWidget);
          await _tapWithDevice(
            tester,
            tester.getCenter(blueSwatch),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(page.objects.whereType<StickyNotePageObject>().length, 1);
          expect(
            (page.objectById(sticky.id)! as StickyNotePageObject).noteColor,
            StickyNoteColor.blue,
          );

          // Drag StickyNote rotation handle -> rotates without creating a 2nd sticky.
          await _dragWithDevice(
            tester,
            tester.getCenter(
              find.byKey(ValueKey('rotate_handle_${sticky.id}')),
            ),
            const Offset(70, -40),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(page.objects.whereType<StickyNotePageObject>().length, 1);
          expect(
            page.objectById(sticky.id)!.rotationRadians.abs(),
            greaterThan(0.15),
          );

          // 3. Place a TextBox via tap-spawn -> immediately selected, mini-toolbar & handles work.
          container
              .read(editorToolProvider.notifier)
              .selectMode(EditorActiveMode.textBox);
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).flushSave(),
          );
          await tester.pump();

          await _tapWithDevice(
            tester,
            _pageToGlobal(tester, canvasState, const Vec2(140, 520)),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();

          expect(page.objects.whereType<TextPageObject>().length, 1);
          final textBox = page.objects.whereType<TextPageObject>().single;
          expect(
            find.byKey(ValueKey('object_mini_toolbar_${textBox.id}')),
            findsOneWidget,
          );

          // Drag bottom-right resize handle on TextBox -> resizes cleanly, no duplicate spawned.
          final textWBefore = page.objectById(textBox.id)!.width;
          await _dragWithDevice(
            tester,
            tester.getCenter(
              find.byKey(ValueKey('resize_handle_${textBox.id}')),
            ),
            const Offset(36, 20),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(page.objects.whereType<TextPageObject>().length, 1);
          expect(
            page.objectById(textBox.id)!.width,
            greaterThan(textWBefore + 15),
          );

          // Duplicate button inside More (`•••`) menu on TextFloatingToolbar works with Undo/Redo.
          await _tapWithDevice(
            tester,
            tester.getCenter(
              find.byKey(ValueKey('text_bar_more_btn_${textBox.id}')),
            ),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          await _tapWithDevice(
            tester,
            tester.getCenter(
              find.byKey(ValueKey('object_duplicate_btn_${textBox.id}')),
            ),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();
          expect(page.objects.whereType<TextPageObject>().length, 2);

          page.canvasController.undo();
          await tester.pumpAndSettle();
          expect(page.objects.whereType<TextPageObject>().length, 1);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
    },
  );

  group(
    'P0-2: Priority pointer claiming, re-selection & empty-space deselect',
    () {
      test('PointerDownRouter yields to selected object handles/toolbar/body over overlapping objects, re-selects same-type unlocked objects, and deselects on empty tap without spawning', () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final viewport = ViewportController();
        addTearDown(viewport.dispose);
        viewport.updateViewportSize(const Size(1280, 900));
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        final page = notebook.currentPage;
        const shapeA = ShapePageObject(
          id: 'shape_a',
          x: 160,
          y: 200,
          width: 120,
          height: 80,
          shapeKind: PresetShapeKind.square,
          zIndex: 0,
        );
        const shapeB = ShapePageObject(
          id: 'shape_b',
          x: 160,
          y: 290,
          width: 120,
          height: 80,
          shapeKind: PresetShapeKind.circle,
          zIndex: 1,
        );
        const lockedShape = ShapePageObject(
          id: 'shape_locked',
          x: 340,
          y: 200,
          width: 100,
          height: 80,
          shapeKind: PresetShapeKind.triangle,
          isLocked: true,
          zIndex: 2,
        );
        page
          ..addObject(shapeA)
          ..addObject(shapeB)
          ..addObject(lockedShape);

        var toolState = const EditorToolState(
          activeMode: EditorActiveMode.shape,
          rejectTouchForDrawing: true,
        );
        String? selectedId = 'shape_a';
        var unfocusCount = 0;

        final router = InputRouter(
          viewport: viewport,
          notebook: notebook,
          readToolState: () => toolState,
          readSelectedObjectId: () => selectedId,
          onSelectObject: (id) => selectedId = id,
          onUnfocusText: () => unfocusCount++,
          isSpacePressed: () => false,
          isCtrlPressed: () => false,
          isShiftPressed: () => false,
        );
        addTearDown(router.dispose);

        final slot = viewport.layout.slots.first;
        Offset toVp(Vec2 p) =>
            viewport.stripToViewport(ViewportController.pageToStrip(p, slot));

        // 1. PointerDown on shapeA's rotation handle (which overlaps shapeB's top!)
        // MUST stay on shapeA, MUST NOT select shapeB, MUST NOT pan or spawn!
        final rotCenter = PageObjectsLayer.objectRotateHandleCenterFor(
          shapeA,
          viewport.scale,
          page.width,
          page.height,
        );
        final panBefore = viewport.panOffset;
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: toVp(Vec2(rotCenter.dx, rotCenter.dy)),
            timeStamp: const Duration(milliseconds: 10),
          ),
        );
        router.handlePointerMove(
          PointerMoveEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: toVp(Vec2(rotCenter.dx + 30, rotCenter.dy)),
            timeStamp: const Duration(milliseconds: 26),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: toVp(Vec2(rotCenter.dx + 30, rotCenter.dy)),
            timeStamp: const Duration(milliseconds: 42),
          ),
        );
        expect(selectedId, 'shape_a');
        expect(viewport.panOffset, panBefore);
        expect(page.objects.length, 3);

        // 2. Tap on empty space while shapeA is selected -> deselects WITHOUT spawning a new shape!
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 2,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
            position: toVp(const Vec2(480, 620)),
            timeStamp: const Duration(milliseconds: 100),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 2,
            kind: PointerDeviceKind.mouse,
            position: toVp(const Vec2(480, 620)),
            timeStamp: const Duration(milliseconds: 120),
          ),
        );
        expect(selectedId, isNull);
        expect(unfocusCount, 1);
        expect(
          page.objects.length,
          3,
          reason: 'Deselect tap on empty space with Shape tool must NOT spawn a new shape',
        );

        // 3. With Shape tool active and nothing selected, tap on existing unlocked shapeB -> re-selects shapeB!
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 3,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
            position: toVp(const Vec2(220, 330)),
            timeStamp: const Duration(milliseconds: 200),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 3,
            kind: PointerDeviceKind.mouse,
            position: toVp(const Vec2(220, 330)),
            timeStamp: const Duration(milliseconds: 220),
          ),
        );
        expect(selectedId, 'shape_b');
        expect(page.objects.length, 3);

        // 4. Switch to TextBox tool with existing TextPageObject -> tap re-selects without spawning,
        //    tap empty space deselects without spawning, drag > slop does NOT spawn (deferred tap-vs-drag).
        const existingText = TextPageObject(
          id: 'txt_existing',
          x: 80,
          y: 440,
          width: 140,
          height: 60,
          text: 'Hello',
        );
        page.addObject(existingText);
        selectedId = null;
        toolState = const EditorToolState(
          activeMode: EditorActiveMode.textBox,
          rejectTouchForDrawing: false,
        );

        router.handlePointerDown(
          PointerDownEvent(
            pointer: 4,
            kind: PointerDeviceKind.stylus,
            position: toVp(const Vec2(150, 470)),
            timeStamp: const Duration(milliseconds: 300),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 4,
            kind: PointerDeviceKind.stylus,
            position: toVp(const Vec2(150, 470)),
            timeStamp: const Duration(milliseconds: 320),
          ),
        );
        expect(selectedId, 'txt_existing');
        expect(page.objects.whereType<TextPageObject>().length, 1);

        // Deselect via empty space tap -> 0 new TextBoxes spawned.
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 5,
            kind: PointerDeviceKind.stylus,
            position: toVp(const Vec2(450, 500)),
            timeStamp: const Duration(milliseconds: 400),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 5,
            kind: PointerDeviceKind.stylus,
            position: toVp(const Vec2(450, 500)),
            timeStamp: const Duration(milliseconds: 420),
          ),
        );
        expect(selectedId, isNull);
        expect(page.objects.whereType<TextPageObject>().length, 1);

        // Dragging on empty space (> spawnTapSlopPx) cancels deferred spawn!
        final dragStart = toVp(const Vec2(450, 550));
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 6,
            kind: PointerDeviceKind.touch,
            position: dragStart,
            timeStamp: const Duration(milliseconds: 2000),
          ),
        );
        router.handlePointerMove(
          PointerMoveEvent(
            pointer: 6,
            kind: PointerDeviceKind.touch,
            position: dragStart + const Offset(40, 0),
            timeStamp: const Duration(milliseconds: 2020),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 6,
            kind: PointerDeviceKind.touch,
            position: dragStart + const Offset(40, 0),
            timeStamp: const Duration(milliseconds: 2040),
          ),
        );
        expect(page.objects.whereType<TextPageObject>().length, 1);
      });

      test('TwoPageSpreadInputRouter shares identical re-selection and deselect-without-spawn parity', () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);
        final camera = TwoPageSpreadCamera(
          zoomNotifier: zoomNotifier,
          onScheduleZoomUpdate: () {},
        );
        addTearDown(camera.dispose);

        final page = notebook.pages.first;
        const sticky = StickyNotePageObject(
          id: 'spread_sticky',
          x: 150,
          y: 220,
          width: 140,
          height: 120,
        );
        page.addObject(sticky);

        camera.viewportSize = const Size(1200, 900);
        camera.spreadSize = Size(page.width, page.height);
        camera.leftSlot = PageSlot(
          index: 0,
          page: page,
          rect: Rect.fromLTWH(0, 0, page.width, page.height),
        );
        camera.fitSpreadToViewport(ignoreLock: true);

        final sideButtons = StylusSideButtonController();
        addTearDown(sideButtons.dispose);
        String? selectedId;
        const stickyTool = EditorToolState(
          activeMode: EditorActiveMode.stickyNote,
        );

        final router = TwoPageSpreadInputRouter(
          camera: camera,
          readNotebook: () => notebook,
          readToolState: () => stickyTool,
          readSelectedObjectId: () => selectedId,
          readStylusSideButtonController: () => sideButtons,
          onReturnToPreviousWritingTool: () {},
          onSelectObject: (id) => selectedId = id,
          readMultiFingerUndo: () => null,
          readMultiFingerRedo: () => null,
        );
        addTearDown(router.dispose);

        // Compute viewport pos for center of sticky note (220, 280).
        final m = camera.transformNotifier.value;
        Offset pageToVp(Offset p) => MatrixUtils.transformPoint(m, p);

        router.handlePointerDown(
          PointerDownEvent(
            pointer: 1,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
            position: pageToVp(const Offset(220, 280)),
            timeStamp: const Duration(milliseconds: 10),
          ),
        );
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 1,
            kind: PointerDeviceKind.mouse,
            position: pageToVp(const Offset(220, 280)),
            timeStamp: const Duration(milliseconds: 30),
          ),
        );
        expect(selectedId, 'spread_sticky');
        expect(page.objects.length, 1);
      });
    },
  );

  group(
    'P0-3: TapRegion & focus retention during TextBox / StickyNote editing',
    () {
      testWidgets(
        'Tapping font, bold, italic, align, and text-color controls on ObjectMiniToolbar keeps TextField focused and toolbar mounted',
        (tester) async {
          final env = await _mountEditor(tester);
          final container = env.container;
          final canvasState = tester.state<PageCanvasViewState>(
            find.byType(PageCanvasView),
          );
          final page = canvasState.widget.notebookController.currentPage;

          const textObj = TextPageObject(
            id: 'txt_focus_1',
            x: 140,
            y: 260,
            width: 220,
            height: 80,
            text: 'Wave Equation',
            fontSize: 16,
          );
          const stickyObj = StickyNotePageObject(
            id: 'stk_focus_1',
            x: 140,
            y: 420,
            width: 170,
            height: 130,
            text: 'Reminder',
            fontSize: 14,
          );
          page
            ..addObject(textObj)
            ..addObject(stickyObj);

          container
              .read(editorToolProvider.notifier)
              .selectMode(EditorActiveMode.textBox);
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).flushSave(),
          );
          await tester.pump();

          // Tap once to select TextBox (non-editing, draggable), then tap again
          // while selected to enter inline text editing and focus TextField.
          final textBoxCenter = tester.getCenter(
            find.byKey(const ValueKey('obj_txt_focus_1')),
          );
          await _tapWithDevice(
            tester,
            textBoxCenter,
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();
          expect(find.byType(TextField), findsNothing);
          await _tapWithDevice(
            tester,
            textBoxCenter,
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();

          final tfFinder = find.byType(TextField);
          expect(tfFinder, findsOneWidget);
          expect(
            tester.widget<TextField>(tfFinder).focusNode?.hasFocus,
            isTrue,
          );
          expect(
            tester.widget<TextField>(tfFinder).groupId,
            PageObjectsLayer.tapRegionGroupIdFor(textObj.id),
          );

          // Tap Format -> Bold, Font Size -> +, Align -> Center, and Text Color -> focus NEVER drops & toolbar stays mounted!
          for (final key in <ValueKey<String>>[
            const ValueKey('text_bar_format_btn_txt_focus_1'),
            const ValueKey('object_bold_btn_txt_focus_1'),
            const ValueKey('text_bar_font_size_btn_txt_focus_1'),
            const ValueKey('object_font_inc_txt_focus_1'),
            const ValueKey('text_bar_align_btn_txt_focus_1'),
            const ValueKey('object_align_center_txt_focus_1'),
            const ValueKey('object_text_color_btn_txt_focus_1'),
          ]) {
            await _tapWithDevice(
              tester,
              tester.getCenter(find.byKey(key)),
              kind: PointerDeviceKind.touch,
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('object_mini_toolbar_txt_focus_1')),
              findsOneWidget,
            );
            expect(
              tester.widget<TextField>(tfFinder).focusNode?.hasFocus,
              isTrue,
              reason: 'Tapping $key must preserve TextField focus',
            );
          }

          // Pick a text color swatch -> color updates & focus stays intact!
          final redArgb = EditorToolState.penPalette[2];
          await _tapWithDevice(
            tester,
            tester.getCenter(
              find.byKey(
                ValueKey(
                  'object_text_color_${redArgb.toRadixString(16)}_txt_focus_1',
                ),
              ),
            ),
            kind: PointerDeviceKind.touch,
          );
          await tester.pump();
          final updatedText = page.objectById('txt_focus_1')! as TextPageObject;
          expect(updatedText.isBold, isTrue);
          expect(updatedText.fontSize, 18.0);
          expect(updatedText.align, TextObjectAlign.center);
          expect(updatedText.colorArgb, redArgb);
          expect(updatedText.colorFollowsTheme, isFalse);
          expect(
            tester.widget<TextField>(tfFinder).focusNode?.hasFocus,
            isTrue,
          );

          // Now test StickyNote focus retention when tapping color & font+ buttons.
          container
              .read(editorToolProvider.notifier)
              .selectMode(EditorActiveMode.stickyNote);
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).flushSave(),
          );
          await tester.pump();

          final stickyCenter = tester.getCenter(
            find.byKey(const ValueKey('obj_stk_focus_1')),
          );
          await _tapWithDevice(
            tester,
            stickyCenter,
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();
          expect(tfFinder, findsNothing);
          await _tapWithDevice(
            tester,
            stickyCenter,
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();

          expect(tfFinder, findsOneWidget);
          expect(
            tester.widget<TextField>(tfFinder).focusNode?.hasFocus,
            isTrue,
          );

          await _tapWithDevice(
            tester,
            tester.getCenter(
              find.byKey(
                ValueKey(
                  'sticky_color_${StickyNoteColor.pink.name}_stk_focus_1',
                ),
              ),
            ),
            kind: PointerDeviceKind.touch,
          );
          await _tapWithDevice(
            tester,
            tester.getCenter(
              find.byKey(const ValueKey('object_font_inc_stk_focus_1')),
            ),
            kind: PointerDeviceKind.touch,
          );
          await tester.pump();

          final updatedSticky =
              page.objectById('stk_focus_1')! as StickyNotePageObject;
          expect(updatedSticky.noteColor, StickyNoteColor.pink);
          expect(updatedSticky.fontSize, 15.0);
          expect(
            tester.widget<TextField>(tfFinder).focusNode?.hasFocus,
            isTrue,
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
    },
  );

  group('P0-4: Mutual exclusion of floating toolbars with Lasso', () {
    testWidgets(
      '1 object & 0 strokes in Lasso shows ONE unified toolbar (0 ObjectMiniToolbar / ShapeFloatingToolbar); mixed or multi-object hides object toolbar and shows only LassoFloatingToolbar',
      (tester) async {
        final env = await _mountEditor(tester);
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const shape = ShapePageObject(
          id: 'lasso_shape_1',
          x: 180,
          y: 240,
          width: 140,
          height: 100,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
          strokeWidth: 2.5,
        );
        const textObj = TextPageObject(
          id: 'lasso_text_1',
          x: 360,
          y: 240,
          width: 140,
          height: 60,
          text: 'Note',
        );
        page
          ..addObject(shape)
          ..addObject(textObj);
        page.canvasController.document.addStroke(_makeTestStroke('lasso_st_1'));

        // First directly select the shape so selectedObjectId is non-null.
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.shape);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();
        await _tapWithDevice(
          tester,
          tester.getCenter(find.byKey(const ValueKey('obj_lasso_shape_1'))),
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.byType(ShapeFloatingToolbar), findsOneWidget);
        expect(find.byType(LassoFloatingToolbar), findsNothing);

        // Case A: Lasso selects 1 single Shape & 0 strokes -> ONLY 1 unified toolbar mounted!
        page.canvasController.setLassoSelection(
          objectIds: const <String>['lasso_shape_1'],
        );
        await tester.pumpAndSettle();

        expect(find.byType(ShapeFloatingToolbar), findsNothing);
        expect(find.byType(ObjectMiniToolbar), findsNothing);
        expect(find.byType(LassoFloatingToolbar), findsOneWidget);
        expect(find.byKey(const Key('lasso_floating_toolbar')), findsOneWidget);
        // Unified bar exposes BOTH shape editing controls AND essential Lasso actions!
        expect(
          find.byKey(const ValueKey('shape_bar_border_color_lasso_shape_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('shape_bar_fill_color_lasso_shape_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('shape_bar_border_style_lasso_shape_1')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('lasso_action_copy')), findsOneWidget);
        expect(find.byKey(const Key('lasso_action_cut')), findsOneWidget);
        expect(find.byKey(const Key('lasso_action_duplicate')), findsOneWidget);
        expect(
          find.byKey(const Key('lasso_save_to_elements_button')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('lasso_action_lock')), findsOneWidget);
        expect(find.byKey(const Key('lasso_action_delete')), findsOneWidget);

        // Edit border style directly from the unified Lasso bar!
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('shape_bar_border_style_lasso_shape_1')),
          ),
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('lasso_shape_1')! as ShapePageObject).lineStyle,
          StrokeLineType.dashed,
        );

        // Case B: Lasso selects stroke + object -> hides object controls & shows ONLY LassoFloatingToolbar!
        page.canvasController.setLassoSelection(
          strokeIds: const <String>['lasso_st_1'],
          objectIds: const <String>['lasso_shape_1'],
        );
        await tester.pumpAndSettle();

        expect(find.byType(ShapeFloatingToolbar), findsNothing);
        expect(find.byType(ObjectMiniToolbar), findsNothing);
        expect(find.byType(LassoFloatingToolbar), findsOneWidget);
        expect(
          find.byKey(const ValueKey('shape_bar_border_color_lasso_shape_1')),
          findsNothing,
        );
        expect(find.byKey(const Key('lasso_action_recolor')), findsOneWidget);

        // Case C: Lasso selects multiple objects (0 strokes) -> ONLY standard LassoFloatingToolbar!
        page.canvasController.setLassoSelection(
          objectIds: const <String>['lasso_shape_1', 'lasso_text_1'],
        );
        await tester.pumpAndSettle();

        expect(find.byType(ShapeFloatingToolbar), findsNothing);
        expect(find.byType(ObjectMiniToolbar), findsNothing);
        expect(find.byType(LassoFloatingToolbar), findsOneWidget);
        expect(
          find.byKey(const ValueKey('shape_bar_border_color_lasso_shape_1')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('P0-5: Full direct-editing style parity & z-order with Undo/Redo on placed shapes', () {
    testWidgets(
      'Edits border color, fill color, border width, dash style, and z-order on an already-placed shape with full InkCommandStack Undo/Redo',
      (tester) async {
        final env = await _mountEditor(tester);
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const backShape = ShapePageObject(
          id: 'placed_shape_a',
          x: 180,
          y: 260,
          width: 140,
          height: 110,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
          colorFollowsTheme: true,
          strokeWidth: 2.5,
          fillColorArgb: null,
          lineStyle: StrokeLineType.solid,
          zIndex: 0,
        );
        const frontShape = ShapePageObject(
          id: 'placed_shape_b',
          x: 240,
          y: 300,
          width: 120,
          height: 90,
          shapeKind: PresetShapeKind.circle,
          zIndex: 1,
        );
        page
          ..addObject(backShape)
          ..addObject(frontShape);

        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.shape);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        // Tap placed_shape_a (the corner outside frontShape) to select it.
        await _tapWithDevice(
          tester,
          _pageToGlobal(tester, canvasState, const Vec2(200, 280)),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('shape_floating_toolbar_placed_shape_a')),
          findsOneWidget,
        );

        // 1. Border color -> crimson red + Undo/Redo.
        final redArgb = EditorToolState.penPopoverFixedPalette[1];
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('shape_bar_border_color_placed_shape_a')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(Key('shape_bar_border_${redArgb.toRadixString(16)}')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject)
              .strokeColorArgb,
          redArgb,
        );
        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject)
              .colorFollowsTheme,
          isTrue,
        );
        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject)
              .strokeColorArgb,
          redArgb,
        );

        // 2. Fill color -> green + Undo/Redo.
        final greenArgb = EditorToolState.penPopoverFixedPalette[3];
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('shape_bar_fill_color_placed_shape_a')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(Key('shape_bar_fill_${greenArgb.toRadixString(16)}')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).fillColorArgb,
          greenArgb,
        );
        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).fillColorArgb,
          isNull,
        );
        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).fillColorArgb,
          greenArgb,
        );

        // 3. Border width -> + stepper + Undo/Redo.
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('shape_bar_border_width_placed_shape_a')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        await _tapWithDevice(
          tester,
          tester.getCenter(find.byKey(const Key('shape_bar_width_plus'))),
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pumpAndSettle();
        final thickerWidth =
            (page.objectById('placed_shape_a')! as ShapePageObject).strokeWidth;
        expect(thickerWidth, greaterThan(2.5));
        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).strokeWidth,
          closeTo(2.5, 1e-6),
        );
        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).strokeWidth,
          closeTo(thickerWidth, 1e-6),
        );

        // Close width popover.
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('shape_bar_border_width_placed_shape_a')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();

        // 4. Border dash style -> solid -> dashed -> dotted + Undo/Redo.
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('shape_bar_border_style_placed_shape_a')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).lineStyle,
          StrokeLineType.dashed,
        );
        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).lineStyle,
          StrokeLineType.solid,
        );
        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('placed_shape_a')! as ShapePageObject).lineStyle,
          StrokeLineType.dashed,
        );

        // 5. Z-order: Bring to front & Send to back with atomic Undo/Redo.
        expect(page.objects.last.id, 'placed_shape_b');
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('object_bring_front_btn_placed_shape_a')),
          ),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(page.objects.last.id, 'placed_shape_a');

        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(page.objects.last.id, 'placed_shape_b');

        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(page.objects.last.id, 'placed_shape_a');

        expect(
          PageObjectActions.sendToBackUndoable(page, 'placed_shape_a'),
          isTrue,
        );
        expect(page.objects.first.id, 'placed_shape_a');
        page.canvasController.undo();
        expect(page.objects.last.id, 'placed_shape_a');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
