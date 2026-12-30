// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

Stroke _stroke(
  String id,
  List<StrokePoint> pts, {
  int zIndex = 0,
  StrokeStyle? style,
}) => Stroke(
  id: id,
  zIndex: zIndex,
  style:
      style ??
      const StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 2.5,
      ),
  points: pts,
);

void main() {
  group('PR-H3 Block 4: ink_engine surgical hardening', () {
    test(
      'A1 F-01: InkBinaryCodec.encode sanitizes non-finite/out-of-range values '
      'for lossless decode and rejects stroke IDs > 65535 UTF-8 bytes',
      () {
        final dirty = Stroke(
          id: 'dirty-1',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF112233,
            baseWidth: -5.0,
            opacity: double.nan,
            smoothing: double.infinity,
            streamline: double.negativeInfinity,
            pressureSensitivity: double.nan,
          ),
          points: <StrokePoint>[
            const StrokePoint(
              x: double.nan,
              y: 1e12,
              pressure: double.nan,
              tiltX: double.nan,
              tiltY: double.infinity,
              timestampMicros: 1000,
            ),
            const StrokePoint(
              x: 42.0,
              y: 84.0,
              pressure: 25.0,
              tiltX: -0.25,
              tiltY: 0.5,
              timestampMicros: 5000,
            ),
          ],
        );

        final encoded = InkBinaryCodec.encode(<Stroke>[dirty]);
        final decoded = InkBinaryCodec.decode(encoded);
        expect(decoded, hasLength(1));
        final s = decoded.single;
        expect(s.style.baseWidth, greaterThan(0.0));
        expect(
          s.style.baseWidth,
          lessThanOrEqualTo(InkBinaryCodec.maxBaseWidth),
        );
        expect(s.style.opacity, inInclusiveRange(0.0, 1.0));
        expect(s.points[0].x, 0.0);
        expect(s.points[0].y, InkBinaryCodec.maxAbsCoordinate);
        expect(s.points[0].pressure, inInclusiveRange(0.0, 10.0));
        expect(s.points[0].tiltX, 0.0);
        expect(s.points[0].tiltY, 0.0);
        expect(s.points[1].pressure, 10.0);
        expect(s.points[1].timestampMicros, 5000);

        final oversizedIdStroke = _stroke('a' * 65536, const <StrokePoint>[
          StrokePoint(x: 1, y: 2, pressure: 0.5),
        ]);
        expect(
          () => InkBinaryCodec.encode(<Stroke>[oversizedIdStroke]),
          throwsArgumentError,
        );
      },
    );

    test(
      'A1 F-02: RecognizedShape.adjustedTo is reversible without scale drift, '
      'clamps rectangle/ellipse radii, freezes angle near center, and caps '
      '_sampleSegment <= 2048',
      () {
        final rectVerts = const <Vec2>[
          Vec2(80, 90),
          Vec2(120, 90),
          Vec2(120, 110),
          Vec2(80, 110),
        ];
        final rect = RecognizedShape(
          kind: RecognizedShapeKind.rectangle,
          anchor: const Vec2(100, 100),
          handle: const Vec2(120, 110),
          center: const Vec2(100, 100),
          radiusX: 20,
          radiusY: 10,
          rotationRadians: 0.0,
          vertices: rectVerts,
          averagePressure: 0.6,
        );

        // Drag far out, near center, and back to original handle -> exact reversal.
        var cur = rect.adjustedTo(const Vec2(200, 150));
        cur = cur.adjustedTo(const Vec2(101, 101)); // < 6pt from center
        expect(cur.radiusX, greaterThanOrEqualTo(5.0));
        expect(cur.radiusY, greaterThanOrEqualTo(5.0));

        // Verify angle freezes inside center deadzone (no 180-deg flip).
        final beforeCenter = rect.adjustedTo(const Vec2(140, 100));
        final atOppositeCenter = beforeCenter.adjustedTo(const Vec2(98, 100));
        expect(
          (atOppositeCenter.rotationRadians - beforeCenter.rotationRadians)
              .abs(),
          lessThan(1e-6),
        );

        // Return to initial handle -> zero accumulated scale/rotation drift.
        final restored = cur.adjustedTo(const Vec2(120, 110));
        expect(restored.radiusX, closeTo(20.0, 1e-6));
        expect(restored.radiusY, closeTo(10.0, 1e-6));
        expect(restored.rotationRadians, closeTo(0.0, 1e-6));
        for (var i = 0; i < 4; i++) {
          expect(restored.vertices[i].x, closeTo(rectVerts[i].x, 1e-5));
          expect(restored.vertices[i].y, closeTo(rectVerts[i].y, 1e-5));
        }

        // Ellipse baseline reversibility + center freeze + maxRadius clamp.
        final ellipse = const RecognizedShape(
          kind: RecognizedShapeKind.ellipse,
          anchor: Vec2(100, 100),
          handle: Vec2(150, 100),
          center: Vec2(100, 100),
          radiusX: 50,
          radiusY: 30,
          rotationRadians: 0.2,
          vertices: <Vec2>[],
          averagePressure: 0.6,
        );
        final scaledEllipse = ellipse
            .adjustedTo(const Vec2(400, 100))
            .adjustedTo(const Vec2(100, 102))
            .adjustedTo(const Vec2(150, 100));
        expect(scaledEllipse.radiusX, closeTo(50.0, 1e-6));
        expect(scaledEllipse.radiusY, closeTo(30.0, 1e-6));
        expect(scaledEllipse.rotationRadians, closeTo(0.2, 1e-6));

        // Huge line segment is capped to <= 2049 points (2048 intervals).
        const hugeLine = RecognizedShape(
          kind: RecognizedShapeKind.line,
          anchor: Vec2(0, 0),
          handle: Vec2(1e6, 0),
          center: Vec2(5e5, 0),
          radiusX: 5e5,
          radiusY: 0,
          rotationRadians: 0,
          vertices: <Vec2>[Vec2(0, 0), Vec2(1e6, 0)],
          averagePressure: 0.5,
        );
        final linePts = hugeLine.toStrokePoints();
        expect(linePts.length, lessThanOrEqualTo(2049));
      },
    );

    test(
      'A1 F-03: ScribbleDetector._scribbleHitsShape avoids empty-corner false '
      'positives on triangles/diamonds and hits collinear/parallel lines',
      () {
        final triangle = ScribbleShapeTarget(
          id: 'tri',
          bounds: const Rect2D(0, 0, 100, 100),
          isClosedArea: true,
          segments: const <(Vec2, Vec2)>[
            (Vec2(50, 0), Vec2(100, 100)),
            (Vec2(100, 100), Vec2(0, 100)),
            (Vec2(0, 100), Vec2(50, 0)),
          ],
        );
        // Scribble strictly inside empty top-left corner of triangle's AABB.
        final cornerScribble = const <StrokePoint>[
          StrokePoint(x: 4, y: 4, pressure: 0.5),
          StrokePoint(x: 14, y: 4, pressure: 0.5),
          StrokePoint(x: 4, y: 12, pressure: 0.5),
          StrokePoint(x: 14, y: 12, pressure: 0.5),
        ];
        expect(
          ScribbleDetector.detectErasedShapeIds(
            points: cornerScribble,
            shapes: <ScribbleShapeTarget>[triangle],
            hitPadding: 4.0,
            alreadyVerifiedScribble: true,
          ),
          isEmpty,
        );

        // Scribble inside triangle interior -> hits.
        final insideScribble = const <StrokePoint>[
          StrokePoint(x: 40, y: 70, pressure: 0.5),
          StrokePoint(x: 60, y: 70, pressure: 0.5),
          StrokePoint(x: 40, y: 80, pressure: 0.5),
        ];
        expect(
          ScribbleDetector.detectErasedShapeIds(
            points: insideScribble,
            shapes: <ScribbleShapeTarget>[triangle],
            hitPadding: 4.0,
            alreadyVerifiedScribble: true,
          ),
          <String>['tri'],
        );

        // Collinear / parallel line within padding -> hits.
        final line = const ScribbleShapeTarget(
          id: 'line1',
          bounds: Rect2D(10, 50, 110, 50),
          isClosedArea: false,
          strokeWidth: 2.0,
          segments: <(Vec2, Vec2)>[(Vec2(10, 50), Vec2(110, 50))],
        );
        final parallelScribble = const <StrokePoint>[
          StrokePoint(x: 20, y: 54, pressure: 0.5),
          StrokePoint(x: 90, y: 54, pressure: 0.5),
        ];
        expect(
          ScribbleDetector.detectErasedShapeIds(
            points: parallelScribble,
            shapes: <ScribbleShapeTarget>[line],
            hitPadding: 6.0,
            alreadyVerifiedScribble: true,
          ),
          <String>['line1'],
        );
      },
    );

    test(
      'A1 F-04: Rect2D.empty uses inverted sentinel, preserves single points '
      'in union(), rejects empty overlaps, and skips non-finite points',
      () {
        expect(Rect2D.empty.isEmpty, isTrue);
        expect(Rect2D.empty.overlaps(const Rect2D(0, 0, 100, 100)), isFalse);
        expect(const Rect2D(50, 50, 10, 10).isEmpty, isTrue);
        expect(
          const Rect2D(50, 50, 10, 10).overlaps(const Rect2D(0, 0, 100, 100)),
          isFalse,
        );

        const singlePt = Rect2D(10, 20, 10, 20);
        expect(singlePt.isEmpty, isFalse);
        expect(
          singlePt.union(const Rect2D(30, 40, 30, 40)),
          const Rect2D(10, 20, 30, 40),
        );

        expect(
          Rect2D.fromIterable(const <Vec2>[
            Vec2(double.nan, 1),
            Vec2(double.infinity, 2),
          ]),
          Rect2D.empty,
        );
        expect(
          Stroke.computeBounds(const <StrokePoint>[
            StrokePoint(x: double.nan, y: 10, pressure: 0.5),
          ], 2.0),
          Rect2D.empty,
        );
      },
    );

    test(
      'A1 F-05: OklchHighlighterColor handles NaN/Infinity without throwing',
      () {
        expect(
          () => OklchHighlighterColor.oklchToArgb(
            const OklchColor(l: double.nan, c: double.nan, hDeg: double.nan),
          ),
          returnsNormally,
        );
        expect(
          () => OklchHighlighterColor.oklabToArgb(
            const OklabColor(
              l: double.infinity,
              a: double.nan,
              b: double.negativeInfinity,
            ),
          ),
          returnsNormally,
        );
      },
    );

    test(
      'A1 F-06: QuadTreeSpatialIndex retains cross-quadrant strokes in parent '
      'node without O(4^d) explosion',
      () {
        final tree = QuadTreeSpatialIndex(
          bounds: const Rect2D(0, 0, 1000, 1000),
          maxItemsPerNode: 4,
          maxDepth: 7,
        );
        for (var i = 0; i < 20; i++) {
          tree.insert(
            _stroke('big_$i', const <StrokePoint>[
              StrokePoint(x: 100, y: 100, pressure: 0.5),
              StrokePoint(x: 900, y: 900, pressure: 0.5),
            ]),
          );
        }
        // Root subdivides once into 4 children -> 5 nodes total, zero cascade!
        expect(tree.nodeCount, lessThanOrEqualTo(5));
        expect(tree.queryRect(const Rect2D(450, 450, 550, 550)).length, 20);

        tree.remove('big_0');
        expect(tree.queryRect(const Rect2D(450, 450, 550, 550)).length, 19);
      },
    );

    test('A1 F-07: PageInkDocument.applyTransientErase is atomic (1 revision) '
        'and maintains lazy z-index ordering', () {
      final doc = PageInkDocument();
      doc.addStroke(
        _stroke('s1', const <StrokePoint>[
          StrokePoint(x: 10, y: 10, pressure: 0.5),
        ], zIndex: 1),
      );
      doc.addStroke(
        _stroke('s2', const <StrokePoint>[
          StrokePoint(x: 20, y: 20, pressure: 0.5),
        ], zIndex: 5),
      );
      final revBefore = doc.revision;
      final removed = doc.applyTransientErase(
        removedIds: const <String>['s1'],
        addedStrokes: <Stroke>[
          _stroke('s1a', const <StrokePoint>[
            StrokePoint(x: 12, y: 12, pressure: 0.5),
          ], zIndex: 3),
        ],
      );
      expect(removed.map((s) => s.id), <String>['s1']);
      expect(doc.revision, revBefore + 1);
      expect(doc.strokes.map((s) => s.id).toList(), <String>['s1a', 's2']);
    });

    test(
      'A1 F-08: HighlighterTipGeometry builds valid chisel/rectangle ribbons '
      'for dense segments without redundant subdivision',
      () {
        final dense = <Vec2>[
          for (var i = 0; i < 40; i++) Vec2(10.0 + i * 1.5, 20.0 + math.sin(i)),
        ];
        final chisel = HighlighterTipGeometry.buildRibbon(
          dense,
          width: 14.0,
          tip: HighlighterTip.chisel,
        );
        final rect = HighlighterTipGeometry.buildRibbon(
          dense,
          width: 14.0,
          tip: HighlighterTip.rectangle,
        );
        expect(chisel.polygons, isNotEmpty);
        expect(rect.polygons, isNotEmpty);
        for (final poly in <List<Vec2>>[...chisel.polygons, ...rect.polygons]) {
          expect(poly.length, greaterThanOrEqualTo(3));
          for (final v in poly) {
            expect(v.x.isFinite && v.y.isFinite, isTrue);
          }
        }
      },
    );

    test(
      'A1 F-09: PointDecimator.decimate handles 6000 smooth points iteratively '
      'without StackOverflowError',
      () {
        final pts = <StrokePoint>[
          for (var i = 0; i < 6000; i++)
            StrokePoint(
              x: i * 0.5,
              y: 100.0 + math.sin(i * 0.01) * 40.0,
              pressure: 0.5,
              timestampMicros: i * 1000,
            ),
        ];
        final decimated = PointDecimator.decimate(pts);
        expect(decimated.first.position, pts.first.position);
        expect(decimated.last.position, pts.last.position);
        expect(decimated.length, lessThan(pts.length));
        expect(decimated.length, greaterThan(2));
      },
    );
  });
}
