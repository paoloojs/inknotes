import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

void _expectVec2ListExact(
  List<Vec2> actual,
  List<Vec2> expected, {
  required String label,
}) {
  expect(actual.length, equals(expected.length), reason: '$label length');
  for (var i = 0; i < expected.length; i++) {
    expect(actual[i].x, equals(expected[i].x), reason: '$label[$i].x');
    expect(actual[i].y, equals(expected[i].y), reason: '$label[$i].y');
  }
}

void _expectOutlineExact(
  StrokeOutline actual,
  StrokeOutline expected, {
  required String label,
}) {
  expect(actual.isDot, equals(expected.isDot), reason: '$label.isDot');
  expect(
    actual.dotRadius,
    equals(expected.dotRadius),
    reason: '$label.dotRadius',
  );
  if (expected.dotCenter == null) {
    expect(actual.dotCenter, isNull, reason: '$label.dotCenter');
  } else {
    expect(actual.dotCenter, isNotNull, reason: '$label.dotCenter');
    expect(
      actual.dotCenter!.x,
      equals(expected.dotCenter!.x),
      reason: '$label.dotCenter.x',
    );
    expect(
      actual.dotCenter!.y,
      equals(expected.dotCenter!.y),
      reason: '$label.dotCenter.y',
    );
  }
  _expectVec2ListExact(
    actual.polygon,
    expected.polygon,
    label: '$label.polygon',
  );
  _expectVec2ListExact(
    actual.centerline,
    expected.centerline,
    label: '$label.centerline',
  );
}

void _expectChunksExact(
  List<FinalizedChunk> actual,
  List<FinalizedChunk> expected, {
  required String label,
}) {
  expect(actual.length, equals(expected.length), reason: '$label count');
  for (var i = 0; i < expected.length; i++) {
    final a = actual[i];
    final e = expected[i];
    expect(a.from, equals(e.from), reason: '$label[$i].from');
    expect(a.to, equals(e.to), reason: '$label[$i].to');
    expect(a.isFirst, equals(e.isFirst), reason: '$label[$i].isFirst');
    _expectVec2ListExact(a.left, e.left, label: '$label[$i].left');
    _expectVec2ListExact(a.right, e.right, label: '$label[$i].right');
    _expectVec2ListExact(a.startCap, e.startCap, label: '$label[$i].startCap');
  }
}

List<StrokePoint> _randomTrajectory({
  required math.Random rng,
  required int count,
  required bool varyingPressure,
}) {
  var x = 80.0 + rng.nextDouble() * 120.0;
  var y = 80.0 + rng.nextDouble() * 120.0;
  var angle = rng.nextDouble() * math.pi * 2.0;
  var ts = 0;

  return List<StrokePoint>.generate(count, (i) {
    if (i > 0) {
      angle += (rng.nextDouble() - 0.5) * 0.7;
      final step = 1.5 + rng.nextDouble() * 12.0;
      x += math.cos(angle) * step;
      y += math.sin(angle) * step;
      ts += 4000 + rng.nextInt(12000);
    }
    final pressure = varyingPressure
        ? (0.15 + 0.80 * rng.nextDouble()).clamp(0.10, 0.98)
        : 0.5;
    return StrokePoint(
      x: x,
      y: y,
      pressure: pressure,
      timestampMicros: ts,
    );
  });
}

