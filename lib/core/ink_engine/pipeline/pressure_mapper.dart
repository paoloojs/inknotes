// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../models/stroke_style.dart';

/// Per-tool physical stroke parameters modeled on the `perfect_freehand`
/// thinning model (`radius = size * (0.5 - thinning * (0.5 - pressure))`).
final class ToolPhysicsProfile {
  const ToolPhysicsProfile({
    required this.baseThinning,
    required this.velocityThinning,
    required this.taperStartFactor,
    required this.taperEndFactor,
    required this.smoothingBoost,
    required this.streamlineBoost,
    required this.minScale,
    required this.maxScale,
  });

  /// `perfect_freehand`-style thinning strength (`0.0..0.95`).
  final double baseThinning;

  /// Additional thinning at high stroke speed (0.0 for uniform ballpoint).
  final double velocityThinning;

  /// Entry tip taper window as a multiple of `baseWidth`.
  final double taperStartFactor;

  /// Exit tip taper window as a multiple of `baseWidth`.
  final double taperEndFactor;

  /// Extra curve smoothing bias for fluid tools (brush).
  final double smoothingBoost;

  /// Extra stabilization bias for calligraphic tools (brush).
  final double streamlineBoost;

  /// Lower bound multiplier on `baseWidth * 0.5`.
  final double minScale;

  /// Upper bound multiplier on `baseWidth * 0.5`.
  final double maxScale;
}

/// Maps normalized pressure (`0.0..1.0`), instantaneous stroke [velocity], and
/// [StrokeStyle] into a physical half-width (radius) using `perfect_freehand`
/// thinning with clearly differentiated pen profiles:
///
/// - **Ballpoint (Sfera):** uniform & crisp (`thinning ~0.10`), zero abrupt jumps.
/// - **Fountain Pen (Stilografica):** elegant pressure + velocity variation
///   (`thinning ~0.50`), lightly tapered entry/exit tips.
/// - **Brush Pen (Pennello):** expressive calligraphic range (`thinning ~0.80`),
///   high smoothing, dramatic contrast between hairline and thick strokes.
/// - **Pencil (Matita):** slender graphite nib (`thinning ~0.22`), subtle
///   pressure shading paired with semi-transparent grain texture.
/// - **Highlighter:** constant width (`thinning = 0.0`).
abstract final class PressureMapper {
  static ToolPhysicsProfile profileFor(InkToolType toolType) =>
      switch (toolType) {
        InkToolType.ballpoint => const ToolPhysicsProfile(
          baseThinning: 0.12,
          velocityThinning: 0.0,
          taperStartFactor: 0.0,
          taperEndFactor: 0.0,
          smoothingBoost: 0.0,
          streamlineBoost: 0.0,
          minScale: 0.88,
          maxScale: 1.08,
        ),
        InkToolType.fountainPen => const ToolPhysicsProfile(
          baseThinning: 0.72,
          velocityThinning: 0.20,
          taperStartFactor: 1.6,
          taperEndFactor: 3.4,
          smoothingBoost: 0.0,
          streamlineBoost: 0.0,
          minScale: 0.28,
          maxScale: 1.45,
        ),
        InkToolType.brushPen => const ToolPhysicsProfile(
          baseThinning: 0.88,
          velocityThinning: 0.16,
          taperStartFactor: 2.2,
          taperEndFactor: 4.6,
          smoothingBoost: 0.05,
          streamlineBoost: 0.0,
          minScale: 0.16,
          maxScale: 1.85,
        ),
        InkToolType.pencil => const ToolPhysicsProfile(
          baseThinning: 0.42,
          velocityThinning: 0.06,
          taperStartFactor: 0.9,
          taperEndFactor: 1.6,
          smoothingBoost: 0.0,
          streamlineBoost: 0.0,
          minScale: 0.45,
          maxScale: 1.20,
        ),
        InkToolType.highlighter => const ToolPhysicsProfile(
          baseThinning: 0.0,
          velocityThinning: 0.0,
          taperStartFactor: 0.0,
          taperEndFactor: 0.0,
          smoothingBoost: 0.0,
          streamlineBoost: 0.0,
          minScale: 1.0,
          maxScale: 1.0,
        ),
      };

  static double radiusFor({
    required double pressure,
    required StrokeStyle style,
    double velocity = 0.0,
    double taperFactor = 1.0,
  }) {
    final p = pressure.clamp(0.0, 1.0);
    final baseRadius = style.baseWidth * 0.5;
    if (style.isHighlighter) return baseRadius;

    final profile = profileFor(style.toolType);
    final sensitivity = style.pressureSensitivity.clamp(0.0, 1.0);
    final taper = taperFactor.clamp(0.08, 1.0);

    // Effective thinning scaled smoothly by user's Pressure Sensitivity slider.
    // At sensitivity=0%, stroke stays nearly uniform; at 70-100%, full character.
    final effectiveThinning =
        (profile.baseThinning * (0.10 + 1.15 * sensitivity)).clamp(0.0, 0.92);

    // Non-linear pressure shaping for natural nib feel (perfect_freehand easing).
    final shapedPressure = switch (style.toolType) {
      InkToolType.ballpoint => p,
      InkToolType.fountainPen => math.pow(p, 1.05).toDouble(),
      InkToolType.brushPen => math.pow(p, 1.08).toDouble(),
      InkToolType.pencil => math.pow(p, 0.96).toDouble(),
      InkToolType.highlighter => 0.5,
    };

    // Core perfect_freehand thinning formula centered around 0.5:
    // scale = 1.0 - thinning * (0.5 - p) * 2  => [1 - thinning, 1 + thinning]
    final pfScale = 1.0 - effectiveThinning * (1.0 - 2.0 * shapedPressure);

    // Gentle speed thinning for fountain pen & brush (zero for ballpoint).
    final speedNorm = (velocity / 1450.0).clamp(0.0, 1.0);
    final velocityFactor =
        1.0 -
        profile.velocityThinning * (0.35 + 0.65 * sensitivity) * speedNorm;

    // Additional top-end calligraphic flare for Brush Pen on heavy press.
    final brushBoost = style.toolType == InkToolType.brushPen
        ? (1.0 + 0.16 * sensitivity * shapedPressure)
        : 1.0;

    final clampedScale = (pfScale * velocityFactor * brushBoost).clamp(
      profile.minScale,
      profile.maxScale,
    );

    final minRadius = math.max(0.20, baseRadius * 0.14);
    return math.max(minRadius, baseRadius * clampedScale * taper);
  }
}
