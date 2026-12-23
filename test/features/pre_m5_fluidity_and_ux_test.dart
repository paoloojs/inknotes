// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Pre-M5 ink fluidity & ergonomics improvements', () {
    test(
      'EditorToolState defaults to zero-lag streamline and opt-in diagnostics',
      () {
        const defaults = EditorToolState();
        expect(defaults.streamline, equals(0.0));
        expect(defaults.showDiagnostics, isFalse);
      },
    );

    test('CanvasController skips diagnostics updates during PointerMove when unobserved and throttles >= 100ms when observed', () {
      final controller = CanvasController();
      addTearDown(controller.dispose);
      const toolState = EditorToolState();

      // 1. Unobserved: 120Hz moves do not mutate diagnostics.lastPressure.
      controller.startPointer(
        pointerId: 1,
        pagePos: const Vec2(20, 20),
        pressure: 0.4,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 0,
        kind: PointerDeviceKind.stylus,
        toolState: toolState,
      );
      expect(controller.diagnostics.value.lastPressure, closeTo(0.4, 1e-6));

      for (var i = 1; i <= 20; i++) {
        controller.updatePointer(
          pointerId: 1,
          pagePos: Vec2(20.0 + i * 3.0, 20.0),
          pressure: 0.9,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: i * 8333, // 120Hz
          kind: PointerDeviceKind.stylus,
        );
      }
      // Still at startPointer pressure because nobody is observing diagnostics.
      expect(controller.diagnostics.value.lastPressure, closeTo(0.4, 1e-6));

      controller.endPointer(
        pointerId: 1,
        pagePos: const Vec2(85, 20),
        pressure: 0.9,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 180000,
      );

      // 2. Observed: throttled to >= 100ms (max 10Hz) instead of 120Hz.
      var notifications = 0;
      void listener() => notifications++;
      controller.diagnostics.addListener(listener);
      addTearDown(() => controller.diagnostics.removeListener(listener));

      controller.startPointer(
        pointerId: 2,
        pagePos: const Vec2(20, 40),
        pressure: 0.3,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000000,
        kind: PointerDeviceKind.stylus,
        toolState: toolState,
      );
      expect(notifications, equals(1));

      // 12 moves at 120Hz (~100ms total): should trigger at most 1 throttled update.
      for (var i = 1; i <= 12; i++) {
        controller.updatePointer(
          pointerId: 2,
          pagePos: Vec2(20.0 + i * 3.0, 40.0),
          pressure: 0.3 + i * 0.04,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 1000000 + i * 8333,
          kind: PointerDeviceKind.stylus,
        );
      }
      expect(notifications, lessThanOrEqualTo(2));

      // Move after >= 100ms elapsed MUST update.
      controller.updatePointer(
        pointerId: 2,
        pagePos: const Vec2(70, 40),
        pressure: 0.85,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1220000,
        kind: PointerDeviceKind.stylus,
      );
      expect(controller.diagnostics.value.lastPressure, closeTo(0.85, 1e-6));
    });

    test('ViewportController.resetZoomInPlace preserves center anchor and pinchZoom freezes focal drift at scale limits', () {
      final notebook = NotebookEditorController();
      addTearDown(notebook.dispose);
      final viewport = ViewportController(
        currentPageIndexProvider: () => notebook.currentPageIndex,
        onActivePageChanged: notebook.setCurrentPageIndexFromScroll,
      );
      addTearDown(viewport.dispose);
      viewport.updateViewportSize(const Size(1000, 800));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      // Zoom in and pan away slightly, then resetZoomInPlace -> scale becomes 1.0
      // while the strip point at viewport center remains anchored.
      viewport.zoomBy(1.8);
      viewport.panBy(const Offset(-40, -60));
      final centerBefore = viewport.viewportToStrip(const Offset(500, 400));
      viewport.resetZoomInPlace();
      expect(viewport.scale, closeTo(1.0, 1e-4));
      final centerAfter = viewport.viewportToStrip(const Offset(500, 400));
      expect((centerAfter - centerBefore).distance, lessThan(1.0));

      // Pinch inward past minScale -> focal drift freezes when actively pinching.
      viewport.zoomBy(0.1); // clamp to minScale
      expect(viewport.scale, closeTo(ViewportController.minScale, 1e-4));
      final panAtMin = viewport.panOffset;
      viewport.pinchZoom(
        prevCenter: const Offset(500, 400),
        nextCenter: const Offset(560, 430),
        scaleDelta: 0.88,
      );
      expect(viewport.scale, closeTo(ViewportController.minScale, 1e-4));
      expect(viewport.panOffset, equals(panAtMin));

      // Pure 2-finger pan at minScale (scaleDelta == 1.0) still pans smoothly.
      viewport.pinchZoom(
        prevCenter: const Offset(500, 400),
        nextCenter: const Offset(530, 420),
        scaleDelta: 1.0,
      );
      expect(viewport.panOffset.dx, greaterThan(panAtMin.dx));

      // Pinch outward past maxScale -> focal drift freezes when actively pinching.
      viewport.zoomBy(20.0); // clamp to maxScale
      expect(viewport.scale, closeTo(ViewportController.maxScale, 1e-4));
      final panAtMax = viewport.panOffset;
      viewport.pinchZoom(
        prevCenter: const Offset(500, 400),
        nextCenter: const Offset(450, 360),
        scaleDelta: 1.12,
      );
      expect(viewport.scale, closeTo(ViewportController.maxScale, 1e-4));
      expect(viewport.panOffset, equals(panAtMax));
    });

    testWidgets(
      'EditorScreen renders floating zoom pill, 5 pen thickness presets, and isolated ink/image layers',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          const ProviderScope(child: InkNotesApp(home: EditorScreen())),
        );
        await tester.pumpAndSettle();

        // 1. Floating zoom pill visible, zoom in and reset to 100% in-place.
        expect(find.byKey(const Key('floating_zoom_pill')), findsOneWidget);
        await tester.tap(find.byKey(const Key('zoom_in_button')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('zoom_percentage_button')));
        await tester.pump();
        expect(find.text('100%'), findsOneWidget);

        // 2. Layer stack contains PageImageRasterLayer and split ink/highlighter painters
        //    with RepaintBoundary around PageObjectsLayer & ActiveOverlayPainter.
        expect(find.byType(PageImageRasterLayer), findsOneWidget);
        final customPaints = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((cp) => cp.painter)
            .toList();
        expect(customPaints.whereType<ActiveHighlighterPainter>().length, 1);
        expect(
          customPaints
              .whereType<CommittedInkPainter>()
              .map((p) => p.layer)
              .toSet(),
          containsAll(<CommittedInkLayer>{
            CommittedInkLayer.highlightersOnly,
            CommittedInkLayer.pensOnly,
          }),
        );
        final activeOverlay = customPaints
            .whereType<ActiveOverlayPainter>()
            .single;
        expect(activeOverlay.includeHighlighter, isFalse);

        // 3. Open Pen 1 popover and tap one-tap thickness preset chip (5pt).
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_1')));
        await tester.pumpAndSettle();
        for (final label in const ['1.5', '3', '5', '8', '14']) {
          expect(
            find.byKey(ValueKey('pen_width_preset_$label')),
            findsOneWidget,
          );
        }
        await tester.tap(find.byKey(const ValueKey('pen_width_preset_5')));
        await tester.pumpAndSettle();
        expect(find.text('5.0 pt'), findsOneWidget);
      },
    );
  });
}
