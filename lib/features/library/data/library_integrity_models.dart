// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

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

/// Structured result of `LibraryIntegrityService.scan`.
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

  /// Number of issues that `LibraryIntegrityService.repair` can fix
  /// non-destructively (recoverable corrupt pages + orphan files).
  int get repairableIssues =>
      orphanFiles.length + recoverableCorruptPages.length;

  /// Whether `LibraryIntegrityService.repair` has actionable work to perform.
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

/// Structured result of `LibraryIntegrityService.repair`.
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
