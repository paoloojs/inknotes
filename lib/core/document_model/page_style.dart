// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Built-in vector paper background templates (extended set).
enum PaperTemplate {
  dotted,
  lined,
  linedWide,
  grid,
  gridSmall,
  hexagonal,
  blank,
  engineeringGrid,
  isometric,
  cornell;

  static PaperTemplate fromStorageName(String? value) {
    if (value == null) return PaperTemplate.dotted;
    for (final t in PaperTemplate.values) {
      if (t.name == value) return t;
    }
    return PaperTemplate.dotted;
  }
}

/// Supported paper background surface presets.
enum PageBackground {
  white(0xFFFFFDF9, isDark: false),
  cream(0xFFFBF5E6, isDark: false),
  dark(0xFF181C24, isDark: true);

  const PageBackground(this.colorArgb, {required this.isDark});

  final int colorArgb;
  final bool isDark;

  static PageBackground fromStorageName(String? value) {
    if (value == null) return PageBackground.white;
    for (final bg in PageBackground.values) {
      if (bg.name == value) return bg;
    }
    return PageBackground.white;
  }
}

/// Visual configuration of a page surface (background color + vector ruling).
final class PageStyle {
  const PageStyle({
    this.template = PaperTemplate.dotted,
    this.background = PageBackground.white,
  });

  final PaperTemplate template;
  final PageBackground background;

  bool get isDark => background.isDark;
  int get backgroundColorArgb => background.colorArgb;

  PageStyle copyWith({PaperTemplate? template, PageBackground? background}) =>
      PageStyle(
        template: template ?? this.template,
        background: background ?? this.background,
      );

  @override
  bool operator ==(Object other) =>
      other is PageStyle &&
      template == other.template &&
      background == other.background;

  @override
  int get hashCode => Object.hash(template, background);
}
