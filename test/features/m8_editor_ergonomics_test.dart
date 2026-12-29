// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/toolbar_action_buttons.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/l10n_helpers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/desktop_shortcut_platform.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

final class _SpyScreenWakeLockService extends ScreenWakeLockService {
  final List<bool> calls = <bool>[];
  bool isEnabled = false;

  @override
  Future<void> setEnabled(bool enabled) async {
    calls.add(enabled);
    isEnabled = enabled;
  }
}

void main() {
  group('M8: 3 Quick Pen Slots & Preferences Backwards Compatibility', () {
    test('independently updates 3 pen slots and persists them with lockZoom & keepScreenOn', () async {
      final tempDir = await Directory.systemTemp.createTemp('inknotes_m8_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final store = EditorPreferencesStore(directories: dirs);

      final container = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(editorToolProvider.notifier);
      await notifier.ensureLoaded();

      // Customize Slot 1 (index 0): Brush Pen, Emerald Green, 5.5pt, dashed.
      notifier.selectPenSlot(0);
      notifier.selectPenType(EditorActiveMode.brushPen);
      notifier.setColor(0xFF059669);
      notifier.setStrokeWidth(5.5);
      notifier.setPenLineType(StrokeLineType.dashed);
      notifier.setPressureSensitivity(0.90);

      // Customize Slot 2 (index 1): Pencil, Deep Violet, 3.0pt, dotted.
      notifier.selectPenSlot(1);
      notifier.selectPenType(EditorActiveMode.pencil);
      notifier.setColor(0xFF7C3AED);
      notifier.setStrokeWidth(3.0);
      notifier.setPenLineType(StrokeLineType.dotted);

      // Slot 3 (index 2) keeps its independent default (Fountain Pen, Red).
      notifier.selectPenSlot(2);
      var state = container.read(editorToolProvider);
      expect(state.activePenSlotIndex, 2);
      expect(state.activeMode, EditorActiveMode.fountainPen);
      expect(state.penColorArgb, 0xFFDC2626);
      expect(state.penColorFollowsTheme, isFalse);

      // Switch back to Slot 1 -> restores Brush Pen + Green + 5.5pt + dashed.
      notifier.selectPenSlot(0);
      state = container.read(editorToolProvider);
      expect(state.activePenSlotIndex, 0);
      expect(state.activeMode, EditorActiveMode.brushPen);
      expect(state.penColorArgb, 0xFF059669);
      expect(state.penWidth, closeTo(5.5, 1e-4));
      expect(state.penLineType, StrokeLineType.dashed);
      expect(state.pressureSensitivity, closeTo(0.90, 1e-4));

      // Toggle persisted M8 flags: Lock Zoom & Keep Screen On.
      notifier.setLockZoom(true);
      notifier.setKeepScreenOn(true);
      await notifier.flushSave();

      // Reload from disk into a fresh store instance.
      final reloaded = await store.load();
      expect(reloaded.activePenSlotIndex, 0);
      expect(reloaded.penSlots.length, 3);
      expect(reloaded.penSlots[0].penMode, EditorActiveMode.brushPen);
      expect(reloaded.penSlots[0].colorArgb, 0xFF059669);
      expect(reloaded.penSlots[0].width, closeTo(5.5, 1e-4));
      expect(reloaded.penSlots[0].lineType, StrokeLineType.dashed);
      expect(reloaded.penSlots[1].penMode, EditorActiveMode.pencil);
      expect(reloaded.penSlots[1].colorArgb, 0xFF7C3AED);
      expect(reloaded.penSlots[1].width, closeTo(3.0, 1e-4));
      expect(reloaded.penSlots[1].lineType, StrokeLineType.dotted);
      expect(reloaded.penSlots[2].colorArgb, 0xFFDC2626);
      expect(reloaded.lockZoom, isTrue);
      expect(reloaded.keepScreenOn, isTrue);
      // Session-only Read-Only defaults to false on fresh load.
      expect(reloaded.readOnlyMode, isFalse);
    });

    test('legacy preferences.json without M8 fields loads cleanly and migrates pen into slot 1', () {
      final legacyJson = <String, dynamic>{
        'version': 1,
        'activeMode': 'ballpoint',
        'lastPenMode': 'ballpoint',
        'penColorArgb': 0xFF059669,
        'penColorFollowsTheme': false,
        'penWidth': 4.2,
        'penLineType': 'dashed',
        'pressureSensitivity': 0.55,
      };

      final loaded = EditorPreferencesStore.fromJson(legacyJson);
      expect(loaded.penSlots.length, 3);
      expect(loaded.activePenSlotIndex, 0);
      expect(loaded.penSlots[0].penMode, EditorActiveMode.ballpoint);
      expect(loaded.penSlots[0].colorArgb, 0xFF059669);
      expect(loaded.penSlots[0].colorFollowsTheme, isFalse);
      expect(loaded.penSlots[0].width, closeTo(4.2, 1e-4));
      expect(loaded.penSlots[0].lineType, StrokeLineType.dashed);
      expect(loaded.lockZoom, isFalse);
      expect(loaded.keepScreenOn, isFalse);
      expect(loaded.readOnlyMode, isFalse);
    });

    testWidgets(
      'shortcuts 1/2/3 switch pen slots on canvas but are disabled inside EditableText',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_m8_keys_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(container.read(editorToolProvider).activePenSlotIndex, 0);

        // Press '2' -> switches to slot index 1 (Blue Ballpoint).
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.pump();
        expect(container.read(editorToolProvider).activePenSlotIndex, 1);
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.ballpoint,
        );

        // Press '3' -> switches to slot index 2 (Red Fountain Pen).
        await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
        await tester.pump();
        expect(container.read(editorToolProvider).activePenSlotIndex, 2);
        expect(container.read(editorToolProvider).penColorArgb, 0xFFDC2626);

        // Tap toolbar slot 1 directly -> switches back to index 0.
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_1')));
        await tester.pump();
        expect(container.read(editorToolProvider).activePenSlotIndex, 0);

        // Flush pending debounced preferences write before pumpAndSettle so
        // FakeAsync does not fire real file I/O inside its zone.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );

        // Open a dialog containing a focused TextField (EditableText):
        // pressing '2' and '3' MUST NOT switch pen slots.
        final textCtrl = TextEditingController();
        addTearDown(textCtrl.dispose);
        final editorCtx = tester.element(find.byType(EditorScreen));
        showDialog<void>(
          context: editorCtx,
          builder: (_) => AlertDialog(
            content: TextField(
              key: const Key('m8_guard_text_field'),
              controller: textCtrl,
              autofocus: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
        await tester.pump();

        expect(container.read(editorToolProvider).activePenSlotIndex, 0);

        Navigator.of(editorCtx).pop();
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Undo/Redo (Ctrl+Z, Ctrl+Y, Ctrl+Shift+Z) and 1/2/3 work after tapping toolbar buttons without canvas focus, but remain blocked in EditableText and Read-Only',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_m8_hwkeys_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final doc = canvasState
            .widget
            .notebookController
            .currentPage
            .canvasController
            .document;
        doc.addStroke(
          Stroke(
            id: 'undo-test-stroke',
            style: const StrokeStyle(
              toolType: InkToolType.fountainPen,
              colorArgb: 0xFF1A1D24,
              baseWidth: 3.0,
            ),
            points: const <StrokePoint>[
              StrokePoint(x: 50, y: 50),
              StrokePoint(x: 150, y: 80),
            ],
          ),
        );
        expect(doc.strokeCount, 1);

        // Tap a toolbar button (moves focus away from canvas) and unfocus so
        // primaryFocus falls back to the outer Navigator FocusScope (the exact
        // state where widget-local Focus/CallbackShortcuts stopped receiving keys).
        await tester.tap(find.byKey(const Key('toolbar_eraser_button')));
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());

        // 1/2/3 (including numpad) still work globally with no focused widget.
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.pump();
        expect(container.read(editorToolProvider).activePenSlotIndex, 1);

        await tester.sendKeyEvent(LogicalKeyboardKey.numpad3);
        await tester.pump();
        expect(container.read(editorToolProvider).activePenSlotIndex, 2);

        // Ctrl+Z undoes, Ctrl+Y redoes, Ctrl+Shift+Z redoes without canvas focus.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(doc.strokeCount, 0);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(doc.strokeCount, 1);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(doc.strokeCount, 0);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(doc.strokeCount, 1);

        // In Read-Only mode, Ctrl+Z and 1/2/3 are blocked.
        container.read(editorToolProvider.notifier).setReadOnlyMode(true);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.pump();
        expect(doc.strokeCount, 1);
        expect(container.read(editorToolProvider).activePenSlotIndex, 2);

        container.read(editorToolProvider.notifier).setReadOnlyMode(false);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );

        // Inside an EditableText (modal dialog), Ctrl+Z and 1/2/3 are blocked.
        final textCtrl = TextEditingController();
        addTearDown(textCtrl.dispose);
        final editorCtx = tester.element(find.byType(EditorScreen));
        showDialog<void>(
          context: editorCtx,
          builder: (_) => AlertDialog(
            content: TextField(
              key: const Key('m8_hw_guard_field'),
              controller: textCtrl,
              autofocus: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.pump();
        expect(doc.strokeCount, 1);
        expect(container.read(editorToolProvider).activePenSlotIndex, 2);

        Navigator.of(editorCtx).pop();
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('M8: Read-Only Mode & Lock Zoom', () {
    test('Read-Only Mode blocks drawing, erasing, lasso, and object spawn while allowing pan & zoom', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final viewport = ViewportController();
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1280, 800));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      // Pre-populate one stroke so we can verify eraser & lasso never mutate it.
      final page = notebook.currentPage;
      page.canvasController.document.addStroke(
        Stroke(
          id: 'existing-stroke',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 3.0,
          ),
          points: const <StrokePoint>[
            StrokePoint(x: 100, y: 100),
            StrokePoint(x: 240, y: 100),
          ],
        ),
      );

      var currentTool = const EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        readOnlyMode: true,
        scribbleToEraseEnabled: false,
        holdToShapeEnabled: false,
      );

      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => currentTool,
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => false,
        isCtrlPressed: () => false,
        isShiftPressed: () => false,
      );
      addTearDown(router.dispose);

      final slot = viewport.layout.slots.first;
      final pStart = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(100, 100),
      );
      final pEnd = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(220, 140),
      );

      // 1. Stylus drag in Read-Only mode pans the viewport instead of drawing.
      final panBeforeStylus = viewport.panOffset;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: pStart,
          pressure: 0.7,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: const Duration(milliseconds: 10),
        ),
      );
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: pEnd,
          pressure: 0.7,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: const Duration(milliseconds: 26),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: pEnd,
          timeStamp: const Duration(milliseconds: 42),
        ),
      );
      expect(page.canvasController.document.strokeCount, 1);
      expect(viewport.panOffset, isNot(equals(panBeforeStylus)));

      // 2. Eraser mode + Read-Only still does NOT erase strokes.
      currentTool = currentTool.copyWith(
        activeMode: EditorActiveMode.strokeEraser,
      );
      final startAfterPan = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(100, 100),
      );
      final endAfterPan = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(240, 100),
      );
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: startAfterPan,
          timeStamp: const Duration(milliseconds: 60),
        ),
      );
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 2,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: endAfterPan,
          timeStamp: const Duration(milliseconds: 76),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 2,
          kind: PointerDeviceKind.mouse,
          position: endAfterPan,
          timeStamp: const Duration(milliseconds: 92),
        ),
      );
      expect(page.canvasController.document.strokeCount, 1);

      // 3. Lasso mode + Read-Only does NOT select strokes.
      currentTool = currentTool.copyWith(activeMode: EditorActiveMode.lasso);
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 3,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: startAfterPan,
          timeStamp: const Duration(milliseconds: 110),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 3,
          kind: PointerDeviceKind.mouse,
          position: startAfterPan,
          timeStamp: const Duration(milliseconds: 120),
        ),
      );
      expect(page.canvasController.hasLassoSelection, isFalse);

      // 4. Touch pinch-to-zoom still zooms smoothly in Read-Only mode.
      final scaleBefore = viewport.scale;
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: Offset(400, 400),
          timeStamp: Duration(milliseconds: 150),
        ),
      );
      router.handlePointerDown(
        const PointerDownEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(500, 400),
          timeStamp: Duration(milliseconds: 155),
        ),
      );
      router.handlePointerMove(
        const PointerMoveEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(620, 400),
          timeStamp: Duration(milliseconds: 170),
        ),
      );
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: Offset(400, 400),
          timeStamp: Duration(milliseconds: 185),
        ),
      );
      router.handlePointerUp(
        const PointerUpEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(620, 400),
          timeStamp: Duration(milliseconds: 190),
        ),
      );
      expect(viewport.scale, greaterThan(scaleBefore));
    });

    test('Lock Zoom freezes scale on pinch, zoomBy, and Ctrl+wheel while preserving pan/scroll', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final viewport = ViewportController();
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1280, 800));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      // Zoom to ~1.4x first, then lock zoom.
      viewport.zoomBy(1.4 / viewport.scale);
      final lockedScale = viewport.scale;
      expect(lockedScale, closeTo(1.4, 0.02));
      viewport.setZoomLocked(true);

      // zoomBy, zoomAround, and resetZoomInPlace must keep scale frozen.
      viewport.zoomBy(1.5);
      expect(viewport.scale, closeTo(lockedScale, 1e-6));
      viewport.zoomAround(const Offset(500, 400), 0.5);
      expect(viewport.scale, closeTo(lockedScale, 1e-6));
      viewport.resetZoomInPlace();
      expect(viewport.scale, closeTo(lockedScale, 1e-6));

      // 2-finger pinchZoom keeps scale frozen while panning cleanly by center delta.
      final panBeforePinch = viewport.panOffset;
      viewport.pinchZoom(
        prevCenter: const Offset(400, 400),
        nextCenter: const Offset(460, 430),
        scaleDelta: 1.5,
      );
      expect(viewport.scale, closeTo(lockedScale, 1e-6));
      expect(viewport.panOffset.dx, closeTo(panBeforePinch.dx + 60.0, 0.5));
      expect(viewport.panOffset.dy, closeTo(panBeforePinch.dy + 30.0, 0.5));

      // Ctrl + mouse wheel behaves as pure scroll instead of changing zoom.
      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => const EditorToolState(lockZoom: true),
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => false,
        isCtrlPressed: () => true,
        isShiftPressed: () => false,
      );
      addTearDown(router.dispose);

      final panBeforeWheel = viewport.panOffset;
      router.handlePointerSignal(
        const PointerScrollEvent(
          position: Offset(640, 400),
          scrollDelta: Offset(0, 120),
        ),
      );
      expect(viewport.scale, closeTo(lockedScale, 1e-6));
      expect(viewport.panOffset.dy, lessThan(panBeforeWheel.dy));
    });
  });

  group('M8: Keep Screen On & Discreet Save Indicator', () {
    testWidgets(
      'Keep Screen On toggles ScreenWakeLockService and always releases on dispose',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_m8_wake_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final spy = _SpyScreenWakeLockService();
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(spy),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(spy.isEnabled, isFalse);

        // Toggle Keep Screen On via the Document Overflow menu.
        Future<void> toggleKeepScreenOn() async {
          await tester.tap(
            find.byKey(const Key('toolbar_overflow_menu_button')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('overflow_menu_keep_screen_on')),
          );
          await tester.pumpAndSettle();
        }

        // Toggle ON via overflow menu item.
        await toggleKeepScreenOn();
        expect(container.read(editorToolProvider).keepScreenOn, isTrue);
        expect(spy.isEnabled, isTrue);

        // Toggle OFF via overflow menu item.
        await toggleKeepScreenOn();
        expect(container.read(editorToolProvider).keepScreenOn, isFalse);
        expect(spy.isEnabled, isFalse);

        // Toggle ON again, let debounced preferences settle, then unmount
        // EditorScreen -> must release wake lock on dispose!
        await toggleKeepScreenOn();
        expect(spy.isEnabled, isTrue);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const SizedBox.shrink(),
          ),
        );
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(spy.isEnabled, isFalse);
        expect(spy.calls.last, isFalse);
      },
    );

    test('NotebookEditorController saveStatus reflects debounce saving -> saved with zero canvas notifications', () async {
      final tempDir = await Directory.systemTemp.createTemp('inknotes_m8_sv_');
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      final dirs = AppDirectories(overrideRootDir: tempDir);
      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      addTearDown(() async {
        await db.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final nb = await repo.createNotebook(title: 'Save Status Test');
      final controller = NotebookEditorController(
        notebookId: nb.id,
        repository: repo,
        autosaveDebounce: const Duration(milliseconds: 80),
      );
      addTearDown(controller.dispose);

      await controller.loadPersistedNotebook();
      expect(controller.saveStatus.value, NotebookSaveStatus.idle);

      var notebookNotifies = 0;
      controller.addListener(() => notebookNotifies++);

      // Trigger an ink edit -> saveStatus flips immediately to `saving`
      // without notifying NotebookEditorController listeners (zero canvas rebuild).
      controller.currentPage.canvasController.document.addStroke(
        Stroke(
          id: 's1',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.6,
          ),
          points: const <StrokePoint>[
            StrokePoint(x: 10, y: 10),
            StrokePoint(x: 50, y: 30),
          ],
        ),
      );
      controller.currentPage.canvasController.committedLayerVersion.value++;

      expect(controller.saveStatus.value, NotebookSaveStatus.saving);
      expect(notebookNotifies, 0);

      await controller.flushPendingSaves();
      expect(controller.saveStatus.value, NotebookSaveStatus.saved);
      expect(notebookNotifies, 0);
    });

    testWidgets('ToolbarSaveStatusBadge renders Saving and Saved labels', (
      tester,
    ) async {
      final notifier = ValueNotifier<NotebookSaveStatus>(
        NotebookSaveStatus.idle,
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: ToolbarSaveStatusBadge(saveStatus: notifier, isDark: false),
          ),
        ),
      );
      final l10n = AppLocalizations.of(
        tester.element(find.byType(ToolbarSaveStatusBadge)),
      )!;
      expect(find.text(l10n.saveStatusSaving), findsNothing);
      expect(find.text(l10n.saveStatusSaved), findsNothing);

      notifier.value = NotebookSaveStatus.saving;
      await tester.pump();
      expect(find.text(l10n.saveStatusSaving), findsOneWidget);

      notifier.value = NotebookSaveStatus.saved;
      await tester.pump();
      expect(find.text(l10n.saveStatusSaved), findsOneWidget);
    });

    testWidgets(
      'saveStatus transitions (idle -> saving -> saved) never shift toolbar button positions',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_m8_reflow_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final saveStatus = canvasState.widget.notebookController.saveStatus;

        final penSlot1 = find.byKey(const Key('toolbar_pen_slot_1'));
        final eraserBtn = find.byKey(const Key('toolbar_eraser_button'));
        final lassoBtn = find.byKey(const Key('toolbar_lasso_button'));
        final saveBadge = find.byKey(const Key('editor_save_status_indicator'));

        final posPenIdle = tester.getTopLeft(penSlot1);
        final posEraserIdle = tester.getTopLeft(eraserBtn);
        final posLassoIdle = tester.getTopLeft(lassoBtn);
        final sizeBadgeIdle = tester.getSize(saveBadge);

        // Transition idle -> saving.
        saveStatus.value = NotebookSaveStatus.saving;
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.getTopLeft(penSlot1), equals(posPenIdle));
        expect(tester.getTopLeft(eraserBtn), equals(posEraserIdle));
        expect(tester.getTopLeft(lassoBtn), equals(posLassoIdle));
        expect(tester.getSize(saveBadge), equals(sizeBadgeIdle));

        // Transition saving -> saved.
        saveStatus.value = NotebookSaveStatus.saved;
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.getTopLeft(penSlot1), equals(posPenIdle));
        expect(tester.getTopLeft(eraserBtn), equals(posEraserIdle));
        expect(tester.getTopLeft(lassoBtn), equals(posLassoIdle));
        expect(tester.getSize(saveBadge), equals(sizeBadgeIdle));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('M8: 4-Edge Directional "Back to Page" Pill & 280ms Animation', () {
    test('computeOffscreenDirection detects >40px overflow on all 4 edges and animateToPageIndex eases in 280ms', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final viewport = ViewportController(currentPageIndexProvider: () => 0);
      addTearDown(viewport.dispose);

      viewport.updateViewportSize(const Size(1000, 800));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      // Centered page is within viewport -> null.
      expect(viewport.offscreenDirection.value, isNull);
      expect(viewport.computeOffscreenDirection(0), isNull);

      // Lock zoom to confirm re-centering preserves scale cleanly.
      final initialScale = viewport.scale;
      viewport.setZoomLocked(true);

      // 1. Push page >40px ABOVE viewport (pageBottom < -40) -> up arrow.
      viewport.panBy(const Offset(0, -1500));
      expect(viewport.offscreenDirection.value, OffscreenDirection.up);

      // 2. Push page >40px BELOW viewport (pageTop > H + 40) -> down arrow.
      viewport.panBy(const Offset(0, 3000));
      expect(viewport.offscreenDirection.value, OffscreenDirection.down);

      // 3. Re-center vertically, then push >40px LEFT (pageRight < -40) -> left arrow.
      viewport.scrollToPageIndex(0);
      expect(viewport.offscreenDirection.value, isNull);
      viewport.panBy(const Offset(-1600, 0));
      expect(viewport.offscreenDirection.value, OffscreenDirection.left);

      // 4. Push >40px RIGHT (pageLeft > W + 40) -> right arrow.
      viewport.panBy(const Offset(3200, 0));
      expect(viewport.offscreenDirection.value, OffscreenDirection.right);

      // Animate back to page over 280ms with Curves.easeOutCubic.
      final startOffset = viewport.panOffset;
      expect(viewport.animateToPageIndex(0), isTrue);
      expect(viewport.isAnimatingToPage, isTrue);

      // Midpoint at 140ms: easeOutCubic(0.5) = 0.875 (> 0.5 linear!).
      expect(
        viewport.stepRecenterAt(const Duration(milliseconds: 140)),
        isTrue,
      );
      final midOffset = viewport.panOffset;
      expect(viewport.scale, closeTo(initialScale, 1e-6));

      // Completion at 280ms: settled at exact target & pill hidden.
      expect(
        viewport.stepRecenterAt(const Duration(milliseconds: 280)),
        isFalse,
      );
      expect(viewport.isAnimatingToPage, isFalse);
      expect(viewport.offscreenDirection.value, isNull);

      final totalDx = (viewport.panOffset.dx - startOffset.dx).abs();
      final midDx = (midOffset.dx - startOffset.dx).abs();
      expect(
        midDx / totalDx,
        closeTo(Curves.easeOutCubic.transform(0.5), 0.02),
      );
    });

    testWidgets(
      'shows 4-edge directional Back to Page pill in EditorScreen and animates smoothly on tap',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_m8_pill_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final viewport = canvasState.viewportController;

        // Initially centered -> pill is hidden.
        expect(find.byKey(const Key('back_to_page_pill')), findsNothing);

        // Pan page above viewport -> UP arrow.
        viewport.panBy(const Offset(0, -1800));
        await tester.pump();
        expect(find.byKey(const Key('back_to_page_pill')), findsOneWidget);
        expect(find.byKey(const Key('back_to_page_arrow_up')), findsOneWidget);

        // Pan page below viewport -> DOWN arrow.
        viewport.panBy(const Offset(0, 3600));
        await tester.pump();
        expect(
          find.byKey(const Key('back_to_page_arrow_down')),
          findsOneWidget,
        );

        // Reset, then pan page left -> LEFT arrow.
        viewport.scrollToPageIndex(0);
        await tester.pump();
        expect(find.byKey(const Key('back_to_page_pill')), findsNothing);
        viewport.panBy(const Offset(-2000, 0));
        await tester.pump();
        expect(
          find.byKey(const Key('back_to_page_arrow_left')),
          findsOneWidget,
        );

        // Pan page right -> RIGHT arrow.
        viewport.panBy(const Offset(4000, 0));
        await tester.pump();
        expect(
          find.byKey(const Key('back_to_page_arrow_right')),
          findsOneWidget,
        );

        // Tap the pill -> 280ms smooth re-center brings page back and hides pill.
        await tester.tap(find.byKey(const Key('back_to_page_pill')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(viewport.isAnimatingToPage, isTrue);

        await tester.pump(const Duration(milliseconds: 200));
        expect(viewport.isAnimatingToPage, isFalse);
        expect(find.byKey(const Key('back_to_page_pill')), findsNothing);

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
      },
    );
  });

  group('Toolbar Accessibility Semantics', () {
    testWidgets(
      'EditorToolbar controls expose button, selected, enabled flags and localized labels',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final tempDir = await tester.runAsync(
            () =>
                Directory.systemTemp.createTemp('inknotes_toolbar_semantics_'),
          );
          addTearDown(() async {
            await tester.runAsync(() async {
              if (tempDir != null && await tempDir.exists()) {
                try {
                  await tempDir.delete(recursive: true);
                } on FileSystemException {
                  await Future<void>.delayed(const Duration(milliseconds: 80));
                  if (await tempDir.exists()) {
                    try {
                      await tempDir.delete(recursive: true);
                    } on FileSystemException {
                      // Best-effort cleanup on Windows test runner.
                    }
                  }
                }
              }
            });
          });

          final container = ProviderContainer(
            overrides: [
              appDirectoriesProvider.overrideWithValue(
                AppDirectories(overrideRootDir: tempDir),
              ),
              screenWakeLockServiceProvider.overrideWithValue(
                const NoopScreenWakeLockService(),
              ),
            ],
          );
          addTearDown(container.dispose);

          await tester.binding.setSurfaceSize(const Size(1440, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const InkNotesApp(home: EditorScreen()),
            ),
          );
          await tester.pumpAndSettle();

          final ctx = tester.element(find.byType(EditorScreen));
          final l10n = AppLocalizations.of(ctx)!;
          final platform = Theme.of(ctx).platform;
          final initialState = container.read(editorToolProvider);

          // Pen slot 1 starts active (selected: true); slot 2 starts unselected.
          final pen1Label =
              '${l10n.penSlotTitle(1)} — ${localizedPenLabel(l10n, initialState.penSlots[0].penMode)}';
          final pen2Label =
              '${l10n.penSlotTitle(2)} — ${localizedPenLabel(l10n, initialState.penSlots[1].penMode)}';
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_pen_slot_1'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: pen1Label,
              tooltip: pen1Label,
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_pen_slot_2'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: pen2Label,
              tooltip: pen2Label,
            ),
          );

          // Undo / Redo start disabled with localized labels and button flag.
          final undoLabel = formatPlatformTooltip(l10n.toolbarUndo, platform);
          final redoLabel = formatPlatformTooltip(l10n.toolbarRedo, platform);
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_undo_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: false,
              hasTapAction: false,
              label: undoLabel,
              tooltip: undoLabel,
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_redo_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: false,
              hasTapAction: false,
              label: redoLabel,
              tooltip: redoLabel,
            ),
          );

          // Core drawing/utility dropdown buttons expose button flag + localized labels.
          expect(
            tester.getSemantics(
              find.byKey(const Key('toolbar_highlighter_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarHighlighter,
              tooltip: formatPlatformTooltip(
                l10n.toolbarHighlighterTooltip,
                platform,
              ),
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_eraser_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarEraser,
              tooltip: formatPlatformTooltip(
                l10n.toolbarEraserTooltip(
                  localizedEraserModeLabel(l10n, initialState.eraserMode),
                ),
                platform,
              ),
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_lasso_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarLasso,
              tooltip: formatPlatformTooltip(
                l10n.toolbarLassoTooltip(
                  localizedLassoModeLabel(l10n, initialState.lassoMode),
                ),
                platform,
              ),
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_shape_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarShapes,
              tooltip: formatPlatformTooltip(
                l10n.toolbarShapesTooltip(
                  localizedShapeKindLabel(l10n, initialState.selectedShapeKind),
                ),
                platform,
              ),
            ),
          );
          expect(
            tester.getSemantics(
              find.byKey(const Key('toolbar_study_hub_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarGeometryTools,
              tooltip: l10n.toolbarStudyHubTooltip(l10n.toolbarGeometryTools),
            ),
          );

          // Left & right zone actions expose button flag, selected state, and localized labels.
          final sidebarLabel = formatPlatformTooltip(
            l10n.toolbarPageThumbnails,
            platform,
          );
          final searchLabel = formatPlatformTooltip(
            l10n.toolbarSearchTooltip,
            platform,
          );
          expect(
            tester.getSemantics(
              find.byKey(const Key('toolbar_sidebar_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: sidebarLabel,
              tooltip: sidebarLabel,
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_search_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: searchLabel,
              tooltip: searchLabel,
            ),
          );
          expect(
            tester.getSemantics(
              find.byKey(const Key('toolbar_palm_reject_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarPalmRejectOnLabel,
              tooltip: l10n.toolbarPalmRejectOnTooltip,
            ),
          );
          expect(
            tester.getSemantics(
              find.byKey(const Key('toolbar_overflow_menu_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarOverflowMenuTooltip,
              tooltip: l10n.toolbarOverflowMenuTooltip,
            ),
          );

          // Selecting Eraser flips semantic selected state from Pen 1 -> Eraser.
          await tester.tap(find.byKey(const Key('toolbar_eraser_button')));
          await tester.pump();
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_pen_slot_1'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: false,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: pen1Label,
              tooltip: pen1Label,
            ),
          );
          expect(
            tester.getSemantics(find.byKey(const Key('toolbar_eraser_button'))),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarEraser,
              tooltip: formatPlatformTooltip(
                l10n.toolbarEraserTooltip(
                  localizedEraserModeLabel(l10n, initialState.eraserMode),
                ),
                platform,
              ),
            ),
          );

          // Enabling Read-Only via overflow menu surfaces the 1-tap Read-Only badge with selected state.
          await tester.tap(
            find.byKey(const Key('toolbar_overflow_menu_button')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('overflow_menu_read_only')));
          await tester.pumpAndSettle();
          expect(
            tester.getSemantics(
              find.byKey(const Key('toolbar_read_only_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasSelectedState: true,
              isSelected: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: l10n.toolbarReadOnlyLabel,
              tooltip: l10n.toolbarReadOnlyOnTooltip,
            ),
          );

          // Enter Zen Mode via F11 -> Exit Zen button exposes button + localized label.
          await tester.sendKeyEvent(LogicalKeyboardKey.f11);
          await tester.pump();
          final exitZenLabel = formatPlatformTooltip(
            l10n.editorExitZenTooltip,
            platform,
          );
          expect(
            tester.getSemantics(
              find.byKey(const Key('editor_exit_zen_button')),
            ),
            matchesSemantics(
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              label: exitZenLabel,
              tooltip: exitZenLabel,
            ),
          );

          await tester.pumpWidget(const SizedBox.shrink());
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });

  group('Android Tablet Stylus: TextPageObject Selection, MiniToolbar & Handles', () {
    Future<void> stylusTapAt(
      WidgetTester tester,
      Offset position, {
      int buttons = kStylusContact,
      Offset jitter = Offset.zero,
    }) async {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.stylus,
        buttons: buttons,
      );
      await gesture.down(position);
      await tester.pump();
      if (jitter != Offset.zero) {
        await gesture.moveBy(jitter);
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets(
      'tapping an existing TextPageObject with stylus while Text tool is active selects & focuses it without spawning a duplicate',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_stylus_txt_sel_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const existing = TextPageObject(
          id: 'stylus-text-1',
          x: 160,
          y: 220,
          width: 220,
          height: 76,
          text: 'Existing note',
        );
        page.addObject(existing);
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        expect(page.objects.whereType<TextPageObject>().length, 1);
        expect(find.byType(TextField), findsNothing);

        // Tap #1 selects the existing TextPageObject (draggable, no duplicate);
        // Tap #2 while selected enters inline text editing and focuses TextField.
        final existingCenter = tester.getCenter(
          find.byKey(const ValueKey('obj_stylus-text-1')),
        );
        await stylusTapAt(
          tester,
          existingCenter,
          buttons: 0,
          jitter: const Offset(3, 2),
        );
        expect(page.objects.whereType<TextPageObject>().length, 1);
        expect(find.byType(TextField), findsNothing);
        await stylusTapAt(
          tester,
          existingCenter,
          buttons: 0,
          jitter: const Offset(3, 2),
        );

        expect(page.objects.whereType<TextPageObject>().length, 1);
        expect(find.byType(TextField), findsOneWidget);
        final tf = tester.widget<TextField>(find.byType(TextField));
        expect(tf.focusNode?.hasFocus, isTrue);
        expect(tf.stylusHandwritingEnabled, isFalse);
        expect(
          tf.groupId,
          equals(PageObjectsLayer.tapRegionGroupIdFor(existing.id)),
        );

        // Tapping again inside the already-selected TextPageObject with stylus
        // still keeps exactly 1 TextPageObject and preserves focus.
        await stylusTapAt(
          tester,
          existingCenter + const Offset(12, 8),
          buttons: kStylusContact,
        );
        expect(page.objects.whereType<TextPageObject>().length, 1);
        expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
          isTrue,
        );

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'tapping +, -, B, I on ObjectMiniToolbar with stylus while TextField is focused updates formatting and preserves text & focus',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_stylus_toolbar_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(EditorScreen)),
        )!;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const textBox = TextPageObject(
          id: 'stylus-text-fmt',
          x: 160,
          y: 260,
          width: 240,
          height: 84,
          text: '',
          fontSize: 16,
        );
        page.addObject(textBox);
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        // Select via stylus tap, then tap again to enter inline editing and type.
        final fmtCenter = tester.getCenter(
          find.byKey(const ValueKey('obj_stylus-text-fmt')),
        );
        await stylusTapAt(tester, fmtCenter);
        await stylusTapAt(tester, fmtCenter);
        final tfFinder = find.byType(TextField);
        expect(tfFinder, findsOneWidget);
        await tester.enterText(tfFinder, 'Maxwell Equations');
        await tester.pump();
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        // Open Font Size sub-pill & tap '+' with stylus (buttons: 0) -> fontSize 16 -> 18, keeps focus.
        await stylusTapAt(
          tester,
          tester.getCenter(
            find.byKey(ValueKey('text_bar_font_size_btn_${textBox.id}')),
          ),
          buttons: 0,
        );
        await stylusTapAt(
          tester,
          tester.getCenter(find.byTooltip(l10n.objectFontIncrease)),
          buttons: 0,
        );
        var updated = page.objectById(textBox.id)! as TextPageObject;
        expect(updated.fontSize, 18.0);
        expect(updated.text, 'Maxwell Equations');
        expect(find.text('18'), findsWidgets);
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        // Open Format (BI) sub-pill & tap 'B' (Bold) with stylus -> isBold true, preserves text & focus.
        await stylusTapAt(
          tester,
          tester.getCenter(
            find.byKey(ValueKey('text_bar_format_btn_${textBox.id}')),
          ),
          buttons: 0,
        );
        await stylusTapAt(
          tester,
          tester.getCenter(find.byTooltip(l10n.objectBold)),
          buttons: kStylusContact,
          jitter: const Offset(2, -2),
        );
        updated = page.objectById(textBox.id)! as TextPageObject;
        expect(updated.isBold, isTrue);
        expect(updated.text, 'Maxwell Equations');
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        // Tap 'I' (Italic) with stylus -> isItalic true, preserves text & focus.
        await stylusTapAt(
          tester,
          tester.getCenter(find.byTooltip(l10n.objectItalic)),
          buttons: 0,
        );
        updated = page.objectById(textBox.id)! as TextPageObject;
        expect(updated.isItalic, isTrue);
        expect(updated.text, 'Maxwell Equations');
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        // Re-open Font Size sub-pill & tap '-' with stylus -> fontSize 18 -> 16, still 1 object & focused.
        await stylusTapAt(
          tester,
          tester.getCenter(
            find.byKey(ValueKey('text_bar_font_size_btn_${textBox.id}')),
          ),
          buttons: 0,
        );
        await stylusTapAt(
          tester,
          tester.getCenter(find.byTooltip(l10n.objectFontDecrease)),
          buttons: kStylusContact,
        );
        updated = page.objectById(textBox.id)! as TextPageObject;
        expect(updated.fontSize, 16.0);
        expect(updated.text, 'Maxwell Equations');
        expect(page.objects.whereType<TextPageObject>().length, 1);
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'dragging TextPageObject resize handle with stylus while editing resizes cleanly, preserves text & focus, and spawns no duplicate',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_stylus_resize_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const textBox = TextPageObject(
          id: 'stylus-text-resize',
          x: 140,
          y: 220,
          width: 200,
          height: 76,
          text: 'Keep this text',
        );
        page.addObject(textBox);
        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        // Select via stylus tap, then tap again so TextField is actively editing.
        final resizeBoxCenter = tester.getCenter(
          find.byKey(const ValueKey('obj_stylus-text-resize')),
        );
        await stylusTapAt(tester, resizeBoxCenter);
        await stylusTapAt(tester, resizeBoxCenter);
        final tfFinder = find.byType(TextField);
        expect(tfFinder, findsOneWidget);
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        final resizeHandleFinder = find.byKey(
          const ValueKey('resize_handle_stylus-text-resize'),
        );
        expect(resizeHandleFinder, findsOneWidget);

        // Drag the resize handle by 24x20 screen px with stylus (note: < 36px
        // Flutter kPanSlop for stylus, which previously failed to start!).
        final handleCenter = tester.getCenter(resizeHandleFinder);
        final resizeGesture = await tester.createGesture(
          kind: PointerDeviceKind.stylus,
          buttons: 0,
        );
        await resizeGesture.down(handleCenter);
        await tester.pump();
        await resizeGesture.moveBy(const Offset(12, 10));
        await tester.pump();
        await resizeGesture.moveBy(const Offset(12, 10));
        await tester.pump();
        await resizeGesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final resized = page.objectById(textBox.id)! as TextPageObject;
        expect(resized.width, greaterThan(textBox.width + 15.0));
        expect(resized.height, greaterThan(textBox.height + 12.0));
        expect(resized.text, 'Keep this text');
        expect(page.objects.whereType<TextPageObject>().length, 1);
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
