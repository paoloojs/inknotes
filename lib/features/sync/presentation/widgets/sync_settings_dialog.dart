import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../library/state/library_providers.dart';
import '../../data/google_drive_oauth_client.dart';
import '../../data/google_drive_sync_provider.dart';
import '../../data/local_folder_sync_provider.dart';
import '../../data/webdav_sync_provider.dart';
import '../../domain/sync_remote_provider.dart';
import '../../state/sync_providers.dart';

enum _SyncStatusTone { info, success, warning, error }

/// Offline-first Backup & Cross-Device Sync dialog supporting:
/// 1. Full-library portable `.inkpack` archive export & import.
/// 2. User-initiated Syncthing / local folder two-way sync.
/// 3. User-initiated WebDAV two-way sync (with strictly in-memory password).
/// 4. User-initiated Google Drive two-way sync (with strictly in-memory OAuth
///    tokens).
class SyncSettingsDialog extends ConsumerStatefulWidget {
  const SyncSettingsDialog({
    super.key,
    this.pickExportArchivePath,
    this.pickImportArchivePath,
    this.pickSyncthingFolder,
    this.providerFactory,
    this.googleDriveOAuthFactory,
  });

  final Future<String?> Function()? pickExportArchivePath;
  final Future<String?> Function()? pickImportArchivePath;
  final Future<String?> Function()? pickSyncthingFolder;
  final SyncRemoteProvider Function(
    SyncPreferences prefs,
    String webDavPassword,
  )? providerFactory;
  final GoogleDriveOAuthClient Function(String clientId)?
      googleDriveOAuthFactory;

  @override
  ConsumerState<SyncSettingsDialog> createState() => _SyncSettingsDialogState();
}

class _SyncSettingsDialogState extends ConsumerState<SyncSettingsDialog> {
  late final TextEditingController _syncthingFolderController;
  late final TextEditingController _webdavUrlController;
  late final TextEditingController _webdavUsernameController;
  late final TextEditingController _webdavPasswordController;
  late final TextEditingController _gdriveClientIdController;
  late final TextEditingController _gdriveClientSecretController;

