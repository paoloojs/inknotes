// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import '../shape_floating_toolbar.dart';
import 'object_mini_toolbar.dart';
import 'page_object_handle_geometry.dart';
import 'page_object_top_drag_overlay.dart';
import 'rotate_stem_painter.dart';
import 'text/rich_text_editing_controller.dart';
import 'text/text_floating_toolbar.dart';

/// Page-level selection overlay rendering resize handles (4 corners + active
/// mid-sides), the universal rotation handle + live angle badge, and the
/// contextual mini-toolbar / shape toolbar in full page coordinates inside an
/// [UnboundedObjectsStack].
///
/// Rendering handles and toolbars as direct siblings of `PageObjectItem` at
/// page-overlay level guarantees hit-testing succeeds even outside the
/// restricted bounding box of the selected object and near/past page borders,
/// while preserving `>= 44 x 44 dp` zoom-invariant touch targets (`50%–300%`).
class PageObjectSelectionOverlay extends StatelessWidget {
  const PageObjectSelectionOverlay({
    super.key,
    required this.page,
    required this.selectedObject,
    required this.isTransforming,
    required this.liveRotationDegrees,
    required this.onResizePointerDown,
    required this.onResizePointerMove,
    required this.onRotatePointerDown,
    required this.onRotatePointerMove,
    required this.onHandlePointerEnd,
    this.isTextEditing = false,
    this.onEditText,
    this.onTopDragPointerDown,
    this.onTopDragPointerMove,
    required this.onUpdateObject,
    required this.onDuplicateObject,
    required this.onBringToFront,
    required this.onSendToBack,
    required this.onDeleteObject,
    this.zoomListenable,
    this.onClaimPointer,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.activeTextBindingListenable,
    this.showTextFloatingToolbar = true,
    this.hasActiveHandlePointer = false,
  });

  final EditorPageSession page;
  final PageObject selectedObject;
  final ValueListenable<bool> isTransforming;
  final ValueListenable<int?> liveRotationDegrees;
  final ValueChanged<PointerDownEvent> onResizePointerDown;
  final void Function(
    PointerMoveEvent event,
    PageObject obj,
    double sx,
    double sy,
  )
  onResizePointerMove;
  final ValueChanged<PointerDownEvent> onRotatePointerDown;
  final void Function(PointerMoveEvent event, PageObject obj)
  onRotatePointerMove;
  final ValueChanged<int> onHandlePointerEnd;
  final bool isTextEditing;
  final VoidCallback? onEditText;
  final ValueChanged<PointerDownEvent>? onTopDragPointerDown;
  final void Function(PointerMoveEvent event, PageObject obj)?
  onTopDragPointerMove;
  final ValueChanged<PageObject> onUpdateObject;
  final ValueChanged<PageObject> onDuplicateObject;
  final VoidCallback onBringToFront;
  final VoidCallback onSendToBack;
  final ValueChanged<String> onDeleteObject;
  final ValueListenable<double>? zoomListenable;
  final ValueChanged<int>? onClaimPointer;
  final ValueChanged<EquationPageObject>? onEditEquation;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final ValueChanged<InternalLinkPageObject>? onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final VoidCallback? onInsertInternalLink;
  final ValueListenable<ActiveTextEditingBinding?>? activeTextBindingListenable;
  final bool showTextFloatingToolbar;
  final bool hasActiveHandlePointer;

  static MouseCursor _cursorForHandle(double sx, double sy) {
    if (sx == 0.0) return SystemMouseCursors.resizeUpDown;
    if (sy == 0.0) return SystemMouseCursors.resizeLeftRight;
    if (sx * sy > 0.0) return SystemMouseCursors.resizeUpLeftDownRight;
    return SystemMouseCursors.resizeUpRightDownLeft;
  }

  Widget _handleScope(Object groupId, MouseCursor cursor, Widget child) =>
      TapRegion(
        groupId: groupId,
        child: Focus(
          canRequestFocus: false,
          descendantsAreFocusable: false,
          child: MouseRegion(cursor: cursor, child: child),
        ),
      );

