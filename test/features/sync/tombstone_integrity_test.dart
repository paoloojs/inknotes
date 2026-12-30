// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
import 'package:ink_notes/features/sync/domain/notebook_tombstone.dart';
import 'package:ink_notes/features/sync/domain/sync_blob_paths.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

Stroke _sampleStroke(String id, {double x0 = 18.0, double y0 = 24.0}) => Stroke(
  id: id,
  zIndex: 1,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.4,
    opacity: 0.95,
    smoothing: 0.50,
    streamline: 0.0,
    pressureSensitivity: 0.70,
    simulatePressure: true,
    colorFollowsTheme: false,
    lineType: StrokeLineType.solid,
    isUniformShape: false,
  ),
  points: <StrokePoint>[
    StrokePoint(x: x0, y: y0, pressure: 0.5),
    StrokePoint(x: x0 + 40.0, y: y0 + 20.0, pressure: 0.7),
    StrokePoint(x: x0 + 80.0, y: y0 + 12.0, pressure: 0.55),
  ],
);

final class _TestDevice {
  _TestDevice._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.repo,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;

  static Future<_TestDevice> create(String prefix) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final repo = LibraryRepository(database: db, storage: storage);
    return _TestDevice._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      repo: repo,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

/// Fault-injecting and operation-recording wrapper over [SyncRemoteProvider].
final class _FaultInjectingSyncProvider implements SyncRemoteProvider {
  _FaultInjectingSyncProvider({
    required this.delegate,
    this.onBeforeUpload,
    this.onBeforeDelete,
  });

  final SyncRemoteProvider delegate;
  final Future<void> Function(String relativePath, Uint8List bytes)?
  onBeforeUpload;
  final Future<void> Function(String relativePath)? onBeforeDelete;

  final List<({String op, String path})> ops = <({String op, String path})>[];

  @override
  String get providerId => delegate.providerId;

  @override
  Future<SyncConnectionResult> testConnection() => delegate.testConnection();

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) =>
      delegate.listFiles(prefix: prefix);

  @override
  Future<Uint8List?> downloadFile(String relativePath) =>
      delegate.downloadFile(relativePath);

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    if (onBeforeUpload != null) {
      await onBeforeUpload!(relativePath, bytes);
    }
    ops.add((op: 'upload', path: relativePath));
    await delegate.uploadFile(relativePath, bytes);
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    if (onBeforeDelete != null) {
      await onBeforeDelete!(relativePath);
    }
    ops.add((op: 'delete', path: relativePath));
    await delegate.deleteFile(relativePath);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Step 2 Adversarial TDD: Tombstone Ordering & Deterministic Pruning', () {
    test(
      '1. failed remote tombstone upload aborts deletion with ZERO remote '
      'notebook files deleted, and subsequent sync succeeds cleanly',
      () async {
        final deviceA = await _TestDevice.create('ink_tomb_fail_a_');
        final remoteDir = await Directory.systemTemp.createTemp(
          'ink_tomb_fail_remote_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await _deleteTempDirSafely(remoteDir);
        });

        final baseProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);
        final engine = ManifestSyncEngine(
          repository: deviceA.repo,
          storage: deviceA.storage,
          nodeId: 'dev-a',
        );

