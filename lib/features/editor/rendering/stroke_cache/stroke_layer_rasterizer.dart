// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/logging/local_log_service.dart';
import '../stroke_path_cache.dart';
import '../stroke_renderer.dart';
import 'stroke_cache_models.dart';
import 'stroke_cache_policy.dart';

/// Asynchronous GPU rasterizer turning committed vector strokes into offscreen
/// [ui.Image] textures via [ui.PictureRecorder].
///
/// Enforces deterministic cleanup of all transient [ui.Picture] objects,
/// cloned base [ui.Image] handles, and partially materialized textures if
/// `Picture.toImage` throws.
class StrokeLayerRasterizer {
  const StrokeLayerRasterizer();

  /// Rasterizes a full [strokesSnapshot] into optional highlighter (Layer 2a)
  /// and pen (Layer 2b) GPU textures.
  ///
  /// Returns `null` if GPU rasterization fails so the caller can fall back
  /// seamlessly to vector [PageInkCache] rendering.
  Future<StrokeLayerRasterResult?> bakeFull({
    required List<Stroke> strokesSnapshot,
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
    StrokePathCache? pathCache,
  }) async {
    final presence = StrokeCachePolicy.detectVisibleSubLayers(
      strokesSnapshot,
      hiddenStrokeIds: hiddenStrokeIds,
    );

    if (pathCache != null &&
        StrokeCachePolicy.shouldPrunePathCache(
          pathCacheLength: pathCache.length,
          strokeCount: strokesSnapshot.length,
        )) {
      pathCache.pruneToIds(<String>{for (final s in strokesSnapshot) s.id});
    }

    ui.Picture? hlPicture;
    ui.Picture? penPicture;
    ui.Image? hlImage;
    ui.Image? penImage;

    try {
      if (presence.hasHighlighters) {
        hlPicture = _recordSubLayer(
          logicalBounds: logicalBounds,
          pixelWidth: pixelWidth,
          pixelHeight: pixelHeight,
          drawStrokes: (canvas) => StrokeRenderer.drawHighlighters(
            canvas,
            strokesSnapshot,
            hiddenStrokeIds: hiddenStrokeIds,
            isDarkBackground: isDarkBackground,
            pathCache: pathCache,
            clipBounds: logicalBounds,
          ),
        );
      }

      if (presence.hasPens) {
        penPicture = _recordSubLayer(
          logicalBounds: logicalBounds,
          pixelWidth: pixelWidth,
          pixelHeight: pixelHeight,
          drawStrokes: (canvas) => StrokeRenderer.drawPenStrokes(
            canvas,
            strokesSnapshot,
            hiddenStrokeIds: hiddenStrokeIds,
            isDarkBackground: isDarkBackground,
            pathCache: pathCache,
          ),
        );
      }

      if (hlPicture != null) {
        hlImage = await hlPicture.toImage(pixelWidth, pixelHeight);
      }
      if (penPicture != null) {
        penImage = await penPicture.toImage(pixelWidth, pixelHeight);
      }
    } on Object catch (error, stackTrace) {
      // Fall back cleanly to vector rendering if GPU texture allocation fails
      // (e.g., lost graphics context, VRAM pressure, or engine teardown).
      LocalLogService.instance.recordError(
        error,
        stackTrace,
        context: 'StrokeLayerRasterizer.bakeFull',
      );
      hlImage?.dispose();
      penImage?.dispose();
      return null;
    } finally {
      hlPicture?.dispose();
      penPicture?.dispose();
    }

    return StrokeLayerRasterResult(
      highlightersImage: hlImage,
      pensImage: penImage,
    );
  }

