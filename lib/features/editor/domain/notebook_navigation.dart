import 'dart:math' as math;

import 'package:pdfrx/pdfrx.dart';

import '../state/notebook_editor_controller.dart';
import 'page_model.dart';
import 'page_objects.dart';

/// Origin of an entry shown in the Editor sidebar's Outline / TOC tab.
enum OutlineItemSource {
  /// User-defined heading stored in `PageSidecarData.outlineTitle`.
  manual,

  /// Imported PDF bookmark / Table of Contents node extracted via `pdfrx`.
  pdf,
}

/// Flattened raw entry from a PDF document's embedded Table of Contents,
/// referencing the 1-based PDF page number so it stays valid across notebook
/// page reorderings and insertions.
final class PdfOutlineEntry {
  const PdfOutlineEntry({
    required this.title,
    required this.pdfPageNumber,
    this.depth = 0,
  });

  final String title;
  final int pdfPageNumber;
  final int depth;

  /// Flattens a recursive [PdfOutlineNode] tree into an ordered list of
  /// entries with valid 1-based page destinations.
  static List<PdfOutlineEntry> flattenNodes(
    List<PdfOutlineNode> nodes, {
    int maxDepth = 6,
  }) {
    final result = <PdfOutlineEntry>[];
    void visit(List<PdfOutlineNode> list, int depth) {
      for (final node in list) {
        final trimmed = node.title.trim();
        final pageNum = node.dest?.pageNumber;
        if (trimmed.isNotEmpty && pageNum != null && pageNum >= 1) {
          result.add(
            PdfOutlineEntry(
              title: trimmed,
              pdfPageNumber: pageNum,
              depth: depth.clamp(0, maxDepth),
            ),
          );
        }
        if (node.children.isNotEmpty && depth < maxDepth) {
          visit(node.children, depth + 1);
        }
      }
    }

    visit(nodes, 0);
    return List<PdfOutlineEntry>.unmodifiable(result);
  }
}

/// Resolved outline entry pointing directly to a concrete page index in the
/// currently open notebook.
final class NotebookOutlineItem {
  const NotebookOutlineItem({
    required this.title,
    required this.pageIndex,
    required this.source,
    this.depth = 0,
    this.pageId,
  });

  final String title;
  final int pageIndex;
  final OutlineItemSource source;
  final int depth;
  final String? pageId;
}

/// Content source of an in-notebook search match.
enum NotebookSearchMatchKind {
  outlineTitle,
  textBox,
  stickyNote,
  pdfText,
}

/// A single highlighted search result inside an open notebook.
final class NotebookSearchResult {
  const NotebookSearchResult({
    required this.pageIndex,
    required this.pageId,
    required this.kind,
    required this.snippet,
    required this.matchStart,
    required this.matchLength,
    this.objectId,
  });

  final int pageIndex;
  final String pageId;
  final NotebookSearchMatchKind kind;
  final String snippet;
  final int matchStart;
  final int matchLength;
  final String? objectId;
}

/// Asynchronous case-insensitive in-notebook search engine covering:
/// 1. Manual page outline titles (`PageSidecarData.outlineTitle`)
/// 2. Text boxes (`TextPageObject`)
/// 3. Sticky notes (`StickyNotePageObject`)
/// 4. Embedded PDF page text (`PdfPage.loadText` via `pdfrx`, cached per page)
final class NotebookSearchService {
  NotebookSearchService({
    this.pdfTextExtractor,
  });

  /// Optional override for extracting text from a PDF page (used in tests or
  /// custom backends when native PDFium is not mounted).
  final Future<String?> Function(EditorPageSession page)? pdfTextExtractor;

  static const int _maxCachedPdfPages = 160;
  final Map<String, String> _pdfTextCache = <String, String>{};

  void clearCache() => _pdfTextCache.clear();

