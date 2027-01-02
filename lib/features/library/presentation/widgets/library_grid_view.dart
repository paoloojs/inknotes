// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../data/library_repository.dart';
import '../../domain/folder.dart';
import '../../domain/notebook.dart';
import '../../state/library_providers.dart';
import 'library_breadcrumb_bar.dart';
import 'notebook_card.dart';

export 'library_breadcrumb_bar.dart'
    show LibraryBreadcrumbBar, LibrarySectionHeader;

/// Main browsable grid view for [LibraryScreen]: filter pills, sort menu,
/// folder breadcrumbs, folder chips, pinned section, empty states, and
/// responsive notebook grid.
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
    this.onTogglePinned,
    this.selectionMode = false,
    this.selectedNotebookIds = const <String>{},
    this.onToggleSelectNotebook,
    this.onLongPressNotebook,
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
  final ValueChanged<Notebook>? onTogglePinned;
  final bool selectionMode;
  final Set<String> selectedNotebookIds;
  final ValueChanged<Notebook>? onToggleSelectNotebook;
  final ValueChanged<Notebook>? onLongPressNotebook;

  Widget _buildNotebookGridSliver(
    WidgetRef ref,
    List<Notebook> items, {
    required bool hasMoreBelow,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, hasMoreBelow ? 16 : 12),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 250,
          mainAxisExtent: 235,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final nb = items[index];
          return NotebookCard(
            notebook: nb,
            templateLabel: templateLabel(nb.defaultTemplate),
            updatedLabel: formatDateTime(nb.updatedAt),
            onOpen: () => onOpenNotebook(nb),
            onToggleFavorite: () {
              unawaited(
                ref
                    .read(libraryRepositoryProvider)
                    .toggleFavorite(nb.id, !nb.isFavorite)
                    .catchError((Object e, StackTrace st) {
                      LocalLogService.instance.recordError(
                        e,
                        st,
                        context: 'LibraryGridView.toggleFavorite',
                      );
                    }),
              );
            },
            onTogglePinned: () {
              if (onTogglePinned != null) {
                onTogglePinned!(nb);
              } else {
                unawaited(
                  ref
                      .read(libraryRepositoryProvider)
                      .toggleNotebookPinned(nb.id)
                      .then<void>(
                        (_) {},
                        onError: (Object e, StackTrace st) {
                          LocalLogService.instance.recordError(
                            e,
                            st,
                            context: 'LibraryGridView.toggleNotebookPinned',
                          );
                        },
                      ),
                );
              }
            },
            onMove: () => onMoveNotebook(nb),
            onRename: () => onRenameNotebook(nb),
            onExportPdf: () => onExportNotebookPdf(nb),
            onMoveToTrash: () => onMoveNotebookToTrash(nb),
            selectionMode: selectionMode,
            isSelected: selectedNotebookIds.contains(nb.id),
            onToggleSelect: onToggleSelectNotebook == null
                ? null
                : () => onToggleSelectNotebook!(nb),
            onLongPress: onLongPressNotebook == null
                ? null
                : () => onLongPressNotebook!(nb),
          );
        }, childCount: items.length),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return LibrarySliverShell(
      scrollViewKey: const Key('library_grid_view'),
      isBusy: isBusy,
      onCreateFolder: onCreateFolder,
      onCreateNotebook: onCreateNotebook,
      onImportPdf: onImportPdf,
      foldersSliverBuilder: (_, ref, folders) => [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LibrarySectionHeader(title: l10n.libraryFoldersSection),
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
        ),
      ],
      notebooksSliverBuilder: (_, ref, items, {required hasMoreBelow}) =>
          _buildNotebookGridSliver(ref, items, hasMoreBelow: hasMoreBelow),
    );
  }
}

