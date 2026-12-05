import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../toolbar_action_buttons.dart';

/// Fixed right zone of the floating editor toolbar: optional whiteboard
/// Fit-to-Content & Minimap toggles, Read-Only mode toggle, Tuning/Settings
/// popover trigger, and Keyboard Shortcuts Help trigger.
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
    this.onShowShortcuts,
    this.isWhiteboard = false,
    this.isMinimapVisible = false,
    this.onFitToContent,
    this.onToggleMinimap,
  });

  final bool readOnlyMode;
  final bool isTuningOpen;
  final bool isDark;
  final Color chipBg;
  final Color barBorder;
  final Color fgMuted;
  final VoidCallback onToggleReadOnly;
  final VoidCallback onToggleTuning;
  final VoidCallback? onShowShortcuts;
  final bool isWhiteboard;
  final bool isMinimapVisible;
  final VoidCallback? onFitToContent;
  final VoidCallback? onToggleMinimap;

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
        ],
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
        if (onShowShortcuts != null) ...[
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
