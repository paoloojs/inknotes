// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/ink_engine/serialization/ink_format_exceptions.dart';
import '../../../../l10n/app_localizations.dart';
import '../../state/sync_providers.dart';
import 'sections/sync_status_and_progress_section.dart';

/// Formatted presentation feedback derived from a [SyncReport].
final class FormattedSyncFeedback {
  const FormattedSyncFeedback({
    required this.message,
    required this.tone,
    required this.shouldMarkSyncedNow,
  });

  final String message;
  final SyncStatusTone tone;
  final bool shouldMarkSyncedNow;
}

/// Formats a [SyncReport] and all of its structured [SyncWarning] metadata into
/// localized user-facing UI feedback exclusively via [AppLocalizations].
///
/// Data-layer diagnostic strings (`SyncWarning.message`) are never displayed to
/// end users.
FormattedSyncFeedback formatSyncReportFeedback(
  AppLocalizations l10n,
  SyncReport report,
) {
  if (report.cancelled) {
    final baseMsg =
        (report.uploadedNotebooks == 0 && report.downloadedNotebooks == 0)
        ? l10n.syncCancelledIntact
        : l10n.syncCancelledPartialSummary(
            report.uploadedNotebooks,
            report.downloadedNotebooks,
          );
    final lines = <String>[
      baseMsg,
      ..._formatStructuredWarnings(l10n, report, includeRemoteLock: false),
    ];
    return FormattedSyncFeedback(
      message: lines.join('\n'),
      tone: SyncStatusTone.warning,
      shouldMarkSyncedNow: false,
    );
  }

  if (report.hasErrors) {
    final lines = <String>[
      l10n.syncErrorMessage(report.errors.join('; ')),
      ..._formatStructuredWarnings(l10n, report, includeRemoteLock: true),
    ];
    return FormattedSyncFeedback(
      message: lines.join('\n'),
      tone: SyncStatusTone.error,
      shouldMarkSyncedNow: false,
    );
  }

  if (report.hasRemoteLockWarning) {
    final lines = <String>[
      l10n.syncRemoteLockActiveWarning,
      ..._formatStructuredWarnings(l10n, report, includeRemoteLock: false),
    ];
    return FormattedSyncFeedback(
      message: lines.join('\n'),
      tone: SyncStatusTone.warning,
      shouldMarkSyncedNow: false,
    );
  }

  final summary = report.deletedNotebooks > 0
      ? l10n.syncCompletedSummaryWithDeletes(
          report.uploadedNotebooks,
          report.downloadedNotebooks,
          report.deletedNotebooks,
          report.conflictsCreated.length,
        )
      : l10n.syncCompletedSummary(
          report.uploadedNotebooks,
          report.downloadedNotebooks,
          report.conflictsCreated.length,
        );

  final warningLines = _formatStructuredWarnings(
    l10n,
    report,
    includeRemoteLock: false,
  );
  final lines = <String>[summary, ...warningLines];
  final hasNotice = report.hasConflicts || warningLines.isNotEmpty;

  return FormattedSyncFeedback(
    message: lines.join('\n'),
    tone: hasNotice ? SyncStatusTone.warning : SyncStatusTone.success,
    shouldMarkSyncedNow: true,
  );
}

List<String> _formatStructuredWarnings(
  AppLocalizations l10n,
  SyncReport report, {
  required bool includeRemoteLock,
}) {
  final lines = <String>[];

  if (includeRemoteLock && report.hasRemoteLockWarning) {
    lines.add(l10n.syncRemoteLockActiveWarning);
  }

  for (final warning in report.warnings) {
    if (warning.kind != SyncWarningKind.corruptSyncState) continue;
    final fileName = warning.detailFileName ?? 'sync_state.json';
    final skippedCount = warning.skippedEntriesCount ?? 0;
    if (skippedCount > 0) {
      lines.add(l10n.syncCorruptStatePartialWarning(fileName, skippedCount));
    } else {
      lines.add(l10n.syncCorruptStateWarning(fileName));
    }
  }

  if (report.preservedLocalPagesCount > 0) {
    lines.add(
      l10n.syncPreservedLocalPagesWarning(report.preservedLocalPagesCount),
    );
  }

  if (report.manifestPreconditionWarningsCount > 0) {
    lines.add(
      l10n.syncManifestPreconditionWarning(
        report.manifestPreconditionWarningsCount,
      ),
    );
  }

  if (report.clockSkewWarningsCount > 0) {
    lines.add(l10n.syncClockSkewWarning(report.clockSkewWarningsCount));
  }

  if (report.unsupportedFormatWarningsCount > 0) {
    lines.add(
      l10n.syncUnsupportedFormatVersionWarning(
        report.unsupportedFormatWarningsCount,
      ),
    );
  }

  return lines;
}

/// Formats an `.inkpack` import/export error into a localized user-facing
/// message, distinguishing newer format versions from generic I/O or corruption
/// failures.
String formatInkpackErrorFeedback(AppLocalizations l10n, Object error) {
  if (error is UnsupportedFormatVersionException) {
    return l10n.inkpackUnsupportedFormatVersionMessage(
      error.foundVersion,
      error.maxSupportedVersion,
    );
  }
  return l10n.syncErrorMessage('$error');
}

/// Formats a [WebDavCustomCaException] (or unexpected I/O error) into a
/// localized user-facing UI message.
String formatWebDavCustomCaError(AppLocalizations l10n, Object error) {
  if (error is WebDavCustomCaException) {
    switch (error.reason) {
      case WebDavCustomCaFailureReason.containsPrivateKey:
        return l10n.syncWebDavCustomCaErrorPrivateKey;
      case WebDavCustomCaFailureReason.tooLarge:
        return l10n.syncWebDavCustomCaErrorTooLarge;
      case WebDavCustomCaFailureReason.empty:
      case WebDavCustomCaFailureReason.invalidPem:
        return l10n.syncWebDavCustomCaErrorInvalid;
    }
  }
  return l10n.syncErrorMessage('$error');
}
