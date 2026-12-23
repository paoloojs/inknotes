// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../ink_engine/ink_engine.dart';
import 'stem_shape_types.dart';

/// Pure-Dart parametric vector geometry builders for STEM page shapes without
/// depending on `PageObject` model classes.
abstract final class StemShapeBuilders {
  static const List<Vec2> defaultPolylineNormalized = <Vec2>[
    Vec2(0.06, 0.80),
    Vec2(0.34, 0.22),
    Vec2(0.66, 0.72),
    Vec2(0.94, 0.18),
  ];

  /// Builds 4-quadrant or 1st-quadrant Cartesian axes with arrowheads and
  /// regular tick marks.
  static StemShapeVectorData buildCartesianAxes({
    required double left,
    required double top,
    required double right,
    required double bottom,
    required double strokeWidth,
    CartesianAxesMode mode = CartesianAxesMode.fourQuadrant,
    int tickCount = 4,
  }) {
    final w = math.max(2.0, right - left);
    final h = math.max(2.0, bottom - top);
    final clampedTicks = tickCount.clamp(0, 12);
    final head = math.min(
      math.min(w, h) * 0.14,
      math.max(6.0, strokeWidth * 3.0),
    );
    final headHalf = head * 0.62;
    final tickHalf = (math.min(w, h) * 0.032).clamp(2.5, 6.0).toDouble();

    final strokes = <StemShapeStroke>[];

    if (mode == CartesianAxesMode.fourQuadrant) {
      final ox = left + w * 0.5;
      final oy = top + h * 0.5;

      // Y-axis + top arrowhead
      strokes.add(StemShapeStroke(<Vec2>[Vec2(ox, bottom), Vec2(ox, top)]));
      strokes.add(
        StemShapeStroke(<Vec2>[
          Vec2(ox - headHalf, top + head),
          Vec2(ox, top),
          Vec2(ox + headHalf, top + head),
        ]),
      );

      // X-axis + right arrowhead
      strokes.add(StemShapeStroke(<Vec2>[Vec2(left, oy), Vec2(right, oy)]));
      strokes.add(
        StemShapeStroke(<Vec2>[
          Vec2(right - head, oy - headHalf),
          Vec2(right, oy),
          Vec2(right - head, oy + headHalf),
        ]),
      );

      if (clampedTicks > 0) {
        final halfXUsable = (right - ox) - head * 1.35;
        final stepX = halfXUsable / clampedTicks;
        if (stepX >= 4.0) {
          for (var i = 1; i <= clampedTicks; i++) {
            final txPos = ox + stepX * i;
            if (txPos < right - head * 1.1) {
              strokes.add(
                StemShapeStroke(<Vec2>[
                  Vec2(txPos, oy - tickHalf),
                  Vec2(txPos, oy + tickHalf),
                ]),
              );
            }
            final txNeg = ox - stepX * i;
            if (txNeg > left + 2.0) {
              strokes.add(
                StemShapeStroke(<Vec2>[
                  Vec2(txNeg, oy - tickHalf),
                  Vec2(txNeg, oy + tickHalf),
                ]),
              );
            }
          }
        }

        final halfYUsable = (oy - top) - head * 1.35;
        final stepY = halfYUsable / clampedTicks;
        if (stepY >= 4.0) {
          for (var i = 1; i <= clampedTicks; i++) {
            final tyPos = oy - stepY * i;
            if (tyPos > top + head * 1.1) {
              strokes.add(
                StemShapeStroke(<Vec2>[
                  Vec2(ox - tickHalf, tyPos),
                  Vec2(ox + tickHalf, tyPos),
                ]),
              );
            }
            final tyNeg = oy + stepY * i;
            if (tyNeg < bottom - 2.0) {
              strokes.add(
                StemShapeStroke(<Vec2>[
                  Vec2(ox - tickHalf, tyNeg),
                  Vec2(ox + tickHalf, tyNeg),
                ]),
              );
            }
          }
        }
      }
    } else {
      final ox = left + w * 0.12;
      final oy = bottom - h * 0.12;

      // Y-axis + top arrowhead
      strokes.add(StemShapeStroke(<Vec2>[Vec2(ox, oy), Vec2(ox, top)]));
      strokes.add(
        StemShapeStroke(<Vec2>[
          Vec2(ox - headHalf, top + head),
          Vec2(ox, top),
          Vec2(ox + headHalf, top + head),
        ]),
      );

      // X-axis + right arrowhead
      strokes.add(StemShapeStroke(<Vec2>[Vec2(ox, oy), Vec2(right, oy)]));
      strokes.add(
        StemShapeStroke(<Vec2>[
          Vec2(right - head, oy - headHalf),
          Vec2(right, oy),
          Vec2(right - head, oy + headHalf),
        ]),
      );

      if (clampedTicks > 0) {
        final usableX = (right - ox) - head * 1.35;
        final stepX = usableX / clampedTicks;
        if (stepX >= 4.0) {
          for (var i = 1; i <= clampedTicks; i++) {
            final tx = ox + stepX * i;
            if (tx < right - head * 1.1) {
              strokes.add(
                StemShapeStroke(<Vec2>[
                  Vec2(tx, oy - tickHalf),
                  Vec2(tx, oy + tickHalf),
                ]),
              );
            }
          }
        }

        final usableY = (oy - top) - head * 1.35;
        final stepY = usableY / clampedTicks;
        if (stepY >= 4.0) {
          for (var i = 1; i <= clampedTicks; i++) {
            final ty = oy - stepY * i;
            if (ty > top + head * 1.1) {
              strokes.add(
                StemShapeStroke(<Vec2>[
                  Vec2(ox - tickHalf, ty),
                  Vec2(ox + tickHalf, ty),
                ]),
              );
            }
          }
        }
      }
    }

    return StemShapeVectorData(visibleStrokes: strokes);
  }

