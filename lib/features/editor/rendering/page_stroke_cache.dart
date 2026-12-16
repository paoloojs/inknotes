import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../core/ink_engine/ink_engine.dart';
import 'stroke_path_cache.dart';
import 'stroke_renderer.dart';

/// Immutable snapshot of GPU-backed raster textures for a page's committed ink
/// layers, separated into highlighters (Layer 2a) and opaque pen/pencil strokes
/// (Layer 2b) so optical ordering stays intact with zero wasted VRAM for empty
/// sub-layers.
///
/// When incremental tail-append mode is active, [warmHighlighters] and
/// [warmPens] carry newly committed strokes not yet folded into the raster
/// textures so callers can render them directly on top in O(K) (`K < 24`)
/// without discarding or re-baking the full page texture on every `pen-up`.
final class CachedRasterImages {
  const CachedRasterImages({
    required this.logicalBounds,
    this.highlightersImage,
    this.pensImage,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.rasterScale,
    this.warmHighlighters = const <Stroke>[],
    this.warmPens = const <Stroke>[],
  });

  final ui.Rect logicalBounds;
  final ui.Image? highlightersImage;
  final ui.Image? pensImage;
  final int pixelWidth;
  final int pixelHeight;
  final double rasterScale;
  final List<Stroke> warmHighlighters;
  final List<Stroke> warmPens;

  bool get hasAnyImage => highlightersImage != null || pensImage != null;
  bool get hasWarmStrokes => warmHighlighters.isNotEmpty || warmPens.isNotEmpty;
}

enum _BakeKind { full, incrementalMerge }

final class _BakeRequest {
  const _BakeRequest({
    required this.kind,
    required this.generation,
    required this.document,
    required this.logicalBounds,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.rasterScale,
    required this.hiddenStrokeIds,
    required this.isDarkBackground,
  });

  final _BakeKind kind;
  final int generation;
  final PageInkDocument document;
  final ui.Rect logicalBounds;
  final int pixelWidth;
  final int pixelHeight;
  final double rasterScale;
  final Set<String> hiddenStrokeIds;
  final bool isDarkBackground;
}

/// Resolution-aware asynchronous GPU raster cache (`ui.Image`) for a page's
/// committed vector ink strokes.
///
/// Design invariants:
/// - **O(1) zoom/pan cost:** while the viewport is actively interacting
///   (pinch-zoom, pan, fling), existing textures are drawn scaled on the GPU
///   without triggering re-rasterization or widget rebuilds.
/// - **O(1) incremental tail append (when [enableIncrementalAppend] is true):**
///   committing new strokes at the tail keeps existing `ui.Image`s warm,
///   returns the unbaked tail as [CachedRasterImages.warmHighlighters] /
///   [CachedRasterImages.warmPens], and folds ONLY the new strokes into the
///   affected sub-layer texture after [incrementalMergeDebounce] (or
///   immediately once [maxWarmStrokes] are queued).
/// - **Serialized GPU bakes & debounced mutations:** at most 1 `Picture.toImage`
///   bake is ever in flight per cache instance; rapid deletions (e.g. eraser
///   drag across 50 strokes) debounce for [mutationDebounce] so zero
///   intermediate 2048px GPU bakes pile up on the raster thread.
/// - **Debounced post-zoom sharpening:** once interaction settles and zoom
///   changed by at least [zoomRebuildRatio] (`20%`), a debounced ([zoomDebounce])
///   background `Picture.toImage` bake refreshes textures while keeping the
///   previous texture visible (zero flicker).
/// - **Strict VRAM cap:** texture dimensions are aspect-ratio-clamped so
///   `max(widthPx, heightPx) <= maxTextureDimensionPx` (`2048px` default) even
///   at `300%–500%` zoom.
final class PageStrokeCache extends ChangeNotifier {
  PageStrokeCache({
    this.maxTextureDimensionPx = defaultMaxTextureDimensionPx,
    this.maxEffectiveScale = defaultMaxEffectiveScale,
    this.zoomDebounce = defaultZoomDebounce,
    this.zoomRebuildRatio = defaultZoomRebuildRatio,
    this.mutationDebounce = defaultMutationDebounce,
    this.incrementalMergeDebounce = defaultIncrementalMergeDebounce,
    this.maxWarmStrokes = defaultMaxWarmStrokes,
    this.pathCache,
    this.enableIncrementalAppend = false,
  });

  static const int defaultMaxTextureDimensionPx = 2048;
  static const double defaultMaxEffectiveScale = 2.5;
  static const Duration defaultZoomDebounce = Duration(milliseconds: 150);
  static const double defaultZoomRebuildRatio = 0.20;
  static const Duration defaultMutationDebounce = Duration(milliseconds: 120);
  static const Duration defaultIncrementalMergeDebounce = Duration(
    milliseconds: 300,
  );
  static const int defaultMaxWarmStrokes = 24;

  final int maxTextureDimensionPx;
  final double maxEffectiveScale;
  final Duration zoomDebounce;
  final double zoomRebuildRatio;
  final Duration mutationDebounce;
  final Duration incrementalMergeDebounce;
  final int maxWarmStrokes;
  final StrokePathCache? pathCache;
  final bool enableIncrementalAppend;

