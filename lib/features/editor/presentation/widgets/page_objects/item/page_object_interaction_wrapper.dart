// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../domain/page_objects.dart';
import '../stylus_tap_target.dart';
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

  Widget _buildStylusTapOnly({Key? tapKey, required VoidCallback onTap}) =>
      StylusTapTarget(
        key: tapKey,
        onClaimPointer: onClaimPointer,
        onTap: onTap,
        builder: (_, _, _) => child,
      );

  Widget _buildTrackedListener({
    Key? listenerKey,
    required MouseCursor cursor,
    required bool allowDrag,
    bool allowLongPress = false,
  }) => Listener(
    key: listenerKey,
    behavior: HitTestBehavior.opaque,
    onPointerDown: (e) => pointerTracker.handleItemPointerDown(
      e,
      allowDrag: allowDrag,
      allowLongPress: allowLongPress,
    ),
    onPointerMove: pointerTracker.handleItemPointerMove,
    onPointerUp: pointerTracker.handleItemPointerUp,
    onPointerCancel: pointerTracker.handleItemPointerCancel,
    child: MouseRegion(cursor: cursor, child: child),
  );

  @override
  Widget build(BuildContext context) {
    final obj = object;

    if (isThumbnail) {
      return child;
    }

    if (!interactive) {
      if (obj is TapePageObject) {
        // Study Tape remains tap-to-reveal even in Read-Only mode or when a
        // drawing tool is active, accepting Android stylus `buttons == 0` taps.
        return _buildStylusTapOnly(
          tapKey: ValueKey('study_tape_tap_${obj.id}'),
          onTap: () => onToggleTape?.call(obj),
        );
      }
      if (obj is InternalLinkPageObject) {
        if (suppressInternalLinkFollow) {
          return IgnorePointer(child: child);
        }
        // Internal hyperlink pill stays tappable to navigate even in Read-Only
        // mode or when a drawing tool is active, accepting `buttons == 0` taps.
        return _buildStylusTapOnly(
          tapKey: ValueKey('internal_link_tap_${obj.id}'),
          onTap: () => onFollowInternalLink?.call(obj),
        );
      }
      return IgnorePointer(child: child);
    }

    if (obj is InternalLinkPageObject) {
      if (obj.isLocked) {
        return _buildStylusTapOnly(
          tapKey: ValueKey('internal_link_tap_${obj.id}'),
          onTap: () {
            onSelect();
            if (!suppressInternalLinkFollow) {
              onFollowInternalLink?.call(obj);
            }
          },
        );
      }
      if (suppressInternalLinkFollow) {
        return _buildTrackedListener(
          listenerKey: ValueKey('internal_link_tap_${obj.id}'),
          cursor: SystemMouseCursors.grab,
          allowDrag: true,
        );
      }
      return _buildTrackedListener(
        listenerKey: ValueKey('internal_link_tap_${obj.id}'),
        cursor: SystemMouseCursors.click,
        allowDrag: true,
        allowLongPress: true,
      );
    }

    if (obj is TapePageObject) {
      if (obj.isLocked) {
        return _buildStylusTapOnly(
          tapKey: ValueKey('study_tape_tap_${obj.id}'),
          onTap: () {
            onSelect();
            onToggleTape?.call(obj);
          },
        );
      }
      return _buildTrackedListener(
        listenerKey: ValueKey('study_tape_tap_${obj.id}'),
        cursor: SystemMouseCursors.grab,
        allowDrag: true,
      );
    }

    if (obj.isLocked) {
      return _buildTrackedListener(
        cursor: SystemMouseCursors.click,
        allowDrag: false,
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

    return _buildTrackedListener(
      cursor: SystemMouseCursors.grab,
      allowDrag: true,
    );
  }
}
