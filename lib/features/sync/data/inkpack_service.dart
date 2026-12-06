import 'dart:convert';
import 'dart:io';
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
enum InkpackScope {
  notebook,
  fullLibrary,
}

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
/// Archives never contain `library.sqlite` and verify SHA-256 checksums plus
/// `INK1` binary integrity before mutating local storage or SQLite.
final class InkpackService {
  InkpackService({
    required this._repository,
    required this._storage,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  static const int formatVersion = 1;
  static const int defaultMaxDecompressedBytes = 256 * 1024 * 1024;
  static const int _manifestSchemaVersion = 1;

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;

  /// Builds an in-memory `.inkpack` archive containing a single notebook, its
  /// ancestor folder metadata, pages (`.ink` + sanitized `.json` sidecars),
  /// `source.pdf`, and local image assets.
  Future<Uint8List> buildNotebookInkpackBytes(String notebookId) async {
    final built = await _buildNotebookArchive(notebookId);
    return built.bytes;
  }

  /// Builds an in-memory `.inkpack` archive containing all active folders and
  /// notebooks in the local library.
  Future<Uint8List> buildFullLibraryInkpackBytes() async {
    final built = await _buildFullLibraryArchive();
    return built.bytes;
  }

  /// Exports a single notebook to [destinationFilePath] atomically.
  Future<InkpackExportResult> exportNotebookToInkpack({
    required String notebookId,
    required String destinationFilePath,
  }) async {
    final built = await _buildNotebookArchive(notebookId);
    await _writeArchiveAtomically(destinationFilePath, built.bytes);
    return InkpackExportResult(
      archivePath: destinationFilePath,
      notebookCount: built.notebookCount,
      pageCount: built.pageCount,
      assetCount: built.assetCount,
      totalBytes: built.bytes.length,
    );
  }

  /// Exports the full active library to [destinationFilePath] atomically.
  Future<InkpackExportResult> exportFullLibraryToInkpack({
    required String destinationFilePath,
  }) async {
    final built = await _buildFullLibraryArchive();
    await _writeArchiveAtomically(destinationFilePath, built.bytes);
    return InkpackExportResult(
      archivePath: destinationFilePath,
      notebookCount: built.notebookCount,
      pageCount: built.pageCount,
      assetCount: built.assetCount,
      totalBytes: built.bytes.length,
    );
  }

  /// Reads an `.inkpack` file from [archiveFilePath], validates it completely,
  /// and imports its contents non-destructively into the local library.
  Future<InkpackImportResult> importInkpack({
    required String archiveFilePath,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
  }) async {
    final file = File(archiveFilePath);
    if (!await file.exists()) {
      throw InkpackException('Archive file not found: $archiveFilePath');
    }
    final Uint8List archiveBytes;
    try {
      archiveBytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      throw InkpackException(
        'Failed to read archive "$archiveFilePath": ${e.message}',
      );
    }
    return importInkpackBytes(
      archiveBytes,
      maxDecompressedBytes: maxDecompressedBytes,
    );
  }

  /// Validates an in-memory `.inkpack` ZIP payload and imports its contents
  /// non-destructively into the local library.
  ///
  /// All security, structural, SHA-256, and `INK1` binary checks run to
  /// completion before any local files or SQLite rows are mutated.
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

    // 1. Decode ZIP with CRC verification.
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(archiveBytes, verify: true);
    } on Object catch (e) {
      throw InkpackException('Failed to decode .inkpack ZIP archive: $e');
    }

    // 2. Anti-zip-slip, anti-sqlite, and anti-zip-bomb inspection.
    final filesByPath = <String, Uint8List>{};
    var declaredTotalBytes = 0;
    var actualTotalBytes = 0;

    for (final entry in archive.files) {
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
          'Archive must not contain SQLite database files: "${entry.name}"',
        );
      }

      if (!entry.isFile) {
        continue;
      }

