// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/editor_tool_state.dart';
import '../toolbar_action_buttons.dart';
import 'toolbar_hover_tooltip.dart';

/// Compact colored nib button for a quick pen slot (`1` / `2` / `3`).
class CompactPenSlotButton extends StatelessWidget {
  const CompactPenSlotButton({
    super.key,
    required this.slotNumber,
    required this.slot,
    required this.selected,
    required this.isPopoverOpen,
    required this.isDark,
    required this.onTap,
    this.enabled = true,
    this.width = 40.0,
    this.height = 40.0,
  });

  final int slotNumber;
  final PenSlotConfig slot;
  final bool selected;
  final bool isPopoverOpen;
  final bool isDark;
  final VoidCallback onTap;
  final bool enabled;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final fg = !enabled
        ? (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1))
        : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B));
    final penLabel =
        '${l10n.penSlotTitle(slotNumber)} — ${localizedPenLabel(l10n, slot.penMode)}';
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

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: enabled,
      label: penLabel,
      tooltip: penLabel,
      onTap: enabled ? onTap : null,
      excludeSemantics: true,
      child: ToolbarHoverTooltip(
        message: penLabel,
        formatShortcuts: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.0),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: enabled ? onTap : null,
              borderRadius: BorderRadius.circular(10),
              child: Opacity(
                opacity: enabled ? 1.0 : 0.48,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: width,
                  height: height,
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFF2563EB)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: borderColor,
                      width: selected ? 1.4 : 1.0,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        penModeIcon(slot.penMode),
                        size: 15,
                        color: selected ? Colors.white : fg,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: dotDecoration,
                          ),
                          const SizedBox(width: 2.5),
                          Text(
                            '$slotNumber',
                            style: TextStyle(
                              fontSize: 9.5,
                              height: 1.0,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w700,
                              color: selected ? Colors.white : fg,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Portrait-only quick `1 / 2 / 3` pen slot switcher placed right beside the
/// active pen slot so users can cycle pen slots in 1 tap without opening the
/// full pen popover.
class CompactPenQuickSwitcher extends StatelessWidget {
  const CompactPenQuickSwitcher({
    super.key,
    required this.penSlots,
    required this.activeSlotIndex,
    required this.isDark,
    required this.onCycleSlot,
    this.enabled = true,
    this.width = 22.0,
    this.height = 40.0,
  });

  final List<PenSlotConfig> penSlots;
  final int activeSlotIndex;
  final bool isDark;
  final VoidCallback onCycleSlot;
  final bool enabled;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tooltip = l10n.toolbarPenQuickSwitchTooltip;
    final bg = isDark ? const Color(0xFF222B3B) : const Color(0xFFF1F5F9);
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);

    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: tooltip,
      tooltip: tooltip,
      onTap: enabled ? onCycleSlot : null,
      excludeSemantics: true,
      child: ToolbarHoverTooltip(
        message: tooltip,
        formatShortcuts: false,
        child: Padding(
          padding: const EdgeInsets.only(right: 2),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: enabled ? onCycleSlot : null,
              borderRadius: BorderRadius.circular(8),
              child: Opacity(
                opacity: enabled ? 1.0 : 0.45,
                child: Container(
                  width: width,
                  height: height,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < penSlots.length; i++) ...[
                        if (i > 0) const SizedBox(height: 3.5),
                        _SlotMiniDot(
                          slot: penSlots[i],
                          active: i == activeSlotIndex,
                          isDark: isDark,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SlotMiniDot extends StatelessWidget {
  const _SlotMiniDot({
    required this.slot,
    required this.active,
    required this.isDark,
  });

  final PenSlotConfig slot;
  final bool active;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final size = active ? 8.0 : 5.5;
    final ring = active
        ? const Color(0xFF2563EB)
        : (isDark ? Colors.white30 : Colors.black26);
    return Container(
      width: size,
      height: size,
      decoration: slot.colorFollowsTheme
          ? BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: [0.5, 0.5],
                colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
              ),
              border: Border.all(color: ring, width: active ? 1.5 : 0.7),
            )
          : BoxDecoration(
              shape: BoxShape.circle,
              color: Color(slot.colorArgb),
              border: Border.all(color: ring, width: active ? 1.5 : 0.7),
            ),
    );
  }
}

/// Sticky "Sheet & Study" hub split button:
/// - main button shows the active or last-used study tool (1 tap activates it;
///   2nd tap when already active opens the hub chooser),
/// - micro-chevron trigger always opens the hub chooser popover.
class CompactStudyHubButton extends StatelessWidget {
  const CompactStudyHubButton({
    super.key,
    required this.displayedTool,
    required this.isToolActive,
    required this.isChooserOpen,
    required this.isDark,
    required this.enabled,
    required this.onPrimaryTap,
    required this.onChevronTap,
    this.primaryWidth = 36.0,
    this.chevronWidth = 14.0,
    this.height = 40.0,
    this.iconSize = 19.0,
  });

  final StudyHubTool displayedTool;
  final bool isToolActive;
  final bool isChooserOpen;
  final bool isDark;
  final bool enabled;
  final VoidCallback onPrimaryTap;
  final VoidCallback onChevronTap;
  final double primaryWidth;
  final double chevronWidth;
  final double height;
  final double iconSize;

  static IconData iconFor(StudyHubTool tool) => switch (tool) {
    StudyHubTool.geometry => Icons.straighten_rounded,
    StudyHubTool.insertSpace => Icons.expand_rounded,
    StudyHubTool.studyTape => Icons.visibility_off_outlined,
    StudyHubTool.laser => Icons.flare_rounded,
  };

  static String labelFor(AppLocalizations l10n, StudyHubTool tool) =>
      switch (tool) {
        StudyHubTool.geometry => l10n.toolbarGeometryTools,
        StudyHubTool.insertSpace => l10n.toolbarInsertSpace,
        StudyHubTool.studyTape => l10n.toolbarStudyTape,
        StudyHubTool.laser => l10n.toolbarLaser,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final toolLabel = labelFor(l10n, displayedTool);
    final primaryTooltip = l10n.toolbarStudyHubTooltip(toolLabel);
    final chooserTooltip = l10n.toolbarStudyHubChooserTooltip;

    final fgDefault = isDark
        ? const Color(0xFFE2E8F0)
        : const Color(0xFF1E293B);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final fgDisabled = isDark
        ? const Color(0xFF475569)
        : const Color(0xFFCBD5E1);
    final bg = isToolActive
        ? const Color(0xFF2563EB)
        : (isChooserOpen
              ? (isDark ? const Color(0xFF283347) : const Color(0xFFE2E8F0))
              : Colors.transparent);
    final fg = !enabled
        ? fgDisabled
        : (isToolActive ? Colors.white : fgDefault);
    final border = isChooserOpen
        ? const Color(0xFF60A5FA)
        : (isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0));

    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: height,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isToolActive && !isChooserOpen
              ? const Color(0xFF2563EB)
              : border,
          width: isChooserOpen ? 1.3 : 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            container: true,
            button: true,
            selected: isToolActive,
            enabled: enabled,
            label: toolLabel,
            tooltip: primaryTooltip,
            onTap: enabled ? onPrimaryTap : null,
            excludeSemantics: true,
            child: ToolbarHoverTooltip(
              message: primaryTooltip,
              formatShortcuts: false,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const Key('toolbar_study_hub_button'),
                  onTap: enabled ? onPrimaryTap : null,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(9),
                  ),
                  child: SizedBox(
                    width: primaryWidth,
                    height: height,
                    child: Icon(
                      iconFor(displayedTool),
                      size: iconSize,
                      color: fg,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 18,
            color: isToolActive
                ? Colors.white.withValues(alpha: 0.25)
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
          ),
          Semantics(
            container: true,
            button: true,
            selected: isChooserOpen,
            enabled: enabled,
            label: chooserTooltip,
            tooltip: chooserTooltip,
            onTap: enabled ? onChevronTap : null,
            excludeSemantics: true,
            child: ToolbarHoverTooltip(
              message: chooserTooltip,
              formatShortcuts: false,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const Key('toolbar_study_hub_chevron'),
                  onTap: enabled ? onChevronTap : null,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(9),
                  ),
                  child: SizedBox(
                    width: chevronWidth,
                    height: height,
                    child: Icon(
                      isChooserOpen
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 13,
                      color: !enabled
                          ? fgDisabled
                          : (isToolActive
                                ? Colors.white.withValues(alpha: 0.92)
                                : fgMuted),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
