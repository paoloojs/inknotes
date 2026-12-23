// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/page_objects.dart';

/// A polyline primitive (open or closed) shared by Flutter Canvas and vector
/// PDF export so all 21 2D/3D STEM shapes render identically everywhere.
final class ShapePathPrimitive {
  const ShapePathPrimitive(this.points, {this.closed = false});

  final List<Vec2> points;
  final bool closed;
}

/// Complete vector decomposition of a [PresetShapeKind] inside an inset rect:
/// - [fillPolygons]: closed contours filled when `fillColorArgb != null`.
/// - [visibleStrokes]: primary edges drawn using the shape's `lineStyle`.
/// - [hiddenStrokes]: 3D back/interior edges always drawn dashed.
final class ShapeGeometrySpec {
  const ShapeGeometrySpec({
    this.fillPolygons = const <ShapePathPrimitive>[],
    this.visibleStrokes = const <ShapePathPrimitive>[],
    this.hiddenStrokes = const <ShapePathPrimitive>[],
  });

  final List<ShapePathPrimitive> fillPolygons;
  final List<ShapePathPrimitive> visibleStrokes;
  final List<ShapePathPrimitive> hiddenStrokes;
}

/// Pure-Dart geometric generator for all 2D shapes, 3D STEM solids, and
/// parametric STEM shapes.
abstract final class ShapeGeometry {
  static ShapeGeometrySpec buildForShape(
    ShapePageObject shape, {
    required double left,
    required double top,
    required double right,
    required double bottom,
  }) => build(
    kind: shape.shapeKind,
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    strokeWidth: shape.strokeWidth,
    cartesianAxesMode: shape.cartesianAxesMode,
    cartesianTickCount: shape.cartesianTickCount,
    vectorStartNorm: shape.vectorStartNorm,
    vectorEndNorm: shape.vectorEndNorm,
    bracketOrientation: shape.bracketOrientation,
    polylinePoints: shape.polylinePoints,
    polylineClosed: shape.polylineClosed,
  );

