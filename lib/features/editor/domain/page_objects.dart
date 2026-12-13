import 'dart:convert';
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import 'stem_shapes.dart';

export 'stem_shapes.dart';

/// Preset geometric shapes (12 2D + 9 3D STEM + parametric STEM) available in the Shapes tool.
enum PresetShapeKind {
  // --- Page 1: 12 2D shapes ---
  line,
  arrow,
  parabola,
  square,
  roundedRect,
  circle,
  triangle,
  rightTriangle,
  diamond,
  pentagon,
  hexagon,
  cartesianAxes,

  // --- Page 2: 9 3D STEM solids ---
  cuboid,
  squarePyramid,
  triangularPrism,
  sphere,
  cone,
  cylinder,
  hollowCylinder,
  paraboloid,
  frustum,

  // --- Parametric STEM shapes ---
  vector,
  curlyBracket,
  polyline;

  static const List<PresetShapeKind> shapes2D = <PresetShapeKind>[
    line,
    arrow,
    parabola,
    square,
    roundedRect,
    circle,
    triangle,
    rightTriangle,
    diamond,
    pentagon,
    hexagon,
    cartesianAxes,
  ];

  static const List<PresetShapeKind> shapes3D = <PresetShapeKind>[
    cuboid,
    squarePyramid,
    triangularPrism,
    sphere,
    cone,
    cylinder,
    hollowCylinder,
    paraboloid,
    frustum,
  ];

  static const List<PresetShapeKind> shapesStem = <PresetShapeKind>[
    cartesianAxes,
    vector,
    curlyBracket,
    polyline,
  ];

  bool get is3D => shapes3D.contains(this);

  bool get isStem => shapesStem.contains(this);

  /// Open wireframe/path shapes that have no enclosed fill area.
  bool get isOpenPath =>
      this == line ||
      this == arrow ||
      this == parabola ||
      this == cartesianAxes ||
      this == vector ||
      this == curlyBracket;

  static PresetShapeKind fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return PresetShapeKind.square;
  }
}

/// Sticky-note color presets (yellow, sky blue, soft pink).
enum StickyNoteColor {
  yellow(0xFFFFF59D, 0xFFF59E0B),
  blue(0xFFBAE6FD, 0xFF0284C7),
  pink(0xFFFBCFE8, 0xFFDB2777);

  const StickyNoteColor(this.fillArgb, this.borderArgb);

  final int fillArgb;
  final int borderArgb;

  static StickyNoteColor fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return StickyNoteColor.yellow;
  }
}

/// Horizontal text alignment inside a [TextPageObject].
enum TextObjectAlign {
  left,
  center,
  right;

  static TextObjectAlign fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return TextObjectAlign.left;
  }
}

/// Base class for interactive objects placed on a notebook page (shapes,
/// keyboard text boxes, local images, and sticky notes).
sealed class PageObject {
  const PageObject({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.zIndex = 0,
    this.isLocked = false,
    this.rotationRadians = 0.0,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int zIndex;

  /// When true, the object is protected against accidental moves, resizes,
  /// rotations, edits, and deletions until explicitly unlocked.
  final bool isLocked;

  /// Clockwise rotation in radians around [bounds.center] (`0.0` = unrotated).
  final double rotationRadians;

  Rect2D get bounds => Rect2D(x, y, x + width, y + height);

  /// Axis-aligned bounding box of the 4 corners rotated by [rotationRadians]
  /// around [bounds.center].
  Rect2D get rotatedBounds {
    if (rotationRadians == 0.0) return bounds;
    final c = bounds.center;
    final hw = width * 0.5;
    final hh = height * 0.5;
    final cosA = math.cos(rotationRadians).abs();
    final sinA = math.sin(rotationRadians).abs();
    final rx = hw * cosA + hh * sinA;
    final ry = hw * sinA + hh * cosA;
    return Rect2D(c.x - rx, c.y - ry, c.x + rx, c.y + ry);
  }

  /// Returns true when [point] lies inside this object's oriented bounding box
  /// inflated by [inflate] logical points on each edge.
  bool containsPoint(Vec2 point, {double inflate = 0.0}) {
    if (rotationRadians == 0.0) {
      return bounds.inflate(inflate).contains(point);
    }
    final c = bounds.center;
    final dx = point.x - c.x;
    final dy = point.y - c.y;
    final cosA = math.cos(-rotationRadians);
    final sinA = math.sin(-rotationRadians);
    final local = Vec2(
      c.x + dx * cosA - dy * sinA,
      c.y + dx * sinA + dy * cosA,
    );
    return bounds.inflate(inflate).contains(local);
  }

  /// Returns the 4 corners of this object in page space (TL, TR, BR, BL),
  /// rotated by [rotationRadians] around [bounds.center].
  List<Vec2> rotatedCorners() {
    final c = bounds.center;
    final hw = width * 0.5;
    final hh = height * 0.5;
    if (rotationRadians == 0.0) {
      return <Vec2>[
        Vec2(c.x - hw, c.y - hh),
        Vec2(c.x + hw, c.y - hh),
        Vec2(c.x + hw, c.y + hh),
        Vec2(c.x - hw, c.y + hh),
      ];
    }
    final cosA = math.cos(rotationRadians);
    final sinA = math.sin(rotationRadians);
    Vec2 rot(double lx, double ly) => Vec2(
          c.x + lx * cosA - ly * sinA,
          c.y + lx * sinA + ly * cosA,
        );
    return <Vec2>[
      rot(-hw, -hh),
      rot(hw, -hh),
      rot(hw, hh),
      rot(-hw, hh),
    ];
  }

  PageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  });

