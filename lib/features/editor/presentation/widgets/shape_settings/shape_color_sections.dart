// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../domain/editor_tool_state.dart';

/// Border color palette section: adaptive ink swatch, fixed swatches, custom
/// swatches, add-custom circle, and HSV/Hex wheel trigger.
class ShapeBorderColorSection extends StatelessWidget {
  const ShapeBorderColorSection({
    super.key,
    required this.followsTheme,
    required this.selectedColorArgb,
    required this.customColors,
    required this.onSelectAdaptive,
    required this.onSelectColor,
    required this.onRemoveCustomColor,
    required this.onOpenAddCustomPicker,
    required this.onOpenColorWheel,
  });

  final bool followsTheme;
  final int selectedColorArgb;
  final List<int> customColors;
  final VoidCallback onSelectAdaptive;
  final ValueChanged<int> onSelectColor;
  final ValueChanged<int> onRemoveCustomColor;
  final VoidCallback onOpenAddCustomPicker;
  final VoidCallback onOpenColorWheel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.shapePopoverBorderColor,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFFCBD5E1),
          ),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // 1st of 9 predefined swatches: Adaptive Ink
            Tooltip(
              message: l10n.shapePopoverAutoTooltip,
              child: GestureDetector(
                key: const Key('shape_border_color_adaptive'),
                onTap: onSelectAdaptive,
                child: Container(
                  width: 25,
                  height: 25,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      stops: [0.5, 0.5],
                      colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                    ),
                    border: Border.all(
                      color: followsTheme
                          ? const Color(0xFF60A5FA)
                          : Colors.white38,
                      width: followsTheme ? 2.5 : 1.1,
                    ),
                  ),
                ),
              ),
            ),
            // Remaining 8 predefined swatches
            for (final argb in EditorToolState.penPopoverFixedPalette)
              ShapeSwatchDot(
                key: Key('shape_border_color_${argb.toRadixString(16)}'),
                argb: argb,
                selected: !followsTheme && selectedColorArgb == argb,
                onTap: () => onSelectColor(argb),
              ),
            for (final customArgb in customColors)
              Tooltip(
                message: l10n.penPopoverRemoveCustomColorHint,
                child: ShapeSwatchDot(
                  key: Key(
                    'shape_border_custom_${customArgb.toRadixString(16)}',
                  ),
                  argb: customArgb,
                  selected: !followsTheme && selectedColorArgb == customArgb,
                  onTap: () => onSelectColor(customArgb),
                  onLongPress: () => onRemoveCustomColor(customArgb),
                ),
              ),
            _AddColorCircle(
              key: const Key('shape_border_add_custom_color'),
              tooltip: l10n.penPopoverAddCustomColorTooltip,
              onTap: onOpenAddCustomPicker,
            ),
            RainbowWheelButton(
              key: const Key('shape_border_color_wheel'),
              size: 25,
              tooltip: l10n.penPopoverColorWheelTooltip,
              onTap: onOpenColorWheel,
            ),
          ],
        ),
      ],
    );
  }
}

/// Fill color palette section: `No fill`, fixed swatches, custom swatches, and
/// HSV/Hex wheel trigger.
class ShapeFillColorSection extends StatelessWidget {
  const ShapeFillColorSection({
    super.key,
    required this.selectedFillColorArgb,
    required this.customColors,
    required this.onSelectFillColor,
    required this.onRemoveCustomColor,
    required this.onOpenColorWheel,
  });

  final int? selectedFillColorArgb;
  final List<int> customColors;
  final ValueChanged<int?> onSelectFillColor;
  final ValueChanged<int> onRemoveCustomColor;
  final VoidCallback onOpenColorWheel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.shapePopoverFillColor,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFFCBD5E1),
          ),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // No fill (`⊘`)
            Tooltip(
              message: l10n.shapePopoverNoFill,
              child: GestureDetector(
                key: const Key('shape_fill_none'),
                onTap: () => onSelectFillColor(null),
                child: Container(
                  width: 25,
                  height: 25,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF0E131B),
                    border: Border.all(
                      color: selectedFillColorArgb == null
                          ? const Color(0xFF60A5FA)
                          : Colors.white38,
                      width: selectedFillColorArgb == null ? 2.5 : 1.1,
                    ),
                  ),
                  child: const Icon(
                    Icons.block_rounded,
                    size: 14,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
              ),
            ),
            for (final argb in EditorToolState.penPopoverFixedPalette)
              ShapeSwatchDot(
                key: Key('shape_fill_color_${argb.toRadixString(16)}'),
                argb: argb,
                selected: selectedFillColorArgb == argb,
                onTap: () => onSelectFillColor(argb),
              ),
            for (final customArgb in customColors)
              ShapeSwatchDot(
                key: Key('shape_fill_custom_${customArgb.toRadixString(16)}'),
                argb: customArgb,
                selected: selectedFillColorArgb == customArgb,
                onTap: () => onSelectFillColor(customArgb),
                onLongPress: () => onRemoveCustomColor(customArgb),
              ),
            RainbowWheelButton(
              key: const Key('shape_fill_color_wheel'),
              size: 25,
              tooltip: l10n.penPopoverColorWheelTooltip,
              onTap: onOpenColorWheel,
            ),
          ],
        ),
      ],
    );
  }
}

/// Circular color swatch dot with high-contrast checkmark when selected.
class ShapeSwatchDot extends StatelessWidget {
  const ShapeSwatchDot({
    super.key,
    required this.argb,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final int argb;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final color = Color(argb);
    final isLight = color.computeLuminance() > 0.6;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: 25,
        height: 25,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : Colors.white30,
            width: selected ? 2.5 : 1.1,
          ),
        ),
        child: selected
            ? Icon(
                Icons.check_rounded,
                size: 13,
                color: isLight ? const Color(0xFF0F172A) : Colors.white,
              )
            : null,
      ),
    );
  }
}

class _AddColorCircle extends StatelessWidget {
  const _AddColorCircle({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(25),
        child: Container(
          width: 25,
          height: 25,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF1F2736),
            border: Border.all(color: const Color(0xFF475569), width: 1.2),
          ),
          child: const Icon(
            Icons.add_rounded,
            size: 15,
            color: Color(0xFFE2E8F0),
          ),
        ),
      ),
    );
  }
}
