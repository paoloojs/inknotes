// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/logging/local_log_service.dart';
import 'google_drive_oauth_client.dart';

export 'sync_credential_migration.dart'
    show SyncCredentialMigration, SyncCredentialMigrationResult;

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

  static bool _isStructuralFailure(Object error) =>
      error is MissingPluginException || error is UnsupportedError;

  static String _sanitizeWarning(String operation, Object error) {
    final reason = switch (error) {
      MissingPluginException() => 'platform plugin unavailable',
      PlatformException() => 'platform secure storage operation failed',
      UnsupportedError() => 'platform secure storage unsupported',
      _ => 'secure storage unavailable',
    };
    final scope = _isStructuralFailure(error)
        ? 'permanently falling back to session-only in-memory store.'
        : 'falling back to session-only in-memory store for this operation.';
    return 'SecureCredentialStore.$operation failed '
        '(${error.runtimeType}: $reason); $scope';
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
      if (_isStructuralFailure(error)) {
        _usingFallback = true;
      }
      _emitSanitizedWarning(operation, error);
      return action(_fallback);
    }
  }

  @override
  Future<String?> read(String key) async {
    if (_usingFallback) {
      return _fallback.read(key);
    }
    try {
      final primaryValue = await _primary.read(key);
      if (primaryValue != null) return primaryValue;
      return await _fallback.read(key);
    } catch (error) {
      if (_isStructuralFailure(error)) {
        _usingFallback = true;
      }
      _emitSanitizedWarning('read', error);
      return _fallback.read(key);
    }
  }

  @override
  Future<void> write(String key, String value) async {
    await _run('write', (backend) async {
      await backend.write(key, value);
      if (identical(backend, _primary)) {
        await _fallback.delete(key);
      }
    });
  }

  @override
  Future<void> delete(String key) async {
    if (!_usingFallback) {
      try {
        await _primary.delete(key);
      } catch (error) {
        if (_isStructuralFailure(error)) {
          _usingFallback = true;
        }
        _emitSanitizedWarning('delete', error);
      }
    }
    await _fallback.delete(key);
  }

  @override
  Future<void> deleteAll() async {
    if (!_usingFallback) {
      try {
        await _primary.deleteAll();
      } catch (error) {
        if (_isStructuralFailure(error)) {
          _usingFallback = true;
        }
        _emitSanitizedWarning('deleteAll', error);
      }
    }
    await _fallback.deleteAll();
  }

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
