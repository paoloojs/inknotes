// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/document_model/document_model.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../../library/domain/page_record.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/sync_blob_paths.dart';
import '../../domain/sync_remote_provider.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'sync_payload_transfer.dart';

/// Staged non-destructive conflict page copy uploaded to immutable remote
/// content-addressed blobs and ready to commit locally ONLY AFTER conditional
/// manifest upload succeeds.
final class StagedConflictCopy {
  const StagedConflictCopy({
    required this.record,
    required this.manifestEntry,
    required this.pageRecord,
    required this.inkBytes,
    required this.sidecarBytes,
  });

  final SyncConflictRecord record;
  final ManifestPageEntry manifestEntry;
  final PageRecord pageRecord;
  final Uint8List? inkBytes;
  final Uint8List sidecarBytes;
}

/// Result of staging a conflict resolution for a single diverged page.
final class ConflictStageResult {
  const ConflictStageResult({
    required this.localUpload,
    this.stagedCopy,
    this.deduplicatedConflictPageId,
  });

  final PageBlobUploadResult localUpload;
  final StagedConflictCopy? stagedCopy;
  final String? deduplicatedConflictPageId;
}

/// Creates non-destructive conflict page copies when local and remote versions
/// of the same page diverge (both modified, missing base, or future-skewed
/// remote clock).
final class PageConflictCopyWriter {
  const PageConflictCopyWriter({
    required this._repository,
    required this._storage,
    required this._payloadTransfer,
  });

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final SyncPayloadTransfer _payloadTransfer;