void main() {
  group('T5: IncrementalStrokeOutlineBuilder tail()/finish() have no side effects', () {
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
      'pencil': const StrokeStyle(
        toolType: InkToolType.pencil,
        colorArgb: 0xFF334155,
        baseWidth: 2.2,
        opacity: 0.56,
        smoothing: 0.35,
        streamline: 0.0,
      ),
      'highlighter': const StrokeStyle(
        toolType: InkToolType.highlighter,
        colorArgb: 0xFFFFE066,
        baseWidth: 16.0,
        opacity: 0.38,
        smoothing: 0.35,
        streamline: 0.0,
      ),
    };

    for (final styleEntry in styles.entries) {
      for (final varyingPressure in const <bool>[true, false]) {
        final modeTag = varyingPressure ? 'hardware-P' : 'simulated-P';
        test(
          '${styleEntry.key} ($modeTag): interleaved tail()/finish() preserve bit-exact state & idempotence',
          () {
            final style = styleEntry.value;
            final rng = math.Random(
              styleEntry.key.hashCode ^ (varyingPressure ? 0x1357 : 0x2468),
            );

            for (var trial = 0; trial < 4; trial++) {
              final points = _randomTrajectory(
                rng: rng,
                count: 90 + rng.nextInt(140),
                varyingPressure: varyingPressure,
              );

              // Reference builder: never calls tail() or finish() mid-stroke.
              final ref = IncrementalStrokeOutlineBuilder(style);
              for (final p in points) {
                ref.add(p);
              }

              // Probed builder: calls tail() and finish() at critical and
              // random positions throughout the stroke.
              final probed = IncrementalStrokeOutlineBuilder(style);
              final probeIndices = <int>{
                0, // single raw point (_rawAddedCount == 1)
                1, // single finalized sample (_velocities[0] backfill trap)
                2,
                3,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints - 2,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints - 1,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints,
                IncrementalStrokeOutlineBuilder.kPressureLatchPoints + 1,
                points.length - 1,
                for (var k = 0; k < 25; k++) rng.nextInt(points.length),
              };

              for (var i = 0; i < points.length; i++) {
                probed.add(points[i]);
                if (probeIndices.contains(i)) {
                  // Repeating tail() twice in a row must yield the exact same polygon.
                  final t1 = probed.tail();
                  final t2 = probed.tail();
                  _expectOutlineExact(
                    t2,
                    t1,
                    label: '${styleEntry.key}/trial$trial/i=$i tail idempotence',
                  );

                  // Calling finish() mid-stroke must also be idempotent and
                  // leave subsequent tail() identical.
                  final f1 = probed.finish();
                  final f2 = probed.finish();
                  _expectOutlineExact(
                    f2,
                    f1,
                    label:
                        '${styleEntry.key}/trial$trial/i=$i finish idempotence',
                  );
                  final t3 = probed.tail();
                  _expectOutlineExact(
                    t3,
                    t1,
                    label:
                        '${styleEntry.key}/trial$trial/i=$i tail after finish',
                  );
                }
              }

              // Bit-for-bit equality of all settled state and finalized chunks.
              expect(
                probed.settledSampleCount,
                equals(ref.settledSampleCount),
                reason: '${styleEntry.key}/trial$trial settledSampleCount',
              );
              expect(
                probed.settledVersion,
                equals(ref.settledVersion),
                reason: '${styleEntry.key}/trial$trial settledVersion',
              );
              _expectVec2ListExact(
                probed.settledLeftChain,
                ref.settledLeftChain,
                label: '${styleEntry.key}/trial$trial settledLeftChain',
              );
              _expectVec2ListExact(
                probed.settledRightChain,
                ref.settledRightChain,
                label: '${styleEntry.key}/trial$trial settledRightChain',
              );
              _expectVec2ListExact(
                probed.settledCenterline,
                ref.settledCenterline,
                label: '${styleEntry.key}/trial$trial settledCenterline',
              );
              _expectChunksExact(
                probed.finalizedChunks,
                ref.finalizedChunks,
                label: '${styleEntry.key}/trial$trial finalizedChunks',
              );
              _expectOutlineExact(
                probed.finish(),
                ref.finish(),
                label: '${styleEntry.key}/trial$trial final finish()',
              );
              _expectOutlineExact(
                probed.tail(),
                ref.tail(),
                label: '${styleEntry.key}/trial$trial final tail()',
              );
            }
          },
        );
      }
    }

    test(
      'single finalized sample trap: tail()/finish() do not leak _velocities[0] backfill',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 3.4,
          smoothing: 0.35,
          streamline: 0.0,
          simulatePressure: true,
        );

        // Constant pressure -> velocity directly drives simulated pressure and
        // radii, so any leaked _velocities[0] backfill changes sample 0's radius.
        final points = <StrokePoint>[
          const StrokePoint(x: 10, y: 10, pressure: 0.5, timestampMicros: 0),
          // Fast jump at point 1 -> provisional tail yields a high velocity for idx 1.
          const StrokePoint(x: 34, y: 12, pressure: 0.5, timestampMicros: 8000),
          // Then point 2 alters Catmull-Rom tangent/step lengths so real finalized
          // point 1 differs from the provisional lerp point 1.
          const StrokePoint(x: 36, y: 40, pressure: 0.5, timestampMicros: 40000),
          for (var i = 3; i < 60; i++)
            StrokePoint(
              x: 36.0 + i * 5.0,
              y: 40.0 + math.sin(i * 0.3) * 18.0,
              pressure: 0.5,
              timestampMicros: 40000 + (i - 2) * 8333,
            ),
        ];

        final ref = IncrementalStrokeOutlineBuilder(style);
        final probed = IncrementalStrokeOutlineBuilder(style);

        for (var i = 0; i < points.length; i++) {
          ref.add(points[i]);
          probed.add(points[i]);
          if (i <= 4) {
            // Exercise tail() and finish() while only 1 finalized sample exists.
            final t1 = probed.tail();
            final t2 = probed.tail();
            _expectOutlineExact(t2, t1, label: 'i=$i repeated tail()');
            probed.finish();
          }
        }

        expect(probed.settledSampleCount, equals(ref.settledSampleCount));
        _expectVec2ListExact(
          probed.settledLeftChain,
          ref.settledLeftChain,
          label: 'settledLeftChain',
        );
        _expectVec2ListExact(
          probed.settledRightChain,
          ref.settledRightChain,
          label: 'settledRightChain',
        );
        _expectChunksExact(
          probed.finalizedChunks,
          ref.finalizedChunks,
          label: 'finalizedChunks',
        );
        _expectOutlineExact(probed.finish(), ref.finish(), label: 'finish()');
      },
    );

    test(
      'pre-latch trap (< 12 points): speculative constant-pressure latch does not stick when varying pressure arrives later',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.brushPen,
          colorArgb: 0xFFDC2626,
          baseWidth: 4.5,
          smoothing: 0.35,
          streamline: 0.0,
          simulatePressure: true,
        );

        // First 6 points have constant pressure 0.5 (would look constant if
        // latched early), then points 6..11 vary strongly so the true causal
        // latch at kPressureLatchPoints=12 must resolve as hardware pressure.
        final points = <StrokePoint>[
          for (var i = 0; i < 80; i++)
            StrokePoint(
              x: 20.0 + i * 6.0,
              y: 100.0 + math.sin(i * 0.25) * 28.0,
              pressure: i < 6
                  ? 0.5
                  : (0.15 + 0.80 * (0.5 + 0.5 * math.sin(i * 0.7)))
                      .clamp(0.10, 0.98),
              timestampMicros: i * 8333,
            ),
        ];

        final ref = IncrementalStrokeOutlineBuilder(style);
        final probed = IncrementalStrokeOutlineBuilder(style);

        for (var i = 0; i < points.length; i++) {
          ref.add(points[i]);
          probed.add(points[i]);
          if (i < IncrementalStrokeOutlineBuilder.kPressureLatchPoints) {
            probed.tail();
            probed.finish();
          }
        }

        expect(probed.settledSampleCount, equals(ref.settledSampleCount));
        _expectVec2ListExact(
          probed.settledLeftChain,
          ref.settledLeftChain,
          label: 'settledLeftChain',
        );
        _expectVec2ListExact(
          probed.settledRightChain,
          ref.settledRightChain,
          label: 'settledRightChain',
        );
        _expectChunksExact(
          probed.finalizedChunks,
          ref.finalizedChunks,
          label: 'finalizedChunks',
        );
        _expectOutlineExact(probed.finish(), ref.finish(), label: 'finish()');
      },
    );
  });
}
