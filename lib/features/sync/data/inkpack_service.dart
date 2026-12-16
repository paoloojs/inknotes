import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../shared/platform/app_directories.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../editor/domain/page_objects.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/folder.dart';
import '../../library/domain/notebook.dart';
import '../../library/domain/page_record.dart';

/// Scope of an `.inkpack` portable archive.
enum InkpackScope { notebook, fullLibrary }

/// Exception thrown when exporting or importing an `.inkpack` archive fails
/// validation, integrity verification, or filesystem I/O.
final class InkpackException implements Exception {
  const InkpackException(this.message);

  final String message;

  @override
  String toString() => 'InkpackException: $message';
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
  });

  final List<Notebook> importedNotebooks;
  final int importedFoldersCount;
  final int importedPagesCount;
  final int renamedDueToCollisionCount;
}

/// Pure-Dart offline service for building, validating, and importing portable
/// `.inkpack` ZIP archives (single-notebook or full-library snapshots).
///
/// Archives never contain `library.sqlite`, stream entries directly between
/// disk and ZIP in background isolates via [Isolate.run], and verify SHA-256
/// checksums plus `INK1` binary integrity before mutating local storage or
/// SQLite.
final class InkpackService {
  InkpackService({
    required this._repository,
    required this._storage,
    Uuid? uuid,
    this._tempBaseDir,
  }) : _uuid = uuid ?? const Uuid();

  static const int formatVersion = 1;
  static const int defaultMaxDecompressedBytes = 256 * 1024 * 1024;
  static const int _manifestSchemaVersion = 1;
  static const int _ioBufferSize = 64 * 1024;

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;
  final Directory? _tempBaseDir;

  /// Builds an `.inkpack` archive containing a single notebook, its ancestor
  /// folder metadata, pages (`.ink` + sanitized `.json` sidecars),
  /// `source.pdf`, and local image assets, returning its bytes.
  ///
  /// Internally streams the archive to a temporary file on disk in a
  /// background isolate and cleans up the temporary file before returning.
  Future<Uint8List> buildNotebookInkpackBytes(String notebookId) async {
    final spec = await _collectNotebookExportSpec(notebookId);
    return _buildArchiveBytesViaStreamingTempFile(spec);
  }

  /// Builds an `.inkpack` archive containing all active folders and notebooks
  /// in the local library, returning its bytes.
  ///
  /// Internally streams the archive to a temporary file on disk in a
  /// background isolate and cleans up the temporary file before returning.
  Future<Uint8List> buildFullLibraryInkpackBytes() async {
    final spec = await _collectFullLibraryExportSpec();
    return _buildArchiveBytesViaStreamingTempFile(spec);
  }

  /// Exports a single notebook to [destinationFilePath] atomically using
  /// disk-streamed ZIP encoding inside a background isolate.
  Future<InkpackExportResult> exportNotebookToInkpack({
    required String notebookId,
    required String destinationFilePath,
  }) async {
    final spec = await _collectNotebookExportSpec(notebookId);
    return _exportSpecToFileAtomically(
      spec: spec,
      destinationFilePath: destinationFilePath,
    );
  }

  /// Exports the full active library to [destinationFilePath] atomically using
  /// disk-streamed ZIP encoding inside a background isolate.
  Future<InkpackExportResult> exportFullLibraryToInkpack({
    required String destinationFilePath,
  }) async {
    final spec = await _collectFullLibraryExportSpec();
    return _exportSpecToFileAtomically(
      spec: spec,
      destinationFilePath: destinationFilePath,
    );
  }

  /// Reads an `.inkpack` file from [archiveFilePath], streams and validates it
  /// completely inside a background isolate against a temporary staging
  /// directory, and commits its contents non-destructively into the local
  /// library.
  Future<InkpackImportResult> importInkpack({
    required String archiveFilePath,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
  }) async {
    if (maxDecompressedBytes <= 0) {
      throw const InkpackException(
        'maxDecompressedBytes must be a positive integer.',
      );
    }

    final archiveFile = File(archiveFilePath);
    if (!await archiveFile.exists()) {
      throw InkpackException('Archive file not found: $archiveFilePath');
    }

    final int archiveLength;
    try {
      archiveLength = await archiveFile.length();
    } on FileSystemException catch (e) {
      throw InkpackException(
        'Failed to inspect archive "$archiveFilePath": ${e.message}',
      );
    }
    if (archiveLength <= 0) {
      throw const InkpackException('Archive payload is empty.');
    }

    final stagingDir = await _createTempDirectory('inkpack_stage_');
    try {
      final request = _ImportJobRequest(
        archiveFilePath: archiveFilePath,
        stagingDirPath: stagingDir.path,
        maxDecompressedBytes: maxDecompressedBytes,
      );
      final plan = await Isolate.run(
        () => _runImportValidationIsolate(request),
      );
      return await _commitValidatedImportPlan(plan);
    } finally {
      await _deleteDirectorySafely(stagingDir);
    }
  }

  /// Validates an in-memory `.inkpack` ZIP payload and imports its contents
  /// non-destructively into the local library.
  ///
  /// Writes [archiveBytes] to a temporary file and delegates to [importInkpack]
  /// so all decompression, security checks, SHA-256 verification, and `INK1`
  /// validation stream through the background isolate with bounded RAM.
  Future<InkpackImportResult> importInkpackBytes(
    Uint8List archiveBytes, {
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
  }) async {
    if (maxDecompressedBytes <= 0) {
      throw const InkpackException(
        'maxDecompressedBytes must be a positive integer.',
      );
    }
    if (archiveBytes.isEmpty) {
      throw const InkpackException('Archive payload is empty.');
    }

    final tempDir = await _createTempDirectory('inkpack_bytes_');
    try {
      final tempArchive = File(p.join(tempDir.path, 'payload.inkpack'));
      try {
        await tempArchive.writeAsBytes(archiveBytes, flush: true);
      } on FileSystemException catch (e) {
        throw InkpackException(
          'Failed to stage archive bytes for import: ${e.message}',
        );
      }
      return await importInkpack(
        archiveFilePath: tempArchive.path,
        maxDecompressedBytes: maxDecompressedBytes,
      );
    } finally {
      await _deleteDirectorySafely(tempDir);
    }
  }

  // --- Main-Isolate Export Metadata Gathering & Atomic Promotion ---

