// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../sync/domain/notebook_tombstone.dart';
import '../../domain/folder.dart';
import '../../domain/notebook.dart';
import '../../domain/page_record.dart';

/// Sorting criteria for notebooks in the Library screen.
enum LibrarySortOption { modifiedDesc, nameAsc, typeAsc }

/// Pure, stateless domain policies used by [LibraryRepository] and its
/// focused Drift/filesystem stores.
abstract final class LibraryRepositoryPolicies {
  /// Default fallback title when importing images with a blank title.
  static const String defaultSharedImagesTitle = 'Shared Images';

  /// Normalizes a user-provided folder or notebook title before persistence.
  static String normalizeEntityName(String raw) => raw.trim();

  /// Normalizes a library search filter string for case-insensitive matching.
  static String normalizeSearchQuery(String searchQuery) =>
      searchQuery.trim().toLowerCase();

  /// Escapes SQL `LIKE` metacharacters (`\`, `%`, `_`) so user search input
  /// matches literally when paired with `ESCAPE '\'`.
  static String escapeSqlLikePattern(String input) => input
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  /// Resolves a non-empty title for batch image-to-notebook imports.
  static String resolveImportedImagesTitle(String rawTitle) {
    final trimmed = rawTitle.trim();
    return trimmed.isEmpty ? defaultSharedImagesTitle : trimmed;
  }

  /// Deterministic file-type sort rank:
  /// Notebook (`0`) -> Whiteboard (`1`) -> PDF (`2`).
  static int fileTypeSortRank(Notebook notebook) {
    if (notebook.hasPdf) return 2;
    if (notebook.isWhiteboard) return 1;
    return 0;
  }

  /// Compares two notebooks for [LibrarySortOption.typeAsc]:
  /// pinned notebooks first, then file-type rank, then case-insensitive title.
  static int compareNotebooksByType(Notebook a, Notebook b) {
    final pinCmp = (b.isPinned ? 1 : 0).compareTo(a.isPinned ? 1 : 0);
    if (pinCmp != 0) return pinCmp;
    final rankCmp = fileTypeSortRank(a).compareTo(fileTypeSortRank(b));
    if (rankCmp != 0) return rankCmp;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  /// Applies post-query deterministic sorting required by [sort].
  static List<Notebook> applyNotebookSort(
    List<Notebook> notebooks,
    LibrarySortOption sort,
  ) {
    if (sort == LibrarySortOption.typeAsc) {
      notebooks.sort(compareNotebooksByType);
    }
    return notebooks;
  }

  /// Computes a restore `updatedAt` timestamp that stays strictly newer than
  /// [tombstone] even after SQLite/Drift truncates timestamps to 1-second
  /// resolution, preventing sync from immediately re-trashing a restored item.
  static DateTime effectiveRestoreTimestamp(
    DateTime now,
    NotebookTombstone? tombstone,
  ) {
    if (tombstone == null) return now;
    final nowTruncatedSecMs =
        (now.toUtc().millisecondsSinceEpoch ~/ 1000) * 1000;
    if (nowTruncatedSecMs > tombstone.deletedAtUtcMs) {
      return now;
    }
    final minRestoredMs = ((tombstone.deletedAtUtcMs ~/ 1000) + 1) * 1000;
    return DateTime.fromMillisecondsSinceEpoch(
      minRestoredMs,
      isUtc: true,
    ).toLocal();
  }

  /// Deep structural equality check for deduplicating Trash stream emissions.
  static bool trashItemListsEqual(List<TrashItem> a, List<TrashItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.id != right.id ||
          left.kind != right.kind ||
          left.title != right.title ||
          left.hasPdf != right.hasPdf ||
          left.pageIndex != right.pageIndex ||
          left.deletedAt != right.deletedAt ||
          left.parentNotebookId != right.parentNotebookId ||
          left.parentNotebookTitle != right.parentNotebookTitle) {
        return false;
      }
    }
    return true;
  }

  /// Builds the unified Trash list from deleted folders, all notebooks, and
  /// deleted pages, hiding pages whose parent notebook is itself in Trash or
  /// missing, sorted newest-deleted first.
  static List<TrashItem> buildTrashItems({
    required Iterable<Folder> deletedFolders,
    required Iterable<Notebook> allNotebooks,
    required Iterable<PageRecord> deletedPages,
  }) {
    final activeNotebooksById = deletedPages.isEmpty
        ? const <String, Notebook>{}
        : <String, Notebook>{
            for (final nb in allNotebooks)
              if (nb.deletedAt == null) nb.id: nb,
          };
    final items = <TrashItem>[];

    for (final f in deletedFolders) {
      final deletedAt = f.deletedAt;
      if (deletedAt == null) continue;
      items.add(
        TrashItem(
          id: f.id,
          kind: TrashItemKind.folder,
          title: f.name,
          deletedAt: deletedAt,
        ),
      );
    }

    for (final nb in allNotebooks) {
      final deletedAt = nb.deletedAt;
      if (deletedAt == null) continue;
      items.add(
        TrashItem(
          id: nb.id,
          kind: TrashItemKind.notebook,
          title: nb.title,
          hasPdf: nb.hasPdf,
          deletedAt: deletedAt,
        ),
      );
    }

    for (final pg in deletedPages) {
      final deletedAt = pg.deletedAt;
      if (deletedAt == null) continue;
      final parent = activeNotebooksById[pg.notebookId];
      // Hide pages belonging to a notebook that is itself in Trash to keep
      // the Trash list clean and avoid confusing duplicate entries.
      if (parent == null) continue;
      items.add(
        TrashItem(
          id: pg.id,
          kind: TrashItemKind.page,
          pageIndex: pg.pageIndex,
          deletedAt: deletedAt,
          parentNotebookId: parent.id,
          parentNotebookTitle: parent.title,
        ),
      );
    }

    items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return items;
  }

  /// Resolves the root-to-leaf ancestor trail for [folderId] from an in-memory
  /// folder lookup map while guarding against parent-pointer cycles.
  static List<Folder> buildFolderBreadcrumb({
    required String? folderId,
    required Map<String, Folder> foldersById,
  }) {
    final trail = <Folder>[];
    var currentId = folderId;
    final visited = <String>{};
    while (currentId != null && visited.add(currentId)) {
      final folder = foldersById[currentId];
      if (folder == null) break;
      trail.insert(0, folder);
      currentId = folder.parentId;
    }
    return trail;
  }
}