  PageObject copyWithId(String newId);

  PageObject copyWithLocked(bool locked);

  PageObject copyWithRotation(double rotationRadians);

  Map<String, Object?> toJson();

  static PageObject? fromJson(Map<String, Object?> json) {
    final type = json['type'] as String?;
    final id = json['id'] as String?;
    if (type == null || id == null) return null;

    final x = (json['x'] as num?)?.toDouble() ?? 40.0;
    final y = (json['y'] as num?)?.toDouble() ?? 40.0;
    final width = (json['width'] as num?)?.toDouble() ?? 160.0;
    final height = (json['height'] as num?)?.toDouble() ?? 100.0;
    final zIndex = (json['zIndex'] as num?)?.toInt() ?? 0;
    final isLocked = (json['isLocked'] as bool?) ?? false;
    final rotationRadians =
        (json['rotationRadians'] as num?)?.toDouble() ?? 0.0;

    return switch (type) {
      'shape' => ShapePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians,
          shapeKind: PresetShapeKind.fromName(json['shapeKind'] as String?),
          strokeColorArgb:
              (json['strokeColorArgb'] as num?)?.toInt() ?? 0xFF2563EB,
          strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2.5,
          fillColorArgb:
              ((json['fillColorArgb'] ?? json['fillColorValue']) as num?)
                  ?.toInt(),
          colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? false,
          lineStyle: _parseLineStyle(json['lineStyle'] as String?),
          cartesianAxesMode:
              CartesianAxesMode.fromName(json['axesMode'] as String?),
          cartesianTickCount:
              (json['axesTicks'] as num?)?.toInt().clamp(0, 12) ?? 4,
          vectorStartNorm: _parseNormVec2(
            json['vectorStart'],
            const Vec2(0.08, 0.85),
          ),
          vectorEndNorm: _parseNormVec2(
            json['vectorEnd'],
            const Vec2(0.92, 0.15),
          ),
          bracketOrientation: CurlyBracketOrientation.fromName(
            json['bracketOrientation'] as String?,
          ),
          polylinePoints: _parseNormVec2List(json['polylinePoints']),
          polylineClosed: (json['polylineClosed'] as bool?) ?? false,
        ),
      'text' => TextPageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians,
          text: (json['text'] as String?) ?? '',
          fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
          isBold: (json['isBold'] as bool?) ?? false,
          isItalic: (json['isItalic'] as bool?) ?? false,
          align: TextObjectAlign.fromName(json['align'] as String?),
          colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF1A1D24,
          colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? true,
        ),
      'image' => ImagePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians,
          imageRelPath: (json['imageRelPath'] as String?) ?? '',
          fallbackAbsPath: json['fallbackAbsPath'] as String?,
        ),
      'sticky' => StickyNotePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians,
          text: (json['text'] as String?) ?? '',
          noteColor: StickyNoteColor.fromName(json['noteColor'] as String?),
          fontSize: (json['fontSize'] as num?)?.toDouble() ?? 14.0,
        ),
      'equation' => EquationPageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians,
          latex: (json['latex'] as String?) ?? '',
          colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF1A1D24,
          colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? true,
          fontSizePt: (json['fontSizePt'] as num?)?.toDouble() ?? 22.0,
        ),
      'tape' => TapePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians,
          colorArgb: (json['colorArgb'] as num?)?.toInt() ??
              TapePageObject.defaultColorArgb,
          isRevealed: (json['isRevealed'] as bool?) ?? false,
          label: json['label'] as String?,
        ),
      'internal_link' => InternalLinkPageObject(
          id: id,
          x: x.isFinite ? x : 40.0,
          y: y.isFinite ? y : 40.0,
          width: (width.isFinite && width > 0.0) ? width : 160.0,
          height: (height.isFinite && height > 0.0) ? height : 36.0,
          zIndex: zIndex,
          isLocked: isLocked,
          rotationRadians: rotationRadians.isFinite ? rotationRadians : 0.0,
          targetNotebookId: _parseNonEmptyString(json['targetNotebookId']),
          targetPageId: _parseNonEmptyString(json['targetPageId']),
          targetPageIndex: _parseNonNegativeInt(json['targetPageIndex']),
          label: (json['label'] as String?) ?? '',
          colorArgb: (json['colorArgb'] as num?)?.toInt() ??
              InternalLinkPageObject.defaultColorArgb,
          targetNotebookTitle:
              _parseNonEmptyString(json['targetNotebookTitle']),
        ),
      _ => null,
    };
  }

  static String? _parseNonEmptyString(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int? _parseNonNegativeInt(Object? raw) {
    if (raw is! num || !raw.isFinite) return null;
    final value = raw.toInt();
    return value >= 0 ? value : null;
  }

  static StrokeLineType _parseLineStyle(String? value) {
    if (value == null) return StrokeLineType.solid;
    for (final v in StrokeLineType.values) {
      if (v.name == value) return v;
    }
    return StrokeLineType.solid;
  }

  static Vec2 _parseNormVec2(Object? raw, Vec2 fallback) {
    if (raw is List && raw.length >= 2) {
      final nx = (raw[0] as num?)?.toDouble();
      final ny = (raw[1] as num?)?.toDouble();
      if (nx != null && ny != null && nx.isFinite && ny.isFinite) {
        return Vec2(nx.clamp(0.0, 1.0), ny.clamp(0.0, 1.0));
      }
    }
    return fallback;
  }

  static List<Vec2> _parseNormVec2List(Object? raw) {
    if (raw is! List) return const <Vec2>[];
    final out = <Vec2>[];
    for (final item in raw) {
      if (item is List && item.length >= 2) {
        final nx = (item[0] as num?)?.toDouble();
        final ny = (item[1] as num?)?.toDouble();
        if (nx != null && ny != null && nx.isFinite && ny.isFinite) {
          out.add(Vec2(nx.clamp(0.0, 1.0), ny.clamp(0.0, 1.0)));
        }
      }
    }
    return out;
  }
}

