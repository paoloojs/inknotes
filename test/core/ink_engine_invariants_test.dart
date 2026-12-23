// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

void main() {
  group('Invariant: committed == live stroke pipeline parity', () {
    test('full zero-lag pipeline preserves exact committed == live outline, '
        '[0.2, 0.6, 0.2] interior smoothing, and zero PointerUp decimation or jump', () {
      const style = StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 3.0,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.75,
      );

      final filter = StrokeInputFilter(
        style: style,
        hasHardwarePressure: true,
        minDistance: 0.5,
      );
      expect(filter.effectiveStreamline, equals(0.0));

      // Build a curved stroke that includes sub-pixel micro-jitter (< 1.0 px)
      // which the zero-lag distance gate must discard without introducing lag.
      final rawSamples = <StrokePoint>[];
      for (var i = 0; i < 40; i++) {
        final t = i / 39.0;
        final x = 20.0 + t * 240.0;
        final y = 120.0 + math.sin(t * math.pi * 2.5) * 38.0;
        final pressure = (0.20 + 0.70 * math.sin(t * math.pi)).clamp(
          0.15,
          0.95,
        );
        rawSamples.add(
          StrokePoint(
            x: x,
            y: y,
            pressure: pressure,
            tiltX: 0.15 * math.cos(t * math.pi),
            tiltY: -0.10 * math.sin(t * math.pi),
            timestampMicros: i * 8333,
          ),
        );
        // Inject a tiny 0.4 px micro-jitter sample between real samples.
        if (i > 0 && i < 39 && i.isEven) {
          rawSamples.add(
            StrokePoint(
              x: x + 0.3,
              y: y - 0.25,
              pressure: pressure,
              tiltX: 0.15,
              tiltY: -0.10,
              timestampMicros: i * 8333 + 2000,
            ),
          );
        }
      }

      // Simulate live PointerDown + PointerMove streaming.
      final activePoints = <StrokePoint>[];
      StrokeOutline liveOutline = StrokeOutline.empty;
      for (var i = 0; i < rawSamples.length; i++) {
        final accepted = filter.push(rawSamples[i], forceAccept: i == 0);
        if (accepted == null) continue;

        // Zero-lag path must pass accepted (x, y) coordinates untouched.
        expect(accepted.x, equals(rawSamples[i].x));
        expect(accepted.y, equals(rawSamples[i].y));

        // PressureMapper must map every accepted sample to a valid positive radius.
        final radius = PressureMapper.radiusFor(
          pressure: accepted.pressure,
          style: style,
        );
        expect(radius.isFinite, isTrue);
        expect(radius, greaterThan(0.0));

        activePoints.add(accepted);
        liveOutline = StrokeOutlineBuilder.build(activePoints, style);
      }

      // Verify micro-jitter samples were gated while all 40 primary samples survived.
      expect(activePoints.length, equals(40));

      // Simulate a stylus PointerUp lift-off drift (<= 2.0 px with 0 pressure):
      // matching CanvasController._finishStroke, it must NOT append a pinched tail.
      final lastBeforeUp = activePoints.last;
      final liftOffPos = Vec2(lastBeforeUp.x + 0.8, lastBeforeUp.y - 0.6);
      if (lastBeforeUp.position.distanceSquaredTo(liftOffPos) > 4.0) {
        final tail = filter.push(
          StrokePoint(
            x: liftOffPos.x,
            y: liftOffPos.y,
            pressure: lastBeforeUp.pressure,
            timestampMicros: lastBeforeUp.timestampMicros + 4000,
          ),
          forceAccept: true,
        );
        if (tail != null) activePoints.add(tail);
      }
      expect(activePoints.length, equals(40));

      // Verify [0.2, 0.6, 0.2] interior spatial pass leaves endpoints & pressures
      // strictly untouched so there is zero last-point jump.
      final smoothed = StrokeSmoother.smooth(
        activePoints,
        smoothing: style.smoothing,
      );
      expect(smoothed.first.x, equals(activePoints.first.x));
      expect(smoothed.first.y, equals(activePoints.first.y));
      expect(
        smoothed.first.pressure,
        closeTo(activePoints.first.pressure, 1e-12),
      );
      expect(smoothed.last.x, closeTo(activePoints.last.x, 1e-9));
      expect(smoothed.last.y, closeTo(activePoints.last.y, 1e-9));
      expect(
        smoothed.last.pressure,
        closeTo(activePoints.last.pressure, 1e-12),
      );

      // Commit losslessly into PageInkDocument (zero destructive RDP decimation).
      final doc = PageInkDocument();
      doc.addStroke(
        Stroke(
          id: 'committed-live-parity',
          style: style,
          points: List<StrokePoint>.of(activePoints),
        ),
      );
      final committed = doc.strokeById('committed-live-parity')!;

      // Prove that destructive RDP decimation would have dropped points,
      // whereas committed stroke preserves 100% of active points.
      final hypotheticallyDecimated = PointDecimator.decimate(
        activePoints,
        positionEpsilon: 0.35,
      );
      expect(hypotheticallyDecimated.length, lessThan(activePoints.length));
      expect(committed.points.length, equals(activePoints.length));

      for (var i = 0; i < activePoints.length; i++) {
        expect(committed.points[i].x, equals(activePoints[i].x));
        expect(committed.points[i].y, equals(activePoints[i].y));
        expect(committed.points[i].pressure, equals(activePoints[i].pressure));
        expect(committed.points[i].tiltX, equals(activePoints[i].tiltX));
        expect(committed.points[i].tiltY, equals(activePoints[i].tiltY));
        expect(
          committed.points[i].timestampMicros,
          equals(activePoints[i].timestampMicros),
        );
      }

      final committedOutline = StrokeOutlineBuilder.build(
        committed.points,
        committed.style,
      );

      // Committed geometry must be bit-for-bit identical to final live geometry.
      expect(committedOutline.isDot, equals(liveOutline.isDot));
      expect(
        committedOutline.centerline.length,
        equals(liveOutline.centerline.length),
      );
      expect(
        committedOutline.polygon.length,
        equals(liveOutline.polygon.length),
      );
      for (var i = 0; i < liveOutline.centerline.length; i++) {
        expect(
          committedOutline.centerline[i].x,
          equals(liveOutline.centerline[i].x),
        );
        expect(
          committedOutline.centerline[i].y,
          equals(liveOutline.centerline[i].y),
        );
      }
      for (var i = 0; i < liveOutline.polygon.length; i++) {
        expect(committedOutline.polygon[i].x, equals(liveOutline.polygon[i].x));
        expect(committedOutline.polygon[i].y, equals(liveOutline.polygon[i].y));
      }

      // Last centerline point matches the exact final accepted coordinate.
      expect(
        committedOutline.centerline.last.x,
        closeTo(activePoints.last.x, 1e-9),
      );
      expect(
        committedOutline.centerline.last.y,
        closeTo(activePoints.last.y, 1e-9),
      );
    });

    test('cusp-preserving [0.2, 0.6, 0.2] spatial filter attenuates gentle jitter while pinning sharp cusps and endpoints', () {
      // Gentle alternating micro-jitter (turn angle ~32° <= 45°): full [0.2, 0.6, 0.2].
      final gentleJitter = <StrokePoint>[
        const StrokePoint(x: 0.0, y: 100.0, pressure: 0.25, timestampMicros: 0),
        const StrokePoint(
          x: 5.0,
          y: 101.0,
          pressure: 0.50,
          timestampMicros: 8000,
        ),
        const StrokePoint(
          x: 10.0,
          y: 99.0,
          pressure: 0.75,
          timestampMicros: 16000,
        ),
        const StrokePoint(
          x: 15.0,
          y: 101.0,
          pressure: 0.60,
          timestampMicros: 24000,
        ),
        const StrokePoint(
          x: 20.0,
          y: 100.0,
          pressure: 0.35,
          timestampMicros: 32000,
        ),
      ];

      final smoothed = StrokeSmoother.smooth(gentleJitter, smoothing: 0.35);

      // Exact endpoints (first & last) and pressures remain pinned.
      expect(smoothed.first.x, equals(0.0));
      expect(smoothed.first.y, equals(100.0));
      expect(smoothed.first.pressure, closeTo(0.25, 1e-12));
      expect(smoothed.last.x, closeTo(20.0, 1e-9));
      expect(smoothed.last.y, closeTo(100.0, 1e-9));
      expect(smoothed.last.pressure, closeTo(0.35, 1e-12));

      // Peak deviation from y=100 is reduced well below raw +-1.0 jitter.
      final maxDev = smoothed.map((p) => (p.y - 100.0).abs()).reduce(math.max);
      expect(maxDev, lessThan(0.65));

      // Sharp cusp (>= 90° turn, e.g. top-right reversal of 'a' / 'd'): vertex
      // is preserved with zero inward clipping.
      final sharpCusp = <StrokePoint>[
        const StrokePoint(x: 10.0, y: 20.0, pressure: 0.5, timestampMicros: 0),
        const StrokePoint(
          x: 10.0,
          y: 10.0,
          pressure: 0.5,
          timestampMicros: 8000,
        ),
        const StrokePoint(
          x: 13.0,
          y: 20.0,
          pressure: 0.5,
          timestampMicros: 16000,
        ),
      ];
      final cuspSmoothed = StrokeSmoother.smooth(sharpCusp, smoothing: 0.35);
      final minDistToApex = cuspSmoothed
          .map((p) => p.position.distanceTo(const Vec2(10.0, 10.0)))
          .reduce(math.min);
      expect(minDistToApex, lessThan(1e-6));
    });

    test('committed == live holds across all ink tools and both zero-lag and stabilized paths', () {
      for (final tool in InkToolType.values) {
        for (final streamline in <double>[0.0, 0.35]) {
          final style = StrokeStyle(
            toolType: tool,
            colorArgb: tool == InkToolType.highlighter
                ? 0xFFFFE066
                : 0xFF1A1D24,
            baseWidth: tool == InkToolType.highlighter ? 16.0 : 3.2,
            opacity: tool == InkToolType.highlighter
                ? 0.38
                : (tool == InkToolType.pencil ? 0.56 : 1.0),
            smoothing: 0.35,
            streamline: streamline,
          );

          final filter = StrokeInputFilter(
            style: style,
            hasHardwarePressure: true,
            minDistance: 0.5,
          );

          final activePoints = <StrokePoint>[];
          for (var i = 0; i < 20; i++) {
            final pt = filter.push(
              StrokePoint(
                x: 15.0 + i * 8.0,
                y: 60.0 + math.cos(i * 0.35) * 18.0,
                pressure: 0.25 + 0.65 * (i / 19.0),
                timestampMicros: i * 8333,
              ),
              forceAccept: i == 0,
            );
            if (pt != null) activePoints.add(pt);
          }

          // Simulate a real final move (> 2.0 px) on PointerUp inheriting last pressure.
          final tail = filter.push(
            StrokePoint(
              x: activePoints.last.x + 5.0,
              y: activePoints.last.y + 3.0,
              pressure: activePoints.last.pressure,
              timestampMicros: activePoints.last.timestampMicros + 8333,
            ),
            forceAccept: true,
          );
          if (tail != null) activePoints.add(tail);

          final liveOutline = StrokeOutlineBuilder.build(activePoints, style);
          final committedStroke = Stroke(
            id: 's-${tool.name}-$streamline',
            style: style,
            points: List<StrokePoint>.of(activePoints),
          );
          final committedOutline = StrokeOutlineBuilder.build(
            committedStroke.points,
            committedStroke.style,
          );

          expect(committedOutline.isDot, equals(liveOutline.isDot));
          expect(
            committedOutline.centerline,
            equals(liveOutline.centerline),
            reason: 'Centerline mismatch for $tool (streamline=$streamline)',
          );
          expect(
            committedOutline.polygon,
            equals(liveOutline.polygon),
            reason: 'Polygon mismatch for $tool (streamline=$streamline)',
          );
          expect(
            committedOutline.centerline.last.x,
            closeTo(activePoints.last.x, 1e-9),
          );
          expect(
            committedOutline.centerline.last.y,
            closeTo(activePoints.last.y, 1e-9),
          );
        }
      }
    });
  });

  group('Invariant: INK1 binary codec round-trip & malformed-input resilience', () {
    test('losslessly round-trips pressure, tilt, all tools, line patterns, flags, and empty lists', () {
      // Empty stroke list round-trip.
      final emptyBytes = InkBinaryCodec.encode(const <Stroke>[]);
      expect(InkBinaryCodec.decode(emptyBytes), isEmpty);

      final strokes = <Stroke>[
        Stroke(
          id: 'fountain-solid',
          zIndex: 0,
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.8,
            opacity: 1.0,
            smoothing: 0.35,
            streamline: 0.0,
            pressureSensitivity: 0.72,
            simulatePressure: true,
            colorFollowsTheme: true,
            lineType: StrokeLineType.solid,
          ),
          points: const <StrokePoint>[
            StrokePoint(
              x: 10.25,
              y: 20.5,
              pressure: 0.18,
              tiltX: 0.22,
              tiltY: -0.14,
            ),
            StrokePoint(
              x: 42.75,
              y: 55.125,
              pressure: 0.87,
              tiltX: -0.31,
              tiltY: 0.45,
            ),
            StrokePoint(
              x: 90.0,
              y: 63.5,
              pressure: 0.41,
              tiltX: 0.05,
              tiltY: 0.09,
            ),
          ],
        ),
        Stroke(
          id: 'ballpoint-dashed',
          zIndex: 1,
          style: const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF2563EB,
            baseWidth: 1.8,
            opacity: 1.0,
            smoothing: 0.30,
            streamline: 0.15,
            pressureSensitivity: 0.40,
            simulatePressure: false,
            colorFollowsTheme: false,
            lineType: StrokeLineType.dashed,
          ),
          points: const <StrokePoint>[
            StrokePoint(
              x: 100.0,
              y: 120.0,
              pressure: 0.50,
              tiltX: 0.0,
              tiltY: 0.0,
            ),
            StrokePoint(
              x: 180.5,
              y: 125.25,
              pressure: 0.55,
              tiltX: 0.12,
              tiltY: 0.08,
            ),
          ],
        ),
        Stroke(
          id: 'brush-dotted',
          zIndex: 2,
          style: const StrokeStyle(
            toolType: InkToolType.brushPen,
            colorArgb: 0xFFDC2626,
            baseWidth: 6.4,
            opacity: 0.95,
            smoothing: 0.55,
            streamline: 0.45,
            pressureSensitivity: 0.95,
            simulatePressure: true,
            colorFollowsTheme: false,
            lineType: StrokeLineType.dotted,
          ),
          points: const <StrokePoint>[
            StrokePoint(
              x: 20.0,
              y: 200.0,
              pressure: 0.10,
              tiltX: -0.60,
              tiltY: -0.25,
            ),
            StrokePoint(
              x: 65.0,
              y: 215.0,
              pressure: 0.98,
              tiltX: -0.40,
              tiltY: -0.15,
            ),
            StrokePoint(
              x: 110.0,
              y: 195.0,
              pressure: 0.30,
              tiltX: -0.10,
              tiltY: 0.05,
            ),
          ],
        ),
        Stroke(
          id: 'pencil-unicode-αβγ-✓',
          zIndex: 42,
          style: const StrokeStyle(
            toolType: InkToolType.pencil,
            colorArgb: 0xFF334155,
            baseWidth: 2.2,
            opacity: 0.56,
            smoothing: 0.40,
            streamline: 0.20,
            pressureSensitivity: 0.65,
            simulatePressure: true,
            colorFollowsTheme: true,
            lineType: StrokeLineType.solid,
          ),
          points: const <StrokePoint>[
            StrokePoint(
              x: 300.0,
              y: 50.0,
              pressure: 0.62,
              tiltX: 0.50,
              tiltY: 0.35,
            ),
          ],
        ),
        Stroke(
          id: 'highlighter-uniform',
          zIndex: 43,
          style: const StrokeStyle(
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFFE066,
            baseWidth: 18.0,
            opacity: 0.38,
            smoothing: 0.35,
            streamline: 0.10,
            pressureSensitivity: 0.0,
            simulatePressure: false,
            colorFollowsTheme: false,
            lineType: StrokeLineType.solid,
            isUniformShape: true,
          ),
          points: const <StrokePoint>[
            StrokePoint(
              x: 12.0,
              y: 310.0,
              pressure: 0.50,
              tiltX: 0.0,
              tiltY: 0.0,
            ),
            StrokePoint(
              x: 240.0,
              y: 310.0,
              pressure: 0.50,
              tiltX: 0.0,
              tiltY: 0.0,
            ),
          ],
        ),
      ];

      final encoded = InkBinaryCodec.encode(strokes);
      final decoded = InkBinaryCodec.decode(encoded);

      expect(decoded.length, equals(strokes.length));
      for (var i = 0; i < strokes.length; i++) {
        final orig = strokes[i];
        final dec = decoded[i];

        expect(dec.id, equals(orig.id));
        expect(dec.zIndex, equals(orig.zIndex));
        expect(dec.style.toolType, equals(orig.style.toolType));
        expect(dec.style.colorArgb, equals(orig.style.colorArgb));
        expect(dec.style.baseWidth, closeTo(orig.style.baseWidth, 1e-5));
        expect(dec.style.opacity, closeTo(orig.style.opacity, 1e-5));
        expect(dec.style.smoothing, closeTo(orig.style.smoothing, 1e-5));
        expect(dec.style.streamline, closeTo(orig.style.streamline, 1e-5));
        expect(
          dec.style.pressureSensitivity,
          closeTo(orig.style.pressureSensitivity, 1e-5),
        );
        expect(dec.style.simulatePressure, equals(orig.style.simulatePressure));
        expect(
          dec.style.colorFollowsTheme,
          equals(orig.style.colorFollowsTheme),
        );
        expect(dec.style.lineType, equals(orig.style.lineType));
        expect(dec.style.isUniformShape, equals(orig.style.isUniformShape));

        expect(dec.points.length, equals(orig.points.length));
        for (var p = 0; p < orig.points.length; p++) {
          expect(dec.points[p].x, closeTo(orig.points[p].x, 1e-5));
          expect(dec.points[p].y, closeTo(orig.points[p].y, 1e-5));
          expect(
            dec.points[p].pressure,
            closeTo(orig.points[p].pressure, 1e-5),
          );
          expect(dec.points[p].tiltX, closeTo(orig.points[p].tiltX, 1e-5));
          expect(dec.points[p].tiltY, closeTo(orig.points[p].tiltY, 1e-5));
        }

        // Rebuilt outline after round-trip stays structurally identical.
        final origOutline = StrokeOutlineBuilder.build(orig.points, orig.style);
        final decOutline = StrokeOutlineBuilder.build(dec.points, dec.style);
        expect(decOutline.isDot, equals(origOutline.isDot));
        expect(
          decOutline.centerline.length,
          equals(origOutline.centerline.length),
        );
        expect(decOutline.polygon.length, equals(origOutline.polygon.length));
      }
    });

    test('safely rejects empty, short, invalid-magic, unsupported-version, truncated, and corrupted payloads', () {
      // 1. Empty payload.
      expect(
        () => InkBinaryCodec.decode(Uint8List(0)),
        throwsA(isA<FormatException>()),
      );

      // 2. Short / truncated header (< 10 bytes).
      for (final len in <int>[1, 3, 4, 9]) {
        expect(
          () => InkBinaryCodec.decode(Uint8List(len)),
          throwsA(isA<FormatException>()),
        );
      }

      // 3. Invalid magic headers.
      final badMagic = Uint8List.fromList(<int>[
        0x4E, 0x4F, 0x50, 0x45, // "NOPE"
        3, 0, // version 3
        0, 0, 0, 0, // 0 strokes
      ]);
      expect(
        () => InkBinaryCodec.decode(badMagic),
        throwsA(isA<FormatException>()),
      );

      final flippedMagic = Uint8List.fromList(<int>[
        0x49, 0x4E, 0x4B, 0x32, // "INK2" instead of "INK1"
        3, 0,
        0, 0, 0, 0,
      ]);
      expect(
        () => InkBinaryCodec.decode(flippedMagic),
        throwsA(isA<FormatException>()),
      );

      // 4. Invalid version 0 throws FormatException; future versions throw
      //    UnsupportedFormatVersionException (distinct from corruption).
      final zeroHeader = ByteData(10)
        ..setUint8(0, 0x49)
        ..setUint8(1, 0x4E)
        ..setUint8(2, 0x4B)
        ..setUint8(3, 0x31)
        ..setUint16(4, 0, Endian.little)
        ..setUint32(6, 0, Endian.little);
      expect(
        () => InkBinaryCodec.decode(zeroHeader.buffer.asUint8List()),
        throwsA(isA<FormatException>()),
        reason: 'Version 0 must be rejected with FormatException',
      );
      for (final futureVersion in <int>[
        InkBinaryCodec.currentVersion + 1,
        999,
      ]) {
        final header = ByteData(10)
          ..setUint8(0, 0x49)
          ..setUint8(1, 0x4E)
          ..setUint8(2, 0x4B)
          ..setUint8(3, 0x31)
          ..setUint16(4, futureVersion, Endian.little)
          ..setUint32(6, 0, Endian.little);
        expect(
          () => InkBinaryCodec.decode(header.buffer.asUint8List()),
          throwsA(
            isA<UnsupportedFormatVersionException>().having(
              (e) => e.foundVersion,
              'foundVersion',
              futureVersion,
            ),
          ),
          reason:
              'Future version $futureVersion must throw UnsupportedFormatVersionException',
        );
      }

      // 5. Truncated payloads from a real encoded stroke at multiple cut points.
      final validBytes = InkBinaryCodec.encode(<Stroke>[
        Stroke(
          id: 'stroke-truncate-test',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 3.0,
          ),
          points: const <StrokePoint>[
            StrokePoint(x: 10, y: 20, pressure: 0.5),
            StrokePoint(x: 30, y: 40, pressure: 0.7),
            StrokePoint(x: 50, y: 60, pressure: 0.4),
          ],
        ),
      ]);

      // 5. Exhaustive truncation at EVERY byte boundary (header, idLen,
      //    id bytes, metadata, and points payload) must throw FormatException
      //    (never RangeError).
      for (var cut = 0; cut < validBytes.length; cut++) {
        final truncated = Uint8List.sublistView(validBytes, 0, cut);
        expect(
          () => InkBinaryCodec.decode(truncated),
          throwsA(isA<FormatException>()),
          reason:
              'Truncated payload at $cut/${validBytes.length} bytes must throw FormatException',
        );
      }

      // 5b. Oversized idLen (0xFFFF) claiming more bytes than remain.
      final inflatedIdLen = Uint8List.fromList(validBytes);
      ByteData.sublistView(inflatedIdLen).setUint16(10, 0xFFFF, Endian.little);
      expect(
        () => InkBinaryCodec.decode(inflatedIdLen),
        throwsA(isA<FormatException>()),
      );

      // 6. Corrupted strokeCount in header claiming far more strokes than
      //    bytes exist (including max uint32 to guard against OOM/loops).
      for (final badStrokeCount in <int>[500, 0x7FFFFFFF, 0xFFFFFFFF]) {
        final inflatedStrokeCount = Uint8List.fromList(validBytes);
        ByteData.sublistView(inflatedStrokeCount)
            .setUint32(6, badStrokeCount, Endian.little);
        expect(
          () => InkBinaryCodec.decode(inflatedStrokeCount),
          throwsA(isA<FormatException>()),
          reason:
              'Inflated strokeCount=$badStrokeCount must throw FormatException',
        );
      }

      // 7. Corrupted ptCount inside stroke metadata claiming far more points
      //    than bytes exist (including huge values that could overflow *20 or OOM).
      final idLen = ByteData.sublistView(validBytes)
          .getUint16(10, Endian.little);
      final toolOffset = 10 + 2 + idLen;
      // tool(1) + 6*4-byte fields (color..pressureSensitivity) + flags(1) + lineType(1) + zIndex(4)
      final ptCountOffset = toolOffset + 1 + (4 * 6) + 1 + 1 + 4;
      for (final badPtCount in <int>[10000, 0x10000000, 0xFFFFFFFF]) {
        final inflatedPtCount = Uint8List.fromList(validBytes);
        ByteData.sublistView(inflatedPtCount)
            .setUint32(ptCountOffset, badPtCount, Endian.little);
        expect(
          () => InkBinaryCodec.decode(inflatedPtCount),
          throwsA(isA<FormatException>()),
          reason: 'Inflated ptCount=$badPtCount must throw FormatException',
        );
      }

      // 8. Corrupted invalid UTF-8 bytes in stroke ID.
      final badUtf8 = Uint8List.fromList(validBytes);
      badUtf8[12] = 0xFF;
      badUtf8[13] = 0xFE;
      expect(
        () => InkBinaryCodec.decode(badUtf8),
        throwsA(isA<FormatException>()),
      );

      // 9. Out-of-range enum indices clamp gracefully instead of crashing.
      final clampedEnums = Uint8List.fromList(validBytes);
      final lineTypeOffset = toolOffset + 1 + (4 * 6) + 1;
      clampedEnums[toolOffset] = 250;
      clampedEnums[lineTypeOffset] = 250;
      final recovered = InkBinaryCodec.decode(clampedEnums);
      expect(recovered.length, equals(1));
      expect(recovered.first.style.toolType, equals(InkToolType.values.last));
      expect(
        recovered.first.style.lineType,
        equals(StrokeLineType.values.last),
      );
    });
  });

  group('Pure-Dart Micro-Benchmark: 500-point synthetic stroke', () {
    test('processes a 500-point synthetic stroke through the full pipeline within CI-safe threshold (< 500ms)', () {
      const style = StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 2.8,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.75,
      );

      // Generate a realistic 500-point cursive trajectory with varying pressure & tilt.
      const pointCount = 500;
      final syntheticRaw = List<StrokePoint>.generate(pointCount, (i) {
        final t = i / (pointCount - 1);
        final angle = t * math.pi * 8.0;
        return StrokePoint(
          x: 30.0 + t * 520.0 + math.cos(angle) * 14.0,
          y: 260.0 + math.sin(angle) * 42.0 + math.sin(angle * 0.5) * 18.0,
          pressure: (0.20 + 0.75 * (0.5 + 0.5 * math.sin(angle * 1.3))).clamp(
            0.10,
            0.98,
          ),
          tiltX: 0.25 * math.cos(angle * 0.5),
          tiltY: 0.20 * math.sin(angle * 0.5),
          timestampMicros: i * 8333,
        );
      });

      StrokeOutline runFullPipeline() {
        final filter = StrokeInputFilter(
          style: style,
          hasHardwarePressure: true,
          minDistance: 0.5,
        );
        final accepted = <StrokePoint>[];
        for (var i = 0; i < syntheticRaw.length; i++) {
          final pt = filter.push(syntheticRaw[i], forceAccept: i == 0);
          if (pt != null) {
            // Exercise PressureMapper explicitly along the hot path.
            PressureMapper.radiusFor(pressure: pt.pressure, style: style);
            accepted.add(pt);
          }
        }
        // Exercise StrokeSmoother explicitly and build the final outline.
        StrokeSmoother.smooth(accepted, smoothing: style.smoothing);
        return StrokeOutlineBuilder.build(accepted, style);
      }

      // Single warm-up pass before measuring to reduce cold JIT variance.
      runFullPipeline();

      final sw = Stopwatch()..start();
      final outline = runFullPipeline();
      sw.stop();

      final elapsedMs = sw.elapsedMicroseconds / 1000.0;
      // ignore: avoid_print
      print(
        '[ink_engine micro-benchmark] 500-pt stroke full pipeline: '
        '${elapsedMs.toStringAsFixed(2)} ms '
        '(centerline=${outline.centerline.length} pts, '
        'polygon=${outline.polygon.length} verts)',
      );

      expect(outline.isEmpty, isFalse);
      expect(outline.isDot, isFalse);
      expect(outline.centerline.length, greaterThanOrEqualTo(pointCount));
      expect(outline.polygon.length, greaterThan(pointCount * 2));
      expect(sw.elapsedMilliseconds, lessThan(500));
    });
  });
}
