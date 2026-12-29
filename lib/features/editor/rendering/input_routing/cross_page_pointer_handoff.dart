// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/viewport_controller.dart';
import 'cross_page_border_geometry.dart';
import 'input_routing_surface.dart';
import 'palm_rejection_arbiter.dart';

export 'cross_page_border_geometry.dart';

/// Coordinates continuous cross-page pointer handoff (Pen, Highlighter, Eraser,
/// Laser) and single-page border clamping (Shape, Lasso draw) across both the
/// continuous multi-page strip ([InputRouter]) and side-by-side spread
/// ([TwoPageSpreadInputRouter]).
final class CrossPagePointerHandoff {
  CrossPagePointerHandoff({required this.onActiveGesturePageIdChanged});

  final ValueChanged<String?> onActiveGesturePageIdChanged;

  int? _pointerId;
  PointerDeviceKind _kind = PointerDeviceKind.stylus;
  CrossPageToolPolicy _policy = CrossPageToolPolicy.passthrough;
  EditorToolState? _toolState;
  bool _forceEraser = false;
  bool _hasHardwarePressure = false;
  double _zoom = 1.0;

  PageSlot? _activeSlot;
  PageSlot? _anchorSlot;
  PageSlot? _lastVisitedSlot;
  int _activeSlotCommittedVersionBefore = 0;
  bool _didEraseAnyPage = false;
  PointerKinematicsSnapshot? _lastSample;

  bool get isActive => _pointerId != null;
  int? get activePointerId => _pointerId;
  PageSlot? get activeSlot => _activeSlot ?? _anchorSlot;

  /// Starts a tracked pointer gesture on [targetSlot].
  void start({
    required PointerDownEvent event,
    required InputRoutingSurface surface,
    required PageSlot targetSlot,
    required Vec2 pagePos,
    required EditorToolState effectiveToolState,
    required bool forceEraser,
    required double zoom,
  }) {
    if (!event.localPosition.isFinite) return;
    if (_pointerId != null && _pointerId != event.pointer) return;
    final isWhiteboard = surface.isWhiteboard || targetSlot.page.isWhiteboard;
    var policy = CrossPageBorderGeometry.resolvePolicy(
      toolState: effectiveToolState,
      forceEraser: forceEraser,
      isWhiteboard: isWhiteboard,
    );

    final page = targetSlot.page;
    final isLassoWithSelection =
        effectiveToolState.activeMode == EditorActiveMode.lasso &&
        page.canvasController.hasLassoSelection;
    final shouldClampStart =
        !isWhiteboard &&
        policy != CrossPageToolPolicy.passthrough &&
        !isLassoWithSelection;
    final startPos = shouldClampStart
        ? CrossPageBorderGeometry.clampToPage(pagePos, page.width, page.height)
        : pagePos;

    final sample = PointerKinematicsSnapshot.fromEvent(
      event,
      surfacePos: surface.viewportToSurface(event.localPosition),
      normalizedPressure: PalmRejectionArbiter.normalizePressure(event),
    );
    final hasHwPressure = PalmRejectionArbiter.hasHardwarePressure(event);
    final committedBefore = page.canvasController.committedLayerVersion.value;

    onActiveGesturePageIdChanged(page.id);
    targetSlot.startCanvasPointer(
      event.pointer,
      startPos,
      sample,
      effectiveToolState,
      forceEraser: forceEraser,
      hasHardwarePressure: hasHwPressure,
      zoom: zoom,
      kind: event.kind,
    );

    if (page.canvasController.activePointerId != event.pointer) {
      if (_pointerId == null) _clearState();
      return;
    }

    if (effectiveToolState.activeMode == EditorActiveMode.lasso &&
        page.canvasController.isLassoTransforming) {
      policy = CrossPageToolPolicy.passthrough;
    }

    _pointerId = event.pointer;
    _kind = event.kind;
    _policy = policy;
    _toolState = effectiveToolState;
    _forceEraser = forceEraser;
    _hasHardwarePressure = hasHwPressure;
    _zoom = zoom;
    _activeSlot = targetSlot;
    _anchorSlot = targetSlot;
    _lastVisitedSlot = targetSlot;
    _activeSlotCommittedVersionBefore = committedBefore;
    _didEraseAnyPage = false;
    _lastSample = sample;
  }

