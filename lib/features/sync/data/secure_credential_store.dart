// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';
import 'google_drive_oauth_client.dart';

/// Platform-agnostic key-value interface for storing sensitive sync
/// credentials outside plaintext JSON preference files.
///
/// Offline-first & zero-secret-logging invariant: implementations MUST NEVER
/// initiate network calls and MUST NEVER include secret values in logs or
/// [toString].
abstract interface class SecureCredentialStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);

  Future<void> deleteAll();
}

/// Strictly session-only in-memory [SecureCredentialStore] used for unit tests
/// and as an automatic fallback when OS secure storage is unavailable.
final class InMemorySecureCredentialStore implements SecureCredentialStore {
  final Map<String, String> _entries = <String, String>{};

  @override
  Future<String?> read(String key) async => _entries[key];

  @override
  Future<void> write(String key, String value) async {
    _entries[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _entries.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _entries.clear();
  }

  @override
  String toString() =>
      'InMemorySecureCredentialStore(entries: ${_entries.length})';
}

/// OS-native [SecureCredentialStore] backed by `flutter_secure_storage`:
/// - Android: Android Keystore (RSA-OAEP + AES-GCM)
/// - Windows: DPAPI / Windows Credential Manager
/// - macOS: Data Protection Keychain
/// - Linux: SecretService (`libsecret`)
final class PlatformSecureCredentialStore implements SecureCredentialStore {
  PlatformSecureCredentialStore({FlutterSecureStorage? storage})
    : _storage = storage ?? defaultStorage;

  static const FlutterSecureStorage defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(storageNamespace: 'inknotes_sync_credentials'),
    wOptions: WindowsOptions.defaultOptions,
    mOptions: MacOsOptions(
      accountName: 'inknotes_sync_credentials',
      usesDataProtectionKeychain: true,
    ),
    lOptions: LinuxOptions.defaultOptions,
  );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();

  @override
  String toString() => 'PlatformSecureCredentialStore()';
}

/// Fault-tolerant [SecureCredentialStore] wrapper that automatically degrades
/// to an in-memory [SecureCredentialStore] if the primary OS backend fails
/// (e.g. headless CI, missing plugin registration, or locked Linux keyring).
///
/// Warning messages are strictly sanitized and NEVER include credential keys'
/// values, passwords, tokens, or raw exception payloads.
final class ResilientSecureCredentialStore implements SecureCredentialStore {
  ResilientSecureCredentialStore({
    required this._primary,
    SecureCredentialStore? fallback,
    this._onWarning,
  }) : _fallback = fallback ?? InMemorySecureCredentialStore();

  factory ResilientSecureCredentialStore.platform({
    FlutterSecureStorage? storage,
    SecureCredentialStore? fallback,
    void Function(String message)? onWarning,
  }) {
    return ResilientSecureCredentialStore(
      primary: PlatformSecureCredentialStore(storage: storage),
      fallback: fallback,
      onWarning: onWarning,
    );
  }

  final SecureCredentialStore _primary;
  final SecureCredentialStore _fallback;
  final void Function(String message)? _onWarning;
  bool _usingFallback = false;

  /// Whether this store has fallen back to its in-memory backend after a
  /// primary storage failure.
  bool get isUsingFallback => _usingFallback;

  static String _sanitizeWarning(String operation, Object error) {
    final reason = switch (error) {
      MissingPluginException() => 'platform plugin unavailable',
      PlatformException() => 'platform secure storage operation failed',
      UnsupportedError() => 'platform secure storage unsupported',
      _ => 'secure storage unavailable',
    };
    return 'SecureCredentialStore.$operation failed '
        '(${error.runtimeType}: $reason); '
        'falling back to session-only in-memory store.';
  }

  void _emitSanitizedWarning(String operation, Object error) {
    final message = _sanitizeWarning(operation, error);
    final callback = _onWarning;
    if (callback != null) {
      callback(message);
    } else {
      LocalLogService.instance.log(
        message,
        level: LogLevel.warn,
        source: 'SecureCredentialStore',
      );
    }
  }

  Future<T> _run<T>(
    String operation,
    Future<T> Function(SecureCredentialStore backend) action,
  ) async {
    if (_usingFallback) {
      return action(_fallback);
    }
    try {
      return await action(_primary);
    } catch (error) {
      _usingFallback = true;
      _emitSanitizedWarning(operation, error);
      return action(_fallback);
    }
  }

  @override
  Future<String?> read(String key) => _run('read', (b) => b.read(key));

  @override
  Future<void> write(String key, String value) =>
      _run('write', (b) => b.write(key, value));

  @override
  Future<void> delete(String key) => _run('delete', (b) => b.delete(key));

  @override
  Future<void> deleteAll() => _run('deleteAll', (b) => b.deleteAll());

  @override
  String toString() =>
      'ResilientSecureCredentialStore(usingFallback: $_usingFallback)';
}

/// Typed helper facade over [SecureCredentialStore] for InkNotes sync secrets:
/// WebDAV password, Google Drive OAuth tokens, and Google Drive client secret.
final class SyncCredentialStore {
  const SyncCredentialStore(this._store);

