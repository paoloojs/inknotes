// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

Map<String, List<StrokePoint>> _buildTrajectories({
  required bool varyingPressure,
}) {
  double pFor(int i) {
    if (!varyingPressure) return 0.5;
    return (0.18 + 0.76 * (0.5 + 0.5 * math.sin(i * 0.42))).clamp(0.10, 0.98);
  }

  return <String, List<StrokePoint>>{
    'serpentine_240pt': <StrokePoint>[
      for (var i = 0; i < 240; i++)
        StrokePoint(
          x: 260.0 + 190.0 * math.sin(i / 239.0 * math.pi * 4.5),
          y: 40.0 + (i / 239.0) * 560.0 + 18.0 * math.sin(i * 0.22),
          pressure: pFor(i),
          timestampMicros: i * 8333,
        ),
    ],
    'cusps_zigzag_140pt': <StrokePoint>[
      for (var i = 0; i < 140; i++)
        StrokePoint(
          x: 25.0 + i * 4.2,
          y: 160.0 + (i % 10 < 5 ? (i % 10) * 14.0 : (10 - i % 10) * 14.0),
          pressure: pFor(i),
          timestampMicros: i * 8333,
        ),
    ],
    'tight_circles_160pt': <StrokePoint>[
      for (var i = 0; i < 160; i++)
        StrokePoint(
          x:
              120.0 +
              (i ~/ 28) * 32.0 +
              math.cos(2 * math.pi * i / 28) * (7.0 + (i % 7) * 0.6),
          y: 160.0 + math.sin(2 * math.pi * i / 28) * (7.0 + (i % 5) * 0.8),
          pressure: pFor(i),
          timestampMicros: i * 8333,
        ),
    ],
  };
}

