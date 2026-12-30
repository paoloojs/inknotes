// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/library_providers.dart';
import 'library_app_bar_overflow_menu.dart';

/// Top AppBar for [LibraryScreen] with brand mark, live search field,
/// layout/folder ordering toggles, settings/backup icons, and recoverable
/// Trash switcher pill.
///
/// Below [compactWidthBreakpoint], collapses secondary actions into
/// [LibraryAppBarOverflowMenu] and switches live search to an expandable search
/// bar while keeping the primary Settings button directly tappable.
class LibraryAppBar extends StatefulWidget implements PreferredSizeWidget {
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

  /// Viewport width threshold below which [LibraryAppBar] switches to its
  /// compact mobile/split-screen layout.
  static const double compactWidthBreakpoint = 720.0;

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
  State<LibraryAppBar> createState() => _LibraryAppBarState();
}

class _LibraryAppBarState extends State<LibraryAppBar> {
  bool _isCompactSearchOpen = false;

  @override
  void didUpdateWidget(covariant LibraryAppBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showingTrash && _isCompactSearchOpen) {
      _isCompactSearchOpen = false;
    }
  }

  void _closeCompactSearch() {
    if (widget.searchController.text.isNotEmpty) {
      widget.onClearSearch();
    }
    setState(() => _isCompactSearchOpen = false);
  }

  Widget _buildIconAction({
    Key? key,
    required String tooltip,
    required VoidCallback? onPressed,
    required IconData icon,
    Color? color,
    double? iconSize,
    bool compact = false,
    bool? isSelected,
  }) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        key: key,
        onPressed: onPressed,
        visualDensity: compact ? VisualDensity.compact : null,
        isSelected: isSelected,
        icon: Semantics(
          label: tooltip,
          child: Icon(icon, size: iconSize, color: color),
        ),
      ),
    );
  }

  Widget _buildSearchField({
    required AppLocalizations l10n,
    required Color primaryText,
    required Color searchFill,
    bool autofocus = false,
  }) {
    return Semantics(
      textField: true,
      label: l10n.librarySearchHint,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.searchController,
        builder: (context, value, _) => TextField(
          controller: widget.searchController,
          autofocus: autofocus,
          onChanged: widget.onSearchChanged,
          style: TextStyle(fontSize: 13, color: primaryText),
          decoration: InputDecoration(
            hintText: l10n.librarySearchHint,
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            suffixIcon: value.text.isNotEmpty
                ? IconButton(
                    key: const Key('library_clear_search_button'),
                    tooltip: l10n.libraryClearSearch,
                    onPressed: widget.onClearSearch,
                    icon: Semantics(
                      label: l10n.libraryClearSearch,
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
    );
  }

  Widget _buildBrandTitle({
    required bool isDark,
    required Color primaryText,
    required bool isCompact,
  }) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF2563EB) : const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(Icons.draw_rounded, size: 18, color: Colors.white),
        ),
        SizedBox(width: isCompact ? 8 : 10),
        Flexible(
          child: Text(
            'InkNotes',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 18,
              color: primaryText,
            ),
          ),
        ),
        if (widget.isBusy) ...[
          SizedBox(width: isCompact ? 8 : 12),
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildCompactActions({
    required AppLocalizations l10n,
    required bool isDark,
    required Color pillFg,
  }) {
    final activeColor = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final trashColor = isDark
        ? const Color(0xFFFCA5A5)
        : const Color(0xFFB91C1C);
    return [
      if (!widget.showingTrash)
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: widget.searchController,
          builder: (context, value, _) {
            final hasSearchQuery = value.text.isNotEmpty;
            return _buildIconAction(
              key: const Key('library_compact_search_button'),
              tooltip: l10n.librarySearchHint,
              onPressed: () => setState(() => _isCompactSearchOpen = true),
              icon: Icons.search_rounded,
              iconSize: 20,
              color: hasSearchQuery ? activeColor : pillFg,
              compact: true,
              isSelected: hasSearchQuery,
            );
          },
        )
      else
        _buildIconAction(
          key: const Key('library_compact_exit_trash_button'),
          tooltip: l10n.libraryLabel,
          onPressed: widget.onToggleTrash,
          icon: Icons.arrow_back_rounded,
          iconSize: 20,
          color: trashColor,
          compact: true,
        ),
      _buildIconAction(
        tooltip: l10n.librarySettingsTooltip,
        onPressed: widget.onShowSettings,
        icon: Icons.settings_outlined,
        iconSize: 20,
        compact: true,
      ),
      LibraryAppBarOverflowMenu(
        showingTrash: widget.showingTrash,
        trashCount: widget.trashCount,
        viewMode: widget.viewMode,
        keepFoldersOnTop: widget.keepFoldersOnTop,
        selectionMode: widget.selectionMode,
        isDark: isDark,
        iconColor: pillFg,
        onShowBackups: widget.onShowBackups,
        onToggleTrash: widget.onToggleTrash,
        onToggleViewMode: widget.onToggleViewMode,
        onToggleKeepFoldersOnTop: widget.onToggleKeepFoldersOnTop,
        onToggleSelectionMode: widget.onToggleSelectionMode,
      ),
      const SizedBox(width: 4),
    ];
  }

  List<Widget> _buildWideActions({
    required double viewportWidth,
    required AppLocalizations l10n,
    required bool isDark,
    required Color primaryText,
    required Color searchFill,
    required Color pillBg,
    required Color pillFg,
  }) {
    final activeColor = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final viewTooltip = widget.viewMode == LibraryViewMode.grid
        ? l10n.libraryViewListTooltip
        : l10n.libraryViewGridTooltip;

    return [
      if (!widget.showingTrash) ...[
        SizedBox(
          width: viewportWidth >= 860 ? 240 : 150,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: _buildSearchField(
              l10n: l10n,
              primaryText: primaryText,
              searchFill: searchFill,
            ),
          ),
        ),
        const SizedBox(width: 4),
        _buildIconAction(
          key: const Key('library_keep_folders_on_top_toggle'),
          tooltip: l10n.libraryKeepFoldersOnTop,
          onPressed: widget.onToggleKeepFoldersOnTop,
          icon: widget.keepFoldersOnTop
              ? Icons.folder_rounded
              : Icons.folder_outlined,
          iconSize: 20,
          color: widget.keepFoldersOnTop ? activeColor : pillFg,
          compact: true,
          isSelected: widget.keepFoldersOnTop,
        ),
        _buildIconAction(
          key: const Key('library_view_mode_toggle'),
          tooltip: viewTooltip,
          onPressed: widget.onToggleViewMode,
          icon: widget.viewMode == LibraryViewMode.grid
              ? Icons.view_list_rounded
              : Icons.grid_view_rounded,
          iconSize: 20,
          color: pillFg,
          compact: true,
          isSelected: widget.viewMode == LibraryViewMode.list,
        ),
        if (widget.onToggleSelectionMode != null)
          _buildIconAction(
            key: const Key('library_select_mode_button'),
            tooltip: l10n.librarySelectModeTooltip,
            onPressed: widget.onToggleSelectionMode,
            icon: Icons.checklist_rounded,
            iconSize: 20,
            color: widget.selectionMode ? activeColor : pillFg,
            compact: true,
            isSelected: widget.selectionMode,
          ),
      ],
      const SizedBox(width: 4),
      _buildIconAction(
        tooltip: l10n.librarySettingsTooltip,
        onPressed: widget.onShowSettings,
        icon: Icons.settings_outlined,
      ),
      _buildIconAction(
        tooltip: l10n.libraryBackupsTooltip,
        onPressed: widget.onShowBackups,
        icon: Icons.backup_outlined,
      ),
      Padding(
        padding: const EdgeInsets.only(right: 12),
        child: TextButton.icon(
          onPressed: widget.onToggleTrash,
          style: TextButton.styleFrom(
            backgroundColor: widget.showingTrash
                ? (isDark ? const Color(0xFF451A1A) : const Color(0xFFFEE2E2))
                : pillBg,
            foregroundColor: widget.showingTrash
                ? (isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C))
                : pillFg,
          ),
          icon: Icon(
            widget.showingTrash
                ? Icons.arrow_back_rounded
                : Icons.delete_outline_rounded,
            size: 18,
          ),
          label: Semantics(
            selected: widget.showingTrash,
            child: Text(
              widget.showingTrash
                  ? l10n.libraryLabel
                  : (widget.trashCount > 0
                        ? l10n.libraryTrashCount(widget.trashCount)
                        : l10n.libraryTrash),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appBarBg = isDark ? const Color(0xFF161C27) : Colors.white;
    final dividerColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final searchFill = isDark
        ? const Color(0xFF1E2635)
        : const Color(0xFFF1F5F9);
    final pillBg = isDark ? const Color(0xFF1E2635) : const Color(0xFFF1F5F9);
    final pillFg = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);

    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final isCompact = effectiveWidth < LibraryAppBar.compactWidthBreakpoint;
        final showCompactSearch =
            isCompact && !widget.showingTrash && _isCompactSearchOpen;

        return AppBar(
          backgroundColor: appBarBg,
          surfaceTintColor: appBarBg,
          elevation: 0,
          automaticallyImplyLeading: false,
          leading: showCompactSearch
              ? _buildIconAction(
                  key: const Key('library_compact_search_close'),
                  tooltip: l10n.commonClose,
                  onPressed: _closeCompactSearch,
                  icon: Icons.arrow_back_rounded,
                )
              : null,
          titleSpacing: showCompactSearch ? 0 : (isCompact ? 12 : null),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(height: 1, color: dividerColor),
          ),
          title: showCompactSearch
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: _buildSearchField(
                    l10n: l10n,
                    primaryText: primaryText,
                    searchFill: searchFill,
                    autofocus: true,
                  ),
                )
              : _buildBrandTitle(
                  isDark: isDark,
                  primaryText: primaryText,
                  isCompact: isCompact,
                ),
          actions: showCompactSearch
              ? const [SizedBox(width: 12)]
              : (isCompact
                    ? _buildCompactActions(
                        l10n: l10n,
                        isDark: isDark,
                        pillFg: pillFg,
                      )
                    : _buildWideActions(
                        viewportWidth: effectiveWidth,
                        l10n: l10n,
                        isDark: isDark,
                        primaryText: primaryText,
                        searchFill: searchFill,
                        pillBg: pillBg,
                        pillFg: pillFg,
                      )),
        );
      },
    );
  }
}