final class ShapePageObject extends PageObject {
  const ShapePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    required this.shapeKind,
    this.strokeColorArgb = 0xFF2563EB,
    this.strokeWidth = 2.5,
    this.fillColorArgb,
    this.colorFollowsTheme = false,
    this.lineStyle = StrokeLineType.solid,
    this.cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    this.cartesianTickCount = 4,
    this.vectorStartNorm = const Vec2(0.08, 0.85),
    this.vectorEndNorm = const Vec2(0.92, 0.15),
    this.bracketOrientation = CurlyBracketOrientation.left,
    this.polylinePoints = const <Vec2>[],
    this.polylineClosed = false,
  });

  final PresetShapeKind shapeKind;
  final int strokeColorArgb;
  final double strokeWidth;
  final int? fillColorArgb;
  final bool colorFollowsTheme;
  final StrokeLineType lineStyle;
  final CartesianAxesMode cartesianAxesMode;
  final int cartesianTickCount;
  final Vec2 vectorStartNorm;
  final Vec2 vectorEndNorm;
  final CurlyBracketOrientation bracketOrientation;
  final List<Vec2> polylinePoints;
  final bool polylineClosed;

  /// Alias for [fillColorArgb] (`null` = No fill).
  int? get fillColorValue => fillColorArgb;

  /// Resolves the effective border color for light/dark paper surfaces.
  int resolvedStrokeColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return strokeColorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  Vec2 _rotatePoint(Vec2 p) {
    if (rotationRadians == 0.0) return p;
    final c = bounds.center;
    final dx = p.x - c.x;
    final dy = p.y - c.y;
    final cosA = math.cos(rotationRadians);
    final sinA = math.sin(rotationRadians);
    return Vec2(c.x + dx * cosA - dy * sinA, c.y + dx * sinA + dy * cosA);
  }

  List<(Vec2, Vec2)> _rotateSegments(List<(Vec2, Vec2)> segs) {
    if (rotationRadians == 0.0) return segs;
    return <(Vec2, Vec2)>[
      for (final (a, b) in segs) (_rotatePoint(a), _rotatePoint(b)),
    ];
  }

  List<(Vec2, Vec2)> _stemDataToSegments(StemShapeVectorData data) {
    final segs = <(Vec2, Vec2)>[];
    for (final stroke in data.visibleStrokes) {
      final pts = stroke.points;
      if (pts.length < 2) continue;
      for (var i = 0; i < pts.length - 1; i++) {
        segs.add((pts[i], pts[i + 1]));
      }
      if (stroke.closed && pts.length >= 3) {
        segs.add((pts.last, pts.first));
      }
    }
    return segs;
  }

  /// Builds a pure-Dart geometric target so [ScribbleDetector] can hit-test
  /// this preset shape during "Scribble to erase".
  ScribbleShapeTarget toScribbleTarget() {
    final left = x;
    final top = y;
    final right = x + width;
    final bottom = y + height;
    final cx = x + width * 0.5;
    final cy = y + height * 0.5;
    final hitBounds = rotatedBounds;

    switch (shapeKind) {
      case PresetShapeKind.line:
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(<(Vec2, Vec2)>[
            (Vec2(left, bottom), Vec2(right, top)),
          ]),
        );

      case PresetShapeKind.arrow:
        final headLen =
            math.min(math.max(10.0, strokeWidth * 4.5), width * 0.42);
        final headHalf =
            math.min(math.max(8.0, strokeWidth * 3.4), height * 0.45);
        final tip = Vec2(right, cy);
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(<(Vec2, Vec2)>[
            (Vec2(left, cy), tip),
            (Vec2(right - headLen, cy - headHalf), tip),
            (tip, Vec2(right - headLen, cy + headHalf)),
          ]),
        );

      case PresetShapeKind.cartesianAxes:
        final data = StemShapesGeometry.buildCartesianAxes(
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          strokeWidth: strokeWidth,
          mode: cartesianAxesMode,
          tickCount: cartesianTickCount,
        );
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(_stemDataToSegments(data)),
        );

      case PresetShapeKind.vector:
        final data = StemShapesGeometry.buildVector(
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          strokeWidth: strokeWidth,
          startNorm: vectorStartNorm,
          endNorm: vectorEndNorm,
        );
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(_stemDataToSegments(data)),
        );

      case PresetShapeKind.curlyBracket:
        final data = StemShapesGeometry.buildCurlyBracket(
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          orientation: bracketOrientation,
          stepsPerSegment: 6,
        );
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(_stemDataToSegments(data)),
        );

      case PresetShapeKind.polyline:
        final data = StemShapesGeometry.buildPolyline(
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          normalizedPoints: polylinePoints,
          closed: polylineClosed,
        );
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: polylineClosed && data.fillPolygons.isNotEmpty,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(_stemDataToSegments(data)),
        );

      case PresetShapeKind.parabola:
        final segs = <(Vec2, Vec2)>[];
        const steps = 8;
        Vec2? prev;
        for (var i = 0; i <= steps; i++) {
          final t = -1.0 + 2.0 * (i / steps);
          final px = cx + t * (width * 0.48);
          final py = bottom - (1.0 - t * t) * (height * 0.92);
          final pt = Vec2(px, py);
          if (prev != null) segs.add((prev, pt));
          prev = pt;
        }
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(segs),
        );

      case PresetShapeKind.circle:
      case PresetShapeKind.sphere:
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          isEllipse: rotationRadians == 0.0,
          strokeWidth: strokeWidth,
          segments: rotationRadians == 0.0
              ? const <(Vec2, Vec2)>[]
              : _rotateSegments(<(Vec2, Vec2)>[
                  (Vec2(left, top), Vec2(right, top)),
                  (Vec2(right, top), Vec2(right, bottom)),
                  (Vec2(right, bottom), Vec2(left, bottom)),
                  (Vec2(left, bottom), Vec2(left, top)),
                ]),
        );

      case PresetShapeKind.triangle:
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(<(Vec2, Vec2)>[
            (Vec2(cx, top), Vec2(right, bottom)),
            (Vec2(right, bottom), Vec2(left, bottom)),
            (Vec2(left, bottom), Vec2(cx, top)),
          ]),
        );

      case PresetShapeKind.rightTriangle:
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(<(Vec2, Vec2)>[
            (Vec2(left, top), Vec2(right, bottom)),
            (Vec2(right, bottom), Vec2(left, bottom)),
            (Vec2(left, bottom), Vec2(left, top)),
          ]),
        );

      case PresetShapeKind.diamond:
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(<(Vec2, Vec2)>[
            (Vec2(cx, top), Vec2(right, cy)),
            (Vec2(right, cy), Vec2(cx, bottom)),
            (Vec2(cx, bottom), Vec2(left, cy)),
            (Vec2(left, cy), Vec2(cx, top)),
          ]),
        );

      case PresetShapeKind.square:
      case PresetShapeKind.roundedRect:
      case PresetShapeKind.pentagon:
      case PresetShapeKind.hexagon:
      case PresetShapeKind.cuboid:
      case PresetShapeKind.squarePyramid:
      case PresetShapeKind.triangularPrism:
      case PresetShapeKind.cone:
      case PresetShapeKind.cylinder:
      case PresetShapeKind.hollowCylinder:
      case PresetShapeKind.paraboloid:
      case PresetShapeKind.frustum:
        return ScribbleShapeTarget(
          id: id,
          bounds: hitBounds,
          strokeWidth: strokeWidth,
          segments: _rotateSegments(<(Vec2, Vec2)>[
            (Vec2(left, top), Vec2(right, top)),
            (Vec2(right, top), Vec2(right, bottom)),
            (Vec2(right, bottom), Vec2(left, bottom)),
            (Vec2(left, bottom), Vec2(left, top)),
          ]),
        );
    }
  }

  ShapePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    PresetShapeKind? shapeKind,
    int? strokeColorArgb,
    double? strokeWidth,
    int? fillColorArgb,
    bool? colorFollowsTheme,
    StrokeLineType? lineStyle,
    double? rotationRadians,
    CartesianAxesMode? cartesianAxesMode,
    int? cartesianTickCount,
    Vec2? vectorStartNorm,
    Vec2? vectorEndNorm,
    CurlyBracketOrientation? bracketOrientation,
    List<Vec2>? polylinePoints,
    bool? polylineClosed,
    bool clearFill = false,
  }) =>
      ShapePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        shapeKind: shapeKind ?? this.shapeKind,
        strokeColorArgb: strokeColorArgb ?? this.strokeColorArgb,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        fillColorArgb: clearFill ? null : (fillColorArgb ?? this.fillColorArgb),
        colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
        lineStyle: lineStyle ?? this.lineStyle,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        cartesianAxesMode: cartesianAxesMode ?? this.cartesianAxesMode,
        cartesianTickCount: cartesianTickCount ?? this.cartesianTickCount,
        vectorStartNorm: vectorStartNorm ?? this.vectorStartNorm,
        vectorEndNorm: vectorEndNorm ?? this.vectorEndNorm,
        bracketOrientation: bracketOrientation ?? this.bracketOrientation,
        polylinePoints: polylinePoints ?? this.polylinePoints,
        polylineClosed: polylineClosed ?? this.polylineClosed,
      );

  @override
  ShapePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  ShapePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  ShapePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  ShapePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'shape',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        'shapeKind': shapeKind.name,
        'strokeColorArgb': strokeColorArgb,
        'strokeWidth': strokeWidth,
        'fillColorArgb': fillColorArgb,
        'colorFollowsTheme': colorFollowsTheme,
        if (lineStyle != StrokeLineType.solid) 'lineStyle': lineStyle.name,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        if (shapeKind == PresetShapeKind.cartesianAxes ||
            cartesianAxesMode != CartesianAxesMode.fourQuadrant)
          'axesMode': cartesianAxesMode.name,
        if (shapeKind == PresetShapeKind.cartesianAxes ||
            cartesianTickCount != 4)
          'axesTicks': cartesianTickCount,
        if (shapeKind == PresetShapeKind.vector ||
            vectorStartNorm != const Vec2(0.08, 0.85))
          'vectorStart': <double>[vectorStartNorm.x, vectorStartNorm.y],
        if (shapeKind == PresetShapeKind.vector ||
            vectorEndNorm != const Vec2(0.92, 0.15))
          'vectorEnd': <double>[vectorEndNorm.x, vectorEndNorm.y],
        if (shapeKind == PresetShapeKind.curlyBracket ||
            bracketOrientation != CurlyBracketOrientation.left)
          'bracketOrientation': bracketOrientation.name,
        if (polylinePoints.isNotEmpty)
          'polylinePoints': <List<double>>[
            for (final p in polylinePoints) <double>[p.x, p.y],
          ],
        if (polylineClosed) 'polylineClosed': true,
      };
}

