import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../../../core/document_model/page_conflict_metadata.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../editor/domain/page_objects.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../../library/domain/page_record.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/sync_remote_provider.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'sync_payload_transfer.dart';

/// Creates non-destructive conflict page copies when local and remote versions
/// of the same page diverge (both modified, missing base, or future-skewed
/// remote clock).
final class PageConflictCopyWriter {
  const PageConflictCopyWriter({
    required this._repository,
    required this._storage,
    required this._payloadTransfer,
    required this._uuid,
  });

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final SyncPayloadTransfer _payloadTransfer;
  final Uuid _uuid;

  /// Downloads and validates [remoteEntry], persists it locally as a new
  /// conflict copy page with structured conflict metadata, upserts its SQLite
  /// record, and uploads both the preserved local page and the conflict copy
  /// to [provider].
  Future<SyncConflictRecord> createAndUploadConflictCopy({
    required SyncRemoteProvider provider,
    required Notebook updatedNotebook,
    required String pageId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry remoteEntry,
    required int conflictPageIndex,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
    SyncCancellationToken? cancellationToken,
  }) async {
    final notebookId = updatedNotebook.id;
    final remotePayload = await _payloadTransfer.downloadAndValidatePagePayload(
      provider: provider,
      notebookId: notebookId,
      entry: remoteEntry,
    );
    throwIfSyncCancelled(cancellationToken);

    final conflictPageId = _uuid.v4();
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

    await _storage.directories.notebookPagesDir(notebookId);
    if (remotePayload.inkBytes != null) {
      final conflictInkFile = await _storage.resolveFile(
        PageStorageService.relativeInkPath(notebookId, conflictPageId),
      );
      await _storage.writeBytesAtomically(
        conflictInkFile,
        remotePayload.inkBytes!,
      );
    }
    final conflictSidecarFile = await _storage.resolveFile(
      PageStorageService.relativeSidecarPath(notebookId, conflictPageId),
    );
    await _storage.writeBytesAtomically(
      conflictSidecarFile,
      conflictSidecarBytes,
    );

    await _repository.upsertPageRecord(
      PageRecord(
        id: conflictPageId,
        notebookId: notebookId,
        pageIndex: conflictPageIndex,
        widthPt: remoteEntry.widthPt,
        heightPt: remoteEntry.heightPt,
        style: PageStyle(
          template: PaperTemplate.fromStorageName(remoteEntry.templateType),
          background: PageBackground.fromStorageName(
            remoteEntry.backgroundType,
          ),
        ),
        pdfPageNumber: remoteEntry.pdfPageNumber,
        inkFileRelPath: PageStorageService.relativeInkPath(
          notebookId,
          conflictPageId,
        ),
        createdAt: nowUtc,
        updatedAt: ManifestSyncPlanner.clampTimestamp(
          remoteEntry.updatedAt,
          nowUtc,
          clamp: remoteClockSkewed,
        ),
      ),
    );

    // Upload local page (at original pageId) and the new conflict copy.
    await _payloadTransfer.uploadLocalPageFiles(
      provider: provider,
      notebookId: notebookId,
      localEntry: localEntry,
      remoteEntry: remoteEntry,
    );
    if (remotePayload.inkBytes != null) {
      await provider.uploadFile(
        PageStorageService.relativeInkPath(notebookId, conflictPageId),
        remotePayload.inkBytes!,
      );
    }
    await provider.uploadFile(
      PageStorageService.relativeSidecarPath(notebookId, conflictPageId),
      conflictSidecarBytes,
    );

    return SyncConflictRecord(
      notebookId: notebookId,
      notebookTitle: updatedNotebook.title,
      originalPageId: pageId,
      conflictPageId: conflictPageId,
      originalPageIndex: remoteEntry.pageIndex,
      originalOutlineTitle: cleanOutlineTitle,
    );
  }
}