  /// Processes a `PointerMoveEvent`, performing seamless cross-page handoff or
  /// single-page clamping according to the active gesture's policy.
  void update(PointerMoveEvent event, {required InputRoutingSurface surface}) {
    if (_pointerId != event.pointer || !event.localPosition.isFinite) return;

    final sample = PointerKinematicsSnapshot.fromEvent(
      event,
      surfacePos: surface.viewportToSurface(event.localPosition),
      normalizedPressure: PalmRejectionArbiter.normalizePressure(event),
    );

    if (_policy == CrossPageToolPolicy.passthrough ||
        _policy == CrossPageToolPolicy.clampSinglePage) {
      final slot = _anchorSlot;
      if (slot == null) return;
      _forwardMove(
        slot,
        sample,
        event.pointer,
        clamp: _policy == CrossPageToolPolicy.clampSinglePage,
      );
      _lastSample = sample;
      return;
    }

    final currentSlot = _activeSlot;
    if (_policy == CrossPageToolPolicy.handoffStroke &&
        currentSlot != null &&
        currentSlot.page.canvasController.isAdjustingHoldShape) {
      _forwardMove(currentSlot, sample, event.pointer, clamp: true);
      _lastSample = sample;
      return;
    }

    final targetSlot = CrossPageBorderGeometry.findStrictSlot(
      surface.slots,
      sample.surfacePos,
      isWhiteboard: surface.isWhiteboard,
    );

    if (currentSlot != null &&
        targetSlot != null &&
        targetSlot.page.id == currentSlot.page.id) {
      _forwardMove(currentSlot, sample, event.pointer, clamp: true);
      _lastSample = sample;
      return;
    }

    if (currentSlot != null) {
      _exitSlot(
        slot: currentSlot,
        pointerId: event.pointer,
        next: sample,
        isFinalUp: false,
      );
    }

    if (targetSlot != null) {
      _enterSlot(
        slot: targetSlot,
        surface: surface,
        pointerId: event.pointer,
        curr: sample,
      );
    }

    _lastSample = sample;
  }

  /// Finalizes the active gesture on `PointerUpEvent`.
  void end(PointerUpEvent event, {required InputRoutingSurface surface}) {
    if (_pointerId != event.pointer) return;
    if (!event.localPosition.isFinite) {
      cancel(event.pointer);
      return;
    }

    final sample = PointerKinematicsSnapshot.fromEvent(
      event,
      surfacePos: surface.viewportToSurface(event.localPosition),
      normalizedPressure: PalmRejectionArbiter.normalizePressure(event),
    );

    if (_policy == CrossPageToolPolicy.passthrough ||
        _policy == CrossPageToolPolicy.clampSinglePage) {
      final slot = _anchorSlot;
      if (slot != null) {
        final raw = ViewportController.stripToPage(sample.surfacePos, slot);
        final pos = _policy == CrossPageToolPolicy.clampSinglePage
            ? CrossPageBorderGeometry.clampToPage(
                raw,
                slot.page.width,
                slot.page.height,
              )
            : raw;
        slot.endCanvasPointer(event.pointer, pos, sample);
      }
      _clearState();
      return;
    }

    final currentSlot = _activeSlot;
    if (currentSlot != null) {
      final page = currentSlot.page;
      final rawPagePos = ViewportController.stripToPage(
        sample.surfacePos,
        currentSlot,
      );
      final inside = CrossPageBorderGeometry.isInsidePage(
        rawPagePos,
        page.width,
        page.height,
      );
      if (inside ||
          (_policy == CrossPageToolPolicy.handoffStroke &&
              page.canvasController.isAdjustingHoldShape)) {
        final pos = inside
            ? rawPagePos
            : CrossPageBorderGeometry.clampToPage(
                rawPagePos,
                page.width,
                page.height,
              );
        currentSlot.endCanvasPointer(event.pointer, pos, sample);
      } else {
        _exitSlot(
          slot: currentSlot,
          pointerId: event.pointer,
          next: sample,
          isFinalUp: true,
        );
      }
    } else if (_policy == CrossPageToolPolicy.handoffEraser) {
      _lastVisitedSlot
          ?.page
          .canvasController
          .pageObjects
          .onEraseGestureCompleted
          ?.call(didErase: _didEraseAnyPage, wasForcedEraser: _forceEraser);
    }

    _clearState();
  }

  /// Cancels the active gesture if [pointerId] matches (or unconditionally
  /// when [pointerId] is `null`).
  void cancel([int? pointerId]) {
    if (_pointerId == null) return;
    if (pointerId != null && _pointerId != pointerId) return;
    final activePtr = _pointerId!;
    final slot = _activeSlot ?? _anchorSlot;
    if (slot != null && slot.page.canvasController.activePointerId != null) {
      slot.page.canvasController.cancelPointer(activePtr);
    }
    _clearState();
  }

