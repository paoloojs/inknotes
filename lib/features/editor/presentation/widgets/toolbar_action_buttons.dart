import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/notebook_editor_controller.dart';

/// Material icon representing a [PaperTemplate].
IconData paperTemplateIcon(PaperTemplate t) => switch (t) {
      PaperTemplate.blank => Icons.crop_portrait_rounded,
      PaperTemplate.lined => Icons.format_align_justify_rounded,
      PaperTemplate.linedWide => Icons.view_headline_rounded,
      PaperTemplate.grid => Icons.grid_4x4_rounded,
      PaperTemplate.gridSmall => Icons.grid_on_rounded,
      PaperTemplate.dotted => Icons.blur_on_rounded,
      PaperTemplate.hexagonal => Icons.hexagon_outlined,
      PaperTemplate.engineeringGrid => Icons.grid_3x3_rounded,
      PaperTemplate.isometric => Icons.change_history_rounded,
      PaperTemplate.cornell => Icons.view_quilt_outlined,
    };

/// Icon representing a pen writing instrument mode.
IconData penModeIcon(EditorActiveMode mode) => switch (mode) {
      EditorActiveMode.ballpoint => Icons.edit_rounded,
      EditorActiveMode.fountainPen => Icons.draw_rounded,
      EditorActiveMode.brushPen => Icons.brush_rounded,
      EditorActiveMode.pencil => Icons.create_outlined,
      _ => Icons.draw_rounded,
    };

/// Compact labeled pill button for selecting a tool in the floating toolbar.
class ToolbarToolButton extends StatelessWidget {
  const ToolbarToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1.5),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFF2563EB) : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: selected ? Colors.white : fg,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dropdown tool pill button with expandable chevron (used by Pen, Eraser & Shapes).
class ToolbarDropdownToolButton extends StatelessWidget {
  const ToolbarDropdownToolButton({
    super.key,
    required this.tooltip,
    this.icon,
    this.iconWidget,
    required this.label,
    required this.selected,
    required this.isPopoverOpen,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onTap,
    this.horizontalPadding = 8,
    this.fontWeight = FontWeight.w700,
  }) : assert(icon != null || iconWidget != null);

  final String tooltip;
  final IconData? icon;
  final Widget? iconWidget;
  final String label;
  final bool selected;
  final bool isPopoverOpen;
  final Color fgPrimary;
  final Color fgMuted;
  final VoidCallback onTap;
  final double horizontalPadding;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final effectiveTooltip = formatPlatformTooltip(
      tooltip,
      Theme.of(context).platform,
    );
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: true,
      label: label,
      tooltip: effectiveTooltip,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: effectiveTooltip,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.5),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 5,
              ),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFF2563EB) : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                border: isPopoverOpen
                    ? Border.all(color: const Color(0xFF60A5FA))
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (iconWidget != null)
                    iconWidget!
                  else
                    Icon(
                      icon,
                      size: 15,
                      color: selected ? Colors.white : fgPrimary,
                    ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: fontWeight,
                      color: selected ? Colors.white : fgPrimary,
                    ),
                  ),
                  const SizedBox(width: 1),
                  Icon(
                    isPopoverOpen
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 15,
                    color: selected
                        ? Colors.white.withValues(alpha: 0.9)
                        : fgMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact square icon action button for the editor toolbar.
class ToolbarIconAction extends StatelessWidget {
  const ToolbarIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.isDark,
    this.enabled = true,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isDark;
  final bool enabled;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final activeBg =
        isDark ? const Color(0xFF283347) : const Color(0xFFE2E8F0);
    final enabledFg =
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
    final disabledFg =
        isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
    final effectiveTooltip = formatPlatformTooltip(
      tooltip,
      Theme.of(context).platform,
    );

    return Semantics(
      container: true,
      button: true,
      selected: active,
      enabled: enabled,
      label: effectiveTooltip,
      tooltip: effectiveTooltip,
      onTap: enabled ? onTap : null,
      excludeSemantics: true,
      child: Tooltip(
        message: effectiveTooltip,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(5.5),
            decoration: BoxDecoration(
              color: active ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              icon,
              size: 17,
              color: enabled ? enabledFg : disabledFg,
            ),
          ),
        ),
      ),
    );
  }
}

/// Palm rejection toggle status pill.
class ToolbarPalmRejectionPill extends StatelessWidget {
  const ToolbarPalmRejectionPill({
    super.key,
    required this.rejectTouchForDrawing,
    required this.isDark,
    required this.chipBg,
    required this.barBorder,
    required this.fgMuted,
    required this.onTap,
  });

