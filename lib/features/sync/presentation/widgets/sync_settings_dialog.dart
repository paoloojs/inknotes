// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../library/state/library_providers.dart';
import '../../data/google_drive_oauth_client.dart';
import '../../data/google_drive_sync_provider.dart';
import '../../data/local_folder_sync_provider.dart';
import '../../data/webdav_sync_provider.dart';
import '../../domain/inkpack_import_models.dart';
import '../../domain/sync_remote_provider.dart';
import '../../state/sync_providers.dart';
import 'inkpack_collision_dialog.dart';
import 'sections/google_drive_sync_section.dart';
import 'sections/inkpack_archive_section.dart';
import 'sections/sync_status_and_progress_section.dart';
import 'sections/syncthing_sync_section.dart';
import 'sections/webdav_sync_section.dart';
import 'sync_report_message_formatter.dart';

/// Offline-first Backup & Cross-Device Sync dialog supporting:
/// 1. Full-library portable `.inkpack` archive export & import.
/// 2. User-initiated Syncthing / local folder two-way sync.
/// 3. User-initiated WebDAV two-way sync (credentials stored in OS secure storage
///    with session-only in-memory fallback).
/// 4. User-initiated Google Drive two-way sync (OAuth tokens & client secret
///    stored in OS secure storage with session-only in-memory fallback).
class SyncSettingsDialog extends ConsumerStatefulWidget {
  const SyncSettingsDialog({
    super.key,
    this.pickExportArchivePath,
    this.pickImportArchivePath,
    this.pickSyncthingFolder,
    this.pickWebDavCaCertPath,
    this.providerFactory,
    this.googleDriveOAuthFactory,
  });

  final Future<String?> Function()? pickExportArchivePath;
  final Future<String?> Function()? pickImportArchivePath;
  final Future<String?> Function()? pickSyncthingFolder;
  final Future<String?> Function()? pickWebDavCaCertPath;
  final SyncRemoteProvider Function(
    SyncPreferences prefs,
    String webDavPassword,
  )?
  providerFactory;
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
  bool _hasEditedWebDavPassword = false;
  bool _hasEditedGDriveClientId = false;
  bool _hasEditedGDriveClientSecret = false;
  bool _isBusy = false;
  String? _statusMessage;
  SyncStatusTone _statusTone = SyncStatusTone.info;

