// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../../shared/platform/atomic_file_io.dart';
import 'library_integrity_helpers.dart';
import 'library_integrity_models.dart';
import 'library_repository.dart';
import 'local_database.dart' as db;
import 'page_storage_service.dart';

export 'library_integrity_models.dart';

/// Pure-offline integrity scanner and non-destructive repair service verifying
/// SQLite library metadata against on-disk `.ink`, `.json`, `source.pdf`, and
/// `assets/` files.
///
/// Design guarantees:
/// - **Zero background network traffic** (100% local SQLite + filesystem).
/// - **Trash-safe:** includes soft-deleted folders, notebooks, and pages so
///   trashed notebook files are never falsely flagged as orphans.
/// - **Strictly non-destructive repair:** corrupt `.ink` files are quarantined
///   to `<file>.corrupt.<timestamp>` before restoring from `.bak`; orphan files
///   are moved to `<rootDir>/quarantine/orphans_<timestamp>/...` preserving
///   relative paths and are never silently deleted.
final class LibraryIntegrityService {
  LibraryIntegrityService({
    required this._database,
    required this._directories,
    required this._storage,
    this._logService,
    DateTime Function()? clock,
    this._maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) : _clock = clock ?? DateTime.now;

  factory LibraryIntegrityService.fromRepository(
    LibraryRepository repository, {
    LocalLogService? logService,
    DateTime Function()? clock,
    int maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) => LibraryIntegrityService(
    database: repository.database,
    directories: repository.storage.directories,
    storage: repository.storage,
    logService: logService,
    clock: clock,
    maxInkDecompressedBytes: maxInkDecompressedBytes,
  );

  final db.LocalDatabase _database;
  final AppDirectories _directories;
  final PageStorageService _storage;
  final LocalLogService? _logService;
  final DateTime Function() _clock;
  final int _maxInkDecompressedBytes;

  /// Scans all SQLite records (both active and trashed) against files stored
  /// under `<rootDir>/notebooks/` and validates `.ink` payloads with `INK1`.
  Future<LibraryIntegrityReport> scan() async {
    final scannedAt = _clock();
    final folders = await _database.select(_database.folders).get();
    final notebooks = await _database.select(_database.notebooks).get();
    final pages = await _database.select(_database.pages).get();

    final referencedPathKeys = <String>{};
    final protectedAssetsDirs = <String>[];
    final missingFiles = <MissingFileIssue>[];
    final recoverableCorruptPages = <CorruptPageIssue>[];
    final unrecoverableCorruptPages = <CorruptPageIssue>[];

    // 1. Collect legitimate notebook-level paths (active AND trashed).
    for (final nb in notebooks) {
      await _registerRelativePath(
        PageStorageService.relativeManifestPath(nb.id),
        referencedPathKeys,
      );
      await _registerRelativePath(
        PageStorageService.relativeSessionMetaPath(nb.id),
        referencedPathKeys,
      );

      final rawPdfRel = nb.sourcePdfRelPath?.trim();
      if (rawPdfRel != null && rawPdfRel.isNotEmpty) {
        File? pdfFile;
        String normalizedPdfRel = rawPdfRel;
        try {
          normalizedPdfRel = AppDirectories.normalizeRelativePath(rawPdfRel);
          pdfFile = await _directories.resolveRelativeFile(normalizedPdfRel);
          referencedPathKeys.add(_pathKey(pdfFile.path));
        } on FormatException {
          pdfFile = null;
        }
        if (pdfFile == null ||
            (!await pdfFile.exists() &&
                !(await AtomicFileIo.listOrphanTempFiles(pdfFile))
                    .any((f) => f.existsSync() && f.lengthSync() > 0))) {
          missingFiles.add(
            MissingFileIssue(
              kind: MissingFileKind.sourcePdf,
              notebookId: nb.id,
              relativePath: normalizedPdfRel,
            ),
          );
        }
      }
    }

    // 2. Validate every page record (active AND trashed) and register its
    //    `.ink`, `.json` sidecar, and any referenced image assets.
    for (final page in pages) {
      final rawInkRel = page.inkFileRelPath.trim().isNotEmpty
          ? page.inkFileRelPath.trim()
          : PageStorageService.relativeInkPath(page.notebookId, page.id);

      File? inkFile;
      String normalizedInkRel = rawInkRel;
      try {
        normalizedInkRel = AppDirectories.normalizeRelativePath(rawInkRel);
        inkFile = await _directories.resolveRelativeFile(normalizedInkRel);
        referencedPathKeys.add(_pathKey(inkFile.path));
      } on FormatException {
        inkFile = null;
      }

      if (inkFile == null) {
        missingFiles.add(
          MissingFileIssue(
            kind: MissingFileKind.pageInk,
            notebookId: page.notebookId,
            pageId: page.id,
            relativePath: normalizedInkRel,
          ),
        );
      } else if (!await inkFile.exists()) {
        final hasRecoverableTemp =
            await LibraryIntegrityHelpers.hasValidInkTemp(
              inkFile,
              maxInkDecompressedBytes: _maxInkDecompressedBytes,
            );
        if (!hasRecoverableTemp &&
            await LibraryIntegrityHelpers.hasInkHistoryCompanion(inkFile)) {
          missingFiles.add(
            MissingFileIssue(
              kind: MissingFileKind.pageInk,
              notebookId: page.notebookId,
              pageId: page.id,
              relativePath: normalizedInkRel,
            ),
          );
        }
      } else {
        final validation = await LibraryIntegrityHelpers.validateInkFile(
          inkFile,
          maxInkDecompressedBytes: _maxInkDecompressedBytes,
        );
        if (validation.isUnsupportedFormatVersion) {
          _log(
            'Skipping future-version .ink file $normalizedInkRel '
            '(${validation.reason}); leaving file untouched.',
            level: LogLevel.warn,
          );
        } else if (!validation.isValid) {
          var hasValidBackup = false;
          if (!validation.isPayloadTooLarge) {
            final bakFile = PageStorageService.backupFileFor(inkFile);
            if (await bakFile.exists() && await bakFile.length() > 0) {
              final bakValidation =
                  await LibraryIntegrityHelpers.validateInkFile(
                    bakFile,
                    maxInkDecompressedBytes: _maxInkDecompressedBytes,
                  );
              hasValidBackup = bakValidation.isValid;
            }
          }
          final issue = CorruptPageIssue(
            notebookId: page.notebookId,
            pageId: page.id,
            inkFileRelPath: normalizedInkRel,
            hasValidBackup: hasValidBackup,
            reason: validation.reason ?? 'Invalid INK1 payload',
          );
          if (hasValidBackup) {
            recoverableCorruptPages.add(issue);
          } else {
            unrecoverableCorruptPages.add(issue);
          }
        }
      }

      // Register sibling `.json` sidecar (and any image assets it references).
      final sidecarRel = PageStorageService.relativeSidecarPath(
        page.notebookId,
        page.id,
      );
      final sidecarFile = await _registerRelativePath(
        sidecarRel,
        referencedPathKeys,
      );
      if (sidecarFile != null) {
        final sidecarReadable = await _registerSidecarAssets(
          sidecarFile,
          referencedPathKeys,
        );
        if (!sidecarReadable) {
          final assetsDirPath = await _resolveNotebookAssetsDirKey(
            page.notebookId,
          );
          if (assetsDirPath != null &&
              !protectedAssetsDirs.contains(assetsDirPath)) {
            protectedAssetsDirs.add(assetsDirPath);
          }
        }
      }
    }

    // 3. Scan `<rootDir>/notebooks/` for unreferenced orphan files.
    final orphanFiles = await _findOrphanFiles(
      referencedPathKeys,
      protectedAssetsDirs: protectedAssetsDirs,
    );

    missingFiles.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    orphanFiles.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    recoverableCorruptPages.sort(
      (a, b) => a.inkFileRelPath.compareTo(b.inkFileRelPath),
    );
    unrecoverableCorruptPages.sort(
      (a, b) => a.inkFileRelPath.compareTo(b.inkFileRelPath),
    );

    final report = LibraryIntegrityReport(
      scannedAt: scannedAt,
      checkedFolders: folders.length,
      checkedNotebooks: notebooks.length,
      checkedPages: pages.length,
      missingFiles: List<MissingFileIssue>.unmodifiable(missingFiles),
      orphanFiles: List<OrphanFileIssue>.unmodifiable(orphanFiles),
      recoverableCorruptPages: List<CorruptPageIssue>.unmodifiable(
        recoverableCorruptPages,
      ),
      unrecoverableCorruptPages: List<CorruptPageIssue>.unmodifiable(
        unrecoverableCorruptPages,
      ),
    );

    _log(
      'Library integrity scan completed: '
      'folders=${report.checkedFolders}, '
      'notebooks=${report.checkedNotebooks}, '
      'pages=${report.checkedPages}, '
      'missing=${report.missingFiles.length}, '
      'orphans=${report.orphanFiles.length}, '
      'recoverableCorrupt=${report.recoverableCorruptPages.length}, '
      'unrecoverableCorrupt=${report.unrecoverableCorruptPages.length}.',
      level: report.hasIssues ? LogLevel.warn : LogLevel.info,
    );

    return report;
  }

  /// Non-destructively repairs issues found in [report] (or runs a fresh
  /// [scan] if omitted):
  /// - Restores recoverable corrupt `.ink` files from their validated `.bak`
  ///   while quarantining the corrupt original to `.corrupt.<timestamp>`.
  /// - Moves orphan files into `<rootDir>/quarantine/orphans_<timestamp>/...`
  ///   preserving relative paths; never silently deletes user files.
  /// - Leaves missing files and unrecoverable corrupt pages untouched and
  ///   reports them in the returned [LibraryIntegrityRepairResult].
  Future<LibraryIntegrityRepairResult> repair({
    LibraryIntegrityReport? report,
  }) async {
    final activeReport = report ?? await scan();
    final repairedAt = _clock();

    final restoredPages = <RestoredPageRecord>[];
    final quarantinedOrphans = <QuarantinedOrphanRecord>[];
    final remainingUnrecoverable = <CorruptPageIssue>[
      ...activeReport.unrecoverableCorruptPages,
    ];
    final errors = <String>[];

    // 0. Promote any valid orphan `.tmp` files for referenced pages/sidecars
    //    before quarantining orphans so intact crash-interrupted writes are
    //    recovered instead of moved to quarantine.
    await _recoverReferencedTempFiles(errors);

    // 1. Restore recoverable corrupt `.ink` files from validated `.bak`.
    for (final issue in activeReport.recoverableCorruptPages) {
      try {
        final target = await _storage.resolveFile(issue.inkFileRelPath);
        final outcome = await _storage.quarantineCorruptFile(
          target,
          backupValidator: (bytes) =>
              LibraryIntegrityHelpers.validateInkBytesBool(
                bytes,
                maxInkDecompressedBytes: _maxInkDecompressedBytes,
                onWarning: (msg) => _log(msg, level: LogLevel.warn),
              ),
        );
        if (outcome.restoredFromBackup) {
          restoredPages.add(
            RestoredPageRecord(
              notebookId: issue.notebookId,
              pageId: issue.pageId,
              inkFileRelPath: issue.inkFileRelPath,
              quarantinedCorruptPath: outcome.quarantinedPath,
            ),
          );
        } else {
          remainingUnrecoverable.add(
            CorruptPageIssue(
              notebookId: issue.notebookId,
              pageId: issue.pageId,
              inkFileRelPath: issue.inkFileRelPath,
              hasValidBackup: false,
              reason: 'Backup validation failed during restore',
            ),
          );
          errors.add('Could not restore ${issue.inkFileRelPath} from backup.');
        }
      } catch (e) {
        remainingUnrecoverable.add(issue);
        errors.add('Failed to repair ${issue.inkFileRelPath}: $e');
      }
    }

    // 2. Quarantine orphan files non-destructively under `<root>/quarantine/`.
    String? quarantineDirPath;
    if (activeReport.orphanFiles.isNotEmpty) {
      final root = await _directories.rootDir();
      final batchDir = await LibraryIntegrityHelpers.createQuarantineBatchDir(
        root,
        repairedAt,
      );
      quarantineDirPath = batchDir.path;
      final canonicalBatchDir = p.canonicalize(batchDir.path);

      for (final orphan in activeReport.orphanFiles) {
        try {
          final source = File(orphan.absolutePath);
          if (!await source.exists()) continue;

          final normalizedRel = AppDirectories.normalizeRelativePath(
            orphan.relativePath,
          );
          final destPath = p.joinAll(<String>[
            batchDir.path,
            ...p.posix.split(normalizedRel),
          ]);
          if (!p.isWithin(canonicalBatchDir, p.canonicalize(destPath))) {
            errors.add(
              'Skipped orphan with invalid relative path: '
              '${orphan.relativePath}',
            );
            continue;
          }

          final destFile = File(destPath);
          await destFile.parent.create(recursive: true);
          await LibraryIntegrityHelpers.moveFileSafely(source, destFile);
          quarantinedOrphans.add(
            QuarantinedOrphanRecord(
              originalRelativePath: normalizedRel,
              quarantinedPath: destFile.path,
            ),
          );
        } catch (e) {
          errors.add('Failed to quarantine ${orphan.relativePath}: $e');
        }
      }
    }

    final result = LibraryIntegrityRepairResult(
      repairedAt: repairedAt,
      restoredPages: List<RestoredPageRecord>.unmodifiable(restoredPages),
      quarantinedOrphans: List<QuarantinedOrphanRecord>.unmodifiable(
        quarantinedOrphans,
      ),
      quarantineDirectoryPath: quarantinedOrphans.isEmpty
          ? null
          : quarantineDirPath,
      unresolvedMissingFiles: List<MissingFileIssue>.unmodifiable(
        activeReport.missingFiles,
      ),
      unrecoverableCorruptPages: List<CorruptPageIssue>.unmodifiable(
        remainingUnrecoverable,
      ),
      errors: List<String>.unmodifiable(errors),
    );

    _log(
      'Library integrity repair completed: '
      'restoredPages=${result.restoredPages.length}, '
      'quarantinedOrphans=${result.quarantinedOrphans.length}, '
      'unresolvedMissing=${result.unresolvedMissingFiles.length}, '
      'unrecoverableCorrupt=${result.unrecoverableCorruptPages.length}, '
      'errors=${result.errors.length}.',
      level: result.hasErrors || result.hasUnresolvedIssues
          ? LogLevel.warn
          : LogLevel.info,
    );

    return result;
  }

  Future<File?> _registerRelativePath(
    String relPath,
    Set<String> referencedPathKeys,
  ) async {
    try {
      final file = await _directories.resolveRelativeFile(relPath);
      referencedPathKeys.add(_pathKey(file.path));
      return file;
    } on FormatException {
      return null;
    }
  }

  Future<void> _recoverReferencedTempFiles(List<String> errors) async {
    final pages = await _database.select(_database.pages).get();
    for (final page in pages) {
      final rawInkRel = page.inkFileRelPath.trim().isNotEmpty
          ? page.inkFileRelPath.trim()
          : PageStorageService.relativeInkPath(page.notebookId, page.id);
      try {
        final inkFile = await _directories.resolveRelativeFile(rawInkRel);
        if (!await inkFile.exists()) {
          await _storage.recoverOrphanTempFile(
            inkFile,
            maxInkDecompressedBytes: _maxInkDecompressedBytes,
          );
        }
      } catch (e) {
        errors.add('Failed to recover temp ink for $rawInkRel: $e');
      }
      final sidecarRel = PageStorageService.relativeSidecarPath(
        page.notebookId,
        page.id,
      );
      try {
        final sidecarFile = await _directories.resolveRelativeFile(sidecarRel);
        if (!await sidecarFile.exists()) {
          await _storage.recoverOrphanTempFile(sidecarFile);
        }
      } catch (e) {
        errors.add('Failed to recover temp sidecar for $sidecarRel: $e');
      }
    }
  }

  Future<String?> _resolveNotebookAssetsDirKey(String notebookId) async {
    try {
      final safeId = AppDirectories.validateSingleSegment(
        notebookId,
        label: 'notebookId',
      );
      final rootDir = await _directories.rootDir();
      return _pathKey(p.join(rootDir.path, 'notebooks', safeId, 'assets'));
    } on FormatException {
      return null;
    }
  }

  Future<bool> _registerSidecarAssets(
    File sidecarFile,
    Set<String> referencedPathKeys,
  ) async {
    final bakFile = PageStorageService.backupFileFor(sidecarFile);
    final tempFiles = await AtomicFileIo.listOrphanTempFiles(sidecarFile);
    final primaryExists = await sidecarFile.exists();
    final bakExists = await bakFile.exists();

    if (!primaryExists && !bakExists && tempFiles.isEmpty) {
      return true;
    }

    final candidates = <File>[
      if (primaryExists) sidecarFile,
      if (bakExists) bakFile,
      ...tempFiles,
    ];

    for (final candidate in candidates) {
      try {
        final raw = await candidate.readAsString();
        if (raw.trim().isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, Object?>) continue;
        final sidecar = PageSidecarData.decodeJson(raw);
        for (final obj in sidecar.objects) {
          if (obj is ImagePageObject && obj.imageRelPath.trim().isNotEmpty) {
            await _registerRelativePath(
              obj.imageRelPath.trim(),
              referencedPathKeys,
            );
          }
        }
        return true;
      } catch (e) {
        _log(
          'Sidecar JSON unreadable (${p.basename(candidate.path)}): $e',
          level: LogLevel.warn,
        );
      }
    }

    // All existing sidecar candidates failed to parse: suspend orphan asset
    // flagging for this notebook so referenced images are never quarantined.
    return false;
  }

  Future<List<OrphanFileIssue>> _findOrphanFiles(
    Set<String> referencedPathKeys, {
    List<String> protectedAssetsDirs = const <String>[],
  }) async {
    final rootDir = await _directories.rootDir();
    final notebooksDir = Directory(p.join(rootDir.path, 'notebooks'));
    if (!await notebooksDir.exists()) {
      return <OrphanFileIssue>[];
    }

    final orphans = <OrphanFileIssue>[];
    await for (final entity in notebooksDir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;

      final key = _pathKey(entity.path);
      if (referencedPathKeys.contains(key)) continue;

      if (protectedAssetsDirs.any((dir) => p.isWithin(dir, key))) {
        continue;
      }

      final baseName = p.basename(entity.path);
      // Exclude sync metadata files if present.
      if (baseName.startsWith('sync_') && baseName.endsWith('.json')) {
        continue;
      }

      // Exclude legitimate companion `.bak`, `.tmp`, and `.corrupt.*` files
      // belonging to a referenced active/trashed record.
      if (LibraryIntegrityHelpers.isLegitimateCompanion(
        entity.path,
        referencedPathKeys,
      )) {
        continue;
      }

      final relNative = p.relative(entity.path, from: rootDir.path);
      final relPosix = p.posix.joinAll(p.split(relNative));
      int sizeBytes = 0;
      try {
        sizeBytes = await entity.length();
      } catch (e) {
        _log('Unable to stat orphan file size: $e', level: LogLevel.warn);
      }

      orphans.add(
        OrphanFileIssue(
          relativePath: relPosix,
          absolutePath: entity.path,
          sizeBytes: sizeBytes,
        ),
      );
    }

    return orphans;
  }

  String _pathKey(String filePath) => LibraryIntegrityHelpers.pathKey(filePath);

  void _log(String message, {LogLevel level = LogLevel.info}) {
    try {
      (_logService ?? LocalLogService.instance).log(
        message,
        level: level,
        source: 'LibraryIntegrityService',
      );
    } catch (_) {
      // Diagnostic logging must never throw.
    }
  }
}
