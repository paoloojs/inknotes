// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/sync_remote_provider.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_security.dart';
import 'page_conflict_copy_writer.dart';
import 'sync_payload_transfer.dart';

/// Resolved remote blob paths for a single page updated during 3-way merge.
typedef ResolvedPageBlobPaths = ({
  String? inkBlobPath,
  String? sidecarBlobPath,
});

/// Aggregated result of a per-page 3-way reconciliation pass inside a notebook.
final class PageMergeOutcome {
  const PageMergeOutcome({
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflicts,
    required this.stagedConflicts,
    required this.resolvedRemoteBlobPaths,
    required this.survivingLocalIds,
    required this.survivingRemoteIds,
    required this.newConflictCopiesByOriginal,
    required this.conflictPageIds,
    required this.deferredRemotePageDeletes,
    required this.localPagesMutated,
  });

  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflicts;
  final List<StagedConflictCopy> stagedConflicts;
  final Map<String, ResolvedPageBlobPaths> resolvedRemoteBlobPaths;
  final Set<String> survivingLocalIds;
  final Set<String> survivingRemoteIds;
  final Map<String, List<String>> newConflictCopiesByOriginal;
  final Set<String> conflictPageIds;
  final List<String> deferredRemotePageDeletes;
  final bool localPagesMutated;
}

/// Cohesive Case-C notebook merge helpers (folder path reconciliation,
/// bidirectional `source.pdf`/assets sync, and remote blob path assembly) with
/// zero cross-feature editor imports.
abstract final class NotebookMergeHelpers {
  /// Reconciles `folderPath` during a Case-C 3-way merge when remote moved the
  /// notebook and local kept its base folder path.
  static Future<({Notebook notebook, bool changed})> reconcileFolderPath({
    required LibraryRepository repository,
    required Notebook notebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    required NotebookManifest base,
  }) async {
    if (_stringListEquals(local.folderPath, base.folderPath) &&
        !_stringListEquals(remote.folderPath, base.folderPath)) {
      String? targetFolderId;
      for (final segment in remote.folderPath) {
        final trimmed = segment.trim();
        if (trimmed.isEmpty) continue;
        final folder = await repository.ensureFolderByName(
          trimmed,
          parentId: targetFolderId,
        );
        targetFolderId = folder.id;
      }
      if (targetFolderId != notebook.folderId) {
        return (
          notebook: notebook.copyWith(
            folderId: targetFolderId,
            clearFolderId: targetFolderId == null,
          ),
          changed: true,
        );
      }
    }
    return (notebook: notebook, changed: false);
  }

  /// Reconciles `source.pdf` bidirectionally between [local] and [remote].
  static Future<({Notebook notebook, bool changed})> reconcileSourcePdf({
    required SyncRemoteProvider provider,
    required PageStorageService storage,
    required SyncPayloadTransfer payloadTransfer,
    required String notebookId,
    required Notebook notebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    SyncCancellationToken? cancellationToken,
  }) async {
    if (local.sourcePdfSha256 == null && remote.sourcePdfSha256 != null) {
      throwIfSyncCancelled(cancellationToken);
      await storage.directories.notebookDir(notebookId);
      final pdfRelPath = PageStorageService.relativeSourcePdfPath(notebookId);
      final pdfFile = await storage.resolveFile(pdfRelPath);
      await payloadTransfer.downloadVerifiedFileAtomically(
        provider: provider,
        relativePath: pdfRelPath,
        expectedSha256: remote.sourcePdfSha256!,
        targetFile: pdfFile,
        stagingPrefix: 'merge_pdf_',
      );
      return (
        notebook: notebook.copyWith(sourcePdfRelPath: pdfRelPath),
        changed: true,
      );
    }
    if (local.sourcePdfSha256 != null && remote.sourcePdfSha256 == null) {
      throwIfSyncCancelled(cancellationToken);
      await payloadTransfer.uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
    }
    return (notebook: notebook, changed: false);
  }

