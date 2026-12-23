// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../../../core/ink_engine/ink_engine.dart';
import 'stroke_cache_models.dart';

/// Pure, stateless sizing, LOD, prefix-validation, and stroke-partitioning
/// policy for [PageStrokeCache].
///
/// Contains zero timers, mutable state, or GPU handles so every calculation
/// can be unit-tested deterministically.
final class StrokeCachePolicy {
  const StrokeCachePolicy({
    required this.maxTextureDimensionPx,
    required this.maxEffectiveScale,
    required this.zoomRebuildRatio,
    required this.maxWarmStrokes,
  });

  /// Default headroom above document stroke count before pruning [StrokePathCache].
  static const int pathCachePruneHeadroom = 32;

  final int maxTextureDimensionPx;
  final double maxEffectiveScale;
  final double zoomRebuildRatio;
  final int maxWarmStrokes;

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

  /// Computes the effective raster scale clamped by DPR, [maxEffectiveScale],
  /// and the [maxTextureDimensionPx] VRAM cap.
  double computeEffectiveRasterScale({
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

  /// Computes both target pixel dimensions and effective raster scale together.
  StrokeRasterTarget computeTarget({
    required ui.Size logicalSize,
    required double zoomScale,
    double devicePixelRatio = 1.0,
  }) {
    final size = computeTargetPixelSize(
      logicalSize: logicalSize,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final scale = computeEffectiveRasterScale(
      logicalSize: logicalSize,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    return StrokeRasterTarget(
      widthPx: size.widthPx,
      heightPx: size.heightPx,
      rasterScale: scale,
    );
  }

  /// Returns `true` if the target raster resolution differs enough from the
  /// cached (and any currently baking) dimensions to justify a debounced zoom
  /// sharpening rebuild.
  bool needsZoomRebuild({
    required int targetWidthPx,
    required int targetHeightPx,
    required double targetScale,
    required int cachedPixelWidth,
    required int cachedPixelHeight,
    required double cachedScale,
    required bool isBaking,
    required int bakingPixelWidth,
    required int bakingPixelHeight,
  }) {
    if (targetWidthPx == cachedPixelWidth &&
        targetHeightPx == cachedPixelHeight) {
      return false;
    }
    if (isBaking &&
        bakingPixelWidth == targetWidthPx &&
        bakingPixelHeight == targetHeightPx) {
      return false;
    }
    final denom = math.max(0.01, cachedScale);
    return (targetScale - cachedScale).abs() / denom >= zoomRebuildRatio;
  }

  /// Returns `true` when [warmCount] has reached the threshold that triggers an
  /// immediate incremental merge instead of waiting on the merge debounce timer.
  bool shouldFlushWarmTailImmediately(int warmCount) =>
      warmCount >= maxWarmStrokes;

  /// Returns `true` if [pathCacheLength] exceeds the document stroke count by
  /// more than [headroom] entries and should be pruned.
  static bool shouldPrunePathCache({
    required int pathCacheLength,
    required int strokeCount,
    int headroom = pathCachePruneHeadroom,
  }) => pathCacheLength > strokeCount + headroom;

  /// Checks whether [documentStrokes] preserves the exact object-identity prefix
  /// of the first [bakedStrokeCount] strokes in [bakedStrokeRefs].
  static bool hasMatchingBakedPrefix({
    required List<Stroke> documentStrokes,
    required List<Stroke> bakedStrokeRefs,
    required int bakedStrokeCount,
  }) {
    if (bakedStrokeCount < 0 ||
        documentStrokes.length < bakedStrokeCount ||
        bakedStrokeRefs.length < bakedStrokeCount) {
      return false;
    }
    for (var i = 0; i < bakedStrokeCount; i++) {
      if (!identical(documentStrokes[i], bakedStrokeRefs[i])) {
        return false;
      }
    }
    return true;
  }

  /// Scans [strokes] to determine whether Layer 2a (highlighters) and/or Layer
  /// 2b (pens) contain at least one visible (non-hidden) stroke.
  static StrokeSubLayerPresence detectVisibleSubLayers(
    List<Stroke> strokes, {
    required Set<String> hiddenStrokeIds,
  }) {
    var hasHighlighters = false;
    var hasPens = false;
    for (final stroke in strokes) {
      if (hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.style.isHighlighter) {
        hasHighlighters = true;
      } else {
        hasPens = true;
      }
      if (hasHighlighters && hasPens) break;
    }
    return StrokeSubLayerPresence(
      hasHighlighters: hasHighlighters,
      hasPens: hasPens,
    );
  }

  /// Partitions the unbaked tail slice `[startIndex, strokes.length)` into
  /// unmodifiable highlighter and pen lists, excluding [hiddenStrokeIds].
  static StrokeLayerPartition partitionTailStrokes(
    List<Stroke> strokes, {
    required int startIndex,
    required Set<String> hiddenStrokeIds,
  }) {
    final safeStart = startIndex.clamp(0, strokes.length);
    final hl = <Stroke>[];
    final pens = <Stroke>[];
    for (var i = safeStart; i < strokes.length; i++) {
      final stroke = strokes[i];
      if (hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.style.isHighlighter) {
        hl.add(stroke);
      } else {
        pens.add(stroke);
      }
    }
    return StrokeLayerPartition(
      highlighters: hl.isEmpty
          ? const <Stroke>[]
          : List<Stroke>.unmodifiable(hl),
      pens: pens.isEmpty ? const <Stroke>[] : List<Stroke>.unmodifiable(pens),
    );
  }

  /// Compares two hidden-stroke ID sets by exact membership without allocating.
  static bool sameStrokeIdSet(Set<String> cached, Set<String> incoming) {
    if (cached.length != incoming.length) return false;
    if (cached.isEmpty) return true;
    for (final id in incoming) {
      if (!cached.contains(id)) return false;
    }
    return true;
  }

  /// Returns an immutable snapshot of [ids] (or a canonical `const` empty set).
  static Set<String> freezeStrokeIdSet(Set<String> ids) =>
      ids.isEmpty ? const <String>{} : Set<String>.unmodifiable(ids);

  /// Compares a stored [StrokeRenderDescriptor] against live render inputs
  /// using exact document identity (`identical`) and set membership.
  static bool matchesDescriptor(
    StrokeRenderDescriptor? descriptor, {
    required PageInkDocument document,
    required int revision,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    if (descriptor == null) return false;
    return identical(descriptor.document, document) &&
        descriptor.revision == revision &&
        descriptor.isDarkBackground == isDarkBackground &&
        descriptor.logicalBounds == logicalBounds &&
        sameStrokeIdSet(descriptor.hiddenStrokeIds, hiddenStrokeIds);
  }
}
