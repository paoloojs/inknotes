// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../editor/domain/editor_tool_state.dart';

/// Domain entity representing a persisted page row inside a [Notebook].
final class PageRecord {
  const PageRecord({
    required this.id,
    required this.notebookId,
    required this.pageIndex,
    required this.widthPt,
    required this.heightPt,
    required this.style,
    this.pdfPageNumber,
    required this.inkFileRelPath,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String notebookId;
  final int pageIndex;
  final double widthPt;
  final double heightPt;
  final PageStyle style;
  final int? pdfPageNumber;
  final String inkFileRelPath;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;
  bool get hasPdfPage => pdfPageNumber != null;
}

/// Kind of soft-deleted entity surfaced in the Trash UI.
enum TrashItemKind { folder, notebook, page }

/// Unified entry for the local Trash view allowing recovery or permanent purge.
///
/// Carries only structured domain metadata — all user-visible labels (kind
/// badges, page titles, parent notebook attribution) are formatted in the UI
/// layer via `AppLocalizations` (`l10n_helpers.dart`).
final class TrashItem {
  const TrashItem({
    required this.id,
    required this.kind,
    required this.deletedAt,
    this.title,
    this.hasPdf = false,
    this.pageIndex,
    this.parentNotebookId,
    this.parentNotebookTitle,
  });

  final String id;
  final TrashItemKind kind;
  final DateTime deletedAt;

  /// Raw user-defined name for folders and notebooks (`null` for pages, whose
  /// display title is derived from [pageIndex] via `AppLocalizations`).
  final String? title;

  /// Whether a trashed [TrashItemKind.notebook] is backed by an imported PDF.
  final bool hasPdf;

  /// Zero-based page index for [TrashItemKind.page] items.
  final int? pageIndex;

  /// Owning active notebook ID for [TrashItemKind.page] items.
  final String? parentNotebookId;

  /// Raw title of the owning active notebook for [TrashItemKind.page] items.
  final String? parentNotebookTitle;
}