void main() {
  group('T1: IncrementalStrokeOutlineBuilder prefix-stability invariant', () {
    final styles = <String, StrokeStyle>{
      'fountainPen': const StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 3.0,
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
      'ballpoint': const StrokeStyle(
        toolType: InkToolType.ballpoint,
        colorArgb: 0xFF1D4ED8,
        baseWidth: 2.6,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.72,
      ),
    };

    for (final styleEntry in styles.entries) {
      for (final varyingPressure in const <bool>[true, false]) {
        final modeTag = varyingPressure ? 'hardware-P' : 'simulated-P';
        test(
          '${styleEntry.key} ($modeTag): settled samples, ribbon chains & chunks are exact prefixes of build(points)',
          () {
            final rng = math.Random(
              styleEntry.key.hashCode ^ (varyingPressure ? 0x55AA : 0xAA55),
            );
            final trajectories = _buildTrajectories(
              varyingPressure: varyingPressure,
            );

            for (final trajEntry in trajectories.entries) {
              final points = trajEntry.value;
              final style = styleEntry.value;
              final fullOutline = StrokeOutlineBuilder.build(points, style);

              // Reference builder fed all points to obtain full settled chains.
              final fullBuilder = IncrementalStrokeOutlineBuilder(style);
              for (final p in points) {
                fullBuilder.add(p);
              }
              final fullSettledLeft = fullBuilder.settledLeftChain;
              final fullSettledRight = fullBuilder.settledRightChain;
              final fullChunks = fullBuilder.finalizedChunks;
              expect(
                fullChunks.length,
                greaterThanOrEqualTo(1),
                reason: '${styleEntry.key}/${trajEntry.key} must emit chunks',
              );

              // Pick 12 random prefix lengths plus key latch/boundary indices.
              final cuts = <int>{
                1,
                5,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints - 1,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints + 4,
                points.length - 1,
                for (var r = 0; r < 12; r++) 1 + rng.nextInt(points.length - 1),
              }.toList()..sort();

              for (final k in cuts) {
                final partial = IncrementalStrokeOutlineBuilder(style);
                var prevVersion = 0;
                final drained = <FinalizedChunk>[];

                for (var i = 0; i <= k; i++) {
                  partial.add(points[i]);
                  // Intermittently invoke tail() to prove it never mutates state.
                  if (i % 7 == 0 || i == k) {
                    final t = partial.tail();
                    expect(t.isEmpty, isFalse);
                  }
                  expect(
                    partial.settledVersion,
                    greaterThanOrEqualTo(prevVersion),
                  );
                  prevVersion = partial.settledVersion;
                  drained.addAll(partial.takeFinalizedChunks());
                }

                // 1. No sample may settle before the causal pressure latch.
                if (k + 1 <
                    IncrementalStrokeOutlineBuilder.kPressureLatchPoints) {
                  expect(partial.settledSampleCount, equals(0));
                  expect(drained, isEmpty);
                }

                // 2. Settled centerline is an exact prefix of fullOutline.centerline.
                final settledCenter = partial.settledCenterline;
                expect(
                  settledCenter.length,
                  lessThanOrEqualTo(fullOutline.centerline.length),
                );
                for (var i = 0; i < settledCenter.length; i++) {
                  expect(
                    settledCenter[i].x,
                    closeTo(fullOutline.centerline[i].x, 1e-12),
                    reason:
                        '${styleEntry.key}/${trajEntry.key} k=$k center[$i].x',
                  );
                  expect(
                    settledCenter[i].y,
                    closeTo(fullOutline.centerline[i].y, 1e-12),
                    reason:
                        '${styleEntry.key}/${trajEntry.key} k=$k center[$i].y',
                  );
                }

                // 3. Settled left chain is an exact prefix of fullOutline.polygon
                //    AND of fullSettledLeft.
                final settledLeft = partial.settledLeftChain;
                expect(
                  settledLeft.length,
                  lessThanOrEqualTo(fullSettledLeft.length),
                );
                for (var i = 0; i < settledLeft.length; i++) {
                  expect(
                    settledLeft[i].x,
                    closeTo(fullOutline.polygon[i].x, 1e-12),
                  );
                  expect(
                    settledLeft[i].y,
                    closeTo(fullOutline.polygon[i].y, 1e-12),
                  );
                  expect(settledLeft[i], equals(fullSettledLeft[i]));
                }

                // 4. Settled right chain is an exact prefix of fullSettledRight.
                final settledRight = partial.settledRightChain;
                expect(
                  settledRight.length,
                  lessThanOrEqualTo(fullSettledRight.length),
                );
                for (var i = 0; i < settledRight.length; i++) {
                  expect(settledRight[i], equals(fullSettledRight[i]));
                }

                // 5. Drained chunks are an exact prefix of fullChunks with
                //    exact on-curve seam continuity between adjacent chunks.
                expect(drained.length, equals(partial.settledVersion));
                expect(drained.length, lessThanOrEqualTo(fullChunks.length));
                for (var c = 0; c < drained.length; c++) {
                  expect(drained[c].from, equals(fullChunks[c].from));
                  expect(drained[c].to, equals(fullChunks[c].to));
                  expect(drained[c].isFirst, equals(c == 0));
                  expect(drained[c].left, equals(fullChunks[c].left));
                  expect(drained[c].right, equals(fullChunks[c].right));
                  if (c > 0) {
                    final prev = drained[c - 1];
                    final curr = drained[c];
                    expect(curr.from, equals(prev.to));
                    final prevEndL = Vec2.lerp(
                      prev.left[prev.left.length - 2],
                      prev.left.last,
                      0.5,
                    );
                    final currStartL = Vec2.lerp(
                      curr.left[0],
                      curr.left[1],
                      0.5,
                    );
                    expect(currStartL.x, closeTo(prevEndL.x, 1e-12));
                    expect(currStartL.y, closeTo(prevEndL.y, 1e-12));

                    final prevEndR = Vec2.lerp(
                      prev.right[prev.right.length - 2],
                      prev.right.last,
                      0.5,
                    );
                    final currStartR = Vec2.lerp(
                      curr.right[0],
                      curr.right[1],
                      0.5,
                    );
                    expect(currStartR.x, closeTo(prevEndR.x, 1e-12));
                    expect(currStartR.y, closeTo(prevEndR.y, 1e-12));
                  }
                }

                // 6. Continuing from k+1 to end reproduces fullOutline identically.
                for (var i = k + 1; i < points.length; i++) {
                  partial.add(points[i]);
                }
                final finished = partial.finish();
                expect(finished.polygon, equals(fullOutline.polygon));
                expect(finished.centerline, equals(fullOutline.centerline));
              }
            }
          },
        );
      }
    }

    test('late-varying pressure after 12 constant samples stays strictly prefix-stable via causal latch', () {
      const style = StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 3.0,
        smoothing: 0.35,
        streamline: 0.0,
      );
      final pts = <StrokePoint>[
        for (var i = 0; i < 80; i++)
          StrokePoint(
            x: 20.0 + i * 5.0,
            y: 100.0 + math.sin(i * 0.2) * 15.0,
            // Constant for first 20 samples, then suddenly spikes.
            pressure: i < 20 ? 0.5 : 0.95,
            timestampMicros: i * 8333,
          ),
      ];

      final full = IncrementalStrokeOutlineBuilder(style);
      for (final p in pts) {
        full.add(p);
      }
      final fullOutline = full.finish();

      final mid = IncrementalStrokeOutlineBuilder(style);
      for (var i = 0; i < 40; i++) {
        mid.add(pts[i]);
      }
      final midLeft = mid.settledLeftChain;
      expect(midLeft, isNotEmpty);
      for (var i = 0; i < midLeft.length; i++) {
        expect(midLeft[i], equals(fullOutline.polygon[i]));
      }
    });

    test('supports() matches opaque solid pen styles only', () {
      expect(
        IncrementalStrokeOutlineBuilder.supports(
          const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF000000,
            baseWidth: 3.0,
          ),
        ),
        isTrue,
      );
      expect(
        IncrementalStrokeOutlineBuilder.supports(
          const StrokeStyle(
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFFE066,
            baseWidth: 16.0,
            opacity: 0.38,
          ),
        ),
        isFalse,
      );
      expect(
        IncrementalStrokeOutlineBuilder.supports(
          const StrokeStyle(
            toolType: InkToolType.pencil,
            colorArgb: 0xFF334155,
            baseWidth: 2.2,
            opacity: 0.56,
          ),
        ),
        isFalse,
      );
      expect(
        IncrementalStrokeOutlineBuilder.supports(
          const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF000000,
            baseWidth: 2.5,
            lineType: StrokeLineType.dashed,
          ),
        ),
        isFalse,
      );
      expect(
        IncrementalStrokeOutlineBuilder.supports(
          const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF000000,
            baseWidth: 2.5,
            isUniformShape: true,
          ),
        ),
        isFalse,
      );
    });
  });
}
