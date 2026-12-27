// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_model.dart';
import 'viewport/viewport_camera_engine.dart';
import 'viewport/viewport_geometry.dart';
import 'viewport/viewport_motion_driver.dart';
import 'viewport/viewport_strip_layout.dart';
import 'viewport/viewport_visibility.dart';

export 'viewport/cardinal_scroll_axis_locker.dart';
export 'viewport/viewport_strip_layout.dart' show PageSlot, StripLayout;
export 'viewport/viewport_visibility.dart' show OffscreenDirection;

/// High-frequency viewport camera controller (pan, zoom, layout caching,
/// bucketed viewport culling, coordinate mapping, and interruptible
/// [FrictionSimulation] fling inertia).
///
/// Notifies listeners ONLY when the transform matrix changes so `PageCanvasView`
/// repaints its single [Transform] at 60/120Hz with zero widget `setState()`.
final class ViewportController extends ChangeNotifier {
  ViewportController({
    ValueNotifier<double>? zoomNotifier,
    TickerProvider? vsync,
    this.onActivePageChanged,
    this.currentPageIndexProvider,
    this.pageGap = defaultPageGap,
    bool isWhiteboard = false,
  }) {
    _engine = ViewportCameraEngine(
      onTransformChanged: notifyListeners,
      zoomNotifier: zoomNotifier,
      vsync: vsync,
      onActivePageChanged: onActivePageChanged,
      currentPageIndexProvider: currentPageIndexProvider,
      pageGap: pageGap,
      isWhiteboard: isWhiteboard,
    );
  }

  static const double minScale = ViewportGeometry.minScale;
  static const double whiteboardMinScale = ViewportGeometry.whiteboardMinScale;
  static const double maxScale = ViewportGeometry.maxScale;
  static const double defaultPageGap = StripLayout.defaultPageGap;
  static const double cullingMarginPt = ViewportVisibility.cullingMarginPt;
  static const double cullingBucketPt = ViewportVisibility.cullingBucketPt;
  static const double backToPageThresholdPx =
      ViewportVisibility.backToPageThresholdPx;
  static const Duration backToPageAnimationDuration =
      ViewportMotionDriver.backToPageAnimationDuration;

  /// Touch fling tuning constants.
  static const double minFlingVelocity = ViewportMotionDriver.minFlingVelocity;
  static const double maxFlingVelocity = ViewportMotionDriver.maxFlingVelocity;
  static const double flingDrag = ViewportMotionDriver.flingDrag;
  static const Tolerance flingTolerance = ViewportMotionDriver.flingTolerance;

  final ValueChanged<int>? onActivePageChanged;
  final int Function()? currentPageIndexProvider;
  final double pageGap;

  late final ViewportCameraEngine _engine;

  /// Increments only when layout changes or pan/zoom crosses a culling bucket,
  /// avoiding unnecessary rebuilds of the visible page [Stack] on every frame.
  ValueNotifier<int> get cullingRevision => _engine.cullingRevision;

  /// Fires ONLY when the active page crosses the [backToPageThresholdPx] edge
  /// threshold (e.g. `null -> OffscreenDirection.left`), so the directional
  /// "Back to page" pill incurs zero rebuilds during normal 60/120Hz panning.
  ValueNotifier<OffscreenDirection?> get offscreenDirection =>
      _engine.offscreenDirection;

  /// Fires ONLY on `false <-> true` interaction state transitions (never per
  /// 60/120Hz pan/zoom frame) so downstream raster caches can defer sharpening
  /// until active pan, pinch-zoom, or fling motion settles.
  ValueNotifier<bool> get interactingListenable =>
      _engine.interactingListenable;

  double get scale => _engine.scale;
  Offset get panOffset => _engine.panOffset;
  Size get viewportSize => _engine.viewportSize;
  StripLayout get layout => _engine.layout;
  PageScrollDirection get scrollDirection => _engine.scrollDirection;
  bool get isZoomLocked => _engine.isZoomLocked;
  bool get isWhiteboard => _engine.isWhiteboard;
  double get effectiveMinScale => _engine.effectiveMinScale;
  bool get isFlinging => _engine.isFlinging;
  bool get isAnimatingToPage => _engine.isAnimatingToPage;
  bool get isInteracting => _engine.isInteracting;
  int get layoutComputationCount => _engine.layoutComputationCount;

  /// Marks the start of an active user viewport gesture (pan or pinch-zoom).
  /// Pair every call with [endInteraction].
  void beginInteraction() => _engine.beginInteraction();

  /// Marks the end of an active user viewport gesture started by
  /// [beginInteraction].
  void endInteraction() => _engine.endInteraction();

  /// Enables or disables unbounded infinite-whiteboard camera behavior
  /// (`15%–500%` zoom range, unbounded pan/fling, no off-screen page pill).
  void setWhiteboardMode(bool enabled) => _engine.setWhiteboardMode(enabled);