  ui.Image? _highlightersImage;
  ui.Image? _pensImage;
  bool _hasSnapshot = false;
  PageInkDocument? _cachedDocument;
  int _cachedRevision = -1;
  Set<String> _cachedHiddenStrokeIds = const <String>{};
  bool _cachedDarkBackground = false;
  ui.Rect _cachedLogicalBounds = ui.Rect.zero;
  int _cachedPixelWidth = 0;
  int _cachedPixelHeight = 0;
  double _cachedScale = 0.0;

  // Ordered stroke references already baked into `_highlightersImage`/`_pensImage`.
  List<Stroke> _bakedStrokeRefs = const <Stroke>[];
  int _bakedStrokeCount = 0;

  // Cached warm tail lists for the current frame so Layer 2a + Layer 2b share
  // the same slices without double-partitioning or resetting timers twice.
  int _warmCacheRevision = -1;
  int _warmCacheBakedCount = -1;
  List<Stroke> _warmHighlighters = const <Stroke>[];
  List<Stroke> _warmPens = const <Stroke>[];
  int _scheduledMergeRevision = -1;

  // Last-seen document identity used to distinguish initial page load (bake
  // immediately) from subsequent mutations/deletions (debounce 120ms).
  PageInkDocument? _lastSeenDocument;

  // Pending mutation-debounce metadata prevents Layer 2a + Layer 2b from
  // resetting the mutation timer twice on the same frame.
  PageInkDocument? _pendingMutationDocument;
  int _pendingMutationRevision = -1;
  Set<String> _pendingMutationHiddenIds = const <String>{};
  bool _pendingMutationDarkBackground = false;
  ui.Rect _pendingMutationLogicalBounds = ui.Rect.zero;

  // Single in-flight bake serialization state.
  bool _isBaking = false;
  Future<CachedRasterImages?>? _activeBakeFuture;
  _BakeRequest? _pendingBakeRequest;
  PageInkDocument? _bakingDocument;
  int _bakingRevision = -1;
  Set<String> _bakingHiddenStrokeIds = const <String>{};
  bool _bakingDarkBackground = false;
  ui.Rect _bakingLogicalBounds = ui.Rect.zero;
  int _bakingPixelWidth = 0;
  int _bakingPixelHeight = 0;

  double _lastZoomScale = 1.0;
  double _lastDevicePixelRatio = 1.0;

  int _bakeGeneration = 0;
  int _rebuildCount = 0;
  int _fullBakeCount = 0;
  int _incrementalMergeCount = 0;
  bool _isDisposed = false;

  Timer? _zoomDebounceTimer;
  Timer? _mutationDebounceTimer;
  Timer? _incrementalMergeTimer;

  int get rebuildCount => _rebuildCount;
  int get fullBakeCount => _fullBakeCount;
  int get incrementalMergeCount => _incrementalMergeCount;
  int get inFlightBakeCount => _isBaking ? 1 : 0;
  int get bakedStrokeCount => _bakedStrokeCount;
  bool get hasCachedImages => _highlightersImage != null || _pensImage != null;
  bool get isDisposed => _isDisposed;
  int get cachedPixelWidth => _cachedPixelWidth;
  int get cachedPixelHeight => _cachedPixelHeight;

  CachedRasterImages? get currentSnapshot {
    if (!_hasSnapshot || _isDisposed) return null;
    return CachedRasterImages(
      logicalBounds: _cachedLogicalBounds,
      highlightersImage: _highlightersImage,
      pensImage: _pensImage,
      pixelWidth: _cachedPixelWidth,
      pixelHeight: _cachedPixelHeight,
      rasterScale: _cachedScale,
    );
  }

  /// Computes target texture pixel dimensions for [logicalSize] at [zoomScale]
  /// and [devicePixelRatio], preserving aspect ratio while capping the longest
  /// side at [maxTextureDimensionPx].
  ({int widthPx, int heightPx}) computeTargetPixelSize({
    required ui.Size logicalSize,
    required double zoomScale,
    double devicePixelRatio = 1.0,
  }) {
    final safeW = math.max(1.0, logicalSize.width);
    final safeH = math.max(1.0, logicalSize.height);
    final clampedDpr = devicePixelRatio.clamp(1.0, 4.0).toDouble();
    final clampedZoom = zoomScale.clamp(0.5, maxEffectiveScale).toDouble();
    final effectiveScale = clampedDpr * clampedZoom;

    var rawW = safeW * effectiveScale;
    var rawH = safeH * effectiveScale;
    final longest = math.max(rawW, rawH);
    final maxDim = maxTextureDimensionPx.toDouble();
    if (longest > maxDim) {
      final downscale = maxDim / longest;
      rawW *= downscale;
      rawH *= downscale;
    }

    return (
      widthPx: rawW.round().clamp(1, maxTextureDimensionPx),
      heightPx: rawH.round().clamp(1, maxTextureDimensionPx),
    );
  }

  double _computeEffectiveRasterScale({
    required ui.Size logicalSize,
    required double zoomScale,
    double devicePixelRatio = 1.0,
  }) {
    final safeW = math.max(1.0, logicalSize.width);
    final safeH = math.max(1.0, logicalSize.height);
    final clampedDpr = devicePixelRatio.clamp(1.0, 4.0).toDouble();
    final clampedZoom = zoomScale.clamp(0.5, maxEffectiveScale).toDouble();
    final effectiveScale = clampedDpr * clampedZoom;
    final maxAllowedScale = maxTextureDimensionPx / math.max(safeW, safeH);
    return math.min(effectiveScale, maxAllowedScale);
  }

