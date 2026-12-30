// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: zoomboxController,
      builder: (context, _) {
        if (!zoomboxController.isEnabled || !notebookController.hasPages) {
          return const SizedBox.shrink();
        }
        final l10n = AppLocalizations.of(context)!;
        return SizedBox(
          height: height,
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
  }
}
