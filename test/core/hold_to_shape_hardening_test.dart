// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';

List<StrokePoint> _circlePoints({
  required Vec2 center,
  required double rx,
  required double ry,
  int steps = 28,
  int dtMicros = 8000,
}) => <StrokePoint>[
  for (var i = 0; i <= steps; i++)
    StrokePoint(
      x: center.x + math.cos(2.0 * math.pi * i / steps) * rx,
      y: center.y + math.sin(2.0 * math.pi * i / steps) * ry,
      pressure: 0.55,
      timestampMicros: i * dtMicros,
    ),
];

List<StrokePoint> _polyPoints(
  List<Vec2> verts, {
  int stepsPerEdge = 10,
  int dtMicros = 8000,
}) {
  final out = <StrokePoint>[];
  var ts = 0;
  for (var i = 0; i < verts.length; i++) {
    final a = verts[i];
    final b = verts[(i + 1) % verts.length];
    for (var s = 0; s < stepsPerEdge; s++) {
      final t = s / stepsPerEdge;
      out.add(
        StrokePoint(
          x: a.x + (b.x - a.x) * t,
          y: a.y + (b.y - a.y) * t,
          pressure: 0.55,
          timestampMicros: ts,
        ),
      );
      ts += dtMicros;
    }
  }
  out.add(
    StrokePoint(
      x: verts.first.x,
      y: verts.first.y,
      pressure: 0.55,
      timestampMicros: ts,
    ),
  );
  return out;
}

/// Small cursive 'o' (diameter 14 pt).
List<StrokePoint> _smallLetterO({double size = 14.0}) => _circlePoints(
  center: const Vec2(100, 100),
  rx: size * 0.5,
  ry: size * 0.5,
  steps: 24,
);

/// Small cursive 'e' (height ~14 pt).
List<StrokePoint> _smallLetterE({double size = 14.0}) {
  final r = size * 0.5;
  final pts = <StrokePoint>[];
  for (var i = 0; i <= 20; i++) {
    final t = i / 20.0;
    final angle = -0.2 * math.pi + t * 1.9 * math.pi;
    pts.add(
      StrokePoint(
        x: 100 + math.cos(angle) * r * (0.85 + 0.15 * t),
        y: 100 + math.sin(angle) * r,
        pressure: 0.5,
        timestampMicros: i * 8000,
      ),
    );
  }
  return pts;
}

/// Small cursive 'a' (closed oval + short tail, ~15 pt).
List<StrokePoint> _smallLetterA({double size = 15.0}) {
  final r = size * 0.45;
  final pts = _circlePoints(
    center: const Vec2(100, 100),
    rx: r,
    ry: r * 1.05,
    steps: 20,
  ).toList();
  var ts = pts.last.timestampMicros;
  for (var i = 1; i <= 5; i++) {
    ts += 8000;
    pts.add(
      StrokePoint(
        x: 100 + r,
        y: 100 - r * 0.3 + i * (size * 0.15),
        pressure: 0.5,
        timestampMicros: ts,
      ),
    );
  }
  return pts;
}

/// Small cursive 'd' (closed bowl + short ascender, ~16 pt).
List<StrokePoint> _smallLetterD({double size = 16.0}) {
  final r = size * 0.35;
  final pts = _circlePoints(
    center: const Vec2(100, 100),
    rx: r,
    ry: r,
    steps: 18,
  ).toList();
  var ts = pts.last.timestampMicros;
  for (var i = 1; i <= 6; i++) {
    ts += 8000;
    pts.add(
      StrokePoint(
        x: 100 + r,
        y: 100 - i * (size * 0.16),
        pressure: 0.5,
        timestampMicros: ts,
      ),
    );
  }
  return pts;
}

