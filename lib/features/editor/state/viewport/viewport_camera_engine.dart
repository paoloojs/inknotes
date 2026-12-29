// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import 'viewport_geometry.dart';
import 'viewport_motion_driver.dart';
import 'viewport_status_notifiers.dart';
import 'viewport_strip_layout.dart';
import 'viewport_visibility.dart';

/// Stateful camera coordinator backing [ViewportController].
///
/// Owns pan/zoom camera state, layout cache, motion driver orchestration, and
/// delegates low-frequency secondary notifiers to [ViewportStatusNotifiers].
final class ViewportCameraEngine {
  ViewportCameraEngine({
    required this._onTransformChanged,
    ValueNotifier<double>? zoomNotifier,
    TickerProvider? vsync,
    ValueChanged<int>? onActivePageChanged,
    int Function()? currentPageIndexProvider,
    double pageGap = StripLayout.defaultPageGap,
    this._isWhiteboard = false,
  }) : _layoutCache = StripLayoutCache(pageGap: pageGap),
       _status = ViewportStatusNotifiers(
         zoomNotifier: zoomNotifier,
         onActivePageChanged: onActivePageChanged,
         currentPageIndexProvider: currentPageIndexProvider,
       ) {
    _motion = ViewportMotionDriver(
      vsync: vsync,
      isDisposed: () => _status.isDisposed,
      readPanOffset: () => _panOffset,
      readScale: () => _scale,
      clampPan: clampIfBounded,
      onMotionStateChanged: _syncInteractingState,
      onFlingFrame: _applyFlingFrame,
      onRecenterFrame: _applyRecenterFrame,
      onRecenterCompleted: _finishRecenterFrame,
    );
  }

  final VoidCallback _onTransformChanged;
  final StripLayoutCache _layoutCache;
  final ViewportStatusNotifiers _status;
  late final ViewportMotionDriver _motion;

  Size _viewportSize = Size.zero;
  double _scale = 1.0;
  Offset _panOffset = Offset.zero;
  bool _isZoomLocked = false;
  bool _isWhiteboard;

  ValueNotifier<int> get cullingRevision => _status.cullingRevision;
  ValueNotifier<OffscreenDirection?> get offscreenDirection =>
      _status.offscreenDirection;
  ValueNotifier<bool> get interactingListenable =>
      _status.interactingListenable;

  double get scale => _scale;
  Offset get panOffset => _panOffset;
  Size get viewportSize => _viewportSize;
  StripLayout get layout => _layoutCache.layout;
  PageScrollDirection get scrollDirection => _layoutCache.scrollDirection;
  bool get isZoomLocked => _isZoomLocked;
  bool get isWhiteboard => _isWhiteboard;
  double get effectiveMinScale => _isWhiteboard
      ? ViewportGeometry.whiteboardMinScale
      : ViewportGeometry.minScale;
  bool get isFlinging => _motion.isFlinging;
  bool get isAnimatingToPage => _motion.isAnimatingToPage;
  bool get isInteracting =>
      _status.hasActiveGesture || isFlinging || isAnimatingToPage;
  int get layoutComputationCount => _layoutCache.computationCount;

  void beginInteraction() =>
      _status.beginInteraction(isMotionActive: isFlinging || isAnimatingToPage);

  void endInteraction() =>
      _status.endInteraction(isMotionActive: isFlinging || isAnimatingToPage);

  void setWhiteboardMode(bool enabled) {
    _isWhiteboard = enabled;
    if (enabled) _status.clearOffscreenDirection();
  }

  void setZoomLocked(bool locked) => _isZoomLocked = locked;

  bool updateLayout(
    List<EditorPageSession> pages,
    PageScrollDirection direction, {
    bool notify = true,
  }) {
    if (!_layoutCache.update(pages, direction)) return false;
    if (notify) _status.bumpCullingRevision();
    return true;
  }

  void updateViewportSize(Size size, {bool notify = true}) {
    if (_viewportSize == size) return;
    _viewportSize = size;
    if (notify) {
      _status.updateCullingBucketIfCrossed(
        panOffset: _panOffset,
        scale: _scale,
        force: true,
      );
    }
  }

  double computeFitScaleForPage(int pageIndex) {
    if (_viewportSize == Size.zero || layout.slots.isEmpty) return 1.0;
    final idx = pageIndex.clamp(0, layout.slots.length - 1);
    return ViewportGeometry.computeFitScaleForSlot(
      slotRect: layout.slots[idx].rect,
      viewportSize: _viewportSize,
    );
  }

  double get currentFitScale {
    final activeIdx =
        _status.currentPageIndexProvider?.call() ??
        computeActivePageIndex(fallbackIndex: 0);
    return computeFitScaleForPage(activeIdx);
  }

  void fitPageToViewport(int pageIndex, {bool ignoreLock = false}) {
    stopFling();
    if (_viewportSize == Size.zero || layout.slots.isEmpty) return;
    if (_isZoomLocked && !ignoreLock) {
      scrollToPageIndex(pageIndex);
      return;
    }
    final idx = pageIndex.clamp(0, layout.slots.length - 1);
    final fitScale = computeFitScaleForPage(idx);
    _scale = fitScale;
    _panOffset = ViewportGeometry.computeCenteredPanOffsetForSlot(
      slotRect: layout.slots[idx].rect,
      viewportSize: _viewportSize,
      scale: fitScale,
    );
    _commitCameraUpdate(syncZoom: true, forceCulling: true);
  }

