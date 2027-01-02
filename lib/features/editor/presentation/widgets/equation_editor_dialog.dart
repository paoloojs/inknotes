// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/latex_engine.dart';
import '../../domain/page_objects.dart';
import '../../rendering/latex_painter.dart';

/// Result returned when the user confirms [EquationEditorDialog].
final class EquationEditorResult {
  const EquationEditorResult({
    required this.latex,
    required this.colorArgb,
    required this.colorFollowsTheme,
    required this.fontSizePt,
  });

  final String latex;
  final int colorArgb;
  final bool colorFollowsTheme;
  final double fontSizePt;
}

/// Opens the modal LaTeX equation editor dialog with live vector preview and
/// clickable STEM quick-symbol chips.
Future<EquationEditorResult?> showEquationEditorDialog(
  BuildContext context, {
  EquationPageObject? initialEquation,
  bool isDarkPaper = false,
}) {
  return showDialog<EquationEditorResult>(
    context: context,
    builder: (_) => EquationEditorDialog(
      initialEquation: initialEquation,
      isDarkPaper: isDarkPaper,
    ),
  );
}

/// Modal dialog for creating or editing an [EquationPageObject] with live
/// [LatexPainter] preview, STEM quick-insertion chips, font-size presets, and
/// adaptive/fixed ink colors.
class EquationEditorDialog extends StatefulWidget {
  const EquationEditorDialog({
    super.key,
    this.initialEquation,
    this.isDarkPaper = false,
  });

  final EquationPageObject? initialEquation;
  final bool isDarkPaper;

  @override
  State<EquationEditorDialog> createState() => _EquationEditorDialogState();
}

class _EquationEditorDialogState extends State<EquationEditorDialog> {
  static const List<double> _fontSizePresets = <double>[16, 20, 24, 30, 36];

  static const List<LatexStemChip> _extraStemChips = <LatexStemChip>[
    LatexStemChip(
      id: 'matrix',
      label: '(2×2)',
      snippet: r'\begin{pmatrix} a & b \\ c & d \end{pmatrix}',
    ),
    LatexStemChip(
      id: 'vec',
      label: 'x\u20D7',
      snippet: r'\vec{}',
      cursorBackOffset: 1,
    ),
    LatexStemChip(
      id: 'binom',
      label: '(ⁿₖ)',
      snippet: r'\binom{}{}',
      cursorBackOffset: 3,
    ),
    LatexStemChip(
      id: 'sum_limits',
      label: '∑ᵢⁿ',
      snippet: r'\sum_{}^{}',
      cursorBackOffset: 4,
    ),
    LatexStemChip(id: 'mathbb_r', label: 'ℝ', snippet: r'\mathbb{R}'),
  ];

  static final List<LatexStemChip> _stemChips = _mergeStemChips();

  static List<LatexStemChip> _mergeStemChips() {
    final seen = <String>{};
    return List<LatexStemChip>.unmodifiable([
      for (final chip in [...LatexEngine.stemChips, ..._extraStemChips])
        if (seen.add(chip.id)) chip,
    ]);
  }

  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  late int _colorArgb;
  late bool _colorFollowsTheme;
  late double _fontSizePt;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialEquation;
    _controller = TextEditingController(text: initial?.latex ?? '');
    _focusNode = FocusNode();
    _colorArgb = initial?.colorArgb ?? 0xFF1A1D24;
    _colorFollowsTheme = initial?.colorFollowsTheme ?? true;
    _fontSizePt = initial?.fontSizePt ?? 20.0;
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Color get _resolvedPreviewColor {
    if (_colorFollowsTheme) {
      return widget.isDarkPaper
          ? const Color(0xFFF1F5F9)
          : const Color(0xFF1A1D24);
    }
    return Color(_colorArgb);
  }

  void _insertChip(LatexStemChip chip) {
    final value = _controller.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid && selection.start >= 0
        ? selection.start.clamp(0, text.length)
        : text.length;
    final end = selection.isValid && selection.end >= 0
        ? selection.end.clamp(start, text.length)
        : start;
    final newText = text.replaceRange(start, end, chip.snippet);
    final rawCursor = start + chip.snippet.length - chip.cursorBackOffset;
    final cursorOffset = rawCursor.clamp(0, newText.length);
    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
    _focusNode.requestFocus();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop(
      EquationEditorResult(
        latex: trimmed,
        colorArgb: _colorArgb,
        colorFollowsTheme: _colorFollowsTheme,
        fontSizePt: _fontSizePt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isEditing = widget.initialEquation != null;

    final surfaceBg = isDark ? const Color(0xFF151C28) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF2B3548)
        : const Color(0xFFE2E8F0);
    final fgPrimary = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final inputBg = isDark ? const Color(0xFF1B2433) : const Color(0xFFF8FAFC);

    final previewBg = widget.isDarkPaper
        ? const Color(0xFF181C24)
        : const Color(0xFFFFFDF9);
    final previewBorder = widget.isDarkPaper
        ? const Color(0xFF334155)
        : const Color(0xFFCBD5E1);
    final previewMuted = widget.isDarkPaper
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);

    final maxDialogHeight = math.min(
      700.0,
      math.max(120.0, MediaQuery.sizeOf(context).height * 0.86),
    );

    return Dialog(
      key: const Key('equation_editor_dialog'),
      backgroundColor: surfaceBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxDialogHeight),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB)
                            .withValues(alpha: isDark ? 0.22 : 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.functions_rounded,
                        size: 19,
                        color: isDark
                            ? const Color(0xFF60A5FA)
                            : const Color(0xFF2563EB),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        isEditing
                            ? l10n.equationDialogEditTitle
                            : l10n.equationDialogTitle,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: fgPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.commonCancel,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded, size: 20, color: fgMuted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: borderColor),

