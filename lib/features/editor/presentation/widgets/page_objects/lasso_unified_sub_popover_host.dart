// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_objects.dart';
import 'lasso_unified_object_controls.dart';
import 'shape_toolbar_popovers.dart';
import 'stylus_tap_target.dart';

/// Renders the active sub-popover (shape border color, fill color, width, or
/// text color) beneath the unified single-object Lasso toolbar.
class LassoUnifiedSubPopoverHost extends StatelessWidget {
  const LassoUnifiedSubPopoverHost({
    super.key,
    required this.object,
    required this.openSub,
    required this.customColors,
    required this.onUpdate,
    required this.onAddCustomColor,
    required this.onCloseSub,
    this.onClaimPointer,
  });

  final PageObject object;
  final UnifiedLassoSubPopover openSub;
  final List<int> customColors;
  final ValueChanged<PageObject> onUpdate;
  final ValueChanged<int> onAddCustomColor;
  final VoidCallback onCloseSub;
  final ValueChanged<int>? onClaimPointer;

  Future<void> _pickShapeColor(
    BuildContext context,
    ShapePageObject shape, {
    required bool forFill,
    required bool emphasizeSave,
  }) async {
    final initial = forFill
        ? (shape.fillColorArgb ?? 0xFF60A5FA)
        : shape.strokeColorArgb;
    final result = await showHsvColorPickerDialog(
      context,
      initialArgb: initial,
      emphasizeSave: emphasizeSave,
    );
    if (!context.mounted || result == null) return;
    final opaque = 0xFF000000 | (result.argb & 0x00FFFFFF);
    if (result.saveToPalette) onAddCustomColor(opaque);
    onUpdate(
      forFill
          ? shape.copyWith(fillColorArgb: opaque)
          : shape.copyWith(strokeColorArgb: opaque, colorFollowsTheme: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final obj = object;
    if (obj.isLocked || openSub == UnifiedLassoSubPopover.none) {
      return const SizedBox.shrink();
    }
    if (obj is ShapePageObject) {
      if (openSub == UnifiedLassoSubPopover.borderColor) {
        return ShapeColorSubPopover(
          shape: obj,
          forFill: false,
          customColors: customColors,
          onClaimPointer: onClaimPointer,
          onUpdate: onUpdate,
          onOpenColorPicker: ({required emphasizeSave}) => _pickShapeColor(
            context,
            obj,
            forFill: false,
            emphasizeSave: emphasizeSave,
          ),
        );
      }
      if (openSub == UnifiedLassoSubPopover.fillColor) {
        return ShapeColorSubPopover(
          shape: obj,
          forFill: true,
          customColors: customColors,
          onClaimPointer: onClaimPointer,
          onUpdate: onUpdate,
          onOpenColorPicker: ({required emphasizeSave}) => _pickShapeColor(
            context,
            obj,
            forFill: true,
            emphasizeSave: emphasizeSave,
          ),
        );
      }
      if (openSub == UnifiedLassoSubPopover.borderWidth) {
        return ShapeWidthSubPopover(
          shape: obj,
          onClaimPointer: onClaimPointer,
          onUpdate: onUpdate,
        );
      }
    }
    if (obj is TextPageObject && openSub == UnifiedLassoSubPopover.textColor) {
      final l10n = AppLocalizations.of(context)!;
      return Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFF2B3548))),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: l10n.objectAutoAdaptive,
              child: StylusTapTarget(
                onClaimPointer: onClaimPointer,
                onTap: () {
                  onUpdate(
                    obj.copyWith(
                      colorArgb: 0xFF1A1D24,
                      colorFollowsTheme: true,
                    ),
                  );
                  onCloseSub();
                },
                builder: (context, hovered, pressed) => Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      stops: [0.5, 0.5],
                      colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                    ),
                    border: Border.all(
                      color: obj.colorFollowsTheme || hovered || pressed
                          ? const Color(0xFF60A5FA)
                          : Colors.white54,
                      width: 1.4,
                    ),
                  ),
                ),
              ),
            ),
            for (final argb in EditorToolState.penPalette)
              ObjectMiniColorSwatch(
                color: Color(argb),
                selected: !obj.colorFollowsTheme && obj.colorArgb == argb,
                onClaimPointer: onClaimPointer,
                onTap: () {
                  onUpdate(
                    obj.copyWith(colorArgb: argb, colorFollowsTheme: false),
                  );
                  onCloseSub();
                },
              ),
            const SizedBox(width: 4),
            Tooltip(
              message: l10n.textBarCustomColorTooltip,
              child: StylusTapTarget(
                onClaimPointer: onClaimPointer,
                onTap: () async {
                  final result = await showHsvColorPickerDialog(
                    context,
                    initialArgb: obj.colorArgb,
                    emphasizeSave: false,
                  );
                  if (!context.mounted || result == null) return;
                  final opaque = 0xFF000000 | (result.argb & 0x00FFFFFF);
                  if (result.saveToPalette) onAddCustomColor(opaque);
                  onUpdate(
                    obj.copyWith(colorArgb: opaque, colorFollowsTheme: false),
                  );
                  onCloseSub();
                },
                builder: (context, hovered, pressed) => Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const SweepGradient(
                      colors: <Color>[
                        Color(0xFFFF3B30),
                        Color(0xFFFFCC00),
                        Color(0xFF34C759),
                        Color(0xFF007AFF),
                        Color(0xFFAF52DE),
                        Color(0xFFFF3B30),
                      ],
                    ),
                    border: Border.all(
                      color: hovered || pressed ? Colors.white : Colors.white54,
                      width: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Non-focusable color swatch row used for generic multi-item Lasso recolor.
class LassoRecolorRow extends StatelessWidget {
  const LassoRecolorRow({
    super.key,
    required this.onRecolor,
    this.onClaimPointer,
  });

  final void Function(int colorArgb, {bool colorFollowsTheme}) onRecolor;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFF2B3548))),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: l10n.objectAutoAdaptive,
            child: StylusTapTarget(
              key: const Key('lasso_recolor_adaptive'),
              onClaimPointer: onClaimPointer,
              onTap: () => onRecolor(0xFF1A1D24, colorFollowsTheme: true),
              builder: (context, hovered, pressed) => Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: [0.5, 0.5],
                    colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                  ),
                  border: Border.all(
                    color: hovered || pressed ? Colors.white : Colors.white54,
                    width: 1.2,
                  ),
                ),
              ),
            ),
          ),
          for (final argb in EditorToolState.penPalette)
            StylusTapTarget(
              key: ValueKey('lasso_recolor_${argb.toRadixString(16)}'),
              onClaimPointer: onClaimPointer,
              onTap: () => onRecolor(argb),
              builder: (context, hovered, pressed) => Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(argb),
                  border: Border.all(
                    color: hovered || pressed ? Colors.white : Colors.white38,
                    width: 1.2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
