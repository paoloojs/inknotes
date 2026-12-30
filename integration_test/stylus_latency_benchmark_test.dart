// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/diagnostics/stylus_latency_tracker.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_card_layers.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_notebook_dialog.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/e2e_harness.dart';

/// Reproducible stylus pen-to-frame latency baseline harness.
///
/// Runs against the real [EditorScreen] with the default zero-lag ink pipeline
/// (`streamline = 0.0`, zero modifications to `lib/core/ink_engine/pipeline/`):
///   1. Warm-up strokes (discarded to stabilize JIT, shader cache, and layout).
///   2. Scenario A: 12 short cursive-like stylus strokes @ 120 Hz cadence.
///   3. Scenario B: 1 long continuous 600-point stylus stroke exercising
///      O(1) incremental live chunk baking (`chunkSamples = 32`).
///
/// Run on Windows:
///   flutter test integration_test/stylus_latency_benchmark_test.dart -d windows
/// Run on Android:
///   `flutter test integration_test/stylus_latency_benchmark_test.dart -d <device>`
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late E2eSandbox sandbox;

  setUp(() async {
    sandbox = await E2eSandbox.create('latency_');
  });

  tearDown(() async {
    await sandbox.dispose();
  });

  testWidgets('Stylus pen-to-frame latency baseline (streamline = 0.0)', (
    WidgetTester tester,
  ) async {
    await pumpInkNotesApp(tester, sandbox: sandbox);

    // Create and open a fresh standard notebook.
    final fab = find.byKey(const Key('speed_dial_fab_button'));
    await pumpUntilFound(tester, fab);
    await tester.tap(fab);
    await tester.pump(const Duration(milliseconds: 220));

    final newNotebookPill = find.byKey(const Key('speed_dial_new_notebook'));
    await pumpUntilFound(tester, newNotebookPill);
    await tester.tap(newNotebookPill);
    await pumpUntilFound(tester, find.byType(CreateNotebookDialog));

    final createBtn = find.descendant(
      of: find.byType(CreateNotebookDialog),
      matching: find.byType(FilledButton),
    );
    await tester.tap(createBtn);

    await pumpUntilFound(tester, find.byType(EditorScreen));
    await pumpUntilFound(tester, find.byType(PageCanvasView));
    await pumpUntilFound(tester, find.byType(PageCardLayers));
    await tester.pump(const Duration(milliseconds: 250));

    final pageRect = tester.getRect(find.byType(PageCardLayers).first);

    // Warm-up (discarded): compile shaders and warm up the incremental builder.
    for (var w = 0; w < 3; w++) {
      await _emitTimedStylusStroke(
        tester,
        pageRect: pageRect,
        pointerId: 500 + w,
        pointsCount: 40,
        rowFraction: 0.16 + w * 0.03,
      );
    }
    await tester.pump(const Duration(milliseconds: 200));

    final tracker = StylusLatencyTracker(maxSamples: 4096);
    tracker.start();
    try {
      // Scenario A: 12 short cursive strokes @ 120 Hz (~8.33 ms spacing).
      for (var s = 0; s < 12; s++) {
        await _emitTimedStylusStroke(
          tester,
          pageRect: pageRect,
          pointerId: 600 + s,
          pointsCount: 36,
          rowFraction: 0.28 + (s % 6) * 0.055,
          waveCycles: 3.5,
        );
      }
      await _drainFrameTimings(tester);
      final shortReport = tracker.buildReport(
        scenario:
            'Short Cursive Strokes (12 x 36 pts @ 120 Hz, streamline=0.0)',
      );

      // Scenario B: 1 continuous 600-point stroke exercising live chunk baking.
      tracker.reset();
      await _emitTimedStylusStroke(
        tester,
        pageRect: pageRect,
        pointerId: 700,
        pointsCount: 600,
        rowFraction: 0.68,
        waveCycles: 12.0,
        amplitudePx: 26.0,
      );
      await _drainFrameTimings(tester);
      final longReport = tracker.buildReport(
        scenario:
            'Continuous Long Stroke (600 pts @ 120 Hz, live chunk baking)',
      );

      debugPrint('=== INKNOTES STYLUS LATENCY BASELINE ===');
      debugPrint(shortReport.toMarkdownTable());
      debugPrint(longReport.toMarkdownTable());
      debugPrint('=== JSON SUMMARY ===');
      debugPrint(shortReport.toJsonString());
      debugPrint(longReport.toJsonString());

      expect(shortReport.pointerEvents, greaterThanOrEqualTo(400));
      expect(shortReport.sampleCount, greaterThan(0));
      expect(longReport.pointerEvents, greaterThanOrEqualTo(550));
      expect(longReport.sampleCount, greaterThan(0));

      final canvasState = tester.state<PageCanvasViewState>(
        find.byType(PageCanvasView),
      );
      expect(
        canvasState
            .widget
            .notebookController
            .currentPage
            .canvasController
            .document
            .strokeCount,
        greaterThanOrEqualTo(16),
      );
    } finally {
      tracker.stop();
      await unmountInkNotesApp(tester);
    }
  });
}