  Future<_ExportCollectionSpec> _collectNotebookExportSpec(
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

  Future<_ExportCollectionSpec> _collectFullLibraryExportSpec() async {
    final folders = await _repository.getAllActiveFolders();
    final notebooks = await _repository.getAllActiveNotebooks();
    return _buildExportCollectionSpec(
      scope: InkpackScope.fullLibrary,
      folders: _sortDomainFoldersTopologically(folders),
      notebooks: notebooks,
    );
  }

  Future<_ExportCollectionSpec> _buildExportCollectionSpec({
    required InkpackScope scope,
    required List<Folder> folders,
    required List<Notebook> notebooks,
  }) async {
    final rootDir = await _storage.directories.rootDir();
    final folderDtos = <_ExportFolderDto>[
      for (final folder in folders)
        _ExportFolderDto(
          id: folder.id,
          parentId: folder.parentId,
          name: folder.name,
          colorArgb: folder.colorArgb,
          createdAtIso: folder.createdAt.toUtc().toIso8601String(),
          updatedAtIso: folder.updatedAt.toUtc().toIso8601String(),
        ),
    ];

    final notebookDtos = <_ExportNotebookDto>[];

    for (final notebook in notebooks) {
      _validateSingleSegment(notebook.id, 'notebookId');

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
      final pageDtos = <_ExportPageDto>[];
      for (final page in pages) {
        _validateSingleSegment(page.id, 'pageId');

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
          _ExportPageDto(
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

      final assetDtos = <_ExportAssetDto>[];
      final assetsDir = Directory(
        p.join(rootDir.path, 'notebooks', notebook.id, 'assets'),
      );
      if (await assetsDir.exists()) {
        final entities = await assetsDir.list(followLinks: false).toList();
        entities.sort(
          (a, b) => p.basename(a.path).compareTo(p.basename(b.path)),
        );
        for (final entity in entities) {
          if (entity is! File) continue;
          final fileName = p.basename(entity.path);
          if (_isIgnoredAssetFileName(fileName) ||
              _isForbiddenSqlitePath(fileName)) {
            continue;
          }
          _validateSingleSegment(fileName, 'asset fileName');
          assetDtos.add(
            _ExportAssetDto(fileName: fileName, diskPath: entity.path),
          );
        }
      }

      notebookDtos.add(
        _ExportNotebookDto(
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
        ),
      );
    }

    return _ExportCollectionSpec(
      scopeName: scope.name,
      exportedAtIso: DateTime.now().toUtc().toIso8601String(),
      folders: folderDtos,
      notebooks: notebookDtos,
    );
  }

  Future<InkpackExportResult> _exportSpecToFileAtomically({
    required _ExportCollectionSpec spec,
    required String destinationFilePath,
  }) async {
    final targetFile = File(destinationFilePath);
    try {
      final parent = targetFile.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
    } on FileSystemException catch (e) {
      throw InkpackException(
        'Failed to prepare destination directory for "$destinationFilePath": '
        '${e.message}',
      );
    }

    final tempFile = File('$destinationFilePath.${_uuid.v4()}.tmp');
    final request = _ExportJobRequest(
      scopeName: spec.scopeName,
      exportedAtIso: spec.exportedAtIso,
      outputTempPath: tempFile.path,
      folders: spec.folders,
      notebooks: spec.notebooks,
    );

    try {
      final summary = await Isolate.run(() => _runExportIsolate(request));
      try {
        await _replaceFileAtomically(tempFile, targetFile);
      } on FileSystemException catch (e) {
        throw InkpackException(
          'Failed to write .inkpack archive to "$destinationFilePath": '
          '${e.message}',
        );
      }
      return InkpackExportResult(
        archivePath: destinationFilePath,
        notebookCount: summary.notebookCount,
        pageCount: summary.pageCount,
        assetCount: summary.assetCount,
        totalBytes: summary.totalBytes,
      );
    } finally {
      await _deleteFileSafely(tempFile);
    }
  }

  Future<Uint8List> _buildArchiveBytesViaStreamingTempFile(
    _ExportCollectionSpec spec,
  ) async {
    final tempDir = await _createTempDirectory('inkpack_export_');
    try {
      final tempArchivePath = p.join(tempDir.path, 'archive.inkpack');
      final request = _ExportJobRequest(
        scopeName: spec.scopeName,
        exportedAtIso: spec.exportedAtIso,
        outputTempPath: tempArchivePath,
        folders: spec.folders,
        notebooks: spec.notebooks,
      );
      await Isolate.run(() => _runExportIsolate(request));
      try {
        return await File(tempArchivePath).readAsBytes();
      } on FileSystemException catch (e) {
        throw InkpackException(
          'Failed to read generated .inkpack archive bytes: ${e.message}',
        );
      }
    } finally {
      await _deleteDirectorySafely(tempDir);
    }
  }

  // --- Main-Isolate Atomic Import Commit ---

  Future<InkpackImportResult> _commitValidatedImportPlan(
    _StagedImportPlan plan,
  ) async {
    final knownFolderIds = (await _repository.getAllActiveFolders())
        .map((f) => f.id)
        .toSet();
    var importedFoldersCount = 0;

    final folderColorByPathKey = <String, int>{};
    final orderedFolders = _sortParsedFoldersTopologically(plan.folders);
    final resolvedFolderByOrigId = <String, Folder>{};
    final folderPathByOrigId = <String, List<String>>{};

    for (final f in orderedFolders) {
      final parentResolved = f.parentId == null
          ? null
          : resolvedFolderByOrigId[f.parentId!];
      final parentPath = f.parentId == null
          ? const <String>[]
          : (folderPathByOrigId[f.parentId!] ?? const <String>[]);
      final currentPath = <String>[...parentPath, f.name.trim()];
      folderPathByOrigId[f.id] = currentPath;
      folderColorByPathKey[_folderPathKey(currentPath)] = f.colorArgb;

      final ensured = await _repository.ensureFolderByName(
        f.name,
        parentId: parentResolved?.id,
        colorArgb: f.colorArgb,
      );
      if (knownFolderIds.add(ensured.id)) {
        importedFoldersCount++;
      }
      resolvedFolderByOrigId[f.id] = ensured;
    }

    final importedNotebooks = <Notebook>[];
    var importedPagesCount = 0;
    var renamedDueToCollisionCount = 0;

    for (final pkg in plan.notebooks) {
      // Resolve folder hierarchy cleanly from folderPath (or fallback folderId).
      String? targetFolderId;
      if (pkg.folderPath.isNotEmpty) {
        String? parentId;
        final walked = <String>[];
        for (final rawName in pkg.folderPath) {
          final name = rawName.trim();
          if (name.isEmpty) continue;
          walked.add(name);
          final colorArgb =
              folderColorByPathKey[_folderPathKey(walked)] ?? 0xFF3B82F6;
          final folder = await _repository.ensureFolderByName(
            name,
            parentId: parentId,
            colorArgb: colorArgb,
          );
          if (knownFolderIds.add(folder.id)) {
            importedFoldersCount++;
          }
          parentId = folder.id;
        }
        targetFolderId = parentId;
      } else if (pkg.folderId != null &&
          resolvedFolderByOrigId.containsKey(pkg.folderId!)) {
        targetFolderId = resolvedFolderByOrigId[pkg.folderId!]!.id;
      }

      // Non-destructive ID collision handling.
      final existingNotebook = await _repository.getNotebook(pkg.notebookId);
      final hasCollision = existingNotebook != null;
      final targetNotebookId = hasCollision ? _uuid.v4() : pkg.notebookId;
      final targetTitle = hasCollision ? '${pkg.title} (Imported)' : pkg.title;
      if (hasCollision) {
        renamedDueToCollisionCount++;
      }

      final pageIdMap = <String, String>{
        for (final page in pkg.pages)
          page.id: hasCollision ? _uuid.v4() : page.id,
      };

      // Install source.pdf atomically from staged disk file if present.
      String? targetSourcePdfRelPath;
      if (pkg.stagedSourcePdfPath != null) {
        final nbDir = await _storage.directories.notebookDir(targetNotebookId);
        final pdfFile = File(p.join(nbDir.path, 'source.pdf'));
        await _installStagedFileAtomically(
          File(pkg.stagedSourcePdfPath!),
          pdfFile,
        );
        targetSourcePdfRelPath = PageStorageService.relativeSourcePdfPath(
          targetNotebookId,
        );
      }

      // Install assets atomically from staged disk files if present.
      if (pkg.stagedAssetsByFileName.isNotEmpty) {
        final assetsDir = await _storage.directories.notebookAssetsDir(
          targetNotebookId,
        );
        for (final entry in pkg.stagedAssetsByFileName.entries) {
          final assetFile = File(p.join(assetsDir.path, entry.key));
          await _installStagedFileAtomically(File(entry.value), assetFile);
        }
      }

      // Install page .ink files and sanitized/rewritten .json sidecars atomically.
      final availableAssetNames = pkg.stagedAssetsByFileName.keys.toSet();
      final hasPageFiles = pkg.pages.any(
        (pg) => pg.stagedInkPath != null || pg.sidecar != null,
      );
      Directory? pagesDir;
      if (hasPageFiles) {
        pagesDir = await _storage.directories.notebookPagesDir(
          targetNotebookId,
        );
      }

      for (final page in pkg.pages) {
        final targetPageId = pageIdMap[page.id]!;
        if (page.stagedInkPath != null) {
          final inkFile = File(p.join(pagesDir!.path, '$targetPageId.ink'));
          await _installStagedFileAtomically(
            File(page.stagedInkPath!),
            inkFile,
          );
        }
        if (page.sidecar != null) {
          final rewritten = _rewriteSidecarForImport(
            page.sidecar!,
            targetNotebookId: targetNotebookId,
            availableAssetFileNames: availableAssetNames,
          );
          if (!rewritten.isEmpty) {
            final sidecarFile = File(
              p.join(pagesDir!.path, '$targetPageId.json'),
            );
            await _storage.writeStringAtomically(
              sidecarFile,
              rewritten.encodeJson(),
              createBackup: false,
            );
          }
        }
      }

      // Upsert notebook and pages into SQLite.
      final importedNotebook = Notebook(
        id: targetNotebookId,
        title: targetTitle,
        folderId: targetFolderId,
        notebookType: pkg.notebookType,
        coverColorArgb: pkg.coverColorArgb,
        defaultTemplate: pkg.defaultTemplate,
        defaultBackground: pkg.defaultBackground,
        sourcePdfRelPath: targetSourcePdfRelPath,
        isFavorite: pkg.isFavorite,
        isPinned: pkg.isPinned,
        createdAt: pkg.createdAt,
        updatedAt: pkg.updatedAt,
      );
      await _repository.upsertNotebookRecord(importedNotebook);

      for (final page in pkg.pages) {
        final targetPageId = pageIdMap[page.id]!;
        await _repository.upsertPageRecord(
          PageRecord(
            id: targetPageId,
            notebookId: targetNotebookId,
            pageIndex: page.pageIndex,
            widthPt: page.widthPt,
            heightPt: page.heightPt,
            style: PageStyle(
              template: page.templateType,
              background: page.backgroundType,
            ),
            pdfPageNumber: page.pdfPageNumber,
            inkFileRelPath: PageStorageService.relativeInkPath(
              targetNotebookId,
              targetPageId,
            ),
            createdAt: page.createdAt,
            updatedAt: page.updatedAt,
          ),
        );
        importedPagesCount++;
      }

      importedNotebooks.add(importedNotebook);
    }

    return InkpackImportResult(
      importedNotebooks: importedNotebooks,
      importedFoldersCount: importedFoldersCount,
      importedPagesCount: importedPagesCount,
      renamedDueToCollisionCount: renamedDueToCollisionCount,
    );
  }

  // --- Background Isolate Entry Points (Pure Dart, Strict Isolate-Safety) ---

  static _ExportJobSummary _runExportIsolate(_ExportJobRequest request) {
    final outputFile = File(request.outputTempPath);
    var succeeded = false;
    var totalPageCount = 0;
    var totalAssetCount = 0;

    final output = OutputFileStream(
      request.outputTempPath,
      bufferSize: _ioBufferSize,
    );
    try {
      final encoder = ZipEncoder(streamed: true);
      encoder.startEncode(output, level: DeflateLevel.bestSpeed);

      final rootJson = <String, Object?>{
        'formatVersion': formatVersion,
        'scope': request.scopeName,
        'exportedAt': request.exportedAtIso,
        'folders': <Map<String, Object?>>[
          for (final folder in request.folders)
            <String, Object?>{
              'id': folder.id,
              'parentId': folder.parentId,
              'name': folder.name,
              'colorArgb': folder.colorArgb,
              'createdAt': folder.createdAtIso,
              'updatedAt': folder.updatedAtIso,
            },
        ],
        'notebookIds': <String>[
          for (final nb in request.notebooks) nb.notebookId,
        ],
      };

      _addUtf8Entry(encoder, 'inkpack.json', jsonEncode(rootJson));

      for (final notebook in request.notebooks) {
        _validateSingleSegment(notebook.notebookId, 'notebookId');

        // Optional source.pdf streamed directly from disk.
        String? sourcePdfSha256;
        if (notebook.sourcePdfDiskPath != null) {
          final pdfFile = File(notebook.sourcePdfDiskPath!);
          if (pdfFile.existsSync()) {
            sourcePdfSha256 = _sha256FileSync(pdfFile);
            _addDiskFileEntry(
              encoder,
              pdfFile,
              p.posix.join('notebooks', notebook.notebookId, 'source.pdf'),
            );
          }
        }

        // Active pages (.ink streamed from disk + sanitized .json sidecars).
        final pageManifests = <Map<String, Object?>>[];
        for (final page in notebook.pages) {
          _validateSingleSegment(page.id, 'pageId');
          totalPageCount++;

          String? inkSha256;
          if (page.inkDiskPath != null) {
            final inkFile = File(page.inkDiskPath!);
            if (inkFile.existsSync() && inkFile.lengthSync() > 0) {
              inkSha256 = _sha256FileSync(inkFile);
              _addDiskFileEntry(
                encoder,
                inkFile,
                p.posix.join(
                  'notebooks',
                  notebook.notebookId,
                  'pages',
                  '${page.id}.ink',
                ),
              );
            }
          }

          String? sidecarSha256;
          if (page.sidecarDiskPath != null) {
            final sidecarFile = File(page.sidecarDiskPath!);
            if (sidecarFile.existsSync()) {
              final rawSidecar = sidecarFile.readAsStringSync();
              if (rawSidecar.trim().isNotEmpty) {
                final parsedSidecar = PageSidecarData.decodeJson(rawSidecar);
                final sanitizedSidecar = _sanitizeSidecarForExport(
                  parsedSidecar,
                );
                if (!sanitizedSidecar.isEmpty) {
                  final encodedBytes = Uint8List.fromList(
                    utf8.encode(sanitizedSidecar.encodeJson()),
                  );
                  sidecarSha256 = _sha256Hex(encodedBytes);
                  _addBytesEntry(
                    encoder,
                    p.posix.join(
                      'notebooks',
                      notebook.notebookId,
                      'pages',
                      '${page.id}.json',
                    ),
                    encodedBytes,
                  );
                }
              }
            }
          }

          pageManifests.add(<String, Object?>{
            'id': page.id,
            'pageIndex': page.pageIndex,
            'widthPt': page.widthPt,
            'heightPt': page.heightPt,
            'templateType': page.templateName,
            'backgroundType': page.backgroundName,
            'pdfPageNumber': page.pdfPageNumber,
            'inkSha256': inkSha256,
            'sidecarSha256': sidecarSha256,
            'createdAt': page.createdAtIso,
            'updatedAt': page.updatedAtIso,
          });
        }

        // Assets streamed directly from disk.
        final assetHashes = <String, String>{};
        for (final asset in notebook.assets) {
          _validateSingleSegment(asset.fileName, 'asset fileName');
          if (_isIgnoredAssetFileName(asset.fileName) ||
              _isForbiddenSqlitePath(asset.fileName)) {
            continue;
          }
          final assetFile = File(asset.diskPath);
          if (!assetFile.existsSync()) continue;
          assetHashes[asset.fileName] = _sha256FileSync(assetFile);
          _addDiskFileEntry(
            encoder,
            assetFile,
            p.posix.join(
              'notebooks',
              notebook.notebookId,
              'assets',
              asset.fileName,
            ),
          );
          totalAssetCount++;
        }

        final manifestJson = <String, Object?>{
          'schemaVersion': _manifestSchemaVersion,
          'notebookId': notebook.notebookId,
          'title': notebook.title,
          'folderId': notebook.folderId,
          'folderPath': notebook.folderPath,
          'notebookType': notebook.notebookTypeName,
          'coverColorArgb': notebook.coverColorArgb,
          'defaultTemplate': notebook.defaultTemplateName,
          'defaultBackground': notebook.defaultBackgroundName,
          'sourcePdfSha256': sourcePdfSha256,
          'isFavorite': notebook.isFavorite,
          'isPinned': notebook.isPinned,
          'createdAt': notebook.createdAtIso,
          'updatedAt': notebook.updatedAtIso,
          'pages': pageManifests,
          'assetHashes': assetHashes,
        };

        _addUtf8Entry(
          encoder,
          p.posix.join('notebooks', notebook.notebookId, 'manifest.json'),
          jsonEncode(manifestJson),
        );
      }

      encoder.endEncode();
      succeeded = true;
    } on InkpackException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException('Failed to encode .inkpack archive: $e');
    } finally {
      output.closeSync();
      if (!succeeded) {
        _tryDeleteFileSync(outputFile);
      }
    }

    final totalBytes = outputFile.lengthSync();
    return _ExportJobSummary(
      notebookCount: request.notebooks.length,
      pageCount: totalPageCount,
      assetCount: totalAssetCount,
      totalBytes: totalBytes,
    );
  }

  static _StagedImportPlan _runImportValidationIsolate(
    _ImportJobRequest request,
  ) {
    if (request.maxDecompressedBytes <= 0) {
      throw const InkpackException(
        'maxDecompressedBytes must be a positive integer.',
      );
    }

    final archiveFile = File(request.archiveFilePath);
    if (!archiveFile.existsSync()) {
      throw InkpackException(
        'Archive file not found: ${request.archiveFilePath}',
      );
    }
    if (archiveFile.lengthSync() <= 0) {
      throw const InkpackException('Archive payload is empty.');
    }

    final stagingRoot = Directory(request.stagingDirPath);
    if (!stagingRoot.existsSync()) {
      stagingRoot.createSync(recursive: true);
    }
    final canonicalStagingRoot = p.canonicalize(stagingRoot.path);

    final stagedByPath = <String, _StagedArchiveEntry>{};

    // 1 & 2. Stream ZIP headers + entries directly to per-entry staged files on
    // disk while enforcing anti-zip-slip, anti-sqlite, anti-symlink, duplicate
    // rejection, negative/declared size caps, and streaming actual-size caps +
    // incremental SHA-256 hashing.
    final input = InputFileStream(
      request.archiveFilePath,
      bufferSize: _ioBufferSize,
    );
    try {
      final entriesToExtract = <({String normalizedPath, ArchiveFile entry})>[];
      final seenNormalizedFilePaths = <String>{};
      var declaredTotalBytes = 0;

      try {
        ZipDecoder().decodeStream(
          input,
          verify: true,
          callback: (ArchiveFile entry) {
            final String normalized;
            try {
              normalized = AppDirectories.normalizeRelativePath(entry.name);
            } on FormatException catch (e) {
              throw InkpackException(
                'Unsafe archive entry path "${entry.name}": ${e.message}',
              );
            }

            if (_isForbiddenSqlitePath(normalized)) {
              throw InkpackException(
                'Archive must not contain SQLite database files: '
                '"${entry.name}"',
              );
            }

            if (entry.isSymbolicLink) {
              throw InkpackException(
                'Archive must not contain symbolic links: "${entry.name}"',
              );
            }

            if (!entry.isFile) {
              return;
            }

            if (normalized.isEmpty) {
              throw const InkpackException(
                'Archive contains a file entry with an empty path.',
              );
            }

            if (!seenNormalizedFilePaths.add(normalized)) {
              throw InkpackException(
                'Archive contains duplicate entry "$normalized".',
              );
            }

            if (entry.size < 0) {
              throw InkpackException(
                'Archive entry "$normalized" declares a negative size.',
              );
            }

            if (entry.size >
                request.maxDecompressedBytes - declaredTotalBytes) {
              throw const InkpackException(
                'Archive exceeds maximum allowed decompressed size',
              );
            }
            declaredTotalBytes += entry.size;

            entriesToExtract.add((normalizedPath: normalized, entry: entry));
          },
        );
      } on InkpackException {
        rethrow;
      } on Object catch (e) {
        throw InkpackException('Failed to decode .inkpack ZIP archive: $e');
      }

      var actualTotalBytes = 0;
      var entryIndex = 0;

      for (final item in entriesToExtract) {
        final normalized = item.normalizedPath;
        final entry = item.entry;

        // Defense-in-depth: also verify the logical POSIX path cannot escape
        // stagingRoot, while writing to a flat collision-free staging file to
        // avoid OS reserved-name or case-insensitive overwrite hazards.
        final logicalPath = p.joinAll(<String>[
          stagingRoot.path,
          ...p.posix.split(normalized),
        ]);
        if (!p.isWithin(canonicalStagingRoot, p.canonicalize(logicalPath))) {
          throw InkpackException(
            'Unsafe archive entry path "${entry.name}": escapes staging root.',
          );
        }

        final stagedPath = p.join(
          stagingRoot.path,
          'entry_${entryIndex++}.bin',
        );
        final remainingBudget = request.maxDecompressedBytes - actualTotalBytes;
        final outStream = _BoundedHashingFileOutputStream(
          filePath: stagedPath,
          maxBytes: remainingBudget,
          bufferSize: _ioBufferSize,
        );
        try {
          entry.writeContent(outStream, freeMemory: true);
          final digestHex = outStream.finishAndGetSha256Hex();
          final written = outStream.bytesWritten;
          actualTotalBytes += written;
          if (actualTotalBytes > request.maxDecompressedBytes) {
            throw const InkpackException(
              'Archive exceeds maximum allowed decompressed size',
            );
          }
          stagedByPath[normalized] = _StagedArchiveEntry(
            diskPath: stagedPath,
            sha256Hex: digestHex,
            byteLength: written,
          );
        } on InkpackException {
          rethrow;
        } on ArchiveLimitException {
          throw const InkpackException(
            'Archive exceeds maximum allowed decompressed size',
          );
        } on Object catch (e) {
          throw InkpackException(
            'Failed to decompress archive entry "$normalized": $e',
          );
        } finally {
          outStream.closeSync();
        }
      }
    } finally {
      input.closeSync();
    }

    // 3. Parse top-level inkpack.json from its staged disk file.
    final rootMetaEntry = stagedByPath['inkpack.json'];
    if (rootMetaEntry == null) {
      throw const InkpackException('Archive is missing inkpack.json.');
    }
    final rootMeta = _decodeJsonMapFromFile(
      rootMetaEntry.diskPath,
      'inkpack.json',
    );

    final version = _readRequiredInt(rootMeta, 'formatVersion', 'inkpack.json');
    if (version != formatVersion) {
      throw InkpackException('Unsupported inkpack formatVersion: $version');
    }

    final scopeName = _readRequiredString(rootMeta, 'scope', 'inkpack.json');
    if (scopeName != InkpackScope.notebook.name &&
        scopeName != InkpackScope.fullLibrary.name) {
      throw InkpackException('Invalid inkpack scope: "$scopeName"');
    }

    final parsedFolders = _parseFoldersList(rootMeta['folders']);

    final rawNotebookIds = rootMeta['notebookIds'];
    if (rawNotebookIds is! List<Object?>) {
      throw const InkpackException(
        'inkpack.json is missing a valid "notebookIds" array.',
      );
    }
    final notebookIds = <String>[];
    final seenNotebookIds = <String>{};
    for (final rawId in rawNotebookIds) {
      if (rawId is! String) {
        throw const InkpackException(
          'inkpack.json "notebookIds" must contain only strings.',
        );
      }
      _validateSingleSegment(rawId, 'notebookId');
      if (!seenNotebookIds.add(rawId)) {
        throw InkpackException(
          'inkpack.json contains duplicate notebookId "$rawId".',
        );
      }
      notebookIds.add(rawId);
    }

    // 4 & 5. Validate every notebook manifest, SHA-256 hash, sidecar JSON, and
    // INK1 binary payload BEFORE returning any validated plan to the main
    // isolate.
    final validatedNotebooks = <_ValidatedNotebookPackage>[];
    for (final notebookId in notebookIds) {
      validatedNotebooks.add(
        _validateNotebookPackage(notebookId, stagedByPath),
      );
    }

    return _StagedImportPlan(
      folders: parsedFolders,
      notebooks: validatedNotebooks,
    );
  }

  // --- Import Validation Helpers (Run Inside Background Isolate) ---

  static _ValidatedNotebookPackage _validateNotebookPackage(
    String notebookId,
    Map<String, _StagedArchiveEntry> stagedByPath,
  ) {
    final manifestPath = p.posix.join('notebooks', notebookId, 'manifest.json');
    final manifestEntry = stagedByPath[manifestPath];
    if (manifestEntry == null) {
      throw InkpackException(
        'Archive is missing manifest "$manifestPath" for notebook "$notebookId".',
      );
    }

    final manifest = _decodeJsonMapFromFile(
      manifestEntry.diskPath,
      manifestPath,
    );
    final schemaVersion = _readRequiredInt(
      manifest,
      'schemaVersion',
      manifestPath,
    );
    if (schemaVersion != _manifestSchemaVersion) {
      throw InkpackException(
        'Unsupported manifest schemaVersion $schemaVersion in "$manifestPath".',
      );
    }

    final declaredId = _readRequiredString(
      manifest,
      'notebookId',
      manifestPath,
    );
    if (declaredId != notebookId) {
      throw InkpackException(
        'Manifest notebookId "$declaredId" does not match path "$notebookId".',
      );
    }

    final title = _readRequiredString(manifest, 'title', manifestPath).trim();
    if (title.isEmpty) {
      throw InkpackException('Manifest "$manifestPath" has an empty title.');
    }

    final rawFolderId = manifest['folderId'];
    String? folderId;
    if (rawFolderId != null) {
      if (rawFolderId is! String) {
        throw InkpackException('Invalid "folderId" in "$manifestPath".');
      }
      _validateSingleSegment(rawFolderId, 'folderId');
      folderId = rawFolderId;
    }

    final folderPath = <String>[];
    final rawFolderPath = manifest['folderPath'];
    if (rawFolderPath != null) {
      if (rawFolderPath is! List<Object?>) {
        throw InkpackException('Invalid "folderPath" in "$manifestPath".');
      }
      for (final segment in rawFolderPath) {
        if (segment is! String || segment.trim().isEmpty) {
          throw InkpackException(
            'Invalid folder name in "folderPath" of "$manifestPath".',
          );
        }
        folderPath.add(segment.trim());
      }
    }

    final notebookType = NotebookType.fromStorageName(
      manifest['notebookType'] as String?,
    );
    final coverColorArgb =
        (manifest['coverColorArgb'] as num?)?.toInt() ?? 0xFF1E293B;
    final defaultTemplate = PaperTemplate.fromStorageName(
      manifest['defaultTemplate'] as String?,
    );
    final defaultBackground = PageBackground.fromStorageName(
      manifest['defaultBackground'] as String?,
    );
    final isFavorite = (manifest['isFavorite'] as bool?) ?? false;
    final isPinned = (manifest['isPinned'] as bool?) ?? false;
    final createdAt = _parseTimestamp(
      manifest['createdAt'],
      'createdAt',
      manifestPath,
    );
    final updatedAt = _parseTimestamp(
      manifest['updatedAt'],
      'updatedAt',
      manifestPath,
    );

    // Validate optional source.pdf via pre-computed streamed SHA-256 digest.
    final rawPdfHash = manifest['sourcePdfSha256'];
    if (rawPdfHash != null && rawPdfHash is! String) {
      throw InkpackException('Invalid "sourcePdfSha256" in "$manifestPath".');
    }
    final pdfEntryPath = p.posix.join('notebooks', notebookId, 'source.pdf');
    String? stagedSourcePdfPath;
    if (rawPdfHash is String && rawPdfHash.isNotEmpty) {
      final entry = stagedByPath[pdfEntryPath];
      if (entry == null) {
        throw InkpackException(
          'Missing "$pdfEntryPath" declared in "$manifestPath".',
        );
      }
      _verifySha256Digest(entry.sha256Hex, rawPdfHash, pdfEntryPath);
      stagedSourcePdfPath = entry.diskPath;
    } else if (stagedByPath.containsKey(pdfEntryPath)) {
      throw InkpackException(
        'Archive contains unverified "$pdfEntryPath" without sourcePdfSha256.',
      );
    }

    // Validate assets via pre-computed streamed SHA-256 digests.
    final stagedAssetsByFileName = <String, String>{};
    final rawAssetHashes = manifest['assetHashes'];
    if (rawAssetHashes != null) {
      if (rawAssetHashes is! Map<String, Object?>) {
        throw InkpackException('Invalid "assetHashes" in "$manifestPath".');
      }
      for (final entry in rawAssetHashes.entries) {
        final fileName = entry.key;
        final expectedHash = entry.value;
        _validateSingleSegment(fileName, 'asset fileName');
        if (_isForbiddenSqlitePath(fileName) ||
            _isIgnoredAssetFileName(fileName)) {
          throw InkpackException(
            'Disallowed asset fileName "$fileName" in "$manifestPath".',
          );
        }
        if (expectedHash is! String || expectedHash.isEmpty) {
          throw InkpackException(
            'Invalid SHA-256 hash for asset "$fileName" in "$manifestPath".',
          );
        }
        final assetPath = p.posix.join(
          'notebooks',
          notebookId,
          'assets',
          fileName,
        );
        final stagedAsset = stagedByPath[assetPath];
        if (stagedAsset == null) {
          throw InkpackException(
            'Missing asset "$assetPath" declared in "$manifestPath".',
          );
        }
        _verifySha256Digest(stagedAsset.sha256Hex, expectedHash, assetPath);
        stagedAssetsByFileName[fileName] = stagedAsset.diskPath;
      }
    }

    // Validate pages, SHA-256 checksums, INK1 binary payloads, and sidecar JSON.
    final rawPages = manifest['pages'];
    if (rawPages is! List<Object?>) {
      throw InkpackException(
        'Manifest "$manifestPath" is missing a valid "pages" array.',
      );
    }

    final validatedPages = <_ValidatedPagePayload>[];
    final seenPageIds = <String>{};

    for (final rawPage in rawPages) {
      if (rawPage is! Map<String, Object?>) {
        throw InkpackException('Invalid page entry in "$manifestPath".');
      }
      final pageId = _readRequiredString(rawPage, 'id', manifestPath);
      _validateSingleSegment(pageId, 'pageId');
      if (!seenPageIds.add(pageId)) {
        throw InkpackException(
          'Duplicate pageId "$pageId" in "$manifestPath".',
        );
      }

      final pageIndex = _readRequiredInt(rawPage, 'pageIndex', manifestPath);
      if (pageIndex < 0) {
        throw InkpackException(
          'Negative pageIndex ($pageIndex) for page "$pageId" in "$manifestPath".',
        );
      }

      final widthPt = (rawPage['widthPt'] as num?)?.toDouble() ?? 595.0;
      final heightPt = (rawPage['heightPt'] as num?)?.toDouble() ?? 842.0;
      if (!widthPt.isFinite ||
          widthPt <= 0 ||
          !heightPt.isFinite ||
          heightPt <= 0) {
        throw InkpackException(
          'Invalid dimensions ($widthPt x $heightPt) for page "$pageId".',
        );
      }

      final templateType = PaperTemplate.fromStorageName(
        rawPage['templateType'] as String?,
      );
      final backgroundType = PageBackground.fromStorageName(
        rawPage['backgroundType'] as String?,
      );
      final pdfPageNumber = (rawPage['pdfPageNumber'] as num?)?.toInt();
      final pageCreatedAt = _parseTimestamp(
        rawPage['createdAt'],
        'pages[$pageId].createdAt',
        manifestPath,
      );
      final pageUpdatedAt = _parseTimestamp(
        rawPage['updatedAt'],
        'pages[$pageId].updatedAt',
        manifestPath,
      );

      // Verify .ink binary payload (SHA-256 + INK1 structural decode, one page
      // at a time).
      final rawInkHash = rawPage['inkSha256'];
      if (rawInkHash != null && rawInkHash is! String) {
        throw InkpackException(
          'Invalid "inkSha256" for page "$pageId" in "$manifestPath".',
        );
      }
      final inkPath = p.posix.join(
        'notebooks',
        notebookId,
        'pages',
        '$pageId.ink',
      );
      String? stagedInkPath;
      if (rawInkHash is String && rawInkHash.isNotEmpty) {
        final stagedInk = stagedByPath[inkPath];
        if (stagedInk == null) {
          throw InkpackException(
            'Missing ink payload "$inkPath" declared in "$manifestPath".',
          );
        }
        _verifySha256Digest(stagedInk.sha256Hex, rawInkHash, inkPath);
        try {
          final inkBytes = File(stagedInk.diskPath).readAsBytesSync();
          InkBinaryCodec.decodeZlib(inkBytes);
        } on Object catch (e) {
          throw InkpackException(
            'Corrupt or invalid INK1 payload "$inkPath": $e',
          );
        }
        stagedInkPath = stagedInk.diskPath;
      } else if (stagedByPath.containsKey(inkPath)) {
        throw InkpackException(
          'Archive contains unverified "$inkPath" without inkSha256.',
        );
      }

      // Verify .json sidecar payload.
      final rawSidecarHash = rawPage['sidecarSha256'];
      if (rawSidecarHash != null && rawSidecarHash is! String) {
        throw InkpackException(
          'Invalid "sidecarSha256" for page "$pageId" in "$manifestPath".',
        );
      }
      final sidecarPath = p.posix.join(
        'notebooks',
        notebookId,
        'pages',
        '$pageId.json',
      );
      PageSidecarData? sidecar;
      if (rawSidecarHash is String && rawSidecarHash.isNotEmpty) {
        final stagedSidecar = stagedByPath[sidecarPath];
        if (stagedSidecar == null) {
          throw InkpackException(
            'Missing sidecar "$sidecarPath" declared in "$manifestPath".',
          );
        }
        _verifySha256Digest(
          stagedSidecar.sha256Hex,
          rawSidecarHash,
          sidecarPath,
        );
        try {
          final rawBytes = File(stagedSidecar.diskPath).readAsBytesSync();
          final rawJson = utf8.decode(rawBytes);
          sidecar = PageSidecarData.decodeJson(rawJson);
        } on Object catch (e) {
          throw InkpackException(
            'Corrupt or invalid sidecar JSON "$sidecarPath": $e',
          );
        }
      } else if (stagedByPath.containsKey(sidecarPath)) {
        throw InkpackException(
          'Archive contains unverified "$sidecarPath" without sidecarSha256.',
        );
      }

      validatedPages.add(
        _ValidatedPagePayload(
          id: pageId,
          pageIndex: pageIndex,
          widthPt: widthPt,
          heightPt: heightPt,
          templateType: templateType,
          backgroundType: backgroundType,
          pdfPageNumber: pdfPageNumber,
          createdAt: pageCreatedAt,
          updatedAt: pageUpdatedAt,
          stagedInkPath: stagedInkPath,
          sidecar: sidecar,
        ),
      );
    }

    validatedPages.sort((a, b) => a.pageIndex.compareTo(b.pageIndex));

    return _ValidatedNotebookPackage(
      notebookId: notebookId,
      title: title,
      folderId: folderId,
      folderPath: folderPath,
      notebookType: notebookType,
      coverColorArgb: coverColorArgb,
      defaultTemplate: defaultTemplate,
      defaultBackground: defaultBackground,
      isFavorite: isFavorite,
      isPinned: isPinned,
      createdAt: createdAt,
      updatedAt: updatedAt,
      stagedSourcePdfPath: stagedSourcePdfPath,
      pages: validatedPages,
      stagedAssetsByFileName: stagedAssetsByFileName,
    );
  }

  // --- Sidecar Sanitization & Rewriting ---

  static PageSidecarData _sanitizeSidecarForExport(PageSidecarData sidecar) {
    final sanitizedObjects = <PageObject>[
      for (final obj in sidecar.objects)
        if (obj is ImagePageObject)
          ImagePageObject(
            id: obj.id,
            x: obj.x,
            y: obj.y,
            width: obj.width,
            height: obj.height,
            zIndex: obj.zIndex,
            isLocked: obj.isLocked,
            rotationRadians: obj.rotationRadians,
            imageRelPath: _safeNormalizeRelPath(obj.imageRelPath),
            fallbackAbsPath: null,
          )
        else
          obj,
    ];
    return PageSidecarData(
      objects: sanitizedObjects,
      rotationQuarterTurns: sidecar.rotationQuarterTurns,
      isBookmarked: sidecar.isBookmarked,
      outlineTitle: sidecar.outlineTitle,
    );
  }

  static PageSidecarData _rewriteSidecarForImport(
    PageSidecarData sidecar, {
    required String targetNotebookId,
    required Set<String> availableAssetFileNames,
  }) {
    final rewrittenObjects = <PageObject>[
      for (final obj in sidecar.objects)
        if (obj is ImagePageObject)
          _rewriteImageObjectForImport(
            obj,
            targetNotebookId: targetNotebookId,
            availableAssetFileNames: availableAssetFileNames,
          )
        else
          obj,
    ];
    return PageSidecarData(
      objects: rewrittenObjects,
      rotationQuarterTurns: sidecar.rotationQuarterTurns,
      isBookmarked: sidecar.isBookmarked,
      outlineTitle: sidecar.outlineTitle,
    );
  }

  static ImagePageObject _rewriteImageObjectForImport(
    ImagePageObject obj, {
    required String targetNotebookId,
    required Set<String> availableAssetFileNames,
  }) {
    var rewrittenRelPath = '';
    if (obj.imageRelPath.isNotEmpty) {
      final normalized = _safeNormalizeRelPath(obj.imageRelPath);
      if (normalized.isNotEmpty) {
        final fileName = p.posix.basename(normalized);
        if (availableAssetFileNames.contains(fileName)) {
          rewrittenRelPath = PageStorageService.relativeImageAssetPath(
            targetNotebookId,
            fileName,
          );
        } else {
          rewrittenRelPath = normalized;
        }
      }
    }
    return ImagePageObject(
      id: obj.id,
      x: obj.x,
      y: obj.y,
      width: obj.width,
      height: obj.height,
      zIndex: obj.zIndex,
      isLocked: obj.isLocked,
      rotationRadians: obj.rotationRadians,
      imageRelPath: rewrittenRelPath,
      fallbackAbsPath: null,
    );
  }

  static String _safeNormalizeRelPath(String rawPath) {
    if (rawPath.isEmpty) return '';
    try {
      return AppDirectories.normalizeRelativePath(rawPath);
    } on FormatException {
      return '';
    }
  }

  // --- Low-Level Streaming I/O, Hashing & Atomic File Helpers ---

  Future<Directory> _createTempDirectory(String prefix) async {
    final base = _tempBaseDir ?? Directory.systemTemp;
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return base.createTemp(prefix);
  }

  Future<void> _installStagedFileAtomically(
    File stagedSource,
    File targetFile,
  ) async {
    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final tmpFile = PageStorageService.tempFileFor(targetFile);
    try {
      await stagedSource.copy(tmpFile.path);
      await _replaceFileAtomically(tmpFile, targetFile);
    } on FileSystemException catch (e) {
      throw InkpackException(
        'Failed to install staged file to "${targetFile.path}": ${e.message}',
      );
    } finally {
      await _deleteFileSafely(tmpFile);
    }
  }

  static Future<void> _replaceFileAtomically(
    File tmpFile,
    File targetFile,
  ) async {
    try {
      await tmpFile.rename(targetFile.path);
    } on FileSystemException {
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      try {
        await tmpFile.rename(targetFile.path);
      } on FileSystemException {
        await tmpFile.copy(targetFile.path);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
    }
  }

  static Future<void> _deleteFileSafely(File file) async {
    if (!await file.exists()) return;
    try {
      await file.delete();
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }

  static void _tryDeleteFileSync(File file) {
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }

  static Future<void> _deleteDirectorySafely(Directory dir) async {
    if (!await dir.exists()) return;
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException {
        if (attempt == 4) return;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }

  static void _addUtf8Entry(
    ZipEncoder encoder,
    String posixPath,
    String content,
  ) {
    final bytes = Uint8List.fromList(utf8.encode(content));
    _addBytesEntry(encoder, posixPath, bytes);
  }

  static void _addBytesEntry(
    ZipEncoder encoder,
    String posixPath,
    Uint8List bytes,
  ) {
    encoder.add(ArchiveFile.bytes(posixPath, bytes));
  }

  static void _addDiskFileEntry(
    ZipEncoder encoder,
    File diskFile,
    String posixPath,
  ) {
    final input = InputFileStream(diskFile.path, bufferSize: _ioBufferSize);
    try {
      final entry = ArchiveFile.stream(posixPath, input);
      encoder.add(entry, autoClose: false);
    } finally {
      input.closeSync();
    }
  }

  static String _sha256FileSync(File file) {
    final digestSink = _SingleDigestSink();
    final hashSink = sha256.startChunkedConversion(digestSink);
    final raf = file.openSync(mode: FileMode.read);
    try {
      final buffer = Uint8List(_ioBufferSize);
      while (true) {
        final bytesRead = raf.readIntoSync(buffer);
        if (bytesRead <= 0) break;
        hashSink.addSlice(buffer, 0, bytesRead, false);
      }
    } finally {
      raf.closeSync();
    }
    hashSink.close();
    return digestSink.digest.toString();
  }

  static String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  static void _verifySha256Digest(
    String actualHex,
    String expectedHex,
    String entryPath,
  ) {
    if (actualHex != expectedHex.toLowerCase()) {
      throw InkpackException(
        'SHA-256 checksum mismatch for "$entryPath" '
        '(expected $expectedHex, got $actualHex).',
      );
    }
  }

  static bool _isForbiddenSqlitePath(String path) =>
      path.toLowerCase().contains('.sqlite');

  static bool _isIgnoredAssetFileName(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.tmp') ||
        lower.endsWith('.bak') ||
        lower.contains('.corrupt.');
  }

  static void _validateSingleSegment(String value, String label) {
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('\u0000')) {
      throw InkpackException('Invalid $label: "$value"');
    }
    try {
      final normalized = AppDirectories.normalizeRelativePath(value);
      if (normalized != value || normalized.contains('/')) {
        throw InkpackException('Invalid $label: "$value"');
      }
    } on FormatException catch (e) {
      throw InkpackException('Invalid $label "$value": ${e.message}');
    }
  }

  static Map<String, Object?> _decodeJsonMapFromFile(
    String diskPath,
    String source,
  ) {
    try {
      final bytes = File(diskPath).readAsBytesSync();
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) {
        throw InkpackException('$source must contain a JSON object.');
      }
      return decoded;
    } on InkpackException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException('Failed to parse JSON in $source: $e');
    }
  }

  static int _readRequiredInt(
    Map<String, Object?> map,
    String key,
    String source,
  ) {
    final value = map[key];
    if (value is int) return value;
    if (value is num && value == value.toInt()) return value.toInt();
    throw InkpackException('Missing or invalid integer "$key" in $source.');
  }

  static String _readRequiredString(
    Map<String, Object?> map,
    String key,
    String source,
  ) {
    final value = map[key];
    if (value is! String || value.isEmpty) {
      throw InkpackException('Missing or invalid string "$key" in $source.');
    }
    return value;
  }

  static DateTime _parseTimestamp(Object? raw, String key, String source) {
    if (raw == null) return DateTime.now().toUtc();
    if (raw is! String) {
      throw InkpackException('Invalid timestamp "$key" in $source.');
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw InkpackException(
        'Malformed ISO-8601 timestamp "$raw" for "$key" in $source.',
      );
    }
    return parsed;
  }

  static List<_ParsedFolderManifest> _parseFoldersList(Object? rawFolders) {
    if (rawFolders == null) return const <_ParsedFolderManifest>[];
    if (rawFolders is! List<Object?>) {
      throw const InkpackException(
        'inkpack.json "folders" field must be an array.',
      );
    }
    final out = <_ParsedFolderManifest>[];
    for (final entry in rawFolders) {
      if (entry is! Map<String, Object?>) {
        throw const InkpackException(
          'inkpack.json "folders" entries must be objects.',
        );
      }
      final id = _readRequiredString(entry, 'id', 'inkpack.json.folders');
      _validateSingleSegment(id, 'folderId');
      final rawParentId = entry['parentId'];
      String? parentId;
      if (rawParentId != null) {
        if (rawParentId is! String) {
          throw const InkpackException(
            'Invalid "parentId" in inkpack.json folders.',
          );
        }
        _validateSingleSegment(rawParentId, 'parentId');
        parentId = rawParentId;
      }
      final name = _readRequiredString(
        entry,
        'name',
        'inkpack.json.folders',
      ).trim();
      if (name.isEmpty) {
        throw const InkpackException(
          'Folder name in inkpack.json must not be empty.',
        );
      }
      final colorArgb = (entry['colorArgb'] as num?)?.toInt() ?? 0xFF3B82F6;
      out.add(
        _ParsedFolderManifest(
          id: id,
          parentId: parentId,
          name: name,
          colorArgb: colorArgb,
        ),
      );
    }
    return out;
  }

  static List<Folder> _sortDomainFoldersTopologically(List<Folder> folders) {
    final byId = <String, Folder>{for (final f in folders) f.id: f};
    final result = <Folder>[];
    final visited = <String>{};
    final visiting = <String>{};

    void visit(Folder folder) {
      if (visited.contains(folder.id) || !visiting.add(folder.id)) return;
      final parentId = folder.parentId;
      if (parentId != null && byId.containsKey(parentId)) {
        visit(byId[parentId]!);
      }
      visiting.remove(folder.id);
      visited.add(folder.id);
      result.add(folder);
    }

    for (final folder in folders) {
      visit(folder);
    }
    return result;
  }

  static List<_ParsedFolderManifest> _sortParsedFoldersTopologically(
    List<_ParsedFolderManifest> folders,
  ) {
    final byId = <String, _ParsedFolderManifest>{
      for (final f in folders) f.id: f,
    };
    final result = <_ParsedFolderManifest>[];
    final visited = <String>{};
    final visiting = <String>{};

    void visit(_ParsedFolderManifest folder) {
      if (visited.contains(folder.id) || !visiting.add(folder.id)) return;
      final parentId = folder.parentId;
      if (parentId != null && byId.containsKey(parentId)) {
        visit(byId[parentId]!);
      }
      visiting.remove(folder.id);
      visited.add(folder.id);
      result.add(folder);
    }

    for (final folder in folders) {
      visit(folder);
    }
    return result;
  }

  static String _folderPathKey(List<String> segments) =>
      segments.map((s) => s.trim().toLowerCase()).join('\u001F');
}

// --- Streaming SHA-256 + Size-Bounded OutputStream ---

final class _SingleDigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest {
    final value = _digest;
    if (value == null) {
      throw StateError('SHA-256 digest has not been finalized yet.');
    }
    return value;
  }

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}

/// An [OutputStream] backed by an [OutputFileStream] that simultaneously
/// enforces a strict byte cap BEFORE writing past [maxBytes] and computes an
/// incremental SHA-256 digest in constant memory.
final class _BoundedHashingFileOutputStream extends OutputStream {
  _BoundedHashingFileOutputStream({
    required String filePath,
    required this.maxBytes,
    int bufferSize = 64 * 1024,
  }) : _fileOut = OutputFileStream(filePath, bufferSize: bufferSize),
       _digestSink = _SingleDigestSink(),
       super(byteOrder: ByteOrder.littleEndian) {
    _hashSink = sha256.startChunkedConversion(_digestSink);
  }

