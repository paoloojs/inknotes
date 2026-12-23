// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';

/// Local folder / Syncthing provider configuration and manual Sync Now section.
class SyncthingSyncSection extends StatelessWidget {
  const SyncthingSyncSection({
    super.key,
    required this.folderController,
    required this.isBusy,
    required this.onFolderChanged,
    required this.onPickFolder,
    required this.onSyncNow,
  });

  final TextEditingController folderController;
  final bool isBusy;
  final ValueChanged<String> onFolderChanged;
  final VoidCallback onPickFolder;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const Key('sync_syncthing_folder_field'),
                controller: folderController,
                enabled: !isBusy,
                decoration: InputDecoration(
                  labelText: l10n.syncSyncthingFolderLabel,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: onFolderChanged,
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const Key('sync_syncthing_pick_folder_button'),
              onPressed: isBusy ? null : onPickFolder,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: Text(l10n.syncSyncthingPickFolder),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          l10n.syncSyncthingHint,
          style: TextStyle(fontSize: 11.5, color: subColor),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('sync_syncthing_now_button'),
          onPressed: isBusy ? null : onSyncNow,
          icon: const Icon(Icons.sync_rounded, size: 18),
          label: Text(l10n.syncNowButton),
        ),
      ],
    );
  }
}
