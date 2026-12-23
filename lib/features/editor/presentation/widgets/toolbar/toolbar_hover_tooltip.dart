// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../shared/platform/desktop_shortcut_platform.dart';

/// Touch-safe tooltip wrapper for InkNotes toolbar and HUD controls.
///
/// Uses [TooltipTriggerMode.longPress] with a deliberate hover delay so tooltips
/// appear only on intentional mouse/stylus hover or sustained long-press, and
/// never fire accidentally during quick touch taps or horizontal swipes.
class ToolbarHoverTooltip extends StatelessWidget {
  const ToolbarHoverTooltip({
    super.key,
    required this.message,
    required this.child,
    this.preferBelow = true,
    this.excludeFromSemantics = false,
    this.formatShortcuts = true,
  });

  static const Duration hoverWaitDuration = Duration(milliseconds: 550);
  static const Duration visibleDuration = Duration(milliseconds: 1500);

  final String message;
  final Widget child;
  final bool preferBelow;
  final bool excludeFromSemantics;
  final bool formatShortcuts;

  @override
  Widget build(BuildContext context) {
    final effectiveMessage = formatShortcuts
        ? formatPlatformTooltip(message, Theme.of(context).platform)
        : message;
    return Tooltip(
      message: effectiveMessage,
      triggerMode: TooltipTriggerMode.longPress,
      waitDuration: hoverWaitDuration,
      showDuration: visibleDuration,
      enableFeedback: false,
      preferBelow: preferBelow,
      excludeFromSemantics: excludeFromSemantics,
      child: child,
    );
  }
}
