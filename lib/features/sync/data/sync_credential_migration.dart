// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';
import 'google_drive_oauth_client.dart';
import 'secure_credential_store.dart';

/// Summary of an automatic plaintext-to-secure-storage credential migration.
final class SyncCredentialMigrationResult {
  const SyncCredentialMigrationResult({
    this.migratedClientSecret = false,
    this.migratedWebDavPassword = false,
    this.migratedGoogleDriveTokens = false,
    this.scrubbedPreferencesFile = false,
  });

  final bool migratedClientSecret;
  final bool migratedWebDavPassword;
  final bool migratedGoogleDriveTokens;
  final bool scrubbedPreferencesFile;

  bool get didMigrateAny =>
      migratedClientSecret ||
      migratedWebDavPassword ||
      migratedGoogleDriveTokens ||
      scrubbedPreferencesFile;
}

/// Transparent one-time migration moving any legacy plaintext credentials out
/// of `<root>/sync_preferences.json` into [SyncCredentialStore] and atomically
/// rewriting `sync_preferences.json` without secret fields or `.bak` leaks.
///
/// Strictly offline and idempotent.
final class SyncCredentialMigration {
  const SyncCredentialMigration({
    required this._directories,
    required this._credentials,
    this._storage,
    this._onWarning,
  });

  static const Set<String> legacySecretKeys = <String>{
    'googleDriveClientSecret',
    'google_drive_client_secret',
    'webdavPassword',
    'webdav_password',
    'googleDriveTokens',
    'google_drive_tokens',
    'googleDriveAccessToken',
    'google_drive_access_token',
    'googleDriveRefreshToken',
    'google_drive_refresh_token',
    'googleDriveTokensExpiresAtUtc',
    'google_drive_tokens_expires_at_utc',
  };

  final AppDirectories _directories;
  final SyncCredentialStore _credentials;
  final PageStorageService? _storage;
  final void Function(String message)? _onWarning;

  PageStorageService get _effectiveStorage =>
      _storage ?? PageStorageService(directories: _directories);

  Future<SyncCredentialMigrationResult> migrateIfNeeded() async {
    try {
      final file = await _directories.syncPreferencesFile();
      final backupFile = PageStorageService.backupFileFor(file);
      await _effectiveStorage.recoverOrphanTempFile(file);
      if (!await file.exists()) {
        await _deleteBackupIfContainsSecrets(backupFile);
        return const SyncCredentialMigrationResult();
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        await _deleteBackupIfContainsSecrets(backupFile);
        return const SyncCredentialMigrationResult();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        await _deleteBackupIfContainsSecrets(backupFile);
        return const SyncCredentialMigrationResult();
      }

      final hasLegacyKey = legacySecretKeys.any(decoded.containsKey);
      if (!hasLegacyKey) {
        await _deleteBackupIfContainsSecrets(backupFile);
        return const SyncCredentialMigrationResult();
      }

      var migratedClientSecret = false;
      var migratedWebDavPassword = false;
      var migratedGoogleDriveTokens = false;

      // 1. Migrate legacy Google Drive client secret.
      final legacyClientSecret = _firstNonEmptyString(decoded, const <String>[
        'googleDriveClientSecret',
        'google_drive_client_secret',
      ]);
      if (legacyClientSecret != null) {
        final existing = await _credentials.readGoogleDriveClientSecret();
        if (existing == null || existing.isEmpty) {
          await _credentials.writeGoogleDriveClientSecret(legacyClientSecret);
          migratedClientSecret = true;
        }
      }

      // 2. Migrate legacy WebDAV password (defensive).
      final legacyWebDavPassword = _firstNonEmptyString(decoded, const <String>[
        'webdavPassword',
        'webdav_password',
      ]);
      if (legacyWebDavPassword != null) {
        final existing = await _credentials.readWebDavPassword();
        if (existing == null || existing.isEmpty) {
          await _credentials.writeWebDavPassword(legacyWebDavPassword);
          migratedWebDavPassword = true;
        }
      }

      // 3. Migrate legacy Google Drive OAuth tokens (defensive).
      final legacyTokens = _extractLegacyGoogleDriveTokens(decoded);
      if (legacyTokens != null) {
        final existing = await _credentials.readGoogleDriveTokens();
        if (existing == null) {
          await _credentials.writeGoogleDriveTokens(legacyTokens);
          migratedGoogleDriveTokens = true;
        }
      }

      // 4. Atomically rewrite sync_preferences.json with all secret keys removed,
      //    never creating a `.bak` copy of the plaintext secret file, and purge
      //    any pre-existing `sync_preferences.json.bak`.
      final cleaned = Map<String, Object?>.of(decoded)
        ..removeWhere((key, _) => legacySecretKeys.contains(key));
      final encoded = const JsonEncoder.withIndent('  ').convert(cleaned);
      await _effectiveStorage.writeStringAtomically(
        file,
        encoded,
        createBackup: false,
      );
      await _deleteBackupBestEffort(backupFile);

      return SyncCredentialMigrationResult(
        migratedClientSecret: migratedClientSecret,
        migratedWebDavPassword: migratedWebDavPassword,
        migratedGoogleDriveTokens: migratedGoogleDriveTokens,
        scrubbedPreferencesFile: true,
      );
    } catch (error) {
      _emitWarning(
        'SyncCredentialMigration.migrateIfNeeded failed (${error.runtimeType}).',
      );
      return const SyncCredentialMigrationResult();
    }
  }

