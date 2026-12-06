import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../library/state/library_providers.dart';
import '../../data/local_folder_sync_provider.dart';
import '../../data/webdav_sync_provider.dart';
import '../../domain/sync_remote_provider.dart';
import '../../state/sync_providers.dart';

enum _SyncStatusTone { info, success, warning, error }

/// Offline-first Backup & Cross-Device Sync dialog supporting:
/// 1. Full-library portable `.inkpack` archive export & import.
/// 2. User-initiated Syncthing / local folder two-way sync.
/// 3. User-initiated WebDAV two-way sync (with strictly in-memory password).
class SyncSettingsDialog extends ConsumerStatefulWidget {
  const SyncSettingsDialog({
    super.key,
    this.pickExportArchivePath,
    this.pickImportArchivePath,
    this.pickSyncthingFolder,
    this.providerFactory,
  });

  final Future<String?> Function()? pickExportArchivePath;
  final Future<String?> Function()? pickImportArchivePath;
  final Future<String?> Function()? pickSyncthingFolder;
  final SyncRemoteProvider Function(
    SyncPreferences prefs,
    String webDavPassword,
  )? providerFactory;

  @override
  ConsumerState<SyncSettingsDialog> createState() => _SyncSettingsDialogState();
}

class _SyncSettingsDialogState extends ConsumerState<SyncSettingsDialog> {
  late final TextEditingController _syncthingFolderController;
  late final TextEditingController _webdavUrlController;
  late final TextEditingController _webdavUsernameController;
  late final TextEditingController _webdavPasswordController;

  bool _hasEditedSyncthing = false;
  bool _hasEditedWebDavUrl = false;
  bool _hasEditedWebDavUsername = false;
  bool _isBusy = false;
  String? _statusMessage;
  _SyncStatusTone _statusTone = _SyncStatusTone.info;

  @override
  void initState() {
    super.initState();
    final initialPrefs = ref.read(syncPreferencesProvider);
    final notifier = ref.read(syncPreferencesProvider.notifier);
    _syncthingFolderController = TextEditingController(
      text: initialPrefs.syncthingFolderPath,
    );
    _webdavUrlController = TextEditingController(
      text: initialPrefs.webdavUrl,
    );
    _webdavUsernameController = TextEditingController(
      text: initialPrefs.webdavUsername,
    );
    _webdavPasswordController = TextEditingController(
      text: notifier.sessionWebDavPassword,
    );
  }

  @override
  void dispose() {
    _syncthingFolderController.dispose();
    _webdavUrlController.dispose();
    _webdavUsernameController.dispose();
    _webdavPasswordController.dispose();
    super.dispose();
  }

