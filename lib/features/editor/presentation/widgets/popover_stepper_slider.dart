// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';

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
    this.onClaimPointer,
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
  final ValueChanged<int>? onClaimPointer;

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
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFCBD5E1),
                      ),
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
                ],
              ),
            ),
            const SizedBox(width: 8),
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
              onClaimPointer: onClaimPointer,
              onTap: () => onChanged((clamped - step).clamp(min, max)),
            ),
            Expanded(
              child: Focus(
                canRequestFocus: false,
                descendantsAreFocusable: false,
                child: Listener(
                  onPointerDown: (e) => onClaimPointer?.call(e.pointer),
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: const Color(0xFF60A5FA),
                      inactiveTrackColor: const Color(0xFF2B3548),
                      thumbColor: Colors.white,
                      trackHeight: 3.2,
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 11,
                      ),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6.5,
                      ),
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
              ),
            ),
            _StepperMiniButton(
              key: plusKey,
              icon: Icons.add_rounded,
              tooltip: l10n.penPopoverIncreaseTooltip,
              enabled: canIncrease,
              onClaimPointer: onClaimPointer,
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
    this.onClaimPointer,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Listener(
        onPointerDown: (e) => onClaimPointer?.call(e.pointer),
        child: Material(
          color: const Color(0xFF1F2736),
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            canRequestFocus: false,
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
      ),
    );
  }
}
