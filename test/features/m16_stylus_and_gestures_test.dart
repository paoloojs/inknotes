import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/stylus_gesture_policy.dart';
import 'package:ink_notes/features/editor/presentation/widgets/stylus_latch_badge.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

final class _RouterHarness {
  _RouterHarness({
    EditorToolState initialToolState = const EditorToolState(
      activeMode: EditorActiveMode.fountainPen,
      eraserMode: EraserMode.wholeStroke,
      eraserRadius: 24.0,
      lassoMode: LassoMode.rectangular,
      holdToShapeEnabled: false,
      scribbleToEraseEnabled: false,
    ),
    int extraPages = 2,
    VoidCallback? onMultiFingerUndo,
    VoidCallback? onMultiFingerRedo,
  }) : toolState = initialToolState {
    notebook = NotebookEditorController();
    for (var i = 0; i < extraPages; i++) {
      notebook.addBlankPage();
    }
    notebook.selectPage(0);

    viewport = ViewportController(
      currentPageIndexProvider: () => notebook.currentPageIndex,
      onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
    );
    viewport.updateViewportSize(const Size(1280, 900));
    viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
    viewport.fitPageToViewport(0);

    router = InputRouter(
      viewport: viewport,
      notebook: notebook,
      readToolState: () => toolState,
      readSelectedObjectId: () => null,
      onUnfocusText: () {},
      isSpacePressed: () => false,
      isCtrlPressed: () => false,
      isShiftPressed: () => false,
      nowMicros: () => clockMicros,
      onMultiFingerUndo: onMultiFingerUndo,
      onMultiFingerRedo: onMultiFingerRedo,
    );
  }

  late final NotebookEditorController notebook;
  late final ViewportController viewport;
  late final InputRouter router;
  EditorToolState toolState;
  int clockMicros = 1000000;
  int _nextPointerId = 1;

  int allocatePointerId() => _nextPointerId++;

  Offset pageLocalToViewport(Offset pageOffset, {int pageIndex = 0}) {
    final slot = viewport.layout.slots[pageIndex];
    return viewport.stripToViewport(slot.rect.topLeft + pageOffset);
  }

