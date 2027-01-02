// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../stylus_tap_target.dart';
import 'text_floating_toolbar.dart';

/// Compact primary row of [TextFloatingToolbar] housing the 7 core rich-text
/// controls: Color, Font Size badge, Format (`BI`), Alignment, Lists,
/// Highlight & Box Style, and More (`•••`).
class TextBarMainPill extends StatelessWidget {
  const TextBarMainPill({
    super.key,
    required this.textObject,
    required this.effectiveStyle,
    required this.openSub,
    required this.onToggleSub,
    required this.onUnlock,
    this.onClaimPointer,
    this.maxWidth,
  });

  final TextPageObject textObject;
  final EffectiveTextStyle effectiveStyle;
  final TextFloatingSubPopover openSub;
  final ValueChanged<TextFloatingSubPopover> onToggleSub;
  final VoidCallback onUnlock;
  final ValueChanged<int>? onClaimPointer;
  final double? maxWidth;

  IconData _alignIcon(TextObjectAlign align) => switch (align) {
    TextObjectAlign.left => Icons.format_align_left_rounded,
    TextObjectAlign.center => Icons.format_align_center_rounded,
    TextObjectAlign.right => Icons.format_align_right_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = textObject;
    final eff = effectiveStyle;
    final id = obj.id;
    final claim = onClaimPointer;

    if (obj.isLocked) {
      return Material(
        key: ValueKey('object_mini_toolbar_$id'),
        color: const Color(0xFF161C27).withValues(alpha: 0.97),
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: const BorderSide(color: Color(0xFF2B3548)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: ObjectMiniIconButton(
            key: ValueKey('object_lock_btn_$id'),
            icon: Icons.lock_open_rounded,
            tooltip: l10n.objectUnlock,
            color: const Color(0xFFF59E0B),
            onClaimPointer: claim,
            onTap: onUnlock,
          ),
        ),
      );
    }

    final anyFormatActive =
        eff.isBold || eff.isItalic || eff.isUnderline || eff.isStrikethrough;
    final hasBoxOrHighlight =
        eff.highlightColorValue != null ||
        obj.backgroundColorValue != null ||
        obj.borderColorValue != null;

    final effectiveMaxW = math.max(
      140.0,
      maxWidth ?? (MediaQuery.sizeOf(context).width - 20.0),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: effectiveMaxW),
      child: Material(
        key: ValueKey('object_mini_toolbar_$id'),
        color: const Color(0xFF161C27).withValues(alpha: 0.97),
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.42),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF2B3548)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 1. Text color circle + chevron
                Tooltip(
                  message: l10n.objectTextColor,
                  child: StylusTapTarget(
                    key: ValueKey('object_text_color_btn_$id'),
                    onClaimPointer: claim,
                    onTap: () => onToggleSub(TextFloatingSubPopover.color),
                    builder: (context, hovered, pressed) => Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: openSub == TextFloatingSubPopover.color
                            ? const Color(0xFF2563EB)
                            : (pressed
                                  ? Colors.white.withValues(alpha: 0.18)
                                  : (hovered
                                        ? Colors.white.withValues(alpha: 0.10)
                                        : Colors.transparent)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: eff.colorFollowsTheme
                                ? BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      stops: [0.5, 0.5],
                                      colors: [
                                        Color(0xFF1A1D24),
                                        Color(0xFFF8FAFC),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: Colors.white70,
                                      width: 1.2,
                                    ),
                                  )
                                : BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Color(eff.colorArgb),
                                    border: Border.all(
                                      color: Colors.white70,
                                      width: 1.2,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 13,
                            color: Color(0xFFCBD5E1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // 2. Font size compact badge
                Tooltip(
                  message: l10n.textBarFontSizeTooltip,
                  child: StylusTapTarget(
                    key: ValueKey('text_bar_font_size_btn_$id'),
                    onClaimPointer: claim,
                    onTap: () => onToggleSub(TextFloatingSubPopover.fontSize),
                    builder: (context, hovered, pressed) => Container(
                      constraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 28,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: openSub == TextFloatingSubPopover.fontSize
                            ? const Color(0xFF2563EB)
                            : (pressed
                                  ? Colors.white.withValues(alpha: 0.18)
                                  : (hovered
                                        ? Colors.white.withValues(alpha: 0.10)
                                        : Colors.transparent)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${eff.fontSize.round()}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),

                // 3. Format (BI)
                Tooltip(
                  message: l10n.textBarFormatTooltip,
                  child: StylusTapTarget(
                    key: ValueKey('text_bar_format_btn_$id'),
                    onClaimPointer: claim,
                    onTap: () => onToggleSub(TextFloatingSubPopover.format),
                    builder: (context, hovered, pressed) => Container(
                      constraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 28,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: openSub == TextFloatingSubPopover.format
                            ? const Color(0xFF2563EB)
                            : (anyFormatActive
                                  ? const Color(0xFF2563EB)
                                        .withValues(alpha: 0.35)
                                  : (pressed
                                        ? Colors.white.withValues(alpha: 0.18)
                                        : (hovered
                                              ? Colors.white.withValues(
                                                  alpha: 0.10,
                                                )
                                              : Colors.transparent))),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        l10n.textBarFormatBadge,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          fontStyle: FontStyle.italic,
                          color: Colors.white,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ),
                ),

                // 4. Alignment
                ObjectMiniIconButton(
                  key: ValueKey('text_bar_align_btn_$id'),
                  icon: _alignIcon(obj.align),
                  tooltip: l10n.textBarAlignmentTooltip,
                  active: openSub == TextFloatingSubPopover.align,
                  onClaimPointer: claim,
                  onTap: () => onToggleSub(TextFloatingSubPopover.align),
                ),

                // 5. Lists
                ObjectMiniIconButton(
                  key: ValueKey('text_bar_list_btn_$id'),
                  icon: Icons.format_list_bulleted_rounded,
                  tooltip: l10n.textBarListsTooltip,
                  active: openSub == TextFloatingSubPopover.lists,
                  onClaimPointer: claim,
                  onTap: () => onToggleSub(TextFloatingSubPopover.lists),
                ),

                // 6. Highlight & Box style
                ObjectMiniIconButton(
                  key: ValueKey('text_bar_highlight_btn_$id'),
                  icon: Icons.border_color_rounded,
                  tooltip: l10n.textBarHighlightAndBoxTooltip,
                  active: openSub == TextFloatingSubPopover.highlightAndBox,
                  color:
                      hasBoxOrHighlight &&
                          openSub != TextFloatingSubPopover.highlightAndBox
                      ? const Color(0xFFFDE047)
                      : null,
                  onClaimPointer: claim,
                  onTap: () =>
                      onToggleSub(TextFloatingSubPopover.highlightAndBox),
                ),

                const ObjectToolbarSeparator(),

                // 7. More (•••)
                ObjectMiniIconButton(
                  key: ValueKey('text_bar_more_btn_$id'),
                  icon: Icons.more_horiz_rounded,
                  tooltip: l10n.textBarMoreTooltip,
                  active: openSub == TextFloatingSubPopover.more,
                  onClaimPointer: claim,
                  onTap: () => onToggleSub(TextFloatingSubPopover.more),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
