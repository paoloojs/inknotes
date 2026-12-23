// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import 'stroke_cache_models.dart';
import 'stroke_cache_policy.dart';

/// Coordinates monotonic generation guards, single-slot async bake
/// serialization, and zoom/mutation/incremental-merge debounce timers for
/// [PageStrokeCache].
///
/// Guarantees that at most one GPU `Picture.toImage` bake runs at a time,
/// stale async completions from earlier generations are discarded cleanly, and
/// Layer 2a + Layer 2b painting on the same frame never double-schedule timers.
final class StrokeBakeScheduler {
  int _generation = 0;

  // Single in-flight bake serialization state.
  bool _isBaking = false;
  Future<CachedRasterImages?>? _activeBakeFuture;
  StrokeBakeRequest? _pendingBakeRequest;
  StrokeRenderDescriptor? _bakingDescriptor;
  int _bakingPixelWidth = 0;
  int _bakingPixelHeight = 0;

  // Debounce timers and pending mutation deduplication metadata.
  Timer? _zoomDebounceTimer;
  Timer? _mutationDebounceTimer;
  Timer? _incrementalMergeTimer;
  StrokeRenderDescriptor? _pendingMutationDescriptor;

  int get generation => _generation;
  bool get isBaking => _isBaking;
  int get inFlightBakeCount => _isBaking ? 1 : 0;
  int get bakingPixelWidth => _bakingPixelWidth;
  int get bakingPixelHeight => _bakingPixelHeight;
  bool get hasPendingBakeRequest => _pendingBakeRequest != null;
  bool get hasAnyTimer =>
      _zoomDebounceTimer != null ||
      _mutationDebounceTimer != null ||
      _incrementalMergeTimer != null;
  bool get hasActiveWork => _isBaking || hasAnyTimer;

  /// Advances and returns the monotonic invalidation/bake generation epoch.
  int bumpGeneration() => ++_generation;

  /// Returns `true` if [generation] matches the current epoch.
  bool isCurrentGeneration(int generation) => generation == _generation;

  /// Returns `true` if an in-flight bake already targets the exact render state.
  bool matchesBaking({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    if (!_isBaking) return false;
    return StrokeCachePolicy.matchesDescriptor(
      _bakingDescriptor,
      document: document,
      revision: document.revision,
      logicalBounds: logicalBounds,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    );
  }

  /// Returns `true` if a debounced mutation timer is already pending for the
  /// exact render state (prevents Layer 2a + Layer 2b from resetting the timer
  /// twice within one frame).
  bool matchesPendingMutation({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    if (_mutationDebounceTimer == null) return false;
    return StrokeCachePolicy.matchesDescriptor(
      _pendingMutationDescriptor,
      document: document,
      revision: document.revision,
      logicalBounds: logicalBounds,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    );
  }

  /// Marks the single in-flight bake slot active with [request] metadata.
  void beginBake(StrokeBakeRequest request, {required int revision}) {
    _isBaking = true;
    _bakingDescriptor = StrokeRenderDescriptor(
      document: request.document,
      revision: revision,
      hiddenStrokeIds: request.hiddenStrokeIds,
      isDarkBackground: request.isDarkBackground,
      logicalBounds: request.logicalBounds,
    );
    _bakingPixelWidth = request.pixelWidth;
    _bakingPixelHeight = request.pixelHeight;
  }

  /// Enqueues [request] behind an active bake or starts it immediately via
  /// [runRequest].
  void enqueueOrStart({
    required StrokeBakeRequest request,
    required bool isDisposed,
    required Future<CachedRasterImages?> Function(StrokeBakeRequest) runRequest,
  }) {
    if (isDisposed) return;
    if (_isBaking) {
      _pendingBakeRequest = request;
      return;
    }
    unawaited(runRequest(request));
  }

  /// Records [future] as the active in-flight bake future when this bake is
  /// still active (without clobbering a chained follow-up bake started on an
  /// early synchronous bailout).
  Future<CachedRasterImages?> trackActiveBake(
    Future<CachedRasterImages?> future,
  ) {
    if (_isBaking && _activeBakeFuture == null) {
      _activeBakeFuture = future;
    }
    return future;
  }

  /// Awaits the currently active bake if one is in flight.
  Future<void> awaitActiveBake() async {
    final active = _activeBakeFuture;
    if (_isBaking && active != null) {
      await active;
    }
  }

  /// Releases the active bake slot and starts any queued latest-generation
  /// [StrokeBakeRequest] if not disposed.
  void finishBakeSlot({
    required bool isDisposed,
    required Future<CachedRasterImages?> Function(StrokeBakeRequest) runRequest,
  }) {
    clearBakingMetadata();
    _activeBakeFuture = null;
    if (isDisposed) {
      _pendingBakeRequest = null;
      return;
    }
    final next = _pendingBakeRequest;
    _pendingBakeRequest = null;
    if (next != null && next.generation == _generation) {
      unawaited(runRequest(next));
    }
  }

  /// Schedules or replaces the debounced post-zoom sharpening timer.
  void scheduleZoomTimer(Duration delay, VoidCallback onFire) {
    cancelZoomTimer();
    _zoomDebounceTimer = Timer(delay, () {
      _zoomDebounceTimer = null;
      onFire();
    });
  }

  /// Schedules or replaces the debounced incompatible-mutation rebuild timer.
  void scheduleMutationTimer({
    required Duration delay,
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
    required VoidCallback onFire,
  }) {
    cancelMutationTimer();
    _pendingMutationDescriptor = StrokeRenderDescriptor(
      document: document,
      revision: document.revision,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
      logicalBounds: logicalBounds,
    );
    _mutationDebounceTimer = Timer(delay, () {
      _mutationDebounceTimer = null;
      _pendingMutationDescriptor = null;
      onFire();
    });
  }

  /// Schedules or replaces the debounced incremental-merge timer.
  void scheduleIncrementalMergeTimer(Duration delay, VoidCallback onFire) {
    cancelIncrementalMergeTimer();
    _incrementalMergeTimer = Timer(delay, () {
      _incrementalMergeTimer = null;
      onFire();
    });
  }

  /// Cancels any pending zoom-sharpening timer.
  void cancelZoomTimer() {
    _zoomDebounceTimer?.cancel();
    _zoomDebounceTimer = null;
  }

  /// Cancels any pending mutation debounce timer and clears its deduplication
  /// descriptor.
  void cancelMutationTimer() {
    _mutationDebounceTimer?.cancel();
    _mutationDebounceTimer = null;
    _pendingMutationDescriptor = null;
  }

  /// Cancels any pending incremental-merge timer.
  void cancelIncrementalMergeTimer() {
    _incrementalMergeTimer?.cancel();
    _incrementalMergeTimer = null;
  }

  /// Cancels all debounce timers.
  void cancelAllTimers() {
    cancelZoomTimer();
    cancelMutationTimer();
    cancelIncrementalMergeTimer();
  }

  /// Drops any queued follow-up bake request.
  void clearPendingBakeRequest() {
    _pendingBakeRequest = null;
  }

  /// Clears metadata describing the currently running bake.
  void clearBakingMetadata() {
    _isBaking = false;
    _bakingDescriptor = null;
    _bakingPixelWidth = 0;
    _bakingPixelHeight = 0;
  }

  /// Invalidates the current epoch, cancels all timers, drops queued requests,
  /// and clears in-flight metadata.
  void invalidate() {
    _generation++;
    cancelAllTimers();
    _pendingBakeRequest = null;
    clearBakingMetadata();
  }
}
