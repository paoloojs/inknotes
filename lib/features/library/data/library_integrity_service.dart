// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import 'library_repository.dart';
import 'local_database.dart' as db;
import 'page_storage_service.dart';

/// Category of a missing file referenced by a SQLite library record.
enum MissingFileKind { pageInk, sourcePdf }

/// A SQLite record whose expected on-disk file is missing.
final class MissingFileIssue {
  const MissingFileIssue({
    required this.kind,
    required this.notebookId,
    required this.relativePath,
    this.pageId,
  });

  final MissingFileKind kind;
  final String notebookId;
  final String? pageId;
  final String relativePath;
}

/// An unreferenced file discovered inside the local `notebooks/` directory.
final class OrphanFileIssue {
  const OrphanFileIssue({
    required this.relativePath,
    required this.absolutePath,
    required this.sizeBytes,
  });

  /// Canonical POSIX relative path under the app storage root.
  final String relativePath;

  /// Current absolute path on disk.
  final String absolutePath;

  /// File size in bytes at scan time.
  final int sizeBytes;
}

/// A page whose `.ink` binary payload failed `INK1` validation.
final class CorruptPageIssue {
  const CorruptPageIssue({
    required this.notebookId,
    required this.pageId,
    required this.inkFileRelPath,
    required this.hasValidBackup,
    required this.reason,
  });

  final String notebookId;
  final String pageId;
  final String inkFileRelPath;
  final bool hasValidBackup;
  final String reason;
}

/// Structured result of [LibraryIntegrityService.scan].
final class LibraryIntegrityReport {
  const LibraryIntegrityReport({
    required this.scannedAt,
    required this.checkedFolders,
    required this.checkedNotebooks,
    required this.checkedPages,
    this.missingFiles = const <MissingFileIssue>[],
    this.orphanFiles = const <OrphanFileIssue>[],
    this.recoverableCorruptPages = const <CorruptPageIssue>[],
    this.unrecoverableCorruptPages = const <CorruptPageIssue>[],
  });

  final DateTime scannedAt;
  final int checkedFolders;
  final int checkedNotebooks;
  final int checkedPages;
  final List<MissingFileIssue> missingFiles;
  final List<OrphanFileIssue> orphanFiles;
  final List<CorruptPageIssue> recoverableCorruptPages;
  final List<CorruptPageIssue> unrecoverableCorruptPages;

  /// Total count of all detected integrity issues.
  int get totalIssues =>
      missingFiles.length +
      orphanFiles.length +
      recoverableCorruptPages.length +
      unrecoverableCorruptPages.length;

  /// Whether at least one issue was detected.
  bool get hasIssues => totalIssues > 0;

  /// Whether the library passed all integrity checks with zero issues.
  bool get isHealthy => !hasIssues;

  /// Number of issues that [LibraryIntegrityService.repair] can fix
  /// non-destructively (recoverable corrupt pages + orphan files).
  int get repairableIssues =>
      orphanFiles.length + recoverableCorruptPages.length;

  /// Whether [LibraryIntegrityService.repair] has actionable work to perform.
  bool get hasRepairableIssues => repairableIssues > 0;

  /// Number of issues that cannot be automatically repaired and need user
  /// attention (missing files + corrupt pages with no valid `.bak`).
  int get unresolvedIssues =>
      missingFiles.length + unrecoverableCorruptPages.length;
}

/// Record of a corrupt `.ink` page restored from its validated `.bak` file.
final class RestoredPageRecord {
  const RestoredPageRecord({
    required this.notebookId,
    required this.pageId,
    required this.inkFileRelPath,
    this.quarantinedCorruptPath,
  });

  final String notebookId;
  final String pageId;
  final String inkFileRelPath;
  final String? quarantinedCorruptPath;
}

/// Record of an orphan file archived non-destructively into quarantine.
final class QuarantinedOrphanRecord {
  const QuarantinedOrphanRecord({
    required this.originalRelativePath,
    required this.quarantinedPath,
  });

  final String originalRelativePath;
  final String quarantinedPath;
}

