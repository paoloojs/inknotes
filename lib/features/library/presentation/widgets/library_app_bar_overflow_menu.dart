// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/library_providers.dart';

enum _CompactLibraryAction {
  toggleKeepFoldersOnTop,
  toggleViewMode,
  toggleSelectionMode,
  showBackups,
  toggleTrash,
}

/// Overflow menu (`⋮`) rendered in [LibraryAppBar] on narrow viewports so
/// secondary library controls stay accessible without overflowing the AppBar.
class LibraryAppBarOverflowMenu extends StatelessWidget {
  const LibraryAppBarOverflowMenu({
    super.key,
    required this.showingTrash,
    required this.trashCount,
    required this.viewMode,
    required this.keepFoldersOnTop,
    required this.selectionMode,
    required this.isDark,
    required this.iconColor,
    required this.onShowBackups,
    required this.onToggleTrash,
    this.onToggleViewMode,
    this.onToggleKeepFoldersOnTop,
    this.onToggleSelectionMode,
  });

  final bool showingTrash;
  final int trashCount;
  final LibraryViewMode viewMode;
  final bool keepFoldersOnTop;
  final bool selectionMode;
  final bool isDark;
  final Color iconColor;
  final VoidCallback onShowBackups;
  final VoidCallback onToggleTrash;
  final VoidCallback? onToggleViewMode;
  final VoidCallback? onToggleKeepFoldersOnTop;
  final VoidCallback? onToggleSelectionMode;

  void _handleAction(_CompactLibraryAction action) {
    switch (action) {
      case _CompactLibraryAction.toggleKeepFoldersOnTop:
        onToggleKeepFoldersOnTop?.call();
      case _CompactLibraryAction.toggleViewMode:
        onToggleViewMode?.call();
      case _CompactLibraryAction.toggleSelectionMode:
        onToggleSelectionMode?.call();
      case _CompactLibraryAction.showBackups:
        onShowBackups();
      case _CompactLibraryAction.toggleTrash:
        onToggleTrash();
    }
  }

  Widget _buildMenuRow({
    required IconData icon,
    required String label,
    Color? color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: color == null ? null : TextStyle(color: color),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeColor = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final trashColor = isDark
        ? const Color(0xFFFCA5A5)
        : const Color(0xFFB91C1C);
    final viewTooltip = viewMode == LibraryViewMode.grid
        ? l10n.libraryViewListTooltip
        : l10n.libraryViewGridTooltip;
    final trashLabel = showingTrash
        ? l10n.libraryLabel
        : (trashCount > 0
              ? l10n.libraryTrashCount(trashCount)
              : l10n.libraryTrash);

    return PopupMenuButton<_CompactLibraryAction>(
      key: const Key('library_app_bar_overflow_menu'),
      onSelected: _handleAction,
      padding: EdgeInsets.zero,
      icon: Icon(Icons.more_vert_rounded, size: 20, color: iconColor),
      itemBuilder: (context) => <PopupMenuEntry<_CompactLibraryAction>>[
        if (!showingTrash) ...[
          PopupMenuItem<_CompactLibraryAction>(
            key: const Key('library_keep_folders_on_top_toggle'),
            value: _CompactLibraryAction.toggleKeepFoldersOnTop,
            enabled: onToggleKeepFoldersOnTop != null,
            child: _buildMenuRow(
              icon: keepFoldersOnTop
                  ? Icons.folder_rounded
                  : Icons.folder_outlined,
              label: l10n.libraryKeepFoldersOnTop,
              color: keepFoldersOnTop ? activeColor : null,
            ),
          ),
          PopupMenuItem<_CompactLibraryAction>(
            key: const Key('library_view_mode_toggle'),
            value: _CompactLibraryAction.toggleViewMode,
            enabled: onToggleViewMode != null,
            child: _buildMenuRow(
              icon: viewMode == LibraryViewMode.grid
                  ? Icons.view_list_rounded
                  : Icons.grid_view_rounded,
              label: viewTooltip,
            ),
          ),
          if (onToggleSelectionMode != null)
            PopupMenuItem<_CompactLibraryAction>(
              key: const Key('library_select_mode_button'),
              value: _CompactLibraryAction.toggleSelectionMode,
              child: _buildMenuRow(
                icon: Icons.checklist_rounded,
                label: l10n.librarySelectModeTooltip,
                color: selectionMode ? activeColor : null,
              ),
            ),
          const PopupMenuDivider(),
        ],
        PopupMenuItem<_CompactLibraryAction>(
          value: _CompactLibraryAction.showBackups,
          child: _buildMenuRow(
            icon: Icons.backup_outlined,
            label: l10n.libraryBackupsTooltip,
          ),
        ),
        PopupMenuItem<_CompactLibraryAction>(
          value: _CompactLibraryAction.toggleTrash,
          child: _buildMenuRow(
            icon: showingTrash
                ? Icons.arrow_back_rounded
                : Icons.delete_outline_rounded,
            label: trashLabel,
            color: showingTrash ? trashColor : null,
          ),
        ),
      ],
    );
  }
}
