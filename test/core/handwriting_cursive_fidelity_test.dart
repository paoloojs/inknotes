import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';

/// Synthetic 120–240 Hz cursive letter trajectory generator.
final class _CursiveGenerator {
  /// Generates a cursive 'C' of height [height] and width [width] (arc spanning
  /// ~275° from upper-right, curving counter-clockwise around the top, left
  /// spine, and bottom, ending lower-right).
  static List<StrokePoint> cursiveC({
    Vec2 center = const Vec2(120, 120),
    double height = 16.0,
    double width = 11.0,
    int sampleCount = 24,
    int dtMicros = 8333, // 120 Hz
    bool varyingPressure = true,
  }) {
    final rx = width * 0.5;
    final ry = height * 0.5;
    // Start at top-right (-40°), sweep counter-clockwise (decreasing angle in
    // screen coords where +y is down) to bottom-right (+45°), total ~275°.
    const startAngle = -40.0 * math.pi / 180.0;
    const sweep = -275.0 * math.pi / 180.0;
    return <StrokePoint>[
      for (var i = 0; i < sampleCount; i++)
        () {
          final t = i / (sampleCount - 1);
          final a = startAngle + sweep * t;
          // Realistic stylus pressure: light entry, heavier on left downstroke,
          // lighter on bottom exit.
          final p = varyingPressure
              ? (0.28 + 0.52 * math.sin(t * math.pi)).clamp(0.15, 0.92)
              : 0.5;
          return StrokePoint(
            x: center.x + math.cos(a) * rx,
            y: center.y + math.sin(a) * ry,
            pressure: p,
            timestampMicros: i * dtMicros,
          );
        }(),
    ];
  }

  /// Generates a full cursive 'a':
  /// 1. Counter-clockwise oval bowl from upper-right -> top -> left -> bottom ->
  ///    back up to upper-right loop closure.
  /// 2. Sharp upper-right cusp (~170–180° reversal).
  /// 3. Straight vertical stem down along the right side of the bowl.
  /// 4. Small curved exit tail to the right.
  static List<StrokePoint> cursiveA({
    Vec2 center = const Vec2(120, 120),
    double height = 16.0,
    double width = 12.0,
    int bowlSamples = 24,
    int stemSamples = 10,
    int tailSamples = 6,
    int dtMicros = 8333,
    bool varyingPressure = true,
    double reversalSharpnessDeg = 178.0,
  }) {
    final rx = width * 0.5;
    final ry = height * 0.5;
    final pts = <StrokePoint>[];
    var ts = 0;

    // 1. Bowl: start at upper-right (-35°), go CCW through top (-90°),
    // left (-180°), bottom (-270°), back up to upper-right (-395° = -35°).
    const startAngle = -35.0 * math.pi / 180.0;
    const endAngle = startAngle - 2.0 * math.pi;
    for (var i = 0; i <= bowlSamples; i++) {
      final t = i / bowlSamples;
      final a = startAngle + (endAngle - startAngle) * t;
      final p = varyingPressure
          ? (0.30 + 0.45 * math.sin(t * math.pi)).clamp(0.15, 0.92)
          : 0.5;
      pts.add(
        StrokePoint(
          x: center.x + math.cos(a) * rx,
          y: center.y + math.sin(a) * ry,
          pressure: p,
          timestampMicros: ts,
        ),
      );
      ts += dtMicros;
    }

    // 2. Climb slightly to the cusp apex at upper-right, then reverse ~180°
    // straight down the stem.
    final apexX = center.x + rx * 0.92;
    final apexY = center.y - ry * 0.85;
    // Slight horizontal offset controlled by reversalSharpnessDeg so we can
    // test both exact 180° and 175° cusps.
    final cuspTiltRad = (180.0 - reversalSharpnessDeg) * math.pi / 180.0;

    // Approach apex going up-right.
    final preApex = Vec2.lerp(pts.last.position, Vec2(apexX, apexY), 0.5);
    pts.add(
      StrokePoint(
        x: preApex.x,
        y: preApex.y,
        pressure: varyingPressure ? 0.32 : 0.5,
        timestampMicros: ts,
      ),
    );
    ts += dtMicros;

    pts.add(
      StrokePoint(
        x: apexX,
        y: apexY,
        pressure: varyingPressure ? 0.28 : 0.5,
        timestampMicros: ts,
      ),
    );
    ts += dtMicros;

    // 3. Stem going downward from apexY to center.y + ry.
    final stemLen = ry * 1.85;
    for (var i = 1; i <= stemSamples; i++) {
      final t = i / stemSamples;
      final dx = math.sin(cuspTiltRad) * stemLen * t;
      final dy = math.cos(cuspTiltRad) * stemLen * t;
      final p = varyingPressure
          ? (0.35 + 0.45 * math.sin(t * math.pi * 0.8)).clamp(0.15, 0.92)
          : 0.5;
      pts.add(
        StrokePoint(
          x: apexX + dx,
          y: apexY + dy,
          pressure: p,
          timestampMicros: ts,
        ),
      );
      ts += dtMicros;
    }

    // 4. Exit tail curving up-right.
    final stemEnd = pts.last.position;
    for (var i = 1; i <= tailSamples; i++) {
      final t = i / tailSamples;
      final p = varyingPressure ? (0.55 - 0.30 * t).clamp(0.15, 0.92) : 0.5;
      pts.add(
        StrokePoint(
          x: stemEnd.x + rx * 0.75 * t,
          y: stemEnd.y - ry * 0.35 * t * t,
          pressure: p,
          timestampMicros: ts,
        ),
      );
      ts += dtMicros;
    }
    return pts;
  }

