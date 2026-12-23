// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../data/google_drive_oauth_client.dart';
import 'sync_status_and_progress_section.dart';

/// Google Drive opt-in sync configuration section: storage scope selector,
/// optional OAuth Client ID/Secret overrides, missing Client ID warning banner,
/// and Connect/Disconnect/Test/Sync actions.
class GoogleDriveSyncSection extends StatelessWidget {
  const GoogleDriveSyncSection({
    super.key,
    required this.scope,
    required this.clientIdController,
    required this.clientSecretController,
    required this.hasClientId,
    required this.isConnected,
    required this.isBusy,
    required this.onSelectScope,
    required this.onClientIdChanged,
    required this.onClientSecretChanged,
    required this.onConnect,
    required this.onDisconnect,
    required this.onTestConnection,
    required this.onSyncNow,
  });

  final GoogleDriveScope scope;
  final TextEditingController clientIdController;
  final TextEditingController clientSecretController;
  final bool hasClientId;
  final bool isConnected;
  final bool isBusy;
  final ValueChanged<GoogleDriveScope> onSelectScope;
  final ValueChanged<String> onClientIdChanged;
  final ValueChanged<String> onClientSecretChanged;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final VoidCallback onTestConnection;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.syncGDriveScopeLabel,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SyncModeChip(
                key: const Key('sync_gdrive_scope_appdata'),
                label: l10n.syncGDriveScopeAppData,
                selected: scope == GoogleDriveScope.appDataFolder,
                onTap: isBusy
                    ? null
                    : () => onSelectScope(GoogleDriveScope.appDataFolder),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: SyncModeChip(
                key: const Key('sync_gdrive_scope_file'),
                label: l10n.syncGDriveScopeDriveFile,
                selected: scope == GoogleDriveScope.driveFile,
                onTap: isBusy
                    ? null
                    : () => onSelectScope(GoogleDriveScope.driveFile),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('sync_gdrive_client_id_field'),
          controller: clientIdController,
          enabled: !isBusy,
          decoration: InputDecoration(
            labelText: l10n.syncGDriveClientIdLabel,
            hintText: l10n.syncGDriveClientIdHint,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: onClientIdChanged,
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('sync_gdrive_client_secret_field'),
          controller: clientSecretController,
          enabled: !isBusy,
          obscureText: true,
          decoration: InputDecoration(
            labelText: l10n.syncGDriveClientSecretLabel,
            hintText: l10n.syncGDriveClientSecretHint,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: onClientSecretChanged,
        ),
        if (!hasClientId) ...[
          const SizedBox(height: 10),
          Container(
            key: const Key('sync_gdrive_missing_client_id_banner'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF92400E)
                    : const Color(0xFFFDE68A),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 17,
                  color: isDark
                      ? const Color(0xFFFCD34D)
                      : const Color(0xFF92400E),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.syncGDriveMissingClientId,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? const Color(0xFFFCD34D)
                          : const Color(0xFF92400E),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!isConnected)
              FilledButton.icon(
                key: const Key('sync_gdrive_connect_button'),
                onPressed: isBusy ? null : onConnect,
                icon: const Icon(Icons.login_rounded, size: 18),
                label: Text(l10n.syncGDriveConnectButton),
              )
            else
              OutlinedButton.icon(
                key: const Key('sync_gdrive_disconnect_button'),
                onPressed: isBusy ? null : onDisconnect,
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: Text(l10n.syncGDriveDisconnectButton),
              ),
            OutlinedButton.icon(
              key: const Key('sync_gdrive_test_button'),
              onPressed: isBusy ? null : onTestConnection,
              icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
              label: Text(l10n.syncTestConnectionButton),
            ),
            FilledButton.icon(
              key: const Key('sync_gdrive_now_button'),
              onPressed: isBusy ? null : onSyncNow,
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: Text(l10n.syncNowButton),
            ),
          ],
        ),
      ],
    );
  }
}
