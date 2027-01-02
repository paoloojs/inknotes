// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';

/// Expandable popover below [EditorToolbar] for tuning eraser radius,
/// highlighter width, curve smoothing, pressure simulation, and active page
/// surface/template settings.
class ToolTuningPanel extends StatelessWidget {
  const ToolTuningPanel({
    super.key,
    required this.state,
    required this.notifier,
    required this.notebook,
    required this.activePage,
    required this.isDark,
    required this.barBg,
    required this.barBorder,
    required this.fgPrimary,
    required this.fgMuted,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;
  final NotebookEditorController notebook;
  final EditorPageSession activePage;
  final bool isDark;
  final Color barBg;
  final Color barBorder;
  final Color fgPrimary;
  final Color fgMuted;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final viewportSize = MediaQuery.sizeOf(context);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxWidth = (viewportSize.width - 24).clamp(240.0, 680.0);
    final maxHeight = math.max(
      120.0,
      math.min(560.0, viewportSize.height - viewInsetsBottom - 100.0),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: Material(
          color: barBg,
          elevation: isDark ? 10 : 6,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: barBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.activeMode == EditorActiveMode.strokeEraser) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text(
                          l10n.eraserModePrecision,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: state.eraserMode == EraserMode.precision,
                        onSelected: (_) =>
                            notifier.setEraserMode(EraserMode.precision),
                        visualDensity: VisualDensity.compact,
                      ),
                      ChoiceChip(
                        label: Text(
                          l10n.eraserModeWholeStroke,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: state.eraserMode == EraserMode.wholeStroke,
                        onSelected: (_) =>
                            notifier.setEraserMode(EraserMode.wholeStroke),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _TuningSliderRow(
                    label: l10n.tuningEraserRadius,
                    valueText: '${state.eraserRadius.toStringAsFixed(0)} pt',
                    value: state.eraserRadius,
                    min: 4,
                    max: 40,
                    fgPrimary: fgPrimary,
                    fgMuted: fgMuted,
                    onChanged: notifier.setEraserRadius,
                  ),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      l10n.tuningEraseHighlightersOnly,
                      style: TextStyle(fontSize: 13, color: fgPrimary),
                    ),
                    value: state.eraseHighlightersOnly,
                    onChanged: notifier.setEraseHighlightersOnly,
                  ),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      l10n.eraserPopoverAutoDeselectTitle,
                      style: TextStyle(fontSize: 13, color: fgPrimary),
                    ),
                    value: state.eraserAutoDeselect,
                    onChanged: notifier.setEraserAutoDeselect,
                  ),
                ] else if (state.activeMode ==
                    EditorActiveMode.highlighter) ...[
                  _TuningSliderRow(
                    label: l10n.tuningHighlighterWidth,
                    valueText:
                        '${state.highlighterWidth.toStringAsFixed(1)} pt',
                    value: state.highlighterWidth,
                    min: 6.0,
                    max: 42.0,
                    fgPrimary: fgPrimary,
                    fgMuted: fgMuted,
                    onChanged: notifier.setHighlighterWidth,
                  ),
                ] else ...[
                  _TuningSliderRow(
                    label: l10n.tuningCurveSmoothing,
                    valueText: '${(state.smoothing * 100).round()}%',
                    value: state.smoothing,
                    min: 0.0,
                    max: 1.0,
                    fgPrimary: fgPrimary,
                    fgMuted: fgMuted,
                    onChanged: notifier.setSmoothing,
                  ),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      l10n.tuningSimulatePressure,
                      style: TextStyle(fontSize: 13, color: fgPrimary),
                    ),
                    value: state.simulatePressure,
                    onChanged: notifier.setSimulatePressure,
                  ),
                ],
                SwitchListTile.adaptive(
                  key: const Key('tuning_keep_screen_on_switch'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    l10n.toolbarKeepScreenOnTitle,
                    style: TextStyle(fontSize: 13, color: fgPrimary),
                  ),
                  subtitle: Text(
                    l10n.toolbarKeepScreenOnTooltip,
                    style: TextStyle(fontSize: 11, color: fgMuted),
                  ),
                  value: state.keepScreenOn,
                  onChanged: notifier.setKeepScreenOn,
                ),
                Divider(height: 16, color: barBorder),
                if (activePage.hasPdf || notebook.hasAnyPdfPages) ...[
                  Column(
                    key: const Key('tuning_pdf_filter_section'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TuningChipSection(
                        label: l10n.pdfReadingFilterLabel,
                        fgPrimary: fgPrimary,
                        chips: [
                          for (final filter in PdfReadingFilter.values)
                            ChoiceChip(
                              key: Key('pdf_filter_${filter.name}'),
                              label: Text(
                                localizedPdfReadingFilterLabel(l10n, filter),
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: state.pdfReadingFilter == filter,
                              onSelected: (_) =>
                                  notifier.setPdfReadingFilter(filter),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.pdfReadingFilterHint,
                        style: TextStyle(fontSize: 11, color: fgMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                if (!activePage.hasPdf) ...[
                  _TuningChipSection(
                    label: l10n.tuningPaperBackground,
                    fgPrimary: fgPrimary,
                    chips: [
                      for (final bg in PageBackground.values)
                        ChoiceChip(
                          label: Text(
                            localizedPageBackgroundLabel(l10n, bg),
                            style: const TextStyle(fontSize: 12),
                          ),
                          avatar: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Color(bg.colorArgb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF94A3B8),
                              ),
                            ),
                          ),
                          selected: activePage.background == bg,
                          onSelected: (_) {
                            notebook.setCurrentPageBackground(bg);
                            notifier.setPageBackground(bg);
                          },
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                _TuningChipSection(
                  label: l10n.tuningTemplate,
                  fgPrimary: fgPrimary,
                  chips: [
                    for (final t in PaperTemplate.values)
                      ChoiceChip(
                        label: Text(
                          localizedPaperTemplateLabel(l10n, t),
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: activePage.template == t,
                        onSelected: (_) {
                          notebook.setCurrentPageTemplate(t);
                          notifier.setPaperTemplate(t);
                        },
                        visualDensity: VisualDensity.compact,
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

class _TuningChipSection extends StatelessWidget {
  const _TuningChipSection({
    required this.label,
    required this.fgPrimary,
    required this.chips,
  });

  final String label;
  final Color fgPrimary;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) {
    final labelWidget = Text(
      label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: fgPrimary,
      ),
    );
    final chipWrap = Wrap(spacing: 6, runSpacing: 6, children: chips);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 380) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [labelWidget, const SizedBox(height: 6), chipWrap],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 6), child: labelWidget),
            const SizedBox(width: 10),
            Expanded(child: chipWrap),
          ],
        );
      },
    );
  }
}

class _TuningSliderRow extends StatelessWidget {
  const _TuningSliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.fgPrimary,
    required this.fgMuted,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final Color fgPrimary;
  final Color fgMuted;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final slider = Slider(
      value: value.clamp(min, max),
      min: min,
      max: max,
      onChanged: onChanged,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 380) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: fgMuted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    valueText,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: fgPrimary,
                    ),
                  ),
                ],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            SizedBox(
              width: 210,
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: fgMuted),
              ),
            ),
            Expanded(child: slider),
            SizedBox(
              width: 48,
              child: Text(
                valueText,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: fgPrimary,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
