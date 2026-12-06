import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_model.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/notebook_editor_controller.dart';
import '../../../state/page_layout_mode.dart';
import '../toolbar_action_buttons.dart';

enum _CompactToolbarAction {
  toggleSearch,
  previousPage,
  nextPage,
  addBlankPage,
  importPdf,
  exportPdf,
  editTemplate,
  fitToContent,
  toggleMinimap,
  toggleReadOnly,
  toggleTuning,
  showShortcuts,
}

/// Compact top row (~42 px) rendered inside [EditorToolbar] when the viewport
/// width is narrower than `680 px` (e.g., Android tablet Split-Screen).
///
/// Keeps only essential controls directly tappable (Back, Sidebar, Undo, Redo,
/// page indicator) and groups secondary actions inside a `PopupMenuButton` (`⋮`)
/// so the full-width bottom tool strip remains unobstructed and scrollable.
class ToolbarCompactTopRow extends StatelessWidget {
  const ToolbarCompactTopRow({
    super.key,
    required this.notebook,
    required this.activePage,
    required this.canvasController,
    required this.state,
    required this.isThumbnailsOpen,
    required this.onToggleThumbnails,
    required this.isSearchOpen,
    required this.onImportPdf,
    required this.onEditCurrentPageTemplate,
    required this.onToggleReadOnly,
    required this.onToggleTuning,
    required this.isDark,
    required this.fgPrimary,
    this.onToggleSearch,
    this.onGoToPage,
    this.onBackToLibrary,
    this.onExportPdf,
    this.onShowShortcuts,
    this.isMinimapVisible = false,
    this.onFitToContent,
    this.onToggleMinimap,
    this.isZoomboxEnabled = false,
    this.onToggleZoombox,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onTogglePageLayoutMode,
    this.onPreviousPage,
    this.onNextPage,
  });

  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final CanvasController canvasController;
  final EditorToolState state;
  final bool isThumbnailsOpen;
  final VoidCallback onToggleThumbnails;
  final bool isSearchOpen;
  final VoidCallback onImportPdf;
  final VoidCallback onEditCurrentPageTemplate;
  final VoidCallback onToggleReadOnly;
  final VoidCallback onToggleTuning;
  final bool isDark;
  final Color fgPrimary;
  final VoidCallback? onToggleSearch;
  final VoidCallback? onGoToPage;
  final VoidCallback? onBackToLibrary;
  final VoidCallback? onExportPdf;
  final VoidCallback? onShowShortcuts;
  final bool isMinimapVisible;
  final VoidCallback? onFitToContent;
  final VoidCallback? onToggleMinimap;
  final bool isZoomboxEnabled;
  final VoidCallback? onToggleZoombox;
  final EditorPageLayoutMode effectiveLayoutMode;
  final VoidCallback? onTogglePageLayoutMode;
  final VoidCallback? onPreviousPage;
  final VoidCallback? onNextPage;

