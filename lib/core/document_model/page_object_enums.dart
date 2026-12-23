// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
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

/// Horizontal text alignment inside a `TextPageObject`.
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
