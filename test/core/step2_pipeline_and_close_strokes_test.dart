import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Computes the maximum point-to-polyline deviation of [smoothed] against [raw].
double _maxDeviationFromPolyline(
  List<StrokePoint> smoothed,
  List<Vec2> rawPolyline,
) {
  var maxDev = 0.0;
  for (final sp in smoothed) {
    var bestSq = double.infinity;
    for (var i = 0; i < rawPolyline.length - 1; i++) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        sp.position,
        rawPolyline[i],
        rawPolyline[i + 1],
      );
      if (dSq < bestSq) bestSq = dSq;
    }
    final dev = math.sqrt(bestSq);
    if (dev > maxDev) maxDev = dev;
  }
  return maxDev;
}

/// Computes the maximum distance of every original vertex in [rawPolyline]
/// from the smoothed centerline (ensuring cusps are not clipped inward).
double _maxVertexClipping(
  List<Vec2> rawPolyline,
  List<StrokePoint> smoothed,
) {
  var maxClip = 0.0;
  for (final v in rawPolyline) {
    var bestSq = double.infinity;
    for (var i = 0; i < smoothed.length - 1; i++) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        v,
        smoothed[i].position,
        smoothed[i + 1].position,
      );
      if (dSq < bestSq) bestSq = dSq;
    }
    final dist = math.sqrt(bestSq);
    if (dist > maxClip) maxClip = dist;
  }
  return maxClip;
}

List<Vec2> _densify(List<Vec2> pts, {double step = 0.55}) {
  final out = <Vec2>[pts.first];
  for (var i = 1; i < pts.length; i++) {
    final a = pts[i - 1];
    final b = pts[i];
    final d = a.distanceTo(b);
    final n = math.max(1, (d / step).ceil());
    for (var s = 1; s <= n; s++) {
      out.add(Vec2.lerp(a, b, s / n));
    }
  }
  return out;
}

List<Vec2> _smallLetterPath(String letter, {double size = 10.0}) {
  final r = size * 0.5;
  switch (letter) {
    case 'o':
      return <Vec2>[
        for (var i = 0; i <= 40; i++)
          Vec2(
            100 + math.cos(2 * math.pi * i / 40) * r,
            100 + math.sin(2 * math.pi * i / 40) * r,
          ),
      ];
    case 'e':
      // Horizontal crossbar + loop curving up-left and down-right.
      final pts = <Vec2>[
        Vec2(100 - r * 0.8, 100),
        Vec2(100 + r * 0.85, 100),
      ];
      for (var i = 1; i <= 28; i++) {
        final a = -0.05 * math.pi - (i / 28.0) * 1.7 * math.pi;
        pts.add(Vec2(100 + math.cos(a) * r, 100 + math.sin(a) * r));
      }
      return _densify(pts);
    case 'a':
      // Counter-clockwise bowl with a sharp top-right cusp then vertical down-stem.
      final pts = <Vec2>[];
      for (var i = 0; i <= 24; i++) {
        final a = -0.25 * math.pi - (i / 24.0) * 1.85 * math.pi;
        pts.add(Vec2(100 + math.cos(a) * r * 0.9, 100 + math.sin(a) * r * 0.85));
      }
      // Sharp cusp at top-right, reversing straight down into stem + exit hook.
      pts.add(Vec2(100 + r * 0.85, 100 - r * 0.75));
      pts.add(Vec2(100 + r * 0.85, 100 + r * 0.95));
      pts.add(Vec2(100 + r * 1.15, 100 + r * 0.85));
      return _densify(pts);
    case 'd':
      // Bowl + sharp vertical ascender up and back down.
      final pts = <Vec2>[];
      for (var i = 0; i <= 24; i++) {
        final a = -0.25 * math.pi - (i / 24.0) * 1.85 * math.pi;
        pts.add(Vec2(100 + math.cos(a) * r * 0.85, 100 + math.sin(a) * r * 0.8));
      }
      pts.add(Vec2(100 + r * 0.85, 100 - r * 1.8));
      pts.add(Vec2(100 + r * 0.85, 100 + r * 0.9));
      return _densify(pts);
    case 'g':
      // Stem down + sharp left descender hook.
      return _densify(<Vec2>[
        Vec2(100 + r * 0.85, 100 - r * 0.8),
        Vec2(100 + r * 0.85, 100 + r * 1.4),
        Vec2(100 + r * 0.4, 100 + r * 1.85),
        Vec2(100 - r * 0.4, 100 + r * 1.75),
        Vec2(100 - r * 0.75, 100 + r * 1.3),
      ]);
    default:
      throw ArgumentError('Unsupported letter: $letter');
  }
}

