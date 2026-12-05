import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';

List<StrokePoint> _densifyPolyline(
  List<Vec2> controlPoints, {
  double step = 2.0,
  int dtMicros = 4000,
}) {
  if (controlPoints.isEmpty) return const <StrokePoint>[];
  final out = <StrokePoint>[
    StrokePoint(
      x: controlPoints.first.x,
      y: controlPoints.first.y,
      pressure: 0.5,
      timestampMicros: 0,
    ),
  ];
  var ts = 0;
  for (var i = 1; i < controlPoints.length; i++) {
    final a = controlPoints[i - 1];
    final b = controlPoints[i];
    final dist = a.distanceTo(b);
    final segments = math.max(1, (dist / step).ceil());
    for (var s = 1; s <= segments; s++) {
      ts += dtMicros;
      final t = s / segments;
      out.add(
        StrokePoint(
          x: a.x + (b.x - a.x) * t,
          y: a.y + (b.y - a.y) * t,
          pressure: 0.5,
          timestampMicros: ts,
        ),
      );
    }
  }
  return out;
}

/// Generates a cursive-like stroke with sharp valleys and rounded/narrow peaks
/// advancing left-to-right (simulating 'm', 'mamma', 'minim', 'www').
List<StrokePoint> _cursiveWave({
  required int cycles,
  required double cycleWidth,
  required double height,
  double startX = 20.0,
  double baseY = 100.0,
  bool sharpPeaks = true,
}) {
  final pts = <Vec2>[];
  for (var c = 0; c < cycles; c++) {
    final x0 = startX + c * cycleWidth;
    pts.add(Vec2(x0, baseY));
    if (sharpPeaks) {
      pts.add(Vec2(x0 + cycleWidth * 0.45, baseY - height));
      pts.add(Vec2(x0 + cycleWidth * 0.55, baseY - height));
    } else {
      pts.add(Vec2(x0 + cycleWidth * 0.5, baseY - height));
    }
  }
  pts.add(Vec2(startX + cycles * cycleWidth, baseY));
  return _densifyPolyline(pts, step: 2.0);
}

/// Generates connected cursive 'e' loops advancing left-to-right.
List<StrokePoint> _cursiveLoops({
  required int count,
  double spacing = 18.0,
  double loopW = 10.0,
  double loopH = 14.0,
  double startX = 20.0,
  double baseY = 100.0,
}) {
  final pts = <Vec2>[];
  for (var i = 0; i < count; i++) {
    final cx = startX + i * spacing;
    // Enter from bottom-left, loop up-right, back-left at top, down to baseline.
    pts.add(Vec2(cx - 2, baseY));
    pts.add(Vec2(cx + loopW * 0.7, baseY - loopH * 0.45));
    pts.add(Vec2(cx + loopW * 0.5, baseY - loopH));
    pts.add(Vec2(cx - loopW * 0.1, baseY - loopH * 0.75));
    pts.add(Vec2(cx + loopW * 0.1, baseY - loopH * 0.15));
    pts.add(Vec2(cx + spacing * 0.85, baseY));
  }
  return _densifyPolyline(pts, step: 1.8);
}

