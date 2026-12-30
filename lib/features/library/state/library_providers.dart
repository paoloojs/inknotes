// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/android_intent_service.dart';
import '../../../core/platform/desktop_file_open_service.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../data/database_backup_service.dart';
import '../data/library_preferences_store.dart';
import '../data/library_repository.dart';
import '../data/local_database.dart' show LocalDatabase;
import '../data/page_storage_service.dart';
import '../data/pdf_export_service.dart';
import '../data/pdf_password_store.dart';
import '../data/repository/library_repository_policies.dart';
import '../domain/folder.dart';
import '../domain/notebook.dart';
import '../domain/page_record.dart';

export '../data/library_preferences_store.dart'
    show LibraryPreferences, LibraryViewMode;

/// Filter mode in the Library screen.
enum LibraryFilter { all, favorites }

/// Root persistent storage paths (overridable in tests).
final appDirectoriesProvider = Provider<AppDirectories>((ref) {
  return AppDirectories();
});

/// Singleton local Drift SQLite database (closed automatically on dispose).
final localDatabaseProvider = Provider<LocalDatabase>((ref) {
  final dirs = ref.watch(appDirectoriesProvider);
  final db = LocalDatabase(directories: dirs);
  ref.onDispose(db.close);
  return db;
});

/// Binary `.ink` + local `source.pdf` storage service.
final pageStorageServiceProvider = Provider<PageStorageService>((ref) {
  final dirs = ref.watch(appDirectoriesProvider);
  return PageStorageService(directories: dirs);
});

/// Automatic local SQLite backup service with rotation.
final databaseBackupServiceProvider = Provider<DatabaseBackupService>((ref) {
  final db = ref.watch(localDatabaseProvider);
  final dirs = ref.watch(appDirectoriesProvider);
  return DatabaseBackupService(database: db, directories: dirs);
});

/// Strictly in-memory password cache and prompt coordinator for encrypted PDFs.
final pdfPasswordStoreProvider = Provider<PdfPasswordStore>((ref) {
  return PdfPasswordStore();
});

/// Android incoming VIEW/SEND/SEND_MULTIPLE intent bridge (no-op on desktop).
final androidIntentServiceProvider = Provider<AndroidIntentService>((ref) {
  final service = AndroidIntentService();
  ref.onDispose(service.dispose);
  return service;
});

/// Desktop cold-start and warm-start file-open bridge (`.pdf` and `.inkpack`).
///
/// Defaults to the process-wide [DesktopFileOpenService.instance] seeded by
/// `main(List<String> args)`. Override in widget tests with an isolated
/// instance.
final desktopFileOpenServiceProvider = Provider<DesktopFileOpenService>((ref) {
  return DesktopFileOpenService.instance;
});

/// Main transactional library repository.
final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  final db = ref.watch(localDatabaseProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  final passwordStore = ref.watch(pdfPasswordStoreProvider);
  return LibraryRepository(
    database: db,
    storage: storage,
    pdfPasswordStore: passwordStore,
  );
});

/// Vector PDF exporter service (`package:pdf`).
final pdfExportServiceProvider = Provider<PdfExportService>((ref) {
  return const PdfExportService();
});

/// Persistent local JSON store for library preferences
/// (`<root>/library_preferences.json`).
final libraryPreferencesStoreProvider = Provider<LibraryPreferencesStore>(
  (ref) =>
      LibraryPreferencesStore(directories: ref.watch(appDirectoriesProvider)),
);

/// Manages persistent Library presentation preferences (`viewMode` and
/// `keepFoldersOnTop`) with safe async hydration.
final class LibraryPreferencesNotifier extends Notifier<LibraryPreferences> {
  bool _hasLocalOverride = false;
  Future<void>? _loadFuture;
  Future<void>? _activeSaveFuture;

  @override
  LibraryPreferences build() {
    _hasLocalOverride = false;
    _activeSaveFuture = null;
    final store = ref.watch(libraryPreferencesStoreProvider);
    final future = _loadPersisted(store);
    _loadFuture = future;
    unawaited(future);
    return const LibraryPreferences();
  }

  /// Waits for initial preferences hydration from `<root>/library_preferences.json`.
  Future<void> ensureLoaded() => _loadFuture ?? Future<void>.value();

  Future<void> flushPendingSaves() => _activeSaveFuture ?? Future<void>.value();

  Future<void> _loadPersisted(LibraryPreferencesStore store) async {
    final loaded = await store.load();
    if (!ref.mounted || _hasLocalOverride) return;
    if (state != loaded) {
      state = loaded;
    }
  }