final class TextPageObject extends PageObject {
  const TextPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.text = '',
    this.fontSize = 16.0,
    this.isBold = false,
    this.isItalic = false,
    this.align = TextObjectAlign.left,
    this.colorArgb = 0xFF1A1D24,
    this.colorFollowsTheme = true,
  });

  final String text;
  final double fontSize;
  final bool isBold;
  final bool isItalic;
  final TextObjectAlign align;
  final int colorArgb;
  final bool colorFollowsTheme;

  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  TextPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? text,
    double? fontSize,
    bool? isBold,
    bool? isItalic,
    TextObjectAlign? align,
    int? colorArgb,
    bool? colorFollowsTheme,
  }) =>
      TextPageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        text: text ?? this.text,
        fontSize: fontSize ?? this.fontSize,
        isBold: isBold ?? this.isBold,
        isItalic: isItalic ?? this.isItalic,
        align: align ?? this.align,
        colorArgb: colorArgb ?? this.colorArgb,
        colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
      );

  @override
  TextPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  TextPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  TextPageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  TextPageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'text',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        'text': text,
        'fontSize': fontSize,
        'isBold': isBold,
        'isItalic': isItalic,
        'align': align.name,
        'colorArgb': colorArgb,
        'colorFollowsTheme': colorFollowsTheme,
      };
}

