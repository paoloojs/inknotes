// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:pdf/pdf.dart';

/// Page subset selector for PDF export.
enum PdfPageRangeMode { all, current, bookmarked, custom }

/// Export handling mode for active-recall `TapePageObject` strips.
enum PdfStudyTapeMode { currentState, forceHidden, forceRevealed, exclude }

/// Result of parsing a user-entered 1-based custom page range specification
/// (e.g. `"1-3, 5, 8-10"`) into sorted, deduplicated 0-based page indices.
final class PdfPageRangeParseResult {
  const PdfPageRangeParseResult({required this.pageIndices, this.errorMessage});

  final List<int> pageIndices;
  final String? errorMessage;

  bool get isValid => errorMessage == null && pageIndices.isNotEmpty;
}

/// Deterministic parser & resolver for PDF export page range selections.
abstract final class PdfPageRangeParser {
  static final RegExp _digitsOnly = RegExp(r'^\d+$');

  /// Parses a 1-based custom page range string such as `"1-3, 5, 2"` against
  /// [pageCount] and returns sorted, deduplicated 0-based page indices.
  static PdfPageRangeParseResult parseCustom(
    String input, {
    required int pageCount,
  }) {
    if (pageCount <= 0) {
      return const PdfPageRangeParseResult(
        pageIndices: <int>[],
        errorMessage: 'No pages available',
      );
    }

    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return const PdfPageRangeParseResult(
        pageIndices: <int>[],
        errorMessage: 'Empty page range',
      );
    }

    final indices = <int>{};
    final tokens = trimmed.split(',');
    for (final rawToken in tokens) {
      final token = rawToken.trim();
      if (token.isEmpty) {
        return const PdfPageRangeParseResult(
          pageIndices: <int>[],
          errorMessage: 'Empty range token',
        );
      }

      if (token.contains('-')) {
        final parts = token.split('-');
        if (parts.length != 2) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Invalid range: $token',
          );
        }
        final startStr = parts[0].trim();
        final endStr = parts[1].trim();
        if (!_digitsOnly.hasMatch(startStr) || !_digitsOnly.hasMatch(endStr)) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Non-numeric range: $token',
          );
        }
        final start = int.tryParse(startStr);
        final end = int.tryParse(endStr);
        if (start == null ||
            end == null ||
            start <= 0 ||
            end <= 0 ||
            start > end ||
            end > pageCount) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Out-of-bounds or reversed range: $token',
          );
        }
        for (var p = start; p <= end; p++) {
          indices.add(p - 1);
        }
      } else {
        if (!_digitsOnly.hasMatch(token)) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Invalid page number: $token',
          );
        }
        final pageNum = int.tryParse(token);
        if (pageNum == null || pageNum <= 0 || pageNum > pageCount) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Out-of-bounds page number: $token',
          );
        }
        indices.add(pageNum - 1);
      }
    }

    if (indices.isEmpty) {
      return const PdfPageRangeParseResult(
        pageIndices: <int>[],
        errorMessage: 'No pages selected',
      );
    }

    final sorted = indices.toList()..sort();
    return PdfPageRangeParseResult(pageIndices: List<int>.unmodifiable(sorted));
  }

  /// Resolves the ordered, deduplicated 0-based page indices selected by
  /// [options] for a document of [pageCount] pages.
  static List<int> resolvePageIndices({
    required PdfExportOptions options,
    required int pageCount,
    int currentPageIndex = 0,
    Set<int> bookmarkedPageIndices = const <int>{},
  }) {
    if (pageCount <= 0) return const <int>[];
    switch (options.pageRangeMode) {
      case PdfPageRangeMode.all:
        return List<int>.generate(pageCount, (i) => i, growable: false);
      case PdfPageRangeMode.current:
        return <int>[currentPageIndex.clamp(0, pageCount - 1)];
      case PdfPageRangeMode.bookmarked:
        final valid = <int>[
          for (final idx in bookmarkedPageIndices)
            if (idx >= 0 && idx < pageCount) idx,
        ]..sort();
        return List<int>.unmodifiable(valid);
      case PdfPageRangeMode.custom:
        return parseCustom(
          options.customPageRange,
          pageCount: pageCount,
        ).pageIndices;
    }
  }
}

/// User-configurable options for vector & rasterized PDF export.
final class PdfExportOptions {
  const PdfExportOptions({
    this.includeTemplate = true,
    this.includeBackgroundColor = true,
    this.pageRangeMode = PdfPageRangeMode.all,
    this.customPageRange = '',
    this.studyTapeMode = PdfStudyTapeMode.currentState,
    this.whiteboardMultiPageTiling = false,
    this.whiteboardTileFormat = PdfPageFormat.a4,
    this.whiteboardTileOverlapPt = 18.0,
    this.rasterizePages = false,
    this.rasterDpi = 150.0,
  });

  /// When true, draws vector ruling (lines, grid, dots, hexagonal) into the
  /// exported PDF. When false, exports only the strokes (and PDF backing).
  final bool includeTemplate;

  /// When true, fills vector pages with their page background color (white,
  /// cream, or dark). When false, keeps a clean white printable sheet.
  final bool includeBackgroundColor;

  /// Which pages of the notebook to include in the export.
  final PdfPageRangeMode pageRangeMode;

  /// User-supplied 1-based page range string when [pageRangeMode] is
  /// [PdfPageRangeMode.custom].
  final String customPageRange;

  /// How active-recall `TapePageObject` strips should be rendered on export.
  final PdfStudyTapeMode studyTapeMode;

  /// When true, large infinite whiteboards are split across multiple printable
  /// [whiteboardTileFormat] tiles with content-aware empty tile skipping.
  final bool whiteboardMultiPageTiling;

  /// Target page size for each tile when [whiteboardMultiPageTiling] is true.
  final PdfPageFormat whiteboardTileFormat;

  /// Overlap in PostScript points between adjacent whiteboard tiles so content
  /// near a tile edge remains legible when printed.
  final double whiteboardTileOverlapPt;

  /// When true, flattens each page into a high-resolution PNG raster embedded
  /// in the PDF for maximum print/viewer compatibility.
  final bool rasterizePages;

  /// Target resolution in DPI when [rasterizePages] is true (capped to a safe
  /// 2400px maximum dimension).
  final double rasterDpi;
}
