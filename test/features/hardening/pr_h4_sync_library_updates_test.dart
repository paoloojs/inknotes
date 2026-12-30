// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/elements/data/elements_repository.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/library/data/database_backup_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/sync/data/elements_sync_manifest.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_folder_index.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_http_client.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_models.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_retry_policy.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/google_drive_session_cache.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/manifest_sync/local_manifest_builder.dart';
import 'package:ink_notes/features/sync/data/manifest_sync/notebook_transfer_executor.dart';
import 'package:ink_notes/features/sync/data/manifest_sync/sync_payload_transfer.dart';
import 'package:ink_notes/features/sync/data/webdav_streaming_helper.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
import 'package:ink_notes/features/updates/data/update_checker_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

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

Stroke _sampleStroke(String id, {double x0 = 20.0, double y0 = 24.0}) => Stroke(
  id: id,
  zIndex: 1,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.2,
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
    StrokePoint(x: x0 + 36.0, y: y0 + 18.0, pressure: 0.7),
    StrokePoint(x: x0 + 72.0, y: y0 + 10.0, pressure: 0.55),
  ],
);

ReusableElement _sampleElement({
  required String id,
  required String title,
  required String strokeId,
  required DateTime updatedAt,
}) => ReusableElement(
  id: id,
  title: title,
  category: 'Circuits',
  tags: const <String>['analog'],
  createdAt: DateTime.utc(2026, 12, 1, 10, 0),
  updatedAt: updatedAt,
  width: 120,
  height: 80,
  strokes: <Stroke>[_sampleStroke(strokeId, x0: 10)],
  objects: <PageObject>[
    TextPageObject(
      id: 'txt-$strokeId',
      x: 5,
      y: 5,
      width: 60,
      height: 24,
      zIndex: 2,
      text: title,
    ),
  ],
);

final class _TestDevice {
  _TestDevice._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.repo,
    required this.elementsRepo,
    required this.logger,
    required this.syncEngine,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;
  final ElementsRepository elementsRepo;
  final LocalLogService logger;
  final ManifestSyncEngine syncEngine;

  static Future<_TestDevice> create(
    String prefix, {
    required String nodeId,
    DateTime Function()? clock,
    bool diskBackedDb = false,
  }) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final dbFile = await dirs.databaseFile();
    final db = diskBackedDb
        ? LocalDatabase.forTesting(NativeDatabase(dbFile))
        : LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final repo = LibraryRepository(database: db, storage: storage);
    final elementsRepo = ElementsRepository(directories: dirs);
    final logDir = Directory(p.join(rootDir.path, 'logs'));
    final logger = LocalLogService(rootDirectory: logDir);
    final syncEngine = ManifestSyncEngine(
      repository: repo,
      storage: storage,
      elementsRepository: elementsRepo,
      nodeId: nodeId,
      clock: clock,
      logger: logger,
    );
    return _TestDevice._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      repo: repo,
      elementsRepo: elementsRepo,
      logger: logger,
      syncEngine: syncEngine,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

/// Conditional remote wrapper that runs [onBeforeConditionalUpload] right
/// before a matching `uploadFileIfMatch` call to deterministically simulate a
/// concurrent device committing first and causing HTTP 412.
final class _MidSyncRacingProvider implements ConditionalSyncRemoteProvider {
  _MidSyncRacingProvider({
    required this.delegate,
    required this.targetPath,
    required this.onBeforeConditionalUpload,
  });

  final ConditionalSyncRemoteProvider delegate;
  final String targetPath;
  final Future<void> Function() onBeforeConditionalUpload;
  bool _triggered = false;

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
  Future<SyncRemoteObject?> downloadFileWithEtag(String relativePath) =>
      delegate.downloadFileWithEtag(relativePath);

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) =>
      delegate.uploadFile(relativePath, bytes);

