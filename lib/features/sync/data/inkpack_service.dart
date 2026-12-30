// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/logging/local_log_service.dart';
import '../../elements/data/elements_repository.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/inkpack_import_models.dart';
import 'elements_inkpack_codec.dart';
import 'inkpack/inkpack_archive_encoder.dart';
import 'inkpack/inkpack_export_collector.dart';
import 'inkpack/inkpack_manifest_validator.dart';
import 'inkpack/inkpack_models.dart';
import 'inkpack/inkpack_security.dart';
import 'inkpack/inkpack_streaming_io.dart';
import 'inkpack_import_committer.dart';
import 'inkpack_import_helpers.dart';

export '../domain/inkpack_import_models.dart'
    show
        InkpackCollisionEntry,
        InkpackCollisionPolicy,
        InkpackExportResult,
        InkpackImportResult,
        InkpackInspectionResult,
        InkpackScope;
export 'inkpack/inkpack_models.dart' show InkpackException;
export 'inkpack/inkpack_streaming_io.dart'
    show createBoundedHashingOutputStreamForTest;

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
    ElementsRepository? elementsRepository,
    this.onElementsMutated,
    Uuid? uuid,
    this._tempBaseDir,
  }) : _elementsRepository =
           elementsRepository ??
           ElementsRepository(directories: _storage.directories),
       _uuid = uuid ?? const Uuid();

  static const int formatVersion = InkpackFormatConstants.formatVersion;
  static const int defaultMaxDecompressedBytes =
      InkpackFormatConstants.defaultMaxDecompressedBytes;
  static const int defaultMaxEntryCount =
      InkpackFormatConstants.defaultMaxEntryCount;

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final ElementsRepository _elementsRepository;
  final void Function()? onElementsMutated;
  final Uuid _uuid;
  final Directory? _tempBaseDir;

  late final InkpackExportCollector _exportCollector = InkpackExportCollector(
    repository: _repository,
    storage: _storage,
    elementsRepository: _elementsRepository,
  );
  late final InkpackImportCommitter _committer = InkpackImportCommitter(
    repository: _repository,
    storage: _storage,
    uuid: _uuid,
  );

  /// Builds an `.inkpack` archive containing a single notebook, its ancestor
  /// folder metadata, pages (`.ink` + sanitized `.json` sidecars),
  /// `source.pdf`, and local image assets, returning its bytes.
  ///
  /// Internally streams the archive to a temporary file on disk in a
  /// background isolate and cleans up the temporary file before returning.
  Future<Uint8List> buildNotebookInkpackBytes(String notebookId) async {
    final spec = await _exportCollector.collectNotebookSpec(notebookId);
    return _buildArchiveBytesViaStreamingTempFile(spec);
  }

  /// Builds an `.inkpack` archive containing all active folders and notebooks
  /// in the local library, returning its bytes.
  ///
  /// Internally streams the archive to a temporary file on disk in a
  /// background isolate and cleans up the temporary file before returning.
  Future<Uint8List> buildFullLibraryInkpackBytes() async {
    final spec = await _exportCollector.collectFullLibrarySpec();
    return _buildArchiveBytesViaStreamingTempFile(spec);
  }

  /// Exports a single notebook to [destinationFilePath] atomically using
  /// disk-streamed ZIP encoding inside a background isolate.
  Future<InkpackExportResult> exportNotebookToInkpack({
    required String notebookId,
    required String destinationFilePath,
  }) async {
    final spec = await _exportCollector.collectNotebookSpec(notebookId);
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
    final spec = await _exportCollector.collectFullLibrarySpec();
    return _exportSpecToFileAtomically(
      spec: spec,
      destinationFilePath: destinationFilePath,
    );
  }

  /// Validates an `.inkpack` file without mutating local storage or SQLite and
  /// returns its summary plus any notebooks colliding with existing local IDs.
  Future<InkpackInspectionResult> inspectInkpack({
    required String archiveFilePath,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
    int maxEntryCount = defaultMaxEntryCount,
  }) async {
    InkpackSecurity.validateImportArgs(
      archiveFilePath: archiveFilePath,
      maxDecompressedBytes: maxDecompressedBytes,
      maxEntryCount: maxEntryCount,
    );
    await InkpackFileIo.ensureArchiveExistsAndNonEmpty(archiveFilePath);

    final stagingDir = await InkpackFileIo.createTempDirectory(
      'inkpack_inspect_',
      baseDir: _tempBaseDir,
    );
    try {
      final request = InkpackImportJobRequest(
        archiveFilePath: archiveFilePath,
        stagingDirPath: stagingDir.path,
        maxDecompressedBytes: maxDecompressedBytes,
        maxEntryCount: maxEntryCount,
      );
      final plan = await Isolate.run(
        () => runInkpackImportValidationIsolate(request),
      );
      final collisions = <InkpackCollisionEntry>[];
      var totalPagesCount = 0;
      for (final pkg in plan.notebooks) {
        totalPagesCount += pkg.pages.length;
        final existing = await _repository.getNotebook(pkg.notebookId);
        if (existing != null) {
          final existingPages = await _repository.getActivePages(existing.id);
          collisions.add(
            InkpackCollisionEntry(
              notebookId: pkg.notebookId,
              incomingTitle: pkg.title,
              existingTitle: existing.title,
              incomingPageCount: pkg.pages.length,
              existingPageCount: existingPages.length,
            ),
          );
        }
      }
      return InkpackInspectionResult(
        scope: plan.scope,
        foldersCount: plan.folders.length,
        notebookCount: plan.notebooks.length,
        totalPagesCount: totalPagesCount,
        collisions: List<InkpackCollisionEntry>.unmodifiable(collisions),
        elementsCount: plan.elements.length,
      );
    } finally {
      await InkpackFileIo.deleteDirectorySafely(stagingDir);
    }
  }

  /// Reads an `.inkpack` file from [archiveFilePath], streams and validates it
  /// completely inside a background isolate against a temporary staging
  /// directory, and commits its contents transactionally into the local
  /// library with full DB/filesystem rollback on error.
  Future<InkpackImportResult> importInkpack({
    required String archiveFilePath,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
    int maxEntryCount = defaultMaxEntryCount,
    InkpackCollisionPolicy collisionPolicy =
        InkpackCollisionPolicy.importAsCopy,
    Map<String, InkpackCollisionPolicy>? collisionPoliciesByNotebookId,
    Future<void> Function(String notebookId, String stage)?
    onCommitStageForTesting,
  }) async {
    InkpackSecurity.validateImportArgs(
      archiveFilePath: archiveFilePath,
      maxDecompressedBytes: maxDecompressedBytes,
      maxEntryCount: maxEntryCount,
    );
    await InkpackFileIo.ensureArchiveExistsAndNonEmpty(archiveFilePath);

    final stagingDir = await InkpackFileIo.createTempDirectory(
      'inkpack_stage_',
      baseDir: _tempBaseDir,
    );
    try {
      final request = InkpackImportJobRequest(
        archiveFilePath: archiveFilePath,
        stagingDirPath: stagingDir.path,
        maxDecompressedBytes: maxDecompressedBytes,
        maxEntryCount: maxEntryCount,
      );
      final plan = await Isolate.run(
        () => runInkpackImportValidationIsolate(request),
      );
      final elementsRollback = plan.elements.isNotEmpty
          ? await InkpackImportHelpers.snapshotElementsDirForRollback(
              rootDir: await _storage.directories.rootDir(),
              backupNonce: _uuid.v4(),
            )
          : null;
      try {
        final elementsResult = await ElementsInkpackCodec.commitStagedElements(
          elementsRepository: _elementsRepository,
          stagedElements: plan.elements,
        );
        final notebookResult = await _committer.commit(
          plan,
          collisionPolicy: collisionPolicy,
          collisionPoliciesByNotebookId: collisionPoliciesByNotebookId,
          onStageForTesting: onCommitStageForTesting,
        );
        if (elementsRollback != null) {
          await InkpackImportHelpers.deleteDirectoryBestEffort(
            elementsRollback.backupDir,
            logger: LocalLogService.instance,
            logSource: 'InkpackService',
          );
        }
        if (elementsResult.mutatedLocalLibrary) {
          onElementsMutated?.call();
        }
        return notebookResult.withElementsSummary(
          importedElementsCount:
              elementsResult.importedCount +
              elementsResult.updatedCount +
              elementsResult.conflictCopiesCount,
          skippedElementsCount: elementsResult.skippedCount,
        );
      } on Object {
        if (elementsRollback != null) {
          await InkpackImportHelpers.restoreElementsDirFromRollback(
            elementsRollback,
            logger: LocalLogService.instance,
            logSource: 'InkpackService',
          );
        }
        rethrow;
      }
    } finally {
      await InkpackFileIo.deleteDirectorySafely(stagingDir);
    }
  }

  /// Validates an in-memory `.inkpack` ZIP payload and imports its contents
  /// transactionally into the local library.
  Future<InkpackImportResult> importInkpackBytes(
    Uint8List archiveBytes, {
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
    int maxEntryCount = defaultMaxEntryCount,
    InkpackCollisionPolicy collisionPolicy =
        InkpackCollisionPolicy.importAsCopy,
    Map<String, InkpackCollisionPolicy>? collisionPoliciesByNotebookId,
    Future<void> Function(String notebookId, String stage)?
    onCommitStageForTesting,
  }) async {
    if (maxDecompressedBytes <= 0) {
      throw const InkpackException(
        'maxDecompressedBytes must be a positive integer.',
      );
    }
    if (maxEntryCount <= 0) {
      throw const InkpackException('maxEntryCount must be a positive integer.');
    }
    if (archiveBytes.isEmpty) {
      throw const InkpackException('Archive payload is empty.');
    }

    final tempDir = await InkpackFileIo.createTempDirectory(
      'inkpack_bytes_',
      baseDir: _tempBaseDir,
    );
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
        maxEntryCount: maxEntryCount,
        collisionPolicy: collisionPolicy,
        collisionPoliciesByNotebookId: collisionPoliciesByNotebookId,
        onCommitStageForTesting: onCommitStageForTesting,
      );
    } finally {
      await InkpackFileIo.deleteDirectorySafely(tempDir);
    }
  }

  Future<InkpackExportResult> _exportSpecToFileAtomically({
    required InkpackExportCollectionSpec spec,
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
    final request = InkpackExportJobRequest(
      scopeName: spec.scopeName,
      exportedAtIso: spec.exportedAtIso,
      outputTempPath: tempFile.path,
      folders: spec.folders,
      notebooks: spec.notebooks,
      elements: spec.elements,
    );

    try {
      final summary = await Isolate.run(() => runInkpackExportIsolate(request));
      try {
        await InkpackFileIo.replaceFileAtomically(tempFile, targetFile);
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
        elementsCount: summary.elementsCount,
      );
    } finally {
      await InkpackFileIo.deleteFileSafely(tempFile);
    }
  }

  Future<Uint8List> _buildArchiveBytesViaStreamingTempFile(
    InkpackExportCollectionSpec spec,
  ) async {
    final tempDir = await InkpackFileIo.createTempDirectory(
      'inkpack_export_',
      baseDir: _tempBaseDir,
    );
    try {
      final tempArchivePath = p.join(tempDir.path, 'archive.inkpack');
      final request = InkpackExportJobRequest(
        scopeName: spec.scopeName,
        exportedAtIso: spec.exportedAtIso,
        outputTempPath: tempArchivePath,
        folders: spec.folders,
        notebooks: spec.notebooks,
        elements: spec.elements,
      );
      await Isolate.run(() => runInkpackExportIsolate(request));
      try {
        return await File(tempArchivePath).readAsBytes();
      } on FileSystemException catch (e) {
        throw InkpackException(
          'Failed to read generated .inkpack archive bytes: ${e.message}',
        );
      }
    } finally {
      await InkpackFileIo.deleteDirectorySafely(tempDir);
    }
  }
}
