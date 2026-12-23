// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/viewport_controller.dart';

/// Lightweight, binding-independent touch velocity estimator over a sliding
/// ~110ms window using event timestamps directly.
final class TouchVelocityTracker {
  static const Duration _window = Duration(milliseconds: 110);
  static const Duration _pauseCutoff = Duration(milliseconds: 60);

  final List<({Duration time, Offset pos})> _samples =
      <({Duration time, Offset pos})>[];

  void addPosition(Duration timeStamp, Offset position) {
    _samples.add((time: timeStamp, pos: position));
    final cutoff = timeStamp - _window;
    while (_samples.length > 2 && _samples.first.time < cutoff) {
      _samples.removeAt(0);
    }
    if (_samples.length > 16) {
      _samples.removeRange(0, _samples.length - 16);
    }
  }

  Offset getPixelsPerSecond() {
    if (_samples.length < 2) return Offset.zero;
    final last = _samples.last;
    final prev = _samples[_samples.length - 2];
    // If the user held their finger still before lifting, do not fling.
    if (last.time - prev.time > _pauseCutoff &&
        (last.pos - prev.pos).distanceSquared < 4.0) {
      return Offset.zero;
    }
    final first = _samples.first;
    final dtSec =
        (last.time - first.time).inMicroseconds /
        Duration.microsecondsPerSecond;
    if (dtSec < 0.004) return Offset.zero;
    return (last.pos - first.pos) / dtSec;
  }
}

/// Shared viewport navigation gesture handler for mouse pan, single-finger
/// touch pan (with optional fling inertia), multi-touch pinch-zoom, cardinal
/// scroll-axis locking, and wheel/trackpad scale signals.
final class CanvasNavigationGestureHandler {
  CanvasNavigationGestureHandler({
    required this.trackFlingVelocity,
    this.allowPinchAboveTwoPointers = false,
    this.onBeginTouchInteraction,
    this.onEndTouchInteraction,
    this.onBeginMouseInteraction,
    this.onEndMouseInteraction,
  });

  final bool trackFlingVelocity;
  final bool allowPinchAboveTwoPointers;
  final VoidCallback? onBeginTouchInteraction;
  final VoidCallback? onEndTouchInteraction;
  final VoidCallback? onBeginMouseInteraction;
  final VoidCallback? onEndMouseInteraction;

  /// Fires when desktop middle/right/Space+Left mouse panning starts or stops
  /// so the cursor updates without rebuilding the canvas view.
  final ValueNotifier<bool> isMousePanning = ValueNotifier<bool>(false);

  /// Cardinal axis locker active at fit zoom when configured by user prefs.
  final CardinalScrollAxisLocker scrollAxisLocker = CardinalScrollAxisLocker();

  final Map<int, Offset> _touchPointers = <int, Offset>{};
  TouchVelocityTracker? _touchVelocityTracker;
  int? _mousePanPointerId;
  Offset? _lastMousePanPos;
  bool _touchInteractionActive = false;
  bool _mousePanInteractionActive = false;

  int get touchPointerCount => _touchPointers.length;
  bool get hasTouchPointers => _touchPointers.isNotEmpty;
  bool containsTouchPointer(int pointerId) =>
      _touchPointers.containsKey(pointerId);
  bool isMousePanPointer(int pointerId) => _mousePanPointerId == pointerId;

  static bool isMiddleOrRightMouseButton(int buttons) =>
      (buttons & kMiddleMouseButton) != 0 ||
      (buttons & kSecondaryMouseButton) != 0;

  static bool isAnyPrimaryActionMouseButton(int buttons) =>
      (buttons &
          (kPrimaryMouseButton | kMiddleMouseButton | kSecondaryMouseButton)) !=
      0;

  static double wheelZoomFactor(double scrollDeltaDy) =>
      math.exp(-scrollDeltaDy * 0.0022);

  void beginMousePan(int pointerId, Offset localPosition) {
    scrollAxisLocker.reset();
    _mousePanPointerId = pointerId;
    _lastMousePanPos = localPosition;
    isMousePanning.value = true;
    if (!_mousePanInteractionActive) {
      _mousePanInteractionActive = true;
      onBeginMouseInteraction?.call();
    }
  }