  final OutputFileStream _fileOut;
  final int maxBytes;
  final _SingleDigestSink _digestSink;
  late final ByteConversionSink _hashSink;
  final Uint8List _singleByte = Uint8List(1);
  int _bytesWritten = 0;
  bool _hashClosed = false;

  int get bytesWritten => _bytesWritten;

  void _checkBudget(int additionalBytes) {
    if (additionalBytes < 0) {
      throw const InkpackException('Negative write length during extraction.');
    }
    if (additionalBytes > maxBytes - _bytesWritten) {
      throw const InkpackException(
        'Archive exceeds maximum allowed decompressed size',
      );
    }
  }

  String finishAndGetSha256Hex() {
    flush();
    if (!_hashClosed) {
      _hashClosed = true;
      _hashSink.close();
    }
    return _digestSink.digest.toString();
  }

  @override
  int get length => _bytesWritten;

  @override
  bool get isOpen => _fileOut.isOpen;

  @override
  void clear() {
    unawaited(_fileOut.clear());
  }

  @override
  void flush() {
    _fileOut.flush();
  }

  @override
  Future<void> close() => _fileOut.close();

  @override
  void closeSync() {
    _fileOut.closeSync();
  }

  @override
  void writeByte(int value) {
    _checkBudget(1);
    final b = value & 0xff;
    _singleByte[0] = b;
    _hashSink.addSlice(_singleByte, 0, 1, false);
    _fileOut.writeByte(b);
    _bytesWritten += 1;
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    if (count <= 0) return;
    _checkBudget(count);
    _hashSink.addSlice(bytes, 0, count, false);
    _fileOut.writeBytes(bytes, length: count);
    _bytesWritten += count;
  }

