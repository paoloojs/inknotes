// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:pdfrx/pdfrx.dart';

import '../../../core/logging/local_log_service.dart';
import '../../library/data/library_repository.dart';
import '../../library/domain/notebook.dart';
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
    this.isConflictCopy = false,
    this.conflictSourcePageIndex,
  });

  final String title;
  final int pageIndex;
  final OutlineItemSource source;
  final int depth;
  final String? pageId;
  final bool isConflictCopy;
  final int? conflictSourcePageIndex;
}

/// Content source of an in-notebook search match.
enum NotebookSearchMatchKind { outlineTitle, textBox, stickyNote, pdfText }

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
/// 2. Text boxes (`TextPageObject`), LaTeX equations (`EquationPageObject`),
///    and internal link labels (`InternalLinkPageObject`)
/// 3. Sticky notes (`StickyNotePageObject`)
/// 4. Embedded PDF page text (`PdfPage.loadText` via `pdfrx`, cached per page)
final class NotebookSearchService {
  NotebookSearchService({this.pdfTextExtractor, LocalLogService? logger})
    : _logger = logger ?? LocalLogService.instance;

  /// Optional override for extracting text from a PDF page (used in tests or
  /// custom backends when native PDFium is not mounted).
  final Future<String?> Function(EditorPageSession page)? pdfTextExtractor;
  final LocalLogService _logger;

  static const int _maxCachedPdfPages = 160;
  final Map<String, String> _pdfTextCache = <String, String>{};

  void clearCache() => _pdfTextCache.clear();

  /// Searches across all pages in [notebook] for [query] (case-insensitive).
  ///
  /// Uses live in-memory page state for already-hydrated pages and reads only
  /// companion `.json` sidecars from disk for unhydrated pages so `.ink` stroke
  /// payloads are never loaded into memory during search. Returns early if
  /// [isCancelled] reports `true`.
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

    final lowerQuery = trimmed.toLowerCase();
    final results = <NotebookSearchResult>[];
    final pages = notebook.pages;
    final pdfOutlineByPage = <int, List<NotebookOutlineItem>>{};
    for (final item in notebook.pdfOutlineItems) {
      pdfOutlineByPage
          .putIfAbsent(item.pageIndex, () => <NotebookOutlineItem>[])
          .add(item);
    }