  void _handleMenuAction(_CompactToolbarAction action) {
    switch (action) {
      case _CompactToolbarAction.toggleSearch:
        onToggleSearch?.call();
      case _CompactToolbarAction.previousPage:
        (onPreviousPage ?? notebook.previousPage)();
      case _CompactToolbarAction.nextPage:
        (onNextPage ?? notebook.nextPage)();
      case _CompactToolbarAction.addBlankPage:
        notebook.addBlankPage();
      case _CompactToolbarAction.importPdf:
        onImportPdf();
      case _CompactToolbarAction.exportPdf:
        onExportPdf?.call();
      case _CompactToolbarAction.editTemplate:
        onEditCurrentPageTemplate();
      case _CompactToolbarAction.fitToContent:
        onFitToContent?.call();
      case _CompactToolbarAction.toggleMinimap:
        onToggleMinimap?.call();
      case _CompactToolbarAction.toggleReadOnly:
        onToggleReadOnly();
      case _CompactToolbarAction.toggleTuning:
        onToggleTuning();
      case _CompactToolbarAction.showShortcuts:
        onShowShortcuts?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final platform = Theme.of(context).platform;
    final showDesktopShortcuts = isDesktopShortcutPlatform(platform);
    final isWhiteboard = notebook.isWhiteboard;

    return SizedBox(
      key: const Key('editor_toolbar_compact_top_row'),
      height: 42,
      child: Row(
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
          if (!isWhiteboard)
            ToolbarIconAction(
              key: const Key('toolbar_sidebar_button'),
              icon: Icons.view_sidebar_outlined,
              tooltip: l10n.toolbarPageThumbnails,
              active: isThumbnailsOpen,
              isDark: isDark,
              onTap: onToggleThumbnails,
            )
          else
            Tooltip(
              message: l10n.whiteboardBadge,
              child: Container(
                key: const Key('toolbar_whiteboard_badge'),
                padding: const EdgeInsets.all(5.5),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E3A5F).withValues(alpha: 0.55)
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.all_inclusive_rounded,
                  size: 16,
                  color: isDark
                      ? const Color(0xFF93C5FD)
                      : const Color(0xFF2563EB),
                ),
              ),
            ),
          ListenableBuilder(
            listenable: canvasController.toolbarStateListenable,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ToolbarIconAction(
                  key: const Key('toolbar_undo_button'),
                  icon: Icons.undo_rounded,
                  tooltip: l10n.toolbarUndo,
                  enabled: canvasController.canUndo,
                  isDark: isDark,
                  onTap: canvasController.undo,
                ),
                ToolbarIconAction(
                  key: const Key('toolbar_redo_button'),
                  icon: Icons.redo_rounded,
                  tooltip: l10n.toolbarRedo,
                  enabled: canvasController.canRedo,
                  isDark: isDark,
                  onTap: canvasController.redo,
                ),
              ],
            ),
          ),
          if (!isWhiteboard) ...[
            const SizedBox(width: 2),
            Tooltip(
              message: formatPlatformTooltip(
                l10n.toolbarGoToPageTooltip,
                platform,
              ),
              child: InkWell(
                key: const Key('toolbar_page_indicator_button'),
                onTap: onGoToPage,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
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
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: fgPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          const Spacer(),
          if (!isWhiteboard) ...[
            if (onToggleZoombox != null)
              ToolbarIconAction(
                key: const Key('toolbar_zoombox_button'),
                icon: Icons.zoom_in_rounded,
                tooltip: l10n.toolbarZoomboxTooltip,
                active: isZoomboxEnabled,
                isDark: isDark,
                onTap: onToggleZoombox!,
              ),
            if (onTogglePageLayoutMode != null)
              ToolbarIconAction(
                key: const Key('toolbar_page_layout_button'),
                icon: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                    ? Icons.chrome_reader_mode_outlined
                    : Icons.menu_book_outlined,
                tooltip:
                    effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                        ? l10n.toolbarSinglePageViewTooltip
                        : l10n.toolbarTwoPageSpreadTooltip,
                active:
                    effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread,
                isDark: isDark,
                onTap: onTogglePageLayoutMode!,
              ),
          ],
          if (state.readOnlyMode)
            ToolbarIconAction(
              key: const Key('toolbar_read_only_button'),
              icon: Icons.visibility_rounded,
              tooltip: l10n.toolbarReadOnlyOnTooltip,
              active: true,
              isDark: isDark,
              onTap: onToggleReadOnly,
            ),
          PopupMenuButton<_CompactToolbarAction>(
            key: const Key('toolbar_compact_overflow_menu'),
            tooltip: l10n.pageMenuTooltip,
            onSelected: _handleMenuAction,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 220),
            icon: Icon(
              Icons.more_vert_rounded,
              size: 19,
              color: fgPrimary,
            ),
            itemBuilder: (context) => <PopupMenuEntry<_CompactToolbarAction>>[
              if (onToggleSearch != null)
                PopupMenuItem(
                  value: _CompactToolbarAction.toggleSearch,
                  child: ToolbarMenuRow(
                    icon: Icons.search_rounded,
                    label: formatPlatformTooltip(
                      l10n.toolbarSearchTooltip,
                      platform,
                    ),
                  ),
                ),
              if (!isWhiteboard) ...[
                PopupMenuItem(
                  value: _CompactToolbarAction.previousPage,
                  enabled:
                      effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                          ? PageSpreadLayout.canGoPreviousSpread(
                              notebook.currentPageIndex,
                              notebook.pageCount,
                            )
                          : notebook.canGoPrevious,
                  child: ToolbarMenuRow(
                    icon: Icons.chevron_left_rounded,
                    label: formatPlatformTooltip(
                      effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                          ? l10n.spreadPreviousTooltip
                          : l10n.toolbarPreviousPage,
                      platform,
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: _CompactToolbarAction.nextPage,
                  enabled:
                      effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                          ? PageSpreadLayout.canGoNextSpread(
                              notebook.currentPageIndex,
                              notebook.pageCount,
                            )
                          : notebook.canGoNext,
                  child: ToolbarMenuRow(
                    icon: Icons.chevron_right_rounded,
                    label: formatPlatformTooltip(
                      effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                          ? l10n.spreadNextTooltip
                          : l10n.toolbarNextPage,
                      platform,
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: _CompactToolbarAction.addBlankPage,
                  child: ToolbarMenuRow(
                    icon: Icons.note_add_outlined,
                    label: l10n.toolbarNewPage,
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: _CompactToolbarAction.importPdf,
                  enabled: !notebook.isImportingPdf,
                  child: ToolbarMenuRow(
                    icon: Icons.picture_as_pdf_rounded,
                    label: l10n.toolbarImportPdfBackground,
                  ),
                ),
              ],
              if (onExportPdf != null)
                PopupMenuItem(
                  value: _CompactToolbarAction.exportPdf,
                  child: ToolbarMenuRow(
                    icon: Icons.ios_share_rounded,
                    label: l10n.toolbarExportVectorPdf,
                  ),
                ),
              PopupMenuItem(
                value: _CompactToolbarAction.editTemplate,
                child: ToolbarMenuRow(
                  icon: Icons.grid_on_rounded,
                  label: l10n.pageMenuEditTemplate,
                ),
              ),
              if (isWhiteboard) ...[
                if (onFitToContent != null)
                  PopupMenuItem(
                    value: _CompactToolbarAction.fitToContent,
                    child: ToolbarMenuRow(
                      icon: Icons.fit_screen_rounded,
                      label: l10n.whiteboardFitToContent,
                    ),
                  ),
                if (onToggleMinimap != null)
                  PopupMenuItem(
                    value: _CompactToolbarAction.toggleMinimap,
                    child: ToolbarMenuRow(
                      icon: Icons.map_outlined,
                      label: l10n.whiteboardToggleMinimap,
                    ),
                  ),
              ],
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _CompactToolbarAction.toggleReadOnly,
                child: ToolbarMenuRow(
                  icon: state.readOnlyMode
                      ? Icons.visibility_rounded
                      : Icons.visibility_outlined,
                  label: l10n.toolbarReadOnlyLabel,
                  color: state.readOnlyMode ? const Color(0xFF2563EB) : null,
                ),
              ),
              PopupMenuItem(
                value: _CompactToolbarAction.toggleTuning,
                child: ToolbarMenuRow(
                  icon: Icons.tune_rounded,
                  label: l10n.toolbarTuningTooltip,
                ),
              ),
              if (showDesktopShortcuts && onShowShortcuts != null)
                PopupMenuItem(
                  value: _CompactToolbarAction.showShortcuts,
                  child: ToolbarMenuRow(
                    icon: Icons.help_outline_rounded,
                    label: formatPlatformTooltip(
                      l10n.toolbarShortcutsTooltip,
                      platform,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
