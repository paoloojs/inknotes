// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/page_objects.dart';
import '../canvas_host.dart';

/// Immutable live snapshot of an active cross-page Lasso translation drag
/// rendered above all page cards in world/strip/spread coordinates.
final class CrossPageLassoDragState {
  const CrossPageLassoDragState({
    required this.sourceHost,
    required this.selectionBounds,
    this.orientedBox,
    required this.dragDelta,
    required this.liveTransform,
    required this.draggedStrokes,
    required this.draggedObjects,
    required this.zoomHint,
    required this.hasLockedObjects,
    required this.allObjectsLocked,
    this.hoveredTargetPageIndex,
  });

  final CanvasHost sourceHost;
  final Rect2D selectionBounds;
  final LassoOrientedBox? orientedBox;
  final Vec2 dragDelta;
  final Transform2D liveTransform;
  final List<Stroke> draggedStrokes;
  final List<PageObject> draggedObjects;
  final double zoomHint;
  final bool hasLockedObjects;
  final bool allObjectsLocked;
  final int? hoveredTargetPageIndex;

  CrossPageLassoDragState copyWith({
    int? hoveredTargetPageIndex,
    bool clearHoveredTarget = false,
  }) => CrossPageLassoDragState(
    sourceHost: sourceHost,
    selectionBounds: selectionBounds,
    orientedBox: orientedBox,
    dragDelta: dragDelta,
    liveTransform: liveTransform,
    draggedStrokes: draggedStrokes,
    draggedObjects: draggedObjects,
    zoomHint: zoomHint,
    hasLockedObjects: hasLockedObjects,
    allObjectsLocked: allObjectsLocked,
    hoveredTargetPageIndex: clearHoveredTarget
        ? null
        : (hoveredTargetPageIndex ?? this.hoveredTargetPageIndex),
  );
}

/// Callback invoked on `PointerUp` of a Lasso translation drag to resolve
/// whether the dragged selection landed on a different target page and
/// transfer it atomically.
typedef CrossPageLassoDropResolver = bool Function({
  required Rect2D initialBounds,
  required Vec2 dragDelta,
  required List<Stroke> originalStrokes,
  required List<PageObject> originalObjects,
});

/// Per-[CanvasHost] hooks registered by multi-page canvas views for cross-page
/// Lasso drag previews and atomic drop transfers.
final class CrossPageLassoHostBinding {
  const CrossPageLassoHostBinding({
    required this.owner,
    required this.isWhiteboard,
    this.isOverlayActive = false,
    this.overlayActiveListenable,
    this.onDragStateChanged,
    this.onResolveDropTransfer,
  });

  final Object owner;
  final bool isWhiteboard;
  final bool isOverlayActive;
  final ValueListenable<bool>? overlayActiveListenable;
  final ValueChanged<CrossPageLassoDragState?>? onDragStateChanged;
  final CrossPageLassoDropResolver? onResolveDropTransfer;
}

/// Leak-free [Expando]-backed registry associating each [CanvasHost] with its
/// currently mounted multi-page canvas view's cross-page Lasso hooks.
abstract final class CrossPageLassoRegistry {
  static final Expando<CrossPageLassoHostBinding> _bindings =
      Expando<CrossPageLassoHostBinding>('cross_page_lasso_binding');
  static final Expando<bool> _overlayPainting = Expando<bool>(
    'cross_page_lasso_overlay_painting',
  );

  static void bind(CanvasHost host, CrossPageLassoHostBinding binding) {
    _bindings[host] = binding;
  }

  static void unbind(CanvasHost host, {required Object owner}) {
    final current = _bindings[host];
    if (current != null && identical(current.owner, owner)) {
      _bindings[host] = null;
      _overlayPainting[host] = null;
    }
  }

  static CrossPageLassoHostBinding? bindingFor(CanvasHost host) =>
      _bindings[host];

  /// Returns true while a cross-page floating overlay is actively painting the
  /// Lasso drag preview for [host], so the source page's Layer 3 skips
  /// duplicate painting.
  static bool isOverlayPainting(CanvasHost host) =>
      _overlayPainting[host] ?? false;

  static ValueListenable<bool>? overlayActiveListenableFor(CanvasHost host) =>
      _bindings[host]?.overlayActiveListenable;

  static void notifyDragState(CanvasHost host, CrossPageLassoDragState? state) {
    final binding = _bindings[host];
    if (binding == null || !binding.isOverlayActive) {
      _overlayPainting[host] = null;
      return;
    }
    _overlayPainting[host] = state != null;
    binding.onDragStateChanged?.call(state);
  }

  static void clearDragState(CanvasHost host) {
    final wasPainting = _overlayPainting[host] ?? false;
    _overlayPainting[host] = null;
    final binding = _bindings[host];
    if (wasPainting && binding != null && binding.isOverlayActive) {
      binding.onDragStateChanged?.call(null);
    }
  }
}
