import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_model.dart';

/// Direction pointing back toward the active page when it has moved off-screen
/// beyond [ViewportController.backToPageThresholdPx].
enum OffscreenDirection { up, down, left, right }

/// Dominant cardinal axis locked during a single pan gesture when
/// "Cardinal scroll lock at fit zoom" is active.
enum LockedScrollAxis { horizontal, vertical }

/// Pure-Dart per-gesture cardinal 4-direction scroll axis locker.
///
/// When [enabled] is `true`, [isWhiteboard] is `false`, and
/// `currentScale <= fitScale + fitScaleEpsilon`, accumulates initial pointer
/// movement up to [deadzonePx] (`5.0` logical px) and then locks panning to
/// either [LockedScrollAxis.horizontal] (`dy == 0`) or
/// [LockedScrollAxis.vertical] (`dx == 0`) for the remainder of the gesture,
/// flushing the dominant component of the buffered displacement so zero
/// distance is lost.
///
/// Whenever zoomed in past `fitScale + fitScaleEpsilon`, disabled, or on an
/// infinite whiteboard, releases any active lock and passes deltas through
/// unchanged (free 360° panning).
final class CardinalScrollAxisLocker {
  static const double fitScaleEpsilon = 0.02;
  static const double deadzonePx = 5.0;

  LockedScrollAxis? _lockedAxis;
  Offset _accumulated = Offset.zero;

  /// Currently locked cardinal axis for the active gesture, or `null` if
  /// unlocked / still within the initial deadzone.
  LockedScrollAxis? get lockedAxis => _lockedAxis;