  /// Locks or unlocks viewport zoom scaling (when locked, 2-finger drags and
  /// Ctrl+wheel behave as pure pan/scroll without altering [scale]).
  void setZoomLocked(bool locked) => _engine.setZoomLocked(locked);

  /// Current 2D camera transform matrix (translate then scale around topLeft).
  Matrix4 get transformMatrix =>
      ViewportGeometry.buildTransformMatrix(panOffset: panOffset, scale: scale);

  /// Updates the cached [StripLayout] ONLY when page list, dimensions,
  /// rotations, or [direction] actually change. Returns true if recomputed.
  bool updateLayout(
    List<EditorPageSession> pages,
    PageScrollDirection direction, {
    bool notify = true,
  }) => _engine.updateLayout(pages, direction, notify: notify);

  /// Updates the viewport logical size without triggering an unnecessary rebuild.
  void updateViewportSize(Size size, {bool notify = true}) =>
      _engine.updateViewportSize(size, notify: notify);

  /// Maps a viewport local coordinate into continuous strip logical space.
  Offset viewportToStrip(Offset viewportPos) =>
      ViewportGeometry.viewportToStrip(
        viewportPos,
        panOffset: panOffset,
        scale: scale,
      );

  /// Maps a continuous strip logical coordinate into viewport local space.
  Offset stripToViewport(Offset stripPos) => ViewportGeometry.stripToViewport(
    stripPos,
    panOffset: panOffset,
    scale: scale,
  );

  /// Maps a strip logical coordinate into [slot.page]'s unrotated logical space
  /// (`0..page.width x 0..page.height`), honoring clockwise `rotationQuarterTurns`.
  static Vec2 stripToPage(Offset stripPos, PageSlot slot) =>
      ViewportGeometry.stripToPage(stripPos, slot);

  /// Inverse of [stripToPage]: maps a point in [slot.page]'s unrotated logical
  /// space into continuous strip coordinates.
  static Offset pageToStrip(Vec2 pagePos, PageSlot slot) =>
      ViewportGeometry.pageToStrip(pagePos, slot);

  /// Projects a page-space [Rect2D] onto screen/viewport coordinates.
  Rect pageRectToViewport(Rect2D pageRect, PageSlot slot) =>
      ViewportGeometry.pageRectToViewport(
        pageRect,
        slot,
        panOffset: panOffset,
        scale: scale,
      );

  /// Finds the [PageSlot] containing [stripPos], falling back to a slight
  /// [edgeSlop] margin so handles and border strokes near page edges still hit.
  PageSlot? findSlotForStripPos(Offset stripPos, {double edgeSlop = 14.0}) =>
      layout.findSlotForStripPos(
        stripPos,
        isWhiteboard: isWhiteboard,
        edgeSlop: edgeSlop,
      );

  /// Currently visible rectangle in infinite-world (strip) coordinates.
  Rect get visibleWorldRect => visibleStripRect();

  /// Currently visible rectangle in infinite-world (strip) coordinates,
  /// expanded by [margin] points on all sides.
  Rect visibleWorldRectWithMargin(double margin) =>
      visibleStripRect(margin: margin);

  /// Returns the currently visible rectangle in strip logical coordinates,
  /// expanded by [margin] points on all sides.
  Rect visibleStripRect({double margin = 0.0}) =>
      ViewportVisibility.visibleStripRect(
        viewportSize: viewportSize,
        panOffset: panOffset,
        scale: scale,
        margin: margin,
      );

  /// Returns the culled subset of [PageSlot]s intersecting the viewport
  /// (+[cullingMarginPt] margin) plus [activeIndex] and [activeGesturePageId].
  List<PageSlot> visibleSlots({
    required int activeIndex,
    String? activeGesturePageId,
  }) => ViewportVisibility.visibleSlots(
    layout: layout,
    viewportSize: viewportSize,
    panOffset: panOffset,
    scale: scale,
    activeIndex: activeIndex,
    activeGesturePageId: activeGesturePageId,
  );

  /// Clamps a raw pan offset so the strip stays comfortably reachable inside
  /// the viewport while allowing generous overscroll padding past all 4 edges.
  static Offset clampPanOffset({
    required Offset raw,
    required Size stripSize,
    required Size viewport,
    required double scale,
  }) => ViewportGeometry.clampPanOffset(
    raw: raw,
    stripSize: stripSize,
    viewport: viewport,
    scale: scale,
  );

  /// Returns the dominant direction pointing back toward [pageIndex] when that
  /// page lies more than [thresholdPx] (`40px`) outside the viewport on any of
  /// the 4 edges (`up`, `down`, `left`, `right`), or `null` otherwise.
  OffscreenDirection? computeOffscreenDirection(
    int pageIndex, {
    double thresholdPx = backToPageThresholdPx,
  }) => _engine.computeOffscreenDirection(pageIndex, thresholdPx: thresholdPx);