final class ImagePageObject extends PageObject {
  const ImagePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    required this.imageRelPath,
    this.fallbackAbsPath,
  });

  /// Path relative to the app storage root (`notebooks/<id>/assets/<uuid>.ext`).
  final String imageRelPath;

  /// Fallback absolute path used in standalone non-persistent sessions.
  final String? fallbackAbsPath;

  ImagePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? imageRelPath,
    String? fallbackAbsPath,
  }) =>
      ImagePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        imageRelPath: imageRelPath ?? this.imageRelPath,
        fallbackAbsPath: fallbackAbsPath ?? this.fallbackAbsPath,
      );

  @override
  ImagePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  ImagePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  ImagePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  ImagePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'image',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        'imageRelPath': imageRelPath,
        if (fallbackAbsPath != null) 'fallbackAbsPath': fallbackAbsPath,
      };
}

final class StickyNotePageObject extends PageObject {
  const StickyNotePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.text = '',
    this.noteColor = StickyNoteColor.yellow,
    this.fontSize = 14.0,
  });

  final String text;
  final StickyNoteColor noteColor;
  final double fontSize;

  StickyNotePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? text,
    StickyNoteColor? noteColor,
    double? fontSize,
  }) =>
      StickyNotePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        text: text ?? this.text,
        noteColor: noteColor ?? this.noteColor,
        fontSize: fontSize ?? this.fontSize,
      );

  @override
  StickyNotePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  StickyNotePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  StickyNotePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  StickyNotePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'sticky',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        'text': text,
        'noteColor': noteColor.name,
        'fontSize': fontSize,
      };
}