  final bool rejectTouchForDrawing;
  final bool isDark;
  final Color chipBg;
  final Color barBorder;
  final Color fgMuted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final pillLabel = rejectTouchForDrawing
        ? l10n.toolbarPalmRejectOnLabel
        : l10n.toolbarPalmRejectOffLabel;
    final pillTooltip = rejectTouchForDrawing
        ? l10n.toolbarPalmRejectOnTooltip
        : l10n.toolbarPalmRejectOffTooltip;
    return Semantics(
      container: true,
      button: true,
      selected: rejectTouchForDrawing,
      enabled: true,
      label: pillLabel,
      tooltip: pillTooltip,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: pillTooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: rejectTouchForDrawing
                  ? (isDark
                      ? const Color(0xFF143828)
                      : const Color(0xFFDCFCE7))
                  : chipBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: rejectTouchForDrawing
                    ? (isDark
                        ? const Color(0xFF22C55E)
                        : const Color(0xFF86EFAC))
                    : barBorder,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  rejectTouchForDrawing
                      ? Icons.pan_tool_alt_rounded
                      : Icons.touch_app_rounded,
                  size: 16,
                  color: rejectTouchForDrawing
                      ? (isDark
                          ? const Color(0xFF4ADE80)
                          : const Color(0xFF15803D))
                      : fgMuted,
                ),
                const SizedBox(width: 5),
                Text(
                  pillLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: rejectTouchForDrawing
                        ? (isDark
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF15803D))
                        : fgMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Vertical hairline separator inside the horizontal toolbar strip.
class ToolbarDivider extends StatelessWidget {
  const ToolbarDivider({super.key, required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      color: isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0),
    );
  }
}

/// Icon + label row for toolbar popup menus.
class ToolbarMenuRow extends StatelessWidget {
  const ToolbarMenuRow({
    super.key,
    required this.icon,
    required this.label,
    this.color,
  });

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: color),
        ),
      ],
    );
  }
}

/// Independent toolbar pen button (`Pen 1` / `Pen 2` / `Pen 3`) showing the
/// slot's pen instrument icon, color dot (or adaptive split ink dot), localized
/// title, and expandable options chevron when active.
class ToolbarPenSlotButton extends StatelessWidget {
  const ToolbarPenSlotButton({
    super.key,
    required this.slotNumber,
    required this.slot,
    required this.selected,
    required this.isDark,
    required this.onTap,
    this.isPopoverOpen = false,
  });

