// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/viewport_controller.dart';
import 'toolbar/toolbar_hover_tooltip.dart';

/// Compact bottom-right floating zoom control pill displaying current zoom
/// percentage with zoom-out, reset-in-place, zoom-in, zoom-lock, and fit-page
/// actions driven directly by [zoomNotifier].
class FloatingZoomPill extends StatelessWidget {
  const FloatingZoomPill({
    super.key,
    required this.zoomNotifier,
    required this.isZoomLocked,
    required this.onToggleLockZoom,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onResetZoomInPlace,
    required this.onFitPage,
    this.minScale = ViewportController.minScale,
  });

  final ValueNotifier<double> zoomNotifier;
  final bool isZoomLocked;
  final VoidCallback onToggleLockZoom;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onResetZoomInPlace;
  final VoidCallback onFitPage;
  final double minScale;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.94);
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final fgDisabled = isDark
        ? const Color(0xFF475569)
        : const Color(0xFFCBD5E1);
    final lockActiveColor = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);

    return ValueListenableBuilder<double>(
      valueListenable: zoomNotifier,
      builder: (context, zoom, _) {
        final percent = (zoom * 100).round();
        final canZoomOut = !isZoomLocked && zoom > minScale + 0.01;
        final canZoomIn =
            !isZoomLocked && zoom < ViewportController.maxScale - 0.01;

        return Material(
          key: const Key('floating_zoom_pill'),
          color: bg,
          elevation: 6,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ZoomPillIconButton(
                key: const Key('zoom_out_button'),
                icon: Icons.remove_rounded,
                tooltip: l10n.zoomOutTooltip,
                color: canZoomOut ? fg : fgDisabled,
                onTap: canZoomOut ? onZoomOut : null,
              ),
              ToolbarHoverTooltip(
                message: isZoomLocked
                    ? l10n.zoomUnlockTooltip
                    : l10n.zoomResetInPlaceTooltip,
                preferBelow: false,
                child: InkWell(
                  key: const Key('zoom_percentage_button'),
                  onTap: isZoomLocked ? onToggleLockZoom : onResetZoomInPlace,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 7,
                    ),
                    child: Text(
                      '$percent%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isZoomLocked ? lockActiveColor : fg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              _ZoomPillIconButton(
                key: const Key('zoom_in_button'),
                icon: Icons.add_rounded,
                tooltip: l10n.zoomInTooltip,
                color: canZoomIn ? fg : fgDisabled,
                onTap: canZoomIn ? onZoomIn : null,
              ),
              Container(width: 1, height: 16, color: border),
              _ZoomPillIconButton(
                key: const Key('zoom_lock_button'),
                icon: isZoomLocked
                    ? Icons.lock_rounded
                    : Icons.lock_open_rounded,
                tooltip: isZoomLocked
                    ? l10n.zoomUnlockTooltip
                    : l10n.zoomLockTooltip,
                color: isZoomLocked ? lockActiveColor : fg,
                onTap: onToggleLockZoom,
              ),
              _ZoomPillIconButton(
                key: const Key('zoom_fit_button'),
                icon: Icons.fit_screen_rounded,
                tooltip: l10n.zoomFitPageTooltip,
                color: fg,
                onTap: onFitPage,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ZoomPillIconButton extends StatelessWidget {
  const _ZoomPillIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ToolbarHoverTooltip(
      message: tooltip,
      preferBelow: false,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Icon(icon, size: 16, color: color),
        ),
      ),
    );
  }
}
