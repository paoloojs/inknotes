// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import 'page_card_layers.dart';
import 'page_objects_layer.dart';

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
    this.selectedObjectId,
    this.onSelectObject,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.activePageOverlayBuilder,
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
  final String? selectedObjectId;
  final ValueChanged<String?>? onSelectObject;
  final void Function(EditorPageSession page, EquationPageObject eq)?
  onEditEquation;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final void Function(EditorPageSession page, InternalLinkPageObject link)?
  onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final Widget? Function(EditorPageSession page, Size pageSize)?
  activePageOverlayBuilder;

  @override
  Widget build(BuildContext context) {
    final page = slot.page;
    if (!page.isHydrated) {
      unawaited(notebook.ensurePageLoaded(slot.index));
    }
    final pageSize = Size(page.width, page.height);
    final activeOverlay = isActive
        ? activePageOverlayBuilder?.call(page, pageSize)
        : null;
    final accentColor = Theme.of(context).colorScheme.primary;

    return KeyedSubtree(
      key: isLeft
          ? const Key('spread_left_page')
          : const Key('spread_right_page'),
      child: Container(
        key: Key('spread_page_${page.id}'),
        width: slot.rect.width,
        height: slot.rect.height,
        decoration: BoxDecoration(
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isActive ? 0.16 : 0.08),
              blurRadius: isActive ? 22 : 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageCardLayers(
              page: page,
              pdfKeyPrefix: 'spread_pdf_',
              zoomNotifier: zoomNotifier,
              devicePixelRatio: devicePixelRatio,
              isViewportInteracting: isViewportInteracting,
              objectsInteractive: objectsInteractive,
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
    );
  }
}

/// Pure object hit-testing and tap-to-spawn helpers shared by
/// [TwoPageSpreadInputRouter].
abstract final class SpreadObjectInteractionHelper {
  static const Uuid _uuid = Uuid();

  static bool hitsAnyObject({
    required EditorPageSession page,
    required Vec2 pagePos,
    required String? selectedObjectId,
    required double scale,
  }) {
    final pt = Offset(pagePos.x, pagePos.y);
    for (final obj in page.objects) {
      if (obj.containsPoint(pagePos, inflate: 8.0)) {
        return true;
      }
      if (obj.id == selectedObjectId) {
        final toolbarRect = PageObjectsLayer.toolbarRectFor(
          obj,
          page.width,
          page.height,
        ).inflate(8.0);
        if (toolbarRect.contains(pt)) return true;

        if (!obj.isLocked) {
          final handleRadius =
              PageObjectsLayer.resizeHitSizeForZoom(scale) * 0.5 + 4.0;
          final rotateCenter = PageObjectsLayer.objectRotateHandleCenterFor(
            obj,
            scale,
            page.width,
            page.height,
          );
          final rotateRadius =
              (PageObjectsLayer.resizeHitSizeForZoom(scale) * 1.15).clamp(
                    24.0,
                    72.0,
                  ) *
                  0.5 +
              4.0;
          if ((pt - rotateCenter).distance <= rotateRadius) return true;

          if (obj is ShapePageObject) {
            for (final (sx, sy) in const <(double, double)>[
              (-1.0, -1.0),
              (1.0, -1.0),
              (-1.0, 1.0),
              (1.0, 1.0),
            ]) {
              final corner = PageObjectsLayer.objectCornerCenterFor(
                obj,
                sx,
                sy,
                page.width,
                page.height,
              );
              if ((pt - corner).distance <= handleRadius) return true;
            }
          } else {
            final handleCenter = PageObjectsLayer.resizeHandleCenterFor(
              obj,
              page.width,
              page.height,
            );
            if ((pt - handleCenter).distance <= handleRadius) return true;
          }
        }
      }
    }
    return false;
  }

  static void spawnTextOrSticky({
    required EditorPageSession page,
    required Vec2 pagePos,
    required EditorToolState toolState,
    required ValueChanged<String?>? onSelectObject,
  }) {
    if (toolState.activeMode == EditorActiveMode.textBox) {
      const boxW = 200.0;
      const boxH = 68.0;
      final obj = TextPageObject(
        id: _uuid.v4(),
        x: pagePos.x.clamp(8.0, math.max(8.0, page.width - boxW)),
        y: pagePos.y.clamp(8.0, math.max(8.0, page.height - boxH)),
        width: boxW,
        height: boxH,
        zIndex: page.nextObjectZIndex(),
        colorArgb: toolState.penColorArgb,
        colorFollowsTheme: toolState.penColorFollowsTheme,
      );
      page.addObjectUndoable(obj);
      onSelectObject?.call(obj.id);
    } else if (toolState.activeMode == EditorActiveMode.stickyNote) {
      const noteW = 165.0;
      const noteH = 145.0;
      final rawX = pagePos.x - noteW * 0.5;
      final rawY = pagePos.y - 24.0;
      final obj = StickyNotePageObject(
        id: _uuid.v4(),
        x: rawX.clamp(8.0, math.max(8.0, page.width - noteW)),
        y: rawY.clamp(8.0, math.max(8.0, page.height - noteH)),
        width: noteW,
        height: noteH,
        zIndex: page.nextObjectZIndex(),
        noteColor: toolState.selectedStickyColor,
      );
      page.addObjectUndoable(obj);
      onSelectObject?.call(obj.id);
    } else if (toolState.activeMode == EditorActiveMode.studyTape) {
      const tapeW = 180.0;
      const tapeH = 48.0;
      final rawX = pagePos.x - tapeW * 0.5;
      final rawY = pagePos.y - tapeH * 0.5;
      final obj = TapePageObject(
        id: _uuid.v4(),
        x: rawX.clamp(8.0, math.max(8.0, page.width - tapeW)),
        y: rawY.clamp(8.0, math.max(8.0, page.height - tapeH)),
        width: tapeW,
        height: tapeH,
        zIndex: page.nextObjectZIndex(),
        colorArgb: TapePageObject.defaultColorArgb,
        isRevealed: false,
      );
      page.addObjectUndoable(obj);
      onSelectObject?.call(obj.id);
    }
  }
}