        // 1. Create notebook with asset + 2 pages and sync to remote.
        final nb = await deviceA.repo.createNotebook(title: 'Critical Draft');
        final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
        final p2 = await deviceA.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p1.id,
          strokes: <Stroke>[_sampleStroke('tf-1')],
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p2.id,
          strokes: <Stroke>[_sampleStroke('tf-2', x0: 45)],
        );
        await deviceA.storage.directories.notebookAssetsDir(nb.id);
        final assetRelPath = PageStorageService.relativeImageAssetPath(
          nb.id,
          'diagram.png',
        );
        final assetFile = await deviceA.storage.resolveFile(assetRelPath);
        await deviceA.storage.writeBytesAtomically(
          assetFile,
          Uint8List.fromList(<int>[137, 80, 78, 71, 13, 10, 26, 10]),
        );

        final up = await engine.syncWith(baseProvider);
        expect(up.hasErrors, isFalse);
        expect(up.uploadedNotebooks, 1);

        final manifestPath = PageStorageService.relativeManifestPath(nb.id);
        final uploadedManifest = NotebookManifest.decodeJson(
          utf8.decode((await baseProvider.downloadFile(manifestPath))!),
        );
        final p1Path = SyncBlobPaths.resolveRemoteInkPath(
          nb.id,
          uploadedManifest.pages.singleWhere((e) => e.id == p1.id),
        );
        final p2Path = SyncBlobPaths.resolveRemoteInkPath(
          nb.id,
          uploadedManifest.pages.singleWhere((e) => e.id == p2.id),
        );
        final tombstonePath = NotebookTombstone.remotePathFor(nb.id);

        // 2. Purge locally -> fail tombstone upload with HTTP 503.
        await deviceA.repo.purgeNotebook(
          nb.id,
          deletedAtUtc: DateTime.now().toUtc().add(const Duration(seconds: 2)),
        );

        final failingProvider = _FaultInjectingSyncProvider(
          delegate: baseProvider,
          onBeforeUpload: (path, _) async {
            if (path == tombstonePath) {
              throw const HttpException('Simulated 503 on tombstone upload');
            }
          },
        );

        final failedReport = await engine.syncWith(failingProvider);
        expect(failedReport.hasErrors, isTrue);
        expect(failedReport.deletedNotebooks, 0);

        // Zero remote notebook files may be deleted if tombstone upload failed.
        final notebookDeletes = failingProvider.ops
            .where(
              (e) =>
                  e.op == 'delete' && e.path.startsWith('notebooks/${nb.id}/'),
            )
            .toList();
        expect(notebookDeletes, isEmpty);
        expect(await baseProvider.downloadFile(tombstonePath), isNull);
        expect(await baseProvider.downloadFile(manifestPath), isNotNull);
        expect(await baseProvider.downloadFile(assetRelPath), isNotNull);
        expect(await baseProvider.downloadFile(p1Path), isNotNull);
        expect(await baseProvider.downloadFile(p2Path), isNotNull);

        // 3. Recovery sync completes cleanly once remote is reachable.
        final recovered = await engine.syncWith(baseProvider);
        expect(recovered.hasErrors, isFalse);
        expect(recovered.deletedNotebooks, 1);
        expect(await baseProvider.downloadFile(tombstonePath), isNotNull);
        expect(await baseProvider.downloadFile(manifestPath), isNull);
        expect(await baseProvider.downloadFile(assetRelPath), isNull);
        expect(await baseProvider.downloadFile(p1Path), isNull);
        expect(await baseProvider.downloadFile(p2Path), isNull);
      },
    );

    test('2. interrupted deletion mid-way after tombstone upload deletes '
        'manifest.json FIRST (before assets/*), prevents Device B resurrection, '
        'and completes cleanup on next sync', () async {
      final deviceA = await _TestDevice.create('ink_tomb_mid_a_');
      final deviceB = await _TestDevice.create('ink_tomb_mid_b_');
      final remoteDir = await Directory.systemTemp.createTemp(
        'ink_tomb_mid_remote_',
      );
      addTearDown(() async {
        await deviceA.dispose();
        await deviceB.dispose();
        await _deleteTempDirSafely(remoteDir);
      });

      final baseProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);
      final engineA = ManifestSyncEngine(
        repository: deviceA.repo,
        storage: deviceA.storage,
        nodeId: 'dev-mid-a',
      );
      final engineB = ManifestSyncEngine(
        repository: deviceB.repo,
        storage: deviceB.storage,
        nodeId: 'dev-mid-b',
      );

      // 1. Create notebook with an asset (`assets/a_diagram.png`, which sorts
      //    lexicographically BEFORE `manifest.json`) and 2 pages; sync A -> B.
      final nb = await deviceA.repo.createNotebook(title: 'Mid-Delete Lab');
      final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
      final p2 = await deviceA.repo.insertPage(notebookId: nb.id, pageIndex: 1);
      await deviceA.repo.savePageInk(
        notebookId: nb.id,
        pageId: p1.id,
        strokes: <Stroke>[_sampleStroke('mid-1')],
      );
      await deviceA.repo.savePageInk(
        notebookId: nb.id,
        pageId: p2.id,
        strokes: <Stroke>[_sampleStroke('mid-2', x0: 60)],
      );
      await deviceA.storage.directories.notebookAssetsDir(nb.id);
      final assetRelPath = PageStorageService.relativeImageAssetPath(
        nb.id,
        'a_diagram.png',
      );
      final assetFile = await deviceA.storage.resolveFile(assetRelPath);
      await deviceA.storage.writeBytesAtomically(
        assetFile,
        Uint8List.fromList(<int>[137, 80, 78, 71, 1, 2, 3, 4]),
      );

      expect((await engineA.syncWith(baseProvider)).hasErrors, isFalse);
      expect((await engineB.syncWith(baseProvider)).hasErrors, isFalse);

      final manifestPath = PageStorageService.relativeManifestPath(nb.id);
      final tombstonePath = NotebookTombstone.remotePathFor(nb.id);

      // 2. Purge on A and crash on the 2nd notebook deleteFile call.
      await deviceA.repo.purgeNotebook(
        nb.id,
        deletedAtUtc: DateTime.now().toUtc().add(const Duration(seconds: 3)),
      );

      var notebookDeleteAttempts = 0;
      final midFailProvider = _FaultInjectingSyncProvider(
        delegate: baseProvider,
        onBeforeDelete: (path) async {
          if (path.startsWith('notebooks/${nb.id}/')) {
            notebookDeleteAttempts++;
            if (notebookDeleteAttempts == 2) {
              throw const SocketException('Simulated crash mid-delete');
            }
          }
        },
      );

      final crashedReport = await engineA.syncWith(midFailProvider);
      expect(crashedReport.hasErrors, isTrue);

      // Tombstone MUST already exist remotely AND the VERY FIRST remote
      // notebook file deleted MUST have been `manifest.json` (not assets/*).
      expect(await baseProvider.downloadFile(tombstonePath), isNotNull);
      final deletedNotebookFiles = midFailProvider.ops
          .where(
            (e) => e.op == 'delete' && e.path.startsWith('notebooks/${nb.id}/'),
          )
          .map((e) => e.path)
          .toList();
      expect(deletedNotebookFiles, <String>[manifestPath]);
      expect(
        await baseProvider.downloadFile(manifestPath),
        isNull,
        reason:
            'manifest.json must be deleted first immediately after tombstone '
            'confirmation so a mid-delete crash never leaves an inconsistent '
            'manifest pointing to deleted assets.',
      );
      // Residual asset/page files are still on remote pending retry.
      expect(await baseProvider.downloadFile(assetRelPath), isNotNull);

      // 3. Device B syncs while residual files remain -> Device B MUST honor
      //    the remote tombstone (move local copy to Trash, NOT resurrect!)
      //    and finish removing all remaining remote files.
      final bReport = await engineB.syncWith(baseProvider);
      expect(bReport.hasErrors, isFalse);
      expect(bReport.uploadedNotebooks, 0);
      expect(bReport.deletedNotebooks, 1);
      expect(await deviceB.repo.getAllActiveNotebooks(), isEmpty);
      expect((await deviceB.repo.getNotebook(nb.id))?.isDeleted, isTrue);

      // All residual remote files under notebooks/<nbId>/ are now gone,
      // while the tombstone itself remains intact.
      final remainingRemote = await baseProvider.listFiles(
        prefix: 'notebooks/${nb.id}',
      );
      expect(remainingRemote, isEmpty);
      expect(await baseProvider.downloadFile(tombstonePath), isNotNull);
    });

    test('3. interrupted resurrection (newer local edit + re-upload error) does '
        'NOT delete remote tombstone prematurely; retry uploads notebook first '
        'and clears tombstone only after confirmation', () async {
      final deviceA = await _TestDevice.create('ink_tomb_res_a_');
      final deviceB = await _TestDevice.create('ink_tomb_res_b_');
      final remoteDir = await Directory.systemTemp.createTemp(
        'ink_tomb_res_remote_',
      );
      addTearDown(() async {
        await deviceA.dispose();
        await deviceB.dispose();
        await _deleteTempDirSafely(remoteDir);
      });

      final baseProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);
      final engineA = ManifestSyncEngine(
        repository: deviceA.repo,
        storage: deviceA.storage,
        nodeId: 'dev-res-a',
      );
      final engineB = ManifestSyncEngine(
        repository: deviceB.repo,
        storage: deviceB.storage,
        nodeId: 'dev-res-b',
      );

      // 1. A creates notebook -> syncs to B -> A purges & pushes tombstone.
      final nb = await deviceA.repo.createNotebook(title: 'Phoenix');
      final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
      await deviceA.repo.savePageInk(
        notebookId: nb.id,
        pageId: p1.id,
        strokes: <Stroke>[_sampleStroke('res-orig')],
      );
      expect((await engineA.syncWith(baseProvider)).hasErrors, isFalse);
      expect((await engineB.syncWith(baseProvider)).hasErrors, isFalse);

      final deleteTime = DateTime.now().toUtc().add(const Duration(seconds: 2));
      await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTime);
      expect((await engineA.syncWith(baseProvider)).hasErrors, isFalse);

      final tombstonePath = NotebookTombstone.remotePathFor(nb.id);
      final manifestPath = PageStorageService.relativeManifestPath(nb.id);
      expect(await baseProvider.downloadFile(tombstonePath), isNotNull);

      // 2. Device B edits strictly AFTER deleteTime (resurrection wins).
      final nbB = (await deviceB.repo.getAllActiveNotebooks()).single;
      await deviceB.repo.upsertNotebookRecord(
        nbB.copyWith(
          title: 'Phoenix Reborn',
          updatedAt: deleteTime.add(const Duration(seconds: 20)),
        ),
      );

      // Inject upload failure on manifest.json during Device B's resurrection.
      final failingResurrectProvider = _FaultInjectingSyncProvider(
        delegate: baseProvider,
        onBeforeUpload: (path, _) async {
          if (path == manifestPath) {
            throw const HttpException('Simulated 500 on manifest upload');
          }
        },
      );

      final failedResurrect = await engineB.syncWith(failingResurrectProvider);
      expect(failedResurrect.hasErrors, isTrue);

      // CRITICAL: Remote tombstone MUST still exist because re-upload failed!
      expect(
        await baseProvider.downloadFile(tombstonePath),
        isNotNull,
        reason:
            'Remote tombstone must NOT be deleted before notebook re-upload '
            'is durably confirmed.',
      );
      expect(await baseProvider.downloadFile(manifestPath), isNull);

      // 3. Retry resurrection without fault -> manifest upload MUST strictly
      //    precede remote tombstone deletion, and A converges to Phoenix Reborn.
      final recordingProvider = _FaultInjectingSyncProvider(
        delegate: baseProvider,
      );
      final okResurrect = await engineB.syncWith(recordingProvider);
      expect(okResurrect.hasErrors, isFalse);
      expect(okResurrect.uploadedNotebooks, 1);

      final manifestUploadIdx = recordingProvider.ops.indexWhere(
        (e) => e.op == 'upload' && e.path == manifestPath,
      );
      final tombstoneDeleteIdx = recordingProvider.ops.indexWhere(
        (e) => e.op == 'delete' && e.path == tombstonePath,
      );
      expect(manifestUploadIdx, greaterThanOrEqualTo(0));
      expect(tombstoneDeleteIdx, greaterThan(manifestUploadIdx));
      expect(await baseProvider.downloadFile(manifestPath), isNotNull);
      expect(await baseProvider.downloadFile(tombstonePath), isNull);

      // Bilateral convergence: Device A pulls the resurrected notebook.
      final aPull = await engineA.syncWith(baseProvider);
      expect(aPull.hasErrors, isFalse);
      expect(aPull.downloadedNotebooks, 1);
      final aNotebooks = await deviceA.repo.getAllActiveNotebooks();
      expect(aNotebooks, hasLength(1));
      expect(aNotebooks.single.title, 'Phoenix Reborn');
    });

    test(
      '4. exact retention boundary (retention vs retention + 1ms) and batch '
      'pruning of orphan expired local tombstones via pruneExpired',
      () async {
        final deviceA = await _TestDevice.create('ink_tomb_bound_a_');
        final remoteDir = await Directory.systemTemp.createTemp(
          'ink_tomb_bound_remote_',
        );
        final logDir = await Directory.systemTemp.createTemp(
          'ink_tomb_bound_logs_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await _deleteTempDirSafely(remoteDir);
          await _deleteTempDirSafely(logDir);
        });

        var now = DateTime.utc(2026, 3, 1, 12, 0, 0);
        const retention = Duration(days: 90);
        final logger = LocalLogService(rootDirectory: logDir, clock: () => now);
        final engine = ManifestSyncEngine(
          repository: deviceA.repo,
          storage: deviceA.storage,
          clock: () => now,
          tombstoneRetention: retention,
          logger: logger,
          nodeId: 'dev-bound-a',
        );
        final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);

        // 1. Create & sync notebook, purge at T0, sync deletion to remote.
        final nb = await deviceA.repo.createNotebook(title: 'Boundary Note');
        expect((await engine.syncWith(provider)).hasErrors, isFalse);
        final t0 = now.add(const Duration(seconds: 5));
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: t0);
        now = t0.add(const Duration(seconds: 1));
        expect((await engine.syncWith(provider)).hasErrors, isFalse);

        final tombstonePath = NotebookTombstone.remotePathFor(nb.id);
        expect(await provider.downloadFile(tombstonePath), isNotNull);

        // 2. Also create an orphan expired local-only tombstone (never existed
        //    on remote) AND a fresh non-expired local-only tombstone.
        final orphanExpiredId = 'nb-orphan-expired';
        final orphanFreshId = 'nb-orphan-fresh';
        await deviceA.repo.tombstoneStore.recordDeletion(
          orphanExpiredId,
          deletedAtUtc: t0.subtract(const Duration(days: 5)),
        );
        await deviceA.repo.tombstoneStore.recordDeletion(
          orphanFreshId,
          deletedAtUtc: t0.add(const Duration(days: 30)),
        );

        // 3. Exact boundary `t0 + retention` (NOT strictly older than 90d):
        //    - `nb.id` MUST NOT be pruned (delta == retention).
        //    - `orphanExpiredId` IS strictly older (95 days) -> pruned cleanly!
        //    - `orphanFreshId` (60 days old) -> MUST NOT be pruned!
        now = t0.add(retention);
        final boundarySync = await engine.syncWith(provider);
        expect(boundarySync.hasErrors, isFalse);
        expect(
          await provider.downloadFile(tombstonePath),
          isNotNull,
          reason: 'Tombstone at exact retention boundary must not be pruned.',
        );
        final afterBoundary = await deviceA.repo.tombstoneStore.loadAll();
        expect(afterBoundary.containsKey(nb.id), isTrue);
        expect(afterBoundary.containsKey(orphanFreshId), isTrue);
        expect(
          afterBoundary.containsKey(orphanExpiredId),
          isFalse,
          reason: 'Orphan local tombstone >90d must be pruned.',
        );

        // 4. Advance by +1 ms (`t0 + retention + 1ms`) -> `nb.id` IS now pruned
        //    from both remote and local, while `orphanFreshId` remains intact.
        now = t0.add(retention).add(const Duration(milliseconds: 1));
        final pastBoundarySync = await engine.syncWith(provider);
        expect(pastBoundarySync.hasErrors, isFalse);
        expect(await provider.downloadFile(tombstonePath), isNull);
        final afterPastBoundary = await deviceA.repo.tombstoneStore.loadAll();
        expect(afterPastBoundary.containsKey(nb.id), isFalse);
        expect(afterPastBoundary.containsKey(orphanFreshId), isTrue);

        // 5. Direct verification of NotebookTombstoneStore.pruneExpired with
        //    protectedNotebookIds: protected expired entries are never pruned.
        final protectedId = 'nb-protected-expired';
        await deviceA.repo.tombstoneStore.recordDeletion(
          protectedId,
          deletedAtUtc: t0.subtract(const Duration(days: 10)),
        );
        final prunedDirect = await deviceA.repo.tombstoneStore.pruneExpired(
          nowUtc: now,
          retention: retention,
          protectedNotebookIds: <String>{protectedId},
        );
        expect(prunedDirect, isEmpty);
        expect(
          (await deviceA.repo.tombstoneStore.loadAll()).containsKey(
            protectedId,
          ),
          isTrue,
        );
      },
    );
  });
}
