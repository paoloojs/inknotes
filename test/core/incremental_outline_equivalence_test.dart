// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

import '../legacy/legacy_outline_builder.dart';
import '../legacy/legacy_stroke_smoother.dart';

void _expectPointsEqual(
  List<StrokePoint> actual,
  List<StrokePoint> expected, {
  double tol = 1e-9,
  String? reason,
}) {
  expect(actual.length, equals(expected.length), reason: reason);
  for (var i = 0; i < expected.length; i++) {
    expect(actual[i].x, closeTo(expected[i].x, tol), reason: '$reason x[$i]');
    expect(actual[i].y, closeTo(expected[i].y, tol), reason: '$reason y[$i]');
    expect(
      actual[i].pressure,
      closeTo(expected[i].pressure, tol),
      reason: '$reason p[$i]',
    );
    expect(
      actual[i].tiltX,
      closeTo(expected[i].tiltX, tol),
      reason: '$reason tiltX[$i]',
    );
    expect(
      actual[i].tiltY,
      closeTo(expected[i].tiltY, tol),
      reason: '$reason tiltY[$i]',
    );
    expect(
      actual[i].timestampMicros,
      equals(expected[i].timestampMicros),
      reason: '$reason ts[$i]',
    );
  }
}

void _expectOutlineEqual(
  StrokeOutline actual,
  StrokeOutline expected, {
  double tol = 1e-9,
  String? reason,
}) {
  expect(actual.isDot, equals(expected.isDot), reason: '$reason isDot');
  expect(actual.isEmpty, equals(expected.isEmpty), reason: '$reason isEmpty');
  expect(
    actual.dotRadius,
    closeTo(expected.dotRadius, tol),
    reason: '$reason dotRadius',
  );
  if (expected.dotCenter == null) {
    expect(actual.dotCenter, isNull, reason: '$reason dotCenter');
  } else {
    expect(actual.dotCenter, isNotNull, reason: '$reason dotCenter');
    expect(actual.dotCenter!.x, closeTo(expected.dotCenter!.x, tol));
    expect(actual.dotCenter!.y, closeTo(expected.dotCenter!.y, tol));
  }

  expect(
    actual.centerline.length,
    equals(expected.centerline.length),
    reason: '$reason centerline length',
  );
  for (var i = 0; i < expected.centerline.length; i++) {
    expect(
      actual.centerline[i].x,
      closeTo(expected.centerline[i].x, tol),
      reason: '$reason centerline[$i].x',
    );
    expect(
      actual.centerline[i].y,
      closeTo(expected.centerline[i].y, tol),
      reason: '$reason centerline[$i].y',
    );
  }

  expect(
    actual.polygon.length,
    equals(expected.polygon.length),
    reason: '$reason polygon length',
  );
  for (var i = 0; i < expected.polygon.length; i++) {
    expect(
      actual.polygon[i].x,
      closeTo(expected.polygon[i].x, tol),
      reason: '$reason polygon[$i].x',
    );
    expect(
      actual.polygon[i].y,
      closeTo(expected.polygon[i].y, tol),
      reason: '$reason polygon[$i].y',
    );
  }
}

