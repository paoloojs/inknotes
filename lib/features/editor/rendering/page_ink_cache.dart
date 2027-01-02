// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import '../../../core/ink_engine/ink_engine.dart';
import 'page_cache_budget.dart';
import 'page_stroke_cache.dart';
import 'stroke_path_cache.dart';
import 'stroke_renderer.dart';

/// Paired cached [ui.Picture] snapshots for committed ink on a page:
/// - [highlighters]: rendered first with optical blend over PDF/paper
/// - [pens]: rendered on top so dark/adaptive pen ink stays crisp
final class CachedInkPictures {
  const CachedInkPictures({required this.highlighters, required this.pens});

  final ui.Picture highlighters;
  final ui.Picture pens;
}

/// Reusable cached [ui.Picture] for a transient dragged stroke subset
/// (Lasso transform or SpaceCut vertical shift), keyed by stroke list
/// identity + dark-background flag so 60–120 Hz drag frames replay in O(1).
final class _StrokeGroupPictureCache {
  ui.Picture? _picture;
  List<Stroke>? _strokesRef;
  int _strokeCount = 0;
  bool _isDarkBackground = false;
  int _buildCount = 0;

  int get buildCount => _buildCount;
  bool get hasPicture => _picture != null;

  ui.Picture obtain(
    List<Stroke> strokes, {
    required bool isDarkBackground,
    required StrokePathCache pathCache,
  }) {
    if (_picture != null &&
        identical(_strokesRef, strokes) &&
        _strokeCount == strokes.length &&
        _isDarkBackground == isDarkBackground) {
      return _picture!;
    }

    _picture?.dispose();
    final cullRect = _computeStrokesCullRect(strokes);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, cullRect);
    StrokeRenderer.drawStrokes(
      canvas,
      strokes,
      isDarkBackground: isDarkBackground,
      pathCache: pathCache,
    );
    _picture = recorder.endRecording();
    _strokesRef = strokes;
    _strokeCount = strokes.length;
    _isDarkBackground = isDarkBackground;
    _buildCount++;
    return _picture!;
  }

  void release() {
    _picture?.dispose();
    _picture = null;
    _strokesRef = null;
    _strokeCount = 0;
    _isDarkBackground = false;
  }

  static ui.Rect _computeStrokesCullRect(List<Stroke> strokes) {
    var hasAny = false;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      final b = stroke.bounds;
      hasAny = true;
      if (b.left < minX) minX = b.left;
      if (b.top < minY) minY = b.top;
      if (b.right > maxX) maxX = b.right;
      if (b.bottom > maxY) maxY = b.bottom;
    }

    if (!hasAny) {
      return const ui.Rect.fromLTRB(-1000.0, -1000.0, 1000.0, 1000.0);
    }
    return ui.Rect.fromLTRB(minX - 64.0, minY - 64.0, maxX + 64.0, maxY + 64.0);
  }
}

/// Records committed strokes of a [PageInkDocument] into cached [ui.Picture]s.
///
/// Owns a per-page [StrokePathCache] shared with [strokeRasterCache] and
/// transient drag overlays (Lasso & SpaceCut) so adding or removing a stroke
/// never recomputes unchanged stroke outlines.
///
/// Rebuilds ONLY when [PageInkDocument.revision], [hiddenStrokeIds], or
/// [isDarkBackground] changes, allowing the 120Hz active stroke layer to
/// repaint without touching committed ink geometry.
final class PageInkCache {
  PageInkCache({PageCacheBudget? budget})
    : _budget = budget ?? PageCacheBudget.shared {
    strokeRasterCache = PageStrokeCache(
      pathCache: pathCache,
      enableIncrementalAppend: true,
    );
  }

  final PageCacheBudget _budget;
  final StrokePathCache pathCache = StrokePathCache();
  late final PageStrokeCache strokeRasterCache;

  final _StrokeGroupPictureCache _lassoPictureCache =
      _StrokeGroupPictureCache();
  final _StrokeGroupPictureCache _spaceCutPictureCache =
      _StrokeGroupPictureCache();

  ui.Picture? _highlighterPicture;
  ui.Picture? _penPicture;
  PageInkDocument? _cachedDocument;
  int _cachedRevision = -1;
  Set<String> _cachedHiddenStrokeIds = const <String>{};
  bool _cachedDarkBackground = false;
  bool _cachedUnbounded = false;
  int _rebuildCount = 0;

  int get rebuildCount => _rebuildCount;
  int get lassoPictureBuildCount => _lassoPictureCache.buildCount;
  int get spaceCutPictureBuildCount => _spaceCutPictureCache.buildCount;
  bool get hasCachedPictures =>
      _highlighterPicture != null && _penPicture != null;