  static const String webDavPasswordKey = 'inknotes.sync.webdav.password';
  static const String googleDriveTokensKey = 'inknotes.sync.gdrive.tokens';
  static const String googleDriveClientSecretKey =
      'inknotes.sync.gdrive.client_secret';

  final SecureCredentialStore _store;

  SecureCredentialStore get backend => _store;

  Future<String?> readWebDavPassword() async {
    final value = await _store.read(webDavPasswordKey);
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> writeWebDavPassword(String password) async {
    if (password.isEmpty) {
      await _store.delete(webDavPasswordKey);
      return;
    }
    await _store.write(webDavPasswordKey, password);
  }

  Future<void> deleteWebDavPassword() => _store.delete(webDavPasswordKey);

  Future<GoogleDriveTokens?> readGoogleDriveTokens() async {
    final raw = await _store.read(googleDriveTokensKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decodeGoogleDriveTokens(decoded);
    } catch (_) {
      // Intentional: malformed token JSON returns null without logging credential payloads.
      return null;
    }
  }

  Future<void> writeGoogleDriveTokens(GoogleDriveTokens tokens) async {
    final encoded = jsonEncode(<String, Object?>{
      'accessToken': tokens.accessToken,
      if (tokens.refreshToken != null && tokens.refreshToken!.isNotEmpty)
        'refreshToken': tokens.refreshToken,
      'expiresAtUtc': tokens.expiresAtUtc.toUtc().toIso8601String(),
      'scope': tokens.scope.name,
    });
    await _store.write(googleDriveTokensKey, encoded);
  }

  Future<void> deleteGoogleDriveTokens() => _store.delete(googleDriveTokensKey);

  Future<String?> readGoogleDriveClientSecret() async {
    final value = await _store.read(googleDriveClientSecretKey);
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> writeGoogleDriveClientSecret(String secret) async {
    if (secret.isEmpty) {
      await _store.delete(googleDriveClientSecretKey);
      return;
    }
    await _store.write(googleDriveClientSecretKey, secret);
  }

  Future<void> deleteGoogleDriveClientSecret() =>
      _store.delete(googleDriveClientSecretKey);

  Future<void> deleteAll() => _store.deleteAll();

  /// Decodes a JSON map into [GoogleDriveTokens], returning `null` if required
  /// fields are missing or malformed.
  static GoogleDriveTokens? decodeGoogleDriveTokens(
    Object? raw, {
    GoogleDriveScope? fallbackScope,
  }) {
    Object? target = raw;
    if (target is String) {
      if (target.trim().isEmpty) return null;
      try {
        target = jsonDecode(target);
      } catch (_) {
        // Intentional: never log raw OAuth token JSON on decode failure.
        return null;
      }
    }
    if (target is! Map<Object?, Object?>) return null;

    final accessToken = _readNonEmptyString(
      target['accessToken'] ?? target['access_token'],
    );
    if (accessToken == null) return null;

    final refreshToken = _readNonEmptyString(
      target['refreshToken'] ?? target['refresh_token'],
    );

    final rawExpiry = target['expiresAtUtc'] ?? target['expires_at_utc'];
    final expiresAtUtc = rawExpiry is String
        ? DateTime.tryParse(rawExpiry)?.toUtc()
        : null;
    if (expiresAtUtc == null) return null;

    final rawScope = target['scope'];
    final GoogleDriveScope? scope;
    if (rawScope is String) {
      scope = _parseKnownScope(rawScope);
      if (scope == null) return null;
    } else {
      scope = fallbackScope;
      if (scope == null) return null;
    }

    return GoogleDriveTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtUtc: expiresAtUtc,
      scope: scope,
    );
  }

  static String? _readNonEmptyString(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    return null;
  }

  static GoogleDriveScope? _parseKnownScope(String value) {
    for (final scope in GoogleDriveScope.values) {
      if (scope.name == value || scope.scopeUri == value) {
        return scope;
      }
    }
    return null;
  }

  @override
  String toString() => 'SyncCredentialStore(backend: $_store)';
}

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
/// rewriting `sync_preferences.json` without secret fields.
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
      await _effectiveStorage.recoverOrphanTempFile(file);
      if (!await file.exists()) {
        return const SyncCredentialMigrationResult();
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return const SyncCredentialMigrationResult();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return const SyncCredentialMigrationResult();
      }

      final hasLegacyKey = legacySecretKeys.any(decoded.containsKey);
      if (!hasLegacyKey) {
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

      // 4. Atomically rewrite sync_preferences.json with all secret keys removed.
      final cleaned = Map<String, Object?>.of(decoded)
        ..removeWhere((key, _) => legacySecretKeys.contains(key));
      final encoded = const JsonEncoder.withIndent('  ').convert(cleaned);
      await _effectiveStorage.writeStringAtomically(file, encoded);

      return SyncCredentialMigrationResult(
        migratedClientSecret: migratedClientSecret,
        migratedWebDavPassword: migratedWebDavPassword,
        migratedGoogleDriveTokens: migratedGoogleDriveTokens,
        scrubbedPreferencesFile: true,
      );
    } catch (error) {
      final message =
          'SyncCredentialMigration.migrateIfNeeded failed (${error.runtimeType}).';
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
      return const SyncCredentialMigrationResult();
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
