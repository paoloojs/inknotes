// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_model.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/editor_providers.dart';
import '../../../state/notebook_editor_controller.dart';
import 'toolbar_hover_tooltip.dart';
import 'toolbar_icon_buttons.dart';
import 'toolbar_layout_metrics.dart';
import 'toolbar_overflow_menu.dart';

/// Fixed right status & document zone of the compact responsive toolbar:
/// 1. Compact Palm Reject hand icon (swaps to 1-tap Read-Only exit badge while
///    Read-Only mode is active so users can always resume editing in 1 tap),
/// 2. Add Page (`+`) [or Fit-to-Content & Minimap on Infinite Whiteboard],
/// 3. Export / Share (PDF),
/// 4. Organized `•••` Overflow document menu.
class ToolbarRightZone extends StatelessWidget {
  const ToolbarRightZone({
    super.key,
    required this.notebook,
    required this.activePage,
    required this.canvasController,
    required this.state,
    required this.notifier,
    required this.metrics,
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
    this.onShowShortcuts,
    this.isMinimapVisible = false,
    this.onFitToContent,
    this.onToggleMinimap,
    this.isZoomboxEnabled = false,
    this.onToggleZoombox,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onTogglePageLayoutMode,
  });

  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final CanvasController canvasController;
  final EditorToolState state;
  final EditorToolNotifier notifier;
  final ToolbarLayoutMetrics metrics;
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
  final VoidCallback? onShowShortcuts;
  final bool isMinimapVisible;
  final VoidCallback? onFitToContent;
  final VoidCallback? onToggleMinimap;
  final bool isZoomboxEnabled;
  final VoidCallback? onToggleZoombox;
  final EditorPageLayoutMode effectiveLayoutMode;
  final VoidCallback? onTogglePageLayoutMode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isWhiteboard = notebook.isWhiteboard;
    final btnW = metrics.buttonWidth;
    final btnH = metrics.buttonHeight;
    final iconSz = metrics.iconSize;

