// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/page_objects.dart';

/// Pure geometry helpers for translating a [PageObject] in local item space
/// into page/world coordinates while respecting object rotation and page bounds.
abstract final class PageObjectItemGeometry {
  /// Minimum margin (in logical px) preserved inside bounded page edges so an
  /// object can never be dragged completely out of reach.
  static const double pageEdgeMarginPx = 24.0;

  /// Rotates a drag [localDelta] expressed in the item's rotated local frame
  /// back into page/world coordinates.
  static Offset rotateLocalDeltaToWorld(
    Offset localDelta,
    double rotationRadians,
  ) {
    if (rotationRadians == 0.0) return localDelta;
    final cosA = math.cos(rotationRadians);
    final sinA = math.sin(rotationRadians);
    return Offset(
      localDelta.dx * cosA - localDelta.dy * sinA,
      localDelta.dx * sinA + localDelta.dy * cosA,
    );
  }

  /// Computes the next `(x, y)` origin after applying [localDelta], clamping
  /// to bounded page edges when [isWhiteboard] is `false`.
  static ({double x, double y}) computeMovedPosition({
    required double x,
    required double y,
    required Offset localDelta,
    required double rotationRadians,
    required bool isWhiteboard,
    required double pageWidth,
    required double pageHeight,
  }) {
    final worldDelta = rotateLocalDeltaToWorld(localDelta, rotationRadians);
    if (isWhiteboard) {
      return (x: x + worldDelta.dx, y: y + worldDelta.dy);
    }
    final nextX = (x + worldDelta.dx)
        .clamp(0.0, math.max(0.0, pageWidth - pageEdgeMarginPx))
        .toDouble();
    final nextY = (y + worldDelta.dy)
        .clamp(0.0, math.max(0.0, pageHeight - pageEdgeMarginPx))
        .toDouble();
    return (x: nextX, y: nextY);
  }

  /// Returns a copy of [object] moved by [localDelta] in its local frame.
  static PageObject applyMoveDelta({
    required PageObject object,
    required Offset localDelta,
    required bool isWhiteboard,
    required double pageWidth,
    required double pageHeight,
  }) {
    final next = computeMovedPosition(
      x: object.x,
      y: object.y,
      localDelta: localDelta,
      rotationRadians: object.rotationRadians,
      isWhiteboard: isWhiteboard,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );
    return object.copyWithRect(x: next.x, y: next.y);
  }
}

/// Stylus-safe raw pointer tracker for [PageObjectItem] tap-to-select,
/// body dragging, and dedicated text/sticky drag-bar dragging.
///
/// Bypasses Flutter's 36px stylus `kPanSlop` dead zone and `TapGestureRecognizer`
/// `buttons == 0` rejection on Android tablets while claiming pointers early
/// against `InputRouter`.
class PageObjectPointerTracker {
  PageObjectPointerTracker({
    required this.onClaimPointer,
    required this.onSelect,
    required this.onDragStart,
    required this.onMoveBy,
    required this.onDragEnd,
    required this.onItemTap,
    this.onItemDoubleTap,
  });

  static const double dragBarStartSlopPx = 1.5;
  static const double lockedTapMaxDriftPx = 24.0;
  static const double mouseDragThresholdPx = 4.0;
  static const double touchOrStylusDragThresholdPx = 12.0;
  static const int doubleTapTimeoutMs = 320;
  static const double doubleTapMaxDistancePx = 28.0;

  final ValueChanged<int> onClaimPointer;
  final VoidCallback onSelect;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onMoveBy;
  final VoidCallback onDragEnd;
  final VoidCallback onItemTap;
  final VoidCallback? onItemDoubleTap;

  int? _itemPointerId;
  Offset? _itemDownGlobalPos;
  Offset? _lastTapLocalPos;
  Offset _itemPendingLocalDelta = Offset.zero;
  bool _itemDragStarted = false;
  bool _itemAllowsDrag = false;
  Duration? _lastCompletedTapTimeStamp;
  Offset? _lastCompletedTapGlobalPos;

  /// Local position of the most recent completed tap inside the item body.
  Offset? get lastTapLocalPosition => _lastTapLocalPos;

  int? _dragBarPointerId;
  Offset _dragBarPendingLocalDelta = Offset.zero;
  bool _dragBarStarted = false;

  /// Whether a body drag is currently in progress.
  bool get isItemDragging => _itemDragStarted;

  /// Whether a dedicated drag-bar drag is currently in progress.
  bool get isDragBarDragging => _dragBarStarted;

  /// Whether either the item body or drag bar is currently tracking a pointer.
  bool get hasActivePointer =>
      _itemPointerId != null || _dragBarPointerId != null;

  /// Accepts non-mouse pointers unconditionally and mouse pointers only when
  /// the primary button is depressed.
  static bool isAllowedPrimaryPointer(PointerDownEvent event) =>
      event.kind != PointerDeviceKind.mouse ||
      (event.buttons & kPrimaryMouseButton) != 0;

