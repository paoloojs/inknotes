// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../stroke_path_cache.dart';
import 'stroke_bake_scheduler.dart';
import 'stroke_cache_models.dart';
import 'stroke_cache_policy.dart';
import 'stroke_layer_rasterizer.dart';
import 'stroke_raster_snapshot_store.dart';

/// Orchestrates full and incremental-merge GPU raster bakes, debounced
/// zoom/mutation/merge triggers, and rebuild counters for [PageStrokeCache].
final class StrokeBakeExecutor {
  StrokeBakeExecutor({
    required this.policy,
    required this.snapshots,
    required this.scheduler,
    required this.rasterizer,
    required this.zoomDebounce,
    required this.mutationDebounce,
    required this.incrementalMergeDebounce,
    required this.pathCache,
    required this.isDisposed,
    required this.onCacheUpdated,
  });

  final StrokeCachePolicy policy;
  final StrokeRasterSnapshotStore snapshots;
  final StrokeBakeScheduler scheduler;
  final StrokeLayerRasterizer rasterizer;
  final Duration zoomDebounce;
  final Duration mutationDebounce;
  final Duration incrementalMergeDebounce;
  final StrokePathCache? pathCache;
  final bool Function() isDisposed;
  final VoidCallback onCacheUpdated;

  double _lastZoomScale = 1.0;
  double _lastDevicePixelRatio = 1.0;

  int _rebuildCount = 0;
  int _fullBakeCount = 0;
  int _incrementalMergeCount = 0;

  int get rebuildCount => _rebuildCount;
  int get fullBakeCount => _fullBakeCount;
  int get incrementalMergeCount => _incrementalMergeCount;

  /// Records the latest viewport zoom & DPR used by debounced zoom/mutation
  /// callbacks when they fire.
  void recordViewportScale({
    required double zoomScale,
    required double devicePixelRatio,
  }) {
    _lastZoomScale = zoomScale;
    _lastDevicePixelRatio = devicePixelRatio;
  }

  /// Cancels zoom debounce during active interaction, or schedules a debounced
  /// zoom-sharpening rebuild once settled if scale delta exceeds threshold.
  void handleZoomInteraction(
    StrokeRenderQuery query, {
    required bool isViewportInteracting,
    required bool allowZoomReschedule,
  }) {
    if (!allowZoomReschedule) return;
    if (isViewportInteracting) {
      scheduler.cancelZoomTimer();
      return;
    }
    maybeScheduleZoomRebuild(query);
  }

  /// Schedules a debounced full re-bake when target resolution diverges from
  /// the cached snapshot by at least [StrokeCachePolicy.zoomRebuildRatio].
  void maybeScheduleZoomRebuild(StrokeRenderQuery query) {
    final target = policy.computeTarget(
      logicalSize: query.logicalBounds.size,
      zoomScale: query.zoomScale,
      devicePixelRatio: query.devicePixelRatio,
    );
    if (!_needsZoomRebuild(target)) return;

    final hiddenCopy = StrokeCachePolicy.freezeStrokeIdSet(
      query.hiddenStrokeIds,
    );
    scheduler.scheduleZoomTimer(zoomDebounce, () {
      if (isDisposed()) return;
      if (!identical(snapshots.cachedDocument, query.document) ||
          query.document.strokeCount == 0) {
        return;
      }
      if (!StrokeCachePolicy.sameStrokeIdSet(
            snapshots.cachedHiddenStrokeIds,
            hiddenCopy,
          ) ||
          snapshots.cachedDarkBackground != query.isDarkBackground) {
        return;
      }
      final latestTarget = policy.computeTarget(
        logicalSize: query.logicalBounds.size,
        zoomScale: _lastZoomScale,
        devicePixelRatio: _lastDevicePixelRatio,
      );
      if (!_needsZoomRebuild(latestTarget)) return;

      scheduler.cancelIncrementalMergeTimer();
      _enqueueOrStartBake(
        _buildFullBakeRequest(
          generation: scheduler.bumpGeneration(),
          query: query,
          target: latestTarget,
          hiddenStrokeIds: hiddenCopy,
        ),
      );
    });
  }