/// Small cursive 'g' (closed bowl + short descender loop, ~18 pt).
List<StrokePoint> _smallLetterG({double size = 18.0}) {
  final r = size * 0.35;
  final pts = _circlePoints(
    center: const Vec2(100, 100),
    rx: r,
    ry: r,
    steps: 18,
  ).toList();
  var ts = pts.last.timestampMicros;
  for (var i = 1; i <= 6; i++) {
    ts += 8000;
    pts.add(
      StrokePoint(
        x: 100 + r - i * 0.6,
        y: 100 + i * (size * 0.15),
        pressure: 0.5,
        timestampMicros: ts,
      ),
    );
  }
  return pts;
}

void _feedStrokeToController(
  CanvasController controller,
  List<StrokePoint> points, {
  required EditorToolState toolState,
  int pointerId = 1,
  double zoom = 1.0,
}) {
  final first = points.first;
  controller.startPointer(
    pointerId: pointerId,
    pagePos: first.position,
    pressure: first.pressure,
    hasHardwarePressure: true,
    tiltX: 0,
    tiltY: 0,
    timestampMicros: first.timestampMicros,
    kind: PointerDeviceKind.stylus,
    toolState: toolState,
    zoom: zoom,
  );
  for (var i = 1; i < points.length; i++) {
    final p = points[i];
    controller.updatePointer(
      pointerId: pointerId,
      pagePos: p.position,
      pressure: p.pressure,
      tiltX: 0,
      tiltY: 0,
      timestampMicros: p.timestampMicros,
      kind: PointerDeviceKind.stylus,
    );
  }
}

