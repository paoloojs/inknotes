import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../rendering/stroke_renderer.dart';

/// Immutable snapshot of GPU-backed raster textures for a page's committed ink
/// layers, separated into highlighters (Layer 2a) and opaque pen/pencil strokes
/// (Layer 2b) so optical ordering stays intact with zero wasted VRAM for empty
/// sub-layers.
final class CachedRasterImages {
  const CachedRasterImages({
    required this.logicalBounds,
    this.highlightersImage,
    this.pensImage,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.rasterScale,
  });

  final ui.Rect logicalBounds;
  final ui.Image? highlightersImage;
  final ui.Image? pensImage;
  final int pixelWidth;
  final int pixelHeight;
  final double rasterScale;

  bool get hasAnyImage => highlightersImage != null || pensImage != null;
}

/// Resolution-aware asynchronous GPU raster cache (`ui.Image`) for a page's
/// committed vector ink strokes.
///
/// Design invariants:
/// - **O(1) zoom/pan cost:** while the viewport is actively interacting
///   (pinch-zoom, pan, fling), existing textures are drawn scaled on the GPU
///   without triggering re-rasterization or widget rebuilds.
/// - **Debounced post-zoom sharpening:** once interaction settles and zoom
///   changed by at least [zoomRebuildRatio] (`20%`), a debounced ([zoomDebounce])
///   background `Picture.toImage` bake refreshes textures while keeping the
///   previous texture visible (zero flicker).
/// - **Strict VRAM cap:** texture dimensions are aspect-ratio-clamped so
///   `max(widthPx, heightPx) <= maxTextureDimensionPx` (`2048px` default) even
///   at `300%–500%` zoom.
/// - **Immediate document invalidation:** revision, visibility, theme, or page
///   bounds changes immediately release stale `ui.Image`s and kick off a fresh
///   async bake while callers seamlessly fall back to `PageInkCache` vectors
///   for that single frame.
final class PageStrokeCache extends ChangeNotifier {
  PageStrokeCache({
    this.maxTextureDimensionPx = defaultMaxTextureDimensionPx,
    this.maxEffectiveScale = defaultMaxEffectiveScale,
    this.zoomDebounce = defaultZoomDebounce,
    this.zoomRebuildRatio = defaultZoomRebuildRatio,
  });

  static const int defaultMaxTextureDimensionPx = 2048;
  static const double defaultMaxEffectiveScale = 2.5;
  static const Duration defaultZoomDebounce = Duration(milliseconds: 150);
  static const double defaultZoomRebuildRatio = 0.20;

  final int maxTextureDimensionPx;
  final double maxEffectiveScale;
  final Duration zoomDebounce;
  final double zoomRebuildRatio;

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

  // In-flight bake metadata prevents Layer 2a + Layer 2b from double-triggering
  // redundant bakes on the same frame.
  bool _isBaking = false;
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
  bool _isDisposed = false;
  Timer? _zoomDebounceTimer;

