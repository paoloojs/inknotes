// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_routing/page_object_routing_helper.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import '../../state/zoombox_controller.dart';
import 'page_card_layers.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'page_objects/text/rich_text_editing_controller.dart';
import 'page_semantics_overlay.dart';
import 'zoombox_overlay.dart';

/// Single page tile inside [TwoPageSpreadView], reusing [PageCardLayers] for
/// strict `RepaintBoundary` layer isolation and adding the active-page accent
/// border highlight.
class SpreadPageCard extends StatelessWidget {
  const SpreadPageCard({
    super.key,
    required this.notebook,
    required this.slot,
    required this.isLeft,
    required this.isActive,
    required this.objectsInteractive,
    required this.readOnlyMode,
    required this.pdfReadingFilter,
    required this.zoomNotifier,
    required this.devicePixelRatio,
    required this.isViewportInteracting,
    required this.resolveImageFile,
    required this.onClaimPointer,
    this.activeToolMode,
    this.selectedObjectId,
    this.onSelectObject,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.activeTextBindingNotifier,
    this.showTextFloatingToolbar = true,
    this.zoomboxController,
  });

  final NotebookEditorController notebook;
  final PageSlot slot;
  final bool isLeft;
  final bool isActive;
  final bool objectsInteractive;
  final bool readOnlyMode;
  final PdfReadingFilter pdfReadingFilter;
  final ValueNotifier<double> zoomNotifier;
  final double devicePixelRatio;
  final bool Function() isViewportInteracting;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final void Function(int pointerId, {required int pageIndex}) onClaimPointer;
  final EditorActiveMode? activeToolMode;
  final String? selectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final void Function(EditorPageSession page, EquationPageObject eq)?
  onEditEquation;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final void Function(EditorPageSession page, InternalLinkPageObject link)?
  onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final VoidCallback? onInsertInternalLink;
  final ActiveTextEditingRegistry? activeTextBindingNotifier;
  final bool showTextFloatingToolbar;
  final ZoomboxController? zoomboxController;

  @override
  Widget build(BuildContext context) {
    final page = slot.page;
    if (!page.isHydrated) {
      unawaited(notebook.ensurePageLoaded(slot.index));
    }
    final pageSize = Size(page.width, page.height);
    final activeOverlay = isActive && zoomboxController != null
        ? ZoomboxOverlay(
            controller: zoomboxController!,
            pageSize: pageSize,
            zoomListenable: zoomNotifier,
            onClaimPointer: (pointerId) =>
                onClaimPointer(pointerId, pageIndex: slot.index),
          )
        : null;
    final accentColor = Theme.of(context).colorScheme.primary;

    return KeyedSubtree(
      key: isLeft
          ? const Key('spread_left_page')
          : const Key('spread_right_page'),
      child: UnboundedHitTestBox(
        child: SizedBox(
          key: Key('spread_page_${page.id}'),
          width: slot.rect.width,
          height: slot.rect.height,
          child: UnboundedObjectsStack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isActive ? 0.16 : 0.08,
                          ),
                          blurRadius: isActive ? 22 : 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              PageCardLayers(
                page: page,
                pageIndex: slot.index,
                totalPages: notebook.pageCount,
                pdfOutlineTitle: PageSemanticsOverlay.resolvePdfOutlineTitle(
                  notebook,
                  slot.index,
                ),
                pdfKeyPrefix: 'spread_pdf_',
                zoomNotifier: zoomNotifier,
                devicePixelRatio: devicePixelRatio,
                isViewportInteracting: isViewportInteracting,
                objectsInteractive: objectsInteractive,
                activeToolMode: activeToolMode,
                readOnlyMode: readOnlyMode,
                pdfReadingFilter: pdfReadingFilter,
                resolveImageFile: resolveImageFile,
                selectedObjectId: selectedObjectId,
                onClaimPointer: (pointerId) =>
                    onClaimPointer(pointerId, pageIndex: slot.index),
                onActivatePage: () {
                  if (slot.index != notebook.currentPageIndex) {
                    notebook.setCurrentPageIndexFromScroll(slot.index);
                  }
                },
                onSelectObject: onSelectObject,
                onEditEquation: onEditEquation,
                onFollowInternalLink: onFollowInternalLink,
                onEditInternalLink: onEditInternalLink,
                onSaveObjectAsElement: onSaveObjectAsElement,
                onInsertInternalLink: onInsertInternalLink,
                activeTextBindingNotifier: activeTextBindingNotifier,
                showTextFloatingToolbar: showTextFloatingToolbar,
                activeOverlay: activeOverlay,
              ),

              // Subtle non-layout active-page border highlight
              if (isActive)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: accentColor.withValues(alpha: 0.55),
                        width: 2.0,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Center book-spine crease divider rendered between left and right spread pages.
class SpreadSpineDivider extends StatelessWidget {
  const SpreadSpineDivider({
    super.key,
    required this.rect,
    required this.isDarkTheme,
  });

  final Rect rect;
  final bool isDarkTheme;

  @override
  Widget build(BuildContext context) {
    final edgeShadow = Colors.black.withValues(
      alpha: isDarkTheme ? 0.34 : 0.14,
    );
    final creaseLine = isDarkTheme
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.18);

    return Positioned.fromRect(
      rect: rect,
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: DecoratedBox(
            key: const Key('spread_spine_divider'),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[
                  edgeShadow,
                  Colors.transparent,
                  creaseLine,
                  Colors.transparent,
                  edgeShadow,
                ],
                stops: const <double>[0.0, 0.35, 0.5, 0.65, 1.0],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pure object hit-testing and tap-to-spawn helpers shared by
/// [TwoPageSpreadInputRouter].
abstract final class SpreadObjectInteractionHelper {
  static bool hitsAnyObject({
    required EditorPageSession page,
    required Vec2 pagePos,
    required String? selectedObjectId,
    required double scale,
  }) => PageObjectRoutingHelper.hitsAnyObject(
    page: page,
    pagePos: pagePos,
    selectedObjectId: selectedObjectId,
    scale: scale,
  );

  static void spawnTextOrSticky({
    required EditorPageSession page,
    required Vec2 pagePos,
    required EditorToolState toolState,
    required ValueChanged<String?>? onSelectObject,
    void Function(EditorPageSession page, Offset pagePos)?
    onRequestInsertInternalLink,
  }) => PageObjectRoutingHelper.spawnTapObject(
    page: page,
    pagePos: pagePos,
    toolState: toolState,
    onSelectObject: onSelectObject,
    onRequestInsertInternalLink: onRequestInsertInternalLink,
  );
}
