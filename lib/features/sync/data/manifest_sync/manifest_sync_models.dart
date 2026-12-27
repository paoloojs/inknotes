// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:path/path.dart' as p;

import '../sync_state_store.dart';

/// High-level lifecycle stage of an active `ManifestSyncEngine.syncWith` run.
enum SyncPhase {
  preparing,
  scanningLocal,
  fetchingRemote,
  syncingNotebooks,
  finalizing,
  cancelled,
  completed,
}

/// Immutable progress snapshot emitted during `ManifestSyncEngine.syncWith`.
final class SyncProgress {
  const SyncProgress({
    required this.phase,
    this.processedNotebooks = 0,
    this.totalNotebooks = 0,
    this.processedPages = 0,
    this.totalPages = 0,
    this.currentNotebookTitle,
    this.detail,
  });

  final SyncPhase phase;
  final int processedNotebooks;
  final int totalNotebooks;
  final int processedPages;
  final int totalPages;
  final String? currentNotebookTitle;
  final String? detail;

  /// Monotonically advancing normalized progress fraction in `[0.0, 1.0]`.
  double? get fraction {
    switch (phase) {
      case SyncPhase.preparing:
        return 0.0;
      case SyncPhase.scanningLocal:
        if (totalNotebooks <= 0) return 0.15;
        final ratio = (processedNotebooks / totalNotebooks).clamp(0.0, 1.0);
        return 0.05 + ratio * 0.20;
      case SyncPhase.fetchingRemote:
        return 0.30;
      case SyncPhase.syncingNotebooks:
        if (totalNotebooks <= 0) return 0.90;
        final pageWeight = totalPages > 0 ? 1.0 : 0.0;
        final pageContribution = totalPages > 0
            ? (processedPages / totalPages).clamp(0.0, 1.0)
            : 0.0;
        final ratio =
            ((processedNotebooks + pageContribution) /
                    (totalNotebooks + pageWeight))
                .clamp(0.0, 1.0);
        return 0.35 + ratio * 0.60;
      case SyncPhase.finalizing:
        return 0.97;
      case SyncPhase.completed:
        return 1.0;
      case SyncPhase.cancelled:
        if (totalNotebooks <= 0) return null;
        return (processedNotebooks / totalNotebooks).clamp(0.0, 1.0);
    }
  }
}

/// Cooperative cancellation token for `ManifestSyncEngine.syncWith`.
final class SyncCancellationToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  /// Whether cancellation has been requested.
  bool get isCancelled => _isCancelled;

  /// Requests cooperative cancellation and notifies registered listeners once.
  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  /// Registers [listener] to be invoked when [cancel] is called (or
  /// immediately if already cancelled).
  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

/// Internal sentinel exception thrown when a [SyncCancellationToken] is
/// triggered during an active sync run.
final class SyncCancelledException implements Exception {
  const SyncCancelledException();
}

/// Throws [SyncCancelledException] if [token] has been cancelled.
void throwIfSyncCancelled(SyncCancellationToken? token) {
  if (token != null && token.isCancelled) {
    throw const SyncCancelledException();
  }
}

/// Category of non-fatal warning detected during a sync pass.
enum SyncWarningKind {
  clockSkewManifest,
  clockSkewTombstone,
  corruptSyncState,
  remoteLockActive,
  remotePageStillExists,
  manifestPreconditionFailed,
  unsupportedFormatVersion,
}

/// Non-fatal diagnostic warning emitted in [SyncReport.warnings].
///
/// User-visible UI text MUST be formatted in the presentation layer from the
/// structured metadata fields ([kind], [detailFileName], [corruptionReason],
/// [skippedEntriesCount], [lockOwnerDeviceId], [lockExpiresAtUtc], [pageId],
/// [skewDuration]) via `AppLocalizations` rather than displaying [message].
final class SyncWarning {
  const SyncWarning({
    required this.kind,
    required this.notebookId,
    required this.message,
    this.skewDuration,
    this.pageId,
    this.detailPath,
    this.corruptionReason,
    this.skippedEntriesCount,
    this.lockOwnerDeviceId,
    this.lockExpiresAtUtc,
    this.foundFormatVersion,
    this.maxSupportedFormatVersion,
  });

  final SyncWarningKind kind;
  final String notebookId;
  final String message;
  final Duration? skewDuration;
  final String? pageId;
  final String? detailPath;
  final SyncStateCorruptionReason? corruptionReason;
  final int? skippedEntriesCount;
  final String? lockOwnerDeviceId;
  final DateTime? lockExpiresAtUtc;
  final int? foundFormatVersion;
  final int? maxSupportedFormatVersion;

  /// Redacted basename of [detailPath] suitable for UI display and logging.
  String? get detailFileName =>
      detailPath != null ? p.basename(detailPath!) : null;
}

/// Describes a non-destructive conflict page copy created during a 3-way merge.
final class SyncConflictRecord {
  const SyncConflictRecord({
    required this.notebookId,
    required this.notebookTitle,
    required this.originalPageId,
    required this.conflictPageId,
    required this.originalPageIndex,
    this.originalOutlineTitle,
  });

  final String notebookId;
  final String notebookTitle;
  final String originalPageId;
  final String conflictPageId;
  final int originalPageIndex;
  final String? originalOutlineTitle;
}

/// Alias kept for convenience alongside [SyncReport].
typedef SyncResult = SyncReport;

/// Summary report returned after an on-demand sync run.
final class SyncReport {
  const SyncReport({
    required this.uploadedNotebooks,
    required this.downloadedNotebooks,
    this.deletedNotebooks = 0,
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflictsCreated,
    required this.errors,
    this.warnings = const <SyncWarning>[],
    this.cancelled = false,
    this.uploadedElements = 0,
    this.downloadedElements = 0,
    this.deletedElements = 0,
    this.elementConflictsCreated = 0,
    required this.completedAt,
  });

  final int uploadedNotebooks;
  final int downloadedNotebooks;
  final int deletedNotebooks;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflictsCreated;
  final List<String> errors;
  final List<SyncWarning> warnings;
  final bool cancelled;
  final int uploadedElements;
  final int downloadedElements;
  final int deletedElements;
  final int elementConflictsCreated;
  final DateTime completedAt;

  bool get hasErrors => errors.isNotEmpty;
  bool get hasConflicts => conflictsCreated.isNotEmpty;
  bool get hasWarnings => warnings.isNotEmpty;

  int get clockSkewWarningsCount => warnings
      .where(
        (w) =>
            w.kind == SyncWarningKind.clockSkewManifest ||
            w.kind == SyncWarningKind.clockSkewTombstone,
      )
      .length;

  bool get hasCorruptSyncStateWarning =>
      warnings.any((w) => w.kind == SyncWarningKind.corruptSyncState);

  bool get hasRemoteLockWarning =>
      warnings.any((w) => w.kind == SyncWarningKind.remoteLockActive);

  int get preservedLocalPagesCount => warnings
      .where((w) => w.kind == SyncWarningKind.remotePageStillExists)
      .length;

  int get manifestPreconditionWarningsCount => warnings
      .where((w) => w.kind == SyncWarningKind.manifestPreconditionFailed)
      .length;

  int get unsupportedFormatWarningsCount => warnings
      .where((w) => w.kind == SyncWarningKind.unsupportedFormatVersion)
      .length;

  bool get hasManifestPreconditionWarning =>
      manifestPreconditionWarningsCount > 0;
}
