import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_keyboard_shortcuts.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/tools/geometry_tool_controller.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

/// Computes perpendicular distance from [point] to the infinite line through
/// [seg.start] and [seg.end].
double _pointToLineDistance(Vec2 point, GeometrySegment seg) {
  final dir = seg.end - seg.start;
  final len = dir.length;
  if (len <= 1e-12) return point.distanceTo(seg.start);
  final rel = point - seg.start;
  return (rel.x * dir.y - rel.y * dir.x).abs() / len;
}

/// Computes shortest unsigned angular difference in radians between [a] and [b].
double _angularDiffRad(double a, double b) {
  final na = RulerEngine.normalizeAngleRad(a);
  final nb = RulerEngine.normalizeAngleRad(b);
  final diff = (na - nb).abs();
  return math.min(diff, 2.0 * math.pi - diff);
}

/// Computes the centroid of a polygon vertex list.
Vec2 _polygonCentroid(List<Vec2> vertices) {
  var sx = 0.0;
  var sy = 0.0;
  for (final v in vertices) {
    sx += v.x;
    sy += v.y;
  }
  return Vec2(sx / vertices.length, sy / vertices.length);
}

/// Computes an outward-pointing unit normal for [seg] given polygon [centroid].
Vec2 _outwardNormal(GeometrySegment seg, Vec2 centroid) {
  final dir = (seg.end - seg.start).normalized();
  final n1 = Vec2(-dir.y, dir.x);
  final mid = Vec2(
    (seg.start.x + seg.end.x) * 0.5,
    (seg.start.y + seg.end.y) * 0.5,
  );
  final fromCenter = mid - centroid;
  return n1.dot(fromCenter) >= 0.0 ? n1 : Vec2(-n1.x, -n1.y);
}

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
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

