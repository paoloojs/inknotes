/// Supported drawing ink tools in the pure engine.
///
/// Enum order is persisted in `.ink` binary files: always append new tool types
/// at the end to preserve backward compatibility with existing notebooks.
enum InkToolType {
  /// Crisp, uniform width (minimal thinning ~0.10), zero abrupt width jumps.
  ballpoint,

  /// Expressive nib with pressure + velocity thinning (~0.50) and tapered tips.
  fountainPen,

  /// Calligraphic brush with high thinning (~0.80), high smoothing, wide dynamic range.
  brushPen,

  /// Translucent, constant-width marker rendered behind/blended over ink.
  highlighter,

  /// Subtle semi-transparent graphite pencil (~0.55 opacity) with subtle grain texture.
  pencil,
}

/// Stroke path pattern style.
enum StrokeLineType {
  /// Continuous filled/stroked ink path (default).
  solid,

  /// Evenly spaced dashes following the smoothed stroke centerline.
  dashed,

  /// Evenly spaced circular dots following the smoothed stroke centerline.
  dotted,
}

/// Visual and behavioral style of a [Stroke].
///
/// Uses raw 32-bit ARGB integers for color so `core/ink_engine` stays free of
/// Flutter UI dependencies.
final class StrokeStyle {
  const StrokeStyle({
    required this.toolType,
    required this.colorArgb,
    required this.baseWidth,
    this.opacity = 1.0,
    this.smoothing = 0.55,
    this.streamline = 0.45,
    this.pressureSensitivity = 0.70,
    this.simulatePressure = true,
    this.colorFollowsTheme = false,
    this.lineType = StrokeLineType.solid,
    this.isUniformShape = false,
  });

  final InkToolType toolType;
  final int colorArgb;
  final double baseWidth;
  final double opacity;

  /// Curve smoothing intensity (`0.0..1.0`).
  final double smoothing;

  /// Input stabilization / tremor reduction (`0.0..1.0`).
  final double streamline;

  /// Scales pressure & velocity-driven width variation (`0.0..1.0`).
  final double pressureSensitivity;

  /// When true and input has no hardware pressure (or sends constant pressure),
  /// derives natural pressure variation from pointer velocity.
  final bool simulatePressure;

  /// When true, ink renders in dark ink on light paper and light ink on dark
  /// paper automatically, keeping explicit semantic colors untouched.
  final bool colorFollowsTheme;

  /// Pattern style for the stroke (`solid`, `dashed`, or `dotted`).
  final StrokeLineType lineType;

  /// When true (used for Hold-to-Shape recognized primitives), renders as a
  /// constant-width stroke with `StrokeCap.round` and `StrokeJoin.round` and
  /// zero start/end tapering so closed shapes have uniform thickness all around.
  final bool isUniformShape;

  bool get isHighlighter => toolType == InkToolType.highlighter;
  bool get isPencil => toolType == InkToolType.pencil;

  /// Resolves the effective ARGB color for a light or dark page surface.
  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme || isHighlighter) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  /// Upper bound on half-width used to inflate bounding boxes conservatively.
  double get maxRadius {
    final factor = switch (toolType) {
      InkToolType.ballpoint => 1.12,
      InkToolType.fountainPen => 1.50,
      InkToolType.brushPen => 1.90,
      InkToolType.highlighter => 1.05,
      InkToolType.pencil => 1.20,
    };
    return (baseWidth * 0.5) * factor;
  }

  StrokeStyle copyWith({
    InkToolType? toolType,
    int? colorArgb,
    double? baseWidth,
    double? opacity,
    double? smoothing,
    double? streamline,
    double? pressureSensitivity,
    bool? simulatePressure,
    bool? colorFollowsTheme,
    StrokeLineType? lineType,
    bool? isUniformShape,
  }) =>
      StrokeStyle(
        toolType: toolType ?? this.toolType,
        colorArgb: colorArgb ?? this.colorArgb,
        baseWidth: baseWidth ?? this.baseWidth,
        opacity: opacity ?? this.opacity,
        smoothing: smoothing ?? this.smoothing,
        streamline: streamline ?? this.streamline,
        pressureSensitivity: pressureSensitivity ?? this.pressureSensitivity,
        simulatePressure: simulatePressure ?? this.simulatePressure,
        colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
        lineType: lineType ?? this.lineType,
        isUniformShape: isUniformShape ?? this.isUniformShape,
      );

  @override
  bool operator ==(Object other) =>
      other is StrokeStyle &&
      toolType == other.toolType &&
      colorArgb == other.colorArgb &&
      baseWidth == other.baseWidth &&
      opacity == other.opacity &&
      smoothing == other.smoothing &&
      streamline == other.streamline &&
      pressureSensitivity == other.pressureSensitivity &&
      simulatePressure == other.simulatePressure &&
      colorFollowsTheme == other.colorFollowsTheme &&
      lineType == other.lineType &&
      isUniformShape == other.isUniformShape;

  @override
  int get hashCode => Object.hash(
        toolType,
        colorArgb,
        baseWidth,
        opacity,
        smoothing,
        streamline,
        pressureSensitivity,
        simulatePressure,
        colorFollowsTheme,
        lineType,
        isUniformShape,
      );
}
