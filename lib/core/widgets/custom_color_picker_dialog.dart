// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import 'color_picker_components.dart';

export 'color_picker_components.dart' show RainbowWheelButton;

/// Returns a high-contrast foreground color (dark slate on light covers,
/// crisp white on dark covers) for arbitrary custom ARGB colors.
Color adaptiveForegroundOnColor(Color background) {
  return ThemeData.estimateBrightnessForColor(background) == Brightness.light
      ? const Color(0xFF0F172A)
      : Colors.white;
}

/// Result returned by [showHsvColorPickerDialog].
final class ColorPickerResult {
  const ColorPickerResult({required this.argb, required this.saveToPalette});

  final int argb;
  final bool saveToPalette;
}

/// Opens a pure-Flutter HSV + Hex custom color picker dialog with palette-save
/// support (used by editor pen, highlighter, and shape tool popovers).
Future<ColorPickerResult?> showHsvColorPickerDialog(
  BuildContext context, {
  required int initialArgb,
  bool emphasizeSave = false,
}) => showDialog<ColorPickerResult>(
  context: context,
  builder: (_) => _HsvColorPickerDialog(
    initialArgb: 0xFF000000 | (initialArgb & 0x00FFFFFF),
    emphasizeSave: emphasizeSave,
  ),
);

/// Opens the pure-Flutter HSV + Hex custom color picker dialog for selecting a
/// single opaque ARGB color (e.g. notebook covers) without palette saving.
Future<int?> showCustomColorPickerDialog(
  BuildContext context, {
  required int initialArgb,
  bool showSaveToPalette = false,
}) async {
  final result = await showDialog<ColorPickerResult>(
    context: context,
    builder: (_) => _HsvColorPickerDialog(
      initialArgb: 0xFF000000 | (initialArgb & 0x00FFFFFF),
      emphasizeSave: false,
      showSaveToPalette: showSaveToPalette,
    ),
  );
  return result?.argb;
}

class _HsvColorPickerDialog extends StatefulWidget {
  const _HsvColorPickerDialog({
    required this.initialArgb,
    required this.emphasizeSave,
    this.showSaveToPalette = true,
  });

  final int initialArgb;
  final bool emphasizeSave;
  final bool showSaveToPalette;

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

    return Dialog(
      backgroundColor: const Color(0xFF161C27),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.colorPickerTitle,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFF1F5F9),
                ),
              ),
              const SizedBox(height: 14),
              // 2D Saturation / Value square
              SizedBox(
                height: 156,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    void pickAt(Offset local) {
                      final s = (local.dx / math.max(1.0, constraints.maxWidth))
                          .clamp(0.0, 1.0);
                      final v =
                          (1.0 -
                                  local.dy /
                                      math.max(1.0, constraints.maxHeight))
                              .clamp(0.0, 1.0);
                      _updateHsv(_hsv.withSaturation(s).withValue(v));
                    }

                    return GestureDetector(
                      key: const Key('color_picker_sv_box'),
                      onPanDown: (d) => pickAt(d.localPosition),
                      onPanUpdate: (d) => pickAt(d.localPosition),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: CustomPaint(painter: SvSquarePainter(hsv: _hsv)),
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
                      child: CustomPaint(painter: HueBarPainter(hue: _hsv.hue)),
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
                      key: Key(
                        widget.showSaveToPalette
                            ? 'color_picker_hex_field'
                            : 'custom_color_hex_field',
                      ),
                      controller: _hexController,
                      onChanged: _onHexChanged,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'[#0-9a-fA-F]'),
                        ),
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
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      l10n.commonCancel,
                      style: const TextStyle(color: Color(0xFF94A3B8)),
                    ),
                  ),
                  if (widget.showSaveToPalette) ...[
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
                  ] else
                    FilledButton(
                      key: const Key('custom_color_apply_button'),
                      onPressed: _hexHasError
                          ? null
                          : () => Navigator.of(context).pop(
                              ColorPickerResult(
                                argb: _currentArgb,
                                saveToPalette: false,
                              ),
                            ),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                      ),
                      child: Text(l10n.colorPickerApply),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
