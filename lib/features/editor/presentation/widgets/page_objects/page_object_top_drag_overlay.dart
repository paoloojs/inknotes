// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../domain/page_objects.dart';
import 'item/page_object_drag_controller.dart';
import 'page_object_handle_geometry.dart';

/// Transparent collapsed [InputDecoration] shared by inline TextBox and
/// StickyNote [TextField] editors.
InputDecoration transparentPageObjectFieldDecoration({
  required String hintText,
  required TextStyle hintStyle,
}) => InputDecoration(
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
  filled: false,
  fillColor: Colors.transparent,
  hoverColor: Colors.transparent,
  isCollapsed: true,
  contentPadding: EdgeInsets.zero,
  hintText: hintText,
  hintStyle: hintStyle,
);

/// Non-focusable top drag bar inside editable text/sticky objects so dragging
/// never competes with `TextField` focus, caret placement, or text selection.
class PageObjectDragHandleBar extends StatelessWidget {
  const PageObjectDragHandleBar({
    super.key,
    required this.objectId,
    required this.pointerTracker,
    required this.child,
  });

  final String objectId;
  final PageObjectPointerTracker pointerTracker;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Listener(
          key: ValueKey('drag_handle_$objectId'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: pointerTracker.handleDragBarPointerDown,
          onPointerMove: pointerTracker.handleDragBarPointerMove,
          onPointerUp: pointerTracker.handleDragBarPointerUp,
          onPointerCancel: pointerTracker.handleDragBarPointerCancel,
          child: child,
        ),
      ),
    );
  }
}

/// Shared metrics and priority hit-test overlay for the generous top drag strip
/// rendered on [TextPageObject] and [StickyNotePageObject] while actively
/// editing text.
///
/// Positioned AFTER resize handles inside [PageObjectSelectionOverlay]'s stack
/// so dragging the central top bar always moves the object and never gets
/// stolen by overlapping corner/top resize hit targets (even at low zoom).
class PageObjectTopDragOverlay extends StatelessWidget {
  const PageObjectTopDragOverlay({
    super.key,
    required this.object,
    required this.zoom,
    required this.onPointerDown,
    required this.onPointerMove,
    required this.onPointerEnd,
  });

  final PageObject object;
  final double zoom;
  final ValueChanged<PointerDownEvent> onPointerDown;
  final void Function(PointerMoveEvent event, PageObject obj) onPointerMove;
  final ValueChanged<int> onPointerEnd;

  /// Generous top drag strip height in logical page points, clamped safely on
  /// compact text boxes so the editable text area remains comfortably usable.
  static double dragBarHeightFor(PageObject obj) =>
      math.min(28.0, math.max(20.0, obj.height * 0.36));

  @override
  Widget build(BuildContext context) {
    final obj = object;
    final visualSize = PageObjectHandleGeometry.resizeVisualDiameterForZoom(
      zoom,
    );
    final cornerInset = math.min(
      obj.width * 0.22,
      math.max(16.0, visualSize * 1.15),
    );
    final barWidth = obj.width - cornerInset * 2.0;
    if (barWidth < 16.0) return const SizedBox.shrink();

    final barHeight = dragBarHeightFor(obj);
    final groupId = PageObjectHandleGeometry.tapRegionGroupIdFor(obj.id);

    final hitStrip = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: cornerInset,
          top: 0.0,
          width: barWidth,
          height: barHeight,
          child: TapRegion(
            groupId: groupId,
            child: Focus(
              canRequestFocus: false,
              descendantsAreFocusable: false,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Listener(
                  key: ValueKey('top_drag_overlay_${obj.id}'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: onPointerDown,
                  onPointerMove: (e) => onPointerMove(e, obj),
                  onPointerUp: (e) => onPointerEnd(e.pointer),
                  onPointerCancel: (e) => onPointerEnd(e.pointer),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return Positioned(
      left: obj.x,
      top: obj.y,
      width: obj.width,
      height: obj.height,
      child: obj.rotationRadians != 0.0
          ? Transform.rotate(
              angle: obj.rotationRadians,
              alignment: Alignment.center,
              child: hitStrip,
            )
          : hitStrip,
    );
  }
}

/// Floating live rotation angle pill rendered next to the rotation handle
/// while actively rotating a selected [PageObject].
class PageObjectRotateAngleBadge extends StatelessWidget {
  const PageObjectRotateAngleBadge({
    super.key,
    required this.objectId,
    required this.rotateCenter,
    required this.rotateVisual,
    required this.isUnbounded,
    required this.pageWidth,
    required this.pageHeight,
    required this.liveRotationDegrees,
  });

  final String objectId;
  final Offset rotateCenter;
  final double rotateVisual;
  final bool isUnbounded;
  final double pageWidth;
  final double pageHeight;
  final ValueListenable<int?> liveRotationDegrees;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: isUnbounded
          ? rotateCenter.dx + rotateVisual * 0.7
          : (rotateCenter.dx + rotateVisual * 0.7).clamp(
              4.0,
              math.max(4.0, pageWidth - 48.0),
            ),
      top: isUnbounded
          ? rotateCenter.dy - 12.0
          : (rotateCenter.dy - 12.0).clamp(
              4.0,
              math.max(4.0, pageHeight - 24.0),
            ),
      child: IgnorePointer(
        child: ValueListenableBuilder<int?>(
          valueListenable: liveRotationDegrees,
          builder: (context, degrees, _) {
            if (degrees == null) return const SizedBox.shrink();
            return Container(
              key: ValueKey('rotate_badge_$objectId'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Text(
                '$degrees°',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Stateful helper tracking which selected [TextPageObject] or
/// [StickyNotePageObject] is currently in inline text-editing mode versus
/// selected-and-draggable mode.
final class PageObjectTextEditingTracker {
  String? _editingObjectId;
  final Set<String> _knownObjectIds = <String>{};

  String? get editingObjectId => _editingObjectId;

  static bool isEmptyTextEditable(PageObject obj) => switch (obj) {
    TextPageObject t => !t.isLocked && t.text.isEmpty,
    StickyNotePageObject s => !s.isLocked && s.text.isEmpty,
    _ => false,
  };

  void initialize(
    List<PageObject> initialObjects, {
    required String? selectedObjectId,
    required bool isThumbnail,
  }) {
    _knownObjectIds
      ..clear()
      ..addAll(initialObjects.map((o) => o.id));
    if (selectedObjectId != null && !isThumbnail) {
      for (final obj in initialObjects) {
        if (obj.id == selectedObjectId && isEmptyTextEditable(obj)) {
          _editingObjectId = selectedObjectId;
          break;
        }
      }
    }
  }

  void onSelectedObjectChanged(String? nextSelectedId) {
    if (_editingObjectId != nextSelectedId) _editingObjectId = null;
  }

  void clearAll() {
    _knownObjectIds.clear();
    _editingObjectId = null;
  }

  void syncForBuild(
    List<PageObject> objects, {
    required PageObject? selectedObject,
    required String? effectiveSelectedId,
  }) {
    if (selectedObject != null &&
        !_knownObjectIds.contains(selectedObject.id) &&
        isEmptyTextEditable(selectedObject)) {
      _editingObjectId = selectedObject.id;
    } else if (effectiveSelectedId != _editingObjectId) {
      _editingObjectId = null;
    }
    _knownObjectIds
      ..clear()
      ..addAll(objects.map((o) => o.id));
  }

  bool enterEditing(String objectId) {
    if (_editingObjectId == objectId) return false;
    _editingObjectId = objectId;
    return true;
  }
}
