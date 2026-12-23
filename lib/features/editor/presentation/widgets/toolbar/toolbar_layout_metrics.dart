// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Responsive breakpoint tiers for the InkNotes-native editor toolbar.
enum ToolbarLayoutTier {
  /// Safety-net horizontal scroll fallback for narrow phones / split-screen
  /// widths below `480 dp`.
  narrowScrollable,

  /// Tablet portrait (`480..779 dp` effective toolbar width, covering `600×960`
  /// and `768×1024`): single active pen slot + quick `1/2/3` switcher; page
  /// indicator moves to the bottom HUD pill next to zoom; zero scroll `>= 600 dp`.
  portraitCompact,

  /// Standard tablet landscape (`780..999 dp` effective toolbar width, covering
  /// `800×600` and `840+`): all 3 pen slots visible; compact `1/N` page
  /// indicator in top bar; zero horizontal scroll.
  landscapeStandard,

  /// Wide landscape & desktop (`>= 1000 dp` effective toolbar width, covering
  /// `1040+`, `1280×800`, `1440×900`): all 3 pen slots visible; `< 1/N >` page
  /// nav in top bar; Equation & Sticky Note promoted to first-level access.
  landscapeWide,
}

/// Deterministic layout metrics for [ToolbarLayoutTier] ensuring crisp
/// `40 dp` touch heights, zero overflow, and zero scroll on tablet viewports.
final class ToolbarLayoutMetrics {
  const ToolbarLayoutMetrics({
    required this.tier,
    required this.buttonWidth,
    required this.buttonHeight,
    required this.iconSize,
    required this.dividerHorizontalMargin,
    required this.barHorizontalPadding,
    required this.barVerticalPadding,
  });

  static const double narrowScrollThreshold = 480.0;

  /// Effective toolbar width threshold separating Portrait (`600`, `768`) from
  /// Landscape (`800`, `840+`). Matches `viewportWidth >= 800` after insets.
  static const double landscapeThreshold = 780.0;

  /// Viewport width threshold used by bottom overlays (zoom/page pill) to stay
  /// strictly synchronized with the top bar's Portrait vs Landscape split.
  static const double landscapeViewportThreshold = 800.0;

  /// Effective toolbar width threshold for wide Landscape (`1040+`, `1280`, `1440`).
  static const double wideLandscapeThreshold = 1000.0;

  static const double fullTargetWidthThreshold = 660.0;

  final ToolbarLayoutTier tier;
  final double buttonWidth;
  final double buttonHeight;
  final double iconSize;
  final double dividerHorizontalMargin;
  final double barHorizontalPadding;
  final double barVerticalPadding;

  bool get isNarrowFallback => tier == ToolbarLayoutTier.narrowScrollable;
  bool get isPortraitOrNarrow =>
      tier == ToolbarLayoutTier.narrowScrollable ||
      tier == ToolbarLayoutTier.portraitCompact;
  bool get isLandscape =>
      tier == ToolbarLayoutTier.landscapeStandard ||
      tier == ToolbarLayoutTier.landscapeWide;
  bool get showAllPenSlots => isLandscape;
  bool get showTopPageIndicator => isLandscape;
  bool get showPageStepArrows => tier == ToolbarLayoutTier.landscapeWide;
  bool get showPromotedInsertTools => tier == ToolbarLayoutTier.landscapeWide;

  /// Resolves layout metrics for an available toolbar [width] in logical px.
  factory ToolbarLayoutMetrics.forWidth(
    double width, {
    required bool hasBackButton,
  }) {
    if (width < narrowScrollThreshold) {
      return const ToolbarLayoutMetrics(
        tier: ToolbarLayoutTier.narrowScrollable,
        buttonWidth: 36.0,
        buttonHeight: 40.0,
        iconSize: 18.0,
        dividerHorizontalMargin: 2.0,
        barHorizontalPadding: 4.0,
        barVerticalPadding: 4.0,
      );
    }
    if (width < landscapeThreshold) {
      final isTightPortrait = width < fullTargetWidthThreshold;
      final btnW = isTightPortrait ? (hasBackButton ? 34.0 : 35.0) : 40.0;
      return ToolbarLayoutMetrics(
        tier: ToolbarLayoutTier.portraitCompact,
        buttonWidth: btnW,
        buttonHeight: 40.0,
        iconSize: isTightPortrait ? 18.0 : 19.0,
        dividerHorizontalMargin: isTightPortrait ? 2.0 : 3.5,
        barHorizontalPadding: isTightPortrait ? 4.0 : 6.0,
        barVerticalPadding: 4.0,
      );
    }
    if (width < wideLandscapeThreshold) {
      final isCompactLandscape = width < 820.0;
      return ToolbarLayoutMetrics(
        tier: ToolbarLayoutTier.landscapeStandard,
        buttonWidth: isCompactLandscape ? 37.0 : 40.0,
        buttonHeight: 40.0,
        iconSize: 19.0,
        dividerHorizontalMargin: isCompactLandscape ? 2.5 : 4.0,
        barHorizontalPadding: 6.0,
        barVerticalPadding: 4.0,
      );
    }
    return const ToolbarLayoutMetrics(
      tier: ToolbarLayoutTier.landscapeWide,
      buttonWidth: 40.0,
      buttonHeight: 40.0,
      iconSize: 19.0,
      dividerHorizontalMargin: 5.0,
      barHorizontalPadding: 8.0,
      barVerticalPadding: 4.0,
    );
  }
}
