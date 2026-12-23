// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../core/document_model/document_model.dart';
import '../../library/domain/notebook.dart';

/// Scope of an `.inkpack` portable archive.
enum InkpackScope { notebook, fullLibrary }

/// Resolution strategy when an imported `.inkpack` notebook shares an ID with
/// an existing local notebook.
enum InkpackCollisionPolicy {
  /// Skip the incoming notebook and keep the local copy untouched.
  skip,

  /// Atomically replace the existing local notebook and its pages/assets with
  /// the archive version (with rollback if any step fails).
  overwrite,

  /// Import the archive notebook under a fresh UUID alongside the existing
  /// local notebook, preserving its original title cleanly and setting
  /// [Notebook.isImportedCopy] to `true` for localized UI badge rendering.
  importAsCopy,
}

/// Describes a single colliding notebook discovered during pre-import
/// inspection of an `.inkpack` archive.
final class InkpackCollisionEntry {
  const InkpackCollisionEntry({
    required this.notebookId,
    required this.incomingTitle,
    required this.existingTitle,
    required this.incomingPageCount,
    required this.existingPageCount,
  });

  final String notebookId;
  final String incomingTitle;
  final String existingTitle;
  final int incomingPageCount;
  final int existingPageCount;
}

/// Summary returned by `InkpackService.inspectInkpack` before committing any
/// mutation to local storage or SQLite.
final class InkpackInspectionResult {
  const InkpackInspectionResult({
    required this.scope,
    required this.foldersCount,
    required this.notebookCount,
    required this.totalPagesCount,
    required this.collisions,
  });

  final InkpackScope scope;
  final int foldersCount;
  final int notebookCount;
  final int totalPagesCount;
  final List<InkpackCollisionEntry> collisions;

  bool get hasCollisions => collisions.isNotEmpty;
}

/// Summary of a completed `.inkpack` export written to disk.
final class InkpackExportResult {
  const InkpackExportResult({
    required this.archivePath,
    required this.notebookCount,
    required this.pageCount,
    required this.assetCount,
    required this.totalBytes,
  });

  final String archivePath;
  final int notebookCount;
  final int pageCount;
  final int assetCount;
  final int totalBytes;
}

/// Summary of a completed `.inkpack` import committed into the local library.
final class InkpackImportResult {
  const InkpackImportResult({
    required this.importedNotebooks,
    required this.importedFoldersCount,
    required this.importedPagesCount,
    required this.renamedDueToCollisionCount,
    this.skippedDueToCollisionCount = 0,
    this.overwrittenDueToCollisionCount = 0,
    this.copiedDueToCollisionCount = 0,
  });

  final List<Notebook> importedNotebooks;
  final int importedFoldersCount;
  final int importedPagesCount;

  /// Backwards-compatible alias equal to [copiedDueToCollisionCount].
  final int renamedDueToCollisionCount;
  final int skippedDueToCollisionCount;
  final int overwrittenDueToCollisionCount;
  final int copiedDueToCollisionCount;
}

/// Validated staging plan produced by the `.inkpack` validation isolate and
/// consumed by `InkpackImportCommitter`.
final class InkpackStagedPlan {
  const InkpackStagedPlan({
    required this.scope,
    required this.folders,
    required this.notebooks,
  });

  final InkpackScope scope;
  final List<InkpackStagedFolder> folders;
  final List<InkpackStagedNotebook> notebooks;
}

/// Validated folder entry extracted from `inkpack.json`.
final class InkpackStagedFolder {
  const InkpackStagedFolder({
    required this.id,
    required this.parentId,
    required this.name,
    required this.colorArgb,
  });

  final String id;
  final String? parentId;
  final String name;
  final int colorArgb;
}

/// Validated notebook package with staged file paths on disk.
final class InkpackStagedNotebook {
  const InkpackStagedNotebook({
    required this.notebookId,
    required this.title,
    required this.folderId,
    required this.folderPath,
    required this.notebookType,
    required this.coverColorArgb,
    required this.defaultTemplate,
    required this.defaultBackground,
    required this.isFavorite,
    required this.isPinned,
    required this.createdAt,
    required this.updatedAt,
    required this.stagedSourcePdfPath,
    required this.pages,
    required this.stagedAssetsByFileName,
  });

  final String notebookId;
  final String title;
  final String? folderId;
  final List<String> folderPath;
  final NotebookType notebookType;
  final int coverColorArgb;
  final PaperTemplate defaultTemplate;
  final PageBackground defaultBackground;
  final bool isFavorite;
  final bool isPinned;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? stagedSourcePdfPath;
  final List<InkpackStagedPage> pages;
  final Map<String, String> stagedAssetsByFileName;
}

/// Validated page entry with staged `.ink` path and decoded sidecar payload.
final class InkpackStagedPage {
  const InkpackStagedPage({
    required this.id,
    required this.pageIndex,
    required this.widthPt,
    required this.heightPt,
    required this.templateType,
    required this.backgroundType,
    required this.pdfPageNumber,
    required this.createdAt,
    required this.updatedAt,
    required this.stagedInkPath,
    required this.sidecar,
  });

  final String id;
  final int pageIndex;
  final double widthPt;
  final double heightPt;
  final PaperTemplate templateType;
  final PageBackground backgroundType;
  final int? pdfPageNumber;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? stagedInkPath;
  final PageSidecarData? sidecar;
}
