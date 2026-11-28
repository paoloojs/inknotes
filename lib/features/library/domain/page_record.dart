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
enum TrashItemKind {
  folder,
  notebook,
  page,
}

/// Unified entry for the local Trash view allowing recovery or permanent purge.
final class TrashItem {
  const TrashItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.deletedAt,
    this.parentNotebookId,
  });

  final String id;
  final TrashItemKind kind;
  final String title;
  final String subtitle;
  final DateTime deletedAt;
  final String? parentNotebookId;
}