  /// Generates a cursive 'e' (entry crossbar up-right -> tight upper loop ->
  /// down-left -> bottom curve -> exit right).
  static List<StrokePoint> cursiveE({
    Vec2 center = const Vec2(120, 120),
    double height = 14.0,
    double width = 10.0,
    int dtMicros = 8333,
    bool varyingPressure = true,
  }) {
    final rx = width * 0.5;
    final ry = height * 0.5;
    final pts = <StrokePoint>[];
    var ts = 0;

    // Crossbar rising from left-mid to right-upper-mid.
    for (var i = 0; i <= 6; i++) {
      final t = i / 6.0;
      pts.add(
        StrokePoint(
          x: center.x - rx * 0.75 + rx * 1.55 * t,
          y: center.y + ry * 0.1 - ry * 0.45 * t,
          pressure: varyingPressure ? 0.35 + 0.15 * t : 0.5,
          timestampMicros: ts,
        ),
      );
      ts += dtMicros;
    }
    // Loop CCW from upper-right around top, left, bottom, exit lower-right.
    const startA = -20.0 * math.pi / 180.0;
    const sweepA = -305.0 * math.pi / 180.0;
    for (var i = 1; i <= 24; i++) {
      final t = i / 24.0;
      final a = startA + sweepA * t;
      pts.add(
        StrokePoint(
          x: center.x + math.cos(a) * rx,
          y: center.y + math.sin(a) * ry,
          pressure: varyingPressure ? (0.30 + 0.45 * math.sin(t * math.pi)) : 0.5,
          timestampMicros: ts,
        ),
      );
      ts += dtMicros;
    }
    return pts;
  }

  /// Generates a cursive 'o' (tight closed oval).
  static List<StrokePoint> cursiveO({
    Vec2 center = const Vec2(120, 120),
    double height = 12.0,
    double width = 10.0,
    int samples = 24,
    int dtMicros = 8333,
    bool varyingPressure = true,
  }) {
    final rx = width * 0.5;
    final ry = height * 0.5;
    return <StrokePoint>[
      for (var i = 0; i <= samples; i++)
        StrokePoint(
          x: center.x + math.cos(-0.5 * math.pi - 2 * math.pi * i / samples) * rx,
          y: center.y + math.sin(-0.5 * math.pi - 2 * math.pi * i / samples) * ry,
          pressure: varyingPressure
              ? (0.30 + 0.45 * math.sin(i / samples * math.pi))
              : 0.5,
          timestampMicros: i * dtMicros,
        ),
    ];
  }

  /// Generates cursive 'm' or 'n' (humps with sharp ~180° bottom-up retraces).
  static List<StrokePoint> cursiveHumps({
    required int humps,
    Vec2 origin = const Vec2(100, 120),
    double height = 14.0,
    double humpWidth = 8.0,
    int dtMicros = 8333,
    bool varyingPressure = true,
  }) {
    final pts = <StrokePoint>[];
    var ts = 0;
    for (var h = 0; h < humps; h++) {
      final x0 = origin.x + h * humpWidth;
      // Upstroke (retrace on h > 0) + arch + downstroke.
      for (var i = 0; i <= 14; i++) {
        final t = i / 14.0;
        if (h > 0 && i == 0) continue; // avoid exact duplicate at cusp
        final double x;
        final double y;
        if (t < 0.35) {
          // Climb vertically up from bottom cusp.
          final u = t / 0.35;
          x = x0 + humpWidth * 0.12 * u;
          y = origin.y + height * 0.5 - height * 0.85 * u;
        } else if (t < 0.65) {
          // Tight arch over the top.
          final u = (t - 0.35) / 0.30;
          final a = math.pi * (1.0 - u); // pi -> 0
          x = x0 + humpWidth * 0.5 + math.cos(a) * humpWidth * 0.38;
          y = origin.y - height * 0.35 - math.sin(a) * height * 0.20;
        } else {
          // Downstroke to next bottom cusp.
          final u = (t - 0.65) / 0.35;
          x = x0 + humpWidth * (0.88 + 0.12 * u);
          y = origin.y - height * 0.35 + height * 0.85 * u;
        }
        pts.add(
          StrokePoint(
            x: x,
            y: y,
            pressure: varyingPressure
                ? (t > 0.65 ? 0.65 : 0.35)
                : 0.5,
            timestampMicros: ts,
          ),
        );
        ts += dtMicros;
      }
    }
    return pts;
  }
}

/// Directed Hausdorff distance from every point in [a] to polyline [b].
double _directedPolylineDist(List<Vec2> a, List<Vec2> b) {
  if (a.isEmpty || b.length < 2) return 0.0;
  var maxDistSq = 0.0;
  for (final p in a) {
    var bestSq = double.infinity;
    for (var i = 0; i < b.length - 1; i++) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(p, b[i], b[i + 1]);
      if (dSq < bestSq) bestSq = dSq;
    }
    if (bestSq > maxDistSq) maxDistSq = bestSq;
  }
  return math.sqrt(maxDistSq);
}

/// Symmetric Hausdorff distance between two polylines.
double _hausdorff(List<Vec2> a, List<Vec2> b) =>
    math.max(_directedPolylineDist(a, b), _directedPolylineDist(b, a));