  /// Schedules a debounced full re-bake after an incompatible document mutation
  /// (e.g. rapid eraser hits) so intermediate 2048px bakes do not pile up.
  void scheduleDebouncedMutationBake(
    StrokeRenderQuery query, {
    required int generation,
  }) {
    final hiddenCopy = StrokeCachePolicy.freezeStrokeIdSet(
      query.hiddenStrokeIds,
    );
    scheduler.scheduleMutationTimer(
      delay: mutationDebounce,
      document: query.document,
      logicalBounds: query.logicalBounds,
      hiddenStrokeIds: hiddenCopy,
      isDarkBackground: query.isDarkBackground,
      onFire: () {
        if (isDisposed() || !scheduler.isCurrentGeneration(generation)) return;
        if (query.document.strokeCount == 0) return;
        final latestTarget = policy.computeTarget(
          logicalSize: query.logicalBounds.size,
          zoomScale: _lastZoomScale,
          devicePixelRatio: _lastDevicePixelRatio,
        );
        _enqueueOrStartBake(
          _buildFullBakeRequest(
            generation: generation,
            query: query,
            target: latestTarget,
            hiddenStrokeIds: hiddenCopy,
          ),
        );
      },
    );
  }

  /// Schedules a debounced incremental tail merge for newly appended strokes.
  void scheduleDebouncedIncrementalMerge({required PageInkDocument document}) {
    snapshots.scheduledMergeRevision = document.revision;
    final scheduledGeneration = scheduler.generation;
    scheduler.scheduleIncrementalMergeTimer(incrementalMergeDebounce, () {
      if (isDisposed() || !scheduler.isCurrentGeneration(scheduledGeneration)) {
        return;
      }
      if (!snapshots.hasSnapshot ||
          !identical(snapshots.cachedDocument, document)) {
        return;
      }
      if (document.strokes.length <= snapshots.bakedStrokeCount) return;

      enqueueIncrementalMerge(
        document: document,
        generation: scheduledGeneration,
      );
    });
  }

  /// Enqueues (or starts immediately) a full raster bake for [query].
  void enqueueFullBake(StrokeRenderQuery query, {required int generation}) =>
      _enqueueOrStartBake(_buildFullBakeFromQuery(query, generation));

  /// Enqueues (or starts immediately) an incremental tail merge for [document].
  void enqueueIncrementalMerge({
    required PageInkDocument document,
    required int generation,
  }) => _enqueueOrStartBake(
    _buildIncrementalMergeRequest(document: document, generation: generation),
  );

  /// Runs a full bake deterministically and awaits its completion.
  Future<CachedRasterImages?> bakeFullNow(
    StrokeRenderQuery query, {
    required int generation,
  }) => _runBakeRequest(_buildFullBakeFromQuery(query, generation));

  /// Runs an incremental merge deterministically and awaits its completion.
  Future<CachedRasterImages?> flushIncrementalMergeNow({
    required PageInkDocument document,
    required int generation,
  }) => _runBakeRequest(
    _buildIncrementalMergeRequest(document: document, generation: generation),
  );

  bool _needsZoomRebuild(StrokeRasterTarget target) => policy.needsZoomRebuild(
    targetWidthPx: target.widthPx,
    targetHeightPx: target.heightPx,
    targetScale: target.rasterScale,
    cachedPixelWidth: snapshots.cachedPixelWidth,
    cachedPixelHeight: snapshots.cachedPixelHeight,
    cachedScale: snapshots.cachedScale,
    isBaking: scheduler.isBaking,
    bakingPixelWidth: scheduler.bakingPixelWidth,
    bakingPixelHeight: scheduler.bakingPixelHeight,
  );

