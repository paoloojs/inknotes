// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/ink_engine/ink_engine.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';

/// Pure, stateless index and metadata policies for [NotebookEditorState] and
/// its coordinators.
abstract final class NotebookEditorPolicies {
  /// Default A4 page width in PDF points.
  static const double defaultA4Width = 595.0;

  /// Default A4 page height in PDF points.
  static const double defaultA4Height = 842.0;

  /// Returns [value] when finite and strictly positive, otherwise [fallback].
  static double sanitizePageDimension(double value, double fallback) =>
      value.isFinite && value > 0 ? value : fallback;

  /// Resolves the initial active page index when opening a persisted notebook.
  ///
  /// Priority:
  /// 1. Explicit non-empty [initialPageId] matching a loaded page.
  /// 2. Explicit [initialPageIndex] (when [initialPageId] is absent or missing).
  /// 3. Persisted [savedPageIndex].
  ///
  /// The result is clamped into `0..pages.length - 1` (or `0` when [pages] is
  /// empty).
  static int resolveInitialPageIndex({
    required List<EditorPageSession> pages,
    required int savedPageIndex,
    String? initialPageId,
    int? initialPageIndex,
  }) {
    if (pages.isEmpty) return 0;

    var resolved = savedPageIndex;
    final trimmedId = initialPageId?.trim();
    if (trimmedId != null && trimmedId.isNotEmpty) {
      final byId = pages.indexWhere((pg) => pg.id == trimmedId);
      if (byId != -1) {
        resolved = byId;
      } else if (initialPageIndex != null) {
        resolved = initialPageIndex;
      }
    } else if (initialPageIndex != null) {
      resolved = initialPageIndex;
    }

    return resolved.clamp(0, pages.length - 1);
  }

  /// Computes the active page index immediately after removing the page at
  /// [deletedIndex], given [remainingPageCount] pages remain.
  static int computePostDeletePageIndex({
    required int deletedIndex,
    required int currentPageIndex,
    required int remainingPageCount,
  }) {
    if (remainingPageCount <= 0) return 0;
    if (currentPageIndex >= remainingPageCount) {
      return remainingPageCount - 1;
    }
    if (deletedIndex < currentPageIndex) {
      return currentPageIndex - 1;
    }
    return currentPageIndex;
  }

  /// Resolves fallback `(width, height)` for the replacement blank page created
  /// when the last remaining page in a notebook is deleted.
  static ({double width, double height}) resolveReplacementDimensions({
    required EditorPageSession removed,
    required double defaultWidth,
    required double defaultHeight,
  }) => (
    width: sanitizePageDimension(removed.visualWidth, defaultWidth),
    height: sanitizePageDimension(removed.visualHeight, defaultHeight),
  );

  /// Normalizes a manual outline heading by trimming whitespace and collapsing
  /// empty strings to `null`.
  static String? normalizeOutlineTitle(String? rawTitle) {
    final trimmed = rawTitle?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// Advances clockwise quarter-turn rotation by 90 degrees (`0 -> 1 -> 2 -> 3 -> 0`).
  static int nextRotationQuarterTurns(int currentQuarterTurns) =>
      (currentQuarterTurns + 1) % 4;
}

/// Shared mutable session state for an open notebook editor, read by
/// `NotebookEditorController` and mutated by its cohesive coordinators.
final class NotebookEditorState {
  NotebookEditorState({
    required this.title,
    required this.notebookType,
    required this.defaultStyle,
    required double defaultPageWidth,
    required double defaultPageHeight,
  }) : defaultPageWidth = NotebookEditorPolicies.sanitizePageDimension(
         defaultPageWidth,
         NotebookEditorPolicies.defaultA4Width,
       ),
       defaultPageHeight = NotebookEditorPolicies.sanitizePageDimension(
         defaultPageHeight,
         NotebookEditorPolicies.defaultA4Height,
       );

  final List<EditorPageSession> pages = <EditorPageSession>[];

  String title;
  NotebookType notebookType;
  PageStyle defaultStyle;
  double defaultPageWidth;
  double defaultPageHeight;

  int currentPageIndex = 0;
  bool isLoading = false;
  bool isImportingPdf = false;
  bool pdfUnlockCancelled = false;
  bool isDisposed = false;
  int templateRevision = 0;
  int navigationRevision = 0;

  bool get isWhiteboard => notebookType == NotebookType.whiteboard;
  int get pageCount => pages.length;
  bool get hasPages => pages.isNotEmpty;
  EditorPageSession get currentPage => pages[currentPageIndex];
  bool get canGoPrevious => currentPageIndex > 0;
  bool get canGoNext => currentPageIndex < pages.length - 1;
  int get bookmarkedCount => pages.where((pg) => pg.isBookmarked).length;
  int get hydratedPageCount => pages.where((pg) => pg.isHydrated).length;
  bool get hasAnyPdfPages => pages.any((pg) => pg.hasPdf);

  /// Computes the tight union bounds of all strokes and objects on the active
  /// page (or `null` when empty or no pages exist).
  Rect2D? computeCurrentPageContentBounds() =>
      hasPages ? currentPage.computeContentBounds() : null;
}