  /// Processes a mouse-pan [PointerMoveEvent]. Returns `true` if consumed.
  bool handleMousePanMove(
    PointerMoveEvent event, {
    required bool lockScrollAxisAtFitZoom,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
    required ValueChanged<Offset> onPanBy,
  }) {
    if (_mousePanPointerId != event.pointer || _lastMousePanPos == null) {
      return false;
    }
    final rawDelta = event.localPosition - _lastMousePanPos!;
    _lastMousePanPos = event.localPosition;
    final delta = scrollAxisLocker.filterDelta(
      rawDelta,
      enabled: lockScrollAxisAtFitZoom,
      isWhiteboard: isWhiteboard,
      currentScale: currentScale,
      fitScale: fitScale,
    );
    if (delta != Offset.zero) {
      onPanBy(delta);
    }
    return true;
  }

  /// Ends mouse panning if [pointerId] owns it. Returns `true` if matched.
  bool endMousePanIfMatching(int pointerId) {
    if (_mousePanPointerId != pointerId) return false;
    _mousePanPointerId = null;
    _lastMousePanPos = null;
    isMousePanning.value = false;
    scrollAxisLocker.reset();
    if (_mousePanInteractionActive) {
      _mousePanInteractionActive = false;
      onEndMouseInteraction?.call();
    }
    return true;
  }

  void beginTouchInteraction() {
    if (!_touchInteractionActive) {
      _touchInteractionActive = true;
      onBeginTouchInteraction?.call();
    }
  }

  void endTouchInteractionIfIdle() {
    if (_touchPointers.isEmpty && _touchInteractionActive) {
      _touchInteractionActive = false;
      onEndTouchInteraction?.call();
    }
  }

  void registerTouchPointer(
    int pointerId,
    Offset localPosition, {
    Duration? timeStamp,
    bool beginInteraction = false,
  }) {
    _touchPointers[pointerId] = localPosition;
    scrollAxisLocker.reset();
    if (trackFlingVelocity) {
      if (_touchPointers.length == 1 && timeStamp != null) {
        _touchVelocityTracker = TouchVelocityTracker()
          ..addPosition(timeStamp, localPosition);
      } else {
        _touchVelocityTracker = null;
      }
    }
    if (beginInteraction) {
      beginTouchInteraction();
    }
  }

  void recordTouchVelocitySample(Duration timeStamp, Offset localPosition) {
    _touchVelocityTracker?.addPosition(timeStamp, localPosition);
  }

  void clearVelocityTracker() {
    _touchVelocityTracker = null;
  }

  /// Clears all tracked touch pointers (e.g. when a stylus takes priority).
  void clearTouchPointers() {
    _touchPointers.clear();
    _touchVelocityTracker = null;
    scrollAxisLocker.reset();
    endTouchInteractionIfIdle();
  }

  /// Returns `true` when [pointerId] is currently the sole touch-pan pointer
  /// (not owned by an active page drawing gesture).
  bool isSingleTouchPanPointer(
    int pointerId, {
    required int? activeCanvasPointerId,
  }) {
    return _touchPointers.length == 1 &&
        _touchPointers.containsKey(pointerId) &&
        activeCanvasPointerId != pointerId;
  }

  /// Detaches [pointerId] from [_touchPointers] without resetting axis lock or
  /// velocity tracking yet (used before evaluating fling velocity on up).
  bool detachTouchPointer(int pointerId) {
    return _touchPointers.remove(pointerId) != null;
  }

  /// Finalizes touch release cleanup after fling evaluation or cancellation.
  void finalizeTouchRelease({required bool removedTouch}) {
    if (removedTouch) {
      scrollAxisLocker.reset();
    }
    if (_touchPointers.isEmpty) {
      _touchVelocityTracker = null;
    }
    endTouchInteractionIfIdle();
  }