void main() {
  group('M12 — Pure-Dart RulerEngine: Ruler', () {
    test(
      '1a. Physical unit conversion (kPointsPerCm == 72/2.54) and ptToCm/cmToPt round-trip',
      () {
        expect(kPointsPerCm, closeTo(72.0 / 2.54, 1e-12));
        expect(kDefaultRulerLengthPt, greaterThan(0.0));
        expect(kDefaultRulerThicknessPt, greaterThan(0.0));
        expect(kDefaultProtractorRadiusPt, greaterThan(0.0));
        expect(RulerEngine.defaultSnapThresholdPt, 18.0);
        expect(RulerEngine.defaultAngleSnapToleranceDeg, 3.0);

        expect(RulerEngine.ptToCm(kPointsPerCm), closeTo(1.0, 1e-9));
        expect(RulerEngine.cmToPt(1.0), closeTo(kPointsPerCm, 1e-9));

        for (final cm in const <double>[0.0, 0.5, 2.54, 7.25, 15.0]) {
          final pt = RulerEngine.cmToPt(cm);
          expect(RulerEngine.ptToCm(pt), closeTo(cm, 1e-9));
        }
        for (final pt in const <double>[0.0, 36.0, 72.0, 283.464567]) {
          final cm = RulerEngine.ptToCm(pt);
          expect(RulerEngine.cmToPt(cm), closeTo(pt, 1e-9));
        }
      },
    );

    test(
      '1b. Ruler projection onto top & bottom edges (horizontal, 30°, 45°) produces collinear points, accurate distanceCm, and clamped endpoints',
      () {
        const horiz = GeometryToolState(
          type: GeometryToolType.ruler,
          center: Vec2(300.0, 300.0),
          angleRad: 0.0,
          visible: true,
          lengthPt: 280.0,
          thicknessPt: 60.0,
        );

        final hSegments = RulerEngine.segmentsFor(horiz);
        expect(hSegments, hasLength(2));
        final topEdge = hSegments[0];
        final bottomEdge = hSegments[1];
        expect(topEdge.start.y, closeTo(270.0, 1e-9));
        expect(topEdge.end.y, closeTo(270.0, 1e-9));
        expect(bottomEdge.start.y, closeTo(330.0, 1e-9));
        expect(bottomEdge.end.y, closeTo(330.0, 1e-9));

        // Snap near horizontal top edge (y = 270).
        final topLock = RulerEngine.findSnapTarget(
          const Vec2(200.0, 264.0),
          horiz,
        );
        expect(topLock, isNotNull);
        expect(topLock!.kind, GeometrySnapKind.segment);
        expect(topLock.edgeIndex, topEdge.edgeIndex);
        expect(topLock.anchorPoint.x, closeTo(200.0, 1e-6));
        expect(topLock.anchorPoint.y, closeTo(270.0, 1e-6));

        final targetDx = RulerEngine.cmToPt(3.5);
        final topMoved = RulerEngine.projectPoint(
          Vec2(200.0 + targetDx, 277.0),
          horiz,
          topLock,
        );
        expect(topMoved.projectedPoint.x, closeTo(200.0 + targetDx, 1e-6));
        expect(topMoved.projectedPoint.y, closeTo(270.0, 1e-6));
        expect(topMoved.distanceCm, closeTo(3.5, 1e-6));

        // Clamped endpoints on horizontal top edge (x in [160, 440]).
        final clampedRight = RulerEngine.projectPoint(
          const Vec2(560.0, 265.0),
          horiz,
          topLock,
        );
        expect(clampedRight.projectedPoint.x, closeTo(440.0, 1e-6));
        expect(clampedRight.projectedPoint.y, closeTo(270.0, 1e-6));

        final clampedLeft = RulerEngine.projectPoint(
          const Vec2(20.0, 274.0),
          horiz,
          topLock,
        );
        expect(clampedLeft.projectedPoint.x, closeTo(160.0, 1e-6));
        expect(clampedLeft.projectedPoint.y, closeTo(270.0, 1e-6));

        // Snap near horizontal bottom edge (y = 330).
        final bottomLock = RulerEngine.findSnapTarget(
          const Vec2(210.0, 336.0),
          horiz,
        );
        expect(bottomLock, isNotNull);
        expect(bottomLock!.kind, GeometrySnapKind.segment);
        expect(bottomLock.edgeIndex, bottomEdge.edgeIndex);
        final bottomMoved = RulerEngine.projectPoint(
          Vec2(210.0 + RulerEngine.cmToPt(2.0), 322.0),
          horiz,
          bottomLock,
        );
        expect(bottomMoved.projectedPoint.y, closeTo(330.0, 1e-6));
        expect(bottomMoved.distanceCm, closeTo(2.0, 1e-6));

        // Rotated rulers at 30° and 45° — verify both edges produce exact
        // collinear projections, accurate cm distances, and clamped endpoints.
        for (final angleDeg in const <double>[30.0, 45.0]) {
          final rot = GeometryToolState(
            type: GeometryToolType.ruler,
            center: const Vec2(300.0, 350.0),
            angleRad: angleDeg * math.pi / 180.0,
            visible: true,
            lengthPt: 280.0,
            thicknessPt: 60.0,
          );
          final rotSegs = RulerEngine.segmentsFor(rot);
          expect(rotSegs, hasLength(2));

          for (final seg in rotSegs) {
            final dir = (seg.end - seg.start).normalized();
            final normal = Vec2(-dir.y, dir.x);
            final anchorTarget = seg.start + dir * 60.0;
            final probe = anchorTarget + normal * 4.0;

            final lock = RulerEngine.findSnapTarget(probe, rot);
            expect(lock, isNotNull);
            expect(lock!.kind, GeometrySnapKind.segment);
            expect(lock.edgeIndex, seg.edgeIndex);
            expect(_pointToLineDistance(lock.anchorPoint, seg), closeTo(0.0, 1e-6));

            // Project noisy samples along the rotated edge.
            for (final stepCm in const <double>[1.0, 2.5, 4.0]) {
              final sample = anchorTarget +
                  dir * RulerEngine.cmToPt(stepCm) +
                  normal * (stepCm == 2.5 ? 7.0 : -6.0);
              final res = RulerEngine.projectPoint(sample, rot, lock);
              expect(
                _pointToLineDistance(res.projectedPoint, seg),
                closeTo(0.0, 1e-5),
              );
              expect(res.distanceCm, closeTo(stepCm, 1e-5));
            }

            // Clamp beyond start and end.
            final pastEnd = RulerEngine.projectPoint(
              seg.end + dir * 90.0 + normal * 5.0,
              rot,
              lock,
            );
            expect(pastEnd.projectedPoint.distanceTo(seg.end), closeTo(0.0, 1e-5));

            final pastStart = RulerEngine.projectPoint(
              seg.start - dir * 90.0 - normal * 5.0,
              rot,
              lock,
            );
            expect(
              pastStart.projectedPoint.distanceTo(seg.start),
              closeTo(0.0, 1e-5),
            );
          }
        }
      },
    );

    test(
      '1c. Magnetic angle snapping snaps within ±3° of cardinal/45° angles and passes through non-cardinal angles',
      () {
        for (final targetDeg in const <double>[0, 45, 90, 135, 180, 270]) {
          final targetRad = targetDeg * math.pi / 180.0;
          final plusInside = (targetDeg + 2.5) * math.pi / 180.0;
          final minusInside = (targetDeg - 2.5) * math.pi / 180.0;

          final snappedPlus = RulerEngine.snapAngleRad(plusInside);
          final snappedMinus = RulerEngine.snapAngleRad(minusInside);

          expect(_angularDiffRad(snappedPlus, targetRad), closeTo(0.0, 1e-6));
          expect(_angularDiffRad(snappedMinus, targetRad), closeTo(0.0, 1e-6));
          expect(RulerEngine.isAtCardinalAngle(snappedPlus), isTrue);
          expect(RulerEngine.isAtCardinalAngle(snappedMinus), isTrue);
        }

        // Angles outside the ±3° tolerance pass through unchanged.
        for (final freeDeg in const <double>[22.0, 67.5, 112.0, 200.0]) {
          final freeRad = freeDeg * math.pi / 180.0;
          final result = RulerEngine.snapAngleRad(freeRad);
          expect(_angularDiffRad(result, freeRad), closeTo(0.0, 1e-9));
          expect(RulerEngine.isAtCardinalAngle(result), isFalse);
        }
      },
    );

    test(
      '1d. hitTestBody distinguishes interior vs outside points and respects insetPt',
      () {
        const ruler = GeometryToolState(
          type: GeometryToolType.ruler,
          center: Vec2(300.0, 300.0),
          angleRad: 0.0,
          visible: true,
          lengthPt: 280.0,
          thicknessPt: 60.0,
        );

        expect(RulerEngine.hitTestBody(const Vec2(300.0, 300.0), ruler), isTrue);
        expect(RulerEngine.hitTestBody(const Vec2(200.0, 285.0), ruler), isTrue);
        expect(RulerEngine.hitTestBody(const Vec2(300.0, 250.0), ruler), isFalse);
        expect(RulerEngine.hitTestBody(const Vec2(100.0, 300.0), ruler), isFalse);

        // Point 3 pt inside top edge (y = 270): inside at inset=0, outside at inset=8.
        const nearTopInside = Vec2(300.0, 273.0);
        expect(RulerEngine.hitTestBody(nearTopInside, ruler), isTrue);
        expect(
          RulerEngine.hitTestBody(nearTopInside, ruler, insetPt: 8.0),
          isFalse,
        );
        // Center stays inside even with insetPt = 8.
        expect(
          RulerEngine.hitTestBody(const Vec2(300.0, 300.0), ruler, insetPt: 8.0),
          isTrue,
        );
      },
    );
  });

  group('M12 — Pure-Dart RulerEngine: Set Squares (45°/45° & 30°/60°)', () {
    test(
      '2a. setSquare45 has 3 segments with 2 equal perpendicular legs and hypotenuse leg * sqrt(2); all 3 sides snap and project accurately',
      () {
        const sq45 = GeometryToolState(
          type: GeometryToolType.setSquare45,
          center: Vec2(300.0, 400.0),
          angleRad: 0.0,
          visible: true,
        );

        final leg = RulerEngine.setSquare45LegPt(sq45);
        expect(leg, greaterThan(0.0));

        final segments = RulerEngine.segmentsFor(sq45);
        expect(segments, hasLength(3));

        final sortedByLen = List<GeometrySegment>.of(segments)
          ..sort((a, b) => a.lengthPt.compareTo(b.lengthPt));
        expect(sortedByLen[0].lengthPt, closeTo(leg, 1e-5));
        expect(sortedByLen[1].lengthPt, closeTo(leg, 1e-5));
        expect(sortedByLen[2].lengthPt, closeTo(leg * math.sqrt2, 1e-5));

        // Verify the two equal legs are perpendicular.
        final leg0Dir = (sortedByLen[0].end - sortedByLen[0].start).normalized();
        final leg1Dir = (sortedByLen[1].end - sortedByLen[1].start).normalized();
        expect(leg0Dir.dot(leg1Dir), closeTo(0.0, 1e-6));

        // Verify snapping and projection on all 3 edges.
        final centroid = _polygonCentroid(RulerEngine.bodyPolygonPage(sq45));
        for (final seg in segments) {
          final dir = (seg.end - seg.start).normalized();
          final normal = _outwardNormal(seg, centroid);
          final pStart = seg.start + dir * (seg.lengthPt * 0.25);
          final pEnd = seg.start + dir * (seg.lengthPt * 0.75);

          final lock = RulerEngine.findSnapTarget(pStart + normal * 3.0, sq45);
          expect(lock, isNotNull);
          expect(lock!.kind, GeometrySnapKind.segment);
          expect(lock.edgeIndex, seg.edgeIndex);

          final res = RulerEngine.projectPoint(pEnd + normal * 6.0, sq45, lock);
          expect(_pointToLineDistance(res.projectedPoint, seg), closeTo(0.0, 1e-5));
          expect(
            res.distanceCm,
            closeTo(RulerEngine.ptToCm(seg.lengthPt * 0.5), 1e-5),
          );
        }
      },
    );

    test(
      '2b. setSquare3060 has 3 segments with longLeg == shortLeg * sqrt(3) and hypotenuse == 2 * shortLeg; all 3 sides snap and project accurately',
      () {
        const sq3060 = GeometryToolState(
          type: GeometryToolType.setSquare3060,
          center: Vec2(300.0, 400.0),
          angleRad: math.pi / 6.0,
          visible: true,
        );

        final (:shortLeg, :longLeg) = RulerEngine.setSquare3060LegsPt(sq3060);
        expect(shortLeg, greaterThan(0.0));
        expect(longLeg, closeTo(shortLeg * math.sqrt(3.0), 1e-6));

        final segments = RulerEngine.segmentsFor(sq3060);
        expect(segments, hasLength(3));

        final sortedByLen = List<GeometrySegment>.of(segments)
          ..sort((a, b) => a.lengthPt.compareTo(b.lengthPt));
        expect(sortedByLen[0].lengthPt, closeTo(shortLeg, 1e-5));
        expect(sortedByLen[1].lengthPt, closeTo(shortLeg * math.sqrt(3.0), 1e-5));
        expect(sortedByLen[2].lengthPt, closeTo(2.0 * shortLeg, 1e-5));

        // Verify the two legs are perpendicular.
        final shortDir = (sortedByLen[0].end - sortedByLen[0].start).normalized();
        final longDir = (sortedByLen[1].end - sortedByLen[1].start).normalized();
        expect(shortDir.dot(longDir), closeTo(0.0, 1e-6));

        // Verify snapping and projection on all 3 edges.
        final centroid = _polygonCentroid(RulerEngine.bodyPolygonPage(sq3060));
        for (final seg in segments) {
          final dir = (seg.end - seg.start).normalized();
          final normal = _outwardNormal(seg, centroid);
          final pStart = seg.start + dir * (seg.lengthPt * 0.25);
          final pEnd = seg.start + dir * (seg.lengthPt * 0.75);

          final lock = RulerEngine.findSnapTarget(pStart + normal * 3.0, sq3060);
          expect(lock, isNotNull);
          expect(lock!.kind, GeometrySnapKind.segment);
          expect(lock.edgeIndex, seg.edgeIndex);

          final res = RulerEngine.projectPoint(
            pEnd + normal * 5.0,
            sq3060,
            lock,
          );
          expect(_pointToLineDistance(res.projectedPoint, seg), closeTo(0.0, 1e-5));
          expect(
            res.distanceCm,
            closeTo(RulerEngine.ptToCm(seg.lengthPt * 0.5), 1e-5),
          );
        }
      },
    );
  });

  group('M12 — Pure-Dart RulerEngine: Protractor', () {
    test(
      '3a. Circular arc snapping produces points at exact radiusPt, accurate angleDeg in [0, 180], and accurate sweepAngleDeg',
      () {
        const protractor = GeometryToolState(
          type: GeometryToolType.protractor,
          center: Vec2(300.0, 420.0),
          angleRad: 0.0,
          visible: true,
          radiusPt: 120.0,
        );

        Vec2 arcPoint(double deg, double radiusOffset) {
          final rad = deg * math.pi / 180.0;
          final r = protractor.radiusPt + radiusOffset;
          return Vec2(
            protractor.center.x + r * math.cos(rad),
            protractor.center.y - r * math.sin(rad),
          );
        }

        // Acquire arc lock near 30°.
        final lock = RulerEngine.findSnapTarget(arcPoint(30.0, 5.0), protractor);
        expect(lock, isNotNull);
        expect(lock!.kind, GeometrySnapKind.arc);
        expect(
          lock.anchorPoint.distanceTo(protractor.center),
          closeTo(120.0, 1e-6),
        );
        expect(lock.anchorAngleDeg, closeTo(30.0, 1e-4));

        // Project to 0° (right), 90° (top), 135°, and 180° (left).
        final res0 = RulerEngine.projectPoint(arcPoint(0.0, 6.0), protractor, lock);
        expect(
          res0.projectedPoint.distanceTo(protractor.center),
          closeTo(120.0, 1e-6),
        );
        expect(res0.projectedPoint.x, closeTo(420.0, 1e-5));
        expect(res0.projectedPoint.y, closeTo(420.0, 1e-5));
        expect(res0.angleDeg, closeTo(0.0, 1e-4));
        expect(res0.sweepAngleDeg, closeTo(30.0, 1e-4));

        final res90 =
            RulerEngine.projectPoint(arcPoint(90.0, -7.0), protractor, lock);
        expect(
          res90.projectedPoint.distanceTo(protractor.center),
          closeTo(120.0, 1e-6),
        );
        expect(res90.projectedPoint.x, closeTo(300.0, 1e-5));
        expect(res90.projectedPoint.y, closeTo(300.0, 1e-5));
        expect(res90.angleDeg, closeTo(90.0, 1e-4));
        expect(res90.sweepAngleDeg, closeTo(60.0, 1e-4));

        final res135 =
            RulerEngine.projectPoint(arcPoint(135.0, 8.0), protractor, lock);
        expect(
          res135.projectedPoint.distanceTo(protractor.center),
          closeTo(120.0, 1e-6),
        );
        expect(res135.angleDeg, closeTo(135.0, 1e-4));
        expect(res135.sweepAngleDeg, closeTo(105.0, 1e-4));

        final res180 =
            RulerEngine.projectPoint(arcPoint(180.0, 4.0), protractor, lock);
        expect(
          res180.projectedPoint.distanceTo(protractor.center),
          closeTo(120.0, 1e-6),
        );
        expect(res180.projectedPoint.x, closeTo(180.0, 1e-5));
        expect(res180.projectedPoint.y, closeTo(420.0, 1e-5));
        expect(res180.angleDeg, closeTo(180.0, 1e-4));
        expect(res180.sweepAngleDeg, closeTo(150.0, 1e-4));
      },
    );

    test(
      '3b. Protractor straight base edge (edgeIndex: 1) snaps and projects collinearly with accurate distanceCm',
      () {
        const protractor = GeometryToolState(
          type: GeometryToolType.protractor,
          center: Vec2(300.0, 420.0),
          angleRad: 0.0,
          visible: true,
          radiusPt: 120.0,
        );

        final lock = RulerEngine.findSnapTarget(
          const Vec2(260.0, 424.0),
          protractor,
        );
        expect(lock, isNotNull);
        expect(lock!.kind, GeometrySnapKind.segment);
        expect(lock.edgeIndex, 1);
        expect(lock.anchorPoint.x, closeTo(260.0, 1e-6));
        expect(lock.anchorPoint.y, closeTo(420.0, 1e-6));

        final moved = RulerEngine.projectPoint(
          Vec2(260.0 + RulerEngine.cmToPt(2.5), 429.0),
          protractor,
          lock,
        );
        expect(
          moved.projectedPoint.x,
          closeTo(260.0 + RulerEngine.cmToPt(2.5), 1e-6),
        );
        expect(moved.projectedPoint.y, closeTo(420.0, 1e-6));
        expect(moved.distanceCm, closeTo(2.5, 1e-5));
      },
    );
  });

  group('M12 — Zero-overhead hidden bypass & StrokeSession integration', () {
    test(
      '4. Hidden geometry tool (visible == false) returns null/false in RulerEngine and preserves exact freehand points in CanvasController',
      () {
        const hiddenRuler = GeometryToolState(
          type: GeometryToolType.ruler,
          center: Vec2(300.0, 300.0),
          angleRad: 0.0,
          visible: false,
          lengthPt: 280.0,
          thicknessPt: 60.0,
        );

        expect(
          RulerEngine.findSnapTarget(const Vec2(260.0, 270.0), hiddenRuler),
          isNull,
        );
        expect(
          RulerEngine.hitTestBody(const Vec2(300.0, 300.0), hiddenRuler),
          isFalse,
        );

        final controller = CanvasController();
        addTearDown(controller.dispose);

        controller.geometryTool.moveTo(const Vec2(300.0, 300.0));
        controller.geometryTool.setAngleRad(0.0);
        controller.geometryTool.setVisible(false);
        expect(controller.geometryTool.isVisible, isFalse);

        final topEdgeY =
            RulerEngine.segmentsFor(controller.geometryTool.state).first.start.y;

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          streamline: 0.0,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        final wobblyInput = <Vec2>[
          Vec2(200.0, topEdgeY - 5.0),
          Vec2(230.0, topEdgeY + 6.0),
          Vec2(260.0, topEdgeY - 7.0),
          Vec2(290.0, topEdgeY + 8.0),
          Vec2(320.0, topEdgeY - 4.0),
        ];

        controller.startPointer(
          pointerId: 1,
          pagePos: wobblyInput.first,
          pressure: 0.6,
          hasHardwarePressure: true,
          tiltX: 0.1,
          tiltY: -0.1,
          timestampMicros: 10000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        expect(controller.geometryTool.activeSnapReadout, isNull);

        for (var i = 1; i < wobblyInput.length - 1; i++) {
          controller.updatePointer(
            pointerId: 1,
            pagePos: wobblyInput[i],
            pressure: 0.6,
            tiltX: 0.1,
            tiltY: -0.1,
            timestampMicros: 10000 + i * 10000,
            kind: PointerDeviceKind.stylus,
          );
          expect(controller.geometryTool.activeSnapReadout, isNull);
        }

        controller.endPointer(
          pointerId: 1,
          pagePos: wobblyInput.last,
          pressure: 0.6,
          tiltX: 0.1,
          tiltY: -0.1,
          timestampMicros: 50000,
        );

        expect(controller.document.strokeCount, 1);
        final committed = controller.document.strokes.single;
        expect(committed.points.length, wobblyInput.length);
        for (var i = 0; i < wobblyInput.length; i++) {
          expect(committed.points[i].x, closeTo(wobblyInput[i].x, 1e-6));
          expect(committed.points[i].y, closeTo(wobblyInput[i].y, 1e-6));
        }
      },
    );

    test(
      '5a. Ruler StrokeSession snaps jittery stroke collinearly along topEdgeY, preserves pressure/tilt/timestamp, and clears readout on end & cancel',
      () {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        controller.geometryTool.selectType(GeometryToolType.ruler, show: true);
        controller.geometryTool.moveTo(const Vec2(300.0, 300.0));
        controller.geometryTool.setAngleRad(0.0);

        final topEdgeY =
            RulerEngine.segmentsFor(controller.geometryTool.state).first.start.y;

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          streamline: 0.0,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        final samples = <({
          Vec2 pos,
          double pressure,
          double tiltX,
          double tiltY,
          int ts,
        })>[
          (
            pos: Vec2(190.0, topEdgeY - 4.0),
            pressure: 0.28,
            tiltX: -0.18,
            tiltY: 0.22,
            ts: 10000,
          ),
          (
            pos: Vec2(225.0, topEdgeY + 6.5),
            pressure: 0.44,
            tiltX: -0.09,
            tiltY: 0.14,
            ts: 22000,
          ),
          (
            pos: Vec2(260.0, topEdgeY - 5.5),
            pressure: 0.62,
            tiltX: 0.04,
            tiltY: 0.05,
            ts: 34000,
          ),
          (
            pos: Vec2(295.0, topEdgeY + 7.0),
            pressure: 0.79,
            tiltX: 0.12,
            tiltY: -0.08,
            ts: 46000,
          ),
          (
            pos: Vec2(330.0, topEdgeY - 3.5),
            pressure: 0.91,
            tiltX: 0.21,
            tiltY: -0.17,
            ts: 58000,
          ),
        ];

        controller.startPointer(
          pointerId: 10,
          pagePos: samples.first.pos,
          pressure: samples.first.pressure,
          hasHardwarePressure: true,
          tiltX: samples.first.tiltX,
          tiltY: samples.first.tiltY,
          timestampMicros: samples.first.ts,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        expect(controller.geometryTool.activeSnapReadout, isNotNull);
        expect(
          controller.geometryTool.activeSnapReadout!.lock.kind,
          GeometrySnapKind.segment,
        );

        for (var i = 1; i < samples.length - 1; i++) {
          final s = samples[i];
          controller.updatePointer(
            pointerId: 10,
            pagePos: s.pos,
            pressure: s.pressure,
            tiltX: s.tiltX,
            tiltY: s.tiltY,
            timestampMicros: s.ts,
            kind: PointerDeviceKind.stylus,
          );
          expect(controller.geometryTool.activeSnapReadout, isNotNull);
          expect(
            controller.geometryTool.activeSnapReadout!.distanceCm,
            greaterThan(0.0),
          );
        }

        controller.endPointer(
          pointerId: 10,
          pagePos: samples.last.pos,
          pressure: samples.last.pressure,
          tiltX: samples.last.tiltX,
          tiltY: samples.last.tiltY,
          timestampMicros: samples.last.ts,
        );

        // Readout clears immediately on endPointer.
        expect(controller.geometryTool.activeSnapReadout, isNull);
        expect(controller.document.strokeCount, 1);

        final committed = controller.document.strokes.single;
        expect(committed.points.length, samples.length);
        for (var i = 0; i < samples.length; i++) {
          final pt = committed.points[i];
          final src = samples[i];
          expect(pt.x, closeTo(src.pos.x, 1e-6));
          expect(pt.y, closeTo(topEdgeY, 1e-6));
          final expectedPressure = i == samples.length - 1
              ? committed.points[i - 1].pressure
              : src.pressure;
          expect(pt.pressure, closeTo(expectedPressure, 1e-6));
          expect(pt.tiltX, closeTo(src.tiltX, 1e-6));
          expect(pt.tiltY, closeTo(src.tiltY, 1e-6));
          expect(pt.timestampMicros, src.ts);
        }

        // Verify cancelPointer also clears activeSnapReadout without committing.
        controller.startPointer(
          pointerId: 11,
          pagePos: Vec2(210.0, topEdgeY - 3.0),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 70000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        expect(controller.geometryTool.activeSnapReadout, isNotNull);
        controller.updatePointer(
          pointerId: 11,
          pagePos: Vec2(260.0, topEdgeY + 4.0),
          pressure: 0.5,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 80000,
          kind: PointerDeviceKind.stylus,
        );
        expect(controller.geometryTool.activeSnapReadout, isNotNull);
        controller.cancelPointer(11);
        expect(controller.geometryTool.activeSnapReadout, isNull);
        expect(controller.document.strokeCount, 1);
      },
    );

    test(
      '5b. Protractor arc StrokeSession commits points at constant radiusPt from center within 1e-6',
      () {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        controller.geometryTool
            .selectType(GeometryToolType.protractor, show: true);
        controller.geometryTool.moveTo(const Vec2(300.0, 420.0));
        controller.geometryTool.setAngleRad(0.0);

        final state = controller.geometryTool.state;
        final center = state.center;
        final radius = state.radiusPt;

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          streamline: 0.0,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        const anglesDeg = <double>[25.0, 45.0, 70.0, 95.0, 120.0, 145.0];
        const radialJitters = <double>[4.0, -6.0, 7.0, -5.0, 6.0, -4.0];

        Vec2 sampleAt(int index) {
          final rad = anglesDeg[index] * math.pi / 180.0;
          final r = radius + radialJitters[index];
          return Vec2(
            center.x + r * math.cos(rad),
            center.y - r * math.sin(rad),
          );
        }

        controller.startPointer(
          pointerId: 20,
          pagePos: sampleAt(0),
          pressure: 0.55,
          hasHardwarePressure: true,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 10000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        expect(controller.geometryTool.activeSnapReadout, isNotNull);
        expect(
          controller.geometryTool.activeSnapReadout!.lock.kind,
          GeometrySnapKind.arc,
        );

        for (var i = 1; i < anglesDeg.length - 1; i++) {
          controller.updatePointer(
            pointerId: 20,
            pagePos: sampleAt(i),
            pressure: 0.55,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: 10000 + i * 10000,
            kind: PointerDeviceKind.stylus,
          );
          expect(controller.geometryTool.activeSnapReadout, isNotNull);
        }

        controller.endPointer(
          pointerId: 20,
          pagePos: sampleAt(anglesDeg.length - 1),
          pressure: 0.55,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 70000,
        );

        expect(controller.geometryTool.activeSnapReadout, isNull);
        expect(controller.document.strokeCount, 1);

        final committed = controller.document.strokes.single;
        expect(committed.points.length, anglesDeg.length);
        for (final pt in committed.points) {
          expect(
            Vec2(pt.x, pt.y).distanceTo(center),
            closeTo(radius, 1e-6),
          );
        }
      },
    );

    test(
      '5c. Freehand stroke far from visible ruler draws freely without interference, and Undo/Redo cleanly reverts & restores snapped strokes',
      () {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        controller.geometryTool.selectType(GeometryToolType.ruler, show: true);
        controller.geometryTool.moveTo(const Vec2(300.0, 260.0));
        controller.geometryTool.setAngleRad(0.0);

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.ballpoint,
          streamline: 0.0,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        // 1. Freehand stroke far below the visible ruler.
        const freehandPts = <Vec2>[
          Vec2(120.0, 620.0),
          Vec2(160.0, 650.0),
          Vec2(205.0, 610.0),
          Vec2(250.0, 665.0),
        ];
        controller.startPointer(
          pointerId: 30,
          pagePos: freehandPts.first,
          pressure: 0.6,
          hasHardwarePressure: true,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 10000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        expect(controller.geometryTool.activeSnapReadout, isNull);
        for (var i = 1; i < freehandPts.length - 1; i++) {
          controller.updatePointer(
            pointerId: 30,
            pagePos: freehandPts[i],
            pressure: 0.6,
            tiltX: 0.0,
            tiltY: 0.0,
            timestampMicros: 10000 + i * 10000,
            kind: PointerDeviceKind.stylus,
          );
          expect(controller.geometryTool.activeSnapReadout, isNull);
        }
        controller.endPointer(
          pointerId: 30,
          pagePos: freehandPts.last,
          pressure: 0.6,
          tiltX: 0.0,
          tiltY: 0.0,
          timestampMicros: 50000,
        );

        expect(controller.document.strokeCount, 1);
        final freehandStroke = controller.document.strokes.single;
        for (var i = 0; i < freehandPts.length; i++) {
          expect(freehandStroke.points[i].x, closeTo(freehandPts[i].x, 1e-6));
          expect(freehandStroke.points[i].y, closeTo(freehandPts[i].y, 1e-6));
        }

        // 2. Snapped ruler stroke followed by Undo / Redo.
        final topEdgeY =
            RulerEngine.segmentsFor(controller.geometryTool.state).first.start.y;
        controller.startPointer(
          pointerId: 31,
          pagePos: Vec2(200.0, topEdgeY - 3.0),
          pressure: 0.7,
          hasHardwarePressure: true,
          tiltX: 0.05,
          tiltY: -0.05,
          timestampMicros: 100000,
          kind: PointerDeviceKind.stylus,
          toolState: penTool,
        );
        controller.updatePointer(
          pointerId: 31,
          pagePos: Vec2(260.0, topEdgeY + 5.0),
          pressure: 0.75,
          tiltX: 0.05,
          tiltY: -0.05,
          timestampMicros: 112000,
          kind: PointerDeviceKind.stylus,
        );
        controller.endPointer(
          pointerId: 31,
          pagePos: Vec2(320.0, topEdgeY - 4.0),
          pressure: 0.8,
          tiltX: 0.05,
          tiltY: -0.05,
          timestampMicros: 124000,
        );

        expect(controller.document.strokeCount, 2);
        final snappedStroke = controller.document.strokes.last;
        final snappedId = snappedStroke.id;
        final snappedPointsSnapshot = List<StrokePoint>.of(snappedStroke.points);

        expect(controller.canUndo, isTrue);
        controller.undo();
        expect(controller.document.strokeCount, 1);
        expect(controller.document.strokeById(snappedId), isNull);
        expect(controller.canRedo, isTrue);

        controller.redo();
        expect(controller.document.strokeCount, 2);
        final restored = controller.document.strokeById(snappedId);
        expect(restored, isNotNull);
        expect(restored!.points.length, snappedPointsSnapshot.length);
        for (var i = 0; i < snappedPointsSnapshot.length; i++) {
          expect(restored.points[i], snappedPointsSnapshot[i]);
        }
      },
    );
  });

  group('M12 — Quick-tap rotation, Toolbar, Overlay controls & Shortcut (R)', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inknotes_m12_geometry_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test(
      '6a. GeometryToolController.rotateByDegrees(45) and rotateByDegrees(90) advance angleDegrees accurately across full 360° wrap',
      () {
        final ctrl = GeometryToolController();
        addTearDown(ctrl.dispose);

        expect(ctrl.isVisible, isFalse);
        expect(ctrl.state.angleDegrees, closeTo(0.0, 1e-6));

        ctrl.rotateByDegrees(45.0);
        expect(ctrl.state.angleDegrees, closeTo(45.0, 1e-6));

        ctrl.rotateByDegrees(90.0);
        expect(ctrl.state.angleDegrees, closeTo(135.0, 1e-6));

        ctrl.rotateByDegrees(90.0);
        expect(ctrl.state.angleDegrees, closeTo(225.0, 1e-6));

        ctrl.rotateByDegrees(90.0);
        expect(ctrl.state.angleDegrees, closeTo(315.0, 1e-6));

        ctrl.rotateByDegrees(45.0);
        expect(ctrl.state.angleDegrees, closeTo(0.0, 1e-6));
      },
    );

    testWidgets(
      '6b. EditorScreen toolbar toggle, overlay quick controls (+45°, +90°, Protractor), shortcut R, Read-Only guard & ShortcutsHelpDialog',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapApp(const EditorScreen(), dirs: dirs),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(EditorScreen)),
        );
        final canvasView = tester.widget<PageCanvasView>(
          find.byType(PageCanvasView),
        );
        final geometryTool =
            canvasView.notebookController.currentPage.canvasController.geometryTool;

        // Zero overhead when hidden: overlay is not mounted initially.
        expect(geometryTool.isVisible, isFalse);
        expect(find.byKey(const Key('geometry_tool_overlay')), findsNothing);

        // First tap on toolbar ruler button shows the overlay.
        final rulerBtn = find.byKey(const Key('toolbar_ruler_button'));
        expect(rulerBtn, findsOneWidget);
        await tester.ensureVisible(rulerBtn);
        await tester.pumpAndSettle();
        await tester.tap(rulerBtn);
        await tester.pumpAndSettle();

        expect(geometryTool.isVisible, isTrue);
        expect(find.byKey(const Key('geometry_tool_overlay')), findsOneWidget);

        // Tap overlay +45° button -> angle becomes 45°.
        final rotate45Btn = find.byKey(const Key('geometry_rotate_45_button'));
        expect(rotate45Btn, findsOneWidget);
        await tester.tap(rotate45Btn);
        await tester.pumpAndSettle();
        expect(geometryTool.state.angleDegrees, closeTo(45.0, 1e-6));

        // Tap overlay +90° button -> angle becomes 135°.
        final rotate90Btn = find.byKey(const Key('geometry_rotate_90_button'));
        expect(rotate90Btn, findsOneWidget);
        await tester.tap(rotate90Btn);
        await tester.pumpAndSettle();
        expect(geometryTool.state.angleDegrees, closeTo(135.0, 1e-6));

        // Tap overlay Protractor button -> switches tool type to protractor.
        final protractorBtn = find.byKey(const Key('geometry_type_protractor'));
        expect(protractorBtn, findsOneWidget);
        await tester.tap(protractorBtn);
        await tester.pumpAndSettle();
        expect(geometryTool.state.type, GeometryToolType.protractor);

        // Second tap on toolbar ruler button hides the overlay.
        await tester.tap(rulerBtn);
        await tester.pumpAndSettle();
        expect(geometryTool.isVisible, isFalse);
        expect(find.byKey(const Key('geometry_tool_overlay')), findsNothing);

        // Shortcut 'R' toggles visibility on and off.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pumpAndSettle();
        expect(geometryTool.isVisible, isTrue);
        expect(find.byKey(const Key('geometry_tool_overlay')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pumpAndSettle();
        expect(geometryTool.isVisible, isFalse);
        expect(find.byKey(const Key('geometry_tool_overlay')), findsNothing);

        // In Read-Only mode, shortcut 'R' is suppressed.
        container.read(editorToolProvider.notifier).setReadOnlyMode(true);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pumpAndSettle();
        expect(geometryTool.isVisible, isFalse);
        expect(find.byKey(const Key('geometry_tool_overlay')), findsNothing);

        container.read(editorToolProvider.notifier).setReadOnlyMode(false);
        await tester.pumpAndSettle();

        // Open ShortcutsHelpDialog via '?' and verify localized Geometry Tool
        // label and 'R' keycap are displayed.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();

        final dialogFinder = find.byType(ShortcutsHelpDialog);
        expect(dialogFinder, findsOneWidget);
        final l10n = AppLocalizations.of(tester.element(dialogFinder))!;
        expect(find.text(l10n.shortcutGeometryTool), findsOneWidget);
        expect(
          find.descendant(of: dialogFinder, matching: find.text('R')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('shortcuts_help_close_button')));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '6c. EditorKeyboardShortcutsHandler fires keyR normally, blocks it in Read-Only mode, and suppresses it when EditableText has focus',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        var readOnly = false;
        var toggleCount = 0;
        late BuildContext capturedContext;

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) {
                capturedContext = context;
                return Scaffold(
                  body: Center(
                    child: TextField(focusNode: focusNode),
                  ),
                );
              },
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final handler = EditorKeyboardShortcutsHandler(
          getContext: () => capturedContext,
          isMounted: () => true,
          isReadOnly: () => readOnly,
          onSelectPenSlot: (_) {},
          onSelectToolMode: (_) {},
          onUndo: () {},
          onRedo: () {},
          onCopy: () {},
          onCut: () {},
          onPaste: () {},
          onDelete: () {},
          onEscape: () {},
          onPreviousPage: () {},
          onNextPage: () {},
          onToggleSearch: () {},
          onGoToPage: () {},
          onZoomIn: () {},
          onZoomOut: () {},
          onZoomReset: () {},
          onToggleZenMode: () {},
          onShowShortcutsHelp: () {},
          onToggleGeometryTool: () => toggleCount++,
          isControlPressed: () => false,
          isMetaPressed: () => false,
          isShiftPressed: () => false,
          isAltPressed: () => false,
        );

        const keyREvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyR,
          logicalKey: LogicalKeyboardKey.keyR,
          timeStamp: Duration.zero,
        );

        // Normal editor state -> fires onToggleGeometryTool.
        expect(handler.handleKeyEvent(keyREvent), isTrue);
        expect(toggleCount, 1);

        // Read-Only mode -> suppressed.
        readOnly = true;
        expect(handler.handleKeyEvent(keyREvent), isFalse);
        expect(toggleCount, 1);
        readOnly = false;

        // Focused EditableText (TextField) -> suppressed.
        focusNode.requestFocus();
        await tester.pump();
        expect(handler.handleKeyEvent(keyREvent), isFalse);
        expect(toggleCount, 1);
      },
    );
  });
}