  void scrollToPageIndex(int pageIndex) {
    stopFling();
    if (_viewportSize == Size.zero || layout.slots.isEmpty) return;
    _panOffset = _centeredPanOffsetForPage(pageIndex);
    _commitCameraUpdate(forceCulling: true);
  }

  bool animateToPageIndex(
    int pageIndex, {
    Duration duration = ViewportMotionDriver.backToPageAnimationDuration,
    Curve curve = Curves.easeOutCubic,
  }) {
    stopFling();
    if (_viewportSize == Size.zero || layout.slots.isEmpty) return false;
    final target = _centeredPanOffsetForPage(pageIndex);
    if ((target - _panOffset).distanceSquared < 0.25) {
      _panOffset = target;
      _onTransformChanged();
      _syncOffscreenDirection();
      return false;
    }
    _motion.startRecenter(
      startOffset: _panOffset,
      targetOffset: target,
      startScale: _scale,
      targetScale: _scale,
      duration: duration,
      curve: curve,
    );
    return true;
  }

  void fitToContent(
    Rect? contentBounds, {
    double paddingPt = 48.0,
    bool animate = true,
    Duration duration = ViewportMotionDriver.backToPageAnimationDuration,
    Curve curve = Curves.easeOutCubic,
  }) {
    stopFling();
    if (_viewportSize == Size.zero) return;
    final target = ViewportGeometry.computeFitToContentCamera(
      contentBounds: contentBounds,
      viewportSize: _viewportSize,
      currentScale: _scale,
      isZoomLocked: _isZoomLocked,
      minAllowedScale: effectiveMinScale,
      maxAllowedScale: ViewportGeometry.maxScale,
      paddingPt: paddingPt,
    );
    final needsAnimate =
        (target.panOffset - _panOffset).distanceSquared >= 0.25 ||
        (target.scale - _scale).abs() >= 1e-4;
    if (animate && _motion.hasVsync && needsAnimate) {
      _motion.startRecenter(
        startOffset: _panOffset,
        targetOffset: target.panOffset,
        startScale: _scale,
        targetScale: target.scale,
        duration: duration,
        curve: curve,
      );
      return;
    }
    _scale = target.scale;
    _panOffset = target.panOffset;
    _commitCameraUpdate(syncZoom: true, forceCulling: true);
  }

