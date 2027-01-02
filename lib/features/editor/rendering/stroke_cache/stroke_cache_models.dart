// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import '../../../../core/ink_engine/ink_engine.dart';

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

/// Strategy used by a scheduled rasterization job.
enum StrokeBakeKind {
  /// Re-rasterizes the full committed stroke list into fresh sub-layer textures.
  full,

  /// Blits existing sub-layer textures and draws only newly appended tail strokes.
  incrementalMerge,
}

/// Immutable job specification passed to the async rasterization pipeline.
final class StrokeBakeRequest {
  StrokeBakeRequest({
    required this.kind,
    required this.generation,
    required this.document,
    int? revision,
    required this.logicalBounds,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.rasterScale,
    required this.hiddenStrokeIds,
    required this.isDarkBackground,
  }) : revision = revision ?? document.revision;

  final StrokeBakeKind kind;
  final int generation;
  final PageInkDocument document;
  final int revision;
  final ui.Rect logicalBounds;
  final int pixelWidth;
  final int pixelHeight;
  final double rasterScale;
  final Set<String> hiddenStrokeIds;
  final bool isDarkBackground;
}

/// Immutable lookup/bake input bundling the live render context passed from
/// [PageStrokeCache] to its internal collaborators.
final class StrokeRenderQuery {
  const StrokeRenderQuery({
    required this.document,
    required this.logicalBounds,
    required this.zoomScale,
    required this.devicePixelRatio,
    required this.hiddenStrokeIds,
    required this.isDarkBackground,
  });

  final PageInkDocument document;
  final ui.Rect logicalBounds;
  final double zoomScale;
  final double devicePixelRatio;
  final Set<String> hiddenStrokeIds;
  final bool isDarkBackground;
}

/// Rendering context descriptor used to match document identity, revision,
/// bounds, dark mode, and hidden stroke sets across cached, in-flight, and
/// debounced mutation states.
final class StrokeRenderDescriptor {
  const StrokeRenderDescriptor({
    required this.document,
    required this.revision,
    required this.hiddenStrokeIds,
    required this.isDarkBackground,
    required this.logicalBounds,
  });

  final PageInkDocument document;
  final int revision;
  final Set<String> hiddenStrokeIds;
  final bool isDarkBackground;
  final ui.Rect logicalBounds;
}

/// GPU rasterization output produced by [StrokeLayerRasterizer] before it is
/// committed to [StrokeRasterSnapshotStore] (or safely disposed if invalidated
/// while in flight).
final class StrokeLayerRasterResult {
  const StrokeLayerRasterResult({this.highlightersImage, this.pensImage});

  final ui.Image? highlightersImage;
  final ui.Image? pensImage;

  /// Disposes any materialized GPU textures owned by this uncommitted result.
  void dispose() {
    highlightersImage?.dispose();
    pensImage?.dispose();
  }
}

/// Result of computing target raster dimensions and effective scale.
final class StrokeRasterTarget {
  const StrokeRasterTarget({
    required this.widthPx,
    required this.heightPx,
    required this.rasterScale,
  });

  final int widthPx;
  final int heightPx;
  final double rasterScale;
}

/// Partition of a stroke slice into Layer 2a (highlighters) and Layer 2b (pens).
final class StrokeLayerPartition {
  const StrokeLayerPartition({required this.highlighters, required this.pens});

  final List<Stroke> highlighters;
  final List<Stroke> pens;

  bool get isEmpty => highlighters.isEmpty && pens.isEmpty;
}

/// Presence flags indicating which sub-layers contain at least one visible stroke.
final class StrokeSubLayerPresence {
  const StrokeSubLayerPresence({
    required this.hasHighlighters,
    required this.hasPens,
  });

  final bool hasHighlighters;
  final bool hasPens;
}