  /// Computes the fit-to-viewport scale for [pageIndex] using the exact same
  /// safe-margin formula as [fitPageToViewport].
  double computeFitScaleForPage(int pageIndex) =>
      _engine.computeFitScaleForPage(pageIndex);

  /// Fit-to-viewport scale for the currently active page.
  double get currentFitScale => _engine.currentFitScale;

  /// Fits [pageIndex] cleanly inside the current viewport.
  void fitPageToViewport(int pageIndex, {bool ignoreLock = false}) =>
      _engine.fitPageToViewport(pageIndex, ignoreLock: ignoreLock);

  /// Centers [pageIndex] in the viewport while preserving current zoom [scale].
  void scrollToPageIndex(int pageIndex) => _engine.scrollToPageIndex(pageIndex);

  /// Smoothly animates the camera back to center [pageIndex] over [duration]
  /// (`280ms` default) with [curve] (`Curves.easeOutCubic` default), preserving
  /// the current zoom [scale].
  bool animateToPageIndex(
    int pageIndex, {
    Duration duration = backToPageAnimationDuration,
    Curve curve = Curves.easeOutCubic,
  }) => _engine.animateToPageIndex(pageIndex, duration: duration, curve: curve);

  /// Smoothly frames [contentBounds] inside the viewport (or centers world
  /// `(0, 0)` at `100%` zoom when [contentBounds] is `null`).
  void fitToContent(
    Rect? contentBounds, {
    double paddingPt = 48.0,
    bool animate = true,
    Duration duration = backToPageAnimationDuration,
    Curve curve = Curves.easeOutCubic,
  }) => _engine.fitToContent(
    contentBounds,
    paddingPt: paddingPt,
    animate: animate,
    duration: duration,
    curve: curve,
  );

  /// Centers [worldPoint] at the middle of the viewport while preserving
  /// current zoom [scale] (used by `WhiteboardMinimap` tap/drag).
  void centerWorldPoint(Offset worldPoint) =>
      _engine.centerWorldPoint(worldPoint);

  /// Advances an active [animateToPageIndex] or [fitToContent] animation to
  /// [elapsed]. Returns true while still animating, false once finished.
  bool stepRecenterAt(Duration elapsed) => _engine.stepRecenterAt(elapsed);

  /// Immediately halts any active "Back to page" camera animation.
  void stopRecenterAnimation() => _engine.stopRecenterAnimation();

  /// Translates the viewport by [delta] viewport pixels, clamped to strip bounds.
  void panBy(Offset delta) => _engine.panBy(delta);

  /// Applies a mouse wheel scroll delta respecting [scrollDirection] and Shift.
  void scrollByWheel({
    required Offset scrollDelta,
    required bool isShiftPressed,
  }) => _engine.scrollByWheel(
    scrollDelta: scrollDelta,
    isShiftPressed: isShiftPressed,
  );

  /// Zooms around the center of the viewport by [factor].
  void zoomBy(double factor) => _engine.zoomBy(factor);

  /// Resets zoom to 100% (`scale = 1.0`) anchored at the current viewport
  /// center without jumping pages or losing the current reading position.
  void resetZoomInPlace() => _engine.resetZoomInPlace();

  /// Zooms by [factor] keeping [focalViewportPos] anchored under the cursor.
  void zoomAround(Offset focalViewportPos, double factor) =>
      _engine.zoomAround(focalViewportPos, factor);

  /// Simultaneously pans and zooms during a 2-finger pinch gesture.
  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) => _engine.pinchZoom(
    prevCenter: prevCenter,
    nextCenter: nextCenter,
    scaleDelta: scaleDelta,
  );

  /// Starts a smooth natural-inertia fling using [FrictionSimulation].
  bool startFling(Offset pixelsPerSecond) =>
      _engine.startFling(pixelsPerSecond);

  /// Advances an active fling simulation to [elapsedSeconds].
  bool stepFlingAt(double elapsedSeconds) =>
      _engine.stepFlingAt(elapsedSeconds);

  /// Immediately halts any active fling or "Back to page" camera animation.
  void stopFling() => _engine.stopFling();

  /// Halts any active fling/animation and instantaneously restores the camera
  /// transform from [matrix] without triggering widget `setState()`.
  void restoreTransformMatrix(Matrix4 matrix) =>
      _engine.restoreTransformMatrix(matrix);

  /// Computes the page index with the largest visible intersection area
  /// (breaking ties by closest center distance).
  int computeActivePageIndex({int fallbackIndex = 0}) =>
      _engine.computeActivePageIndex(fallbackIndex: fallbackIndex);

  @override
  void dispose() {
    _engine.dispose();
    super.dispose();
  }
}
