// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'geometry.dart';
import 'stroke_style.dart';

/// Pure-Dart vector ribbon output for non-round highlighter tips (`chisel` and
/// `rectangle`), shared identically by Flutter Canvas rendering and vector PDF
/// export (`PdfStrokeRenderer`).
///
/// Each entry in [polygons] is a guaranteed finite, non-degenerate closed
/// convex polygon (`length >= 3`) suitable for filling with `PathFillType.nonZero`.
final class HighlighterTipRibbon {
  const HighlighterTipRibbon({required this.polygons});

  static const HighlighterTipRibbon empty = HighlighterTipRibbon(
    polygons: <List<Vec2>>[],
  );

  final List<List<Vec2>> polygons;

  bool get isEmpty => polygons.isEmpty;
}

/// Pure-Dart geometric builder for [HighlighterTip.chisel] (`22°`) and
/// [HighlighterTip.rectangle] highlighter ribbons.
///
/// Leaves [HighlighterTip.round] untouched (handled by the existing centerline
/// stroke path) and produces finite, self-intersection-free convex polygons
/// across 1-point taps, 2-point segments, straight lines, and tight curves.
abstract final class HighlighterTipGeometry {
  /// Chisel marker nib angle in degrees (`22°` tilted from vertical).
  static const double chiselAngleDegrees = 22.0;
  static const double _chiselAngleRadians =
      chiselAngleDegrees * math.pi / 180.0;

  /// Fixed nib edge half-axis unit vector tilted 22° from vertical:
  /// produces crisp 22°-beveled start/end caps on horizontal highlights and a
  /// slender calligraphic profile on vertical strokes.
  static final double _chiselEdgeX = math.sin(_chiselAngleRadians);
  static final double _chiselEdgeY = -math.cos(_chiselAngleRadians);

  /// Unit normal perpendicular to the chisel nib edge.
  static final double _chiselNormalX = -_chiselEdgeY; // cos(22°)
  static final double _chiselNormalY = _chiselEdgeX; // sin(22°)

  /// Ratio of chisel nib physical thickness to nib width.
  static const double _chiselThicknessRatio = 0.22;

  /// Ratio of single-tap rectangle width to nib width.
  static const double _rectangleTapAspect = 0.45;

  /// Maximum chord step (in logical points) when sampling smooth midpoint
  /// Bézier curves into ribbon segments.
  static const double _maxCurveSubdivisionStep = 6.0;

  /// Builds a [HighlighterTipRibbon] for [centerline] with stroke [width] and
  /// [tip] (`HighlighterTip.chisel` or `HighlighterTip.rectangle`).
  ///
  /// Returns [HighlighterTipRibbon.empty] when [centerline] is empty, [width]
  /// is non-positive/non-finite, or [tip] is [HighlighterTip.round].
  static HighlighterTipRibbon buildRibbon(
    List<Vec2> centerline, {
    required double width,
    required HighlighterTip tip,
  }) {
    if (tip == HighlighterTip.round ||
        centerline.isEmpty ||
        !width.isFinite ||
        width <= 0.0) {
      return HighlighterTipRibbon.empty;
    }

    final clean = _sanitizeAndDeduplicate(centerline);
    if (clean.isEmpty) return HighlighterTipRibbon.empty;

    return switch (tip) {
      HighlighterTip.chisel => _buildChiselRibbon(clean, width),
      HighlighterTip.rectangle => _buildRectangleRibbon(clean, width),
      HighlighterTip.round => HighlighterTipRibbon.empty,
    };
  }

  /// Builds the 4-vertex CCW chisel nib quad centered at [center].
  static List<Vec2> chiselNibQuad(Vec2 center, double width) {
    final halfW = width * 0.5;
    final halfT = math.max(0.85, width * _chiselThicknessRatio * 0.5);
    final ex = _chiselEdgeX * halfW;
    final ey = _chiselEdgeY * halfW;
    final nx = _chiselNormalX * halfT;
    final ny = _chiselNormalY * halfT;

    // CCW in math / consistent winding in screen space:
    // (+e +n), (-e +n), (-e -n), (+e -n)
    return <Vec2>[
      Vec2(center.x + ex + nx, center.y + ey + ny),
      Vec2(center.x - ex + nx, center.y - ey + ny),
      Vec2(center.x - ex - nx, center.y - ey - ny),
      Vec2(center.x + ex - nx, center.y + ey - ny),
    ];
  }

