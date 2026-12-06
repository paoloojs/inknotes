import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../shared/platform/app_directories.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../editor/domain/page_objects.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/notebook.dart';
import '../../library/domain/page_record.dart';
import '../domain/notebook_manifest.dart';
import '../domain/notebook_tombstone.dart';
import '../domain/sync_remote_provider.dart';

/// Describes a non-destructive conflict page copy created during a 3-way merge.
final class SyncConflictRecord {
  const SyncConflictRecord({
    required this.notebookId,
    required this.notebookTitle,
    required this.originalPageId,
    required this.conflictPageId,
    required this.conflictPageTitle,
  });

  final String notebookId;
  final String notebookTitle;
  final String originalPageId;
  final String conflictPageId;
  final String conflictPageTitle;
}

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
    required this.completedAt,
  });

  final int uploadedNotebooks;
  final int downloadedNotebooks;
  final int deletedNotebooks;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflictsCreated;
  final List<String> errors;
  final DateTime completedAt;

  bool get hasErrors => errors.isNotEmpty;
  bool get hasConflicts => conflictsCreated.isNotEmpty;
}

/// Persists the last-synced base [NotebookManifest] snapshot per notebook in
/// `<root>/sync_state.json` to power deterministic 3-way page merges.
final class SyncStateStore {
  SyncStateStore({required this._storage});

  final PageStorageService _storage;

  Future<Map<String, NotebookManifest>> load() async {
    final file = await _storage.directories.syncStateFile();
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) {
      return <String, NotebookManifest>{};
    }

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <String, NotebookManifest>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return <String, NotebookManifest>{};
      }
      final rawNotebooks = decoded['notebooks'];
      if (rawNotebooks is! Map<String, Object?>) {
        return <String, NotebookManifest>{};
      }
      final result = <String, NotebookManifest>{};
      for (final entry in rawNotebooks.entries) {
        final value = entry.value;
        if (value is! Map<String, Object?>) continue;
        try {
          final manifest = NotebookManifest.fromJson(value);
          result[manifest.notebookId] = manifest;
        } on FormatException {
          // Ignore malformed entry instead of breaking all other notebooks.
        }
      }
      return result;
    } on Object {
      return <String, NotebookManifest>{};
    }
  }

  Future<void> save(Map<String, NotebookManifest> manifests) async {
    final file = await _storage.directories.syncStateFile();
    final sortedIds = manifests.keys.toList()..sort();
    final payload = const JsonEncoder.withIndent('  ').convert(
      <String, Object?>{
        'schemaVersion': 1,
        'notebooks': <String, Object?>{
          for (final id in sortedIds) id: manifests[id]!.toJson(),
        },
      },
    );
    await _storage.writeStringAtomically(file, payload);
  }
}

/// Pure-Dart, on-demand manifest-based 3-way sync engine.
///
/// Reconciles per-notebook manifests (`notebooks/<id>/manifest.json`), binary
/// `.ink` files, `.json` sidecars, image assets, and `source.pdf` files against
/// any [SyncRemoteProvider] while keeping `library.sqlite` strictly local.
final class ManifestSyncEngine {
  ManifestSyncEngine({
    required this._repository,
    required this._storage,
    Uuid? uuid,
  })  : _uuid = uuid ?? const Uuid(),
        _stateStore = SyncStateStore(storage: _storage);

  final LibraryRepository _repository;
  final PageStorageService _storage;
  final Uuid _uuid;
  final SyncStateStore _stateStore;

