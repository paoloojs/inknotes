import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/notebook.dart';

enum _NotebookCardAction {
  move,
  exportPdf,
  rename,
  trash,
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
    required this.onMove,
    required this.onRename,
    required this.onExportPdf,
    required this.onMoveToTrash,
  });

  final Notebook notebook;
  final String templateLabel;
  final String updatedLabel;
  final VoidCallback onOpen;
  final VoidCallback onToggleFavorite;
  final VoidCallback onMove;
  final VoidCallback onRename;
  final VoidCallback onExportPdf;
  final VoidCallback onMoveToTrash;

  static List<PopupMenuEntry<_NotebookCardAction>> _buildMenuItems(
    AppLocalizations l10n,
  ) =>
      [
        PopupMenuItem(
          value: _NotebookCardAction.move,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.drive_file_move_outlined, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l10n.notebookCardMoveTo,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: _NotebookCardAction.exportPdf,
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
          value: _NotebookCardAction.rename,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.edit_outlined, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l10n.commonRename,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _NotebookCardAction.trash,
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

  void _handleAction(_NotebookCardAction? action) {
    switch (action) {
      case _NotebookCardAction.move:
        onMove();
      case _NotebookCardAction.exportPdf:
        onExportPdf();
      case _NotebookCardAction.rename:
        onRename();
      case _NotebookCardAction.trash:
        onMoveToTrash();
      case null:
        return;
    }
  }

  Future<void> _showContextMenu(
    BuildContext context,
    TapDownDetails details,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final pos = details.globalPosition;
    final selected = await showMenu<_NotebookCardAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy,
        overlay.size.width - pos.dx,
        overlay.size.height - pos.dy,
      ),
      items: _buildMenuItems(l10n),
    );
    _handleAction(selected);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cover = Color(notebook.coverColorArgb);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF283347) : const Color(0xFFE2E8F0);
    final titleColor =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final subtitleColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return GestureDetector(
      onSecondaryTapDown: (details) => _showContextMenu(context, details),
      child: Material(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: borderColor),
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
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          cover,
                          cover.withValues(alpha: 0.82),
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
                              color: Colors.white.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (notebook.notebookType ==
                                  NotebookType.whiteboard)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.9),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    l10n.commonWhiteboardBadge,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF1D4ED8),
                                    ),
                                  ),
                                ),
                              if (notebook.hasPdf) ...[
                                if (notebook.notebookType ==
                                    NotebookType.whiteboard)
                                  const SizedBox(width: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.9),
                                    borderRadius: BorderRadius.circular(6),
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
                              ],
                              const SizedBox(width: 4),
                              Tooltip(
                                message: notebook.isFavorite
                                    ? l10n.notebookCardRemoveFavorite
                                    : l10n.notebookCardAddFavorite,
                                child: GestureDetector(
                                  onTap: onToggleFavorite,
                                  child: Icon(
                                    notebook.isFavorite
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                    size: 20,
                                    color: notebook.isFavorite
                                        ? const Color(0xFFFACC15)
                                        : Colors.white.withValues(alpha: 0.78),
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
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.28),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '$templateLabel · ${localizedPageBackgroundLabel(l10n, notebook.defaultBackground)}',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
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
                      PopupMenuButton<_NotebookCardAction>(
                        tooltip: l10n.notebookCardOptionsTooltip,
                        iconSize: 18,
                        iconColor: subtitleColor,
                        onSelected: _handleAction,
                        itemBuilder: (_) => _buildMenuItems(l10n),
                      ),
                    ],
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