/// Shared scrollable shell for [LibraryGridView] and [LibraryListView] that
/// coordinates filter pills, sort menu, breadcrumbs, `keepFoldersOnTop`
/// ordering, pinned/unpinned notebook sections, and empty states.
class LibrarySliverShell extends ConsumerWidget {
  const LibrarySliverShell({
    super.key,
    required this.scrollViewKey,
    required this.isBusy,
    required this.onCreateFolder,
    required this.onCreateNotebook,
    required this.onImportPdf,
    required this.foldersSliverBuilder,
    required this.notebooksSliverBuilder,
  });

  final Key scrollViewKey;
  final bool isBusy;
  final VoidCallback onCreateFolder;
  final VoidCallback onCreateNotebook;
  final VoidCallback onImportPdf;
  final List<Widget> Function(
    BuildContext context,
    WidgetRef ref,
    List<Folder> folders,
  )
  foldersSliverBuilder;
  final Widget Function(
    BuildContext context,
    WidgetRef ref,
    List<Notebook> notebooks, {
    required bool hasMoreBelow,
  })
  notebooksSliverBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final foldersAsync = ref.watch(currentFoldersProvider);
    final notebooksAsync = ref.watch(currentNotebooksProvider);
    final searchQuery = ref.watch(librarySearchQueryProvider);
    final activeFilter = ref.watch(libraryFilterProvider);
    final keepFoldersOnTop = ref.watch(keepFoldersOnTopProvider);

    final showingFavorites = activeFilter == LibraryFilter.favorites;
    final isSearching = searchQuery.trim().isNotEmpty;
    final showFolders = !isSearching && !showingFavorites;
    final hasFolders =
        showFolders && (foldersAsync.asData?.value.isNotEmpty ?? false);

    final folderSlivers = !showFolders
        ? const <Widget>[]
        : foldersAsync.when(
            data: (folders) => folders.isEmpty
                ? const <Widget>[]
                : foldersSliverBuilder(context, ref, folders),
            loading: () => const <Widget>[],
            error: (err, _) => [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(l10n.libraryFoldersLoadError('$err')),
                ),
              ),
            ],
          );

    final foldersFollowNotebooks = !keepFoldersOnTop && hasFolders;
    final notebookSlivers = notebooksAsync.when(
      data: (notebooks) {
        if (notebooks.isEmpty) {
          final emptyWidget = LibraryEmptyNotebooksState(
            showingFavorites: showingFavorites,
            isSearching: isSearching,
            searchQuery: searchQuery,
            isBusy: isBusy,
            onCreateNotebook: onCreateNotebook,
            onImportPdf: onImportPdf,
          );
          if (foldersFollowNotebooks) {
            return [SliverToBoxAdapter(child: emptyWidget)];
          }
          return [
            SliverFillRemaining(hasScrollBody: false, child: emptyWidget),
          ];
        }

        final pinned = notebooks
            .where((n) => n.isPinned)
            .toList(growable: false);
        final unpinned = notebooks
            .where((n) => !n.isPinned)
            .toList(growable: false);
        if (pinned.isEmpty) {
          return [
            notebooksSliverBuilder(
              context,
              ref,
              unpinned,
              hasMoreBelow: foldersFollowNotebooks,
            ),
          ];
        }

        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: LibrarySectionHeader(
                title: l10n.librarySectionPinned,
                icon: Icons.push_pin_rounded,
              ),
            ),
          ),
          notebooksSliverBuilder(
            context,
            ref,
            pinned,
            hasMoreBelow: unpinned.isNotEmpty || foldersFollowNotebooks,
          ),
          if (unpinned.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                child: LibrarySectionHeader(
                  title: l10n.librarySectionNotebooks,
                ),
              ),
            ),
            notebooksSliverBuilder(
              context,
              ref,
              unpinned,
              hasMoreBelow: foldersFollowNotebooks,
            ),
          ],
        ];
      },
      loading: () => const [
        SliverFillRemaining(child: Center(child: CircularProgressIndicator())),
      ],
      error: (err, _) => [
        SliverFillRemaining(
          child: Center(child: Text(l10n.libraryNotebooksLoadError('$err'))),
        ),
      ],
    );

    return CustomScrollView(
      key: scrollViewKey,
      slivers: [
        SliverToBoxAdapter(
          child: LibraryFilterAndSortBar(
            isBusy: isBusy,
            onCreateFolder: onCreateFolder,
            onImportPdf: onImportPdf,
          ),
        ),
        const SliverToBoxAdapter(child: LibraryBreadcrumbBar()),
        if (keepFoldersOnTop) ...[
          ...folderSlivers,
          ...notebookSlivers,
        ] else ...[
          ...notebookSlivers,
          ...folderSlivers,
        ],
        SliverToBoxAdapter(
          child: SizedBox(
            key: const Key('library_bottom_spacer'),
            height: 96 + MediaQuery.paddingOf(context).bottom,
          ),
        ),
      ],
    );
  }
}

