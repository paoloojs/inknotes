import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../rendering/stroke_renderer.dart';
import '../../state/editor_providers.dart';

/// Goodnotes-style dark floating popover for configuring the 4 writing pens
/// (Fountain Pen, Ballpoint, Brush Pen, Pencil) with a live rendered curve
/// preview, pressure sensitivity slider (0–100%), and stabilization slider (0–100%).
class PenSettingsPopover extends StatelessWidget {
  const PenSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;

  static const List<({EditorActiveMode mode, IconData icon})> _penTypes = [
    (mode: EditorActiveMode.fountainPen, icon: Icons.draw_rounded),
    (mode: EditorActiveMode.ballpoint, icon: Icons.edit_rounded),
    (mode: EditorActiveMode.brushPen, icon: Icons.brush_rounded),
    (mode: EditorActiveMode.pencil, icon: Icons.create_outlined),
  ];

  static const List<double> _widthPresets = <double>[
    1.5,
    3.0,
    5.0,
    8.0,
    14.0,
  ];

  static String _penHint(AppLocalizations l10n, EditorActiveMode mode) =>
      switch (mode) {
        EditorActiveMode.fountainPen => l10n.penFountainHint,
        EditorActiveMode.ballpoint => l10n.penBallpointHint,
        EditorActiveMode.brushPen => l10n.penBrushHint,
        EditorActiveMode.pencil => l10n.penPencilHint,
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activePen = state.selectedPenMode;
    final previewStyle = state.toStrokeStyle(overrideMode: activePen);

    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: const Color(0xFF161C27).withValues(alpha: 0.98),
          elevation: 12,
          shadowColor: Colors.black.withValues(alpha: 0.50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFF2B3548)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Live stroke curve preview
          Container(
            height: 76,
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

          // 2. 4 Pen type selector pills
          Row(
            children: [
              for (var i = 0; i < _penTypes.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _PenTypeOption(
                    icon: _penTypes[i].icon,
                    name: localizedPenLabel(l10n, _penTypes[i].mode),
                    hint: _penHint(l10n, _penTypes[i].mode),
                    selected: activePen == _penTypes[i].mode,
                    onTap: () => notifier.selectPenType(_penTypes[i].mode),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),

          // 3. One-tap thickness presets + sliders
          Row(
            children: [
              for (var i = 0; i < _widthPresets.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _WidthPresetChip(
                    widthPt: _widthPresets[i],
                    selected: (state.penWidth - _widthPresets[i]).abs() < 0.25,
                    onTap: () => notifier.setStrokeWidth(_widthPresets[i]),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          _DarkPopoverSlider(
            label: l10n.penPopoverThickness,
            valueText: '${state.penWidth.toStringAsFixed(1)} pt',
            value: state.penWidth,
            min: 0.8,
            max: 14.0,
            onChanged: notifier.setStrokeWidth,
          ),
          _DarkPopoverSlider(
            label: l10n.penPopoverPressureSensitivity,
            valueText: '${(state.pressureSensitivity * 100).round()}%',
            value: state.pressureSensitivity,
            min: 0.0,
            max: 1.0,
            onChanged: notifier.setPressureSensitivity,
          ),
          _DarkPopoverSlider(
            label: l10n.penPopoverStabilization,
            valueText: '${(state.streamline * 100).round()}%',
            value: state.streamline,
            min: 0.0,
            max: 1.0,
            onChanged: notifier.setStreamline,
          ),

          const SizedBox(height: 6),

          // 4. Compact line pattern selector
          Row(
            children: [
              Text(
                l10n.penPopoverLineType,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF94A3B8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final lt in StrokeLineType.values)
                      _DarkLineChip(
                        label: localizedLineTypeLabel(l10n, lt),
                        selected: state.penLineType == lt,
                        onTap: () => notifier.setPenLineType(lt),
                      ),
                  ],
                ),
              ),
            ],
          ),

          const Divider(height: 18, color: Color(0xFF2B3548)),

          // 5. Pen gestures toggles (Scribble-to-erase & Hold-to-Shape)
          _DarkGestureToggle(
            icon: Icons.auto_fix_off_rounded,
            title: l10n.penPopoverScribbleTitle,
            subtitle: l10n.penPopoverScribbleSub,
            value: state.scribbleToEraseEnabled,
            onChanged: notifier.setScribbleToErase,
          ),
          if (state.scribbleToEraseEnabled) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: _DarkGestureToggle(
                icon: Icons.layers_clear_outlined,
                title: l10n.penPopoverScribbleShapesTitle,
                subtitle: l10n.penPopoverScribbleShapesSub,
                value: state.scribbleEraseShapesAndHighlighters,
                onChanged: notifier.setScribbleEraseShapesAndHighlighters,
              ),
            ),
          ],
          const SizedBox(height: 6),
          _DarkGestureToggle(
            icon: Icons.category_outlined,
            title: l10n.penPopoverHoldToShapeTitle,
            subtitle: l10n.penPopoverHoldToShapeSub,
            value: state.holdToShapeEnabled,
            onChanged: notifier.setHoldToShape,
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

class _LiveStrokePreviewPainter extends CustomPainter {
  const _LiveStrokePreviewPainter({required this.style});

  final StrokeStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle dark guide centerline.
    final guidePaint = Paint()
      ..color = const Color(0xFF232D3F)
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(16, size.height * 0.5),
      Offset(size.width - 16, size.height * 0.5),
      guidePaint,
    );

    const sampleCount = 36;
    final padX = 24.0;
    final spanX = math.max(40.0, size.width - padX * 2);
    final midY = size.height * 0.5;
    final ampY = size.height * 0.28;

    // Synthesize a smooth S-wave with expressive pressure modulation
    // (light entry -> strong downstroke -> hairline upstroke -> firm swell -> tapered tail).
    final points = <StrokePoint>[];
    for (var i = 0; i < sampleCount; i++) {
      final t = i / (sampleCount - 1);
      final x = padX + spanX * t;
      final y = midY - math.sin(t * math.pi * 2.0) * ampY;

      // Expressive pressure envelope synced with curve peaks/troughs.
      final env = math.sin(t * math.pi);
      final wave = 0.5 + 0.45 * math.sin(t * math.pi * 2.5 - 0.35);
      final pressure = (0.14 + 0.84 * env * wave).clamp(0.10, 0.98);

      points.add(
        StrokePoint(
          x: x,
          y: y,
          pressure: pressure,
          timestampMicros: i * 11000,
        ),
      );
    }

    // Ensure dark ink colors remain clearly visible on the dark preview card.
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

class _PenTypeOption extends StatelessWidget {
  const _PenTypeOption({
    required this.icon,
    required this.name,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String name;
  final String hint;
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
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : const Color(0xFFE2E8F0),
                ),
              ),
              Text(
                hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  color: selected
                      ? Colors.white.withValues(alpha: 0.85)
                      : const Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        key: ValueKey('pen_width_preset_$label'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color:
                  selected ? const Color(0xFF60A5FA) : const Color(0xFF2F3A4E),
            ),
          ),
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
              const SizedBox(width: 5),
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
    );
  }
}

class _DarkPopoverSlider extends StatelessWidget {
  const _DarkPopoverSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 158,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xFFCBD5E1),
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: const Color(0xFF60A5FA),
              inactiveTrackColor: const Color(0xFF2B3548),
              thumbColor: Colors.white,
              trackHeight: 3.0,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _DarkLineChip extends StatelessWidget {
  const _DarkLineChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : const Color(0xFF2F3A4E),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}

class _DarkGestureToggle extends StatelessWidget {
  const _DarkGestureToggle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          icon,
          size: 16,
          color: value ? const Color(0xFF60A5FA) : const Color(0xFF64748B),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFE2E8F0),
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
        ),
        Transform.scale(
          scale: 0.82,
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
