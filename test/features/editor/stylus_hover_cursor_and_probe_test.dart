// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/widgets/stylus_probe_dialog.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_input_router.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_panel.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/rendering/tool_hover_cursor.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/tools/stylus_side_button_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapLocalized(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(body: child),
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

Future<Uint8List> _rasterizeCursor(ToolHoverCursorState? state) async {
  final notifier = ValueNotifier<ToolHoverCursorState?>(state);
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    ToolHoverCursorPainter(cursorListenable: notifier)
        .paint(canvas, const Size(120, 120));
    final picture = recorder.endRecording();
    final image = await picture.toImage(120, 120);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    return bytes!.buffer.asUint8List();
  } finally {
    notifier.dispose();
  }
}

int _countNonTransparentPixels(Uint8List rgba) {
  var count = 0;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] > 0) count++;
  }
  return count;
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final class _StylusRouterHarness {
  _StylusRouterHarness({required this.toolState}) {
    notebook = NotebookEditorController();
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
    );
  }

  late final NotebookEditorController notebook;
  late final ViewportController viewport;
  late final InputRouter router;
  EditorToolState toolState;
  int clockMicros = 1000000;
  int _nextPointerId = 1;

  int nextPointer() => _nextPointerId++;

  Offset pageToViewport(Offset pagePos) {
    final slot = viewport.layout.slots[0];
    return viewport.stripToViewport(slot.rect.topLeft + pagePos);
  }

  void sendStylusStroke({
    required Offset startPage,
    required Offset endPage,
    int buttons = kPrimaryButton,
    int steps = 6,
  }) {
    final ptr = nextPointer();
    final startVp = pageToViewport(startPage);
    final endVp = pageToViewport(endPage);
    router.handlePointerDown(
      PointerDownEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        buttons: buttons,
        position: startVp,
        pressure: 0.65,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
    for (var i = 1; i <= steps; i++) {
      clockMicros += 10000;
      final pos = Offset.lerp(startVp, endVp, i / steps)!;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: ptr,
          kind: PointerDeviceKind.stylus,
          buttons: buttons,
          position: pos,
          pressure: 0.65,
          pressureMin: 0.0,
          pressureMax: 1.0,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
    }
    clockMicros += 10000;
    router.handlePointerUp(
      PointerUpEvent(
        pointer: ptr,
        kind: PointerDeviceKind.stylus,
        buttons: 0,
        position: endVp,
        pressure: 0.65,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: clockMicros),
      ),
    );
  }

  void dispose() {
    router.dispose();
    viewport.dispose();
    notebook.dispose();
  }
}