/// Vector LaTeX equation object placed on a notebook page.
final class EquationPageObject extends PageObject {
  const EquationPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.latex = '',
    this.colorArgb = 0xFF1A1D24,
    this.colorFollowsTheme = true,
    this.fontSizePt = 22.0,
  });

  final String latex;
  final int colorArgb;
  final bool colorFollowsTheme;
  final double fontSizePt;

  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  EquationPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? latex,
    int? colorArgb,
    bool? colorFollowsTheme,
    double? fontSizePt,
  }) =>
      EquationPageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        latex: latex ?? this.latex,
        colorArgb: colorArgb ?? this.colorArgb,
        colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
        fontSizePt: fontSizePt ?? this.fontSizePt,
      );

  @override
  EquationPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  EquationPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  EquationPageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  EquationPageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'equation',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        'latex': latex,
        'colorArgb': colorArgb,
        'colorFollowsTheme': colorFollowsTheme,
        'fontSizePt': fontSizePt,
      };
}

/// Interactive active-recall Study Tape strip placed over notes to hide/reveal
/// answers or formulas on tap.
final class TapePageObject extends PageObject {
  const TapePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.colorArgb = defaultColorArgb,
    this.isRevealed = false,
    this.label,
  });

  static const int defaultColorArgb = 0xFFF59E0B;
  static const List<int> palette = <int>[
    0xFFF59E0B, // Warm Amber
    0xFF3B82F6, // Cobalt Blue
    0xFF10B981, // Emerald
    0xFFEC4899, // Rose Pink
    0xFF8B5CF6, // Violet
  ];

  final int colorArgb;
  final bool isRevealed;
  final String? label;

  TapePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    int? colorArgb,
    bool? isRevealed,
    String? label,
    bool clearLabel = false,
  }) =>
      TapePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        colorArgb: colorArgb ?? this.colorArgb,
        isRevealed: isRevealed ?? this.isRevealed,
        label: clearLabel ? null : (label ?? this.label),
      );

  @override
  TapePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  TapePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  TapePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  TapePageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'tape',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        'colorArgb': colorArgb,
        'isRevealed': isRevealed,
        if (label != null) 'label': label,
      };
}

