// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../domain/page_model.dart';
import '../../../state/notebook_editor_controller.dart';
import '../../../state/page_layout_mode.dart';
import 'toolbar_hover_tooltip.dart';
import 'toolbar_icon_buttons.dart';
import 'toolbar_layout_metrics.dart';

/// Fixed left navigation zone of the compact responsive editor toolbar:
/// Back to Library, Thumbnails/Outline (or Whiteboard icon badge), Search,
/// and — on Landscape viewports — the compact `1/N` Go-to-Page indicator.
class ToolbarLeftZone extends StatelessWidget {
  const ToolbarLeftZone({
    super.key,
    required this.notebook,
    required this.activePage,
    required this.metrics,
    required this.isThumbnailsOpen,
    required this.onToggleThumbnails,
    required this.isSearchOpen,
    required this.isDark,
    this.onToggleSearch,
    this.onGoToPage,
    this.onBackToLibrary,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onPreviousPage,
    this.onNextPage,
  });

  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final ToolbarLayoutMetrics metrics;
  final bool isThumbnailsOpen;
  final VoidCallback onToggleThumbnails;
  final bool isSearchOpen;
  final bool isDark;
  final VoidCallback? onToggleSearch;
  final VoidCallback? onGoToPage;
  final VoidCallback? onBackToLibrary;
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
        if (onBackToLibrary != null)
          CompactToolbarIconButton(
            key: const Key('toolbar_back_button'),
            icon: Icons.arrow_back_rounded,
            tooltip: l10n.toolbarBackToLibrary,
            isDark: isDark,
            width: metrics.buttonWidth,
            height: metrics.buttonHeight,
            iconSize: metrics.iconSize,
            onTap: onBackToLibrary!,
          ),
        if (isWhiteboard) ...[
          if (!metrics.isNarrowFallback)
            ToolbarHoverTooltip(
              message: l10n.whiteboardBadge,
              formatShortcuts: false,
              child: Container(
                key: const Key('toolbar_whiteboard_badge'),
                width: metrics.buttonWidth,
                height: metrics.buttonHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E3A5F).withValues(alpha: 0.55)
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF3B82F6).withValues(alpha: 0.45)
                        : const Color(0xFFBFDBFE),
                  ),
                ),
                child: Icon(
                  Icons.all_inclusive_rounded,
                  size: metrics.iconSize,
                  color: isDark
                      ? const Color(0xFF93C5FD)
                      : const Color(0xFF2563EB),
                ),
              ),
            ),
        ] else
          CompactToolbarIconButton(
            key: const Key('toolbar_sidebar_button'),
            icon: Icons.view_sidebar_outlined,
            tooltip: l10n.toolbarPageThumbnails,
            selected: isThumbnailsOpen,
            subtleActiveFill: true,
            isDark: isDark,
            width: metrics.buttonWidth,
            height: metrics.buttonHeight,
            iconSize: metrics.iconSize,
            onTap: onToggleThumbnails,
          ),
        if (onToggleSearch != null && !metrics.isNarrowFallback)
          CompactToolbarIconButton(
            key: const Key('toolbar_search_button'),
            icon: Icons.search_rounded,
            tooltip: l10n.toolbarSearchTooltip,
            selected: isSearchOpen,
            subtleActiveFill: true,
            isDark: isDark,
            width: metrics.buttonWidth,
            height: metrics.buttonHeight,
            iconSize: metrics.iconSize,
            onTap: onToggleSearch!,
          ),
        if (!isWhiteboard && metrics.showTopPageIndicator) ...[
          if (metrics.showPageStepArrows)
            CompactToolbarIconButton(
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
              width: 26,
              height: metrics.buttonHeight,
              iconSize: 18,
              onTap: onPreviousPage ?? notebook.previousPage,
            ),
          KeyedSubtree(
            key: const Key('toolbar_top_page_indicator'),
            child: CompactPageIndicatorChip(
              key: const Key('toolbar_page_indicator_button'),
              currentPageIndex: notebook.currentPageIndex,
              pageCount: notebook.pageCount,
              effectiveLayoutMode: effectiveLayoutMode,
              isBookmarked: activePage.isBookmarked,
              isDark: isDark,
              onTap: onGoToPage,
            ),
          ),
          if (metrics.showPageStepArrows)
            CompactToolbarIconButton(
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
              width: 26,
              height: metrics.buttonHeight,
              iconSize: 18,
              onTap: onNextPage ?? notebook.nextPage,
            ),
        ],
      ],
    );
  }
}
