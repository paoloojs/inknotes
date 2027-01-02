// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/ink_engine/ink_engine.dart';
import '../../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_objects.dart';
import '../popover_stepper_slider.dart';
import 'stylus_tap_target.dart';

/// Inline border/fill color sub-popover shared by `ShapeFloatingToolbar` and
/// the unified single-object `LassoFloatingToolbar`.
class ShapeColorSubPopover extends StatelessWidget {
  const ShapeColorSubPopover({
    super.key,
    required this.shape,
    required this.forFill,
    required this.customColors,
    required this.onUpdate,
    required this.onOpenColorPicker,
    this.onClaimPointer,
  });

  final ShapePageObject shape;
  final bool forFill;
  final List<int> customColors;
  final ValueChanged<ShapePageObject> onUpdate;
  final void Function({required bool emphasizeSave}) onOpenColorPicker;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => onClaimPointer?.call(e.pointer),
          child: Material(
            key: Key(
              forFill
                  ? 'shape_bar_fill_color_popover'
                  : 'shape_bar_border_color_popover',
            ),
            color: const Color(0xFF161C27).withValues(alpha: 0.98),
            elevation: 10,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFF2B3548)),
            ),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 270),
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (forFill)
                    Tooltip(
                      message: l10n.shapePopoverNoFill,
                      child: StylusTapTarget(
                        key: const Key('shape_bar_fill_none'),
                        onClaimPointer: onClaimPointer,
                        onTap: () => onUpdate(shape.copyWith(clearFill: true)),
                        builder: (context, hovered, pressed) => Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E131B),
                            border: Border.all(
                              color:
                                  shape.fillColorArgb == null ||
                                      hovered ||
                                      pressed
                                  ? const Color(0xFF60A5FA)
                                  : Colors.white38,
                              width: shape.fillColorArgb == null ? 2.4 : 1.0,
                            ),
                          ),
                          child: const Icon(
                            Icons.block_rounded,
                            size: 13,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                    )
                  else
                    Tooltip(
                      message: l10n.objectAutoAdaptive,
                      child: StylusTapTarget(
                        key: const Key('shape_bar_border_adaptive'),
                        onClaimPointer: onClaimPointer,
                        onTap: () => onUpdate(
                          shape.copyWith(
                            strokeColorArgb: 0xFF1A1D24,
                            colorFollowsTheme: true,
                          ),
                        ),
                        builder: (context, hovered, pressed) => Container(
                          width: 22,
                          height: 22,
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
                                  shape.colorFollowsTheme || hovered || pressed
                                  ? const Color(0xFF60A5FA)
                                  : Colors.white38,
                              width: shape.colorFollowsTheme ? 2.4 : 1.0,
                            ),
                          ),
                        ),
                      ),
                    ),
                  for (final argb in EditorToolState.penPopoverFixedPalette)
                    StylusTapTarget(
                      key: Key(
                        'shape_bar_${forFill ? 'fill' : 'border'}_${argb.toRadixString(16)}',
                      ),
                      onClaimPointer: onClaimPointer,
                      onTap: () => onUpdate(
                        forFill
                            ? shape.copyWith(fillColorArgb: argb)
                            : shape.copyWith(
                                strokeColorArgb: argb,
                                colorFollowsTheme: false,
                              ),
                      ),
                      builder: (context, hovered, pressed) {
                        final isSelected = forFill
                            ? shape.fillColorArgb == argb
                            : (!shape.colorFollowsTheme &&
                                  shape.strokeColorArgb == argb);
                        return Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(argb),
                            border: Border.all(
                              color: isSelected || hovered || pressed
                                  ? const Color(0xFF60A5FA)
                                  : Colors.white30,
                              width: isSelected ? 2.4 : 1.0,
                            ),
                          ),
                        );
                      },
                    ),
                  for (final customArgb in customColors)
                    StylusTapTarget(
                      onClaimPointer: onClaimPointer,
                      onTap: () => onUpdate(
                        forFill
                            ? shape.copyWith(fillColorArgb: customArgb)
                            : shape.copyWith(
                                strokeColorArgb: customArgb,
                                colorFollowsTheme: false,
                              ),
                      ),
                      builder: (context, hovered, pressed) => Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(customArgb),
                          border: Border.all(
                            color: hovered || pressed
                                ? Colors.white
                                : Colors.white54,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  Tooltip(
                    message: l10n.penPopoverAddCustomColorTooltip,
                    child: StylusTapTarget(
                      onClaimPointer: onClaimPointer,
                      onTap: () => onOpenColorPicker(emphasizeSave: true),
                      builder: (context, hovered, pressed) => Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF1F2736),
                          border: Border.all(
                            color: hovered || pressed
                                ? Colors.white70
                                : const Color(0xFF475569),
                          ),
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          size: 13,
                          color: Color(0xFFE2E8F0),
                        ),
                      ),
                    ),
                  ),
                  RainbowWheelButton(
                    size: 22,
                    tooltip: l10n.penPopoverColorWheelTooltip,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onOpenColorPicker(emphasizeSave: false),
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

/// Inline border-width stepper/slider sub-popover shared by
/// `ShapeFloatingToolbar` and the unified single-object `LassoFloatingToolbar`.
class ShapeWidthSubPopover extends StatelessWidget {
  const ShapeWidthSubPopover({
    super.key,
    required this.shape,
    required this.onUpdate,
    this.onClaimPointer,
  });

  final ShapePageObject shape;
  final ValueChanged<ShapePageObject> onUpdate;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => onClaimPointer?.call(e.pointer),
          child: Material(
            key: const Key('shape_bar_border_width_popover'),
            color: const Color(0xFF161C27).withValues(alpha: 0.98),
            elevation: 10,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFF2B3548)),
            ),
            child: Container(
              width: 240,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: PopoverStepperSlider(
                label: l10n.shapePopoverBorderWidth,
                valueText: '${shape.strokeWidth.toStringAsFixed(1)} pt',
                value: shape.strokeWidth,
                min: 1.0,
                max: 12.0,
                step: 0.5,
                minusKey: const Key('shape_bar_width_minus'),
                plusKey: const Key('shape_bar_width_plus'),
                onClaimPointer: onClaimPointer,
                onChanged: (w) => onUpdate(shape.copyWith(strokeWidth: w)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact solid / dashed / dotted line preview painted inside the border-style
/// cycle button.
class ShapeMiniLineStylePainter extends CustomPainter {
  const ShapeMiniLineStylePainter({
    required this.lineType,
    required this.color,
  });

  final StrokeLineType lineType;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * 0.5;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    switch (lineType) {
      case StrokeLineType.solid:
        canvas.drawLine(Offset(1, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dashed:
        canvas.drawLine(Offset(1, y), Offset(6.5, y), paint);
        canvas.drawLine(Offset(11.5, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dotted:
        paint.style = PaintingStyle.fill;
        for (final x in <double>[2.5, 9, 15.5]) {
          canvas.drawCircle(Offset(x, y), 1.5, paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant ShapeMiniLineStylePainter oldDelegate) =>
      oldDelegate.lineType != lineType || oldDelegate.color != color;
}
