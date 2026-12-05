import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../toolbar_action_buttons.dart';

/// Fixed right zone of the floating editor toolbar: Read-Only mode toggle and
/// Tuning/Settings popover trigger.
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
  });

  final bool readOnlyMode;
  final bool isTuningOpen;
  final bool isDark;
  final Color chipBg;
  final Color barBorder;
  final Color fgMuted;
  final VoidCallback onToggleReadOnly;
  final VoidCallback onToggleTuning;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Row(
      key: const Key('toolbar_right_zone'),
      mainAxisSize: MainAxisSize.min,
      children: [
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
      ],
    );
  }
}
