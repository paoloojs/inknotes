// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/notebook.dart';

/// Menu actions shared by [NotebookCard] and list-view notebook rows.
enum NotebookCardAction { togglePinned, move, exportPdf, rename, trash }

/// Builds the localized popup/context menu entries for a notebook item.
List<PopupMenuEntry<NotebookCardAction>> buildNotebookMenuItems(
  AppLocalizations l10n, {
  required bool isPinned,
  required bool includePinAction,
}) => [
  if (includePinAction)
    PopupMenuItem(
      value: NotebookCardAction.togglePinned,
      child: Semantics(
        selected: isPinned,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
              size: 16,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isPinned ? l10n.notebookCardUnpin : l10n.notebookCardPin,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    ),
  PopupMenuItem(
    value: NotebookCardAction.move,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.drive_file_move_outlined, size: 16),
        const SizedBox(width: 8),
        Flexible(
          child: Text(l10n.notebookCardMoveTo, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  ),
  PopupMenuItem(
    value: NotebookCardAction.exportPdf,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.picture_as_pdf_outlined, size: 16),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            l10n.notebookCardExportPdf,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  ),
  PopupMenuItem(
    value: NotebookCardAction.rename,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.edit_outlined, size: 16),
        const SizedBox(width: 8),
        Flexible(
          child: Text(l10n.commonRename, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  ),
  const PopupMenuDivider(),
  PopupMenuItem(
    value: NotebookCardAction.trash,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.delete_outline_rounded,
          size: 16,
          color: Color(0xFFDC2626),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            l10n.commonMoveToTrash,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFDC2626)),
          ),
        ),
      ],
    ),
  ),
];