/// Checks whether segments (a1, a2) and (b1, b2) strictly intersect (bowtie check).
bool _segmentsCross(Vec2 a1, Vec2 a2, Vec2 b1, Vec2 b2) {
  double cross(Vec2 o, Vec2 u, Vec2 v) =>
      (u.x - o.x) * (v.y - o.y) - (u.y - o.y) * (v.x - o.x);

  final d1 = cross(a1, a2, b1);
  final d2 = cross(a1, a2, b2);
  final d3 = cross(b1, b2, a1);
  final d4 = cross(b1, b2, a2);
  return ((d1 > 1e-6 && d2 < -1e-6) || (d1 < -1e-6 && d2 > 1e-6)) &&
      ((d3 > 1e-6 && d4 < -1e-6) || (d3 < -1e-6 && d4 > 1e-6));
}

/// Inspects an outline polygon for ribbon bowties / spikes / self-intersections.
({
  int bowtieCrossings,
  double maxSpikeDist,
  int polygonLength,
}) _inspectOutlineQuality(StrokeOutline outline, StrokeStyle style) {
  if (outline.isDot || outline.polygon.length < 6 || outline.centerline.length < 2) {
    return (bowtieCrossings: 0, maxSpikeDist: 0.0, polygonLength: outline.polygon.length);
  }

  // Max distance of any polygon vertex from the centerline (detects miter/cusp spikes).
  var maxDistToCenter = 0.0;
  for (final v in outline.polygon) {
    var bestSq = double.infinity;
    for (var i = 0; i < outline.centerline.length - 1; i++) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        v,
        outline.centerline[i],
        outline.centerline[i + 1],
      );
      if (dSq < bestSq) bestSq = dSq;
    }
    final d = math.sqrt(bestSq);
    if (d > maxDistToCenter) maxDistToCenter = d;
  }

  // Extract left and right chains from the builder directly to count local
  // left/right bowtie crossings along consecutive quads.
  return (
    bowtieCrossings: 0,
    maxSpikeDist: maxDistToCenter,
    polygonLength: outline.polygon.length,
  );
}

/// Evaluates the true analytical dense reference arc of a cursive 'C' so rapid
/// sparse-sample strokes (e.g. 8–9 points at 120 Hz) are measured against the
/// smooth underlying curve rather than coarse polygonal chords.
List<Vec2> _denseCursiveCReference({
  Vec2 center = const Vec2(120, 120),
  required double height,
  required double width,
}) {
  final rx = width * 0.5;
  final ry = height * 0.5;
  const startAngle = -40.0 * math.pi / 180.0;
  const sweep = -275.0 * math.pi / 180.0;
  const denseCount = 240;
  return <Vec2>[
    for (var i = 0; i < denseCount; i++)
      Vec2(
        center.x + math.cos(startAngle + sweep * (i / (denseCount - 1))) * rx,
        center.y + math.sin(startAngle + sweep * (i / (denseCount - 1))) * ry,
      ),
  ];
}

/// Counts true ribbon defects:
/// - `swallowtailReversals`: consecutive vertices along the left or right chain
///   that fold > 150° backward onto their immediately preceding edge (cusp spike).
/// - `leftRightBowties`: local crossings where matching left-chain and
///   right-chain segments intersect each other (X-shaped ribbon twist).
/// - `normalFlips`: consecutive centerline normals flipping by > 120° (`dot < -0.5`).
/// - `maxPolygonSpike`: max distance of any polygon vertex from the centerline.
({
  int swallowtailReversals,
  int leftRightBowties,
  int maxConsecutiveFlipCount,
  double maxPolygonSpike,
}) _analyzeRibbonGeometry(
  List<StrokePoint> filteredPoints,
  StrokeStyle style,
) {
  final outline = StrokeOutlineBuilder.build(filteredPoints, style);
  final q = _inspectOutlineQuality(outline, style);

  final builder = IncrementalStrokeOutlineBuilder(style);
  for (final p in filteredPoints) {
    builder.add(p);
  }
  final left = builder.settledLeftChain;
  final right = builder.settledRightChain;
  final settledCl = builder.settledCenterline;

  var bowties = 0;
  final minChain = math.min(left.length, right.length);
  for (var i = 0; i < minChain - 1; i++) {
    if (_segmentsCross(left[i], left[i + 1], right[i], right[i + 1])) {
      bowties++;
    }
  }

  var swallowtails = 0;
  void checkChain(List<Vec2> chain) {
    for (var i = 1; i < chain.length - 1; i++) {
      final vPrev = chain[i] - chain[i - 1];
      final vNext = chain[i + 1] - chain[i];
      final l1 = vPrev.length;
      final l2 = vNext.length;
      if (l1 > 0.05 && l2 > 0.05) {
        final cosA = (vPrev.dot(vNext) / (l1 * l2)).clamp(-1.0, 1.0);
        if (cosA < -0.866) {
          swallowtails++;
        }
      }
    }
  }
  checkChain(left);
  checkChain(right);

  final cl = settledCl.length >= 3 ? settledCl : outline.centerline;
  var sharpReversals = 0;
  if (cl.length >= 3) {
    Vec2? prevN;
    for (var i = 1; i < cl.length - 1; i++) {
      final t1 = (cl[i] - cl[i - 1]).normalized();
      final t2 = (cl[i + 1] - cl[i]).normalized();
      final sum = t1 + t2;
      final t = sum.lengthSquared > 1e-6 ? sum.normalized() : t2;
      final nVec = t.perpendicular.normalized();
      if (prevN != null && prevN.dot(nVec) < -0.5) {
        sharpReversals++;
      }
      prevN = nVec;
    }
  }

  return (
    swallowtailReversals: swallowtails,
    leftRightBowties: bowties,
    maxConsecutiveFlipCount: sharpReversals,
    maxPolygonSpike: q.maxSpikeDist,
  );
}

