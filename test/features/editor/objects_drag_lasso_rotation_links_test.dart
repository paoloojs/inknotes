// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/internal_link_color_picker.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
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
    () => Directory.systemTemp.createTemp('ink_pr3_fix_'),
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
  PointerDeviceKind kind = PointerDeviceKind.touch,
  int buttons = kPrimaryButton,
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
  PointerDeviceKind kind = PointerDeviceKind.touch,
  int buttons = 0,
  int steps = 4,
}) async {
  final gesture = await tester.createGesture(kind: kind, buttons: buttons);
  await gesture.down(startGlobal);
  await tester.pump();
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(delta / steps.toDouble());
    await tester.pump();
  }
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

Stroke _makeStroke(String id) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
  ),
  points: const <StrokePoint>[
    StrokePoint(x: 90, y: 120, pressure: 0.6, timestampMicros: 0),
    StrokePoint(x: 190, y: 140, pressure: 0.6, timestampMicros: 16000),
  ],
);

void main() {
  group('Bug #1 — Post-it & TextBox selected drag vs inline text editing', () {
    testWidgets(
      'Selected StickyNote and TextBox drag from body center without TextField focus; double-tap enters editing; top drag strip moves without resizing; corners still resize',
      (tester) async {
        final env = await _mountEditor(tester);
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const sticky = StickyNotePageObject(
          id: 'bug1_sticky',
          x: 120,
          y: 160,
          width: 165,
          height: 145,
          text: 'Nota rapida',
        );
        const textBox = TextPageObject(
          id: 'bug1_text',
          x: 340,
          y: 160,
          width: 200,
          height: 100,
          text: 'Scrivi testo qui',
        );
        page
          ..addObject(sticky)
          ..addObject(textBox);
        await tester.pumpAndSettle();

        // --- Part A: StickyNote ---
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.stickyNote);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        // 1. Tap StickyNote -> selected, NOT in text editing (0 TextFields, 0 TextMagnifier risk).
        final stickyFinder = find.byKey(const ValueKey('obj_bug1_sticky'));
        await _tapWithDevice(
          tester,
          tester.getCenter(stickyFinder),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('object_mini_toolbar_bug1_sticky')),
          findsOneWidget,
        );
        expect(find.byType(TextField), findsNothing);

        // 2. Drag from exact body center -> moves (x, y) smoothly without opening TextField.
        final stickyBeforeDrag = page.objectById('bug1_sticky')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(stickyFinder),
          const Offset(45, 35),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        final stickyAfterBodyDrag = page.objectById('bug1_sticky')!;
        expect(stickyAfterBodyDrag.x, greaterThan(stickyBeforeDrag.x + 20.0));
        expect(stickyAfterBodyDrag.y, greaterThan(stickyBeforeDrag.y + 15.0));
        expect(stickyAfterBodyDrag.width, closeTo(sticky.width, 0.5));
        expect(stickyAfterBodyDrag.height, closeTo(sticky.height, 0.5));
        expect(find.byType(TextField), findsNothing);

        // 3. Tap again while selected -> enters text editing and focuses TextField.
        await _tapWithDevice(
          tester,
          tester.getCenter(stickyFinder),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
          isTrue,
        );

        // 4. During text editing, dragging the generous top drag strip moves WITHOUT resizing.
        final stickyBeforeTopDrag = page.objectById('bug1_sticky')!;
        final topBarCenter = tester.getCenter(
          find.byKey(const ValueKey('drag_handle_bug1_sticky')),
        );
        await _dragWithDevice(
          tester,
          topBarCenter,
          const Offset(36, 28),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        final stickyAfterTopDrag = page.objectById('bug1_sticky')!;
        expect(stickyAfterTopDrag.x, greaterThan(stickyBeforeTopDrag.x + 15.0));
        expect(stickyAfterTopDrag.y, greaterThan(stickyBeforeTopDrag.y + 10.0));
        expect(
          stickyAfterTopDrag.width,
          closeTo(stickyBeforeTopDrag.width, 0.5),
        );
        expect(
          stickyAfterTopDrag.height,
          closeTo(stickyBeforeTopDrag.height, 0.5),
        );

        // 5. Corner resize handle still resizes cleanly during editing.
        final stickyBeforeResize = page.objectById('bug1_sticky')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('resize_handle_bug1_sticky')),
          ),
          const Offset(40, 30),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        final stickyAfterResize = page.objectById('bug1_sticky')!;
        expect(
          stickyAfterResize.width,
          greaterThan(stickyBeforeResize.width + 15.0),
        );
        expect(
          stickyAfterResize.height,
          greaterThan(stickyBeforeResize.height + 10.0),
        );

        // --- Part B: TextBox ---
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        final textFinder = find.byKey(const ValueKey('obj_bug1_text'));
        await _tapWithDevice(
          tester,
          tester.getCenter(textFinder),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);

        // Body center drag moves TextBox without focusing TextField.
        final textBeforeBodyDrag = page.objectById('bug1_text')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(textFinder),
          const Offset(-35, 40),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        final textAfterBodyDrag = page.objectById('bug1_text')!;
        expect(textAfterBodyDrag.x, lessThan(textBeforeBodyDrag.x - 15.0));
        expect(textAfterBodyDrag.y, greaterThan(textBeforeBodyDrag.y + 15.0));
        expect(find.byType(TextField), findsNothing);

        // Double-tap enters text editing immediately.
        final textCenter = tester.getCenter(textFinder);
        await _tapWithDevice(tester, textCenter, kind: PointerDeviceKind.touch);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
          isTrue,
        );

        // Top drag strip moves TextBox without resizing.
        final textBeforeTopDrag = page.objectById('bug1_text')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(find.byKey(const ValueKey('drag_handle_bug1_text'))),
          const Offset(30, 26),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        final textAfterTopDrag = page.objectById('bug1_text')!;
        expect(textAfterTopDrag.x, greaterThan(textBeforeTopDrag.x + 12.0));
        expect(textAfterTopDrag.y, greaterThan(textBeforeTopDrag.y + 10.0));
        expect(textAfterTopDrag.width, closeTo(textBeforeTopDrag.width, 0.5));
        expect(textAfterTopDrag.height, closeTo(textBeforeTopDrag.height, 0.5));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('Bug #2 — Symmetric OBB Lasso rotation on Post-it & TextBox', () {
    void rotateViaLassoHandle(
      EditorPageSession page, {
      required double deltaRadians,
      required int pointerId,
      void Function(PageObject liveObj, Transform2D liveTransform)? onLiveMove,
    }) {
      const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);
      final cc = page.canvasController;
      final sel = cc.advancedLassoSelection;
      final obb = sel.orientedBox;
      final pivot = obb?.center ?? sel.bounds.center;
      final handlePos = obb != null
          ? obb.handlePosition(LassoHandleKind.rotateStem)
          : AdvancedLassoEngine.handlePosition(
              sel.bounds,
              LassoHandleKind.rotateStem,
            );
      final dx = handlePos.x - pivot.x;
      final dy = handlePos.y - pivot.y;
      final targetPos = Vec2(
        pivot.x + dx * math.cos(deltaRadians) - dy * math.sin(deltaRadians),
        pivot.y + dx * math.sin(deltaRadians) + dy * math.cos(deltaRadians),
      );

      cc.startPointer(
        pointerId: pointerId,
        pagePos: handlePos,
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.stylus,
        toolState: lassoTool,
      );
      cc.updatePointer(
        pointerId: pointerId,
        pagePos: targetPos,
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 12000,
        kind: PointerDeviceKind.stylus,
      );
      if (onLiveMove != null && sel.objectIds.length == 1) {
        onLiveMove(
          page.objectById(sel.objectIds.single)!,
          cc.lassoLiveTransform,
        );
      }
      cc.endPointer(
        pointerId: pointerId,
        pagePos: targetPos,
        pressure: 0.0,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 24000,
      );
    }

    test('Single StickyNote & TextBox: live 1:1 rotation (zero double rotation), symmetric OBB on release, consecutive 2nd rotation without jumps, and atomic Undo/Redo', () {
      for (final obj in const <PageObject>[
        StickyNotePageObject(
          id: 'rot_sticky',
          x: 190,
          y: 260,
          width: 165,
          height: 145,
          text: 'Ruota me',
        ),
        TextPageObject(
          id: 'rot_text',
          x: 200,
          y: 300,
          width: 210,
          height: 84,
          text: 'Testo ruotato',
        ),
      ]) {
        final page = EditorPageSession(
          id: 'p_${obj.id}',
          initialObjects: <PageObject>[obj],
        );
        addTearDown(page.dispose);
        final cc = page.canvasController;
        final origCenter = obj.bounds.center;

        cc.setLassoSelection(objectIds: <String>[obj.id]);
        expect(cc.advancedLassoSelection.orientedBox, isNotNull);
        expect(
          cc.advancedLassoSelection.orientedBox!.rotationRadians,
          closeTo(0.0, 1e-9),
        );

        // 1st rotation: +30° -> live angle & liveTransform delta match 1:1.
        const firstDelta = 30.0 * math.pi / 180.0;
        rotateViaLassoHandle(
          page,
          deltaRadians: firstDelta,
          pointerId: 10,
          onLiveMove: (liveObj, liveTransform) {
            final liveDelta = math.atan2(liveTransform.b, liveTransform.a);
            expect(liveDelta, closeTo(firstDelta, 1e-5));
            expect(liveObj.rotationRadians, closeTo(firstDelta, 1e-5));
            expect(liveObj.bounds.center.x, closeTo(origCenter.x, 1e-5));
            expect(liveObj.bounds.center.y, closeTo(origCenter.y, 1e-5));
          },
        );

        // On release, OBB stays aligned to +30° and centered symmetrically (NOT 0° AABB).
        final afterFirst = page.objectById(obj.id)!;
        final obbAfterFirst = cc.advancedLassoSelection.orientedBox!;
        expect(afterFirst.rotationRadians, closeTo(firstDelta, 1e-5));
        expect(obbAfterFirst.rotationRadians, closeTo(firstDelta, 1e-5));
        expect(obbAfterFirst.center.x, closeTo(origCenter.x, 1e-5));
        expect(obbAfterFirst.center.y, closeTo(origCenter.y, 1e-5));
        expect(obbAfterFirst.unrotatedBounds.width, closeTo(obj.width, 1e-5));
        expect(obbAfterFirst.unrotatedBounds.height, closeTo(obj.height, 1e-5));

        // 2nd consecutive rotation from the rotated OBB handle: +22° -> total 52° (continuous, zero jump).
        const secondDelta = 22.0 * math.pi / 180.0;
        const expectedTotal = 52.0 * math.pi / 180.0;
        rotateViaLassoHandle(
          page,
          deltaRadians: secondDelta,
          pointerId: 11,
          onLiveMove: (liveObj, liveTransform) {
            final liveDelta = math.atan2(liveTransform.b, liveTransform.a);
            expect(liveDelta, closeTo(secondDelta, 1e-5));
            expect(liveObj.rotationRadians, closeTo(expectedTotal, 1e-5));
          },
        );

        final afterSecond = page.objectById(obj.id)!;
        final obbAfterSecond = cc.advancedLassoSelection.orientedBox!;
        expect(afterSecond.rotationRadians, closeTo(expectedTotal, 1e-5));
        expect(obbAfterSecond.rotationRadians, closeTo(expectedTotal, 1e-5));
        expect(afterSecond.bounds.center.x, closeTo(origCenter.x, 1e-5));
        expect(afterSecond.bounds.center.y, closeTo(origCenter.y, 1e-5));

        // Undo twice restores original position and 0° rotation; Redo twice restores 52°.
        cc.undo();
        expect(
          page.objectById(obj.id)!.rotationRadians,
          closeTo(firstDelta, 1e-5),
        );
        cc.undo();
        final undone = page.objectById(obj.id)!;
        expect(undone.rotationRadians, closeTo(0.0, 1e-6));
        expect(undone.x, closeTo(obj.x, 1e-5));
        expect(undone.y, closeTo(obj.y, 1e-5));

        cc.redo();
        cc.redo();
        expect(
          page.objectById(obj.id)!.rotationRadians,
          closeTo(expectedTotal, 1e-5),
        );
      }
    });

    test('Mixed Lasso selection (stroke + rotated PageObject) symmetrically contains all 4 rotated corners with zero drift', () {
      const rotatedNote = StickyNotePageObject(
        id: 'mix_rot_note',
        x: 240,
        y: 260,
        width: 160,
        height: 120,
        rotationRadians: 35.0 * math.pi / 180.0,
        text: 'Mixed',
      );
      final page = EditorPageSession(
        id: 'p_mixed_rot',
        initialObjects: const <PageObject>[rotatedNote],
        initialStrokes: <Stroke>[_makeStroke('mix_s1')],
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.setLassoSelection(
        strokeIds: const <String>['mix_s1'],
        objectIds: const <String>['mix_rot_note'],
      );
      expect(cc.advancedLassoSelection.orientedBox, isNotNull);
      expect(
        cc.advancedLassoSelection.orientedBox!.rotationRadians,
        closeTo(0.0, 1e-6),
      );

      // Rotate mixed selection by +45° around shared pivot.
      rotateViaLassoHandle(
        page,
        deltaRadians: 45.0 * math.pi / 180.0,
        pointerId: 20,
      );

      final afterObj = page.objectById('mix_rot_note')!;
      expect(afterObj.rotationRadians, closeTo(80.0 * math.pi / 180.0, 1e-5));
      expect(cc.advancedLassoSelection.orientedBox, isNotNull);
      expect(
        cc.advancedLassoSelection.orientedBox!.rotationRadians,
        closeTo(45.0 * math.pi / 180.0, 1e-5),
      );

      // Verify aggregated bounds symmetrically enclose all 4 rotated corners
      // and the rotated stroke with zero offset/drift.
      final bounds = cc.advancedLassoSelection.bounds;
      final corners = afterObj.rotatedCorners();
      for (final corner in corners) {
        expect(bounds.left, lessThanOrEqualTo(corner.x + 1e-6));
        expect(bounds.right, greaterThanOrEqualTo(corner.x - 1e-6));
        expect(bounds.top, lessThanOrEqualTo(corner.y + 1e-6));
        expect(bounds.bottom, greaterThanOrEqualTo(corner.y - 1e-6));
      }
      // Individual rotatedBounds center equals object center symmetrically.
      expect(
        afterObj.rotatedBounds.center.x,
        closeTo(afterObj.bounds.center.x, 1e-6),
      );
      expect(
        afterObj.rotatedBounds.center.y,
        closeTo(afterObj.bounds.center.y, 1e-6),
      );
    });
  });

  group('Bug #3 — Reliable dragging of InternalLinkPageObject', () {
    testWidgets(
      'Link tool drags existing links without navigating; Lasso drags link from center without navigating; Pen & Read-Only still follow link on tap',
      (tester) async {
        final env = await _mountEditor(tester);
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final notebook = canvasState.widget.notebookController;
        notebook.addBlankPage();
        notebook.selectPage(0);
        await tester.pumpAndSettle();

        final page1 = notebook.pages[0];
        final page2 = notebook.pages[1];
        final link = InternalLinkPageObject(
          id: 'link_drag_1',
          x: 180,
          y: 260,
          width: 170,
          height: 36,
          targetPageId: page2.id,
          targetPageIndex: 1,
          label: 'Vai a pagina 2',
        );
        page1.addObjectUndoable(link);
        await tester.pumpAndSettle();

        // 1. Activate Link tool -> Tooltip suppressed & dragging moves link without navigating!
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.internalLink);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        final linkFinder = find.byKey(const ValueKey('obj_link_drag_1'));
        expect(
          find.descendant(of: linkFinder, matching: find.byType(Tooltip)),
          findsNothing,
        );
        final beforeLinkToolDrag = page1.objectById('link_drag_1')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(linkFinder),
          const Offset(55, 42),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        final afterLinkToolDrag = page1.objectById('link_drag_1')!;
        expect(notebook.currentPageIndex, 0);
        expect(afterLinkToolDrag.x, greaterThan(beforeLinkToolDrag.x + 20.0));
        expect(afterLinkToolDrag.y, greaterThan(beforeLinkToolDrag.y + 15.0));

        // 2. Switch to Lasso, select link, and drag from its exact center -> moves without navigating!
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.lasso);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        page1.canvasController.setLassoSelection(
          objectIds: const <String>['link_drag_1'],
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: linkFinder, matching: find.byType(Tooltip)),
          findsNothing,
        );

        final beforeLassoDrag = page1.objectById('link_drag_1')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(linkFinder),
          const Offset(-45, 38),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        final afterLassoDrag = page1.objectById('link_drag_1')!;
        expect(notebook.currentPageIndex, 0);
        expect(afterLassoDrag.x, lessThan(beforeLassoDrag.x - 15.0));
        expect(afterLassoDrag.y, greaterThan(beforeLassoDrag.y + 12.0));

        // Also verify touch drag with Lasso when palm rejection is off.
        if (container.read(editorToolProvider).rejectTouchForDrawing) {
          container.read(editorToolProvider.notifier).togglePalmRejection();
        }
        canvasState.inputRouter.resetStylusPalmCooldown();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        final beforeLassoTouchDrag = page1.objectById('link_drag_1')!;
        await _dragWithDevice(
          tester,
          tester.getCenter(linkFinder),
          const Offset(36, -24),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        final afterLassoTouchDrag = page1.objectById('link_drag_1')!;
        expect(notebook.currentPageIndex, 0);
        expect(
          afterLassoTouchDrag.x,
          greaterThan(beforeLassoTouchDrag.x + 12.0),
        );
        expect(afterLassoTouchDrag.y, lessThan(beforeLassoTouchDrag.y - 8.0));

        // 3. Switch to Pen mode (unselected link) -> tap navigates normally to Page 2.
        page1.canvasController.clearLassoSelection();
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.ballpoint);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        await _tapWithDevice(
          tester,
          tester.getCenter(linkFinder),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(notebook.currentPageIndex, 1);

        // Return to Page 1 and verify Read-Only mode also navigates on tap.
        notebook.selectPage(0);
        container.read(editorToolProvider.notifier).toggleReadOnlyMode();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        await _tapWithDevice(
          tester,
          tester.getCenter(linkFinder),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(notebook.currentPageIndex, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group(
    'Bug #4 — Custom color wheel & explicit placement for Internal Links',
    () {
      test('InternalLinkPlacement clamps cleanly near page edges', () {
        final page = EditorPageSession(id: 'p_clamp');
        addTearDown(page.dispose);

        final interior = InternalLinkPlacement.computeRect(
          page: page,
          label: 'Sezione 3',
          hasSubtitle: false,
          anchorCenter: const Offset(280, 420),
        );
        expect(interior.center.dx, closeTo(280.0, 0.01));
        expect(interior.center.dy, closeTo(420.0, 0.01));

        final topLeftEdge = InternalLinkPlacement.computeRect(
          page: page,
          label: 'Edge Link',
          hasSubtitle: false,
          anchorCenter: const Offset(4, 4),
        );
        expect(topLeftEdge.left, greaterThanOrEqualTo(0.0));
        expect(topLeftEdge.top, greaterThanOrEqualTo(0.0));

        final bottomRightEdge = InternalLinkPlacement.computeRect(
          page: page,
          label: 'Edge Link',
          hasSubtitle: true,
          anchorCenter: Offset(page.width - 2, page.height - 2),
        );
        expect(bottomRightEdge.right, lessThanOrEqualTo(page.width));
        expect(bottomRightEdge.bottom, lessThanOrEqualTo(page.height));
      });

      testWidgets(
        'Link tool tap at (px, py) places link centered at (px, py); CustomColorPickerDialog works in creation dialog and mini-toolbar with Undo/Redo',
        (tester) async {
          final env = await _mountEditor(tester);
          final container = env.container;
          final canvasState = tester.state<PageCanvasViewState>(
            find.byType(PageCanvasView),
          );
          final notebook = canvasState.widget.notebookController;
          notebook.addBlankPage();
          notebook.selectPage(0);
          await tester.pumpAndSettle();

          final page1 = notebook.pages[0];

          // Activate Link tool and tap at explicit page coordinate (240, 310).
          container
              .read(editorToolProvider.notifier)
              .selectMode(EditorActiveMode.internalLink);
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).flushSave(),
          );
          await tester.pumpAndSettle();

          const targetTap = Vec2(240, 310);
          await _tapWithDevice(
            tester,
            _pageToGlobal(tester, canvasState, targetTap),
            kind: PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('create_internal_link_dialog')),
            findsOneWidget,
          );

          // Open custom HSV color wheel from creation dialog and apply #8B5CF6.
          await tester.tap(
            find.byKey(const Key('internal_link_custom_color_button')),
          );
          await tester.pumpAndSettle();
          final hexField = find.byKey(const Key('custom_color_hex_field'));
          expect(hexField, findsOneWidget);
          await tester.enterText(hexField, '8B5CF6');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('custom_color_apply_button')));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('internal_link_label_field')),
            'Teorema A',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('internal_link_confirm_button')),
          );
          await tester.pumpAndSettle();

          expect(
            page1.objects.whereType<InternalLinkPageObject>(),
            hasLength(1),
          );
          final created = page1.objects
              .whereType<InternalLinkPageObject>()
              .single;
          expect(created.colorArgb, 0xFF8B5CF6);
          expect(created.bounds.center.x, closeTo(targetTap.x, 4.0));
          expect(created.bounds.center.y, closeTo(targetTap.y, 4.0));

          // Open custom color wheel from selected link's mini-toolbar and apply #14B8A6.
          final miniWheel = find.byKey(
            ValueKey('object_link_custom_color_btn_${created.id}'),
          );
          expect(miniWheel, findsOneWidget);
          await _tapWithDevice(
            tester,
            tester.getCenter(miniWheel),
            kind: PointerDeviceKind.stylus,
          );
          await tester.pumpAndSettle();

          final miniHex = find.byKey(const Key('custom_color_hex_field'));
          expect(miniHex, findsOneWidget);
          await tester.enterText(miniHex, '14B8A6');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('custom_color_apply_button')));
          await tester.pumpAndSettle();

          expect(
            (page1.objectById(created.id)! as InternalLinkPageObject).colorArgb,
            0xFF14B8A6,
          );

          // Undo reverts to #8B5CF6; Redo restores #14B8A6.
          page1.canvasController.undo();
          await tester.pumpAndSettle();
          expect(
            (page1.objectById(created.id)! as InternalLinkPageObject).colorArgb,
            0xFF8B5CF6,
          );
          page1.canvasController.redo();
          await tester.pumpAndSettle();
          expect(
            (page1.objectById(created.id)! as InternalLinkPageObject).colorArgb,
            0xFF14B8A6,
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
    },
  );
}