  int get rebuildCount => _rebuildCount;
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
  /// or `null` while an immediate async bake completes (allowing callers to
  /// draw via vector fallback with zero flicker).
  CachedRasterImages? obtainOrSchedule({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required double zoomScale,
    double devicePixelRatio = 1.0,
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    bool isViewportInteracting = false,
  }) {
    if (_isDisposed || logicalBounds.width <= 0 || logicalBounds.height <= 0) {
      return null;
    }

    _lastZoomScale = zoomScale;
    _lastDevicePixelRatio = devicePixelRatio;

    if (document.strokeCount == 0) {
      if (_hasSnapshot || _isBaking || _zoomDebounceTimer != null) {
        invalidate();
      }
      return null;
    }

    final matchesCached = _hasSnapshot &&
        identical(_cachedDocument, document) &&
        _cachedRevision == document.revision &&
        _cachedDarkBackground == isDarkBackground &&
        _cachedLogicalBounds == logicalBounds &&
        _sameStrokeIdSet(_cachedHiddenStrokeIds, hiddenStrokeIds);

    final matchesBaking = _isBaking &&
        identical(_bakingDocument, document) &&
        _bakingRevision == document.revision &&
        _bakingDarkBackground == isDarkBackground &&
        _bakingLogicalBounds == logicalBounds &&
        _sameStrokeIdSet(_bakingHiddenStrokeIds, hiddenStrokeIds);

    final documentDirty = !matchesCached && !matchesBaking;

    if (documentDirty) {
      cancelPendingDebounce();
      final generation = ++_bakeGeneration;
      _releaseImages();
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
      unawaited(
        _startBake(
          generation: generation,
          document: document,
          logicalBounds: logicalBounds,
          pixelWidth: target.widthPx,
          pixelHeight: target.heightPx,
          rasterScale: targetScale,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        ),
      );
      return null;
    }

    if (!matchesCached) {
      return null;
    }

    if (isViewportInteracting) {
      cancelPendingDebounce();
      return currentSnapshot;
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

    return currentSnapshot;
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

    final target = computeTargetPixelSize(
      logicalSize: _cachedLogicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );
    final targetScale = _computeEffectiveRasterScale(
      logicalSize: _cachedLogicalBounds.size,
      zoomScale: zoomScale,
      devicePixelRatio: devicePixelRatio,
    );

    if (_needsZoomRebuild(
      targetWidthPx: target.widthPx,
      targetHeightPx: target.heightPx,
      targetScale: targetScale,
    )) {
      _scheduleDebouncedZoomBake(
        document: doc,
        logicalBounds: _cachedLogicalBounds,
        hiddenStrokeIds: _cachedHiddenStrokeIds,
        isDarkBackground: _cachedDarkBackground,
      );
    }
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
    cancelPendingDebounce();

    if (document.strokeCount == 0) {
      invalidate();
      return null;
    }

    final generation = ++_bakeGeneration;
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
    return _startBake(
      generation: generation,
      document: document,
      logicalBounds: logicalBounds,
      pixelWidth: target.widthPx,
      pixelHeight: target.heightPx,
      rasterScale: targetScale,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    );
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
    cancelPendingDebounce();
    _clearBakingState();
    _releaseImages();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    invalidate();
    super.dispose();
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
    final scheduledRevision = document.revision;
    _zoomDebounceTimer = Timer(zoomDebounce, () {
      _zoomDebounceTimer = null;
      if (_isDisposed) return;
      if (!identical(_cachedDocument, document) ||
          document.revision != scheduledRevision ||
          document.strokeCount == 0) {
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
      final generation = ++_bakeGeneration;
      unawaited(
        _startBake(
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

  Future<CachedRasterImages?> _startBake({
    required int generation,
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    required double rasterScale,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    final hiddenCopy = hiddenStrokeIds.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(hiddenStrokeIds);
    final revision = document.revision;

    _isBaking = true;
    _bakingDocument = document;
    _bakingRevision = revision;
    _bakingHiddenStrokeIds = hiddenCopy;
    _bakingDarkBackground = isDarkBackground;
    _bakingLogicalBounds = logicalBounds;
    _bakingPixelWidth = pixelWidth;
    _bakingPixelHeight = pixelHeight;

    return _bakeAsync(
      generation: generation,
      document: document,
      revision: revision,
      logicalBounds: logicalBounds,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
      rasterScale: rasterScale,
      hiddenStrokeIds: hiddenCopy,
      isDarkBackground: isDarkBackground,
    );
  }

  Future<CachedRasterImages?> _bakeAsync({
    required int generation,
    required PageInkDocument document,
    required int revision,
    required ui.Rect logicalBounds,
    required int pixelWidth,
    required int pixelHeight,
    required double rasterScale,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) async {
    var hasHighlighters = false;
    var hasPens = false;
    for (final stroke in document.strokes) {
      if (hiddenStrokeIds.contains(stroke.id)) continue;
      if (stroke.style.isHighlighter) {
        hasHighlighters = true;
      } else {
        hasPens = true;
      }
      if (hasHighlighters && hasPens) break;
    }

    ui.Picture? hlPicture;
    ui.Picture? penPicture;
    ui.Image? hlImage;
    ui.Image? penImage;

    try {
      final sx = pixelWidth / logicalBounds.width;
      final sy = pixelHeight / logicalBounds.height;
      final cullRect = ui.Rect.fromLTWH(
        0,
        0,
        pixelWidth.toDouble(),
        pixelHeight.toDouble(),
      );

      if (hasHighlighters) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, cullRect);
        canvas.scale(sx, sy);
        canvas.translate(-logicalBounds.left, -logicalBounds.top);
        StrokeRenderer.drawHighlighters(
          canvas,
          document.strokes,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        );
        hlPicture = recorder.endRecording();
      }

      if (hasPens) {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder, cullRect);
        canvas.scale(sx, sy);
        canvas.translate(-logicalBounds.left, -logicalBounds.top);
        StrokeRenderer.drawPenStrokes(
          canvas,
          document.strokes,
          hiddenStrokeIds: hiddenStrokeIds,
          isDarkBackground: isDarkBackground,
        );
        penPicture = recorder.endRecording();
      }

      if (hlPicture != null) {
        hlImage = await hlPicture.toImage(pixelWidth, pixelHeight);
      }
      if (penPicture != null) {
        penImage = await penPicture.toImage(pixelWidth, pixelHeight);
      }
    } catch (_) {
      hlImage?.dispose();
      penImage?.dispose();
      if (!_isDisposed && generation == _bakeGeneration) {
        _clearBakingState();
      }
      return null;
    } finally {
      hlPicture?.dispose();
      penPicture?.dispose();
    }

    if (_isDisposed || generation != _bakeGeneration) {
      hlImage?.dispose();
      penImage?.dispose();
      return null;
    }

    _highlightersImage?.dispose();
    _pensImage?.dispose();
    _highlightersImage = hlImage;
    _pensImage = penImage;
    _hasSnapshot = true;
    _cachedDocument = document;
    _cachedRevision = revision;
    _cachedHiddenStrokeIds = hiddenStrokeIds;
    _cachedDarkBackground = isDarkBackground;
    _cachedLogicalBounds = logicalBounds;
    _cachedPixelWidth = pixelWidth;
    _cachedPixelHeight = pixelHeight;
    _cachedScale = rasterScale;
    _clearBakingState();
    _rebuildCount++;

    notifyListeners();
    return currentSnapshot;
  }

  void _clearBakingState() {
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
