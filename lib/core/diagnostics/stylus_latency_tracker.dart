// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming, PointerDeviceKind;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';

/// Single active-stylus frame timing measurement collected by
/// [StylusLatencyTracker].
///
/// All durations are computed strictly within their own monotonic clock domain:
/// - [vsyncOverheadUs], [buildUs], [rasterUs], and [totalSpanUs] come directly
///   from Flutter's monotonic [FrameTiming].
/// - [pointerToBuildFinishUs] is measured via a single monotonic [Stopwatch]
///   between the earliest stylus pointer event received for the frame and the
///   end of that frame's build/layout/paint phase (`addPostFrameCallback`).
/// - [pointerToRasterFinishUs] adds the same-clock [FrameTiming] delta
///   `max(0, rasterFinish - buildFinish)` to [pointerToBuildFinishUs], avoiding
///   any cross-clock subtraction against `DateTime.now()`.
final class StylusLatencySample {
  const StylusLatencySample({
    required this.vsyncOverheadUs,
    required this.buildUs,
    required this.rasterUs,
    required this.totalSpanUs,
    required this.pointerToBuildFinishUs,
    required this.pointerToRasterFinishUs,
    required this.pointerEventsInFrame,
  });

  final int vsyncOverheadUs;
  final int buildUs;
  final int rasterUs;
  final int totalSpanUs;
  final int pointerToBuildFinishUs;
  final int pointerToRasterFinishUs;
  final int pointerEventsInFrame;

  double get vsyncOverheadMs => vsyncOverheadUs / 1000.0;
  double get buildMs => buildUs / 1000.0;
  double get rasterMs => rasterUs / 1000.0;
  double get totalSpanMs => totalSpanUs / 1000.0;
  double get pointerToBuildFinishMs => pointerToBuildFinishUs / 1000.0;
  double get pointerToRasterFinishMs => pointerToRasterFinishUs / 1000.0;
}

/// Percentile summary (in milliseconds) for one latency metric.
final class LatencyMetricStats {
  const LatencyMetricStats({
    required this.p50Ms,
    required this.p95Ms,
    required this.p99Ms,
    required this.maxMs,
    required this.meanMs,
  });

  static const LatencyMetricStats zero = LatencyMetricStats(
    p50Ms: 0.0,
    p95Ms: 0.0,
    p99Ms: 0.0,
    maxMs: 0.0,
    meanMs: 0.0,
  );

  final double p50Ms;
  final double p95Ms;
  final double p99Ms;
  final double maxMs;
  final double meanMs;

  /// Computes nearest-rank interpolated percentiles from raw microsecond values.
  static LatencyMetricStats fromMicros(List<int> micros) {
    if (micros.isEmpty) return zero;
    final sorted = List<int>.of(micros)..sort();
    var sum = 0;
    for (final v in sorted) {
      sum += v;
    }
    return LatencyMetricStats(
      p50Ms: _percentile(sorted, 0.50) / 1000.0,
      p95Ms: _percentile(sorted, 0.95) / 1000.0,
      p99Ms: _percentile(sorted, 0.99) / 1000.0,
      maxMs: sorted.last / 1000.0,
      meanMs: (sum / sorted.length) / 1000.0,
    );
  }

  static double _percentile(List<int> sorted, double q) {
    if (sorted.length == 1) return sorted.first.toDouble();
    final rank = q.clamp(0.0, 1.0) * (sorted.length - 1);
    final lower = rank.floor();
    final upper = rank.ceil();
    if (lower == upper) return sorted[lower].toDouble();
    final weight = rank - lower;
    return sorted[lower] * (1.0 - weight) + sorted[upper] * weight;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'p50Ms': _round2(p50Ms),
    'p95Ms': _round2(p95Ms),
    'p99Ms': _round2(p99Ms),
    'maxMs': _round2(maxMs),
    'meanMs': _round2(meanMs),
  };

  static double _round2(double value) =>
      (value * 100.0).roundToDouble() / 100.0;
}

