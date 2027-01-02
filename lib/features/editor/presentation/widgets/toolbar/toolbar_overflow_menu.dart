// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_model.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/editor_providers.dart';
import '../../../state/notebook_editor_controller.dart';
import '../toolbar_action_buttons.dart';
import 'toolbar_icon_buttons.dart';

enum _OverflowMenuAction {
  exportPdf,
  toggleSearch,
  editTemplate(mutative: true),
  importPdf(mutative: true),
  togglePageLayout,
  toggleZoombox,
  toggleReadOnly,
  toggleTuning,
  toggleKeepScreenOn,
  fitPage,
  toggleDiagnostics,
  showShortcuts,
  whiteboardFitToContent,
  whiteboardToggleMinimap,
  pageAddBefore(mutative: true),
  pageAddAfter(mutative: true),
  pageDuplicate(mutative: true),
  pageRotate90(mutative: true),
  pageToggleBookmark(mutative: true),
  pageEditOutlineTitle(mutative: true),
  pageGoToPage,
  pageExportSinglePdf,
  pageToggleScrollDirection,
  clearPage(mutative: true),
  pageDelete(mutative: true);

  const _OverflowMenuAction({this.mutative = false});
  final bool mutative;
}

/// Organized `•••` document overflow menu in the right zone of the toolbar.
class ToolbarOverflowMenuButton extends StatelessWidget {
  const ToolbarOverflowMenuButton({
    super.key,
    required this.notebook,
    required this.activePage,
    required this.canvasController,
    required this.state,
    required this.notifier,
    required this.isDark,
    required this.onEditCurrentPageTemplate,
    required this.onImportPdf,
    required this.onExportCurrentPagePdf,
    required this.onResetZoom,
    required this.onToggleReadOnly,
    required this.onToggleTuning,
    this.onExportPdf,
    this.onToggleSearch,
    this.onGoToPage,
    this.onEditCurrentPageOutlineTitle,
    this.isZoomboxEnabled = false,
    this.onToggleZoombox,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onTogglePageLayoutMode,
    this.isMinimapVisible = false,
    this.onFitToContent,
    this.onToggleMinimap,
    this.onShowShortcuts,
    this.width = 40.0,
    this.height = 40.0,
    this.iconSize = 19.0,
  });

  static const double _itemHeight = 36.0;

  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final CanvasController canvasController;
  final EditorToolState state;
  final EditorToolNotifier notifier;
  final bool isDark;
  final VoidCallback onEditCurrentPageTemplate;
  final VoidCallback onImportPdf;
  final VoidCallback onExportCurrentPagePdf;
  final VoidCallback onResetZoom;
  final VoidCallback onToggleReadOnly;
  final VoidCallback onToggleTuning;
  final VoidCallback? onExportPdf;
  final VoidCallback? onToggleSearch;
  final VoidCallback? onGoToPage;
  final VoidCallback? onEditCurrentPageOutlineTitle;
  final bool isZoomboxEnabled;
  final VoidCallback? onToggleZoombox;
  final EditorPageLayoutMode effectiveLayoutMode;
  final VoidCallback? onTogglePageLayoutMode;
  final bool isMinimapVisible;
  final VoidCallback? onFitToContent;
  final VoidCallback? onToggleMinimap;
  final VoidCallback? onShowShortcuts;
  final double width;
  final double height;
  final double iconSize;

  PopupMenuItem<_OverflowMenuAction> _item(
    _OverflowMenuAction value, {
    Key? key,
    required IconData icon,
    required String label,
    Color? color,
    bool enabled = true,
  }) => PopupMenuItem<_OverflowMenuAction>(
    key: key,
    value: value,
    height: _itemHeight,
    enabled: enabled,
    child: ToolbarMenuRow(icon: icon, label: label, color: color),
  );