  Future<void> _deleteBackupIfContainsSecrets(File backupFile) async {
    if (!await backupFile.exists()) return;
    try {
      final raw = await backupFile.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?> &&
          legacySecretKeys.any(decoded.containsKey)) {
        await _deleteBackupBestEffort(backupFile);
      }
    } catch (error) {
      _emitWarning(
        'SyncCredentialMigration backup inspection failed (${error.runtimeType}).',
      );
    }
  }

  Future<void> _deleteBackupBestEffort(File backupFile) async {
    try {
      if (await backupFile.exists()) {
        await backupFile.delete();
      }
    } catch (error) {
      _emitWarning(
        'SyncCredentialMigration backup cleanup failed (${error.runtimeType}).',
      );
    }
  }

  void _emitWarning(String message) {
    final callback = _onWarning;
    if (callback != null) {
      callback(message);
    } else {
      LocalLogService.instance.log(
        message,
        level: LogLevel.warn,
        source: 'SyncCredentialMigration',
      );
    }
  }

  static String? _firstNonEmptyString(
    Map<String, Object?> map,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  static GoogleDriveTokens? _extractLegacyGoogleDriveTokens(
    Map<String, Object?> decoded,
  ) {
    final fallbackScope = GoogleDriveScope.fromStorageName(
      decoded['googleDriveScope'] is String
          ? decoded['googleDriveScope'] as String
          : null,
    );

    final nested =
        decoded['googleDriveTokens'] ?? decoded['google_drive_tokens'];
    if (nested != null) {
      final parsed = SyncCredentialStore.decodeGoogleDriveTokens(
        nested,
        fallbackScope: fallbackScope,
      );
      if (parsed != null) return parsed;
    }

    final accessToken = _firstNonEmptyString(decoded, const <String>[
      'googleDriveAccessToken',
      'google_drive_access_token',
    ]);
    if (accessToken == null) return null;

    final refreshToken = _firstNonEmptyString(decoded, const <String>[
      'googleDriveRefreshToken',
      'google_drive_refresh_token',
    ]);
    final rawExpiry = _firstNonEmptyString(decoded, const <String>[
      'googleDriveTokensExpiresAtUtc',
      'google_drive_tokens_expires_at_utc',
    ]);
    final expiresAtUtc =
        (rawExpiry != null ? DateTime.tryParse(rawExpiry)?.toUtc() : null) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    return GoogleDriveTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtUtc: expiresAtUtc,
      scope: fallbackScope,
    );
  }
}