void main() {
  group('Step 2 — Problem 1: Close rapid strokes (< 30ms) & small-letter fidelity', () {
    test(
      'two rapid strokes (< 30ms apart, g bowl + g stem) with resting palm touch cause zero viewport shift or coordinate jump',
      () {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final viewport = ViewportController();
        addTearDown(viewport.dispose);
        viewport.updateViewportSize(const Size(1280, 900));
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          holdToShapeEnabled: true,
          scribbleToEraseEnabled: false,
          rejectTouchForDrawing: true,
          streamline: 0.0,
        );

        final router = InputRouter(
          viewport: viewport,
          notebook: notebook,
          readToolState: () => penTool,
          readSelectedObjectId: () => null,
          onUnfocusText: () {},
          isSpacePressed: () => false,
          isCtrlPressed: () => false,
          isShiftPressed: () => false,
        );
        addTearDown(router.dispose);

        final slot = viewport.layout.slots.first;
        final page = slot.page;
        final initialPan = viewport.panOffset;

        Offset toViewport(Vec2 pagePos) =>
            viewport.stripToViewport(ViewportController.pageToStrip(pagePos, slot));

        // Stroke 1: bowl of 'g' (10pt diameter circle at (120, 120)).
        final bowl = <Vec2>[
          for (var i = 0; i <= 20; i++)
            Vec2(
              120 + math.cos(2 * math.pi * i / 20) * 5.0,
              120 + math.sin(2 * math.pi * i / 20) * 5.0,
            ),
        ];

        router.handlePointerDown(
          PointerDownEvent(
            pointer: 101,
            kind: PointerDeviceKind.stylus,
            position: toViewport(bowl.first),
            pressure: 420,
            pressureMin: 0,
            pressureMax: 1024,
            timeStamp: const Duration(milliseconds: 100),
          ),
        );
        for (var i = 1; i < bowl.length; i++) {
          router.handlePointerMove(
            PointerMoveEvent(
              pointer: 101,
              kind: PointerDeviceKind.stylus,
              position: toViewport(bowl[i]),
              pressure: 420 + i * 10.0,
              pressureMin: 0,
              pressureMax: 1024,
              timeStamp: Duration(milliseconds: 100 + i * 4),
            ),
          );
        }
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 101,
            kind: PointerDeviceKind.stylus,
            position: toViewport(bowl.last),
            pressure: 0,
            pressureMin: 0,
            pressureMax: 1024,
            timeStamp: const Duration(milliseconds: 184),
          ),
        );
        expect(page.canvasController.document.strokeCount, 1);

        // 10 ms later (within the < 30ms rapid stroke gap): resting palm emits
        // touch down + move. Post-stylus palm cooldown MUST prevent viewport pan!
        router.handlePointerDown(
          const PointerDownEvent(
            pointer: 500,
            kind: PointerDeviceKind.touch,
            position: Offset(620, 480),
            timeStamp: Duration(milliseconds: 194),
          ),
        );
        router.handlePointerMove(
          const PointerMoveEvent(
            pointer: 500,
            kind: PointerDeviceKind.touch,
            position: Offset(645, 455),
            timeStamp: Duration(milliseconds: 202),
          ),
        );
        expect(viewport.panOffset, equals(initialPan));
        expect(viewport.isFlinging, isFalse);

        // Stroke 2: stem + hook of 'g', starting only 22 ms after Stroke 1 PointerUp!
        final stem = _densify(const <Vec2>[
          Vec2(125, 115),
          Vec2(125, 127),
          Vec2(122, 131),
          Vec2(116, 130),
        ]);
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 102,
            kind: PointerDeviceKind.stylus,
            position: toViewport(stem.first),
            pressure: 450,
            pressureMin: 0,
            pressureMax: 1024,
            timeStamp: const Duration(milliseconds: 206),
          ),
        );
        for (var i = 1; i < stem.length; i++) {
          router.handlePointerMove(
            PointerMoveEvent(
              pointer: 102,
              kind: PointerDeviceKind.stylus,
              position: toViewport(stem[i]),
              pressure: 480,
              pressureMin: 0,
              pressureMax: 1024,
              timeStamp: Duration(milliseconds: 206 + i * 4),
            ),
          );
        }
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 102,
            kind: PointerDeviceKind.stylus,
            position: toViewport(stem.last),
            pressure: 0,
            pressureMin: 0,
            pressureMax: 1024,
            timeStamp: Duration(milliseconds: 206 + stem.length * 4),
          ),
        );

        expect(page.canvasController.document.strokeCount, 2);
        expect(viewport.panOffset, equals(initialPan));

        final committedStem = page.canvasController.document.strokes[1];
        expect(committedStem.points.first.x, closeTo(125.0, 0.25));
        expect(committedStem.points.first.y, closeTo(115.0, 0.25));
        expect(committedStem.points.last.x, closeTo(116.0, 0.25));
        expect(committedStem.points.last.y, closeTo(130.0, 0.25));

        final smoothedStem = StrokeSmoother.smooth(
          committedStem.points,
          smoothing: penTool.smoothing,
        );
        expect(_maxDeviationFromPolyline(smoothedStem, stem), lessThan(0.20));
        expect(_maxVertexClipping(stem, smoothedStem), lessThan(0.20));
      },
    );

    test(
      'small letters a, e, o, d, g (8-12 pt) at streamline=0.0 maintain maxDev < 0.20 pt with cusp preservation',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 2.6,
          smoothing: 0.35,
          streamline: 0.0,
        );

        for (final letter in const <String>['a', 'e', 'o', 'd', 'g']) {
          for (final size in const <double>[8.0, 10.0, 12.0]) {
            final rawPolyline = _smallLetterPath(letter, size: size);
            final filter = StrokeInputFilter(
              style: style,
              hasHardwarePressure: true,
            );
            final accepted = <StrokePoint>[];
            for (var i = 0; i < rawPolyline.length; i++) {
              final pt = filter.push(
                StrokePoint(
                  x: rawPolyline[i].x,
                  y: rawPolyline[i].y,
                  pressure: 0.55,
                  timestampMicros: i * 8333,
                ),
                forceAccept: i == 0,
              );
              if (pt != null) accepted.add(pt);
            }

            final smoothed = StrokeSmoother.smooth(
              accepted,
              smoothing: style.smoothing,
            );
            final maxDev = _maxDeviationFromPolyline(smoothed, rawPolyline);
            final acceptedPositions = [for (final p in accepted) p.position];
            final maxClip = _maxVertexClipping(acceptedPositions, smoothed);

            expect(
              maxDev,
              lessThan(0.20),
              reason: 'letter "$letter" ($size pt) maxDev=$maxDev exceeded 0.20 pt',
            );
            expect(
              maxClip,
              lessThan(0.20),
              reason: 'letter "$letter" ($size pt) cusp clip=$maxClip exceeded 0.20 pt',
            );
          }
        }
      },
    );
  });

  group('Step 2 — Problem 2: Hardware pressure trust & visible width dynamics', () {
    test(
      'fountainPen (w=3.0, sens=0.8) ramping p=0.15 -> 0.90 achieves maxWidth / minWidth >= 2.2',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 3.0,
          smoothing: 0.35,
          streamline: 0.0,
          pressureSensitivity: 0.80,
        );

        // Direct PressureMapper check.
        final rLight = PressureMapper.radiusFor(pressure: 0.15, style: style);
        final rHeavy = PressureMapper.radiusFor(pressure: 0.90, style: style);
        expect(rHeavy / rLight, greaterThanOrEqualTo(2.5));

        // Full horizontal stroke outline width check (excluding entry/exit tapers).
        final pts = <StrokePoint>[
          for (var i = 0; i < 60; i++)
            StrokePoint(
              x: 20.0 + i * 4.0,
              y: 100.0,
              pressure: i < 25
                  ? 0.15
                  : (i < 35 ? 0.15 + ((i - 25) / 10.0) * 0.75 : 0.90),
              timestampMicros: i * 8333,
            ),
        ];

        final outline = StrokeOutlineBuilder.build(pts, style);
        expect(outline.isEmpty, isFalse);

        // Measure vertical stroke thickness (maxY - minY) in the light interior
        // (x in 55..95) vs heavy interior (x in 180..225).
        double measureWidthInBand(double xMin, double xMax) {
          var minY = double.infinity;
          var maxY = double.negativeInfinity;
          for (final v in outline.polygon) {
            if (v.x >= xMin && v.x <= xMax) {
              if (v.y < minY) minY = v.y;
              if (v.y > maxY) maxY = v.y;
            }
          }
          return maxY - minY;
        }

        final minWidth = measureWidthInBand(55.0, 95.0);
        final maxWidth = measureWidthInBand(180.0, 225.0);
        expect(minWidth, greaterThan(0.5));
        expect(maxWidth / minWidth, greaterThanOrEqualTo(2.2));
      },
    );

    test(
      'StrokeInputFilter trusts hardware pressure beyond 4 constant samples and ignores spurious 0 lift-off',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 3.0,
          streamline: 0.0,
          simulatePressure: true,
        );
        final filter = StrokeInputFilter(
          style: style,
          hasHardwarePressure: true,
        );

        final outputs = <StrokePoint>[];
        // 12 samples at constant 0.35 (previously switched to sim after sample 4!).
        for (var i = 0; i < 12; i++) {
          final pt = filter.push(
            StrokePoint(
              x: 10.0 + i * 5.0,
              y: 50.0,
              pressure: 0.35,
              timestampMicros: i * 8333,
            ),
            forceAccept: i == 0,
          )!;
          outputs.add(pt);
          expect(pt.pressure, closeTo(0.35, 1e-6));
        }

        // Now ramp up to 0.88.
        final heavy = filter.push(
          const StrokePoint(
            x: 80.0,
            y: 50.0,
            pressure: 0.88,
            timestampMicros: 12 * 8333,
          ),
        )!;
        expect(heavy.pressure, closeTo(0.88, 1e-6));

        // Spurious zero-pressure lift-off event inherits previous valid hardware pressure.
        final liftOff = filter.push(
          const StrokePoint(
            x: 85.0,
            y: 50.0,
            pressure: 0.0,
            timestampMicros: 13 * 8333,
          ),
          forceAccept: true,
        )!;
        expect(liftOff.pressure, closeTo(0.88, 1e-6));
      },
    );

    test(
      'late hardware pressure ramp after 12 constant 0.5 samples is respected smoothly without breaking T1 prefix-stability',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 3.0,
          smoothing: 0.35,
          streamline: 0.0,
          pressureSensitivity: 0.80,
          simulatePressure: true,
        );

        // 20 constant 0.50 points at normal writing speed (~960 pt/s),
        // then smooth ramp up to 0.92.
        final pts = <StrokePoint>[
          for (var i = 0; i < 70; i++)
            StrokePoint(
              x: 20.0 + i * 8.0,
              y: 120.0,
              pressure: i < 20
                  ? 0.50
                  : (i < 30 ? 0.50 + ((i - 20) / 10.0) * 0.42 : 0.92),
              timestampMicros: i * 8333,
            ),
        ];

        final fullBuilder = IncrementalStrokeOutlineBuilder(style);
        for (final p in pts) {
          fullBuilder.add(p);
        }
        final fullOutline = fullBuilder.finish();

        // Compare against both a purely constant 0.50 stroke and a late ramp DOWN to 0.15.
        final constPts = <StrokePoint>[
          for (final p in pts) p.copyWith(pressure: 0.50),
        ];
        final constOutline = StrokeOutlineBuilder.build(constPts, style);

        final lightRampPts = <StrokePoint>[
          for (var i = 0; i < 70; i++)
            StrokePoint(
              x: 20.0 + i * 8.0,
              y: 120.0,
              pressure: i < 20
                  ? 0.50
                  : (i < 30 ? 0.50 - ((i - 20) / 10.0) * 0.35 : 0.15),
              timestampMicros: i * 8333,
            ),
        ];
        final lightRampOutline = StrokeOutlineBuilder.build(lightRampPts, style);

        double widthInBand(StrokeOutline outline, double xMin, double xMax) {
          var minY = double.infinity;
          var maxY = double.negativeInfinity;
          for (final v in outline.polygon) {
            if (v.x >= xMin && v.x <= xMax) {
              if (v.y < minY) minY = v.y;
              if (v.y > maxY) maxY = v.y;
            }
          }
          return maxY - minY;
        }

        final rampedHeavyWidth = widthInBand(fullOutline, 340.0, 480.0);
        final constSectionWidth = widthInBand(constOutline, 340.0, 480.0);
        final rampedLightWidth = widthInBand(lightRampOutline, 340.0, 480.0);
        expect(
          rampedHeavyWidth,
          greaterThan(constSectionWidth * 1.4),
          reason: 'late hardware pressure ramp UP after sample 20 must widen the stroke',
        );
        expect(
          rampedLightWidth,
          lessThan(constSectionWidth * 0.7),
          reason: 'late hardware pressure ramp DOWN after sample 20 must thin the stroke',
        );
        expect(rampedHeavyWidth / rampedLightWidth, greaterThanOrEqualTo(2.4));

        // Check smoothness of transition (no abrupt step jump between adjacent polygon verts).
        var maxStepY = 0.0;
        for (var i = 1; i < fullBuilder.settledLeftChain.length; i++) {
          final dy = (fullBuilder.settledLeftChain[i].y -
                  fullBuilder.settledLeftChain[i - 1].y)
              .abs();
          if (dy > maxStepY) maxStepY = dy;
        }
        expect(maxStepY, lessThan(0.35));

        // Verify strict T1 prefix-stability across cuts before and after the ramp!
        for (final cut in const <int>[15, 22, 35, 50]) {
          final partial = IncrementalStrokeOutlineBuilder(style);
          for (var i = 0; i <= cut; i++) {
            partial.add(pts[i]);
          }
          final partialLeft = partial.settledLeftChain;
          for (var i = 0; i < partialLeft.length; i++) {
            expect(partialLeft[i], equals(fullOutline.polygon[i]));
          }
        }
      },
    );
  });
}