  void _forwardMove(
    PageSlot slot,
    PointerKinematicsSnapshot sample,
    int pointerId, {
    required bool clamp,
  }) {
    var pos = ViewportController.stripToPage(sample.surfacePos, slot);
    if (clamp) {
      pos = CrossPageBorderGeometry.clampToPage(
        pos,
        slot.page.width,
        slot.page.height,
      );
    }
    slot.updateCanvasPointer(pointerId, pos, sample, kind: _kind);
  }

  void _exitSlot({
    required PageSlot slot,
    required int pointerId,
    required PointerKinematicsSnapshot next,
    required bool isFinalUp,
  }) {
    final prev = _lastSample ?? next;
    final page = slot.page;
    final cc = page.canvasController;
    final prevPagePos = ViewportController.stripToPage(prev.surfacePos, slot);
    final nextPagePos = ViewportController.stripToPage(next.surfacePos, slot);
    final clip = CrossPageBorderGeometry.clipSegmentToPageBounds(
      a: prevPagePos,
      b: nextPagePos,
      width: page.width,
      height: page.height,
    );

    final exitPoint =
        clip?.exitPoint ??
        CrossPageBorderGeometry.clampToPage(
          prevPagePos,
          page.width,
          page.height,
        );
    final exitKin = prev.lerpTo(next, clip?.tExit ?? 0.0);

    if (prevPagePos.distanceSquaredTo(exitPoint) > 1e-6) {
      slot.updateCanvasPointer(pointerId, exitPoint, exitKin, kind: _kind);
    }

    final suppressAutoDeselect =
        _policy == CrossPageToolPolicy.handoffEraser && !isFinalUp;
    if (_policy == CrossPageToolPolicy.handoffEraser &&
        cc.committedLayerVersion.value != _activeSlotCommittedVersionBefore) {
      _didEraseAnyPage = true;
    }

    final bridge = cc.pageObjects;
    final saved = suppressAutoDeselect ? bridge.onEraseGestureCompleted : null;
    if (suppressAutoDeselect) bridge.onEraseGestureCompleted = null;
    try {
      slot.endCanvasPointer(pointerId, exitPoint, exitKin);
    } finally {
      if (suppressAutoDeselect) bridge.onEraseGestureCompleted = saved;
    }
    if (suppressAutoDeselect) cc.clearEraserHover();
    _activeSlot = null;
  }

  void _enterSlot({
    required PageSlot slot,
    required InputRoutingSurface surface,
    required int pointerId,
    required PointerKinematicsSnapshot curr,
  }) {
    final toolState = _toolState;
    if (toolState == null) return;

    final notebook = surface.notebook;
    if (slot.index != notebook.currentPageIndex) {
      notebook.setCurrentPageIndexFromScroll(slot.index);
    }

    final page = slot.page;
    surface.bindPageCallbacks(page);

    final prev = _lastSample ?? curr;
    final prevPagePos = ViewportController.stripToPage(prev.surfacePos, slot);
    final currPagePos = CrossPageBorderGeometry.clampToPage(
      ViewportController.stripToPage(curr.surfacePos, slot),
      page.width,
      page.height,
    );
    final clip = CrossPageBorderGeometry.clipSegmentToPageBounds(
      a: prevPagePos,
      b: currPagePos,
      width: page.width,
      height: page.height,
    );
    final enterPoint = clip?.enterPoint ?? currPagePos;
    final enterKin = prev.lerpTo(curr, clip?.tEnter ?? 1.0);

    final cc = page.canvasController;
    _activeSlotCommittedVersionBefore = cc.committedLayerVersion.value;
    onActiveGesturePageIdChanged(page.id);
    slot.startCanvasPointer(
      pointerId,
      enterPoint,
      enterKin,
      toolState,
      forceEraser: _forceEraser,
      hasHardwarePressure: _hasHardwarePressure,
      zoom: _zoom,
      kind: _kind,
    );
    if (cc.activePointerId != pointerId) return;

    _activeSlot = slot;
    _lastVisitedSlot = slot;
    if (enterPoint.distanceSquaredTo(currPagePos) > 1e-6) {
      slot.updateCanvasPointer(pointerId, currPagePos, curr, kind: _kind);
    }
  }

  void _clearState() {
    _pointerId = null;
    _toolState = null;
    _forceEraser = false;
    _activeSlot = null;
    _anchorSlot = null;
    _lastVisitedSlot = null;
    _activeSlotCommittedVersionBefore = 0;
    _didEraseAnyPage = false;
    _lastSample = null;
    onActiveGesturePageIdChanged(null);
  }
}
