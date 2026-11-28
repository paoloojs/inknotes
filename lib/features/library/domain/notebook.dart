import '../../editor/domain/editor_tool_state.dart';

/// Document kind stored in Drift (`notebookType` column) so future infinite
/// whiteboards can coexist seamlessly with paginated notebooks.
enum NotebookType {
  notebook('Quaderno'),
  whiteboard('Lavagna');

  const NotebookType(this.label);

  final String label;

  static NotebookType fromStorageName(String? value) {
    if (value == null) return NotebookType.notebook;
    for (final t in NotebookType.values) {
      if (t.name == value) return t;
    }
    return NotebookType.notebook;
  }
}

/// Domain entity for a local notebook stored in Drift + filesystem.
final class Notebook {
  const Notebook({
    required this.id,
    required this.title,
    this.folderId,
    this.notebookType = NotebookType.notebook,
    this.coverColorArgb = 0xFF1E293B,
    this.defaultTemplate = PaperTemplate.dotted,
    this.defaultBackground = PageBackground.white,
    this.sourcePdfRelPath,
    this.isFavorite = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String title;
  final String? folderId;
  final NotebookType notebookType;
  final int coverColorArgb;
  final PaperTemplate defaultTemplate;
  final PageBackground defaultBackground;
  final String? sourcePdfRelPath;
  final bool isFavorite;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get hasPdf => sourcePdfRelPath != null && sourcePdfRelPath!.isNotEmpty;
  bool get isDeleted => deletedAt != null;

  PageStyle get defaultPageStyle => PageStyle(
        template: defaultTemplate,
        background: defaultBackground,
      );
}
