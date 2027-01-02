// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/zoombox_controller.dart';
import 'zoombox_panel.dart';

/// Docked bottom magnified writing window (`ZoomboxPanel`) for paginated
/// notebooks.
class EditorZoomboxDock extends StatelessWidget {
  const EditorZoomboxDock({
    super.key,
    required this.zoomboxController,
    required this.notebookController,
    required this.zoomNotifier,
    required this.height,
    this.stylusSideButtonController,
    this.onSelectObject,
  });

  final ZoomboxController zoomboxController;
  final NotebookEditorController notebookController;
  final ValueNotifier<double> zoomNotifier;
  final double height;
  final StylusSideButtonController? stylusSideButtonController;
  final ValueChanged<String?>? onSelectObject;

  /// Computes a responsive zoombox height that never overflows short/landscape
  /// viewports with an open virtual keyboard.
  static double computeHeightForAvailableSpace(double availableHeight) {
    if (!availableHeight.isFinite || availableHeight <= 0.0) return 200.0;
    final maxAllowed = math.min(340.0, availableHeight * 0.5);
    final preferred = (availableHeight * 0.34).clamp(120.0, 340.0);
    return math.min(preferred, maxAllowed).clamp(0.0, 340.0);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: zoomboxController,
      builder: (context, _) {
        if (!zoomboxController.isEnabled || !notebookController.hasPages) {
          return const SizedBox.shrink();
        }
        final l10n = AppLocalizations.of(context)!;
        return LayoutBuilder(
          builder: (context, constraints) {
            final effectiveHeight = constraints.hasBoundedHeight
                ? math.min(height, constraints.maxHeight)
                : height;
            return SizedBox(
              height: effectiveHeight,
              child: Consumer(
                builder: (context, ref, _) {
                  final toolState = ref.watch(editorToolProvider);
                  return ZoomboxPanel(
                    controller: zoomboxController,
                    page: notebookController.currentPage,
                    toolState: toolState,
                    zoomNotifier: zoomNotifier,
                    resolveImageFile: notebookController.resolveImageFile,
                    stylusSideButtonController: stylusSideButtonController,
                    onSelectObject: onSelectObject,
                    labels: ZoomboxPanelLabels(
                      title: l10n.zoomboxTitle,
                      moveLeftTooltip: l10n.zoomboxMoveLeftTooltip,
                      moveRightTooltip: l10n.zoomboxMoveRightTooltip,
                      carriageReturnTooltip: l10n.zoomboxCarriageReturnTooltip,
                      autoAdvanceTooltip: l10n.zoomboxAutoAdvanceTooltip,
                      autoAdvanceLabel: l10n.zoomboxAutoAdvanceLabel,
                      zoomOutTooltip: l10n.zoomboxZoomOutTooltip,
                      zoomInTooltip: l10n.zoomboxZoomInTooltip,
                      closeTooltip: l10n.zoomboxCloseTooltip,
                    ),
                    onClose: () => zoomboxController.setEnabled(false),
                    onEraseAutoDeselect: () => ref
                        .read(editorToolProvider.notifier)
                        .returnToPreviousWritingTool(),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}

/// Stacks the main editor canvas above an optional responsive
/// [EditorZoomboxDock] sized from actual available workspace height.
class EditorWorkspaceWithZoombox extends StatelessWidget {
  const EditorWorkspaceWithZoombox({
    super.key,
    required this.canvas,
    required this.showZoombox,
    required this.zoomboxController,
    required this.notebookController,
    required this.zoomNotifier,
    this.stylusSideButtonController,
    this.onSelectObject,
  });

  final Widget canvas;
  final bool showZoombox;
  final ZoomboxController zoomboxController;
  final NotebookEditorController notebookController;
  final ValueNotifier<double> zoomNotifier;
  final StylusSideButtonController? stylusSideButtonController;
  final ValueChanged<String?>? onSelectObject;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availH = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        final zoomboxHeight = EditorZoomboxDock.computeHeightForAvailableSpace(
          availH,
        );
        return Column(
          children: [
            Expanded(child: canvas),
            if (showZoombox)
              EditorZoomboxDock(
                zoomboxController: zoomboxController,
                notebookController: notebookController,
                zoomNotifier: zoomNotifier,
                height: zoomboxHeight,
                stylusSideButtonController: stylusSideButtonController,
                onSelectObject: onSelectObject,
              ),
          ],
        );
      },
    );
  }
}