  /// Whether cardinal locking applies under the given camera state.
  static bool isEligible({
    required bool enabled,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    if (!enabled || isWhiteboard) return false;
    if (!currentScale.isFinite || !fitScale.isFinite || fitScale <= 0) {
      return false;
    }
    return currentScale <= fitScale + fitScaleEpsilon;
  }

  /// Resets locked axis and accumulated deadzone displacement between gestures.
  void reset() {
    _lockedAxis = null;
    _accumulated = Offset.zero;
  }

  /// Filters an incremental viewport pan [delta] according to the cardinal
  /// lock state.
  Offset filterDelta(
    Offset delta, {
    required bool enabled,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    if (!isEligible(
      enabled: enabled,
      isWhiteboard: isWhiteboard,
      currentScale: currentScale,
      fitScale: fitScale,
    )) {
      if (_lockedAxis != null || _accumulated != Offset.zero) {
        reset();
      }
      return delta;
    }

    if (delta == Offset.zero) return Offset.zero;

    final existing = _lockedAxis;
    if (existing != null) {
      return _project(delta, existing);
    }

    _accumulated += delta;
    if (_accumulated.distance < deadzonePx) {
      return Offset.zero;
    }

    final axis = _accumulated.dx.abs() >= _accumulated.dy.abs()
        ? LockedScrollAxis.horizontal
        : LockedScrollAxis.vertical;
    _lockedAxis = axis;
    final flushed = _project(_accumulated, axis);
    _accumulated = Offset.zero;
    return flushed;
  }

  /// Constrains a fling [velocity] (in pixels/second) to the locked cardinal
  /// axis when eligible, preventing diagonal momentum drift after lift-off.
  Offset constrainVelocity(
    Offset velocity, {
    required bool enabled,
    required bool isWhiteboard,
    required double currentScale,
    required double fitScale,
  }) {
    if (!isEligible(
      enabled: enabled,
      isWhiteboard: isWhiteboard,
      currentScale: currentScale,
      fitScale: fitScale,
    )) {
      return velocity;
    }
    final axis =
        _lockedAxis ??
        (velocity.dx.abs() >= velocity.dy.abs()
            ? LockedScrollAxis.horizontal
            : LockedScrollAxis.vertical);
    return _project(velocity, axis);
  }

  static Offset _project(Offset v, LockedScrollAxis axis) => switch (axis) {
    LockedScrollAxis.horizontal => Offset(v.dx, 0.0),
    LockedScrollAxis.vertical => Offset(0.0, v.dy),
  };
}

/// Positioned page slot inside the continuous multi-page strip.
final class PageSlot {
  const PageSlot({required this.index, required this.page, required this.rect});

  final int index;
  final EditorPageSession page;
  final Rect rect;
}

/// Precomputed layout of all pages arranged vertically or horizontally.
final class StripLayout {
  const StripLayout({required this.slots, required this.stripSize});

  static const StripLayout empty = StripLayout(
    slots: <PageSlot>[],
    stripSize: Size.zero,
  );

  final List<PageSlot> slots;
  final Size stripSize;

  /// Computes a continuous strip layout for [pages] along [direction].
  static StripLayout compute(
    List<EditorPageSession> pages,
    PageScrollDirection direction, {
    double pageGap = ViewportController.defaultPageGap,
  }) {
    if (pages.isEmpty) return StripLayout.empty;

    final slots = <PageSlot>[];
    if (direction == PageScrollDirection.vertical) {
      var maxW = 0.0;
      for (final p in pages) {
        if (p.visualWidth > maxW) maxW = p.visualWidth;
      }
      var y = 0.0;
      for (var i = 0; i < pages.length; i++) {
        final p = pages[i];
        final x = (maxW - p.visualWidth) * 0.5;
        slots.add(
          PageSlot(
            index: i,
            page: p,
            rect: Rect.fromLTWH(x, y, p.visualWidth, p.visualHeight),
          ),
        );
        y += p.visualHeight + pageGap;
      }
      final totalH = math.max(1.0, y - pageGap);
      return StripLayout(slots: slots, stripSize: Size(maxW, totalH));
    } else {
      var maxH = 0.0;
      for (final p in pages) {
        if (p.visualHeight > maxH) maxH = p.visualHeight;
      }
      var x = 0.0;
      for (var i = 0; i < pages.length; i++) {
        final p = pages[i];
        final y = (maxH - p.visualHeight) * 0.5;
        slots.add(
          PageSlot(
            index: i,
            page: p,
            rect: Rect.fromLTWH(x, y, p.visualWidth, p.visualHeight),
          ),
        );
        x += p.visualWidth + pageGap;
      }
      final totalW = math.max(1.0, x - pageGap);
      return StripLayout(slots: slots, stripSize: Size(totalW, maxH));
    }
  }
}

/// High-frequency viewport camera controller (pan, zoom, layout caching,
/// bucketed viewport culling, coordinate mapping, and interruptible
/// [FrictionSimulation] fling inertia).
///
/// Notifies listeners ONLY when the transform matrix changes so `PageCanvasView`
/// repaints its single [Transform] at 60/120Hz with zero widget `setState()`.
final class ViewportController extends ChangeNotifier {
  ViewportController({
    this._zoomNotifier,
    this._vsync,
    this.onActivePageChanged,
    this.currentPageIndexProvider,
    this.pageGap = defaultPageGap,
    this._isWhiteboard = false,
  });

  static const double minScale = 0.4;
  static const double whiteboardMinScale = 0.15;
  static const double maxScale = 5.0;
  static const double defaultPageGap = 28.0;
  static const double cullingMarginPt = 400.0;
  static const double cullingBucketPt = 160.0;
  static const double backToPageThresholdPx = 40.0;
  static const Duration backToPageAnimationDuration = Duration(
    milliseconds: 280,
  );

  /// Touch fling tuning constants.
  static const double minFlingVelocity = 120.0;
  static const double maxFlingVelocity = 4500.0;
  static const double flingDrag = 0.038;
  static const Tolerance flingTolerance = Tolerance(
    distance: 0.5,
    velocity: 18.0,
  );

  final ValueNotifier<double>? _zoomNotifier;
  final TickerProvider? _vsync;
  final ValueChanged<int>? onActivePageChanged;
  final int Function()? currentPageIndexProvider;
  final double pageGap;

  /// Increments only when layout changes or pan/zoom crosses a culling bucket,
  /// avoiding unnecessary rebuilds of the visible page [Stack] on every frame.
  final ValueNotifier<int> cullingRevision = ValueNotifier<int>(0);

  /// Fires ONLY when the active page crosses the [backToPageThresholdPx] edge
  /// threshold (e.g. `null -> OffscreenDirection.left`), so the directional
  /// "Back to page" pill incurs zero rebuilds during normal 60/120Hz panning.
  final ValueNotifier<OffscreenDirection?> offscreenDirection =
      ValueNotifier<OffscreenDirection?>(null);

  /// Fires ONLY on `false <-> true` interaction state transitions (never per
  /// 60/120Hz pan/zoom frame) so downstream raster caches can defer sharpening
  /// until active pan, pinch-zoom, or fling motion settles.
  final ValueNotifier<bool> interactingListenable = ValueNotifier<bool>(false);

  int _activeInteractionCount = 0;

  StripLayout _layout = StripLayout.empty;
  PageScrollDirection _scrollDirection = PageScrollDirection.vertical;
  Size _viewportSize = Size.zero;
  double _scale = 1.0;
  Offset _panOffset = Offset.zero;
  bool _isZoomLocked = false;
  bool _isWhiteboard;
  int _layoutComputationCount = 0;

  // Lightweight layout cache key so StripLayout is never recomputed on pointer events.
  int _cachedLayoutHash = 0;
  int _cachedPageCount = -1;
  PageScrollDirection? _cachedDirection;

  // Bucketed culling tracker.
  int _lastBucketX = 0;
  int _lastBucketY = 0;
  int _lastBucketScale = 10;

  // Active fling inertia state.
  Ticker? _flingTicker;
  FrictionSimulation? _flingSim;
  Offset _flingStartOffset = Offset.zero;
  Offset _flingDirection = Offset.zero;

  // Active "Back to page" / "Fit to content" smooth camera animation state.
  Ticker? _recenterTicker;
  bool _isAnimatingToPage = false;
  Offset _recenterStartOffset = Offset.zero;
  Offset _recenterTargetOffset = Offset.zero;
  double _recenterStartScale = 1.0;
  double _recenterTargetScale = 1.0;
  Duration _recenterDuration = backToPageAnimationDuration;
  Curve _recenterCurve = Curves.easeOutCubic;

  bool _isDisposed = false;

  double get scale => _scale;
  Offset get panOffset => _panOffset;
  Size get viewportSize => _viewportSize;
  StripLayout get layout => _layout;
  PageScrollDirection get scrollDirection => _scrollDirection;
  bool get isZoomLocked => _isZoomLocked;
  bool get isWhiteboard => _isWhiteboard;
  double get effectiveMinScale => _isWhiteboard ? whiteboardMinScale : minScale;
  bool get isFlinging => _flingSim != null;
  bool get isAnimatingToPage => _isAnimatingToPage;
  bool get isInteracting =>
      _activeInteractionCount > 0 || isFlinging || _isAnimatingToPage;
  int get layoutComputationCount => _layoutComputationCount;

  /// Marks the start of an active user viewport gesture (pan or pinch-zoom).
  /// Pair every call with [endInteraction].
  void beginInteraction() {
    _activeInteractionCount++;
    _syncInteractingState();
  }

  /// Marks the end of an active user viewport gesture started by
  /// [beginInteraction].
  void endInteraction() {
    if (_activeInteractionCount > 0) {
      _activeInteractionCount--;
      _syncInteractingState();
    }
  }

  /// Enables or disables unbounded infinite-whiteboard camera behavior
  /// (`15%–500%` zoom range, unbounded pan/fling, no off-screen page pill).
  void setWhiteboardMode(bool enabled) {
    _isWhiteboard = enabled;
    if (enabled && !_isDisposed) {
      offscreenDirection.value = null;
    }
  }

  /// Locks or unlocks viewport zoom scaling (when locked, 2-finger drags and
  /// Ctrl+wheel behave as pure pan/scroll without altering [scale]).
  void setZoomLocked(bool locked) {
    _isZoomLocked = locked;
  }

  /// Current 2D camera transform matrix (translate then scale around topLeft).
  Matrix4 get transformMatrix => Matrix4.identity()
    ..translateByDouble(_panOffset.dx, _panOffset.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1);

  /// Updates the cached [StripLayout] ONLY when page list, dimensions,
  /// rotations, or [direction] actually change. Returns true if recomputed.
  bool updateLayout(
    List<EditorPageSession> pages,
    PageScrollDirection direction, {
    bool notify = true,
  }) {
    final hash = _computePagesHash(pages, direction);
    if (_cachedPageCount == pages.length &&
        _cachedDirection == direction &&
        _cachedLayoutHash == hash) {
      return false;
    }

    _scrollDirection = direction;
    _layout = StripLayout.compute(pages, direction, pageGap: pageGap);
    _cachedPageCount = pages.length;
    _cachedDirection = direction;
    _cachedLayoutHash = hash;
    _layoutComputationCount++;
    if (notify) {
      _bumpCullingRevision();
    }
    return true;
  }

  /// Updates the viewport logical size without triggering an unnecessary rebuild.
  void updateViewportSize(Size size, {bool notify = true}) {
    if (_viewportSize == size) return;
    _viewportSize = size;
    if (notify) {
      _updateCullingBucketIfCrossed(force: true);
    }
  }

  /// Maps a viewport local coordinate into continuous strip logical space.
  Offset viewportToStrip(Offset viewportPos) =>
      (viewportPos - _panOffset) / _scale;

  /// Maps a continuous strip logical coordinate into viewport local space.
  Offset stripToViewport(Offset stripPos) => stripPos * _scale + _panOffset;

  /// Maps a strip logical coordinate into [slot.page]'s unrotated logical space
  /// (`0..page.width x 0..page.height`), honoring clockwise `rotationQuarterTurns`.
  static Vec2 stripToPage(Offset stripPos, PageSlot slot) {
    final vx = stripPos.dx - slot.rect.left;
    final vy = stripPos.dy - slot.rect.top;
    final w = slot.page.width;
    final h = slot.page.height;
    return switch (((slot.page.rotationQuarterTurns % 4) + 4) % 4) {
      1 => Vec2(vy, h - vx),
      2 => Vec2(w - vx, h - vy),
      3 => Vec2(w - vy, vx),
      _ => Vec2(vx, vy),
    };
  }

  /// Inverse of [stripToPage]: maps a point in [slot.page]'s unrotated logical
  /// space into continuous strip coordinates.
  static Offset pageToStrip(Vec2 pagePos, PageSlot slot) {
    final w = slot.page.width;
    final h = slot.page.height;
    final (vx, vy) = switch (((slot.page.rotationQuarterTurns % 4) + 4) % 4) {
      1 => (h - pagePos.y, pagePos.x),
      2 => (w - pagePos.x, h - pagePos.y),
      3 => (pagePos.y, w - pagePos.x),
      _ => (pagePos.x, pagePos.y),
    };
    return Offset(slot.rect.left + vx, slot.rect.top + vy);
  }

  /// Projects a page-space [Rect2D] onto screen/viewport coordinates.
  Rect pageRectToViewport(Rect2D pageRect, PageSlot slot) {
    final corners = <Offset>[
      stripToViewport(pageToStrip(Vec2(pageRect.left, pageRect.top), slot)),
      stripToViewport(pageToStrip(Vec2(pageRect.right, pageRect.top), slot)),
      stripToViewport(pageToStrip(Vec2(pageRect.right, pageRect.bottom), slot)),
      stripToViewport(pageToStrip(Vec2(pageRect.left, pageRect.bottom), slot)),
    ];
    var minX = corners.first.dx;
    var maxX = corners.first.dx;
    var minY = corners.first.dy;
    var maxY = corners.first.dy;
    for (var i = 1; i < corners.length; i++) {
      final c = corners[i];
      if (c.dx < minX) minX = c.dx;
      if (c.dx > maxX) maxX = c.dx;
      if (c.dy < minY) minY = c.dy;
      if (c.dy > maxY) maxY = c.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Finds the [PageSlot] containing [stripPos], falling back to a slight
  /// [edgeSlop] margin so handles and border strokes near page edges still hit.
  PageSlot? findSlotForStripPos(Offset stripPos, {double edgeSlop = 14.0}) {
    if (_isWhiteboard && _layout.slots.isNotEmpty) {
      return _layout.slots.first;
    }
    for (final slot in _layout.slots) {
      if (slot.rect.contains(stripPos)) return slot;
    }
    if (edgeSlop > 0) {
      for (final slot in _layout.slots) {
        if (slot.rect.inflate(edgeSlop).contains(stripPos)) return slot;
      }
    }
    return null;
  }

  /// Currently visible rectangle in infinite-world (strip) coordinates.
  Rect get visibleWorldRect => visibleStripRect();

  /// Currently visible rectangle in infinite-world (strip) coordinates,
  /// expanded by [margin] points on all sides.
  Rect visibleWorldRectWithMargin(double margin) =>
      visibleStripRect(margin: margin);

  /// Returns the currently visible rectangle in strip logical coordinates,
  /// expanded by [margin] points on all sides.
  Rect visibleStripRect({double margin = 0.0}) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) {
      return const Rect.fromLTWH(-1000, -1000, 3000, 3000);
    }
    return Rect.fromLTRB(
      -_panOffset.dx / _scale - margin,
      -_panOffset.dy / _scale - margin,
      (_viewportSize.width - _panOffset.dx) / _scale + margin,
      (_viewportSize.height - _panOffset.dy) / _scale + margin,
    );
  }

  /// Returns the culled subset of [PageSlot]s intersecting the viewport
  /// (+[cullingMarginPt] margin) plus [activeIndex] and [activeGesturePageId].
  List<PageSlot> visibleSlots({
    required int activeIndex,
    String? activeGesturePageId,
  }) {
    if (_layout.slots.isEmpty) return const <PageSlot>[];
    final visRect = visibleStripRect(margin: cullingMarginPt);
    return <PageSlot>[
      for (final slot in _layout.slots)
        if (slot.rect.overlaps(visRect) ||
            slot.index == activeIndex ||
            (activeGesturePageId != null &&
                slot.page.id == activeGesturePageId))
          slot,
    ];
  }

  /// Clamps a raw pan offset so the strip stays comfortably reachable inside
  /// the viewport while allowing generous overscroll padding past all 4 edges.
  static Offset clampPanOffset({
    required Offset raw,
    required Size stripSize,
    required Size viewport,
    required double scale,
  }) {
    if (viewport == Size.zero || stripSize == Size.zero) return raw;
    final scaledW = stripSize.width * scale;
    final scaledH = stripSize.height * scale;
    final padX = math.max(120.0, viewport.width + 64.0);
    final padY = math.max(120.0, viewport.height + 64.0);

    final minX = viewport.width - scaledW - padX;
    final maxX = padX;
    final minY = viewport.height - scaledH - padY;
    final maxY = padY;

    return Offset(
      minX <= maxX ? raw.dx.clamp(minX, maxX).toDouble() : raw.dx,
      minY <= maxY ? raw.dy.clamp(minY, maxY).toDouble() : raw.dy,
    );
  }

  /// Returns the dominant direction pointing back toward [pageIndex] when that
  /// page lies more than [thresholdPx] (`40px`) outside the viewport on any of
  /// the 4 edges (`up`, `down`, `left`, `right`), or `null` otherwise.
  OffscreenDirection? computeOffscreenDirection(
    int pageIndex, {
    double thresholdPx = backToPageThresholdPx,
  }) {
    if (_isWhiteboard ||
        _viewportSize.width <= 0 ||
        _viewportSize.height <= 0 ||
        _layout.slots.isEmpty) {
      return null;
    }

    final idx = pageIndex.clamp(0, _layout.slots.length - 1);
    final rect = _layout.slots[idx].rect;
    final pageLeft = rect.left * _scale + _panOffset.dx;
    final pageRight = rect.right * _scale + _panOffset.dx;
    final pageTop = rect.top * _scale + _panOffset.dy;
    final pageBottom = rect.bottom * _scale + _panOffset.dy;

    final aboveDist = -pageBottom;
    final belowDist = pageTop - _viewportSize.height;
    final leftDist = -pageRight;
    final rightDist = pageLeft - _viewportSize.width;

    OffscreenDirection? best;
    var bestExcess = thresholdPx;

    if (aboveDist > bestExcess) {
      bestExcess = aboveDist;
      best = OffscreenDirection.up;
    }
    if (belowDist > bestExcess) {
      bestExcess = belowDist;
      best = OffscreenDirection.down;
    }
    if (leftDist > bestExcess) {
      bestExcess = leftDist;
      best = OffscreenDirection.left;
    }
    if (rightDist > bestExcess) {
      best = OffscreenDirection.right;
    }
    return best;
  }

  /// Computes the centered pan offset for [pageIndex] at the current [_scale].
  Offset _centeredPanOffsetForPage(int pageIndex) {
    final idx = pageIndex.clamp(0, _layout.slots.length - 1);
    final slot = _layout.slots[idx];

    const topSafeMargin = 82.0;
    const bottomSafeMargin = 62.0;
    final availH = math.max(
      120.0,
      _viewportSize.height - topSafeMargin - bottomSafeMargin,
    );

    final targetX =
        (_viewportSize.width - slot.rect.width * _scale) * 0.5 -
        slot.rect.left * _scale;
    final targetY =
        topSafeMargin +
        math.max(0.0, (availH - slot.rect.height * _scale) * 0.5) -
        slot.rect.top * _scale;
    return Offset(targetX, targetY);
  }

  /// Computes the fit-to-viewport scale for [pageIndex] using the exact same
  /// safe-margin formula as [fitPageToViewport].
  ///
  /// Returns `1.0` if the viewport size or page layout is not yet initialized.
  double computeFitScaleForPage(int pageIndex) {
    if (_viewportSize == Size.zero || _layout.slots.isEmpty) return 1.0;
    final idx = pageIndex.clamp(0, _layout.slots.length - 1);
    final slot = _layout.slots[idx];
    if (slot.rect.width <= 0 || slot.rect.height <= 0) return 1.0;

    const topSafeMargin = 82.0;
    const bottomSafeMargin = 62.0;
    const sideMargin = 40.0;

    final availW = math.max(120.0, _viewportSize.width - sideMargin * 2);
    final availH = math.max(
      120.0,
      _viewportSize.height - topSafeMargin - bottomSafeMargin,
    );
    return math
        .min(availW / slot.rect.width, availH / slot.rect.height)
        .clamp(0.45, 1.45)
        .toDouble();
  }

  /// Fit-to-viewport scale for the currently active page.
  double get currentFitScale {
    final activeIdx =
        currentPageIndexProvider?.call() ??
        computeActivePageIndex(fallbackIndex: 0);
    return computeFitScaleForPage(activeIdx);
  }

  /// Fits [pageIndex] cleanly inside the current viewport.
  ///
  /// When [isZoomLocked] is true and [ignoreLock] is false, preserves the
  /// locked zoom scale and centers the page instead.
  void fitPageToViewport(int pageIndex, {bool ignoreLock = false}) {
    stopFling();
    if (_viewportSize == Size.zero || _layout.slots.isEmpty) return;

    if (_isZoomLocked && !ignoreLock) {
      scrollToPageIndex(pageIndex);
      return;
    }

    final idx = pageIndex.clamp(0, _layout.slots.length - 1);
    final slot = _layout.slots[idx];

    const topSafeMargin = 82.0;
    const bottomSafeMargin = 62.0;

    final availH = math.max(
      120.0,
      _viewportSize.height - topSafeMargin - bottomSafeMargin,
    );
    final fitScale = computeFitScaleForPage(idx);

    final targetX =
        (_viewportSize.width - slot.rect.width * fitScale) * 0.5 -
        slot.rect.left * fitScale;
    final targetY =
        topSafeMargin +
        math.max(0.0, (availH - slot.rect.height * fitScale) * 0.5) -
        slot.rect.top * fitScale;

    _scale = fitScale;
    _panOffset = Offset(targetX, targetY);
    _syncZoomNotifier();
    notifyListeners();
    _updateCullingBucketIfCrossed(force: true);
    _syncOffscreenDirection();
  }

  /// Centers [pageIndex] in the viewport while preserving current zoom [scale].
  void scrollToPageIndex(int pageIndex) {
    stopFling();
    if (_viewportSize == Size.zero || _layout.slots.isEmpty) return;

    _panOffset = _centeredPanOffsetForPage(pageIndex);
    notifyListeners();
    _updateCullingBucketIfCrossed(force: true);
    _syncOffscreenDirection();
  }

  /// Smoothly animates the camera back to center [pageIndex] over [duration]
  /// (`280ms` default) with [curve] (`Curves.easeOutCubic` default), preserving
  /// the current zoom [scale] and updating ONLY the transform matrix (zero
  /// canvas widget rebuilds).
  ///
  /// When created without a [TickerProvider] (e.g. unit tests), callers can
  /// advance frames deterministically via [stepRecenterAt].
  bool animateToPageIndex(
    int pageIndex, {
    Duration duration = backToPageAnimationDuration,
    Curve curve = Curves.easeOutCubic,
  }) {
    stopFling();
    if (_viewportSize == Size.zero || _layout.slots.isEmpty) return false;

    final target = _centeredPanOffsetForPage(pageIndex);
    if ((target - _panOffset).distanceSquared < 0.25) {
      _panOffset = target;
      notifyListeners();
      _syncOffscreenDirection();
      return false;
    }

    _recenterStartOffset = _panOffset;
    _recenterTargetOffset = target;
    _recenterStartScale = _scale;
    _recenterTargetScale = _scale;
    _recenterDuration = duration;
    _recenterCurve = curve;
    _isAnimatingToPage = true;
    _syncInteractingState();

    final vsync = _vsync;
    if (vsync != null) {
      _recenterTicker ??= vsync.createTicker(_onRecenterTick);
      _recenterTicker!.start();
    }
    return true;
  }

  /// Smoothly frames [contentBounds] inside the viewport (or centers world
  /// `(0, 0)` at `100%` zoom when [contentBounds] is `null`).
  void fitToContent(
    Rect? contentBounds, {
    double paddingPt = 48.0,
    bool animate = true,
    Duration duration = backToPageAnimationDuration,
    Curve curve = Curves.easeOutCubic,
  }) {
    stopFling();
    if (_viewportSize == Size.zero) return;

    final double targetScale;
    final Offset targetOffset;
    if (contentBounds == null) {
      targetScale = _isZoomLocked ? _scale : 1.0;
      targetOffset = Offset(
        _viewportSize.width * 0.5,
        _viewportSize.height * 0.5,
      );
    } else {
      const topSafe = 72.0;
      const bottomSafe = 56.0;
      final availW = math.max(80.0, _viewportSize.width - 32.0);
      final availH = math.max(
        80.0,
        _viewportSize.height - topSafe - bottomSafe,
      );
      final paddedW = math.max(1.0, contentBounds.width + paddingPt * 2);
      final paddedH = math.max(1.0, contentBounds.height + paddingPt * 2);
      targetScale = _isZoomLocked
          ? _scale
          : math
                .min(availW / paddedW, availH / paddedH)
                .clamp(effectiveMinScale, maxScale)
                .toDouble();
      final viewCenter = Offset(
        _viewportSize.width * 0.5,
        topSafe + availH * 0.5,
      );
      targetOffset = viewCenter - contentBounds.center * targetScale;
    }

    final vsync = _vsync;
    final needsAnimate =
        (targetOffset - _panOffset).distanceSquared >= 0.25 ||
        (targetScale - _scale).abs() >= 1e-4;
    if (animate && vsync != null && needsAnimate) {
      _recenterStartOffset = _panOffset;
      _recenterTargetOffset = targetOffset;
      _recenterStartScale = _scale;
      _recenterTargetScale = targetScale;
      _recenterDuration = duration;
      _recenterCurve = curve;
      _isAnimatingToPage = true;
      _syncInteractingState();
      _recenterTicker ??= vsync.createTicker(_onRecenterTick);
      _recenterTicker!.start();
      return;
    }

    _scale = targetScale;
    _panOffset = targetOffset;
    _syncZoomNotifier();
    notifyListeners();
    _updateCullingBucketIfCrossed(force: true);
    _syncOffscreenDirection();
  }

  /// Centers [worldPoint] at the middle of the viewport while preserving
  /// current zoom [scale] (used by `WhiteboardMinimap` tap/drag).
  void centerWorldPoint(Offset worldPoint) {
    stopFling();
    if (_viewportSize == Size.zero) return;
    _panOffset = _clampIfBounded(
      Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5) -
          worldPoint * _scale,
    );
    notifyListeners();
    _updateCullingBucketIfCrossed(force: true);
    _syncOffscreenDirection();
  }

  /// Advances an active [animateToPageIndex] or [fitToContent] animation to
  /// [elapsed]. Returns true while still animating, false once finished.
  bool stepRecenterAt(Duration elapsed) {
    if (!_isAnimatingToPage) return false;
    final totalUs = _recenterDuration.inMicroseconds;
    final rawT = totalUs <= 0
        ? 1.0
        : (elapsed.inMicroseconds / totalUs).clamp(0.0, 1.0);
    final curvedT = _recenterCurve.transform(rawT);
    final nextOffset = Offset.lerp(
      _recenterStartOffset,
      _recenterTargetOffset,
      curvedT,
    )!;
    final nextScale =
        _recenterStartScale +
        (_recenterTargetScale - _recenterStartScale) * curvedT;
    final offsetChanged = (nextOffset - _panOffset).distanceSquared > 1e-6;
    final scaleChanged = (nextScale - _scale).abs() > 1e-6;

    if (offsetChanged || scaleChanged) {
      _panOffset = nextOffset;
      _scale = nextScale;
      if (scaleChanged) {
        _syncZoomNotifier();
      }
      notifyListeners();
      _updateCullingBucketIfCrossed();
      _syncOffscreenDirection();
    }

    if (rawT >= 1.0) {
      stopRecenterAnimation();
      _updateCullingBucketIfCrossed(force: true);
      _syncOffscreenDirection();
      return false;
    }
    return true;
  }

  /// Immediately halts any active "Back to page" camera animation.
  void stopRecenterAnimation() {
    _isAnimatingToPage = false;
    if (_recenterTicker?.isActive ?? false) {
      _recenterTicker!.stop();
    }
    _syncInteractingState();
  }

  /// Translates the viewport by [delta] viewport pixels, clamped to strip bounds.
  void panBy(Offset delta) {
    stopFling();
    _applyPanOffset(_panOffset + delta);
  }

  /// Applies a mouse wheel scroll delta respecting [scrollDirection] and Shift.
  void scrollByWheel({
    required Offset scrollDelta,
    required bool isShiftPressed,
  }) {
    stopFling();
    final horizontalMode = _scrollDirection == PageScrollDirection.horizontal;
    final delta = (horizontalMode != isShiftPressed)
        ? Offset(scrollDelta.dy, scrollDelta.dx)
        : scrollDelta;
    _applyPanOffset(_panOffset - delta);
  }

  /// Zooms around the center of the viewport by [factor].
  void zoomBy(double factor) {
    if (_isZoomLocked || _viewportSize == Size.zero) return;
    zoomAround(_viewportSize.center(Offset.zero), factor);
  }

  /// Resets zoom to 100% (`scale = 1.0`) anchored at the current viewport
  /// center without jumping pages or losing the current reading position.
  void resetZoomInPlace() {
    if (_isZoomLocked || _viewportSize == Size.zero) return;
    if ((_scale - 1.0).abs() < 1e-4) return;
    zoomAround(_viewportSize.center(Offset.zero), 1.0 / _scale);
  }

  /// Zooms by [factor] keeping [focalViewportPos] anchored under the cursor.
  void zoomAround(Offset focalViewportPos, double factor) {
    if (_isZoomLocked) return;
    stopFling();
    final nextScale = (_scale * factor).clamp(effectiveMinScale, maxScale);
    if ((nextScale - _scale).abs() < 1e-4) return;

    final stripPointBefore = (focalViewportPos - _panOffset) / _scale;
    _scale = nextScale;
    _panOffset = _clampIfBounded(focalViewportPos - stripPointBefore * _scale);
    _syncZoomNotifier();
    notifyListeners();
    _updateCullingBucketIfCrossed();
    _syncActivePage();
    _syncOffscreenDirection();
  }

  /// Simultaneously pans and zooms during a 2-finger pinch gesture.
  ///
  /// When [isZoomLocked] is true, keeps [scale] strictly frozen and treats the
  /// 2-finger gesture as pure panning (`nextCenter - prevCenter`).
  ///
  /// Freezes focal drift when actively pinching past [effectiveMinScale] or
  /// [maxScale] so the page never slides away unexpectedly at zoom limits,
  /// while still allowing pure 2-finger panning (`scaleDelta ≈ 1.0`).
  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) {
    stopFling();
    if (_isZoomLocked) {
      _applyPanOffset(_panOffset + (nextCenter - prevCenter));
      return;
    }

    final minAllowedScale = effectiveMinScale;
    final rawNextScale = _scale * scaleDelta;
    final nextScale = rawNextScale.clamp(minAllowedScale, maxScale);

    Offset effectiveCenter = nextCenter;
    if (rawNextScale < minAllowedScale) {
      if (_scale <= minAllowedScale + 1e-4) {
        effectiveCenter = scaleDelta < 0.98 ? prevCenter : nextCenter;
      } else {
        final f = ((minAllowedScale - _scale) / (rawNextScale - _scale)).clamp(
          0.0,
          1.0,
        );
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    } else if (rawNextScale > maxScale) {
      if (_scale >= maxScale - 1e-4) {
        effectiveCenter = scaleDelta > 1.02 ? prevCenter : nextCenter;
      } else {
        final f = ((maxScale - _scale) / (rawNextScale - _scale)).clamp(
          0.0,
          1.0,
        );
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    }

    final stripPointBefore = (prevCenter - _panOffset) / _scale;
    _scale = nextScale;
    _panOffset = _clampIfBounded(effectiveCenter - stripPointBefore * _scale);
    _syncZoomNotifier();
    notifyListeners();
    _updateCullingBucketIfCrossed();
    _syncActivePage();
    _syncOffscreenDirection();
  }

  /// Starts a smooth natural-inertia fling using [FrictionSimulation].
  ///
  /// Interruptible immediately by calling [stopFling] (invoked on the next
  /// touch/pointer-down). When created without a [TickerProvider] (e.g. in
  /// pure unit tests), callers can drive frames via [stepFlingAt].
  bool startFling(Offset pixelsPerSecond) {
    stopFling();
    final rawSpeed = pixelsPerSecond.distance;
    if (!rawSpeed.isFinite || rawSpeed < minFlingVelocity) return false;

    final speed = math.min(rawSpeed, maxFlingVelocity);
    _flingDirection = pixelsPerSecond / rawSpeed;
    _flingStartOffset = _panOffset;
    _flingSim = FrictionSimulation(
      flingDrag,
      0.0,
      speed,
      tolerance: flingTolerance,
    );
    _syncInteractingState();

    final vsync = _vsync;
    if (vsync != null) {
      _flingTicker ??= vsync.createTicker(_onFlingTick);
      _flingTicker!.start();
    }
    return true;
  }

  /// Advances an active fling simulation to [elapsedSeconds].
  /// Returns true while the fling remains active, false once settled.
  bool stepFlingAt(double elapsedSeconds) {
    final sim = _flingSim;
    if (sim == null) return false;

    final distance = sim.x(elapsedSeconds);
    final rawNext = _flingStartOffset + _flingDirection * distance;
    final clamped = _clampIfBounded(rawNext);

    final prevOffset = _panOffset;
    final hitBounds =
        (clamped - rawNext).distanceSquared > 0.25 &&
        (clamped - prevOffset).distanceSquared < 0.01;

    if ((clamped - prevOffset).distanceSquared > 1e-6) {
      _panOffset = clamped;
      notifyListeners();
      _updateCullingBucketIfCrossed();
      _syncActivePage();
      _syncOffscreenDirection();
    }

    if (sim.isDone(elapsedSeconds) || hitBounds) {
      stopFling();
      return false;
    }
    return true;
  }

  /// Immediately halts any active fling or "Back to page" camera animation.
  void stopFling() {
    _flingSim = null;
    if (_flingTicker?.isActive ?? false) {
      _flingTicker!.stop();
    }
    stopRecenterAnimation();
    _syncInteractingState();
  }

  /// Computes the page index with the largest visible intersection area
  /// (breaking ties by closest center distance).
  int computeActivePageIndex({int fallbackIndex = 0}) {
    if (_viewportSize == Size.zero || _layout.slots.isEmpty) {
      return fallbackIndex;
    }

    final visRect = visibleStripRect();
    final visCenter = visRect.center;

    var bestIdx = fallbackIndex.clamp(0, _layout.slots.length - 1);
    var bestArea = -1.0;
    var bestDistSq = double.infinity;

    for (final slot in _layout.slots) {
      final inter = slot.rect.intersect(visRect);
      final area = (inter.width > 0 && inter.height > 0)
          ? inter.width * inter.height
          : 0.0;
      final d = slot.rect.center - visCenter;
      final distSq = d.dx * d.dx + d.dy * d.dy;

      if (area > bestArea + 1.0 ||
          ((area - bestArea).abs() <= 1.0 && distSq < bestDistSq)) {
        bestArea = area;
        bestDistSq = distSq;
        bestIdx = slot.index;
      }
    }

    return bestIdx;
  }

  void _onFlingTick(Duration elapsed) {
    if (_isDisposed) {
      stopFling();
      return;
    }
    stepFlingAt(elapsed.inMicroseconds / Duration.microsecondsPerSecond);
  }

  void _onRecenterTick(Duration elapsed) {
    if (_isDisposed) {
      stopRecenterAnimation();
      return;
    }
    stepRecenterAt(elapsed);
  }

  Offset _clampIfBounded(Offset raw) {
    if (_isWhiteboard) return raw;
    return clampPanOffset(
      raw: raw,
      stripSize: _layout.stripSize,
      viewport: _viewportSize,
      scale: _scale,
    );
  }

  void _applyPanOffset(Offset rawNext) {
    final clamped = _clampIfBounded(rawNext);
    if ((clamped - _panOffset).distanceSquared < 1e-6) return;
    _panOffset = clamped;
    notifyListeners();
    _updateCullingBucketIfCrossed();
    _syncActivePage();
    _syncOffscreenDirection();
  }

  void _syncOffscreenDirection() {
    if (_isDisposed) return;
    final activeIdx = currentPageIndexProvider?.call() ?? 0;
    final next = computeOffscreenDirection(activeIdx);
    if (offscreenDirection.value != next) {
      offscreenDirection.value = next;
    }
  }

  void _syncZoomNotifier() {
    final notifier = _zoomNotifier;
    if (notifier != null && (notifier.value - _scale).abs() > 1e-5) {
      notifier.value = _scale;
    }
  }

  void _syncActivePage() {
    final callback = onActivePageChanged;
    if (callback == null || _layout.slots.isEmpty) return;
    final current = currentPageIndexProvider?.call() ?? 0;
    final next = computeActivePageIndex(fallbackIndex: current);
    if (next != current) {
      callback(next);
    }
  }

  void _updateCullingBucketIfCrossed({bool force = false}) {
    final bx = (-_panOffset.dx / (_scale * cullingBucketPt)).floor();
    final by = (-_panOffset.dy / (_scale * cullingBucketPt)).floor();
    final bs = (_scale * 5.0).round();
    if (force ||
        bx != _lastBucketX ||
        by != _lastBucketY ||
        bs != _lastBucketScale) {
      _lastBucketX = bx;
      _lastBucketY = by;
      _lastBucketScale = bs;
      _bumpCullingRevision();
    }
  }

  void _syncInteractingState() {
    if (_isDisposed) return;
    final next = isInteracting;
    if (interactingListenable.value != next) {
      interactingListenable.value = next;
    }
  }

  void _bumpCullingRevision() {
    if (!_isDisposed) {
      cullingRevision.value++;
    }
  }

  static int _computePagesHash(
    List<EditorPageSession> pages,
    PageScrollDirection direction,
  ) {
    var h = direction.index;
    for (final p in pages) {
      h = Object.hash(h, p.id, p.visualWidth, p.visualHeight);
    }
    return h;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _activeInteractionCount = 0;
    stopFling();
    _flingTicker?.dispose();
    _flingTicker = null;
    _recenterTicker?.dispose();
    _recenterTicker = null;
    cullingRevision.dispose();
    offscreenDirection.dispose();
    interactingListenable.dispose();
    super.dispose();
  }
}
