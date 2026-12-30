// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import '../../../../core/ink_engine/ink_engine.dart';
import 'stroke_cache_models.dart';
import 'stroke_cache_policy.dart';

/// Single owner of the committed GPU [ui.Image] textures, snapshot metadata,
/// baked stroke prefix references, and warm-tail stroke slices for
/// [PageStrokeCache].
///
/// Centralizing ownership here guarantees deterministic disposal (no leaked
/// handles and no double-dispose) whenever full bakes, incremental merges,
/// invalidations, or disposal replace or release cached images.
final class StrokeRasterSnapshotStore {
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

  /// Document revision for which an incremental merge has already been
  /// scheduled or enqueued.
  int scheduledMergeRevision = -1;

  ui.Image? get highlightersImage => _highlightersImage;
  ui.Image? get pensImage => _pensImage;
  bool get hasSnapshot => _hasSnapshot;
  bool get hasCachedImages => _highlightersImage != null || _pensImage != null;
  PageInkDocument? get cachedDocument => _cachedDocument;
  Set<String> get cachedHiddenStrokeIds => _cachedHiddenStrokeIds;
  bool get cachedDarkBackground => _cachedDarkBackground;
  ui.Rect get cachedLogicalBounds => _cachedLogicalBounds;
  int get cachedPixelWidth => _cachedPixelWidth;
  int get cachedPixelHeight => _cachedPixelHeight;
  double get cachedScale => _cachedScale;
  int get bakedStrokeCount => _bakedStrokeCount;

  /// Returns `true` when cached pixel dimensions are positive and every
  /// materialized base texture matches `(_cachedPixelWidth, _cachedPixelHeight)`.
  bool get hasConsistentBaseDimensions =>
      _cachedPixelWidth > 0 &&
      _cachedPixelHeight > 0 &&
      (_highlightersImage == null ||
          (_highlightersImage!.width == _cachedPixelWidth &&
              _highlightersImage!.height == _cachedPixelHeight)) &&
      (_pensImage == null ||
          (_pensImage!.width == _cachedPixelWidth &&
              _pensImage!.height == _cachedPixelHeight));

  /// Builds an immutable [CachedRasterImages] view of the current snapshot.
  CachedRasterImages? buildSnapshot({
    required bool isDisposed,
    bool includeWarmStrokes = false,
  }) {
    if (!_hasSnapshot || isDisposed) return null;
    return CachedRasterImages(
      logicalBounds: _cachedLogicalBounds,
      highlightersImage: _highlightersImage,
      pensImage: _pensImage,
      pixelWidth: _cachedPixelWidth,
      pixelHeight: _cachedPixelHeight,
      rasterScale: _cachedScale,
      warmHighlighters: includeWarmStrokes
          ? _warmHighlighters
          : const <Stroke>[],
      warmPens: includeWarmStrokes ? _warmPens : const <Stroke>[],
    );
  }