  void _handleSelected(_OverflowMenuAction action) {
    if (state.readOnlyMode && action.mutative) return;
    final idx = notebook.currentPageIndex;
    switch (action) {
      case _OverflowMenuAction.exportPdf:
        onExportPdf?.call();
      case _OverflowMenuAction.toggleSearch:
        onToggleSearch?.call();
      case _OverflowMenuAction.editTemplate:
        onEditCurrentPageTemplate();
      case _OverflowMenuAction.importPdf:
        onImportPdf();
      case _OverflowMenuAction.togglePageLayout:
        onTogglePageLayoutMode?.call();
      case _OverflowMenuAction.toggleZoombox:
        onToggleZoombox?.call();
      case _OverflowMenuAction.toggleReadOnly:
        onToggleReadOnly();
      case _OverflowMenuAction.toggleTuning:
        onToggleTuning();
      case _OverflowMenuAction.toggleKeepScreenOn:
        notifier.toggleKeepScreenOn();
      case _OverflowMenuAction.fitPage:
        onResetZoom();
      case _OverflowMenuAction.toggleDiagnostics:
        notifier.toggleDiagnostics();
      case _OverflowMenuAction.showShortcuts:
        onShowShortcuts?.call();
      case _OverflowMenuAction.whiteboardFitToContent:
        onFitToContent?.call();
      case _OverflowMenuAction.whiteboardToggleMinimap:
        onToggleMinimap?.call();
      case _OverflowMenuAction.pageAddBefore:
        notebook.addPageBefore(idx);
      case _OverflowMenuAction.pageAddAfter:
        notebook.addPageAfter(idx);
      case _OverflowMenuAction.pageDuplicate:
        unawaited(notebook.duplicatePageAsync(idx));
      case _OverflowMenuAction.pageRotate90:
        notebook.rotatePage90(idx);
      case _OverflowMenuAction.pageToggleBookmark:
        notebook.toggleBookmark(idx);
      case _OverflowMenuAction.pageEditOutlineTitle:
        onEditCurrentPageOutlineTitle?.call();
      case _OverflowMenuAction.pageGoToPage:
        onGoToPage?.call();
      case _OverflowMenuAction.pageExportSinglePdf:
        onExportCurrentPagePdf();
      case _OverflowMenuAction.pageToggleScrollDirection:
        notifier.setScrollDirection(
          state.scrollDirection == PageScrollDirection.vertical
              ? PageScrollDirection.horizontal
              : PageScrollDirection.vertical,
        );
      case _OverflowMenuAction.clearPage:
        canvasController.clearPage();
      case _OverflowMenuAction.pageDelete:
        notebook.deletePage(idx);
    }
  }

