// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Orientation options for notebook pages created from a [PageSizePreset].
enum PageOrientation {
  portrait,
  landscape;

  static PageOrientation fromStorageName(String? value) {
    if (value == null) return PageOrientation.portrait;
    for (final orientation in PageOrientation.values) {
      if (orientation.name == value) return orientation;
    }
    return PageOrientation.portrait;
  }
}

/// Standard logical page-size presets (in PDF points, 1 pt = 1/72 inch)
/// offered when creating a new notebook.
enum PageSizePreset {
  a4(595.0, 842.0),
  a5(420.0, 595.0),
  usLetter(612.0, 792.0),
  widescreen(960.0, 540.0);

  const PageSizePreset(this.baseWidthPt, this.baseHeightPt);

  final double baseWidthPt;
  final double baseHeightPt;

  PageOrientation get defaultOrientation => this == PageSizePreset.widescreen
      ? PageOrientation.landscape
      : PageOrientation.portrait;

  ({double widthPt, double heightPt}) dimensionsFor(
    PageOrientation orientation,
  ) {
    final shortSide = baseWidthPt < baseHeightPt ? baseWidthPt : baseHeightPt;
    final longSide = baseWidthPt > baseHeightPt ? baseWidthPt : baseHeightPt;
    return switch (orientation) {
      PageOrientation.portrait => (widthPt: shortSide, heightPt: longSide),
      PageOrientation.landscape => (widthPt: longSide, heightPt: shortSide),
    };
  }

  static PageSizePreset fromStorageName(String? value) {
    if (value == null) return PageSizePreset.a4;
    for (final preset in PageSizePreset.values) {
      if (preset.name == value) return preset;
    }
    return PageSizePreset.a4;
  }
}
