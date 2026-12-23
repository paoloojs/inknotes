// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';

/// WebDAV server configuration (URL, username, in-memory session password)
/// with Test Connection and Sync Now actions.
class WebDavSyncSection extends StatelessWidget {
  const WebDavSyncSection({
    super.key,
    required this.urlController,
    required this.usernameController,
    required this.passwordController,
    required this.isBusy,
    required this.onUrlChanged,
    required this.onUsernameChanged,
    required this.onPasswordChanged,
    required this.onTestConnection,
    required this.onSyncNow,
    this.hasCustomCa = false,
    this.customCaFileName = '',
    this.onImportCustomCa,
    this.onRemoveCustomCa,
  });

  final TextEditingController urlController;
  final TextEditingController usernameController;
  final TextEditingController passwordController;
  final bool isBusy;
  final ValueChanged<String> onUrlChanged;
  final ValueChanged<String> onUsernameChanged;
  final ValueChanged<String> onPasswordChanged;
  final VoidCallback onTestConnection;
  final VoidCallback onSyncNow;
  final bool hasCustomCa;
  final String customCaFileName;
  final VoidCallback? onImportCustomCa;
  final VoidCallback? onRemoveCustomCa;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final effectiveCaName = customCaFileName.trim().isNotEmpty
        ? customCaFileName.trim()
        : 'webdav_custom_ca.pem';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('sync_webdav_url_field'),
          controller: urlController,
          enabled: !isBusy,
          decoration: InputDecoration(
            labelText: l10n.syncWebDavUrlLabel,
            hintText: l10n.syncWebDavUrlHint,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: onUrlChanged,
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('sync_webdav_username_field'),
          controller: usernameController,
          enabled: !isBusy,
          decoration: InputDecoration(
            labelText: l10n.syncWebDavUsernameLabel,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: onUsernameChanged,
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('sync_webdav_password_field'),
          controller: passwordController,
          enabled: !isBusy,
          obscureText: true,
          decoration: InputDecoration(
            labelText: l10n.syncWebDavPasswordLabel,
            helperText: l10n.syncWebDavPasswordHint,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: onPasswordChanged,
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.45,
            ),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    hasCustomCa
                        ? Icons.verified_user_rounded
                        : Icons.shield_outlined,
                    size: 16,
                    color: hasCustomCa
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      l10n.syncWebDavCustomCaTitle,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                l10n.syncWebDavCustomCaHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                hasCustomCa
                    ? l10n.syncWebDavCustomCaConfigured(effectiveCaName)
                    : l10n.syncWebDavCustomCaNone,
                key: const Key('sync_webdav_ca_status_text'),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: hasCustomCa ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('sync_webdav_ca_import_button'),
                    onPressed: isBusy ? null : onImportCustomCa,
                    icon: const Icon(Icons.upload_file_rounded, size: 16),
                    label: Text(l10n.syncWebDavCustomCaImportButton),
                  ),
                  if (hasCustomCa)
                    TextButton.icon(
                      key: const Key('sync_webdav_ca_remove_button'),
                      onPressed: isBusy ? null : onRemoveCustomCa,
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      label: Text(l10n.syncWebDavCustomCaRemoveButton),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('sync_webdav_test_button'),
              onPressed: isBusy ? null : onTestConnection,
              icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
              label: Text(l10n.syncTestConnectionButton),
            ),
            FilledButton.icon(
              key: const Key('sync_webdav_now_button'),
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