  Future<void> _openMenu(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final platform = Theme.of(context).platform;
    final showDesktopShortcuts = isDesktopShortcutPlatform(platform);
    final isWhiteboard = notebook.isWhiteboard;
    final activeAccent = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final readOnlyAccent = isDark
        ? const Color(0xFFFBBF24)
        : const Color(0xFFB45309);
    final isSpread = effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread;
    final canEdit = !state.readOnlyMode;
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(
          Offset(0, button.size.height + 6),
          ancestor: overlay,
        ),
        button.localToGlobal(
          button.size.bottomRight(const Offset(0, 6)),
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<_OverflowMenuAction>(
      context: context,
      position: position,
      constraints: const BoxConstraints(minWidth: 256, maxHeight: 560),
      items: <PopupMenuEntry<_OverflowMenuAction>>[
        // --- Document & View ---
        if (onExportPdf != null)
          _item(
            _OverflowMenuAction.exportPdf,
            key: const Key('overflow_menu_export_pdf'),
            icon: Icons.ios_share_rounded,
            label: l10n.toolbarExportVectorPdf,
          ),
        if (onToggleSearch != null)
          _item(
            _OverflowMenuAction.toggleSearch,
            key: const Key('overflow_menu_search'),
            icon: Icons.search_rounded,
            label: formatPlatformTooltip(l10n.toolbarSearchTooltip, platform),
          ),
        _item(
          _OverflowMenuAction.editTemplate,
          key: const Key('overflow_menu_template'),
          icon: paperTemplateIcon(activePage.template),
          label:
              '${l10n.pageMenuEditTemplate} (${localizedPaperTemplateLabel(l10n, activePage.template)})',
          enabled: canEdit,
        ),
        if (!isWhiteboard) ...[
          _item(
            _OverflowMenuAction.importPdf,
            key: const Key('overflow_menu_import_pdf'),
            icon: Icons.picture_as_pdf_rounded,
            label: l10n.toolbarImportPdfBackground,
            color: const Color(0xFFEF4444),
            enabled: canEdit && !notebook.isImportingPdf,
          ),
          if (onTogglePageLayoutMode != null)
            _item(
              _OverflowMenuAction.togglePageLayout,
              key: const Key('overflow_menu_page_layout'),
              icon: isSpread
                  ? Icons.chrome_reader_mode_outlined
                  : Icons.menu_book_outlined,
              label: isSpread
                  ? l10n.toolbarSinglePageViewTooltip
                  : l10n.toolbarTwoPageSpreadTooltip,
              color: isSpread ? activeAccent : null,
            ),
          if (onToggleZoombox != null)
            _item(
              _OverflowMenuAction.toggleZoombox,
              key: const Key('overflow_menu_zoombox'),
              icon: Icons.zoom_in_rounded,
              label: l10n.toolbarZoomboxTooltip,
              color: isZoomboxEnabled ? activeAccent : null,
            ),
        ] else ...[
          if (onFitToContent != null)
            _item(
              _OverflowMenuAction.whiteboardFitToContent,
              key: const Key('overflow_menu_whiteboard_fit'),
              icon: Icons.fit_screen_rounded,
              label: l10n.whiteboardFitToContent,
            ),
          if (onToggleMinimap != null)
            _item(
              _OverflowMenuAction.whiteboardToggleMinimap,
              key: const Key('overflow_menu_whiteboard_minimap'),
              icon: Icons.map_outlined,
              label: l10n.whiteboardToggleMinimap,
              color: isMinimapVisible ? activeAccent : null,
            ),
        ],
        _item(
          _OverflowMenuAction.toggleReadOnly,
          key: const Key('overflow_menu_read_only'),
          icon: state.readOnlyMode
              ? Icons.menu_book_rounded
              : Icons.menu_book_outlined,
          label: l10n.toolbarReadOnlyLabel,
          color: state.readOnlyMode ? readOnlyAccent : null,
        ),

        // --- Settings, Diagnostics & Help ---
        const PopupMenuDivider(height: 8),
        _item(
          _OverflowMenuAction.toggleTuning,
          key: const Key('overflow_menu_tuning'),
          icon: Icons.tune_rounded,
          label: l10n.toolbarTuningTooltip,
        ),
        _item(
          _OverflowMenuAction.toggleKeepScreenOn,
          key: const Key('overflow_menu_keep_screen_on'),
          icon: state.keepScreenOn
              ? Icons.wb_sunny_rounded
              : Icons.wb_sunny_outlined,
          label: l10n.toolbarKeepScreenOnTitle,
          color: state.keepScreenOn ? activeAccent : null,
        ),
        _item(
          _OverflowMenuAction.fitPage,
          key: const Key('overflow_menu_fit_page'),
          icon: Icons.center_focus_strong_rounded,
          label: l10n.toolbarFitPageTooltip,
        ),
        _item(
          _OverflowMenuAction.toggleDiagnostics,
          key: const Key('overflow_menu_diagnostics'),
          icon: Icons.bug_report_outlined,
          label: l10n.toolbarDiagnosticsTooltip,
          color: state.showDiagnostics ? activeAccent : null,
        ),
        if (showDesktopShortcuts && onShowShortcuts != null)
          _item(
            _OverflowMenuAction.showShortcuts,
            key: const Key('overflow_menu_shortcuts'),
            icon: Icons.help_outline_rounded,
            label: formatPlatformTooltip(
              l10n.toolbarShortcutsTooltip,
              platform,
            ),
          ),

        // --- Current Page Actions ---
        if (!isWhiteboard) ...[
          const PopupMenuDivider(height: 8),
          _item(
            _OverflowMenuAction.pageAddBefore,
            icon: Icons.first_page_rounded,
            label: l10n.pageMenuAddBefore,
            enabled: canEdit,
          ),
          _item(
            _OverflowMenuAction.pageAddAfter,
            icon: Icons.last_page_rounded,
            label: l10n.pageMenuAddAfter,
            enabled: canEdit,
          ),
          _item(
            _OverflowMenuAction.pageDuplicate,
            icon: Icons.copy_rounded,
            label: l10n.pageMenuDuplicate,
            enabled: canEdit,
          ),
          _item(
            _OverflowMenuAction.pageRotate90,
            icon: Icons.rotate_right_rounded,
            label: l10n.pageMenuRotate90,
            enabled: canEdit,
          ),
          _item(
            _OverflowMenuAction.pageToggleBookmark,
            icon: activePage.isBookmarked
                ? Icons.bookmark_remove_rounded
                : Icons.bookmark_add_outlined,
            label: activePage.isBookmarked
                ? l10n.pageMenuRemoveBookmark
                : l10n.pageMenuAddBookmark,
            color: activePage.isBookmarked ? const Color(0xFFF59E0B) : null,
            enabled: canEdit,
          ),
          if (onEditCurrentPageOutlineTitle != null)
            _item(
              _OverflowMenuAction.pageEditOutlineTitle,
              icon: Icons.label_outline_rounded,
              label: l10n.pageMenuEditOutlineTitle,
              enabled: canEdit,
            ),
          if (onGoToPage != null)
            _item(
              _OverflowMenuAction.pageGoToPage,
              icon: Icons.shortcut_rounded,
              label: formatPlatformTooltip(l10n.pageMenuGoToPage, platform),
            ),
          _item(
            _OverflowMenuAction.pageExportSinglePdf,
            icon: Icons.picture_as_pdf_outlined,
            label: l10n.pageMenuExportSinglePdf,
          ),
          _item(
            _OverflowMenuAction.pageToggleScrollDirection,
            icon: state.scrollDirection == PageScrollDirection.vertical
                ? Icons.swap_vert_rounded
                : Icons.swap_horiz_rounded,
            label: l10n.pageMenuScrollDirection(
              localizedScrollDirectionLabel(l10n, state.scrollDirection),
            ),
          ),
        ],
        const PopupMenuDivider(height: 8),
        _item(
          _OverflowMenuAction.clearPage,
          key: const Key('overflow_menu_clear_page'),
          icon: Icons.delete_sweep_outlined,
          label: formatPlatformTooltip(l10n.toolbarClearPageTooltip, platform),
          enabled: canEdit,
        ),
        if (!isWhiteboard &&
            (notebook.pageCount > 1 || !activePage.isUntouchedStarter))
          _item(
            _OverflowMenuAction.pageDelete,
            key: const Key('overflow_menu_delete_page'),
            icon: Icons.delete_outline_rounded,
            label: l10n.pageMenuDelete,
            color: const Color(0xFFEF4444),
            enabled: canEdit,
          ),
      ],
    );
    if (selected != null) {
      _handleSelected(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Builder(
      builder: (btnContext) => CompactToolbarIconButton(
        key: const Key('toolbar_overflow_menu_button'),
        icon: Icons.more_horiz_rounded,
        tooltip: l10n.toolbarOverflowMenuTooltip,
        isDark: isDark,
        width: width,
        height: height,
        iconSize: iconSize,
        onTap: () => unawaited(_openMenu(btnContext)),
      ),
    );
  }
}
