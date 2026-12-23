// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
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
    this.isPinned = false,
    this.isImportedCopy = false,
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
  final bool isPinned;
  final bool isImportedCopy;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get hasPdf => sourcePdfRelPath != null && sourcePdfRelPath!.isNotEmpty;
  bool get isWhiteboard => notebookType == NotebookType.whiteboard;
  bool get isDeleted => deletedAt != null;

  PageStyle get defaultPageStyle =>
      PageStyle(template: defaultTemplate, background: defaultBackground);

  Notebook copyWith({
    String? id,
    String? title,
    String? folderId,
    bool clearFolderId = false,
    NotebookType? notebookType,
    int? coverColorArgb,
    PaperTemplate? defaultTemplate,
    PageBackground? defaultBackground,
    String? sourcePdfRelPath,
    bool clearSourcePdfRelPath = false,
    bool? isFavorite,
    bool? isPinned,
    bool? isImportedCopy,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) => Notebook(
    id: id ?? this.id,
    title: title ?? this.title,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    notebookType: notebookType ?? this.notebookType,
    coverColorArgb: coverColorArgb ?? this.coverColorArgb,
    defaultTemplate: defaultTemplate ?? this.defaultTemplate,
    defaultBackground: defaultBackground ?? this.defaultBackground,
    sourcePdfRelPath: clearSourcePdfRelPath
        ? null
        : (sourcePdfRelPath ?? this.sourcePdfRelPath),
    isFavorite: isFavorite ?? this.isFavorite,
    isPinned: isPinned ?? this.isPinned,
    isImportedCopy: isImportedCopy ?? this.isImportedCopy,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
  );
}
