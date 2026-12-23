// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
// ignore_for_file: avoid_print

import 'dart:math' as math;

import 'package:ink_notes/core/ink_engine/ink_engine.dart';

import '../test/legacy/legacy_outline_builder.dart';

/// T4 Micro-Benchmark (standalone script, not a CI test):
/// Simulates 1000 `updatePointer` events at 120 Hz for both the legacy
/// sublist-baking approach and the new stateful `IncrementalStrokeOutlineBuilder`
/// across `chunkSamples` = 32, 64, and 128.
///
/// Run with:
///   dart run tool/benchmark_incremental_outline.dart
void main() {
  const style = StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 3.0,
    smoothing: 0.35,
    streamline: 0.0,
    pressureSensitivity: 0.72,
  );

  const eventCount = 1000;
  final rawPoints = List<StrokePoint>.generate(eventCount, (i) {
    final t = i / (eventCount - 1);
    return StrokePoint(
      x: 300.0 + 230.0 * math.sin(t * math.pi * 6.0),
      y: 60.0 + t * 680.0 + 24.0 * math.sin(t * math.pi * 16.0),
      pressure: (0.18 + 0.74 * (0.5 + 0.5 * math.sin(t * math.pi * 11.0)))
          .clamp(0.10, 0.98),
      timestampMicros: i * 8333,
    );
  });

  // Pre-filter once to match exact CanvasController input stream.
  final filter = StrokeInputFilter(
    style: style,
    hasHardwarePressure: true,
    minDistance: 0.5,
  );
  final stream = <StrokePoint>[];
  for (var i = 0; i < rawPoints.length; i++) {
    final pt = filter.push(rawPoints[i], forceAccept: i == 0);
    if (pt != null) stream.add(pt);
  }

  // Legacy sublist-bake simulation (old CanvasController: trigger=56, keep=20, overlap=14).
  ({double usPerEvent, int bakes, int totalTailVerts}) runLegacy({
    required int paintEveryN,
  }) {
    const triggerTail = 56;
    const keepTail = 20;
    const overlap = 14;

    final sw = Stopwatch()..start();
    final active = <StrokePoint>[];
    final baked = <StrokeOutline>[];
    var bakedEnd = 0;
    var tailVerts = 0;

    for (var i = 0; i < stream.length; i++) {
      active.add(stream[i]);
      if (active.length - bakedEnd >= triggerTail) {
        final sliceStart = baked.isEmpty ? 0 : math.max(0, bakedEnd - overlap);
        final sliceEnd = active.length - keepTail;
        if (sliceEnd - sliceStart >= 8) {
          baked.add(
            LegacyStrokeOutlineBuilder.build(
              active.sublist(sliceStart, sliceEnd),
              style,
            ),
          );
          bakedEnd = sliceEnd;
        }
      }
      if (i % paintEveryN == 0 || i == stream.length - 1) {
        final tailStart = baked.isEmpty ? 0 : math.max(0, bakedEnd - overlap);
        final tailPts = tailStart == 0 ? active : active.sublist(tailStart);
        final outline = LegacyStrokeOutlineBuilder.build(tailPts, style);
        tailVerts += outline.polygon.length;
      }
    }
    sw.stop();
    return (
      usPerEvent: sw.elapsedMicroseconds / stream.length,
      bakes: baked.length,
      totalTailVerts: tailVerts,
    );
  }

  // New IncrementalStrokeOutlineBuilder simulation.
  ({double usPerEvent, int bakes, int totalChunkRewalks, int totalTailVerts})
  runIncremental({required int chunkSamples, required int paintEveryN}) {
    final sw = Stopwatch()..start();
    final builder = IncrementalStrokeOutlineBuilder(
      style,
      chunkSamples: chunkSamples,
    );
    var lastVersion = 0;
    var chunkRewalks = 0;
    var tailVerts = 0;

    for (var i = 0; i < stream.length; i++) {
      builder.add(stream[i]);
      if (i % paintEveryN == 0 || i == stream.length - 1) {
        if (builder.settledVersion != lastVersion) {
          // Simulate re-recording the cached Picture over all finalized chunks.
          for (final c in builder.finalizedChunks) {
            chunkRewalks += c.left.length + c.right.length;
          }
          lastVersion = builder.settledVersion;
        }
        final outline = builder.tail();
        tailVerts += outline.polygon.length;
      }
    }
    sw.stop();
    return (
      usPerEvent: sw.elapsedMicroseconds / stream.length,
      bakes: builder.settledVersion,
      totalChunkRewalks: chunkRewalks,
      totalTailVerts: tailVerts,
    );
  }

  // Warm up JIT.
  for (var w = 0; w < 3; w++) {
    runLegacy(paintEveryN: 2);
    runIncremental(chunkSamples: 32, paintEveryN: 2);
  }

  print(
    '=== T4 Benchmark: ${stream.length} accepted updatePointer events (from $eventCount raw @ 120 Hz) ===',
  );

  for (final paintEveryN in const <int>[2, 1]) {
    final cadenceLabel = paintEveryN == 2
        ? '60 Hz paint (every 2 events, lazy activeOutline)'
        : '120 Hz paint (every event)';
    print('\n--- Cadence: $cadenceLabel ---');

    const trials = 10;
    var legacySum = 0.0;
    var legacyBakes = 0;
    for (var t = 0; t < trials; t++) {
      final r = runLegacy(paintEveryN: paintEveryN);
      legacySum += r.usPerEvent;
      legacyBakes = r.bakes;
    }
    print(
      'Legacy sublist-bake:                 '
      '${(legacySum / trials).toStringAsFixed(1)} us/event '
      '(bakes=$legacyBakes)',
    );

    for (final cs in const <int>[32, 64, 128, 256]) {
      var sum = 0.0;
      var bakes = 0;
      var rewalks = 0;
      var tailVerts = 0;
      for (var t = 0; t < trials; t++) {
        final r = runIncremental(chunkSamples: cs, paintEveryN: paintEveryN);
        sum += r.usPerEvent;
        bakes = r.bakes;
        rewalks = r.totalChunkRewalks;
        tailVerts = r.totalTailVerts;
      }
      print(
        'Incremental (chunkSamples=${cs.toString().padLeft(3)}):      '
        '${(sum / trials).toStringAsFixed(1)} us/event '
        '(${((sum / trials) * paintEveryN).toStringAsFixed(1)} us/frame, '
        'bakes=$bakes, rewalkVerts=$rewalks, tailVerts=$tailVerts)',
      );
    }
  }

  // T6: finish() benchmark on a 5000-point stroke.
  const longCount = 5000;
  final rawLong = List<StrokePoint>.generate(longCount, (i) {
    final t = i / (longCount - 1);
    return StrokePoint(
      x: 300.0 + 230.0 * math.sin(t * math.pi * 24.0),
      y: 60.0 + t * 2400.0 + 24.0 * math.sin(t * math.pi * 64.0),
      pressure: (0.18 + 0.74 * (0.5 + 0.5 * math.sin(t * math.pi * 41.0)))
          .clamp(0.10, 0.98),
      timestampMicros: i * 8333,
    );
  });
  final longFilter = StrokeInputFilter(
    style: style,
    hasHardwarePressure: true,
    minDistance: 0.5,
  );
  final longStream = <StrokePoint>[];
  for (var i = 0; i < rawLong.length; i++) {
    final pt = longFilter.push(rawLong[i], forceAccept: i == 0);
    if (pt != null) longStream.add(pt);
  }

  print(
    '\n=== T6 Benchmark: finish() on ${longStream.length}-point stroke (from $longCount raw) ===',
  );
  const longTrials = 10;

  // Warm-up.
  {
    final b = IncrementalStrokeOutlineBuilder(style);
    for (final p in longStream) {
      b.add(p);
    }
    b.finish();
    LegacyStrokeOutlineBuilder.build(longStream, style);
  }

  var legacyBuildUs = 0.0;
  var incFinishOnlyUs = 0.0;
  var incTotalUs = 0.0;
  var polyVerts = 0;

  for (var t = 0; t < longTrials; t++) {
    final swLegacy = Stopwatch()..start();
    LegacyStrokeOutlineBuilder.build(longStream, style);
    swLegacy.stop();
    legacyBuildUs += swLegacy.elapsedMicroseconds;

    final swTotal = Stopwatch()..start();
    final builder = IncrementalStrokeOutlineBuilder(style);
    for (final p in longStream) {
      builder.add(p);
    }
    final swFinish = Stopwatch()..start();
    final outline = builder.finish();
    swFinish.stop();
    swTotal.stop();

    incFinishOnlyUs += swFinish.elapsedMicroseconds;
    incTotalUs += swTotal.elapsedMicroseconds;
    polyVerts = outline.polygon.length;
  }

  print(
    'Legacy build(5000 pts):              '
    '${(legacyBuildUs / longTrials / 1000.0).toStringAsFixed(2)} ms '
    '(${(legacyBuildUs / longTrials).toStringAsFixed(0)} us)',
  );
  print(
    'Incremental finish() only (5000 pts):'
    '${(incFinishOnlyUs / longTrials / 1000.0).toStringAsFixed(2)} ms '
    '(${(incFinishOnlyUs / longTrials).toStringAsFixed(0)} us, polygon=$polyVerts verts)',
  );
  print(
    'Incremental add-all + finish():      '
    '${(incTotalUs / longTrials / 1000.0).toStringAsFixed(2)} ms '
    '(${(incTotalUs / longTrials).toStringAsFixed(0)} us)',
  );
}