  void centerWorldPoint(Offset worldPoint) {
    if (!worldPoint.isFinite || _viewportSize == Size.zero) return;
    stopFling();
    _panOffset = clampIfBounded(
      Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5) -
          worldPoint * _scale,
    );
    _commitCameraUpdate(forceCulling: true);
  }

  bool stepRecenterAt(Duration elapsed) => _motion.stepRecenterAt(elapsed);
  void stopRecenterAnimation() => _motion.stopRecenterAnimation();

  void panBy(Offset delta) {
    if (!delta.isFinite) return;
    stopFling();
    _applyPanOffset(_panOffset + delta);
  }

  void scrollByWheel({
    required Offset scrollDelta,
    required bool isShiftPressed,
  }) {
    if (!scrollDelta.isFinite) return;
    stopFling();
    final delta = ViewportGeometry.computeWheelPanDelta(
      scrollDelta: scrollDelta,
      scrollDirection: scrollDirection,
      isShiftPressed: isShiftPressed,
    );
    _applyPanOffset(_panOffset - delta);
  }

  static bool _isPosFinite(double v) => v.isFinite && v > 0;

  void zoomBy(double factor) {
    if (!_isPosFinite(factor) || _isZoomLocked || _viewportSize == Size.zero) {
      return;
    }
    zoomAround(_viewportSize.center(Offset.zero), factor);
  }

  void resetZoomInPlace() {
    if (_isZoomLocked || _viewportSize == Size.zero) return;
    if ((_scale - 1.0).abs() < 1e-4) return;
    zoomAround(_viewportSize.center(Offset.zero), 1.0 / _scale);
  }

  void zoomAround(Offset focalViewportPos, double factor) {
    if (_isZoomLocked || !focalViewportPos.isFinite || !_isPosFinite(factor)) {
      return;
    }
    stopFling();
    final next = ViewportGeometry.computeZoomAroundCamera(
      focalViewportPos: focalViewportPos,
      factor: factor,
      currentScale: _scale,
      currentPanOffset: _panOffset,
      minAllowedScale: effectiveMinScale,
      maxAllowedScale: ViewportGeometry.maxScale,
      isWhiteboard: _isWhiteboard,
      stripSize: layout.stripSize,
      viewportSize: _viewportSize,
    );
    if (next == null) return;
    _scale = next.scale;
    _panOffset = next.panOffset;
    _commitCameraUpdate(syncZoom: true, syncActivePage: true);
  }

  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) {
    if (!prevCenter.isFinite ||
        !nextCenter.isFinite ||
        !_isPosFinite(scaleDelta)) {
      return;
    }
    stopFling();
    if (_isZoomLocked) {
      _applyPanOffset(_panOffset + (nextCenter - prevCenter));
      return;
    }

    final next = ViewportGeometry.computePinchZoomCamera(
      prevCenter: prevCenter,
      nextCenter: nextCenter,
      scaleDelta: scaleDelta,
      currentScale: _scale,
      currentPanOffset: _panOffset,
      minAllowedScale: effectiveMinScale,
      maxAllowedScale: ViewportGeometry.maxScale,
      isWhiteboard: _isWhiteboard,
      stripSize: layout.stripSize,
      viewportSize: _viewportSize,
    );
    _scale = next.scale;
    _panOffset = next.panOffset;
    _commitCameraUpdate(syncZoom: true, syncActivePage: true);
  }

  bool startFling(Offset pixelsPerSecond) =>
      _motion.startFling(pixelsPerSecond);
  bool stepFlingAt(double elapsedSeconds) =>
      _motion.stepFlingAt(elapsedSeconds);
  void stopFling() => _motion.stopFling();

  void restoreTransformMatrix(Matrix4 matrix) {
    stopFling();
    final extracted = ViewportGeometry.extractCameraFromMatrix(matrix);
    if (extracted == null) return;
    final scaleChanged = (extracted.scale - _scale).abs() > 1e-6;
    final panChanged =
        (extracted.panOffset - _panOffset).distanceSquared > 1e-9;
    if (!scaleChanged && !panChanged) return;
    _scale = extracted.scale;
    _panOffset = extracted.panOffset;
    _commitCameraUpdate(syncZoom: scaleChanged, syncActivePage: true);
  }

  int computeActivePageIndex({int fallbackIndex = 0}) =>
      ViewportVisibility.computeActivePageIndex(
        layout: layout,
        viewportSize: _viewportSize,
        panOffset: _panOffset,
        scale: _scale,
        fallbackIndex: fallbackIndex,
      );

  OffscreenDirection? computeOffscreenDirection(
    int pageIndex, {
    double thresholdPx = ViewportVisibility.backToPageThresholdPx,
  }) => ViewportVisibility.computeOffscreenDirection(
    layout: layout,
    viewportSize: _viewportSize,
    panOffset: _panOffset,
    scale: _scale,
    isWhiteboard: _isWhiteboard,
    pageIndex: pageIndex,
    thresholdPx: thresholdPx,
  );

  Offset clampIfBounded(Offset raw) => ViewportGeometry.clampPanIfBounded(
    raw: raw,
    isWhiteboard: _isWhiteboard,
    stripSize: layout.stripSize,
    viewport: _viewportSize,
    scale: _scale,
  );

  Offset _centeredPanOffsetForPage(int pageIndex) {
    final idx = pageIndex.clamp(0, layout.slots.length - 1);
    return ViewportGeometry.computeCenteredPanOffsetForSlot(
      slotRect: layout.slots[idx].rect,
      viewportSize: _viewportSize,
      scale: _scale,
    );
  }

  void _applyPanOffset(Offset rawNext) {
    if (!rawNext.isFinite) return;
    final clamped = clampIfBounded(rawNext);
    if (!clamped.isFinite || (clamped - _panOffset).distanceSquared < 1e-6) {
      return;
    }
    _panOffset = clamped;
    _commitCameraUpdate(syncActivePage: true);
  }

  void _applyFlingFrame(Offset clamped) {
    _panOffset = clamped;
    _commitCameraUpdate(syncActivePage: true);
  }

  void _applyRecenterFrame(
    Offset nextOffset,
    double nextScale, {
    required bool scaleChanged,
  }) {
    _panOffset = nextOffset;
    _scale = nextScale;
    _commitCameraUpdate(syncZoom: scaleChanged);
  }

  void _finishRecenterFrame() {
    _status.updateCullingBucketIfCrossed(
      panOffset: _panOffset,
      scale: _scale,
      force: true,
    );
    _syncOffscreenDirection();
  }

  void _commitCameraUpdate({
    bool syncZoom = false,
    bool forceCulling = false,
    bool syncActivePage = false,
  }) {
    if (syncZoom) _status.syncZoom(_scale);
    _onTransformChanged();
    _status.updateCullingBucketIfCrossed(
      panOffset: _panOffset,
      scale: _scale,
      force: forceCulling,
    );
    if (syncActivePage) {
      _status.syncActivePage(
        layout: layout,
        viewportSize: _viewportSize,
        panOffset: _panOffset,
        scale: _scale,
      );
    }
    _syncOffscreenDirection();
  }

  void _syncOffscreenDirection() => _status.syncOffscreenDirection(
    layout: layout,
    viewportSize: _viewportSize,
    panOffset: _panOffset,
    scale: _scale,
    isWhiteboard: _isWhiteboard,
  );
  void _syncInteractingState() =>
      _status.syncInteracting(isMotionActive: isFlinging || isAnimatingToPage);

  void dispose() {
    _status.markDisposing();
    _motion.dispose();
    _status.disposeNotifiers();
  }
}
