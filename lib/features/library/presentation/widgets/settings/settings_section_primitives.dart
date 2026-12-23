// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

/// Semantic color tone for inline status banners inside [SettingsDialog].
enum SettingsBannerTone { info, success, error }

/// Resolved palette for a settings status banner.
class SettingsBannerColors {
  const SettingsBannerColors({
    required this.background,
    required this.border,
    required this.foreground,
    required this.icon,
  });

  final Color background;
  final Color border;
  final Color foreground;
  final IconData icon;
}

/// Secondary muted text color shared by settings hints and subtitles.
Color settingsSubTextColor({required bool isDark}) =>
    isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

/// Resolves light/dark surface, border, foreground, and icon styling for
/// [tone].
SettingsBannerColors resolveSettingsBannerColors(
  SettingsBannerTone tone, {
  required bool isDark,
}) {
  return switch (tone) {
    SettingsBannerTone.success => SettingsBannerColors(
      background: isDark ? const Color(0xFF0F291E) : const Color(0xFFECFDF5),
      border: isDark ? const Color(0xFF166534) : const Color(0xFFA7F3D0),
      foreground: isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46),
      icon: Icons.check_circle_outline_rounded,
    ),
    SettingsBannerTone.error => SettingsBannerColors(
      background: isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB),
      border: isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A),
      foreground: isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E),
      icon: Icons.warning_amber_rounded,
    ),
    SettingsBannerTone.info => SettingsBannerColors(
      background: isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC),
      border: isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0),
      foreground: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
      icon: Icons.info_outline_rounded,
    ),
  };
}

/// Immutable descriptor for one selectable option in [SettingsOptionChipRow].
class SettingsOptionChipItem {
  const SettingsOptionChipItem({
    this.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key? key;
  final String label;
  final bool selected;
  final VoidCallback onTap;
}

/// Accessible section title with optional secondary hint line.
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader({
    super.key,
    required this.title,
    this.hint,
    this.hintFontSize = 12,
  });

  final String title;
  final String? hint;
  final double hintFontSize;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = settingsSubTextColor(isDark: isDark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
        ),
        if (hint != null) ...[
          const SizedBox(height: 4),
          Text(
            hint!,
            style: TextStyle(fontSize: hintFontSize, color: subColor),
          ),
        ],
      ],
    );
  }
}

/// Horizontal row of equally-sized [SettingsOptionChip] items.
class SettingsOptionChipRow extends StatelessWidget {
  const SettingsOptionChipRow({super.key, this.rowKey, required this.items});

  final Key? rowKey;
  final List<SettingsOptionChipItem> items;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) {
        children.add(const SizedBox(width: 6));
      }
      final item = items[i];
      children.add(
        Expanded(
          child: SettingsOptionChip(
            key: item.key,
            label: item.label,
            selected: item.selected,
            onTap: item.onTap,
          ),
        ),
      );
    }
    return Row(key: rowKey, children: children);
  }
}

/// Compact selectable option chip used for language and stylus button settings.
class SettingsOptionChip extends StatelessWidget {
  const SettingsOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = selected
        ? (isDark ? const Color(0xFF1D3461) : const Color(0xFFEFF6FF))
        : (isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC));
    final border = selected
        ? const Color(0xFF3B82F6)
        : (isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0));
    final fg = selected
        ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8))
        : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155));

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border, width: selected ? 1.5 : 1.0),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(Icons.check_rounded, size: 15, color: fg),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Selectable card tile used for Dark / Light / System theme choices.
class SettingsThemeOptionTile extends StatelessWidget {
  const SettingsThemeOptionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = selected
        ? (isDark ? const Color(0xFF1D3461) : const Color(0xFFEFF6FF))
        : (isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC));
    final border = selected
        ? const Color(0xFF3B82F6)
        : (isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0));

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border, width: selected ? 1.5 : 1.0),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected
                      ? const Color(0xFF60A5FA)
                      : (isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF475569)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: settingsSubTextColor(isDark: isDark),
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 19,
                    color: Color(0xFF3B82F6),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Inline status banner styled by [tone] with optional live-region semantics.
class SettingsStatusMessageBox extends StatelessWidget {
  const SettingsStatusMessageBox({
    super.key,
    required this.message,
    required this.tone,
    this.liveRegion = false,
  });

  final String message;
  final SettingsBannerTone tone;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = resolveSettingsBannerColors(tone, isDark: isDark);

    final box = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(palette.icon, size: 17, color: palette.foreground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.foreground,
              ),
            ),
          ),
        ],
      ),
    );

    if (!liveRegion) return box;
    return Semantics(liveRegion: true, child: box);
  }
}

/// Neutral progress banner shown while checking updates or scanning/repairing.
class SettingsLoadingBanner extends StatelessWidget {
  const SettingsLoadingBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = resolveSettingsBannerColors(
      SettingsBannerTone.info,
      isDark: isDark,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
