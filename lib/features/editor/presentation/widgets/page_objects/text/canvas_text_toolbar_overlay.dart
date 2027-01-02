// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../../../../domain/editor_tool_state.dart';
import '../../../../domain/page_model.dart';
import '../../../../state/editor_providers.dart';
import '../page_object_actions.dart';
import 'rich_text_editing_controller.dart';
import 'text_floating_toolbar.dart';

/// Screen-space viewport-clamped Floating Text Formatting Bar overlay anchored
/// above the selected [TextPageObject] and strictly above the virtual keyboard
/// (`MediaQuery.viewInsets.bottom`).
class CanvasTextToolbarOverlay extends ConsumerWidget {
  const CanvasTextToolbarOverlay({
    super.key,
    required this.page,
    required this.selectedObjectId,
    required this.readOnlyMode,
    required this.viewportSize,
    required this.transformListenable,
    required this.pageRectToViewport,
    required this.activeBindingListenable,
    required this.onSelectObject,
    this.onClaimPointer,
    this.onInsertInternalLink,
    this.onSaveObjectAsElement,
    this.onShowMessage,
  });

  final EditorPageSession page;
  final String? selectedObjectId;
  final bool readOnlyMode;
  final Size viewportSize;
  final Listenable transformListenable;
  final Rect Function(Rect pageRect) pageRectToViewport;
  final ActiveTextEditingRegistry activeBindingListenable;
  final ValueChanged<String?> onSelectObject;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback? onInsertInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final ValueChanged<String>? onShowMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (readOnlyMode || selectedObjectId == null) {
      return const SizedBox.shrink();
    }
    final customColors = ref.watch(
      editorToolProvider.select((s) => s.textBoxDefaults.customColors),
    );
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        page.sidecarRevision,
        page.canvasController.toolbarStateListenable,
        activeBindingListenable.isTransforming,
      ]),
      builder: (context, _) {
        if (page.canvasController.hasLassoSelection ||
            activeBindingListenable.isTransforming.value) {
          return const SizedBox.shrink();
        }
        final raw = page.objectById(selectedObjectId!);
        if (raw is! TextPageObject) return const SizedBox.shrink();
        final textObj = raw;

        return ListenableBuilder(
          listenable: transformListenable,
          builder: (context, _) {
            final rb = textObj.rotatedBounds;
            final boxViewportRect = pageRectToViewport(
              Rect.fromLTRB(rb.left, rb.top, rb.right, rb.bottom),
            );
            final toolbarW = textObj.isLocked
                ? 46.0
                : TextFloatingToolbar.estimatedWidth;
            final origin = TextFloatingToolbar.computeClampedPosition(
              boxViewportRect: boxViewportRect,
              viewportSize: viewportSize,
              viewInsetsBottom: viewInsetsBottom,
              toolbarWidth: toolbarW,
            );
            final visibleBottom =
                viewportSize.height -
                (viewInsetsBottom > 0 ? viewInsetsBottom : 0.0);
            final spaceBelow =
                visibleBottom -
                (origin.dy + TextFloatingToolbar.estimatedHeight);
            final openAbove = spaceBelow < 280.0 && origin.dy > 260.0;
            final maxPopoverW = math.max(
              160.0,
              viewportSize.width - 2 * TextFloatingToolbar.edgeMargin,
            );
            final availH = openAbove
                ? origin.dy - TextFloatingToolbar.topSafeInset
                : spaceBelow;
            final maxPopoverH = math.max(100.0, math.min(340.0, availH - 8.0));

            return Positioned(
              left: origin.dx,
              top: openAbove ? null : origin.dy,
              bottom: openAbove
                  ? (viewportSize.height -
                        (origin.dy + TextFloatingToolbar.estimatedHeight))
                  : null,
              child: TextFloatingToolbar(
                textObject: textObj,
                page: page,
                activeBindingListenable: activeBindingListenable,
                customColors: customColors,
                openSubPopoversAbove: openAbove,
                maxPopoverWidth: maxPopoverW,
                maxPopoverHeight: maxPopoverH,
                onClaimPointer: onClaimPointer,
                onUpdate: (updated) {
                  if (!context.mounted || page.objectById(updated.id) == null) {
                    return;
                  }
                  page.updateObjectUndoable(updated);
                },
                onAddCustomColor: (argb) {
                  if (!context.mounted) return;
                  ref
                      .read(editorToolProvider.notifier)
                      .addCustomTextColor(argb);
                },
                onSetDefaultStyle: (obj) {
                  if (!context.mounted) return;
                  ref
                      .read(editorToolProvider.notifier)
                      .setTextBoxDefaults(
                        TextBoxDefaults.fromTextObject(
                          obj,
                          customColors: customColors,
                        ),
                      );
                  final l10n = AppLocalizations.of(context);
                  if (l10n != null) {
                    onShowMessage?.call(l10n.textBarDefaultStyleSavedMessage);
                  }
                },
                onInsertInternalLink: onInsertInternalLink,
                onSaveAsElement: onSaveObjectAsElement == null
                    ? null
                    : () => onSaveObjectAsElement!(textObj),
                onDuplicate: () {
                  page.promoteDraftTextObject(textObj.id);
                  final latest = page.objectById(textObj.id) ?? textObj;
                  final dup = PageObjectActions.buildDuplicate(
                    page: page,
                    source: latest,
                  );
                  page.addObjectUndoable(dup);
                  onSelectObject(dup.id);
                },
                onBringToFront: () =>
                    PageObjectActions.bringToFrontUndoable(page, textObj.id),
                onSendToBack: () =>
                    PageObjectActions.sendToBackUndoable(page, textObj.id),
                onDelete: () {
                  page.removeObjectUndoable(textObj.id);
                  onSelectObject(null);
                },
              ),
            );
          },
        );
      },
    );
  }
}
