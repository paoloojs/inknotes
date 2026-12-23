// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/editor_providers.dart';
import 'popover_stepper_slider.dart';

/// Dark floating popover for configuring the Highlighter tool with a live
/// translucent text-highlighting preview card, thickness slider with `-`/`+`
/// steppers, 8 dedicated highlighter colors, custom colors, and HSV picker.
class HighlighterSettingsPopover extends StatelessWidget {
  const HighlighterSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
    this.onClose,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;
  final VoidCallback? onClose;

  Future<void> _openColorPicker(
    BuildContext context, {
    required bool emphasizeSave,
  }) async {
    final result = await showHsvColorPickerDialog(
      context,
      initialArgb: state.highlighterColorArgb,
      emphasizeSave: emphasizeSave,
    );
    if (result == null) return;
    if (result.saveToPalette) {
      notifier.addCustomHighlighterColor(result.argb);
    } else {
      notifier.setHighlighterColor(result.argb);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    final viewportSize = MediaQuery.sizeOf(context);
    final maxWidth = (viewportSize.width - 24).clamp(240.0, 370.0);
    final maxHeight = (viewportSize.height - 160).clamp(220.0, 520.0);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: Material(
          key: const Key('highlighter_settings_popover'),
          color: const Color(0xFF161C27).withValues(alpha: 0.98),
          elevation: 12,
          shadowColor: Colors.black.withValues(alpha: 0.50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFF2B3548)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(state.highlighterColorArgb),
                        border: Border.all(color: Colors.white38),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.highlighterPopoverTitle,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF1F5F9),
                      ),
                    ),
                    const Spacer(),
                    if (onClose != null)
                      InkWell(
                        onTap: onClose,
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // Live Highlighter Preview Card
                Container(
                  key: const Key('highlighter_preview_card'),
                  height: 74,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFDF9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF2B3548)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CustomPaint(
                          size: const Size(double.infinity, 74),
                          painter: _HighlighterBandPreviewPainter(
                            color: Color(state.highlighterColorArgb),
                            widthPt: state.highlighterWidth,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            l10n.highlighterPreviewSample,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1A1D24),
                              letterSpacing: 0.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Thickness slider + `-`/`+` steppers
                PopoverStepperSlider(
                  label: l10n.penPopoverThickness,
                  valueText: '${state.highlighterWidth.toStringAsFixed(1)} pt',
                  value: state.highlighterWidth,
                  min: 6.0,
                  max: 42.0,
                  step: 2.0,
                  minusKey: const Key('highlighter_thickness_minus'),
                  plusKey: const Key('highlighter_thickness_plus'),
                  sliderKey: const Key('highlighter_thickness_slider'),
                  onChanged: notifier.setHighlighterWidth,
                ),
                const SizedBox(height: 10),

                // Color palette label
                Text(
                  l10n.penPopoverColorLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
                const SizedBox(height: 8),

                // 8 dedicated highlighter colors + custom colors + `+` + wheel
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final argb
                        in EditorToolState.highlighterPopoverPalette)
                      _HighlighterColorSwatch(
                        key: Key('highlighter_color_${argb.toRadixString(16)}'),
                        argb: argb,
                        selected: state.highlighterColorArgb == argb,
                        onTap: () => notifier.setHighlighterColor(argb),
                      ),
                    for (final customArgb in state.highlighterCustomColors)
                      Tooltip(
                        message: l10n.penPopoverRemoveCustomColorHint,
                        child: _HighlighterColorSwatch(
                          key: Key(
                            'highlighter_custom_color_${customArgb.toRadixString(16)}',
                          ),
                          argb: customArgb,
                          selected: state.highlighterColorArgb == customArgb,
                          onTap: () => notifier.setHighlighterColor(customArgb),
                          onLongPress: () =>
                              notifier.removeCustomHighlighterColor(customArgb),
                        ),
                      ),
                    Tooltip(
                      message: l10n.penPopoverAddCustomColorTooltip,
                      child: InkWell(
                        key: const Key('highlighter_add_custom_color_button'),
                        onTap: () =>
                            _openColorPicker(context, emphasizeSave: true),
                        borderRadius: BorderRadius.circular(26),
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF1F2736),
                            border: Border.all(
                              color: const Color(0xFF475569),
                              width: 1.2,
                            ),
                          ),
                          child: const Icon(
                            Icons.add_rounded,
                            size: 16,
                            color: Color(0xFFE2E8F0),
                          ),
                        ),
                      ),
                    ),
                    RainbowWheelButton(
                      key: const Key('highlighter_color_wheel_button'),
                      tooltip: l10n.penPopoverColorWheelTooltip,
                      onTap: () =>
                          _openColorPicker(context, emphasizeSave: false),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HighlighterBandPreviewPainter extends CustomPainter {
  const _HighlighterBandPreviewPainter({
    required this.color,
    required this.widthPt,
  });

  final Color color;
  final double widthPt;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle notebook rule line for realism.
    final rulePaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(14, size.height * 0.68),
      Offset(size.width - 14, size.height * 0.68),
      rulePaint,
    );

    final strokeH = widthPt.clamp(6.0, 42.0);
    final bandPaint = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..strokeWidth = strokeH
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // Gentle hand-drawn highlighter sweep across the sample text.
    final path = Path()
      ..moveTo(28, size.height * 0.52)
      ..quadraticBezierTo(
        size.width * 0.50,
        size.height * 0.47,
        size.width - 28,
        size.height * 0.51,
      );
    canvas.drawPath(path, bandPaint);
  }

  @override
  bool shouldRepaint(covariant _HighlighterBandPreviewPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.widthPt != widthPt;
}

class _HighlighterColorSwatch extends StatelessWidget {
  const _HighlighterColorSwatch({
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
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Color(argb),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : Colors.white30,
            width: selected ? 2.6 : 1.1,
          ),
        ),
        child: selected
            ? const Icon(
                Icons.check_rounded,
                size: 14,
                color: Color(0xFF0F172A),
              )
            : null,
      ),
    );
  }
}
