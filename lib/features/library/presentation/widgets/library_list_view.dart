// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../core/logging/local_log_service.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../domain/folder.dart';
import '../../domain/notebook.dart';
import '../../state/library_providers.dart';
import 'library_grid_view.dart';
import 'notebook_card.dart';

/// Compact desktop/tablet list view for [LibraryScreen], mirroring
/// [LibraryGridView]'s filter pills, sort menu, breadcrumbs, folder ordering,
/// and pinned notebook section.
class LibraryListView extends ConsumerWidget {
  const LibraryListView({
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return LibrarySliverShell(
      scrollViewKey: const Key('library_list_view'),
      isBusy: isBusy,
      onCreateFolder: onCreateFolder,
      onCreateNotebook: onCreateNotebook,
      onImportPdf: onImportPdf,
      foldersSliverBuilder: (_, ref, folders) => [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
            child: LibrarySectionHeader(title: l10n.libraryFoldersSection),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          sliver: SliverList.separated(
            itemCount: folders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (_, index) {
              final folder = folders[index];
              return _FolderListRow(
                folder: folder,
                onOpen: () => ref
                    .read(currentFolderIdProvider.notifier)
                    .openFolder(folder.id),
                onRename: () => onRenameFolder(folder),
                onDelete: () => onDeleteFolder(folder),
              );
            },
          ),
        ),
      ],
      notebooksSliverBuilder: (_, ref, items, {required hasMoreBelow}) =>
          SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, hasMoreBelow ? 14 : 12),
            sliver: SliverList.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, index) {
                final nb = items[index];
                return _NotebookListRow(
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
                              context: 'LibraryListView.toggleFavorite',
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
                                  context:
                                      'LibraryListView.toggleNotebookPinned',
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
              },
            ),
          ),
    );
  }
}

