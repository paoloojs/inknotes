// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../state/canvas_controller.dart';
import '../../../state/editor_providers.dart';
import '../../../state/notebook_editor_controller.dart';
import 'toolbar_icon_buttons.dart';
import 'toolbar_layout_metrics.dart';

/// Discreet, semi-transparent floating `Undo / Redo` pill anchored in the
/// top-left corner of the canvas just beneath the main toolbar for effortless
/// thumb reach while writing.
///
/// Positioned clear of the top toolbar (`top: 12..60`), centered tool popovers,
/// the internal-link back pill (offset right/below), bottom floating SnackBars,
/// the Zoom pill & Portrait page indicator (bottom-right), `ZoomboxPanel`
/// (bottom dock), `BackToPagePillOverlay` (center edges), save status &
/// diagnostics (bottom-left), and whiteboard minimap (bottom-right).
class EditorFloatingUndoRedoOverlay extends StatelessWidget {
  const EditorFloatingUndoRedoOverlay({
    super.key,
    required this.notebookController,
    required this.isZenMode,
    this.availableWidth,
  });

  final NotebookEditorController notebookController;
  final ValueListenable<bool> isZenMode;
  final double? availableWidth;

  @override
  Widget build(BuildContext context) {
    final width = availableWidth ?? MediaQuery.sizeOf(context).width;
    final isNarrow = width < ToolbarLayoutMetrics.fullTargetWidthThreshold;

    return Positioned(
      left: isNarrow ? 10 : 16,
      top: 68,
      child: ValueListenableBuilder<bool>(
        valueListenable: isZenMode,
        builder: (context, isZen, _) {
          if (isZen) return const SizedBox.shrink();
          return Consumer(
            builder: (context, ref, _) {
              final readOnly = ref.watch(
                editorToolProvider.select((s) => s.readOnlyMode),
              );
              if (readOnly) return const SizedBox.shrink();
              return ListenableBuilder(
                listenable: notebookController,
                builder: (context, _) {
                  if (!notebookController.hasPages) {
                    return const SizedBox.shrink();
                  }
                  return FloatingUndoRedoPill(
                    canvasController:
                        notebookController.currentPage.canvasController,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

/// Semi-transparent `Undo / Redo` pill driven solely by
/// [CanvasController.toolbarStateListenable] so panning and drawing never
/// rebuild the surrounding editor tree.
class FloatingUndoRedoPill extends StatelessWidget {
  const FloatingUndoRedoPill({super.key, required this.canvasController});

  final CanvasController canvasController;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = (isDark ? const Color(0xFF181F2B) : Colors.white).withValues(
      alpha: 0.88,
    );
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);

    return ListenableBuilder(
      listenable: canvasController.toolbarStateListenable,
      builder: (context, _) => Material(
        key: const Key('floating_undo_redo_pill'),
        color: bg,
        elevation: 5,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.34 : 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CompactToolbarIconButton(
                key: const Key('toolbar_undo_button'),
                icon: Icons.undo_rounded,
                tooltip: l10n.toolbarUndo,
                enabled: canvasController.canUndo,
                isDark: isDark,
                width: 40,
                height: 38,
                iconSize: 18,
                onTap: canvasController.undo,
              ),
              Container(width: 1, height: 18, color: border),
              CompactToolbarIconButton(
                key: const Key('toolbar_redo_button'),
                icon: Icons.redo_rounded,
                tooltip: l10n.toolbarRedo,
                enabled: canvasController.canRedo,
                isDark: isDark,
                width: 40,
                height: 38,
                iconSize: 18,
                onTap: canvasController.redo,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