    for (var i = 0; i < pages.length; i++) {
      if (isCancelled?.call() ?? false) {
        return const <NotebookSearchResult>[];
      }
      if (results.length >= maxResults) break;

      final page = pages[i];
      final sidecar = await notebook.readPageSidecarForSearch(i);
      if (isCancelled?.call() ?? false) {
        return const <NotebookSearchResult>[];
      }

      // 1a. Manual outline title
      final outline = sidecar.outlineTitle;
      final normalizedManualOutline = outline?.trim().toLowerCase();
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

      // 1b. Embedded PDF outline entries mapped to this page (zero hydration)
      final pdfOutlineEntries = pdfOutlineByPage[i];
      if (pdfOutlineEntries != null) {
        for (final entry in pdfOutlineEntries) {
          if (results.length >= maxResults) break;
          final title = entry.title.trim();
          if (title.isEmpty) continue;
          if (normalizedManualOutline != null &&
              title.toLowerCase() == normalizedManualOutline) {
            continue;
          }
          _collectMatches(
            sourceText: title,
            lowerQuery: lowerQuery,
            pageIndex: i,
            pageId: page.id,
            kind: NotebookSearchMatchKind.outlineTitle,
            out: results,
            maxResults: maxResults,
            maxPerSource: 1,
          );
        }
      }

      // 2. Text boxes, sticky notes, equations & internal links
      for (final obj in sidecar.objects) {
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
        } else if (obj is EquationPageObject && obj.latex.trim().isNotEmpty) {
          _collectMatches(
            sourceText: obj.latex,
            lowerQuery: lowerQuery,
            pageIndex: i,
            pageId: page.id,
            kind: NotebookSearchMatchKind.textBox,
            objectId: obj.id,
            out: results,
            maxResults: maxResults,
            maxPerSource: 3,
          );
        } else if (obj is InternalLinkPageObject &&
            obj.label.trim().isNotEmpty) {
          _collectMatches(
            sourceText: obj.label,
            lowerQuery: lowerQuery,
            pageIndex: i,
            pageId: page.id,
            kind: NotebookSearchMatchKind.textBox,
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
      try {
        return await extractor(page);
      } catch (e, st) {
        _logger.recordError(
          e,
          st,
          context: 'NotebookSearchService._loadPdfPageText',
        );
        return null;
      }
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
    } catch (e, st) {
      _logger.recordError(
        e,
        st,
        context: 'NotebookSearchService._loadPdfPageText',
      );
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

/// Snapshot of a page visited before following an internal hyperlink, stored
/// in [NotebookEditorController.navigationHistory] for back-stack navigation.
final class NavigationHistoryEntry {
  const NavigationHistoryEntry({
    required this.pageId,
    required this.pageIndex,
    this.notebookId,
    this.label,
  });

  final String pageId;
  final int pageIndex;
  final String? notebookId;
  final String? label;
}

/// Failure cause returned inside [InternalLinkBroken] when a hyperlink target
/// cannot be resolved.
enum InternalLinkFailureReason {
  notebookNotFound,
  notebookInTrash,
  pageNotFound,
  pageInTrash,
  invalidTarget,
}

/// Typed outcome of resolving an [InternalLinkPageObject].
sealed class InternalLinkResolutionResult {
  const InternalLinkResolutionResult();
}

/// Resolved destination inside the currently open notebook.
final class InternalLinkSameNotebookJump extends InternalLinkResolutionResult {
  const InternalLinkSameNotebookJump({
    required this.targetPageIndex,
    required this.targetPageId,
  });

  final int targetPageIndex;
  final String targetPageId;
}

/// Resolved destination inside a different active local notebook.
final class InternalLinkCrossNotebookJump extends InternalLinkResolutionResult {
  const InternalLinkCrossNotebookJump({
    required this.targetNotebookId,
    required this.targetNotebookTitle,
    required this.targetNotebookType,
    required this.targetPageId,
    required this.targetPageIndex,
  });

  final String targetNotebookId;
  final String targetNotebookTitle;
  final NotebookType targetNotebookType;
  final String targetPageId;
  final int targetPageIndex;
}

/// Broken or unreachable hyperlink destination.
final class InternalLinkBroken extends InternalLinkResolutionResult {
  const InternalLinkBroken({
    required this.reason,
    this.targetNotebookId,
    this.targetPageId,
  });

  final InternalLinkFailureReason reason;
  final String? targetNotebookId;
  final String? targetPageId;
}

/// Pure resolution engine for same-notebook and cross-notebook
/// [InternalLinkPageObject] targets.
abstract final class InternalLinkResolver {
  static Future<InternalLinkResolutionResult> resolve({
    required InternalLinkPageObject link,
    required String? currentNotebookId,
    required List<EditorPageSession> currentPages,
    LibraryRepository? repository,
  }) async {
    final trimmedPageId = link.targetPageId?.trim();
    final targetPageId = (trimmedPageId != null && trimmedPageId.isNotEmpty)
        ? trimmedPageId
        : null;
    final targetPageIndex = link.targetPageIndex;

    if (targetPageId == null && targetPageIndex == null) {
      return InternalLinkBroken(
        reason: InternalLinkFailureReason.invalidTarget,
        targetNotebookId: link.targetNotebookId,
        targetPageId: link.targetPageId,
      );
    }

    if (link.isSameNotebook(currentNotebookId)) {
      if (targetPageId != null) {
        for (var i = 0; i < currentPages.length; i++) {
          final page = currentPages[i];
          if (page.id == targetPageId) {
            if (page.deletedAt == null) {
              return InternalLinkSameNotebookJump(
                targetPageIndex: i,
                targetPageId: page.id,
              );
            }
            return InternalLinkBroken(
              reason: InternalLinkFailureReason.pageInTrash,
              targetNotebookId: currentNotebookId ?? link.targetNotebookId,
              targetPageId: targetPageId,
            );
          }
        }

        if (repository != null && currentNotebookId != null) {
          final isTrashed = await _isPageInTrash(
            repository: repository,
            notebookId: currentNotebookId,
            pageId: targetPageId,
          );
          if (isTrashed) {
            return InternalLinkBroken(
              reason: InternalLinkFailureReason.pageInTrash,
              targetNotebookId: currentNotebookId,
              targetPageId: targetPageId,
            );
          }
        }

        return InternalLinkBroken(
          reason: InternalLinkFailureReason.pageNotFound,
          targetNotebookId: currentNotebookId ?? link.targetNotebookId,
          targetPageId: targetPageId,
        );
      }

      final idx = targetPageIndex!;
      if (idx >= 0 && idx < currentPages.length) {
        final page = currentPages[idx];
        if (page.deletedAt == null) {
          return InternalLinkSameNotebookJump(
            targetPageIndex: idx,
            targetPageId: page.id,
          );
        }
        return InternalLinkBroken(
          reason: InternalLinkFailureReason.pageInTrash,
          targetNotebookId: currentNotebookId ?? link.targetNotebookId,
          targetPageId: page.id,
        );
      }

      return InternalLinkBroken(
        reason: InternalLinkFailureReason.pageNotFound,
        targetNotebookId: currentNotebookId ?? link.targetNotebookId,
      );
    }

    final targetNotebookId = link.targetNotebookId?.trim();
    if (targetNotebookId == null || targetNotebookId.isEmpty) {
      return InternalLinkBroken(
        reason: InternalLinkFailureReason.invalidTarget,
        targetNotebookId: link.targetNotebookId,
        targetPageId: targetPageId,
      );
    }

    if (repository == null) {
      return InternalLinkBroken(
        reason: InternalLinkFailureReason.notebookNotFound,
        targetNotebookId: targetNotebookId,
        targetPageId: targetPageId,
      );
    }

    final notebook = await repository.getNotebook(targetNotebookId);
    if (notebook == null) {
      return InternalLinkBroken(
        reason: InternalLinkFailureReason.notebookNotFound,
        targetNotebookId: targetNotebookId,
        targetPageId: targetPageId,
      );
    }
    if (notebook.isDeleted) {
      return InternalLinkBroken(
        reason: InternalLinkFailureReason.notebookInTrash,
        targetNotebookId: targetNotebookId,
        targetPageId: targetPageId,
      );
    }

    final activePages = await repository.getActivePages(targetNotebookId);
    if (targetPageId != null) {
      for (var i = 0; i < activePages.length; i++) {
        if (activePages[i].id == targetPageId) {
          return InternalLinkCrossNotebookJump(
            targetNotebookId: notebook.id,
            targetNotebookTitle: notebook.title,
            targetNotebookType: notebook.notebookType,
            targetPageId: activePages[i].id,
            targetPageIndex: i,
          );
        }
      }

      final isTrashed = await _isPageInTrash(
        repository: repository,
        notebookId: targetNotebookId,
        pageId: targetPageId,
      );
      return InternalLinkBroken(
        reason: isTrashed
            ? InternalLinkFailureReason.pageInTrash
            : InternalLinkFailureReason.pageNotFound,
        targetNotebookId: targetNotebookId,
        targetPageId: targetPageId,
      );
    }

    final idx = targetPageIndex!;
    if (idx >= 0 && idx < activePages.length) {
      return InternalLinkCrossNotebookJump(
        targetNotebookId: notebook.id,
        targetNotebookTitle: notebook.title,
        targetNotebookType: notebook.notebookType,
        targetPageId: activePages[idx].id,
        targetPageIndex: idx,
      );
    }

    return InternalLinkBroken(
      reason: InternalLinkFailureReason.pageNotFound,
      targetNotebookId: targetNotebookId,
    );
  }

  static Future<bool> _isPageInTrash({
    required LibraryRepository repository,
    required String notebookId,
    required String pageId,
  }) async {
    final db = repository.database;
    final row =
        await (db.select(db.pages)..where(
              (pg) => pg.id.equals(pageId) & pg.notebookId.equals(notebookId),
            ))
            .getSingleOrNull();
    return row != null && row.deletedAt != null;
  }
}