/// Shows the desktop right-click context menu for a notebook item.
Future<NotebookCardAction?> showNotebookContextMenu(
  BuildContext context,
  TapDownDetails details, {
  required bool isPinned,
  required bool includePinAction,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (overlay == null) return null;
  final pos = details.globalPosition;
  return showMenu<NotebookCardAction>(
    context: context,
    position: RelativeRect.fromLTRB(
      pos.dx,
      pos.dy,
      overlay.size.width - pos.dx,
      overlay.size.height - pos.dy,
    ),
    items: buildNotebookMenuItems(
      l10n,
      isPinned: isPinned,
      includePinAction: includePinAction,
    ),
  );
}

/// Interactive notebook cover card with both a 3-dot popup menu and desktop
/// right-click (`onSecondaryTapDown`) context menu.
class NotebookCard extends StatelessWidget {
  const NotebookCard({
    super.key,
    required this.notebook,
    required this.templateLabel,
    required this.updatedLabel,
    required this.onOpen,
    required this.onToggleFavorite,
    this.onTogglePinned,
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
  final VoidCallback? onTogglePinned;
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
        onTogglePinned?.call();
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

  Future<void> _showContextMenu(
    BuildContext context,
    TapDownDetails details,
  ) async {
    final selected = await showNotebookContextMenu(
      context,
      details,
      isPinned: notebook.isPinned,
      includePinAction: onTogglePinned != null,
    );
    _handleAction(selected);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cover = Color(notebook.coverColorArgb);
    final coverFg = adaptiveForegroundOnColor(cover);
    final isLightCover = coverFg != Colors.white;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF283347)
        : const Color(0xFFE2E8F0);
    final titleColor = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final subtitleColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);

    final selectedBorderColor = isDark
        ? const Color(0xFF3B82F6)
        : const Color(0xFF2563EB);
    final showSelectedHighlight = selectionMode && isSelected;
    final backgroundLabel = localizedPageBackgroundLabel(
      l10n,
      notebook.defaultBackground,
    );
    final typeLabel = notebook.isWhiteboard
        ? l10n.whiteboardBadge
        : (notebook.hasPdf ? l10n.commonPdf : l10n.notebookTypeBadgeNotebook);
    final favoriteTooltip = notebook.isFavorite
        ? l10n.notebookCardRemoveFavorite
        : l10n.notebookCardAddFavorite;
    final cardSemanticLabel = [
      notebook.title,
      if (notebook.isImportedCopy) l10n.notebookImportedBadge,
      if (notebook.isPinned) l10n.notebookCardPinnedTooltip,
      typeLabel,
      '$templateLabel · $backgroundLabel',
      updatedLabel,
    ].join(', ');

    return Semantics(
      container: true,
      explicitChildNodes: true,
      button: true,
      selected: selectionMode ? isSelected : null,
      label: cardSemanticLabel,
      child: GestureDetector(
        onSecondaryTapDown: selectionMode
            ? null
            : (details) => _showContextMenu(context, details),
        child: Material(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: selectionMode ? (onToggleSelect ?? onOpen) : onOpen,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: showSelectedHighlight
                      ? selectedBorderColor
                      : borderColor,
                  width: showSelectedHighlight ? 2.0 : 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.04),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Notebook cover preview header
                  Expanded(
                    child: Container(
                      key: Key('notebook_cover_${notebook.id}'),
                      decoration: BoxDecoration(
                        color: cover,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            cover,
                            Color.lerp(
                              cover,
                              Colors.black,
                              isLightCover ? 0.05 : 0.14,
                            )!,
                          ],
                        ),
                      ),
                      padding: const EdgeInsets.all(12),
                      child: Stack(
                        children: [
                          // Left binding spine accent
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            child: Container(
                              width: 4,
                              decoration: BoxDecoration(
                                color: coverFg.withValues(alpha: 0.28),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          if (selectionMode || notebook.isPinned)
                            Align(
                              alignment: Alignment.topLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 10),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (selectionMode) ...[
                                      Container(
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(
                                            alpha: 0.94,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: Semantics(
                                            label: notebook.title,
                                            child: Checkbox(
                                              key: Key(
                                                'notebook_select_checkbox_${notebook.id}',
                                              ),
                                              value: isSelected,
                                              onChanged: (_) =>
                                                  onToggleSelect?.call(),
                                              visualDensity:
                                                  VisualDensity.compact,
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              activeColor: const Color(
                                                0xFF2563EB,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (notebook.isPinned)
                                        const SizedBox(width: 6),
                                    ],
                                    if (notebook.isPinned)
                                      ExcludeSemantics(
                                        child: Tooltip(
                                          message:
                                              l10n.notebookCardPinnedTooltip,
                                          child: Container(
                                            key: Key(
                                              'notebook_pinned_badge_${notebook.id}',
                                            ),
                                            padding: const EdgeInsets.all(4),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(
                                                alpha: 0.92,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: const Icon(
                                              Icons.push_pin_rounded,
                                              size: 13,
                                              color: Color(0xFF1D4ED8),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          Align(
                            alignment: Alignment.topRight,
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                if (!notebook.isWhiteboard && !notebook.hasPdf)
                                  ExcludeSemantics(
                                    child: Container(
                                      key: Key(
                                        'notebook_type_badge_${notebook.id}',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isLightCover
                                            ? const Color(0xFF0F172A)
                                                  .withValues(alpha: 0.10)
                                            : Colors.white.withValues(
                                                alpha: 0.9,
                                              ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.menu_book_rounded,
                                            size: 11,
                                            color: isLightCover
                                                ? const Color(0xFF0F172A)
                                                : const Color(0xFF334155),
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            l10n.notebookTypeBadgeNotebook,
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              color: isLightCover
                                                  ? const Color(0xFF0F172A)
                                                  : const Color(0xFF334155),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                if (notebook.isWhiteboard)
                                  ExcludeSemantics(
                                    child: Container(
                                      key: Key(
                                        'whiteboard_badge_${notebook.id}',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.92,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: isLightCover
                                            ? Border.all(
                                                color: const Color(0xFF1D4ED8)
                                                    .withValues(alpha: 0.22),
                                              )
                                            : null,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.all_inclusive_rounded,
                                            size: 11,
                                            color: Color(0xFF1D4ED8),
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            l10n.whiteboardBadge,
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF1D4ED8),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                if (notebook.hasPdf)
                                  ExcludeSemantics(
                                    child: Container(
                                      key: Key('pdf_badge_${notebook.id}'),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.92,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: isLightCover
                                            ? Border.all(
                                                color: const Color(0xFFB91C1C)
                                                    .withValues(alpha: 0.22),
                                              )
                                            : null,
                                      ),
                                      child: Text(
                                        l10n.commonPdf,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFFB91C1C),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (notebook.isImportedCopy)
                                  ExcludeSemantics(
                                    child: Container(
                                      key: Key(
                                        'imported_copy_badge_${notebook.id}',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.92,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                        border: isLightCover
                                            ? Border.all(
                                                color: const Color(0xFF0F766E)
                                                    .withValues(alpha: 0.24),
                                              )
                                            : null,
                                      ),
                                      child: Text(
                                        l10n.notebookImportedBadge,
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F766E),
                                        ),
                                      ),
                                    ),
                                  ),
                                Semantics(
                                  container: true,
                                  button: true,
                                  selected: notebook.isFavorite,
                                  label: favoriteTooltip,
                                  child: Tooltip(
                                    message: favoriteTooltip,
                                    child: GestureDetector(
                                      onTap: onToggleFavorite,
                                      child: Container(
                                        padding:
                                            notebook.isFavorite && isLightCover
                                            ? const EdgeInsets.all(2)
                                            : EdgeInsets.zero,
                                        decoration:
                                            notebook.isFavorite && isLightCover
                                            ? BoxDecoration(
                                                color: const Color(0xFF0F172A)
                                                    .withValues(alpha: 0.65),
                                                shape: BoxShape.circle,
                                              )
                                            : null,
                                        child: Icon(
                                          notebook.isFavorite
                                              ? Icons.star_rounded
                                              : Icons.star_border_rounded,
                                          size: 20,
                                          color: notebook.isFavorite
                                              ? const Color(0xFFFACC15)
                                              : coverFg,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Align(
                            alignment: Alignment.bottomLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: ExcludeSemantics(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isLightCover
                                        ? const Color(0xFF0F172A)
                                              .withValues(alpha: 0.12)
                                        : Colors.black.withValues(alpha: 0.28),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '$templateLabel · $backgroundLabel',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: coverFg,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Footer metadata & actions
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: ExcludeSemantics(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  notebook.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: titleColor,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  updatedLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: subtitleColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        MergeSemantics(
                          child: Semantics(
                            label: l10n.notebookCardOptionsTooltip,
                            child: PopupMenuButton<NotebookCardAction>(
                              tooltip: l10n.notebookCardOptionsTooltip,
                              iconSize: 18,
                              iconColor: subtitleColor,
                              onSelected: _handleAction,
                              itemBuilder: (_) => buildNotebookMenuItems(
                                l10n,
                                isPinned: notebook.isPinned,
                                includePinAction: onTogglePinned != null,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