/// Interactive internal hyperlink pill placed on a notebook page that jumps to
/// another page in the same notebook or in a different local notebook.
final class InternalLinkPageObject extends PageObject {
  const InternalLinkPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    super.rotationRadians = 0.0,
    this.targetNotebookId,
    this.targetPageId,
    this.targetPageIndex,
    this.label = '',
    this.colorArgb = defaultColorArgb,
    this.targetNotebookTitle,
  });

  static const int defaultColorArgb = 0xFF2563EB;
  static const List<int> palette = <int>[
    0xFF2563EB,
    0xFF7C3AED,
    0xFF0D9488,
    0xFFD97706,
    0xFFDC2626,
  ];

  /// Target notebook ID (`null` means same/current notebook; non-null may equal
  /// the current notebook ID or reference another local notebook).
  final String? targetNotebookId;

  /// Preferred stable page ID that survives page reordering and insertions.
  final String? targetPageId;

  /// Optional 0-based fallback page index when [targetPageId] is absent.
  final int? targetPageIndex;

  /// User-visible display label (e.g. `"Theorem 3"` or `"Page 4"`).
  final String label;

  /// Accent color ARGB for the link pill.
  final int colorArgb;

  /// Optional cached notebook title for cross-notebook link display.
  final String? targetNotebookTitle;

  bool isSameNotebook(String? currentNotebookId) =>
      targetNotebookId == null ||
      (currentNotebookId != null && targetNotebookId == currentNotebookId);

  InternalLinkPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    double? rotationRadians,
    String? targetNotebookId,
    bool clearTargetNotebookId = false,
    String? targetPageId,
    bool clearTargetPageId = false,
    int? targetPageIndex,
    bool clearTargetPageIndex = false,
    String? label,
    int? colorArgb,
    String? targetNotebookTitle,
    bool clearTargetNotebookTitle = false,
  }) =>
      InternalLinkPageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        rotationRadians: rotationRadians ?? this.rotationRadians,
        targetNotebookId: clearTargetNotebookId
            ? null
            : (targetNotebookId ?? this.targetNotebookId),
        targetPageId:
            clearTargetPageId ? null : (targetPageId ?? this.targetPageId),
        targetPageIndex: clearTargetPageIndex
            ? null
            : (targetPageIndex ?? this.targetPageIndex),
        label: label ?? this.label,
        colorArgb: colorArgb ?? this.colorArgb,
        targetNotebookTitle: clearTargetNotebookTitle
            ? null
            : (targetNotebookTitle ?? this.targetNotebookTitle),
      );

  @override
  InternalLinkPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  InternalLinkPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  InternalLinkPageObject copyWithLocked(bool locked) =>
      copyWith(isLocked: locked);

  @override
  InternalLinkPageObject copyWithRotation(double rotationRadians) =>
      copyWith(rotationRadians: rotationRadians);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'internal_link',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        if (rotationRadians != 0.0) 'rotationRadians': rotationRadians,
        if (targetNotebookId != null) 'targetNotebookId': targetNotebookId,
        if (targetPageId != null) 'targetPageId': targetPageId,
        if (targetPageIndex != null) 'targetPageIndex': targetPageIndex,
        'label': label,
        'colorArgb': colorArgb,
        if (targetNotebookTitle != null)
          'targetNotebookTitle': targetNotebookTitle,
      };
}