  final int slotNumber;
  final PenSlotConfig slot;
  final bool selected;
  final bool isPopoverOpen;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final fg = isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
    final borderColor = selected
        ? (isPopoverOpen ? const Color(0xFF93C5FD) : const Color(0xFF2563EB))
        : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1));

    final dotDecoration = slot.colorFollowsTheme
        ? BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: [0.5, 0.5],
              colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
            ),
            border: Border.all(
              color: selected
                  ? Colors.white70
                  : (isDark ? Colors.white38 : Colors.black26),
              width: 1.0,
            ),
          )
        : BoxDecoration(
            shape: BoxShape.circle,
            color: Color(slot.colorArgb),
            border: Border.all(
              color: selected
                  ? Colors.white70
                  : (isDark ? Colors.white30 : Colors.black12),
              width: 1.0,
            ),
          );

    final penLabel =
        '${l10n.penSlotTitle(slotNumber)} — ${localizedPenLabel(l10n, slot.penMode)}';

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: true,
      label: penLabel,
      tooltip: penLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: penLabel,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.5),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 5),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFF2563EB) : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: borderColor,
                  width: selected ? 1.4 : 1.0,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    penModeIcon(slot.penMode),
                    size: 14.5,
                    color: selected ? Colors.white : fg,
                  ),
                  const SizedBox(width: 3.5),
                  Container(
                    width: 9,
                    height: 9,
                    decoration: dotDecoration,
                  ),
                  const SizedBox(width: 3.5),
                  Text(
                    '$slotNumber',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? Colors.white : fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 1),
                    Icon(
                      isPopoverOpen
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 14,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clear toggle pill for Read-Only Mode (safe scroll & zoom without accidental
/// writing, erasing, lasso, or object edits).
class ToolbarReadOnlyPill extends StatelessWidget {
  const ToolbarReadOnlyPill({
    super.key,
    required this.readOnlyMode,
    required this.isDark,
    required this.chipBg,
    required this.barBorder,
    required this.fgMuted,
    required this.onTap,
  });

  final bool readOnlyMode;
  final bool isDark;
  final Color chipBg;
  final Color barBorder;
  final Color fgMuted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeBg =
        isDark ? const Color(0xFF422006) : const Color(0xFFFEF3C7);
    final activeBorder =
        isDark ? const Color(0xFFF59E0B) : const Color(0xFFFCD34D);
    final activeFg =
        isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

    final readOnlyTooltip = readOnlyMode
        ? l10n.toolbarReadOnlyOnTooltip
        : l10n.toolbarReadOnlyOffTooltip;

    return Semantics(
      container: true,
      button: true,
      selected: readOnlyMode,
      enabled: true,
      label: l10n.toolbarReadOnlyLabel,
      tooltip: readOnlyTooltip,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: readOnlyTooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.symmetric(
              horizontal: readOnlyMode ? 9 : 7,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: readOnlyMode ? activeBg : chipBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: readOnlyMode ? activeBorder : barBorder,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  readOnlyMode
                      ? Icons.menu_book_rounded
                      : Icons.menu_book_outlined,
                  size: 16,
                  color: readOnlyMode ? activeFg : fgMuted,
                ),
                if (readOnlyMode) ...[
                  const SizedBox(width: 5),
                  Text(
                    l10n.toolbarReadOnlyLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: activeFg,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Discreet fixed-size micro-indicator showing live debounced autosave status
/// (`Saving…` / `Saved` / clickable `Error + Retry`) driven by its own
/// [ValueListenable] so it never rebuilds the canvas or triggers layout reflow
/// during normal `idle` / `saving` / `saved` transitions.
class ToolbarSaveStatusBadge extends StatelessWidget {
  const ToolbarSaveStatusBadge({
    super.key,
    required this.saveStatus,
    required this.isDark,
    this.onRetry,
  });

  static const double fixedWidth = 112.0;
  static const double fixedHeight = 28.0;

  final ValueListenable<NotebookSaveStatus> saveStatus;
  final bool isDark;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final savingColor =
        isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
    final savedColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final pillBg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.90);
    final pillBorder =
        isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final errorBg = isDark
        ? const Color(0xFF3F161B).withValues(alpha: 0.96)
        : const Color(0xFFFEF2F2).withValues(alpha: 0.96);
    final errorBorder =
        isDark ? const Color(0xFFEF4444) : const Color(0xFFFCA5A5);
    final errorFg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C);
    final retryBg = isDark ? const Color(0xFF7F1D1D) : const Color(0xFFFEE2E2);

    return ValueListenableBuilder<NotebookSaveStatus>(
      valueListenable: saveStatus,
      builder: (context, status, _) {
        if (status == NotebookSaveStatus.error) {
          return ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: fixedWidth,
              minHeight: fixedHeight,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1.0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onRetry,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    key: const Key('editor_save_error_badge'),
                    height: fixedHeight,
                    padding: const EdgeInsets.only(left: 9, right: 4),
                    decoration: BoxDecoration(
                      color: errorBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: errorBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 14,
                          color: errorFg,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          l10n.saveStatusFailed,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: errorFg,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Semantics(
                          container: true,
                          button: true,
                          enabled: onRetry != null,
                          label: l10n.saveStatusRetry,
                          onTap: onRetry,
                          excludeSemantics: true,
                          child: InkWell(
                            key: const Key('editor_save_retry_button'),
                            onTap: onRetry,
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: retryBg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                l10n.saveStatusRetry,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: errorFg,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final isIdle = status == NotebookSaveStatus.idle;
        final isSaving = status == NotebookSaveStatus.saving;
        final color = isSaving ? savingColor : savedColor;

        return SizedBox(
          width: fixedWidth,
          height: fixedHeight,
          child: AnimatedOpacity(
            opacity: isIdle ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 160),
            child: isIdle
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.centerLeft,
                    child: Semantics(
                      liveRegion: true,
                      label: isSaving
                          ? l10n.saveStatusSaving
                          : l10n.saveStatusSaved,
                      excludeSemantics: true,
                      child: Container(
                        height: fixedHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: pillBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSaving)
                              SizedBox(
                                width: 11,
                                height: 11,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: color,
                                ),
                              )
                            else
                              Icon(
                                Icons.cloud_done_outlined,
                                size: 14,
                                color: color,
                              ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                isSaving
                                    ? l10n.saveStatusSaving
                                    : l10n.saveStatusSaved,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: color,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