  @override
  void writeRange(Uint8List bytes, int start, int end) {
    final count = end - start;
    if (count <= 0) return;
    _checkBudget(count);
    _hashSink.addSlice(bytes, start, end, false);
    _fileOut.writeRange(bytes, start, end);
    _bytesWritten += count;
  }

  @override
  void writeStream(InputStream stream) {
    final held = stream.position;
    try {
      final chunk = Uint8List(InkpackService._ioBufferSize);
      while (!stream.isEOS) {
        final got = stream.readInto(chunk, 0, chunk.length);
        if (got <= 0) break;
        writeBytes(chunk, length: got);
      }
    } finally {
      stream.setPosition(held);
    }
  }

  @override
  Uint8List subset(int start, [int? end]) => _fileOut.subset(start, end);
}

// --- Pure-Dart Immutable Isolate DTOs ---

final class _ExportCollectionSpec {
  const _ExportCollectionSpec({
    required this.scopeName,
    required this.exportedAtIso,
    required this.folders,
    required this.notebooks,
  });

  final String scopeName;
  final String exportedAtIso;
  final List<_ExportFolderDto> folders;
  final List<_ExportNotebookDto> notebooks;
}

final class _ExportJobRequest {
  const _ExportJobRequest({
    required this.scopeName,
    required this.exportedAtIso,
    required this.outputTempPath,
    required this.folders,
    required this.notebooks,
  });