/// Aggregated latency report produced by [StylusLatencyTracker.buildReport].
final class StylusLatencyReport {
  const StylusLatencyReport({
    required this.scenario,
    required this.sampleCount,
    required this.pointerEvents,
    required this.jankFrames60Hz,
    required this.jankFrames120Hz,
    required this.vsyncOverhead,
    required this.build,
    required this.raster,
    required this.totalSpan,
    required this.pointerToBuildFinish,
    required this.pointerToRasterFinish,
  });

  /// Frame budget thresholds in microseconds (60 Hz = 16.67 ms, 120 Hz = 8.33 ms).
  static const int budget60HzUs = 16670;
  static const int budget120HzUs = 8330;

  final String scenario;
  final int sampleCount;
  final int pointerEvents;
  final int jankFrames60Hz;
  final int jankFrames120Hz;
  final LatencyMetricStats vsyncOverhead;
  final LatencyMetricStats build;
  final LatencyMetricStats raster;
  final LatencyMetricStats totalSpan;
  final LatencyMetricStats pointerToBuildFinish;
  final LatencyMetricStats pointerToRasterFinish;

  static StylusLatencyReport fromSamples(
    List<StylusLatencySample> samples, {
    required String scenario,
    required int totalPointerEvents,
  }) {
    var jank60 = 0;
    var jank120 = 0;
    final vsyncList = <int>[];
    final buildList = <int>[];
    final rasterList = <int>[];
    final totalList = <int>[];
    final ptrBuildList = <int>[];
    final ptrRasterList = <int>[];

    for (final s in samples) {
      if (s.totalSpanUs > budget60HzUs) jank60++;
      if (s.totalSpanUs > budget120HzUs) jank120++;
      vsyncList.add(s.vsyncOverheadUs);
      buildList.add(s.buildUs);
      rasterList.add(s.rasterUs);
      totalList.add(s.totalSpanUs);
      ptrBuildList.add(s.pointerToBuildFinishUs);
      ptrRasterList.add(s.pointerToRasterFinishUs);
    }

    return StylusLatencyReport(
      scenario: scenario,
      sampleCount: samples.length,
      pointerEvents: totalPointerEvents,
      jankFrames60Hz: jank60,
      jankFrames120Hz: jank120,
      vsyncOverhead: LatencyMetricStats.fromMicros(vsyncList),
      build: LatencyMetricStats.fromMicros(buildList),
      raster: LatencyMetricStats.fromMicros(rasterList),
      totalSpan: LatencyMetricStats.fromMicros(totalList),
      pointerToBuildFinish: LatencyMetricStats.fromMicros(ptrBuildList),
      pointerToRasterFinish: LatencyMetricStats.fromMicros(ptrRasterList),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'scenario': scenario,
    'sampleCount': sampleCount,
    'pointerEvents': pointerEvents,
    'jankFrames60Hz': jankFrames60Hz,
    'jankFrames120Hz': jankFrames120Hz,
    'metricsMs': <String, Object?>{
      'vsyncOverhead': vsyncOverhead.toJson(),
      'build': build.toJson(),
      'raster': raster.toJson(),
      'totalSpan': totalSpan.toJson(),
      'pointerToBuildFinish': pointerToBuildFinish.toJson(),
      'pointerToRasterFinish': pointerToRasterFinish.toJson(),
    },
  };

  String toJsonString({bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());

  String toMarkdownTable() {
    String fmt(double v) => v.toStringAsFixed(2);
    String row(String label, LatencyMetricStats s) =>
        '| $label | ${fmt(s.p50Ms)} | ${fmt(s.p95Ms)} | ${fmt(s.p99Ms)} | '
        '${fmt(s.maxMs)} | ${fmt(s.meanMs)} |';

    final buffer = StringBuffer()
      ..writeln('### Scenario: $scenario')
      ..writeln()
      ..writeln(
        '- Samples (active frames): `$sampleCount` | '
        'Pointer events: `$pointerEvents` | '
        'Jank >16.67ms (60Hz): `$jankFrames60Hz` | '
        'Jank >8.33ms (120Hz): `$jankFrames120Hz`',
      )
      ..writeln()
      ..writeln('| Metric (ms) | p50 | p95 | p99 | max | mean |')
      ..writeln('| :--- | ---: | ---: | ---: | ---: | ---: |')
      ..writeln(row('vsyncOverhead', vsyncOverhead))
      ..writeln(row('build', build))
      ..writeln(row('raster', raster))
      ..writeln(row('totalSpan', totalSpan))
      ..writeln(row('pointerToBuildFinish', pointerToBuildFinish))
      ..writeln(row('pointerToRasterFinish', pointerToRasterFinish));
    return buffer.toString();
  }
}

final class _PendingFrameInput {
  const _PendingFrameInput({
    required this.pointerToBuildFinishUs,
    required this.pointerEventsInFrame,
  });

  final int pointerToBuildFinishUs;
  final int pointerEventsInFrame;
}

/// Opt-in, zero-overhead-when-inactive stylus pen-to-frame latency tracker.
///
/// Observes [PointerDownEvent] and [PointerMoveEvent] globally via
/// [PointerRouter.addGlobalRoute] and pairs active input frames with Flutter's
/// [FrameTiming] stream via [SchedulerBinding.addTimingsCallback] without
/// modifying `lib/core/ink_engine/pipeline/`, `InputRouter`, or
/// `CanvasController`.
final class StylusLatencyTracker {
  StylusLatencyTracker({
    this.maxSamples = 2048,
    Set<PointerDeviceKind>? trackedKinds,
    int Function()? monotonicMicrosProvider,
    PointerRouter? pointerRouter,
    SchedulerBinding? schedulerBinding,
  }) : assert(maxSamples > 0, 'maxSamples must be positive'),
       _trackedKinds =
           trackedKinds ??
           const <PointerDeviceKind>{
             PointerDeviceKind.stylus,
             PointerDeviceKind.invertedStylus,
           },
       _customMicrosProvider = monotonicMicrosProvider,
       _pointerRouterOverride = pointerRouter,
       _schedulerOverride = schedulerBinding;

  final int maxSamples;
  final Set<PointerDeviceKind> _trackedKinds;
  final int Function()? _customMicrosProvider;
  final PointerRouter? _pointerRouterOverride;
  final SchedulerBinding? _schedulerOverride;

  final Stopwatch _stopwatch = Stopwatch();
  final ListQueue<StylusLatencySample> _samples =
      ListQueue<StylusLatencySample>();
  final ListQueue<_PendingFrameInput> _pendingFrames =
      ListQueue<_PendingFrameInput>();

  bool _isRunning = false;
  bool _postFrameScheduled = false;
  int? _currentFrameFirstInputUs;
  int _currentFramePointerEvents = 0;
  int _totalPointerEvents = 0;

  bool get isRunning => _isRunning;
  int get sampleCount => _samples.length;
  int get totalPointerEvents => _totalPointerEvents;
  List<StylusLatencySample> get samples =>
      List<StylusLatencySample>.unmodifiable(_samples);

  PointerRouter get _pointerRouter =>
      _pointerRouterOverride ?? GestureBinding.instance.pointerRouter;

  SchedulerBinding get _scheduler =>
      _schedulerOverride ?? SchedulerBinding.instance;

  int _nowMicros() =>
      _customMicrosProvider?.call() ?? _stopwatch.elapsedMicroseconds;

  /// Begins observing stylus pointer events and frame timings. Idempotent.
  void start() {
    if (_isRunning) return;
    _isRunning = true;
    if (_customMicrosProvider == null) {
      _stopwatch
        ..reset()
        ..start();
    }
    _pointerRouter.addGlobalRoute(handlePointerEvent);
    _scheduler.addTimingsCallback(handleFrameTimings);
  }

  /// Stops observing events and removes all binding listeners. Idempotent.
  void stop() {
    if (!_isRunning) return;
    _isRunning = false;
    _pointerRouter.removeGlobalRoute(handlePointerEvent);
    _scheduler.removeTimingsCallback(handleFrameTimings);
    _stopwatch.stop();
    _currentFrameFirstInputUs = null;
    _currentFramePointerEvents = 0;
    _postFrameScheduled = false;
    _pendingFrames.clear();
  }

  /// Clears all collected samples and counters without altering running state.
  void reset() {
    _samples.clear();
    _pendingFrames.clear();
    _currentFrameFirstInputUs = null;
    _currentFramePointerEvents = 0;
    _totalPointerEvents = 0;
  }

  /// Processes one pointer event (registered as a global pointer route when
  /// running; also exposed for deterministic unit testing).
  void handlePointerEvent(PointerEvent event) {
    if (!_isRunning) return;
    if (event is! PointerDownEvent && event is! PointerMoveEvent) return;
    if (!_trackedKinds.contains(event.kind)) return;

    final nowUs = _nowMicros();
    _currentFrameFirstInputUs ??= nowUs;
    _currentFramePointerEvents++;
    _totalPointerEvents++;

    if (!_postFrameScheduled) {
      _postFrameScheduled = true;
      _scheduler.addPostFrameCallback(_onPostFrame);
    }
  }

  void _onPostFrame(Duration _) {
    _postFrameScheduled = false;
    if (!_isRunning) return;
    final firstInputUs = _currentFrameFirstInputUs;
    final eventCount = _currentFramePointerEvents;
    _currentFrameFirstInputUs = null;
    _currentFramePointerEvents = 0;
    if (firstInputUs == null || eventCount <= 0) return;

    final deltaUs = math.max(0, _nowMicros() - firstInputUs);
    _pendingFrames.addLast(
      _PendingFrameInput(
        pointerToBuildFinishUs: deltaUs,
        pointerEventsInFrame: eventCount,
      ),
    );
    while (_pendingFrames.length > maxSamples) {
      _pendingFrames.removeFirst();
    }
  }

  /// Processes a batch of [FrameTiming] callbacks (registered via
  /// [SchedulerBinding.addTimingsCallback] when running; exposed for tests).
  void handleFrameTimings(List<FrameTiming> timings) {
    if (!_isRunning || _pendingFrames.isEmpty) return;

    for (final timing in timings) {
      if (_pendingFrames.isEmpty) break;
      final pending = _pendingFrames.removeFirst();

      final buildFinishUs = timing.timestampInMicroseconds(
        FramePhase.buildFinish,
      );
      final rasterFinishUs = timing.timestampInMicroseconds(
        FramePhase.rasterFinish,
      );
      final postBuildToRasterUs = math.max(0, rasterFinishUs - buildFinishUs);

      final sample = StylusLatencySample(
        vsyncOverheadUs: math.max(0, timing.vsyncOverhead.inMicroseconds),
        buildUs: math.max(0, timing.buildDuration.inMicroseconds),
        rasterUs: math.max(0, timing.rasterDuration.inMicroseconds),
        totalSpanUs: math.max(0, timing.totalSpan.inMicroseconds),
        pointerToBuildFinishUs: pending.pointerToBuildFinishUs,
        pointerToRasterFinishUs:
            pending.pointerToBuildFinishUs + postBuildToRasterUs,
        pointerEventsInFrame: pending.pointerEventsInFrame,
      );

      _appendSample(sample);
    }
  }

  void _appendSample(StylusLatencySample sample) {
    while (_samples.length >= maxSamples) {
      _samples.removeFirst();
    }
    _samples.addLast(sample);
  }

  /// Builds an immutable percentile summary for all collected active frames.
  StylusLatencyReport buildReport({String scenario = 'default'}) =>
      StylusLatencyReport.fromSamples(
        _samples.toList(growable: false),
        scenario: scenario,
        totalPointerEvents: _totalPointerEvents,
      );
}
