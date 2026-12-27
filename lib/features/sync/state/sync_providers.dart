// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/platform/app_directories.dart';
import '../../elements/state/elements_providers.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/state/library_providers.dart';
import '../data/google_drive_oauth_client.dart';
import '../data/inkpack_service.dart';
import '../data/manifest_sync_engine.dart';
import '../data/secure_credential_store.dart';
import '../data/sync_preferences_store.dart';
import '../data/webdav_tls_context.dart';
import '../domain/sync_remote_provider.dart';

export '../data/google_drive_oauth_client.dart'
    show GoogleDriveScope, GoogleDriveTokens;
export '../data/manifest_sync_engine.dart'
    show
        SyncCancellationToken,
        SyncPhase,
        SyncProgress,
        SyncReport,
        SyncResult,
        SyncStateCorruptionReason,
        SyncStateLoadResult,
        SyncStateStore,
        SyncWarning,
        SyncWarningKind;
export '../data/secure_credential_store.dart'
    show
        InMemorySecureCredentialStore,
        PlatformSecureCredentialStore,
        ResilientSecureCredentialStore,
        SecureCredentialStore,
        SyncCredentialMigration,
        SyncCredentialMigrationResult,
        SyncCredentialStore;
export '../data/sync_preferences_store.dart' show SyncMode, SyncPreferences;
export '../data/webdav_tls_context.dart'
    show
        WebDavCustomCaException,
        WebDavCustomCaFailureReason,
        WebDavCustomCaImportResult,
        WebDavTlsContext;