  /// Runs one complete, deterministic sync pass against [provider].
  Future<SyncReport> syncWith(SyncRemoteProvider provider) async {
    var uploadedNotebooks = 0;
    var downloadedNotebooks = 0;
    var deletedNotebooks = 0;
    var uploadedPages = 0;
    var downloadedPages = 0;
    final conflictsCreated = <SyncConflictRecord>[];
    final errors = <String>[];
    final failedNotebookIds = <String>{};

    // 1. Load last-synced base snapshots & local deletion tombstones.
    final baseManifests = await _stateStore.load();
    final nextBaseState = Map<String, NotebookManifest>.from(baseManifests);
    final localTombstones = await _repository.tombstoneStore.loadAll();

    // 2. Build local manifests for all active notebooks & write manifest.json.
    final localNotebooks = await _repository.getAllActiveNotebooks();
    final localNotebooksById = <String, Notebook>{};
    final localManifests = <String, NotebookManifest>{};

    for (final nb in localNotebooks) {
      try {
        final manifest = await NotebookManifest.buildFromLocal(
          repository: _repository,
          storage: _storage,
          notebook: nb,
        );
        await manifest.writeAtomicallyToLocal(_storage);
        localNotebooksById[nb.id] = nb;
        localManifests[nb.id] = manifest;
      } on Object catch (e) {
        errors.add('Local manifest build failed for notebook ${nb.id}: $e');
        failedNotebookIds.add(nb.id);
      }
    }

    // 3. Discover & download remote manifests, tombstones, and file listings
    //    under `notebooks/`.
    final remoteManifests = <String, NotebookManifest>{};
    final remoteTombstones = <String, NotebookTombstone>{};
    final remoteFilesByNotebook = <String, List<String>>{};
    try {
      final remoteFiles = await provider.listFiles(prefix: 'notebooks');
      for (final file in remoteFiles) {
        final String normalized;
        try {
          normalized = AppDirectories.normalizeRelativePath(file.relativePath);
        } on FormatException {
          continue;
        }
        if (normalized.isEmpty ||
            normalized.toLowerCase().contains('.sqlite')) {
          continue;
        }
        final segments = p.posix.split(normalized);
        if (segments.isEmpty || segments[0] != 'notebooks') {
          continue;
        }

        // Tombstone marker: `notebooks/<notebookId>.tombstone.json`.
        final tombstoneId =
            NotebookTombstone.parseNotebookIdFromRemotePath(normalized);
        if (tombstoneId != null && _isValidSingleId(tombstoneId)) {
          try {
            final bytes = await provider.downloadFile(normalized);
            if (bytes == null) continue;
            final parsed = NotebookTombstone.decodeJson(utf8.decode(bytes));
            if (parsed.notebookId != tombstoneId) {
              throw FormatException(
                'Tombstone notebookId "${parsed.notebookId}" does not match '
                'file "$normalized".',
              );
            }
            remoteTombstones[tombstoneId] = parsed;
          } on Object catch (e) {
            errors.add(
              'Remote tombstone load failed for notebook $tombstoneId: $e',
            );
            failedNotebookIds.add(tombstoneId);
          }
          continue;
        }

        if (segments.length < 3) {
          continue;
        }
        final notebookId = segments[1];
        if (!_isValidSingleId(notebookId)) {
          continue;
        }

        remoteFilesByNotebook
            .putIfAbsent(notebookId, () => <String>[])
            .add(normalized);

        if (segments.length != 3 || segments[2] != 'manifest.json') {
          continue;
        }

        try {
          final bytes = await provider.downloadFile(normalized);
          if (bytes == null) continue;
          final parsed = NotebookManifest.decodeJson(utf8.decode(bytes));
          if (parsed.notebookId != notebookId) {
            throw FormatException(
              'Manifest notebookId "${parsed.notebookId}" does not match '
              'directory "$notebookId".',
            );
          }
          remoteManifests[notebookId] = parsed;
        } on Object catch (e) {
          errors.add('Remote manifest load failed for notebook $notebookId: $e');
          failedNotebookIds.add(notebookId);
        }
      }
    } on Object catch (e) {
      errors.add('Failed to list remote manifests: $e');
      return SyncReport(
        uploadedNotebooks: uploadedNotebooks,
        downloadedNotebooks: downloadedNotebooks,
        deletedNotebooks: deletedNotebooks,
        uploadedPages: uploadedPages,
        downloadedPages: downloadedPages,
        conflictsCreated: conflictsCreated,
        errors: errors,
        completedAt: DateTime.now().toUtc(),
      );
    }

    // 4. Process union of local & remote notebooks and tombstones.
    final allNotebookIds = <String>{
      ...localManifests.keys,
      ...remoteManifests.keys,
      ...localTombstones.keys,
      ...remoteTombstones.keys,
    }.toList()
      ..sort();

    for (final notebookId in allNotebookIds) {
      if (failedNotebookIds.contains(notebookId)) continue;

      final local = localManifests[notebookId];
      final remote = remoteManifests[notebookId];
      final base = baseManifests[notebookId];
      final localTombstone = localTombstones[notebookId];
      final remoteTombstone = remoteTombstones[notebookId];
      final effectiveTombstone = _newerTombstone(
        localTombstone,
        remoteTombstone,
      );

      try {
        if (effectiveTombstone != null) {
          final localLatestMs =
              local != null ? _latestManifestTimestampUtcMs(local) : null;
          final remoteLatestMs =
              remote != null ? _latestManifestTimestampUtcMs(remote) : null;

          final localIsNewerThanDeletion = localLatestMs != null &&
              localLatestMs > effectiveTombstone.deletedAtUtcMs;
          final remoteIsNewerThanDeletion = remoteLatestMs != null &&
              remoteLatestMs > effectiveTombstone.deletedAtUtcMs;

          if (localIsNewerThanDeletion || remoteIsNewerThanDeletion) {
            // Newer modification wins over tombstone -> clear tombstone on both
            // sides and fall through to standard upload/download/merge.
            await _repository.tombstoneStore.removeTombstone(notebookId);
            if (remoteTombstone != null) {
              await provider.deleteFile(
                NotebookTombstone.remotePathFor(notebookId),
              );
            }
          } else {
            // Tombstone wins -> remove remote files, propagate tombstone, and
            // move any active local copy safely to the local Trash (never
            // irreversibly purging local data during sync).
            var propagatedDeletion = false;
            final remotePaths =
                remoteFilesByNotebook[notebookId] ?? const <String>[];
            if (remotePaths.isNotEmpty) {
              for (final path in remotePaths) {
                await provider.deleteFile(path);
              }
              propagatedDeletion = true;
            } else if (remote != null) {
              await provider.deleteFile(
                PageStorageService.relativeManifestPath(notebookId),
              );
              propagatedDeletion = true;
            }

            if (remoteTombstone == null ||
                effectiveTombstone.deletedAtUtcMs >
                    remoteTombstone.deletedAtUtcMs) {
              await provider.uploadFile(
                NotebookTombstone.remotePathFor(notebookId),
                Uint8List.fromList(utf8.encode(effectiveTombstone.encodeJson())),
              );
            }

            if (local != null) {
              final movedToTrash = await _repository.softDeleteNotebook(
                notebookId,
              );
              if (movedToTrash) {
                propagatedDeletion = true;
              }
            }

            await _repository.tombstoneStore.upsertTombstone(
              effectiveTombstone,
            );
            nextBaseState.remove(notebookId);

            if (propagatedDeletion) {
              deletedNotebooks++;
            }
            continue;
          }
        }

        if (local != null && remote == null) {
          // Case A: Local-only notebook -> upload everything to remote.
          final pagesUp = await _uploadWholeNotebook(
            provider: provider,
            local: local,
          );
          uploadedNotebooks++;
          uploadedPages += pagesUp;
          nextBaseState[notebookId] = local;
        } else if (local == null && remote != null) {
          // Case B: Remote-only notebook -> download, verify, sanitize, upsert.
          final pagesDown = await _downloadWholeNotebook(
            provider: provider,
            remote: remote,
          );
          downloadedNotebooks++;
          downloadedPages += pagesDown;
          nextBaseState[notebookId] = remote;
        } else if (local != null && remote != null) {
          // Case C: Exists on both sides -> deterministic 3-way page merge.
          final mergeResult = await _mergeNotebook(
            provider: provider,
            localNotebook: localNotebooksById[notebookId]!,
            local: local,
            remote: remote,
            base: base,
          );
          uploadedPages += mergeResult.uploadedPages;
          downloadedPages += mergeResult.downloadedPages;
          conflictsCreated.addAll(mergeResult.conflicts);
          nextBaseState[notebookId] = mergeResult.canonicalManifest;
        }
      } on Object catch (e) {
        errors.add('Sync failed for notebook $notebookId: $e');
      }
    }

    // 5. Persist updated base snapshot atomically.
    await _stateStore.save(nextBaseState);

    return SyncReport(
      uploadedNotebooks: uploadedNotebooks,
      downloadedNotebooks: downloadedNotebooks,
      deletedNotebooks: deletedNotebooks,
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
      conflictsCreated: conflictsCreated,
      errors: errors,
      completedAt: DateTime.now().toUtc(),
    );
  }

