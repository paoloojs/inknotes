// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../stylus_tap_target.dart';
import 'text_box_smart_lists.dart';
import 'text_floating_toolbar_actions.dart';
import 'text_floating_toolbar_popovers.dart';

/// Non-focusable conic-gradient rainbow wheel swatch used inside floating text
/// color popovers to open `CustomColorPickerDialog` without stealing focus.
class TextBarRainbowSwatch extends StatelessWidget {
  const TextBarRainbowSwatch({
    super.key,
    required this.size,
    required this.highlighted,
  });

  final double size;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const SweepGradient(
          colors: <Color>[
            Color(0xFFFF3B30),
            Color(0xFFFFCC00),
            Color(0xFF34C759),
            Color(0xFF00C7BE),
            Color(0xFF007AFF),
            Color(0xFFAF52DE),
            Color(0xFFFF2D55),
            Color(0xFFFF3B30),
          ],
        ),
        border: Border.all(
          color: highlighted ? Colors.white : Colors.white54,
          width: highlighted ? 1.8 : 1.3,
        ),
      ),
      child: Center(
        child: Container(
          width: size * 0.34,
          height: size * 0.34,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xFF161C27),
          ),
        ),
      ),
    );
  }
}

/// Combined text-highlight + box-background + box-border style popover.
class TextBarHighlightAndBoxPopover extends StatelessWidget {
  const TextBarHighlightAndBoxPopover({
    super.key,
    required this.objectId,
    required this.effectiveHighlightArgb,
    required this.boxBackgroundArgb,
    required this.boxBorderArgb,
    required this.onSetHighlight,
    required this.onSetBoxBackground,
    required this.onSetBoxBorder,
    required this.onPickCustomHighlight,
    required this.onPickCustomBoxBackground,
    required this.onPickCustomBoxBorder,
    this.onClaimPointer,
    this.maxWidth,
    this.maxHeight,
  });

  final String objectId;
  final int? effectiveHighlightArgb;
  final int? boxBackgroundArgb;
  final int? boxBorderArgb;
  final ValueChanged<int?> onSetHighlight;
  final ValueChanged<int?> onSetBoxBackground;
  final ValueChanged<int?> onSetBoxBorder;
  final VoidCallback onPickCustomHighlight;
  final VoidCallback onPickCustomBoxBackground;
  final VoidCallback onPickCustomBoxBorder;
  final ValueChanged<int>? onClaimPointer;
  final double? maxWidth;
  final double? maxHeight;

  Widget _buildSwatchRow({
    required BuildContext context,
    required String label,
    required String keyPrefix,
    required List<int> palette,
    required int? selectedArgb,
    required ValueChanged<int?> onSelect,
    required VoidCallback onPickCustom,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Color(0xFF94A3B8),
            ),
          ),
        ),
        ObjectMiniIconButton(
          key: ValueKey('${keyPrefix}_clear_$objectId'),
          icon: Icons.block_rounded,
          tooltip: l10n.textBarClearStyle,
          active: selectedArgb == null,
          iconSize: 14,
          minWidth: 24,
          minHeight: 24,
          onClaimPointer: onClaimPointer,
          onTap: () => onSelect(null),
        ),
        for (final argb in palette)
          ObjectMiniColorSwatch(
            key: ValueKey('${keyPrefix}_${argb.toRadixString(16)}_$objectId'),
            color: Color(argb),
            selected: selectedArgb == argb,
            size: 16,
            hitWidth: 22,
            hitHeight: 26,
            onClaimPointer: onClaimPointer,
            onTap: () => onSelect(argb),
          ),
        const SizedBox(width: 2),
        Tooltip(
          message: l10n.textBarCustomColorTooltip,
          child: StylusTapTarget(
            key: ValueKey('${keyPrefix}_custom_$objectId'),
            onClaimPointer: onClaimPointer,
            onTap: onPickCustom,
            builder: (context, hovered, pressed) =>
                TextBarRainbowSwatch(size: 18, highlighted: hovered || pressed),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return TextBarSubPillContainer(
      key: ValueKey('text_bar_highlight_box_popover_$objectId'),
      onClaimPointer: onClaimPointer,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSwatchRow(
                context: context,
                label: l10n.textBarHighlightLabel,
                keyPrefix: 'text_bar_hl',
                palette: TextFloatingToolbarActions.highlightPalette,
                selectedArgb: effectiveHighlightArgb,
                onSelect: onSetHighlight,
                onPickCustom: onPickCustomHighlight,
              ),
              const SizedBox(height: 4),
              _buildSwatchRow(
                context: context,
                label: l10n.textBarBoxBackgroundLabel,
                keyPrefix: 'text_bar_bg',
                palette: TextFloatingToolbarActions.boxFillPalette,
                selectedArgb: boxBackgroundArgb,
                onSelect: onSetBoxBackground,
                onPickCustom: onPickCustomBoxBackground,
              ),
              const SizedBox(height: 4),
              _buildSwatchRow(
                context: context,
                label: l10n.textBarBoxBorderLabel,
                keyPrefix: 'text_bar_border',
                palette: TextFloatingToolbarActions.boxBorderPalette,
                selectedArgb: boxBorderArgb,
                onSelect: onSetBoxBorder,
                onPickCustom: onPickCustomBoxBorder,
              ),
            ],
          ),
        ),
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