Future<void> _emitTimedStylusStroke(
  WidgetTester tester, {
  required Rect pageRect,
  required int pointerId,
  required int pointsCount,
  required double rowFraction,
  double waveCycles = 2.0,
  double amplitudePx = 14.0,
}) async {
  Offset pointAt(double t) {
    final x = pageRect.left + pageRect.width * (0.14 + 0.72 * t);
    final y =
        pageRect.top +
        pageRect.height * rowFraction +
        amplitudePx * math.sin(t * math.pi * 2.0 * waveCycles);
    return Offset(x, y);
  }

  // Single monotonic timestamp origin across Added/Down/Move/Up/Removed so
  // velocity/One-Euro timing deltas are strictly monotonic and consistent.
  const stepMicros = 8333;
  final baseMicros = DateTime.now().microsecondsSinceEpoch;
  final start = pointAt(0.0);

  await tester.sendEventToBinding(
    PointerAddedEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      position: start,
      timeStamp: Duration(microseconds: baseMicros),
    ),
  );
  await tester.sendEventToBinding(
    PointerDownEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      buttons: kPrimaryButton,
      position: start,
      pressure: 0.40,
      pressureMin: 0.0,
      pressureMax: 1.0,
      timeStamp: Duration(microseconds: baseMicros + 4000),
    ),
  );
  await tester.pump(const Duration(milliseconds: 8));

  var prev = start;
  for (var i = 1; i < pointsCount; i++) {
    final t = i / (pointsCount - 1);
    final next = pointAt(t);
    final pressure = (0.28 + 0.62 * (0.5 + 0.5 * math.sin(t * math.pi * 5.0)))
        .clamp(0.15, 0.95);
    await tester.sendEventToBinding(
      PointerMoveEvent(
        pointer: pointerId,
        device: pointerId,
        kind: PointerDeviceKind.stylus,
        buttons: kPrimaryButton,
        position: next,
        delta: next - prev,
        pressure: pressure,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: baseMicros + (i + 1) * stepMicros),
      ),
    );
    prev = next;
    // Pump a frame every ~2 events (60 Hz) to mirror real 120 Hz digitizer
    // coalescing onto a 60 Hz display refresh cadence.
    if (i % 2 == 0) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  await tester.sendEventToBinding(
    PointerUpEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      position: prev,
      pressure: 0.0,
      pressureMin: 0.0,
      pressureMax: 1.0,
      timeStamp: Duration(
        microseconds: baseMicros + (pointsCount + 1) * stepMicros,
      ),
    ),
  );
  await tester.sendEventToBinding(
    PointerRemovedEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      position: prev,
      timeStamp: Duration(
        microseconds: baseMicros + (pointsCount + 2) * stepMicros,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 24));
}

Future<void> _drainFrameTimings(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 32));
  }
}
