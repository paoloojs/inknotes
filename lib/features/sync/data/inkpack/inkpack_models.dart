// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Exception thrown when exporting or importing an `.inkpack` archive fails
/// validation, integrity verification, or filesystem I/O.
final class InkpackException implements Exception {
  const InkpackException(this.message);

  final String message;

  @override
  String toString() => 'InkpackException: $message';
}

/// Shared format and streaming I/O constants for `.inkpack` archives.
abstract final class InkpackFormatConstants {
  static const int formatVersion = 1;
  static const int defaultMaxDecompressedBytes = 256 * 1024 * 1024;
  static const int defaultMaxEntryCount = 20000;
  static const int manifestSchemaVersion = 1;
  static const int ioBufferSize = 64 * 1024;
}

/// Immutable main-isolate snapshot of folders, notebooks, pages, assets, and
/// optional reusable elements ready to be dispatched to the background export
/// isolate.
final class InkpackExportCollectionSpec {
  const InkpackExportCollectionSpec({
    required this.scopeName,
    required this.exportedAtIso,
    required this.folders,
    required this.notebooks,
    this.elements = const <InkpackExportElementDto>[],
  });

  final String scopeName;
  final String exportedAtIso;
  final List<InkpackExportFolderDto> folders;
  final List<InkpackExportNotebookDto> notebooks;
  final List<InkpackExportElementDto> elements;
}

/// Isolate-safe request payload for streaming `.inkpack` archive encoding.
final class InkpackExportJobRequest {
  const InkpackExportJobRequest({
    required this.scopeName,
    required this.exportedAtIso,
    required this.outputTempPath,
    required this.folders,
    required this.notebooks,
    this.elements = const <InkpackExportElementDto>[],
  });

  final String scopeName;
  final String exportedAtIso;
  final String outputTempPath;
  final List<InkpackExportFolderDto> folders;
  final List<InkpackExportNotebookDto> notebooks;
  final List<InkpackExportElementDto> elements;
}

/// Isolate-safe folder metadata DTO for `inkpack.json` serialization.
final class InkpackExportFolderDto {
  const InkpackExportFolderDto({
    required this.id,
    required this.parentId,
    required this.name,
    required this.colorArgb,
    required this.createdAtIso,
    required this.updatedAtIso,
  });

  final String id;
  final String? parentId;
  final String name;
  final int colorArgb;
  final String createdAtIso;
  final String updatedAtIso;
}

/// Isolate-safe notebook metadata and disk-path DTO for archive encoding.
final class InkpackExportNotebookDto {
  const InkpackExportNotebookDto({
    required this.notebookId,
    required this.title,
    required this.folderId,
    required this.folderPath,
    required this.notebookTypeName,
    required this.coverColorArgb,
    required this.defaultTemplateName,
    required this.defaultBackgroundName,
    required this.isFavorite,
    required this.isPinned,
    required this.createdAtIso,
    required this.updatedAtIso,
    required this.sourcePdfDiskPath,
    required this.pages,
    required this.assets,
  });

  final String notebookId;
  final String title;
  final String? folderId;
  final List<String> folderPath;
  final String notebookTypeName;
  final int coverColorArgb;
  final String defaultTemplateName;
  final String defaultBackgroundName;
  final bool isFavorite;
  final bool isPinned;
  final String createdAtIso;
  final String updatedAtIso;
  final String? sourcePdfDiskPath;
  final List<InkpackExportPageDto> pages;
  final List<InkpackExportAssetDto> assets;
}

/// Isolate-safe page metadata and disk-path DTO for archive encoding.
final class InkpackExportPageDto {
  const InkpackExportPageDto({
    required this.id,
    required this.pageIndex,
    required this.widthPt,
    required this.heightPt,
    required this.templateName,
    required this.backgroundName,
    required this.pdfPageNumber,
    required this.createdAtIso,
    required this.updatedAtIso,
    required this.inkDiskPath,
    required this.sidecarDiskPath,
  });

  final String id;
  final int pageIndex;
  final double widthPt;
  final double heightPt;
  final String templateName;
  final String backgroundName;
  final int? pdfPageNumber;
  final String createdAtIso;
  final String updatedAtIso;
  final String? inkDiskPath;
  final String? sidecarDiskPath;
}

/// Isolate-safe asset filename and disk-path DTO for archive encoding.
final class InkpackExportAssetDto {
  const InkpackExportAssetDto({required this.fileName, required this.diskPath});

  final String fileName;
  final String diskPath;
}

/// Isolate-safe reusable element metadata and disk-path DTO for archive
/// encoding under `elements/`.
final class InkpackExportElementDto {
  const InkpackExportElementDto({
    required this.id,
    required this.title,
    required this.category,
    required this.tags,
    required this.createdAtIso,
    required this.updatedAtIso,
    required this.width,
    required this.height,
    required this.strokeCount,
    required this.objectCount,
    required this.inkDiskPath,
    required this.objectsDiskPath,
  });

  final String id;
  final String title;
  final String category;
  final List<String> tags;
  final String createdAtIso;
  final String updatedAtIso;
  final double width;
  final double height;
  final int strokeCount;
  final int objectCount;
  final String? inkDiskPath;
  final String? objectsDiskPath;
}

/// Summary returned by the background export isolate after finishing ZIP output.
final class InkpackExportJobSummary {
  const InkpackExportJobSummary({
    required this.notebookCount,
    required this.pageCount,
    required this.assetCount,
    required this.totalBytes,
    this.elementsCount = 0,
  });

  final int notebookCount;
  final int pageCount;
  final int assetCount;
  final int totalBytes;
  final int elementsCount;
}

/// Isolate-safe request payload for `.inkpack` extraction and validation.
final class InkpackImportJobRequest {
  const InkpackImportJobRequest({
    required this.archiveFilePath,
    required this.stagingDirPath,
    required this.maxDecompressedBytes,
    this.maxEntryCount = InkpackFormatConstants.defaultMaxEntryCount,
  });

  final String archiveFilePath;
  final String stagingDirPath;
  final int maxDecompressedBytes;
  final int maxEntryCount;
}

/// Metadata for a single ZIP entry streamed to a flat staging file on disk.
final class InkpackStagedArchiveEntry {
  const InkpackStagedArchiveEntry({
    required this.diskPath,
    required this.sha256Hex,
    required this.byteLength,
  });

  final String diskPath;
  final String sha256Hex;
  final int byteLength;
}
