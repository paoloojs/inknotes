import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/rendering/shape_geometry.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_dto.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/export_pdf_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
  LocalDatabase? db,
  LibraryRepository? repo,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
      if (db != null) localDatabaseProvider.overrideWithValue(db),
      if (repo != null) libraryRepositoryProvider.overrideWithValue(repo),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
  );
}

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

List<StrokePoint> _samplePolyline(
  List<Vec2> waypoints, {
  double step = 5.0,
  double pressure = 0.6,
}) {
  if (waypoints.isEmpty) return const <StrokePoint>[];
  final out = <StrokePoint>[];
  var ts = 0;
  for (var seg = 0; seg < waypoints.length - 1; seg++) {
    final a = waypoints[seg];
    final b = waypoints[seg + 1];
    final len = a.distanceTo(b);
    final count = math.max(1, (len / step).ceil());
    final startIdx = seg == 0 ? 0 : 1;
    for (var i = startIdx; i <= count; i++) {
      final t = i / count;
      out.add(
        StrokePoint(
          x: a.x + (b.x - a.x) * t,
          y: a.y + (b.y - a.y) * t,
          pressure: pressure,
          timestampMicros: ts,
        ),
      );
      ts += 4000;
    }
  }
  return out;
}

Stroke _makeStroke(String id, List<Vec2> waypoints) {
  return Stroke(
    id: id,
    style: const StrokeStyle(
      toolType: InkToolType.ballpoint,
      colorArgb: 0xFF1A1D24,
      baseWidth: 2.5,
    ),
    points: _samplePolyline(waypoints, step: 6.0),
  );
}