  final String scopeName;
  final String exportedAtIso;
  final String outputTempPath;
  final List<_ExportFolderDto> folders;
  final List<_ExportNotebookDto> notebooks;
}

final class _ExportFolderDto {
  const _ExportFolderDto({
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

final class _ExportNotebookDto {
  const _ExportNotebookDto({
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
  final List<_ExportPageDto> pages;
  final List<_ExportAssetDto> assets;
}

final class _ExportPageDto {
  const _ExportPageDto({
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

final class _ExportAssetDto {
  const _ExportAssetDto({required this.fileName, required this.diskPath});

  final String fileName;
  final String diskPath;
}

final class _ExportJobSummary {
  const _ExportJobSummary({
    required this.notebookCount,
    required this.pageCount,
    required this.assetCount,
    required this.totalBytes,
  });

  final int notebookCount;
  final int pageCount;
  final int assetCount;
  final int totalBytes;
}

final class _ImportJobRequest {
  const _ImportJobRequest({
    required this.archiveFilePath,
    required this.stagingDirPath,
    required this.maxDecompressedBytes,
  });

  final String archiveFilePath;
  final String stagingDirPath;
  final int maxDecompressedBytes;
}

final class _StagedArchiveEntry {
  const _StagedArchiveEntry({
    required this.diskPath,
    required this.sha256Hex,
    required this.byteLength,
  });

  final String diskPath;
  final String sha256Hex;
  final int byteLength;
}

final class _StagedImportPlan {
  const _StagedImportPlan({required this.folders, required this.notebooks});

  final List<_ParsedFolderManifest> folders;
  final List<_ValidatedNotebookPackage> notebooks;
}

final class _ParsedFolderManifest {
  const _ParsedFolderManifest({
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

final class _ValidatedNotebookPackage {
  const _ValidatedNotebookPackage({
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
  final List<_ValidatedPagePayload> pages;
  final Map<String, String> stagedAssetsByFileName;
}

final class _ValidatedPagePayload {
  const _ValidatedPagePayload({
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