  void sendStylusStroke({
    required Offset startViewport,
    required Offset endViewport,
    int buttons = 0,
    int steps = 6,
    int stepMicros = 10000,
    void Function()? onMidStroke,
  }) {
    final pointerId = allocatePointerId();
    router.handlePointerDown(
      PointerDownEvent(
        pointer: pointerId,
        kind: PointerDeviceKind.stylus,
        buttons: buttons,
        position: startViewport,
        pressure: 0.65,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    for (var i = 1; i <= steps; i++) {
      clockMicros += stepMicros;
      final t = i / steps;
      final pos = Offset.lerp(startViewport, endViewport, t)!;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: pointerId,
          kind: PointerDeviceKind.stylus,
          buttons: buttons,
          position: pos,
          pressure: 0.65,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      if (i == steps ~/ 2) {
        onMidStroke?.call();
      }
    }
    clockMicros += stepMicros;
    router.handlePointerUp(
      PointerUpEvent(
        pointer: pointerId,
        kind: PointerDeviceKind.stylus,
        buttons: 0,
        position: endViewport,
        pressure: 0.65,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  void sendTouchDrag({
    required Offset startViewport,
    required Offset endViewport,
    int steps = 5,
    int stepMicros = 16000,
  }) {
    final pointerId = allocatePointerId();
    router.handlePointerDown(
      PointerDownEvent(
        pointer: pointerId,
        kind: PointerDeviceKind.touch,
        position: startViewport,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    for (var i = 1; i <= steps; i++) {
      clockMicros += stepMicros;
      final pos = Offset.lerp(startViewport, endViewport, i / steps)!;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: pointerId,
          kind: PointerDeviceKind.touch,
          position: pos,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
    }
    clockMicros += stepMicros;
    router.handlePointerUp(
      PointerUpEvent(
        pointer: pointerId,
        kind: PointerDeviceKind.touch,
        position: endViewport,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  void sendMultiFingerTap({
    required int fingerCount,
    int holdDurationMicros = 90000,
    Offset drift = const Offset(1.0, 1.0),
  }) {
    final pointerIds = <int>[
      for (var i = 0; i < fingerCount; i++) allocatePointerId(),
    ];
    final startPositions = <Offset>[
      for (var i = 0; i < fingerCount; i++) Offset(460.0 + i * 70.0, 420.0),
    ];

    for (var i = 0; i < fingerCount; i++) {
      if (i > 0) clockMicros += 10000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: pointerIds[i],
          kind: PointerDeviceKind.touch,
          position: startPositions[i],
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
    }

    clockMicros += holdDurationMicros;

    for (var i = 0; i < fingerCount; i++) {
      if (i > 0) clockMicros += 10000;
      router.handlePointerUp(
        PointerUpEvent(
          pointer: pointerIds[i],
          kind: PointerDeviceKind.touch,
          position: startPositions[i] + drift,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
    }
  }

  void dispose() {
    router.dispose();
    viewport.dispose();
    notebook.dispose();
  }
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
  group(
    'Group 1: Stylus Side Button Latch (PointerEvent.buttons, KeyEvent, InputRouter & StylusLatchBadge)',
    () {
      test(
        'StylusSideButtonController handles pointer buttons, hardware keys, none action & readOnly safely',
        () {
          final controller = StylusSideButtonController();
          addTearDown(controller.dispose);

          const penState = EditorToolState(
            activeMode: EditorActiveMode.fountainPen,
            stylusSideButtonAction: StylusSideButtonAction.eraser,
          );

          var latchNotifications = 0;
          controller.activeLatch.addListener(() => latchNotifications++);

          expect(controller.currentLatch, isNull);
          expect(controller.isLatched, isFalse);
          expect(
            controller.effectiveToolState(penState).activeMode,
            EditorActiveMode.fountainPen,
          );

          // Pointer secondary stylus button -> latches eraser without mutating baseState.
          controller.updateFromPointerButtons(
            buttons: kSecondaryStylusButton,
            configuredAction: StylusSideButtonAction.eraser,
          );
          expect(controller.currentLatch, StylusSideButtonAction.eraser);
          expect(controller.isLatched, isTrue);
          expect(latchNotifications, 1);
          expect(
            controller.effectiveToolState(penState).activeMode,
            EditorActiveMode.strokeEraser,
          );
          expect(penState.activeMode, EditorActiveMode.fountainPen);

          // Releasing pointer latch restores base mode.
          controller.releasePointerLatch(
            configuredAction: StylusSideButtonAction.eraser,
          );
          expect(controller.currentLatch, isNull);
          expect(controller.isLatched, isFalse);

          // Primary stylus button configured to lasso.
          controller.updateFromPointerButtons(
            buttons: kPrimaryStylusButton,
            configuredAction: StylusSideButtonAction.lasso,
          );
          expect(controller.currentLatch, StylusSideButtonAction.lasso);
          expect(
            controller.effectiveToolState(penState).activeMode,
            EditorActiveMode.lasso,
          );

          // Configured action none disables latch immediately.
          controller.updateFromPointerButtons(
            buttons: kSecondaryStylusButton,
            configuredAction: StylusSideButtonAction.none,
          );
          expect(controller.currentLatch, isNull);
          expect(controller.isLatched, isFalse);

          // Hardware KeyEvent (F20 & ContextMenu) latches independently of pointer release.
          final f20Consumed = controller.handleKeyEvent(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.f20,
              logicalKey: LogicalKeyboardKey.f20,
              timeStamp: Duration(milliseconds: 10),
            ),
            configuredAction: StylusSideButtonAction.eraser,
          );
          expect(f20Consumed, isTrue);
          expect(controller.currentLatch, StylusSideButtonAction.eraser);

          // Pointer release does not clear active hardware key latch.
          controller.releasePointerLatch(
            configuredAction: StylusSideButtonAction.eraser,
          );
          expect(controller.currentLatch, StylusSideButtonAction.eraser);

          // KeyUpEvent clears the hardware latch.
          final f20Released = controller.handleKeyEvent(
            const KeyUpEvent(
              physicalKey: PhysicalKeyboardKey.f20,
              logicalKey: LogicalKeyboardKey.f20,
              timeStamp: Duration(milliseconds: 50),
            ),
            configuredAction: StylusSideButtonAction.eraser,
          );
          expect(f20Released, isTrue);
          expect(controller.currentLatch, isNull);

          // ContextMenu also supported; readOnly blocks activation.
          expect(
            controller.handleKeyEvent(
              const KeyDownEvent(
                physicalKey: PhysicalKeyboardKey.contextMenu,
                logicalKey: LogicalKeyboardKey.contextMenu,
                timeStamp: Duration(milliseconds: 60),
              ),
              configuredAction: StylusSideButtonAction.lasso,
              readOnly: true,
            ),
            isFalse,
          );
          expect(controller.currentLatch, isNull);

          expect(
            controller.handleKeyEvent(
              const KeyDownEvent(
                physicalKey: PhysicalKeyboardKey.contextMenu,
                logicalKey: LogicalKeyboardKey.contextMenu,
                timeStamp: Duration(milliseconds: 70),
              ),
              configuredAction: StylusSideButtonAction.lasso,
            ),
            isTrue,
          );
          expect(controller.currentLatch, StylusSideButtonAction.lasso);
          controller.clear();
          expect(controller.currentLatch, isNull);
        },
      );

      test(
        'hold-to-erase via kSecondaryStylusButton and kPrimaryStylusButton erases without mutating activeMode',
        () {
          final harness = _RouterHarness();
          addTearDown(harness.dispose);
          final page = harness.notebook.currentPage;
          final doc = page.canvasController.document;

          // 1. Draw a horizontal stroke with Fountain Pen.
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 220)),
            endViewport: harness.pageLocalToViewport(const Offset(340, 220)),
          );
          expect(doc.strokeCount, 1);
          expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);

          // 2. Drag across stroke with kSecondaryStylusButton -> erases while latched.
          StylusSideButtonAction? latchDuringStroke;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(260, 170)),
            endViewport: harness.pageLocalToViewport(const Offset(260, 270)),
            buttons: kSecondaryStylusButton,
            onMidStroke: () {
              latchDuringStroke =
                  harness.router.stylusSideButtonController.currentLatch;
            },
          );
          expect(latchDuringStroke, StylusSideButtonAction.eraser);
          expect(harness.router.stylusSideButtonController.currentLatch, isNull);
          expect(doc.strokeCount, 0);
          expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);

          // 3. Releasing immediately restores Fountain Pen drawing.
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 220)),
            endViewport: harness.pageLocalToViewport(const Offset(340, 220)),
          );
          expect(doc.strokeCount, 1);

          // 4. Repeat hold-to-erase with kPrimaryStylusButton.
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(260, 170)),
            endViewport: harness.pageLocalToViewport(const Offset(260, 270)),
            buttons: kPrimaryStylusButton,
          );
          expect(doc.strokeCount, 0);
          expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);
          expect(harness.router.stylusSideButtonController.currentLatch, isNull);
        },
      );

