// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:ui' show FrameTiming, PointerDeviceKind;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/diagnostics/stylus_latency_tracker.dart';

FrameTiming _makeTiming({
  required int vsyncStartUs,
  required int buildStartUs,
  required int buildFinishUs,
  required int rasterStartUs,
  required int rasterFinishUs,
}) => FrameTiming(
  vsyncStart: vsyncStartUs,
  buildStart: buildStartUs,
  buildFinish: buildFinishUs,
  rasterStart: rasterStartUs,
  rasterFinish: rasterFinishUs,
  rasterFinishWallTime: rasterFinishUs,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LatencyMetricStats', () {
    test('returns zeros when sample list is empty', () {
      final stats = LatencyMetricStats.fromMicros(const <int>[]);
      expect(stats.p50Ms, 0.0);
      expect(stats.p95Ms, 0.0);
      expect(stats.p99Ms, 0.0);
      expect(stats.maxMs, 0.0);
      expect(stats.meanMs, 0.0);
    });

    test('computes interpolated p50, p95, p99, max, and mean accurately', () {
      // 101 evenly spaced samples: 0 ms .. 100 ms (step 1000 us).
      final micros = List<int>.generate(101, (i) => i * 1000);
      final stats = LatencyMetricStats.fromMicros(micros);

      expect(stats.p50Ms, closeTo(50.0, 1e-6));
      expect(stats.p95Ms, closeTo(95.0, 1e-6));
      expect(stats.p99Ms, closeTo(99.0, 1e-6));
      expect(stats.maxMs, closeTo(100.0, 1e-6));
      expect(stats.meanMs, closeTo(50.0, 1e-6));
    });
  });

  group('StylusLatencyTracker', () {
    testWidgets(
      'is inactive by default, idempotent on start/stop, and leaks no listeners',
      (WidgetTester tester) async {
        const fakeClockUs = 1000;
        final tracker = StylusLatencyTracker(
          monotonicMicrosProvider: () => fakeClockUs,
        );

        expect(tracker.isRunning, isFalse);

        // Events while stopped must be ignored completely.
        tracker.handlePointerEvent(
          const PointerDownEvent(
            pointer: 1,
            kind: PointerDeviceKind.stylus,
            position: Offset(20, 20),
          ),
        );
        expect(tracker.totalPointerEvents, 0);
        expect(tracker.sampleCount, 0);

        // Double start & double stop must be safe and idempotent.
        tracker.start();
        tracker.start();
        expect(tracker.isRunning, isTrue);

        // Touch events are filtered out when tracking stylus only.
        tracker.handlePointerEvent(
          const PointerDownEvent(
            pointer: 2,
            kind: PointerDeviceKind.touch,
            position: Offset(20, 20),
          ),
        );
        expect(tracker.totalPointerEvents, 0);

        tracker.stop();
        tracker.stop();
        expect(tracker.isRunning, isFalse);

        // Post-stop global pointer events must not be counted.
        await tester.sendEventToBinding(
          const PointerDownEvent(
            pointer: 3,
            kind: PointerDeviceKind.stylus,
            position: Offset(40, 40),
          ),
        );
        expect(tracker.totalPointerEvents, 0);
      },
    );

    testWidgets(
      'pairs monotonic pointerToBuildFinish with FrameTiming deltas and enforces ring buffer cap',
      (WidgetTester tester) async {
        var fakeClockUs = 10000;
        final tracker = StylusLatencyTracker(
          maxSamples: 3,
          monotonicMicrosProvider: () => fakeClockUs,
        );
        tracker.start();
        addTearDown(tracker.stop);

        for (var i = 0; i < 5; i++) {
          fakeClockUs = 100000 + i * 20000;
          tracker.handlePointerEvent(
            PointerMoveEvent(
              pointer: 10,
              kind: PointerDeviceKind.stylus,
              position: Offset(10.0 + i * 5.0, 20.0),
            ),
          );
          // Simulate 2.5 ms + i*1 ms from pointer event to end of build/paint.
          fakeClockUs += 2500 + i * 1000;
          tester.binding.scheduleFrame();
          await tester.pump();

          // Deliver a FrameTiming with distinct monotonic clock domain values.
          final vsyncStart = 5000000 + i * 16667;
          final buildStart = vsyncStart + 1000; // 1.0 ms vsyncOverhead
          final buildFinish = buildStart + 3000; // 3.0 ms build
          final rasterStart = buildFinish + 500;
          final rasterFinish =
              rasterStart + (i == 4 ? 14000 : 4000); // last frame > 16.67 ms
          tracker.handleFrameTimings(<FrameTiming>[
            _makeTiming(
              vsyncStartUs: vsyncStart,
              buildStartUs: buildStart,
              buildFinishUs: buildFinish,
              rasterStartUs: rasterStart,
              rasterFinishUs: rasterFinish,
            ),
          ]);
        }

        // Ring buffer must cap at maxSamples = 3 (retaining frames i=2, 3, 4).
        expect(tracker.sampleCount, 3);
        expect(tracker.totalPointerEvents, 5);

        final samples = tracker.samples;
        // Frame i=2: pointerToBuildFinish = 4.5 ms, buildFinish->rasterFinish = 4.5 ms -> 9.0 ms.
        expect(samples[0].pointerToBuildFinishUs, 4500);
        expect(samples[0].pointerToRasterFinishUs, 9000);
        expect(samples[0].vsyncOverheadUs, 1000);
        expect(samples[0].buildUs, 3000);
        expect(samples[0].rasterUs, 4000);

        // Frame i=4: totalSpan = 1 + 3 + 0.5 + 14 = 18.5 ms (> 16.67 ms jank).
        expect(samples[2].totalSpanUs, 18500);
        expect(samples[2].pointerToBuildFinishUs, 6500);
        expect(samples[2].pointerToRasterFinishUs, 21000);

        final report = tracker.buildReport(scenario: 'unit_ring_buffer');
        expect(report.sampleCount, 3);
        expect(report.pointerEvents, 5);
        expect(report.jankFrames60Hz, 1);
        expect(report.jankFrames120Hz, 3);

        // Verify JSON and Markdown outputs are well-formed.
        final decoded =
            jsonDecode(report.toJsonString()) as Map<String, Object?>;
        expect(decoded['scenario'], 'unit_ring_buffer');
        expect(decoded['sampleCount'], 3);
        final md = report.toMarkdownTable();
        expect(md, contains('### Scenario: unit_ring_buffer'));
        expect(md, contains('| pointerToRasterFinish |'));
        expect(md, contains('| totalSpan |'));

        tracker.reset();
        expect(tracker.sampleCount, 0);
        expect(tracker.totalPointerEvents, 0);
      },
    );
  });
}
