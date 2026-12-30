// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/canvas_controller.dart';
import '../../state/notebook_editor_controller.dart';

/// Compact live input & stroke diagnostics bar displayed at the bottom of the
/// editor when diagnostics mode is toggled on.
class DiagnosticsBar extends StatelessWidget {
  const DiagnosticsBar({super.key, required this.notebookController});

  final NotebookEditorController notebookController;

  static String _kindLabel(AppLocalizations l10n, PointerDeviceKind? kind) =>
      switch (kind) {
        PointerDeviceKind.stylus => l10n.diagInputStylus,
        PointerDeviceKind.invertedStylus => l10n.diagInputStylusEraser,
        PointerDeviceKind.touch => l10n.diagInputTouch,
        PointerDeviceKind.mouse => l10n.diagInputMouse,
        PointerDeviceKind.trackpad => l10n.diagInputTrackpad,
        _ => '—',
      };

  static String _formatRawPressure(double value) {
    if (!value.isFinite) return '—';
    if ((value - value.roundToDouble()).abs() < 1e-4) {
      return value.round().toString();
    }
    return value.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activePage = notebookController.currentPage;
    final controller = activePage.canvasController;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A).withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(12),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Color(0xFFE2E8F0),
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${l10n.diagPage(notebookController.currentPageIndex + 1, notebookController.pageCount)}'
                '${activePage.hasPdf ? ' (${l10n.commonPdf})' : ''}',
              ),
              const _DotSep(),
              ValueListenableBuilder<InputDiagnostics>(
                valueListenable: controller.diagnostics,
                builder: (context, d, _) {
                  final pressureTag = d.hasHardwarePressure
                      ? l10n.diagPressureHardware
                      : l10n.diagPressureSimulated;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.diagInput(_kindLabel(l10n, d.lastPointerKind))),
                      const _DotSep(),
                      Text(
                        l10n.diagPressureTelemetry(
                          pressureTag,
                          _formatRawPressure(d.rawPressure),
                          _formatRawPressure(d.pressureMin),
                          _formatRawPressure(d.pressureMax),
                          d.lastPressure.toStringAsFixed(2),
                          d.filteredPressure.toStringAsFixed(2),
                        ),
                      ),
                      const _DotSep(),
                      Text(l10n.diagStrokes(d.strokeCount)),
                      const _DotSep(),
                      Text(
                        l10n.diagPoints(
                          d.lastStrokeRawPoints,
                          d.lastStrokeCommittedPoints,
                        ),
                      ),
                      const _DotSep(),
                      Text(l10n.diagRejectedTouches(d.rejectedTouchEvents)),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DotSep extends StatelessWidget {
  const _DotSep();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: Text('·', style: TextStyle(color: Color(0xFF64748B))),
    );
  }
}