  /// Returns a warm [CachedRasterImages] snapshot matching [document] if ready,
  /// or `null` while an async bake completes (allowing callers to draw via
  /// vector fallback with zero flicker).
  ///
  /// When [allowIncrementalAppend] (defaulting to [enableIncrementalAppend]) is
  /// `true` and only new strokes were appended at the tail of [document],
  /// returns the existing textures paired with `warmHighlighters` / `warmPens`
  /// and schedules a debounced incremental merge instead of discarding the
  /// cached images.
  ///
  /// Pass [allowZoomReschedule] as `false` for secondary low-res viewers (such
  /// as sidebar thumbnails) so they reuse the main canvas's raster textures
  /// without fighting over target zoom resolution.
  CachedRasterImages? obtainOrSchedule({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required double zoomScale,
    double devicePixelRatio = 1.0,
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    bool isViewportInteracting = false,
    bool? allowIncrementalAppend,
    bool allowZoomReschedule = true,
  }) {
    if (_isDisposed || logicalBounds.width <= 0 || logicalBounds.height <= 0) {
      return null;
    }

    if (allowZoomReschedule) {
      _lastZoomScale = zoomScale;
      _lastDevicePixelRatio = devicePixelRatio;
    }

    if (document.strokeCount == 0) {
      _lastSeenDocument = document;
      if (_hasSnapshot ||
          _isBaking ||
          _zoomDebounceTimer != null ||
          _mutationDebounceTimer != null ||
          _incrementalMergeTimer != null) {
        invalidate();
      }
      return null;
    }

    final matchesCached =
        _hasSnapshot &&
        identical(_cachedDocument, document) &&
        _cachedRevision == document.revision &&
        _cachedDarkBackground == isDarkBackground &&
        _cachedLogicalBounds == logicalBounds &&
        _sameStrokeIdSet(_cachedHiddenStrokeIds, hiddenStrokeIds);

    if (matchesCached) {
      _lastSeenDocument = document;
      if (isViewportInteracting) {
        if (allowZoomReschedule) {
          cancelPendingDebounce();
        }
        return currentSnapshot;
      }
      if (allowZoomReschedule) {
        _maybeScheduleZoomRebuild(
          document: document,
          logicalBounds: logicalBounds,
          zoomScale: zoomScale,
          devicePixelRatio: devicePixelRatio,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        );
      }
      return currentSnapshot;
    }

    final useIncremental = allowIncrementalAppend ?? enableIncrementalAppend;
    if (useIncremental &&
        _canIncrementalAppend(
          document: document,
          logicalBounds: logicalBounds,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        )) {
      _lastSeenDocument = document;
      final strokes = document.strokes;
      final warmCount = strokes.length - _bakedStrokeCount;

      if (warmCount == 0) {
        // E.g. undid back to exact baked prefix.
        _cachedRevision = document.revision;
        _cancelIncrementalMergeTimer();
        _clearWarmTailCache();
        if (!isViewportInteracting && allowZoomReschedule) {
          _maybeScheduleZoomRebuild(
            document: document,
            logicalBounds: logicalBounds,
            zoomScale: zoomScale,
            devicePixelRatio: devicePixelRatio,
            hiddenStrokeIds: hiddenStrokeIds,
            isDarkBackground: isDarkBackground,
          );
        }
        return currentSnapshot;
      }

      _refreshWarmTailCache(
        document: document,
        hiddenStrokeIds: hiddenStrokeIds,
      );

      if (warmCount >= maxWarmStrokes) {
        _cancelIncrementalMergeTimer();
        if (_scheduledMergeRevision != document.revision) {
          _scheduledMergeRevision = document.revision;
          _enqueueOrStartBake(
            _BakeRequest(
              kind: _BakeKind.incrementalMerge,
              generation: _bakeGeneration,
              document: document,
              logicalBounds: _cachedLogicalBounds,
              pixelWidth: _cachedPixelWidth,
              pixelHeight: _cachedPixelHeight,
              rasterScale: _cachedScale,
              hiddenStrokeIds: _cachedHiddenStrokeIds,
              isDarkBackground: _cachedDarkBackground,
            ),
          );
        }
      } else if (_scheduledMergeRevision != document.revision) {
        _scheduleDebouncedIncrementalMerge(document: document);
      }

      if (isViewportInteracting) {
        if (allowZoomReschedule) {
          cancelPendingDebounce();
        }
      } else if (allowZoomReschedule) {
        _maybeScheduleZoomRebuild(
          document: document,
          logicalBounds: logicalBounds,
          zoomScale: zoomScale,
          devicePixelRatio: devicePixelRatio,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        );
      }

      return CachedRasterImages(
        logicalBounds: _cachedLogicalBounds,
        highlightersImage: _highlightersImage,
        pensImage: _pensImage,
        pixelWidth: _cachedPixelWidth,
        pixelHeight: _cachedPixelHeight,
        rasterScale: _cachedScale,
        warmHighlighters: _warmHighlighters,
        warmPens: _warmPens,
      );
    }

    final matchesBaking =
        _isBaking &&
        identical(_bakingDocument, document) &&
        _bakingRevision == document.revision &&
        _bakingDarkBackground == isDarkBackground &&
        _bakingLogicalBounds == logicalBounds &&
        _sameStrokeIdSet(_bakingHiddenStrokeIds, hiddenStrokeIds);
    if (matchesBaking) {
      _lastSeenDocument = document;
      return null;
    }

    final matchesPendingMutation =
        _mutationDebounceTimer != null &&
        identical(_pendingMutationDocument, document) &&
        _pendingMutationRevision == document.revision &&
        _pendingMutationDarkBackground == isDarkBackground &&
        _pendingMutationLogicalBounds == logicalBounds &&
        _sameStrokeIdSet(_pendingMutationHiddenIds, hiddenStrokeIds);
    if (matchesPendingMutation) {
      _lastSeenDocument = document;
      return null;
    }

    // Document state changed incompatibly (removal, undo, theme toggle,
    // hiddenStrokeIds change, bounds change, or first open of a page).
    final isSameDocStateChange = identical(_lastSeenDocument, document);
    _lastSeenDocument = document;

    cancelPendingDebounce();
    _cancelIncrementalMergeTimer();
    final generation = ++_bakeGeneration;
    _releaseImages();

    if (isSameDocStateChange && mutationDebounce > Duration.zero) {
      _scheduleDebouncedMutationBake(
        generation: generation,
        document: document,
        logicalBounds: logicalBounds,
        zoomScale: zoomScale,
        devicePixelRatio: devicePixelRatio,
        hiddenStrokeIds: hiddenStrokeIds,
        isDarkBackground: isDarkBackground,
      );
      return null;
    }

    _cancelMutationDebounceTimer();
    final target = computeTargetPixelSize(
      logicalSize: logicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final targetScale = _computeEffectiveRasterScale(
      logicalSize: logicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final hiddenCopy = hiddenStrokeIds.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(hiddenStrokeIds);
    _enqueueOrStartBake(
      _BakeRequest(
        kind: _BakeKind.full,
        generation: generation,
        document: document,
        logicalBounds: logicalBounds,
        pixelWidth: target.widthPx,
        pixelHeight: target.heightPx,
        rasterScale: targetScale,
        hiddenStrokeIds: hiddenCopy,
        isDarkBackground: isDarkBackground,
      ),
    );
    return null;
  }

  /// Drives debounced post-zoom sharpening without forcing `CommittedInkPainter`
  /// to repaint on every pinch-zoom frame.
  void scheduleZoomUpdate({
    required double zoomScale,
    required double devicePixelRatio,
    required bool isViewportInteracting,
  }) {
    if (_isDisposed) return;
    _lastZoomScale = zoomScale;
    _lastDevicePixelRatio = devicePixelRatio;

    if (isViewportInteracting) {
      cancelPendingDebounce();
      return;
    }

    final doc = _cachedDocument;
    if (!_hasSnapshot || doc == null || doc.strokeCount == 0) {
      return;
    }
    if (_cachedLogicalBounds.width <= 0 || _cachedLogicalBounds.height <= 0) {
      return;
    }

    _maybeScheduleZoomRebuild(
      document: doc,
      logicalBounds: _cachedLogicalBounds,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
      hiddenStrokeIds: _cachedHiddenStrokeIds,
      isDarkBackground: _cachedDarkBackground,
    );
  }

  /// Deterministically bakes and awaits raster textures for [document] (used
  /// primarily by unit tests to verify sizing, capping, invalidation, and
  /// disposal without relying on wall-clock timers).
  Future<CachedRasterImages?> bakeNow({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required double zoomScale,
    double devicePixelRatio = 1.0,
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
  }) async {
    if (_isDisposed || logicalBounds.width <= 0 || logicalBounds.height <= 0) {
      return null;
    }
    _lastZoomScale = zoomScale;
    _lastDevicePixelRatio = devicePixelRatio;
    _lastSeenDocument = document;
    _cancelAllTimers();
    _pendingBakeRequest = null;

    if (document.strokeCount == 0) {
      invalidate();
      return null;
    }

    final generation = ++_bakeGeneration;
    if (_isBaking && _activeBakeFuture != null) {
      await _activeBakeFuture;
      if (_isDisposed || generation != _bakeGeneration) {
        return null;
      }
    }

    final target = computeTargetPixelSize(
      logicalSize: logicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final targetScale = _computeEffectiveRasterScale(
      logicalSize: logicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final hiddenCopy = hiddenStrokeIds.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(hiddenStrokeIds);

    final req = _BakeRequest(
      kind: _BakeKind.full,
      generation: generation,
      document: document,
      logicalBounds: logicalBounds,
      pixelWidth: target.widthPx,
      pixelHeight: target.heightPx,
      rasterScale: targetScale,
      hiddenStrokeIds: hiddenCopy,
      isDarkBackground: isDarkBackground,
    );
    return _runBakeRequest(req);
  }

  /// Deterministically flushes any pending warm strokes into the cached raster
  /// images via an incremental merge (primarily for unit tests).
  Future<CachedRasterImages?> flushIncrementalMergeNow({
    required PageInkDocument document,
  }) async {
    if (_isDisposed || !_hasSnapshot || !identical(_cachedDocument, document)) {
      return null;
    }
    _cancelIncrementalMergeTimer();
    if (_isBaking && _activeBakeFuture != null) {
      await _activeBakeFuture;
      if (_isDisposed ||
          !_hasSnapshot ||
          !identical(_cachedDocument, document)) {
        return null;
      }
    }
    final req = _BakeRequest(
      kind: _BakeKind.incrementalMerge,
      generation: _bakeGeneration,
      document: document,
      logicalBounds: _cachedLogicalBounds,
      pixelWidth: _cachedPixelWidth,
      pixelHeight: _cachedPixelHeight,
      rasterScale: _cachedScale,
      hiddenStrokeIds: _cachedHiddenStrokeIds,
      isDarkBackground: _cachedDarkBackground,
    );
    return _runBakeRequest(req);
  }

  /// Cancels any pending zoom-sharpening debounce timer without discarding
  /// already cached GPU textures.
  void cancelPendingDebounce() {
    _zoomDebounceTimer?.cancel();
    _zoomDebounceTimer = null;
  }

  /// Invalidates cached GPU textures and drops any in-flight `toImage` bakes.
  void invalidate() {
    _bakeGeneration++;
    _cancelAllTimers();
    _pendingBakeRequest = null;
    _clearBakingMetadata();
    _releaseImages();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    invalidate();
    super.dispose();
  }

  bool _canIncrementalAppend({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    if (!_hasSnapshot) return false;
    if (!identical(_cachedDocument, document)) return false;
    if (_cachedDarkBackground != isDarkBackground) return false;
    if (_cachedLogicalBounds != logicalBounds) return false;
    if (!_sameStrokeIdSet(_cachedHiddenStrokeIds, hiddenStrokeIds)) {
      return false;
    }
    final strokes = document.strokes;
    if (strokes.length < _bakedStrokeCount) return false;
    for (var i = 0; i < _bakedStrokeCount; i++) {
      if (!identical(strokes[i], _bakedStrokeRefs[i])) return false;
    }
    return true;
  }

  void _refreshWarmTailCache({
    required PageInkDocument document,
    required Set<String> hiddenStrokeIds,
  }) {
    if (_warmCacheRevision == document.revision &&
        _warmCacheBakedCount == _bakedStrokeCount) {
      return;
    }
    final strokes = document.strokes;
    final hl = <Stroke>[];
    final pens = <Stroke>[];
    for (var i = _bakedStrokeCount; i < strokes.length; i++) {
      final stroke = strokes[i];
      if (hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.style.isHighlighter) {
        hl.add(stroke);
      } else {
        pens.add(stroke);
      }
    }
    _warmHighlighters = hl.isEmpty
        ? const <Stroke>[]
        : List<Stroke>.unmodifiable(hl);
    _warmPens = pens.isEmpty
        ? const <Stroke>[]
        : List<Stroke>.unmodifiable(pens);
    _warmCacheRevision = document.revision;
    _warmCacheBakedCount = _bakedStrokeCount;
  }

  void _clearWarmTailCache() {
    _warmCacheRevision = -1;
    _warmCacheBakedCount = -1;
    _warmHighlighters = const <Stroke>[];
    _warmPens = const <Stroke>[];
    _scheduledMergeRevision = -1;
  }

  void _maybeScheduleZoomRebuild({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required double zoomScale,
    required double devicePixelRatio,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    final target = computeTargetPixelSize(
      logicalSize: logicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final targetScale = _computeEffectiveRasterScale(
      logicalSize: logicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );

    if (_needsZoomRebuild(
      targetWidthPx: target.widthPx,
      targetHeightPx: target.heightPx,
      targetScale: targetScale,
    )) {
      _scheduleDebouncedZoomBake(
        document: document,
        logicalBounds: logicalBounds,
        hiddenStrokeIds: hiddenStrokeIds,
        isDarkBackground: isDarkBackground,
      );
    }
  }

  bool _needsZoomRebuild({
    required int targetWidthPx,
    required int targetHeightPx,
    required double targetScale,
  }) {
    if (targetWidthPx == _cachedPixelWidth &&
        targetHeightPx == _cachedPixelHeight) {
      return false;
    }
    if (_isBaking &&
        _bakingPixelWidth == targetWidthPx &&
        _bakingPixelHeight == targetHeightPx) {
      return false;
    }
    final denom = math.max(0.01, _cachedScale);
    return (targetScale - _cachedScale).abs() / denom >= zoomRebuildRatio;
  }

  void _scheduleDebouncedZoomBake({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    cancelPendingDebounce();
    final hiddenCopy = hiddenStrokeIds.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(hiddenStrokeIds);
    _zoomDebounceTimer = Timer(zoomDebounce, () {
      _zoomDebounceTimer = null;
      if (_isDisposed) return;
      if (!identical(_cachedDocument, document) || document.strokeCount == 0) {
        return;
      }
      if (!_sameStrokeIdSet(_cachedHiddenStrokeIds, hiddenCopy) ||
          _cachedDarkBackground != isDarkBackground) {
        return;
      }
      final target = computeTargetPixelSize(
        logicalSize: logicalBounds.size,
        zoomScale: _lastZoomScale,
        devicePixelRatio: _lastDevicePixelRatio,
      );
      final targetScale = _computeEffectiveRasterScale(
        logicalSize: logicalBounds.size,
        zoomScale: _lastZoomScale,
        devicePixelRatio: _lastDevicePixelRatio,
      );
      if (!_needsZoomRebuild(
        targetWidthPx: target.widthPx,
        targetHeightPx: target.heightPx,
        targetScale: targetScale,
      )) {
        return;
      }
      _cancelIncrementalMergeTimer();
      final generation = ++_bakeGeneration;
      _enqueueOrStartBake(
        _BakeRequest(
          kind: _BakeKind.full,
          generation: generation,
          document: document,
          logicalBounds: logicalBounds,
          pixelWidth: target.widthPx,
          pixelHeight: target.heightPx,
          rasterScale: targetScale,
          hiddenStrokeIds: hiddenCopy,
          isDarkBackground: isDarkBackground,
        ),
      );
    });
  }

  void _scheduleDebouncedMutationBake({
    required int generation,
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required double zoomScale,
    required double devicePixelRatio,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    _cancelMutationDebounceTimer();
    final hiddenCopy = hiddenStrokeIds.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(hiddenStrokeIds);
    _pendingMutationDocument = document;
    _pendingMutationRevision = document.revision;
    _pendingMutationHiddenIds = hiddenCopy;
    _pendingMutationDarkBackground = isDarkBackground;
    _pendingMutationLogicalBounds = logicalBounds;

    _mutationDebounceTimer = Timer(mutationDebounce, () {
      _mutationDebounceTimer = null;
      _clearPendingMutationMetadata();
      if (_isDisposed || generation != _bakeGeneration) return;
      if (document.strokeCount == 0) return;

      final target = computeTargetPixelSize(
        logicalSize: logicalBounds.size,
        zoomScale: _lastZoomScale,
        devicePixelRatio: _lastDevicePixelRatio,
      );
      final targetScale = _computeEffectiveRasterScale(
        logicalSize: logicalBounds.size,
        zoomScale: _lastZoomScale,
        devicePixelRatio: _lastDevicePixelRatio,
      );
      _enqueueOrStartBake(
        _BakeRequest(
          kind: _BakeKind.full,
          generation: generation,
          document: document,
          logicalBounds: logicalBounds,
          pixelWidth: target.widthPx,
          pixelHeight: target.heightPx,
          rasterScale: targetScale,
          hiddenStrokeIds: hiddenCopy,
          isDarkBackground: isDarkBackground,
        ),
      );
    });
  }

  void _scheduleDebouncedIncrementalMerge({required PageInkDocument document}) {
    _cancelIncrementalMergeTimer();
    _scheduledMergeRevision = document.revision;
    final scheduledGeneration = _bakeGeneration;
    _incrementalMergeTimer = Timer(incrementalMergeDebounce, () {
      _incrementalMergeTimer = null;
      if (_isDisposed || scheduledGeneration != _bakeGeneration) return;
      if (!_hasSnapshot || !identical(_cachedDocument, document)) return;
      if (document.strokes.length <= _bakedStrokeCount) return;

      _enqueueOrStartBake(
        _BakeRequest(
          kind: _BakeKind.incrementalMerge,
          generation: scheduledGeneration,
          document: document,
          logicalBounds: _cachedLogicalBounds,
          pixelWidth: _cachedPixelWidth,
          pixelHeight: _cachedPixelHeight,
          rasterScale: _cachedScale,
          hiddenStrokeIds: _cachedHiddenStrokeIds,
          isDarkBackground: _cachedDarkBackground,
        ),
      );
    });
  }

  void _enqueueOrStartBake(_BakeRequest request) {
    if (_isDisposed) return;
    if (_isBaking) {
      _pendingBakeRequest = request;
      return;
    }
    unawaited(_runBakeRequest(request));
  }

  Future<CachedRasterImages?> _runBakeRequest(_BakeRequest request) {
    final future = request.kind == _BakeKind.incrementalMerge
        ? _executeIncrementalMerge(request)
        : _executeFullBake(request);
    _activeBakeFuture = future;
    return future;
  }

  Future<CachedRasterImages?> _executeFullBake(_BakeRequest request) async {
    final document = request.document;
    final revision = document.revision;
    final strokesSnapshot = List<Stroke>.of(document.strokes);

    _isBaking = true;
    _bakingDocument = document;
    _bakingRevision = revision;
    _bakingHiddenStrokeIds = request.hiddenStrokeIds;
    _bakingDarkBackground = request.isDarkBackground;
    _bakingLogicalBounds = request.logicalBounds;
    _bakingPixelWidth = request.pixelWidth;
    _bakingPixelHeight = request.pixelHeight;

    var hasHighlighters = false;
    var hasPens = false;
    for (final stroke in strokesSnapshot) {
      if (request.hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.style.isHighlighter) {
        hasHighlighters = true;
      } else {
        hasPens = true;
      }
      if (hasHighlighters && hasPens) break;
    }

    final cache = pathCache;
    if (cache != null && cache.length > strokesSnapshot.length + 32) {
      cache.pruneToIds(<String>{for (final s in strokesSnapshot) s.id});
    }

    ui.Picture? hlPicture;
    ui.Picture? penPicture;
    ui.Image? hlImage;
    ui.Image? penImage;

    try {
      final sx = request.pixelWidth / request.logicalBounds.width;
      final sy = request.pixelHeight / request.logicalBounds.height;
      final cullRect = ui.Rect.fromLTWH(
        0,
        0,
        request.pixelWidth.toDouble(),
        request.pixelHeight.toDouble(),
      );

      if (hasHighlighters) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, cullRect);
        canvas.scale(sx, sy);
        canvas.translate(
          -request.logicalBounds.left,
          -request.logicalBounds.top,
        );
        StrokeRenderer.drawHighlighters(
          canvas,
          strokesSnapshot,
          hiddenStrokeIds: request.hiddenStrokeIds,
          isDarkBackground: request.isDarkBackground,
          pathCache: cache,
        );
        hlPicture = recorder.endRecording();
      }

      if (hasPens) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, cullRect);
        canvas.scale(sx, sy);
        canvas.translate(
          -request.logicalBounds.left,
          -request.logicalBounds.top,
        );
        StrokeRenderer.drawPenStrokes(
          canvas,
          strokesSnapshot,
          hiddenStrokeIds: request.hiddenStrokeIds,
          isDarkBackground: request.isDarkBackground,
          pathCache: cache,
        );
        penPicture = recorder.endRecording();
      }

      if (hlPicture != null) {
        hlImage = await hlPicture.toImage(
          request.pixelWidth,
          request.pixelHeight,
        );
      }
      if (penPicture != null) {
        penImage = await penPicture.toImage(
          request.pixelWidth,
          request.pixelHeight,
        );
      }
    } catch (_) {
      hlImage?.dispose();
      penImage?.dispose();
      _finishBakeSlot();
      return null;
    } finally {
      hlPicture?.dispose();
      penPicture?.dispose();
    }

    if (_isDisposed || request.generation != _bakeGeneration) {
      hlImage?.dispose();
      penImage?.dispose();
      _finishBakeSlot();
      return null;
    }

    _highlightersImage?.dispose();
    _pensImage?.dispose();
    _highlightersImage = hlImage;
    _pensImage = penImage;
    _hasSnapshot = true;
    _cachedDocument = document;
    _cachedRevision = revision;
    _cachedHiddenStrokeIds = request.hiddenStrokeIds;
    _cachedDarkBackground = request.isDarkBackground;
    _cachedLogicalBounds = request.logicalBounds;
    _cachedPixelWidth = request.pixelWidth;
    _cachedPixelHeight = request.pixelHeight;
    _cachedScale = request.rasterScale;
    _bakedStrokeRefs = strokesSnapshot;
    _bakedStrokeCount = strokesSnapshot.length;
    _clearWarmTailCache();
    _fullBakeCount++;
    _rebuildCount++;

    final snapshot = currentSnapshot;
    _finishBakeSlot();
    if (!_isDisposed) {
      notifyListeners();
    }
    return snapshot;
  }

  Future<CachedRasterImages?> _executeIncrementalMerge(
    _BakeRequest request,
  ) async {
    final document = request.document;
    if (_isDisposed ||
        request.generation != _bakeGeneration ||
        !_canIncrementalAppend(
          document: document,
          logicalBounds: request.logicalBounds,
          hiddenStrokeIds: request.hiddenStrokeIds,
          isDarkBackground: request.isDarkBackground,
        )) {
      _finishBakeSlot();
      return null;
    }

    final strokes = document.strokes;
    if (strokes.length <= _bakedStrokeCount) {
      _cachedRevision = document.revision;
      _clearWarmTailCache();
      final snapshot = currentSnapshot;
      _finishBakeSlot();
      return snapshot;
    }

    final revision = document.revision;
    final newBakedRefs = List<Stroke>.of(strokes);
    final mergeHighlighters = <Stroke>[];
    final mergePens = <Stroke>[];
    for (var i = _bakedStrokeCount; i < newBakedRefs.length; i++) {
      final stroke = newBakedRefs[i];
      if (request.hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.style.isHighlighter) {
        mergeHighlighters.add(stroke);
      } else {
        mergePens.add(stroke);
      }
    }

    if (mergeHighlighters.isEmpty && mergePens.isEmpty) {
      _bakedStrokeRefs = newBakedRefs;
      _bakedStrokeCount = newBakedRefs.length;
      _cachedRevision = revision;
      _clearWarmTailCache();
      final snapshot = currentSnapshot;
      _finishBakeSlot();
      return snapshot;
    }

    _isBaking = true;
    _bakingDocument = document;
    _bakingRevision = revision;
    _bakingHiddenStrokeIds = request.hiddenStrokeIds;
    _bakingDarkBackground = request.isDarkBackground;
    _bakingLogicalBounds = request.logicalBounds;
    _bakingPixelWidth = request.pixelWidth;
    _bakingPixelHeight = request.pixelHeight;

    final cache = pathCache;
    ui.Image? baseHlClone;
    ui.Image? basePenClone;
    ui.Picture? hlPicture;
    ui.Picture? penPicture;
    ui.Image? newHlImage;
    ui.Image? newPenImage;

    try {
      final sx = request.pixelWidth / request.logicalBounds.width;
      final sy = request.pixelHeight / request.logicalBounds.height;
      final cullRect = ui.Rect.fromLTWH(
        0,
        0,
        request.pixelWidth.toDouble(),
        request.pixelHeight.toDouble(),
      );

      if (mergeHighlighters.isNotEmpty) {
        if (_highlightersImage != null) {
          baseHlClone = _highlightersImage!.clone();
        }
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, cullRect);
        if (baseHlClone != null) {
          canvas.drawImage(
            baseHlClone,
            ui.Offset.zero,
            ui.Paint()
              ..blendMode = ui.BlendMode.src
              ..filterQuality = ui.FilterQuality.none,
          );
        }
        canvas.scale(sx, sy);
        canvas.translate(
          -request.logicalBounds.left,
          -request.logicalBounds.top,
        );
        StrokeRenderer.drawHighlighters(
          canvas,
          mergeHighlighters,
          isDarkBackground: request.isDarkBackground,
          pathCache: cache,
        );
        hlPicture = recorder.endRecording();
      }

      if (mergePens.isNotEmpty) {
        if (_pensImage != null) {
          basePenClone = _pensImage!.clone();
        }
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, cullRect);
        if (basePenClone != null) {
          canvas.drawImage(
            basePenClone,
            ui.Offset.zero,
            ui.Paint()
              ..blendMode = ui.BlendMode.src
              ..filterQuality = ui.FilterQuality.none,
          );
        }
        canvas.scale(sx, sy);
        canvas.translate(
          -request.logicalBounds.left,
          -request.logicalBounds.top,
        );
        StrokeRenderer.drawPenStrokes(
          canvas,
          mergePens,
          isDarkBackground: request.isDarkBackground,
          pathCache: cache,
        );
        penPicture = recorder.endRecording();
      }

      if (hlPicture != null) {
        newHlImage = await hlPicture.toImage(
          request.pixelWidth,
          request.pixelHeight,
        );
      }
      if (penPicture != null) {
        newPenImage = await penPicture.toImage(
          request.pixelWidth,
          request.pixelHeight,
        );
      }
    } catch (_) {
      newHlImage?.dispose();
      newPenImage?.dispose();
      _finishBakeSlot();
      return null;
    } finally {
      hlPicture?.dispose();
      penPicture?.dispose();
      baseHlClone?.dispose();
      basePenClone?.dispose();
    }

    if (_isDisposed || request.generation != _bakeGeneration || !_hasSnapshot) {
      newHlImage?.dispose();
      newPenImage?.dispose();
      _finishBakeSlot();
      return null;
    }

    if (newHlImage != null) {
      _highlightersImage?.dispose();
      _highlightersImage = newHlImage;
    }
    if (newPenImage != null) {
      _pensImage?.dispose();
      _pensImage = newPenImage;
    }
    _bakedStrokeRefs = newBakedRefs;
    _bakedStrokeCount = newBakedRefs.length;
    _cachedRevision = revision;
    _clearWarmTailCache();
    _incrementalMergeCount++;
    _rebuildCount++;

    final snapshot = currentSnapshot;
    final hasMoreWarmStrokes = document.strokes.length > _bakedStrokeCount;
    _finishBakeSlot();

    if (!_isDisposed) {
      if (hasMoreWarmStrokes && _pendingBakeRequest == null) {
        _scheduleDebouncedIncrementalMerge(document: document);
      }
      notifyListeners();
    }
    return snapshot;
  }

  void _finishBakeSlot() {
    _clearBakingMetadata();
    _activeBakeFuture = null;
    if (_isDisposed) {
      _pendingBakeRequest = null;
      return;
    }
    final next = _pendingBakeRequest;
    _pendingBakeRequest = null;
    if (next != null && next.generation == _bakeGeneration) {
      unawaited(_runBakeRequest(next));
    }
  }

  void _cancelMutationDebounceTimer() {
    _mutationDebounceTimer?.cancel();
    _mutationDebounceTimer = null;
    _clearPendingMutationMetadata();
  }

  void _cancelIncrementalMergeTimer() {
    _incrementalMergeTimer?.cancel();
    _incrementalMergeTimer = null;
  }

  void _cancelAllTimers() {
    cancelPendingDebounce();
    _cancelMutationDebounceTimer();
    _cancelIncrementalMergeTimer();
  }

  void _clearPendingMutationMetadata() {
    _pendingMutationDocument = null;
    _pendingMutationRevision = -1;
    _pendingMutationHiddenIds = const <String>{};
    _pendingMutationDarkBackground = false;
    _pendingMutationLogicalBounds = ui.Rect.zero;
  }

  void _clearBakingMetadata() {
    _isBaking = false;
    _bakingDocument = null;
    _bakingRevision = -1;
    _bakingHiddenStrokeIds = const <String>{};
    _bakingDarkBackground = false;
    _bakingLogicalBounds = ui.Rect.zero;
    _bakingPixelWidth = 0;
    _bakingPixelHeight = 0;
  }

  void _releaseImages() {
    _highlightersImage?.dispose();
    _pensImage?.dispose();
    _highlightersImage = null;
    _pensImage = null;
    _hasSnapshot = false;
    _cachedDocument = null;
    _cachedRevision = -1;
    _cachedHiddenStrokeIds = const <String>{};
    _cachedDarkBackground = false;
    _cachedLogicalBounds = ui.Rect.zero;
    _cachedPixelWidth = 0;
    _cachedPixelHeight = 0;
    _cachedScale = 0.0;
    _bakedStrokeRefs = const <Stroke>[];
    _bakedStrokeCount = 0;
    _clearWarmTailCache();
  }

  static bool _sameStrokeIdSet(Set<String> cached, Set<String> incoming) {
    if (cached.length != incoming.length) return false;
    if (cached.isEmpty) return true;
    for (final id in incoming) {
      if (!cached.contains(id)) return false;
    }
    return true;
  }
}
