// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/google_drive_sync_provider.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/webdav_sync_provider.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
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

/// Stateful mock Google Drive HTTP server implementing ETag `If-Match` on
/// `PATCH` and Drive's real duplicate-on-`POST` behavior for `ifNoneMatch`
/// concurrency testing.
final class _FakeDriveFile {
  _FakeDriveFile({
    required this.id,
    required this.path,
    required this.bytes,
    required this.etag,
    required this.createdTime,
  });

  final String id;
  final String path;
  Uint8List bytes;
  String etag;
  final String createdTime;
}

Future<
  ({
    HttpServer server,
    Map<String, _FakeDriveFile> filesById,
    List<String> deletedFileIds,
    List<String?> seenPatchIfMatchHeaders,
  })
>
_startFakeDriveServer({Completer<void>? barrierAfterFirstList}) async {
  final filesById = <String, _FakeDriveFile>{};
  final deletedFileIds = <String>[];
  final seenPatchIfMatchHeaders = <String?>[];
  var idCounter = 0;
  var versionCounter = 0;
  var initialEmptyListCount = 0;

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  unawaited(
    server.forEach((HttpRequest request) async {
      try {
        final method = request.method.toUpperCase();
        final path = request.uri.path;
        final bodyBytes = await request.fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (b, chunk) => b..add(chunk),
        );
        final rawBody = bodyBytes.takeBytes();

        // 1. List files: GET /drive/v3/files
        if (method == 'GET' && path == '/drive/v3/files') {
          final matching = filesById.values.toList();
          if (barrierAfterFirstList != null && matching.isEmpty) {
            initialEmptyListCount++;
            if (initialEmptyListCount == 2 &&
                !barrierAfterFirstList.isCompleted) {
              barrierAfterFirstList.complete();
            }
            await barrierAfterFirstList.future;
          }
          final payload = jsonEncode(<String, Object?>{
            'files': <Map<String, Object?>>[
              for (final f in filesById.values)
                <String, Object?>{
                  'id': f.id,
                  'name': f.path,
                  'mimeType': 'application/octet-stream',
                  'size': '${f.bytes.length}',
                  'createdTime': f.createdTime,
                  'modifiedTime': f.createdTime,
                  'md5Checksum': f.etag,
                  'appProperties': <String, String>{'inknotesPath': f.path},
                },
            ],
          });
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(payload);
          await request.response.close();
          return;
        }

        // 2. Get file metadata or media: GET /drive/v3/files/<id>
        if (method == 'GET' && path.startsWith('/drive/v3/files/')) {
          final fileId = path.substring('/drive/v3/files/'.length);
          final entry = filesById[fileId];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          request.response.headers.set(HttpHeaders.etagHeader, entry.etag);
          if (request.uri.queryParameters['alt'] == 'media') {
            request.response
              ..statusCode = HttpStatus.ok
              ..add(entry.bytes);
          } else {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, Object?>{
                  'id': entry.id,
                  'name': entry.path,
                  'version': entry.etag,
                  'md5Checksum': entry.etag,
                  'createdTime': entry.createdTime,
                }),
              );
          }
          await request.response.close();
          return;
        }

        // 3. Create file: POST /upload/drive/v3/files
        if (method == 'POST' && path == '/upload/drive/v3/files') {
          final parsed = _extractMultipartPayload(
            request.headers.contentType?.parameters['boundary'],
            rawBody,
          );
          idCounter++;
          versionCounter++;
          final fileId = 'drive-file-${idCounter.toString().padLeft(3, '0')}';
          final created = '2026-09-01T12:00:0${idCounter}Z';
          final etag = '"v$versionCounter"';
          filesById[fileId] = _FakeDriveFile(
            id: fileId,
            path: parsed.path,
            bytes: parsed.content,
            etag: etag,
            createdTime: created,
          );
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..headers.set(HttpHeaders.etagHeader, etag)
            ..write(
              jsonEncode(<String, Object?>{
                'id': fileId,
                'name': parsed.path,
                'createdTime': created,
              }),
            );
          await request.response.close();
          return;
        }

        // 4. Update file: PATCH /upload/drive/v3/files/<id>
        if (method == 'PATCH' && path.startsWith('/upload/drive/v3/files/')) {
          final fileId = path.substring('/upload/drive/v3/files/'.length);
          final entry = filesById[fileId];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
          seenPatchIfMatchHeaders.add(ifMatch);
          if (ifMatch != null && ifMatch.trim() != entry.etag) {
            request.response.statusCode = HttpStatus.preconditionFailed;
            await request.response.close();
            return;
          }
          final parsed = _extractMultipartPayload(
            request.headers.contentType?.parameters['boundary'],
            rawBody,
          );
          versionCounter++;
          entry.bytes = parsed.content;
          entry.etag = '"v$versionCounter"';
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..headers.set(HttpHeaders.etagHeader, entry.etag)
            ..write(jsonEncode(<String, Object?>{'id': entry.id}));
          await request.response.close();
          return;
        }

        // 5. Delete file: DELETE /drive/v3/files/<id>
        if (method == 'DELETE' && path.startsWith('/drive/v3/files/')) {
          final fileId = path.substring('/drive/v3/files/'.length);
          deletedFileIds.add(fileId);
          filesById.remove(fileId);
          request.response.statusCode = HttpStatus.noContent;
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      } on Object {
        try {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
        } on Object {
          // Ignore teardown errors on fake server.
        }
      }
    }),
  );

  return (
    server: server,
    filesById: filesById,
    deletedFileIds: deletedFileIds,
    seenPatchIfMatchHeaders: seenPatchIfMatchHeaders,
  );
}

