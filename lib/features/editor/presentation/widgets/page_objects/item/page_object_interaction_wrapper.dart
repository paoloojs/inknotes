// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../domain/page_objects.dart';
import 'page_object_drag_controller.dart';

/// Decorates a page object body with its selection border and lock badge.
class PageObjectSelectionChrome extends StatelessWidget {
  const PageObjectSelectionChrome({
    super.key,
    required this.objectId,
    required this.isLocked,
    required this.isSelected,
    required this.isThumbnail,
    required this.interactive,
    required this.child,
  });

  final String objectId;
  final bool isLocked;
  final bool isSelected;
  final bool isThumbnail;
  final bool interactive;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final showSelectionChrome = isSelected && interactive;

    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Container(
          decoration: showSelectionChrome
              ? BoxDecoration(
                  border: Border.all(
                    color: isLocked
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF2563EB),
                    width: 1.4,
                  ),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: child,
        ),
        if (isLocked && !isThumbnail && interactive)
          Positioned(
            right: -6,
            top: -6,
            child: IgnorePointer(
              child: Container(
                key: ValueKey('lock_badge_$objectId'),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.22),
                      blurRadius: 3,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.lock_rounded,
                  size: 10,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Wraps a decorated page object with the appropriate pointer claiming,
/// cursor, gesture recognizer, and [TapRegion] hierarchy for its subtype and
/// interaction state.
class PageObjectInteractionWrapper extends StatelessWidget {
  const PageObjectInteractionWrapper({
    super.key,
    required this.object,
    required this.isSelected,
    required this.isThumbnail,
    required this.interactive,
    required this.useDedicatedDragHandle,
    this.suppressInternalLinkFollow = false,
    required this.tapRegionGroupId,
    required this.pointerTracker,
    required this.onClaimPointer,
    required this.onSelect,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onEditEquation,
    required this.onToggleTape,
    required this.onFollowInternalLink,
    required this.onEditInternalLink,
    required this.child,
  });

  final PageObject object;
  final bool isSelected;
  final bool isThumbnail;
  final bool interactive;
  final bool useDedicatedDragHandle;
  final bool suppressInternalLinkFollow;
  final Object tapRegionGroupId;
  final PageObjectPointerTracker pointerTracker;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback onSelect;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final void Function([DragEndDetails?]) onDragEnd;
  final ValueChanged<EquationPageObject>? onEditEquation;
  final ValueChanged<TapePageObject>? onToggleTape;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final ValueChanged<InternalLinkPageObject>? onEditInternalLink;
  final Widget child;

  Widget _buildClaimedGesture({
    Key? gestureKey,
    required MouseCursor cursor,
    GestureTapCallback? onTap,
    GestureLongPressCallback? onLongPress,
    GestureTapCallback? onDoubleTap,
    bool enablePan = false,
  }) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => onClaimPointer?.call(e.pointer),
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          key: gestureKey,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onLongPress,
          onDoubleTap: onDoubleTap,
          onPanStart: enablePan ? onDragStart : null,
          onPanUpdate: enablePan ? onDragUpdate : null,
          onPanEnd: enablePan ? onDragEnd : null,
          onPanCancel: enablePan ? onDragEnd : null,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final obj = object;

    if (isThumbnail) {
      return child;
    }

    if (!interactive) {
      if (obj is TapePageObject) {
        // Study Tape remains tap-to-reveal even in Read-Only mode or when a
        // drawing tool is active, claiming the pointer so canvas pan/ink never
        // starts beneath it and exposing zero drag/resize handles.
        return _buildClaimedGesture(
          gestureKey: ValueKey('study_tape_tap_${obj.id}'),
          cursor: SystemMouseCursors.click,
          onTap: () => onToggleTape?.call(obj),
        );
      }
      if (obj is InternalLinkPageObject) {
        if (suppressInternalLinkFollow) {
          return IgnorePointer(child: child);
        }
        // Internal hyperlink pill stays tappable to navigate even in Read-Only
        // mode or when a drawing tool is active, claiming the pointer so ink
        // or canvas pan never initiates underneath it.
        return _buildClaimedGesture(
          gestureKey: ValueKey('internal_link_tap_${obj.id}'),
          cursor: SystemMouseCursors.click,
          onTap: () => onFollowInternalLink?.call(obj),
        );
      }
      return IgnorePointer(child: child);
    }

    if (obj is InternalLinkPageObject) {
      if (obj.isLocked) {
        return _buildClaimedGesture(
          gestureKey: ValueKey('internal_link_tap_${obj.id}'),
          cursor: SystemMouseCursors.click,
          onTap: () {
            onSelect();
            if (!suppressInternalLinkFollow) {
              onFollowInternalLink?.call(obj);
            }
          },
        );
      }
      if (suppressInternalLinkFollow) {
        return Listener(
          key: ValueKey('internal_link_tap_${obj.id}'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) =>
              pointerTracker.handleItemPointerDown(e, allowDrag: true),
          onPointerMove: pointerTracker.handleItemPointerMove,
          onPointerUp: pointerTracker.handleItemPointerUp,
          onPointerCancel: pointerTracker.handleItemPointerCancel,
          child: MouseRegion(cursor: SystemMouseCursors.grab, child: child),
        );
      }
      return _buildClaimedGesture(
        gestureKey: ValueKey('internal_link_tap_${obj.id}'),
        cursor: SystemMouseCursors.click,
        onTap: () => onFollowInternalLink?.call(obj),
        onLongPress: onSelect,
        onDoubleTap: () => onEditInternalLink?.call(obj),
        enablePan: true,
      );
    }

    if (obj is TapePageObject) {
      if (obj.isLocked) {
        return _buildClaimedGesture(
          gestureKey: ValueKey('study_tape_tap_${obj.id}'),
          cursor: SystemMouseCursors.click,
          onTap: () {
            onSelect();
            onToggleTape?.call(obj);
          },
        );
      }
      return _buildClaimedGesture(
        gestureKey: ValueKey('study_tape_tap_${obj.id}'),
        cursor: SystemMouseCursors.grab,
        onTap: () {
          onSelect();
          onToggleTape?.call(obj);
        },
        enablePan: true,
      );
    }

    if (obj.isLocked) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) =>
            pointerTracker.handleItemPointerDown(e, allowDrag: false),
        onPointerMove: pointerTracker.handleItemPointerMove,
        onPointerUp: pointerTracker.handleItemPointerUp,
        onPointerCancel: pointerTracker.handleItemPointerCancel,
        child: MouseRegion(cursor: SystemMouseCursors.click, child: child),
      );
    }

    if (useDedicatedDragHandle) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => onClaimPointer?.call(e.pointer),
        onPointerMove: pointerTracker.handleItemPointerMove,
        onPointerUp: pointerTracker.handleItemPointerUp,
        onPointerCancel: pointerTracker.handleItemPointerCancel,
        child: TapRegion(groupId: tapRegionGroupId, child: child),
      );
    }

    if (obj is EquationPageObject) {
      return _buildClaimedGesture(
        cursor: SystemMouseCursors.grab,
        onTap: onSelect,
        onDoubleTap: () => onEditEquation?.call(obj),
        enablePan: true,
      );
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) =>
          pointerTracker.handleItemPointerDown(e, allowDrag: true),
      onPointerMove: pointerTracker.handleItemPointerMove,
      onPointerUp: pointerTracker.handleItemPointerUp,
      onPointerCancel: pointerTracker.handleItemPointerCancel,
      child: MouseRegion(cursor: SystemMouseCursors.grab, child: child),
    );
  }
}
