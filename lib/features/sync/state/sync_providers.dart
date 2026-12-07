import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/state/library_providers.dart';
import '../data/google_drive_oauth_client.dart';
import '../data/inkpack_service.dart';
import '../data/manifest_sync_engine.dart';
import '../data/sync_preferences_store.dart';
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
        SyncWarning,
        SyncWarningKind;
export '../data/sync_preferences_store.dart' show SyncMode, SyncPreferences;

/// Portable `.inkpack` full-library export/import service.
final inkpackServiceProvider = Provider<InkpackService>((ref) {
  final repository = ref.watch(libraryRepositoryProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  return InkpackService(
    repository: repository,
    storage: storage,
  );
});

/// Two-way manifest-based sync engine coordinating local notebooks with any
/// [SyncRemoteProvider].
final manifestSyncEngineProvider = Provider<ManifestSyncEngine>((ref) {
  final repository = ref.watch(libraryRepositoryProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  return ManifestSyncEngine(
    repository: repository,
    storage: storage,
  );
});

/// Persistent local JSON store for sync preferences
/// (`<root>/sync_preferences.json`).
final syncPreferencesStoreProvider = Provider<SyncPreferencesStore>((ref) {
  final dirs = ref.watch(appDirectoriesProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  return SyncPreferencesStore(
    directories: dirs,
    storage: storage,
  );
});

/// Strictly in-memory session-only Google Drive OAuth tokens.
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
/// with strictly in-memory session-only storage for the WebDAV password and
/// Google Drive OAuth tokens.
///
/// Offline-first invariant: [build] and hydration ONLY read local JSON and
/// NEVER initiate any network request or background timer.
final class SyncPreferencesNotifier extends Notifier<SyncPreferences> {
  bool _hasLocalOverride = false;
  Future<void>? _loadFuture;
  Future<void>? _activeSaveFuture;
  String _sessionWebDavPassword = '';
  GoogleDriveTokens? _sessionGoogleDriveTokens;

  /// Session-only WebDAV password held strictly in memory (never written to
  /// `sync_preferences.json`).
  String get sessionWebDavPassword => _sessionWebDavPassword;

  void setSessionWebDavPassword(String value) {
    _sessionWebDavPassword = value;
  }

  /// Session-only Google Drive OAuth tokens held strictly in memory (never
  /// written to `sync_preferences.json` or logged).
  GoogleDriveTokens? get sessionGoogleDriveTokens => ref.mounted
      ? ref.read(googleDriveSessionTokensProvider)
      : _sessionGoogleDriveTokens;

  bool get isGoogleDriveConnected => sessionGoogleDriveTokens != null;

  void setSessionGoogleDriveTokens(GoogleDriveTokens? tokens) {
    _sessionGoogleDriveTokens = tokens;
    if (ref.mounted) {
      ref.read(googleDriveSessionTokensProvider.notifier).setTokens(tokens);
    }
  }

  void clearSessionGoogleDriveTokens() {
    setSessionGoogleDriveTokens(null);
  }

  @override
  SyncPreferences build() {
    _hasLocalOverride = false;
    _activeSaveFuture = null;
    final store = ref.watch(syncPreferencesStoreProvider);
    final future = _loadPersisted(store);
    _loadFuture = future;
    unawaited(future);
    return const SyncPreferences();
  }

  /// Waits for initial preferences hydration from `<root>/sync_preferences.json`.
  Future<void> ensureLoaded() => _loadFuture ?? Future<void>.value();

  /// Waits for any queued disk saves to complete.
  Future<void> flushPendingSaves() =>
      _activeSaveFuture ?? Future<void>.value();

  Future<void> _loadPersisted(SyncPreferencesStore store) async {
    final loaded = await store.load();
    if (!ref.mounted || _hasLocalOverride) return;
    if (state != loaded) {
      state = loaded;
    }
  }

  Future<void> _enqueueSave(
    SyncPreferencesStore store,
    SyncPreferences snapshot,
  ) {
    final prev = _activeSaveFuture ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) => store.save(snapshot));
    _activeSaveFuture = next;
    return next;
  }

  Future<void> _update(SyncPreferences next) {
    final firstLocalOverride = !_hasLocalOverride;
    _hasLocalOverride = true;
    if (state == next && !firstLocalOverride) {
      return _activeSaveFuture ?? Future<void>.value();
    }
    state = next;
    final store = ref.read(syncPreferencesStoreProvider);
    return _enqueueSave(store, next);
  }

  Future<void> setMode(SyncMode mode) => _update(state.copyWith(mode: mode));

  Future<void> setSyncthingFolderPath(String path) =>
      _update(state.copyWith(syncthingFolderPath: path));

  Future<void> setWebDavConfig({
    required String url,
    required String username,
    String? remoteRoot,
  }) =>
      _update(
        state.copyWith(
          webdavUrl: url,
          webdavUsername: username,
          webdavRemoteRoot: remoteRoot ?? state.webdavRemoteRoot,
        ),
      );

  Future<void> setGoogleDriveConfig({
    GoogleDriveScope? scope,
    String? clientId,
    String? clientSecret,
  }) {
    final scopeChanged = scope != null && scope != state.googleDriveScope;
    if (scopeChanged && isGoogleDriveConnected) {
      clearSessionGoogleDriveTokens();
    }
    return _update(
      state.copyWith(
        googleDriveScope: scope ?? state.googleDriveScope,
        googleDriveClientId: clientId ?? state.googleDriveClientId,
        googleDriveClientSecret: clientSecret ?? state.googleDriveClientSecret,
      ),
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
  }) =>
      SyncRunState(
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
        state = SyncRunState(
          isRunning: false,
          progress: null,
          lastReport: report,
          isCancelling: false,
        );
      }
      return report;
    } catch (_) {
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
