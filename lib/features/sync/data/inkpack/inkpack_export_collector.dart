// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../elements/data/elements_repository.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/folder.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/inkpack_import_models.dart';
import '../elements_inkpack_codec.dart';
import 'inkpack_models.dart';
import 'inkpack_security.dart';

/// Main-isolate collector that reads notebook, folder, page, asset, and
/// reusable element metadata from [LibraryRepository], [PageStorageService],
/// and [ElementsRepository] to build an isolate-safe
/// [InkpackExportCollectionSpec].
final class InkpackExportCollector {
  InkpackExportCollector({
    required this._repository,
    required this._storage,
    ElementsRepository? elementsRepository,
  }) : _elementsRepository =
           elementsRepository ??
           ElementsRepository(directories: _storage.directories);

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final ElementsRepository _elementsRepository;

  /// Collects metadata and file paths for a single active notebook and its
  /// ancestor folder chain.
  Future<InkpackExportCollectionSpec> collectNotebookSpec(
    String notebookId,
  ) async {
    final notebook = await _repository.getNotebook(notebookId);
    if (notebook == null || notebook.isDeleted) {
      throw InkpackException('Notebook not found: $notebookId');
    }
    final breadcrumb = notebook.folderId == null
        ? const <Folder>[]
        : await _repository.getFolderBreadcrumb(notebook.folderId);
    return _buildExportCollectionSpec(
      scope: InkpackScope.notebook,
      folders: breadcrumb,
      notebooks: <Notebook>[notebook],
    );
  }

  /// Collects metadata and file paths for all active folders and notebooks in
  /// the local library, ordering folders parent-first.
  Future<InkpackExportCollectionSpec> collectFullLibrarySpec() async {
    final folders = await _repository.getAllActiveFolders();
    final notebooks = await _repository.getAllActiveNotebooks();
    return _buildExportCollectionSpec(
      scope: InkpackScope.fullLibrary,
      folders: InkpackSecurity.sortDomainFoldersTopologically(folders),
      notebooks: notebooks,
    );
  }

  Future<InkpackExportCollectionSpec> _buildExportCollectionSpec({
    required InkpackScope scope,
    required List<Folder> folders,
    required List<Notebook> notebooks,
  }) async {
    final rootDir = await _storage.directories.rootDir();
    final folderDtos = <InkpackExportFolderDto>[
      for (final folder in folders)
        InkpackExportFolderDto(
          id: folder.id,
          parentId: folder.parentId,
          name: folder.name,
          colorArgb: folder.colorArgb,
          createdAtIso: folder.createdAt.toUtc().toIso8601String(),
          updatedAtIso: folder.updatedAt.toUtc().toIso8601String(),
        ),
    ];

    final notebookDtos = <InkpackExportNotebookDto>[];
    for (final notebook in notebooks) {
      notebookDtos.add(await _collectNotebookDto(notebook, rootDir));
    }

    final elementDtos = scope == InkpackScope.fullLibrary
        ? await ElementsInkpackCodec.collectExportDtos(_elementsRepository)
        : const <InkpackExportElementDto>[];

    return InkpackExportCollectionSpec(
      scopeName: scope.name,
      exportedAtIso: DateTime.now().toUtc().toIso8601String(),
      folders: folderDtos,
      notebooks: notebookDtos,
      elements: elementDtos,
    );
  }

  Future<InkpackExportNotebookDto> _collectNotebookDto(
    Notebook notebook,
    Directory rootDir,
  ) async {
    InkpackSecurity.validateSingleSegment(notebook.id, 'notebookId');

    final breadcrumb = notebook.folderId == null
        ? const <Folder>[]
        : await _repository.getFolderBreadcrumb(notebook.folderId);
    final folderPath = <String>[for (final f in breadcrumb) f.name];

    String? sourcePdfDiskPath;
    if (notebook.hasPdf) {
      final pdfFile = await _storage.resolveFile(notebook.sourcePdfRelPath!);
      if (await pdfFile.exists()) {
        sourcePdfDiskPath = pdfFile.path;
      }
    }

    final pages = await _repository.getActivePages(notebook.id);
    final pageDtos = <InkpackExportPageDto>[];
    for (final page in pages) {
      InkpackSecurity.validateSingleSegment(page.id, 'pageId');

      String? inkDiskPath;
      final inkFile = await _storage.resolveFile(page.inkFileRelPath);
      if (await inkFile.exists()) {
        inkDiskPath = inkFile.path;
      }

      String? sidecarDiskPath;
      final sidecarRelPath = PageStorageService.relativeSidecarPath(
        notebook.id,
        page.id,
      );
      final sidecarFile = await _storage.resolveFile(sidecarRelPath);
      if (await sidecarFile.exists()) {
        sidecarDiskPath = sidecarFile.path;
      }

      pageDtos.add(
        InkpackExportPageDto(
          id: page.id,
          pageIndex: page.pageIndex,
          widthPt: page.widthPt,
          heightPt: page.heightPt,
          templateName: page.style.template.name,
          backgroundName: page.style.background.name,
          pdfPageNumber: page.pdfPageNumber,
          createdAtIso: page.createdAt.toUtc().toIso8601String(),
          updatedAtIso: page.updatedAt.toUtc().toIso8601String(),
          inkDiskPath: inkDiskPath,
          sidecarDiskPath: sidecarDiskPath,
        ),
      );
    }

    final assetDtos = await _collectNotebookAssets(notebook.id, rootDir);

    return InkpackExportNotebookDto(
      notebookId: notebook.id,
      title: notebook.title,
      folderId: notebook.folderId,
      folderPath: folderPath,
      notebookTypeName: notebook.notebookType.name,
      coverColorArgb: notebook.coverColorArgb,
      defaultTemplateName: notebook.defaultTemplate.name,
      defaultBackgroundName: notebook.defaultBackground.name,
      isFavorite: notebook.isFavorite,
      isPinned: notebook.isPinned,
      createdAtIso: notebook.createdAt.toUtc().toIso8601String(),
      updatedAtIso: notebook.updatedAt.toUtc().toIso8601String(),
      sourcePdfDiskPath: sourcePdfDiskPath,
      pages: pageDtos,
      assets: assetDtos,
    );
  }

  Future<List<InkpackExportAssetDto>> _collectNotebookAssets(
    String notebookId,
    Directory rootDir,
  ) async {
    final assetDtos = <InkpackExportAssetDto>[];
    final assetsDir = Directory(
      p.join(rootDir.path, 'notebooks', notebookId, 'assets'),
    );
    if (!await assetsDir.exists()) return assetDtos;

    final entities = await assetsDir.list(followLinks: false).toList();
    entities.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
    for (final entity in entities) {
      if (entity is! File) continue;
      final fileName = p.basename(entity.path);
      if (InkpackSecurity.isIgnoredAssetFileName(fileName) ||
          InkpackSecurity.isForbiddenSqlitePath(fileName)) {
        continue;
      }
      InkpackSecurity.validateSingleSegment(fileName, 'asset fileName');
      assetDtos.add(
        InkpackExportAssetDto(fileName: fileName, diskPath: entity.path),
      );
    }
    return assetDtos;
  }
}