  void _setStatus(String message, _SyncStatusTone tone) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusTone = tone;
    });
  }

  Future<void> _handleExportInkpack() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final inkpackService = ref.read(inkpackServiceProvider);

    setState(() => _isBusy = true);
    try {
      if (widget.pickExportArchivePath != null) {
        final destPath = await widget.pickExportArchivePath!();
        if (!mounted || destPath == null || destPath.trim().isEmpty) return;
        final result = await inkpackService.exportFullLibraryToInkpack(
          destinationFilePath: destPath,
        );
        _setStatus(
          l10n.syncExportSuccess(
            result.notebookCount,
            result.pageCount,
            result.archivePath,
          ),
          _SyncStatusTone.success,
        );
      } else {
        final repo = ref.read(libraryRepositoryProvider);
        final activeNotebooks = await repo.getAllActiveNotebooks();
        var pageCount = 0;
        for (final nb in activeNotebooks) {
          final pages = await repo.getActivePages(nb.id);
          pageCount += pages.length;
        }
        final bytes = await inkpackService.buildFullLibraryInkpackBytes();
        if (!mounted) return;
        final savedUri = await FilePicker.saveFile(
          dialogTitle: l10n.syncExportLibraryButton,
          fileName: 'inknotes_backup.inkpack',
          bytes: bytes,
        );
        if (!mounted || savedUri == null) return;
        final displayPath = savedUri.isScheme('file')
            ? savedUri.toFilePath()
            : savedUri.toString();
        _setStatus(
          l10n.syncExportSuccess(
            activeNotebooks.length,
            pageCount,
            displayPath,
          ),
          _SyncStatusTone.success,
        );
      }
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), _SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleImportInkpack() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final inkpackService = ref.read(inkpackServiceProvider);

    setState(() => _isBusy = true);
    try {
      if (widget.pickImportArchivePath != null) {
        final archivePath = await widget.pickImportArchivePath!();
        if (!mounted || archivePath == null || archivePath.trim().isEmpty) {
          return;
        }
        final result = await inkpackService.importInkpack(
          archiveFilePath: archivePath,
        );
        _setStatus(
          l10n.syncImportSuccess(
            result.importedNotebooks.length,
            result.importedPagesCount,
          ),
          _SyncStatusTone.success,
        );
      } else {
        final picked = await FilePicker.pickFile(
          dialogTitle: l10n.syncImportArchiveButton,
          type: FileType.any,
        );
        if (!mounted || picked == null) return;
        final path = picked.path;
        if (path != null && path.isNotEmpty) {
          final result = await inkpackService.importInkpack(
            archiveFilePath: path,
          );
          _setStatus(
            l10n.syncImportSuccess(
              result.importedNotebooks.length,
              result.importedPagesCount,
            ),
            _SyncStatusTone.success,
          );
        } else {
          _setStatus(
            l10n.syncMissingConfigError,
            _SyncStatusTone.error,
          );
        }
      }
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), _SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handlePickSyncthingFolder() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    String? folderPath;
    if (widget.pickSyncthingFolder != null) {
      folderPath = await widget.pickSyncthingFolder!();
    } else {
      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: l10n.syncSyncthingPickFolder,
      );
      if (pickedUri != null) {
        folderPath = pickedUri.isScheme('file')
            ? pickedUri.toFilePath()
            : pickedUri.toString();
      }
    }
    if (!mounted || folderPath == null || folderPath.trim().isEmpty) return;
    _hasEditedSyncthing = true;
    _syncthingFolderController.text = folderPath;
    await ref
        .read(syncPreferencesProvider.notifier)
        .setSyncthingFolderPath(folderPath);
  }

  SyncPreferences _effectivePrefsSnapshot() {
    final prefs = ref.read(syncPreferencesProvider);
    return prefs.copyWith(
      syncthingFolderPath: _syncthingFolderController.text.trim(),
      webdavUrl: _webdavUrlController.text.trim(),
      webdavUsername: _webdavUsernameController.text.trim(),
    );
  }

  SyncRemoteProvider _createProvider(
    SyncPreferences prefs,
    String webDavPassword,
  ) {
    final factory = widget.providerFactory;
    if (factory != null) {
      return factory(prefs, webDavPassword);
    }
    switch (prefs.mode) {
      case SyncMode.syncthingFolder:
        return LocalFolderSyncProvider.fromPath(prefs.syncthingFolderPath);
      case SyncMode.webdav:
        return WebDavSyncProvider(
          config: WebDavConfig(
            baseUrl: prefs.webdavUrl,
            username: prefs.webdavUsername,
            password: webDavPassword,
            remoteRootPath: prefs.webdavRemoteRoot,
          ),
        );
      case SyncMode.disabled:
        throw StateError('Sync is disabled.');
    }
  }

  Future<void> _handleTestWebDavConnection() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final url = _webdavUrlController.text.trim();
    final username = _webdavUsernameController.text.trim();
    final password = _webdavPasswordController.text;

    await notifier.setWebDavConfig(url: url, username: username);
    notifier.setSessionWebDavPassword(password);

    if (url.isEmpty) {
      _setStatus(l10n.syncMissingConfigError, _SyncStatusTone.error);
      return;
    }

    setState(() => _isBusy = true);
    try {
      final prefs = _effectivePrefsSnapshot().copyWith(mode: SyncMode.webdav);
      final provider = _createProvider(prefs, password);
      final result = await provider.testConnection();
      if (!mounted) return;
      if (result.ok) {
        _setStatus(l10n.syncConnectionOk, _SyncStatusTone.success);
      } else {
        _setStatus(
          l10n.syncConnectionFailed(result.message ?? ''),
          _SyncStatusTone.error,
        );
      }
    } catch (e) {
      _setStatus(l10n.syncConnectionFailed('$e'), _SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleSyncNow(SyncMode mode) async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final password = _webdavPasswordController.text;

    if (mode == SyncMode.syncthingFolder) {
      final folderPath = _syncthingFolderController.text.trim();
      await notifier.setSyncthingFolderPath(folderPath);
      if (folderPath.isEmpty) {
        _setStatus(l10n.syncMissingConfigError, _SyncStatusTone.error);
        return;
      }
    } else if (mode == SyncMode.webdav) {
      final url = _webdavUrlController.text.trim();
      final username = _webdavUsernameController.text.trim();
      await notifier.setWebDavConfig(url: url, username: username);
      notifier.setSessionWebDavPassword(password);
      if (url.isEmpty) {
        _setStatus(l10n.syncMissingConfigError, _SyncStatusTone.error);
        return;
      }
    } else {
      return;
    }

    setState(() => _isBusy = true);
    try {
      final prefs = _effectivePrefsSnapshot().copyWith(mode: mode);
      final provider = _createProvider(prefs, password);
      final engine = ref.read(manifestSyncEngineProvider);
      final report = await engine.syncWith(provider);
      if (!mounted) return;

      if (report.hasErrors) {
        _setStatus(
          l10n.syncErrorMessage(report.errors.join('; ')),
          _SyncStatusTone.error,
        );
      } else {
        await notifier.markSyncedNow();
        _setStatus(
          l10n.syncCompletedSummary(
            report.uploadedNotebooks,
            report.downloadedNotebooks,
            report.conflictsCreated.length,
          ),
          report.hasConflicts
              ? _SyncStatusTone.warning
              : _SyncStatusTone.success,
        );
      }
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), _SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  static String _formatDateTime(DateTime dt) {
    final d = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final prefs = ref.watch(syncPreferencesProvider);
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    ref.listen<SyncPreferences>(syncPreferencesProvider, (_, next) {
      if (!_hasEditedSyncthing &&
          _syncthingFolderController.text != next.syncthingFolderPath) {
        _syncthingFolderController.text = next.syncthingFolderPath;
      }
      if (!_hasEditedWebDavUrl &&
          _webdavUrlController.text != next.webdavUrl) {
        _webdavUrlController.text = next.webdavUrl;
      }
      if (!_hasEditedWebDavUsername &&
          _webdavUsernameController.text != next.webdavUsername) {
        _webdavUsernameController.text = next.webdavUsername;
      }
    });

    final lastSyncedText = prefs.lastSyncedAt != null
        ? l10n.syncLastSyncedLabel(_formatDateTime(prefs.lastSyncedAt!))
        : l10n.syncNeverSyncedLabel;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.sync_rounded),
          const SizedBox(width: 8),
          Expanded(child: Text(l10n.syncDialogTitle)),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Offline-first notice banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF132238)
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF1E3A5F)
                        : const Color(0xFFBFDBFE),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: isDark
                          ? const Color(0xFF93C5FD)
                          : const Color(0xFF1D4ED8),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.syncOfflineFirstNotice,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? const Color(0xFFDBEAFE)
                              : const Color(0xFF1E3A8A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // 2. Portable Archive (.inkpack)
              Text(
                l10n.syncInkpackSectionTitle,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.syncInkpackSectionHint,
                style: TextStyle(fontSize: 12, color: subColor),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('sync_export_inkpack_button'),
                    onPressed: _isBusy ? null : _handleExportInkpack,
                    icon: const Icon(Icons.archive_outlined, size: 18),
                    label: Text(l10n.syncExportLibraryButton),
                  ),
                  OutlinedButton.icon(
                    key: const Key('sync_import_inkpack_button'),
                    onPressed: _isBusy ? null : _handleImportInkpack,
                    icon: const Icon(Icons.unarchive_outlined, size: 18),
                    label: Text(l10n.syncImportArchiveButton),
                  ),
                ],
              ),

              const Divider(height: 24),

              // 3. Cross-Device Sync Provider mode selector
              Text(
                l10n.syncModeSectionTitle,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _SyncModeChip(
                      key: const Key('sync_mode_disabled'),
                      label: l10n.syncModeDisabled,
                      selected: prefs.mode == SyncMode.disabled,
                      onTap: _isBusy
                          ? null
                          : () => unawaited(
                                notifier.setMode(SyncMode.disabled),
                              ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _SyncModeChip(
                      key: const Key('sync_mode_syncthing'),
                      label: l10n.syncModeSyncthing,
                      selected: prefs.mode == SyncMode.syncthingFolder,
                      onTap: _isBusy
                          ? null
                          : () => unawaited(
                                notifier.setMode(SyncMode.syncthingFolder),
                              ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _SyncModeChip(
                      key: const Key('sync_mode_webdav'),
                      label: l10n.syncModeWebDav,
                      selected: prefs.mode == SyncMode.webdav,
                      onTap: _isBusy
                          ? null
                          : () => unawaited(
                                notifier.setMode(SyncMode.webdav),
                              ),
                    ),
                  ),
                ],
              ),

              // 4. Syncthing / local folder configuration
              if (prefs.mode == SyncMode.syncthingFolder) ...[
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('sync_syncthing_folder_field'),
                        controller: _syncthingFolderController,
                        enabled: !_isBusy,
                        decoration: InputDecoration(
                          labelText: l10n.syncSyncthingFolderLabel,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (value) {
                          _hasEditedSyncthing = true;
                          unawaited(notifier.setSyncthingFolderPath(value));
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const Key('sync_syncthing_pick_folder_button'),
                      onPressed: _isBusy ? null : _handlePickSyncthingFolder,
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
                  onPressed: _isBusy
                      ? null
                      : () => _handleSyncNow(SyncMode.syncthingFolder),
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text(l10n.syncNowButton),
                ),
              ],

              // 5. WebDAV configuration
              if (prefs.mode == SyncMode.webdav) ...[
                const SizedBox(height: 14),
                TextField(
                  key: const Key('sync_webdav_url_field'),
                  controller: _webdavUrlController,
                  enabled: !_isBusy,
                  decoration: InputDecoration(
                    labelText: l10n.syncWebDavUrlLabel,
                    hintText: l10n.syncWebDavUrlHint,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) {
                    _hasEditedWebDavUrl = true;
                    unawaited(
                      notifier.setWebDavConfig(
                        url: value,
                        username: _webdavUsernameController.text,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('sync_webdav_username_field'),
                  controller: _webdavUsernameController,
                  enabled: !_isBusy,
                  decoration: InputDecoration(
                    labelText: l10n.syncWebDavUsernameLabel,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) {
                    _hasEditedWebDavUsername = true;
                    unawaited(
                      notifier.setWebDavConfig(
                        url: _webdavUrlController.text,
                        username: value,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('sync_webdav_password_field'),
                  controller: _webdavPasswordController,
                  enabled: !_isBusy,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: l10n.syncWebDavPasswordLabel,
                    helperText: l10n.syncWebDavPasswordHint,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: notifier.setSessionWebDavPassword,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('sync_webdav_test_button'),
                      onPressed: _isBusy ? null : _handleTestWebDavConnection,
                      icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                      label: Text(l10n.syncTestConnectionButton),
                    ),
                    FilledButton.icon(
                      key: const Key('sync_webdav_now_button'),
                      onPressed: _isBusy
                          ? null
                          : () => _handleSyncNow(SyncMode.webdav),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: Text(l10n.syncNowButton),
                    ),
                  ],
                ),
              ],

              if (_isBusy) ...[
                const SizedBox(height: 14),
                const LinearProgressIndicator(),
              ],

              const SizedBox(height: 16),

              // 6. Status feedback banner + last synced timestamp
              _SyncStatusBanner(
                key: const Key('sync_status_banner'),
                message: _statusMessage,
                tone: _statusTone,
                lastSyncedLabel: lastSyncedText,
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.commonDone),
        ),
      ],
    );
  }
}

class _SyncModeChip extends StatelessWidget {
  const _SyncModeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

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

class _SyncStatusBanner extends StatelessWidget {
  const _SyncStatusBanner({
    super.key,
    required this.message,
    required this.tone,
    required this.lastSyncedLabel,
  });

  final String? message;
  final _SyncStatusTone tone;
  final String lastSyncedLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg;
    final Color border;
    final Color fg;
    final IconData icon;

    switch (tone) {
      case _SyncStatusTone.success:
        bg = isDark ? const Color(0xFF0F291E) : const Color(0xFFECFDF5);
        border = isDark ? const Color(0xFF166534) : const Color(0xFFA7F3D0);
        fg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46);
        icon = Icons.check_circle_outline_rounded;
      case _SyncStatusTone.warning:
        bg = isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB);
        border = isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A);
        fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E);
        icon = Icons.warning_amber_rounded;
      case _SyncStatusTone.error:
        bg = isDark ? const Color(0xFF2D1215) : const Color(0xFFFEF2F2);
        border = isDark ? const Color(0xFF991B1B) : const Color(0xFFFECACA);
        fg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);
        icon = Icons.error_outline_rounded;
      case _SyncStatusTone.info:
        bg = isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC);
        border = isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0);
        fg = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);
        icon = Icons.info_outline_rounded;
    }

    final subColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 17, color: fg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          Text(
            lastSyncedLabel,
            style: TextStyle(fontSize: 11.5, color: subColor),
          ),
        ],
      ),
    );
  }
}
