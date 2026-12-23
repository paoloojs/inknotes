// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../state/page_layout_mode.dart';
import 'toolbar_hover_tooltip.dart';

/// Compact vertical hairline divider sized from responsive layout metrics.
class CompactToolbarDivider extends StatelessWidget {
  const CompactToolbarDivider({
    super.key,
    required this.isDark,
    this.horizontalMargin = 4.0,
  });

  final bool isDark;
  final double horizontalMargin;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 20,
      margin: EdgeInsets.symmetric(horizontal: horizontalMargin),
      color: isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0),
    );
  }
}

/// Compact icon-first toolbar button with `40 dp` touch height, optional
/// active highlight, optional bottom color micro-bar, and touch-safe tooltips.
class CompactToolbarIconButton extends StatelessWidget {
  const CompactToolbarIconButton({
    super.key,
    required this.tooltip,
    required this.isDark,
    required this.onTap,
    this.icon,
    this.iconWidget,
    this.semanticLabel,
    this.width = 40.0,
    this.height = 40.0,
    this.iconSize = 19.0,
    this.selected = false,
    this.isPopoverOpen = false,
    this.enabled = true,
    this.indicatorColor,
    this.activeFillColor,
    this.activeForegroundColor,
    this.subtleActiveFill = false,
    this.showCornerChevron = false,
    this.tooltipPreferBelow = true,
  }) : assert(icon != null || iconWidget != null);

  final String tooltip;
  final bool isDark;
  final VoidCallback? onTap;
  final IconData? icon;
  final Widget? iconWidget;
  final String? semanticLabel;
  final double width;
  final double height;
  final double iconSize;
  final bool selected;
  final bool isPopoverOpen;
  final bool enabled;
  final Color? indicatorColor;
  final Color? activeFillColor;
  final Color? activeForegroundColor;
  final bool subtleActiveFill;
  final bool showCornerChevron;
  final bool tooltipPreferBelow;

  @override
  Widget build(BuildContext context) {
    final effectiveTooltip = formatPlatformTooltip(
      tooltip,
      Theme.of(context).platform,
    );
    final effectiveLabel = semanticLabel ?? effectiveTooltip;

    final fgDefault = isDark
        ? const Color(0xFFE2E8F0)
        : const Color(0xFF1E293B);
    final fgDisabled = isDark
        ? const Color(0xFF475569)
        : const Color(0xFFCBD5E1);
    final subtleBg = isDark ? const Color(0xFF283347) : const Color(0xFFE2E8F0);
    final primaryBg = activeFillColor ?? const Color(0xFF2563EB);

    final bg = !selected
        ? Colors.transparent
        : (subtleActiveFill ? subtleBg : primaryBg);
    final fg = !enabled
        ? fgDisabled
        : (selected
              ? (activeForegroundColor ??
                    (subtleActiveFill ? fgDefault : Colors.white))
              : fgDefault);

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: enabled,
      label: effectiveLabel,
      tooltip: effectiveTooltip,
      onTap: enabled ? onTap : null,
      excludeSemantics: true,
      child: ToolbarHoverTooltip(
        message: effectiveTooltip,
        formatShortcuts: false,
        preferBelow: tooltipPreferBelow,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
                border: isPopoverOpen
                    ? Border.all(color: const Color(0xFF60A5FA), width: 1.3)
                    : null,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: indicatorColor != null ? 4.0 : 0.0,
                    ),
                    child: iconWidget ?? Icon(icon, size: iconSize, color: fg),
                  ),
                  if (indicatorColor != null)
                    Positioned(
                      bottom: 5,
                      child: Container(
                        width: 16,
                        height: 3.2,
                        decoration: BoxDecoration(
                          color: indicatorColor,
                          borderRadius: BorderRadius.circular(2),
                          border: Border.all(
                            color: selected
                                ? Colors.white.withValues(alpha: 0.75)
                                : (isDark
                                      ? Colors.white.withValues(alpha: 0.25)
                                      : Colors.black.withValues(alpha: 0.16)),
                            width: 0.6,
                          ),
                        ),
                      ),
                    ),
                  if (showCornerChevron)
                    Positioned(
                      right: 2,
                      bottom: 2,
                      child: Icon(
                        isPopoverOpen
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 11,
                        color: selected
                            ? fg.withValues(alpha: 0.92)
                            : (isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B)),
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
}

/// Compact icon-only Palm Rejection toggle (`36–40 dp`, green ON / grey OFF).
class CompactPalmRejectButton extends StatelessWidget {
  const CompactPalmRejectButton({
    super.key,
    required this.rejectTouchForDrawing,
    required this.isDark,
    required this.onTap,
    this.width = 38.0,
    this.height = 40.0,
  });

