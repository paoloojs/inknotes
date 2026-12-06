import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import 'page_thumbnails_drawer.dart';
import 'toolbar_action_buttons.dart';

/// Advanced `...` popup menu button for managing the active notebook page
/// (insert before/after, duplicate, rotate 90°, bookmark, edit template,
/// export single PDF, toggle scroll direction, delete).
class ActivePageMenuButton extends StatelessWidget {
  const ActivePageMenuButton({
    super.key,
    required this.notebook,
    required this.activePage,
    required this.state,
    required this.notifier,
    required this.fgPrimary,
    required this.onEditCurrentPageTemplate,
    required this.onExportCurrentPagePdf,
    this.onEditCurrentPageOutlineTitle,
    this.onGoToPage,
  });

  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final EditorToolState state;
  final EditorToolNotifier notifier;
  final Color fgPrimary;
  final VoidCallback onEditCurrentPageTemplate;
  final VoidCallback onExportCurrentPagePdf;
  final VoidCallback? onEditCurrentPageOutlineTitle;
  final VoidCallback? onGoToPage;

  void _handleAction(PageMenuAction action) {
    final idx = notebook.currentPageIndex;
    switch (action) {
      case PageMenuAction.addBefore:
        notebook.addPageBefore(idx);
      case PageMenuAction.addAfter:
        notebook.addPageAfter(idx);
      case PageMenuAction.duplicate:
        unawaited(notebook.duplicatePageAsync(idx));
      case PageMenuAction.rotate90:
        notebook.rotatePage90(idx);
      case PageMenuAction.toggleBookmark:
        notebook.toggleBookmark(idx);
      case PageMenuAction.editOutlineTitle:
        onEditCurrentPageOutlineTitle?.call();
      case PageMenuAction.goToPage:
        onGoToPage?.call();
      case PageMenuAction.editTemplate:
        onEditCurrentPageTemplate();
      case PageMenuAction.exportSinglePdf:
        onExportCurrentPagePdf();
      case PageMenuAction.toggleScrollDirection:
        notifier.setScrollDirection(
          state.scrollDirection == PageScrollDirection.vertical
              ? PageScrollDirection.horizontal
              : PageScrollDirection.vertical,
        );
      case PageMenuAction.delete:
        notebook.deletePage(idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<PageMenuAction>(
      tooltip: l10n.pageMenuTooltip,
      onSelected: _handleAction,
      constraints: const BoxConstraints(minWidth: 230),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: PageMenuAction.addBefore,
          child: ToolbarMenuRow(
            icon: Icons.first_page_rounded,
            label: l10n.pageMenuAddBefore,
          ),
        ),
        PopupMenuItem(
          value: PageMenuAction.addAfter,
          child: ToolbarMenuRow(
            icon: Icons.last_page_rounded,
            label: l10n.pageMenuAddAfter,
          ),
        ),
        PopupMenuItem(
          value: PageMenuAction.duplicate,
          child: ToolbarMenuRow(
            icon: Icons.copy_rounded,
            label: l10n.pageMenuDuplicate,
          ),
        ),
        PopupMenuItem(
          value: PageMenuAction.rotate90,
          child: ToolbarMenuRow(
            icon: Icons.rotate_right_rounded,
            label: l10n.pageMenuRotate90,
          ),
        ),
        PopupMenuItem(
          value: PageMenuAction.toggleBookmark,
          child: ToolbarMenuRow(
            icon: activePage.isBookmarked
                ? Icons.bookmark_remove_rounded
                : Icons.bookmark_add_outlined,
            label: activePage.isBookmarked
                ? l10n.pageMenuRemoveBookmark
                : l10n.pageMenuAddBookmark,
            color: activePage.isBookmarked ? const Color(0xFFF59E0B) : null,
          ),
        ),
        if (onEditCurrentPageOutlineTitle != null)
          PopupMenuItem(
            value: PageMenuAction.editOutlineTitle,
            child: ToolbarMenuRow(
              icon: Icons.label_outline_rounded,
              label: l10n.pageMenuEditOutlineTitle,
            ),
          ),
        if (onGoToPage != null)
          PopupMenuItem(
            value: PageMenuAction.goToPage,
            child: ToolbarMenuRow(
              icon: Icons.shortcut_rounded,
              label: formatPlatformTooltip(
                l10n.pageMenuGoToPage,
                Theme.of(context).platform,
              ),
            ),
          ),
        PopupMenuItem(
          value: PageMenuAction.editTemplate,
          child: ToolbarMenuRow(
            icon: Icons.grid_on_rounded,
            label: l10n.pageMenuEditTemplate,
          ),
        ),
        PopupMenuItem(
          value: PageMenuAction.exportSinglePdf,
          child: ToolbarMenuRow(
            icon: Icons.picture_as_pdf_outlined,
            label: l10n.pageMenuExportSinglePdf,
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: PageMenuAction.toggleScrollDirection,
          child: ToolbarMenuRow(
            icon: state.scrollDirection == PageScrollDirection.vertical
                ? Icons.swap_vert_rounded
                : Icons.swap_horiz_rounded,
            label: l10n.pageMenuScrollDirection(
              localizedScrollDirectionLabel(l10n, state.scrollDirection),
            ),
          ),
        ),
        if (notebook.pageCount > 1 || !activePage.isUntouchedStarter) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: PageMenuAction.delete,
            child: ToolbarMenuRow(
              icon: Icons.delete_outline_rounded,
              label: l10n.pageMenuDelete,
              color: const Color(0xFFEF4444),
            ),
          ),
        ],
      ],
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          Icons.more_horiz_rounded,
          size: 18,
          color: fgPrimary,
        ),
      ),
    );
  }
}

/// Quick paper template selector chip for the active page inside the toolbar.
class PageTemplateQuickMenu extends StatelessWidget {
  const PageTemplateQuickMenu({
    super.key,
    required this.activeTemplate,
    required this.chipBg,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onSelected,
  });

  final PaperTemplate activeTemplate;
  final Color chipBg;
  final Color fgPrimary;
  final Color fgMuted;
  final ValueChanged<PaperTemplate> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<PaperTemplate>(
      tooltip: l10n.pageTemplateQuickTooltip,
      initialValue: activeTemplate,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final t in PaperTemplate.values)
          PopupMenuItem<PaperTemplate>(
            value: t,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  paperTemplateIcon(t),
                  size: 16,
                  color: activeTemplate == t
                      ? const Color(0xFF60A5FA)
                      : fgMuted,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    localizedPaperTemplateLabel(l10n, t),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: activeTemplate == t
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: chipBg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              paperTemplateIcon(activeTemplate),
              size: 15,
              color: fgPrimary,
            ),
            const SizedBox(width: 4),
            Text(
              localizedPaperTemplateLabel(l10n, activeTemplate),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: fgPrimary,
              ),
            ),
            Icon(
              Icons.arrow_drop_down_rounded,
              size: 16,
              color: fgMuted,
            ),
          ],
        ),
      ),
    );
  }
}