  static HighlighterTipRibbon _buildChiselRibbon(List<Vec2> pts, double width) {
    if (pts.length == 1) {
      return HighlighterTipRibbon(
        polygons: <List<Vec2>>[chiselNibQuad(pts.first, width)],
      );
    }

    final sampled = _sampleSmoothCenterline(pts);
    final halfW = width * 0.5;
    final halfT = math.max(0.85, width * _chiselThicknessRatio * 0.5);
    final ex = _chiselEdgeX * halfW;
    final ey = _chiselEdgeY * halfW;
    final nx = _chiselNormalX * halfT;
    final ny = _chiselNormalY * halfT;

    // Local 4 nib corners in cyclic order (edges 0->1, 1->2, 2->3, 3->0):
    final offsets = <Vec2>[
      Vec2(ex + nx, ey + ny),
      Vec2(-ex + nx, -ey + ny),
      Vec2(-ex - nx, -ey - ny),
      Vec2(ex - nx, ey - ny),
    ];
    // Outward edge normals matching offsets[k] -> offsets[(k+1)%4]:
    // edge 0->1: along -e -> outward normal +n
    // edge 1->2: along -n -> outward normal -e
    // edge 2->3: along +e -> outward normal -n
    // edge 3->0: along +n -> outward normal +e
    final edgeNormals = <Vec2>[
      Vec2(_chiselNormalX, _chiselNormalY),
      Vec2(-_chiselEdgeX, -_chiselEdgeY),
      Vec2(-_chiselNormalX, -_chiselNormalY),
      Vec2(_chiselEdgeX, _chiselEdgeY),
    ];

    final polygons = <List<Vec2>>[];
    for (var i = 0; i < sampled.length - 1; i++) {
      final a = sampled[i];
      final b = sampled[i + 1];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      if (dx * dx + dy * dy <= 1e-9) continue;

      final poly = _sweptConvexQuadHull(a, b, dx, dy, offsets, edgeNormals);
      if (poly.length >= 3) {
        polygons.add(poly);
      }
    }

    if (polygons.isEmpty) {
      return HighlighterTipRibbon(
        polygons: <List<Vec2>>[chiselNibQuad(sampled.first, width)],
      );
    }
    return HighlighterTipRibbon(polygons: polygons);
  }

  /// Computes the exact convex hull of `Q(a) ∪ Q(b)` for a fixed 4-vertex
  /// parallelogram nib [offsets] translated by `(dx, dy) = b - a` in O(1).
  static List<Vec2> _sweptConvexQuadHull(
    Vec2 a,
    Vec2 b,
    double dx,
    double dy,
    List<Vec2> offsets,
    List<Vec2> edgeNormals,
  ) {
    final f0 = edgeNormals[0].x * dx + edgeNormals[0].y * dy > 1e-10;
    final f1 = edgeNormals[1].x * dx + edgeNormals[1].y * dy > 1e-10;
    final f2 = edgeNormals[2].x * dx + edgeNormals[2].y * dy > 1e-10;
    final f3 = edgeNormals[3].x * dx + edgeNormals[3].y * dy > 1e-10;

    final hull = <Vec2>[];
    void addUnique(Vec2 p) {
      if (hull.isEmpty || hull.last.distanceSquaredTo(p) > 1e-8) {
        hull.add(p);
      }
    }

    bool fwd(int k) => switch (k) {
      0 => f0,
      1 => f1,
      2 => f2,
      _ => f3,
    };

    for (var k = 0; k < 4; k++) {
      final prevFwd = fwd((k + 3) & 3);
      final currFwd = fwd(k);
      final off = offsets[k];
      final atA = Vec2(a.x + off.x, a.y + off.y);
      final atB = Vec2(b.x + off.x, b.y + off.y);

      if (!prevFwd && currFwd) {
        addUnique(atA);
        addUnique(atB);
      } else if (prevFwd && currFwd) {
        addUnique(atB);
      } else if (prevFwd && !currFwd) {
        addUnique(atB);
        addUnique(atA);
      } else {
        addUnique(atA);
      }
    }

    if (hull.length > 2 && hull.first.distanceSquaredTo(hull.last) <= 1e-8) {
      hull.removeLast();
    }
    return hull;
  }