  /// Blits existing sub-layer textures and draws only newly appended tail
  /// strokes ([mergeHighlighters] and/or [mergePens]).
  ///
  /// Clones base [ui.Image] handles synchronously before awaiting `toImage` so
  /// concurrent cache invalidation/disposal can never invalidate a texture
  /// while Skia/Impeller is reading from it.
  Future<StrokeLayerRasterResult?> bakeIncrementalMerge({
    required ui.Image? baseHighlightersImage,
    required ui.Image? basePensImage,
    required List<Stroke> mergeHighlighters,
    required List<Stroke> mergePens,
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    required bool isDarkBackground,
    StrokePathCache? pathCache,
  }) async {
    if (pixelWidth <= 0 || pixelHeight <= 0) return null;
    if ((baseHighlightersImage != null &&
            (baseHighlightersImage.width != pixelWidth ||
                baseHighlightersImage.height != pixelHeight)) ||
        (basePensImage != null &&
            (basePensImage.width != pixelWidth ||
                basePensImage.height != pixelHeight))) {
      return null;
    }

    ui.Image? baseHlClone;
    ui.Image? basePenClone;
    ui.Picture? hlPicture;
    ui.Picture? penPicture;
    ui.Image? newHlImage;
    ui.Image? newPenImage;

    try {
      if (mergeHighlighters.isNotEmpty) {
        if (baseHighlightersImage != null) {
          baseHlClone = baseHighlightersImage.clone();
        }
        hlPicture = _recordSubLayer(
          logicalBounds: logicalBounds,
          pixelWidth: pixelWidth,
          pixelHeight: pixelHeight,
          baseImage: baseHlClone,
          drawStrokes: (canvas) => StrokeRenderer.drawHighlighters(
            canvas,
            mergeHighlighters,
            isDarkBackground: isDarkBackground,
            pathCache: pathCache,
            clipBounds: logicalBounds,
          ),
        );
      }

      if (mergePens.isNotEmpty) {
        if (basePensImage != null) {
          basePenClone = basePensImage.clone();
        }
        penPicture = _recordSubLayer(
          logicalBounds: logicalBounds,
          pixelWidth: pixelWidth,
          pixelHeight: pixelHeight,
          baseImage: basePenClone,
          drawStrokes: (canvas) => StrokeRenderer.drawPenStrokes(
            canvas,
            mergePens,
            isDarkBackground: isDarkBackground,
            pathCache: pathCache,
          ),
        );
      }

      if (hlPicture != null) {
        newHlImage = await hlPicture.toImage(pixelWidth, pixelHeight);
      }
      if (penPicture != null) {
        newPenImage = await penPicture.toImage(pixelWidth, pixelHeight);
      }
    } on Object catch (error, stackTrace) {
      // Fall back cleanly to vector/warm-tail rendering if GPU texture merge fails.
      LocalLogService.instance.recordError(
        error,
        stackTrace,
        context: 'StrokeLayerRasterizer.bakeIncrementalMerge',
      );
      newHlImage?.dispose();
      newPenImage?.dispose();
      return null;
    } finally {
      hlPicture?.dispose();
      penPicture?.dispose();
      baseHlClone?.dispose();
      basePenClone?.dispose();
    }

    return StrokeLayerRasterResult(
      highlightersImage: newHlImage,
      pensImage: newPenImage,
    );
  }

  static ui.Picture _recordSubLayer({
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    ui.Image? baseImage,
    required void Function(ui.Canvas canvas) drawStrokes,
  }) {
    final sx = pixelWidth / logicalBounds.width;
    final sy = pixelHeight / logicalBounds.height;
    final cullRect = ui.Rect.fromLTWH(
      0,
      0,
      pixelWidth.toDouble(),
      pixelHeight.toDouble(),
    );

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, cullRect);
    if (baseImage != null) {
      canvas.drawImage(
        baseImage,
        ui.Offset.zero,
        ui.Paint()
          ..blendMode = ui.BlendMode.src
          ..filterQuality = ui.FilterQuality.none,
      );
    }
    canvas.scale(sx, sy);
    canvas.translate(-logicalBounds.left, -logicalBounds.top);
    drawStrokes(canvas);
    return recorder.endRecording();
  }
}