({String path, Uint8List content}) _extractMultipartPayload(
  String? boundary,
  Uint8List rawBody,
) {
  if (boundary == null || boundary.isEmpty) {
    return (path: 'unknown', content: rawBody);
  }
  final text = latin1.decode(rawBody);
  final delimiter = '--$boundary';
  final parts = text.split(delimiter);
  var parsedPath = 'unknown';
  var contentBytes = Uint8List(0);
  for (final part in parts) {
    final sepIdx = part.indexOf('\r\n\r\n');
    if (sepIdx < 0) continue;
    final header = part.substring(0, sepIdx);
    var body = part.substring(sepIdx + 4);
    if (body.endsWith('\r\n')) {
      body = body.substring(0, body.length - 2);
    }
    if (header.contains('application/json')) {
      final meta =
          jsonDecode(utf8.decode(latin1.encode(body))) as Map<String, Object?>;
      parsedPath = (meta['name'] as String?) ?? 'unknown';
    } else if (header.contains('application/octet-stream')) {
      contentBytes = Uint8List.fromList(latin1.encode(body));
    }
  }
  return (path: parsedPath, content: contentBytes);
}

/// Conditional wrapper that injects a concurrent remote mutation right before
/// the target notebook's manifest conditional upload, forcing HTTP 412.
final class _MidSyncMutatingProvider implements ConditionalSyncRemoteProvider {
  _MidSyncMutatingProvider({
    required this.delegate,
    required this.targetManifestPath,
    required this.onBeforeManifestCommit,
  });

  final LocalFolderSyncProvider delegate;
  final String targetManifestPath;
  final Future<void> Function() onBeforeManifestCommit;

  bool _injected = false;
  final List<String> deletedPaths = <String>[];
  int conditionalManifestCalls = 0;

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
  Future<SyncRemoteObject?> downloadFileWithEtag(String relativePath) async {
    final bytes = await delegate.downloadFile(relativePath);
    if (bytes == null) return null;
    return SyncRemoteObject(bytes: bytes, etag: '"${computeSha256Hex(bytes)}"');
  }

  @override
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  }) async {
    if (relativePath == targetManifestPath) {
      conditionalManifestCalls++;
      if (!_injected) {
        _injected = true;
        await onBeforeManifestCommit();
      }
    }
    final existing = await downloadFileWithEtag(relativePath);
    if (ifNoneMatch && existing != null) return false;
    if (ifMatchEtag != null && existing?.etag != ifMatchEtag) return false;
    await delegate.uploadFile(relativePath, bytes);
    return true;
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) =>
      delegate.uploadFile(relativePath, bytes);

  @override
  Future<void> deleteFile(String relativePath) async {
    deletedPaths.add(relativePath);
    await delegate.deleteFile(relativePath);
  }
}