  static HighlighterTipRibbon _buildRectangleRibbon(
    List<Vec2> pts,
    double width,
  ) {
    final halfW = width * 0.5;
    if (pts.length == 1) {
      final c = pts.first;
      final halfTapW = math.max(1.0, width * _rectangleTapAspect * 0.5);
      return HighlighterTipRibbon(
        polygons: <List<Vec2>>[
          <Vec2>[
            Vec2(c.x - halfTapW, c.y - halfW),
            Vec2(c.x + halfTapW, c.y - halfW),
            Vec2(c.x + halfTapW, c.y + halfW),
            Vec2(c.x - halfTapW, c.y + halfW),
          ],
        ],
      );
    }

    final sampled = _sampleSmoothCenterline(pts);
    final polygons = <List<Vec2>>[];

    Vec2? prevNormal;
    Vec2? prevDir;

    for (var i = 0; i < sampled.length - 1; i++) {
      final a = sampled[i];
      final b = sampled[i + 1];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (!len.isFinite || len <= 1e-6) continue;

      final ux = dx / len;
      final uy = dy / len;
      final nx = -uy * halfW;
      final ny = ux * halfW;

      // Crisp perpendicular bevel bridge at interior joints so outer bends
      // never crack open and tight curves/hairpins never produce miter spikes.
      if (prevNormal != null && prevDir != null) {
        final cross = prevDir.x * uy - prevDir.y * ux;
        if (cross.abs() > 1e-4) {
          // Outer bend side is opposite the turn direction.
          final sign = cross > 0.0 ? -1.0 : 1.0;
          final pPrev = Vec2(
            a.x + prevNormal.x * sign,
            a.y + prevNormal.y * sign,
          );
          final pCurr = Vec2(a.x + nx * sign, a.y + ny * sign);
          if (pPrev.distanceSquaredTo(pCurr) > 1e-6) {
            polygons.add(<Vec2>[a, pPrev, pCurr]);
          }
        }
      }

      polygons.add(<Vec2>[
        Vec2(a.x + nx, a.y + ny),
        Vec2(b.x + nx, b.y + ny),
        Vec2(b.x - nx, b.y - ny),
        Vec2(a.x - nx, a.y - ny),
      ]);

      prevDir = Vec2(ux, uy);
      prevNormal = Vec2(nx, ny);
    }

    if (polygons.isEmpty) {
      return _buildRectangleRibbon(<Vec2>[sampled.first], width);
    }
    return HighlighterTipRibbon(polygons: polygons);
  }

  /// Drops non-finite entries and consecutive coincident vertices.
  static List<Vec2> _sanitizeAndDeduplicate(List<Vec2> raw) {
    final out = <Vec2>[];
    for (final p in raw) {
      if (!p.x.isFinite || !p.y.isFinite) continue;
      if (out.isEmpty || out.last.distanceSquaredTo(p) > 1e-8) {
        out.add(p);
      }
    }
    return out;
  }

  /// Samples the smooth quadratic Bézier midpoint spline matching
  /// `StrokePathCache.buildSmoothOpenPath` so curved chisel and rectangle
  /// ribbons follow the exact same smooth trajectory without faceted kinks.
  static List<Vec2> _sampleSmoothCenterline(List<Vec2> pts) {
    if (pts.length <= 2) return pts;

    final sampled = <Vec2>[pts.first];
    var cursor = pts.first;
    const halfStepSq =
        (_maxCurveSubdivisionStep * 0.5) * (_maxCurveSubdivisionStep * 0.5);

    void appendQuad(Vec2 p0, Vec2 ctrl, Vec2 p1) {
      final d0Sq = p0.distanceSquaredTo(ctrl);
      final d1Sq = ctrl.distanceSquaredTo(p1);
      if (d0Sq <= halfStepSq && d1Sq <= halfStepSq) {
        if (sampled.last.distanceSquaredTo(p1) > 1e-8) {
          sampled.add(p1);
        }
        return;
      }
      final chord = math.sqrt(d0Sq) + math.sqrt(d1Sq);
      if (chord <= _maxCurveSubdivisionStep) {
        if (sampled.last.distanceSquaredTo(p1) > 1e-8) {
          sampled.add(p1);
        }
        return;
      }
      final steps = math.max(
        1,
        math.min(12, (chord / _maxCurveSubdivisionStep).ceil()),
      );
      for (var s = 1; s <= steps; s++) {
        final t = s / steps;
        final inv = 1.0 - t;
        final x = inv * inv * p0.x + 2.0 * inv * t * ctrl.x + t * t * p1.x;
        final y = inv * inv * p0.y + 2.0 * inv * t * ctrl.y + t * t * p1.y;
        final candidate = Vec2(x, y);
        if (sampled.last.distanceSquaredTo(candidate) > 1e-8) {
          sampled.add(candidate);
        }
      }
    }

    for (var i = 1; i < pts.length - 1; i++) {
      final curr = pts[i];
      final next = pts[i + 1];
      final mid = Vec2.lerp(curr, next, 0.5);
      appendQuad(cursor, curr, mid);
      cursor = mid;
    }

    final prev = pts[pts.length - 2];
    final last = pts.last;
    final tailCtrl = Vec2.lerp(prev, last, 0.75);
    appendQuad(cursor, tailCtrl, last);
    return sampled;
  }
}
