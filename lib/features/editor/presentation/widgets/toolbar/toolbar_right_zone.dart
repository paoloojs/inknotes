import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../domain/page_model.dart';
import '../../../state/page_layout_mode.dart';
import '../toolbar_action_buttons.dart';

/// Fixed right zone of the floating editor toolbar: optional whiteboard
/// Fit-to-Content & Minimap toggles, per-page Study Tape Show/Hide All pill,
/// Read-Only mode toggle, Tuning/Settings popover trigger, and Keyboard
/// Shortcuts Help trigger.
class ToolbarRightZone extends StatelessWidget {
  const ToolbarRightZone({
    super.key,
    required this.readOnlyMode,
    required this.isTuningOpen,
    required this.isDark,
    required this.chipBg,
    required this.barBorder,
    required this.fgMuted,
    required this.onToggleReadOnly,
    required this.onToggleTuning,
    this.activePage,
    this.onShowShortcuts,
    this.isWhiteboard = false,
    this.isMinimapVisible = false,
    this.onFitToContent,
    this.onToggleMinimap,
    this.isZoomboxEnabled = false,
    this.onToggleZoombox,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onTogglePageLayoutMode,
  });

  final bool readOnlyMode;
  final bool isTuningOpen;
  final bool isDark;
  final Color chipBg;
  final Color barBorder;
  final Color fgMuted;
  final VoidCallback onToggleReadOnly;
  final VoidCallback onToggleTuning;
  final EditorPageSession? activePage;
  final VoidCallback? onShowShortcuts;
  final bool isWhiteboard;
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

    return Row(
      key: const Key('toolbar_right_zone'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isWhiteboard) ...[
          if (onFitToContent != null) ...[
            ToolbarIconAction(
              key: const Key('whiteboard_fit_to_content_button'),
              icon: Icons.fit_screen_rounded,
              tooltip: l10n.whiteboardFitToContentTooltip,
              isDark: isDark,
              onTap: onFitToContent!,
            ),
            const SizedBox(width: 2),
          ],
          if (onToggleMinimap != null) ...[
            ToolbarIconAction(
              key: const Key('whiteboard_minimap_toggle'),
              icon: Icons.map_outlined,
              tooltip: l10n.whiteboardToggleMinimapTooltip,
              active: isMinimapVisible,
              isDark: isDark,
              onTap: onToggleMinimap!,
            ),
            const SizedBox(width: 3),
          ],
        ] else ...[
          if (onToggleZoombox != null) ...[
            ToolbarIconAction(
              key: const Key('toolbar_zoombox_button'),
              icon: Icons.zoom_in_rounded,
              tooltip: l10n.toolbarZoomboxTooltip,
              active: isZoomboxEnabled,
              isDark: isDark,
              onTap: onToggleZoombox!,
            ),
            const SizedBox(width: 2),
          ],
          if (onTogglePageLayoutMode != null) ...[
            ToolbarIconAction(
              key: const Key('toolbar_page_layout_button'),
              icon: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                  ? Icons.chrome_reader_mode_outlined
                  : Icons.menu_book_outlined,
              tooltip: effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread
                  ? l10n.toolbarSinglePageViewTooltip
                  : l10n.toolbarTwoPageSpreadTooltip,
              active:
                  effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread,
              isDark: isDark,
              onTap: onTogglePageLayoutMode!,
            ),
            const SizedBox(width: 3),
          ],
        ],
        if (activePage != null)
          ValueListenableBuilder<int>(
            valueListenable: activePage!.sidecarRevision,
            builder: (context, _, child) {
              final page = activePage!;
              if (!page.hasStudyTapes) return const SizedBox.shrink();
              final areAllRevealed = page.areAllStudyTapesRevealed;
              final bg = areAllRevealed
                  ? (isDark
                      ? const Color(0xFF1E3A5F)
                      : const Color(0xFFDBEAFE))
                  : (isDark
                      ? const Color(0xFF3B2A14)
                      : const Color(0xFFFEF3C7));
              final border = areAllRevealed
                  ? (isDark
                      ? const Color(0xFF3B82F6)
                      : const Color(0xFF93C5FD))
                  : (isDark
                      ? const Color(0xFFF59E0B)
                      : const Color(0xFFFCD34D));
              final fg = areAllRevealed
                  ? (isDark
                      ? const Color(0xFF93C5FD)
                      : const Color(0xFF1D4ED8))
                  : (isDark
                      ? const Color(0xFFFBBF24)
                      : const Color(0xFFB45309));
              final label = areAllRevealed
                  ? l10n.studyTapeHideAll
                  : l10n.studyTapeShowAll;

              return Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Tooltip(
                  message: label,
                  child: InkWell(
                    key: const Key('page_toggle_all_tape_button'),
                    onTap: page.toggleAllStudyTapes,
                    borderRadius: BorderRadius.circular(10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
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
                            size: 15,
                            color: fg,
                          ),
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
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ToolbarReadOnlyPill(
          key: const Key('toolbar_read_only_button'),
          readOnlyMode: readOnlyMode,
          isDark: isDark,
          chipBg: chipBg,
          barBorder: barBorder,
          fgMuted: fgMuted,
          onTap: onToggleReadOnly,
        ),
        const SizedBox(width: 3),
        ToolbarIconAction(
          key: const Key('toolbar_tuning_button'),
          icon: Icons.tune_rounded,
          tooltip: l10n.toolbarTuningTooltip,
          active: isTuningOpen,
          isDark: isDark,
          onTap: onToggleTuning,
        ),
        if (onShowShortcuts != null &&
            isDesktopShortcutPlatform(Theme.of(context).platform)) ...[
          const SizedBox(width: 2),
          ToolbarIconAction(
            key: const Key('toolbar_shortcuts_button'),
            icon: Icons.help_outline_rounded,
            tooltip: l10n.toolbarShortcutsTooltip,
            isDark: isDark,
            onTap: onShowShortcuts!,
          ),
        ],
      ],
    );
  }
}
