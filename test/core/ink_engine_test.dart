// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

void main() {
  const penStyle = StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 3.0,
    smoothing: 0.6,
    streamline: 0.45,
  );

  const highlighterStyle = StrokeStyle(
    toolType: InkToolType.highlighter,
    colorArgb: 0xFFFFE066,
    baseWidth: 16.0,
    opacity: 0.38,
  );

  group('StrokeInputFilter (One-Euro + Streamline)', () {
    test('reduces high-frequency jitter while tracking trajectory', () {
      final filter = StrokeInputFilter(style: penStyle);
      final outputs = <StrokePoint>[];
      for (var i = 0; i < 30; i++) {
        final jitterY = (i.isEven ? 1.5 : -1.5);
        final pt = filter.push(
          StrokePoint(
            x: i * 4.0,
            y: 50.0 + jitterY,
            pressure: 0.5,
            timestampMicros: i * 8333, // ~120Hz
          ),
        );
        if (pt != null) outputs.add(pt);
      }

      expect(outputs.length, greaterThan(10));
      // Average deviation from y=50 should be strictly smaller than raw jitter (1.5).
      final avgDev =
          outputs
              .skip(3)
              .map((p) => (p.y - 50.0).abs())
              .reduce((a, b) => a + b) /
          (outputs.length - 3);
      expect(avgDev, lessThan(1.1));
    });

    test('preserves hardware stylus pressure when available', () {
      final filter = StrokeInputFilter(
        style: penStyle,
        hasHardwarePressure: true,
      );
      final p1 = filter.push(
        const StrokePoint(x: 0, y: 0, pressure: 0.2, timestampMicros: 0),
        forceAccept: true,
      )!;
      final p2 = filter.push(
        const StrokePoint(x: 10, y: 0, pressure: 0.9, timestampMicros: 8333),
      )!;
      expect(p1.pressure, closeTo(0.2, 0.01));
      expect(p2.pressure, greaterThan(p1.pressure));
    });

    test('bypasses One-Euro at 0% with 0.45px micro-jitter gate, ramps cutoff gently at low streamline, and caps at 0.45', () {
      const rawStyle = StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 2.6,
        smoothing: 0.35,
        streamline: 0.0,
      );
      final rawFilter = StrokeInputFilter(style: rawStyle, minDistance: 0.45);
      expect(rawFilter.effectiveStreamline, equals(0.0));

      final sample1 = rawFilter.push(
        const StrokePoint(x: 10.0, y: 20.0, pressure: 0.5, timestampMicros: 0),
        forceAccept: true,
      )!;
      // Sub-pixel micro-jitter (< 0.45 px) is discarded on the zero-lag path.
      final microJitter = rawFilter.push(
        const StrokePoint(
          x: 10.2,
          y: 20.2,
          pressure: 0.5,
          timestampMicros: 8333,
        ),
      );
      expect(microJitter, isNull);

      // Moves >= 0.45 px are accepted with exact untouched raw coordinates.
      final sample2 = rawFilter.push(
        const StrokePoint(
          x: 10.5,
          y: 20.2,
          pressure: 0.5,
          timestampMicros: 16666,
        ),
      )!;
      expect(sample1.x, equals(10.0));
      expect(sample1.y, equals(20.0));
      expect(sample2.x, equals(10.5));
      expect(sample2.y, equals(20.2));

      // Gentle ramp at low stabilization (5%..20%): high minCutoff avoids 'C' squishing.
      final low5Filter = StrokeInputFilter(
        style: rawStyle.copyWith(streamline: 0.05),
      );
      final low20Filter = StrokeInputFilter(
        style: rawStyle.copyWith(streamline: 0.20),
      );
      expect(low5Filter.activeMinCutoff, greaterThan(15.0));
      expect(low20Filter.activeMinCutoff, greaterThan(10.0));
      expect(
        low5Filter.activeMinCutoff,
        greaterThan(low20Filter.activeMinCutoff),
      );

      const maxStyle = StrokeStyle(
        toolType: InkToolType.brushPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 2.6,
        streamline: 1.0,
      );
      final maxFilter = StrokeInputFilter(style: maxStyle);
      expect(maxFilter.effectiveStreamline, closeTo(0.45, 1e-6));
      expect(maxFilter.activeMinCutoff, closeTo(1.8, 0.05));
    });
  });

  group('StrokeSmoother & StrokeOutlineBuilder', () {
    test('builds closed variable-width outline polygon for pen strokes', () {
      final pts = <StrokePoint>[
        const StrokePoint(x: 10, y: 10, pressure: 0.3),
        const StrokePoint(x: 40, y: 25, pressure: 0.8),
        const StrokePoint(x: 80, y: 15, pressure: 0.5),
        const StrokePoint(x: 120, y: 40, pressure: 0.2),
      ];
      final outline = StrokeOutlineBuilder.build(pts, penStyle);
      expect(outline.isDot, isFalse);
      expect(outline.polygon.length, greaterThan(20));
      expect(outline.centerline.length, greaterThan(pts.length));
    });

    test('produces dot outline for single tap', () {
      final outline = StrokeOutlineBuilder.build(const [
        StrokePoint(x: 50, y: 50, pressure: 0.6),
      ], penStyle);
      expect(outline.isDot, isTrue);
      expect(outline.dotCenter, const Vec2(50, 50));
      expect(outline.dotRadius, greaterThan(0));
    });

    test('highlighter produces centerline without filled polygon', () {
      final outline = StrokeOutlineBuilder.build(const [
        StrokePoint(x: 0, y: 0),
        StrokePoint(x: 50, y: 0),
        StrokePoint(x: 100, y: 10),
      ], highlighterStyle);
      expect(outline.polygon, isEmpty);
      expect(outline.centerline.length, greaterThanOrEqualTo(3));
    });

    test(
      'tight curve loop receives >= 5 subpoints per segment without flattening',
      () {
        // Simulate a tiny cursive "e" eyelet (6 raw points over ~10x10 pt).
        final eyelet = <StrokePoint>[
          const StrokePoint(x: 0, y: 8),
          const StrokePoint(x: 6, y: 4),
          const StrokePoint(x: 8, y: 0),
          const StrokePoint(x: 3, y: 0),
          const StrokePoint(x: 1, y: 6),
          const StrokePoint(x: 9, y: 10),
        ];
        final smoothed = StrokeSmoother.smooth(eyelet, smoothing: 0.35);
        // 5 segments * >= 5 subpoints = at least 26 points.
        expect(smoothed.length, greaterThanOrEqualTo(26));
      },
    );

    test(
      'small circle preserves roundness with zero inward shrinking/flattening',
      () {
        const center = Vec2(100, 100);
        const radius = 6.0;
        const sampleCount = 12;
        final circle = <StrokePoint>[
          for (var i = 0; i <= sampleCount; i++)
            StrokePoint(
              x: center.x + math.cos(2 * math.pi * i / sampleCount) * radius,
              y: center.y + math.sin(2 * math.pi * i / sampleCount) * radius,
              pressure: 0.5,
              timestampMicros: i * 8000,
            ),
        ];

        final smoothed = StrokeSmoother.smooth(circle, smoothing: 0.35);
        // Every interpolated point around the small circle should stay close to r=6.0
        // (no inward squishing or flattened chords).
        for (final p in smoothed) {
          final dist = p.position.distanceTo(center);
          expect(dist, greaterThan(radius * 0.94));
          expect(dist, lessThan(radius * 1.06));
        }
      },
    );

    test('spatial [0.2, 0.6, 0.2] pass attenuates alternating micro-jitter while keeping endpoints & pressure intact', () {
      final raw = <StrokePoint>[
        const StrokePoint(x: 0, y: 50.0, pressure: 0.20, timestampMicros: 0),
        const StrokePoint(x: 4, y: 51.0, pressure: 0.45, timestampMicros: 8000),
        const StrokePoint(
          x: 8,
          y: 49.0,
          pressure: 0.80,
          timestampMicros: 16000,
        ),
        const StrokePoint(
          x: 12,
          y: 51.0,
          pressure: 0.60,
          timestampMicros: 24000,
        ),
        const StrokePoint(
          x: 16,
          y: 50.0,
          pressure: 0.30,
          timestampMicros: 32000,
        ),
      ];

      final smoothed = StrokeSmoother.smooth(raw, smoothing: 0.35);
      // Endpoints and their pressures are strictly untouched.
      expect(smoothed.first.x, equals(0.0));
      expect(smoothed.first.y, equals(50.0));
      expect(smoothed.first.pressure, closeTo(0.20, 1e-6));
      expect(smoothed.last.x, closeTo(16.0, 1e-6));
      expect(smoothed.last.y, closeTo(50.0, 1e-6));
      expect(smoothed.last.pressure, closeTo(0.30, 1e-6));

      // Peak deviation from y=50 is reduced well below raw +/-1.0 jitter.
      final maxDev = smoothed
          .map((p) => (p.y - 50.0).abs())
          .reduce((a, b) => math.max(a, b));
      expect(maxDev, lessThan(0.55));
    });
  });

  group('PressureMapper pen differentiation (perfect_freehand thinning)', () {
    const ballpoint = StrokeStyle(
      toolType: InkToolType.ballpoint,
      colorArgb: 0xFF1A1D24,
      baseWidth: 4.0,
      pressureSensitivity: 0.70,
    );
    const fountain = StrokeStyle(
      toolType: InkToolType.fountainPen,
      colorArgb: 0xFF1A1D24,
      baseWidth: 4.0,
      pressureSensitivity: 0.75,
    );
    const brush = StrokeStyle(
      toolType: InkToolType.brushPen,
      colorArgb: 0xFF1A1D24,
      baseWidth: 4.0,
      pressureSensitivity: 0.85,
    );
    const pencil = StrokeStyle(
      toolType: InkToolType.pencil,
      colorArgb: 0xFF1A1D24,
      baseWidth: 2.2,
      opacity: 0.56,
      pressureSensitivity: 0.70,
    );

    test(
      'ballpoint stays clean & uniform (~0.10 thinning) regardless of speed',
      () {
        final rLow = PressureMapper.radiusFor(pressure: 0.0, style: ballpoint);
        final rHigh = PressureMapper.radiusFor(pressure: 1.0, style: ballpoint);
        final rFast = PressureMapper.radiusFor(
          pressure: 0.5,
          velocity: 1200,
          style: ballpoint,
        );
        final rSlow = PressureMapper.radiusFor(
          pressure: 0.5,
          velocity: 0,
          style: ballpoint,
        );
        expect(rLow, greaterThanOrEqualTo(2.0 * 0.88 - 1e-4));
        expect(rHigh, lessThanOrEqualTo(2.0 * 1.08 + 1e-4));
        expect(rHigh / rLow, lessThan(1.25));
        expect(rFast, closeTo(rSlow, 1e-4));
      },
    );

    test(
      'fountain pen responds smoothly to pressure and thins with velocity',
      () {
        final rSlow = PressureMapper.radiusFor(
          pressure: 0.8,
          velocity: 0,
          style: fountain,
        );
        final rFast = PressureMapper.radiusFor(
          pressure: 0.8,
          velocity: 1200,
          style: fountain,
        );
        final rLight = PressureMapper.radiusFor(
          pressure: 0.1,
          velocity: 0,
          style: fountain,
        );
        expect(rFast, lessThan(rSlow));
        expect(rSlow / rLight, greaterThan(1.6));
      },
    );

    test('brush pen has wide calligraphic excursion scaled by sensitivity', () {
      final rMin = PressureMapper.radiusFor(pressure: 0.0, style: brush);
      final rMax = PressureMapper.radiusFor(pressure: 1.0, style: brush);
      expect(rMax / rMin, greaterThan(5.0));

      // At 0% pressure sensitivity, stroke becomes much more uniform.
      final flatBrush = brush.copyWith(pressureSensitivity: 0.0);
      final flatMin = PressureMapper.radiusFor(pressure: 0.0, style: flatBrush);
      final flatMax = PressureMapper.radiusFor(pressure: 1.0, style: flatBrush);
      expect(flatMax / flatMin, lessThan(1.35));
    });

    test('pencil stays slender with gentle graphite pressure modulation', () {
      final rMin = PressureMapper.radiusFor(pressure: 0.0, style: pencil);
      final rMax = PressureMapper.radiusFor(pressure: 1.0, style: pencil);
      expect(pencil.isPencil, isTrue);
      expect(pencil.opacity, closeTo(0.56, 0.05));
      expect(rMax, greaterThan(rMin));
      expect(rMax / rMin, inInclusiveRange(1.2, 2.0));
    });

    test(
      'constant-pressure tablet falls back to velocity thinning in outline',
      () {
        final constantPts = <StrokePoint>[
          const StrokePoint(x: 0, y: 50, pressure: 0.5, timestampMicros: 0),
          const StrokePoint(
            x: 15,
            y: 50,
            pressure: 0.5,
            timestampMicros: 20000,
          ),
          const StrokePoint(
            x: 90,
            y: 55,
            pressure: 0.5,
            timestampMicros: 36000,
          ),
          const StrokePoint(
            x: 190,
            y: 50,
            pressure: 0.5,
            timestampMicros: 52000,
          ),
          const StrokePoint(
            x: 205,
            y: 50,
            pressure: 0.5,
            timestampMicros: 80000,
          ),
        ];
        final outline = StrokeOutlineBuilder.build(constantPts, fountain);
        expect(outline.isDot, isFalse);
        expect(outline.polygon.length, greaterThan(20));
      },
    );
  });

  group('PointDecimator (RDP)', () {
    test('compacts collinear points while preserving corners', () {
      final pts = <StrokePoint>[
        for (var i = 0; i <= 50; i++)
          StrokePoint(x: i * 2.0, y: 10.0, pressure: 0.5),
        for (var i = 1; i <= 50; i++)
          StrokePoint(x: 100.0, y: 10.0 + i * 2.0, pressure: 0.5),
      ];
      final decimated = PointDecimator.decimate(pts, positionEpsilon: 0.35);
      expect(decimated.length, lessThan(10));
      expect(decimated.first.position, const Vec2(0, 10));
      expect(decimated.last.position, const Vec2(100, 110));
      // Must keep the 90-degree corner at (100, 10).
      expect(
        decimated.any((p) => p.position.distanceTo(const Vec2(100, 10)) < 0.5),
        isTrue,
      );
    });
  });

  group('QuadTreeSpatialIndex & StrokeEraser (v1)', () {
    test('hitTestSegment catches fast eraser swipe crossing a thin stroke', () {
      final doc = PageInkDocument();
      final verticalStroke = Stroke(
        id: 's1',
        style: penStyle,
        points: const [StrokePoint(x: 100, y: 20), StrokePoint(x: 100, y: 200)],
      );
      doc.addStroke(verticalStroke);

      const eraser = StrokeEraser(radius: 6.0);
      // Fast horizontal swipe jumping from x=20 to x=180 across x=100.
      final res = eraser.eraseSegment(
        const Vec2(20, 100),
        const Vec2(180, 100),
        doc.spatialIndex,
      );
      expect(res.removedStrokeIds, contains('s1'));
    });

    test('eraseHighlightersOnly leaves pen strokes untouched', () {
      final doc = PageInkDocument();
      doc.addStroke(
        Stroke(
          id: 'pen1',
          style: penStyle,
          points: const [StrokePoint(x: 10, y: 50), StrokePoint(x: 90, y: 50)],
        ),
      );
      doc.addStroke(
        Stroke(
          id: 'hl1',
          style: highlighterStyle,
          points: const [StrokePoint(x: 10, y: 50), StrokePoint(x: 90, y: 50)],
        ),
      );

      const eraser = StrokeEraser(radius: 8.0, eraseHighlightersOnly: true);
      final res = eraser.erasePoint(const Vec2(50, 50), doc.spatialIndex);
      expect(res.removedStrokeIds, equals(['hl1']));
    });
  });

  group('LassoEngine & Undo/Redo', () {
    test('selects enclosed strokes, translates them, and undoes cleanly', () {
      final doc = PageInkDocument();
      doc.addStroke(
        Stroke(
          id: 'inside',
          style: penStyle,
          points: const [StrokePoint(x: 50, y: 50), StrokePoint(x: 70, y: 70)],
        ),
      );
      doc.addStroke(
        Stroke(
          id: 'outside',
          style: penStyle,
          points: const [
            StrokePoint(x: 300, y: 300),
            StrokePoint(x: 320, y: 320),
          ],
        ),
      );

      final lasso = <Vec2>[
        const Vec2(20, 20),
        const Vec2(120, 20),
        const Vec2(120, 120),
        const Vec2(20, 120),
      ];
      final sel = LassoEngine.selectStrokes(
        polygon: lasso,
        index: doc.spatialIndex,
      );
      expect(sel.strokeIds, equals(['inside']));

      doc.transformStrokes(sel.strokeIds, Transform2D.translation(100, 50));
      expect(
        doc.strokeById('inside')!.points.first.position,
        const Vec2(150, 100),
      );

      expect(doc.undo(), isTrue);
      expect(
        doc.strokeById('inside')!.points.first.position,
        const Vec2(50, 50),
      );

      expect(doc.redo(), isTrue);
      expect(
        doc.strokeById('inside')!.points.first.position,
        const Vec2(150, 100),
      );
    });

    test(
      'InkCommandStack enforces default maxHistory cap (120) and drops oldest',
      () {
        final stack = InkCommandStack();
        expect(InkCommandStack.defaultMaxHistory, 120);
        expect(stack.maxHistory, 120);

        final doc = PageInkDocument(history: stack);
        const totalStrokes = 150;
        for (var i = 0; i < totalStrokes; i++) {
          doc.addStroke(
            Stroke(
              id: 's_$i',
              style: penStyle,
              points: [
                StrokePoint(x: i.toDouble(), y: 10),
                StrokePoint(x: i.toDouble() + 5, y: 15),
              ],
            ),
          );
        }

        expect(doc.strokeCount, totalStrokes);
        expect(stack.undoLength, 120);
        expect(stack.redoLength, 0);

        // Undoing all 120 retained commands reverts s_30..s_149, leaving oldest
        // 30 evicted strokes (s_0..s_29) permanently committed.
        var undone = 0;
        while (doc.undo()) {
          undone++;
        }
        expect(undone, 120);
        expect(doc.canUndo, isFalse);
        expect(doc.strokeCount, 30);
        expect(doc.strokeById('s_0'), isNotNull);
        expect(doc.strokeById('s_29'), isNotNull);
        expect(doc.strokeById('s_30'), isNull);
        expect(stack.redoLength, 120);

        // Redoing all 120 commands restores every stroke cleanly and stays capped.
        var redone = 0;
        while (doc.redo()) {
          redone++;
        }
        expect(redone, 120);
        expect(doc.canRedo, isFalse);
        expect(doc.strokeCount, totalStrokes);
        expect(stack.undoLength, 120);
        expect(doc.strokeById('s_149'), isNotNull);
      },
    );

    test(
      'InkCommandStack validates maxHistory >= 1 and enforces custom cap',
      () {
        expect(() => InkCommandStack(maxHistory: 0), throwsArgumentError);
        expect(() => InkCommandStack(maxHistory: -5), throwsArgumentError);

        final stack = InkCommandStack(maxHistory: 4);
        final doc = PageInkDocument(history: stack);

        for (var i = 0; i < 6; i++) {
          doc.addStroke(
            Stroke(
              id: 'c_$i',
              style: penStyle,
              points: [StrokePoint(x: i * 10.0, y: 0)],
            ),
          );
        }
        expect(stack.undoLength, 4);

        // pushApplied also respects the cap and drops the oldest entry.
        var customCounter = 0;
        stack.pushApplied(
          CustomActionCommand(
            onApply: () => customCounter++,
            onRevert: () => customCounter--,
          ),
        );
        expect(stack.undoLength, 4);

        // Undo the custom command, then the 3 newest strokes (c_5, c_4, c_3).
        expect(doc.undo(), isTrue);
        expect(customCounter, -1);
        expect(doc.undo(), isTrue);
        expect(doc.strokeById('c_5'), isNull);
        expect(doc.undo(), isTrue);
        expect(doc.strokeById('c_4'), isNull);
        expect(doc.undo(), isTrue);
        expect(doc.strokeById('c_3'), isNull);
        expect(doc.undo(), isFalse);
        // Evicted c_0, c_1, c_2 remain untouched.
        expect(doc.strokeById('c_0'), isNotNull);
        expect(doc.strokeById('c_1'), isNotNull);
        expect(doc.strokeById('c_2'), isNotNull);

        // Redo brings all 4 back in order.
        for (var i = 0; i < 4; i++) {
          expect(doc.redo(), isTrue);
        }
        expect(doc.redo(), isFalse);
        expect(stack.undoLength, 4);
        expect(customCounter, 0);
        expect(doc.strokeById('c_5'), isNotNull);
      },
    );
  });

  group('InkBinaryCodec', () {
    test('round-trips strokes accurately', () {
      final original = <Stroke>[
        Stroke(
          id: 'stroke-abc',
          style: penStyle,
          zIndex: 7,
          points: const [
            StrokePoint(
              x: 12.5,
              y: 34.25,
              pressure: 0.75,
              tiltX: 0.1,
              tiltY: 0.2,
            ),
            StrokePoint(x: 88.0, y: 120.5, pressure: 0.42),
          ],
        ),
      ];
      final bytes = InkBinaryCodec.encode(original);
      final decoded = InkBinaryCodec.decode(bytes);

      expect(decoded.length, 1);
      expect(decoded.first.id, 'stroke-abc');
      expect(decoded.first.zIndex, 7);
      expect(decoded.first.style.toolType, InkToolType.fountainPen);
      expect(decoded.first.points.length, 2);
      expect(decoded.first.points.first.x, closeTo(12.5, 1e-4));
      expect(decoded.first.points.first.pressure, closeTo(0.75, 1e-4));
    });

    test(
      'round-trips v2 adaptive colorFollowsTheme and dashed/dotted lineType',
      () {
        const dashedAdaptive = StrokeStyle(
          toolType: InkToolType.ballpoint,
          colorArgb: 0xFF1A1D24,
          baseWidth: 2.5,
          colorFollowsTheme: true,
          lineType: StrokeLineType.dashed,
        );
        const dottedFixed = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFFDC2626,
          baseWidth: 3.2,
          colorFollowsTheme: false,
          lineType: StrokeLineType.dotted,
        );

        final bytes = InkBinaryCodec.encode([
          Stroke(
            id: 's-dashed',
            style: dashedAdaptive,
            points: const [
              StrokePoint(x: 10, y: 20),
              StrokePoint(x: 90, y: 20),
            ],
          ),
          Stroke(
            id: 's-dotted',
            style: dottedFixed,
            zIndex: 2,
            points: const [
              StrokePoint(x: 10, y: 40),
              StrokePoint(x: 90, y: 40),
            ],
          ),
        ]);

        final decoded = InkBinaryCodec.decode(bytes);
        expect(decoded.length, 2);
        expect(decoded[0].style.colorFollowsTheme, isTrue);
        expect(decoded[0].style.lineType, StrokeLineType.dashed);
        expect(
          decoded[0].style.resolvedColorArgb(isDarkBackground: true),
          0xFFF1F5F9,
        );
        expect(
          decoded[0].style.resolvedColorArgb(isDarkBackground: false),
          0xFF1A1D24,
        );
        expect(decoded[1].style.colorFollowsTheme, isFalse);
        expect(decoded[1].style.lineType, StrokeLineType.dotted);
        expect(
          decoded[1].style.resolvedColorArgb(isDarkBackground: true),
          0xFFDC2626,
        );
      },
    );

    test('round-trips v3 pencil toolType and pressureSensitivity', () {
      const pencilStyle = StrokeStyle(
        toolType: InkToolType.pencil,
        colorArgb: 0xFF334155,
        baseWidth: 2.2,
        opacity: 0.56,
        smoothing: 0.45,
        streamline: 0.40,
        pressureSensitivity: 0.85,
      );

      final bytes = InkBinaryCodec.encode([
        Stroke(
          id: 's-pencil',
          style: pencilStyle,
          points: const [
            StrokePoint(x: 10, y: 10, pressure: 0.4),
            StrokePoint(x: 80, y: 35, pressure: 0.7),
          ],
        ),
      ]);

      final decoded = InkBinaryCodec.decode(bytes);
      expect(decoded.length, 1);
      expect(decoded.first.style.toolType, InkToolType.pencil);
      expect(decoded.first.style.opacity, closeTo(0.56, 1e-4));
      expect(decoded.first.style.pressureSensitivity, closeTo(0.85, 1e-4));
    });
  });

  group('ScribbleDetector (Barrare per cancellare)', () {
    test('detects rapid back-and-forth scribble over existing stroke', () {
      final doc = PageInkDocument();
      doc.addStroke(
        Stroke(
          id: 'target-stroke',
          style: penStyle,
          points: const [
            StrokePoint(x: 40, y: 100),
            StrokePoint(x: 160, y: 100),
          ],
        ),
      );

      // Zig-zag scribble back and forth over y = 100.
      final scribble = <StrokePoint>[
        const StrokePoint(x: 50, y: 88, timestampMicros: 0),
        const StrokePoint(x: 80, y: 92, timestampMicros: 8000),
        const StrokePoint(x: 110, y: 96, timestampMicros: 16000),
        const StrokePoint(x: 140, y: 98, timestampMicros: 24000),
        const StrokePoint(x: 110, y: 102, timestampMicros: 32000),
        const StrokePoint(x: 80, y: 104, timestampMicros: 40000),
        const StrokePoint(x: 52, y: 106, timestampMicros: 48000),
        const StrokePoint(x: 82, y: 108, timestampMicros: 56000),
        const StrokePoint(x: 112, y: 110, timestampMicros: 64000),
        const StrokePoint(x: 142, y: 112, timestampMicros: 72000),
        const StrokePoint(x: 110, y: 114, timestampMicros: 80000),
        const StrokePoint(x: 60, y: 116, timestampMicros: 88000),
        const StrokePoint(x: 100, y: 118, timestampMicros: 96000),
        const StrokePoint(x: 140, y: 120, timestampMicros: 104000),
      ];

      expect(ScribbleDetector.isScribbleGesture(scribble), isTrue);
      final hitIds = ScribbleDetector.detectErasedStrokeIds(
        points: scribble,
        index: doc.spatialIndex,
      );
      expect(hitIds, equals(['target-stroke']));
    });

    test(
      'detects scribble over preset shape targets (square, circle, arrow)',
      () {
        final scribble = <StrokePoint>[
          const StrokePoint(x: 50, y: 88, timestampMicros: 0),
          const StrokePoint(x: 80, y: 92, timestampMicros: 8000),
          const StrokePoint(x: 110, y: 96, timestampMicros: 16000),
          const StrokePoint(x: 140, y: 98, timestampMicros: 24000),
          const StrokePoint(x: 110, y: 102, timestampMicros: 32000),
          const StrokePoint(x: 80, y: 104, timestampMicros: 40000),
          const StrokePoint(x: 52, y: 106, timestampMicros: 48000),
          const StrokePoint(x: 82, y: 108, timestampMicros: 56000),
          const StrokePoint(x: 112, y: 110, timestampMicros: 64000),
          const StrokePoint(x: 142, y: 112, timestampMicros: 72000),
          const StrokePoint(x: 110, y: 114, timestampMicros: 80000),
          const StrokePoint(x: 60, y: 116, timestampMicros: 88000),
          const StrokePoint(x: 100, y: 118, timestampMicros: 96000),
          const StrokePoint(x: 140, y: 120, timestampMicros: 104000),
        ];

        const targets = <ScribbleShapeTarget>[
          ScribbleShapeTarget(
            id: 'shape-hit',
            bounds: Rect2D(60, 70, 150, 140),
            segments: <(Vec2, Vec2)>[
              (Vec2(60, 70), Vec2(150, 70)),
              (Vec2(150, 70), Vec2(150, 140)),
              (Vec2(150, 140), Vec2(60, 140)),
              (Vec2(60, 140), Vec2(60, 70)),
            ],
          ),
          ScribbleShapeTarget(
            id: 'shape-far',
            bounds: Rect2D(400, 400, 480, 480),
            isEllipse: true,
          ),
        ];

        final hitShapeIds = ScribbleDetector.detectErasedShapeIds(
          points: scribble,
          shapes: targets,
        );
        expect(hitShapeIds, equals(['shape-hit']));
      },
    );

    test('rejects normal horizontal writing and closed circles', () {
      final normalLine = <StrokePoint>[
        for (var i = 0; i < 20; i++)
          StrokePoint(
            x: 20.0 + i * 6.0,
            y: 100.0 + math.sin(i * 0.6) * 4.0,
            timestampMicros: i * 8000,
          ),
      ];
      expect(ScribbleDetector.isScribbleGesture(normalLine), isFalse);

      final circle = <StrokePoint>[
        for (var i = 0; i <= 24; i++)
          StrokePoint(
            x: 100 + math.cos(2 * math.pi * i / 24) * 35,
            y: 100 + math.sin(2 * math.pi * i / 24) * 35,
            timestampMicros: i * 8000,
          ),
      ];
      expect(ScribbleDetector.isScribbleGesture(circle), isFalse);
    });
  });

  group('HoldToShapeRecognizer (Disegna e tieni premuto)', () {
    test('recognizes straight line and snaps to 0/45/90 degrees', () {
      // Slightly tilted (~3 deg) horizontal line -> snaps to exact 0 deg.
      final pts = <StrokePoint>[
        for (var i = 0; i <= 16; i++)
          StrokePoint(x: 50.0 + i * 10.0, y: 100.0 + i * 0.5, pressure: 0.5),
      ];
      final recognized = HoldToShapeRecognizer.recognize(pts);
      expect(recognized, isNotNull);
      expect(recognized!.kind, RecognizedShapeKind.line);
      expect(recognized.handle.y, closeTo(100.0, 0.01));

      // Adjust handle to ~44 degrees -> snaps to exact 45 degrees.
      final diag = recognized.adjustedTo(const Vec2(150, 198));
      expect(
        (diag.handle.x - diag.anchor.x),
        closeTo(diag.handle.y - diag.anchor.y, 0.5),
      );
      expect(diag.toStrokePoints().length, greaterThan(10));
    });

    test('recognizes circle, ellipse, triangle, and rectangle', () {
      final circlePts = <StrokePoint>[
        for (var i = 0; i <= 32; i++)
          StrokePoint(
            x: 200 + math.cos(2 * math.pi * i / 32) * 50,
            y: 200 + math.sin(2 * math.pi * i / 32) * 50,
            pressure: 0.5,
          ),
      ];
      final circle = HoldToShapeRecognizer.recognize(circlePts);
      expect(circle?.kind, RecognizedShapeKind.circle);
      final grownCircle = circle!.adjustedTo(const Vec2(300, 200));
      expect(grownCircle.radiusX, closeTo(100.0, 1.0));

      final ellipsePts = <StrokePoint>[
        for (var i = 0; i <= 32; i++)
          StrokePoint(
            x: 200 + math.cos(2 * math.pi * i / 32) * 90,
            y: 200 + math.sin(2 * math.pi * i / 32) * 35,
            pressure: 0.5,
          ),
      ];
      final ellipse = HoldToShapeRecognizer.recognize(ellipsePts);
      expect(ellipse?.kind, RecognizedShapeKind.ellipse);

      List<StrokePoint> tracePoly(List<Vec2> verts) {
        final out = <StrokePoint>[];
        for (var i = 0; i < verts.length; i++) {
          final a = verts[i];
          final b = verts[(i + 1) % verts.length];
          for (var s = 0; s < 10; s++) {
            final t = s / 10.0;
            out.add(
              StrokePoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
            );
          }
        }
        out.add(StrokePoint(x: verts.first.x, y: verts.first.y));
        return out;
      }

      final tri = HoldToShapeRecognizer.recognize(
        tracePoly(const [Vec2(100, 40), Vec2(180, 160), Vec2(20, 160)]),
      );
      expect(tri?.kind, RecognizedShapeKind.triangle);
      expect(tri!.activeVertexIndex, inInclusiveRange(0, 2));

      // Dragging triangle adjusts ONLY the active vertex, locking the other 2.
      final activeIdx = tri.activeVertexIndex;
      final beforeVerts = List<Vec2>.of(tri.vertices);
      final deformed = tri.adjustedTo(const Vec2(140, 15));
      expect(deformed.vertices[activeIdx], const Vec2(140, 15));
      for (var i = 0; i < 3; i++) {
        if (i != activeIdx) {
          expect(deformed.vertices[i], beforeVerts[i]);
        }
      }

      final rect = HoldToShapeRecognizer.recognize(
        tracePoly(const [
          Vec2(40, 40),
          Vec2(220, 40),
          Vec2(220, 140),
          Vec2(40, 140),
        ]),
      );
      expect(rect?.kind, RecognizedShapeKind.rectangle);
    });

    test('rectangles always enforce exact 90° corners, +-15° axis snap, and square snap', () {
      List<StrokePoint> tracePoly(List<Vec2> verts) {
        final out = <StrokePoint>[];
        for (var i = 0; i < verts.length; i++) {
          final a = verts[i];
          final b = verts[(i + 1) % verts.length];
          for (var s = 0; s < 10; s++) {
            final t = s / 10.0;
            out.add(
              StrokePoint(
                x: a.x + (b.x - a.x) * t,
                y: a.y + (b.y - a.y) * t,
                pressure: 0.65,
              ),
            );
          }
        }
        out.add(
          StrokePoint(x: verts.first.x, y: verts.first.y, pressure: 0.15),
        );
        return out;
      }

      // 1. Crooked slightly tilted (~6 deg) near-square -> axis-aligned exact square.
      final crookedSquare = HoldToShapeRecognizer.recognize(
        tracePoly(const [
          Vec2(50, 52),
          Vec2(152, 62),
          Vec2(142, 160),
          Vec2(44, 152),
        ]),
      );
      expect(crookedSquare?.kind, RecognizedShapeKind.rectangle);
      final sv = crookedSquare!.vertices;
      expect(sv.length, 4);
      // Axis-aligned (0 deg): top edge horizontal, left edge vertical, equal sides.
      expect((sv[1].y - sv[0].y).abs(), lessThan(0.01));
      expect((sv[3].x - sv[0].x).abs(), lessThan(0.01));
      expect(sv[0].distanceTo(sv[1]), closeTo(sv[1].distanceTo(sv[2]), 0.01));

      // 2. Rotated (~30 deg) rectangle -> exact 90-degree corners preserved.
      const rad = 30.0 * math.pi / 180.0;
      Vec2 rot(double x, double y) => Vec2(
        200 + x * math.cos(rad) - y * math.sin(rad),
        200 + x * math.sin(rad) + y * math.cos(rad),
      );
      final tiltedRect = HoldToShapeRecognizer.recognize(
        tracePoly([rot(-90, -40), rot(92, -37), rot(88, 42), rot(-91, 39)]),
      );
      expect(tiltedRect?.kind, RecognizedShapeKind.rectangle);
      final rv = tiltedRect!.vertices;
      expect(rv.length, 4);
      for (var i = 0; i < 4; i++) {
        final e1 = (rv[(i + 1) % 4] - rv[i]).normalized();
        final e2 = (rv[(i + 2) % 4] - rv[(i + 1) % 4]).normalized();
        expect(e1.dot(e2).abs(), lessThan(1e-4));
      }

      // 3. Circle uses constant median pressure on all points (no thin closure).
      final circleWithDip = <StrokePoint>[
        for (var i = 0; i <= 32; i++)
          StrokePoint(
            x: 200 + math.cos(2 * math.pi * i / 32) * 50,
            y: 200 + math.sin(2 * math.pi * i / 32) * 50,
            pressure: (i == 0 || i == 32) ? 0.08 : 0.72,
          ),
      ];
      final circle = HoldToShapeRecognizer.recognize(circleWithDip)!;
      final generated = circle.toStrokePoints();
      expect(generated.first.pressure, closeTo(0.72, 0.01));
      expect(generated.last.pressure, closeTo(0.72, 0.01));
      for (final p in generated) {
        expect(p.pressure, closeTo(generated.first.pressure, 1e-6));
      }

      // 4. StrokeStyle.isUniformShape round-trips via InkBinaryCodec.
      final encoded = InkBinaryCodec.encode([
        Stroke(
          id: 'u-circle',
          style: penStyle.copyWith(isUniformShape: true),
          points: generated,
        ),
      ]);
      final decoded = InkBinaryCodec.decode(encoded);
      expect(decoded.first.style.isUniformShape, isTrue);
    });
  });
}
