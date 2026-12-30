// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/logging/local_log_service.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/page_order_merger.dart';
import '../../domain/sync_blob_paths.dart';
import '../../domain/sync_remote_provider.dart';
import '../sync_remote_lock_manager.dart';
import 'local_manifest_builder.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_planner.dart';
import 'notebook_merge_helpers.dart';
import 'page_conflict_copy_writer.dart';
import 'page_merge_executor.dart';
import 'sync_payload_transfer.dart';

/// Outcome of a Case-C 3-way merge for a notebook present on both local and
/// remote sides.
final class NotebookMergeResult {
  const NotebookMergeResult({
    required this.canonicalManifest,
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflicts,
    this.committed = true,
  });

  final NotebookManifest canonicalManifest;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflicts;
  final bool committed;
}

/// Coordinates Case-C 3-way reconciliation for a notebook that exists on both
/// local and remote sides: `source.pdf`, notebook metadata, bidirectional
/// assets, per-page 3-way merge, commutative page-order merge, conditional
/// canonical manifest commit, and deferred remote page deletions.
final class NotebookMergeCoordinator {
  const NotebookMergeCoordinator({
    required this._repository,
    required this._storage,
    required this._lockManager,
    required this._manifestBuilder,
    required this._payloadTransfer,
    required this._pageMerger,
    required this._conflictWriter,
    required this._logger,
    this.logSource = 'ManifestSyncEngine',
  });

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final SyncRemoteLockManager _lockManager;
  final LocalManifestBuilder _manifestBuilder;
  final SyncPayloadTransfer _payloadTransfer;
  final PageMergeExecutor _pageMerger;
  final PageConflictCopyWriter _conflictWriter;
  final LocalLogService _logger;
  final String logSource;

