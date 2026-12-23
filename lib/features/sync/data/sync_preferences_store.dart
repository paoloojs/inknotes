// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';
import 'google_drive_oauth_client.dart';

/// User-selected cross-device sync provider mode.
///
/// Defaults strictly to [SyncMode.disabled] to uphold the offline-first
/// zero-telemetry invariant.
enum SyncMode {
  disabled,
  syncthingFolder,
  webdav,
  googleDrive;

  static SyncMode fromStorageName(String? value) {
    if (value == null) return SyncMode.disabled;
    for (final mode in SyncMode.values) {
      if (mode.name == value) return mode;
    }
    return SyncMode.disabled;
  }
}

/// Non-sensitive cross-device sync configuration persisted in
/// `<root>/sync_preferences.json`.
///
/// Security invariant: WebDAV passwords, Google Drive OAuth tokens, and Google
/// Drive client secrets are NEVER serialized to `sync_preferences.json`. They
/// are stored exclusively in `SecureCredentialStore` (OS Keystore / DPAPI /
/// Keychain / SecretService, with automatic in-memory fallback) and hydrated
/// into memory on load.
final class SyncPreferences {
  const SyncPreferences({
    this.mode = SyncMode.disabled,
    this.syncthingFolderPath = '',
    this.webdavUrl = '',
    this.webdavUsername = '',
    this.webdavRemoteRoot = 'InkNotes',
    this.webdavCustomCaRelPath = '',
    this.webdavCustomCaFileName = '',
    this.googleDriveScope = GoogleDriveScope.appDataFolder,
    this.googleDriveClientId = '',
    this.googleDriveClientSecret = '',
    this.lastSyncedAt,
  });

  final SyncMode mode;
  final String syncthingFolderPath;
  final String webdavUrl;
  final String webdavUsername;
  final String webdavRemoteRoot;
  final String webdavCustomCaRelPath;
  final String webdavCustomCaFileName;
  final GoogleDriveScope googleDriveScope;
  final String googleDriveClientId;
  final String googleDriveClientSecret;
  final DateTime? lastSyncedAt;

  bool get hasWebDavCustomCa => webdavCustomCaRelPath.trim().isNotEmpty;

  SyncPreferences copyWith({
    SyncMode? mode,
    String? syncthingFolderPath,
    String? webdavUrl,
    String? webdavUsername,
    String? webdavRemoteRoot,
    String? webdavCustomCaRelPath,
    String? webdavCustomCaFileName,
    GoogleDriveScope? googleDriveScope,
    String? googleDriveClientId,
    String? googleDriveClientSecret,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
  }) => SyncPreferences(
    mode: mode ?? this.mode,
    syncthingFolderPath: syncthingFolderPath ?? this.syncthingFolderPath,
    webdavUrl: webdavUrl ?? this.webdavUrl,
    webdavUsername: webdavUsername ?? this.webdavUsername,
    webdavRemoteRoot: webdavRemoteRoot ?? this.webdavRemoteRoot,
    webdavCustomCaRelPath: webdavCustomCaRelPath ?? this.webdavCustomCaRelPath,
    webdavCustomCaFileName:
        webdavCustomCaFileName ?? this.webdavCustomCaFileName,
    googleDriveScope: googleDriveScope ?? this.googleDriveScope,
    googleDriveClientId: googleDriveClientId ?? this.googleDriveClientId,
    googleDriveClientSecret:
        googleDriveClientSecret ?? this.googleDriveClientSecret,
    lastSyncedAt: clearLastSyncedAt
        ? null
        : (lastSyncedAt ?? this.lastSyncedAt),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.name,
    'syncthingFolderPath': syncthingFolderPath,
    'webdavUrl': webdavUrl,
    'webdavUsername': webdavUsername,
    'webdavRemoteRoot': webdavRemoteRoot,
    if (webdavCustomCaRelPath.isNotEmpty)
      'webdavCustomCaRelPath': webdavCustomCaRelPath,
    if (webdavCustomCaFileName.isNotEmpty)
      'webdavCustomCaFileName': webdavCustomCaFileName,
    'googleDriveScope': googleDriveScope.name,
    'googleDriveClientId': googleDriveClientId,
    if (lastSyncedAt != null)
      'lastSyncedAt': lastSyncedAt!.toUtc().toIso8601String(),
  };