      if (normalized.isEmpty) {
        throw const InkpackException(
          'Archive contains a file entry with an empty path.',
        );
      }

      if (filesByPath.containsKey(normalized)) {
        throw InkpackException(
          'Archive contains duplicate entry "$normalized".',
        );
      }

      if (entry.size < 0) {
        throw InkpackException(
          'Archive entry "$normalized" declares a negative size.',
        );
      }
      declaredTotalBytes += entry.size;
      if (declaredTotalBytes > maxDecompressedBytes) {
        throw const InkpackException(
          'Archive exceeds maximum allowed decompressed size',
        );
      }

      final Uint8List decompressed;
      try {
        decompressed = entry.readBytes() ?? Uint8List(0);
      } on Object catch (e) {
        throw InkpackException(
          'Failed to decompress archive entry "$normalized": $e',
        );
      }

      actualTotalBytes += decompressed.length;
      if (actualTotalBytes > maxDecompressedBytes) {
        throw const InkpackException(
          'Archive exceeds maximum allowed decompressed size',
        );
      }

      filesByPath[normalized] = decompressed;
    }

    // 3. Parse top-level inkpack.json.
    final rootMetaBytes = filesByPath['inkpack.json'];
    if (rootMetaBytes == null) {
      throw const InkpackException('Archive is missing inkpack.json.');
    }
    final rootMeta = _decodeJsonMap(rootMetaBytes, 'inkpack.json');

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
    // INK1 binary payload BEFORE mutating any local files or SQLite state.
    final validatedNotebooks = <_ValidatedNotebookPackage>[];
    for (final notebookId in notebookIds) {
      validatedNotebooks.add(
        _validateNotebookPackage(notebookId, filesByPath),
      );
    }

    // 6. Commit non-destructively to filesystem & SQLite.
    final knownFolderIds = (await _repository.getAllActiveFolders())
        .map((f) => f.id)
        .toSet();
    var importedFoldersCount = 0;

    final folderColorByPathKey = <String, int>{};
    final orderedFolders = _sortParsedFoldersTopologically(parsedFolders);
    final resolvedFolderByOrigId = <String, Folder>{};
    final folderPathByOrigId = <String, List<String>>{};

    for (final f in orderedFolders) {
      final parentResolved =
          f.parentId == null ? null : resolvedFolderByOrigId[f.parentId!];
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

    for (final pkg in validatedNotebooks) {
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
      final targetTitle =
          hasCollision ? '${pkg.title} (Imported)' : pkg.title;
      if (hasCollision) {
        renamedDueToCollisionCount++;
      }

      final pageIdMap = <String, String>{
        for (final page in pkg.pages)
          page.id: hasCollision ? _uuid.v4() : page.id,
      };

      // Write source.pdf atomically if present.
      String? targetSourcePdfRelPath;
      if (pkg.sourcePdfBytes != null) {
        final nbDir = await _storage.directories.notebookDir(targetNotebookId);
        final pdfFile = File(p.join(nbDir.path, 'source.pdf'));
        await _storage.writeBytesAtomically(
          pdfFile,
          pkg.sourcePdfBytes!,
          createBackup: false,
        );
        targetSourcePdfRelPath =
            PageStorageService.relativeSourcePdfPath(targetNotebookId);
      }

      // Write assets atomically if present.
      if (pkg.assetsByFileName.isNotEmpty) {
        final assetsDir =
            await _storage.directories.notebookAssetsDir(targetNotebookId);
        for (final entry in pkg.assetsByFileName.entries) {
          final assetFile = File(p.join(assetsDir.path, entry.key));
          await _storage.writeBytesAtomically(
            assetFile,
            entry.value,
            createBackup: false,
          );
        }
      }

      // Write page .ink and sanitized/rewritten .json sidecars atomically.
      final availableAssetNames = pkg.assetsByFileName.keys.toSet();
      final hasPageFiles = pkg.pages.any(
        (pg) => pg.inkBytes != null || pg.sidecar != null,
      );
      Directory? pagesDir;
      if (hasPageFiles) {
        pagesDir =
            await _storage.directories.notebookPagesDir(targetNotebookId);
      }

      for (final page in pkg.pages) {
        final targetPageId = pageIdMap[page.id]!;
        if (page.inkBytes != null) {
          final inkFile = File(p.join(pagesDir!.path, '$targetPageId.ink'));
          await _storage.writeBytesAtomically(
            inkFile,
            page.inkBytes!,
            createBackup: false,
          );
        }
        if (page.sidecar != null) {
          final rewritten = _rewriteSidecarForImport(
            page.sidecar!,
            targetNotebookId: targetNotebookId,
            availableAssetFileNames: availableAssetNames,
          );
          if (!rewritten.isEmpty) {
            final sidecarFile =
                File(p.join(pagesDir!.path, '$targetPageId.json'));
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

  // --- Export Builders ---

  Future<_BuiltArchive> _buildNotebookArchive(String notebookId) async {
    final notebook = await _repository.getNotebook(notebookId);
    if (notebook == null || notebook.isDeleted) {
      throw InkpackException('Notebook not found: $notebookId');
    }
    final breadcrumb = notebook.folderId == null
        ? const <Folder>[]
        : await _repository.getFolderBreadcrumb(notebook.folderId);
    return _buildArchive(
      scope: InkpackScope.notebook,
      folders: breadcrumb,
      notebooks: <Notebook>[notebook],
    );
  }

  Future<_BuiltArchive> _buildFullLibraryArchive() async {
    final folders = await _repository.getAllActiveFolders();
    final notebooks = await _repository.getAllActiveNotebooks();
    return _buildArchive(
      scope: InkpackScope.fullLibrary,
      folders: _sortDomainFoldersTopologically(folders),
      notebooks: notebooks,
    );
  }

  Future<_BuiltArchive> _buildArchive({
    required InkpackScope scope,
    required List<Folder> folders,
    required List<Notebook> notebooks,
  }) async {
    final archive = Archive();
    final exportedAt = DateTime.now().toUtc().toIso8601String();

    final rootJson = <String, Object?>{
      'formatVersion': formatVersion,
      'scope': scope.name,
      'exportedAt': exportedAt,
      'folders': <Map<String, Object?>>[
        for (final folder in folders)
          <String, Object?>{
            'id': folder.id,
            'parentId': folder.parentId,
            'name': folder.name,
            'colorArgb': folder.colorArgb,
            'createdAt': folder.createdAt.toUtc().toIso8601String(),
            'updatedAt': folder.updatedAt.toUtc().toIso8601String(),
          },
      ],
      'notebookIds': <String>[for (final nb in notebooks) nb.id],
    };

    _addUtf8File(archive, 'inkpack.json', jsonEncode(rootJson));

    var totalPageCount = 0;
    var totalAssetCount = 0;

    for (final notebook in notebooks) {
      _validateSingleSegment(notebook.id, 'notebookId');

      final breadcrumb = notebook.folderId == null
          ? const <Folder>[]
          : await _repository.getFolderBreadcrumb(notebook.folderId);
      final folderPath = <String>[for (final f in breadcrumb) f.name];

      // Optional source.pdf
      String? sourcePdfSha256;
      if (notebook.hasPdf) {
        final pdfFile = await _storage.resolveFile(notebook.sourcePdfRelPath!);
        if (await pdfFile.exists()) {
          final pdfBytes = await pdfFile.readAsBytes();
          sourcePdfSha256 = _sha256Hex(pdfBytes);
          _addBytesFile(
            archive,
            p.posix.join('notebooks', notebook.id, 'source.pdf'),
            pdfBytes,
          );
        }
      }

      // Active pages (.ink + sanitized .json sidecars)
      final pages = await _repository.getActivePages(notebook.id);
      final pageManifests = <Map<String, Object?>>[];

      for (final page in pages) {
        _validateSingleSegment(page.id, 'pageId');
        totalPageCount++;

        String? inkSha256;
        final inkFile = await _storage.resolveFile(page.inkFileRelPath);
        if (await inkFile.exists()) {
          final inkBytes = await inkFile.readAsBytes();
          if (inkBytes.isNotEmpty) {
            inkSha256 = _sha256Hex(inkBytes);
            _addBytesFile(
              archive,
              p.posix.join('notebooks', notebook.id, 'pages', '${page.id}.ink'),
              inkBytes,
            );
          }
        }

        String? sidecarSha256;
        final sidecarRelPath =
            PageStorageService.relativeSidecarPath(notebook.id, page.id);
        final sidecarFile = await _storage.resolveFile(sidecarRelPath);
        if (await sidecarFile.exists()) {
          final rawSidecar = await sidecarFile.readAsString();
          if (rawSidecar.trim().isNotEmpty) {
            final parsedSidecar = PageSidecarData.decodeJson(rawSidecar);
            final sanitizedSidecar = _sanitizeSidecarForExport(parsedSidecar);
            if (!sanitizedSidecar.isEmpty) {
              final encodedBytes =
                  Uint8List.fromList(utf8.encode(sanitizedSidecar.encodeJson()));
              sidecarSha256 = _sha256Hex(encodedBytes);
              _addBytesFile(
                archive,
                p.posix.join(
                  'notebooks',
                  notebook.id,
                  'pages',
                  '${page.id}.json',
                ),
                encodedBytes,
              );
            }
          }
        }

        pageManifests.add(<String, Object?>{
          'id': page.id,
          'pageIndex': page.pageIndex,
          'widthPt': page.widthPt,
          'heightPt': page.heightPt,
          'templateType': page.style.template.name,
          'backgroundType': page.style.background.name,
          'pdfPageNumber': page.pdfPageNumber,
          'inkSha256': inkSha256,
          'sidecarSha256': sidecarSha256,
          'createdAt': page.createdAt.toUtc().toIso8601String(),
          'updatedAt': page.updatedAt.toUtc().toIso8601String(),
        });
      }

      // Assets under notebooks/<notebookId>/assets/
      final assetHashes = <String, String>{};
      final rootDir = await _storage.directories.rootDir();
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
          final assetBytes = await entity.readAsBytes();
          assetHashes[fileName] = _sha256Hex(assetBytes);
          _addBytesFile(
            archive,
            p.posix.join('notebooks', notebook.id, 'assets', fileName),
            assetBytes,
          );
          totalAssetCount++;
        }
      }

      final manifestJson = <String, Object?>{
        'schemaVersion': _manifestSchemaVersion,
        'notebookId': notebook.id,
        'title': notebook.title,
        'folderId': notebook.folderId,
        'folderPath': folderPath,
        'notebookType': notebook.notebookType.name,
        'coverColorArgb': notebook.coverColorArgb,
        'defaultTemplate': notebook.defaultTemplate.name,
        'defaultBackground': notebook.defaultBackground.name,
        'sourcePdfSha256': sourcePdfSha256,
        'isFavorite': notebook.isFavorite,
        'isPinned': notebook.isPinned,
        'createdAt': notebook.createdAt.toUtc().toIso8601String(),
        'updatedAt': notebook.updatedAt.toUtc().toIso8601String(),
        'pages': pageManifests,
        'assetHashes': assetHashes,
      };

      _addUtf8File(
        archive,
        p.posix.join('notebooks', notebook.id, 'manifest.json'),
        jsonEncode(manifestJson),
      );
    }

    final encoded = ZipEncoder().encodeBytes(archive);
    return _BuiltArchive(
      bytes: encoded,
      notebookCount: notebooks.length,
      pageCount: totalPageCount,
      assetCount: totalAssetCount,
    );
  }

  Future<void> _writeArchiveAtomically(
    String destinationFilePath,
    Uint8List bytes,
  ) async {
    try {
      final targetFile = File(destinationFilePath);
      final parent = targetFile.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      await _storage.writeBytesAtomically(
        targetFile,
        bytes,
        createBackup: false,
      );
    } on FileSystemException catch (e) {
      throw InkpackException(
        'Failed to write .inkpack archive to "$destinationFilePath": '
        '${e.message}',
      );
    }
  }

  // --- Import Validation Helpers ---

  _ValidatedNotebookPackage _validateNotebookPackage(
    String notebookId,
    Map<String, Uint8List> filesByPath,
  ) {
    final manifestPath = p.posix.join('notebooks', notebookId, 'manifest.json');
    final manifestBytes = filesByPath[manifestPath];
    if (manifestBytes == null) {
      throw InkpackException(
        'Archive is missing manifest "$manifestPath" for notebook "$notebookId".',
      );
    }

    final manifest = _decodeJsonMap(manifestBytes, manifestPath);
    final schemaVersion =
        _readRequiredInt(manifest, 'schemaVersion', manifestPath);
    if (schemaVersion != _manifestSchemaVersion) {
      throw InkpackException(
        'Unsupported manifest schemaVersion $schemaVersion in "$manifestPath".',
      );
    }

    final declaredId =
        _readRequiredString(manifest, 'notebookId', manifestPath);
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
        throw InkpackException(
          'Invalid "folderId" in "$manifestPath".',
        );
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

    final notebookType =
        NotebookType.fromStorageName(manifest['notebookType'] as String?);
    final coverColorArgb =
        (manifest['coverColorArgb'] as num?)?.toInt() ?? 0xFF1E293B;
    final defaultTemplate =
        PaperTemplate.fromStorageName(manifest['defaultTemplate'] as String?);
    final defaultBackground =
        PageBackground.fromStorageName(manifest['defaultBackground'] as String?);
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

    // Validate optional source.pdf
    final rawPdfHash = manifest['sourcePdfSha256'];
    if (rawPdfHash != null && rawPdfHash is! String) {
      throw InkpackException('Invalid "sourcePdfSha256" in "$manifestPath".');
    }
    final pdfEntryPath = p.posix.join('notebooks', notebookId, 'source.pdf');
    Uint8List? sourcePdfBytes;
    if (rawPdfHash is String && rawPdfHash.isNotEmpty) {
      final bytes = filesByPath[pdfEntryPath];
      if (bytes == null) {
        throw InkpackException(
          'Missing "$pdfEntryPath" declared in "$manifestPath".',
        );
      }
      _verifySha256(bytes, rawPdfHash, pdfEntryPath);
      sourcePdfBytes = bytes;
    } else if (filesByPath.containsKey(pdfEntryPath)) {
      throw InkpackException(
        'Archive contains unverified "$pdfEntryPath" without sourcePdfSha256.',
      );
    }

    // Validate assets
    final assetsByFileName = <String, Uint8List>{};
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
        final assetPath =
            p.posix.join('notebooks', notebookId, 'assets', fileName);
        final assetBytes = filesByPath[assetPath];
        if (assetBytes == null) {
          throw InkpackException(
            'Missing asset "$assetPath" declared in "$manifestPath".',
          );
        }
        _verifySha256(assetBytes, expectedHash, assetPath);
        assetsByFileName[fileName] = assetBytes;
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
        throw InkpackException(
          'Invalid page entry in "$manifestPath".',
        );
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

      final templateType =
          PaperTemplate.fromStorageName(rawPage['templateType'] as String?);
      final backgroundType =
          PageBackground.fromStorageName(rawPage['backgroundType'] as String?);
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

      // Verify .ink binary payload
      final rawInkHash = rawPage['inkSha256'];
      if (rawInkHash != null && rawInkHash is! String) {
        throw InkpackException(
          'Invalid "inkSha256" for page "$pageId" in "$manifestPath".',
        );
      }
      final inkPath =
          p.posix.join('notebooks', notebookId, 'pages', '$pageId.ink');
      Uint8List? inkBytes;
      if (rawInkHash is String && rawInkHash.isNotEmpty) {
        final bytes = filesByPath[inkPath];
        if (bytes == null) {
          throw InkpackException(
            'Missing ink payload "$inkPath" declared in "$manifestPath".',
          );
        }
        _verifySha256(bytes, rawInkHash, inkPath);
        try {
          InkBinaryCodec.decodeZlib(bytes);
        } on Object catch (e) {
          throw InkpackException(
            'Corrupt or invalid INK1 payload "$inkPath": $e',
          );
        }
        inkBytes = bytes;
      } else if (filesByPath.containsKey(inkPath)) {
        throw InkpackException(
          'Archive contains unverified "$inkPath" without inkSha256.',
        );
      }

      // Verify .json sidecar payload
      final rawSidecarHash = rawPage['sidecarSha256'];
      if (rawSidecarHash != null && rawSidecarHash is! String) {
        throw InkpackException(
          'Invalid "sidecarSha256" for page "$pageId" in "$manifestPath".',
        );
      }
      final sidecarPath =
          p.posix.join('notebooks', notebookId, 'pages', '$pageId.json');
      PageSidecarData? sidecar;
      if (rawSidecarHash is String && rawSidecarHash.isNotEmpty) {
        final bytes = filesByPath[sidecarPath];
        if (bytes == null) {
          throw InkpackException(
            'Missing sidecar "$sidecarPath" declared in "$manifestPath".',
          );
        }
        _verifySha256(bytes, rawSidecarHash, sidecarPath);
        try {
          final rawJson = utf8.decode(bytes);
          sidecar = PageSidecarData.decodeJson(rawJson);
        } on Object catch (e) {
          throw InkpackException(
            'Corrupt or invalid sidecar JSON "$sidecarPath": $e',
          );
        }
      } else if (filesByPath.containsKey(sidecarPath)) {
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
          inkBytes: inkBytes,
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
      sourcePdfBytes: sourcePdfBytes,
      pages: validatedPages,
      assetsByFileName: assetsByFileName,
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

  // --- Low-Level Parsing, Hashing & Ordering Helpers ---

  static void _addUtf8File(Archive archive, String posixPath, String content) {
    final bytes = Uint8List.fromList(utf8.encode(content));
    _addBytesFile(archive, posixPath, bytes);
  }

  static void _addBytesFile(
    Archive archive,
    String posixPath,
    Uint8List bytes,
  ) {
    archive.addFile(ArchiveFile.bytes(posixPath, bytes));
  }

  static String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  static void _verifySha256(
    Uint8List bytes,
    String expectedHex,
    String entryPath,
  ) {
    final actual = _sha256Hex(bytes);
    if (actual != expectedHex.toLowerCase()) {
      throw InkpackException(
        'SHA-256 checksum mismatch for "$entryPath" '
        '(expected $expectedHex, got $actual).',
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

  static Map<String, Object?> _decodeJsonMap(Uint8List bytes, String source) {
    try {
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

  static DateTime _parseTimestamp(
    Object? raw,
    String key,
    String source,
  ) {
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
      final name =
          _readRequiredString(entry, 'name', 'inkpack.json.folders').trim();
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

final class _BuiltArchive {
  const _BuiltArchive({
    required this.bytes,
    required this.notebookCount,
    required this.pageCount,
    required this.assetCount,
  });

  final Uint8List bytes;
  final int notebookCount;
  final int pageCount;
  final int assetCount;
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
    required this.sourcePdfBytes,
    required this.pages,
    required this.assetsByFileName,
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
  final Uint8List? sourcePdfBytes;
  final List<_ValidatedPagePayload> pages;
  final Map<String, Uint8List> assetsByFileName;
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
    required this.inkBytes,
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
  final Uint8List? inkBytes;
  final PageSidecarData? sidecar;
}