  /// Reconciles image assets bidirectionally (verifying SHA-256 on downloads).
  static Future<void> reconcileAssets({
    required SyncRemoteProvider provider,
    required PageStorageService storage,
    required SyncPayloadTransfer payloadTransfer,
    required String notebookId,
    required NotebookManifest local,
    required NotebookManifest remote,
    SyncCancellationToken? cancellationToken,
  }) async {
    final localAssets = <String, String>{
      for (final entry in local.assetHashes.entries)
        ManifestSyncSecurity.extractSafeAssetFileName(notebookId, entry.key):
            entry.value,
    };
    final remoteAssets = <String, String>{
      for (final entry in remote.assetHashes.entries)
        ManifestSyncSecurity.extractSafeAssetFileName(notebookId, entry.key):
            entry.value,
    };

    for (final entry in remoteAssets.entries) {
      if (!localAssets.containsKey(entry.key)) {
        throwIfSyncCancelled(cancellationToken);
        final assetRelPath = PageStorageService.relativeImageAssetPath(
          notebookId,
          entry.key,
        );
        await storage.directories.notebookAssetsDir(notebookId);
        final assetFile = await storage.resolveFile(assetRelPath);
        await payloadTransfer.downloadVerifiedFileAtomically(
          provider: provider,
          relativePath: assetRelPath,
          expectedSha256: entry.value,
          targetFile: assetFile,
          stagingPrefix: 'merge_asset_',
        );
      }
    }
    for (final assetName in localAssets.keys) {
      if (!remoteAssets.containsKey(assetName)) {
        throwIfSyncCancelled(cancellationToken);
        await payloadTransfer.uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeImageAssetPath(
            notebookId,
            assetName,
          ),
        );
      }
    }
  }

  /// Merges staged conflict page entries and resolved immutable remote blob
  /// paths onto [rebuilt] before canonical manifest upload.
  static NotebookManifest attachStagedAndBlobPaths({
    required NotebookManifest rebuilt,
    required NotebookManifest remote,
    required PageMergeOutcome pageMerge,
    required List<String> orderedPageIds,
  }) {
    final remoteById = <String, ManifestPageEntry>{
      for (final p in remote.pages) p.id: p,
    };
    final existingIds = <String>{for (final p in rebuilt.pages) p.id};
    final pages = <ManifestPageEntry>[
      for (final entry in rebuilt.pages)
        _applyRemoteBlobPaths(
          entry,
          uploaded: pageMerge.resolvedRemoteBlobPaths[entry.id],
          remoteEntry: remoteById[entry.id],
        ),
      for (final staged in pageMerge.stagedConflicts)
        if (existingIds.add(staged.manifestEntry.id)) staged.manifestEntry,
    ];
    return rebuilt.copyWith(pages: pages, pageOrder: orderedPageIds);
  }

  static ManifestPageEntry _applyRemoteBlobPaths(
    ManifestPageEntry entry, {
    required ResolvedPageBlobPaths? uploaded,
    required ManifestPageEntry? remoteEntry,
  }) {
    String? inkBlobPath;
    if (entry.inkSha256 != null) {
      if (uploaded != null) {
        inkBlobPath = uploaded.inkBlobPath;
      } else if (remoteEntry != null &&
          remoteEntry.inkSha256 == entry.inkSha256) {
        inkBlobPath = remoteEntry.inkBlobPath;
      }
    }
    String? sidecarBlobPath;
    if (entry.sidecarSha256 != null) {
      if (uploaded != null) {
        sidecarBlobPath = uploaded.sidecarBlobPath;
      } else if (remoteEntry != null &&
          remoteEntry.sidecarSha256 == entry.sidecarSha256) {
        sidecarBlobPath = remoteEntry.sidecarBlobPath;
      }
    }
    if (inkBlobPath == entry.inkBlobPath &&
        sidecarBlobPath == entry.sidecarBlobPath) {
      return entry;
    }
    return entry.copyWith(
      inkBlobPath: inkBlobPath,
      clearInkBlobPath: inkBlobPath == null,
      sidecarBlobPath: sidecarBlobPath,
      clearSidecarBlobPath: sidecarBlobPath == null,
    );
  }

  static bool _stringListEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