  Future<void> _enqueueSave(
    LibraryPreferencesStore store,
    LibraryPreferences snapshot,
  ) {
    final prev = _activeSaveFuture ?? Future<void>.value();
    final next = prev.then((_) async {
      try {
        await store.save(snapshot);
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'LibraryPreferencesNotifier._enqueueSave',
        );
      }
    });
    _activeSaveFuture = next;
    return next;
  }

  Future<void> _update(LibraryPreferences next) {
    final firstLocalOverride = !_hasLocalOverride;
    _hasLocalOverride = true;
    if (state == next && !firstLocalOverride) {
      return _activeSaveFuture ?? Future<void>.value();
    }
    state = next;
    final store = ref.read(libraryPreferencesStoreProvider);
    return _enqueueSave(store, next);
  }

  Future<void> setViewMode(LibraryViewMode mode) =>
      _update(state.copyWith(viewMode: mode));

  Future<void> toggleViewMode() => setViewMode(
    state.viewMode == LibraryViewMode.grid
        ? LibraryViewMode.list
        : LibraryViewMode.grid,
  );

  Future<void> setKeepFoldersOnTop(bool value) =>
      _update(state.copyWith(keepFoldersOnTop: value));

  Future<void> toggleKeepFoldersOnTop() =>
      setKeepFoldersOnTop(!state.keepFoldersOnTop);
}

final libraryPreferencesProvider =
    NotifierProvider<LibraryPreferencesNotifier, LibraryPreferences>(
      LibraryPreferencesNotifier.new,
    );

final libraryViewModeProvider = Provider<LibraryViewMode>(
  (ref) => ref.watch(libraryPreferencesProvider.select((p) => p.viewMode)),
);

final keepFoldersOnTopProvider = Provider<bool>(
  (ref) =>
      ref.watch(libraryPreferencesProvider.select((p) => p.keepFoldersOnTop)),
);

/// Currently selected folder ID in the Library screen (`null` = root).
final class CurrentFolderNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void openFolder(String? folderId) => state = folderId;
}

final currentFolderIdProvider =
    NotifierProvider<CurrentFolderNotifier, String?>(CurrentFolderNotifier.new);

/// Active Library filter (`all` vs `favorites`).
final class LibraryFilterNotifier extends Notifier<LibraryFilter> {
  @override
  LibraryFilter build() => LibraryFilter.all;

  void setFilter(LibraryFilter filter) => state = filter;
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilter>(
      LibraryFilterNotifier.new,
    );

/// Active Library sorting option (`modifiedDesc`, `nameAsc`, `typeAsc`).
final class LibrarySortNotifier extends Notifier<LibrarySortOption> {
  @override
  LibrarySortOption build() => LibrarySortOption.modifiedDesc;

  void setSort(LibrarySortOption sort) => state = sort;
}

final librarySortProvider =
    NotifierProvider<LibrarySortNotifier, LibrarySortOption>(
      LibrarySortNotifier.new,
    );

/// Search filter in the Library screen.
final class LibrarySearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String value) => state = value;
  void clear() => state = '';
}

final librarySearchQueryProvider =
    NotifierProvider<LibrarySearchNotifier, String>(LibrarySearchNotifier.new);

/// Reactive list of child folders inside the current folder.
final currentFoldersProvider = StreamProvider<List<Folder>>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  final folderId = ref.watch(currentFolderIdProvider);
  return repo.watchFolders(parentId: folderId);
});

/// Reactive list of notebooks visible in the current view (filtered & sorted).
final currentNotebooksProvider = StreamProvider<List<Notebook>>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  final folderId = ref.watch(currentFolderIdProvider);
  final filter = ref.watch(libraryFilterProvider);
  final sort = ref.watch(librarySortProvider);
  final query = ref.watch(librarySearchQueryProvider);
  return repo.watchNotebooks(
    folderId: folderId,
    allFolders: query.trim().isNotEmpty,
    favoritesOnly: filter == LibraryFilter.favorites,
    sort: sort,
    searchQuery: query,
  );
});

/// Reactive count of favorite notebooks across the entire Library.
final favoritesCountProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  return repo.watchFavoritesCount();
});

/// Reactive list of all soft-deleted items in the Trash.
final trashItemsProvider = StreamProvider<List<TrashItem>>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  return repo.watchTrashItems();
});

/// Reactive list of all active folders across the Library.
final allActiveFoldersProvider = StreamProvider<List<Folder>>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  return repo.watchAllActiveFolders();
});

/// Reactive breadcrumb trail for the currently open folder (automatically
/// updates when the open folder or any ancestor is renamed, moved, or trashed).
final folderBreadcrumbProvider = FutureProvider<List<Folder>>((ref) async {
  final folderId = ref.watch(currentFolderIdProvider);
  if (folderId == null) return const <Folder>[];
  final foldersAsync = ref.watch(allActiveFoldersProvider);
  if (foldersAsync case AsyncData<List<Folder>>(:final value)) {
    return LibraryRepositoryPolicies.buildFolderBreadcrumb(
      folderId: folderId,
      foldersById: <String, Folder>{for (final f in value) f.id: f},
    );
  }
  final repo = ref.watch(libraryRepositoryProvider);
  return repo.getFolderBreadcrumb(folderId);
});

/// Runs an automatic SQLite backup check once per app session (non-blocking).
final autoBackupTriggerProvider = FutureProvider<DatabaseBackupInfo?>((
  ref,
) async {
  final backupService = ref.watch(databaseBackupServiceProvider);
  return backupService.createBackupIfDue();
});