  /// Runs a deterministic 3-way merge for [localNotebook] against [remote] and
  /// optional common ancestor [base].
  Future<NotebookMergeResult> mergeNotebook({
    required SyncRemoteProvider provider,
    required Notebook localNotebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    required NotebookManifest? base,
    required String? remoteManifestEtag,
    required Set<String> remoteFilePaths,
    required List<SyncWarning> warnings,
    required String localNodeId,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
    SyncCancellationToken? cancellationToken,
    void Function()? onPageProcessed,
  }) async {
    final notebookId = local.notebookId;
    var notebookRecordChanged = false;
    var updatedNotebook = localNotebook;

    // 1. Reconcile source.pdf.
    final pdfResult = await NotebookMergeHelpers.reconcileSourcePdf(
      provider: provider,
      storage: _storage,
      payloadTransfer: _payloadTransfer,
      notebookId: notebookId,
      notebook: updatedNotebook,
      local: local,
      remote: remote,
      cancellationToken: cancellationToken,
    );
    updatedNotebook = pdfResult.notebook;
    notebookRecordChanged = pdfResult.changed;

    // 2. Reconcile notebook-level metadata and folderPath when remote changed
    //    and local did not — skipped when remote carries future clock skew.
    if (base != null && !remoteClockSkewed) {
      final metaResult = _reconcileNotebookMetadata(
        notebook: updatedNotebook,
        local: local,
        remote: remote,
        base: base,
      );
      updatedNotebook = metaResult.notebook;
      notebookRecordChanged = notebookRecordChanged || metaResult.changed;

      final folderResult = await NotebookMergeHelpers.reconcileFolderPath(
        repository: _repository,
        notebook: updatedNotebook,
        local: local,
        remote: remote,
        base: base,
      );
      updatedNotebook = folderResult.notebook;
      notebookRecordChanged = notebookRecordChanged || folderResult.changed;
    }

    if (notebookRecordChanged) {
      await _repository.upsertNotebookRecord(updatedNotebook);
    }

    // 3. Reconcile assets bidirectionally (verify SHA-256 on downloads).
    await NotebookMergeHelpers.reconcileAssets(
      provider: provider,
      storage: _storage,
      payloadTransfer: _payloadTransfer,
      notebookId: notebookId,
      local: local,
      remote: remote,
      cancellationToken: cancellationToken,
    );

    PageOrderMergeResult computeOrderMerge({
      required Set<String> survivingLocalIds,
      required Set<String> survivingRemoteIds,
      required Map<String, List<String>> newConflictCopiesByOriginal,
    }) => PageOrderMerger.merge(
      base: base,
      local: local,
      remote: remote,
      survivingLocalIds: survivingLocalIds,
      survivingRemoteIds: survivingRemoteIds,
      newConflictCopiesByOriginal: newConflictCopiesByOriginal,
      localNodeId: localNodeId,
      nowUtc: nowUtc,
      remoteClockSkewed: remoteClockSkewed,
    );

    // 4. Deterministic 3-way merge per page.
    final pageMerge = await _pageMerger.mergePages(
      provider: provider,
      updatedNotebook: updatedNotebook,
      local: local,
      remote: remote,
      base: base,
      remoteFilePaths: remoteFilePaths,
      warnings: warnings,
      nowUtc: nowUtc,
      remoteClockSkewed: remoteClockSkewed,
      cancellationToken: cancellationToken,
      onPageProcessed: onPageProcessed,
      onCancelledWithLocalMutations:
          ({
            required survivingLocalIds,
            required survivingRemoteIds,
            required newConflictCopiesByOriginal,
          }) async {
            final partialOrder = computeOrderMerge(
              survivingLocalIds: survivingLocalIds,
              survivingRemoteIds: survivingRemoteIds,
              newConflictCopiesByOriginal: newConflictCopiesByOriginal,
            );
            await _reindexPagesDensely(notebookId, partialOrder.orderedPageIds);
          },
    );

    // 5. Merge page order deterministically and assemble canonical manifest
    //    (including staged conflict copies and immutable remote blob paths)
    //    BEFORE committing staged conflicts or remote deletes.
    final orderMerge = computeOrderMerge(
      survivingLocalIds: pageMerge.survivingLocalIds,
      survivingRemoteIds: pageMerge.survivingRemoteIds,
      newConflictCopiesByOriginal: pageMerge.newConflictCopiesByOriginal,
    );

    final refreshedNotebook =
        await _repository.getNotebook(notebookId) ?? updatedNotebook;
    final rawRebuilt = await _manifestBuilder.buildInIsolate(refreshedNotebook);
    final rebuiltWithStaged = NotebookMergeHelpers.attachStagedAndBlobPaths(
      rebuilt: rawRebuilt,
      remote: remote,
      pageMerge: pageMerge,
      orderedPageIds: orderMerge.orderedPageIds,
    );
    final canonicalManifest = ManifestSyncPlanner.buildMergedCanonicalManifest(
      rebuilt: rebuiltWithStaged,
      local: local,
      remote: remote,
      orderMerge: orderMerge,
      conflictPageIds: pageMerge.conflictPageIds,
      notebookRecordChanged: notebookRecordChanged,
      localPagesMutated:
          pageMerge.localPagesMutated || pageMerge.stagedConflicts.isNotEmpty,
      hasDeferredRemotePageDeletes:
          pageMerge.deferredRemotePageDeletes.isNotEmpty,
      uploadedPages: pageMerge.uploadedPages,
      downloadedPages: pageMerge.downloadedPages,
      hasConflicts: pageMerge.conflicts.isNotEmpty,
      localNodeId: localNodeId,
      nowUtc: nowUtc,
      remoteClockSkewed: remoteClockSkewed,
    );

    final manifestPath = PageStorageService.relativeManifestPath(notebookId);
    final committed = await _lockManager.uploadManifestConditionally(
      provider: provider,
      manifestPath: manifestPath,
      bytes: Uint8List.fromList(utf8.encode(canonicalManifest.encodeJson())),
      expectedEtag: remoteManifestEtag,
    );
    if (!committed) {
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.manifestPreconditionFailed,
          notebookId: notebookId,
          detailPath: manifestPath,
          message: 'manifest_precondition_failed:$notebookId',
        ),
      );
      _logger.log(
        'Conditional manifest update failed (HTTP 412) for notebook '
        '"$notebookId"; skipping ${pageMerge.deferredRemotePageDeletes.length} '
        'deferred remote delete(s) and keeping prior sync baseline intact.',
        level: LogLevel.warn,
        source: logSource,
      );
      return NotebookMergeResult(
        canonicalManifest: canonicalManifest,
        uploadedPages: pageMerge.uploadedPages,
        downloadedPages: pageMerge.downloadedPages,
        conflicts: pageMerge.conflicts,
        committed: false,
      );
    }

    for (final staged in pageMerge.stagedConflicts) {
      await _conflictWriter.commitStagedConflictCopy(staged);
    }
    await _reindexPagesDensely(notebookId, orderMerge.orderedPageIds);
    await canonicalManifest.writeAtomicallyToLocal(_storage);

    final referencedPaths = SyncBlobPaths.collectReferencedRemotePagePaths(
      canonicalManifest,
    );
    for (final path in pageMerge.deferredRemotePageDeletes.toSet()) {
      if (referencedPaths.contains(path)) continue;
      throwIfSyncCancelled(cancellationToken);
      await provider.deleteFile(path);
    }

    return NotebookMergeResult(
      canonicalManifest: canonicalManifest,
      uploadedPages: pageMerge.uploadedPages,
      downloadedPages: pageMerge.downloadedPages,
      conflicts: pageMerge.conflicts,
      committed: true,
    );
  }

  static ({Notebook notebook, bool changed}) _reconcileNotebookMetadata({
    required Notebook notebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    required NotebookManifest base,
  }) {
    var updated = notebook;
    var changed = false;
    if (local.title == base.title && remote.title != base.title) {
      updated = updated.copyWith(title: remote.title);
      changed = true;
    }
    if (local.isFavorite == base.isFavorite &&
        remote.isFavorite != base.isFavorite) {
      updated = updated.copyWith(isFavorite: remote.isFavorite);
      changed = true;
    }
    if (local.isPinned == base.isPinned && remote.isPinned != base.isPinned) {
      updated = updated.copyWith(isPinned: remote.isPinned);
      changed = true;
    }
    if (local.coverColorArgb == base.coverColorArgb &&
        remote.coverColorArgb != base.coverColorArgb) {
      updated = updated.copyWith(coverColorArgb: remote.coverColorArgb);
      changed = true;
    }
    if (local.defaultTemplate == base.defaultTemplate &&
        remote.defaultTemplate != base.defaultTemplate) {
      updated = updated.copyWith(
        defaultTemplate: PaperTemplate.fromStorageName(remote.defaultTemplate),
      );
      changed = true;
    }
    if (local.defaultBackground == base.defaultBackground &&
        remote.defaultBackground != base.defaultBackground) {
      updated = updated.copyWith(
        defaultBackground: PageBackground.fromStorageName(
          remote.defaultBackground,
        ),
      );
      changed = true;
    }
    return (notebook: updated, changed: changed);
  }

  Future<void> _reindexPagesDensely(
    String notebookId,
    List<String> desiredOrder,
  ) async {
    final currentActive = await _repository.getActivePages(notebookId);
    final activeIds = <String>{for (final pg in currentActive) pg.id};
    final desiredSet = desiredOrder.toSet();
    final denseOrder = <String>[
      for (final id in desiredOrder)
        if (activeIds.contains(id)) id,
      for (final pg in currentActive)
        if (!desiredSet.contains(pg.id)) pg.id,
    ];
    final needsReorder =
        denseOrder.length != currentActive.length ||
        [
          for (var i = 0; i < denseOrder.length; i++)
            currentActive[i].id != denseOrder[i] ||
                currentActive[i].pageIndex != i,
        ].any((changed) => changed);
    if (needsReorder && denseOrder.isNotEmpty) {
      await _repository.updatePageOrder(notebookId, denseOrder);
    }
  }
}