void main() {
  const penStyle = StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 3.0,
  );

  group('ScribbleDetector hardening (P0.2)', () {
    test('EditorToolState defaults scribbleToEraseEnabled to false (opt-in)', () {
      const defaults = EditorToolState();
      expect(defaults.scribbleToEraseEnabled, isFalse);
    });

    test('zero false positives on cursive handwriting, Greek xi, and hatching', () {
      // 1. Single cursive 'm' (3 arches)
      final letterM = _cursiveWave(cycles: 3, cycleWidth: 9.0, height: 14.0);
      expect(
        ScribbleDetector.isScribbleGesture(letterM),
        isFalse,
        reason: 'cursive "m" must not trigger scribble',
      );

      // 2. Cursive 'mamma' (high reversal density advancing horizontally)
      final wordMamma = _cursiveWave(
        cycles: 10,
        cycleWidth: 9.5,
        height: 15.0,
        sharpPeaks: false,
      );
      expect(
        ScribbleDetector.isScribbleGesture(wordMamma),
        isFalse,
        reason: 'cursive "mamma" must not trigger scribble',
      );

      // 3. Cursive 'minim' (tall narrow sharp zig-zag strokes advancing right)
      final wordMinim = _cursiveWave(
        cycles: 9,
        cycleWidth: 8.5,
        height: 16.0,
        sharpPeaks: false,
      );
      expect(
        ScribbleDetector.isScribbleGesture(wordMinim),
        isFalse,
        reason: 'cursive "minim" must not trigger scribble',
      );

      // 4. Cursive 'eee' (connected loops)
      final wordEee = _cursiveLoops(count: 4, spacing: 15.0, loopW: 9.0, loopH: 14.0);
      expect(
        ScribbleDetector.isScribbleGesture(wordEee),
        isFalse,
        reason: 'cursive "eee" must not trigger scribble',
      );

      // 5. Cursive 'www' (sharp inverted peaks advancing right)
      final wordWww = _cursiveWave(
        cycles: 6,
        cycleWidth: 11.0,
        height: 16.0,
        sharpPeaks: false,
      );
      expect(
        ScribbleDetector.isScribbleGesture(wordWww),
        isFalse,
        reason: 'cursive "www" must not trigger scribble',
      );

      // 6. Cursive 'come' (mixed curved/looped/arched word)
      final wordCome = _densifyPolyline(
        const <Vec2>[
          // 'c'
          Vec2(28, 88), Vec2(20, 92), Vec2(20, 100), Vec2(28, 100),
          // 'o'
          Vec2(34, 92), Vec2(42, 92), Vec2(42, 100), Vec2(34, 100), Vec2(36, 93),
          // 'm'
          Vec2(48, 100), Vec2(50, 86), Vec2(54, 100), Vec2(58, 86),
          Vec2(62, 100), Vec2(66, 86), Vec2(70, 100),
          // 'e'
          Vec2(78, 94), Vec2(82, 88), Vec2(76, 88), Vec2(75, 98), Vec2(85, 100),
        ],
        step: 2.0,
      );
      expect(
        ScribbleDetector.isScribbleGesture(wordCome),
        isFalse,
        reason: 'cursive "come" must not trigger scribble',
      );

      // 7. Greek 'ξ' (xi): top-to-bottom oscillating wiggles
      final greekXi = _densifyPolyline(
        const <Vec2>[
          Vec2(50, 60),
          Vec2(64, 62),
          Vec2(52, 70),
          Vec2(64, 74),
          Vec2(50, 82),
          Vec2(63, 88),
          Vec2(51, 96),
          Vec2(62, 102),
          Vec2(54, 110),
        ],
        step: 2.0,
      );
      expect(
        ScribbleDetector.isScribbleGesture(greekXi),
        isFalse,
        reason: 'Greek "ξ" must not trigger scribble',
      );

      // 8. Continuous hatching / tratteggio advancing along a band
      final hatching = _densifyPolyline(
        const <Vec2>[
          Vec2(20, 120), Vec2(34, 96),
          Vec2(28, 120), Vec2(44, 96),
          Vec2(38, 120), Vec2(54, 96),
          Vec2(48, 120), Vec2(64, 96),
          Vec2(58, 120), Vec2(74, 96),
          Vec2(68, 120), Vec2(84, 96),
          Vec2(78, 120), Vec2(94, 96),
        ],
        step: 2.0,
      );
      expect(
        ScribbleDetector.isScribbleGesture(hatching),
        isFalse,
        reason: 'continuous hatching ("tratteggio") must not trigger scribble',
      );
    });

    test('100% true positives on horizontal, vertical, and diagonal scribbles over strokes and shapes', () {
      // 1. Horizontal scribble (5 reversals back-and-forth over same horizontal band)
      final horizontalScribble = _densifyPolyline(
        const <Vec2>[
          Vec2(50, 88),
          Vec2(140, 92),
          Vec2(52, 98),
          Vec2(142, 103),
          Vec2(54, 108),
          Vec2(138, 114),
          Vec2(56, 118),
        ],
        step: 3.0,
      );
      expect(ScribbleDetector.isScribbleGesture(horizontalScribble), isTrue);

      final docH = PageInkDocument();
      docH.addStroke(
        Stroke(
          id: 'h-target',
          style: penStyle,
          points: const <StrokePoint>[
            StrokePoint(x: 40, y: 100),
            StrokePoint(x: 160, y: 100),
          ],
        ),
      );
      expect(
        ScribbleDetector.detectErasedStrokeIds(
          points: horizontalScribble,
          index: docH.spatialIndex,
        ),
        equals(<String>['h-target']),
      );

      // 2. Vertical scribble (5 reversals back-and-forth over same vertical band)
      final verticalScribble = _densifyPolyline(
        const <Vec2>[
          Vec2(90, 50),
          Vec2(94, 145),
          Vec2(98, 52),
          Vec2(102, 142),
          Vec2(106, 54),
          Vec2(110, 140),
          Vec2(100, 58),
        ],
        step: 3.0,
      );
      expect(ScribbleDetector.isScribbleGesture(verticalScribble), isTrue);

      final docV = PageInkDocument();
      docV.addStroke(
        Stroke(
          id: 'v-target',
          style: penStyle,
          points: const <StrokePoint>[
            StrokePoint(x: 100, y: 40),
            StrokePoint(x: 100, y: 160),
          ],
        ),
      );
      expect(
        ScribbleDetector.detectErasedStrokeIds(
          points: verticalScribble,
          index: docV.spatialIndex,
        ),
        equals(<String>['v-target']),
      );

      // 3. Diagonal scribble (5 reversals along 45-degree band)
      final diagonalScribble = _densifyPolyline(
        const <Vec2>[
          Vec2(50, 50),
          Vec2(130, 130),
          Vec2(58, 44),
          Vec2(138, 124),
          Vec2(66, 38),
          Vec2(144, 118),
          Vec2(62, 52),
        ],
        step: 3.0,
      );
      expect(ScribbleDetector.isScribbleGesture(diagonalScribble), isTrue);

      final docD = PageInkDocument();
      docD.addStroke(
        Stroke(
          id: 'd-target',
          style: penStyle,
          points: const <StrokePoint>[
            StrokePoint(x: 45, y: 45),
            StrokePoint(x: 145, y: 145),
          ],
        ),
      );
      expect(
        ScribbleDetector.detectErasedStrokeIds(
          points: diagonalScribble,
          index: docD.spatialIndex,
        ),
        equals(<String>['d-target']),
      );

      // 4. Scribble over a shape target
      const shapes = <ScribbleShapeTarget>[
        ScribbleShapeTarget(
          id: 'rect-1',
          bounds: Rect2D(60, 75, 145, 130),
          segments: <(Vec2, Vec2)>[
            (Vec2(60, 75), Vec2(145, 75)),
            (Vec2(145, 75), Vec2(145, 130)),
            (Vec2(145, 130), Vec2(60, 130)),
            (Vec2(60, 130), Vec2(60, 75)),
          ],
        ),
      ];
      expect(
        ScribbleDetector.detectErasedShapeIds(
          points: horizontalScribble,
          shapes: shapes,
        ),
        equals(<String>['rect-1']),
      );
    });

    test('100% true positives on realistic curved U-turn and quick 3-reversal scribbles', () {
      // Smooth curved horizontal scribble with rounded U-turn arcs (radius ~7pt)
      // simulating rapid natural stylus back-and-forth movement.
      final curvedHorizontal = <StrokePoint>[];
      var ts = 0;
      const passes = 4; // 3 U-turns (R -> L -> R -> L)
      for (var p = 0; p < passes; p++) {
        final goingRight = p.isEven;
        final y = 90.0 + p * 8.0;
        final xStart = goingRight ? 55.0 : 135.0;
        final xEnd = goingRight ? 135.0 : 55.0;
        for (var s = 0; s <= 12; s++) {
          final t = s / 12.0;
          curvedHorizontal.add(
            StrokePoint(
              x: xStart + (xEnd - xStart) * t,
              y: y + math.sin(t * math.pi) * 1.5,
              pressure: 0.55,
              timestampMicros: ts,
            ),
          );
          ts += 6000;
        }
        // Soft rounded U-turn arc connecting to next pass.
        if (p < passes - 1) {
          final arcCenterX = goingRight ? 135.0 : 55.0;
          final arcCenterY = y + 4.0;
          for (var a = 1; a <= 5; a++) {
            final frac = a / 6.0;
            final angle = goingRight
                ? (-math.pi * 0.5 + frac * math.pi)
                : (-math.pi * 0.5 - frac * math.pi);
            curvedHorizontal.add(
              StrokePoint(
                x: arcCenterX + math.cos(angle) * 6.5,
                y: arcCenterY + math.sin(angle) * 4.0,
                pressure: 0.55,
                timestampMicros: ts,
              ),
            );
            ts += 6000;
          }
        }
      }
      expect(
        ScribbleDetector.isScribbleGesture(curvedHorizontal),
        isTrue,
        reason: 'natural horizontal scribble with soft U-turns must trigger',
      );

      // Curved diagonal scribble (rotated 45 deg).
      const cos45 = 0.70710678;
      final curvedDiagonal = <StrokePoint>[
        for (final pt in curvedHorizontal)
          StrokePoint(
            x: 100 + (pt.x - 95) * cos45 - (pt.y - 102) * cos45,
            y: 100 + (pt.x - 95) * cos45 + (pt.y - 102) * cos45,
            pressure: pt.pressure,
            timestampMicros: pt.timestampMicros,
          ),
      ];
      expect(
        ScribbleDetector.isScribbleGesture(curvedDiagonal),
        isTrue,
        reason: 'natural diagonal scribble with soft U-turns must trigger',
      );

      // Curved vertical scribble (rotated 90 deg).
      final curvedVertical = <StrokePoint>[
        for (final pt in curvedHorizontal)
          StrokePoint(
            x: 100 + (pt.y - 102),
            y: 100 + (pt.x - 95),
            pressure: pt.pressure,
            timestampMicros: pt.timestampMicros,
          ),
      ];
      expect(
        ScribbleDetector.isScribbleGesture(curvedVertical),
        isTrue,
        reason: 'natural vertical scribble with soft U-turns must trigger',
      );
    });

    test('detectErasedStrokeIds does not erase a neighboring stroke grazed at a single apex', () {
      final doc = PageInkDocument();
      // Main target directly under the scribble.
      doc.addStroke(
        Stroke(
          id: 'main-target',
          style: penStyle,
          points: const <StrokePoint>[
            StrokePoint(x: 50, y: 100),
            StrokePoint(x: 140, y: 100),
          ],
        ),
      );
      // Neighboring vertical stroke at x=160 that a single scribble overshoot
      // briefly grazes within 3.0 pt (x=157) without actually scribbling over it.
      doc.addStroke(
        Stroke(
          id: 'neighbor-grazed',
          style: penStyle,
          points: const <StrokePoint>[
            StrokePoint(x: 160, y: 40),
            StrokePoint(x: 160, y: 160),
          ],
        ),
      );

      final scribbleWithSingleGraze = _densifyPolyline(
        const <Vec2>[
          Vec2(55, 88),
          Vec2(135, 92),
          Vec2(55, 97),
          Vec2(157, 101), // single grazing apex 3pt away from x=160
          Vec2(55, 106),
          Vec2(135, 111),
          Vec2(55, 116),
          Vec2(135, 102),
        ],
        step: 3.0,
      );

      expect(ScribbleDetector.isScribbleGesture(scribbleWithSingleGraze), isTrue);
      final hitIds = ScribbleDetector.detectErasedStrokeIds(
        points: scribbleWithSingleGraze,
        index: doc.spatialIndex,
      );
      expect(hitIds, contains('main-target'));
      expect(hitIds, isNot(contains('neighbor-grazed')));
    });
  });
}