void main() {
  group('Group 1: Proportional Hover Cursor (Pen, Highlighter, Lasso)', () {
    test('scales baseWidth * zoom with >= 4 dp minimum floor and computes distinct highlighter footprints', () {
      // Fine nib at low zoom clamps to >= 4.0 dp readable minimum floor.
      expect(
        ToolHoverCursorGeometry.scaledDiameterDp(baseWidth: 1.0, zoom: 1.0),
        ToolHoverCursorGeometry.minReadableDiameterDp,
      );
      expect(
        ToolHoverCursorGeometry.scaledDiameterDp(baseWidth: 2.0, zoom: 0.5),
        greaterThanOrEqualTo(4.0),
      );
      expect(
        ToolHoverCursorGeometry.scaledDiameterDp(baseWidth: 3.0, zoom: 2.5),
        closeTo(7.5, 1e-9),
      );
      expect(
        ToolHoverCursorGeometry.scaledDiameterDp(baseWidth: 16.0, zoom: 1.5),
        closeTo(24.0, 1e-9),
      );

      final roundFp = ToolHoverCursorGeometry.highlighterFootprintDp(
        baseWidth: 20.0,
        zoom: 1.5,
        tip: HighlighterTip.round,
      );
      final chiselFp = ToolHoverCursorGeometry.highlighterFootprintDp(
        baseWidth: 20.0,
        zoom: 1.5,
        tip: HighlighterTip.chisel,
      );
      final rectFp = ToolHoverCursorGeometry.highlighterFootprintDp(
        baseWidth: 20.0,
        zoom: 1.5,
        tip: HighlighterTip.rectangle,
      );

      expect(roundFp.widthDp, closeTo(30.0, 1e-9));
      expect(roundFp.heightDp, closeTo(30.0, 1e-9));
      expect(roundFp.angleRadians, 0.0);

      expect(chiselFp.heightDp, closeTo(30.0, 1e-9));
      expect(chiselFp.widthDp, lessThan(chiselFp.heightDp));
      expect(
        chiselFp.angleRadians * 180.0 / math.pi,
        closeTo(HighlighterTipGeometry.chiselAngleDegrees, 1e-6),
      );

      expect(rectFp.heightDp, closeTo(30.0, 1e-9));
      expect(rectFp.widthDp, greaterThan(chiselFp.widthDp));
      expect(rectFp.angleRadians, 0.0);
    });

    test('ToolHoverCursorGeometry resolves adaptive pen color, OKLCH highlighter tint, lasso, and suppresses readOnly', () {
      const penState = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        penWidth: 4.0,
        penColorFollowsTheme: true,
      );
      final lightPen = ToolHoverCursorGeometry.fromToolState(
        viewportPosition: const Offset(40, 50),
        toolState: penState,
        zoom: 2.0,
        isDarkBackground: false,
      );
      final darkPen = ToolHoverCursorGeometry.fromToolState(
        viewportPosition: const Offset(40, 50),
        toolState: penState,
        zoom: 2.0,
        isDarkBackground: true,
      );
      expect(lightPen?.kind, ToolHoverCursorKind.pen);
      expect(lightPen?.colorArgb, 0xFF1A1D24);
      expect(darkPen?.colorArgb, 0xFFF1F5F9);

      const hlState = EditorToolState(
        activeMode: EditorActiveMode.highlighter,
        highlighterWidth: 18.0,
        highlighterTip: HighlighterTip.chisel,
        highlighterColorArgb: 0xFFFFE066,
      );
      final hlCursor = ToolHoverCursorGeometry.fromToolState(
        viewportPosition: const Offset(40, 50),
        toolState: hlState,
        zoom: 1.5,
        isDarkBackground: false,
      );
      expect(hlCursor?.kind, ToolHoverCursorKind.highlighter);
      expect(hlCursor?.highlighterTip, HighlighterTip.chisel);
      expect(
        hlCursor?.colorArgb,
        OklchHighlighterColor.calibrateTintArgb(
          0xFFFFE066,
          isDarkBackground: false,
        ),
      );

      const lassoState = EditorToolState(activeMode: EditorActiveMode.lasso);
      final lassoCursor = ToolHoverCursorGeometry.fromToolState(
        viewportPosition: const Offset(40, 50),
        toolState: lassoState,
        zoom: 1.0,
        isDarkBackground: false,
      );
      expect(lassoCursor?.kind, ToolHoverCursorKind.lasso);

      final readOnlyCursor = ToolHoverCursorGeometry.fromToolState(
        viewportPosition: const Offset(40, 50),
        toolState: penState.copyWith(readOnlyMode: true),
        zoom: 1.0,
        isDarkBackground: false,
      );
      expect(readOnlyCursor, isNull);
    });

    test('ToolHoverCursorPainter renders distinct visuals for Pen, Round/Chisel/Rectangle Highlighter, Lasso, and empty when null', () async {
      final emptyBytes = await _rasterizeCursor(null);
      expect(_countNonTransparentPixels(emptyBytes), 0);

      final penBytes = await _rasterizeCursor(
        const ToolHoverCursorState(
          viewportPosition: Offset(60, 60),
          kind: ToolHoverCursorKind.pen,
          baseWidth: 6.0,
          zoom: 2.0,
          colorArgb: 0xFFDC2626,
          isDarkBackground: false,
        ),
      );
      final hlRoundBytes = await _rasterizeCursor(
        const ToolHoverCursorState(
          viewportPosition: Offset(60, 60),
          kind: ToolHoverCursorKind.highlighter,
          baseWidth: 20.0,
          zoom: 1.5,
          colorArgb: 0xFFF7E98E,
          isDarkBackground: false,
          highlighterTip: HighlighterTip.round,
        ),
      );
      final hlChiselBytes = await _rasterizeCursor(
        const ToolHoverCursorState(
          viewportPosition: Offset(60, 60),
          kind: ToolHoverCursorKind.highlighter,
          baseWidth: 20.0,
          zoom: 1.5,
          colorArgb: 0xFFF7E98E,
          isDarkBackground: false,
          highlighterTip: HighlighterTip.chisel,
        ),
      );
      final hlRectBytes = await _rasterizeCursor(
        const ToolHoverCursorState(
          viewportPosition: Offset(60, 60),
          kind: ToolHoverCursorKind.highlighter,
          baseWidth: 20.0,
          zoom: 1.5,
          colorArgb: 0xFFF7E98E,
          isDarkBackground: false,
          highlighterTip: HighlighterTip.rectangle,
        ),
      );
      final lassoBytes = await _rasterizeCursor(
        const ToolHoverCursorState(
          viewportPosition: Offset(60, 60),
          kind: ToolHoverCursorKind.lasso,
          baseWidth: 14.0,
          zoom: 1.0,
          colorArgb: 0xFF2563EB,
          isDarkBackground: false,
        ),
      );

      expect(_countNonTransparentPixels(penBytes), greaterThan(20));
      expect(_countNonTransparentPixels(hlRoundBytes), greaterThan(100));
      expect(_countNonTransparentPixels(hlChiselBytes), greaterThan(50));
      expect(_countNonTransparentPixels(hlRectBytes), greaterThan(100));
      expect(_countNonTransparentPixels(lassoBytes), greaterThan(40));

      expect(_bytesEqual(penBytes, hlRoundBytes), isFalse);
      expect(_bytesEqual(hlRoundBytes, hlChiselBytes), isFalse);
      expect(_bytesEqual(hlChiselBytes, hlRectBytes), isFalse);
      expect(_bytesEqual(penBytes, lassoBytes), isFalse);
    });

    test('InputRouter updates toolHoverListenable on stylus hover, hides on PointerDown/clear/readOnly, and preserves eraser hover', () {
      final harness = _StylusRouterHarness(
        toolState: const EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          penWidth: 4.0,
        ),
      );
      addTearDown(harness.dispose);

      var notifications = 0;
      harness.router.toolHoverListenable.addListener(() => notifications++);

      final hoverPos = harness.pageToViewport(const Offset(200, 220));
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: hoverPos,
        ),
      );
      expect(harness.router.toolHoverListenable.value, isNotNull);
      expect(
        harness.router.toolHoverListenable.value!.kind,
        ToolHoverCursorKind.pen,
      );
      expect(
        harness.router.toolHoverListenable.value!.zoom,
        closeTo(harness.viewport.scale, 1e-6),
      );
      expect(notifications, 1);

      // PointerDown hides tool hover during active writing.
      harness.router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          buttons: kPrimaryButton,
          position: hoverPos,
        ),
      );
      expect(harness.router.toolHoverListenable.value, isNull);
      harness.router.handlePointerCancel(
        PointerCancelEvent(
          pointer: 1,
          kind: PointerDeviceKind.stylus,
          position: hoverPos,
        ),
      );

      // Read-only mode suppresses tool hover completely.
      harness.toolState = harness.toolState.copyWith(readOnlyMode: true);
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 2,
          kind: PointerDeviceKind.stylus,
          position: hoverPos,
        ),
      );
      expect(harness.router.toolHoverListenable.value, isNull);

      // Inverted stylus preserves existing eraser hover and hides tool hover.
      harness.toolState = harness.toolState.copyWith(readOnlyMode: false);
      harness.router.handlePointerHover(
        PointerHoverEvent(
          pointer: 3,
          kind: PointerDeviceKind.invertedStylus,
          position: hoverPos,
        ),
      );
      expect(harness.router.toolHoverListenable.value, isNull);
      expect(
        harness.notebook.currentPage.canvasController.eraserCursor,
        isNotNull,
      );

      harness.router.clearHoverCursor();
      expect(
        harness.notebook.currentPage.canvasController.eraserCursor,
        isNull,
      );
    });

    testWidgets(
      'PageCanvasView and ZoomboxPanel handle stylus hover & exit cleanly via ValueNotifier without exceptions',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_hover_widget_'),
        );
        addTearDown(() => _deleteTempDirSafely(tempDir!));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);
        final zoomboxCtrl = ZoomboxController()..setEnabled(true);
        addTearDown(zoomboxCtrl.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: _wrapLocalized(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: PageCanvasView(
                      notebookController: notebook,
                      templateRevision: 0,
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                    ),
                  ),
                  SizedBox(
                    height: 220,
                    child: ZoomboxPanel(
                      controller: zoomboxCtrl,
                      page: notebook.currentPage,
                      toolState: const EditorToolState(
                        activeMode: EditorActiveMode.highlighter,
                        highlighterTip: HighlighterTip.chisel,
                        highlighterWidth: 16.0,
                      ),
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                      labels: const ZoomboxPanelLabels(
                        title: 'Zoombox',
                        moveLeftTooltip: 'Left',
                        moveRightTooltip: 'Right',
                        carriageReturnTooltip: 'New line',
                        autoAdvanceTooltip: 'Auto',
                        autoAdvanceLabel: 'Auto',
                        zoomOutTooltip: 'Out',
                        zoomInTooltip: 'In',
                        closeTooltip: 'Close',
                      ),
                      onClose: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('canvas_tool_hover_cursor')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('zoombox_tool_hover_cursor')),
          findsOneWidget,
        );

        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );

        // Hover stylus over PageCanvasView -> updates ValueNotifier.
        final pageSlot = canvasState.viewportController.layout.slots.first;
        final pageCenterVp = canvasState.viewportController.stripToViewport(
          pageSlot.rect.center,
        );
        final canvasTopLeft = tester.getTopLeft(find.byType(PageCanvasView));
        final targetGlobal = canvasTopLeft + pageCenterVp;
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.stylus,
        );
        await gesture.addPointer(location: targetGlobal);
        await gesture.moveTo(targetGlobal + const Offset(2, 2));
        await tester.pump();
        expect(
          canvasState.inputRouter.toolHoverListenable.value,
          isNotNull,
          reason:
              'vpSize=${canvasState.viewportController.viewportSize} '
              'scale=${canvasState.viewportController.scale} '
              'pan=${canvasState.viewportController.panOffset} '
              'pageCenterVp=$pageCenterVp '
              'targetGlobal=$targetGlobal '
              'slot=${pageSlot.rect}',
        );

        // Move stylus onto ZoomboxPanel -> exits PageCanvasView cleanly and
        // activates Zoombox hover without exceptions.
        final zoomboxCenter = tester.getCenter(
          find.byKey(const Key('zoombox_writing_surface')),
        );
        await gesture.moveTo(zoomboxCenter);
        await tester.pump();
        expect(canvasState.inputRouter.toolHoverListenable.value, isNull);

        await gesture.removePointer();
        await tester.pump();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Group 2: StylusProbe Live Telemetry & Guided Button Learning', () {
    testWidgets(
      'displays live stylus telemetry (kind, coords, pressure, tilt, orientation, buttons) and learns pointer bitmask & KeyDownEvent while ignoring primary tip',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final savedBindings = <StylusButtonBinding>[];

        await tester.pumpWidget(
          _wrapLocalized(
            StylusProbeDialog(
              initialBinding: StylusButtonBinding.none,
              onBindingChanged: savedBindings.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final padFinder = find.byKey(const Key('stylus_probe_test_pad'));
        final padCenter = tester.getCenter(padFinder);

        // 1. Send synthetic stylus PointerHoverEvent then PointerDownEvent with
        //    pressure, tilt, orientation, and custom buttons bitmask.
        tester.binding.handlePointerEvent(
          PointerHoverEvent(
            pointer: 10,
            kind: PointerDeviceKind.stylus,
            position: padCenter,
            tilt: math.pi / 6.0, // 30.0 deg
            orientation: math.pi / 2.0, // 90.0 deg
            buttons: 0x20,
          ),
        );
        await tester.pump();
        expect(
          tester
              .widget<Text>(find.byKey(const Key('stylus_probe_buttons_value')))
              .data,
          '0x20',
        );

        tester.binding.handlePointerEvent(
          PointerDownEvent(
            pointer: 10,
            kind: PointerDeviceKind.stylus,
            position: padCenter,
            pressure: 0.72,
            pressureMin: 0.0,
            pressureMax: 1.0,
            tilt: math.pi / 6.0, // 30.0 deg
            orientation: math.pi / 2.0, // 90.0 deg
            buttons: 0x20,
          ),
        );
        await tester.pump();

        expect(
          tester
              .widget<Text>(find.byKey(const Key('stylus_probe_device_kind')))
              .data,
          'stylus',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('stylus_probe_pressure_value')),
              )
              .data,
          contains('0.72'),
        );
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byKey(const Key('stylus_probe_pressure_bar')),
              )
              .value,
          closeTo(0.72, 1e-6),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('stylus_probe_tilt_value')))
              .data,
          '30.0°',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('stylus_probe_orientation_value')),
              )
              .data,
          '90.0°',
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('stylus_probe_buttons_value')))
              .data,
          '0x20',
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('stylus_probe_buttons_flags')))
              .data,
          contains('0x20'),
        );

        tester.binding.handlePointerEvent(
          PointerUpEvent(
            pointer: 10,
            kind: PointerDeviceKind.stylus,
            position: padCenter,
            buttons: 0,
          ),
        );
        await tester.pump();

        // 2. Activate learning mode -> plain primary nib touch (0x01) MUST be ignored.
        final learnBtn = find.byKey(const Key('stylus_probe_learn_button'));
        await tester.ensureVisible(learnBtn);
        await tester.tap(learnBtn);
        await tester.pump();
        final activePadCenter = tester.getCenter(padFinder);

        tester.binding.handlePointerEvent(
          PointerDownEvent(
            pointer: 11,
            kind: PointerDeviceKind.stylus,
            position: activePadCenter,
            buttons: kPrimaryButton,
            pressure: 0.5,
          ),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(
            pointer: 11,
            kind: PointerDeviceKind.stylus,
            position: activePadCenter,
            buttons: 0,
          ),
        );
        await tester.pump();
        expect(savedBindings, isEmpty);

        // 3. Send custom non-primary bitmask (0x20 | kPrimaryButton = 0x21) ->
        //    sanitized to 0x20 and saved with confirmation banner.
        tester.binding.handlePointerEvent(
          PointerDownEvent(
            pointer: 12,
            kind: PointerDeviceKind.stylus,
            position: activePadCenter,
            buttons: 0x20 | kPrimaryButton,
            pressure: 0.6,
          ),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(
            pointer: 12,
            kind: PointerDeviceKind.stylus,
            position: activePadCenter,
            buttons: 0,
          ),
        );
        await tester.pump();

        expect(savedBindings.length, 1);
        expect(savedBindings.last.customButtonsMask, 0x20);
        expect(savedBindings.last.isCustom, isTrue);
        expect(
          find.byKey(const Key('stylus_probe_status_banner')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('stylus_probe_active_binding')),
              )
              .data,
          contains('0x20'),
        );

        // 4. Learn via hardware KeyDownEvent (e.g. F12 custom stylus key, not
        //    in built-in M16 defaults).
        await tester.ensureVisible(learnBtn);
        await tester.tap(learnBtn);
        await tester.pump();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.f12);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.f12);
        await tester.pump();

        expect(savedBindings.length, 2);
        expect(savedBindings.last.hasKeyBinding, isTrue);
        expect(
          savedBindings.last.customLogicalKeyId,
          LogicalKeyboardKey.f12.keyId,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('stylus_probe_last_key_value')),
              )
              .data,
          contains('logical:'),
        );

        // 5. Reset to default clears the binding cleanly.
        final resetBtn = find.byKey(const Key('stylus_probe_reset_button'));
        await tester.ensureVisible(resetBtn);
        await tester.tap(resetBtn);
        await tester.pump();

        expect(savedBindings.length, 3);
        expect(savedBindings.last, StylusButtonBinding.none);
      },
    );

    testWidgets(
      'SettingsDialog opens StylusProbeDialog and persists learned binding into editorToolProvider',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_settings_probe_'),
        );
        addTearDown(() => _deleteTempDirSafely(tempDir!));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return _wrapLocalized(SettingsDialog(onOpenBackups: () {}));
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final openProbeBtn = find.byKey(
          const Key('settings_open_stylus_probe_button'),
        );
        await tester.ensureVisible(openProbeBtn);
        await tester.tap(openProbeBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('stylus_probe_dialog')), findsOneWidget);

        final learnBtn = find.byKey(const Key('stylus_probe_learn_button'));
        await tester.ensureVisible(learnBtn);
        await tester.tap(learnBtn);
        await tester.pump();

        final padCenter = tester.getCenter(
          find.byKey(const Key('stylus_probe_test_pad')),
        );
        tester.binding.handlePointerEvent(
          PointerHoverEvent(
            pointer: 30,
            kind: PointerDeviceKind.stylus,
            position: padCenter,
            buttons: kSecondaryStylusButton,
          ),
        );
        await tester.pump();

        expect(
          container.read(editorToolProvider).stylusButtonBinding,
          StylusButtonBinding.tryFromPointerButtons(kSecondaryStylusButton),
        );

        await tester.tap(find.byKey(const Key('stylus_probe_done_button')));
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('settings_stylus_binding_status')),
              )
              .data,
          contains('0x04'),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Group 3: M16 Learned Stylus Button Latch Integration', () {
    test('custom learned pointer bitmask latches eraser & lasso in InputRouter while plain nib contact draws normally', () {
      const customMask = 0x20;
      final binding = StylusButtonBinding.tryFromPointerButtons(customMask)!;
      final harness = _StylusRouterHarness(
        toolState: EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          stylusSideButtonAction: StylusSideButtonAction.eraser,
          stylusButtonBinding: binding,
          eraserMode: EraserMode.wholeStroke,
          eraserRadius: 24.0,
          lassoMode: LassoMode.rectangular,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        ),
      );
      addTearDown(harness.dispose);
      final pageCtrl = harness.notebook.currentPage.canvasController;

      // 1. Plain nib touch (buttons == kPrimaryButton = 0x01) draws normally
      //    and NEVER triggers the side-button latch.
      harness.sendStylusStroke(
        startPage: const Offset(180, 220),
        endPage: const Offset(340, 220),
        buttons: kPrimaryButton,
      );
      expect(pageCtrl.document.strokeCount, 1);
      expect(harness.router.stylusSideButtonController.isLatched, isFalse);

      // 2. Holding learned bitmask (0x20 | kPrimaryButton) erases the stroke.
      harness.sendStylusStroke(
        startPage: const Offset(260, 170),
        endPage: const Offset(260, 270),
        buttons: customMask | kPrimaryButton,
      );
      expect(pageCtrl.document.strokeCount, 0);
      expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);

      // 3. Draw another stroke and test custom bitmask configured to Lasso.
      harness.toolState = harness.toolState.copyWith(
        stylusSideButtonAction: StylusSideButtonAction.lasso,
      );
      harness.sendStylusStroke(
        startPage: const Offset(180, 220),
        endPage: const Offset(320, 220),
        buttons: kPrimaryButton,
      );
      expect(pageCtrl.document.strokeCount, 1);

      harness.sendStylusStroke(
        startPage: const Offset(140, 180),
        endPage: const Offset(360, 260),
        buttons: customMask | kPrimaryButton,
      );
      expect(pageCtrl.hasLassoSelection, isTrue);
      expect(harness.toolState.activeMode, EditorActiveMode.fountainPen);
    });

    test('custom learned hardware key latches in StylusSideButtonController and TwoPageSpreadInputRouter, while default fallback stays intact when binding is none', () {
      final keyBinding = StylusButtonBinding.tryFromKeyIds(
        physicalKeyId: PhysicalKeyboardKey.f21.usbHidUsage,
        logicalKeyId: LogicalKeyboardKey.f21.keyId,
        label: 'F21',
      )!;
      final controller = StylusSideButtonController();
      addTearDown(controller.dispose);

      // Unbound F20 is NOT consumed when custom F21 binding is active.
      expect(
        controller.handleKeyEvent(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f20,
            logicalKey: LogicalKeyboardKey.f20,
            timeStamp: Duration(milliseconds: 10),
          ),
          configuredAction: StylusSideButtonAction.eraser,
          binding: keyBinding,
        ),
        isFalse,
      );
      expect(controller.isLatched, isFalse);

      // Learned F21 latches eraser and releases cleanly on KeyUp.
      expect(
        controller.handleKeyEvent(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f21,
            logicalKey: LogicalKeyboardKey.f21,
            timeStamp: Duration(milliseconds: 20),
          ),
          configuredAction: StylusSideButtonAction.eraser,
          binding: keyBinding,
        ),
        isTrue,
      );
      expect(controller.currentLatch, StylusSideButtonAction.eraser);

      expect(
        controller.handleKeyEvent(
          const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.f21,
            logicalKey: LogicalKeyboardKey.f21,
            timeStamp: Duration(milliseconds: 50),
          ),
          configuredAction: StylusSideButtonAction.eraser,
          binding: keyBinding,
        ),
        isTrue,
      );
      expect(controller.isLatched, isFalse);

      // Built-in default (binding == none) still latches on F20 & kSecondaryStylusButton.
      expect(
        controller.handleKeyEvent(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f20,
            logicalKey: LogicalKeyboardKey.f20,
            timeStamp: Duration(milliseconds: 70),
          ),
          configuredAction: StylusSideButtonAction.lasso,
          binding: StylusButtonBinding.none,
        ),
        isTrue,
      );
      expect(controller.currentLatch, StylusSideButtonAction.lasso);
      controller.clear();

      // TwoPageSpreadInputRouter respects custom pointer binding on hover/down.
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      notebook.addBlankPage();
      final zoomNotifier = ValueNotifier<double>(1.0);
      addTearDown(zoomNotifier.dispose);
      final camera = TwoPageSpreadCamera(
        zoomNotifier: zoomNotifier,
        onScheduleZoomUpdate: () {},
      );
      addTearDown(camera.dispose);
      final left = notebook.pages[0];
      camera.viewportSize = const Size(1200, 800);
      camera.spreadSize = Size(left.visualWidth, left.visualHeight);
      camera.leftSlot = PageSlot(
        index: 0,
        page: left,
        rect: Rect.fromLTWH(0, 0, left.visualWidth, left.visualHeight),
      );
      camera.fitSpreadToViewport(ignoreLock: true);

      final customMaskBinding = StylusButtonBinding.tryFromPointerButtons(
        0x40,
      )!;
      final spreadRouter = TwoPageSpreadInputRouter(
        camera: camera,
        readNotebook: () => notebook,
        readToolState: () => EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          stylusSideButtonAction: StylusSideButtonAction.eraser,
          stylusButtonBinding: customMaskBinding,
        ),
        readSelectedObjectId: () => null,
        readStylusSideButtonController: () => controller,
        onReturnToPreviousWritingTool: () {},
        onSelectObject: (_) {},
        readMultiFingerUndo: () => null,
        readMultiFingerRedo: () => null,
      );
      addTearDown(spreadRouter.dispose);

      spreadRouter.handlePointerHover(
        const PointerHoverEvent(
          pointer: 50,
          kind: PointerDeviceKind.stylus,
          position: Offset(400, 400),
          buttons: 0x40,
        ),
      );
      expect(controller.currentLatch, StylusSideButtonAction.eraser);
    });
  });

  group('Group 4: Backwards-Compatible Preferences Persistence', () {
    test('round-trips pointer & key StylusButtonBinding in EditorPreferencesStore and loads legacy preferences.json safely', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'ink_stylus_binding_prefs_',
      );
      addTearDown(() => _deleteTempDirSafely(tempDir));
      final dirs = AppDirectories(overrideRootDir: tempDir);
      final store = EditorPreferencesStore(directories: dirs);

      // 1. Legacy JSON without stylusButtonBinding loads cleanly with none.
      final prefFile = await dirs.preferencesFile();
      await prefFile.parent.create(recursive: true);
      await prefFile.writeAsString(
        jsonEncode(<String, Object?>{
          'version': 1,
          'activeMode': 'fountainPen',
          'stylusSideButtonAction': 'lasso',
          'palmCooldownMs': 900,
        }),
        flush: true,
      );

      final legacyLoaded = await store.load();
      expect(legacyLoaded.stylusSideButtonAction, StylusSideButtonAction.lasso);
      expect(legacyLoaded.stylusButtonBinding, StylusButtonBinding.none);
      expect(legacyLoaded.stylusButtonBinding.isCustom, isFalse);

      // 2. Round-trip pointer bitmask binding.
      final pointerBinding = StylusButtonBinding.tryFromPointerButtons(0x20)!;
      await store.save(
        legacyLoaded.copyWith(stylusButtonBinding: pointerBinding),
      );
      final reloadedPointer = await store.load();
      expect(reloadedPointer.stylusButtonBinding, pointerBinding);
      expect(reloadedPointer.stylusButtonBinding.customButtonsMask, 0x20);

      // 3. Round-trip hardware key binding.
      final keyBinding = StylusButtonBinding.tryFromKeyIds(
        physicalKeyId: 0x00070070,
        logicalKeyId: 0x00100000815,
        label: 'F21',
      )!;
      await store.save(
        reloadedPointer.copyWith(stylusButtonBinding: keyBinding),
      );
      final reloadedKey = await store.load();
      expect(reloadedKey.stylusButtonBinding, keyBinding);
      expect(reloadedKey.stylusButtonBinding.customPhysicalKeyId, 0x00070070);
      expect(reloadedKey.stylusButtonBinding.customLogicalKeyId, 0x00100000815);
      expect(reloadedKey.stylusButtonBinding.label, 'F21');

      // 4. Primary-contact-only mask (0x01) in JSON is sanitized out to none.
      expect(
        StylusButtonBinding.fromJson(<String, Object?>{
          'customButtonsMask': kPrimaryButton,
          'label': 'BAD',
        }),
        StylusButtonBinding.none,
      );
      expect(
        StylusButtonBinding.fromJson('not-a-map'),
        StylusButtonBinding.none,
      );
    });
  });
}
