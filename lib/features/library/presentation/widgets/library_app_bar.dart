import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/library_providers.dart';

/// Top AppBar for [LibraryScreen] with brand mark, live search field,
/// layout/folder ordering toggles, settings/backup icons, and recoverable
/// Trash switcher pill.
class LibraryAppBar extends StatelessWidget implements PreferredSizeWidget {
  const LibraryAppBar({
    super.key,
    required this.searchController,
    required this.showingTrash,
    required this.isBusy,
    required this.trashCount,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onShowSettings,
    required this.onShowBackups,
    required this.onToggleTrash,
    this.viewMode = LibraryViewMode.grid,
    this.keepFoldersOnTop = true,
    this.onToggleViewMode,
    this.onToggleKeepFoldersOnTop,
    this.selectionMode = false,
    this.onToggleSelectionMode,
  });

  final TextEditingController searchController;
  final bool showingTrash;
  final bool isBusy;
  final int trashCount;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final VoidCallback onShowSettings;
  final VoidCallback onShowBackups;
  final VoidCallback onToggleTrash;
  final LibraryViewMode viewMode;
  final bool keepFoldersOnTop;
  final VoidCallback? onToggleViewMode;
  final VoidCallback? onToggleKeepFoldersOnTop;
  final bool selectionMode;
  final VoidCallback? onToggleSelectionMode;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 1);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appBarBg = isDark ? const Color(0xFF161C27) : Colors.white;
    final dividerColor =
        isDark ? const Color(0xFF263042) : const Color(0xFFE2E8F0);
    final primaryText =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final searchFill =
        isDark ? const Color(0xFF1E2635) : const Color(0xFFF1F5F9);
    final pillBg = isDark ? const Color(0xFF1E2635) : const Color(0xFFF1F5F9);
    final pillFg = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);

    return AppBar(
      backgroundColor: appBarBg,
      surfaceTintColor: appBarBg,
      elevation: 0,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: dividerColor),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF2563EB)
                  : const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.draw_rounded,
              size: 18,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'InkNotes',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 18,
              color: primaryText,
            ),
          ),
          if (isBusy) ...[
            const SizedBox(width: 12),
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
        ],
      ),
      actions: [
        if (!showingTrash) ...[
          SizedBox(
            width: MediaQuery.sizeOf(context).width >= 760 ? 240 : 150,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Semantics(
                textField: true,
                label: l10n.librarySearchHint,
                child: TextField(
                  controller: searchController,
                  onChanged: onSearchChanged,
                  style: TextStyle(fontSize: 13, color: primaryText),
                  decoration: InputDecoration(
                    hintText: l10n.librarySearchHint,
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: searchController.text.isNotEmpty
                        ? IconButton(
                            tooltip: l10n.libraryClearSelection,
                            onPressed: onClearSearch,
                            icon: Semantics(
                              label: l10n.libraryClearSelection,
                              child: const Icon(Icons.close_rounded, size: 16),
                            ),
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    filled: true,
                    fillColor: searchFill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: l10n.libraryKeepFoldersOnTop,
            child: IconButton(
              key: const Key('library_keep_folders_on_top_toggle'),
              onPressed: onToggleKeepFoldersOnTop,
              visualDensity: VisualDensity.compact,
              isSelected: keepFoldersOnTop,
              icon: Semantics(
                label: l10n.libraryKeepFoldersOnTop,
                child: Icon(
                  keepFoldersOnTop
                      ? Icons.folder_rounded
                      : Icons.folder_outlined,
                  size: 20,
                  color: keepFoldersOnTop
                      ? (isDark
                          ? const Color(0xFF60A5FA)
                          : const Color(0xFF2563EB))
                      : pillFg,
                ),
              ),
            ),
          ),
          Tooltip(
            message: viewMode == LibraryViewMode.grid
                ? l10n.libraryViewListTooltip
                : l10n.libraryViewGridTooltip,
            child: IconButton(
              key: const Key('library_view_mode_toggle'),
              onPressed: onToggleViewMode,
              visualDensity: VisualDensity.compact,
              isSelected: viewMode == LibraryViewMode.list,
              icon: Semantics(
                label: viewMode == LibraryViewMode.grid
                    ? l10n.libraryViewListTooltip
                    : l10n.libraryViewGridTooltip,
                child: Icon(
                  viewMode == LibraryViewMode.grid
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                  size: 20,
                  color: pillFg,
                ),
              ),
            ),
          ),
          if (onToggleSelectionMode != null)
            Tooltip(
              message: l10n.librarySelectModeTooltip,
              child: IconButton(
                key: const Key('library_select_mode_button'),
                onPressed: onToggleSelectionMode,
                visualDensity: VisualDensity.compact,
                isSelected: selectionMode,
                icon: Semantics(
                  label: l10n.librarySelectModeTooltip,
                  child: Icon(
                    Icons.checklist_rounded,
                    size: 20,
                    color: selectionMode
                        ? (isDark
                            ? const Color(0xFF60A5FA)
                            : const Color(0xFF2563EB))
                        : pillFg,
                  ),
                ),
              ),
            ),
        ],
        const SizedBox(width: 4),
        Tooltip(
          message: l10n.librarySettingsTooltip,
          child: IconButton(
            onPressed: onShowSettings,
            icon: Semantics(
              label: l10n.librarySettingsTooltip,
              child: const Icon(Icons.settings_outlined),
            ),
          ),
        ),
        Tooltip(
          message: l10n.libraryBackupsTooltip,
          child: IconButton(
            onPressed: onShowBackups,
            icon: Semantics(
              label: l10n.libraryBackupsTooltip,
              child: const Icon(Icons.backup_outlined),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: TextButton.icon(
            onPressed: onToggleTrash,
            style: TextButton.styleFrom(
              backgroundColor: showingTrash
                  ? (isDark
                      ? const Color(0xFF451A1A)
                      : const Color(0xFFFEE2E2))
                  : pillBg,
              foregroundColor: showingTrash
                  ? (isDark
                      ? const Color(0xFFFCA5A5)
                      : const Color(0xFFB91C1C))
                  : pillFg,
            ),
            icon: Icon(
              showingTrash
                  ? Icons.arrow_back_rounded
                  : Icons.delete_outline_rounded,
              size: 18,
            ),
            label: Semantics(
              selected: showingTrash,
              child: Text(
                showingTrash
                    ? l10n.libraryLabel
                    : (trashCount > 0
                        ? l10n.libraryTrashCount(trashCount)
                        : l10n.libraryTrash),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