  factory SyncPreferences.fromJson(Map<String, Object?> json) {
    final rawMode = json['mode'];
    final rawFolder = json['syncthingFolderPath'];
    final rawUrl = json['webdavUrl'];
    final rawUser = json['webdavUsername'];
    final rawRemoteRoot = json['webdavRemoteRoot'];
    final rawCustomCaRelPath = json['webdavCustomCaRelPath'];
    final rawCustomCaFileName = json['webdavCustomCaFileName'];
    final rawGDriveScope = json['googleDriveScope'];
    final rawGDriveClientId = json['googleDriveClientId'];
    final rawLastSynced = json['lastSyncedAt'];

    return SyncPreferences(
      mode: SyncMode.fromStorageName(rawMode is String ? rawMode : null),
      syncthingFolderPath: rawFolder is String ? rawFolder : '',
      webdavUrl: rawUrl is String ? rawUrl : '',
      webdavUsername: rawUser is String ? rawUser : '',
      webdavRemoteRoot: rawRemoteRoot is String ? rawRemoteRoot : 'InkNotes',
      webdavCustomCaRelPath: rawCustomCaRelPath is String
          ? rawCustomCaRelPath
          : '',
      webdavCustomCaFileName: rawCustomCaFileName is String
          ? rawCustomCaFileName
          : '',
      googleDriveScope: GoogleDriveScope.fromStorageName(
        rawGDriveScope is String ? rawGDriveScope : null,
      ),
      googleDriveClientId: rawGDriveClientId is String ? rawGDriveClientId : '',
      lastSyncedAt: rawLastSynced is String
          ? DateTime.tryParse(rawLastSynced)?.toUtc()
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncPreferences &&
          runtimeType == other.runtimeType &&
          mode == other.mode &&
          syncthingFolderPath == other.syncthingFolderPath &&
          webdavUrl == other.webdavUrl &&
          webdavUsername == other.webdavUsername &&
          webdavRemoteRoot == other.webdavRemoteRoot &&
          webdavCustomCaRelPath == other.webdavCustomCaRelPath &&
          webdavCustomCaFileName == other.webdavCustomCaFileName &&
          googleDriveScope == other.googleDriveScope &&
          googleDriveClientId == other.googleDriveClientId &&
          googleDriveClientSecret == other.googleDriveClientSecret &&
          lastSyncedAt == other.lastSyncedAt;

  @override
  int get hashCode => Object.hash(
    mode,
    syncthingFolderPath,
    webdavUrl,
    webdavUsername,
    webdavRemoteRoot,
    webdavCustomCaRelPath,
    webdavCustomCaFileName,
    googleDriveScope,
    googleDriveClientId,
    googleDriveClientSecret,
    lastSyncedAt,
  );

  @override
  String toString() =>
      'SyncPreferences(mode: ${mode.name}, '
      'hasWebDavCustomCa: $hasWebDavCustomCa, '
      'googleDriveScope: ${googleDriveScope.name}, '
      'hasGoogleDriveClientSecret: ${googleDriveClientSecret.isNotEmpty}, '
      'lastSyncedAt: ${lastSyncedAt?.toUtc().toIso8601String()})';
}

/// Atomic local JSON store for [SyncPreferences] persisted at
/// `<root>/sync_preferences.json`.
final class SyncPreferencesStore {
  const SyncPreferencesStore({required this._directories, this._storage});

  static const int currentVersion = 1;

  final AppDirectories _directories;
  final PageStorageService? _storage;

  PageStorageService get _effectiveStorage =>
      _storage ?? PageStorageService(directories: _directories);

  /// Loads persisted sync preferences or returns offline-first defaults on any
  /// missing/corrupt file.
  Future<SyncPreferences> load() async {
    try {
      final file = await _directories.syncPreferencesFile();
      await _effectiveStorage.recoverOrphanTempFile(file);
      if (!await file.exists()) {
        return const SyncPreferences();
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return const SyncPreferences();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return const SyncPreferences();
      }
      return SyncPreferences.fromJson(decoded);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'SyncPreferencesStore.load',
      );
      return const SyncPreferences();
    }
  }

  /// Atomically writes [prefs] to `<root>/sync_preferences.json` via
  /// [PageStorageService.writeStringAtomically].
  Future<void> save(SyncPreferences prefs) async {
    try {
      final file = await _directories.syncPreferencesFile();
      final parent = file.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      final encoded = const JsonEncoder.withIndent('  ').convert(
        <String, Object?>{'version': currentVersion, ...prefs.toJson()},
      );
      await _effectiveStorage.writeStringAtomically(file, encoded);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'SyncPreferencesStore.save',
      );
    }
  }
}