  Widget _buildHandlesForZoom(double zoom) {
    final obj = selectedObject;
    final isShape = obj is ShapePageObject;
    final isUnbounded = page.isWhiteboard;
    final hitSize = PageObjectHandleGeometry.interactiveHandleHitSizeForZoom(
      zoom,
    );
    final visualSize = PageObjectHandleGeometry.resizeVisualDiameterForZoom(
      zoom,
    );
    final borderW = PageObjectHandleGeometry.resizeBorderWidthForZoom(zoom);
    final rotateHit = PageObjectHandleGeometry.rotateHandleHitSizeForZoom(zoom);
    final rotateVisual = (visualSize * 1.35).clamp(14.0, 42.0);
    final groupId = PageObjectHandleGeometry.tapRegionGroupIdFor(obj.id);

    final rotatePlacement =
        PageObjectHandleGeometry.objectRotateHandlePlacementFor(
          obj,
          zoom,
          page.width,
          page.height,
          unbounded: isUnbounded,
        );
    final rotateAnchor = rotatePlacement.anchor;
    final rotateCenter = rotatePlacement.center;
    final showTopDragBar =
        isTextEditing &&
        (obj is TextPageObject || obj is StickyNotePageObject) &&
        onTopDragPointerDown != null &&
        onTopDragPointerMove != null;
    final resizeHandles = <({String key, double sx, double sy})>[
      for (final (keyName, sx, sy)
          in PageObjectHandleGeometry.activeResizeHandlesFor(
            obj,
            includeAllSideHandles: hasActiveHandlePointer,
          ))
        if (!(showTopDragBar && sx == 0.0 && sy == -1.0) &&
            (hasActiveHandlePointer ||
                (!(sx == 0.0 && obj.height < hitSize + 36.0) &&
                    !(sy == 0.0 && obj.width < hitSize + 36.0))))
          (key: keyName, sx: sx, sy: sy),
    ];

    return UnboundedObjectsStack(
      clipBehavior: Clip.none,
      children: [
        // Subtle connector line from bottom-center to rotation handle.
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: RotateStemPainter(
                start: rotateAnchor,
                end: rotateCenter,
                strokeWidth: (1.4 / zoom.clamp(0.5, 4.0)).clamp(0.8, 2.5),
              ),
            ),
          ),
        ),

