// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/viewport_controller.dart';
import 'touch_velocity_tracker.dart';

export 'touch_velocity_tracker.dart';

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

  static const double minPinchSpanPx = 24.0;
  static const double _maxSingleEventSpanRatio = 3.0;
  static const double _minSingleEventSpanRatio = 0.33;

  final Map<int, Offset> _touchPointers = <int, Offset>{};
  int? _pinchPointerA;
  int? _pinchPointerB;
  double? _pinchBaselineSpan;
  double? _pinchBaselineScale;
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

  static double wheelZoomFactor(double scrollDeltaDy) => scrollDeltaDy.isFinite
      ? math.exp((-scrollDeltaDy * 0.0022).clamp(-4.0, 4.0))
      : 1.0;

  void beginMousePan(int pointerId, Offset localPosition) {
    if (!localPosition.isFinite) return;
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
    if (!event.localPosition.isFinite) return true;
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

  void _resetPinchBaseline() {
    _pinchBaselineSpan = null;
    _pinchBaselineScale = null;
    if (_pinchPointerA != null && !_touchPointers.containsKey(_pinchPointerA)) {
      _pinchPointerA = null;
    }
    if (_pinchPointerB != null && !_touchPointers.containsKey(_pinchPointerB)) {
      _pinchPointerB = null;
    }
    if (_touchPointers.length < 2) {
      _pinchPointerA = null;
      _pinchPointerB = null;
    }
  }

  void registerTouchPointer(
    int pointerId,
    Offset localPosition, {
    Duration? timeStamp,
    bool beginInteraction = false,
  }) {
    if (!localPosition.isFinite) return;
    _touchPointers[pointerId] = localPosition;
    _resetPinchBaseline();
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

  /// Keeps a registered touch pointer's position live while it is drawing or
  /// within tap-spawn slop so promoting to pinch-zoom never jumps from stale
  /// `PointerDown` coordinates.
  void syncTouchPointerPosition(int pointerId, Offset localPosition) {
    if (localPosition.isFinite && _touchPointers.containsKey(pointerId)) {
      _touchPointers[pointerId] = localPosition;
    }
  }

  void recordTouchVelocitySample(Duration timeStamp, Offset localPosition) {
    if (localPosition.isFinite) {
      _touchVelocityTracker?.addPosition(timeStamp, localPosition);
    }
  }

  void clearVelocityTracker() {
    _touchVelocityTracker = null;
  }

  /// Clears all tracked touch pointers (e.g. when a stylus takes priority).
  void clearTouchPointers() {
    _touchPointers.clear();
    _resetPinchBaseline();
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
    final removed = _touchPointers.remove(pointerId) != null;
    if (removed) {
      _resetPinchBaseline();
    }
    return removed;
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
  ({bool moved, bool zoomed}) handleTouchNavigationMove(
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
    if (!prevPos.isFinite || !nextPos.isFinite) {
      return (moved: false, zoomed: false);
    }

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
        return (moved: delta.distance > 1.0, zoomed: false);
      }
      return (moved: false, zoomed: false);
    }

    final shouldPinch = allowPinchAboveTwoPointers
        ? _touchPointers.length >= 2
        : _touchPointers.length == 2;
    if (shouldPinch) {
      _touchVelocityTracker = null;
      if (_pinchPointerA == null ||
          _pinchPointerB == null ||
          !_touchPointers.containsKey(_pinchPointerA) ||
          !_touchPointers.containsKey(_pinchPointerB)) {
        final ids = _touchPointers.keys.toList(growable: false);
        _pinchPointerA = ids[0];
        _pinchPointerB = ids[1];
        _pinchBaselineSpan = null;
        _pinchBaselineScale = null;
      }

      if (event.pointer != _pinchPointerA && event.pointer != _pinchPointerB) {
        _touchPointers[event.pointer] = nextPos;
        return (moved: false, zoomed: false);
      }

      final otherId = event.pointer == _pinchPointerA
          ? _pinchPointerB!
          : _pinchPointerA!;
      final otherPos = _touchPointers[otherId]!;

      final prevCenter = (prevPos + otherPos) * 0.5;
      final nextCenter = (nextPos + otherPos) * 0.5;
      final prevDist = (prevPos - otherPos).distance;
      final nextDist = (nextPos - otherPos).distance;

      _touchPointers[event.pointer] = nextPos;

      var scaleDelta = 1.0;
      if (!isZoomLocked &&
          prevDist >= minPinchSpanPx &&
          nextDist >= minPinchSpanPx) {
        final stepRatio = nextDist / prevDist;
        if (stepRatio > _maxSingleEventSpanRatio ||
            stepRatio < _minSingleEventSpanRatio) {
          // Hardware glitch / teleport guard: re-anchor without a scale spike.
          _pinchBaselineSpan = nextDist;
          _pinchBaselineScale = currentScale;
        } else {
          if (_pinchBaselineSpan == null ||
              (currentScale >= maxScale - 1e-4 && stepRatio < 1.0) ||
              (currentScale <= minScale + 1e-4 && stepRatio > 1.0)) {
            _pinchBaselineSpan = prevDist;
            _pinchBaselineScale = currentScale;
          }
          final desiredScale =
              (_pinchBaselineScale! * (nextDist / _pinchBaselineSpan!)).clamp(
                minScale,
                maxScale,
              );
          final rawDelta = currentScale > 1e-6
              ? (desiredScale / currentScale)
              : 1.0;
          scaleDelta = rawDelta.clamp(0.85, 1.18).toDouble();
        }
      } else if (!isZoomLocked && nextDist >= minPinchSpanPx) {
        _pinchBaselineSpan = nextDist;
        _pinchBaselineScale = currentScale;
      }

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
      return (
        moved: filteredPan.distance > 1.0,
        zoomed: !isZoomLocked && (scaleDelta - 1.0).abs() > 1e-4,
      );
    }

    _touchPointers[event.pointer] = nextPos;
    return (moved: false, zoomed: false);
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
      if (!event.localPosition.isFinite || !event.scrollDelta.isFinite) return;
      if (isCtrlPressed && !isZoomLocked) {
        onZoomAround(
          event.localPosition,
          wheelZoomFactor(event.scrollDelta.dy),
        );
      } else {
        onScroll(event.scrollDelta, isShiftPressed);
      }
    } else if (event is PointerScaleEvent) {
      if (!event.localPosition.isFinite ||
          !event.scale.isFinite ||
          event.scale <= 0) {
        return;
      }
      onZoomAround(event.localPosition, event.scale);
    }
  }

  void dispose() {
    _touchPointers.clear();
    _resetPinchBaseline();
    _touchVelocityTracker = null;
    _mousePanPointerId = null;
    _lastMousePanPos = null;
    scrollAxisLocker.reset();
    isMousePanning.dispose();
  }
}
