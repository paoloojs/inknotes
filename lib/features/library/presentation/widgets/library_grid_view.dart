import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../data/library_repository.dart';
import '../../domain/folder.dart';
import '../../domain/notebook.dart';
import '../../state/library_providers.dart';
import 'notebook_card.dart';

/// Main browsable grid view for [LibraryScreen]: filter pills, sort menu,
/// folder breadcrumbs, folder chips, empty states, and responsive notebook grid.
class LibraryGridView extends ConsumerWidget {
  const LibraryGridView({
    super.key,
    required this.isBusy,
    required this.formatDateTime,
    required this.templateLabel,
    required this.onCreateFolder,
    required this.onCreateNotebook,
    required this.onImportPdf,
    required this.onOpenNotebook,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onMoveNotebook,
    required this.onRenameNotebook,
    required this.onExportNotebookPdf,
    required this.onMoveNotebookToTrash,
  });

  final bool isBusy;
  final String Function(DateTime dt) formatDateTime;
  final String Function(PaperTemplate t) templateLabel;
  final VoidCallback onCreateFolder;
  final VoidCallback onCreateNotebook;
  final VoidCallback onImportPdf;
  final ValueChanged<Notebook> onOpenNotebook;
  final ValueChanged<Folder> onRenameFolder;
  final Future<void> Function(Folder folder) onDeleteFolder;
  final ValueChanged<Notebook> onMoveNotebook;
  final ValueChanged<Notebook> onRenameNotebook;
  final ValueChanged<Notebook> onExportNotebookPdf;
  final Future<void> Function(Notebook notebook) onMoveNotebookToTrash;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final foldersAsync = ref.watch(currentFoldersProvider);
    final notebooksAsync = ref.watch(currentNotebooksProvider);
    final breadcrumbAsync = ref.watch(folderBreadcrumbProvider);
    final currentFolderId = ref.watch(currentFolderIdProvider);
    final searchQuery = ref.watch(librarySearchQueryProvider);
    final activeFilter = ref.watch(libraryFilterProvider);
    final activeSort = ref.watch(librarySortProvider);
    final favoritesCount =
        ref.watch(favoritesCountProvider).asData?.value ?? 0;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final secondaryText =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
    final mutedText =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final surfaceBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF263042) : const Color(0xFFE2E8F0);
    final showingFavorites = activeFilter == LibraryFilter.favorites;
    final isSearching = searchQuery.trim().isNotEmpty;

    return CustomScrollView(
      slivers: [
        // Filter pills (Tutti / Preferiti) & Sort dropdown
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: surfaceBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _FilterPill(
                        label: l10n.libraryFilterAll,
                        icon: Icons.grid_view_rounded,
                        selected: !showingFavorites,
                        onTap: () => ref
                            .read(libraryFilterProvider.notifier)
                            .setFilter(LibraryFilter.all),
                      ),
                      const SizedBox(width: 4),
                      _FilterPill(
                        label: favoritesCount > 0
                            ? l10n.libraryFilterFavoritesCount(favoritesCount)
                            : l10n.libraryFilterFavorites,
                        icon: Icons.star_rounded,
                        iconColor: const Color(0xFFFACC15),
                        selected: showingFavorites,
                        onTap: () => ref
                            .read(libraryFilterProvider.notifier)
                            .setFilter(LibraryFilter.favorites),
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PopupMenuButton<LibrarySortOption>(
                      tooltip: l10n.librarySortTooltip,
                      initialValue: activeSort,
                      onSelected: (option) => ref
                          .read(librarySortProvider.notifier)
                          .setSort(option),
                      itemBuilder: (_) => [
                        for (final option in LibrarySortOption.values)
                          PopupMenuItem<LibrarySortOption>(
                            value: option,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  switch (option) {
                                    LibrarySortOption.modifiedDesc =>
                                      Icons.schedule_rounded,
                                    LibrarySortOption.nameAsc =>
                                      Icons.sort_by_alpha_rounded,
                                    LibrarySortOption.typeAsc =>
                                      Icons.category_outlined,
                                  },
                                  size: 16,
                                  color: option == activeSort
                                      ? const Color(0xFF3B82F6)
                                      : null,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    localizedSortOptionLabel(l10n, option),
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: option == activeSort
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (option == activeSort) ...[
                                  const SizedBox(width: 8),
                                  const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: Color(0xFF3B82F6),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: surfaceBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderColor),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.swap_vert_rounded,
                              size: 16,
                              color: secondaryText,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              l10n.librarySortPrefix(
                                localizedSortOptionLabel(l10n, activeSort),
                              ),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: primaryText,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: secondaryText,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!showingFavorites)
                      OutlinedButton.icon(
                        onPressed: onCreateFolder,
                        icon: const Icon(
                          Icons.create_new_folder_outlined,
                          size: 17,
                        ),
                        label: Text(l10n.libraryNewFolder),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: isBusy ? null : onImportPdf,
                      icon: const Icon(
                        Icons.picture_as_pdf_rounded,
                        size: 17,
                        color: Color(0xFFEF4444),
                      ),
                      label: Text(l10n.libraryImportPdf),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Breadcrumb header
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
            child: Row(
              children: [
                if (showingFavorites) ...[
                  const Icon(
                    Icons.star_rounded,
                    size: 18,
                    color: Color(0xFFFACC15),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isSearching
                        ? l10n.libraryFavoritesSearchResults
                        : l10n.libraryFavoriteNotebooks,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: primaryText,
                    ),
                  ),
                ] else ...[
                  InkWell(
                    onTap: () => ref
                        .read(currentFolderIdProvider.notifier)
                        .openFolder(null),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Text(
                        isSearching
                            ? l10n.librarySearchResults
                            : l10n.libraryAllNotebooks,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: currentFolderId == null
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: currentFolderId == null
                              ? primaryText
                              : secondaryText,
                        ),
                      ),
                    ),
                  ),
                  if (!isSearching)
                    ...breadcrumbAsync.maybeWhen(
                      data: (trail) => [
                        for (final folder in trail) ...[
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: mutedText,
                          ),
                          InkWell(
                            onTap: () => ref
                                .read(currentFolderIdProvider.notifier)
                                .openFolder(folder.id),
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 4,
                              ),
                              child: Text(
                                folder.name,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: folder.id == currentFolderId
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: folder.id == currentFolderId
                                      ? primaryText
                                      : secondaryText,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                      orElse: () => const <Widget>[],
                    ),
                ],
              ],
            ),
          ),
        ),

        // Folders section
        if (!isSearching && !showingFavorites)
          foldersAsync.when(
            data: (folders) {
              if (folders.isEmpty) {
                return const SliverToBoxAdapter(child: SizedBox.shrink());
              }
              return SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.libraryFoldersSection,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: mutedText,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final folder in folders)
                            _FolderCard(
                              folder: folder,
                              onOpen: () => ref
                                  .read(currentFolderIdProvider.notifier)
                                  .openFolder(folder.id),
                              onRename: () => onRenameFolder(folder),
                              onDelete: () => onDeleteFolder(folder),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
            loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
            error: (err, _) => SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(l10n.libraryFoldersLoadError('$err')),
              ),
            ),
          ),

        // Notebooks Grid
        notebooksAsync.when(
          data: (notebooks) {
            if (notebooks.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: surfaceBg,
                            shape: BoxShape.circle,
                            border: Border.all(color: borderColor),
                          ),
                          child: Icon(
                            showingFavorites
                                ? Icons.star_border_rounded
                                : Icons.menu_book_rounded,
                            size: 40,
                            color: showingFavorites
                                ? const Color(0xFFFACC15)
                                : mutedText,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          isSearching
                              ? l10n.libraryEmptySearch(searchQuery)
                              : (showingFavorites
                                  ? l10n.libraryEmptyFavorites
                                  : l10n.libraryEmptyFolder),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          showingFavorites
                              ? l10n.libraryEmptyFavoritesHint
                              : l10n.libraryEmptyFolderHint,
                          style: TextStyle(fontSize: 13, color: mutedText),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 18),
                        if (showingFavorites)
                          OutlinedButton.icon(
                            onPressed: () => ref
                                .read(libraryFilterProvider.notifier)
                                .setFilter(LibraryFilter.all),
                            icon: const Icon(Icons.grid_view_rounded, size: 17),
                            label: Text(l10n.libraryShowAllNotebooks),
                          )
                        else
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              FilledButton.icon(
                                onPressed: onCreateNotebook,
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: Text(l10n.libraryCreateNotebookBtn),
                              ),
                              OutlinedButton.icon(
                                onPressed: isBusy ? null : onImportPdf,
                                icon: const Icon(
                                  Icons.picture_as_pdf_rounded,
                                  size: 18,
                                  color: Color(0xFFEF4444),
                                ),
                                label: Text(l10n.libraryImportPdf),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }

            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 250,
                  mainAxisExtent: 235,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final nb = notebooks[index];
                    return NotebookCard(
                      notebook: nb,
                      templateLabel: templateLabel(nb.defaultTemplate),
                      updatedLabel: formatDateTime(nb.updatedAt),
                      onOpen: () => onOpenNotebook(nb),
                      onToggleFavorite: () => ref
                          .read(libraryRepositoryProvider)
                          .toggleFavorite(nb.id, !nb.isFavorite),
                      onMove: () => onMoveNotebook(nb),
                      onRename: () => onRenameNotebook(nb),
                      onExportPdf: () => onExportNotebookPdf(nb),
                      onMoveToTrash: () => onMoveNotebookToTrash(nb),
                    );
                  },
                  childCount: notebooks.length,
                ),
              ),
            );
          },
          loading: () => const SliverFillRemaining(
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (err, _) => SliverFillRemaining(
            child: Center(child: Text(l10n.libraryNotebooksLoadError('$err'))),
          ),
        ),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.iconColor,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedBg =
        isDark ? const Color(0xFF2563EB) : const Color(0xFF1E293B);
    final unselectedFg =
        isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569);

    return Material(
      color: selected ? selectedBg : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected
                    ? (iconColor ?? Colors.white)
                    : (iconColor ?? unselectedFg),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : unselectedFg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({
    required this.folder,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final Folder folder;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF263042) : const Color(0xFFE2E8F0);
    final titleColor =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final iconColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.folder_rounded,
                color: Color(folder.colorArgb),
                size: 22,
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  folder.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
              ),
              PopupMenuButton<String>(
                iconSize: 18,
                iconColor: iconColor,
                padding: EdgeInsets.zero,
                onSelected: (value) {
                  if (value == 'rename') onRename();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(l10n.commonRename),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(l10n.commonMoveToTrash),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
