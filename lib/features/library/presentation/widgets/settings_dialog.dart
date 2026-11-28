import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../shared/theme/theme_provider.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../editor/state/editor_providers.dart';

/// Clean Settings dialog allowing the user to switch the app ThemeMode
/// (Dark, Light, System), app Language (System, English, Italiano), and access
/// local SQLite backup status.
class SettingsDialog extends ConsumerWidget {
  const SettingsDialog({
    super.key,
    required this.onOpenBackups,
  });

  final VoidCallback onOpenBackups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final currentMode = ref.watch(themeModeProvider);
    final themeNotifier = ref.read(themeModeProvider.notifier);
    final currentLang = ref.watch(editorToolProvider.select((s) => s.language));
    final editorNotifier = ref.read(editorToolProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.settings_outlined),
          const SizedBox(width: 8),
          Text(l10n.settingsTitle),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Theme selector
              Text(
                l10n.settingsThemeSection,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsThemeHint,
                style: TextStyle(fontSize: 12, color: subColor),
              ),
              const SizedBox(height: 10),
              _ThemeOptionTile(
                icon: Icons.dark_mode_rounded,
                title: l10n.settingsThemeDark,
                subtitle: l10n.settingsThemeDarkSub,
                selected: currentMode == ThemeMode.dark,
                onTap: () => themeNotifier.setThemeMode(ThemeMode.dark),
              ),
              const SizedBox(height: 6),
              _ThemeOptionTile(
                icon: Icons.light_mode_rounded,
                title: l10n.settingsThemeLight,
                subtitle: l10n.settingsThemeLightSub,
                selected: currentMode == ThemeMode.light,
                onTap: () => themeNotifier.setThemeMode(ThemeMode.light),
              ),
              const SizedBox(height: 6),
              _ThemeOptionTile(
                icon: Icons.brightness_auto_rounded,
                title: l10n.settingsThemeSystem,
                subtitle: l10n.settingsThemeSystemSub,
                selected: currentMode == ThemeMode.system,
                onTap: () => themeNotifier.setThemeMode(ThemeMode.system),
              ),

              const Divider(height: 24),

              // 2. Language selector (System / English / Italiano)
              Text(
                l10n.settingsLanguageSection,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsLanguageHint,
                style: TextStyle(fontSize: 12, color: subColor),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _LanguageChip(
                      key: const Key('language_option_system'),
                      label: l10n.settingsLanguageSystem,
                      selected: currentLang == AppLanguage.system,
                      onTap: () => editorNotifier.setLanguage(
                        AppLanguage.system,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _LanguageChip(
                      key: const Key('language_option_en'),
                      label: l10n.settingsLanguageEnglish,
                      selected: currentLang == AppLanguage.en,
                      onTap: () => editorNotifier.setLanguage(AppLanguage.en),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _LanguageChip(
                      key: const Key('language_option_it'),
                      label: l10n.settingsLanguageItalian,
                      selected: currentLang == AppLanguage.it,
                      onTap: () => editorNotifier.setLanguage(AppLanguage.it),
                    ),
                  ),
                ],
              ),

              const Divider(height: 24),

              // 3. Backups entry
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.backup_outlined),
                title: Text(
                  l10n.settingsBackupsTitle,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  l10n.settingsBackupsSub,
                  style: TextStyle(fontSize: 11.5, color: subColor),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(context).pop();
                  onOpenBackups();
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonDone),
        ),
      ],
    );
  }
}

class _LanguageChip extends StatelessWidget {
  const _LanguageChip({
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

    return Material(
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
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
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

    return Material(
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
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B),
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
    );
  }
}