  /// Refreshes this page's LRU recency in the shared [PageCacheBudget]
  /// (for example on a GPU raster-cache hit that skips `obtainPictures`).
  void touchBudget() => _budget.touch(this);

  CachedInkPictures obtainPictures(
    PageInkDocument document, {
    Set<String> hiddenStrokeIds = const <String>{},
    bool isDarkBackground = false,
    bool unbounded = false,
  }) {
    if (_highlighterPicture != null &&
        _penPicture != null &&
        identical(_cachedDocument, document) &&
        _cachedRevision == document.revision &&
        _cachedDarkBackground == isDarkBackground &&
        _cachedUnbounded == unbounded &&
        _sameStrokeIdSet(_cachedHiddenStrokeIds, hiddenStrokeIds)) {
      _budget.touch(this);
      return CachedInkPictures(
        highlighters: _highlighterPicture!,
        pens: _penPicture!,
      );
    }

    _highlighterPicture?.dispose();
    _penPicture?.dispose();

    final strokes = document.strokes;
    pathCache.pruneToIds(<String>{for (final s in strokes) s.id});

    final cullRect = unbounded
        ? _computeUnboundedCullRect(document)
        : ui.Rect.fromLTRB(
            -32.0,
            -32.0,
            document.pageWidth + 32.0,
            document.pageHeight + 32.0,
          );

    final hlRecorder = ui.PictureRecorder();
    final hlCanvas = ui.Canvas(hlRecorder, cullRect);
    StrokeRenderer.drawHighlighters(
      hlCanvas,
      strokes,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
      pathCache: pathCache,
      clipBounds: unbounded ? null : cullRect,
    );
    _highlighterPicture = hlRecorder.endRecording();

    final penRecorder = ui.PictureRecorder();
    final penCanvas = ui.Canvas(penRecorder, cullRect);
    StrokeRenderer.drawPenStrokes(
      penCanvas,
      strokes,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
      pathCache: pathCache,
    );
    _penPicture = penRecorder.endRecording();

    _cachedDocument = document;
    _cachedRevision = document.revision;
    _cachedHiddenStrokeIds = hiddenStrokeIds.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(hiddenStrokeIds);
    _cachedDarkBackground = isDarkBackground;
    _cachedUnbounded = unbounded;
    _rebuildCount++;

    _budget.touch(this);

    return CachedInkPictures(
      highlighters: _highlighterPicture!,
      pens: _penPicture!,
    );
  }

  /// Returns a cached [ui.Picture] containing [strokes] for O(1) playback
  /// during 60–120 Hz Lasso drag, resize, or rotate frames.
  ui.Picture obtainLassoPicture(
    List<Stroke> strokes, {
    required bool isDarkBackground,
  }) => _lassoPictureCache.obtain(
    strokes,
    isDarkBackground: isDarkBackground,
    pathCache: pathCache,
  );

  void releaseLassoPicture() => _lassoPictureCache.release();

  /// Returns a cached [ui.Picture] containing [strokes] for O(1) playback
  /// during 60–120 Hz SpaceCut vertical drag frames.
  ui.Picture obtainSpaceCutPicture(
    List<Stroke> strokes, {
    required bool isDarkBackground,
  }) => _spaceCutPictureCache.obtain(
    strokes,
    isDarkBackground: isDarkBackground,
    pathCache: pathCache,
  );

  void releaseSpaceCutPicture() => _spaceCutPictureCache.release();

  /// Releases GPU/Skia `ui.Picture`, per-stroke paths, and raster `ui.Image`
  /// memory when evicted by [PageCacheBudget]. The next [obtainPictures] /
  /// raster cache call transparently re-records from the document.
  void evictFromBudget() {
    _releasePictures();
    _lassoPictureCache.release();
    _spaceCutPictureCache.release();
    pathCache.clear();
    strokeRasterCache.invalidate();
  }

  void invalidate() {
    _releasePictures();
    _lassoPictureCache.release();
    _spaceCutPictureCache.release();
    strokeRasterCache.invalidate();
    _budget.unregister(this);
  }

  void _releasePictures() {
    _highlighterPicture?.dispose();
    _penPicture?.dispose();
    _highlighterPicture = null;
    _penPicture = null;
    _cachedDocument = null;
    _cachedRevision = -1;
    _cachedHiddenStrokeIds = const <String>{};
    _cachedUnbounded = false;
  }

  void dispose() {
    _releasePictures();
    _lassoPictureCache.release();
    _spaceCutPictureCache.release();
    pathCache.clear();
    _budget.unregister(this);
    if (!strokeRasterCache.isDisposed) {
      strokeRasterCache.dispose();
    }
  }

  static ui.Rect _computeUnboundedCullRect(PageInkDocument document) {
    return _StrokeGroupPictureCache._computeStrokesCullRect(document.strokes);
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
