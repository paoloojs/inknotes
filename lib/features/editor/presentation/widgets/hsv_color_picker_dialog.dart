import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';

/// Result returned by [showHsvColorPickerDialog].
final class ColorPickerResult {
  const ColorPickerResult({
    required this.argb,
    required this.saveToPalette,
  });

  final int argb;
  final bool saveToPalette;
}

/// Opens a pure-Flutter HSV + Hex custom color picker dialog.
Future<ColorPickerResult?> showHsvColorPickerDialog(
  BuildContext context, {
  required int initialArgb,
  bool emphasizeSave = false,
}) =>
    showDialog<ColorPickerResult>(
      context: context,
      builder: (_) => _HsvColorPickerDialog(
        initialArgb: 0xFF000000 | (initialArgb & 0x00FFFFFF),
        emphasizeSave: emphasizeSave,
      ),
    );

/// Circular conic-gradient rainbow wheel button for opening the HSV color picker.
class RainbowWheelButton extends StatelessWidget {
  const RainbowWheelButton({
    super.key,
    required this.tooltip,
    required this.onTap,
    this.size = 26,
  });

  final String tooltip;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(size),
        child: Container(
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
            border: Border.all(color: Colors.white54, width: 1.4),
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
        ),
      ),
    );
  }
}

/// Reusable dark-popover slider row with numeric readout, `-`/`+` stepper
/// buttons, and optional informational tooltip icon.
class PopoverStepperSlider extends StatelessWidget {
  const PopoverStepperSlider({
    super.key,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
    this.infoTooltip,
    this.minusKey,
    this.plusKey,
    this.sliderKey,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final double step;
  final ValueChanged<double> onChanged;
  final String? infoTooltip;
  final Key? minusKey;
  final Key? plusKey;
  final Key? sliderKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final clamped = value.clamp(min, max);
    final canDecrease = clamped > min + 1e-6;
    final canIncrease = clamped < max - 1e-6;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFFCBD5E1),
              ),
            ),
            if (infoTooltip != null) ...[
              const SizedBox(width: 5),
              Tooltip(
                message: infoTooltip!,
                child: const Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ],
            const Spacer(),
            Text(
              valueText,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            _StepperMiniButton(
              key: minusKey,
              icon: Icons.remove_rounded,
              tooltip: l10n.penPopoverDecreaseTooltip,
              enabled: canDecrease,
              onTap: () => onChanged((clamped - step).clamp(min, max)),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: const Color(0xFF60A5FA),
                  inactiveTrackColor: const Color(0xFF2B3548),
                  thumbColor: Colors.white,
                  trackHeight: 3.2,
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 11),
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                ),
                child: Slider(
                  key: sliderKey,
                  value: clamped,
                  min: min,
                  max: max,
                  onChanged: onChanged,
                ),
              ),
            ),
            _StepperMiniButton(
              key: plusKey,
              icon: Icons.add_rounded,
              tooltip: l10n.penPopoverIncreaseTooltip,
              enabled: canIncrease,
              onTap: () => onChanged((clamped + step).clamp(min, max)),
            ),
          ],
        ),
      ],
    );
  }
}

class _StepperMiniButton extends StatelessWidget {
  const _StepperMiniButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0xFF1F2736),
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(7),
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: const Color(0xFF2F3A4E)),
            ),
            child: Icon(
              icon,
              size: 14,
              color: enabled
                  ? const Color(0xFFE2E8F0)
                  : const Color(0xFF475569),
            ),
          ),
        ),
      ),
    );
  }
}

class _HsvColorPickerDialog extends StatefulWidget {
  const _HsvColorPickerDialog({
    required this.initialArgb,
    required this.emphasizeSave,
  });

  final int initialArgb;
  final bool emphasizeSave;

  @override
  State<_HsvColorPickerDialog> createState() => _HsvColorPickerDialogState();
}

class _HsvColorPickerDialogState extends State<_HsvColorPickerDialog> {
  late HSVColor _hsv;
  late TextEditingController _hexController;
  bool _hexHasError = false;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(Color(widget.initialArgb));
    _hexController = TextEditingController(
      text: _formatHex(widget.initialArgb),
    );
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  int get _currentArgb => _hsv.toColor().toARGB32() | 0xFF000000;

