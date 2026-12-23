// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import 'settings_section_primitives.dart';

/// Theme (Dark / Light / System) and Language (System / English / Italiano)
/// configuration sections for [SettingsDialog].
class SettingsAppearanceSection extends StatelessWidget {
  const SettingsAppearanceSection({
    super.key,
    required this.currentMode,
    required this.onThemeModeChanged,
    required this.languageOptions,
  });

  final ThemeMode currentMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final List<SettingsOptionChipItem> languageOptions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Theme selector
        SettingsSectionHeader(
          title: l10n.settingsThemeSection,
          hint: l10n.settingsThemeHint,
        ),
        const SizedBox(height: 10),
        SettingsThemeOptionTile(
          icon: Icons.dark_mode_rounded,
          title: l10n.settingsThemeDark,
          subtitle: l10n.settingsThemeDarkSub,
          selected: currentMode == ThemeMode.dark,
          onTap: () => onThemeModeChanged(ThemeMode.dark),
        ),
        const SizedBox(height: 6),
        SettingsThemeOptionTile(
          icon: Icons.light_mode_rounded,
          title: l10n.settingsThemeLight,
          subtitle: l10n.settingsThemeLightSub,
          selected: currentMode == ThemeMode.light,
          onTap: () => onThemeModeChanged(ThemeMode.light),
        ),
        const SizedBox(height: 6),
        SettingsThemeOptionTile(
          icon: Icons.brightness_auto_rounded,
          title: l10n.settingsThemeSystem,
          subtitle: l10n.settingsThemeSystemSub,
          selected: currentMode == ThemeMode.system,
          onTap: () => onThemeModeChanged(ThemeMode.system),
        ),

        const Divider(height: 24),

        // 2. Language selector (System / English / Italiano)
        SettingsSectionHeader(
          title: l10n.settingsLanguageSection,
          hint: l10n.settingsLanguageHint,
        ),
        const SizedBox(height: 10),
        SettingsOptionChipRow(items: languageOptions),
      ],
    );
  }
}