  StrokeBakeRequest _buildFullBakeFromQuery(
    StrokeRenderQuery query,
    int generation,
  ) => _buildFullBakeRequest(
    generation: generation,
    query: query,
    target: policy.computeTarget(
      logicalSize: query.logicalBounds.size,
      zoomScale: query.zoomScale,
      devicePixelRatio: query.devicePixelRatio,
    ),
    hiddenStrokeIds: StrokeCachePolicy.freezeStrokeIdSet(query.hiddenStrokeIds),
  );

  StrokeBakeRequest _buildFullBakeRequest({
    required int generation,
    required StrokeRenderQuery query,
    required StrokeRasterTarget target,
    required Set<String> hiddenStrokeIds,
  }) => StrokeBakeRequest(
    kind: StrokeBakeKind.full,
    generation: generation,
    document: query.document,
    revision: query.document.revision,
    logicalBounds: query.logicalBounds,
    pixelWidth: target.widthPx,
    pixelHeight: target.heightPx,
    rasterScale: target.rasterScale,
    hiddenStrokeIds: hiddenStrokeIds,
    isDarkBackground: query.isDarkBackground,
  );

  StrokeBakeRequest _buildIncrementalMergeRequest({
    required PageInkDocument document,
    required int generation,
  }) => StrokeBakeRequest(
    kind: StrokeBakeKind.incrementalMerge,
    generation: generation,
    document: document,
    revision: document.revision,
    logicalBounds: snapshots.cachedLogicalBounds,
    pixelWidth: snapshots.cachedPixelWidth,
    pixelHeight: snapshots.cachedPixelHeight,
    rasterScale: snapshots.cachedScale,
    hiddenStrokeIds: snapshots.cachedHiddenStrokeIds,
    isDarkBackground: snapshots.cachedDarkBackground,
  );

  void _enqueueOrStartBake(StrokeBakeRequest request) =>
      scheduler.enqueueOrStart(
        request: request,
        isDisposed: isDisposed(),
        runRequest: _runBakeRequest,
      );

  Future<CachedRasterImages?> _runBakeRequest(StrokeBakeRequest request) {
    final token = scheduler.acquireBakeSlot();
    final future = request.kind == StrokeBakeKind.incrementalMerge
        ? _executeIncrementalMerge(request, bakeToken: token)
        : _executeFullBake(request, bakeToken: token);
    return scheduler.trackActiveBake(future, token: token);
  }

  Future<CachedRasterImages?> _executeFullBake(
    StrokeBakeRequest request, {
    required int bakeToken,
  }) async {
    try {
      final document = request.document;
      final revision = document.revision;
      final strokesSnapshot = List<Stroke>.of(document.strokes);

      scheduler.beginBake(request, revision: revision);

      final result = await rasterizer.bakeFull(
        strokesSnapshot: strokesSnapshot,
        logicalBounds: request.logicalBounds,
        pixelWidth: request.pixelWidth,
        pixelHeight: request.pixelHeight,
        hiddenStrokeIds: request.hiddenStrokeIds,
        isDarkBackground: request.isDarkBackground,
        pathCache: pathCache,
      );
      if (result == null) return null;

      if (isDisposed() || !scheduler.isCurrentGeneration(request.generation)) {
        result.dispose();
        return null;
      }

      snapshots.commitFullBake(
        request: request,
        revision: revision,
        strokesSnapshot: strokesSnapshot,
        result: result,
      );
      _fullBakeCount++;
      _rebuildCount++;

      final snapshot = snapshots.buildSnapshot(isDisposed: isDisposed());
      _finishBakeSlot(bakeToken);
      if (!isDisposed()) onCacheUpdated();
      return snapshot;
    } finally {
      _finishBakeSlot(bakeToken);
    }
  }

