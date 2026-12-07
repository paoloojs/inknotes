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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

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
