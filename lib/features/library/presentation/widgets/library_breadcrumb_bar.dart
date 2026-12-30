// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/library_providers.dart';

/// Shared breadcrumb navigation bar for [LibraryGridView] and [LibraryListView].
class LibraryBreadcrumbBar extends ConsumerWidget {
  const LibraryBreadcrumbBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final breadcrumbAsync = ref.watch(folderBreadcrumbProvider);
    final currentFolderId = ref.watch(currentFolderIdProvider);
    final searchQuery = ref.watch(librarySearchQueryProvider);
    final activeFilter = ref.watch(libraryFilterProvider);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final secondaryText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF475569);
    final mutedText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final showingFavorites = activeFilter == LibraryFilter.favorites;
    final isSearching = searchQuery.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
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
                onTap: () =>
                    ref.read(currentFolderIdProvider.notifier).openFolder(null),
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
    );
  }
}

/// Shared subtle section header (Folders, Pinned, Notebooks).
class LibrarySectionHeader extends StatelessWidget {
  const LibrarySectionHeader({super.key, required this.title, this.icon});

  final String title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: 14,
            color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
          ),
          const SizedBox(width: 5),
        ],
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: mutedText,
            letterSpacing: 0.4,
          ),
        ),
      ],
    );
  }
}

/// Filter tab pill used inside `LibraryFilterAndSortBar`.
class LibraryFilterPill extends StatelessWidget {
  const LibraryFilterPill({
    super.key,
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
    final selectedBg = isDark
        ? const Color(0xFF2563EB)
        : const Color(0xFF1E293B);
    final unselectedFg = isDark
        ? const Color(0xFFCBD5E1)
        : const Color(0xFF475569);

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