  static NotebookTombstone? _newerTombstone(
    NotebookTombstone? a,
    NotebookTombstone? b,
  ) {
    if (a == null) return b;
    if (b == null) return a;
    return a.deletedAtUtcMs >= b.deletedAtUtcMs ? a : b;
  }

  static int _latestManifestTimestampUtcMs(NotebookManifest manifest) {
    var latest = manifest.updatedAt.toUtc().millisecondsSinceEpoch;
    for (final page in manifest.pages) {
      final pageMs = page.updatedAt.toUtc().millisecondsSinceEpoch;
      if (pageMs > latest) {
        latest = pageMs;
      }
    }
    return latest;
  }

  // ---------------------------------------------------------------------------
  // Case A: Local-only notebook upload
  // ---------------------------------------------------------------------------

  Future<int> _uploadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest local,
  }) async {
    final notebookId = local.notebookId;

    if (local.sourcePdfSha256 != null) {
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
    }

    for (final rawAssetKey in local.assetHashes.keys) {
      final assetName = _extractSafeAssetFileName(notebookId, rawAssetKey);
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath:
            PageStorageService.relativeImageAssetPath(notebookId, assetName),
      );
    }

    var pagesUploaded = 0;
    for (final page in local.pages) {
      if (page.inkSha256 != null) {
        await _uploadLocalFileIfExists(
          provider: provider,
          relativePath: PageStorageService.relativeInkPath(notebookId, page.id),
        );
      }
      if (page.sidecarSha256 != null) {
        await _uploadLocalFileIfExists(
          provider: provider,
          relativePath:
              PageStorageService.relativeSidecarPath(notebookId, page.id),
        );
      }
      pagesUploaded++;
    }

    await provider.uploadFile(
      PageStorageService.relativeManifestPath(notebookId),
      Uint8List.fromList(utf8.encode(local.encodeJson())),
    );
    return pagesUploaded;
  }

  // ---------------------------------------------------------------------------
  // Case B: Remote-only notebook download (validate everything before writing)
  // ---------------------------------------------------------------------------

  Future<int> _downloadWholeNotebook({
    required SyncRemoteProvider provider,
    required NotebookManifest remote,
  }) async {
    final notebookId = remote.notebookId;
    _validateSingleId(notebookId, 'notebookId');

    // Stage and validate all remote binaries in memory first so a bad hash or
    // corrupt `.ink` never leaves partial local files or half-written SQLite rows.
    Uint8List? pdfBytes;
    if (remote.sourcePdfSha256 != null) {
      pdfBytes = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
        expectedSha256: remote.sourcePdfSha256!,
      );
    }

    final stagedAssets = <String, Uint8List>{};
    for (final entry in remote.assetHashes.entries) {
      final assetName = _extractSafeAssetFileName(notebookId, entry.key);
      final assetRelPath =
          PageStorageService.relativeImageAssetPath(notebookId, assetName);
      stagedAssets[assetName] = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: assetRelPath,
        expectedSha256: entry.value,
      );
    }

    final sortedPages = List<ManifestPageEntry>.from(remote.pages)
      ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));

    final stagedPages = <_StagedRemotePage>[];
    for (final page in sortedPages) {
      _validateSingleId(page.id, 'pageId');
      final payload = await _downloadAndValidatePagePayload(
        provider: provider,
        notebookId: notebookId,
        entry: page,
      );
      stagedPages.add(_StagedRemotePage(entry: page, payload: payload));
    }

    // All payloads verified -> commit atomically to filesystem & local SQLite.
    await _storage.directories.notebookDir(notebookId);
    if (pdfBytes != null) {
      final pdfFile = await _storage.resolveFile(
        PageStorageService.relativeSourcePdfPath(notebookId),
      );
      await _storage.writeBytesAtomically(pdfFile, pdfBytes);
    }

    if (stagedAssets.isNotEmpty) {
      await _storage.directories.notebookAssetsDir(notebookId);
      for (final asset in stagedAssets.entries) {
        final assetFile = await _storage.resolveFile(
          PageStorageService.relativeImageAssetPath(notebookId, asset.key),
        );
        await _storage.writeBytesAtomically(assetFile, asset.value);
      }
    }

    if (stagedPages.isNotEmpty) {
      await _storage.directories.notebookPagesDir(notebookId);
      for (final staged in stagedPages) {
        await _writePagePayloadAtomically(
          notebookId: notebookId,
          pageId: staged.entry.id,
          payload: staged.payload,
        );
      }
    }

    // Recreate folder hierarchy in local SQLite.
    String? folderId;
    for (final segment in remote.folderPath) {
      final trimmed = segment.trim();
      if (trimmed.isEmpty) continue;
      final folder = await _repository.ensureFolderByName(
        trimmed,
        parentId: folderId,
      );
      folderId = folder.id;
    }

    final notebook = Notebook(
      id: notebookId,
      title: remote.title.trim().isEmpty ? 'Untitled' : remote.title.trim(),
      folderId: folderId,
      notebookType: NotebookType.fromStorageName(remote.notebookType),
      coverColorArgb: remote.coverColorArgb,
      defaultTemplate: PaperTemplate.fromStorageName(remote.defaultTemplate),
      defaultBackground:
          PageBackground.fromStorageName(remote.defaultBackground),
      sourcePdfRelPath: pdfBytes != null
          ? PageStorageService.relativeSourcePdfPath(notebookId)
          : null,
      isFavorite: remote.isFavorite,
      isPinned: remote.isPinned,
      createdAt: remote.createdAt,
      updatedAt: remote.updatedAt,
    );
    await _repository.upsertNotebookRecord(notebook);

    final conflictIds = <String>{};
    for (var i = 0; i < stagedPages.length; i++) {
      final entry = stagedPages[i].entry;
      if (entry.isConflictCopy) conflictIds.add(entry.id);
      await _repository.upsertPageRecord(
        PageRecord(
          id: entry.id,
          notebookId: notebookId,
          pageIndex: i,
          widthPt: entry.widthPt,
          heightPt: entry.heightPt,
          style: PageStyle(
            template: PaperTemplate.fromStorageName(entry.templateType),
            background: PageBackground.fromStorageName(entry.backgroundType),
          ),
          pdfPageNumber: entry.pdfPageNumber,
          inkFileRelPath:
              PageStorageService.relativeInkPath(notebookId, entry.id),
          createdAt: remote.createdAt,
          updatedAt: entry.updatedAt,
        ),
      );
    }

    final builtLocal = await NotebookManifest.buildFromLocal(
      repository: _repository,
      storage: _storage,
      notebook: notebook,
    );
    final localToWrite = conflictIds.isEmpty
        ? builtLocal
        : builtLocal.copyWith(
            pages: <ManifestPageEntry>[
              for (final pEntry in builtLocal.pages)
                conflictIds.contains(pEntry.id)
                    ? pEntry.copyWith(isConflictCopy: true)
                    : pEntry,
            ],
          );
    await localToWrite.writeAtomicallyToLocal(_storage);

    return stagedPages.length;
  }

  // ---------------------------------------------------------------------------
  // Case C: 3-Way Merge when notebook exists on both local and remote
  // ---------------------------------------------------------------------------

  Future<_NotebookMergeResult> _mergeNotebook({
    required SyncRemoteProvider provider,
    required Notebook localNotebook,
    required NotebookManifest local,
    required NotebookManifest remote,
    required NotebookManifest? base,
  }) async {
    final notebookId = local.notebookId;
    var uploadedPages = 0;
    var downloadedPages = 0;
    final conflicts = <SyncConflictRecord>[];
    var notebookRecordChanged = false;
    var updatedNotebook = localNotebook;

    // 1. Reconcile source.pdf.
    if (local.sourcePdfSha256 == null && remote.sourcePdfSha256 != null) {
      final pdfBytes = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
        expectedSha256: remote.sourcePdfSha256!,
      );
      await _storage.directories.notebookDir(notebookId);
      final pdfFile = await _storage.resolveFile(
        PageStorageService.relativeSourcePdfPath(notebookId),
      );
      await _storage.writeBytesAtomically(pdfFile, pdfBytes);
      updatedNotebook = updatedNotebook.copyWith(
        sourcePdfRelPath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
      notebookRecordChanged = true;
    } else if (local.sourcePdfSha256 != null &&
        remote.sourcePdfSha256 == null) {
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: PageStorageService.relativeSourcePdfPath(notebookId),
      );
    }

    // 2. Reconcile notebook-level metadata when remote changed and local did not.
    if (base != null) {
      if (local.title == base.title && remote.title != base.title) {
        updatedNotebook = updatedNotebook.copyWith(title: remote.title);
        notebookRecordChanged = true;
      }
      if (local.isFavorite == base.isFavorite &&
          remote.isFavorite != base.isFavorite) {
        updatedNotebook =
            updatedNotebook.copyWith(isFavorite: remote.isFavorite);
        notebookRecordChanged = true;
      }
      if (local.isPinned == base.isPinned && remote.isPinned != base.isPinned) {
        updatedNotebook = updatedNotebook.copyWith(isPinned: remote.isPinned);
        notebookRecordChanged = true;
      }
      if (local.coverColorArgb == base.coverColorArgb &&
          remote.coverColorArgb != base.coverColorArgb) {
        updatedNotebook =
            updatedNotebook.copyWith(coverColorArgb: remote.coverColorArgb);
        notebookRecordChanged = true;
      }
      if (local.defaultTemplate == base.defaultTemplate &&
          remote.defaultTemplate != base.defaultTemplate) {
        updatedNotebook = updatedNotebook.copyWith(
          defaultTemplate: PaperTemplate.fromStorageName(remote.defaultTemplate),
        );
        notebookRecordChanged = true;
      }
      if (local.defaultBackground == base.defaultBackground &&
          remote.defaultBackground != base.defaultBackground) {
        updatedNotebook = updatedNotebook.copyWith(
          defaultBackground:
              PageBackground.fromStorageName(remote.defaultBackground),
        );
        notebookRecordChanged = true;
      }
    }

    if (notebookRecordChanged) {
      await _repository.upsertNotebookRecord(updatedNotebook);
    }

    // 3. Reconcile assets bidirectionally (verify SHA-256 on downloads).
    final localAssets = <String, String>{};
    for (final entry in local.assetHashes.entries) {
      localAssets[_extractSafeAssetFileName(notebookId, entry.key)] =
          entry.value;
    }
    final remoteAssets = <String, String>{};
    for (final entry in remote.assetHashes.entries) {
      remoteAssets[_extractSafeAssetFileName(notebookId, entry.key)] =
          entry.value;
    }

    for (final entry in remoteAssets.entries) {
      if (!localAssets.containsKey(entry.key)) {
        final assetRelPath =
            PageStorageService.relativeImageAssetPath(notebookId, entry.key);
        final bytes = await _downloadVerifiedBytes(
          provider: provider,
          relativePath: assetRelPath,
          expectedSha256: entry.value,
        );
        await _storage.directories.notebookAssetsDir(notebookId);
        final assetFile = await _storage.resolveFile(assetRelPath);
        await _storage.writeBytesAtomically(assetFile, bytes);
      }
    }
    for (final assetName in localAssets.keys) {
      if (!remoteAssets.containsKey(assetName)) {
        await _uploadLocalFileIfExists(
          provider: provider,
          relativePath:
              PageStorageService.relativeImageAssetPath(notebookId, assetName),
        );
      }
    }

    // 4. Deterministic 3-way merge per page.
    final basePages = <String, ManifestPageEntry>{
      if (base != null)
        for (final entry in base.pages) entry.id: entry,
    };
    final localPages = <String, ManifestPageEntry>{
      for (final entry in local.pages) entry.id: entry,
    };
    final remotePages = <String, ManifestPageEntry>{
      for (final entry in remote.pages) entry.id: entry,
    };
    final localPageRecords = <String, PageRecord>{
      for (final rec in await _repository.getActivePages(notebookId))
        rec.id: rec,
    };

    final orderedPageIds = <String>[
      for (final entry in local.pages) entry.id,
    ];
    final conflictPageIds = <String>{
      for (final entry in local.pages)
        if (entry.isConflictCopy) entry.id,
      for (final entry in remote.pages)
        if (entry.isConflictCopy) entry.id,
    };

    final unionPageIds = <String>[
      for (final entry in local.pages) entry.id,
      for (final entry in remote.pages)
        if (!localPages.containsKey(entry.id)) entry.id,
    ];

    for (final pageId in unionPageIds) {
      _validateSingleId(pageId, 'pageId');
      final b = basePages[pageId];
      final l = localPages[pageId];
      final r = remotePages[pageId];

      if (l != null && r == null) {
        // Only in local.
        if (b == null || l.combinedHash != b.combinedHash) {
          // Newly created locally or modified locally -> keep & upload.
          await _uploadLocalPageFiles(
            provider: provider,
            notebookId: notebookId,
            localEntry: l,
            remoteEntry: null,
          );
          uploadedPages++;
        } else {
          // Unchanged locally and deleted remotely -> soft-delete locally.
          await _repository.softDeletePage(pageId, notebookId);
          orderedPageIds.remove(pageId);
        }
      } else if (l == null && r != null) {
        // Only in remote.
        if (b == null || r.combinedHash != b.combinedHash) {
          // Newly created remotely or modified remotely -> download & upsert.
          final payload = await _downloadAndValidatePagePayload(
            provider: provider,
            notebookId: notebookId,
            entry: r,
          );
          await _storage.directories.notebookPagesDir(notebookId);
          await _writePagePayloadAtomically(
            notebookId: notebookId,
            pageId: pageId,
            payload: payload,
          );
          final insertIndex = r.pageIndex.clamp(0, orderedPageIds.length);
          orderedPageIds.insert(insertIndex, pageId);
          await _repository.upsertPageRecord(
            PageRecord(
              id: pageId,
              notebookId: notebookId,
              pageIndex: insertIndex,
              widthPt: r.widthPt,
              heightPt: r.heightPt,
              style: PageStyle(
                template: PaperTemplate.fromStorageName(r.templateType),
                background: PageBackground.fromStorageName(r.backgroundType),
              ),
              pdfPageNumber: r.pdfPageNumber,
              inkFileRelPath:
                  PageStorageService.relativeInkPath(notebookId, pageId),
              createdAt: remote.createdAt,
              updatedAt: r.updatedAt,
            ),
          );
          downloadedPages++;
        } else {
          // Deleted locally and unchanged remotely -> delete remote page files.
          await provider.deleteFile(
            PageStorageService.relativeInkPath(notebookId, pageId),
          );
          await provider.deleteFile(
            PageStorageService.relativeSidecarPath(notebookId, pageId),
          );
        }
      } else if (l != null && r != null) {
        // Present in both local and remote.
        if (l.combinedHash == r.combinedHash) {
          // Identical -> nothing to transfer.
          continue;
        } else if (b != null && r.combinedHash == b.combinedHash) {
          // Local-only modification -> upload local page to remote.
          await _uploadLocalPageFiles(
            provider: provider,
            notebookId: notebookId,
            localEntry: l,
            remoteEntry: r,
          );
          uploadedPages++;
        } else if (b != null && l.combinedHash == b.combinedHash) {
          // Remote-only modification -> download remote page & update SQLite.
          final payload = await _downloadAndValidatePagePayload(
            provider: provider,
            notebookId: notebookId,
            entry: r,
          );
          await _storage.directories.notebookPagesDir(notebookId);
          await _writePagePayloadAtomically(
            notebookId: notebookId,
            pageId: pageId,
            payload: payload,
          );
          final existingRecord = localPageRecords[pageId];
          await _repository.upsertPageRecord(
            PageRecord(
              id: pageId,
              notebookId: notebookId,
              pageIndex: existingRecord?.pageIndex ?? r.pageIndex,
              widthPt: r.widthPt,
              heightPt: r.heightPt,
              style: PageStyle(
                template: PaperTemplate.fromStorageName(r.templateType),
                background: PageBackground.fromStorageName(r.backgroundType),
              ),
              pdfPageNumber: r.pdfPageNumber,
              inkFileRelPath:
                  PageStorageService.relativeInkPath(notebookId, pageId),
              createdAt: existingRecord?.createdAt ?? updatedNotebook.createdAt,
              updatedAt: r.updatedAt,
            ),
          );
          downloadedPages++;
        } else {
          // CONFLICT: both modified or no common base with differing hashes.
          // Preserve local page untouched and create a non-destructive
          // `[Conflict]` page copy containing the remote version.
          final remotePayload = await _downloadAndValidatePagePayload(
            provider: provider,
            notebookId: notebookId,
            entry: r,
          );

          final conflictPageId = _uuid.v4();
          final remoteSidecar = remotePayload.sidecar ?? PageSidecarData.empty;
          final existingOutlineTitle = remoteSidecar.outlineTitle;
          final conflictTitle = (existingOutlineTitle != null &&
                  existingOutlineTitle.startsWith('[Conflict]'))
              ? existingOutlineTitle
              : '[Conflict] ${existingOutlineTitle ?? 'Page ${r.pageIndex + 1}'}';

          final conflictSidecar = PageSidecarData(
            objects: remoteSidecar.objects,
            rotationQuarterTurns: remoteSidecar.rotationQuarterTurns,
            isBookmarked: remoteSidecar.isBookmarked,
            outlineTitle: conflictTitle,
          );
          final conflictSidecarBytes =
              Uint8List.fromList(utf8.encode(conflictSidecar.encodeJson()));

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

          final localPos = orderedPageIds.indexOf(pageId);
          final insertPos =
              localPos >= 0 ? localPos + 1 : orderedPageIds.length;
          orderedPageIds.insert(insertPos, conflictPageId);
          conflictPageIds.add(conflictPageId);

          final now = DateTime.now().toUtc();
          await _repository.upsertPageRecord(
            PageRecord(
              id: conflictPageId,
              notebookId: notebookId,
              pageIndex: insertPos,
              widthPt: r.widthPt,
              heightPt: r.heightPt,
              style: PageStyle(
                template: PaperTemplate.fromStorageName(r.templateType),
                background: PageBackground.fromStorageName(r.backgroundType),
              ),
              pdfPageNumber: r.pdfPageNumber,
              inkFileRelPath: PageStorageService.relativeInkPath(
                notebookId,
                conflictPageId,
              ),
              createdAt: now,
              updatedAt: r.updatedAt,
            ),
          );

          // Upload local page (at original pageId) and the new conflict copy.
          await _uploadLocalPageFiles(
            provider: provider,
            notebookId: notebookId,
            localEntry: l,
            remoteEntry: r,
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

          conflicts.add(
            SyncConflictRecord(
              notebookId: notebookId,
              notebookTitle: updatedNotebook.title,
              originalPageId: pageId,
              conflictPageId: conflictPageId,
              conflictPageTitle: conflictTitle,
            ),
          );
        }
      }
    }

    // 5. Re-index active pages densely (0..N-1).
    final currentActive = await _repository.getActivePages(notebookId);
    final activeIds = <String>{for (final pg in currentActive) pg.id};
    final denseOrder = <String>[
      for (final id in orderedPageIds)
        if (activeIds.contains(id)) id,
      for (final pg in currentActive)
        if (!orderedPageIds.contains(pg.id)) pg.id,
    ];
    final needsReorder = denseOrder.length != currentActive.length ||
        [
          for (var i = 0; i < denseOrder.length; i++)
            currentActive[i].id != denseOrder[i] ||
                currentActive[i].pageIndex != i,
        ].any((changed) => changed);
    if (needsReorder && denseOrder.isNotEmpty) {
      await _repository.updatePageOrder(notebookId, denseOrder);
    }

    // 6. Rebuild canonical manifest, persist locally, and upload to remote.
    final refreshedNotebook =
        await _repository.getNotebook(notebookId) ?? updatedNotebook;
    final rebuilt = await NotebookManifest.buildFromLocal(
      repository: _repository,
      storage: _storage,
      notebook: refreshedNotebook,
    );
    final canonicalManifest = conflictPageIds.isEmpty
        ? rebuilt
        : rebuilt.copyWith(
            pages: <ManifestPageEntry>[
              for (final entry in rebuilt.pages)
                conflictPageIds.contains(entry.id)
                    ? entry.copyWith(isConflictCopy: true)
                    : entry,
            ],
          );

    await canonicalManifest.writeAtomicallyToLocal(_storage);
    await provider.uploadFile(
      PageStorageService.relativeManifestPath(notebookId),
      Uint8List.fromList(utf8.encode(canonicalManifest.encodeJson())),
    );

    return _NotebookMergeResult(
      canonicalManifest: canonicalManifest,
      uploadedPages: uploadedPages,
      downloadedPages: downloadedPages,
      conflicts: conflicts,
    );
  }

  // ---------------------------------------------------------------------------
  // Transfer, Validation & Sanitization Helpers
  // ---------------------------------------------------------------------------

  Future<void> _uploadLocalPageFiles({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry? remoteEntry,
  }) async {
    final inkRelPath =
        PageStorageService.relativeInkPath(notebookId, localEntry.id);
    if (localEntry.inkSha256 != null) {
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: inkRelPath,
      );
    } else if (remoteEntry?.inkSha256 != null) {
      await provider.deleteFile(inkRelPath);
    }

    final sidecarRelPath =
        PageStorageService.relativeSidecarPath(notebookId, localEntry.id);
    if (localEntry.sidecarSha256 != null) {
      await _uploadLocalFileIfExists(
        provider: provider,
        relativePath: sidecarRelPath,
      );
    } else if (remoteEntry?.sidecarSha256 != null) {
      await provider.deleteFile(sidecarRelPath);
    }
  }

  Future<void> _uploadLocalFileIfExists({
    required SyncRemoteProvider provider,
    required String relativePath,
  }) async {
    final file = await _storage.resolveFile(relativePath);
    await _storage.recoverOrphanTempFile(file);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    await provider.uploadFile(relativePath, bytes);
  }

  Future<Uint8List> _downloadVerifiedBytes({
    required SyncRemoteProvider provider,
    required String relativePath,
    required String expectedSha256,
  }) async {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException('Refusing to download prohibited path: "$relativePath"');
    }
    final bytes = await provider.downloadFile(normalized);
    if (bytes == null) {
      throw FormatException('Missing remote file "$normalized".');
    }
    final actualSha256 = computeSha256Hex(bytes);
    if (actualSha256 != expectedSha256.toLowerCase()) {
      throw FormatException(
        'SHA-256 mismatch for "$normalized" '
        '(expected $expectedSha256, got $actualSha256).',
      );
    }
    return bytes;
  }

  Future<_ValidatedPagePayload> _downloadAndValidatePagePayload({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry entry,
  }) async {
    Uint8List? inkBytes;
    if (entry.inkSha256 != null) {
      inkBytes = await _downloadVerifiedBytes(
        provider: provider,
        relativePath: PageStorageService.relativeInkPath(notebookId, entry.id),
        expectedSha256: entry.inkSha256!,
      );
      // Validate bounded ZLib + INK1 binary integrity before trusting payload.
      InkBinaryCodec.decodeZlib(inkBytes);
    }

    Uint8List? sidecarBytes;
    PageSidecarData? sidecarData;
    if (entry.sidecarSha256 != null) {
      final rawSidecarBytes = await _downloadVerifiedBytes(
        provider: provider,
        relativePath:
            PageStorageService.relativeSidecarPath(notebookId, entry.id),
        expectedSha256: entry.sidecarSha256!,
      );
      final parsed = PageSidecarData.decodeJson(utf8.decode(rawSidecarBytes));
      final sanitized = _sanitizeSidecar(notebookId, parsed);
      sidecarData = sanitized.data;
      sidecarBytes = sanitized.modified
          ? Uint8List.fromList(utf8.encode(sanitized.data.encodeJson()))
          : rawSidecarBytes;
    }

    return _ValidatedPagePayload(
      inkBytes: inkBytes,
      sidecarBytes: sidecarBytes,
      sidecar: sidecarData,
    );
  }

  Future<void> _writePagePayloadAtomically({
    required String notebookId,
    required String pageId,
    required _ValidatedPagePayload payload,
  }) async {
    final inkFile = await _storage.resolveFile(
      PageStorageService.relativeInkPath(notebookId, pageId),
    );
    if (payload.inkBytes != null) {
      await _storage.writeBytesAtomically(inkFile, payload.inkBytes!);
    } else if (await inkFile.exists()) {
      await _deleteFileWithCompanions(inkFile);
    }

    final sidecarFile = await _storage.resolveFile(
      PageStorageService.relativeSidecarPath(notebookId, pageId),
    );
    if (payload.sidecarBytes != null &&
        payload.sidecar != null &&
        !payload.sidecar!.isEmpty) {
      await _storage.writeBytesAtomically(sidecarFile, payload.sidecarBytes!);
    } else if (await sidecarFile.exists()) {
      await _deleteFileWithCompanions(sidecarFile);
    }
  }

  Future<void> _deleteFileWithCompanions(File target) async {
    for (final candidate in <File>[
      target,
      PageStorageService.backupFileFor(target),
      PageStorageService.tempFileFor(target),
    ]) {
      if (await candidate.exists()) {
        await candidate.delete();
      }
    }
  }

  /// Strips `fallbackAbsPath` on every [ImagePageObject] and confines
  /// `imageRelPath` strictly to `notebooks/<notebookId>/assets/<fileName>`.
  ({PageSidecarData data, bool modified}) _sanitizeSidecar(
    String notebookId,
    PageSidecarData sidecar,
  ) {
    var modified = false;
    final sanitizedObjects = <PageObject>[];
    for (final obj in sidecar.objects) {
      if (obj is ImagePageObject) {
        final confinedRelPath =
            _sanitizeImageRelPath(notebookId, obj.imageRelPath);
        if (obj.fallbackAbsPath != null ||
            confinedRelPath != obj.imageRelPath) {
          modified = true;
          sanitizedObjects.add(
            ImagePageObject(
              id: obj.id,
              x: obj.x,
              y: obj.y,
              width: obj.width,
              height: obj.height,
              zIndex: obj.zIndex,
              isLocked: obj.isLocked,
              rotationRadians: obj.rotationRadians,
              imageRelPath: confinedRelPath,
              fallbackAbsPath: null,
            ),
          );
        } else {
          sanitizedObjects.add(obj);
        }
      } else {
        sanitizedObjects.add(obj);
      }
    }
    if (!modified) {
      return (data: sidecar, modified: false);
    }
    return (
      data: PageSidecarData(
        objects: sanitizedObjects,
        rotationQuarterTurns: sidecar.rotationQuarterTurns,
        isBookmarked: sidecar.isBookmarked,
        outlineTitle: sidecar.outlineTitle,
      ),
      modified: true,
    );
  }

  String _sanitizeImageRelPath(String notebookId, String rawPath) {
    if (rawPath.trim().isEmpty || rawPath.contains('\u0000')) {
      return '';
    }
    final segments = rawPath
        .split(RegExp(r'[/\\]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return '';
    final fileName = segments.last.trim();
    if (!_isValidSingleId(fileName) || fileName.contains(':')) {
      return '';
    }
    return AppDirectories.normalizeRelativePath(
      PageStorageService.relativeImageAssetPath(notebookId, fileName),
    );
  }

  String _extractSafeAssetFileName(String notebookId, String rawAssetKey) {
    final normalized = AppDirectories.normalizeRelativePath(rawAssetKey);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException('Invalid asset key: "$rawAssetKey"');
    }
    final segments = p.posix.split(normalized);
    if (segments.length == 1 && _isValidSingleId(segments[0])) {
      return segments[0];
    }
    if (segments.length == 2 &&
        segments[0] == 'assets' &&
        _isValidSingleId(segments[1])) {
      return segments[1];
    }
    if (segments.length == 4 &&
        segments[0] == 'notebooks' &&
        segments[1] == notebookId &&
        segments[2] == 'assets' &&
        _isValidSingleId(segments[3])) {
      return segments[3];
    }
    throw FormatException(
      'Asset key escapes notebook assets directory: "$rawAssetKey"',
    );
  }

  static bool _isValidSingleId(String value) {
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('\u0000') ||
        value.toLowerCase().contains('.sqlite')) {
      return false;
    }
    try {
      final normalized = AppDirectories.normalizeRelativePath(value);
      return normalized.isNotEmpty && !normalized.contains('/');
    } on FormatException {
      return false;
    }
  }

  static void _validateSingleId(String value, String label) {
    if (!_isValidSingleId(value)) {
      throw FormatException('Invalid $label: "$value"');
    }
  }
}

final class _ValidatedPagePayload {
  const _ValidatedPagePayload({
    required this.inkBytes,
    required this.sidecarBytes,
    required this.sidecar,
  });

  final Uint8List? inkBytes;
  final Uint8List? sidecarBytes;
  final PageSidecarData? sidecar;
}

final class _StagedRemotePage {
  const _StagedRemotePage({
    required this.entry,
    required this.payload,
  });

  final ManifestPageEntry entry;
  final _ValidatedPagePayload payload;
}

final class _NotebookMergeResult {
  const _NotebookMergeResult({
    required this.canonicalManifest,
    required this.uploadedPages,
    required this.downloadedPages,
    required this.conflicts,
  });

  final NotebookManifest canonicalManifest;
  final int uploadedPages;
  final int downloadedPages;
  final List<SyncConflictRecord> conflicts;
}