  Future<CachedRasterImages?> _executeIncrementalMerge(
    StrokeBakeRequest request, {
    required int bakeToken,
  }) async {
    try {
      final document = request.document;
      if (isDisposed() ||
          !scheduler.isCurrentGeneration(request.generation) ||
          !snapshots.canIncrementalAppend(
            document: document,
            logicalBounds: request.logicalBounds,
            hiddenStrokeIds: request.hiddenStrokeIds,
            isDarkBackground: request.isDarkBackground,
          )) {
        return null;
      }

      // Re-read live post-full-bake snapshot dimensions (never reuse stale
      // pre-zoom dimensions captured when the merge was originally enqueued).
      if (!snapshots.hasConsistentBaseDimensions) {
        final fallbackQuery = StrokeRenderQuery(
          document: document,
          logicalBounds: snapshots.cachedLogicalBounds,
          zoomScale: _lastZoomScale,
          devicePixelRatio: _lastDevicePixelRatio,
          hiddenStrokeIds: snapshots.cachedHiddenStrokeIds,
          isDarkBackground: snapshots.cachedDarkBackground,
        );
        final fallbackGen = scheduler.bumpGeneration();
        _finishBakeSlot(bakeToken);
        enqueueFullBake(fallbackQuery, generation: fallbackGen);
        return null;
      }

      final strokes = document.strokes;
      if (strokes.length <= snapshots.bakedStrokeCount) {
        snapshots.syncRevisionToBakedPrefix(document.revision);
        return snapshots.buildSnapshot(isDisposed: isDisposed());
      }

      final revision = document.revision;
      final newBakedRefs = List<Stroke>.of(strokes);
      final partition = StrokeCachePolicy.partitionTailStrokes(
        newBakedRefs,
        startIndex: snapshots.bakedStrokeCount,
        hiddenStrokeIds: request.hiddenStrokeIds,
      );

      if (partition.isEmpty) {
        snapshots.advanceBakedRefsWithoutImageChange(
          bakedRefs: newBakedRefs,
          revision: revision,
        );
        return snapshots.buildSnapshot(isDisposed: isDisposed());
      }

      final liveRequest = _buildIncrementalMergeRequest(
        document: document,
        generation: request.generation,
      );
      scheduler.beginBake(liveRequest, revision: revision);

      final result = await rasterizer.bakeIncrementalMerge(
        baseHighlightersImage: snapshots.highlightersImage,
        basePensImage: snapshots.pensImage,
        mergeHighlighters: partition.highlighters,
        mergePens: partition.pens,
        logicalBounds: liveRequest.logicalBounds,
        pixelWidth: liveRequest.pixelWidth,
        pixelHeight: liveRequest.pixelHeight,
        isDarkBackground: liveRequest.isDarkBackground,
        pathCache: pathCache,
      );
      if (result == null) return null;

      if (isDisposed() ||
          !scheduler.isCurrentGeneration(request.generation) ||
          !snapshots.hasSnapshot ||
          !StrokeCachePolicy.hasMatchingBakedPrefix(
            documentStrokes: document.strokes,
            bakedStrokeRefs: newBakedRefs,
            bakedStrokeCount: newBakedRefs.length,
          )) {
        result.dispose();
        snapshots.scheduledMergeRevision = -1;
        return null;
      }

      snapshots.commitIncrementalMerge(
        revision: revision,
        newBakedRefs: newBakedRefs,
        result: result,
      );
      _incrementalMergeCount++;
      _rebuildCount++;

      final snapshot = snapshots.buildSnapshot(isDisposed: isDisposed());
      final hasMoreWarmStrokes =
          document.strokes.length > snapshots.bakedStrokeCount;
      _finishBakeSlot(bakeToken);

      if (!isDisposed()) {
        if (hasMoreWarmStrokes && !scheduler.hasPendingBakeRequest) {
          scheduleDebouncedIncrementalMerge(document: document);
        }
        onCacheUpdated();
      }
      return snapshot;
    } finally {
      _finishBakeSlot(bakeToken);
    }
  }

  void _finishBakeSlot(int token) => scheduler.finishBakeSlot(
    token: token,
    isDisposed: isDisposed(),
    runRequest: _runBakeRequest,
  );
}
