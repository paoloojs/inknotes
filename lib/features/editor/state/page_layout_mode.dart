// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Page presentation layout mode for standard multi-page notebooks.
///
/// Infinite whiteboards always resolve to [EditorPageLayoutMode.singlePage]
/// via [PageSpreadLayout.effectiveMode].
enum EditorPageLayoutMode {
  singlePage,
  twoPageSpread;

  /// Parses a persisted storage name into an [EditorPageLayoutMode], falling
  /// back to [EditorPageLayoutMode.singlePage] for unknown or null values.
  static EditorPageLayoutMode fromStorageName(String? value) {
    if (value == null) return EditorPageLayoutMode.singlePage;
    for (final mode in EditorPageLayoutMode.values) {
      if (mode.name == value) return mode;
    }
    return EditorPageLayoutMode.singlePage;
  }
}

/// Immutable pair of 0-based notebook page indices forming a single two-page
/// spread. When a notebook has an odd page count, the final spread carries
/// `rightPageIndex == null`.
final class PageSpreadPair {
  const PageSpreadPair({required this.leftPageIndex, this.rightPageIndex});

  final int leftPageIndex;
  final int? rightPageIndex;

  bool get hasRightPage => rightPageIndex != null;

  List<int> get pageIndices => rightPageIndex == null
      ? <int>[leftPageIndex]
      : <int>[leftPageIndex, rightPageIndex!];

  bool containsPage(int pageIndex) =>
      pageIndex == leftPageIndex || pageIndex == rightPageIndex;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PageSpreadPair &&
          other.leftPageIndex == leftPageIndex &&
          other.rightPageIndex == rightPageIndex);

  @override
  int get hashCode => Object.hash(leftPageIndex, rightPageIndex);

  @override
  String toString() =>
      'PageSpreadPair(leftPageIndex: $leftPageIndex, '
      'rightPageIndex: $rightPageIndex)';
}

/// Pure-Dart layout and navigation math for grouping notebook pages into
/// side-by-side two-page spreads (`(0, 1)`, `(2, 3)`, `(4, 5)`...).
final class PageSpreadLayout {
  const PageSpreadLayout._();

  /// Resolves the active layout mode for a document. Infinite whiteboards
  /// always force [EditorPageLayoutMode.singlePage].
  static EditorPageLayoutMode effectiveMode({
    required EditorPageLayoutMode preferredMode,
    required bool isWhiteboard,
  }) => isWhiteboard ? EditorPageLayoutMode.singlePage : preferredMode;

  /// Groups `0..pageCount-1` into sequential [PageSpreadPair]s.
  ///
  /// Returns an empty list when `pageCount <= 0`. For odd page counts, the
  /// final pair has `rightPageIndex == null`.
  static List<PageSpreadPair> buildPairs(int pageCount) {
    if (pageCount <= 0) return const <PageSpreadPair>[];
    final pairs = <PageSpreadPair>[];
    for (var i = 0; i < pageCount; i += 2) {
      pairs.add(
        PageSpreadPair(
          leftPageIndex: i,
          rightPageIndex: i + 1 < pageCount ? i + 1 : null,
        ),
      );
    }
    return pairs;
  }

  /// Total number of spreads required to display [pageCount] pages.
  static int spreadCount(int pageCount) =>
      pageCount <= 0 ? 0 : (pageCount + 1) ~/ 2;

  /// 0-based spread index containing [pageIndex] within a [pageCount]-page
  /// notebook.
  static int spreadIndexForPage(int pageIndex, int pageCount) =>
      pageCount <= 0 ? 0 : pageIndex.clamp(0, pageCount - 1) ~/ 2;

  /// Returns the [PageSpreadPair] containing [pageIndex] in a [pageCount]-page
  /// notebook. Falls back to `PageSpreadPair(leftPageIndex: 0)` when
  /// `pageCount <= 0`.
  static PageSpreadPair pairForPage(int pageIndex, int pageCount) {
    if (pageCount <= 0) {
      return const PageSpreadPair(leftPageIndex: 0);
    }
    final clamped = pageIndex.clamp(0, pageCount - 1);
    final left = (clamped ~/ 2) * 2;
    final right = left + 1 < pageCount ? left + 1 : null;
    return PageSpreadPair(leftPageIndex: left, rightPageIndex: right);
  }

  /// Target left-page index for stepping to the previous spread, or `null` if
  /// already on the first spread (or when `pageCount <= 0`).
  static int? previousSpreadPageIndex(int currentPageIndex, int pageCount) {
    if (pageCount <= 0) return null;
    final spreadIdx = spreadIndexForPage(currentPageIndex, pageCount);
    if (spreadIdx <= 0) return null;
    return (spreadIdx - 1) * 2;
  }

  /// Target left-page index for stepping to the next spread, or `null` if
  /// already on the final spread (or when `pageCount <= 0`).
  static int? nextSpreadPageIndex(int currentPageIndex, int pageCount) {
    if (pageCount <= 0) return null;
    final spreadIdx = spreadIndexForPage(currentPageIndex, pageCount);
    if (spreadIdx + 1 >= spreadCount(pageCount)) return null;
    return (spreadIdx + 1) * 2;
  }

  /// Whether navigating to a previous spread is possible.
  static bool canGoPreviousSpread(int currentPageIndex, int pageCount) =>
      previousSpreadPageIndex(currentPageIndex, pageCount) != null;

  /// Whether navigating to a next spread is possible.
  static bool canGoNextSpread(int currentPageIndex, int pageCount) =>
      nextSpreadPageIndex(currentPageIndex, pageCount) != null;

  /// Formats the human-readable page indicator label for the active [mode].
  static String formatPageRangeLabel({
    required int currentPageIndex,
    required int pageCount,
    required EditorPageLayoutMode mode,
  }) {
    if (pageCount <= 0) return '0 / 0';
    if (mode == EditorPageLayoutMode.singlePage) {
      final idx = currentPageIndex.clamp(0, pageCount - 1);
      return '${idx + 1}/$pageCount';
    }
    final pair = pairForPage(currentPageIndex, pageCount);
    if (pair.rightPageIndex != null) {
      return '${pair.leftPageIndex + 1}\u2013${pair.rightPageIndex! + 1} / $pageCount';
    }
    return '${pair.leftPageIndex + 1} / $pageCount';
  }
}