/// Recording wrapper counting `downloadFile` invocations per relative path.
final class _DownloadCountingProvider implements SyncRemoteProvider {
  _DownloadCountingProvider(this.delegate);

  final SyncRemoteProvider delegate;
  final Map<String, int> downloadCounts = <String, int>{};

  @override
  String get providerId => delegate.providerId;

  @override
  Future<SyncConnectionResult> testConnection() => delegate.testConnection();

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) =>
      delegate.listFiles(prefix: prefix);

  @override
  Future<Uint8List?> downloadFile(String relativePath) {
    downloadCounts[relativePath] = (downloadCounts[relativePath] ?? 0) + 1;
    return delegate.downloadFile(relativePath);
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) =>
      delegate.uploadFile(relativePath, bytes);

  @override
  Future<void> deleteFile(String relativePath) =>
      delegate.deleteFile(relativePath);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  HttpOverrides? previousHttpOverrides;

  setUp(() {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  group('Step 4 Adversarial TDD: ETag/If-Match & Sidecar Anti-Trash Guard', () {
    test('1. WebDavSyncProvider implements ConditionalSyncRemoteProvider '
        '(GET captures ETag, PUT sends If-None-Match/If-Match, 412 -> false)', () async {
      final store = <String, ({Uint8List bytes, String etag})>{};
      var ver = 0;
      final seenIfMatch = <String?>[];
      final seenIfNoneMatch = <String?>[];

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      unawaited(
        server.forEach((HttpRequest req) async {
          final method = req.method.toUpperCase();
          final path = req.uri.path;
          final body = await req.fold<BytesBuilder>(
            BytesBuilder(copy: false),
            (b, chunk) => b..add(chunk),
          );
          final bytes = body.takeBytes();

          if (method == 'MKCOL') {
            req.response.statusCode = HttpStatus.created;
            await req.response.close();
            return;
          }
          if (method == 'GET') {
            final entry = store[path];
            if (entry == null) {
              req.response.statusCode = HttpStatus.notFound;
            } else {
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.set(HttpHeaders.etagHeader, entry.etag)
                ..add(entry.bytes);
            }
            await req.response.close();
            return;
          }
          if (method == 'PUT') {
            final ifMatch = req.headers.value(HttpHeaders.ifMatchHeader);
            final ifNoneMatch = req.headers.value(
              HttpHeaders.ifNoneMatchHeader,
            );
            seenIfMatch.add(ifMatch);
            seenIfNoneMatch.add(ifNoneMatch);
            final existing = store[path];
            if (ifNoneMatch == '*' && existing != null) {
              req.response.statusCode = HttpStatus.preconditionFailed;
              await req.response.close();
              return;
            }
            if (ifMatch != null &&
                (existing == null || existing.etag != ifMatch)) {
              req.response.statusCode = HttpStatus.preconditionFailed;
              await req.response.close();
              return;
            }
            ver++;
            final etag = '"dav-etag-$ver"';
            store[path] = (bytes: bytes, etag: etag);
            req.response
              ..statusCode = existing == null
                  ? HttpStatus.created
                  : HttpStatus.noContent
              ..headers.set(HttpHeaders.etagHeader, etag);
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        }),
      );

      final SyncRemoteProvider provider = WebDavSyncProvider(
        config: WebDavConfig(
          baseUrl: 'http://127.0.0.1:${server.port}/dav',
          remoteRootPath: 'InkNotes',
          allowInsecureHttp: true,
        ),
      );
      expect(
        provider,
        isA<ConditionalSyncRemoteProvider>(),
        reason:
            'WebDavSyncProvider must implement ConditionalSyncRemoteProvider.',
      );
      final conditional = provider as ConditionalSyncRemoteProvider;

      final v1 = Uint8List.fromList(utf8.encode('{"v":1}'));
      final v2 = Uint8List.fromList(utf8.encode('{"v":2}'));

      expect(
        await conditional.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v1,
          ifNoneMatch: true,
        ),
        isTrue,
      );
      expect(seenIfNoneMatch.last, '*');

      // Second If-None-Match: * must fail with 412 -> false.
      expect(
        await conditional.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v2,
          ifNoneMatch: true,
        ),
        isFalse,
      );

      final downloaded = await conditional.downloadFileWithEtag(
        'notebooks/nb1/manifest.json',
      );
      expect(downloaded, isNotNull);
      expect(downloaded!.bytes, orderedEquals(v1));
      expect(downloaded.etag, '"dav-etag-1"');

      // Stale ETag -> 412 -> false.
      expect(
        await conditional.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v2,
          ifMatchEtag: '"stale-etag"',
        ),
        isFalse,
      );
      expect(seenIfMatch.last, '"stale-etag"');

      // Matching ETag -> 204 -> true, new ETag observed on readback.
      expect(
        await conditional.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v2,
          ifMatchEtag: downloaded.etag,
        ),
        isTrue,
      );
      final afterUpdate = await conditional.downloadFileWithEtag(
        'notebooks/nb1/manifest.json',
      );
      expect(afterUpdate!.bytes, orderedEquals(v2));
      expect(afterUpdate.etag, '"dav-etag-2"');
    });

    test('2. GoogleDriveSyncProvider implements ConditionalSyncRemoteProvider '
        '(PATCH If-Match -> 412 false, and concurrent POST ifNoneMatch deduplicates '
        'deterministically to 1 winner)', () async {
      // 2a. PATCH If-Match 412 + success.
      final drive1 = await _startFakeDriveServer();
      addTearDown(() => drive1.server.close(force: true));

      final SyncRemoteProvider provider1 = GoogleDriveSyncProvider(
        config: GoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          apiBaseUrl: 'http://127.0.0.1:${drive1.server.port}/drive/v3',
          uploadBaseUrl:
              'http://127.0.0.1:${drive1.server.port}/upload/drive/v3',
          allowInsecureHttp: true,
        ),
        tokens: GoogleDriveTokens(
          accessToken: 'test-token',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        maxRetries: 0,
      );
      expect(
        provider1,
        isA<ConditionalSyncRemoteProvider>(),
        reason:
            'GoogleDriveSyncProvider must implement '
            'ConditionalSyncRemoteProvider.',
      );
      final cond1 = provider1 as ConditionalSyncRemoteProvider;

      final v1 = Uint8List.fromList(utf8.encode('{"manifest":"v1"}'));
      final v2 = Uint8List.fromList(utf8.encode('{"manifest":"v2"}'));
      expect(
        await cond1.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v1,
          ifNoneMatch: true,
        ),
        isTrue,
      );
      final obj = await cond1.downloadFileWithEtag(
        'notebooks/nb1/manifest.json',
      );
      expect(obj, isNotNull);
      expect(obj!.etag, isNotNull);

      // Stale If-Match -> 412 -> false.
      expect(
        await cond1.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v2,
          ifMatchEtag: '"wrong-etag"',
        ),
        isFalse,
      );
      expect(drive1.seenPatchIfMatchHeaders.last, '"wrong-etag"');

      // Valid If-Match -> 200 -> true.
      expect(
        await cond1.uploadFileIfMatch(
          'notebooks/nb1/manifest.json',
          v2,
          ifMatchEtag: obj.etag,
        ),
        isTrue,
      );

      // 2b. Concurrent POST ifNoneMatch race: both pass empty check, both
      //     POST, deterministic winner survives and loser deletes duplicate.
      final barrier = Completer<void>();
      final drive2 = await _startFakeDriveServer(
        barrierAfterFirstList: barrier,
      );
      addTearDown(() => drive2.server.close(force: true));

      GoogleDriveSyncProvider makeRaceProvider() => GoogleDriveSyncProvider(
        config: GoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          apiBaseUrl: 'http://127.0.0.1:${drive2.server.port}/drive/v3',
          uploadBaseUrl:
              'http://127.0.0.1:${drive2.server.port}/upload/drive/v3',
          allowInsecureHttp: true,
        ),
        tokens: GoogleDriveTokens(
          accessToken: 'test-token',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        maxRetries: 0,
      );

      final pA = makeRaceProvider() as ConditionalSyncRemoteProvider;
      final pB = makeRaceProvider() as ConditionalSyncRemoteProvider;
      final results = await Future.wait<bool>(<Future<bool>>[
        pA.uploadFileIfMatch(
          'sync.lock.json',
          Uint8List.fromList(utf8.encode('{"lockId":"a"}')),
          ifNoneMatch: true,
        ),
        pB.uploadFileIfMatch(
          'sync.lock.json',
          Uint8List.fromList(utf8.encode('{"lockId":"b"}')),
          ifNoneMatch: true,
        ),
      ]);
      expect(results.where((won) => won).length, 1);
      expect(drive2.deletedFileIds, hasLength(1));
      expect(drive2.filesById, hasLength(1));
    });

    test('3. LocalFolderSyncProvider implements ConditionalSyncRemoteProvider '
        '(parallel Future.wait ifNoneMatch race has exactly 1 winner, stale ETag '
        'fails, and .inklock is never exposed by listFiles)', () async {
      final dir = await Directory.systemTemp.createTemp('ink_local_cas_');
      addTearDown(() => _deleteTempDirSafely(dir));

      final SyncRemoteProvider provider = LocalFolderSyncProvider(
        rootDirectory: dir,
      );
      expect(
        provider,
        isA<ConditionalSyncRemoteProvider>(),
        reason:
            'LocalFolderSyncProvider must implement '
            'ConditionalSyncRemoteProvider.',
      );
      final conditional = provider as ConditionalSyncRemoteProvider;

      final raceResults = await Future.wait<bool>(<Future<bool>>[
        for (var i = 0; i < 6; i++)
          conditional.uploadFileIfMatch(
            'sync.lock.json',
            Uint8List.fromList(utf8.encode('{"lockId":"worker-$i"}')),
            ifNoneMatch: true,
          ),
      ]);
      expect(raceResults.where((won) => won).length, 1);

      final winningObj = await conditional.downloadFileWithEtag(
        'sync.lock.json',
      );
      expect(winningObj, isNotNull);
      expect(winningObj!.bytes, isNotEmpty);
      final winnerDecoded =
          jsonDecode(utf8.decode(winningObj.bytes)) as Map<String, Object?>;
      expect(winnerDecoded['lockId'], startsWith('worker-'));

      // Stale ETag update must fail; matching ETag must succeed.
      final v2 = Uint8List.fromList(utf8.encode('{"lockId":"updated"}'));
      expect(
        await conditional.uploadFileIfMatch(
          'sync.lock.json',
          v2,
          ifMatchEtag: '"stale-sha"',
        ),
        isFalse,
      );
      expect(
        await conditional.uploadFileIfMatch(
          'sync.lock.json',
          v2,
          ifMatchEtag: winningObj.etag,
        ),
        isTrue,
      );

      // .inklock sentinel must be cleaned up and ignored by listFiles.
      final straySentinel = File(
        '${dir.path}${Platform.pathSeparator}test.inklock',
      );
      await straySentinel.writeAsString('lock');
      final listed = await provider.listFiles();
      expect(listed.any((f) => f.relativePath.endsWith('.inklock')), isFalse);
    });

    test(
      '4. end-to-end ManifestSyncEngine: 412 precondition failure on manifest '
      'commit skips deferred remote deletes, does NOT advance sync_state.json, '
      'emits warning, and converges cleanly on retry',
      () async {
        final deviceA = await _TestDevice.create('ink_etag_e2e_a_');
        final deviceB = await _TestDevice.create('ink_etag_e2e_b_');
        final remoteDir = await Directory.systemTemp.createTemp(
          'ink_etag_e2e_remote_',
        );
        final logDir = await Directory.systemTemp.createTemp(
          'ink_etag_e2e_logs_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(remoteDir);
          await _deleteTempDirSafely(logDir);
        });

        final baseProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);
        final loggerA = LocalLogService(rootDirectory: logDir);
        final engineA = ManifestSyncEngine(
          repository: deviceA.repo,
          storage: deviceA.storage,
          logger: loggerA,
          nodeId: 'dev-a',
        );
        final engineB = ManifestSyncEngine(
          repository: deviceB.repo,
          storage: deviceB.storage,
          nodeId: 'dev-b',
        );

        // 1. Baseline 2-page notebook (p1, p2) synced on A and B.
        final nb = await deviceA.repo.createNotebook(title: 'CAS E2E');
        final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
        final p2 = await deviceA.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p1.id,
          strokes: <Stroke>[_sampleStroke('cas-p1')],
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p2.id,
          strokes: <Stroke>[_sampleStroke('cas-p2', x0: 60)],
        );
        expect((await engineA.syncWith(baseProvider)).hasErrors, isFalse);
        expect((await engineB.syncWith(baseProvider)).hasErrors, isFalse);

        final baseBefore = (await SyncStateStore(storage: deviceA.storage)
            .load())[nb.id]!;

        // 2. Device A soft-deletes p2 locally (would trigger deferred remote
        //    delete of pages/p2.ink). Meanwhile, right before A commits its
        //    manifest, Device B edits p2 and writes a new remote manifest!
        await deviceA.repo.softDeletePage(p2.id, nb.id);

        final manifestRelPath = PageStorageService.relativeManifestPath(nb.id);
        final p2InkRelPath = PageStorageService.relativeInkPath(nb.id, p2.id);

        final racingProvider = _MidSyncMutatingProvider(
          delegate: baseProvider,
          targetManifestPath: manifestRelPath,
          onBeforeManifestCommit: () async {
            await deviceB.repo.savePageInk(
              notebookId: nb.id,
              pageId: p2.id,
              strokes: <Stroke>[
                _sampleStroke('cas-p2', x0: 60),
                _sampleStroke('cas-p2-concurrent-b', x0: 120),
              ],
            );
            // Write B's updated page & manifest directly to remote (simulating
            // a concurrent update while A's merge was in flight).
            final bManifest = await NotebookManifest.buildFromLocal(
              repository: deviceB.repo,
              storage: deviceB.storage,
              notebook: (await deviceB.repo.getNotebook(nb.id))!,
            );
            final p2File = await deviceB.storage.resolveFile(p2InkRelPath);
            await baseProvider.uploadFile(
              p2InkRelPath,
              await p2File.readAsBytes(),
            );
            await baseProvider.uploadFile(
              manifestRelPath,
              Uint8List.fromList(utf8.encode(bManifest.encodeJson())),
            );
          },
        );

        final conflictedReport = await engineA.syncWith(racingProvider);
        expect(conflictedReport.hasErrors, isFalse);
        expect(
          racingProvider.conditionalManifestCalls,
          greaterThanOrEqualTo(1),
          reason:
              'ManifestSyncEngine must upload manifest.json via '
              'uploadFileIfMatch when provider supports ConditionalSyncRemoteProvider.',
        );
        expect(
          racingProvider.deletedPaths.contains(p2InkRelPath),
          isFalse,
          reason:
              'When manifest upload fails precondition (412), deferred remote '
              'page deletions MUST NOT execute.',
        );
        expect(await baseProvider.downloadFile(p2InkRelPath), isNotNull);
        expect(conflictedReport.hasWarnings, isTrue);
        expect(conflictedReport.hasManifestPreconditionWarning, isTrue);

        // sync_state.json for nb.id MUST NOT have advanced past baseBefore.
        final baseAfter412 = (await SyncStateStore(storage: deviceA.storage)
            .load())[nb.id]!;
        expect(baseAfter412.pages.length, baseBefore.pages.length);

        // 3. Retry sync on A -> sees B's modified p2 (differs from baseBefore),
        //    restores B's p2 locally with zero data loss!
        final retryReport = await engineA.syncWith(baseProvider);
        expect(retryReport.hasErrors, isFalse);
        final pagesAAfter = await deviceA.repo.getActivePages(nb.id);
        expect(pagesAAfter.map((pg) => pg.id).toSet(), <String>{p1.id, p2.id});
        final restoredP2Strokes = await deviceA.repo.loadPageInk(
          pagesAAfter.firstWhere((pg) => pg.id == p2.id),
        );
        expect(
          restoredP2Strokes.map((s) => s.id),
          contains('cas-p2-concurrent-b'),
        );
      },
    );

    test(
      '5. anti-trash guard preserves sidecar-only page (pages/<id>.json exists '
      'remotely with NO .ink) without redundant downloads when listed in remoteFilePaths',
      () async {
        final deviceA = await _TestDevice.create('ink_sidecar_guard_a_');
        final deviceB = await _TestDevice.create('ink_sidecar_guard_b_');
        final remoteDir = await Directory.systemTemp.createTemp(
          'ink_sidecar_guard_remote_',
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
          nodeId: 'guard-a',
        );
        final engineB = ManifestSyncEngine(
          repository: deviceB.repo,
          storage: deviceB.storage,
          nodeId: 'guard-b',
        );

        // 1. Create notebook with p1 (ink) and p2 (SIDECAR-ONLY: no .ink file,
        //    only a TextPageObject stored in pages/<p2>.json).
        final nb = await deviceA.repo.createNotebook(title: 'STEM Notes');
        final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
        final p2 = await deviceA.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p1.id,
          strokes: <Stroke>[_sampleStroke('stem-p1')],
        );
        await deviceA.repo.savePageSidecar(
          notebookId: nb.id,
          pageId: p2.id,
          data: const PageSidecarData(
            objects: <PageObject>[
              TextPageObject(
                id: 'txt-1',
                x: 40,
                y: 60,
                width: 240,
                height: 80,
                zIndex: 1,
                text: 'Maxwell equations',
              ),
            ],
            outlineTitle: 'Equations',
          ),
        );

        expect((await engineA.syncWith(baseProvider)).hasErrors, isFalse);
        expect((await engineB.syncWith(baseProvider)).hasErrors, isFalse);

        final manifestPath = PageStorageService.relativeManifestPath(nb.id);
        final remoteManifest = NotebookManifest.decodeJson(
          utf8.decode((await baseProvider.downloadFile(manifestPath))!),
        );
        final p2Entry = remoteManifest.pages.singleWhere((e) => e.id == p2.id);
        final p2InkPath = SyncBlobPaths.resolveRemoteInkPath(nb.id, p2Entry);
        final p2SidecarPath = SyncBlobPaths.resolveRemoteSidecarPath(
          nb.id,
          p2Entry,
        );
        expect(await baseProvider.downloadFile(p2InkPath), isNull);
        expect(await baseProvider.downloadFile(p2SidecarPath), isNotNull);

        // 2. Tamper remote manifest to drop p2 while p2's remote sidecar STILL EXISTS.
        final tampered = remoteManifest.copyWith(
          pages: remoteManifest.pages.where((e) => e.id != p2.id).toList(),
          pageOrder: <String>[p1.id],
          revision: (remoteManifest.revision ?? 1) + 1,
        );
        await baseProvider.uploadFile(
          manifestPath,
          Uint8List.fromList(utf8.encode(tampered.encodeJson())),
        );

        // 3. Device B syncs via download-counting wrapper -> MUST preserve p2,
        //    emit remotePageStillExists, and perform ZERO redundant downloads
        //    of p2SidecarPath (already known via remoteFilePaths)!
        final countingProvider = _DownloadCountingProvider(baseProvider);
        final guardReport = await engineB.syncWith(countingProvider);
        expect(guardReport.hasErrors, isFalse);
        expect(
          guardReport.preservedLocalPagesCount,
          1,
          reason:
              'Sidecar-only page whose remote .json still exists MUST NOT be '
              'moved to local Trash.',
        );
        expect(
          (await deviceB.repo.getActivePages(nb.id)).map((pg) => pg.id).toSet(),
          <String>{p1.id, p2.id},
        );
        expect(
          countingProvider.downloadCounts[p2SidecarPath] ?? 0,
          0,
          reason:
              'Anti-trash guard must short-circuit on remoteFilePaths without '
              'downloading the full remote file.',
        );
        expect(
          countingProvider.downloadCounts[p2InkPath] ?? 0,
          0,
          reason:
              'Once sidecar existence is confirmed via remoteFilePaths, no '
              'download probe for .ink is needed.',
        );
      },
    );
  });
}