void main() {
  group('M15 — Hold-to-Shape Upgrades (HoldToShapeRecognizer)', () {
    test(
      '1a. Recognizes continuous single-stroke freehand arrow, supports adjustedTo, and emits stroke points',
      () {
        const start = Vec2(40.0, 140.0);
        const tip = Vec2(240.0, 140.0);
        const wing1 = Vec2(214.0, 118.0);
        const wing2 = Vec2(214.0, 162.0);

        final points = _samplePolyline(
          const <Vec2>[start, tip, wing1, tip, wing2],
          step: 5.0,
        );

        final recognized = HoldToShapeRecognizer.recognize(points);
        expect(recognized, isNotNull);
        expect(recognized!.kind, RecognizedShapeKind.arrow);
        expect(recognized.start.x, closeTo(start.x, 12.0));
        expect(recognized.start.y, closeTo(start.y, 12.0));
        expect(recognized.end.x, closeTo(tip.x, 12.0));
        expect(recognized.end.y, closeTo(tip.y, 12.0));

        final adjusted = recognized.adjustedTo(const Vec2(300.0, 140.0));
        expect(adjusted.kind, RecognizedShapeKind.arrow);
        expect(adjusted.start.x, closeTo(recognized.start.x, 1e-6));
        expect(adjusted.start.y, closeTo(recognized.start.y, 1e-6));
        expect(adjusted.end.x, closeTo(300.0, 1.0));
        expect(adjusted.end.y, closeTo(140.0, 1.0));

        final strokePts = adjusted.toStrokePoints();
        expect(strokePts, isNotEmpty);
        expect(strokePts.length, greaterThan(10));
      },
    );

    test(
      '1b. Single-loop anti-false-positive guard rejects multi-loop spirals & cursive scribbles (> 1.25) while recognizing clean circles (<= 1.25)',
      () {
        // 2.5-loop spiral returning near start so endpoints are close and
        // rejection is strictly driven by the pathLen / hullPerimeter guard.
        final spiralVecs = <Vec2>[];
        const spiralSteps = 180;
        for (var i = 0; i <= spiralSteps; i++) {
          final t = i / spiralSteps;
          final theta = t * 5.0 * math.pi; // 2.5 turns
          final r = 40.0 + 40.0 * t;
          spiralVecs.add(
            Vec2(200.0 + math.cos(theta) * r, 200.0 + math.sin(theta) * r),
          );
        }
        // Close back smoothly toward the start point (240, 200).
        final spiralTailStart = spiralVecs.last;
        final spiralStart = spiralVecs.first;
        for (var i = 1; i <= 16; i++) {
          spiralVecs.add(Vec2.lerp(spiralTailStart, spiralStart, i / 16.0));
        }
        final spiralPts = <StrokePoint>[
          for (var i = 0; i < spiralVecs.length; i++)
            StrokePoint(
              x: spiralVecs[i].x,
              y: spiralVecs[i].y,
              pressure: 0.6,
              timestampMicros: i * 4000,
            ),
        ];

        expect(
          HoldToShapeRecognizer.pathToHullPerimeterRatio(spiralVecs),
          greaterThan(HoldToShapeRecognizer.maxClosedPathToHullRatio),
        );
        expect(HoldToShapeRecognizer.recognize(spiralPts), isNull);

        // Cursive multi-spire figure-8 scribble whose start & end coincide.
        final scribbleVecs = <Vec2>[];
        const scribbleSteps = 180;
        for (var i = 0; i <= scribbleSteps; i++) {
          final theta = (i / scribbleSteps) * 6.0 * math.pi;
          scribbleVecs.add(
            Vec2(
              200.0 + 70.0 * math.cos(theta),
              200.0 + 50.0 * math.sin(2.0 * theta),
            ),
          );
        }
        final scribblePts = <StrokePoint>[
          for (var i = 0; i < scribbleVecs.length; i++)
            StrokePoint(
              x: scribbleVecs[i].x,
              y: scribbleVecs[i].y,
              pressure: 0.6,
              timestampMicros: i * 4000,
            ),
        ];

        expect(
          HoldToShapeRecognizer.pathToHullPerimeterRatio(scribbleVecs),
          greaterThan(HoldToShapeRecognizer.maxClosedPathToHullRatio),
        );
        expect(HoldToShapeRecognizer.recognize(scribblePts), isNull);

        // Clean single-loop circle must stay <= 1.25 and still recognize.
        final circleVecs = <Vec2>[];
        const circleSteps = 72;
        for (var i = 0; i <= circleSteps; i++) {
          final theta = (2.0 * math.pi * i) / circleSteps;
          circleVecs.add(
            Vec2(200.0 + 70.0 * math.cos(theta), 200.0 + 70.0 * math.sin(theta)),
          );
        }
        final circlePts = <StrokePoint>[
          for (var i = 0; i < circleVecs.length; i++)
            StrokePoint(
              x: circleVecs[i].x,
              y: circleVecs[i].y,
              pressure: 0.6,
              timestampMicros: i * 4000,
            ),
        ];

        expect(
          HoldToShapeRecognizer.pathToHullPerimeterRatio(circleVecs),
          lessThanOrEqualTo(HoldToShapeRecognizer.maxClosedPathToHullRatio),
        );
        final circle = HoldToShapeRecognizer.recognize(circlePts);
        expect(circle, isNotNull);
        expect(circle!.kind, RecognizedShapeKind.circle);
      },
    );

    test(
      '1c. Tangent-guided polygon closure resolves converging edges cleanly, clamps parallel edges to midpoint, and snaps nearly-closed triangles',
      () {
        // Open triangle with gap around vertex A = (100, 100):
        // Edge 1 leaves (116, 100) toward (260, 100); last edge arrives at (100, 116) from (100, 260).
        const openTriangleCorners = <Vec2>[
          Vec2(116.0, 100.0),
          Vec2(260.0, 100.0),
          Vec2(100.0, 260.0),
          Vec2(100.0, 116.0),
        ];
        final closed = HoldToShapeRecognizer.closePolygonWithTangents(
          openTriangleCorners,
          openTriangleCorners,
          maxGap: 50.0,
          maxExtension: 40.0,
        );
        expect(closed, hasLength(3));
        expect(closed[0].x, closeTo(100.0, 1e-6));
        expect(closed[0].y, closeTo(100.0, 1e-6));
        expect(closed[1], const Vec2(260.0, 100.0));
        expect(closed[2], const Vec2(100.0, 260.0));

        // Parallel edges (det == 0) must fall back safely to the gap midpoint.
        const parallelCorners = <Vec2>[
          Vec2(100.0, 100.0),
          Vec2(260.0, 100.0),
          Vec2(260.0, 120.0),
          Vec2(100.0, 120.0),
        ];
        final parallelClosed = HoldToShapeRecognizer.closePolygonWithTangents(
          parallelCorners,
          parallelCorners,
          maxGap: 40.0,
          maxExtension: 50.0,
        );
        expect(parallelClosed, hasLength(3));
        expect(parallelClosed[0].x, closeTo(100.0, 1e-6));
        expect(parallelClosed[0].y, closeTo(110.0, 1e-6));

        // End-to-end recognition of a nearly-closed hand-drawn triangle with an open corner gap.
        final trianglePts = _samplePolyline(
          const <Vec2>[
            Vec2(114.0, 100.0),
            Vec2(260.0, 100.0),
            Vec2(100.0, 260.0),
            Vec2(100.0, 114.0),
          ],
          step: 6.0,
        );
        final recognizedTri = HoldToShapeRecognizer.recognize(trianglePts);
        expect(recognizedTri, isNotNull);
        expect(recognizedTri!.kind, RecognizedShapeKind.triangle);
        expect(recognizedTri.vertices, hasLength(3));
        final hasClosedCorner = recognizedTri.vertices.any(
          (v) => v.distanceTo(const Vec2(100.0, 100.0)) < 6.0,
        );
        expect(hasClosedCorner, isTrue);
      },
    );
  });

  group('M15 — Parametric STEM Shapes Pack & PolylineDraftController', () {
    test(
      '2a. PageSidecarData JSON round-trip & legacy backwards compatibility for all 4 STEM shapes',
      () {
        const axes4 = ShapePageObject(
          id: 'stem_axes_4q',
          x: 20.0,
          y: 30.0,
          width: 220.0,
          height: 200.0,
          shapeKind: PresetShapeKind.cartesianAxes,
          cartesianAxesMode: CartesianAxesMode.fourQuadrant,
          cartesianTickCount: 5,
        );
        const axes1 = ShapePageObject(
          id: 'stem_axes_1q',
          x: 260.0,
          y: 30.0,
          width: 200.0,
          height: 180.0,
          shapeKind: PresetShapeKind.cartesianAxes,
          cartesianAxesMode: CartesianAxesMode.firstQuadrant,
          cartesianTickCount: 3,
        );
        const vec = ShapePageObject(
          id: 'stem_vec',
          x: 40.0,
          y: 260.0,
          width: 180.0,
          height: 120.0,
          shapeKind: PresetShapeKind.vector,
          vectorStartNorm: Vec2(0.15, 0.75),
          vectorEndNorm: Vec2(0.88, 0.22),
        );
        final brackets = <ShapePageObject>[
          for (final orient in CurlyBracketOrientation.values)
            ShapePageObject(
              id: 'stem_brace_${orient.name}',
              x: 40.0,
              y: 400.0,
              width: 80.0,
              height: 140.0,
              shapeKind: PresetShapeKind.curlyBracket,
              bracketOrientation: orient,
            ),
        ];
        const polyOpen = ShapePageObject(
          id: 'stem_poly_open',
          x: 160.0,
          y: 400.0,
          width: 180.0,
          height: 140.0,
          shapeKind: PresetShapeKind.polyline,
          polylinePoints: <Vec2>[
            Vec2(0.1, 0.9),
            Vec2(0.45, 0.2),
            Vec2(0.9, 0.75),
          ],
          polylineClosed: false,
        );
        const polyClosed = ShapePageObject(
          id: 'stem_poly_closed',
          x: 360.0,
          y: 400.0,
          width: 160.0,
          height: 140.0,
          shapeKind: PresetShapeKind.polyline,
          fillColorArgb: 0xFF3B82F6,
          polylinePoints: <Vec2>[
            Vec2(0.5, 0.05),
            Vec2(0.95, 0.85),
            Vec2(0.05, 0.85),
          ],
          polylineClosed: true,
        );

        final sidecar = PageSidecarData(
          objects: <PageObject>[
            axes4,
            axes1,
            vec,
            ...brackets,
            polyOpen,
            polyClosed,
          ],
        );
        final decoded = PageSidecarData.decodeJson(sidecar.encodeJson());
        expect(decoded.objects, hasLength(9));

        final rtAxes4 = decoded.objects[0] as ShapePageObject;
        expect(rtAxes4.shapeKind, PresetShapeKind.cartesianAxes);
        expect(rtAxes4.cartesianAxesMode, CartesianAxesMode.fourQuadrant);
        expect(rtAxes4.cartesianTickCount, 5);

        final rtAxes1 = decoded.objects[1] as ShapePageObject;
        expect(rtAxes1.cartesianAxesMode, CartesianAxesMode.firstQuadrant);
        expect(rtAxes1.cartesianTickCount, 3);

        final rtVec = decoded.objects[2] as ShapePageObject;
        expect(rtVec.shapeKind, PresetShapeKind.vector);
        expect(rtVec.vectorStartNorm.x, closeTo(0.15, 1e-6));
        expect(rtVec.vectorStartNorm.y, closeTo(0.75, 1e-6));
        expect(rtVec.vectorEndNorm.x, closeTo(0.88, 1e-6));
        expect(rtVec.vectorEndNorm.y, closeTo(0.22, 1e-6));

        for (var i = 0; i < CurlyBracketOrientation.values.length; i++) {
          final rtBrace = decoded.objects[3 + i] as ShapePageObject;
          expect(rtBrace.shapeKind, PresetShapeKind.curlyBracket);
          expect(rtBrace.bracketOrientation, CurlyBracketOrientation.values[i]);
        }

        final rtPolyOpen = decoded.objects[7] as ShapePageObject;
        expect(rtPolyOpen.shapeKind, PresetShapeKind.polyline);
        expect(rtPolyOpen.polylineClosed, isFalse);
        expect(rtPolyOpen.polylinePoints, hasLength(3));
        expect(rtPolyOpen.polylinePoints[1].x, closeTo(0.45, 1e-6));

        final rtPolyClosed = decoded.objects[8] as ShapePageObject;
        expect(rtPolyClosed.shapeKind, PresetShapeKind.polyline);
        expect(rtPolyClosed.polylineClosed, isTrue);
        expect(rtPolyClosed.polylinePoints, hasLength(3));
        expect(rtPolyClosed.fillColorArgb, 0xFF3B82F6);

        // Legacy JSON without any M15 STEM fields decodes cleanly with safe defaults.
        const legacyJson = '''
{
  "version": 1,
  "objects": [
    {
      "type": "shape",
      "id": "legacy_axes",
      "x": 10.0,
      "y": 20.0,
      "width": 160.0,
      "height": 140.0,
      "shapeKind": "cartesianAxes",
      "strokeColorArgb": 4280640235,
      "strokeWidth": 2.0
    }
  ]
}
''';
        final legacyDecoded = PageSidecarData.decodeJson(legacyJson);
        expect(legacyDecoded.objects, hasLength(1));
        final legacyShape = legacyDecoded.objects.single as ShapePageObject;
        expect(legacyShape.shapeKind, PresetShapeKind.cartesianAxes);
        expect(legacyShape.cartesianAxesMode, CartesianAxesMode.fourQuadrant);
        expect(legacyShape.cartesianTickCount, 4);
        expect(legacyShape.bracketOrientation, CurlyBracketOrientation.left);
        expect(legacyShape.polylinePoints, isEmpty);
        expect(legacyShape.polylineClosed, isFalse);
      },
    );

    test(
      '2b. ShapeGeometry.buildForShape & StemShapesGeometry builders generate valid geometry and normalized coordinates',
      () {
        const axes4 = ShapePageObject(
          id: 'g_axes4',
          x: 0.0,
          y: 0.0,
          width: 240.0,
          height: 240.0,
          shapeKind: PresetShapeKind.cartesianAxes,
          cartesianAxesMode: CartesianAxesMode.fourQuadrant,
          cartesianTickCount: 4,
        );
        final axes4Spec = ShapeGeometry.buildForShape(
          axes4,
          left: 0.0,
          top: 0.0,
          right: 240.0,
          bottom: 240.0,
        );
        // 2 axes + 2 arrowheads + tick marks on +/-X and +/-Y.
        expect(axes4Spec.visibleStrokes.length, greaterThan(4));
        expect(axes4Spec.fillPolygons, isEmpty);

        final axes1Spec = ShapeGeometry.buildForShape(
          axes4.copyWith(cartesianAxesMode: CartesianAxesMode.firstQuadrant),
          left: 0.0,
          top: 0.0,
          right: 240.0,
          bottom: 240.0,
        );
        expect(axes1Spec.visibleStrokes.length, greaterThan(4));
        expect(
          axes4Spec.visibleStrokes.length,
          greaterThan(axes1Spec.visibleStrokes.length),
        );

        const vec = ShapePageObject(
          id: 'g_vec',
          x: 0.0,
          y: 0.0,
          width: 180.0,
          height: 120.0,
          shapeKind: PresetShapeKind.vector,
          vectorStartNorm: Vec2(0.1, 0.8),
          vectorEndNorm: Vec2(0.9, 0.2),
        );
        final vecSpec = ShapeGeometry.buildForShape(
          vec,
          left: 0.0,
          top: 0.0,
          right: 180.0,
          bottom: 120.0,
        );
        expect(vecSpec.visibleStrokes, hasLength(2));

        for (final orient in CurlyBracketOrientation.values) {
          final brace = ShapePageObject(
            id: 'g_brace_${orient.name}',
            x: 0.0,
            y: 0.0,
            width: 80.0,
            height: 160.0,
            shapeKind: PresetShapeKind.curlyBracket,
            bracketOrientation: orient,
          );
          final braceSpec = ShapeGeometry.buildForShape(
            brace,
            left: 0.0,
            top: 0.0,
            right: 80.0,
            bottom: 160.0,
          );
          expect(braceSpec.visibleStrokes, hasLength(1));
          expect(braceSpec.visibleStrokes.single.points.length, greaterThan(20));
        }

        const openPoly = ShapePageObject(
          id: 'g_poly_open',
          x: 0.0,
          y: 0.0,
          width: 200.0,
          height: 160.0,
          shapeKind: PresetShapeKind.polyline,
          polylinePoints: <Vec2>[
            Vec2(0.1, 0.9),
            Vec2(0.5, 0.1),
            Vec2(0.9, 0.9),
          ],
          polylineClosed: false,
        );
        final openPolySpec = ShapeGeometry.buildForShape(
          openPoly,
          left: 0.0,
          top: 0.0,
          right: 200.0,
          bottom: 160.0,
        );
        expect(openPolySpec.visibleStrokes, hasLength(1));
        expect(openPolySpec.visibleStrokes.single.closed, isFalse);
        expect(openPolySpec.fillPolygons, isEmpty);

        final closedPolySpec = ShapeGeometry.buildForShape(
          openPoly.copyWith(polylineClosed: true),
          left: 0.0,
          top: 0.0,
          right: 200.0,
          bottom: 160.0,
        );
        expect(closedPolySpec.visibleStrokes, hasLength(1));
        expect(closedPolySpec.visibleStrokes.single.closed, isTrue);
        expect(closedPolySpec.fillPolygons, hasLength(1));

        // StemShapesGeometry.createPolylineFromWorldPoints accuracy check.
        const worldPts = <Vec2>[
          Vec2(60.0, 180.0),
          Vec2(140.0, 90.0),
          Vec2(240.0, 160.0),
          Vec2(300.0, 80.0),
        ];
        final createdPoly = StemShapesGeometry.createPolylineFromWorldPoints(
          id: 'world_poly',
          worldPoints: worldPts,
          strokeColorArgb: 0xFF1A1D24,
          strokeWidth: 2.5,
          closed: true,
        );
        expect(createdPoly.shapeKind, PresetShapeKind.polyline);
        expect(createdPoly.polylineClosed, isTrue);
        expect(createdPoly.polylinePoints, hasLength(worldPts.length));
        for (var i = 0; i < worldPts.length; i++) {
          final norm = createdPoly.polylinePoints[i];
          expect(
            createdPoly.x + norm.x * createdPoly.width,
            closeTo(worldPts[i].x, 1e-6),
          );
          expect(
            createdPoly.y + norm.y * createdPoly.height,
            closeTo(worldPts[i].y, 1e-6),
          );
        }

        // StemShapesGeometry.createVectorFromEndpoints accuracy check.
        const vStart = Vec2(50.0, 190.0);
        const vEnd = Vec2(210.0, 65.0);
        final createdVec = StemShapesGeometry.createVectorFromEndpoints(
          id: 'world_vec',
          start: vStart,
          end: vEnd,
          strokeColorArgb: 0xFF2563EB,
          strokeWidth: 2.5,
        );
        expect(createdVec.shapeKind, PresetShapeKind.vector);
        expect(
          createdVec.x + createdVec.vectorStartNorm.x * createdVec.width,
          closeTo(vStart.x, 1e-6),
        );
        expect(
          createdVec.y + createdVec.vectorStartNorm.y * createdVec.height,
          closeTo(vStart.y, 1e-6),
        );
        expect(
          createdVec.x + createdVec.vectorEndNorm.x * createdVec.width,
          closeTo(vEnd.x, 1e-6),
        );
        expect(
          createdVec.y + createdVec.vectorEndNorm.y * createdVec.height,
          closeTo(vEnd.y, 1e-6),
        );
      },
    );

    test(
      '2c. AdvancedLassoEngine.transformPageObject preserves STEM fields on move, scale, and rotate',
      () {
        const stemShapes = <ShapePageObject>[
          ShapePageObject(
            id: 't_axes',
            x: 50.0,
            y: 60.0,
            width: 160.0,
            height: 160.0,
            shapeKind: PresetShapeKind.cartesianAxes,
            cartesianAxesMode: CartesianAxesMode.firstQuadrant,
            cartesianTickCount: 6,
          ),
          ShapePageObject(
            id: 't_vec',
            x: 80.0,
            y: 90.0,
            width: 140.0,
            height: 100.0,
            shapeKind: PresetShapeKind.vector,
            vectorStartNorm: Vec2(0.12, 0.88),
            vectorEndNorm: Vec2(0.91, 0.14),
          ),
          ShapePageObject(
            id: 't_brace',
            x: 100.0,
            y: 120.0,
            width: 60.0,
            height: 140.0,
            shapeKind: PresetShapeKind.curlyBracket,
            bracketOrientation: CurlyBracketOrientation.bottom,
          ),
          ShapePageObject(
            id: 't_poly',
            x: 120.0,
            y: 140.0,
            width: 180.0,
            height: 120.0,
            shapeKind: PresetShapeKind.polyline,
            polylinePoints: <Vec2>[
              Vec2(0.05, 0.9),
              Vec2(0.5, 0.1),
              Vec2(0.95, 0.85),
            ],
            polylineClosed: true,
          ),
        ];

        final transform = Transform2D.translation(40.0, 25.0)
            .compose(Transform2D.scaleAround(1.5, 1.5, const Vec2(150.0, 150.0)))
            .compose(
              Transform2D.rotationAround(
                math.pi / 6.0,
                const Vec2(150.0, 150.0),
              ),
            );

        for (final original in stemShapes) {
          final transformed = AdvancedLassoEngine.transformPageObject(
            original,
            transform,
          ) as ShapePageObject;
          expect(transformed.shapeKind, original.shapeKind);
          expect(transformed.cartesianAxesMode, original.cartesianAxesMode);
          expect(transformed.cartesianTickCount, original.cartesianTickCount);
          expect(transformed.vectorStartNorm, original.vectorStartNorm);
          expect(transformed.vectorEndNorm, original.vectorEndNorm);
          expect(transformed.bracketOrientation, original.bracketOrientation);
          expect(transformed.polylinePoints, original.polylinePoints);
          expect(transformed.polylineClosed, original.polylineClosed);
          expect(transformed.width, closeTo(original.width * 1.5, 1e-4));
          expect(transformed.height, closeTo(original.height * 1.5, 1e-4));
          expect(transformed.rotationRadians, closeTo(math.pi / 6.0, 1e-4));
        }
      },
    );

    test(
      '2d. EditorPageSession atomic Undo/Redo supports all 4 STEM shapes',
      () {
        final page = EditorPageSession(id: 'm15_stem_undo');
        addTearDown(page.dispose);

        const shapes = <ShapePageObject>[
          ShapePageObject(
            id: 'u_axes',
            x: 20.0,
            y: 20.0,
            width: 180.0,
            height: 180.0,
            shapeKind: PresetShapeKind.cartesianAxes,
            cartesianAxesMode: CartesianAxesMode.firstQuadrant,
          ),
          ShapePageObject(
            id: 'u_vec',
            x: 220.0,
            y: 20.0,
            width: 150.0,
            height: 100.0,
            shapeKind: PresetShapeKind.vector,
            vectorStartNorm: Vec2(0.1, 0.9),
            vectorEndNorm: Vec2(0.9, 0.1),
          ),
          ShapePageObject(
            id: 'u_brace',
            x: 20.0,
            y: 220.0,
            width: 60.0,
            height: 140.0,
            shapeKind: PresetShapeKind.curlyBracket,
            bracketOrientation: CurlyBracketOrientation.right,
          ),
          ShapePageObject(
            id: 'u_poly',
            x: 120.0,
            y: 220.0,
            width: 180.0,
            height: 140.0,
            shapeKind: PresetShapeKind.polyline,
            polylinePoints: <Vec2>[
              Vec2(0.1, 0.8),
              Vec2(0.5, 0.2),
              Vec2(0.9, 0.8),
            ],
            polylineClosed: true,
          ),
        ];

        for (final shape in shapes) {
          page.addObjectUndoable(shape);
        }
        expect(page.objects, hasLength(4));

        for (var expectedRemaining = 3;
            expectedRemaining >= 0;
            expectedRemaining--) {
          page.canvasController.undo();
          expect(page.objects, hasLength(expectedRemaining));
        }

        for (var expectedCount = 1; expectedCount <= 4; expectedCount++) {
          page.canvasController.redo();
          expect(page.objects, hasLength(expectedCount));
        }

        expect(
          (page.objectById('u_axes')! as ShapePageObject).cartesianAxesMode,
          CartesianAxesMode.firstQuadrant,
        );
        expect(
          (page.objectById('u_brace')! as ShapePageObject).bracketOrientation,
          CurlyBracketOrientation.right,
        );
        expect(
          (page.objectById('u_poly')! as ShapePageObject).polylineClosed,
          isTrue,
        );
      },
    );

    test(
      '2e. PolylineDraftController drafts vertices, undoes last vertex, commits atomically to EditorPageSession, and cancels cleanly',
      () {
        final page = EditorPageSession(id: 'm15_polyline_draft');
        addTearDown(page.dispose);
        page.canvasController.pageObjects.onShapeCreated =
            page.addObjectUndoable;

        final draft = page.canvasController.polylineDraft;
        const toolState = EditorToolState(
          activeMode: EditorActiveMode.shape,
          selectedShapeKind: PresetShapeKind.polyline,
          shapeColorArgb: 0xFFDC2626,
          shapeStrokeWidth: 3.0,
          polylineClosed: false,
        );

        expect(draft.isActive, isFalse);
        expect(draft.addVertex(const Vec2(40.0, 120.0), toolState, nowMs: 1000), isFalse);
        expect(draft.addVertex(const Vec2(120.0, 60.0), toolState, nowMs: 2000), isFalse);
        expect(draft.addVertex(const Vec2(200.0, 140.0), toolState, nowMs: 3000), isFalse);
        expect(draft.addVertex(const Vec2(280.0, 80.0), toolState, nowMs: 4000), isFalse);

        expect(draft.isActive, isTrue);
        expect(draft.activeListenable.value, isTrue);
        expect(draft.vertices, hasLength(4));
        expect(draft.vertexCountListenable.value, 4);

        draft.undoLastVertex();
        expect(draft.vertices, hasLength(3));
        expect(draft.vertexCountListenable.value, 3);

        final committed = draft.confirm();
        expect(committed, isNotNull);
        expect(committed!.shapeKind, PresetShapeKind.polyline);
        expect(committed.polylinePoints, hasLength(3));
        expect(committed.polylineClosed, isFalse);
        expect(draft.isActive, isFalse);
        expect(draft.vertices, isEmpty);
        expect(page.objects, hasLength(1));

        // Atomic undo removes the committed polyline in a single step.
        page.canvasController.undo();
        expect(page.objects, isEmpty);
        page.canvasController.redo();
        expect(page.objects, hasLength(1));

        // Cancel clears an in-progress draft without committing.
        draft.addVertex(const Vec2(50.0, 200.0), toolState, nowMs: 5000);
        draft.addVertex(const Vec2(150.0, 250.0), toolState, nowMs: 6000);
        expect(draft.isActive, isTrue);
        draft.cancel();
        expect(draft.isActive, isFalse);
        expect(draft.vertices, isEmpty);
        expect(page.objects, hasLength(1));
      },
    );
  });

  group('M15 — Page Range Parser (PdfPageRangeParser)', () {
    test(
      '3a. Resolves all, current, bookmarked, and custom ranges with deduplication and whitespace tolerance',
      () {
        expect(
          PdfPageRangeParser.resolvePageIndices(
            options: const PdfExportOptions(pageRangeMode: PdfPageRangeMode.all),
            pageCount: 5,
          ),
          <int>[0, 1, 2, 3, 4],
        );

        expect(
          PdfPageRangeParser.resolvePageIndices(
            options: const PdfExportOptions(
              pageRangeMode: PdfPageRangeMode.current,
            ),
            pageCount: 5,
            currentPageIndex: 2,
          ),
          <int>[2],
        );

        expect(
          PdfPageRangeParser.resolvePageIndices(
            options: const PdfExportOptions(
              pageRangeMode: PdfPageRangeMode.bookmarked,
            ),
            pageCount: 5,
            bookmarkedPageIndices: const <int>{4, 1, 99},
          ),
          <int>[1, 4],
        );

        final parsed = PdfPageRangeParser.parseCustom('1-3, 5, 2', pageCount: 6);
        expect(parsed.isValid, isTrue);
        expect(parsed.errorMessage, isNull);
        expect(parsed.pageIndices, <int>[0, 1, 2, 4]);

        final spaced = PdfPageRangeParser.parseCustom(' 2 - 4 , 1 ', pageCount: 5);
        expect(spaced.isValid, isTrue);
        expect(spaced.pageIndices, <int>[0, 1, 2, 3]);

        expect(
          PdfPageRangeParser.resolvePageIndices(
            options: const PdfExportOptions(
              pageRangeMode: PdfPageRangeMode.custom,
              customPageRange: '1-3, 5, 2',
            ),
            pageCount: 6,
          ),
          <int>[0, 1, 2, 4],
        );
      },
    );

    test(
      '3b. Rejects invalid custom page range inputs with non-null errorMessage',
      () {
        const invalidInputs = <String>[
          '',
          '   ',
          '0',
          '10',
          '5-2',
          'abc',
          '1--3',
          '1,',
        ];

        for (final input in invalidInputs) {
          final result = PdfPageRangeParser.parseCustom(input, pageCount: 5);
          expect(
            result.isValid,
            isFalse,
            reason: 'Expected "$input" to be invalid for pageCount=5',
          );
          expect(result.errorMessage, isNotNull);
          expect(result.pageIndices, isEmpty);
        }
      },
    );
  });

  group('M15 — Flexible PDF Export (STEM Shapes, Study Tape, Tiling & Rasterize)',
      () {
    test(
      '4a. Vector PDF export containing all 4 STEM shapes produces valid %PDF- bytes',
      () async {
        const blankPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
        );

        const stemPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
          objects: <PageObject>[
            ShapePageObject(
              id: 'pdf_axes',
              x: 40.0,
              y: 40.0,
              width: 240.0,
              height: 220.0,
              shapeKind: PresetShapeKind.cartesianAxes,
              cartesianAxesMode: CartesianAxesMode.fourQuadrant,
              cartesianTickCount: 4,
            ),
            ShapePageObject(
              id: 'pdf_vector',
              x: 320.0,
              y: 60.0,
              width: 200.0,
              height: 160.0,
              shapeKind: PresetShapeKind.vector,
              vectorStartNorm: Vec2(0.1, 0.85),
              vectorEndNorm: Vec2(0.9, 0.15),
            ),
            ShapePageObject(
              id: 'pdf_brace',
              x: 60.0,
              y: 300.0,
              width: 180.0,
              height: 70.0,
              shapeKind: PresetShapeKind.curlyBracket,
              bracketOrientation: CurlyBracketOrientation.top,
            ),
            ShapePageObject(
              id: 'pdf_poly',
              x: 300.0,
              y: 300.0,
              width: 200.0,
              height: 160.0,
              shapeKind: PresetShapeKind.polyline,
              fillColorArgb: 0xFF3B82F6,
              polylinePoints: <Vec2>[
                Vec2(0.1, 0.9),
                Vec2(0.5, 0.1),
                Vec2(0.9, 0.85),
              ],
              polylineClosed: true,
            ),
          ],
        );

        const exporter = PdfExportService();
        final blankBytes = await exporter.buildPdfBytes(
          title: 'Blank',
          pages: const <ExportablePageData>[blankPage],
        );
        final stemBytes = await exporter.buildPdfBytes(
          title: 'STEM Pack',
          pages: const <ExportablePageData>[stemPage],
        );

        expect(stemBytes, isNotEmpty);
        expect(String.fromCharCodes(stemBytes.take(5)), '%PDF-');
        expect(stemBytes.length, greaterThan(blankBytes.length));
      },
    );

    test(
      '4b. Study Tape export modes produce valid PDFs with distinct output between exclude and forceHidden',
      () async {
        const tapePage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
          objects: <PageObject>[
            TapePageObject(
              id: 'export_tape_hidden',
              x: 60.0,
              y: 100.0,
              width: 220.0,
              height: 44.0,
              colorArgb: 0xFFF59E0B,
              isRevealed: false,
              label: 'Answer A',
            ),
            TapePageObject(
              id: 'export_tape_revealed',
              x: 60.0,
              y: 180.0,
              width: 220.0,
              height: 44.0,
              colorArgb: 0xFF10B981,
              isRevealed: true,
              label: 'Answer B',
            ),
          ],
        );

        const exporter = PdfExportService();
        final byMode = <PdfStudyTapeMode, Uint8List>{};
        for (final mode in PdfStudyTapeMode.values) {
          final bytes = await exporter.buildPdfBytes(
            title: 'Tape ${mode.name}',
            pages: const <ExportablePageData>[tapePage],
            options: PdfExportOptions(studyTapeMode: mode),
          );
          expect(bytes, isNotEmpty);
          expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
          byMode[mode] = bytes;
        }

        expect(
          listEquals(
            byMode[PdfStudyTapeMode.exclude],
            byMode[PdfStudyTapeMode.forceHidden],
          ),
          isFalse,
        );
        expect(
          byMode[PdfStudyTapeMode.forceHidden]!.length,
          greaterThan(byMode[PdfStudyTapeMode.exclude]!.length),
        );
      },
    );

    test(
      '4c. Content-aware whiteboard multi-page A4 tiling skips empty middle tiles and produces multi-page PDF',
      () async {
        final cluster1 = _makeStroke(
          'wb_cluster_1',
          const <Vec2>[Vec2(50.0, 50.0), Vec2(130.0, 130.0)],
        );
        final cluster2 = _makeStroke(
          'wb_cluster_2',
          const <Vec2>[Vec2(1600.0, 1800.0), Vec2(1680.0, 1880.0)],
        );

        final wbPage = ExportablePageData(
          widthPt: 2000.0,
          heightPt: 2000.0,
          style: const PageStyle(template: PaperTemplate.grid),
          strokes: <Stroke>[cluster1, cluster2],
          isWhiteboard: true,
        );

        final tiles = PdfExportService.tileWhiteboardPageForExport(wbPage);
        // Bounding span is ~1702 x 1902 pt -> 3x3 = 9 A4 grid tiles, but only
        // the 2 occupied corners should be emitted (7 empty tiles skipped).
        expect(tiles.length, greaterThan(1));
        expect(tiles.length, 2);

        const exporter = PdfExportService();
        final pdfBytes = await exporter.buildPdfBytes(
          title: 'Tiled Whiteboard',
          pages: <ExportablePageData>[wbPage],
          options: const PdfExportOptions(whiteboardMultiPageTiling: true),
        );
        expect(pdfBytes, isNotEmpty);
        expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');

        final pdfLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
        final pageCountInPdf =
            RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(pdfLatin1).length;
        expect(pageCountInPdf, greaterThan(1));
        expect(pageCountInPdf, tiles.length);
      },
    );

    testWidgets(
      '4d. Rasterized PDF export (rasterizePages: true) produces valid %PDF- bytes',
      (tester) async {
        final page = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: const PageStyle(template: PaperTemplate.lined),
          strokes: <Stroke>[
            _makeStroke(
              'raster_stroke',
              const <Vec2>[Vec2(60.0, 120.0), Vec2(320.0, 260.0)],
            ),
          ],
          objects: const <PageObject>[
            ShapePageObject(
              id: 'raster_vec',
              x: 80.0,
              y: 320.0,
              width: 180.0,
              height: 110.0,
              shapeKind: PresetShapeKind.vector,
            ),
          ],
        );

        final bytes = await tester.runAsync(
          () => const PdfExportService().buildPdfBytes(
            title: 'Rasterized Export',
            pages: <ExportablePageData>[page],
            options: const PdfExportOptions(
              rasterizePages: true,
              rasterDpi: 96.0,
            ),
          ),
        );

        expect(bytes, isNotNull);
        expect(bytes!, isNotEmpty);
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      },
    );

    test(
      '4e. Background-isolate multi-page PDF export (strokes, shapes, text, sticky, LaTeX, study tape) produces valid %PDF- bytes and atomic exportToFile output',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_m15_isolate_pdf_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final page1 = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: const PageStyle(
            template: PaperTemplate.engineeringGrid,
            background: PageBackground.cream,
          ),
          strokes: <Stroke>[
            _makeStroke(
              'iso_pen_1',
              const <Vec2>[
                Vec2(48.0, 96.0),
                Vec2(180.0, 140.0),
                Vec2(320.0, 110.0),
              ],
            ),
            Stroke(
              id: 'iso_hl_1',
              style: const StrokeStyle(
                toolType: InkToolType.highlighter,
                colorArgb: 0xFFFFE066,
                baseWidth: 16.0,
                opacity: 0.38,
              ),
              points: _samplePolyline(
                const <Vec2>[Vec2(48.0, 120.0), Vec2(280.0, 120.0)],
                step: 8.0,
              ),
            ),
          ],
          objects: const <PageObject>[
            ShapePageObject(
              id: 'iso_axes',
              x: 50.0,
              y: 220.0,
              width: 240.0,
              height: 200.0,
              shapeKind: PresetShapeKind.cartesianAxes,
              cartesianAxesMode: CartesianAxesMode.fourQuadrant,
              cartesianTickCount: 5,
            ),
            TextPageObject(
              id: 'iso_text',
              x: 320.0,
              y: 220.0,
              width: 220.0,
              height: 90.0,
              text: 'Isolate PDF Export Verification',
              fontSize: 16.0,
              isBold: true,
              align: TextObjectAlign.center,
            ),
            StickyNotePageObject(
              id: 'iso_sticky',
              x: 320.0,
              y: 340.0,
              width: 200.0,
              height: 110.0,
              text: 'Check boundary conditions',
              noteColor: StickyNoteColor.blue,
            ),
          ],
        );

        final page2 = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: const PageStyle(
            template: PaperTemplate.cornell,
            background: PageBackground.dark,
          ),
          rotationQuarterTurns: 1,
          strokes: <Stroke>[
            Stroke(
              id: 'iso_dashed_2',
              style: const StrokeStyle(
                toolType: InkToolType.fountainPen,
                colorArgb: 0xFF1A1D24,
                baseWidth: 2.5,
                colorFollowsTheme: true,
                lineType: StrokeLineType.dashed,
              ),
              points: _samplePolyline(
                const <Vec2>[Vec2(70.0, 180.0), Vec2(420.0, 210.0)],
                step: 6.0,
              ),
            ),
          ],
          objects: const <PageObject>[
            EquationPageObject(
              id: 'iso_eq',
              x: 60.0,
              y: 280.0,
              width: 340.0,
              height: 90.0,
              latex: r'\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}',
              fontSizePt: 20.0,
            ),
            ShapePageObject(
              id: 'iso_cuboid',
              x: 80.0,
              y: 420.0,
              width: 180.0,
              height: 150.0,
              rotationRadians: 0.25,
              shapeKind: PresetShapeKind.cuboid,
              fillColorArgb: 0xFF3B82F6,
            ),
            TapePageObject(
              id: 'iso_tape',
              x: 300.0,
              y: 440.0,
              width: 200.0,
              height: 44.0,
              colorArgb: 0xFFF59E0B,
              isRevealed: false,
              label: 'Gaussian Integral',
            ),
          ],
        );

        final page3 = ExportablePageData(
          widthPt: 842.0,
          heightPt: 595.0,
          style: const PageStyle(template: PaperTemplate.isometric),
          strokes: <Stroke>[
            _makeStroke(
              'iso_pen_3',
              const <Vec2>[Vec2(100.0, 100.0), Vec2(500.0, 350.0)],
            ),
          ],
        );

        const exporter = PdfExportService();
        final pages = <ExportablePageData>[page1, page2, page3];

        // Verify concurrent background-isolate exports complete cleanly.
        final results = await Future.wait<Uint8List>(<Future<Uint8List>>[
          exporter.buildPdfBytes(
            title: 'Multi-Page STEM Notebook',
            pages: pages,
          ),
          exporter.buildPdfBytes(
            title: 'No-Template Export',
            pages: pages,
            options: const PdfExportOptions(
              includeTemplate: false,
              includeBackgroundColor: false,
              studyTapeMode: PdfStudyTapeMode.forceRevealed,
            ),
          ),
        ]);

        for (final pdfBytes in results) {
          expect(pdfBytes, isNotEmpty);
          expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
          final pdfLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
          final pageCountInPdf =
              RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(pdfLatin1).length;
          expect(pageCountInPdf, 3);
        }

        // Verify exportToFile writes valid PDF atomically with no leftover .tmp.
        final destinationPath = p.join(tempDir.path, 'stem_multipage.pdf');
        final writtenFile = await exporter.exportToFile(
          title: 'Multi-Page STEM Notebook',
          pages: pages,
          destinationPath: destinationPath,
        );
        expect(await writtenFile.exists(), isTrue);
        expect(await File('$destinationPath.tmp').exists(), isFalse);

        final diskBytes = await writtenFile.readAsBytes();
        expect(diskBytes, isNotEmpty);
        expect(String.fromCharCodes(diskBytes.take(5)), '%PDF-');
        final diskLatin1 = latin1.decode(diskBytes, allowInvalid: true);
        final diskPageCount =
            RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(diskLatin1).length;
        expect(diskPageCount, 3);
      },
    );

    test(
      '4f. Vector PDF export renders all Sprint 4A STEM equations (matrices, cases, accents, binom, mathbb, stacked limits) with embedded STIX Two Math TTF and in Type-1 fallback mode',
      () async {
        final mathFontFile = File(PdfExportService.bundledMathFontAsset);
        expect(
          mathFontFile.existsSync(),
          isTrue,
          reason: 'Bundled math font asset must exist at '
              '${PdfExportService.bundledMathFontAsset}',
        );
        final mathFontBytes = await mathFontFile.readAsBytes();
        expect(mathFontBytes.length, greaterThan(10000));

        const stemEquations = <EquationPageObject>[
          EquationPageObject(
            id: 'eq_matrix_plain',
            x: 36.0,
            y: 36.0,
            width: 150.0,
            height: 70.0,
            latex: r'\begin{matrix} a & b \\ c & d \end{matrix}',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_pmatrix',
            x: 200.0,
            y: 36.0,
            width: 170.0,
            height: 70.0,
            latex: r'A = \begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_bmatrix',
            x: 384.0,
            y: 36.0,
            width: 175.0,
            height: 70.0,
            latex: r'B = \begin{bmatrix} \alpha & 0 \\ 0 & \beta \end{bmatrix}',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_vmatrix',
            x: 36.0,
            y: 120.0,
            width: 210.0,
            height: 70.0,
            latex: r'\det A = \begin{vmatrix} a & b \\ c & d \end{vmatrix}',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_cases',
            x: 260.0,
            y: 120.0,
            width: 300.0,
            height: 80.0,
            latex: r'f(x) = \begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_accents',
            x: 36.0,
            y: 220.0,
            width: 520.0,
            height: 64.0,
            latex:
                r'\vec{F} + \hat{u} + \overline{AB} + \bar{x} + \dot{q} + \ddot{q} + \tilde{\psi}',
            fontSizePt: 20.0,
          ),
          EquationPageObject(
            id: 'eq_binom',
            x: 36.0,
            y: 300.0,
            width: 240.0,
            height: 74.0,
            latex: r'(a + b)^n = \sum_{k=0}^{n} \binom{n}{k} a^{n-k} b^k',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_mathbb',
            x: 290.0,
            y: 300.0,
            width: 270.0,
            height: 64.0,
            latex:
                r'\mathbb{N} \subset \mathbb{Z} \subset \mathbb{Q} \subset \mathbb{R} \subset \mathbb{C}',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_sum_prod',
            x: 36.0,
            y: 390.0,
            width: 520.0,
            height: 92.0,
            latex:
                r'\sum_{i=1}^{n} i^2 = \frac{n(n+1)(2n+1)}{6}, \quad \prod_{k=1}^{m} k = m!',
            fontSizePt: 18.0,
          ),
          EquationPageObject(
            id: 'eq_int_lim',
            x: 36.0,
            y: 500.0,
            width: 520.0,
            height: 92.0,
            latex:
                r'\int_{0}^{\infty} e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}, \quad \lim_{x \to 0} \frac{\sin x}{x} = 1',
            fontSizePt: 18.0,
          ),
        ];

        const blankPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
        );

        const stemEquationsPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
          objects: stemEquations,
        );

        const exporter = PdfExportService();
        final blankBytes = await exporter.buildPdfBytes(
          title: 'Blank Reference',
          pages: const <ExportablePageData>[blankPage],
        );

        // 1. Export with real bundled STIX Two Math TrueType font bytes across
        //    two pages to exercise TrueType embedding & per-document font reuse
        //    inside Isolate.run.
        final ttfBytes = await exporter.buildPdfBytes(
          title: 'Sprint 4A STEM Equations (STIX Two Math)',
          pages: const <ExportablePageData>[
            stemEquationsPage,
            stemEquationsPage,
          ],
          mathFontBytesOverride: mathFontBytes,
        );
        expect(ttfBytes, isNotEmpty);
        expect(String.fromCharCodes(ttfBytes.take(5)), '%PDF-');
        final ttfLatin1 = latin1.decode(ttfBytes, allowInvalid: true);
        expect(ttfLatin1.trimRight().endsWith('%%EOF'), isTrue);
        expect(ttfBytes.length, greaterThan(blankBytes.length + 5000));
        expect(
          ttfLatin1.contains('/FontFile2') || ttfLatin1.contains('/CIDFontType2'),
          isTrue,
          reason: 'Expected embedded TrueType math font streams in PDF output',
        );
        final ttfPageCount =
            RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(ttfLatin1).length;
        expect(ttfPageCount, 2);

        // 2. Export in pure Type-1 + vector-glyph fallback mode (no bundled
        //    font bytes, passing empty override -> null inside isolate).
        final fallbackBytes = await exporter.buildPdfBytes(
          title: 'Sprint 4A STEM Equations (Fallback)',
          pages: const <ExportablePageData>[stemEquationsPage],
          mathFontBytesOverride: Uint8List(0),
        );
        expect(fallbackBytes, isNotEmpty);
        expect(String.fromCharCodes(fallbackBytes.take(5)), '%PDF-');
        final fallbackLatin1 = latin1.decode(fallbackBytes, allowInvalid: true);
        expect(fallbackLatin1.trimRight().endsWith('%%EOF'), isTrue);
        expect(fallbackBytes.length, greaterThan(blankBytes.length));
        expect(
          fallbackLatin1.contains('/FontFile2'),
          isFalse,
          reason: 'Fallback export must not embed a TrueType font stream',
        );
        expect(ttfBytes.length, greaterThan(fallbackBytes.length));

        // 3. Corrupted font bytes must fall back gracefully to Type-1/vector
        //    paths without throwing inside Isolate.run.
        final corruptFallbackBytes = await exporter.buildPdfBytes(
          title: 'Sprint 4A STEM Equations (Corrupt Font Fallback)',
          pages: const <ExportablePageData>[stemEquationsPage],
          mathFontBytesOverride: Uint8List.fromList(const <int>[1, 2, 3, 4]),
        );
        expect(corruptFallbackBytes, isNotEmpty);
        expect(String.fromCharCodes(corruptFallbackBytes.take(5)), '%PDF-');
        final corruptLatin1 =
            latin1.decode(corruptFallbackBytes, allowInvalid: true);
        expect(corruptLatin1.trimRight().endsWith('%%EOF'), isTrue);
        expect(corruptFallbackBytes.length, greaterThan(blankBytes.length));
      },
    );

    test(
      '4g. M20.4 Vector PDF export renders InternalLinkPageObject pills (same-notebook, cross-notebook empty label, Unicode, tiny, rotated) and includes them in whiteboard bounds & tiling',
      () async {
        // Verify fallback label & subtitle helpers.
        const namedSameNotebookLink = InternalLinkPageObject(
          id: 'link_same_named',
          x: 48.0,
          y: 64.0,
          width: 190.0,
          height: 38.0,
          targetPageId: 'page_4',
          targetPageIndex: 3,
          label: 'Theorem α → β 🚀',
          colorArgb: 0xFF2563EB,
        );
        const unnamedCrossNotebookLink = InternalLinkPageObject(
          id: 'link_cross_empty',
          x: 280.0,
          y: 120.0,
          width: 210.0,
          height: 46.0,
          rotationRadians: 0.35,
          targetNotebookId: 'nb_calc_2',
          targetPageId: 'page_12',
          targetPageIndex: 11,
          label: '   ',
          colorArgb: 0xFF7C3AED,
          targetNotebookTitle: 'Calculus II',
        );
        const namedCrossNotebookLink = InternalLinkPageObject(
          id: 'link_cross_named',
          x: 48.0,
          y: 190.0,
          width: 220.0,
          height: 48.0,
          targetNotebookId: 'nb_physics',
          targetPageId: 'page_2',
          targetPageIndex: 1,
          label: 'Maxwell Equations',
          colorArgb: 0xFF0D9488,
          targetNotebookTitle: 'Electromagnetism',
        );
        const tinyRotatedFallbackLink = InternalLinkPageObject(
          id: 'link_tiny_extreme',
          x: 340.0,
          y: 220.0,
          width: 4.0,
          height: 4.0,
          rotationRadians: 42.5,
          label: '',
          colorArgb: 0xFFFDE047,
        );

        expect(
          formatInternalLinkPdfLabel(namedSameNotebookLink),
          'Theorem α → β 🚀',
        );
        expect(formatInternalLinkPdfSubtitle(namedSameNotebookLink), isNull);

        expect(
          formatInternalLinkPdfLabel(unnamedCrossNotebookLink),
          'Page 12',
        );
        expect(
          formatInternalLinkPdfSubtitle(unnamedCrossNotebookLink),
          'Calculus II',
        );

        expect(
          formatInternalLinkPdfLabel(namedCrossNotebookLink),
          'Maxwell Equations',
        );
        expect(
          formatInternalLinkPdfSubtitle(namedCrossNotebookLink),
          'Electromagnetism \u00B7 p.2',
        );

        expect(formatInternalLinkPdfLabel(tinyRotatedFallbackLink), 'Link');
        expect(formatInternalLinkPdfSubtitle(tinyRotatedFallbackLink), isNull);

        // 1. Vector PDF export on both light and dark surfaces in Isolate.run.
        const blankPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
        );
        const linksLightPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
          objects: <PageObject>[
            namedSameNotebookLink,
            unnamedCrossNotebookLink,
            namedCrossNotebookLink,
            tinyRotatedFallbackLink,
          ],
        );
        const linksDarkPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(
            template: PaperTemplate.blank,
            background: PageBackground.dark,
          ),
          strokes: <Stroke>[],
          objects: <PageObject>[
            namedSameNotebookLink,
            unnamedCrossNotebookLink,
            namedCrossNotebookLink,
          ],
        );

        const exporter = PdfExportService();
        final blankBytes = await exporter.buildPdfBytes(
          title: 'Blank Reference',
          pages: const <ExportablePageData>[blankPage],
        );
        final linkBytes = await exporter.buildPdfBytes(
          title: 'Internal Links Export',
          pages: const <ExportablePageData>[linksLightPage, linksDarkPage],
        );

        expect(linkBytes, isNotEmpty);
        expect(String.fromCharCodes(linkBytes.take(5)), '%PDF-');
        final linkLatin1 = latin1.decode(linkBytes, allowInvalid: true);
        expect(linkLatin1.trimRight().endsWith('%%EOF'), isTrue);
        expect(linkBytes.length, greaterThan(blankBytes.length));
        final pageCount =
            RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(linkLatin1).length;
        expect(pageCount, 2);

        // 2. Whiteboard content-bounds calculation, normalization, and tiling.
        const negativeLink = InternalLinkPageObject(
          id: 'wb_link_neg',
          x: -240.0,
          y: -180.0,
          width: 180.0,
          height: 40.0,
          rotationRadians: 0.25,
          targetNotebookId: 'nb_other',
          targetPageId: 'p_9',
          targetPageIndex: 8,
          label: 'Origin Ref',
          targetNotebookTitle: 'Mechanics',
        );
        const farLink = InternalLinkPageObject(
          id: 'wb_link_far',
          x: 1100.0,
          y: 1360.0,
          width: 160.0,
          height: 36.0,
          targetPageId: 'p_2',
          targetPageIndex: 1,
          label: '',
        );

        final computedBounds = computePdfContentBounds(
          strokes: const <Stroke>[],
          objects: const <PageObject>[negativeLink, farLink],
        );
        expect(computedBounds, isNotNull);
        expect(
          computedBounds!.left,
          closeTo(negativeLink.rotatedBounds.left, 1e-6),
        );
        expect(
          computedBounds.top,
          closeTo(negativeLink.rotatedBounds.top, 1e-6),
        );
        expect(
          computedBounds.right,
          closeTo(farLink.rotatedBounds.right, 1e-6),
        );
        expect(
          computedBounds.bottom,
          closeTo(farLink.rotatedBounds.bottom, 1e-6),
        );

        const wbPage = ExportablePageData(
          widthPt: 2000.0,
          heightPt: 2000.0,
          style: PageStyle(template: PaperTemplate.grid),
          strokes: <Stroke>[],
          objects: <PageObject>[negativeLink, farLink],
          isWhiteboard: true,
        );

        final preparedWb = PdfExportService.prepareWhiteboardPageForExport(
          wbPage,
        );
        expect(preparedWb.objects, hasLength(2));
        final shiftedNeg = preparedWb.objects[0] as InternalLinkPageObject;
        expect(shiftedNeg.targetNotebookId, 'nb_other');
        expect(shiftedNeg.targetPageId, 'p_9');
        expect(shiftedNeg.targetPageIndex, 8);
        expect(shiftedNeg.label, 'Origin Ref');
        expect(shiftedNeg.targetNotebookTitle, 'Mechanics');
        expect(shiftedNeg.rotationRadians, closeTo(0.25, 1e-6));
        expect(shiftedNeg.x, greaterThanOrEqualTo(0.0));
        expect(shiftedNeg.y, greaterThanOrEqualTo(0.0));

        final tiledWb = PdfExportService.tileWhiteboardPageForExport(wbPage);
        expect(tiledWb.length, 2);
        final tiledLinkIds = <String>{
          for (final tile in tiledWb)
            for (final obj in tile.objects)
              if (obj is InternalLinkPageObject) obj.id,
        };
        expect(tiledLinkIds, containsAll(<String>['wb_link_neg', 'wb_link_far']));

        final wbPdfBytes = await exporter.buildPdfBytes(
          title: 'Whiteboard Links',
          pages: const <ExportablePageData>[wbPage],
          options: const PdfExportOptions(whiteboardMultiPageTiling: true),
        );
        expect(wbPdfBytes, isNotEmpty);
        expect(String.fromCharCodes(wbPdfBytes.take(5)), '%PDF-');
      },
    );

    testWidgets(
      '4h. M20.4 Rasterized PDF export renders InternalLinkPageObject pills cleanly without throwing',
      (tester) async {
        const rasterLinksPage = ExportablePageData(
          widthPt: 595.0,
          heightPt: 842.0,
          style: PageStyle(template: PaperTemplate.blank),
          strokes: <Stroke>[],
          objects: <PageObject>[
            InternalLinkPageObject(
              id: 'raster_link_same',
              x: 60.0,
              y: 80.0,
              width: 180.0,
              height: 36.0,
              targetPageId: 'p1',
              targetPageIndex: 0,
              label: 'Summary',
              colorArgb: 0xFF2563EB,
            ),
            InternalLinkPageObject(
              id: 'raster_link_cross',
              x: 60.0,
              y: 160.0,
              width: 210.0,
              height: 46.0,
              rotationRadians: -0.2,
              targetNotebookId: 'nb_2',
              targetPageId: 'p5',
              targetPageIndex: 4,
              label: '',
              colorArgb: 0xFF0D9488,
              targetNotebookTitle: 'Signals & Systems',
            ),
            InternalLinkPageObject(
              id: 'raster_link_tiny',
              x: 320.0,
              y: 160.0,
              width: 3.0,
              height: 3.0,
              label: '',
            ),
          ],
        );

        final bytes = await tester.runAsync(
          () => const PdfExportService().buildPdfBytes(
            title: 'Rasterized Links Export',
            pages: const <ExportablePageData>[rasterLinksPage],
            options: const PdfExportOptions(
              rasterizePages: true,
              rasterDpi: 96.0,
            ),
          ),
        );

        expect(bytes, isNotNull);
        expect(bytes!, isNotEmpty);
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      },
    );
  });

  group('M15 — ExportPdfDialog & Library Bulk Export UI', () {
    late Directory uiTempDir;
    late Directory exportDir;
    late AppDirectories uiDirs;

    setUp(() async {
      uiTempDir = await Directory.systemTemp.createTemp('inknotes_m15_ui_');
      exportDir = await Directory.systemTemp.createTemp('inknotes_m15_export_');
      uiDirs = AppDirectories(overrideRootDir: uiTempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(uiTempDir);
      await _deleteTempDirSafely(exportDir);
    });

    testWidgets(
      '5a. ExportPdfDialog exposes range chips, Study Tape modes, tiling & rasterize switches, and validates custom ranges',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        PdfExportOptions? result;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showDialog<PdfExportOptions>(
                        context: context,
                        builder: (_) => const ExportPdfDialog(
                          notebookTitle: 'Physics',
                          pageCount: 6,
                          currentPageIndex: 2,
                          bookmarkedPageIndices: <int>{1, 4},
                          isWhiteboard: true,
                          hasStudyTape: true,
                        ),
                      );
                    },
                    child: const Text('Open Export Dialog'),
                  ),
                ),
              ),
            ),
            dirs: uiDirs,
          ),
        );

        await tester.tap(find.text('Open Export Dialog'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('export_range_all')), findsOneWidget);
        expect(find.byKey(const Key('export_range_current')), findsOneWidget);
        expect(find.byKey(const Key('export_range_bookmarked')), findsOneWidget);
        expect(find.byKey(const Key('export_range_custom')), findsOneWidget);
        expect(
          find.byKey(const Key('export_study_tape_forceHidden')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('export_whiteboard_tiling_switch')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('export_rasterize_switch')),
          findsOneWidget,
        );

        // Select Study Tape = forceHidden, enable whiteboard tiling & rasterize.
        await tester.tap(find.byKey(const Key('export_study_tape_forceHidden')));
        await tester.pumpAndSettle();

        final tilingSwitch = find.byKey(const Key('export_whiteboard_tiling_switch'));
        await tester.ensureVisible(tilingSwitch);
        await tester.pumpAndSettle();
        await tester.tap(tilingSwitch);
        await tester.pumpAndSettle();

        final rasterizeSwitch = find.byKey(const Key('export_rasterize_switch'));
        await tester.ensureVisible(rasterizeSwitch);
        await tester.pumpAndSettle();
        await tester.tap(rasterizeSwitch);
        await tester.pumpAndSettle();

        // Select custom page range and verify invalid input disables confirm.
        final customChip = find.byKey(const Key('export_range_custom'));
        await tester.ensureVisible(customChip);
        await tester.pumpAndSettle();
        await tester.tap(customChip);
        await tester.pumpAndSettle();

        final customField = find.descendant(
          of: find.byType(ExportPdfDialog),
          matching: find.byType(TextField),
        );
        expect(customField, findsOneWidget);

        final confirmFinder = find.byKey(const Key('export_pdf_confirm_button'));
        expect(confirmFinder, findsOneWidget);

        // Empty custom range disables confirm.
        expect(
          tester.widget<ButtonStyleButton>(confirmFinder).onPressed,
          isNull,
        );

        // Out-of-bounds range disables confirm.
        await tester.enterText(customField, '99');
        await tester.pumpAndSettle();
        expect(
          tester.widget<ButtonStyleButton>(confirmFinder).onPressed,
          isNull,
        );

        // Valid range enables confirm and returns populated PdfExportOptions.
        await tester.enterText(customField, '1-3, 5');
        await tester.pumpAndSettle();
        expect(
          tester.widget<ButtonStyleButton>(confirmFinder).onPressed,
          isNotNull,
        );

        await tester.tap(confirmFinder);
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.pageRangeMode, PdfPageRangeMode.custom);
        expect(result!.customPageRange, '1-3, 5');
        expect(result!.studyTapeMode, PdfStudyTapeMode.forceHidden);
        expect(result!.whiteboardMultiPageTiling, isTrue);
        expect(result!.rasterizePages, isTrue);
      },
    );

    testWidgets(
      '5b. LibraryScreen Bulk Export selects multiple notebooks and writes valid %PDF- files to destination folder',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final widgetRepo = LibraryRepository(
          database: widgetDb,
          storage: PageStorageService(directories: uiDirs),
        );

        final nb1 = await tester.runAsync(
          () => widgetRepo.createNotebook(title: 'Thermodynamics'),
        );
        final nb2 = await tester.runAsync(
          () => widgetRepo.createNotebook(title: 'Linear Algebra'),
        );
        expect(nb1, isNotNull);
        expect(nb2, isNotNull);

        await tester.pumpWidget(
          _wrapApp(
            LibraryScreen(
              bulkExportDirectoryPicker: () async => exportDir.path,
            ),
            dirs: uiDirs,
            db: widgetDb,
            repo: widgetRepo,
          ),
        );
        await tester.pumpAndSettle();

        // Enter multi-select mode and select both notebooks.
        final selectModeBtn = find.byKey(const Key('library_select_mode_button'));
        expect(selectModeBtn, findsOneWidget);
        await tester.tap(selectModeBtn);
        await tester.pumpAndSettle();

        final cb1 = find.byKey(Key('notebook_select_checkbox_${nb1!.id}'));
        final cb2 = find.byKey(Key('notebook_select_checkbox_${nb2!.id}'));
        expect(cb1, findsOneWidget);
        expect(cb2, findsOneWidget);

        await tester.tap(cb1);
        await tester.pumpAndSettle();
        await tester.tap(cb2);
        await tester.pumpAndSettle();

        // Launch bulk export dialog and confirm.
        final bulkBtn = find.byKey(const Key('library_bulk_export_button'));
        expect(bulkBtn, findsOneWidget);
        await tester.tap(bulkBtn);
        await tester.pumpAndSettle();

        final confirmBtn = find.byKey(const Key('export_pdf_confirm_button'));
        expect(confirmBtn, findsOneWidget);
        await tester.tap(confirmBtn);
        await tester.pump();

        // Flush async bulk PDF generation & disk writes cleanly across
        // FakeAsync microtasks and real OS I/O turns.
        final expectedFiles = <File>[
          File(p.join(exportDir.path, 'Thermodynamics.pdf')),
          File(p.join(exportDir.path, 'Linear Algebra.pdf')),
        ];
        for (var attempt = 0; attempt < 60; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          final ready = expectedFiles.every(
            (f) => f.existsSync() && f.lengthSync() > 16,
          );
          if (ready && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        for (final file in expectedFiles) {
          expect(
            file.existsSync(),
            isTrue,
            reason: 'Expected exported PDF at ${file.path}',
          );
          final bytes = await tester.runAsync(file.readAsBytes);
          expect(bytes, isNotNull);
          expect(bytes!, isNotEmpty);
          expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        }

        // Cleanly unmount widget tree and close Drift DB to prevent Windows locks.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(widgetDb.close);
      },
    );
  });
}