/// Generates diverse synthetic and realistic handwriting trajectories whose
/// pressure variation (when enabled) begins within the first 12 samples so
/// the causal pressure latch matches the global legacy decision.
Map<String, List<StrokePoint>> _buildTestStrokes({
  required bool varyingPressure,
}) {
  double pFor(int i, int total) {
    if (!varyingPressure) return 0.5;
    final t = total <= 1 ? 0.0 : i / (total - 1);
    return (0.20 + 0.72 * (0.5 + 0.5 * math.sin(i * 0.45 + t * 3.0))).clamp(
      0.10,
      0.98,
    );
  }

  return <String, List<StrokePoint>>{
    'empty': const <StrokePoint>[],
    'single_dot': <StrokePoint>[
      StrokePoint(x: 50, y: 80, pressure: pFor(0, 1), timestampMicros: 0),
    ],
    'coincident_duplicates': <StrokePoint>[
      const StrokePoint(x: 50, y: 80, pressure: 0.5, timestampMicros: 0),
      const StrokePoint(
        x: 50.001,
        y: 80.001,
        pressure: 0.5,
        timestampMicros: 8333,
      ),
    ],
    'micro_stroke_dot': <StrokePoint>[
      const StrokePoint(x: 50, y: 80, pressure: 0.5, timestampMicros: 0),
      const StrokePoint(
        x: 50.15,
        y: 80.10,
        pressure: 0.6,
        timestampMicros: 8333,
      ),
    ],
    'two_point_segment': <StrokePoint>[
      StrokePoint(x: 10, y: 20, pressure: pFor(0, 2), timestampMicros: 0),
      StrokePoint(x: 120, y: 65, pressure: pFor(1, 2), timestampMicros: 16666),
    ],
    'three_point_corner': <StrokePoint>[
      StrokePoint(x: 10, y: 10, pressure: pFor(0, 3), timestampMicros: 0),
      StrokePoint(x: 60, y: 10, pressure: pFor(1, 3), timestampMicros: 8333),
      StrokePoint(x: 60, y: 70, pressure: pFor(2, 3), timestampMicros: 16666),
    ],
    'short_8pt_curve': <StrokePoint>[
      for (var i = 0; i < 8; i++)
        StrokePoint(
          x: 20.0 + i * 11.0,
          y: 100.0 + math.sin(i * 0.7) * 18.0,
          pressure: pFor(i, 8),
          tiltX: 0.1 * math.cos(i * 0.5),
          tiltY: -0.1 * math.sin(i * 0.5),
          timestampMicros: i * 8333,
        ),
    ],
    'tight_circle_eyelet': <StrokePoint>[
      for (var i = 0; i <= 24; i++)
        StrokePoint(
          x: 100.0 + math.cos(2 * math.pi * i / 24) * 7.5,
          y: 100.0 + math.sin(2 * math.pi * i / 24) * 7.5,
          pressure: pFor(i, 25),
          timestampMicros: i * 8333,
        ),
    ],
    'sharp_cusps_zigzag': <StrokePoint>[
      for (var i = 0; i < 60; i++)
        StrokePoint(
          x: 20.0 + i * 7.0,
          y: 140.0 + (i % 6 < 3 ? (i % 6) * 18.0 : (6 - i % 6) * 18.0),
          pressure: pFor(i, 60),
          timestampMicros: i * 8333,
        ),
    ],
    'long_220pt_serpentine': <StrokePoint>[
      for (var i = 0; i < 220; i++)
        StrokePoint(
          x: 260.0 + 180.0 * math.sin(i / 219.0 * math.pi * 4.0),
          y: 40.0 + (i / 219.0) * 520.0 + 16.0 * math.sin(i * 0.25),
          pressure: pFor(i, 220),
          tiltX: 0.2 * math.cos(i * 0.1),
          tiltY: 0.15 * math.sin(i * 0.1),
          timestampMicros: i * 8333,
        ),
    ],
    'zero_timestamp_proxy_velocity': <StrokePoint>[
      for (var i = 0; i < 45; i++)
        StrokePoint(
          x: 15.0 + i * 6.5,
          y: 80.0 + math.cos(i * 0.3) * 22.0,
          pressure: pFor(i, 45),
          timestampMicros: 0,
        ),
    ],
  };
}

void main() {
  group('T0: StrokeSmoother exact equivalence with legacy snapshot', () {
    final strokes = _buildTestStrokes(varyingPressure: true);
    for (final smoothing in const <double>[0.0, 0.35, 0.75]) {
      for (final extraFluid in const <bool>[false, true]) {
        test(
          'smoothing=$smoothing extraFluid=$extraFluid matches legacy vertex-by-vertex (1e-9)',
          () {
            for (final entry in strokes.entries) {
              final legacy = LegacyStrokeSmoother.smooth(
                entry.value,
                smoothing: smoothing,
                extraFluid: extraFluid,
              );
              final current = StrokeSmoother.smooth(
                entry.value,
                smoothing: smoothing,
                extraFluid: extraFluid,
              );
              _expectPointsEqual(
                current,
                legacy,
                reason: '${entry.key} (s=$smoothing, fluid=$extraFluid)',
              );
            }
          },
        );
      }
    }
  });

  group('T0: StrokeOutlineBuilder exact equivalence with legacy snapshot', () {
    final styles = <String, StrokeStyle>{
      'fountainPen': const StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 3.0,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.72,
      ),
      'ballpoint': const StrokeStyle(
        toolType: InkToolType.ballpoint,
        colorArgb: 0xFF1D4ED8,
        baseWidth: 2.6,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.72,
      ),
      'brushPen': const StrokeStyle(
        toolType: InkToolType.brushPen,
        colorArgb: 0xFFDC2626,
        baseWidth: 4.5,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.85,
      ),
      'pencil': const StrokeStyle(
        toolType: InkToolType.pencil,
        colorArgb: 0xFF334155,
        baseWidth: 2.2,
        opacity: 0.56,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.70,
      ),
      'highlighter': const StrokeStyle(
        toolType: InkToolType.highlighter,
        colorArgb: 0xFFFFE066,
        baseWidth: 16.0,
        opacity: 0.38,
        smoothing: 0.35,
        streamline: 0.0,
      ),
      'zeroSmoothing': const StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 3.0,
        smoothing: 0.0,
        streamline: 0.0,
      ),
    };

    for (final varyingPressure in const <bool>[true, false]) {
      final strokes = _buildTestStrokes(varyingPressure: varyingPressure);
      test(
        'all tools match legacy vertex-by-vertex (tol 1e-9, varyingPressure=$varyingPressure)',
        () {
          for (final styleEntry in styles.entries) {
            for (final strokeEntry in strokes.entries) {
              final legacy = LegacyStrokeOutlineBuilder.build(
                strokeEntry.value,
                styleEntry.value,
              );
              final current = StrokeOutlineBuilder.build(
                strokeEntry.value,
                styleEntry.value,
              );
              _expectOutlineEqual(
                current,
                legacy,
                reason:
                    '${styleEntry.key} / ${strokeEntry.key} (varP=$varyingPressure)',
              );
            }
          }
        },
      );
    }
  });
}
