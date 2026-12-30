// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../core/ink_engine/ink_engine.dart';
import 'stroke_cache/stroke_bake_executor.dart';
import 'stroke_cache/stroke_bake_scheduler.dart';
import 'stroke_cache/stroke_cache_models.dart';
import 'stroke_cache/stroke_cache_policy.dart';
import 'stroke_cache/stroke_layer_rasterizer.dart';
import 'stroke_cache/stroke_raster_snapshot_store.dart';
import 'stroke_path_cache.dart';

export 'stroke_cache/stroke_cache_models.dart' show CachedRasterImages;

/// Resolution-aware asynchronous GPU raster cache (`ui.Image`) for a page's
/// committed vector ink strokes.
///
/// Thin public facade coordinating focused collaborators under
/// `lib/features/editor/rendering/stroke_cache/`:
/// - [StrokeCachePolicy] for pure resolution capping, LOD thresholds, and tail
///   partitioning.
/// - [StrokeRasterSnapshotStore] for deterministic `ui.Image` ownership and
///   warm-tail caching.
/// - [StrokeBakeScheduler] for monotonic generation guards, 1-in-flight bake
///   serialization, and zoom/mutation/incremental-merge debounce timers.
/// - [StrokeLayerRasterizer] for `PictureRecorder` → `ui.Image` rasterization.
/// - [StrokeBakeExecutor] for full and incremental-merge bake execution and
///   debounced scheduling orchestration.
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
    @visibleForTesting StrokeLayerRasterizer? rasterizer,
  }) : _policy = StrokeCachePolicy(
         maxTextureDimensionPx: maxTextureDimensionPx,
         maxEffectiveScale: maxEffectiveScale,
         zoomRebuildRatio: zoomRebuildRatio,
         maxWarmStrokes: maxWarmStrokes,
       ) {
    _executor = StrokeBakeExecutor(
      policy: _policy,
      snapshots: _snapshots,
      scheduler: _scheduler,
      rasterizer: rasterizer ?? const StrokeLayerRasterizer(),
      zoomDebounce: zoomDebounce,
      mutationDebounce: mutationDebounce,
      incrementalMergeDebounce: incrementalMergeDebounce,
      pathCache: pathCache,
      isDisposed: () => _isDisposed,
      onCacheUpdated: notifyListeners,
    );
  }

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

  final StrokeCachePolicy _policy;
  final StrokeRasterSnapshotStore _snapshots = StrokeRasterSnapshotStore();
  final StrokeBakeScheduler _scheduler = StrokeBakeScheduler();
  late final StrokeBakeExecutor _executor;

  // Last-seen document identity used to distinguish initial page load (bake
  // immediately) from subsequent mutations/deletions (debounce 120ms).
  PageInkDocument? _lastSeenDocument;
  bool _isDisposed = false;

  int get rebuildCount => _executor.rebuildCount;
  int get fullBakeCount => _executor.fullBakeCount;
  int get incrementalMergeCount => _executor.incrementalMergeCount;
  int get inFlightBakeCount => _scheduler.inFlightBakeCount;
  int get bakedStrokeCount => _snapshots.bakedStrokeCount;
  bool get hasCachedImages => _snapshots.hasCachedImages;
  bool get isDisposed => _isDisposed;
  int get cachedPixelWidth => _snapshots.cachedPixelWidth;
  int get cachedPixelHeight => _snapshots.cachedPixelHeight;

  CachedRasterImages? get currentSnapshot =>
      _snapshots.buildSnapshot(isDisposed: _isDisposed);

  /// Computes target texture pixel dimensions for [logicalSize] at [zoomScale]
  /// and [devicePixelRatio], preserving aspect ratio while capping the longest
  /// side at [maxTextureDimensionPx].
  ({int widthPx, int heightPx}) computeTargetPixelSize({
    required ui.Size logicalSize,
    required double zoomScale,
    double devicePixelRatio = 1.0,
  }) => _policy.computeTargetPixelSize(
    logicalSize: logicalSize,
    zoomScale: zoomScale,
    devicePixelRatio: devicePixelRatio,
  );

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
      _executor.recordViewportScale(
        zoomScale: zoomScale,
        devicePixelRatio: devicePixelRatio,
      );
    }

    if (document.strokeCount == 0) {
      _lastSeenDocument = document;
      if (_snapshots.hasSnapshot || _scheduler.hasActiveWork) {
        invalidate();
      }
      return null;
    }

    final query = StrokeRenderQuery(
      document: document,
      logicalBounds: logicalBounds,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    );

    if (_snapshots.matchesExact(
      document: document,
      logicalBounds: logicalBounds,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    )) {
      _lastSeenDocument = document;
      _executor.handleZoomInteraction(
        query,
        isViewportInteracting: isViewportInteracting,
        allowZoomReschedule: allowZoomReschedule,
      );
      return currentSnapshot;
    }

    final useIncremental = allowIncrementalAppend ?? enableIncrementalAppend;
    if (useIncremental &&
        _snapshots.canIncrementalAppend(
          document: document,
          logicalBounds: logicalBounds,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        )) {
      return _serveIncrementalTail(
        query,
        isViewportInteracting: isViewportInteracting,
        allowZoomReschedule: allowZoomReschedule,
      );
    }

    if (_scheduler.matchesBaking(
      document: document,
      logicalBounds: logicalBounds,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    )) {
      _lastSeenDocument = document;
      return null;
    }

    if (_scheduler.matchesPendingMutation(
      document: document,
      logicalBounds: logicalBounds,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    )) {
      _lastSeenDocument = document;
      return null;
    }

    // Document state changed incompatibly (removal, undo, theme toggle,
    // hiddenStrokeIds change, bounds change, or first open of a page).
    final isSameDocStateChange = identical(_lastSeenDocument, document);
    _lastSeenDocument = document;

    cancelPendingDebounce();
    _scheduler.cancelIncrementalMergeTimer();
    final generation = _scheduler.bumpGeneration();
    _snapshots.releaseImages();

    if (isSameDocStateChange && mutationDebounce > Duration.zero) {
      _executor.scheduleDebouncedMutationBake(query, generation: generation);
      return null;
    }

    _scheduler.cancelMutationTimer();
    _executor.enqueueFullBake(query, generation: generation);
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
    _executor.recordViewportScale(
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );

    if (isViewportInteracting) {
      cancelPendingDebounce();
      return;
    }

    final doc = _snapshots.cachedDocument;
    if (!_snapshots.hasSnapshot || doc == null || doc.strokeCount == 0) {
      return;
    }
    final bounds = _snapshots.cachedLogicalBounds;
    if (bounds.width <= 0 || bounds.height <= 0) {
      return;
    }

    _executor.maybeScheduleZoomRebuild(
      StrokeRenderQuery(
        document: doc,
        logicalBounds: bounds,
        zoomScale: zoomScale,
        devicePixelRatio: devicePixelRatio,
        hiddenStrokeIds: _snapshots.cachedHiddenStrokeIds,
        isDarkBackground: _snapshots.cachedDarkBackground,
      ),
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
    _executor.recordViewportScale(
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    _lastSeenDocument = document;
    _scheduler.cancelAllTimers();
    _scheduler.clearPendingBakeRequest();

    if (document.strokeCount == 0) {
      invalidate();
      return null;
    }

    final generation = _scheduler.bumpGeneration();
    await _scheduler.awaitActiveBake();
    if (_isDisposed || !_scheduler.isCurrentGeneration(generation)) {
      return null;
    }

    return _executor.bakeFullNow(
      StrokeRenderQuery(
        document: document,
        logicalBounds: logicalBounds,
        zoomScale: zoomScale,
        devicePixelRatio: devicePixelRatio,
        hiddenStrokeIds: hiddenStrokeIds,
        isDarkBackground: isDarkBackground,
      ),
      generation: generation,
    );
  }

  /// Deterministically flushes any pending warm strokes into the cached raster
  /// images via an incremental merge (primarily for unit tests).
  Future<CachedRasterImages?> flushIncrementalMergeNow({
    required PageInkDocument document,
  }) async {
    if (_isDisposed ||
        !_snapshots.hasSnapshot ||
        !identical(_snapshots.cachedDocument, document)) {
      return null;
    }
    _scheduler.cancelIncrementalMergeTimer();
    await _scheduler.awaitActiveBake();
    if (_isDisposed ||
        !_snapshots.hasSnapshot ||
        !identical(_snapshots.cachedDocument, document)) {
      return null;
    }
    return _executor.flushIncrementalMergeNow(
      document: document,
      generation: _scheduler.generation,
    );
  }

  /// Cancels any pending zoom-sharpening debounce timer without discarding
  /// already cached GPU textures.
  void cancelPendingDebounce() => _scheduler.cancelZoomTimer();

  /// Invalidates cached GPU textures and drops any in-flight `toImage` bakes.
  void invalidate() {
    _scheduler.invalidate();
    _snapshots.releaseImages();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    invalidate();
    super.dispose();
  }

  CachedRasterImages? _serveIncrementalTail(
    StrokeRenderQuery query, {
    required bool isViewportInteracting,
    required bool allowZoomReschedule,
  }) {
    final document = query.document;
    _lastSeenDocument = document;
    final warmCount = document.strokes.length - _snapshots.bakedStrokeCount;

    if (warmCount == 0) {
      // E.g. undid back to exact baked prefix.
      _snapshots.syncRevisionToBakedPrefix(document.revision);
      _scheduler.cancelIncrementalMergeTimer();
      if (!isViewportInteracting && allowZoomReschedule) {
        _executor.maybeScheduleZoomRebuild(query);
      }
      return currentSnapshot;
    }

    _snapshots.refreshWarmTail(
      document: document,
      hiddenStrokeIds: query.hiddenStrokeIds,
    );

    if (_policy.shouldFlushWarmTailImmediately(warmCount)) {
      _scheduler.cancelIncrementalMergeTimer();
      if (_snapshots.scheduledMergeRevision != document.revision) {
        _snapshots.scheduledMergeRevision = document.revision;
        _executor.enqueueIncrementalMerge(
          document: document,
          generation: _scheduler.generation,
        );
      }
    } else if (_snapshots.scheduledMergeRevision != document.revision) {
      _executor.scheduleDebouncedIncrementalMerge(document: document);
    }

    _executor.handleZoomInteraction(
      query,
      isViewportInteracting: isViewportInteracting,
      allowZoomReschedule: allowZoomReschedule,
    );

    return _snapshots.buildSnapshot(
      isDisposed: _isDisposed,
      includeWarmStrokes: true,
    );
  }
}