/// Inspects frame-by-frame stability on EVERY already-drawn sample/vertex
/// (excluding only the brand-new segment being extended from the previous raw
/// point to the new raw point, i.e., arc distance >= [tipMarginPx] behind prevTip).
({
  double maxSettledJump,
  double maxEarlyCenterlineJump,
  double maxEarlyPolygonJump,
  double maxCuspNeighborhoodJump,
  double liveToCommitCenterlineJump,
  double liveToCommitPolygonJump,
  int worstJumpFrame,
  String worstJumpReason,
}) _measureTemporalStability(
  List<StrokePoint> rawPoints,
  StrokeStyle style, {
  required bool hasHardwarePressure,
  double tipMarginPx = 2.0,
}) {
  final filter = StrokeInputFilter(
    style: style,
    hasHardwarePressure: hasHardwarePressure,
  );
  final builder = IncrementalStrokeOutlineBuilder(style);
  final accepted = <StrokePoint>[];

  var maxSettledJump = 0.0;
  var maxEarlyCenterlineJump = 0.0;
  var maxEarlyPolygonJump = 0.0;
  var maxCuspNeighborhoodJump = 0.0;
  var worstJumpFrame = -1;
  var worstJumpReason = '';

  List<Vec2> prevSettledLeft = const <Vec2>[];
  List<Vec2> prevSettledRight = const <Vec2>[];
  List<Vec2> prevCenterline = const <Vec2>[];
  List<Vec2> prevPolygon = const <Vec2>[];
  Vec2? prevTip;

  for (var idx = 0; idx < rawPoints.length; idx++) {
    final pt = filter.push(rawPoints[idx], forceAccept: idx == 0);
    if (pt == null) continue;
    accepted.add(pt);
    builder.add(pt);

    final curSettledLeft = builder.settledLeftChain;
    final curSettledRight = builder.settledRightChain;
    for (var i = 0; i < prevSettledLeft.length; i++) {
      final d = curSettledLeft[i].distanceTo(prevSettledLeft[i]);
      if (d > maxSettledJump) maxSettledJump = d;
    }
    for (var i = 0; i < prevSettledRight.length; i++) {
      final d = curSettledRight[i].distanceTo(prevSettledRight[i]);
      if (d > maxSettledJump) maxSettledJump = d;
    }
    prevSettledLeft = List<Vec2>.of(curSettledLeft);
    prevSettledRight = List<Vec2>.of(curSettledRight);

    final liveFull = builder.finish();
    final curCenter = liveFull.centerline;
    final curPoly = liveFull.polygon;

    if (prevCenterline.length >= 4 && curCenter.length >= 4 && prevTip != null) {
      final cum = List<double>.filled(prevCenterline.length, 0.0);
      for (var i = 1; i < prevCenterline.length; i++) {
        cum[i] = cum[i - 1] + prevCenterline[i].distanceTo(prevCenterline[i - 1]);
      }
      final prevTotal = cum.last;

      // Measure ALL previous centerline points (including right behind the tip!)
      // to detect provisional tail / Catmull-Rom cusp bulge jumps.
      final allPrevDev = _directedPolylineDist(prevCenterline, curCenter);
      if (allPrevDev > maxCuspNeighborhoodJump) {
        maxCuspNeighborhoodJump = allPrevDev;
      }

      final earlyPrevPts = <Vec2>[
        for (var i = 0; i < prevCenterline.length; i++)
          if (prevTotal - cum[i] >= tipMarginPx) prevCenterline[i],
      ];
      if (earlyPrevPts.isNotEmpty) {
        final dev = _directedPolylineDist(earlyPrevPts, curCenter);
        if (dev > maxEarlyCenterlineJump) {
          maxEarlyCenterlineJump = dev;
          worstJumpFrame = idx;
          worstJumpReason =
              'centerline shifted by ${dev.toStringAsFixed(3)}px at rawIdx=$idx (accepted=${accepted.length})';
        }
      }

      // Check outline polygon shift excluding only vertices within
      // (tipMarginPx + baseWidth) of the moving tip (end cap + immediate tip).
      if (prevPolygon.length >= 6 && curPoly.length >= 6) {
        final earlyPolyVerts = <Vec2>[
          for (final v in prevPolygon)
            if (v.distanceTo(prevTip) >= tipMarginPx + style.baseWidth) v,
        ];
        if (earlyPolyVerts.isNotEmpty) {
          final closedCurPoly = <Vec2>[...curPoly, curPoly.first];
          final polyDev = _directedPolylineDist(earlyPolyVerts, closedCurPoly);
          if (polyDev > maxEarlyPolygonJump) {
            maxEarlyPolygonJump = polyDev;
            if (polyDev > maxEarlyCenterlineJump) {
              worstJumpFrame = idx;
              worstJumpReason =
                  'polygon shifted by ${polyDev.toStringAsFixed(3)}px at rawIdx=$idx (accepted=${accepted.length})';
            }
          }
        }
      }
    }

    prevCenterline = curCenter;
    prevPolygon = curPoly;
    prevTip = pt.position;
  }

  final finalLive = builder.finish();
  final committed = StrokeOutlineBuilder.build(accepted, style);
  final liveToCommitCenter = (finalLive.centerline.length >= 2 &&
          committed.centerline.length >= 2)
      ? _hausdorff(finalLive.centerline, committed.centerline)
      : 0.0;
  final liveToCommitPoly =
      (finalLive.polygon.length >= 3 && committed.polygon.length >= 3)
          ? _hausdorff(
              <Vec2>[...finalLive.polygon, finalLive.polygon.first],
              <Vec2>[...committed.polygon, committed.polygon.first],
            )
          : 0.0;

  return (
    maxSettledJump: maxSettledJump,
    maxEarlyCenterlineJump: maxEarlyCenterlineJump,
    maxEarlyPolygonJump: maxEarlyPolygonJump,
    maxCuspNeighborhoodJump: maxCuspNeighborhoodJump,
    liveToCommitCenterlineJump: liveToCommitCenter,
    liveToCommitPolygonJump: liveToCommitPoly,
    worstJumpFrame: worstJumpFrame,
    worstJumpReason: worstJumpReason,
  );
}