  static String _formatHex(int argb) =>
      (argb & 0x00FFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0');

  void _updateHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _hexHasError = false;
      final formatted = _formatHex(_currentArgb);
      if (_hexController.text.toUpperCase() != formatted) {
        _hexController.text = formatted;
      }
    });
  }

  void _onHexChanged(String raw) {
    final cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length != 6) {
      setState(() => _hexHasError = true);
      return;
    }
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) {
      setState(() => _hexHasError = true);
      return;
    }
    setState(() {
      _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed));
      _hexHasError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final previewColor = Color(_currentArgb);

    return AlertDialog(
      backgroundColor: const Color(0xFF161C27),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      title: Text(
        l10n.colorPickerTitle,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: Color(0xFFF1F5F9),
        ),
      ),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 2D Saturation / Value square
            SizedBox(
              height: 156,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  void pickAt(Offset local) {
                    final s =
                        (local.dx / math.max(1.0, constraints.maxWidth))
                            .clamp(0.0, 1.0);
                    final v = (1.0 -
                            local.dy / math.max(1.0, constraints.maxHeight))
                        .clamp(0.0, 1.0);
                    _updateHsv(_hsv.withSaturation(s).withValue(v));
                  }

                  return GestureDetector(
                    key: const Key('color_picker_sv_box'),
                    onPanDown: (d) => pickAt(d.localPosition),
                    onPanUpdate: (d) => pickAt(d.localPosition),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: CustomPaint(
                        painter: _SvSquarePainter(hsv: _hsv),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),

            // Hue rainbow bar
            SizedBox(
              height: 22,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  void pickHue(Offset local) {
                    final hue =
                        ((local.dx / math.max(1.0, constraints.maxWidth))
                                .clamp(0.0, 1.0)) *
                            360.0;
                    _updateHsv(_hsv.withHue(hue % 360.0));
                  }

                  return GestureDetector(
                    key: const Key('color_picker_hue_bar'),
                    onPanDown: (d) => pickHue(d.localPosition),
                    onPanUpdate: (d) => pickHue(d.localPosition),
                    child: CustomPaint(
                      painter: _HueBarPainter(hue: _hsv.hue),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),

            // Preview swatch + Hex text field
            Row(
              children: [
                Container(
                  key: const Key('color_picker_preview_swatch'),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: previewColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white30, width: 1.4),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    key: const Key('color_picker_hex_field'),
                    controller: _hexController,
                    onChanged: _onHexChanged,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                      LengthLimitingTextInputFormatter(7),
                    ],
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFF1F5F9),
                      letterSpacing: 1.0,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixText: '#',
                      prefixStyle: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontWeight: FontWeight.w700,
                      ),
                      labelText: l10n.colorPickerHexLabel,
                      labelStyle: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF94A3B8),
                      ),
                      filled: true,
                      fillColor: const Color(0xFF0E131B),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(
                          color: _hexHasError
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF2B3548),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(
                          color: _hexHasError
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF60A5FA),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            l10n.commonCancel,
            style: const TextStyle(color: Color(0xFF94A3B8)),
          ),
        ),
        if (!widget.emphasizeSave)
          TextButton(
            key: const Key('color_picker_apply_button'),
            onPressed: _hexHasError
                ? null
                : () => Navigator.of(context).pop(
                      ColorPickerResult(
                        argb: _currentArgb,
                        saveToPalette: false,
                      ),
                    ),
            child: Text(
              l10n.colorPickerApply,
              style: const TextStyle(color: Color(0xFF93C5FD)),
            ),
          ),
        FilledButton.icon(
          key: const Key('color_picker_save_button'),
          onPressed: _hexHasError
              ? null
              : () => Navigator.of(context).pop(
                    ColorPickerResult(
                      argb: _currentArgb,
                      saveToPalette: true,
                    ),
                  ),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: Text(l10n.colorPickerSaveToPalette),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }
}

class _SvSquarePainter extends CustomPainter {
  const _SvSquarePainter({required this.hsv});

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pureHue = HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor();

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[Colors.white, pureHue],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Colors.transparent, Colors.black],
        ).createShader(rect),
    );

    final thumb = Offset(
      hsv.saturation * size.width,
      (1.0 - hsv.value) * size.height,
    );
    canvas.drawCircle(
      thumb,
      7.0,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    canvas.drawCircle(
      thumb,
      7.0,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant _SvSquarePainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

class _HueBarPainter extends CustomPainter {
  const _HueBarPainter({required this.hue});

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final trackRect = Rect.fromLTWH(0, size.height * 0.22, size.width, size.height * 0.56);
    final rrect = RRect.fromRectAndRadius(trackRect, const Radius.circular(6));
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = const LinearGradient(
          colors: <Color>[
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ).createShader(trackRect),
    );

    final thumbX = (hue / 360.0).clamp(0.0, 1.0) * size.width;
    final center = Offset(thumbX, size.height * 0.5);
    canvas.drawCircle(
      center,
      8.0,
      Paint()..color = HSVColor.fromAHSV(1.0, hue, 1.0, 1.0).toColor(),
    );
    canvas.drawCircle(
      center,
      8.0,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _HueBarPainter oldDelegate) =>
      oldDelegate.hue != hue;
}