    return Row(
      key: const Key('toolbar_right_zone'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // Conditional Study Tape Show/Hide All pill (only mounted when the
        // active page actually contains Study Tapes; remains active in Read-Only).
        ValueListenableBuilder<int>(
          valueListenable: activePage.sidecarRevision,
          builder: (context, _, _) {
            if (!activePage.hasStudyTapes) return const SizedBox.shrink();
            return _StudyTapeToggleAllPill(
              page: activePage,
              isDark: isDark,
              showLabel: metrics.isLandscape,
            );
          },
        ),

        // 1. Palm Reject compact hand icon (or 1-tap Read-Only exit badge)
        if (state.readOnlyMode)
          CompactToolbarIconButton(
            key: const Key('toolbar_read_only_button'),
            icon: Icons.menu_book_rounded,
            semanticLabel: l10n.toolbarReadOnlyLabel,
            tooltip: l10n.toolbarReadOnlyOnTooltip,
            selected: true,
            activeFillColor: isDark
                ? const Color(0xFF422006)
                : const Color(0xFFFEF3C7),
            activeForegroundColor: isDark
                ? const Color(0xFFFBBF24)
                : const Color(0xFFB45309),
            isDark: isDark,
            width: btnW,
            height: btnH,
            iconSize: iconSz - 1,
            onTap: onToggleReadOnly,
          )
        else
          CompactPalmRejectButton(
            key: const Key('toolbar_palm_reject_button'),
            rejectTouchForDrawing: state.rejectTouchForDrawing,
            isDark: isDark,
            width: btnW,
            height: btnH,
            onTap: notifier.togglePalmRejection,
          ),

        // 2. Add Page (+) [or Whiteboard Fit & Minimap] — delegated to `•••`
        //    menu on narrowFallback (< 480 dp) so the center tool strip stays wide.
        if (!metrics.isNarrowFallback) ...[
          if (isWhiteboard) ...[
            if (onFitToContent != null)
              CompactToolbarIconButton(
                key: const Key('whiteboard_fit_to_content_button'),
                icon: Icons.fit_screen_rounded,
                tooltip: l10n.whiteboardFitToContentTooltip,
                isDark: isDark,
                width: btnW,
                height: btnH,
                iconSize: iconSz,
                onTap: onFitToContent!,
              ),
            if (onToggleMinimap != null)
              CompactToolbarIconButton(
                key: const Key('whiteboard_minimap_toggle'),
                icon: Icons.map_outlined,
                tooltip: l10n.whiteboardToggleMinimapTooltip,
                selected: isMinimapVisible,
                subtleActiveFill: true,
                isDark: isDark,
                width: btnW,
                height: btnH,
                iconSize: iconSz,
                onTap: onToggleMinimap!,
              ),
          ] else
            CompactToolbarIconButton(
              key: const Key('toolbar_add_page_button'),
              icon: Icons.note_add_outlined,
              tooltip: l10n.toolbarNewPage,
              enabled: !state.readOnlyMode,
              isDark: isDark,
              width: btnW,
              height: btnH,
              iconSize: iconSz,
              onTap: () {
                if (!state.readOnlyMode) notebook.addBlankPage();
              },
            ),

          // 3. Export / Share
          if (onExportPdf != null)
            CompactToolbarIconButton(
              key: const Key('toolbar_export_button'),
              icon: Icons.ios_share_rounded,
              tooltip: l10n.toolbarExportVectorPdf,
              isDark: isDark,
              width: btnW,
              height: btnH,
              iconSize: iconSz - 1,
              onTap: onExportPdf!,
            ),
        ],

        // 4. Document Overflow Menu (•••)
        ToolbarOverflowMenuButton(
          notebook: notebook,
          activePage: activePage,
          canvasController: canvasController,
          state: state,
          notifier: notifier,
          isDark: isDark,
          onEditCurrentPageTemplate: onEditCurrentPageTemplate,
          onImportPdf: onImportPdf,
          onExportCurrentPagePdf: onExportCurrentPagePdf,
          onResetZoom: onResetZoom,
          onToggleReadOnly: onToggleReadOnly,
          onToggleTuning: onToggleTuning,
          onExportPdf: onExportPdf,
          onToggleSearch: metrics.isNarrowFallback ? onToggleSearch : null,
          onGoToPage: onGoToPage,
          onEditCurrentPageOutlineTitle: onEditCurrentPageOutlineTitle,
          isZoomboxEnabled: isZoomboxEnabled,
          onToggleZoombox: onToggleZoombox,
          effectiveLayoutMode: effectiveLayoutMode,
          onTogglePageLayoutMode: onTogglePageLayoutMode,
          isMinimapVisible: isMinimapVisible,
          onFitToContent: onFitToContent,
          onToggleMinimap: onToggleMinimap,
          onShowShortcuts: onShowShortcuts,
          width: btnW,
          height: btnH,
          iconSize: iconSz,
        ),
      ],
    );
  }
}

class _StudyTapeToggleAllPill extends StatelessWidget {
  const _StudyTapeToggleAllPill({
    required this.page,
    required this.isDark,
    required this.showLabel,
  });

  final EditorPageSession page;
  final bool isDark;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final areAllRevealed = page.areAllStudyTapesRevealed;
    final bg = areAllRevealed
        ? (isDark ? const Color(0xFF1E3A5F) : const Color(0xFFDBEAFE))
        : (isDark ? const Color(0xFF3B2A14) : const Color(0xFFFEF3C7));
    final border = areAllRevealed
        ? (isDark ? const Color(0xFF3B82F6) : const Color(0xFF93C5FD))
        : (isDark ? const Color(0xFFF59E0B) : const Color(0xFFFCD34D));
    final fg = areAllRevealed
        ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8))
        : (isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309));
    final label = areAllRevealed
        ? l10n.studyTapeHideAll
        : l10n.studyTapeShowAll;

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Semantics(
        container: true,
        button: true,
        selected: areAllRevealed,
        enabled: true,
        label: label,
        tooltip: label,
        onTap: page.toggleAllStudyTapes,
        excludeSemantics: true,
        child: ToolbarHoverTooltip(
          message: label,
          formatShortcuts: false,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('page_toggle_all_tape_button'),
              onTap: page.toggleAllStudyTapes,
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                constraints: const BoxConstraints(minHeight: 36),
                padding: EdgeInsets.symmetric(
                  horizontal: showLabel ? 8 : 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      areAllRevealed
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 16,
                      color: fg,
                    ),
                    if (showLabel) ...[
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
