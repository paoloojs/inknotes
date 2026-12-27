// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../stylus/stylus_button_binding.dart';
import 'stylus_probe_pad.dart';

/// Opens the local offline [StylusProbeDialog] for live stylus hardware
/// inspection and per-device side-button learning.
Future<void> showStylusProbeDialog(
  BuildContext context, {
  required StylusButtonBinding initialBinding,
  required ValueChanged<StylusButtonBinding> onBindingChanged,
}) => showDialog<void>(
  context: context,
  builder: (_) => StylusProbeDialog(
    initialBinding: initialBinding,
    onBindingChanged: onBindingChanged,
  ),
);

/// Diagnostic dialog displaying real-time stylus hardware telemetry (device
/// kind, coordinates, pressure, tilt, orientation, pointer button bitmask, and
/// hardware `KeyEvent`s) alongside a guided "Learn Stylus Button" workflow.
///
/// 100% local and offline — zero network traffic, zero telemetry.
class StylusProbeDialog extends StatefulWidget {
  const StylusProbeDialog({
    super.key,
    required this.initialBinding,
    required this.onBindingChanged,
  });

  final StylusButtonBinding initialBinding;
  final ValueChanged<StylusButtonBinding> onBindingChanged;

  @override
  State<StylusProbeDialog> createState() => _StylusProbeDialogState();
}

enum _ProbeStatusKind { none, learned, reset }

class _StylusProbeDialogState extends State<StylusProbeDialog> {
  final ValueNotifier<StylusProbeTelemetry> _telemetry =
      ValueNotifier<StylusProbeTelemetry>(StylusProbeTelemetry.empty);
  final FocusNode _focusNode = FocusNode(debugLabel: 'StylusProbeFocus');

  late StylusButtonBinding _binding;
  bool _isLearning = false;
  _ProbeStatusKind _statusKind = _ProbeStatusKind.none;

  static final Set<LogicalKeyboardKey> _ignoredModifierKeys =
      <LogicalKeyboardKey>{
        LogicalKeyboardKey.shift,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.shiftRight,
        LogicalKeyboardKey.control,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.controlRight,
        LogicalKeyboardKey.alt,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.altRight,
        LogicalKeyboardKey.meta,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.metaRight,
      };

  @override
  void initState() {
    super.initState();
    _binding = widget.initialBinding;
    HardwareKeyboard.instance.addHandler(_handleHardwareKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKeyEvent);
    _focusNode.dispose();
    _telemetry.dispose();
    super.dispose();
  }

  static bool _isStylusLearningDevice(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus ||
      kind == PointerDeviceKind.unknown;

  void _handlePointerEvent(PointerEvent event, {required bool isDown}) {
    _telemetry.value = _telemetry.value.withPointerEvent(event, isDown: isDown);

    if (!_isLearning) return;
    if (event is! PointerHoverEvent &&
        event is! PointerDownEvent &&
        event is! PointerMoveEvent) {
      return;
    }
    if (!_isStylusLearningDevice(event.kind)) return;

    final learned = StylusButtonBinding.tryFromPointerButtons(event.buttons);
    if (learned == null) return;
    _commitLearnedBinding(learned);
  }

  bool _handleHardwareKeyEvent(KeyEvent event) {
    if (!mounted) return false;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _telemetry.value = _telemetry.value.withKeyEvent(event);
    }

    if (!_isLearning || event is! KeyDownEvent) return false;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() => _isLearning = false);
      return true;
    }
    if (_ignoredModifierKeys.contains(event.logicalKey)) {
      return false;
    }

    final rawLabel = event.logicalKey.keyLabel.trim().isNotEmpty
        ? event.logicalKey.keyLabel.trim()
        : (event.logicalKey.debugName ?? event.physicalKey.debugName);
    final learned = StylusButtonBinding.tryFromKeyIds(
      physicalKeyId: event.physicalKey.usbHidUsage,
      logicalKeyId: event.logicalKey.keyId,
      label: rawLabel,
    );
    if (learned == null) return false;
    _commitLearnedBinding(learned);
    return true;
  }

  void _commitLearnedBinding(StylusButtonBinding learned) {
    setState(() {
      _binding = learned;
      _isLearning = false;
      _statusKind = _ProbeStatusKind.learned;
    });
    widget.onBindingChanged(learned);
  }

  void _toggleLearning() {
    setState(() {
      _isLearning = !_isLearning;
      if (_isLearning) {
        _statusKind = _ProbeStatusKind.none;
      }
    });
    if (_isLearning) {
      _focusNode.requestFocus();
    }
  }

  void _resetBinding() {
    setState(() {
      _binding = StylusButtonBinding.none;
      _isLearning = false;
      _statusKind = _ProbeStatusKind.reset;
    });
    widget.onBindingChanged(StylusButtonBinding.none);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? Colors.white60 : const Color(0xFF475569);
    final bindingText = _binding.isCustom
        ? l10n.settingsStylusBindingCustom(_binding.displayToken)
        : l10n.settingsStylusBindingDefault;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      child: AlertDialog(
        key: const Key('stylus_probe_dialog'),
        titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        title: Row(
          children: [
            const Icon(Icons.draw_outlined, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.stylusProbeDialogTitle)),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.stylusProbeOfflineNote,
                  style: TextStyle(fontSize: 11.5, color: subColor),
                ),
                const SizedBox(height: 8),
                StylusProbePad(
                  telemetryListenable: _telemetry,
                  isLearning: _isLearning,
                  onPointerEvent: _handlePointerEvent,
                ),
                const SizedBox(height: 8),
                StylusProbeTelemetryPanel(telemetryListenable: _telemetry),
                const SizedBox(height: 8),
                Text(
                  l10n.stylusProbeActiveBindingLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  bindingText,
                  key: const Key('stylus_probe_active_binding'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _binding.isCustom
                        ? (isDark
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFF1D4ED8))
                        : subColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.stylusProbeIgnorePrimaryTipHint,
                  style: TextStyle(fontSize: 11, color: subColor),
                ),
                if (_statusKind != _ProbeStatusKind.none) ...[
                  const SizedBox(height: 8),
                  _ProbeConfirmationBanner(
                    key: const Key('stylus_probe_status_banner'),
                    message: _statusKind == _ProbeStatusKind.learned
                        ? l10n.stylusProbeLearnedConfirmation(
                            _binding.displayToken,
                          )
                        : l10n.stylusProbeResetConfirmation,
                    isDark: isDark,
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const Key('stylus_probe_learn_button'),
                      onPressed: _toggleLearning,
                      icon: Icon(
                        _isLearning
                            ? Icons.close_rounded
                            : Icons.sensors_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _isLearning
                            ? l10n.stylusProbeCancelLearnButton
                            : l10n.stylusProbeLearnButton,
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('stylus_probe_reset_button'),
                      onPressed: _binding.isCustom ? _resetBinding : null,
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: Text(l10n.stylusProbeResetButton),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            key: const Key('stylus_probe_done_button'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonDone),
          ),
        ],
      ),
    );
  }
}

class _ProbeConfirmationBanner extends StatelessWidget {
  const _ProbeConfirmationBanner({
    super.key,
    required this.message,
    required this.isDark,
  });

  final String message;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534);
    final bg = isDark
        ? const Color(0xFF166534).withValues(alpha: 0.28)
        : const Color(0xFFDCFCE7);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline_rounded, size: 16, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