  /// Builds a directed vector from normalized [startNorm] to [endNorm] with a
  /// proportional arrowhead aligned to the shaft direction.
  static StemShapeVectorData buildVector({
    required double left,
    required double top,
    required double right,
    required double bottom,
    required double strokeWidth,
    Vec2 startNorm = const Vec2(0.08, 0.85),
    Vec2 endNorm = const Vec2(0.92, 0.15),
  }) {
    final w = math.max(2.0, right - left);
    final h = math.max(2.0, bottom - top);
    final start = Vec2(
      left + startNorm.x.clamp(0.0, 1.0) * w,
      top + startNorm.y.clamp(0.0, 1.0) * h,
    );
    final end = Vec2(
      left + endNorm.x.clamp(0.0, 1.0) * w,
      top + endNorm.y.clamp(0.0, 1.0) * h,
    );

    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final shaftLen = math.sqrt(dx * dx + dy * dy);
    if (shaftLen <= 1e-3) {
      return StemShapeVectorData(
        visibleStrokes: <StemShapeStroke>[
          StemShapeStroke(<Vec2>[start, end]),
        ],
      );
    }

    final angle = math.atan2(dy, dx);
    final headLen = math.min(math.max(9.0, strokeWidth * 4.2), shaftLen * 0.36);
    const halfAngle = 26.0 * math.pi / 180.0;
    final backAngle = angle + math.pi;

    final wing1 = Vec2(
      end.x + math.cos(backAngle - halfAngle) * headLen,
      end.y + math.sin(backAngle - halfAngle) * headLen,
    );
    final wing2 = Vec2(
      end.x + math.cos(backAngle + halfAngle) * headLen,
      end.y + math.sin(backAngle + halfAngle) * headLen,
    );

    return StemShapeVectorData(
      visibleStrokes: <StemShapeStroke>[
        StemShapeStroke(<Vec2>[start, end]),
        StemShapeStroke(<Vec2>[wing1, end, wing2]),
      ],
    );
  }