  @override
  void initState() {
    super.initState();
    final initialPrefs = ref.read(syncPreferencesProvider);
    final notifier = ref.read(syncPreferencesProvider.notifier);
    _syncthingFolderController = TextEditingController(
      text: initialPrefs.syncthingFolderPath,
    );
    _webdavUrlController = TextEditingController(text: initialPrefs.webdavUrl);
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
    unawaited(
      notifier.ensureLoaded().then((_) {
        if (!mounted) return;
        _syncWebDavPasswordFromNotifier();
      }),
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

  void _setStatus(String message, SyncStatusTone tone) {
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
          SyncStatusTone.success,
        );
      } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        final savedUri = await FilePicker.saveFile(
          dialogTitle: l10n.syncExportLibraryButton,
          fileName: 'inknotes_backup.inkpack',
          bytes: Uint8List(0),
        );
        if (!mounted || savedUri == null) return;
        if (savedUri.isScheme('file')) {
          final destPath = savedUri.toFilePath();
          try {
            final result = await inkpackService.exportFullLibraryToInkpack(
              destinationFilePath: destPath,
            );
            _setStatus(
              l10n.syncExportSuccess(
                result.notebookCount,
                result.pageCount,
                result.archivePath,
              ),
              SyncStatusTone.success,
            );
          } catch (_) {
            final placeholder = File(destPath);
            if (await placeholder.exists() && await placeholder.length() == 0) {
              try {
                await placeholder.delete();
              } on FileSystemException {
                // Best-effort cleanup of empty placeholder on failed export.
              }
            }
            rethrow;
          }
        }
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
          SyncStatusTone.success,
        );
      }
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), SyncStatusTone.error);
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
      String? archivePath;
      if (widget.pickImportArchivePath != null) {
        archivePath = await widget.pickImportArchivePath!();
        if (!mounted || archivePath == null || archivePath.trim().isEmpty) {
          return;
        }
      } else {
        final picked = await FilePicker.pickFile(
          dialogTitle: l10n.syncImportArchiveButton,
          type: FileType.any,
        );
        if (!mounted || picked == null) return;
        final path = picked.path;
        if (path == null || path.isEmpty) {
          _setStatus(l10n.syncMissingConfigError, SyncStatusTone.error);
          return;
        }
        archivePath = path;
      }

      final inspection = await inkpackService.inspectInkpack(
        archiveFilePath: archivePath,
      );
      if (!mounted) return;

      Map<String, InkpackCollisionPolicy>? policies;
      if (inspection.hasCollisions) {
        setState(() => _isBusy = false);
        policies = await showInkpackCollisionDialog(
          context,
          collisions: inspection.collisions,
        );
        if (!mounted || policies == null) return;
        setState(() => _isBusy = true);
      }

      final result = await inkpackService.importInkpack(
        archiveFilePath: archivePath,
        collisionPoliciesByNotebookId: policies,
      );
      if (!mounted) return;
      _setStatus(
        formatInkpackImportFeedback(l10n, result),
        SyncStatusTone.success,
      );
    } catch (e) {
      _setStatus(formatInkpackErrorFeedback(l10n, e), SyncStatusTone.error);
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
    String webDavPassword, {
    String? webDavCustomCaPem,
  }) {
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
            customCaCertPem: webDavCustomCaPem,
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
        final notifier = ref.read(syncPreferencesProvider.notifier);
        return GoogleDriveSyncProvider(
          config: GoogleDriveConfig(scope: prefs.googleDriveScope),
          tokens: tokens,
          oauthClient: oauthClient,
          onTokensRefreshed: (refreshed) {
            notifier.setSessionGoogleDriveTokens(refreshed);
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
      _setStatus(l10n.syncGDriveScopeChangedReconnect, SyncStatusTone.warning);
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
      _setStatus(l10n.syncGDriveMissingClientId, SyncStatusTone.warning);
      return;
    }

    setState(() => _isBusy = true);
    try {
      final scope = ref.read(syncPreferencesProvider).googleDriveScope;
      final tokens = await oauthClient.authorizeInteractive(scope: scope);
      if (!mounted) return;
      notifier.setSessionGoogleDriveTokens(tokens);
      _setStatus(l10n.syncGDriveConnectedStatus, SyncStatusTone.success);
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), SyncStatusTone.error);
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
      notifier.clearSessionGoogleDriveTokens();
      if (tokens != null) {
        final oauthClient = _createGoogleDriveOAuthClient(
          _effectiveGoogleDriveClientId(),
        );
        final tokenToRevoke = tokens.refreshToken ?? tokens.accessToken;
        if (tokenToRevoke.isNotEmpty) {
          try {
            await oauthClient.revokeToken(tokenToRevoke);
          } catch (_) {
            // Best-effort revocation; local tokens are already cleared above.
          }
        }
      }
      if (!mounted) return;
      _setStatus(l10n.syncGDriveDisconnectedStatus, SyncStatusTone.info);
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
      _setStatus(l10n.syncGDriveNotConnectedError, SyncStatusTone.error);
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
        _setStatus(l10n.syncConnectionOk, SyncStatusTone.success);
      } else {
        _setStatus(
          l10n.syncConnectionFailed(result.message ?? ''),
          SyncStatusTone.error,
        );
      }
    } catch (e) {
      _setStatus(l10n.syncConnectionFailed('$e'), SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleImportWebDavCustomCa() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isBusy = true);
    try {
      String? certPath;
      if (widget.pickWebDavCaCertPath != null) {
        certPath = await widget.pickWebDavCaCertPath!();
      } else {
        final picked = await FilePicker.pickFile(
          dialogTitle: l10n.syncWebDavCustomCaImportButton,
          type: FileType.custom,
          allowedExtensions: const <String>['pem', 'crt', 'cer'],
        );
        certPath = picked?.path;
      }
      if (!mounted || certPath == null || certPath.trim().isEmpty) return;
      final imported = await ref
          .read(syncPreferencesProvider.notifier)
          .importWebDavCustomCaFromFile(certPath);
      if (!mounted) return;
      _setStatus(
        l10n.syncWebDavCustomCaImportedStatus(imported.fileName),
        SyncStatusTone.success,
      );
    } catch (e) {
      _setStatus(formatWebDavCustomCaError(l10n, e), SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleRemoveWebDavCustomCa() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isBusy = true);
    try {
      await ref.read(syncPreferencesProvider.notifier).removeWebDavCustomCa();
      if (!mounted) return;
      _setStatus(l10n.syncWebDavCustomCaRemovedStatus, SyncStatusTone.info);
    } catch (e) {
      _setStatus(formatWebDavCustomCaError(l10n, e), SyncStatusTone.error);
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
      _setStatus(l10n.syncMissingConfigError, SyncStatusTone.error);
      return;
    }

    setState(() => _isBusy = true);
    try {
      final customCaPem = await notifier.loadWebDavCustomCaPem();
      final prefs = _effectivePrefsSnapshot().copyWith(mode: SyncMode.webdav);
      final provider = _createProvider(
        prefs,
        password,
        webDavCustomCaPem: customCaPem,
      );
      final result = await provider.testConnection();
      if (!mounted) return;
      if (result.ok) {
        _setStatus(l10n.syncConnectionOk, SyncStatusTone.success);
      } else {
        _setStatus(
          l10n.syncConnectionFailed(result.message ?? ''),
          SyncStatusTone.error,
        );
      }
    } catch (e) {
      _setStatus(l10n.syncConnectionFailed('$e'), SyncStatusTone.error);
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
        _setStatus(l10n.syncMissingConfigError, SyncStatusTone.error);
        return;
      }
    } else if (mode == SyncMode.webdav) {
      final url = _webdavUrlController.text.trim();
      final username = _webdavUsernameController.text.trim();
      await notifier.setWebDavConfig(url: url, username: username);
      notifier.setSessionWebDavPassword(password);
      if (url.isEmpty) {
        _setStatus(l10n.syncMissingConfigError, SyncStatusTone.error);
        return;
      }
    } else if (mode == SyncMode.googleDrive) {
      await notifier.setGoogleDriveConfig(
        clientId: _gdriveClientIdController.text.trim(),
        clientSecret: _gdriveClientSecretController.text.trim(),
      );
      final tokens = ref.read(googleDriveSessionTokensProvider);
      if (tokens == null) {
        _setStatus(l10n.syncGDriveNotConnectedError, SyncStatusTone.error);
        return;
      }
    } else {
      return;
    }

    setState(() => _isBusy = true);
    try {
      final customCaPem = mode == SyncMode.webdav
          ? await notifier.loadWebDavCustomCaPem()
          : null;
      final prefs = _effectivePrefsSnapshot().copyWith(mode: mode);
      final provider = _createProvider(
        prefs,
        password,
        webDavCustomCaPem: customCaPem,
      );
      final report = await ref.read(syncRunProvider.notifier).runSync(provider);
      if (!mounted) return;

      final feedback = formatSyncReportFeedback(l10n, report);
      if (feedback.shouldMarkSyncedNow) {
        await notifier.markSyncedNow();
      }
      _setStatus(feedback.message, feedback.tone);
    } catch (e) {
      _setStatus(l10n.syncErrorMessage('$e'), SyncStatusTone.error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  static String _formatDateTime(DateTime dt) {
    final d = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  void _syncWebDavPasswordFromNotifier() {
    final hydratedPassword = ref
        .read(syncPreferencesProvider.notifier)
        .sessionWebDavPassword;
    if (!_hasEditedWebDavPassword &&
        _webdavPasswordController.text != hydratedPassword) {
      _webdavPasswordController.text = hydratedPassword;
    }
  }

  void _syncControllersFromPreferences(SyncPreferences next) {
    if (!_hasEditedSyncthing &&
        _syncthingFolderController.text != next.syncthingFolderPath) {
      _syncthingFolderController.text = next.syncthingFolderPath;
    }
    if (!_hasEditedWebDavUrl && _webdavUrlController.text != next.webdavUrl) {
      _webdavUrlController.text = next.webdavUrl;
    }
    if (!_hasEditedWebDavUsername &&
        _webdavUsernameController.text != next.webdavUsername) {
      _webdavUsernameController.text = next.webdavUsername;
    }
    _syncWebDavPasswordFromNotifier();
    if (!_hasEditedGDriveClientId &&
        _gdriveClientIdController.text != next.googleDriveClientId) {
      _gdriveClientIdController.text = next.googleDriveClientId;
    }
    if (!_hasEditedGDriveClientSecret &&
        _gdriveClientSecretController.text != next.googleDriveClientSecret) {
      _gdriveClientSecretController.text = next.googleDriveClientSecret;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final prefs = ref.watch(syncPreferencesProvider);
    final gdriveTokens = ref.watch(googleDriveSessionTokensProvider);
    final syncRun = ref.watch(syncRunProvider);
    final notifier = ref.read(syncPreferencesProvider.notifier);
    final isBusy = _isBusy || syncRun.isRunning;
    final effectiveGDriveClientId = _effectiveGoogleDriveClientId();

    ref.listen<SyncPreferences>(
      syncPreferencesProvider,
      (_, next) => _syncControllersFromPreferences(next),
    );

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
              const SyncOfflineNoticeBanner(),
              const SizedBox(height: 16),
              InkpackArchiveSection(
                isBusy: isBusy,
                onExport: _handleExportInkpack,
                onImport: _handleImportInkpack,
              ),
              const Divider(height: 24),
              SyncModeSelectorSection(
                selectedMode: prefs.mode,
                isBusy: isBusy,
                onSelectMode: (mode) => unawaited(notifier.setMode(mode)),
              ),
              if (prefs.mode == SyncMode.syncthingFolder) ...[
                const SizedBox(height: 14),
                SyncthingSyncSection(
                  folderController: _syncthingFolderController,
                  isBusy: isBusy,
                  onFolderChanged: (value) {
                    _hasEditedSyncthing = true;
                    unawaited(notifier.setSyncthingFolderPath(value));
                  },
                  onPickFolder: _handlePickSyncthingFolder,
                  onSyncNow: () => _handleSyncNow(SyncMode.syncthingFolder),
                ),
              ],
              if (prefs.mode == SyncMode.webdav) ...[
                const SizedBox(height: 14),
                WebDavSyncSection(
                  urlController: _webdavUrlController,
                  usernameController: _webdavUsernameController,
                  passwordController: _webdavPasswordController,
                  isBusy: isBusy,
                  onUrlChanged: (value) {
                    _hasEditedWebDavUrl = true;
                    unawaited(
                      notifier.setWebDavConfig(
                        url: value,
                        username: _webdavUsernameController.text,
                      ),
                    );
                  },
                  onUsernameChanged: (value) {
                    _hasEditedWebDavUsername = true;
                    unawaited(
                      notifier.setWebDavConfig(
                        url: _webdavUrlController.text,
                        username: value,
                      ),
                    );
                  },
                  onPasswordChanged: (value) {
                    _hasEditedWebDavPassword = true;
                    notifier.setSessionWebDavPassword(value);
                  },
                  onTestConnection: _handleTestWebDavConnection,
                  onSyncNow: () => _handleSyncNow(SyncMode.webdav),
                  hasCustomCa: prefs.hasWebDavCustomCa,
                  customCaFileName: prefs.webdavCustomCaFileName,
                  onImportCustomCa: _handleImportWebDavCustomCa,
                  onRemoveCustomCa: _handleRemoveWebDavCustomCa,
                ),
              ],
              if (prefs.mode == SyncMode.googleDrive) ...[
                const SizedBox(height: 14),
                GoogleDriveSyncSection(
                  scope: prefs.googleDriveScope,
                  clientIdController: _gdriveClientIdController,
                  clientSecretController: _gdriveClientSecretController,
                  hasClientId: effectiveGDriveClientId.isNotEmpty,
                  isConnected: gdriveTokens != null,
                  isBusy: isBusy,
                  onSelectScope: (scope) =>
                      unawaited(_handleSelectGoogleDriveScope(scope)),
                  onClientIdChanged: (value) {
                    _hasEditedGDriveClientId = true;
                    unawaited(notifier.setGoogleDriveConfig(clientId: value));
                    setState(() {});
                  },
                  onClientSecretChanged: (value) {
                    _hasEditedGDriveClientSecret = true;
                    unawaited(
                      notifier.setGoogleDriveConfig(clientSecret: value),
                    );
                  },
                  onConnect: _handleConnectGoogleDrive,
                  onDisconnect: _handleDisconnectGoogleDrive,
                  onTestConnection: _handleTestGoogleDriveConnection,
                  onSyncNow: () => _handleSyncNow(SyncMode.googleDrive),
                ),
              ],
              if (syncRun.isRunning) ...[
                const SizedBox(height: 14),
                SyncProgressPanel(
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
              SyncStatusBanner(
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
