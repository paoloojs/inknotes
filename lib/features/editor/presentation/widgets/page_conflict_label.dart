// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/document_model/page_conflict_metadata.dart';
import '../../../../l10n/app_localizations.dart';

/// Formats localized user-facing headings for sync conflict page copies,
/// supporting both structured metadata (`isConflictCopy` +
/// `conflictSourcePageIndex`) and legacy `"[Conflict] ..."` sidecars.
abstract final class PageConflictLabelFormatter {
  /// Formats a localized heading for an outline row or conflict summary.
  static String formatHeading(
    AppLocalizations l10n, {
    required int pageIndex,
    required bool isConflictCopy,
    int? conflictSourcePageIndex,
    String? rawOutlineTitle,
  }) {
    final effectiveConflict = PageConflictMetadata.isEffectiveConflict(
      isConflictCopy: isConflictCopy,
      rawOutlineTitle: rawOutlineTitle,
    );
    final cleanTitle = PageConflictMetadata.cleanOutlineTitle(
      isConflictCopy: isConflictCopy,
      rawOutlineTitle: rawOutlineTitle,
    );
    if (!effectiveConflict) {
      return cleanTitle ?? l10n.internalLinkDefaultLabel(pageIndex + 1);
    }
    if (cleanTitle != null && cleanTitle.isNotEmpty) {
      return l10n.pageConflictLabelWithTitle(cleanTitle);
    }
    final sourceIdx =
        PageConflictMetadata.effectiveSourcePageIndex(
          isConflictCopy: isConflictCopy,
          conflictSourcePageIndex: conflictSourcePageIndex,
          rawOutlineTitle: rawOutlineTitle,
        ) ??
        pageIndex;
    return l10n.pageConflictLabelPage(sourceIdx + 1);
  }
}