  /// Cancels any active body or drag-bar pointer tracking, firing [onDragEnd]
  /// if a drag had already started.
  void cancelActiveTracking() {
    final wasDragging = _itemDragStarted || _dragBarStarted;
    _itemPointerId = null;
    _itemDownGlobalPos = null;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = false;
    _lastCompletedTapTimeStamp = null;
    _lastCompletedTapGlobalPos = null;
    _dragBarPointerId = null;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
    if (wasDragging) {
      onDragEnd();
    }
  }

  void handleItemPointerDown(
    PointerDownEvent event, {
    required bool allowDrag,
  }) {
    if (!isAllowedPrimaryPointer(event)) return;
    onClaimPointer(event.pointer);
    if (_itemPointerId != null) return;
    _itemPointerId = event.pointer;
    _itemDownGlobalPos = event.position;
    _lastTapLocalPos = event.localPosition;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = allowDrag;
  }

  void handleItemPointerMove(PointerMoveEvent event) {
    if (event.pointer != _itemPointerId || _itemDownGlobalPos == null) return;
    final globalDist = (event.position - _itemDownGlobalPos!).distance;
    if (!_itemAllowsDrag) {
      if (globalDist > lockedTapMaxDriftPx) {
        _itemPointerId = null;
        _itemDownGlobalPos = null;
        _itemPendingLocalDelta = Offset.zero;
      }
      return;
    }
    _itemPendingLocalDelta += event.localDelta;
    final dragThreshold = event.kind == PointerDeviceKind.mouse
        ? mouseDragThresholdPx
        : touchOrStylusDragThresholdPx;
    if (!_itemDragStarted) {
      if (globalDist < dragThreshold) return;
      _itemDragStarted = true;
      _lastCompletedTapTimeStamp = null;
      _lastCompletedTapGlobalPos = null;
      onSelect();
      onDragStart();
      onMoveBy(_itemPendingLocalDelta);
      _itemPendingLocalDelta = Offset.zero;
      return;
    }
    onMoveBy(event.localDelta);
  }

  void handleItemPointerUp(PointerUpEvent event) {
    if (event.pointer != _itemPointerId) return;
    final wasDragging = _itemDragStarted;
    final start = _itemDownGlobalPos;
    final allowsDrag = _itemAllowsDrag;
    _itemPointerId = null;
    _itemDownGlobalPos = null;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = false;
    if (wasDragging) {
      onDragEnd();
      return;
    }
    if (allowsDrag ||
        start == null ||
        (event.position - start).distance <= lockedTapMaxDriftPx) {
      _lastTapLocalPos = event.localPosition;
      final prevTime = _lastCompletedTapTimeStamp;
      final prevPos = _lastCompletedTapGlobalPos;
      final isDoubleTap =
          onItemDoubleTap != null &&
          prevTime != null &&
          prevPos != null &&
          (event.timeStamp - prevTime).inMilliseconds.abs() <=
              doubleTapTimeoutMs &&
          (event.position - prevPos).distance <= doubleTapMaxDistancePx;
      if (isDoubleTap) {
        _lastCompletedTapTimeStamp = null;
        _lastCompletedTapGlobalPos = null;
        onItemDoubleTap!();
      } else {
        _lastCompletedTapTimeStamp = event.timeStamp;
        _lastCompletedTapGlobalPos = event.position;
        onItemTap();
      }
    }
  }

  void handleItemPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _itemPointerId) return;
    final wasDragging = _itemDragStarted;
    _itemPointerId = null;
    _itemDownGlobalPos = null;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = false;
    if (wasDragging) {
      onDragEnd();
    }
  }

  void handleDragBarPointerDown(PointerDownEvent event) {
    if (!isAllowedPrimaryPointer(event)) return;
    onClaimPointer(event.pointer);
    if (_dragBarPointerId != null) return;
    _dragBarPointerId = event.pointer;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
  }

  void handleDragBarPointerMove(PointerMoveEvent event) {
    if (event.pointer != _dragBarPointerId) return;
    if (!_dragBarStarted) {
      _dragBarPendingLocalDelta += event.localDelta;
      if (_dragBarPendingLocalDelta.distance < dragBarStartSlopPx) return;
      _dragBarStarted = true;
      onSelect();
      onDragStart();
      onMoveBy(_dragBarPendingLocalDelta);
      _dragBarPendingLocalDelta = Offset.zero;
      return;
    }
    onMoveBy(event.localDelta);
  }

  void handleDragBarPointerUp(PointerUpEvent event) {
    if (event.pointer != _dragBarPointerId) return;
    final wasDragging = _dragBarStarted;
    _dragBarPointerId = null;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
    if (wasDragging) {
      onDragEnd();
    } else {
      onSelect();
    }
  }

  void handleDragBarPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _dragBarPointerId) return;
    final wasDragging = _dragBarStarted;
    _dragBarPointerId = null;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
    if (wasDragging) {
      onDragEnd();
    }
  }
}