class _FolderListRow extends StatelessWidget {
  const _FolderListRow({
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
    final folderColor = Color(folder.colorArgb);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    return Material(
      color: isDark ? const Color(0xFF181F2B) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? const Color(0xFF263042) : const Color(0xFFE2E8F0),
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.folder_rounded, color: folderColor, size: 22),
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: folderColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  folder.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? const Color(0xFFF1F5F9)
                        : const Color(0xFF0F172A),
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n.commonRename,
                onPressed: onRename,
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.edit_outlined, size: 18, color: muted),
              ),
              IconButton(
                tooltip: l10n.commonMoveToTrash,
                onPressed: onDelete,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: Color(0xFFDC2626),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotebookListRow extends StatelessWidget {
  const _NotebookListRow({
    required this.notebook,
    required this.templateLabel,
    required this.updatedLabel,
    required this.onOpen,
    required this.onToggleFavorite,
    required this.onTogglePinned,
    required this.onMove,
    required this.onRename,
    required this.onExportPdf,
    required this.onMoveToTrash,
    this.selectionMode = false,
    this.isSelected = false,
    this.onToggleSelect,
    this.onLongPress,
  });

  final Notebook notebook;
  final String templateLabel;
  final String updatedLabel;
  final VoidCallback onOpen;
  final VoidCallback onToggleFavorite;
  final VoidCallback onTogglePinned;
  final VoidCallback onMove;
  final VoidCallback onRename;
  final VoidCallback onExportPdf;
  final VoidCallback onMoveToTrash;
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onLongPress;

  void _handleAction(NotebookCardAction? action) {
    switch (action) {
      case NotebookCardAction.togglePinned:
        onTogglePinned();
      case NotebookCardAction.move:
        onMove();
      case NotebookCardAction.exportPdf:
        onExportPdf();
      case NotebookCardAction.rename:
        onRename();
      case NotebookCardAction.trash:
        onMoveToTrash();
      case null:
        return;
    }
  }

  Widget _badge(String label, Color bg, Color fg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: fg),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cover = Color(notebook.coverColorArgb);
    final coverFg = adaptiveForegroundOnColor(cover);
    final isLightCover = coverFg != Colors.white;
    final coverIcon = notebook.hasPdf
        ? Icons.picture_as_pdf_rounded
        : notebook.isWhiteboard
        ? Icons.all_inclusive_rounded
        : Icons.menu_book_rounded;
    final subtitleColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final pinColor = isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);

    final showSelectedHighlight = selectionMode && isSelected;
    final selectedBorderColor = isDark
        ? const Color(0xFF3B82F6)
        : const Color(0xFF2563EB);

    return GestureDetector(
      onSecondaryTapDown: selectionMode
          ? null
          : (details) async => _handleAction(
              await showNotebookContextMenu(
                context,
                details,
                isPinned: notebook.isPinned,
                includePinAction: true,
              ),
            ),
      child: Material(
        color: isDark ? const Color(0xFF181F2B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: selectionMode ? (onToggleSelect ?? onOpen) : onOpen,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: showSelectedHighlight
                    ? selectedBorderColor
                    : (isDark
                          ? const Color(0xFF283347)
                          : const Color(0xFFE2E8F0)),
                width: showSelectedHighlight ? 2.0 : 1.0,
              ),
            ),
            child: Row(
              children: [
                if (selectionMode) ...[
                  Checkbox(
                    key: Key('notebook_select_checkbox_${notebook.id}'),
                    value: isSelected,
                    onChanged: (_) => onToggleSelect?.call(),
                    visualDensity: VisualDensity.compact,
                    activeColor: const Color(0xFF2563EB),
                  ),
                  const SizedBox(width: 4),
                ],
                Container(
                  key: Key('notebook_cover_${notebook.id}'),
                  width: 36,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cover,
                    borderRadius: BorderRadius.circular(8),
                    border: isLightCover
                        ? Border.all(
                            color: const Color(0xFF0F172A)
                                .withValues(alpha: 0.14),
                          )
                        : null,
                  ),
                  child: Icon(coverIcon, size: 18, color: coverFg),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (notebook.isPinned) ...[
                            Tooltip(
                              message: l10n.notebookCardPinnedTooltip,
                              child: Icon(
                                Icons.push_pin_rounded,
                                key: Key(
                                  'notebook_pinned_badge_${notebook.id}',
                                ),
                                size: 14,
                                color: pinColor,
                              ),
                            ),
                            const SizedBox(width: 5),
                          ],
                          Flexible(
                            child: Text(
                              notebook.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFFF1F5F9)
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _badge(
                            '$templateLabel · ${localizedPageBackgroundLabel(l10n, notebook.defaultBackground)}',
                            isDark
                                ? const Color(0xFF222B3B)
                                : const Color(0xFFF1F5F9),
                            subtitleColor,
                          ),
                          if (!notebook.isWhiteboard && !notebook.hasPdf)
                            Container(
                              key: Key('notebook_type_badge_${notebook.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF334155)
                                          .withValues(alpha: 0.55)
                                    : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.menu_book_rounded,
                                    size: 11,
                                    color: isDark
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0xFF334155),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.notebookTypeBadgeNotebook,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: isDark
                                          ? const Color(0xFFCBD5E1)
                                          : const Color(0xFF334155),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (notebook.isWhiteboard)
                            Container(
                              key: Key('whiteboard_badge_${notebook.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF1E3A8A)
                                          .withValues(alpha: 0.45)
                                    : const Color(0xFFDBEAFE),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.all_inclusive_rounded,
                                    size: 11,
                                    color: isDark
                                        ? const Color(0xFF93C5FD)
                                        : const Color(0xFF1D4ED8),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.whiteboardBadge,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: isDark
                                          ? const Color(0xFF93C5FD)
                                          : const Color(0xFF1D4ED8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (notebook.hasPdf)
                            Container(
                              key: Key('pdf_badge_${notebook.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF7F1D1D)
                                          .withValues(alpha: 0.45)
                                    : const Color(0xFFFEE2E2),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.picture_as_pdf_rounded,
                                    size: 11,
                                    color: isDark
                                        ? const Color(0xFFFCA5A5)
                                        : const Color(0xFFB91C1C),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.commonPdf,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: isDark
                                          ? const Color(0xFFFCA5A5)
                                          : const Color(0xFFB91C1C),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (notebook.isImportedCopy)
                            Container(
                              key: Key('imported_copy_badge_${notebook.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF134E4A)
                                          .withValues(alpha: 0.5)
                                    : const Color(0xFFCCFBF1),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                l10n.notebookImportedBadge,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: isDark
                                      ? const Color(0xFF5EEAD4)
                                      : const Color(0xFF0F766E),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  updatedLabel,
                  style: TextStyle(fontSize: 11.5, color: subtitleColor),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: notebook.isPinned
                      ? l10n.notebookCardUnpin
                      : l10n.notebookCardPin,
                  onPressed: onTogglePinned,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    notebook.isPinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    size: 18,
                    color: notebook.isPinned ? pinColor : subtitleColor,
                  ),
                ),
                IconButton(
                  tooltip: notebook.isFavorite
                      ? l10n.notebookCardRemoveFavorite
                      : l10n.notebookCardAddFavorite,
                  onPressed: onToggleFavorite,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    notebook.isFavorite
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    size: 19,
                    color: notebook.isFavorite
                        ? const Color(0xFFFACC15)
                        : subtitleColor,
                  ),
                ),
                PopupMenuButton<NotebookCardAction>(
                  tooltip: l10n.notebookCardOptionsTooltip,
                  iconSize: 18,
                  iconColor: subtitleColor,
                  onSelected: _handleAction,
                  itemBuilder: (_) => buildNotebookMenuItems(
                    l10n,
                    isPinned: notebook.isPinned,
                    includePinAction: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