/// Structured result of [LibraryIntegrityService.repair].
final class LibraryIntegrityRepairResult {
  const LibraryIntegrityRepairResult({
    required this.repairedAt,
    this.restoredPages = const <RestoredPageRecord>[],
    this.quarantinedOrphans = const <QuarantinedOrphanRecord>[],
    this.quarantineDirectoryPath,
    this.unresolvedMissingFiles = const <MissingFileIssue>[],
    this.unrecoverableCorruptPages = const <CorruptPageIssue>[],
    this.errors = const <String>[],
  });

  final DateTime repairedAt;
  final List<RestoredPageRecord> restoredPages;
  final List<QuarantinedOrphanRecord> quarantinedOrphans;
  final String? quarantineDirectoryPath;
  final List<MissingFileIssue> unresolvedMissingFiles;
  final List<CorruptPageIssue> unrecoverableCorruptPages;
  final List<String> errors;

  int get totalRepaired => restoredPages.length + quarantinedOrphans.length;
  int get totalUnresolved =>
      unresolvedMissingFiles.length + unrecoverableCorruptPages.length;
  bool get hasUnresolvedIssues => totalUnresolved > 0;
  bool get hasErrors => errors.isNotEmpty;
}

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
        if (pdfFile == null || !await pdfFile.exists()) {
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

      if (inkFile == null || !await inkFile.exists()) {
        missingFiles.add(
          MissingFileIssue(
            kind: MissingFileKind.pageInk,
            notebookId: page.notebookId,
            pageId: page.id,
            relativePath: normalizedInkRel,
          ),
        );
      } else {
        final validation = await _validateInkFile(inkFile);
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
              final bakValidation = await _validateInkFile(bakFile);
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
      if (sidecarFile != null && await sidecarFile.exists()) {
        await _registerSidecarAssets(sidecarFile, referencedPathKeys);
      }
    }

    // 3. Scan `<rootDir>/notebooks/` for unreferenced orphan files.
    final orphanFiles = await _findOrphanFiles(referencedPathKeys);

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

    // 1. Restore recoverable corrupt `.ink` files from validated `.bak`.
    for (final issue in activeReport.recoverableCorruptPages) {
      try {
        final target = await _storage.resolveFile(issue.inkFileRelPath);
        final outcome = await _storage.quarantineCorruptFile(
          target,
          backupValidator: _validateInkBytesBool,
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
      final batchDir = await _createQuarantineBatchDir(root, repairedAt);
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
          await _moveFileSafely(source, destFile);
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

  Future<void> _registerSidecarAssets(
    File sidecarFile,
    Set<String> referencedPathKeys,
  ) async {
    try {
      final raw = await sidecarFile.readAsString();
      if (raw.trim().isEmpty) return;
      final sidecar = PageSidecarData.decodeJson(raw);
      for (final obj in sidecar.objects) {
        if (obj is ImagePageObject && obj.imageRelPath.trim().isNotEmpty) {
          await _registerRelativePath(
            obj.imageRelPath.trim(),
            referencedPathKeys,
          );
        }
      }
    } catch (e) {
      // Malformed sidecar JSON is ignored here so scan never crashes.
      _log(
        'Ignored malformed sidecar JSON while collecting references: $e',
        level: LogLevel.warn,
      );
    }
  }

  Future<List<OrphanFileIssue>> _findOrphanFiles(
    Set<String> referencedPathKeys,
  ) async {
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

      final baseName = p.basename(entity.path);
      // Exclude sync metadata files if present.
      if (baseName.startsWith('sync_') && baseName.endsWith('.json')) {
        continue;
      }

      // Exclude legitimate companion `.bak` and `.corrupt.*` files belonging
      // to a referenced active/trashed record.
      if (_isLegitimateCompanion(entity.path, referencedPathKeys)) {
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

  bool _isLegitimateCompanion(String filePath, Set<String> referencedPathKeys) {
    final lower = filePath.toLowerCase();

    // Companion `.bak` (e.g. `<page>.ink.bak`, `source.pdf.bak`).
    if (lower.endsWith('.bak')) {
      final base = filePath.substring(0, filePath.length - 4);
      if (referencedPathKeys.contains(_pathKey(base))) {
        return true;
      }
    }

    // Companion `.corrupt.<timestamp>` quarantine file created by recovery.
    final corruptIdx = lower.indexOf('.corrupt.');
    if (corruptIdx > 0) {
      final base = filePath.substring(0, corruptIdx);
      if (referencedPathKeys.contains(_pathKey(base))) {
        return true;
      }
    }

    return false;
  }

  Future<_InkValidationResult> _validateInkFile(File file) async {
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      return _InkValidationResult.invalid('Read failed: ${e.message}');
    }

    if (bytes.isEmpty) {
      return const _InkValidationResult.invalid('Empty .ink file (0 bytes)');
    }

    try {
      await _runValidateInkBytes(bytes, maxBytes: _maxInkDecompressedBytes);
      return const _InkValidationResult.valid();
    } on InkPayloadTooLargeException catch (e) {
      return _InkValidationResult.payloadTooLarge(
        'Payload exceeds maximum size (${e.maxBytes} bytes)',
      );
    } on UnsupportedFormatVersionException catch (e) {
      return _InkValidationResult.unsupportedFormatVersion(
        'Newer ${e.formatName} format v${e.foundVersion} '
        '(max supported v${e.maxSupportedVersion})',
      );
    } on FormatException catch (e) {
      return _InkValidationResult.invalid(e.message);
    } on RangeError catch (e) {
      return _InkValidationResult.invalid('Truncated INK1 data: $e');
    } on Object catch (e) {
      return _InkValidationResult.invalid('Decode failed: $e');
    }
  }

  Future<bool> _validateInkBytesBool(List<int> bytes) async {
    if (bytes.isEmpty) return false;
    try {
      final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      await _runValidateInkBytes(data, maxBytes: _maxInkDecompressedBytes);
      return true;
    } catch (e) {
      _log('Backup .ink validation failed: $e', level: LogLevel.warn);
      return false;
    }
  }

  Future<Directory> _createQuarantineBatchDir(
    Directory root,
    DateTime now,
  ) async {
    final utc = now.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${utc.year}${two(utc.month)}${two(utc.day)}_'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}_'
        '${utc.millisecond.toString().padLeft(3, '0')}';
    var dir = Directory(p.join(root.path, 'quarantine', 'orphans_$stamp'));
    var suffix = 1;
    while (await dir.exists()) {
      dir = Directory(
        p.join(root.path, 'quarantine', 'orphans_${stamp}_$suffix'),
      );
      suffix++;
    }
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _moveFileSafely(File source, File destination) async {
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      await source.copy(destination.path);
      if (await destination.exists()) {
        await source.delete();
      }
    }
  }

  String _pathKey(String filePath) {
    final canonical = p.canonicalize(filePath);
    return Platform.isWindows ? canonical.toLowerCase() : canonical;
  }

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

final class _InkValidationResult {
  const _InkValidationResult._({
    required this.isValid,
    this.isPayloadTooLarge = false,
    this.isUnsupportedFormatVersion = false,
    this.reason,
  });

  const _InkValidationResult.valid() : this._(isValid: true);

  const _InkValidationResult.invalid(String reason)
    : this._(isValid: false, reason: reason);

  const _InkValidationResult.payloadTooLarge(String reason)
    : this._(isValid: false, isPayloadTooLarge: true, reason: reason);

  const _InkValidationResult.unsupportedFormatVersion(String reason)
    : this._(isValid: false, isUnsupportedFormatVersion: true, reason: reason);

  final bool isValid;
  final bool isPayloadTooLarge;
  final bool isUnsupportedFormatVersion;
  final String? reason;
}

void _validateInkIsolate(({Uint8List compressed, int maxBytes}) args) {
  InkBinaryCodec.decodeZlib(args.compressed, maxBytes: args.maxBytes);
}

Future<void> _runValidateInkBytes(
  Uint8List compressed, {
  required int maxBytes,
}) {
  final args = (compressed: compressed, maxBytes: maxBytes);
  return Isolate.run(() => _validateInkIsolate(args));
}