  @override
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  }) async {
    if (!_triggered && relativePath == targetPath) {
      _triggered = true;
      await onBeforeConditionalUpload();
    }
    return delegate.uploadFileIfMatch(
      relativePath,
      bytes,
      ifMatchEtag: ifMatchEtag,
      ifNoneMatch: ifNoneMatch,
    );
  }

  @override
  Future<void> deleteFile(String relativePath) =>
      delegate.deleteFile(relativePath);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  // ===========================================================================
  // Block 1 — Concurrent Sync P0 (Notebooks & Elements) + Legacy v1 Parity
  // ===========================================================================
  group('Block 1: Concurrent Sync P0 (Notebooks & Elements)', () {
    test('concurrent page edits on A & B with HTTP 412 keep B remote blob intact (zero SHA-256 mismatch on A, B, C) and retry creates no duplicate conflict copies', () async {
      final devA = await _TestDevice.create('prh4_nb_a_', nodeId: 'dev-a');
      final devB = await _TestDevice.create('prh4_nb_b_', nodeId: 'dev-b');
      final devC = await _TestDevice.create('prh4_nb_c_', nodeId: 'dev-c');
      final remoteDir = await Directory.systemTemp.createTemp(
        'prh4_nb_remote_',
      );
      addTearDown(() async {
        await devA.dispose();
        await devB.dispose();
        await devC.dispose();
        await _deleteTempDirSafely(remoteDir);
      });
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);

      // 1. Seed shared notebook on A and sync to B & C.
      final nb = await devA.repo.createNotebook(title: 'Concurrent Lab');
      final p1 = (await devA.repo.getActivePages(nb.id)).single;
      await devA.repo.savePageInk(
        notebookId: nb.id,
        pageId: p1.id,
        strokes: <Stroke>[_sampleStroke('base-s0')],
      );
      expect((await devA.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devC.syncEngine.syncWith(remote)).hasErrors, isFalse);

      // 2. Both A and B edit p1 offline.
      await devA.repo.savePageInk(
        notebookId: nb.id,
        pageId: p1.id,
        strokes: <Stroke>[_sampleStroke('edit-by-a', x0: 40)],
      );
      await devB.repo.savePageInk(
        notebookId: nb.id,
        pageId: p1.id,
        strokes: <Stroke>[_sampleStroke('edit-by-b', x0: 80)],
      );

      // 3. A starts syncing with stale ETag while B commits first (after
      //    lease expiry / lock takeover) right before A attempts conditional
      //    manifest upload -> A hits HTTP 412!
      final manifestPath = PageStorageService.relativeManifestPath(nb.id);
      final racingRemote = _MidSyncRacingProvider(
        delegate: remote,
        targetPath: manifestPath,
        onBeforeConditionalUpload: () async {
          await remote.deleteFile(SyncRemoteLock.remotePath);
          final bReport = await devB.syncEngine.syncWith(remote);
          expect(bReport.hasErrors, isFalse);
          expect(bReport.hasRemoteLockWarning, isFalse);
        },
      );
      final aFirst = await devA.syncEngine.syncWith(racingRemote);
      expect(aFirst.hasErrors, isFalse);
      expect(aFirst.hasManifestPreconditionWarning, isTrue);

      // 4. B's committed remote blob MUST remain intact: C downloads cleanly
      //    with ZERO SHA-256 mismatch and sees B's strokes!
      final cAfterRace = await devC.syncEngine.syncWith(remote);
      expect(cAfterRace.hasErrors, isFalse);
      final cPages = await devC.repo.getActivePages(nb.id);
      final cStrokes = await devC.repo.loadPageInk(cPages.single);
      expect(cStrokes.map((s) => s.id), <String>['edit-by-b']);

      // 5. Simulate a second HTTP 412 right during A's conflict merge to prove
      //    that conflict copies are NOT duplicated on retry!
      final conflictRacingRemote = _MidSyncRacingProvider(
        delegate: remote,
        targetPath: manifestPath,
        onBeforeConditionalUpload: () async {
          await remote.deleteFile(SyncRemoteLock.remotePath);
          // Bump remote manifest ETag slightly (e.g. B toggles favorite).
          await devB.repo.toggleFavorite(nb.id, true);
          final bFav = await devB.syncEngine.syncWith(remote);
          expect(bFav.hasErrors, isFalse);
          expect(bFav.hasRemoteLockWarning, isFalse);
        },
      );
      final aConflict412 = await devA.syncEngine.syncWith(conflictRacingRemote);
      expect(aConflict412.hasErrors, isFalse);
      expect(aConflict412.hasManifestPreconditionWarning, isTrue);
      // No local conflict copy committed prematurely before manifest commit.
      expect((await devA.repo.getActivePages(nb.id)).length, 1);

      // 6. A retries cleanly -> converges with EXACTLY 1 conflict copy, zero
      //    SHA-256 mismatches across A, B, and C!
      final aConverged = await devA.syncEngine.syncWith(remote);
      expect(aConverged.hasErrors, isFalse);
      expect(aConverged.conflictsCreated.length, 1);
      final aPagesFinal = await devA.repo.getActivePages(nb.id);
      expect(aPagesFinal.length, 2);

      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devC.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devB.repo.getActivePages(nb.id)).length, 2);
      expect((await devC.repo.getActivePages(nb.id)).length, 2);

      // Verify both A's and B's strokes survived intact on C!
      final cAllStrokeIds = <String>{};
      for (final pg in await devC.repo.getActivePages(nb.id)) {
        for (final st in await devC.repo.loadPageInk(pg)) {
          cAllStrokeIds.add(st.id);
        }
      }
      expect(cAllStrokeIds, containsAll(<String>['edit-by-a', 'edit-by-b']));
    });

    test('ElementsSyncEngine concurrent HTTP 412 keeps winning remote element payload intact with zero SHA-256 mismatch', () async {
      final devA = await _TestDevice.create('prh4_el_a_', nodeId: 'dev-a');
      final devB = await _TestDevice.create('prh4_el_b_', nodeId: 'dev-b');
      final devC = await _TestDevice.create('prh4_el_c_', nodeId: 'dev-c');
      final remoteDir = await Directory.systemTemp.createTemp(
        'prh4_el_remote_',
      );
      addTearDown(() async {
        await devA.dispose();
        await devB.dispose();
        await devC.dispose();
        await _deleteTempDirSafely(remoteDir);
      });
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);

      // 1. Seed shared element on A and sync to B & C.
      await devA.elementsRepo.saveElement(
        _sampleElement(
          id: 'elem-opamp',
          title: 'Op-Amp Base',
          strokeId: 'el-base',
          updatedAt: DateTime.utc(2026, 12, 10, 10, 0),
        ),
      );
      expect((await devA.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devC.syncEngine.syncWith(remote)).hasErrors, isFalse);

      // 2. Both A and B modify the same element offline.
      await devA.elementsRepo.saveElement(
        _sampleElement(
          id: 'elem-opamp',
          title: 'Op-Amp Edit A',
          strokeId: 'el-a',
          updatedAt: DateTime.utc(2026, 12, 10, 11, 0),
        ),
      );
      await devB.elementsRepo.saveElement(
        _sampleElement(
          id: 'elem-opamp',
          title: 'Op-Amp Edit B',
          strokeId: 'el-b',
          updatedAt: DateTime.utc(2026, 12, 10, 12, 0),
        ),
      );

      // 3. A starts syncing with stale ETag while B commits first -> A hits 412.
      final racingRemote = _MidSyncRacingProvider(
        delegate: remote,
        targetPath: ElementsManifestSecurity.manifestRelPath,
        onBeforeConditionalUpload: () async {
          await remote.deleteFile(SyncRemoteLock.remotePath);
          final bRes = await devB.syncEngine.syncWith(remote);
          expect(bRes.hasErrors, isFalse);
          expect(bRes.hasRemoteLockWarning, isFalse);
        },
      );
      final aFirst = await devA.syncEngine.syncWith(racingRemote);
      expect(aFirst.hasErrors, isFalse);
      expect(aFirst.hasManifestPreconditionWarning, isTrue);

      // 4. Device C syncs -> B's remote payload is 100% intact (no SHA mismatch).
      final cAfterRace = await devC.syncEngine.syncWith(remote);
      expect(cAfterRace.hasErrors, isFalse);
      final onC = await devC.elementsRepo.getElement('elem-opamp');
      expect(onC, isNotNull);
      expect(onC!.title, 'Op-Amp Edit B');
      expect(onC.strokes.single.id, 'el-b');

      // 5. A retries -> converges cleanly creating deterministic conflict copy.
      final aRetry = await devA.syncEngine.syncWith(remote);
      expect(aRetry.hasErrors, isFalse);
      expect(aRetry.elementConflictsCreated, 1);
      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devC.syncEngine.syncWith(remote)).hasErrors, isFalse);

      final allOnC = await devC.elementsRepo.listElements();
      expect(allOnC.length, 2);
      expect(
        allOnC.map((e) => e.title).toSet(),
        containsAll(<String>['Op-Amp Edit A', 'Op-Amp Edit B']),
      );
    });

    test('backwards compatibility: downloads legacy v1 notebook & elements manifests without additive blob path fields', () async {
      final dev = await _TestDevice.create('prh4_legacy_', nodeId: 'dev-leg');
      final remoteDir = await Directory.systemTemp.createTemp(
        'prh4_legacy_rem_',
      );
      addTearDown(() async {
        await dev.dispose();
        await _deleteTempDirSafely(remoteDir);
      });
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);

      // Hand-craft a legacy v1 notebook manifest (no inkBlobPath/sidecarBlobPath).
      const nbId = 'nb-legacy-v1';
      const pgId = 'pg-legacy-v1';
      final inkBytes = Uint8List.fromList(
        zlib.encode(
          InkBinaryCodec.encode(<Stroke>[_sampleStroke('legacy-s1')]),
        ),
      );
      final inkSha = computeSha256Hex(inkBytes);
      final sidecarBytes = Uint8List.fromList(
        utf8.encode(
          const PageSidecarData(
            objects: <PageObject>[],
            outlineTitle: 'Legacy Chapter',
          ).encodeJson(),
        ),
      );
      final sidecarSha = computeSha256Hex(sidecarBytes);
      await remote.uploadFile('notebooks/$nbId/pages/$pgId.ink', inkBytes);
      await remote.uploadFile('notebooks/$nbId/pages/$pgId.json', sidecarBytes);
      final legacyManifestJson = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'notebookId': nbId,
        'title': 'Legacy v1 Notebook',
        'folderPath': const <String>['Archive'],
        'notebookType': 'notebook',
        'coverColorArgb': 0xFF1E293B,
        'defaultTemplate': 'dotted',
        'defaultBackground': 'white',
        'isFavorite': false,
        'isPinned': false,
        'createdAt': '2026-01-01T00:00:00.000Z',
        'updatedAt': '2026-01-02T00:00:00.000Z',
        'pages': <Map<String, Object?>>[
          <String, Object?>{
            'id': pgId,
            'pageIndex': 0,
            'widthPt': 595.0,
            'heightPt': 842.0,
            'templateType': 'dotted',
            'backgroundType': 'white',
            'inkSha256': inkSha,
            'sidecarSha256': sidecarSha,
            'updatedAt': '2026-01-02T00:00:00.000Z',
          },
        ],
        'assetHashes': const <String, Object?>{},
      });
      await remote.uploadFile(
        'notebooks/$nbId/manifest.json',
        Uint8List.fromList(utf8.encode(legacyManifestJson)),
      );

      // Hand-craft a legacy v1 elements manifest (`elements/elem-leg.ink`).
      final elemInkBytes = InkBinaryCodec.encode(<Stroke>[
        _sampleStroke('legacy-el-s1'),
      ]);
      final elemInkSha = ElementsManifestSecurity.sha256Hex(elemInkBytes);
      await remote.uploadFile('elements/elem-leg.ink', elemInkBytes);
      final legacyElemManifest = ElementsManifest(
        updatedAt: DateTime.utc(2026, 1, 2),
        elements: <ElementsManifestEntry>[
          ElementsManifestEntry(
            id: 'elem-leg',
            title: 'Legacy Element',
            category: 'General',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 2),
            width: 100,
            height: 80,
            strokeCount: 1,
            objectCount: 0,
            inkPath: 'elements/elem-leg.ink',
            inkSha256: elemInkSha,
          ),
        ],
      );
      await remote.uploadFile(
        ElementsManifestSecurity.manifestRelPath,
        Uint8List.fromList(utf8.encode(legacyElemManifest.encodeJson())),
      );

      final report = await dev.syncEngine.syncWith(remote);
      expect(report.hasErrors, isFalse);
      expect(report.downloadedNotebooks, 1);
      expect(report.downloadedElements, 1);

      final localNb = await dev.repo.getNotebook(nbId);
      expect(localNb?.title, 'Legacy v1 Notebook');
      final localPage = (await dev.repo.getActivePages(nbId)).single;
      expect((await dev.repo.loadPageInk(localPage)).single.id, 'legacy-s1');
      expect(
        (await dev.repo.loadPageSidecar(
          notebookId: nbId,
          pageId: pgId,
        )).outlineTitle,
        'Legacy Chapter',
      );
      final localEl = await dev.elementsRepo.getElement('elem-leg');
      expect(localEl?.strokes.single.id, 'legacy-el-s1');
    });
  });

  // ===========================================================================
  // Block 2 — Sync Hardening P1
  // ===========================================================================
  group('Block 2: Sync Hardening P1', () {
    test('Case C merge propagates remote folderPath move into nested folders and back to root', () async {
      final devA = await _TestDevice.create('prh4_fp_a_', nodeId: 'dev-a');
      final devB = await _TestDevice.create('prh4_fp_b_', nodeId: 'dev-b');
      final remoteDir = await Directory.systemTemp.createTemp(
        'prh4_fp_remote_',
      );
      addTearDown(() async {
        await devA.dispose();
        await devB.dispose();
        await _deleteTempDirSafely(remoteDir);
      });
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);

      final nb = await devA.repo.createNotebook(title: 'Moved Notebook');
      expect((await devA.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);

      // Device B moves notebook into nested folder Uni -> Physics and syncs.
      final uni = await devB.repo.createFolder(name: 'Uni');
      final physics = await devB.repo.createFolder(
        name: 'Physics',
        parentId: uni.id,
      );
      await devB.repo.moveNotebookToFolder(nb.id, physics.id);
      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);

      // Device A syncs (Case C) -> must adopt ['Uni', 'Physics'] locally & in manifest.
      expect((await devA.syncEngine.syncWith(remote)).hasErrors, isFalse);
      final movedOnA = await devA.repo.getNotebook(nb.id);
      expect(movedOnA?.folderId, isNotNull);
      final crumbA = await devA.repo.getFolderBreadcrumb(movedOnA!.folderId);
      expect(crumbA.map((f) => f.name).toList(), <String>['Uni', 'Physics']);

      // Verify remote manifest kept folderPath (was not reverted to root).
      final manifestBytes = await remote.downloadFile(
        PageStorageService.relativeManifestPath(nb.id),
      );
      final manifest1 = NotebookManifest.decodeJson(
        utf8.decode(manifestBytes!),
      );
      expect(manifest1.folderPath, <String>['Uni', 'Physics']);

      // Now Device B moves notebook back to root and syncs -> A moves to root!
      await devB.repo.moveNotebookToFolder(nb.id, null);
      expect((await devB.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devA.syncEngine.syncWith(remote)).hasErrors, isFalse);
      expect((await devA.repo.getNotebook(nb.id))?.folderId, isNull);
    });

    test('timeouts fire cleanly on hanging streams for GoogleDriveHttpClient, WebDavStreamingHelper, and GoogleDriveOAuthClient', () async {
      final hangingServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final openRequests = <HttpRequest>[];
      hangingServer.listen((request) {
        openRequests.add(request);
        if (request.uri.path == '/hang-body') {
          request.response.statusCode = HttpStatus.ok;
          request.response.write('partial');
          unawaited(request.response.flush());
          // Intentionally never close response stream.
        } else if (request.uri.path == '/hang-put') {
          // Accept PUT request and never respond or finish draining.
        }
      });
      addTearDown(() async {
        for (final req in openRequests) {
          try {
            await req.response.close();
          } on Object {
            // Best-effort close on teardown.
          }
        }
        await hangingServer.close(force: true);
      });

      final baseUri = Uri.parse('http://127.0.0.1:${hangingServer.port}');
      const shortTimeout = Duration(milliseconds: 150);

      // 1. GoogleDriveHttpClient hanging response body -> TimeoutException.
      final driveHttp = GoogleDriveHttpClient(
        tokens: GoogleDriveTokens(
          accessToken: 'tok',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        retryPolicy: GoogleDriveRetryPolicy(maxRetries: 0),
        receiveTimeout: shortTimeout,
      );
      await expectLater(
        () => driveHttp.withClient(
          (client) => driveHttp.sendAuthedRequest(
            client,
            'GET',
            baseUri.resolve('/hang-body'),
          ),
        ),
        throwsA(isA<TimeoutException>()),
      );

      // 2. WebDavStreamingHelper.uploadFromFile hanging server -> TimeoutException.
      final tempDir = await Directory.systemTemp.createTemp('prh4_wd_to_');
      addTearDown(() => _deleteTempDirSafely(tempDir));
      final payloadFile = File(p.join(tempDir.path, 'upload.bin'));
      await payloadFile.writeAsBytes(Uint8List(1024), flush: true);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await expectLater(
        () => WebDavStreamingHelper.uploadFromFile(
          client: client,
          fileUri: baseUri.resolve('/hang-put'),
          sourceFile: payloadFile,
          connectionTimeout: shortTimeout,
          receiveTimeout: shortTimeout,
          applyAuthHeaders: (_) {},
        ),
        throwsA(isA<TimeoutException>()),
      );

      // 3. GoogleDriveOAuthClient _postFormForJson -> TimeoutException, and
      //    revokeToken completes cleanly within timeout without hanging.
      final oauth = GoogleDriveOAuthClient(
        clientId: 'cid',
        tokenEndpoint: baseUri.resolve('/hang-body'),
        revokeEndpoint: baseUri.resolve('/hang-body'),
        receiveTimeout: shortTimeout,
        maxTokenExchangeAttempts: 1,
      );
      await expectLater(
        () => oauth.exchangeAuthorizationCode(
          code: 'abc',
          redirectUri: Uri.parse('http://127.0.0.1:9999/oauth2redirect'),
          codeVerifier: GoogleDriveOAuthClient.generateCodeVerifier(),
          scope: GoogleDriveScope.appDataFolder,
        ),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        oauth.revokeToken('tok-to-revoke').timeout(const Duration(seconds: 2)),
        completes,
      );
    });

    test('SyncRemoteLockManager unlocks future-skewed and inverted locks and logs warning; ManifestSyncEngine warns on corrupt sync_tombstones.json', () async {
      final dev = await _TestDevice.create('prh4_lock_', nodeId: 'dev-a');
      final remoteDir = await Directory.systemTemp.createTemp('prh4_lock_rem_');
      addTearDown(() async {
        await dev.dispose();
        await _deleteTempDirSafely(remoteDir);
      });
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);
      final nowUtc = DateTime.utc(2026, 12, 20, 12, 0);

      final lockManager = SyncRemoteLockManager(
        uuid: const Uuid(),
        logger: dev.logger,
        lockTtl: const Duration(minutes: 5),
      );

      // 1. Future clock skew (+24h) -> treated as corrupt/skewed & acquired.
      final skewedLock = SyncRemoteLock(
        lockId: 'skewed-1',
        ownerDeviceId: 'bad-clock-dev',
        acquiredAtUtcMs: nowUtc.millisecondsSinceEpoch,
        expiresAtUtcMs: nowUtc
            .add(const Duration(hours: 24))
            .millisecondsSinceEpoch,
      );
      await remote.uploadFile(
        SyncRemoteLock.remotePath,
        Uint8List.fromList(utf8.encode(skewedLock.encodeJson())),
      );
      final acqSkew = await lockManager.acquire(
        provider: remote,
        localNodeId: 'dev-a',
        nowUtc: nowUtc,
      );
      expect(acqSkew.acquired, isTrue);
      await lockManager.release(provider: remote, lock: acqSkew.lock!);

      // 2. Inverted lock (expiresAt < acquiredAt) -> treated as corrupt & acquired.
      final invertedLock = SyncRemoteLock(
        lockId: 'inv-1',
        ownerDeviceId: 'bad-clock-dev',
        acquiredAtUtcMs: nowUtc
            .add(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
        expiresAtUtcMs: nowUtc
            .add(const Duration(minutes: 2))
            .millisecondsSinceEpoch,
      );
      await remote.uploadFile(
        SyncRemoteLock.remotePath,
        Uint8List.fromList(utf8.encode(invertedLock.encodeJson())),
      );
      final acqInv = await lockManager.acquire(
        provider: remote,
        localNodeId: 'dev-a',
        nowUtc: nowUtc,
      );
      expect(acqInv.acquired, isTrue);
      await lockManager.release(provider: remote, lock: acqInv.lock!);

      final logs = await dev.logger.readLogs();
      expect(logs, contains('corrupt/skewed'));

      // 3. Corrupt sync_tombstones.json -> ManifestSyncEngine emits corruptSyncState warning.
      final tombFile = await dev.dirs.syncTombstonesFile();
      await tombFile.writeAsString('{ not valid json', flush: true);
      final report = await dev.syncEngine.syncWith(remote);
      expect(report.hasErrors, isFalse);
      expect(report.hasCorruptSyncStateWarning, isTrue);
      expect(
        report.warnings.any(
          (w) =>
              w.kind == SyncWarningKind.corruptSyncState &&
              (w.detailFileName?.startsWith('sync_tombstones.json.corrupt.') ??
                  false),
        ),
        isTrue,
      );
    });

    test('NotebookTransferExecutor.downloadWholeNotebook runs SQLite upserts in an atomic transaction', () async {
      final dev = await _TestDevice.create('prh4_dl_tx_', nodeId: 'dev-tx');
      final remoteDir = await Directory.systemTemp.createTemp(
        'prh4_dl_tx_rem_',
      );
      addTearDown(() async {
        await dev.dispose();
        await _deleteTempDirSafely(remoteDir);
      });
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);

      // Install a SQLite trigger that fails on the 2nd page insert so a
      // non-transactional download would leave orphan folder + notebook + p1.
      await dev.db.customStatement('''
          CREATE TRIGGER fail_second_page BEFORE INSERT ON pages
          WHEN NEW.id = 'pg-boom'
          BEGIN
            SELECT RAISE(ABORT, 'simulated mid-download DB failure');
          END;
        ''');

      const nbId = 'nb-tx-atomic';
      final remoteManifest = NotebookManifest(
        notebookId: nbId,
        title: 'Atomic TX NB',
        folderPath: const <String>['TxFolder', 'Nested'],
        createdAt: DateTime.utc(2026, 12, 1),
        updatedAt: DateTime.utc(2026, 12, 2),
        pages: <ManifestPageEntry>[
          ManifestPageEntry(
            id: 'pg-ok',
            pageIndex: 0,
            widthPt: 595,
            heightPt: 842,
            templateType: 'dotted',
            backgroundType: 'white',
            updatedAt: DateTime.utc(2026, 12, 2),
          ),
          ManifestPageEntry(
            id: 'pg-boom',
            pageIndex: 1,
            widthPt: 595,
            heightPt: 842,
            templateType: 'dotted',
            backgroundType: 'white',
            updatedAt: DateTime.utc(2026, 12, 2),
          ),
        ],
      );

      final executor = NotebookTransferExecutor(
        repository: dev.repo,
        storage: dev.storage,
        lockManager: SyncRemoteLockManager(
          uuid: const Uuid(),
          logger: dev.logger,
          lockTtl: const Duration(minutes: 5),
        ),
        manifestBuilder: LocalManifestBuilder(
          repository: dev.repo,
          storage: dev.storage,
          logger: dev.logger,
        ),
        payloadTransfer: SyncPayloadTransfer(
          storage: dev.storage,
          logger: dev.logger,
        ),
        logger: dev.logger,
      );

      await expectLater(
        () => executor.downloadWholeNotebook(
          provider: remote,
          remote: remoteManifest,
          nowUtc: DateTime.utc(2026, 12, 3),
          localNodeId: 'dev-tx',
          remoteClockSkewed: false,
        ),
        throwsA(anything),
      );

      // Atomic rollback: zero folders, zero notebooks, zero pages persisted!
      expect(await dev.repo.getAllActiveFolders(), isEmpty);
      expect(await dev.repo.getNotebook(nbId), isNull);
      expect(await dev.repo.getActivePages(nbId), isEmpty);
    });

    test('InkpackImportCommitter rolls back pre-existing orphan notebook dir (!isOverwrite && existedBefore) and InkpackService rolls back elements on commit error', () async {
      final src = await _TestDevice.create('prh4_ip_src_', nodeId: 'src');
      final dst = await _TestDevice.create('prh4_ip_dst_', nodeId: 'dst');
      addTearDown(() async {
        await src.dispose();
        await dst.dispose();
      });

      final nb = await src.repo.createNotebook(title: 'Pack NB');
      final pg = (await src.repo.getActivePages(nb.id)).single;
      await src.repo.savePageInk(
        notebookId: nb.id,
        pageId: pg.id,
        strokes: <Stroke>[_sampleStroke('pack-s1')],
      );
      await src.elementsRepo.saveElement(
        _sampleElement(
          id: 'elem-pack',
          title: 'Pack Element',
          strokeId: 'pack-el',
          updatedAt: DateTime.utc(2026, 12, 10),
        ),
      );

      final srcInkpack = InkpackService(
        repository: src.repo,
        storage: src.storage,
        elementsRepository: src.elementsRepo,
      );
      final archiveBytes = await srcInkpack.buildFullLibraryInkpackBytes();

      // Seed an orphan directory on dst with the SAME notebookId (not in SQLite!)
      // plus an existing element on dst to verify coordinated elements rollback.
      final notebooksRoot = await dst.dirs.notebooksDir();
      final orphanDir = Directory(p.join(notebooksRoot.path, nb.id));
      await orphanDir.create(recursive: true);
      final sentinelFile = File(p.join(orphanDir.path, 'sentinel.txt'));
      await sentinelFile.writeAsString('original-orphan-content', flush: true);

      await dst.elementsRepo.saveElement(
        _sampleElement(
          id: 'elem-existing',
          title: 'Existing Element',
          strokeId: 'ex-el',
          updatedAt: DateTime.utc(2026, 12, 1),
        ),
      );

      final dstInkpack = InkpackService(
        repository: dst.repo,
        storage: dst.storage,
        elementsRepository: dst.elementsRepo,
      );

      await expectLater(
        () => dstInkpack.importInkpackBytes(
          archiveBytes,
          onCommitStageForTesting: (notebookId, stage) async {
            if (stage == 'before_db_notebook') {
              throw StateError('simulated SQLite commit failure');
            }
          },
        ),
        throwsStateError,
      );

      // Orphan directory and its original sentinel file MUST be restored intact!
      expect(await sentinelFile.exists(), isTrue);
      expect(await sentinelFile.readAsString(), 'original-orphan-content');
      expect(await dst.repo.getNotebook(nb.id), isNull);

      // Coordinated rollback: incoming element MUST NOT remain, existing preserved!
      expect(await dst.elementsRepo.getElement('elem-pack'), isNull);
      expect(await dst.elementsRepo.getElement('elem-existing'), isNotNull);
    });

    test('GoogleDriveFolderIndex.listFiles selects DriveMatchingFile.compareWinner deterministically for duplicate paths', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? observedFields;
      server.listen((request) async {
        observedFields = request.uri.queryParameters['fields'];
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(<String, Object?>{
              'files': <Map<String, Object?>>[
                // Newer duplicate listed first
                <String, Object?>{
                  'id': 'id-newer',
                  'name': 'notebooks/nb1/manifest.json',
                  'size': '200',
                  'createdTime': '2026-12-02T10:00:00.000Z',
                  'modifiedTime': '2026-12-02T10:00:00.000Z',
                  'md5Checksum': 'md5-newer',
                  'appProperties': <String, String>{
                    'inknotesPath': 'notebooks/nb1/manifest.json',
                  },
                },
                // Earlier createdTime winner listed in the middle
                <String, Object?>{
                  'id': 'id-winner-b',
                  'name': 'notebooks/nb1/manifest.json',
                  'size': '100',
                  'createdTime': '2026-12-01T10:00:00.000Z',
                  'modifiedTime': '2026-12-01T10:00:00.000Z',
                  'md5Checksum': 'md5-winner-b',
                  'appProperties': <String, String>{
                    'inknotesPath': 'notebooks/nb1/manifest.json',
                  },
                },
                // Same earliest createdTime with lexicographically smaller ID -> true winner!
                <String, Object?>{
                  'id': 'id-winner-a',
                  'name': 'notebooks/nb1/manifest.json',
                  'size': '150',
                  'createdTime': '2026-12-01T10:00:00.000Z',
                  'modifiedTime': '2026-12-01T10:00:00.000Z',
                  'md5Checksum': 'md5-winner-a',
                  'appProperties': <String, String>{
                    'inknotesPath': 'notebooks/nb1/manifest.json',
                  },
                },
              ],
            }),
          );
        await request.response.close();
      });

      final cache = GoogleDriveSessionCache();
      final http = GoogleDriveHttpClient(
        tokens: GoogleDriveTokens(
          accessToken: 'tok',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        retryPolicy: GoogleDriveRetryPolicy(maxRetries: 0),
      );
      final index = GoogleDriveFolderIndex(
        config: GoogleDriveConfig(
          apiBaseUrl: 'http://127.0.0.1:${server.port}/drive/v3',
          uploadBaseUrl: 'http://127.0.0.1:${server.port}/upload/drive/v3',
          allowInsecureHttp: true,
        ),
        httpClient: http,
        sessionCache: cache,
      );

      final listed = await http.withClient(
        (client) => index.listFiles(
          client,
          Uri.parse('http://127.0.0.1:${server.port}/drive/v3'),
          normalizedPrefix: '',
        ),
      );

      expect(observedFields, contains('createdTime'));
      expect(listed.length, 1);
      expect(listed.single.etag, 'md5-winner-a');
      expect(listed.single.sizeBytes, 150);
      expect(cache.lookup('notebooks/nb1/manifest.json'), 'id-winner-a');
    });
  });

  // ===========================================================================
  // Block 3 — Library Nested Folders, Trash Stream, SQL LIKE & SQLite Backup
  // ===========================================================================
  group('Block 3: Library, Trash, Search & SQLite Backup', () {
    test('softDeleteFolder & restoreFolder handle nested subtrees, re-parenting when parent is in Trash, and preserving individually trashed notebooks', () async {
      final dev = await _TestDevice.create('prh4_lib_', nodeId: 'lib');
      addTearDown(dev.dispose);

      final folderA = await dev.repo.createFolder(name: 'Folder A');
      final folderB = await dev.repo.createFolder(
        name: 'Subfolder B',
        parentId: folderA.id,
      );
      final nbQ = await dev.repo.createNotebook(
        title: 'Notebook Q',
        folderId: folderB.id,
      );
      final nbX = await dev.repo.createNotebook(
        title: 'Notebook X',
        folderId: folderA.id,
      );

      // Individually trash Notebook X BEFORE trashing Folder A.
      await dev.repo.softDeleteNotebook(nbX.id);
      expect((await dev.repo.getNotebook(nbX.id))?.isDeleted, isTrue);

      // Soft-delete Folder A -> must recursively trash B and Q with same deletedAt.
      await dev.repo.softDeleteFolder(folderA.id);
      final aTrashed = await dev.repo.getFolder(folderA.id);
      final bTrashed = await dev.repo.getFolder(folderB.id);
      final qTrashed = await dev.repo.getNotebook(nbQ.id);
      final xTrashed = await dev.repo.getNotebook(nbX.id);

      expect(aTrashed?.deletedAt, isNotNull);
      expect(bTrashed?.deletedAt, equals(aTrashed!.deletedAt));
      expect(qTrashed?.deletedAt, equals(aTrashed.deletedAt));
      expect(xTrashed?.deletedAt, isNot(equals(aTrashed.deletedAt)));

      // Restore Folder B while parent A is still in Trash -> B.parentId becomes null, Q restored!
      await dev.repo.restoreFolder(folderB.id);
      final bRestored = await dev.repo.getFolder(folderB.id);
      final qRestored = await dev.repo.getNotebook(nbQ.id);
      expect(bRestored?.deletedAt, isNull);
      expect(bRestored?.parentId, isNull);
      expect(qRestored?.deletedAt, isNull);

      // Now test restoring Folder A: re-attach B under A, trash A again, then restore A ->
      // B and Q are restored, while individually trashed X stays in Trash!
      final folderC = await dev.repo.createFolder(name: 'Root C');
      final folderD = await dev.repo.createFolder(
        name: 'Child D',
        parentId: folderC.id,
      );
      final nbActive = await dev.repo.createNotebook(
        title: 'Active Inside D',
        folderId: folderD.id,
      );
      final nbPreTrashed = await dev.repo.createNotebook(
        title: 'Pre-Trashed Inside D',
        folderId: folderD.id,
      );
      await dev.repo.softDeleteNotebook(nbPreTrashed.id);
      await dev.repo.softDeleteFolder(folderC.id);
      await dev.repo.restoreFolder(folderC.id);

      expect((await dev.repo.getFolder(folderC.id))?.deletedAt, isNull);
      expect((await dev.repo.getFolder(folderD.id))?.deletedAt, isNull);
      expect((await dev.repo.getNotebook(nbActive.id))?.deletedAt, isNull);
      expect(
        (await dev.repo.getNotebook(nbPreTrashed.id))?.deletedAt,
        isNotNull,
        reason: 'restoreFolder must NOT resurrect items trashed individually prior to folder deletion.',
      );
    });

    test('watchTrashItems re-subscribes cleanly without stale snapshots and LIKE search escapes %, _ and backslash', () async {
      final dev = await _TestDevice.create('prh4_trash_like_', nodeId: 'tl');
      addTearDown(dev.dispose);

      // 1. watchTrashItems re-subscribe & fresh snapshot replay.
      final trashStream = dev.repo.watchTrashItems();
      final nb1 = await dev.repo.createNotebook(title: 'Trashed One');
      await dev.repo.softDeleteNotebook(nb1.id);

      final firstSnap = await trashStream.first;
      expect(firstSnap.map((i) => i.id), <String>[nb1.id]);

      // Mutate trash while NO listeners are attached, then re-subscribe to
      // the SAME stream instance -> must emit fresh snapshot, never stale!
      final nb2 = await dev.repo.createNotebook(title: 'Trashed Two');
      await dev.repo.softDeleteNotebook(nb2.id);
      await dev.repo.restoreNotebook(nb1.id);

      final secondSnap = await trashStream.first;
      expect(secondSnap.map((i) => i.id), <String>[nb2.id]);

      // Two simultaneous listeners on the same stream both receive immediate replay.
      final c1 = Completer<List<TrashItem>>();
      final c2 = Completer<List<TrashItem>>();
      final sub1 = trashStream.listen((items) {
        if (!c1.isCompleted) c1.complete(items);
      });
      final sub2 = trashStream.listen((items) {
        if (!c2.isCompleted) c2.complete(items);
      });
      addTearDown(() async {
        await sub1.cancel();
        await sub2.cancel();
      });
      expect((await c1.future).map((i) => i.id), <String>[nb2.id]);
      expect((await c2.future).map((i) => i.id), <String>[nb2.id]);

      // Underlying Drift stream errors propagate via onError cleanly.
      final errRoot = await Directory.systemTemp.createTemp('prh4_trash_err_');
      final errDb = LocalDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await errDb.close();
        await _deleteTempDirSafely(errRoot);
      });
      final errRepo = LibraryRepository(
        database: errDb,
        storage: PageStorageService(
          directories: AppDirectories(overrideRootDir: errRoot),
        ),
      );
      await errDb.customStatement('DROP TABLE folders;');
      final errorObserved = Completer<Object>();
      final errSub = errRepo.watchTrashItems().listen(
        (_) {},
        onError: (Object err) {
          if (!errorObserved.isCompleted) errorObserved.complete(err);
        },
      );
      addTearDown(errSub.cancel);
      expect(
        await errorObserved.future.timeout(const Duration(seconds: 5)),
        isNotNull,
      );

      // 2. SQL LIKE wildcard escaping: '100%', 'lab_1', and 'dir\\sub'.
      await dev.repo.createNotebook(title: 'Score 100%');
      await dev.repo.createNotebook(title: 'Score 1000');
      await dev.repo.createNotebook(title: 'Physics lab_1');
      await dev.repo.createNotebook(title: 'Physics labX1');
      await dev.repo.createNotebook(title: r'Path a\b');
      await dev.repo.createNotebook(title: 'Path ab');

      final pctResults = await dev.repo
          .watchNotebooks(allFolders: true, searchQuery: '100%')
          .first;
      expect(pctResults.map((n) => n.title).toList(), <String>['Score 100%']);

      final underResults = await dev.repo
          .watchNotebooks(allFolders: true, searchQuery: 'lab_1')
          .first;
      expect(underResults.map((n) => n.title).toList(), <String>[
        'Physics lab_1',
      ]);

      final slashResults = await dev.repo
          .watchNotebooks(allFolders: true, searchQuery: r'a\b')
          .first;
      expect(slashResults.map((n) => n.title).toList(), <String>[r'Path a\b']);
    });

    test('DatabaseBackupService serializes concurrent createBackupIfDue(force: true) without .tmp collisions and aborts fallback when WAL checkpoint stays busy', () async {
      final dev = await _TestDevice.create(
        'prh4_bak_',
        nodeId: 'bak',
        diskBackedDb: true,
      );
      addTearDown(dev.dispose);

      await dev.repo.createNotebook(title: 'Backup Subject');

      // 1. Concurrent force:true calls at the exact same timestamp serialize cleanly.
      final fixedNow = DateTime.utc(2026, 12, 20, 10, 0, 0);
      final service = DatabaseBackupService(
        database: dev.db,
        directories: dev.dirs,
        maxBackups: 3,
        clock: () => fixedNow,
        logService: dev.logger,
      );

      final results = await Future.wait<DatabaseBackupInfo?>(
        List<Future<DatabaseBackupInfo?>>.generate(
          4,
          (_) => service.createBackupIfDue(force: true),
        ),
      );
      expect(results.every((r) => r != null), isTrue);
      final validBackups = await service.listValidBackups();
      expect(validBackups, isNotEmpty);

      // Zero stray .tmp files left behind.
      final backupsDir = await dev.dirs.backupsDir();
      final strayTemps = backupsDir
          .listSync()
          .where((e) => p.basename(e.path).endsWith('.tmp'))
          .toList();
      expect(strayTemps, isEmpty);

      // 2. Fallback when VACUUM INTO fails AND wal_checkpoint stays busy != 0 ->
      //    MUST abort with warning and NOT copy an incomplete backup file!
      var checkpointAttempts = 0;
      final busyService = DatabaseBackupService(
        database: dev.db,
        directories: dev.dirs,
        maxCheckpointAttempts: 3,
        checkpointRetryDelay: const Duration(milliseconds: 5),
        clock: () => DateTime.utc(2026, 12, 20, 11, 0, 0),
        logService: dev.logger,
        vacuumIntoRunner: (_) async =>
            throw StateError('simulated VACUUM INTO failure'),
        walCheckpointRunner: () async {
          checkpointAttempts++;
          return (busy: 1, log: 10, checkpointed: 3);
        },
      );

      final aborted = await busyService.createBackupIfDue(force: true);
      expect(aborted, isNull);
      expect(checkpointAttempts, 3);

      final expectedAbortedFile = File(
        p.join(
          backupsDir.path,
          'library_backup_${DateTime.utc(2026, 12, 20, 11, 0, 0).millisecondsSinceEpoch}.sqlite',
        ),
      );
      expect(await expectedAbortedFile.exists(), isFalse);
      expect(
        await dev.logger.readLogs(),
        contains('Aborting fallback SQLite backup'),
      );
    });
  });

  // ===========================================================================
  // Block 4 — UpdateCheckerService strict SemVer, draft & prerelease validation
  // ===========================================================================
  group('Block 4: UpdateCheckerService Hardening', () {
    test('rejects malformed tags (nightly, release-2026) and draft/prerelease payloads as UpdateCheckResult.error', () async {
      late Map<String, Object?> payload;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(payload));
        await request.response.close();
      });

      final service = UpdateCheckerService(
        endpointUri: Uri.parse('http://127.0.0.1:${server.port}/latest'),
      );

      // 1. Direct compareSemVer throws FormatException on non-SemVer tags.
      expect(() => compareSemVer('1.0.3', 'nightly'), throwsFormatException);
      expect(
        () => compareSemVer('1.0.3', 'release-2026'),
        throwsFormatException,
      );

      // 2. Malformed tag_name "nightly" -> error (never false upToDate!).
      payload = <String, Object?>{
        'tag_name': 'nightly',
        'html_url': 'https://github.com/paoloojs/inknotes/releases/tag/nightly',
        'draft': false,
        'prerelease': false,
      };
      final nightlyRes = await service.checkForUpdates(currentVersion: '1.0.3');
      expect(nightlyRes.status, UpdateCheckStatus.error);
      expect(nightlyRes.isUpToDate, isFalse);

      // 3. Malformed tag_name "release-2026" -> error.
      payload = <String, Object?>{
        'tag_name': 'release-2026',
        'html_url':
            'https://github.com/paoloojs/inknotes/releases/tag/release-2026',
        'draft': false,
        'prerelease': false,
      };
      final releaseYearRes = await service.checkForUpdates(
        currentVersion: '1.0.3',
      );
      expect(releaseYearRes.status, UpdateCheckStatus.error);

      // 4. draft == true -> rejected as error even with higher SemVer tag.
      payload = <String, Object?>{
        'tag_name': 'v2.0.0',
        'html_url': 'https://github.com/paoloojs/inknotes/releases/tag/v2.0.0',
        'draft': true,
        'prerelease': false,
      };
      final draftRes = await service.checkForUpdates(currentVersion: '1.0.3');
      expect(draftRes.status, UpdateCheckStatus.error);
      expect(draftRes.isUpdateAvailable, isFalse);

      // 5. prerelease == true -> rejected as error even with higher SemVer tag.
      payload = <String, Object?>{
        'tag_name': 'v2.0.0-rc.1',
        'html_url':
            'https://github.com/paoloojs/inknotes/releases/tag/v2.0.0-rc.1',
        'draft': false,
        'prerelease': true,
      };
      final preRes = await service.checkForUpdates(currentVersion: '1.0.3');
      expect(preRes.status, UpdateCheckStatus.error);
      expect(preRes.isUpdateAvailable, isFalse);

      // 6. Valid stable release -> updateAvailable works normally.
      payload = <String, Object?>{
        'tag_name': 'v1.1.0',
        'html_url': 'https://github.com/paoloojs/inknotes/releases/tag/v1.1.0',
        'draft': false,
        'prerelease': false,
        'body': 'Stable hardening release',
      };
      final stableRes = await service.checkForUpdates(currentVersion: '1.0.3');
      expect(stableRes.status, UpdateCheckStatus.updateAvailable);
      expect(stableRes.latestVersion, '1.1.0');
    });
  });
}
