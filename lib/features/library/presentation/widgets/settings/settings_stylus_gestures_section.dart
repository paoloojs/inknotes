// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/stylus/stylus_button_binding.dart';
import '../../../../../l10n/app_localizations.dart';
import 'settings_section_primitives.dart';

/// Formats the palm-rejection cooldown duration for display and semantics.
String formatPalmCooldownLabel(AppLocalizations l10n, int palmCooldownMs) {
  return palmCooldownMs <= 0
      ? l10n.settingsPalmCooldownOff
      : l10n.settingsPalmCooldownMsValue(palmCooldownMs);
}

/// Clamps [palmCooldownMs] into `[minMs, maxMs]` for the cooldown slider.
double clampPalmCooldownValue(
  int palmCooldownMs, {
  required int minMs,
  required int maxMs,
}) {
  return palmCooldownMs.clamp(minMs, maxMs).toDouble();
}

/// Stylus side-button, palm-rejection cooldown, multi-finger undo/redo, and
/// fit-zoom scroll axis lock controls for [SettingsDialog].
class SettingsStylusGesturesSection extends StatelessWidget {
  const SettingsStylusGesturesSection({
    super.key,
    required this.sideButtonOptions,
    this.stylusButtonBinding = StylusButtonBinding.none,
    this.onOpenStylusProbe,
    required this.palmCooldownMs,
    required this.minPalmCooldownMs,
    required this.maxPalmCooldownMs,
    this.palmCooldownDivisions = 15,
    required this.onPalmCooldownChanged,
    required this.multiFingerUndoRedoEnabled,
    required this.onMultiFingerUndoRedoChanged,
    required this.lockScrollAxisAtFitZoom,
    required this.onLockScrollAxisAtFitZoomChanged,
  });

  final List<SettingsOptionChipItem> sideButtonOptions;
  final StylusButtonBinding stylusButtonBinding;
  final VoidCallback? onOpenStylusProbe;
  final int palmCooldownMs;
  final int minPalmCooldownMs;
  final int maxPalmCooldownMs;
  final int palmCooldownDivisions;
  final ValueChanged<int> onPalmCooldownChanged;
  final bool multiFingerUndoRedoEnabled;
  final ValueChanged<bool> onMultiFingerUndoRedoChanged;
  final bool lockScrollAxisAtFitZoom;
  final ValueChanged<bool> onLockScrollAxisAtFitZoomChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = settingsSubTextColor(isDark: isDark);
    final palmCooldownLabel = formatPalmCooldownLabel(l10n, palmCooldownMs);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionHeader(
          title: l10n.settingsStylusGesturesSection,
          hint: l10n.settingsStylusGesturesHint,
        ),
        const SizedBox(height: 12),
        Text(
          l10n.settingsStylusSideButtonLabel,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        SettingsOptionChipRow(
          rowKey: const Key('settings_stylus_side_button'),
          items: sideButtonOptions,
        ),
        if (onOpenStylusProbe != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.04)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.settingsStylusProbeTitle,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        stylusButtonBinding.isCustom
                            ? l10n.settingsStylusBindingCustom(
                                stylusButtonBinding.displayToken,
                              )
                            : l10n.settingsStylusBindingDefault,
                        key: const Key('settings_stylus_binding_status'),
                        style: TextStyle(fontSize: 11.5, color: subColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('settings_open_stylus_probe_button'),
                  onPressed: onOpenStylusProbe,
                  icon: const Icon(Icons.sensors_rounded, size: 16),
                  label: Text(l10n.settingsStylusProbeOpenButton),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.settingsPalmCooldownLabel,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              palmCooldownLabel,
              key: const Key('settings_palm_cooldown_value'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? const Color(0xFF93C5FD)
                    : const Color(0xFF1D4ED8),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Semantics(
          label: l10n.settingsPalmCooldownLabel,
          child: Slider(
            key: const Key('settings_palm_cooldown_slider'),
            min: minPalmCooldownMs.toDouble(),
            max: maxPalmCooldownMs.toDouble(),
            divisions: palmCooldownDivisions,
            value: clampPalmCooldownValue(
              palmCooldownMs,
              minMs: minPalmCooldownMs,
              maxMs: maxPalmCooldownMs,
            ),
            label: palmCooldownLabel,
            semanticFormatterCallback: (v) =>
                formatPalmCooldownLabel(l10n, v.round()),
            onChanged: (v) => onPalmCooldownChanged(v.round()),
          ),
        ),
        Text(
          l10n.settingsPalmCooldownHint,
          style: TextStyle(fontSize: 11.5, color: subColor),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const Key('settings_multi_finger_undo_switch'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            l10n.settingsMultiFingerUndoRedoTitle,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            l10n.settingsMultiFingerUndoRedoSub,
            style: TextStyle(fontSize: 11.5, color: subColor),
          ),
          value: multiFingerUndoRedoEnabled,
          onChanged: onMultiFingerUndoRedoChanged,
        ),
        Semantics(
          toggled: lockScrollAxisAtFitZoom,
          label: l10n.settingsLockScrollAxisTitle,
          child: SwitchListTile(
            key: const Key('settings_lock_scroll_axis_switch'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              l10n.settingsLockScrollAxisTitle,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              l10n.settingsLockScrollAxisSub,
              style: TextStyle(fontSize: 11.5, color: subColor),
            ),
            value: lockScrollAxisAtFitZoom,
            onChanged: onLockScrollAxisAtFitZoomChanged,
          ),
        ),
      ],
    );
  }
}