  /// Downloads and validates [remoteEntry], uploads the local page and
  /// conflict copy to immutable content-addressed remote blobs, and returns a
  /// [ConflictStageResult] WITHOUT mutating local disk or SQLite yet.
  ///
  /// Uses a deterministic conflict page ID derived from
  /// `(pageId, remoteEntry.inkSha256, remoteEntry.sidecarSha256)` so HTTP 412
  /// retries never generate duplicate conflict copies.
  Future<ConflictStageResult> stageAndUploadConflictCopy({
    required SyncRemoteProvider provider,
    required Notebook updatedNotebook,
    required String pageId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry remoteEntry,
    required Map<String, ManifestPageEntry> localPages,
    required Map<String, ManifestPageEntry> remotePages,
    required int conflictPageIndex,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
    SyncCancellationToken? cancellationToken,
  }) async {
    final notebookId = updatedNotebook.id;
    final conflictPageId = SyncBlobPaths.deterministicConflictPageId(
      pageId,
      remoteInkSha256: remoteEntry.inkSha256,
      remoteSidecarSha256: remoteEntry.sidecarSha256,
    );

    // Upload local page (at original pageId) to content-addressed remote blobs
    // without overwriting or deleting remoteEntry's existing blobs.
    final localUpload = await _payloadTransfer.uploadLocalPageFiles(
      provider: provider,
      notebookId: notebookId,
      localEntry: localEntry,
      remoteEntry: remoteEntry,
    );

    // Deduplicate if this exact conflict copy already exists locally or remotely.
    if (localPages.containsKey(conflictPageId) ||
        remotePages.containsKey(conflictPageId)) {
      return ConflictStageResult(
        localUpload: localUpload,
        deduplicatedConflictPageId: conflictPageId,
      );
    }

    final remotePayload = await _payloadTransfer.downloadAndValidatePagePayload(
      provider: provider,
      notebookId: notebookId,
      entry: remoteEntry,
    );
    throwIfSyncCancelled(cancellationToken);

    final remoteSidecar = remotePayload.sidecar ?? PageSidecarData.empty;
    final cleanOutlineTitle = PageConflictMetadata.cleanOutlineTitle(
      isConflictCopy: true,
      rawOutlineTitle: remoteSidecar.outlineTitle,
    );
    final conflictSidecar = PageSidecarData(
      objects: remoteSidecar.objects,
      rotationQuarterTurns: remoteSidecar.rotationQuarterTurns,
      isBookmarked: remoteSidecar.isBookmarked,
      outlineTitle: cleanOutlineTitle,
      isConflictCopy: true,
      conflictSourcePageIndex: remoteEntry.pageIndex,
    );
    final conflictSidecarBytes = Uint8List.fromList(
      utf8.encode(conflictSidecar.encodeJson()),
    );
    final conflictSidecarSha256 = computeSha256Hex(conflictSidecarBytes);
    final conflictInkSha256 = remotePayload.inkBytes != null
        ? computeSha256Hex(remotePayload.inkBytes!)
        : null;

    final String? conflictInkBlobPath;
    if (remotePayload.inkBytes != null && conflictInkSha256 != null) {
      conflictInkBlobPath = SyncBlobPaths.pageInkBlobPath(
        notebookId,
        conflictPageId,
        conflictInkSha256,
      );
      await provider.uploadFile(conflictInkBlobPath, remotePayload.inkBytes!);
    } else {
      conflictInkBlobPath = null;
    }

    final conflictSidecarBlobPath = SyncBlobPaths.pageSidecarBlobPath(
      notebookId,
      conflictPageId,
      conflictSidecarSha256,
    );
    await provider.uploadFile(conflictSidecarBlobPath, conflictSidecarBytes);

    final safeUpdatedAt = ManifestSyncPlanner.clampTimestamp(
      remoteEntry.updatedAt,
      nowUtc,
      clamp: remoteClockSkewed,
    );
    final pageRecord = PageRecord(
      id: conflictPageId,
      notebookId: notebookId,
      pageIndex: conflictPageIndex,
      widthPt: remoteEntry.widthPt,
      heightPt: remoteEntry.heightPt,
      style: PageStyle(
        template: PaperTemplate.fromStorageName(remoteEntry.templateType),
        background: PageBackground.fromStorageName(remoteEntry.backgroundType),
      ),
      pdfPageNumber: remoteEntry.pdfPageNumber,
      inkFileRelPath: PageStorageService.relativeInkPath(
        notebookId,
        conflictPageId,
      ),
      createdAt: nowUtc,
      updatedAt: safeUpdatedAt,
    );
    final manifestEntry = ManifestPageEntry(
      id: conflictPageId,
      pageIndex: conflictPageIndex,
      widthPt: remoteEntry.widthPt,
      heightPt: remoteEntry.heightPt,
      templateType: remoteEntry.templateType,
      backgroundType: remoteEntry.backgroundType,
      pdfPageNumber: remoteEntry.pdfPageNumber,
      inkSha256: conflictInkSha256,
      sidecarSha256: conflictSidecarSha256,
      inkBlobPath: conflictInkBlobPath,
      sidecarBlobPath: conflictSidecarBlobPath,
      updatedAt: safeUpdatedAt,
      isConflictCopy: true,
    );
    final record = SyncConflictRecord(
      notebookId: notebookId,
      notebookTitle: updatedNotebook.title,
      originalPageId: pageId,
      conflictPageId: conflictPageId,
      originalPageIndex: remoteEntry.pageIndex,
      originalOutlineTitle: cleanOutlineTitle,
    );

    return ConflictStageResult(
      localUpload: localUpload,
      stagedCopy: StagedConflictCopy(
        record: record,
        manifestEntry: manifestEntry,
        pageRecord: pageRecord,
        inkBytes: remotePayload.inkBytes,
        sidecarBytes: conflictSidecarBytes,
      ),
    );
  }

  /// Persists a previously staged conflict copy to local storage and SQLite
  /// AFTER the canonical manifest has been committed remotely.
  Future<void> commitStagedConflictCopy(StagedConflictCopy staged) async {
    final notebookId = staged.pageRecord.notebookId;
    final conflictPageId = staged.pageRecord.id;
    await _storage.directories.notebookPagesDir(notebookId);
    if (staged.inkBytes != null) {
      final conflictInkFile = await _storage.resolveFile(
        PageStorageService.relativeInkPath(notebookId, conflictPageId),
      );
      await _storage.writeBytesAtomically(conflictInkFile, staged.inkBytes!);
    }
    final conflictSidecarFile = await _storage.resolveFile(
      PageStorageService.relativeSidecarPath(notebookId, conflictPageId),
    );
    await _storage.writeBytesAtomically(
      conflictSidecarFile,
      staged.sidecarBytes,
    );
    await _repository.upsertPageRecord(staged.pageRecord);
  }
}