/// Shared filter pills, sort menu (including Keep Folders on Top), and primary
/// quick-action bar used by both [LibraryGridView] and [LibraryListView].
class LibraryFilterAndSortBar extends ConsumerWidget {
  const LibraryFilterAndSortBar({
    super.key,
    this.isBusy = false,
    required this.onCreateFolder,
    this.onImportPdf,
  });

  final bool isBusy;
  final VoidCallback onCreateFolder;
  final VoidCallback? onImportPdf;

  static const String _toggleFoldersOnTopToken = '__toggle_folders_on_top__';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final activeFilter = ref.watch(libraryFilterProvider);
    final activeSort = ref.watch(librarySortProvider);
    final keepFoldersOnTop = ref.watch(keepFoldersOnTopProvider);
    final favoritesCount = ref.watch(favoritesCountProvider).asData?.value ?? 0;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final secondaryText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF475569);
    final surfaceBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);
    final showingFavorites = activeFilter == LibraryFilter.favorites;

    return Padding(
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
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LibraryFilterPill(
                    label: l10n.libraryFilterAll,
                    icon: Icons.grid_view_rounded,
                    selected: !showingFavorites,
                    onTap: () => ref
                        .read(libraryFilterProvider.notifier)
                        .setFilter(LibraryFilter.all),
                  ),
                  const SizedBox(width: 4),
                  LibraryFilterPill(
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
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PopupMenuButton<Object>(
                key: const Key('library_sort_menu_button'),
                tooltip: l10n.librarySortTooltip,
                initialValue: activeSort,
                onSelected: (value) {
                  if (value is LibrarySortOption) {
                    ref.read(librarySortProvider.notifier).setSort(value);
                  } else if (value == _toggleFoldersOnTopToken) {
                    unawaited(
                      ref
                          .read(libraryPreferencesProvider.notifier)
                          .toggleKeepFoldersOnTop(),
                    );
                  }
                },
                itemBuilder: (_) => [
                  for (final option in LibrarySortOption.values)
                    PopupMenuItem<Object>(
                      key: Key('library_sort_option_${option.name}'),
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
                  const PopupMenuDivider(),
                  CheckedPopupMenuItem<Object>(
                    value: _toggleFoldersOnTopToken,
                    checked: keepFoldersOnTop,
                    child: Text(l10n.libraryKeepFoldersOnTop),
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
                      Flexible(
                        child: Text(
                          l10n.librarySortPrefix(
                            localizedSortOptionLabel(l10n, activeSort),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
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
                  icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                  label: Text(
                    l10n.libraryNewFolder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shared empty state when no notebooks exist in the current view/filter.
class LibraryEmptyNotebooksState extends ConsumerWidget {
  const LibraryEmptyNotebooksState({
    super.key,
    required this.showingFavorites,
    required this.isSearching,
    required this.searchQuery,
    required this.isBusy,
    required this.onCreateNotebook,
    required this.onImportPdf,
  });

  final bool showingFavorites;
  final bool isSearching;
  final String searchQuery;
  final bool isBusy;
  final VoidCallback onCreateNotebook;
  final VoidCallback onImportPdf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final mutedText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final surfaceBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);

    return Center(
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
                color: showingFavorites ? const Color(0xFFFACC15) : mutedText,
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
    final borderColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);
    final titleColor = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final iconColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);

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