  /// Builds a smooth typographic curly brace (`{`, `}`, overbrace, underbrace)
  /// from four joined cubic Bézier segments.
  static StemShapeVectorData buildCurlyBracket({
    required double left,
    required double top,
    required double right,
    required double bottom,
    CurlyBracketOrientation orientation = CurlyBracketOrientation.left,
    int stepsPerSegment = 14,
  }) {
    final w = math.max(2.0, right - left);
    final h = math.max(2.0, bottom - top);
    final steps = math.max(4, stepsPerSegment);

    // Canonical left brace `{` in [0..1] x [0..1] (cusp at (0, 0.5),
    // top tip at (1, 0), bottom tip at (1, 1)).
    const segments = <(Vec2, Vec2, Vec2, Vec2)>[
      (Vec2(1.0, 0.0), Vec2(0.5, 0.0), Vec2(0.5, 0.08), Vec2(0.5, 0.25)),
      (Vec2(0.5, 0.25), Vec2(0.5, 0.42), Vec2(0.5, 0.48), Vec2(0.0, 0.5)),
      (Vec2(0.0, 0.5), Vec2(0.5, 0.52), Vec2(0.5, 0.58), Vec2(0.5, 0.75)),
      (Vec2(0.5, 0.75), Vec2(0.5, 0.92), Vec2(0.5, 1.0), Vec2(1.0, 1.0)),
    ];

    Vec2 mapCanonical(Vec2 c) {
      final (nx, ny) = switch (orientation) {
        CurlyBracketOrientation.left => (c.x, c.y),
        CurlyBracketOrientation.right => (1.0 - c.x, c.y),
        CurlyBracketOrientation.top => (c.y, c.x),
        CurlyBracketOrientation.bottom => (c.y, 1.0 - c.x),
      };
      return Vec2(left + nx * w, top + ny * h);
    }

    final pts = <Vec2>[];
    for (var s = 0; s < segments.length; s++) {
      final (p0, c1, c2, p3) = segments[s];
      final startIdx = s == 0 ? 0 : 1;
      for (var i = startIdx; i <= steps; i++) {
        final t = i / steps;
        final pt = _evalCubicBezier(p0, c1, c2, p3, t);
        pts.add(mapCanonical(pt));
      }
    }

    return StemShapeVectorData(
      visibleStrokes: <StemShapeStroke>[StemShapeStroke(pts)],
    );
  }

  /// Builds an open or closed polyline from normalized `[0..1]` vertices.
  static StemShapeVectorData buildPolyline({
    required double left,
    required double top,
    required double right,
    required double bottom,
    List<Vec2> normalizedPoints = const <Vec2>[],
    bool closed = false,
  }) {
    final w = math.max(2.0, right - left);
    final h = math.max(2.0, bottom - top);
    final source = normalizedPoints.length >= 2
        ? normalizedPoints
        : defaultPolylineNormalized;
    final pts = <Vec2>[
      for (final p in source)
        Vec2(left + p.x.clamp(0.0, 1.0) * w, top + p.y.clamp(0.0, 1.0) * h),
    ];
    final isClosed = closed && pts.length >= 3;
    final stroke = StemShapeStroke(pts, closed: isClosed);
    return StemShapeVectorData(
      fillPolygons: isClosed
          ? <StemShapeStroke>[stroke]
          : const <StemShapeStroke>[],
      visibleStrokes: <StemShapeStroke>[stroke],
    );
  }

  static Vec2 _evalCubicBezier(Vec2 p0, Vec2 c1, Vec2 c2, Vec2 p3, double t) {
    final u = 1.0 - t;
    final uu = u * u;
    final tt = t * t;
    final b0 = uu * u;
    final b1 = 3.0 * uu * t;
    final b2 = 3.0 * u * tt;
    final b3 = tt * t;
    return Vec2(
      b0 * p0.x + b1 * c1.x + b2 * c2.x + b3 * p3.x,
      b0 * p0.y + b1 * c1.y + b2 * c2.y + b3 * p3.y,
    );
  }
}
