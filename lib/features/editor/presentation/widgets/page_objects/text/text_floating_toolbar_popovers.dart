// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../../../../domain/editor_tool_state.dart';
import '../stylus_tap_target.dart';
import 'text_bar_highlight_box_popover.dart';
import 'text_box_smart_lists.dart';
import 'text_floating_toolbar_actions.dart';

export 'text_bar_highlight_box_popover.dart'
    show TextBarHighlightAndBoxPopover, TextBarRainbowSwatch;

/// Shared non-focusable dark floating sub-pill shell used by all popovers of
/// `TextFloatingToolbar`.
class TextBarSubPillContainer extends StatelessWidget {
  const TextBarSubPillContainer({
    super.key,
    required this.child,
    this.onClaimPointer,
  });

  final Widget child;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => onClaimPointer?.call(e.pointer),
          child: Material(
            color: const Color(0xFF161C27).withValues(alpha: 0.98),
            elevation: 10,
            shadowColor: Colors.black.withValues(alpha: 0.42),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: const BorderSide(color: Color(0xFF2B3548)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Text color swatch popover (Adaptive + quick swatches + saved custom colors +
/// full HSV `CustomColorPickerDialog` wheel).
class TextBarColorPopover extends StatelessWidget {
  const TextBarColorPopover({
    super.key,
    required this.objectId,
    required this.effectiveStyle,
    required this.customColors,
    required this.onSelectAdaptive,
    required this.onSelectColor,
    required this.onOpenCustomPicker,
    this.onClaimPointer,
  });

  final String objectId;
  final EffectiveTextStyle effectiveStyle;
  final List<int> customColors;
  final VoidCallback onSelectAdaptive;
  final ValueChanged<int> onSelectColor;
  final VoidCallback onOpenCustomPicker;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return TextBarSubPillContainer(
      key: ValueKey('object_text_color_popover_$objectId'),
      onClaimPointer: onClaimPointer,
      child: Wrap(
        spacing: 2,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: l10n.objectAutoAdaptive,
            child: StylusTapTarget(
              key: ValueKey('object_text_color_adaptive_$objectId'),
              onClaimPointer: onClaimPointer,
              onTap: onSelectAdaptive,
              builder: (context, hovered, pressed) => Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: [0.5, 0.5],
                    colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                  ),
                  border: Border.all(
                    color:
                        effectiveStyle.colorFollowsTheme || hovered || pressed
                        ? const Color(0xFF60A5FA)
                        : Colors.white54,
                    width: effectiveStyle.colorFollowsTheme ? 2.2 : 1.0,
                  ),
                ),
              ),
            ),
          ),
          for (final argb in EditorToolState.penPalette)
            ObjectMiniColorSwatch(
              key: ValueKey(
                'object_text_color_${argb.toRadixString(16)}_$objectId',
              ),
              color: Color(argb),
              selected:
                  !effectiveStyle.colorFollowsTheme &&
                  effectiveStyle.colorArgb == argb,
              onClaimPointer: onClaimPointer,
              onTap: () => onSelectColor(argb),
            ),
          for (final argb in customColors)
            if (!EditorToolState.penPalette.contains(argb))
              ObjectMiniColorSwatch(
                key: ValueKey(
                  'object_text_custom_color_${argb.toRadixString(16)}_$objectId',
                ),
                color: Color(argb),
                selected:
                    !effectiveStyle.colorFollowsTheme &&
                    effectiveStyle.colorArgb == argb,
                onClaimPointer: onClaimPointer,
                onTap: () => onSelectColor(argb),
              ),
          const SizedBox(width: 2),
          Tooltip(
            message: l10n.textBarCustomColorTooltip,
            child: StylusTapTarget(
              key: ValueKey('object_text_color_picker_$objectId'),
              onClaimPointer: onClaimPointer,
              onTap: onOpenCustomPicker,
              builder: (context, hovered, pressed) => TextBarRainbowSwatch(
                size: 20,
                highlighted: hovered || pressed,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Font-size stepper (`- / +`) + quick size presets (`12..48`).
class TextBarFontSizePopover extends StatelessWidget {
  const TextBarFontSizePopover({
    super.key,
    required this.objectId,
    required this.currentFontSize,
    required this.onSelectSize,
    this.onClaimPointer,
  });

  final String objectId;
  final double currentFontSize;
  final ValueChanged<double> onSelectSize;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final rounded = currentFontSize.round();
    return TextBarSubPillContainer(
      key: ValueKey('text_bar_font_size_popover_$objectId'),
      onClaimPointer: onClaimPointer,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ObjectMiniIconButton(
            key: ValueKey('object_font_dec_$objectId'),
            icon: Icons.remove_rounded,
            tooltip: l10n.objectFontDecrease,
            onClaimPointer: onClaimPointer,
            onTap: () => onSelectSize((currentFontSize - 2).clamp(10.0, 64.0)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Text(
              '$rounded',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          ObjectMiniIconButton(
            key: ValueKey('object_font_inc_$objectId'),
            icon: Icons.add_rounded,
            tooltip: l10n.objectFontIncrease,
            onClaimPointer: onClaimPointer,
            onTap: () => onSelectSize((currentFontSize + 2).clamp(10.0, 64.0)),
          ),
          const ObjectToolbarSeparator(),
          for (final preset in TextFloatingToolbarActions.quickFontSizes)
            StylusTapTarget(
              key: ValueKey('text_bar_font_size_${preset.round()}_$objectId'),
              onClaimPointer: onClaimPointer,
              onTap: () => onSelectSize(preset),
              builder: (context, hovered, pressed) {
                final active = (currentFontSize - preset).abs() < 0.5;
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1.5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: active
                        ? const Color(0xFF2563EB)
                        : (pressed
                              ? Colors.white.withValues(alpha: 0.18)
                              : (hovered
                                    ? Colors.white.withValues(alpha: 0.10)
                                    : Colors.transparent)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${preset.round()}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? Colors.white : const Color(0xFFCBD5E1),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Format sub-pill (`B`, `I`, `U`, `S`).
class TextBarFormatPopover extends StatelessWidget {
  const TextBarFormatPopover({
    super.key,
    required this.objectId,
    required this.effectiveStyle,
    required this.onToggleBold,
    required this.onToggleItalic,
    required this.onToggleUnderline,
    required this.onToggleStrikethrough,
    this.onClaimPointer,
  });

  final String objectId;
  final EffectiveTextStyle effectiveStyle;
  final VoidCallback onToggleBold;
  final VoidCallback onToggleItalic;
  final VoidCallback onToggleUnderline;
  final VoidCallback onToggleStrikethrough;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return TextBarSubPillContainer(
      key: ValueKey('text_bar_format_popover_$objectId'),
      onClaimPointer: onClaimPointer,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ObjectMiniIconButton(
            key: ValueKey('object_bold_btn_$objectId'),
            icon: Icons.format_bold_rounded,
            tooltip: l10n.objectBold,
            active: effectiveStyle.isBold,
            onClaimPointer: onClaimPointer,
            onTap: onToggleBold,
          ),
          ObjectMiniIconButton(
            key: ValueKey('object_italic_btn_$objectId'),
            icon: Icons.format_italic_rounded,
            tooltip: l10n.objectItalic,
            active: effectiveStyle.isItalic,
            onClaimPointer: onClaimPointer,
            onTap: onToggleItalic,
          ),
          ObjectMiniIconButton(
            key: ValueKey('object_underline_btn_$objectId'),
            icon: Icons.format_underlined_rounded,
            tooltip: l10n.textBarUnderline,
            active: effectiveStyle.isUnderline,
            onClaimPointer: onClaimPointer,
            onTap: onToggleUnderline,
          ),
          ObjectMiniIconButton(
            key: ValueKey('object_strikethrough_btn_$objectId'),
            icon: Icons.format_strikethrough_rounded,
            tooltip: l10n.textBarStrikethrough,
            active: effectiveStyle.isStrikethrough,
            onClaimPointer: onClaimPointer,
            onTap: onToggleStrikethrough,
          ),
        ],
      ),
    );
  }
}

/// Alignment sub-pill (`Left`, `Center`, `Right`).
class TextBarAlignPopover extends StatelessWidget {
  const TextBarAlignPopover({
    super.key,
    required this.objectId,
    required this.currentAlign,
    required this.onSelectAlign,
    this.onClaimPointer,
  });

  final String objectId;
  final TextObjectAlign currentAlign;
  final ValueChanged<TextObjectAlign> onSelectAlign;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return TextBarSubPillContainer(
      key: ValueKey('text_bar_align_popover_$objectId'),
      onClaimPointer: onClaimPointer,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ObjectMiniIconButton(
            key: ValueKey('object_align_left_$objectId'),
            icon: Icons.format_align_left_rounded,
            tooltip: l10n.objectAlignLeft,
            active: currentAlign == TextObjectAlign.left,
            onClaimPointer: onClaimPointer,
            onTap: () => onSelectAlign(TextObjectAlign.left),
          ),
          ObjectMiniIconButton(
            key: ValueKey('object_align_center_$objectId'),
            icon: Icons.format_align_center_rounded,
            tooltip: l10n.objectAlignCenter,
            active: currentAlign == TextObjectAlign.center,
            onClaimPointer: onClaimPointer,
            onTap: () => onSelectAlign(TextObjectAlign.center),
          ),
          ObjectMiniIconButton(
            key: ValueKey('object_align_right_$objectId'),
            icon: Icons.format_align_right_rounded,
            tooltip: l10n.objectAlignRight,
            active: currentAlign == TextObjectAlign.right,
            onClaimPointer: onClaimPointer,
            onTap: () => onSelectAlign(TextObjectAlign.right),
          ),
        ],
      ),
    );
  }
}

/// Lists sub-pill (`•` bullet, `1.` numbered, `☐` checklist).
class TextBarListsPopover extends StatelessWidget {
  const TextBarListsPopover({
    super.key,
    required this.objectId,
    required this.onToggleList,
    this.onClaimPointer,
  });

  final String objectId;
  final ValueChanged<TextListKind> onToggleList;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return TextBarSubPillContainer(
      key: ValueKey('text_bar_lists_popover_$objectId'),
      onClaimPointer: onClaimPointer,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ObjectMiniIconButton(
            key: ValueKey('text_bar_list_bullet_$objectId'),
            icon: Icons.format_list_bulleted_rounded,
            tooltip: l10n.textBarListBullet,
            onClaimPointer: onClaimPointer,
            onTap: () => onToggleList(TextListKind.bullet),
          ),
          ObjectMiniIconButton(
            key: ValueKey('text_bar_list_numbered_$objectId'),
            icon: Icons.format_list_numbered_rounded,
            tooltip: l10n.textBarListNumbered,
            onClaimPointer: onClaimPointer,
            onTap: () => onToggleList(TextListKind.numbered),
          ),
          ObjectMiniIconButton(
            key: ValueKey('text_bar_list_checklist_$objectId'),
            icon: Icons.check_box_outlined,
            tooltip: l10n.textBarListChecklist,
            onClaimPointer: onClaimPointer,
            onTap: () => onToggleList(TextListKind.checklist),
          ),
        ],
      ),
    );
  }
}
