// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../rendering/stroke_renderer.dart';
import '../../state/editor_providers.dart';
import 'popover_stepper_slider.dart';

/// Dark floating popover for configuring one of the 3 independent toolbar pens
/// (`Pen 1` / `Pen 2` / `Pen 3`) with a live sinusoidal preview, pen type cards,
/// segmented line style selector, per-slot Hold for straight line toggle,
/// thickness & stabilization steppers/sliders, and 9-color + custom HSV palette.
class PenSettingsPopover extends StatelessWidget {
  const PenSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
    this.onClose,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;
  final VoidCallback? onClose;

  static const List<({EditorActiveMode mode, IconData icon})> _penTypes = [
    (mode: EditorActiveMode.ballpoint, icon: Icons.edit_rounded),
    (mode: EditorActiveMode.fountainPen, icon: Icons.draw_rounded),
    (mode: EditorActiveMode.brushPen, icon: Icons.brush_rounded),
    (mode: EditorActiveMode.pencil, icon: Icons.create_outlined),
  ];

  static const List<double> _widthPresets = <double>[1.5, 3.0, 5.0, 8.0, 14.0];

  Future<void> _openColorPicker(
    BuildContext context, {
    required bool emphasizeSave,
  }) async {
    final result = await showHsvColorPickerDialog(
      context,
      initialArgb: state.penColorArgb,
      emphasizeSave: emphasizeSave,
    );
    if (result == null) return;
    if (result.saveToPalette) {
      notifier.addCustomPenColor(result.argb);
    } else {
      notifier.setColor(result.argb);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activePen = state.selectedPenMode;
    final slotNumber = state.activePenSlotIndex + 1;
    final activeSlot = state.activePenSlot;
    final previewStyle = state.toStrokeStyle(overrideMode: activePen);

    final maxWidth = (MediaQuery.sizeOf(context).width - 24).clamp(
      240.0,
      420.0,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 560),
        child: Material(
          key: const Key('pen_settings_popover'),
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
                // Header: Pen 1 / Pen 2 / Pen 3
                Row(
                  children: [
                    _SlotIndicatorDot(slot: activeSlot),
                    const SizedBox(width: 8),
                    Text(
                      l10n.penSlotTitle(slotNumber),
                      key: const Key('pen_popover_title'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF1F5F9),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F2736),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF2F3A4E)),
                      ),
                      child: Text(
                        localizedPenLabel(l10n, activePen),
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF94A3B8),
                        ),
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

                // 1. Live sinusoidal stroke preview
                Container(
                  key: const Key('pen_live_preview'),
                  height: 68,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E131B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF242D3E)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: CustomPaint(
                      painter: _LiveStrokePreviewPainter(style: previewStyle),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // 2. Pen type selector cards (Ballpoint, Fountain, Brush, Pencil)
                Row(
                  children: [
                    for (var i = 0; i < _penTypes.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: _PenTypeCard(
                          key: Key('pen_type_${_penTypes[i].mode.name}'),
                          icon: _penTypes[i].icon,
                          name: localizedPenLabel(l10n, _penTypes[i].mode),
                          selected: activePen == _penTypes[i].mode,
                          onTap: () =>
                              notifier.selectPenType(_penTypes[i].mode),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),

                // 3. Segmented Line Style selector (Solid, Dashed, Dotted)
                Container(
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
                          child: _SegmentedLineOption(
                            key: Key('pen_line_type_${lt.name}'),
                            lineType: lt,
                            label: localizedLineTypeLabel(l10n, lt),
                            selected: state.penLineType == lt,
                            onTap: () => notifier.setPenLineType(lt),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // 4. Hold for straight line toggle (per-slot) + info tooltip
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1B2332),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF2B3548)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.straighten_rounded,
                        size: 16,
                        color: state.holdToShapeEnabled
                            ? const Color(0xFF60A5FA)
                            : const Color(0xFF64748B),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                l10n.penPopoverHoldStraightLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Tooltip(
                              message: l10n.penPopoverHoldStraightLineTooltip,
                              child: const Icon(
                                Icons.info_outline_rounded,
                                size: 14,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Transform.scale(
                        scale: 0.80,
                        child: Switch.adaptive(
                          key: const Key('pen_hold_straight_line_switch'),
                          value: state.holdToShapeEnabled,
                          onChanged: notifier.setHoldToShape,
                          activeTrackColor: const Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // 5. One-tap thickness presets + Thickness slider with -/+ steppers
                Row(
                  children: [
                    for (var i = 0; i < _widthPresets.length; i++) ...[
                      if (i > 0) const SizedBox(width: 5),
                      Expanded(
                        child: _WidthPresetChip(
                          widthPt: _widthPresets[i],
                          selected:
                              (state.penWidth - _widthPresets[i]).abs() < 0.25,
                          onTap: () =>
                              notifier.setStrokeWidth(_widthPresets[i]),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                PopoverStepperSlider(
                  label: l10n.penPopoverThickness,
                  valueText: '${state.penWidth.toStringAsFixed(1)} pt',
                  value: state.penWidth,
                  min: 0.8,
                  max: 14.0,
                  step: 0.5,
                  minusKey: const Key('pen_thickness_minus'),
                  plusKey: const Key('pen_thickness_plus'),
                  sliderKey: const Key('pen_thickness_slider'),
                  onChanged: notifier.setStrokeWidth,
                ),
                const SizedBox(height: 6),

                // 6. Stabilization (streamline) with info tooltip + -/+ steppers
                PopoverStepperSlider(
                  label: l10n.penPopoverStabilization,
                  infoTooltip: l10n.penPopoverStabilizationTooltip,
                  valueText: '${(state.streamline * 100).round()}%',
                  value: state.streamline,
                  min: 0.0,
                  max: 1.0,
                  step: 0.05,
                  minusKey: const Key('pen_stabilization_minus'),
                  plusKey: const Key('pen_stabilization_plus'),
                  sliderKey: const Key('pen_stabilization_slider'),
                  onChanged: notifier.setStreamline,
                ),

                const Divider(height: 18, color: Color(0xFF2B3548)),

                // 7. Color palette: 9 predefined swatches + custom colors + `+` + rainbow wheel
                Text(
                  l10n.penPopoverColorLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // 1st of 9 predefined swatches: Adaptive Ink (White/Black auto)
                    Tooltip(
                      message: l10n.toolbarAdaptiveInkTooltip,
                      child: GestureDetector(
                        key: const Key('pen_color_adaptive'),
                        onTap: notifier.setAdaptivePenColor,
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              stops: [0.5, 0.5],
                              colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                            ),
                            border: Border.all(
                              color: state.penColorFollowsTheme
                                  ? const Color(0xFF60A5FA)
                                  : Colors.white38,
                              width: state.penColorFollowsTheme ? 2.6 : 1.1,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Remaining 8 predefined swatches (Black, Red, Cyan, Green, Yellow, Orange, Purple, Blue)
                    for (final argb in EditorToolState.penPopoverFixedPalette)
                      _PenColorSwatch(
                        key: Key('pen_color_${argb.toRadixString(16)}'),
                        argb: argb,
                        selected:
                            !state.penColorFollowsTheme &&
                            state.penColorArgb == argb,
                        onTap: () => notifier.setColor(argb),
                      ),
                    // Saved per-slot custom colors
                    for (final customArgb in activeSlot.customColors)
                      Tooltip(
                        message: l10n.penPopoverRemoveCustomColorHint,
                        child: _PenColorSwatch(
                          key: Key(
                            'pen_custom_color_${customArgb.toRadixString(16)}',
                          ),
                          argb: customArgb,
                          selected:
                              !state.penColorFollowsTheme &&
                              state.penColorArgb == customArgb,
                          onTap: () => notifier.setColor(customArgb),
                          onLongPress: () =>
                              notifier.removeCustomPenColor(customArgb),
                        ),
                      ),
                    // `+` button to save a new custom color for this pen slot
                    Tooltip(
                      message: l10n.penPopoverAddCustomColorTooltip,
                      child: InkWell(
                        key: const Key('pen_add_custom_color_button'),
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
                    // Rainbow wheel HSV + Hex color picker trigger
                    RainbowWheelButton(
                      key: const Key('pen_color_wheel_button'),
                      tooltip: l10n.penPopoverColorWheelTooltip,
                      onTap: () =>
                          _openColorPicker(context, emphasizeSave: false),
                    ),
                  ],
                ),

                const Divider(height: 18, color: Color(0xFF2B3548)),

                // 8. Pressure sensitivity & Scribble-to-erase (compact)
                PopoverStepperSlider(
                  label: l10n.penPopoverPressureSensitivity,
                  valueText: '${(state.pressureSensitivity * 100).round()}%',
                  value: state.pressureSensitivity,
                  min: 0.0,
                  max: 1.0,
                  step: 0.05,
                  onChanged: notifier.setPressureSensitivity,
                ),
                const SizedBox(height: 4),
                _CompactToggleRow(
                  icon: Icons.auto_fix_off_rounded,
                  title: l10n.penPopoverScribbleTitle,
                  value: state.scribbleToEraseEnabled,
                  onChanged: notifier.setScribbleToErase,
                ),
                if (state.scribbleToEraseEnabled)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: _CompactToggleRow(
                      icon: Icons.layers_clear_outlined,
                      title: l10n.penPopoverScribbleShapesTitle,
                      value: state.scribbleEraseShapesAndHighlighters,
                      onChanged: notifier.setScribbleEraseShapesAndHighlighters,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SlotIndicatorDot extends StatelessWidget {
  const _SlotIndicatorDot({required this.slot});

  final PenSlotConfig slot;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: slot.colorFollowsTheme
          ? BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: [0.5, 0.5],
                colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
              ),
              border: Border.all(color: Colors.white54, width: 0.9),
            )
          : BoxDecoration(
              shape: BoxShape.circle,
              color: Color(slot.colorArgb),
              border: Border.all(color: Colors.white38, width: 0.9),
            ),
    );
  }
}

class _LiveStrokePreviewPainter extends CustomPainter {
  const _LiveStrokePreviewPainter({required this.style});

  final StrokeStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final guidePaint = Paint()
      ..color = const Color(0xFF232D3F)
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(16, size.height * 0.5),
      Offset(size.width - 16, size.height * 0.5),
      guidePaint,
    );

    const sampleCount = 36;
    const padX = 24.0;
    final spanX = math.max(40.0, size.width - padX * 2);
    final midY = size.height * 0.5;
    final ampY = size.height * 0.28;

    final points = <StrokePoint>[];
    for (var i = 0; i < sampleCount; i++) {
      final t = i / (sampleCount - 1);
      final x = padX + spanX * t;
      final y = midY - math.sin(t * math.pi * 2.0) * ampY;
      final env = math.sin(t * math.pi);
      final wave = 0.5 + 0.45 * math.sin(t * math.pi * 2.5 - 0.35);
      final pressure = (0.14 + 0.84 * env * wave).clamp(0.10, 0.98);
      points.add(
        StrokePoint(x: x, y: y, pressure: pressure, timestampMicros: i * 11000),
      );
    }

    final previewStyle = style.colorFollowsTheme
        ? style
        : (style.colorArgb == 0xFF1A1D24
              ? style.copyWith(colorArgb: 0xFFF1F5F9)
              : style);

    StrokeRenderer.drawRawStroke(
      canvas,
      points,
      previewStyle,
      isDarkBackground: true,
    );
  }

  @override
  bool shouldRepaint(covariant _LiveStrokePreviewPainter oldDelegate) =>
      oldDelegate.style != style;
}

class _PenTypeCard extends StatelessWidget {
  const _PenTypeCard({
    super.key,
    required this.icon,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected
                  ? const Color(0xFF60A5FA)
                  : const Color(0xFF2F3A4E),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? Colors.white : const Color(0xFFCBD5E1),
              ),
              const SizedBox(height: 4),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : const Color(0xFFE2E8F0),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentedLineOption extends StatelessWidget {
  const _SegmentedLineOption({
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
              width: 22,
              height: 10,
              child: CustomPaint(
                painter: _LineStyleIconPainter(lineType: lineType, color: fg),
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

class _LineStyleIconPainter extends CustomPainter {
  const _LineStyleIconPainter({required this.lineType, required this.color});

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
        canvas.drawLine(Offset(1, y), Offset(8, y), paint);
        canvas.drawLine(Offset(13, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dotted:
        paint.style = PaintingStyle.fill;
        for (final x in <double>[3, 11, 19]) {
          canvas.drawCircle(Offset(x, y), 1.6, paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _LineStyleIconPainter oldDelegate) =>
      oldDelegate.lineType != lineType || oldDelegate.color != color;
}

class _WidthPresetChip extends StatelessWidget {
  const _WidthPresetChip({
    required this.widthPt,
    required this.selected,
    required this.onTap,
  });

  final double widthPt;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = widthPt == widthPt.roundToDouble()
        ? '${widthPt.round()}'
        : widthPt.toStringAsFixed(1);
    final dotSize = (2.5 + widthPt * 0.65).clamp(3.0, 11.0);

    return Material(
      color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        key: ValueKey('pen_width_preset_$label'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? const Color(0xFF60A5FA)
                  : const Color(0xFF2F3A4E),
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    color: selected ? Colors.white : const Color(0xFFCBD5E1),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '${label}pt',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : const Color(0xFFE2E8F0),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PenColorSwatch extends StatelessWidget {
  const _PenColorSwatch({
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
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : Colors.white30,
            width: selected ? 2.6 : 1.1,
          ),
        ),
        child: selected
            ? Icon(
                Icons.check_rounded,
                size: 14,
                color: isLight ? const Color(0xFF0F172A) : Colors.white,
              )
            : null,
      ),
    );
  }
}

class _CompactToggleRow extends StatelessWidget {
  const _CompactToggleRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          icon,
          size: 15,
          color: value ? const Color(0xFF60A5FA) : const Color(0xFF64748B),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: Color(0xFFCBD5E1),
            ),
          ),
        ),
        Transform.scale(
          scale: 0.76,
          child: Switch.adaptive(
            value: value,
            onChanged: onChanged,
            activeTrackColor: const Color(0xFF2563EB),
          ),
        ),
      ],
    );
  }
}