  /// Handles 1-finger touch pan or 2-finger pinch-zoom on [PointerMoveEvent].
  void handleTouchNavigationMove(
    PointerMoveEvent event, {
    required bool lockScrollAxisAtFitZoom,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
    required double minScale,
    required double maxScale,
    required bool isZoomLocked,
    required ValueChanged<Offset> onPanBy,
    required void Function({
      required Offset prevCenter,
      required Offset nextCenter,
      required double scaleDelta,
    })
    onPinchZoom,
  }) {
    beginTouchInteraction();
    final prevPos = _touchPointers[event.pointer]!;
    final nextPos = event.localPosition;

    if (_touchPointers.length == 1) {
      _touchPointers[event.pointer] = nextPos;
      _touchVelocityTracker?.addPosition(event.timeStamp, nextPos);
      final delta = scrollAxisLocker.filterDelta(
        nextPos - prevPos,
        enabled: lockScrollAxisAtFitZoom,
        isWhiteboard: isWhiteboard,
        currentScale: currentScale,
        fitScale: fitScale,
      );
      if (delta != Offset.zero) {
        onPanBy(delta);
      }
      return;
    }

    final shouldPinch = allowPinchAboveTwoPointers
        ? _touchPointers.length >= 2
        : _touchPointers.length == 2;
    if (shouldPinch) {
      _touchVelocityTracker = null;
      final otherEntry = _touchPointers.entries.firstWhere(
        (e) => e.key != event.pointer,
      );
      final otherPos = otherEntry.value;

      final prevCenter = (prevPos + otherPos) * 0.5;
      final nextCenter = (nextPos + otherPos) * 0.5;
      final prevDist = (prevPos - otherPos).distance;
      final nextDist = (nextPos - otherPos).distance;

      _touchPointers[event.pointer] = nextPos;

      final scaleDelta = prevDist > 10.0
          ? (nextDist / prevDist).clamp(0.85, 1.18)
          : 1.0;
      final projectedScale = isZoomLocked
          ? currentScale
          : (currentScale * scaleDelta).clamp(minScale, maxScale);
      final filteredPan = scrollAxisLocker.filterDelta(
        nextCenter - prevCenter,
        enabled: lockScrollAxisAtFitZoom,
        isWhiteboard: isWhiteboard,
        currentScale: projectedScale,
        fitScale: fitScale,
      );
      onPinchZoom(
        prevCenter: prevCenter,
        nextCenter: prevCenter + filteredPan,
        scaleDelta: scaleDelta,
      );
      return;
    }

    _touchPointers[event.pointer] = nextPos;
  }

  /// Consumes the touch velocity tracker and returns an axis-constrained fling
  /// velocity if it meets [ViewportController.minFlingVelocity], or `null`.
  Offset? consumeFlingVelocity({
    required Duration timeStamp,
    required Offset localPosition,
    required bool lockScrollAxisAtFitZoom,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    final tracker = _touchVelocityTracker;
    _touchVelocityTracker = null;
    Offset? eligibleVelocity;
    if (tracker != null) {
      tracker.addPosition(timeStamp, localPosition);
      final rawVelocity = tracker.getPixelsPerSecond();
      final velocity = scrollAxisLocker.constrainVelocity(
        rawVelocity,
        enabled: lockScrollAxisAtFitZoom,
        isWhiteboard: isWhiteboard,
        currentScale: currentScale,
        fitScale: fitScale,
      );
      if (velocity.distance >= ViewportController.minFlingVelocity) {
        eligibleVelocity = velocity;
      }
    }
    scrollAxisLocker.reset();
    endTouchInteractionIfIdle();
    return eligibleVelocity;
  }

  /// Routes mouse wheel scroll/Ctrl+wheel zoom and trackpad pinch signals.
  void handlePointerSignal(
    PointerSignalEvent event, {
    required bool isCtrlPressed,
    required bool isShiftPressed,
    required bool isZoomLocked,
    required void Function(Offset focalViewportPos, double factor) onZoomAround,
    required void Function(Offset scrollDelta, bool isShiftPressed) onScroll,
  }) {
    if (event is PointerScrollEvent) {
      if (isCtrlPressed && !isZoomLocked) {
        onZoomAround(
          event.localPosition,
          wheelZoomFactor(event.scrollDelta.dy),
        );
      } else {
        onScroll(event.scrollDelta, isShiftPressed);
      }
    } else if (event is PointerScaleEvent) {
      onZoomAround(event.localPosition, event.scale);
    }
  }

  void dispose() {
    _touchPointers.clear();
    _touchVelocityTracker = null;
    _mousePanPointerId = null;
    _lastMousePanPos = null;
    scrollAxisLocker.reset();
    isMousePanning.dispose();
  }
}