/// Portable `.inkpack` full-library export/import service.
final inkpackServiceProvider = Provider<InkpackService>((ref) {
  final repository = ref.watch(libraryRepositoryProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  final elementsRepo = ref.watch(elementsRepositoryProvider);
  return InkpackService(
    repository: repository,
    storage: storage,
    elementsRepository: elementsRepo,
    onElementsMutated: () => ref.invalidate(elementsListProvider),
  );
});

/// Two-way manifest-based sync engine coordinating local notebooks and reusable
/// elements with any [SyncRemoteProvider].
final manifestSyncEngineProvider = Provider<ManifestSyncEngine>((ref) {
  final repository = ref.watch(libraryRepositoryProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  final elementsRepo = ref.watch(elementsRepositoryProvider);
  return ManifestSyncEngine(
    repository: repository,
    storage: storage,
    elementsRepository: elementsRepo,
  );
});

/// Persistent local JSON store for non-sensitive sync preferences
/// (`<root>/sync_preferences.json`).
final syncPreferencesStoreProvider = Provider<SyncPreferencesStore>((ref) {
  final dirs = ref.watch(appDirectoriesProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  return SyncPreferencesStore(directories: dirs, storage: storage);
});

/// Platform-native secure credential store (Android Keystore, Windows DPAPI,
/// macOS Keychain, Linux SecretService) with automatic fallback to an in-memory
/// store when platform secure storage is unavailable (e.g. headless CI/tests).
final secureCredentialStoreProvider = Provider<SecureCredentialStore>(
  (ref) => ResilientSecureCredentialStore.platform(),
);

/// Active Google Drive OAuth tokens hydrated from [SecureCredentialStore].
///
/// Security & offline-first invariant: tokens are NEVER persisted to
/// `sync_preferences.json`, NEVER logged, and [build] NEVER performs any
/// network request.
final class GoogleDriveSessionNotifier extends Notifier<GoogleDriveTokens?> {
  @override
  GoogleDriveTokens? build() => null;

  void setTokens(GoogleDriveTokens? tokens) {
    state = tokens;
  }

  void clear() {
    state = null;
  }
}

final googleDriveSessionTokensProvider =
    NotifierProvider<GoogleDriveSessionNotifier, GoogleDriveTokens?>(
      GoogleDriveSessionNotifier.new,
    );

/// Manages persistent cross-device sync preferences (`mode`, Syncthing folder,
/// WebDAV endpoint/username, Google Drive scope/client ID, and `lastSyncedAt`)
/// in `<root>/sync_preferences.json`, while storing sensitive credentials
/// (WebDAV password, Google Drive OAuth tokens, and Google Drive client secret)
/// exclusively in [SecureCredentialStore].
///
/// Offline-first invariant: [build], migration, and hydration ONLY read local
/// storage and NEVER initiate any network request or background timer.
final class SyncPreferencesNotifier extends Notifier<SyncPreferences> {
  bool _hasLocalOverride = false;
  bool _hasLocalWebDavPasswordOverride = false;
  bool _hasLocalGoogleDriveTokensOverride = false;
  Future<void>? _loadFuture;
  Future<void>? _activeSaveFuture;
  String _sessionWebDavPassword = '';
  GoogleDriveTokens? _sessionGoogleDriveTokens;
  late SyncPreferencesStore _store;
  late SyncCredentialStore _credentials;
  late AppDirectories _directories;
  late PageStorageService _storage;

  /// Active WebDAV password hydrated from [SecureCredentialStore] (never
  /// written to `sync_preferences.json`).
  String get sessionWebDavPassword => _sessionWebDavPassword;

  void setSessionWebDavPassword(String value) {
    _hasLocalWebDavPasswordOverride = true;
    _sessionWebDavPassword = value;
    unawaited(_enqueueOperation(() => _credentials.writeWebDavPassword(value)));
  }

  /// Active Google Drive OAuth tokens hydrated from [SecureCredentialStore]
  /// (never written to `sync_preferences.json` or logged).
  GoogleDriveTokens? get sessionGoogleDriveTokens => ref.mounted
      ? ref.read(googleDriveSessionTokensProvider)
      : _sessionGoogleDriveTokens;

  bool get isGoogleDriveConnected => sessionGoogleDriveTokens != null;

  void setSessionGoogleDriveTokens(GoogleDriveTokens? tokens) {
    _hasLocalGoogleDriveTokensOverride = true;
    _sessionGoogleDriveTokens = tokens;
    if (ref.mounted) {
      ref.read(googleDriveSessionTokensProvider.notifier).setTokens(tokens);
    }
    unawaited(
      _enqueueOperation(
        () => tokens == null
            ? _credentials.deleteGoogleDriveTokens()
            : _credentials.writeGoogleDriveTokens(tokens),
      ),
    );
  }

  void clearSessionGoogleDriveTokens() {
    setSessionGoogleDriveTokens(null);
  }

  @override
  SyncPreferences build() {
    _hasLocalOverride = false;
    _hasLocalWebDavPasswordOverride = false;
    _hasLocalGoogleDriveTokensOverride = false;
    _activeSaveFuture = null;
    final store = ref.watch(syncPreferencesStoreProvider);
    final rawCredentials = ref.watch(secureCredentialStoreProvider);
    final credentials = SyncCredentialStore(rawCredentials);
    final dirs = ref.watch(appDirectoriesProvider);
    final storage = ref.watch(pageStorageServiceProvider);
    final migration = SyncCredentialMigration(
      directories: dirs,
      storage: storage,
      credentials: credentials,
    );
    _store = store;
    _credentials = credentials;
    _directories = dirs;
    _storage = storage;
    final future = _loadPersisted(store, credentials, migration);
    _loadFuture = future;
    unawaited(future);
    return const SyncPreferences();
  }

  /// Waits for initial preferences & credential hydration (including any
  /// one-time migration from legacy `sync_preferences.json`).
  Future<void> ensureLoaded() => _loadFuture ?? Future<void>.value();

  /// Waits for any queued preference and credential writes to complete.
  Future<void> flushPendingSaves() => _activeSaveFuture ?? Future<void>.value();

  Future<void> _loadPersisted(
    SyncPreferencesStore store,
    SyncCredentialStore credentials,
    SyncCredentialMigration migration,
  ) async {
    await migration.migrateIfNeeded();
    final loaded = await store.load();
    final storedPassword = await credentials.readWebDavPassword();
    final storedTokens = await credentials.readGoogleDriveTokens();
    final storedClientSecret = await credentials.readGoogleDriveClientSecret();

    if (!ref.mounted) return;

    if (!_hasLocalWebDavPasswordOverride &&
        storedPassword != null &&
        storedPassword.isNotEmpty) {
      _sessionWebDavPassword = storedPassword;
    }

    if (!_hasLocalGoogleDriveTokensOverride && storedTokens != null) {
      _sessionGoogleDriveTokens = storedTokens;
      ref
          .read(googleDriveSessionTokensProvider.notifier)
          .setTokens(storedTokens);
    }

    if (!_hasLocalOverride) {
      final hydrated =
          (storedClientSecret != null && storedClientSecret.isNotEmpty)
          ? loaded.copyWith(googleDriveClientSecret: storedClientSecret)
          : loaded;
      if (state != hydrated) {
        state = hydrated;
      }
    }
  }

  Future<void> _enqueueOperation(Future<void> Function() action) {
    final prev = _activeSaveFuture ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) => action());
    _activeSaveFuture = next;
    return next;
  }

  Future<void> _update(SyncPreferences next, {String? clientSecretToPersist}) {
    final firstLocalOverride = !_hasLocalOverride;
    _hasLocalOverride = true;
    final hasClientSecretWrite = clientSecretToPersist != null;
    if (state == next && !firstLocalOverride && !hasClientSecretWrite) {
      return _activeSaveFuture ?? Future<void>.value();
    }
    state = next;
    final store = _store;
    final credentials = _credentials;
    return _enqueueOperation(() async {
      await store.save(next);
      if (clientSecretToPersist != null) {
        await credentials.writeGoogleDriveClientSecret(clientSecretToPersist);
      }
    });
  }

  Future<void> setMode(SyncMode mode) => _update(state.copyWith(mode: mode));

  Future<void> setSyncthingFolderPath(String path) =>
      _update(state.copyWith(syncthingFolderPath: path));

  Future<void> setWebDavConfig({
    required String url,
    required String username,
    String? remoteRoot,
  }) => _update(
    state.copyWith(
      webdavUrl: url,
      webdavUsername: username,
      webdavRemoteRoot: remoteRoot ?? state.webdavRemoteRoot,
    ),
  );

  /// Validates and imports a custom CA PEM/CRT certificate into
  /// `<rootDir>/certs/webdav_custom_ca.pem` and persists its relative POSIX
  /// path and display filename in `sync_preferences.json`.
  Future<WebDavCustomCaImportResult> importWebDavCustomCaFromFile(
    String sourceFilePath,
  ) async {
    final result = await WebDavTlsContext.importFromFile(
      directories: _directories,
      storage: _storage,
      sourceFilePath: sourceFilePath,
    );
    await _update(
      state.copyWith(
        webdavCustomCaRelPath: result.relativePath,
        webdavCustomCaFileName: result.fileName,
      ),
    );
    return result;
  }

  /// Removes any imported custom WebDAV CA file from disk and clears its
  /// metadata from `sync_preferences.json`.
  Future<void> removeWebDavCustomCa() async {
    final previousRelPath = state.webdavCustomCaRelPath;
    await WebDavTlsContext.removePersisted(
      directories: _directories,
      relativePath: previousRelPath.isNotEmpty
          ? previousRelPath
          : WebDavTlsContext.relativeCaPath,
    );
    await _update(
      state.copyWith(webdavCustomCaRelPath: '', webdavCustomCaFileName: ''),
    );
  }

  /// Loads the persisted custom WebDAV CA PEM on demand (only when the user
  /// triggers Test Connection or Sync Now).
  Future<String?> loadWebDavCustomCaPem() => WebDavTlsContext.loadPersistedPem(
    directories: _directories,
    storage: _storage,
    relativePath: state.webdavCustomCaRelPath,
  );

  Future<void> setGoogleDriveConfig({
    GoogleDriveScope? scope,
    String? clientId,
    String? clientSecret,
  }) {
    final scopeChanged = scope != null && scope != state.googleDriveScope;
    if (scopeChanged) {
      clearSessionGoogleDriveTokens();
    }
    return _update(
      state.copyWith(
        googleDriveScope: scope ?? state.googleDriveScope,
        googleDriveClientId: clientId ?? state.googleDriveClientId,
        googleDriveClientSecret: clientSecret ?? state.googleDriveClientSecret,
      ),
      clientSecretToPersist: clientSecret,
    );
  }

  Future<void> markSyncedNow() =>
      _update(state.copyWith(lastSyncedAt: DateTime.now().toUtc()));
}

final syncPreferencesProvider =
    NotifierProvider<SyncPreferencesNotifier, SyncPreferences>(
      SyncPreferencesNotifier.new,
    );

/// Ephemeral runtime state for an active or recently finished user-triggered
/// sync pass.
final class SyncRunState {
  const SyncRunState({
    this.isRunning = false,
    this.progress,
    this.lastReport,
    this.isCancelling = false,
  });

  final bool isRunning;
  final SyncProgress? progress;
  final SyncReport? lastReport;
  final bool isCancelling;

  SyncRunState copyWith({
    bool? isRunning,
    SyncProgress? progress,
    bool clearProgress = false,
    SyncReport? lastReport,
    bool clearLastReport = false,
    bool? isCancelling,
  }) => SyncRunState(
    isRunning: isRunning ?? this.isRunning,
    progress: clearProgress ? null : (progress ?? this.progress),
    lastReport: clearLastReport ? null : (lastReport ?? this.lastReport),
    isCancelling: isCancelling ?? this.isCancelling,
  );
}

/// Coordinates user-initiated sync execution, incremental [SyncProgress]
/// reporting, and cooperative cancellation via [SyncCancellationToken].
///
/// Offline-first invariant: [build] NEVER initiates network traffic or timers.
final class SyncRunNotifier extends Notifier<SyncRunState> {
  SyncCancellationToken? _activeToken;

  @override
  SyncRunState build() => const SyncRunState();

  /// Active [SyncProgress] snapshot while a sync pass is running, else `null`.
  SyncProgress? get activeProgress => state.progress;

  /// Whether a sync pass is currently running.
  bool get isSyncing => state.isRunning;

  /// Requests cooperative cancellation of the currently running sync pass.
  void cancelSync() {
    final token = _activeToken;
    if (token == null || token.isCancelled) return;
    token.cancel();
    if (ref.mounted) {
      state = state.copyWith(isCancelling: true);
    }
  }

  /// Runs one manual sync pass against [provider], streaming [SyncProgress]
  /// into [state] and honoring cooperative cancellation via [cancelSync].
  Future<SyncReport> runSync(SyncRemoteProvider provider) async {
    if (state.isRunning) {
      throw StateError('A sync operation is already in progress.');
    }

    final engine = ref.read(manifestSyncEngineProvider);
    final token = SyncCancellationToken();
    _activeToken = token;

    state = const SyncRunState(
      isRunning: true,
      progress: SyncProgress(phase: SyncPhase.preparing),
      isCancelling: false,
    );

    try {
      final report = await engine.syncWith(
        provider,
        onProgress: (progress) {
          if (!ref.mounted) return;
          state = state.copyWith(progress: progress);
        },
        cancellationToken: token,
      );
      if (ref.mounted) {
        if (report.downloadedElements > 0 ||
            report.deletedElements > 0 ||
            report.elementConflictsCreated > 0) {
          ref.invalidate(elementsListProvider);
        }
        state = SyncRunState(
          isRunning: false,
          progress: null,
          lastReport: report,
          isCancelling: false,
        );
      }
      return report;
    } catch (_) {
      // Intentional state-reset-and-rethrow so callers/UI observe the original sync error.
      if (ref.mounted) {
        state = state.copyWith(
          isRunning: false,
          clearProgress: true,
          isCancelling: false,
        );
      }
      rethrow;
    } finally {
      if (identical(_activeToken, token)) {
        _activeToken = null;
      }
    }
  }
}

final syncRunProvider = NotifierProvider<SyncRunNotifier, SyncRunState>(
  SyncRunNotifier.new,
);