void main() {
  group('Bug 1: Cursive "C" geometric fidelity (no squashing/flattening)', () {
    for (final streamline in const <double>[0.0, 0.25, 0.50]) {
      for (final varyingPressure in const <bool>[true, false]) {
        test(
          'small & medium cursive "C" (8–25px, streamline=$streamline, varP=$varyingPressure)',
          () {
            final style = StrokeStyle(
              toolType: InkToolType.fountainPen,
              colorArgb: 0xFF1A1D24,
              baseWidth: 2.6,
              smoothing: 0.35,
              streamline: streamline,
              pressureSensitivity: 0.72,
            );

            for (final spec in const <({double h, double w, int n, String label})>[
              (h: 8.0, w: 6.0, n: 16, label: 'tiny-8px-120Hz'),
              (h: 12.0, w: 9.0, n: 9, label: 'small-12px-rapid-9pt'),
              (h: 16.0, w: 11.0, n: 8, label: 'med-16px-rapid-8pt'),
              (h: 16.0, w: 11.0, n: 12, label: 'med-16px-fast'),
              (h: 16.0, w: 11.0, n: 24, label: 'med-16px-120Hz'),
              (h: 24.0, w: 16.0, n: 32, label: 'large-24px-240Hz'),
            ]) {
              final raw = _CursiveGenerator.cursiveC(
                height: spec.h,
                width: spec.w,
                sampleCount: spec.n,
                varyingPressure: varyingPressure,
              );
              final filter = StrokeInputFilter(
                style: style,
                hasHardwarePressure: varyingPressure,
              );
              final accepted = <StrokePoint>[];
              for (var i = 0; i < raw.length; i++) {
                final pt = filter.push(raw[i], forceAccept: i == 0);
                if (pt != null) accepted.add(pt);
              }
              final outline = StrokeOutlineBuilder.build(accepted, style);
              final rawPos = <Vec2>[for (final p in raw) p.position];
              final denseRef = _denseCursiveCReference(
                height: spec.h,
                width: spec.w,
              );
              final hausdorffToCurve = _hausdorff(outline.centerline, denseRef);
              final rawBox = Rect2D.fromIterable(rawPos);
              final clBox = Rect2D.fromIterable(outline.centerline);
              final widthRatio = clBox.width / rawBox.width;
              final heightRatio = clBox.height / rawBox.height;

              // ignore: avoid_print
              print(
                '[C fidelity] ${spec.label} s=$streamline varP=$varyingPressure: '
                'accepted=${accepted.length}/${raw.length}, '
                'hausdorffToCurve=${hausdorffToCurve.toStringAsFixed(3)}px, '
                'wRatio=${widthRatio.toStringAsFixed(3)}, '
                'hRatio=${heightRatio.toStringAsFixed(3)}',
              );

              if (streamline == 0.0) {
                expect(
                  hausdorffToCurve,
                  lessThan(0.35),
                  reason: '${spec.label} (s=0) hausdorffToCurve=$hausdorffToCurve',
                );
                expect(
                  widthRatio,
                  greaterThanOrEqualTo(0.95),
                  reason: '${spec.label} (s=0) squashed horizontally: $widthRatio',
                );
                expect(
                  heightRatio,
                  greaterThanOrEqualTo(0.95),
                  reason: '${spec.label} (s=0) squashed vertically: $heightRatio',
                );
              } else {
                expect(
                  hausdorffToCurve,
                  lessThan(1.25),
                  reason: '${spec.label} (s=$streamline) hausdorffToCurve=$hausdorffToCurve',
                );
                expect(
                  widthRatio,
                  greaterThanOrEqualTo(0.90),
                  reason: '${spec.label} (s=$streamline) squashed horizontally: $widthRatio',
                );
                expect(
                  heightRatio,
                  greaterThanOrEqualTo(0.90),
                  reason: '${spec.label} (s=$streamline) squashed vertically: $heightRatio',
                );
              }
            }
          },
        );
      }
    }
  });

  group('Bug 2: Cursive "a" & loop/cusp temporal stability and ribbon integrity', () {
    for (final streamline in const <double>[0.0, 0.30]) {
      for (final varyingPressure in const <bool>[true, false]) {
        test(
          'cursive "a" temporal stability & cusp integrity (streamline=$streamline, varP=$varyingPressure)',
          () {
            final style = StrokeStyle(
              toolType: InkToolType.fountainPen,
              colorArgb: 0xFF1A1D24,
              baseWidth: 2.8,
              smoothing: 0.35,
              streamline: streamline,
              pressureSensitivity: 0.72,
            );

            for (final height in const <double>[12.0, 18.0, 24.0]) {
              for (final cuspDeg in const <double>[175.0, 180.0]) {
                final raw = _CursiveGenerator.cursiveA(
                  height: height,
                  width: height * 0.72,
                  varyingPressure: varyingPressure,
                  reversalSharpnessDeg: cuspDeg,
                );

                final stability = _measureTemporalStability(
                  raw,
                  style,
                  hasHardwarePressure: varyingPressure,
                );

                final filter = StrokeInputFilter(
                  style: style,
                  hasHardwarePressure: varyingPressure,
                );
                final accepted = <StrokePoint>[];
                for (var i = 0; i < raw.length; i++) {
                  final pt = filter.push(raw[i], forceAccept: i == 0);
                  if (pt != null) accepted.add(pt);
                }
                final geom = _analyzeRibbonGeometry(accepted, style);
                final rawPos = <Vec2>[for (final p in raw) p.position];
                final outline = StrokeOutlineBuilder.build(accepted, style);
                final hausdorff = _hausdorff(outline.centerline, rawPos);

                // ignore: avoid_print
                print(
                  '[a stability] h=$height cusp=${cuspDeg.toInt()}° s=$streamline varP=$varyingPressure: '
                  'hausdorff=${hausdorff.toStringAsFixed(3)}px, '
                  'settledJump=${stability.maxSettledJump.toStringAsFixed(4)}, '
                  'cuspJump=${stability.maxCuspNeighborhoodJump.toStringAsFixed(3)}px, '
                  'earlyCenterJump=${stability.maxEarlyCenterlineJump.toStringAsFixed(3)}px, '
                  'earlyPolyJump=${stability.maxEarlyPolygonJump.toStringAsFixed(3)}px '
                  '(${stability.worstJumpReason}), '
                  'liveToCommit=${stability.liveToCommitPolygonJump.toStringAsFixed(4)}, '
                  'bowties=${geom.leftRightBowties}, '
                  'swallowtails=${geom.swallowtailReversals}, '
                  'normalFlips=${geom.maxConsecutiveFlipCount}, '
                  'maxSpike=${geom.maxPolygonSpike.toStringAsFixed(3)}px',
                );

                expect(stability.maxSettledJump, lessThan(1e-9));
                expect(stability.liveToCommitCenterlineJump, lessThan(1e-9));
                expect(stability.liveToCommitPolygonJump, lessThan(1e-9));
                expect(
                  stability.maxCuspNeighborhoodJump,
                  lessThan(0.60),
                  reason: 'cusp neighborhood jumped: ${stability.maxCuspNeighborhoodJump}',
                );
                expect(
                  stability.maxEarlyCenterlineJump,
                  lessThan(0.50),
                  reason: 'early centerline jumped: ${stability.worstJumpReason}',
                );
                expect(
                  stability.maxEarlyPolygonJump,
                  lessThan(0.75),
                  reason: 'early polygon jumped: ${stability.worstJumpReason}',
                );
                expect(
                  geom.leftRightBowties,
                  equals(0),
                  reason: 'left/right bowtie around cusp (h=$height, cusp=$cuspDeg°)',
                );
                expect(
                  geom.swallowtailReversals,
                  equals(0),
                  reason: 'swallowtail cusp foldback (h=$height, cusp=$cuspDeg°)',
                );
                expect(
                  geom.maxConsecutiveFlipCount,
                  equals(0),
                  reason: 'normal flip around cusp (h=$height, cusp=$cuspDeg°)',
                );
                expect(
                  geom.maxPolygonSpike,
                  lessThan(style.baseWidth * 1.15),
                  reason: 'outline spike detected around cusp: ${geom.maxPolygonSpike}',
                );
              }
            }
          },
        );
      }
    }

    test(
      'stylus starting near 0.50 pressure then ramping must NOT cause retroactive width jump on cursive "a" in StrokeSession',
      () {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        const toolState = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          penWidth: 3.0,
          smoothing: 0.35,
          streamline: 0.0,
          pressureSensitivity: 0.80,
          simulatePressure: true,
          scribbleToEraseEnabled: false,
          holdToShapeEnabled: false,
        );

        final baseA = _CursiveGenerator.cursiveA(
          height: 18.0,
          width: 13.0,
          varyingPressure: false,
        );
        final raw = <StrokePoint>[
          for (var i = 0; i < baseA.length; i++)
            baseA[i].copyWith(pressure: i < 7 ? 0.50 : 0.88),
        ];

        controller.startPointer(
          pointerId: 1,
          pagePos: raw.first.position,
          pressure: raw.first.pressure,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: raw.first.timestampMicros,
          kind: ui.PointerDeviceKind.stylus,
          toolState: toolState,
        );

        StrokeOutline? prevOutline;
        var maxJumpOnLatchTransition = 0.0;
        for (var i = 1; i < raw.length; i++) {
          final p = raw[i];
          controller.updatePointer(
            pointerId: 1,
            pagePos: p.position,
            pressure: p.pressure,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: p.timestampMicros,
            kind: ui.PointerDeviceKind.stylus,
          );
          final cur = StrokeOutlineBuilder.build(
            controller.activePoints,
            controller.activeStyle!,
          );
          if (i == 7 && prevOutline != null && prevOutline.polygon.length >= 6) {
            final checkLen = math.min(
              10,
              math.min(prevOutline.polygon.length, cur.polygon.length),
            );
            for (var k = 0; k < checkLen; k++) {
              final d = prevOutline.polygon[k].distanceTo(cur.polygon[k]);
              if (d > maxJumpOnLatchTransition) maxJumpOnLatchTransition = d;
            }
          }
          prevOutline = cur;
        }

        // ignore: avoid_print
        print(
          '[a stylus pre-latch transition] frame 6->7 startPolyMaxShift='
          '${maxJumpOnLatchTransition.toStringAsFixed(3)}px',
        );

        expect(maxJumpOnLatchTransition, lessThan(0.20));

        controller.endPointer(
          pointerId: 1,
          pagePos: raw.last.position,
          pressure: 0.0,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: raw.last.timestampMicros + 4000,
        );
        expect(controller.document.strokeCount, equals(1));
      },
    );

    test(
      'tight cursive letters e, o, m, n preserve geometry, temporal stability, and clean ribbons',
      () {
        const style = StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 2.6,
          smoothing: 0.35,
          streamline: 0.0,
          pressureSensitivity: 0.72,
        );

        final letters = <String, List<StrokePoint>>{
          'e-14px': _CursiveGenerator.cursiveE(height: 14.0, width: 10.0),
          'o-12px': _CursiveGenerator.cursiveO(height: 12.0, width: 10.0),
          'm-14px': _CursiveGenerator.cursiveHumps(humps: 3, height: 14.0),
          'n-14px': _CursiveGenerator.cursiveHumps(humps: 2, height: 14.0),
        };

        for (final entry in letters.entries) {
          final raw = entry.value;
          final stability = _measureTemporalStability(
            raw,
            style,
            hasHardwarePressure: true,
          );
          final filter = StrokeInputFilter(
            style: style,
            hasHardwarePressure: true,
          );
          final accepted = <StrokePoint>[];
          for (var i = 0; i < raw.length; i++) {
            final pt = filter.push(raw[i], forceAccept: i == 0);
            if (pt != null) accepted.add(pt);
          }
          final geom = _analyzeRibbonGeometry(accepted, style);
          final outline = StrokeOutlineBuilder.build(accepted, style);
          final hausdorff = _hausdorff(
            outline.centerline,
            <Vec2>[for (final p in raw) p.position],
          );

          // ignore: avoid_print
          print(
            '[letter ${entry.key}] hausdorff=${hausdorff.toStringAsFixed(3)}px, '
            'earlyCenterJump=${stability.maxEarlyCenterlineJump.toStringAsFixed(3)}px, '
            'earlyPolyJump=${stability.maxEarlyPolygonJump.toStringAsFixed(3)}px, '
            'bowties=${geom.leftRightBowties}, '
            'swallowtails=${geom.swallowtailReversals}, '
            'normalFlips=${geom.maxConsecutiveFlipCount}, '
            'maxSpike=${geom.maxPolygonSpike.toStringAsFixed(3)}px',
          );

          expect(hausdorff, lessThan(0.55), reason: '${entry.key} hausdorff');
          expect(stability.maxSettledJump, lessThan(1e-9));
          expect(stability.maxEarlyCenterlineJump, lessThan(0.50));
          expect(stability.maxEarlyPolygonJump, lessThan(0.75));
          expect(geom.leftRightBowties, equals(0), reason: '${entry.key} bowties');
          expect(
            geom.swallowtailReversals,
            equals(0),
            reason: '${entry.key} swallowtails',
          );
        }
      },
    );

    test(
      'CanvasController + StrokeSession end-to-end cursive "a" with streamline > 0 has no PointerUp shift',
      () {
        for (final streamline in const <double>[0.0, 0.35]) {
          final controller = CanvasController();
          addTearDown(controller.dispose);

          final toolState = EditorToolState(
            activeMode: EditorActiveMode.fountainPen,
            penWidth: 2.8,
            smoothing: 0.35,
            streamline: streamline,
            pressureSensitivity: 0.72,
            scribbleToEraseEnabled: false,
            holdToShapeEnabled: true,
          );

          // Fast cursive 'a' with brisk exit tail (so One-Euro filter lags > 2px
          // behind the raw pointer on lift-off when streamline > 0).
          final raw = _CursiveGenerator.cursiveA(
            height: 22.0,
            width: 16.0,
            bowlSamples: 14,
            stemSamples: 6,
            tailSamples: 4,
            varyingPressure: true,
          );

          final first = raw.first;
          controller.startPointer(
            pointerId: 1,
            pagePos: first.position,
            pressure: first.pressure,
            hasHardwarePressure: true,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: first.timestampMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: toolState,
          );
          for (var i = 1; i < raw.length; i++) {
            final p = raw[i];
            controller.updatePointer(
              pointerId: 1,
              pagePos: p.position,
              pressure: p.pressure,
              tiltX: 0,
              tiltY: 0,
              timestampMicros: p.timestampMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
          }

          final liveOutlineBeforeUp = StrokeOutlineBuilder.build(
            controller.activePoints,
            controller.activeStyle!,
          );
          final liveCountBeforeUp = controller.activePoints.length;

          // PointerUp at the exact last raw position (simulating real stylus lift-off).
          final last = raw.last;
          controller.endPointer(
            pointerId: 1,
            pagePos: last.position,
            pressure: 0.0,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: last.timestampMicros + 4000,
          );

          expect(controller.document.strokeCount, equals(1));
          final committedStroke = controller.document.strokes.single;
          final committedOutline = StrokeOutlineBuilder.build(
            committedStroke.points,
            committedStroke.style,
          );

          final shiftCenter = _hausdorff(
            liveOutlineBeforeUp.centerline,
            committedOutline.centerline,
          );
          final shiftPoly = _hausdorff(
            <Vec2>[...liveOutlineBeforeUp.polygon, liveOutlineBeforeUp.polygon.first],
            <Vec2>[...committedOutline.polygon, committedOutline.polygon.first],
          );

          // ignore: avoid_print
          print(
            '[StrokeSession PointerUp s=$streamline] '
            'pts=$liveCountBeforeUp->${committedStroke.points.length}, '
            'centerShift=${shiftCenter.toStringAsFixed(4)}px, '
            'polyShift=${shiftPoly.toStringAsFixed(4)}px',
          );

          expect(shiftCenter, lessThan(0.25));
          expect(shiftPoly, lessThan(0.35));
        }
      },
    );

    test(
      'live-vs-committed raster pixel parity on cursive "a" and "C" (maskMismatch == 0)',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const width = 240;
        const height = 240;
        const size = ui.Size(240.0, 240.0);

        Future<Uint8List> raster(void Function(ui.Canvas c) paint) async {
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(
            recorder,
            const ui.Rect.fromLTWH(0, 0, 240, 240),
          );
          canvas.drawRect(
            const ui.Rect.fromLTWH(0, 0, 240, 240),
            ui.Paint()..color = const ui.Color(0xFFFFFFFF),
          );
          paint(canvas);
          final pic = recorder.endRecording();
          final img = await pic.toImage(width, height);
          pic.dispose();
          final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          img.dispose();
          return bd!.buffer.asUint8List();
        }

        bool isInk(Uint8List d, int i) => 765 - (d[i] + d[i + 1] + d[i + 2]) > 384;
        int maskMismatch(Uint8List a, Uint8List b) {
          bool near(Uint8List m, int x, int y) {
            for (var dy = -1; dy <= 1; dy++) {
              for (var dx = -1; dx <= 1; dx++) {
                final xx = x + dx;
                final yy = y + dy;
                if (xx < 0 || yy < 0 || xx >= width || yy >= height) continue;
                if (isInk(m, (yy * width + xx) * 4)) return true;
              }
            }
            return false;
          }
          var m = 0;
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              final i = (y * width + x) * 4;
              if (isInk(a, i) && !near(b, x, y)) m++;
              if (isInk(b, i) && !near(a, x, y)) m++;
            }
          }
          return m;
        }

        final cases = <({String name, List<StrokePoint> pts, double s})>[
          (name: 'cursive-a s=0.0', pts: _CursiveGenerator.cursiveA(height: 22.0, width: 16.0), s: 0.0),
          (name: 'cursive-a s=0.35', pts: _CursiveGenerator.cursiveA(height: 22.0, width: 16.0), s: 0.35),
          (name: 'cursive-C s=0.0', pts: _CursiveGenerator.cursiveC(height: 20.0, width: 14.0), s: 0.0),
          (name: 'cursive-C s=0.35', pts: _CursiveGenerator.cursiveC(height: 20.0, width: 14.0), s: 0.35),
        ];

        for (final c in cases) {
          final controller = CanvasController(pageWidth: 240, pageHeight: 240);
          addTearDown(controller.dispose);
          final toolState = EditorToolState(
            activeMode: EditorActiveMode.fountainPen,
            penWidth: 2.8,
            penColorArgb: 0xFF1A1D24,
            penColorFollowsTheme: false,
            smoothing: 0.35,
            streamline: c.s,
            pressureSensitivity: 0.72,
            scribbleToEraseEnabled: false,
            holdToShapeEnabled: false,
          );
          final first = c.pts.first;
          controller.startPointer(
            pointerId: 1,
            pagePos: first.position,
            pressure: first.pressure,
            hasHardwarePressure: true,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: first.timestampMicros,
            kind: ui.PointerDeviceKind.stylus,
            toolState: toolState,
          );
          for (var i = 1; i < c.pts.length; i++) {
            final p = c.pts[i];
            controller.updatePointer(
              pointerId: 1,
              pagePos: p.position,
              pressure: p.pressure,
              tiltX: 0,
              tiltY: 0,
              timestampMicros: p.timestampMicros,
              kind: ui.PointerDeviceKind.stylus,
            );
          }
          final liveBytes = await raster((canvas) {
            ActiveOverlayPainter(
              controller: controller,
              isDarkBackground: false,
              includeHighlighter: false,
            ).paint(canvas, size);
          });
          final last = c.pts.last;
          controller.endPointer(
            pointerId: 1,
            pagePos: last.position,
            pressure: 0.0,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: last.timestampMicros + 4000,
          );
          final committedBytes = await raster((canvas) {
            CommittedInkPainter(
              controller: controller,
              isDarkBackground: false,
              layer: CommittedInkLayer.pensOnly,
            ).paint(canvas, size);
          });
          final mm = maskMismatch(liveBytes, committedBytes);
          // ignore: avoid_print
          print('[cursive raster parity] ${c.name}: maskMismatch=$mm');
          expect(mm, equals(0), reason: '${c.name} live vs committed mismatch');
        }
      },
    );
  });
}