  /// Searches across all pages in [notebook] for [query] (case-insensitive).
  ///
  /// Hydrates unhydrated pages transparently so text objects and outline titles
  /// on unvisited pages are always included. Returns early if [isCancelled]
  /// reports `true`.
  Future<List<NotebookSearchResult>> search({
    required NotebookEditorController notebook,
    required String query,
    bool Function()? isCancelled,
    int maxResults = 250,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || !notebook.hasPages) {
      return const <NotebookSearchResult>[];
    }

    if (notebook.isPersistent) {
      await notebook.ensureAllPagesLoaded();
      if (isCancelled?.call() ?? false) {
        return const <NotebookSearchResult>[];
      }
    }

    final lowerQuery = trimmed.toLowerCase();
    final results = <NotebookSearchResult>[];
    final pages = notebook.pages;

    for (var i = 0; i < pages.length; i++) {
      if (isCancelled?.call() ?? false) {
        return const <NotebookSearchResult>[];
      }
      if (results.length >= maxResults) break;

      final page = pages[i];

      // 1. Manual outline title
      final outline = page.outlineTitle;
      if (outline != null && outline.trim().isNotEmpty) {
        _collectMatches(
          sourceText: outline,
          lowerQuery: lowerQuery,
          pageIndex: i,
          pageId: page.id,
          kind: NotebookSearchMatchKind.outlineTitle,
          out: results,
          maxResults: maxResults,
          maxPerSource: 1,
        );
      }

      // 2. Text boxes & sticky notes
      for (final obj in page.objects) {
        if (results.length >= maxResults) break;
        if (obj is TextPageObject && obj.text.trim().isNotEmpty) {
          _collectMatches(
            sourceText: obj.text,
            lowerQuery: lowerQuery,
            pageIndex: i,
            pageId: page.id,
            kind: NotebookSearchMatchKind.textBox,
            objectId: obj.id,
            out: results,
            maxResults: maxResults,
            maxPerSource: 3,
          );
        } else if (obj is StickyNotePageObject && obj.text.trim().isNotEmpty) {
          _collectMatches(
            sourceText: obj.text,
            lowerQuery: lowerQuery,
            pageIndex: i,
            pageId: page.id,
            kind: NotebookSearchMatchKind.stickyNote,
            objectId: obj.id,
            out: results,
            maxResults: maxResults,
            maxPerSource: 3,
          );
        }
      }

      // 3. Embedded PDF page text (async, cached per PDF page)
      if (results.length < maxResults &&
          (page.hasPdf || pdfTextExtractor != null)) {
        final pdfText = await _loadPdfPageText(page);
        if (isCancelled?.call() ?? false) {
          return const <NotebookSearchResult>[];
        }
        if (pdfText != null && pdfText.isNotEmpty) {
          _collectMatches(
            sourceText: pdfText,
            lowerQuery: lowerQuery,
            pageIndex: i,
            pageId: page.id,
            kind: NotebookSearchMatchKind.pdfText,
            out: results,
            maxResults: maxResults,
            maxPerSource: 5,
          );
        }
      }
    }

    return results;
  }

  Future<String?> _loadPdfPageText(EditorPageSession page) async {
    final extractor = pdfTextExtractor;
    if (extractor != null) {
      return extractor(page);
    }
    if (!page.hasPdf) return null;
    final doc = page.pdfDocument!;
    final pageNum = page.pdfPageNumber!;
    final cacheKey = '${identityHashCode(doc)}#$pageNum';
    final cached = _pdfTextCache[cacheKey];
    if (cached != null) return cached;

    final idx = pageNum - 1;
    if (idx < 0 || idx >= doc.pages.length) return null;

    try {
      final raw = await doc.pages[idx].loadText();
      final text = raw?.fullText ?? '';
      if (_pdfTextCache.length >= _maxCachedPdfPages) {
        _pdfTextCache.remove(_pdfTextCache.keys.first);
      }
      _pdfTextCache[cacheKey] = text;
      return text;
    } catch (_) {
      return null;
    }
  }

  static void _collectMatches({
    required String sourceText,
    required String lowerQuery,
    required int pageIndex,
    required String pageId,
    required NotebookSearchMatchKind kind,
    required List<NotebookSearchResult> out,
    required int maxResults,
    required int maxPerSource,
    String? objectId,
  }) {
    final normalized = _collapseWhitespace(sourceText);
    if (normalized.isEmpty) return;
    final lowerText = normalized.toLowerCase();
    final qLen = lowerQuery.length;

    var searchFrom = 0;
    var foundHere = 0;
    while (foundHere < maxPerSource && out.length < maxResults) {
      final matchIdx = lowerText.indexOf(lowerQuery, searchFrom);
      if (matchIdx == -1) break;

      final (snippet, relStart) = buildSnippet(normalized, matchIdx, qLen);
      out.add(
        NotebookSearchResult(
          pageIndex: pageIndex,
          pageId: pageId,
          kind: kind,
          snippet: snippet,
          matchStart: relStart,
          matchLength: qLen,
          objectId: objectId,
        ),
      );
      foundHere++;
      searchFrom = matchIdx + qLen;
    }
  }

  static String _collapseWhitespace(String raw) =>
      raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Builds a concise snippet centered around `[matchIndex, matchIndex + matchLength)`
  /// returning `(snippet, matchStartOffsetInSnippet)`.
  static (String snippet, int matchStart) buildSnippet(
    String text,
    int matchIndex,
    int matchLength, {
    int contextBefore = 24,
    int contextAfter = 36,
  }) {
    final start = math.max(0, matchIndex - contextBefore);
    final end = math.min(text.length, matchIndex + matchLength + contextAfter);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < text.length ? '…' : '';
    final snippet = '$prefix${text.substring(start, end)}$suffix';
    final relStart = (matchIndex - start) + prefix.length;
    return (snippet, relStart);
  }
}