  bool _hasEditedSyncthing = false;
  bool _hasEditedWebDavUrl = false;
  bool _hasEditedWebDavUsername = false;
  bool _hasEditedGDriveClientId = false;
  bool _hasEditedGDriveClientSecret = false;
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
    _gdriveClientIdController = TextEditingController(
      text: initialPrefs.googleDriveClientId,
    );
    _gdriveClientSecretController = TextEditingController(
      text: initialPrefs.googleDriveClientSecret,
    );
  }

  @override
  void dispose() {
    _syncthingFolderController.dispose();
    _webdavUrlController.dispose();
    _webdavUsernameController.dispose();
    _webdavPasswordController.dispose();
    _gdriveClientIdController.dispose();
    _gdriveClientSecretController.dispose();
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
      googleDriveClientId: _gdriveClientIdController.text.trim(),
      googleDriveClientSecret: _gdriveClientSecretController.text.trim(),
    );
  }

  String _effectiveGoogleDriveClientId() {
    final entered = _gdriveClientIdController.text.trim();
    if (entered.isNotEmpty) return entered;
    return kCompiledGoogleDriveClientId.trim();
  }

  String _effectiveGoogleDriveClientSecret() {
    final entered = _gdriveClientSecretController.text.trim();
    if (entered.isNotEmpty) return entered;
    return kGoogleDriveClientSecret.trim();
  }

  GoogleDriveOAuthClient _createGoogleDriveOAuthClient(
    String clientId, {
    String? clientSecret,
  }) {
    final factory = widget.googleDriveOAuthFactory;
    if (factory != null) {
      return factory(clientId);
    }
    return GoogleDriveOAuthClient(
      clientId: clientId,
      clientSecret: clientSecret ?? _effectiveGoogleDriveClientSecret(),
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
      case SyncMode.googleDrive:
        final tokens = ref.read(googleDriveSessionTokensProvider);
        if (tokens == null) {
          throw StateError('Google Drive is not connected.');
        }
        final clientId = _effectiveGoogleDriveClientId();
        final oauthClient = clientId.isNotEmpty
            ? _createGoogleDriveOAuthClient(clientId)
            : null;
        return GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: prefs.googleDriveScope,
          ),
          tokens: tokens,
          oauthClient: oauthClient,
          onTokensRefreshed: (refreshed) {
            if (mounted) {
              ref
                  .read(syncPreferencesProvider.notifier)
                  .setSessionGoogleDriveTokens(refreshed);
            }
          },
        );
      case SyncMode.disabled:
        throw StateError('Sync is disabled.');
    }
  }

  Future<void> _handleSelectGoogleDriveScope(GoogleDriveScope nextScope) async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final currentScope = ref.read(syncPreferencesProvider).googleDriveScope;
    if (nextScope == currentScope) return;
    final wasConnected = ref.read(googleDriveSessionTokensProvider) != null;
    if (wasConnected) {
      _setStatus(
        l10n.syncGDriveScopeChangedReconnect,
        _SyncStatusTone.warning,
      );
    }
    await ref
        .read(syncPreferencesProvider.notifier)
        .setGoogleDriveConfig(scope: nextScope);
  }

  Future<void> _handleConnectGoogleDrive() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final enteredClientId = _gdriveClientIdController.text.trim();
    final enteredClientSecret = _gdriveClientSecretController.text.trim();
    await notifier.setGoogleDriveConfig(
      clientId: enteredClientId,
      clientSecret: enteredClientSecret,
    );

    final effectiveClientId = _effectiveGoogleDriveClientId();
    final oauthClient = _createGoogleDriveOAuthClient(
      effectiveClientId,
      clientSecret: _effectiveGoogleDriveClientSecret(),
    );
    if (!oauthClient.hasClientId) {
      _setStatus(l10n.syncGDriveMissingClientId, _SyncStatusTone.warning);
      return;
    }

    setState(() => _isBusy = true);
    try {
      final scope = ref.read(syncPreferencesProvider).googleDriveScope;
      final tokens = await oauthClient.authorizeInteractive(scope: scope);
      if (!mounted) return;
      notifier.setSessionGoogleDriveTokens(tokens);
      _setStatus(l10n.syncGDriveConnectedStatus, _SyncStatusTone.success);
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), _SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleDisconnectGoogleDrive() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final tokens = ref.read(googleDriveSessionTokensProvider);

    setState(() => _isBusy = true);
    try {
      if (tokens != null) {
        final oauthClient =
            _createGoogleDriveOAuthClient(_effectiveGoogleDriveClientId());
        final tokenToRevoke = tokens.refreshToken ?? tokens.accessToken;
        if (tokenToRevoke.isNotEmpty) {
          try {
            await oauthClient.revokeToken(tokenToRevoke);
          } catch (_) {
            // Best-effort revocation; always clear local session tokens.
          }
        }
      }
      if (!mounted) return;
      notifier.clearSessionGoogleDriveTokens();
      _setStatus(l10n.syncGDriveDisconnectedStatus, _SyncStatusTone.info);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleTestGoogleDriveConnection() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(syncPreferencesProvider.notifier);
    await notifier.setGoogleDriveConfig(
      clientId: _gdriveClientIdController.text.trim(),
      clientSecret: _gdriveClientSecretController.text.trim(),
    );

    final tokens = ref.read(googleDriveSessionTokensProvider);
    if (tokens == null) {
      _setStatus(l10n.syncGDriveNotConnectedError, _SyncStatusTone.error);
      return;
    }

    setState(() => _isBusy = true);
    try {
      final prefs = _effectivePrefsSnapshot().copyWith(
        mode: SyncMode.googleDrive,
      );
      final provider = _createProvider(prefs, '');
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
    if (_isBusy || ref.read(syncRunProvider).isRunning) return;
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
    } else if (mode == SyncMode.googleDrive) {
      await notifier.setGoogleDriveConfig(
        clientId: _gdriveClientIdController.text.trim(),
      );
      final tokens = ref.read(googleDriveSessionTokensProvider);
      if (tokens == null) {
        _setStatus(l10n.syncGDriveNotConnectedError, _SyncStatusTone.error);
        return;
      }
    } else {
      return;
    }

    setState(() => _isBusy = true);
    try {
      final prefs = _effectivePrefsSnapshot().copyWith(mode: mode);
      final provider = _createProvider(prefs, password);
      final report =
          await ref.read(syncRunProvider.notifier).runSync(provider);
      if (!mounted) return;

      if (report.cancelled) {
        final baseMsg =
            (report.uploadedNotebooks == 0 && report.downloadedNotebooks == 0)
                ? l10n.syncCancelledIntact
                : l10n.syncCancelledPartialSummary(
                    report.uploadedNotebooks,
                    report.downloadedNotebooks,
                  );
        final msg = report.clockSkewWarningsCount > 0
            ? '$baseMsg\n${l10n.syncClockSkewWarning(report.clockSkewWarningsCount)}'
            : baseMsg;
        _setStatus(msg, _SyncStatusTone.warning);
      } else if (report.hasErrors) {
        _setStatus(
          l10n.syncErrorMessage(report.errors.join('; ')),
          _SyncStatusTone.error,
        );
      } else {
        await notifier.markSyncedNow();
        final summary = report.deletedNotebooks > 0
            ? l10n.syncCompletedSummaryWithDeletes(
                report.uploadedNotebooks,
                report.downloadedNotebooks,
                report.deletedNotebooks,
                report.conflictsCreated.length,
              )
            : l10n.syncCompletedSummary(
                report.uploadedNotebooks,
                report.downloadedNotebooks,
                report.conflictsCreated.length,
              );
        final hasClockSkew = report.clockSkewWarningsCount > 0;
        final fullMessage = hasClockSkew
            ? '$summary\n${l10n.syncClockSkewWarning(report.clockSkewWarningsCount)}'
            : summary;
        _setStatus(
          fullMessage,
          (report.hasConflicts || hasClockSkew)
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
    final gdriveTokens = ref.watch(googleDriveSessionTokensProvider);
    final syncRun = ref.watch(syncRunProvider);
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final isBusy = _isBusy || syncRun.isRunning;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final effectiveGDriveClientId = _effectiveGoogleDriveClientId();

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
      if (!_hasEditedGDriveClientId &&
          _gdriveClientIdController.text != next.googleDriveClientId) {
        _gdriveClientIdController.text = next.googleDriveClientId;
      }
      if (!_hasEditedGDriveClientSecret &&
          _gdriveClientSecretController.text != next.googleDriveClientSecret) {
        _gdriveClientSecretController.text = next.googleDriveClientSecret;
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
                    onPressed: isBusy ? null : _handleExportInkpack,
                    icon: const Icon(Icons.archive_outlined, size: 18),
                    label: Text(l10n.syncExportLibraryButton),
                  ),
                  OutlinedButton.icon(
                    key: const Key('sync_import_inkpack_button'),
                    onPressed: isBusy ? null : _handleImportInkpack,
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
              Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _SyncModeChip(
                          key: const Key('sync_mode_disabled'),
                          label: l10n.syncModeDisabled,
                          selected: prefs.mode == SyncMode.disabled,
                          onTap: isBusy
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
                          onTap: isBusy
                              ? null
                              : () => unawaited(
                                    notifier.setMode(SyncMode.syncthingFolder),
                                  ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _SyncModeChip(
                          key: const Key('sync_mode_webdav'),
                          label: l10n.syncModeWebDav,
                          selected: prefs.mode == SyncMode.webdav,
                          onTap: isBusy
                              ? null
                              : () => unawaited(
                                    notifier.setMode(SyncMode.webdav),
                                  ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _SyncModeChip(
                          key: const Key('sync_mode_gdrive'),
                          label: l10n.syncModeGoogleDrive,
                          selected: prefs.mode == SyncMode.googleDrive,
                          onTap: isBusy
                              ? null
                              : () => unawaited(
                                    notifier.setMode(SyncMode.googleDrive),
                                  ),
                        ),
                      ),
                    ],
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
                        enabled: !isBusy,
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
                      onPressed: isBusy ? null : _handlePickSyncthingFolder,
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
                  onPressed: isBusy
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
                  enabled: !isBusy,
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
                  enabled: !isBusy,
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
                  enabled: !isBusy,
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
                      onPressed: isBusy ? null : _handleTestWebDavConnection,
                      icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                      label: Text(l10n.syncTestConnectionButton),
                    ),
                    FilledButton.icon(
                      key: const Key('sync_webdav_now_button'),
                      onPressed: isBusy
                          ? null
                          : () => _handleSyncNow(SyncMode.webdav),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: Text(l10n.syncNowButton),
                    ),
                  ],
                ),
              ],

              // 6. Google Drive configuration
              if (prefs.mode == SyncMode.googleDrive) ...[
                const SizedBox(height: 14),
                Text(
                  l10n.syncGDriveScopeLabel,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: _SyncModeChip(
                        key: const Key('sync_gdrive_scope_appdata'),
                        label: l10n.syncGDriveScopeAppData,
                        selected: prefs.googleDriveScope ==
                            GoogleDriveScope.appDataFolder,
                        onTap: isBusy
                            ? null
                            : () => unawaited(
                                  _handleSelectGoogleDriveScope(
                                    GoogleDriveScope.appDataFolder,
                                  ),
                                ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _SyncModeChip(
                        key: const Key('sync_gdrive_scope_file'),
                        label: l10n.syncGDriveScopeDriveFile,
                        selected: prefs.googleDriveScope ==
                            GoogleDriveScope.driveFile,
                        onTap: isBusy
                            ? null
                            : () => unawaited(
                                  _handleSelectGoogleDriveScope(
                                    GoogleDriveScope.driveFile,
                                  ),
                                ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('sync_gdrive_client_id_field'),
                  controller: _gdriveClientIdController,
                  enabled: !isBusy,
                  decoration: InputDecoration(
                    labelText: l10n.syncGDriveClientIdLabel,
                    hintText: l10n.syncGDriveClientIdHint,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) {
                    _hasEditedGDriveClientId = true;
                    unawaited(notifier.setGoogleDriveConfig(clientId: value));
                    setState(() {});
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('sync_gdrive_client_secret_field'),
                  controller: _gdriveClientSecretController,
                  enabled: !isBusy,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: l10n.syncGDriveClientSecretLabel,
                    hintText: l10n.syncGDriveClientSecretHint,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) {
                    _hasEditedGDriveClientSecret = true;
                    unawaited(
                      notifier.setGoogleDriveConfig(clientSecret: value),
                    );
                  },
                ),
                if (effectiveGDriveClientId.isEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const Key('sync_gdrive_missing_client_id_banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF2B210B)
                          : const Color(0xFFFFFBEB),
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
                    if (gdriveTokens == null)
                      FilledButton.icon(
                        key: const Key('sync_gdrive_connect_button'),
                        onPressed: isBusy ? null : _handleConnectGoogleDrive,
                        icon: const Icon(Icons.login_rounded, size: 18),
                        label: Text(l10n.syncGDriveConnectButton),
                      )
                    else
                      OutlinedButton.icon(
                        key: const Key('sync_gdrive_disconnect_button'),
                        onPressed:
                            isBusy ? null : _handleDisconnectGoogleDrive,
                        icon: const Icon(Icons.logout_rounded, size: 18),
                        label: Text(l10n.syncGDriveDisconnectButton),
                      ),
                    OutlinedButton.icon(
                      key: const Key('sync_gdrive_test_button'),
                      onPressed:
                          isBusy ? null : _handleTestGoogleDriveConnection,
                      icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                      label: Text(l10n.syncTestConnectionButton),
                    ),
                    FilledButton.icon(
                      key: const Key('sync_gdrive_now_button'),
                      onPressed: isBusy
                          ? null
                          : () => _handleSyncNow(SyncMode.googleDrive),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: Text(l10n.syncNowButton),
                    ),
                  ],
                ),
              ],

              if (syncRun.isRunning) ...[
                const SizedBox(height: 14),
                _SyncProgressPanel(
                  key: const Key('sync_progress_indicator'),
                  progress: syncRun.progress,
                  isCancelling: syncRun.isCancelling,
                  onCancel: () =>
                      ref.read(syncRunProvider.notifier).cancelSync(),
                ),
              ] else if (isBusy) ...[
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
          onPressed: isBusy ? null : () => Navigator.of(context).pop(),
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

class _SyncProgressPanel extends StatelessWidget {
  const _SyncProgressPanel({
    super.key,
    required this.progress,
    required this.isCancelling,
    required this.onCancel,
  });

  final SyncProgress? progress;
  final bool isCancelling;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final phaseLabel = isCancelling
        ? l10n.syncCancellingLabel
        : _syncPhaseLabel(l10n, progress?.phase ?? SyncPhase.preparing);

    final totalNb = progress?.totalNotebooks ?? 0;
    final processedNb = progress?.processedNotebooks ?? 0;
    final counterText = totalNb > 0
        ? l10n.syncNotebookProgressCounter(processedNb, totalNb)
        : null;
    final currentTitle = progress?.currentNotebookTitle;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      phaseLabel,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (counterText != null ||
                        (currentTitle != null && currentTitle.isNotEmpty))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          [
                            ?counterText,
                            if (currentTitle != null &&
                                currentTitle.isNotEmpty)
                              currentTitle,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: subColor),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('sync_cancel_button'),
                onPressed: isCancelling ? null : onCancel,
                icon: const Icon(Icons.close_rounded, size: 16),
                label: Text(l10n.syncCancelButton),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: progress?.fraction),
        ],
      ),
    );
  }
}

String _syncPhaseLabel(AppLocalizations l10n, SyncPhase phase) {
  switch (phase) {
    case SyncPhase.preparing:
      return l10n.syncPhasePreparing;
    case SyncPhase.scanningLocal:
      return l10n.syncPhaseScanningLocal;
    case SyncPhase.fetchingRemote:
      return l10n.syncPhaseFetchingRemote;
    case SyncPhase.syncingNotebooks:
      return l10n.syncPhaseSyncingNotebooks;
    case SyncPhase.finalizing:
      return l10n.syncPhaseFinalizing;
    case SyncPhase.cancelled:
      return l10n.syncPhaseCancelled;
    case SyncPhase.completed:
      return l10n.syncPhaseCompleted;
  }
}
