import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/platform/app_directories.dart';
import '../data/database_backup_service.dart';
import '../data/library_repository.dart';
import '../data/local_database.dart' show LocalDatabase;
import '../data/page_storage_service.dart';
import '../data/pdf_export_service.dart';
import '../domain/folder.dart';
import '../domain/notebook.dart';
import '../domain/page_record.dart';

/// Filter mode in the Library screen.
enum LibraryFilter {
  all,
  favorites,
}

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

/// Main transactional library repository.
final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  final db = ref.watch(localDatabaseProvider);
  final storage = ref.watch(pageStorageServiceProvider);
  return LibraryRepository(database: db, storage: storage);
});

/// Vector PDF exporter service (`package:pdf`).
final pdfExportServiceProvider = Provider<PdfExportService>((ref) {
  return const PdfExportService();
});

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

/// Breadcrumb trail for the currently open folder.
final folderBreadcrumbProvider = FutureProvider<List<Folder>>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  final folderId = ref.watch(currentFolderIdProvider);
  return repo.getFolderBreadcrumb(folderId);
});

/// Runs an automatic SQLite backup check once per app session (non-blocking).
final autoBackupTriggerProvider = FutureProvider<DatabaseBackupInfo?>((ref) async {
  final backupService = ref.watch(databaseBackupServiceProvider);
  return backupService.createBackupIfDue();
});