/// Persisted sidecar payload saved alongside `<pageId>.ink` as `<pageId>.json`.
///
/// Stores page objects (shapes, text boxes, images, sticky notes) plus page
/// metadata (`rotationQuarterTurns`, `isBookmarked`, `outlineTitle`) without
/// breaking SQLite or `.ink` binary compatibility.
final class PageSidecarData {
  const PageSidecarData({
    this.objects = const <PageObject>[],
    this.rotationQuarterTurns = 0,
    this.isBookmarked = false,
    this.outlineTitle,
  });

  static const PageSidecarData empty = PageSidecarData();

  final List<PageObject> objects;
  final int rotationQuarterTurns;
  final bool isBookmarked;

  /// Optional user-defined outline / TOC heading for this page.
  final String? outlineTitle;

  bool get hasOutlineTitle =>
      outlineTitle != null && outlineTitle!.trim().isNotEmpty;

  bool get isEmpty =>
      objects.isEmpty &&
      rotationQuarterTurns == 0 &&
      !isBookmarked &&
      !hasOutlineTitle;

  String encodeJson() {
    final normalizedTitle = outlineTitle?.trim();
    return jsonEncode(<String, Object?>{
      'version': 1,
      'rotationQuarterTurns': rotationQuarterTurns % 4,
      'isBookmarked': isBookmarked,
      if (normalizedTitle != null && normalizedTitle.isNotEmpty)
        'outlineTitle': normalizedTitle,
      'objects': [for (final obj in objects) obj.toJson()],
    });
  }

  static PageSidecarData decodeJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) return PageSidecarData.empty;
    final rot = ((decoded['rotationQuarterTurns'] as num?)?.toInt() ?? 0) % 4;
    final bookmarked = (decoded['isBookmarked'] as bool?) ?? false;
    final rawTitle = decoded['outlineTitle'];
    final parsedTitle = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : null;
    final rawObjs = decoded['objects'];
    final parsedObjects = <PageObject>[];
    if (rawObjs is List<Object?>) {
      for (final entry in rawObjs) {
        if (entry is Map<String, Object?>) {
          final obj = PageObject.fromJson(entry);
          if (obj != null) parsedObjects.add(obj);
        }
      }
    }
    return PageSidecarData(
      objects: parsedObjects,
      rotationQuarterTurns: rot,
      isBookmarked: bookmarked,
      outlineTitle: parsedTitle,
    );
  }
}