  final bool rejectTouchForDrawing;
  final bool isDark;
  final VoidCallback onTap;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final label = rejectTouchForDrawing
        ? l10n.toolbarPalmRejectOnLabel
        : l10n.toolbarPalmRejectOffLabel;
    final tooltip = rejectTouchForDrawing
        ? l10n.toolbarPalmRejectOnTooltip
        : l10n.toolbarPalmRejectOffTooltip;
    final bg = rejectTouchForDrawing
        ? (isDark ? const Color(0xFF143828) : const Color(0xFFDCFCE7))
        : (isDark ? const Color(0xFF222B3B) : const Color(0xFFF1F5F9));
    final border = rejectTouchForDrawing
        ? (isDark ? const Color(0xFF22C55E) : const Color(0xFF86EFAC))
        : (isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0));
    final fg = rejectTouchForDrawing
        ? (isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D))
        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));

    return Semantics(
      container: true,
      button: true,
      selected: rejectTouchForDrawing,
      enabled: true,
      label: label,
      tooltip: tooltip,
      onTap: onTap,
      excludeSemantics: true,
      child: ToolbarHoverTooltip(
        message: tooltip,
        formatShortcuts: false,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: border),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    rejectTouchForDrawing
                        ? Icons.pan_tool_alt_rounded
                        : Icons.touch_app_rounded,
                    size: 18,
                    color: fg,
                  ),
                  Positioned(
                    right: 5,
                    top: 5,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: rejectTouchForDrawing
                            ? const Color(0xFF22C55E)
                            : (isDark
                                  ? const Color(0xFF64748B)
                                  : const Color(0xFF94A3B8)),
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
}

/// Compact `1/N` (or `1–2 / N`) Go-to-Page chip shared between the top bar
/// (Landscape) and the bottom HUD pill next to zoom (Portrait).
class CompactPageIndicatorChip extends StatelessWidget {
  const CompactPageIndicatorChip({
    super.key,
    required this.currentPageIndex,
    required this.pageCount,
    required this.effectiveLayoutMode,
    required this.isBookmarked,
    required this.isDark,
    this.onTap,
    this.asFloatingPill = false,
  });

  final int currentPageIndex;
  final int pageCount;
  final EditorPageLayoutMode effectiveLayoutMode;
  final bool isBookmarked;
  final bool isDark;
  final VoidCallback? onTap;
  final bool asFloatingPill;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tooltip = formatPlatformTooltip(
      l10n.toolbarGoToPageTooltip,
      Theme.of(context).platform,
    );
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final labelText = PageSpreadLayout.formatPageRangeLabel(
      currentPageIndex: currentPageIndex,
      pageCount: pageCount,
      mode: effectiveLayoutMode,
    );

    final inner = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(asFloatingPill ? 20 : 8),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: asFloatingPill ? 10 : 6,
          vertical: asFloatingPill ? 7 : 8,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isBookmarked) ...[
              const Icon(
                Icons.bookmark_rounded,
                size: 13,
                color: Color(0xFFF59E0B),
              ),
              const SizedBox(width: 2),
            ],
            Text(
              labelText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );

    final decorated = asFloatingPill
        ? Material(
            color: (isDark ? const Color(0xFF181F2B) : Colors.white).withValues(
              alpha: 0.94,
            ),
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: isDark
                    ? const Color(0xFF2B3548)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: inner,
          )
        : Material(color: Colors.transparent, child: inner);

    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      label: '$tooltip $labelText',
      tooltip: tooltip,
      onTap: onTap,
      excludeSemantics: true,
      child: ToolbarHoverTooltip(
        message: tooltip,
        formatShortcuts: false,
        preferBelow: !asFloatingPill,
        child: decorated,
      ),
    );
  }
}