      test(
        'hold-to-lasso via kSecondaryStylusButton selects stroke without mutating tool state and none action stays disabled',
        () {
          final harness = _RouterHarness(
            initialToolState: const EditorToolState(
              activeMode: EditorActiveMode.fountainPen,
              stylusSideButtonAction: StylusSideButtonAction.lasso,
              lassoMode: LassoMode.rectangular,
              holdToShapeEnabled: false,
              scribbleToEraseEnabled: false,
            ),
          );
          addTearDown(harness.dispose);
          final controller = harness.notebook.currentPage.canvasController;

          // Draw a pen stroke inside [180..320, 220].
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 220)),
            endViewport: harness.pageLocalToViewport(const Offset(320, 220)),
          );
          expect(controller.document.strokeCount, 1);
          final drawnStrokeId = controller.document.strokes.first.id;

          // Hold kSecondaryStylusButton and drag a rectangular lasso enclosing it.
          StylusSideButtonAction? latchDuringLasso;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(140, 180)),
            endViewport: harness.pageLocalToViewport(const Offset(360, 260)),
            buttons: kSecondaryStylusButton,
            onMidStroke: () {
              latchDuringLasso =
                  harness.router.stylusSideButtonController.currentLatch;
            },
          );
          expect(latchDuringLasso, StylusSideButtonAction.lasso);
          expect(harness.router.stylusSideButtonController.currentLatch, isNull);
          expect(controller.hasLassoSelection, isTrue);
          expect(
            controller.advancedLassoSelection.strokeIds,
            contains(drawnStrokeId),
          );
          expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);

          // Clear selection and confirm normal pen resumes immediately.
          controller.clearLassoSelection();
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 320)),
            endViewport: harness.pageLocalToViewport(const Offset(320, 320)),
          );
          expect(controller.document.strokeCount, 2);

          // With StylusSideButtonAction.none, side button does NOT latch and draws normally.
          harness.toolState = harness.toolState.copyWith(
            stylusSideButtonAction: StylusSideButtonAction.none,
          );
          StylusSideButtonAction? latchWhenDisabled;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 380)),
            endViewport: harness.pageLocalToViewport(const Offset(320, 380)),
            buttons: kSecondaryStylusButton,
            onMidStroke: () {
              latchWhenDisabled =
                  harness.router.stylusSideButtonController.currentLatch;
            },
          );
          expect(latchWhenDisabled, isNull);
          expect(controller.hasLassoSelection, isFalse);
          expect(controller.document.strokeCount, 3);
        },
      );

      test(
        'Bluetooth/USI F20 KeyEvent latches eraser and lasso across stylus drags and restores pen on KeyUp',
        () {
          final harness = _RouterHarness();
          addTearDown(harness.dispose);
          final pageController = harness.notebook.currentPage.canvasController;
          final latchController = harness.router.stylusSideButtonController;

          // Draw initial stroke with Fountain Pen.
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 220)),
            endViewport: harness.pageLocalToViewport(const Offset(340, 220)),
          );
          expect(pageController.document.strokeCount, 1);

          // Press F20 -> latches eraser.
          expect(
            latchController.handleKeyEvent(
              const KeyDownEvent(
                physicalKey: PhysicalKeyboardKey.f20,
                logicalKey: LogicalKeyboardKey.f20,
                timeStamp: Duration(milliseconds: 100),
              ),
              configuredAction: harness.toolState.stylusSideButtonAction,
            ),
            isTrue,
          );
          expect(latchController.currentLatch, StylusSideButtonAction.eraser);

          // Stylus drag with buttons==0 erases while F20 is held.
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(260, 170)),
            endViewport: harness.pageLocalToViewport(const Offset(260, 270)),
            buttons: 0,
          );
          expect(pageController.document.strokeCount, 0);
          expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);
          // Hardware key latch persists until KeyUpEvent.
          expect(latchController.currentLatch, StylusSideButtonAction.eraser);

          // Release F20 -> restores pen drawing.
          expect(
            latchController.handleKeyEvent(
              const KeyUpEvent(
                physicalKey: PhysicalKeyboardKey.f20,
                logicalKey: LogicalKeyboardKey.f20,
                timeStamp: Duration(milliseconds: 180),
              ),
              configuredAction: harness.toolState.stylusSideButtonAction,
            ),
            isTrue,
          );
          expect(latchController.currentLatch, isNull);

          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(180, 220)),
            endViewport: harness.pageLocalToViewport(const Offset(340, 220)),
          );
          expect(pageController.document.strokeCount, 1);

          // Switch configured action to lasso and repeat F20 press -> lasso -> release.
          harness.toolState = harness.toolState.copyWith(
            stylusSideButtonAction: StylusSideButtonAction.lasso,
            lassoMode: LassoMode.rectangular,
          );
          latchController.handleKeyEvent(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.f20,
              logicalKey: LogicalKeyboardKey.f20,
              timeStamp: Duration(milliseconds: 220),
            ),
            configuredAction: harness.toolState.stylusSideButtonAction,
          );
          expect(latchController.currentLatch, StylusSideButtonAction.lasso);

          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(140, 180)),
            endViewport: harness.pageLocalToViewport(const Offset(380, 260)),
            buttons: 0,
          );
          expect(pageController.hasLassoSelection, isTrue);

          latchController.handleKeyEvent(
            const KeyUpEvent(
              physicalKey: PhysicalKeyboardKey.f20,
              logicalKey: LogicalKeyboardKey.f20,
              timeStamp: Duration(milliseconds: 280),
            ),
            configuredAction: harness.toolState.stylusSideButtonAction,
          );
          expect(latchController.currentLatch, isNull);
          expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);
        },
      );

      testWidgets(
        'StylusLatchBadge displays localized label when latched to eraser/lasso and hides when null or none',
        (WidgetTester tester) async {
          final tempDir = await tester.runAsync(
            () => Directory.systemTemp.createTemp('ink_notes_m16_badge_'),
          );
          addTearDown(() => _deleteTempDirSafely(tempDir!));
          final dirs = AppDirectories(overrideRootDir: tempDir);

          final latchNotifier = ValueNotifier<StylusSideButtonAction?>(null);
          addTearDown(latchNotifier.dispose);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
              child: InkNotesApp(
                home: Scaffold(
                  body: Center(
                    child: StylusLatchBadge(activeLatch: latchNotifier),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(Scaffold)),
          )!;

          // Hidden when null.
          expect(find.byKey(const Key('stylus_latch_badge')), findsNothing);

          // Hidden when StylusSideButtonAction.none.
          latchNotifier.value = StylusSideButtonAction.none;
          await tester.pump();
          expect(find.byKey(const Key('stylus_latch_badge')), findsNothing);

          // Visible with localized eraser badge when latched to eraser.
          latchNotifier.value = StylusSideButtonAction.eraser;
          await tester.pump();
          expect(find.byKey(const Key('stylus_latch_badge')), findsOneWidget);
          expect(find.text(l10n.stylusLatchEraserBadge), findsOneWidget);

          // Switches to localized lasso badge when latched to lasso.
          latchNotifier.value = StylusSideButtonAction.lasso;
          await tester.pump();
          expect(find.byKey(const Key('stylus_latch_badge')), findsOneWidget);
          expect(find.text(l10n.stylusLatchLassoBadge), findsOneWidget);

          // Disappears immediately on release.
          latchNotifier.value = null;
          await tester.pump();
          expect(find.byKey(const Key('stylus_latch_badge')), findsNothing);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );
    },
  );

  group(
    'Group 2: Post-Stylus Palm Rejection Cooldown (StylusPalmCooldownTracker & InputRouter)',
    () {
      test('StylusPalmCooldownTracker enforces boundary semantics and reset', () {
        final tracker = StylusPalmCooldownTracker();
        expect(tracker.lastStylusMicros, isNull);
        expect(
          tracker.shouldSuppressTouch(1000000, cooldownMs: kDefaultPalmCooldownMs),
          isFalse,
        );

        tracker.recordStylusActivity(1000000);
        expect(tracker.lastStylusMicros, 1000000);

        // Non-monotonic older timestamp does not rewind tracker.
        tracker.recordStylusActivity(900000);
        expect(tracker.lastStylusMicros, 1000000);

        // Within 1100 ms window -> suppressed.
        expect(
          tracker.shouldSuppressTouch(1000000, cooldownMs: 1100),
          isTrue,
        );
        expect(
          tracker.shouldSuppressTouch(2099999, cooldownMs: 1100),
          isTrue,
        );

        // At/after 1100 ms boundary -> allowed.
        expect(
          tracker.shouldSuppressTouch(2100000, cooldownMs: 1100),
          isFalse,
        );
        expect(
          tracker.shouldSuppressTouch(3000000, cooldownMs: 1100),
          isFalse,
        );

        // Disabled cooldown (0 ms) -> never suppresses.
        expect(
          tracker.shouldSuppressTouch(1000010, cooldownMs: 0),
          isFalse,
        );

        tracker.reset();
        expect(tracker.lastStylusMicros, isNull);
        expect(
          tracker.shouldSuppressTouch(1000010, cooldownMs: 1100),
          isFalse,
        );
      });

      test(
        'InputRouter suppresses touch within 1100ms of stylus stroke or hover, accepts at/after 1100ms, always accepts stylus, and honors cooldown == 0',
        () {
          final harness = _RouterHarness(
            initialToolState: const EditorToolState(
              activeMode: EditorActiveMode.fountainPen,
              rejectTouchForDrawing: true,
              palmCooldownMs: kDefaultPalmCooldownMs,
              holdToShapeEnabled: false,
              scribbleToEraseEnabled: false,
            ),
            extraPages: 4,
          );
          addTearDown(harness.dispose);
          final page = harness.notebook.currentPage;

          // 1. Stylus stroke ends at t = clockMicros.
          harness.clockMicros = 2000000;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(160, 200)),
            endViewport: harness.pageLocalToViewport(const Offset(260, 200)),
          );
          final stylusEndMicros = harness.clockMicros;
          expect(page.canvasController.document.strokeCount, 1);

          // 2. Touch pan 500 ms later (within 1100 ms) -> suppressed (no pan, no fling).
          harness.clockMicros = stylusEndMicros + 500000;
          final panBeforeSuppressed = harness.viewport.panOffset;
          harness.sendTouchDrag(
            startViewport: const Offset(600, 600),
            endViewport: const Offset(600, 380),
          );
          expect(harness.viewport.panOffset, equals(panBeforeSuppressed));
          expect(harness.viewport.isFlinging, isFalse);

          // 3. Even with rejectTouchForDrawing == false, touch within 1100 ms does NOT draw.
          harness.toolState =
              harness.toolState.copyWith(rejectTouchForDrawing: false);
          harness.clockMicros = stylusEndMicros + 800000;
          harness.sendTouchDrag(
            startViewport: harness.pageLocalToViewport(const Offset(180, 300)),
            endViewport: harness.pageLocalToViewport(const Offset(300, 300)),
          );
          expect(page.canvasController.document.strokeCount, 1);

          // 4. Touch in tap-spawn mode (TextBox) within 1100 ms does NOT spawn.
          harness.toolState = harness.toolState.copyWith(
            activeMode: EditorActiveMode.textBox,
            rejectTouchForDrawing: true,
          );
          harness.clockMicros = stylusEndMicros + 950000;
          final spawnPos = harness.pageLocalToViewport(const Offset(240, 340));
          final spawnPtr = harness.allocatePointerId();
          harness.router.handlePointerDown(
            PointerDownEvent(
              pointer: spawnPtr,
              kind: PointerDeviceKind.touch,
              position: spawnPos,
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 20000;
          harness.router.handlePointerUp(
            PointerUpEvent(
              pointer: spawnPtr,
              kind: PointerDeviceKind.touch,
              position: spawnPos,
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          expect(page.objects, isEmpty);

          // 5. Stylus hover resets cooldown window; touch 600 ms after hover is suppressed.
          harness.toolState = harness.toolState.copyWith(
            activeMode: EditorActiveMode.fountainPen,
            rejectTouchForDrawing: true,
          );
          harness.clockMicros = 8000000;
          harness.router.handlePointerHover(
            PointerHoverEvent(
              pointer: harness.allocatePointerId(),
              kind: PointerDeviceKind.stylus,
              position: harness.pageLocalToViewport(const Offset(250, 250)),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros = 8600000; // +600 ms
          final panBeforeHoverTouch = harness.viewport.panOffset;
          harness.sendTouchDrag(
            startViewport: const Offset(600, 600),
            endViewport: const Offset(600, 380),
          );
          expect(harness.viewport.panOffset, equals(panBeforeHoverTouch));

          // 6. Touch at/after 1100 ms after hover is accepted and pans normally.
          harness.clockMicros = 8000000 + kDefaultPalmCooldownMs * 1000;
          final panBeforeAccepted = harness.viewport.panOffset;
          harness.sendTouchDrag(
            startViewport: const Offset(600, 600),
            endViewport: const Offset(600, 420),
          );
          expect(harness.viewport.panOffset.dy, lessThan(panBeforeAccepted.dy));
          harness.viewport.stopFling();
          harness.viewport.fitPageToViewport(0);

          // 7. Touch at/after 1100 ms with rejectTouchForDrawing == false draws normally.
          harness.toolState =
              harness.toolState.copyWith(rejectTouchForDrawing: false);
          harness.clockMicros = 12000000;
          harness.sendTouchDrag(
            startViewport: harness.pageLocalToViewport(const Offset(180, 320)),
            endViewport: harness.pageLocalToViewport(const Offset(300, 320)),
          );
          expect(page.canvasController.document.strokeCount, 2);

          // 8. Stylus events ALWAYS pass even 30 ms after previous stylus stroke.
          harness.toolState =
              harness.toolState.copyWith(rejectTouchForDrawing: true);
          harness.clockMicros = 15000000;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(160, 400)),
            endViewport: harness.pageLocalToViewport(const Offset(280, 400)),
          );
          expect(page.canvasController.document.strokeCount, 3);
          harness.clockMicros += 30000; // +30 ms (deep inside 1100 ms cooldown)
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(160, 440)),
            endViewport: harness.pageLocalToViewport(const Offset(280, 440)),
          );
          expect(page.canvasController.document.strokeCount, 4);

          // 9. When palmCooldownMs == 0, touch immediately after stylus passes normally.
          harness.toolState = harness.toolState.copyWith(palmCooldownMs: 0);
          harness.clockMicros += 20000; // +20 ms after stylus up
          final panBeforeCooldownZero = harness.viewport.panOffset;
          harness.sendTouchDrag(
            startViewport: const Offset(600, 600),
            endViewport: const Offset(600, 440),
          );
          expect(
            harness.viewport.panOffset.dy,
            lessThan(panBeforeCooldownZero.dy),
          );
        },
      );
    },
  );

  group(
    'Group 3: 2-Finger Tap (Undo) & 3-Finger Tap (Redo) (MultiFingerTapRecognizer & InputRouter)',
    () {
      test(
        'MultiFingerTapRecognizer distinguishes clean 2/3-finger taps from drags, long presses, 4-finger taps & cancellations',
        () {
          final recognizer = MultiFingerTapRecognizer();

          // Clean 2-finger tap -> undo on final finger lift.
          recognizer.onTouchDown(1, 100, 100, 1000000);
          recognizer.onTouchDown(2, 160, 100, 1020000);
          expect(recognizer.activePointerCount, 2);
          expect(recognizer.maxPointers, 2);
          expect(recognizer.onTouchUp(1, 102, 101, 1090000), isNull);
          expect(
            recognizer.onTouchUp(2, 161, 99, 1110000),
            MultiFingerTapResult.undo,
          );
          expect(recognizer.activePointerCount, 0);

          // Clean 3-finger tap -> redo on final finger lift.
          recognizer.onTouchDown(3, 100, 100, 2000000);
          recognizer.onTouchDown(4, 160, 100, 2015000);
          recognizer.onTouchDown(5, 220, 100, 2030000);
          expect(recognizer.onTouchUp(3, 101, 100, 2090000), isNull);
          expect(recognizer.onTouchUp(4, 161, 101, 2100000), isNull);
          expect(
            recognizer.onTouchUp(5, 220, 102, 2120000),
            MultiFingerTapResult.redo,
          );

          // Movement > 14 px -> invalidated, returns null.
          recognizer.onTouchDown(6, 100, 100, 3000000);
          recognizer.onTouchDown(7, 160, 100, 3010000);
          recognizer.onTouchMove(6, 120, 100, 3050000);
          expect(recognizer.isInvalidated, isTrue);
          expect(recognizer.onTouchUp(6, 120, 100, 3080000), isNull);
          expect(recognizer.onTouchUp(7, 160, 100, 3090000), isNull);

          // Duration > 300 ms -> invalidated, returns null.
          recognizer.onTouchDown(8, 100, 100, 4000000);
          recognizer.onTouchDown(9, 160, 100, 4010000);
          expect(recognizer.onTouchUp(8, 100, 100, 4350000), isNull);
          expect(recognizer.onTouchUp(9, 160, 100, 4360000), isNull);

          // 4-finger tap -> invalidated, returns null.
          recognizer.onTouchDown(10, 100, 100, 5000000);
          recognizer.onTouchDown(11, 140, 100, 5010000);
          recognizer.onTouchDown(12, 180, 100, 5020000);
          recognizer.onTouchDown(13, 220, 100, 5030000);
          expect(recognizer.isInvalidated, isTrue);
          expect(recognizer.onTouchUp(10, 100, 100, 5090000), isNull);
          expect(recognizer.onTouchUp(11, 140, 100, 5100000), isNull);
          expect(recognizer.onTouchUp(12, 180, 100, 5110000), isNull);
          expect(recognizer.onTouchUp(13, 220, 100, 5120000), isNull);

          // Touch cancel invalidates gesture.
          recognizer.onTouchDown(14, 100, 100, 6000000);
          recognizer.onTouchDown(15, 160, 100, 6010000);
          recognizer.onTouchCancel(14);
          expect(recognizer.isInvalidated, isTrue);
          expect(recognizer.onTouchUp(15, 160, 100, 6050000), isNull);
        },
      );

      test(
        'InputRouter executes active page undo/redo on 2/3-finger tap, ignores pinch/pan/long-press/4-finger/stylus-interruption, and respects readOnly & toggle',
        () {
          final harness = _RouterHarness(
            initialToolState: const EditorToolState(
              activeMode: EditorActiveMode.fountainPen,
              rejectTouchForDrawing: true,
              palmCooldownMs: kDefaultPalmCooldownMs,
              multiFingerUndoRedoEnabled: true,
              holdToShapeEnabled: false,
              scribbleToEraseEnabled: false,
            ),
            extraPages: 3,
          );
          addTearDown(harness.dispose);
          final doc = harness.notebook.currentPage.canvasController.document;

          // Draw 2 strokes with stylus.
          harness.clockMicros = 1000000;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(160, 200)),
            endViewport: harness.pageLocalToViewport(const Offset(300, 200)),
          );
          harness.clockMicros = 2000000;
          harness.sendStylusStroke(
            startViewport: harness.pageLocalToViewport(const Offset(160, 260)),
            endViewport: harness.pageLocalToViewport(const Offset(300, 260)),
          );
          expect(doc.strokeCount, 2);

          // Advance well past palm cooldown.
          harness.clockMicros = 5000000;

          // 1. Clean 2-finger tap -> Undo on active page.
          harness.sendMultiFingerTap(fingerCount: 2);
          expect(doc.strokeCount, 1);
          expect(doc.canRedo, isTrue);

          // 2. Clean 3-finger tap -> Redo on active page.
          harness.clockMicros += 500000;
          harness.sendMultiFingerTap(fingerCount: 3);
          expect(doc.strokeCount, 2);

          // 3. Pinch-zoom (movement > 14 px) updates viewport scale and does NOT trigger undo.
          harness.clockMicros += 500000;
          final scaleBeforePinch = harness.viewport.scale;
          final p1 = harness.allocatePointerId();
          final p2 = harness.allocatePointerId();
          harness.router.handlePointerDown(
            PointerDownEvent(
              pointer: p1,
              kind: PointerDeviceKind.touch,
              position: const Offset(560, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          harness.router.handlePointerDown(
            PointerDownEvent(
              pointer: p2,
              kind: PointerDeviceKind.touch,
              position: const Offset(660, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          for (var step = 1; step <= 4; step++) {
            harness.clockMicros += 16000;
            harness.router.handlePointerMove(
              PointerMoveEvent(
                pointer: p1,
                kind: PointerDeviceKind.touch,
                position: Offset(560.0 - step * 12.0, 420.0),
                timeStamp: Duration(microseconds: harness.clockMicros),
              ),
            );
            harness.router.handlePointerMove(
              PointerMoveEvent(
                pointer: p2,
                kind: PointerDeviceKind.touch,
                position: Offset(660.0 + step * 12.0, 420.0),
                timeStamp: Duration(microseconds: harness.clockMicros),
              ),
            );
          }
          harness.clockMicros += 16000;
          harness.router.handlePointerUp(
            PointerUpEvent(
              pointer: p1,
              kind: PointerDeviceKind.touch,
              position: const Offset(512, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          harness.router.handlePointerUp(
            PointerUpEvent(
              pointer: p2,
              kind: PointerDeviceKind.touch,
              position: const Offset(708, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          expect(harness.viewport.scale, greaterThan(scaleBeforePinch));
          expect(doc.strokeCount, 2);

          // 4. Long press (> 300 ms) does NOT trigger undo.
          harness.clockMicros += 500000;
          harness.sendMultiFingerTap(
            fingerCount: 2,
            holdDurationMicros: 420000,
          );
          expect(doc.strokeCount, 2);

          // 5. 4-finger tap does NOT trigger undo or redo.
          harness.clockMicros += 500000;
          harness.sendMultiFingerTap(fingerCount: 4);
          expect(doc.strokeCount, 2);

          // 6. Stylus interruption invalidates in-flight 2-finger tap.
          harness.clockMicros += 500000;
          final t1 = harness.allocatePointerId();
          final t2 = harness.allocatePointerId();
          harness.router.handlePointerDown(
            PointerDownEvent(
              pointer: t1,
              kind: PointerDeviceKind.touch,
              position: const Offset(480, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          harness.router.handlePointerDown(
            PointerDownEvent(
              pointer: t2,
              kind: PointerDeviceKind.touch,
              position: const Offset(550, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          final stylusPtr = harness.allocatePointerId();
          harness.router.handlePointerDown(
            PointerDownEvent(
              pointer: stylusPtr,
              kind: PointerDeviceKind.stylus,
              position: harness.pageLocalToViewport(const Offset(200, 320)),
              pressure: 0.5,
              pressureMin: 0.0,
              pressureMax: 1.0,
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          harness.router.handlePointerCancel(
            PointerCancelEvent(
              pointer: stylusPtr,
              kind: PointerDeviceKind.stylus,
              position: harness.pageLocalToViewport(const Offset(200, 320)),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          harness.router.handlePointerUp(
            PointerUpEvent(
              pointer: t1,
              kind: PointerDeviceKind.touch,
              position: const Offset(480, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          harness.clockMicros += 10000;
          harness.router.handlePointerUp(
            PointerUpEvent(
              pointer: t2,
              kind: PointerDeviceKind.touch,
              position: const Offset(550, 420),
              timeStamp: Duration(microseconds: harness.clockMicros),
            ),
          );
          expect(doc.strokeCount, 2);

          // 7. Disabled in Read-Only mode.
          harness.clockMicros += 2000000;
          harness.toolState = harness.toolState.copyWith(readOnlyMode: true);
          harness.sendMultiFingerTap(fingerCount: 2);
          expect(doc.strokeCount, 2);

          // 8. Disabled when multiFingerUndoRedoEnabled == false.
          harness.clockMicros += 500000;
          harness.toolState = harness.toolState.copyWith(
            readOnlyMode: false,
            multiFingerUndoRedoEnabled: false,
          );
          harness.sendMultiFingerTap(fingerCount: 2);
          expect(doc.strokeCount, 2);

          // Undo manually once, then verify 3-finger redo is also disabled when toggle is off.
          harness.notebook.currentPage.canvasController.undo();
          expect(doc.strokeCount, 1);
          harness.clockMicros += 500000;
          harness.sendMultiFingerTap(fingerCount: 3);
          expect(doc.strokeCount, 1);
        },
      );
    },
  );

  group(
    'Group 4: preferences.json Persistence & Legacy Backwards Compatibility',
    () {
      late Directory tempDir;
      late AppDirectories dirs;
      late EditorPreferencesStore store;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('ink_notes_m16_prefs_');
        dirs = AppDirectories(overrideRootDir: tempDir);
        store = EditorPreferencesStore(directories: dirs);
      });

      tearDown(() async {
        await _deleteTempDirSafely(tempDir);
      });

      test(
        'round-trips stylusSideButtonAction, palmCooldownMs and multiFingerUndoRedoEnabled via store and notifier',
        () async {
          const combinations = <(StylusSideButtonAction, int, bool)>[
            (StylusSideButtonAction.lasso, 0, false),
            (StylusSideButtonAction.none, 900, true),
            (StylusSideButtonAction.eraser, 1500, false),
          ];

          for (final (action, cooldown, multiFinger) in combinations) {
            await store.save(
              EditorToolState(
                stylusSideButtonAction: action,
                palmCooldownMs: cooldown,
                multiFingerUndoRedoEnabled: multiFinger,
              ),
            );

            final prefsFile = await dirs.preferencesFile();
            final raw =
                jsonDecode(await prefsFile.readAsString()) as Map<String, dynamic>;
            expect(raw['stylusSideButtonAction'], action.name);
            expect(raw['palmCooldownMs'], cooldown);
            expect(raw['multiFingerUndoRedoEnabled'], multiFinger);

            final reloaded =
                await EditorPreferencesStore(directories: dirs).load();
            expect(reloaded.stylusSideButtonAction, action);
            expect(reloaded.palmCooldownMs, cooldown);
            expect(reloaded.multiFingerUndoRedoEnabled, multiFinger);
          }

          // Verify EditorToolNotifier round-trip across simulated restart.
          final c1 = ProviderContainer(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
          );
          final n1 = c1.read(editorToolProvider.notifier);
          await n1.ensureLoaded();
          n1.setStylusSideButtonAction(StylusSideButtonAction.lasso);
          n1.setPalmCooldownMs(900);
          n1.setMultiFingerUndoRedoEnabled(false);
          await n1.flushSave();
          c1.dispose();

          final c2 = ProviderContainer(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
          );
          addTearDown(c2.dispose);
          final n2 = c2.read(editorToolProvider.notifier);
          await n2.ensureLoaded();
          final restored = c2.read(editorToolProvider);
          expect(restored.stylusSideButtonAction, StylusSideButtonAction.lasso);
          expect(restored.palmCooldownMs, 900);
          expect(restored.multiFingerUndoRedoEnabled, isFalse);
        },
      );

      test(
        'loads legacy preferences.json missing M16 keys with safe defaults and sanitizes invalid/out-of-range values',
        () async {
          final prefsFile = await dirs.preferencesFile();

          // 1. Legacy JSON lacking all 3 M16 keys.
          await prefsFile.writeAsString(
            '{"version": 1, "activeMode": "ballpoint", "penWidth": 3.0}',
            flush: true,
          );
          final legacyLoaded = await store.load();
          expect(
            legacyLoaded.stylusSideButtonAction,
            StylusSideButtonAction.eraser,
          );
          expect(legacyLoaded.palmCooldownMs, kDefaultPalmCooldownMs);
          expect(legacyLoaded.multiFingerUndoRedoEnabled, isTrue);

          // 2. Out-of-range low & invalid enum/type values sanitize cleanly.
          await prefsFile.writeAsString(
            '{"stylusSideButtonAction": "unknown_btn", "palmCooldownMs": -250, "multiFingerUndoRedoEnabled": "yes"}',
            flush: true,
          );
          final lowSanitized = await store.load();
          expect(
            lowSanitized.stylusSideButtonAction,
            StylusSideButtonAction.eraser,
          );
          expect(lowSanitized.palmCooldownMs, kMinPalmCooldownMs);
          expect(lowSanitized.multiFingerUndoRedoEnabled, isTrue);

          // 3. Out-of-range high cooldown clamps to kMaxPalmCooldownMs (1500).
          await prefsFile.writeAsString(
            '{"palmCooldownMs": 9999}',
            flush: true,
          );
          final highSanitized = await store.load();
          expect(highSanitized.palmCooldownMs, kMaxPalmCooldownMs);

          // 4. Non-numeric cooldown falls back to default.
          await prefsFile.writeAsString(
            '{"palmCooldownMs": "fast"}',
            flush: true,
          );
          final badTypeSanitized = await store.load();
          expect(badTypeSanitized.palmCooldownMs, kDefaultPalmCooldownMs);

          // 5. Enum parser fallback helper.
          expect(
            StylusSideButtonAction.fromStorageName(null),
            StylusSideButtonAction.eraser,
          );
          expect(
            StylusSideButtonAction.fromStorageName('bogus'),
            StylusSideButtonAction.eraser,
          );
        },
      );
    },
  );

  group('Group 5: SettingsDialog UI Widget Test', () {
    testWidgets(
      'SettingsDialog updates stylus side button, palm cooldown slider, and multi-finger toggle and persists to disk',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_notes_m16_settings_'),
        );
        addTearDown(() => _deleteTempDirSafely(tempDir!));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: InkNotesApp(
              home: Scaffold(
                body: Center(
                  child: SettingsDialog(onOpenBackups: () {}),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SettingsDialog)),
        );

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsDialog)),
        )!;

        // Verify section controls exist.
        final sideButtonRow =
            find.byKey(const Key('settings_stylus_side_button'));
        final lassoChip =
            find.byKey(const Key('settings_stylus_side_button_lasso'));
        final sliderFinder =
            find.byKey(const Key('settings_palm_cooldown_slider'));
        final cooldownValueFinder =
            find.byKey(const Key('settings_palm_cooldown_value'));
        final multiFingerSwitch =
            find.byKey(const Key('settings_multi_finger_undo_switch'));

        expect(sideButtonRow, findsOneWidget);
        expect(sliderFinder, findsOneWidget);
        expect(cooldownValueFinder, findsOneWidget);
        expect(multiFingerSwitch, findsOneWidget);

        // Initial default value check (1100 ms).
        expect(
          tester.widget<Text>(cooldownValueFinder).data,
          l10n.settingsPalmCooldownMsValue(kDefaultPalmCooldownMs),
        );

        // 1. Scroll & tap Lasso chip.
        await tester.ensureVisible(lassoChip);
        await tester.pump();
        await tester.tap(lassoChip);
        await tester.pump();
        expect(
          container.read(editorToolProvider).stylusSideButtonAction,
          StylusSideButtonAction.lasso,
        );

        // 2. Scroll to Slider, tap near 0 (Off), then adjust to 900 ms.
        await tester.ensureVisible(sliderFinder);
        await tester.pump();
        final sliderRect = tester.getRect(sliderFinder);
        await tester.tapAt(Offset(sliderRect.left + 8, sliderRect.center.dy));
        await tester.pump();
        expect(container.read(editorToolProvider).palmCooldownMs, 0);
        expect(
          tester.widget<Text>(cooldownValueFinder).data,
          l10n.settingsPalmCooldownOff,
        );

        tester.widget<Slider>(sliderFinder).onChanged?.call(900.0);
        await tester.pump();
        expect(container.read(editorToolProvider).palmCooldownMs, 900);
        expect(
          tester.widget<Text>(cooldownValueFinder).data,
          l10n.settingsPalmCooldownMsValue(900),
        );

        // 3. Scroll & toggle multi-finger Undo/Redo switch off.
        await tester.ensureVisible(multiFingerSwitch);
        await tester.pump();
        await tester.tap(multiFingerSwitch);
        await tester.pump();
        expect(
          container.read(editorToolProvider).multiFingerUndoRedoEnabled,
          isFalse,
        );

        // 4. Flush debounced save inside runAsync before FakeAsync advances
        //    past the 350ms timer, then verify persisted values on disk.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        final persisted = await tester.runAsync(
          () => EditorPreferencesStore(directories: dirs).load(),
        );
        expect(persisted, isNotNull);
        expect(persisted!.stylusSideButtonAction, StylusSideButtonAction.lasso);
        expect(persisted.palmCooldownMs, 900);
        expect(persisted.multiFingerUndoRedoEnabled, isFalse);

        // Clean unmount.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
