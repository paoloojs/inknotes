// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../state/zoombox_controller.dart';

/// Localized user-visible labels and tooltips for `ZoomboxPanel`.
final class ZoomboxPanelLabels {
  const ZoomboxPanelLabels({
    required this.title,
    required this.moveLeftTooltip,
    required this.moveRightTooltip,
    required this.carriageReturnTooltip,
    required this.autoAdvanceTooltip,
    required this.autoAdvanceLabel,
    required this.zoomOutTooltip,
    required this.zoomInTooltip,
    required this.closeTooltip,
  });

  final String title;
  final String moveLeftTooltip;
  final String moveRightTooltip;
  final String carriageReturnTooltip;
  final String autoAdvanceTooltip;
  final String autoAdvanceLabel;
  final String zoomOutTooltip;
  final String zoomInTooltip;
  final String closeTooltip;
}

/// Top navigation and magnification control strip for `ZoomboxPanel`.
class ZoomboxPanelHeader extends StatelessWidget {
  const ZoomboxPanelHeader({
    super.key,
    required this.controller,
    required this.labels,
    required this.accentColor,
    required this.onCancelAutoAdvance,
    required this.onClose,
  });

  final ZoomboxController controller;
  final ZoomboxPanelLabels labels;
  final Color accentColor;
  final VoidCallback onCancelAutoAdvance;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.10);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final ctrl = controller;
        final autoAdvanceOn = ctrl.autoAdvanceEnabled;
        final magLabel = '${ctrl.magnification.toStringAsFixed(1)}×';

        return Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(
              alpha: isDark ? 0.65 : 0.85,
            ),
            border: Border(bottom: BorderSide(color: dividerColor)),
          ),
          child: Row(
            children: [
              Icon(Icons.zoom_in_rounded, size: 16, color: colorScheme.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  labels.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  magLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_left'),
                          icon: Icons.chevron_left_rounded,
                          tooltip: labels.moveLeftTooltip,
                          onTap: () {
                            onCancelAutoAdvance();
                            ctrl.advanceLeft();
                          },
                        ),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_right'),
                          icon: Icons.chevron_right_rounded,
                          tooltip: labels.moveRightTooltip,
                          onTap: () {
                            onCancelAutoAdvance();
                            ctrl.advanceRight();
                          },
                        ),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_return'),
                          icon: Icons.keyboard_return_rounded,
                          tooltip: labels.carriageReturnTooltip,
                          onTap: () {
                            onCancelAutoAdvance();
                            ctrl.carriageReturn();
                          },
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: labels.autoAdvanceTooltip,
                          child: InkWell(
                            key: const Key('zoombox_btn_auto_advance'),
                            onTap: () {
                              onCancelAutoAdvance();
                              ctrl.toggleAutoAdvance();
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: autoAdvanceOn
                                    ? accentColor.withValues(alpha: 0.18)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: autoAdvanceOn
                                      ? accentColor
                                      : dividerColor,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.fast_forward_rounded,
                                    size: 14,
                                    color: autoAdvanceOn
                                        ? accentColor
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    labels.autoAdvanceLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: autoAdvanceOn
                                          ? accentColor
                                          : colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_zoom_out'),
                          icon: Icons.remove_rounded,
                          tooltip: labels.zoomOutTooltip,
                          onTap: ctrl.zoomOut,
                        ),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_zoom_in'),
                          icon: Icons.add_rounded,
                          tooltip: labels.zoomInTooltip,
                          onTap: ctrl.zoomIn,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _ZoomboxIconButton(
                key: const Key('zoombox_btn_close'),
                icon: Icons.close_rounded,
                tooltip: labels.closeTooltip,
                onTap: onClose,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ZoomboxIconButton extends StatelessWidget {
  const _ZoomboxIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            icon,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
