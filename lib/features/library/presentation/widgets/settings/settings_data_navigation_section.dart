// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import 'settings_section_primitives.dart';

/// Sync & Portable Archive and local SQLite Backup navigation entries for
/// [SettingsDialog].
class SettingsDataNavigationSection extends StatelessWidget {
  const SettingsDataNavigationSection({
    super.key,
    required this.onOpenBackups,
    this.onOpenSync,
  });

  final VoidCallback onOpenBackups;
  final VoidCallback? onOpenSync;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = settingsSubTextColor(isDark: isDark);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 4. Sync & Portable Archive entry
        if (onOpenSync != null)
          Semantics(
            button: true,
            child: ListTile(
              key: const Key('settings_open_sync_tile'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.sync_rounded),
              title: Text(
                l10n.settingsSyncTitle,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                l10n.settingsSyncSub,
                style: TextStyle(fontSize: 11.5, color: subColor),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.of(context).pop();
                onOpenSync!();
              },
            ),
          ),

        // 5. Backups entry
        Semantics(
          button: true,
          child: ListTile(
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
        ),
      ],
    );
  }
}
