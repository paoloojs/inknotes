// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/ink_engine/ink_engine.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../popover_stepper_slider.dart';

/// Segmented border-line style selector (`Solid`, `Dashed`, `Dotted`).
class ShapeLineStyleSelector extends StatelessWidget {
  const ShapeLineStyleSelector({
    super.key,
    required this.selectedStyle,
    required this.onSelect,
  });

  final StrokeLineType selectedStyle;
  final ValueChanged<StrokeLineType> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF0E131B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF242D3E)),
      ),
      child: Row(
        children: [
          for (final lt in StrokeLineType.values)
            Expanded(
              child: _ShapeLineStyleSegment(
                key: Key('shape_line_style_${lt.name}'),
                lineType: lt,
                label: localizedLineTypeLabel(l10n, lt),
                selected: selectedStyle == lt,
                onTap: () => onSelect(lt),
              ),
            ),
        ],
      ),
    );
  }
}

/// Border-width stepper slider (`1.0`–`12.0 pt`, `0.5` step).
class ShapeBorderWidthControl extends StatelessWidget {
  const ShapeBorderWidthControl({
    super.key,
    required this.strokeWidth,
    required this.onChanged,
  });

  final double strokeWidth;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return PopoverStepperSlider(
      label: l10n.shapePopoverBorderWidth,
      valueText: '${strokeWidth.toStringAsFixed(1)} pt',
      value: strokeWidth,
      min: 1.0,
      max: 12.0,
      step: 0.5,
      minusKey: const Key('shape_width_minus'),
      plusKey: const Key('shape_width_plus'),
      sliderKey: const Key('shape_width_slider'),
      onChanged: onChanged,
    );
  }
}

class _ShapeLineStyleSegment extends StatelessWidget {
  const _ShapeLineStyleSegment({
    super.key,
    required this.lineType,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final StrokeLineType lineType;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : const Color(0xFFCBD5E1);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 20,
              height: 10,
              child: CustomPaint(
                painter: SegmentLinePainter(lineType: lineType, color: fg),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Draws the 20x10 preview glyph inside a border-style segment.
class SegmentLinePainter extends CustomPainter {
  const SegmentLinePainter({required this.lineType, required this.color});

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
        canvas.drawLine(Offset(1, y), Offset(7, y), paint);
        canvas.drawLine(Offset(12, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dotted:
        paint.style = PaintingStyle.fill;
        for (final x in <double>[3, 10, 17]) {
          canvas.drawCircle(Offset(x, y), 1.5, paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant SegmentLinePainter oldDelegate) =>
      oldDelegate.lineType != lineType || oldDelegate.color != color;
}
