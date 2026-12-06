import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_model.dart';
import '../../../state/editor_providers.dart';
import '../../../state/notebook_editor_controller.dart';
import '../../../state/page_layout_mode.dart';
import '../page_menu_button.dart';
import '../toolbar_action_buttons.dart';

/// Fixed left zone of the floating editor toolbar: navigation back to library,
/// thumbnails sidebar & search toggles, page prev/indicator/next/add, active
/// page menu, PDF import/export, and quick paper template selector.
class ToolbarLeftZone extends StatelessWidget {
  const ToolbarLeftZone({
    super.key,
    required this.notebook,
    required this.activePage,
    required this.state,
    required this.notifier,
    required this.isThumbnailsOpen,
    required this.onToggleThumbnails,
    required this.isSearchOpen,
    required this.onImportPdf,
    required this.onEditCurrentPageTemplate,
    required this.onExportCurrentPagePdf,
    required this.isDark,
    required this.fgPrimary,
    required this.fgMuted,
    required this.chipBg,
    this.onToggleSearch,
    this.onGoToPage,
    this.onEditCurrentPageOutlineTitle,
    this.onBackToLibrary,
    this.onExportPdf,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onPreviousPage,
    this.onNextPage,
  });

  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final EditorToolState state;
  final EditorToolNotifier notifier;
  final bool isThumbnailsOpen;
  final VoidCallback onToggleThumbnails;
  final bool isSearchOpen;
  final VoidCallback onImportPdf;
  final VoidCallback onEditCurrentPageTemplate;
  final VoidCallback onExportCurrentPagePdf;
  final bool isDark;
  final Color fgPrimary;
  final Color fgMuted;
  final Color chipBg;
  final VoidCallback? onToggleSearch;
  final VoidCallback? onGoToPage;
  final VoidCallback? onEditCurrentPageOutlineTitle;
  final VoidCallback? onBackToLibrary;
  final VoidCallback? onExportPdf;
  final EditorPageLayoutMode effectiveLayoutMode;
  final VoidCallback? onPreviousPage;
  final VoidCallback? onNextPage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isWhiteboard = notebook.isWhiteboard;

    return Row(
      key: const Key('toolbar_left_zone'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onBackToLibrary != null) ...[
          ToolbarIconAction(
            icon: Icons.arrow_back_rounded,
            tooltip: l10n.toolbarBackToLibrary,
            isDark: isDark,
            onTap: onBackToLibrary!,
          ),
          ToolbarDivider(isDark: isDark),
        ],
        if (isWhiteboard) ...[
          Container(
            key: const Key('toolbar_whiteboard_badge'),
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF1E3A5F).withValues(alpha: 0.55)
                  : const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF3B82F6).withValues(alpha: 0.45)
                    : const Color(0xFFBFDBFE),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.all_inclusive_rounded,
                  size: 14,
                  color: isDark
                      ? const Color(0xFF93C5FD)
                      : const Color(0xFF2563EB),
                ),
                const SizedBox(width: 4),
                Text(
                  l10n.whiteboardBadge,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? const Color(0xFF93C5FD)
                        : const Color(0xFF1D4ED8),
                  ),
                ),
              ],
            ),
          ),
          if (onToggleSearch != null)
            ToolbarIconAction(
              key: const Key('toolbar_search_button'),
              icon: Icons.search_rounded,
              tooltip: l10n.toolbarSearchTooltip,
              active: isSearchOpen,
              isDark: isDark,
              onTap: onToggleSearch!,
            ),
        ] else ...[
          ToolbarIconAction(
            key: const Key('toolbar_sidebar_button'),
            icon: Icons.view_sidebar_outlined,
            tooltip: l10n.toolbarPageThumbnails,
            active: isThumbnailsOpen,
            isDark: isDark,
            onTap: onToggleThumbnails,
          ),
          if (onToggleSearch != null)
            ToolbarIconAction(
              key: const Key('toolbar_search_button'),
              icon: Icons.search_rounded,
              tooltip: l10n.toolbarSearchTooltip,
              active: isSearchOpen,
              isDark: isDark,
              onTap: onToggleSearch!,
            ),
          ToolbarIconAction(
            key: const Key('toolbar_prev_page_button'),
            icon: Icons.chevron_left_rounded,
            tooltip: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                ? l10n.spreadPreviousTooltip
                : l10n.toolbarPreviousPage,
            enabled: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                ? PageSpreadLayout.canGoPreviousSpread(
                    notebook.currentPageIndex,
                    notebook.pageCount,
                  )
                : notebook.canGoPrevious,
            isDark: isDark,
            onTap: onPreviousPage ?? notebook.previousPage,
          ),
          Tooltip(
            message: formatPlatformTooltip(
              l10n.toolbarGoToPageTooltip,
              Theme.of(context).platform,
            ),
            child: InkWell(
              key: const Key('toolbar_page_indicator_button'),
              onTap: onGoToPage,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 3,
                  vertical: 4,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (activePage.isBookmarked) ...[
                      const Icon(
                        Icons.bookmark_rounded,
                        size: 13,
                        color: Color(0xFFF59E0B),
                      ),
                      const SizedBox(width: 2),
                    ],
                    Text(
                      PageSpreadLayout.formatPageRangeLabel(
                        currentPageIndex: notebook.currentPageIndex,
                        pageCount: notebook.pageCount,
                        mode: effectiveLayoutMode,
                      ),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: fgPrimary,
                        fontFeatures: const [
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ToolbarIconAction(
            key: const Key('toolbar_next_page_button'),
            icon: Icons.chevron_right_rounded,
            tooltip: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                ? l10n.spreadNextTooltip
                : l10n.toolbarNextPage,
            enabled: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                ? PageSpreadLayout.canGoNextSpread(
                    notebook.currentPageIndex,
                    notebook.pageCount,
                  )
                : notebook.canGoNext,
            isDark: isDark,
            onTap: onNextPage ?? notebook.nextPage,
          ),
          ToolbarIconAction(
            icon: Icons.note_add_outlined,
            tooltip: l10n.toolbarNewPage,
            isDark: isDark,
            onTap: () => notebook.addBlankPage(),
          ),
          ActivePageMenuButton(
            notebook: notebook,
            activePage: activePage,
            state: state,
            notifier: notifier,
            fgPrimary: fgPrimary,
            onEditCurrentPageTemplate: onEditCurrentPageTemplate,
            onExportCurrentPagePdf: onExportCurrentPagePdf,
            onEditCurrentPageOutlineTitle: onEditCurrentPageOutlineTitle,
            onGoToPage: onGoToPage,
          ),
          Tooltip(
            message: l10n.toolbarImportPdfBackground,
            child: InkWell(
              onTap: notebook.isImportingPdf ? null : onImportPdf,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (notebook.isImportingPdf)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                    else
                      const Icon(
                        Icons.picture_as_pdf_rounded,
                        size: 16,
                        color: Color(0xFFEF4444),
                      ),
                    const SizedBox(width: 3),
                    Text(
                      l10n.commonPdf,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: fgPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (onExportPdf != null)
          ToolbarIconAction(
            icon: Icons.ios_share_rounded,
            tooltip: l10n.toolbarExportVectorPdf,
            isDark: isDark,
            onTap: onExportPdf!,
          ),
        PageTemplateQuickMenu(
          activeTemplate: activePage.template,
          chipBg: chipBg,
          fgPrimary: fgPrimary,
          fgMuted: fgMuted,
          onSelected: (template) {
            notebook.setCurrentPageTemplate(template);
            notifier.setPaperTemplate(template);
          },
        ),
      ],
    );
  }
}
