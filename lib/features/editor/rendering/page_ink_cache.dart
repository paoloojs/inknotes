import 'dart:ui' as ui;

import '../../../core/ink_engine/ink_engine.dart';
import '../presentation/rendering/page_stroke_cache.dart';
import 'page_cache_budget.dart';
import 'stroke_renderer.dart';

/// Paired cached [ui.Picture] snapshots for committed ink on a page:
/// - [highlighters]: rendered first with optical blend over PDF/paper
/// - [pens]: rendered on top so dark/adaptive pen ink stays crisp
final class CachedInkPictures {
  const CachedInkPictures({
    required this.highlighters,
    required this.pens,
  });

  final ui.Picture highlighters;
  final ui.Picture pens;
}

/// Records committed strokes of a [PageInkDocument] into cached [ui.Picture]s.
///
/// Rebuilds ONLY when [PageInkDocument.revision], [hiddenStrokeIds], or
/// [isDarkBackground] changes, allowing the 120Hz active stroke layer to
/// repaint without touching committed ink geometry.
final class PageInkCache {
  PageInkCache({PageCacheBudget? budget})
      : _budget = budget ?? PageCacheBudget.shared;

  final PageCacheBudget _budget;
  final PageStrokeCache strokeRasterCache = PageStrokeCache();
  ui.Picture? _highlighterPicture;
  ui.Picture? _penPicture;
  PageInkDocument? _cachedDocument;
  int _cachedRevision = -1;
  Set<String> _cachedHiddenStrokeIds = const <String>{};
  bool _cachedDarkBackground = false;
  bool _cachedUnbounded = false;
  int _rebuildCount = 0;

  int get rebuildCount => _rebuildCount;
  bool get hasCachedPictures =>
      _highlighterPicture != null && _penPicture != null;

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
      document.strokes,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
    );
    _highlighterPicture = hlRecorder.endRecording();

    final penRecorder = ui.PictureRecorder();
    final penCanvas = ui.Canvas(penRecorder, cullRect);
    StrokeRenderer.drawPenStrokes(
      penCanvas,
      document.strokes,
      hiddenStrokeIds: hiddenStrokeIds,
      isDarkBackground: isDarkBackground,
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

  /// Releases GPU/Skia `ui.Picture` and raster `ui.Image` memory when evicted
  /// by [PageCacheBudget]. The next [obtainPictures] / raster cache call
  /// transparently re-records from the document.
  void evictFromBudget() {
    _releasePictures();
    strokeRasterCache.invalidate();
  }

  void invalidate() {
    _releasePictures();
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
    _budget.unregister(this);
    if (!strokeRasterCache.isDisposed) {
      strokeRasterCache.dispose();
    }
  }

  static ui.Rect _computeUnboundedCullRect(PageInkDocument document) {
    var hasAny = false;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final stroke in document.strokes) {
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
    return ui.Rect.fromLTRB(
      minX - 64.0,
      minY - 64.0,
      maxX + 64.0,
      maxY + 64.0,
    );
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