  static ShapeGeometrySpec build({
    required PresetShapeKind kind,
    required double left,
    required double top,
    required double right,
    required double bottom,
    required double strokeWidth,
    CartesianAxesMode cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    int cartesianTickCount = 4,
    Vec2 vectorStartNorm = const Vec2(0.08, 0.85),
    Vec2 vectorEndNorm = const Vec2(0.92, 0.15),
    CurlyBracketOrientation bracketOrientation = CurlyBracketOrientation.left,
    List<Vec2> polylinePoints = const <Vec2>[],
    bool polylineClosed = false,
  }) {
    final w = math.max(2.0, right - left);
    final h = math.max(2.0, bottom - top);
    final cx = left + w * 0.5;
    final cy = top + h * 0.5;
    final rx = w * 0.5;
    final ry = h * 0.5;

    switch (kind) {
      // ==================== 12 2D SHAPES ====================
      case PresetShapeKind.line:
        final seg = ShapePathPrimitive(<Vec2>[
          Vec2(left, bottom),
          Vec2(right, top),
        ]);
        return ShapeGeometrySpec(visibleStrokes: <ShapePathPrimitive>[seg]);

      case PresetShapeKind.arrow:
        final headLen = math.min(math.max(9.0, strokeWidth * 4.2), w * 0.40);
        final headHalf = math.min(math.max(7.0, strokeWidth * 3.2), h * 0.44);
        final shaft = ShapePathPrimitive(<Vec2>[
          Vec2(left, cy),
          Vec2(right, cy),
        ]);
        final head = ShapePathPrimitive(<Vec2>[
          Vec2(right - headLen, cy - headHalf),
          Vec2(right, cy),
          Vec2(right - headLen, cy + headHalf),
        ]);
        return ShapeGeometrySpec(
          visibleStrokes: <ShapePathPrimitive>[shaft, head],
        );

      case PresetShapeKind.parabola:
        final pts = <Vec2>[];
        const steps = 28;
        for (var i = 0; i <= steps; i++) {
          final u = -1.0 + 2.0 * (i / steps);
          pts.add(Vec2(cx + u * rx, bottom - (1.0 - u * u) * h));
        }
        return ShapeGeometrySpec(
          visibleStrokes: <ShapePathPrimitive>[ShapePathPrimitive(pts)],
        );

      case PresetShapeKind.square:
        final rect = ShapePathPrimitive(<Vec2>[
          Vec2(left, top),
          Vec2(right, top),
          Vec2(right, bottom),
          Vec2(left, bottom),
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[rect],
          visibleStrokes: <ShapePathPrimitive>[rect],
        );

      case PresetShapeKind.roundedRect:
        final rr = _roundedRectPoints(
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          radius: math.min(w, h) * 0.22,
        );
        final poly = ShapePathPrimitive(rr, closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[poly],
          visibleStrokes: <ShapePathPrimitive>[poly],
        );

      case PresetShapeKind.circle:
        final oval = ShapePathPrimitive(
          _ellipseArc(cx, cy, rx, ry, 0.0, math.pi * 2.0, steps: 48),
          closed: true,
        );
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[oval],
          visibleStrokes: <ShapePathPrimitive>[oval],
        );

      case PresetShapeKind.triangle:
        final poly = ShapePathPrimitive(<Vec2>[
          Vec2(cx, top),
          Vec2(right, bottom),
          Vec2(left, bottom),
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[poly],
          visibleStrokes: <ShapePathPrimitive>[poly],
        );

      case PresetShapeKind.rightTriangle:
        final poly = ShapePathPrimitive(<Vec2>[
          Vec2(left, top),
          Vec2(right, bottom),
          Vec2(left, bottom),
        ], closed: true);
        final m = math.min(w, h) * 0.16;
        final rightAngleMarker = ShapePathPrimitive(<Vec2>[
          Vec2(left, bottom - m),
          Vec2(left + m, bottom - m),
          Vec2(left + m, bottom),
        ]);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[poly],
          visibleStrokes: <ShapePathPrimitive>[poly, rightAngleMarker],
        );

      case PresetShapeKind.diamond:
        final poly = ShapePathPrimitive(<Vec2>[
          Vec2(cx, top),
          Vec2(right, cy),
          Vec2(cx, bottom),
          Vec2(left, cy),
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[poly],
          visibleStrokes: <ShapePathPrimitive>[poly],
        );

      case PresetShapeKind.pentagon:
        final poly = ShapePathPrimitive(
          _regularPolygon(cx, cy, rx, ry, sides: 5, startAngle: -math.pi * 0.5),
          closed: true,
        );
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[poly],
          visibleStrokes: <ShapePathPrimitive>[poly],
        );

      case PresetShapeKind.hexagon:
        final poly = ShapePathPrimitive(
          _regularPolygon(cx, cy, rx, ry, sides: 6, startAngle: -math.pi * 0.5),
          closed: true,
        );
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[poly],
          visibleStrokes: <ShapePathPrimitive>[poly],
        );

      case PresetShapeKind.cartesianAxes:
        return _fromStemData(
          StemShapesGeometry.buildCartesianAxes(
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            strokeWidth: strokeWidth,
            mode: cartesianAxesMode,
            tickCount: cartesianTickCount,
          ),
        );

      case PresetShapeKind.vector:
        return _fromStemData(
          StemShapesGeometry.buildVector(
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            strokeWidth: strokeWidth,
            startNorm: vectorStartNorm,
            endNorm: vectorEndNorm,
          ),
        );

      case PresetShapeKind.curlyBracket:
        return _fromStemData(
          StemShapesGeometry.buildCurlyBracket(
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            orientation: bracketOrientation,
          ),
        );

      case PresetShapeKind.polyline:
        return _fromStemData(
          StemShapesGeometry.buildPolyline(
            left: left,
            top: top,
            right: right,
            bottom: bottom,
            normalizedPoints: polylinePoints,
            closed: polylineClosed,
          ),
        );

      // ==================== 9 3D STEM SOLIDS ====================
      case PresetShapeKind.cuboid:
        final dx = w * 0.26;
        final dy = h * 0.24;
        final flt = Vec2(left, top + dy);
        final frt = Vec2(right - dx, top + dy);
        final frb = Vec2(right - dx, bottom);
        final flb = Vec2(left, bottom);
        final blt = Vec2(left + dx, top);
        final brt = Vec2(right, top);
        final brb = Vec2(right, bottom - dy);
        final blb = Vec2(left + dx, bottom - dy);
        final silhouette = ShapePathPrimitive(<Vec2>[
          flt,
          blt,
          brt,
          brb,
          frb,
          flb,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[flt, frt, frb, flb], closed: true),
            ShapePathPrimitive(<Vec2>[flt, blt, brt, frt]),
            ShapePathPrimitive(<Vec2>[brt, brb, frb]),
          ],
          hiddenStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[blt, blb]),
            ShapePathPrimitive(<Vec2>[flb, blb]),
            ShapePathPrimitive(<Vec2>[blb, brb]),
          ],
        );

      case PresetShapeKind.squarePyramid:
        final apex = Vec2(cx, top);
        final bl = Vec2(left + w * 0.22, bottom - h * 0.22);
        final br = Vec2(right, bottom - h * 0.22);
        final fl = Vec2(left, bottom);
        final fr = Vec2(right - w * 0.22, bottom);
        final silhouette = ShapePathPrimitive(<Vec2>[
          apex,
          br,
          fr,
          fl,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[fl, fr, br]),
            ShapePathPrimitive(<Vec2>[apex, fl]),
            ShapePathPrimitive(<Vec2>[apex, fr]),
            ShapePathPrimitive(<Vec2>[apex, br]),
          ],
          hiddenStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[fl, bl, br]),
            ShapePathPrimitive(<Vec2>[apex, bl]),
          ],
        );

      case PresetShapeKind.triangularPrism:
        final dx = w * 0.34;
        final dy = h * 0.22;
        final ft = Vec2(left + (w - dx) * 0.5, top + dy);
        final fl = Vec2(left, bottom);
        final fr = Vec2(right - dx, bottom);
        final bt = Vec2(ft.x + dx, top);
        final bl = Vec2(fl.x + dx, bottom - dy);
        final br = Vec2(right, bottom - dy);
        final silhouette = ShapePathPrimitive(<Vec2>[
          fl,
          ft,
          bt,
          br,
          fr,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[ft, fr, fl], closed: true),
            ShapePathPrimitive(<Vec2>[ft, bt, br, fr]),
          ],
          hiddenStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[fl, bl, br]),
            ShapePathPrimitive(<Vec2>[bt, bl]),
          ],
        );

      case PresetShapeKind.sphere:
        final outer = ShapePathPrimitive(
          _ellipseArc(cx, cy, rx, ry, 0.0, math.pi * 2.0, steps: 48),
          closed: true,
        );
        final eqRy = ry * 0.30;
        final frontEq = ShapePathPrimitive(
          _ellipseArc(cx, cy, rx, eqRy, 0.0, math.pi, steps: 24),
        );
        final backEq = ShapePathPrimitive(
          _ellipseArc(cx, cy, rx, eqRy, math.pi, math.pi * 2.0, steps: 24),
        );
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[outer],
          visibleStrokes: <ShapePathPrimitive>[outer, frontEq],
          hiddenStrokes: <ShapePathPrimitive>[backEq],
        );

      case PresetShapeKind.cone:
        final ey = h * 0.15;
        final baseY = bottom - ey;
        final apex = Vec2(cx, top);
        final frontArc = _ellipseArc(
          cx,
          baseY,
          rx,
          ey,
          0.0,
          math.pi,
          steps: 24,
        );
        final backArc = _ellipseArc(
          cx,
          baseY,
          rx,
          ey,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final silhouette = ShapePathPrimitive(<Vec2>[
          apex,
          ...frontArc,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(<Vec2>[
              Vec2(left, baseY),
              apex,
              Vec2(right, baseY),
            ]),
            ShapePathPrimitive(frontArc),
          ],
          hiddenStrokes: <ShapePathPrimitive>[ShapePathPrimitive(backArc)],
        );

      case PresetShapeKind.cylinder:
        final ey = h * 0.14;
        final topY = top + ey;
        final botY = bottom - ey;
        final topOval = _ellipseArc(
          cx,
          topY,
          rx,
          ey,
          0.0,
          math.pi * 2.0,
          steps: 36,
        );
        final botFront = _ellipseArc(cx, botY, rx, ey, 0.0, math.pi, steps: 24);
        final botBack = _ellipseArc(
          cx,
          botY,
          rx,
          ey,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final topBack = _ellipseArc(
          cx,
          topY,
          rx,
          ey,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final silhouette = ShapePathPrimitive(<Vec2>[
          ...topBack,
          ...botFront,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(topOval, closed: true),
            ShapePathPrimitive(<Vec2>[Vec2(left, topY), Vec2(left, botY)]),
            ShapePathPrimitive(<Vec2>[Vec2(right, topY), Vec2(right, botY)]),
            ShapePathPrimitive(botFront),
          ],
          hiddenStrokes: <ShapePathPrimitive>[ShapePathPrimitive(botBack)],
        );

      case PresetShapeKind.hollowCylinder:
        final ey = h * 0.14;
        final topY = top + ey;
        final botY = bottom - ey;
        final innerRx = rx * 0.46;
        final innerEy = ey * 0.46;
        final topOuter = _ellipseArc(
          cx,
          topY,
          rx,
          ey,
          0.0,
          math.pi * 2.0,
          steps: 36,
        );
        final topInner = _ellipseArc(
          cx,
          topY,
          innerRx,
          innerEy,
          0.0,
          math.pi * 2.0,
          steps: 28,
        );
        final botFront = _ellipseArc(cx, botY, rx, ey, 0.0, math.pi, steps: 24);
        final botBack = _ellipseArc(
          cx,
          botY,
          rx,
          ey,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final botInner = _ellipseArc(
          cx,
          botY,
          innerRx,
          innerEy,
          0.0,
          math.pi * 2.0,
          steps: 24,
        );
        final topBack = _ellipseArc(
          cx,
          topY,
          rx,
          ey,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final silhouette = ShapePathPrimitive(<Vec2>[
          ...topBack,
          ...botFront,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(topOuter, closed: true),
            ShapePathPrimitive(topInner, closed: true),
            ShapePathPrimitive(<Vec2>[Vec2(left, topY), Vec2(left, botY)]),
            ShapePathPrimitive(<Vec2>[Vec2(right, topY), Vec2(right, botY)]),
            ShapePathPrimitive(botFront),
          ],
          hiddenStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(botBack),
            ShapePathPrimitive(botInner, closed: true),
            ShapePathPrimitive(<Vec2>[
              Vec2(cx - innerRx, topY),
              Vec2(cx - innerRx, botY),
            ]),
            ShapePathPrimitive(<Vec2>[
              Vec2(cx + innerRx, topY),
              Vec2(cx + innerRx, botY),
            ]),
          ],
        );

      case PresetShapeKind.paraboloid:
        final ey = h * 0.16;
        final baseY = bottom - ey;
        final domeH = math.max(2.0, baseY - top);
        final arch = <Vec2>[];
        const steps = 28;
        for (var i = 0; i <= steps; i++) {
          final u = -1.0 + 2.0 * (i / steps);
          arch.add(Vec2(cx + u * rx, baseY - (1.0 - u * u) * domeH));
        }
        final botFront = _ellipseArc(
          cx,
          baseY,
          rx,
          ey,
          0.0,
          math.pi,
          steps: 24,
        );
        final botBack = _ellipseArc(
          cx,
          baseY,
          rx,
          ey,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final silhouette = ShapePathPrimitive(<Vec2>[
          ...arch,
          ...botFront,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(arch),
            ShapePathPrimitive(botFront),
          ],
          hiddenStrokes: <ShapePathPrimitive>[ShapePathPrimitive(botBack)],
        );

      case PresetShapeKind.frustum:
        final botEy = h * 0.14;
        final topRx = rx * 0.54;
        final topEy = botEy * 0.62;
        final topY = top + topEy;
        final botY = bottom - botEy;
        final topOval = _ellipseArc(
          cx,
          topY,
          topRx,
          topEy,
          0.0,
          math.pi * 2.0,
          steps: 32,
        );
        final topBack = _ellipseArc(
          cx,
          topY,
          topRx,
          topEy,
          math.pi,
          math.pi * 2.0,
          steps: 20,
        );
        final botFront = _ellipseArc(
          cx,
          botY,
          rx,
          botEy,
          0.0,
          math.pi,
          steps: 24,
        );
        final botBack = _ellipseArc(
          cx,
          botY,
          rx,
          botEy,
          math.pi,
          math.pi * 2.0,
          steps: 24,
        );
        final silhouette = ShapePathPrimitive(<Vec2>[
          ...topBack,
          ...botFront,
        ], closed: true);
        return ShapeGeometrySpec(
          fillPolygons: <ShapePathPrimitive>[silhouette],
          visibleStrokes: <ShapePathPrimitive>[
            ShapePathPrimitive(topOval, closed: true),
            ShapePathPrimitive(<Vec2>[
              Vec2(cx - topRx, topY),
              Vec2(left, botY),
            ]),
            ShapePathPrimitive(<Vec2>[
              Vec2(cx + topRx, topY),
              Vec2(right, botY),
            ]),
            ShapePathPrimitive(botFront),
          ],
          hiddenStrokes: <ShapePathPrimitive>[ShapePathPrimitive(botBack)],
        );
    }
  }

  static ShapeGeometrySpec _fromStemData(StemShapeVectorData data) =>
      ShapeGeometrySpec(
        fillPolygons: <ShapePathPrimitive>[
          for (final p in data.fillPolygons)
            ShapePathPrimitive(p.points, closed: p.closed),
        ],
        visibleStrokes: <ShapePathPrimitive>[
          for (final s in data.visibleStrokes)
            ShapePathPrimitive(s.points, closed: s.closed),
        ],
      );

  static List<Vec2> _ellipseArc(
    double cx,
    double cy,
    double rx,
    double ry,
    double startRad,
    double endRad, {
    int steps = 24,
  }) => <Vec2>[
    for (var i = 0; i <= steps; i++)
      Vec2(
        cx + math.cos(startRad + (endRad - startRad) * (i / steps)) * rx,
        cy + math.sin(startRad + (endRad - startRad) * (i / steps)) * ry,
      ),
  ];

  static List<Vec2> _regularPolygon(
    double cx,
    double cy,
    double rx,
    double ry, {
    required int sides,
    required double startAngle,
  }) => <Vec2>[
    for (var i = 0; i < sides; i++)
      Vec2(
        cx + math.cos(startAngle + (2.0 * math.pi * i) / sides) * rx,
        cy + math.sin(startAngle + (2.0 * math.pi * i) / sides) * ry,
      ),
  ];

  static List<Vec2> _roundedRectPoints({
    required double left,
    required double top,
    required double right,
    required double bottom,
    required double radius,
  }) {
    final maxR = math.max(0.0, math.min(right - left, bottom - top) * 0.45);
    final r = radius.clamp(0.0, maxR).toDouble();
    if (r <= 1e-4) {
      return <Vec2>[
        Vec2(left, top),
        Vec2(right, top),
        Vec2(right, bottom),
        Vec2(left, bottom),
      ];
    }
    const arcSteps = 6;
    return <Vec2>[
      ..._ellipseArc(
        right - r,
        top + r,
        r,
        r,
        -math.pi * 0.5,
        0.0,
        steps: arcSteps,
      ),
      ..._ellipseArc(
        right - r,
        bottom - r,
        r,
        r,
        0.0,
        math.pi * 0.5,
        steps: arcSteps,
      ),
      ..._ellipseArc(
        left + r,
        bottom - r,
        r,
        r,
        math.pi * 0.5,
        math.pi,
        steps: arcSteps,
      ),
      ..._ellipseArc(
        left + r,
        top + r,
        r,
        r,
        math.pi,
        math.pi * 1.5,
        steps: arcSteps,
      ),
    ];
  }
}