        // Corner & side resize handles with >= 44 x 44 dp touch hit zones.
        for (final handle in resizeHandles)
          Builder(
            builder: (_) {
              final keyName = handle.key;
              final sx = handle.sx;
              final sy = handle.sy;
              final center = PageObjectHandleGeometry.objectHandleCenterFor(
                obj,
                sx,
                sy,
                page.width,
                page.height,
                unbounded: isUnbounded,
              );
              final isSide = sx == 0.0 || sy == 0.0;
              final dotW = isSide
                  ? (sx == 0.0 ? visualSize * 1.1 : visualSize * 0.65)
                  : visualSize;
              final dotH = isSide
                  ? (sy == 0.0 ? visualSize * 1.1 : visualSize * 0.65)
                  : visualSize;
              final maxInX = math.min(hitSize * 0.5, obj.width * 0.22);
              final maxInY = math.min(hitSize * 0.5, obj.height * 0.22);
              final boxLeft =
                  center.dx -
                  hitSize * 0.5 +
                  (isSide ? 0.0 : sx * math.max(0.0, hitSize * 0.5 - maxInX));
              final boxTop =
                  center.dy -
                  hitSize * 0.5 +
                  (isSide ? 0.0 : sy * math.max(0.0, hitSize * 0.5 - maxInY));
              return Positioned(
                left: boxLeft,
                top: boxTop,
                width: hitSize,
                height: hitSize,
                child: _handleScope(
                  groupId,
                  _cursorForHandle(sx, sy),
                  Listener(
                    key: ValueKey('hit_$keyName'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: onResizePointerDown,
                    onPointerMove: (e) => onResizePointerMove(e, obj, sx, sy),
                    onPointerUp: (e) => onHandlePointerEnd(e.pointer),
                    onPointerCancel: (e) => onHandlePointerEnd(e.pointer),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: (center.dx - boxLeft) - dotW * 0.5,
                          top: (center.dy - boxTop) - dotH * 0.5,
                          width: dotW,
                          height: dotH,
                          child: Container(
                            key: ValueKey(keyName),
                            decoration: BoxDecoration(
                              color: isShape || isSide
                                  ? Colors.white
                                  : const Color(0xFF2563EB),
                              shape: isSide
                                  ? BoxShape.rectangle
                                  : BoxShape.circle,
                              borderRadius: isSide
                                  ? BorderRadius.circular(visualSize * 0.4)
                                  : null,
                              border: Border.all(
                                color: isShape || isSide
                                    ? const Color(0xFF2563EB)
                                    : Colors.white,
                                width: borderW,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.24),
                                  blurRadius: 4 / zoom.clamp(0.5, 4.0),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),

        // Priority top drag strip rendered above resize handles during active
        // text editing so dragging the top bar never steals into resize.
        if (showTopDragBar)
          PageObjectTopDragOverlay(
            object: obj,
            zoom: zoom,
            onPointerDown: onTopDragPointerDown!,
            onPointerMove: onTopDragPointerMove!,
            onPointerEnd: onHandlePointerEnd,
          ),

        // Universal rotation handle with >= 48 x 48 dp touch hit zone.
        Positioned(
          left: rotateCenter.dx - rotateHit * 0.5,
          top: rotateCenter.dy - rotateHit * 0.5,
          width: rotateHit,
          height: rotateHit,
          child: _handleScope(
            groupId,
            SystemMouseCursors.grab,
            Listener(
              key: ValueKey('hit_rotate_handle_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: onRotatePointerDown,
              onPointerMove: (e) => onRotatePointerMove(e, obj),
              onPointerUp: (e) => onHandlePointerEnd(e.pointer),
              onPointerCancel: (e) => onHandlePointerEnd(e.pointer),
              child: Center(
                child: Container(
                  key: ValueKey('rotate_handle_${obj.id}'),
                  width: rotateVisual,
                  height: rotateVisual,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: borderW),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 5 / zoom.clamp(0.5, 4.0),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.rotate_right_rounded,
                    size: (rotateVisual * 0.62).clamp(9.0, 24.0),
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),

        // Live angle badge while rotating (isolated rebuild via ValueNotifier).
        PageObjectRotateAngleBadge(
          objectId: obj.id,
          rotateCenter: rotateCenter,
          rotateVisual: rotateVisual,
          isUnbounded: isUnbounded,
          pageWidth: page.width,
          pageHeight: page.height,
          liveRotationDegrees: liveRotationDegrees,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final obj = selectedObject;
    final isUnbounded = page.isWhiteboard;
    final toolbarRect = PageObjectHandleGeometry.toolbarRectFor(
      obj,
      page.width,
      page.height,
      unbounded: isUnbounded,
    );
    final groupId = PageObjectHandleGeometry.tapRegionGroupIdFor(obj.id);

    Widget? handlesLayer;
    if (!obj.isLocked) {
      final zoom = zoomListenable;
      handlesLayer = zoom == null
          ? _buildHandlesForZoom(1.0)
          : ValueListenableBuilder<double>(
              valueListenable: zoom,
              builder: (context, scale, _) => _buildHandlesForZoom(scale),
            );
    }

    return UnboundedObjectsStack(
      clipBehavior: Clip.none,
      children: [
        if (handlesLayer != null) Positioned.fill(child: handlesLayer),
        Positioned(
          left: toolbarRect.left,
          top: toolbarRect.top,
          child: ValueListenableBuilder<bool>(
            valueListenable: isTransforming,
            builder: (context, transforming, _) {
              if (transforming) return const SizedBox.shrink();
              return Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => onClaimPointer?.call(e.pointer),
                child: TapRegion(
                  groupId: groupId,
                  child: Focus(
                    canRequestFocus: false,
                    descendantsAreFocusable: false,
                    child: obj is ShapePageObject
                        ? ShapeFloatingToolbar(
                            shape: obj,
                            onClaimPointer: onClaimPointer,
                            onUpdate: onUpdateObject,
                            onDuplicate: () => onDuplicateObject(obj),
                            onBringToFront: onBringToFront,
                            onSendToBack: onSendToBack,
                            onDelete: () => onDeleteObject(obj.id),
                            onSaveAsElement: onSaveObjectAsElement == null
                                ? null
                                : () => onSaveObjectAsElement!(obj),
                          )
                        : (obj is TextPageObject
                              ? (showTextFloatingToolbar
                                    ? TextFloatingToolbar(
                                        textObject: obj,
                                        page: page,
                                        activeBindingListenable:
                                            activeTextBindingListenable,
                                        onClaimPointer: onClaimPointer,
                                        onUpdate: onUpdateObject,
                                        onDuplicate: () =>
                                            onDuplicateObject(obj),
                                        onBringToFront: onBringToFront,
                                        onSendToBack: onSendToBack,
                                        onDelete: () => onDeleteObject(obj.id),
                                        onInsertInternalLink:
                                            onInsertInternalLink,
                                        onSaveAsElement:
                                            onSaveObjectAsElement == null
                                            ? null
                                            : () => onSaveObjectAsElement!(obj),
                                      )
                                    : const SizedBox.shrink())
                              : ObjectMiniToolbar(
                                  object: obj,
                                  onUpdate: onUpdateObject,
                                  onDuplicate: () => onDuplicateObject(obj),
                                  onBringToFront: onBringToFront,
                                  onSendToBack: onSendToBack,
                                  onDelete: () => onDeleteObject(obj.id),
                                  onClaimPointer: onClaimPointer,
                                  onEditText:
                                      obj is StickyNotePageObject &&
                                          !isTextEditing
                                      ? onEditText
                                      : null,
                                  onEditEquation: obj is EquationPageObject
                                      ? () => onEditEquation?.call(obj)
                                      : null,
                                  onFollowInternalLink:
                                      obj is InternalLinkPageObject &&
                                          onFollowInternalLink != null
                                      ? () => onFollowInternalLink!(obj)
                                      : null,
                                  onEditInternalLink:
                                      obj is InternalLinkPageObject &&
                                          onEditInternalLink != null
                                      ? () => onEditInternalLink!(obj)
                                      : null,
                                  onSaveAsElement: onSaveObjectAsElement == null
                                      ? null
                                      : () => onSaveObjectAsElement!(obj),
                                )),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