void main() {
  const holdPen = EditorToolState(
    activeMode: EditorActiveMode.fountainPen,
    holdToShapeEnabled: true,
    scribbleToEraseEnabled: false,
  );

  group('HoldToShapeRecognizer hardening (P1.2)', () {
    test(
      'zero false positives on small closed letters o, e, a, d, g (8-18 pt)',
      () {
        final letters = <String, List<StrokePoint>>{
          'o (10pt)': _smallLetterO(size: 10.0),
          'o (18pt)': _smallLetterO(size: 18.0),
          'e (12pt)': _smallLetterE(size: 12.0),
          'e (18pt)': _smallLetterE(size: 18.0),
          'a (14pt)': _smallLetterA(size: 14.0),
          'd (16pt)': _smallLetterD(size: 16.0),
          'g (18pt)': _smallLetterG(size: 18.0),
        };

        for (final entry in letters.entries) {
          final recognized = HoldToShapeRecognizer.recognize(entry.value);
          expect(
            recognized,
            isNull,
            reason:
                'small letter ${entry.key} must not be recognized as a shape',
          );
        }
      },
    );

    test('rejects sloppy closed blobs that previously triggered loose ellipse or fallback rectangle', () {
      // Irregular 5-lobe indented blob (~70pt wide) with avgEllipseErr ~0.18
      // and orthoErr ~0.09: previously matched loose ellipse (<0.22) or
      // fallback rectangle (<0.11), now cleanly rejected.
      final lumpyBlob = <StrokePoint>[
        for (var i = 0; i <= 40; i++)
          () {
            final theta = 2.0 * math.pi * i / 40;
            final r =
                35.0 *
                (1.0 +
                    0.28 * math.cos(2.0 * theta) +
                    0.22 * math.sin(5.0 * theta));
            return StrokePoint(
              x: 100 + math.cos(theta) * r,
              y: 100 + math.sin(theta) * r,
              pressure: 0.5,
              timestampMicros: i * 8000,
            );
          }(),
      ];
      expect(HoldToShapeRecognizer.recognize(lumpyBlob), isNull);
    });

    test('recognizes intentional lines, circles, ellipses, triangles, and rectangles (diag >= 50 pt)', () {
      // Line (120 pt)
      final line = <StrokePoint>[
        for (var i = 0; i <= 16; i++)
          StrokePoint(
            x: 40.0 + i * 7.5,
            y: 100.0,
            pressure: 0.5,
            timestampMicros: i * 8000,
          ),
      ];
      expect(
        HoldToShapeRecognizer.recognize(line)?.kind,
        RecognizedShapeKind.line,
      );

      // Circle (diameter 70 pt, diag ~99 pt)
      final circle = _circlePoints(
        center: const Vec2(120, 120),
        rx: 35,
        ry: 35,
      );
      expect(
        HoldToShapeRecognizer.recognize(circle)?.kind,
        RecognizedShapeKind.circle,
      );

      // Ellipse (120 x 56 pt)
      final ellipse = _circlePoints(
        center: const Vec2(120, 120),
        rx: 60,
        ry: 28,
      );
      expect(
        HoldToShapeRecognizer.recognize(ellipse)?.kind,
        RecognizedShapeKind.ellipse,
      );

      // Triangle (diag ~144 pt)
      final triangle = _polyPoints(const <Vec2>[
        Vec2(120, 40),
        Vec2(190, 150),
        Vec2(50, 150),
      ]);
      expect(
        HoldToShapeRecognizer.recognize(triangle)?.kind,
        RecognizedShapeKind.triangle,
      );

      // Rectangle (120 x 70 pt, diag ~139 pt)
      final rect = _polyPoints(const <Vec2>[
        Vec2(60, 60),
        Vec2(180, 60),
        Vec2(180, 130),
        Vec2(60, 130),
      ]);
      expect(
        HoldToShapeRecognizer.recognize(rect)?.kind,
        RecognizedShapeKind.rectangle,
      );
    });
  });

  group('StrokeSession Hold-to-Shape timer, zoom-aware stillness & velocity guard (P1.2)', () {
    test('holdToShapeDuration is 550ms', () {
      expect(
        CanvasController.holdToShapeDuration,
        equals(const Duration(milliseconds: 550)),
      );
    });

    testWidgets(
      'zero false triggers on small letters o, e, a, d, g with 460ms pause or slow continuous closure',
      (tester) async {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        final smallLetters = <List<StrokePoint>>[
          _smallLetterO(size: 16.0),
          _smallLetterE(size: 16.0),
          _smallLetterA(size: 16.0),
          _smallLetterD(size: 16.0),
          _smallLetterG(size: 18.0),
        ];

        var pid = 100;
        for (final pts in smallLetters) {
          _feedStrokeToController(
            controller,
            pts,
            toolState: holdPen,
            pointerId: pid,
          );
          await tester.pump(const Duration(milliseconds: 460));
          expect(controller.isAdjustingHoldShape, isFalse);
          await tester.pump(const Duration(milliseconds: 200));
          expect(controller.isAdjustingHoldShape, isFalse);
          controller.endPointer(
            pointerId: pid,
            pagePos: pts.last.position,
            pressure: 0.0,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: pts.last.timestampMicros + 660000,
          );
          pid++;
        }

        // Slow continuous closure (mid-motion): even a large circle (diag >= 80pt)
        // must NOT trigger if the stylus keeps creeping at >= 8.0 pt/s during the
        // last 250ms inside the stillness radius (tested at zoom=0.5 where radius=5.0pt).
        final slowCircle = _circlePoints(
          center: const Vec2(200, 200),
          rx: 45,
          ry: 45,
          steps: 28,
        );
        _feedStrokeToController(
          controller,
          slowCircle,
          toolState: holdPen,
          pointerId: 200,
          zoom: 0.5,
        );
        // Creep continuously at 10 pt/s (0.3 pt every 30ms -> 3.0 pt in 300ms,
        // staying within zoom=0.5 stillness radius of 5.0 pt for 570ms!).
        var ts = slowCircle.last.timestampMicros;
        var cx = slowCircle.last.x;
        final cy = slowCircle.last.y;
        for (var step = 0; step < 19; step++) {
          await tester.pump(const Duration(milliseconds: 30));
          ts += 30000;
          cx += 0.25; // 8.33 pt/s >= 8.0 pt/s, total 4.75pt < 5.0pt stillness radius
          controller.updatePointer(
            pointerId: 200,
            pagePos: Vec2(cx, cy),
            pressure: 0.5,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: ts,
            kind: PointerDeviceKind.stylus,
          );
        }
        expect(
          controller.isAdjustingHoldShape,
          isFalse,
          reason:
              'slow continuous motion (>= 8 pt/s) must not trigger mid-motion',
        );
        controller.cancelPointer(200);
      },
    );

    testWidgets(
      '100% recognition on intentional line, circle, triangle, and rectangle after 600ms pause (not at 460ms)',
      (tester) async {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        final cases = <(RecognizedShapeKind, List<StrokePoint>)>[
          (
            RecognizedShapeKind.line,
            <StrokePoint>[
              for (var i = 0; i <= 14; i++)
                StrokePoint(
                  x: 60.0 + i * 10.0,
                  y: 120.0,
                  pressure: 0.55,
                  timestampMicros: i * 8000,
                ),
            ],
          ),
          (
            RecognizedShapeKind.circle,
            _circlePoints(center: const Vec2(200, 200), rx: 45, ry: 45),
          ),
          (
            RecognizedShapeKind.triangle,
            _polyPoints(const <Vec2>[
              Vec2(200, 80),
              Vec2(280, 210),
              Vec2(120, 210),
            ]),
          ),
          (
            RecognizedShapeKind.rectangle,
            _polyPoints(const <Vec2>[
              Vec2(100, 100),
              Vec2(240, 100),
              Vec2(240, 190),
              Vec2(100, 190),
            ]),
          ),
        ];

        var pid = 300;
        for (final (expectedKind, pts) in cases) {
          _feedStrokeToController(
            controller,
            pts,
            toolState: holdPen,
            pointerId: pid,
          );
          // 460ms is below the 550ms hold threshold -> must NOT trigger yet.
          await tester.pump(const Duration(milliseconds: 460));
          expect(
            controller.isAdjustingHoldShape,
            isFalse,
            reason: '${expectedKind.name} should not trigger at 460ms',
          );

          // At 600ms total pause -> MUST recognize the expected shape.
          await tester.pump(const Duration(milliseconds: 140));
          expect(
            controller.isAdjustingHoldShape,
            isTrue,
            reason: '${expectedKind.name} must trigger after 600ms stillness',
          );
          expect(controller.recognizedShape?.kind, equals(expectedKind));

          controller.cancelPointer(pid);
          pid++;
        }
      },
    );

    testWidgets(
      'stillness radius scales inversely with zoom (2.5 / zoom.clamp(0.5, 4.0))',
      (tester) async {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        final linePts = <StrokePoint>[
          for (var i = 0; i <= 14; i++)
            StrokePoint(
              x: 60.0 + i * 10.0,
              y: 120.0,
              pressure: 0.55,
              timestampMicros: i * 8000,
            ),
        ];

        // At zoom=2.0, stillness radius is 2.5 / 2.0 = 1.25 pt.
        _feedStrokeToController(
          controller,
          linePts,
          toolState: holdPen,
          pointerId: 400,
          zoom: 2.0,
        );
        await tester.pump(const Duration(milliseconds: 300));
        // Move 2.0 pt (> 1.25 pt at zoom=2.0, though < old fixed 4.5 pt):
        // must reset the 550ms stillness timer!
        controller.updatePointer(
          pointerId: 400,
          pagePos: linePts.last.position + const Vec2(2.0, 0.0),
          pressure: 0.55,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: linePts.last.timestampMicros + 300000,
          kind: PointerDeviceKind.stylus,
        );

        // 300ms after reset (600ms total since initial stop) -> still NOT triggered.
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.isAdjustingHoldShape, isFalse);

        // After another 260ms (560ms since reset) -> NOW triggers.
        await tester.pump(const Duration(milliseconds: 260));
        expect(controller.isAdjustingHoldShape, isTrue);
        expect(
          controller.recognizedShape?.kind,
          equals(RecognizedShapeKind.line),
        );

        controller.cancelPointer(400);
      },
    );
  });
}