  /// Returns `true` when the stored snapshot matches the exact document
  /// instance, revision, bounds, theme flag, and hidden stroke set.
  bool matchesExact({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    return _hasSnapshot &&
        identical(_cachedDocument, document) &&
        _cachedRevision == document.revision &&
        _cachedDarkBackground == isDarkBackground &&
        _cachedLogicalBounds == logicalBounds &&
        StrokeCachePolicy.sameStrokeIdSet(
          _cachedHiddenStrokeIds,
          hiddenStrokeIds,
        );
  }

  /// Returns `true` if the current snapshot can serve as an incremental base
  /// for [document] (all previously baked strokes remain identical at the head
  /// of `document.strokes`, with identical bounds, theme, and hidden IDs).
  bool canIncrementalAppend({
    required PageInkDocument document,
    required ui.Rect logicalBounds,
    required Set<String> hiddenStrokeIds,
    required bool isDarkBackground,
  }) {
    if (!_hasSnapshot) return false;
    if (!identical(_cachedDocument, document)) return false;
    if (_cachedDarkBackground != isDarkBackground) return false;
    if (_cachedLogicalBounds != logicalBounds) return false;
    if (!StrokeCachePolicy.sameStrokeIdSet(
      _cachedHiddenStrokeIds,
      hiddenStrokeIds,
    )) {
      return false;
    }
    return StrokeCachePolicy.hasMatchingBakedPrefix(
      documentStrokes: document.strokes,
      bakedStrokeRefs: _bakedStrokeRefs,
      bakedStrokeCount: _bakedStrokeCount,
    );
  }

  /// Recomputes cached warm-tail slices only when the document revision or
  /// baked stroke count changed since the previous call in the same frame.
  void refreshWarmTail({
    required PageInkDocument document,
    required Set<String> hiddenStrokeIds,
  }) {
    if (_warmCacheRevision == document.revision &&
        _warmCacheBakedCount == _bakedStrokeCount) {
      return;
    }
    final partition = StrokeCachePolicy.partitionTailStrokes(
      document.strokes,
      startIndex: _bakedStrokeCount,
      hiddenStrokeIds: hiddenStrokeIds,
    );
    _warmHighlighters = partition.highlighters;
    _warmPens = partition.pens;
    _warmCacheRevision = document.revision;
    _warmCacheBakedCount = _bakedStrokeCount;
  }

  /// Clears cached warm-tail lists and pending merge revision bookkeeping.
  void clearWarmTail() {
    _warmCacheRevision = -1;
    _warmCacheBakedCount = -1;
    _warmHighlighters = const <Stroke>[];
    _warmPens = const <Stroke>[];
    scheduledMergeRevision = -1;
  }

  /// Updates the cached revision when the document returned to the exact baked
  /// stroke prefix (e.g. after undoing unmerged tail strokes).
  void syncRevisionToBakedPrefix(int revision) {
    _cachedRevision = revision;
    clearWarmTail();
  }

  /// Advances baked stroke references when newly appended strokes are all
  /// hidden and therefore require no GPU texture update.
  void advanceBakedRefsWithoutImageChange({
    required List<Stroke> bakedRefs,
    required int revision,
  }) {
    _bakedStrokeRefs = bakedRefs;
    _bakedStrokeCount = bakedRefs.length;
    _cachedRevision = revision;
    clearWarmTail();
  }

  /// Replaces both sub-layer textures after a completed full bake, disposing
  /// any previously owned GPU images.
  void commitFullBake({
    required StrokeBakeRequest request,
    required int revision,
    required List<Stroke> strokesSnapshot,
    required StrokeLayerRasterResult result,
  }) {
    _highlightersImage?.dispose();
    _pensImage?.dispose();
    _highlightersImage = result.highlightersImage;
    _pensImage = result.pensImage;
    _hasSnapshot = true;
    _cachedDocument = request.document;
    _cachedRevision = revision;
    _cachedHiddenStrokeIds = request.hiddenStrokeIds;
    _cachedDarkBackground = request.isDarkBackground;
    _cachedLogicalBounds = request.logicalBounds;
    _cachedPixelWidth = request.pixelWidth;
    _cachedPixelHeight = request.pixelHeight;
    _cachedScale = request.rasterScale;
    _bakedStrokeRefs = strokesSnapshot;
    _bakedStrokeCount = strokesSnapshot.length;
    clearWarmTail();
  }

  /// Replaces only the sub-layer textures produced by an incremental merge,
  /// leaving untouched sub-layer `ui.Image` handles intact.
  void commitIncrementalMerge({
    required int revision,
    required List<Stroke> newBakedRefs,
    required StrokeLayerRasterResult result,
  }) {
    if (result.highlightersImage != null) {
      _highlightersImage?.dispose();
      _highlightersImage = result.highlightersImage;
    }
    if (result.pensImage != null) {
      _pensImage?.dispose();
      _pensImage = result.pensImage;
    }
    _bakedStrokeRefs = newBakedRefs;
    _bakedStrokeCount = newBakedRefs.length;
    _cachedRevision = revision;
    clearWarmTail();
  }

  /// Disposes all owned GPU images and resets snapshot metadata cleanly.
  void releaseImages() {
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
    clearWarmTail();
  }
}