              // Body
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Live vector preview panel
                    Text(
                      l10n.equationDialogPreviewLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fgMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      key: const Key('equation_live_preview'),
                      height: 92,
                      decoration: BoxDecoration(
                        color: previewBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: previewBorder),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _controller,
                        builder: (context, value, child) {
                          final trimmed = value.text.trim();
                          if (trimmed.isEmpty) {
                            return Center(
                              child: Text(
                                l10n.equationDialogPreviewEmpty,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontStyle: FontStyle.italic,
                                  color: previewMuted,
                                ),
                              ),
                            );
                          }
                          return CustomPaint(
                            size: Size.infinite,
                            painter: LatexPainter(
                              latex: trimmed,
                              fontSize: _fontSizePt,
                              color: _resolvedPreviewColor,
                              fitToBounds: true,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Monospace LaTeX input
                    TextField(
                      key: const Key('equation_latex_field'),
                      controller: _controller,
                      focusNode: _focusNode,
                      autofocus: true,
                      minLines: 2,
                      maxLines: 3,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13.5,
                        color: fgPrimary,
                      ),
                      decoration: InputDecoration(
                        labelText: l10n.equationDialogInputLabel,
                        hintText: l10n.equationDialogInputHint,
                        filled: true,
                        fillColor: inputBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: borderColor),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: borderColor),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: Color(0xFF2563EB),
                            width: 1.5,
                          ),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Clickable STEM quick-symbol chips
                    Text(
                      l10n.equationDialogQuickSymbols,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fgMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final chip in _stemChips)
                          _StemQuickChip(
                            key: Key('equation_chip_${chip.id}'),
                            label: chip.label,
                            isDark: isDark,
                            onTap: () => _insertChip(chip),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Font size selector
                    Text(
                      l10n.equationDialogFontSize,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fgMuted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final size in _fontSizePresets)
                          _FontSizeChip(
                            sizePt: size,
                            selected: (_fontSizePt - size).abs() < 0.5,
                            isDark: isDark,
                            onTap: () => setState(() => _fontSizePt = size),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Color selector (Adaptive Ink + Pen Palette)
                    Text(
                      l10n.equationDialogColor,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fgMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _AdaptiveInkSwatch(
                          tooltip: l10n.objectAutoAdaptive,
                          selected: _colorFollowsTheme,
                          isDark: isDark,
                          onTap: () =>
                              setState(() => _colorFollowsTheme = true),
                        ),
                        for (final argb in EditorToolState.penPalette)
                          _ColorSwatchCircle(
                            argb: argb,
                            selected: !_colorFollowsTheme && _colorArgb == argb,
                            isDark: isDark,
                            onTap: () => setState(() {
                              _colorFollowsTheme = false;
                              _colorArgb = argb;
                            }),
                          ),
                      ],
                    ),
                  ],
                ),
              ),

              Divider(height: 1, color: borderColor),

              // Footer actions
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(l10n.commonCancel),
                    ),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _controller,
                      builder: (context, value, child) {
                        final canSubmit = value.text.trim().isNotEmpty;
                        return FilledButton(
                          key: const Key('equation_confirm_button'),
                          onPressed: canSubmit ? _submit : null,
                          child: Text(
                            isEditing
                                ? l10n.commonSave
                                : l10n.equationDialogInsert,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StemQuickChip extends StatelessWidget {
  const _StemQuickChip({
    super.key,
    required this.label,
    required this.isDark,
    required this.onTap,
  });

  final String label;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF1F293B) : const Color(0xFFF1F5F9);
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              fontFamilyFallback: const <String>['InkNotesMath'],
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _FontSizeChip extends StatelessWidget {
  const _FontSizeChip({
    required this.sizePt,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final double sizePt;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? const Color(0xFF2563EB)
        : (isDark ? const Color(0xFF1F293B) : const Color(0xFFF1F5F9));
    final border = selected
        ? const Color(0xFF2563EB)
        : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1));
    final fg = selected
        ? Colors.white
        : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155));

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            '${sizePt.toInt()} pt',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _AdaptiveInkSwatch extends StatelessWidget {
  const _AdaptiveInkSwatch({
    required this.tooltip,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final String tooltip;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ring = selected
        ? const Color(0xFF2563EB)
        : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1));

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 28,
          height: 28,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: ring, width: selected ? 2.2 : 1.2),
          ),
          child: Container(
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: [0.5, 0.5],
                colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatchCircle extends StatelessWidget {
  const _ColorSwatchCircle({
    required this.argb,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final int argb;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ring = selected
        ? const Color(0xFF2563EB)
        : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1));

    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 28,
        height: 28,
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: ring, width: selected ? 2.2 : 1.2),
        ),
        child: Container(
          decoration: BoxDecoration(shape: BoxShape.circle, color: Color(argb)),
        ),
      ),
    );
  }
}
