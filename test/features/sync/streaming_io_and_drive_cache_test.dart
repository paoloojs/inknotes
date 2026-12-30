// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/google_drive_sync_provider.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/webdav_sync_provider.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_settings_dialog.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Uint8List _deterministicBytes(int length, {int seed = 17}) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = (i * 31 + seed) & 0xFF;
  }
  return out;
}

Future<void> _deleteDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var i = 0; i < 6; i++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (i == 5) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

final class _FakeFilePickerPlatform extends FilePickerPlatform {
  _FakeFilePickerPlatform({required this.saveTargetFile});

  final File saveTargetFile;
  int saveFileCalls = 0;
  int lastSavedBytesLength = -1;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    void Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saveFileCalls++;
    lastSavedBytesLength = bytes.length;
    await saveTargetFile.parent.create(recursive: true);
    await saveTargetFile.writeAsBytes(bytes, flush: true);
    return Uri.file(saveTargetFile.path);
  }
}

/// Spy wrapping [LocalFolderSyncProvider] that asserts large binaries
/// (`source.pdf` and `assets/*`) MUST travel via streaming methods
/// (`uploadFileFromFile` / `downloadFileToFile`) and never via in-RAM
/// `uploadFile` / `downloadFile`.
final class _StreamingOnlySpyProvider
    implements StreamingSyncRemoteProvider, SyncSessionCacheAware {
  _StreamingOnlySpyProvider(this._inner, {this.onBeforeDownloadToFile});

  final LocalFolderSyncProvider _inner;
  final Future<void> Function(String relativePath)? onBeforeDownloadToFile;

  int beginSessionCalls = 0;
  int endSessionCalls = 0;
  final List<String> streamedUploads = <String>[];
  final List<String> streamedDownloads = <String>[];
  final List<String> bufferedUploads = <String>[];
  final List<String> bufferedDownloads = <String>[];

  static bool _isLargeBinaryPath(String path) =>
      path.endsWith('/source.pdf') || path.contains('/assets/');

  @override
  String get providerId => _inner.providerId;

  @override
  void beginSyncSession() {
    beginSessionCalls++;
  }

  @override
  void endSyncSession() {
    endSessionCalls++;
  }

  @override
  Future<SyncConnectionResult> testConnection() => _inner.testConnection();

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) =>
      _inner.listFiles(prefix: prefix);

  @override
  Future<Uint8List?> downloadFile(String relativePath) {
    if (_isLargeBinaryPath(relativePath)) {
      throw StateError(
        'Forbidden in-RAM downloadFile() called on large binary "$relativePath"',
      );
    }
    bufferedDownloads.add(relativePath);
    return _inner.downloadFile(relativePath);
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) {
    if (_isLargeBinaryPath(relativePath)) {
      throw StateError(
        'Forbidden in-RAM uploadFile() called on large binary "$relativePath"',
      );
    }
    bufferedUploads.add(relativePath);
    return _inner.uploadFile(relativePath, bytes);
  }

  @override
  Future<bool> downloadFileToFile(
    String relativePath,
    File destinationFile,
  ) async {
    await onBeforeDownloadToFile?.call(relativePath);
    streamedDownloads.add(relativePath);
    return _inner.downloadFileToFile(relativePath, destinationFile);
  }

  @override
  Future<void> uploadFileFromFile(String relativePath, File sourceFile) {
    streamedUploads.add(relativePath);
    return _inner.uploadFileFromFile(relativePath, sourceFile);
  }

  @override
  Future<void> deleteFile(String relativePath) =>
      _inner.deleteFile(relativePath);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory tempRoot;
  HttpOverrides? previousHttpOverrides;

  setUp(() async {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    tempRoot = await Directory.systemTemp.createTemp('inknotes_step3_test_');
  });

  tearDown(() async {
    HttpOverrides.global = previousHttpOverrides;
    await _deleteDirSafely(tempRoot);
  });

  // ===========================================================================
  // 1. WebDAV Streaming I/O (> 5 MB, cap, mid-stream abort, timeout cleanup)
  // ===========================================================================
  group('1. WebDavSyncProvider streaming I/O', () {
    test('streams > 5 MB uploadFileFromFile and downloadFileToFile cleanly without leftover .part files', () async {
      final stored = <String, Uint8List>{};
      int? observedUploadContentLength;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        final rel = request.uri.path.replaceFirst(RegExp(r'^/dav/'), '');
        if (request.method == 'MKCOL') {
          request.response.statusCode = HttpStatus.created;
          await request.response.close();
          return;
        }
        if (request.method == 'PUT') {
          observedUploadContentLength = request.contentLength;
          final builder = BytesBuilder(copy: false);
          await for (final chunk in request) {
            builder.add(chunk);
          }
          stored[rel] = builder.takeBytes();
          request.response.statusCode = HttpStatus.created;
          await request.response.close();
          return;
        }
        if (request.method == 'GET') {
          final bytes = stored[rel];
          if (bytes == null) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          request.response.statusCode = HttpStatus.ok;
          request.response.contentLength = bytes.length;
          const chunkSize = 256 * 1024;
          for (var off = 0; off < bytes.length; off += chunkSize) {
            final end = (off + chunkSize < bytes.length)
                ? off + chunkSize
                : bytes.length;
            request.response.add(Uint8List.sublistView(bytes, off, end));
            await request.response.flush();
          }
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.methodNotAllowed;
        await request.response.close();
      });

      final provider = WebDavSyncProvider(
        config: WebDavConfig(
          baseUrl: 'http://127.0.0.1:${server.port}/dav',
          remoteRootPath: '',
          allowInsecureHttp: true,
        ),
      );

      const payloadLen = 5 * 1024 * 1024 + 128 * 1024; // 5.125 MiB
      final payload = _deterministicBytes(payloadLen, seed: 42);
      final srcFile = File(p.join(tempRoot.path, 'large_upload.pdf'));
      await srcFile.writeAsBytes(payload, flush: true);

      await provider.uploadFileFromFile('notebooks/nb1/source.pdf', srcFile);
      expect(observedUploadContentLength, payloadLen);
      expect(stored['notebooks/nb1/source.pdf'], equals(payload));

      final destDir = Directory(p.join(tempRoot.path, 'webdav_dl'));
      await destDir.create(recursive: true);
      final destFile = File(p.join(destDir.path, 'downloaded.pdf'));

      final found = await provider.downloadFileToFile(
        'notebooks/nb1/source.pdf',
        destFile,
      );
      expect(found, isTrue);
      expect(await destFile.readAsBytes(), equals(payload));

      final leftovers = destDir
          .listSync()
          .where((e) => e.path.contains('.part'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('enforces maxBinaryResponseBytes and receiveTimeout on downloadFileToFile and cleans up .part files', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        if (request.uri.path.endsWith('/oversized.bin')) {
          request.response.statusCode = HttpStatus.ok;
          // Send 32 KiB without Content-Length (chunked) when cap is 8 KiB.
          for (var i = 0; i < 8; i++) {
            request.response.add(Uint8List(4096));
            await request.response.flush();
          }
          await request.response.close();
          return;
        }
        if (request.uri.path.endsWith('/stall.bin')) {
          request.response.statusCode = HttpStatus.ok;
          request.response.add(Uint8List(1024));
          await request.response.flush();
          // Intentionally stall beyond receiveTimeout.
          await Future<void>.delayed(const Duration(seconds: 2));
          try {
            await request.response.close();
          } on Object {
            // Client already aborted on timeout.
          }
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      final provider = WebDavSyncProvider(
        config: WebDavConfig(
          baseUrl: 'http://127.0.0.1:${server.port}/dav',
          allowInsecureHttp: true,
        ),
        maxBinaryResponseBytes: 8 * 1024,
        receiveTimeout: const Duration(milliseconds: 200),
      );

      final dlDir = Directory(p.join(tempRoot.path, 'err_dl'));
      await dlDir.create(recursive: true);

      final oversizeDest = File(p.join(dlDir.path, 'oversized.bin'));
      await expectLater(
        provider.downloadFileToFile('notebooks/n1/oversized.bin', oversizeDest),
        throwsA(isA<HttpException>()),
      );
      expect(await oversizeDest.exists(), isFalse);
      expect(dlDir.listSync(), isEmpty);

      final stallDest = File(p.join(dlDir.path, 'stall.bin'));
      await expectLater(
        provider.downloadFileToFile('notebooks/n1/stall.bin', stallDest),
        throwsA(isA<TimeoutException>()),
      );
      expect(await stallDest.exists(), isFalse);
      expect(dlDir.listSync(), isEmpty);
    });
  });

  // ===========================================================================
  // 2. ManifestSyncEngine streaming transfer & staging cleanup
  // ===========================================================================
  group('2. ManifestSyncEngine streaming I/O & staging cleanup', () {
    Future<
      ({
        Directory root,
        LocalDatabase db,
        PageStorageService storage,
        LibraryRepository repo,
        ManifestSyncEngine engine,
      })
    >
    createDevice(String name) async {
      final root = Directory(p.join(tempRoot.path, name));
      await root.create(recursive: true);
      final dirs = AppDirectories(overrideRootDir: root);
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      final engine = ManifestSyncEngine(
        repository: repo,
        storage: storage,
        nodeId: 'device-$name',
      );
      addTearDown(db.close);
      return (root: root, db: db, storage: storage, repo: repo, engine: engine);
    }

    test('uploads and downloads source.pdf, assets, and .ink via StreamingSyncRemoteProvider without in-RAM buffering and cleans staging dir', () async {
      final remoteDir = Directory(p.join(tempRoot.path, 'remote'));
      await remoteDir.create(recursive: true);
      final localProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);

      final deviceA = await createDevice('devA');
      final deviceB = await createDevice('devB');

      final nb = await deviceA.repo.createNotebook(title: 'PDF + Assets');
      final page = (await deviceA.repo.getActivePages(nb.id)).single;

      await deviceA.storage.directories.notebookDir(nb.id);
      await deviceA.storage.directories.notebookAssetsDir(nb.id);
      final pdfBytes = _deterministicBytes(600 * 1024, seed: 7);
      final pdfRel = PageStorageService.relativeSourcePdfPath(nb.id);
      final pdfFile = await deviceA.storage.resolveFile(pdfRel);
      await deviceA.storage.writeBytesAtomically(pdfFile, pdfBytes);
      await deviceA.repo.upsertNotebookRecord(
        nb.copyWith(sourcePdfRelPath: pdfRel),
      );

      final assetBytes = _deterministicBytes(120 * 1024, seed: 99);
      final assetRel = PageStorageService.relativeImageAssetPath(
        nb.id,
        'diagram.png',
      );
      final assetFile = await deviceA.storage.resolveFile(assetRel);
      await deviceA.storage.writeBytesAtomically(assetFile, assetBytes);

      await deviceA.repo.savePageInk(
        notebookId: nb.id,
        pageId: page.id,
        strokes: [
          Stroke(
            id: 'st-1',
            style: const StrokeStyle(
              toolType: InkToolType.ballpoint,
              colorArgb: 0xFF112233,
              baseWidth: 2.0,
            ),
            points: const [
              StrokePoint(x: 1, y: 2, pressure: 0.5),
              StrokePoint(x: 20, y: 30, pressure: 0.6),
            ],
          ),
        ],
      );
      await deviceA.repo.savePageSidecar(
        notebookId: nb.id,
        pageId: page.id,
        data: PageSidecarData(
          objects: [
            ImagePageObject(
              id: 'img-1',
              x: 0,
              y: 0,
              width: 100,
              height: 100,
              imageRelPath: assetRel,
            ),
          ],
        ),
      );

      // Device A -> Remote via streaming spy.
      final spyA = _StreamingOnlySpyProvider(localProvider);
      final reportA = await deviceA.engine.syncWith(spyA);
      expect(reportA.hasErrors, isFalse, reason: '${reportA.errors}');
      expect(reportA.uploadedNotebooks, 1);
      expect(spyA.beginSessionCalls, 1);
      expect(spyA.endSessionCalls, 1);
      expect(spyA.streamedUploads, contains(pdfRel));
      expect(spyA.streamedUploads, contains(assetRel));

      // Device B <- Remote via streaming spy.
      final spyB = _StreamingOnlySpyProvider(localProvider);
      final reportB = await deviceB.engine.syncWith(spyB);
      expect(reportB.hasErrors, isFalse, reason: '${reportB.errors}');
      expect(reportB.downloadedNotebooks, 1);
      expect(spyB.beginSessionCalls, 1);
      expect(spyB.endSessionCalls, 1);
      expect(spyB.streamedDownloads, contains(pdfRel));
      expect(spyB.streamedDownloads, contains(assetRel));
      expect(
        spyB.streamedDownloads.any(
          (path) =>
              path.startsWith('notebooks/${nb.id}/pages/${page.id}') &&
              path.endsWith('.ink'),
        ),
        isTrue,
      );

      final bPdfFile = await deviceB.storage.resolveFile(pdfRel);
      final bAssetFile = await deviceB.storage.resolveFile(assetRel);
      expect(await bPdfFile.readAsBytes(), equals(pdfBytes));
      expect(await bAssetFile.readAsBytes(), equals(assetBytes));

      final stagingBase = Directory(p.join(deviceB.root.path, '.sync_staging'));
      if (await stagingBase.exists()) {
        expect(stagingBase.listSync(), isEmpty);
      }
    });

    test('cleans up staging directory and commits zero partial files on SHA-256 mismatch or mid-download cancellation', () async {
      final remoteDir = Directory(p.join(tempRoot.path, 'remote_fail'));
      await remoteDir.create(recursive: true);
      final localProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);

      final deviceA = await createDevice('devA2');
      final nb = await deviceA.repo.createNotebook(title: 'Integrity Test');
      await deviceA.storage.directories.notebookDir(nb.id);
      await deviceA.storage.directories.notebookAssetsDir(nb.id);
      final pdfBytes = _deterministicBytes(64 * 1024, seed: 5);
      final pdfRel = PageStorageService.relativeSourcePdfPath(nb.id);
      await deviceA.storage.writeBytesAtomically(
        await deviceA.storage.resolveFile(pdfRel),
        pdfBytes,
      );
      await deviceA.repo.upsertNotebookRecord(
        nb.copyWith(sourcePdfRelPath: pdfRel),
      );
      final assetRel = PageStorageService.relativeImageAssetPath(
        nb.id,
        'a.png',
      );
      await deviceA.storage.writeBytesAtomically(
        await deviceA.storage.resolveFile(assetRel),
        _deterministicBytes(16 * 1024, seed: 9),
      );

      final uploadReport = await deviceA.engine.syncWith(localProvider);
      expect(uploadReport.hasErrors, isFalse);

      // Case A: Cancellation mid-download (on asset download after PDF staged).
      final deviceCancel = await createDevice('devCancel');
      final token = SyncCancellationToken();
      final cancelSpy = _StreamingOnlySpyProvider(
        localProvider,
        onBeforeDownloadToFile: (relPath) async {
          if (relPath == assetRel) {
            token.cancel();
          }
        },
      );
      final cancelReport = await deviceCancel.engine.syncWith(
        cancelSpy,
        cancellationToken: token,
      );
      expect(cancelReport.cancelled, isTrue);
      expect(await deviceCancel.repo.getAllActiveNotebooks(), isEmpty);
      expect(
        await (await deviceCancel.storage.resolveFile(pdfRel)).exists(),
        isFalse,
      );
      final cancelStaging = Directory(
        p.join(deviceCancel.root.path, '.sync_staging'),
      );
      if (await cancelStaging.exists()) {
        expect(cancelStaging.listSync(), isEmpty);
      }

      // Case B: Tamper remote source.pdf -> SHA-256 mismatch.
      final remotePdfFile = File(p.join(remoteDir.path, pdfRel));
      final tampered = Uint8List.fromList(pdfBytes);
      tampered[0] ^= 0xFF;
      await remotePdfFile.writeAsBytes(tampered, flush: true);

      final deviceTamper = await createDevice('devTamper');
      final tamperReport = await deviceTamper.engine.syncWith(
        _StreamingOnlySpyProvider(localProvider),
      );
      expect(tamperReport.hasErrors, isTrue);
      expect(await deviceTamper.repo.getAllActiveNotebooks(), isEmpty);
      expect(
        await (await deviceTamper.storage.resolveFile(pdfRel)).exists(),
        isFalse,
      );
      final tamperStaging = Directory(
        p.join(deviceTamper.root.path, '.sync_staging'),
      );
      if (await tamperStaging.exists()) {
        expect(tamperStaging.listSync(), isEmpty);
      }
    });
  });

  // ===========================================================================
  // 3. GoogleDriveSyncProvider session cache & streaming (> 5 MB + retries)
  // ===========================================================================
  group('3. GoogleDriveSyncProvider session cache & streaming', () {
    test('session cache eliminates N query lookups, recovers on 404 stale ID, invalidates on delete, and keeps CAS live', () async {
      final filesById = <String, ({String path, Uint8List bytes, String md5})>{
        'id-1': (
          path: 'notebooks/nb-1/manifest.json',
          bytes: Uint8List.fromList(utf8.encode('{"v":1}')),
          md5: 'etag-1',
        ),
        'id-2': (
          path: 'notebooks/nb-1/pages/p1.ink',
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          md5: 'etag-2',
        ),
        'id-stale': (
          path: 'notebooks/nb-1/pages/p2.ink',
          bytes: Uint8List.fromList([9, 9]),
          md5: 'etag-3',
        ),
      };
      var lookupQueryCalls = 0;
      var listAllCalls = 0;
      var nextIdSeq = 100;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        final path = request.uri.path;
        final qp = request.uri.queryParameters;
        final q = qp['q'];
        final alt = qp['alt'];

        if (request.method == 'GET' && path == '/drive/v3/files') {
          if (q != null && q.contains('inknotesPath')) {
            lookupQueryCalls++;
            final matched = <Map<String, Object?>>[];
            for (final e in filesById.entries) {
              if (q.contains("'${e.value.path}'")) {
                matched.add({
                  'id': e.key,
                  'name': e.value.path,
                  'appProperties': {'inknotesPath': e.value.path},
                  'createdTime': '2026-01-01T00:00:00.000Z',
                  'md5Checksum': e.value.md5,
                });
              }
            }
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'files': matched}));
            await request.response.close();
            return;
          }
          listAllCalls++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'files': [
                  for (final e in filesById.entries)
                    {
                      'id': e.key,
                      'name': e.value.path,
                      'size': '${e.value.bytes.length}',
                      'modifiedTime': '2026-01-01T00:00:00.000Z',
                      'md5Checksum': e.value.md5,
                      'appProperties': {'inknotesPath': e.value.path},
                    },
                ],
              }),
            );
          await request.response.close();
          return;
        }

        if (request.method == 'GET' &&
            path.startsWith('/drive/v3/files/') &&
            alt == 'media') {
          final id = path.split('/').last;
          final entry = filesById[id];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(HttpHeaders.etagHeader, '"${entry.md5}"')
            ..add(entry.bytes);
          await request.response.close();
          return;
        }

        if ((request.method == 'POST' || request.method == 'PATCH') &&
            path.startsWith('/upload/drive/v3/files')) {
          final bodyBuilder = BytesBuilder(copy: false);
          await for (final c in request) {
            bodyBuilder.add(c);
          }
          final rawBody = bodyBuilder.takeBytes();
          final contentStr = latin1.decode(rawBody);
          // Parse JSON metadata block out of multipart body.
          final jsonMatch = RegExp(r'\{[^\r\n]+\}').firstMatch(contentStr);
          final meta = jsonDecode(jsonMatch!.group(0)!) as Map<String, Object?>;
          final relPath = meta['name']! as String;
          final marker = '\r\nContent-Type: application/octet-stream\r\n\r\n';
          final idx = contentStr.indexOf(marker);
          final endIdx = contentStr.lastIndexOf('\r\n--');
          final payloadBytes = rawBody.sublist(idx + marker.length, endIdx);

          if (request.method == 'PATCH') {
            final id = path.split('/').last;
            if (!filesById.containsKey(id)) {
              request.response.statusCode = HttpStatus.notFound;
              await request.response.close();
              return;
            }
            filesById[id] = (
              path: relPath,
              bytes: payloadBytes,
              md5: 'etag-${nextIdSeq++}',
            );
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'id': id}));
            await request.response.close();
            return;
          }

          final newId = 'id-${nextIdSeq++}';
          filesById[newId] = (
            path: relPath,
            bytes: payloadBytes,
            md5: 'etag-$nextIdSeq',
          );
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'id': newId}));
          await request.response.close();
          return;
        }

        if (request.method == 'DELETE' && path.startsWith('/drive/v3/files/')) {
          final id = path.split('/').last;
          filesById.remove(id);
          request.response.statusCode = HttpStatus.noContent;
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      final baseUrl = 'http://127.0.0.1:${server.port}';
      final provider = GoogleDriveSyncProvider(
        config: GoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          apiBaseUrl: '$baseUrl/drive/v3',
          uploadBaseUrl: '$baseUrl/upload/drive/v3',
          allowInsecureHttp: true,
        ),
        tokens: GoogleDriveTokens(
          accessToken: 'tok-test',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        delayFn: (_) async {},
      );

      provider.beginSyncSession();
      final listed = await provider.listFiles();
      expect(listed, hasLength(3));
      expect(listAllCalls, 1);
      expect(lookupQueryCalls, 0);

      // N downloads + upload + delete on cached paths -> ZERO lookup queries!
      expect(
        await provider.downloadFile('notebooks/nb-1/manifest.json'),
        isNotNull,
      );
      expect(
        await provider.downloadFile('notebooks/nb-1/pages/p1.ink'),
        equals(Uint8List.fromList([1, 2, 3, 4])),
      );
      await provider.uploadFile(
        'notebooks/nb-1/pages/p1.ink',
        Uint8List.fromList([5, 6, 7]),
      );
      expect(
        await provider.downloadFile('notebooks/nb-1/pages/p1.ink'),
        equals(Uint8List.fromList([5, 6, 7])),
      );
      await provider.deleteFile('notebooks/nb-1/pages/p1.ink');
      expect(lookupQueryCalls, 0);

      // After deleteFile, entry is invalidated -> download triggers live lookup.
      expect(
        await provider.downloadFile('notebooks/nb-1/pages/p1.ink'),
        isNull,
      );
      expect(lookupQueryCalls, 1);

      // Stale cached ID replaced remotely with a new ID -> 404 invalidates & retries!
      filesById.remove('id-stale');
      filesById['id-fresh'] = (
        path: 'notebooks/nb-1/pages/p2.ink',
        bytes: Uint8List.fromList([42, 43, 44]),
        md5: 'etag-fresh',
      );
      final recovered = await provider.downloadFile(
        'notebooks/nb-1/pages/p2.ink',
      );
      expect(recovered, equals(Uint8List.fromList([42, 43, 44])));
      expect(lookupQueryCalls, 2);

      // Subsequent download of p2.ink uses the refreshed cached 'id-fresh' (no extra lookup).
      final cachedAgain = await provider.downloadFile(
        'notebooks/nb-1/pages/p2.ink',
      );
      expect(cachedAgain, equals(Uint8List.fromList([42, 43, 44])));
      expect(lookupQueryCalls, 2);

      // CAS operations MUST bypass session cache and do live lookups.
      final casObj = await provider.downloadFileWithEtag(
        'notebooks/nb-1/manifest.json',
      );
      expect(casObj, isNotNull);
      expect(lookupQueryCalls, 3);

      final casUpdated = await provider.uploadFileIfMatch(
        'notebooks/nb-1/manifest.json',
        Uint8List.fromList(utf8.encode('{"v":2}')),
        ifMatchEtag: casObj!.etag,
      );
      expect(casUpdated, isTrue);
      expect(lookupQueryCalls, 4);

      provider.endSyncSession();
    });

    test('uploadFileFromFile (> 5 MB) streams 2 MiB chunks via resumable protocol with 308/429/503/401 retries and downloadFileToFile streams back with retries & cap', () async {
      const expectedAccessTokenAfterRefresh = 'tok-refreshed';
      var refreshCalls = 0;

      final storedById = <String, Uint8List>{};
      final sessionBuffers = <String, BytesBuilder>{};
      final observedChunkRanges = <String>[];
      var initAttempts = 0;
      var chunk2Attempts = 0;
      var downloadAttempts = 0;
      var lookupQueries = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        final path = request.uri.path;
        final qp = request.uri.queryParameters;
        final auth = request.headers.value(HttpHeaders.authorizationHeader);

        if (request.method == 'POST' && path == '/oauth/token') {
          await request.drain<void>();
          refreshCalls++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'access_token': expectedAccessTokenAfterRefresh,
                'expires_in': 3600,
                'token_type': 'Bearer',
              }),
            );
          await request.response.close();
          return;
        }

        if (request.method == 'GET' && path == '/drive/v3/files') {
          if (qp['q']?.contains('inknotesPath') ?? false) {
            lookupQueries++;
          }
          final files = <Map<String, Object?>>[
            if (storedById.containsKey('file-big-1'))
              {
                'id': 'file-big-1',
                'name': 'notebooks/nb-big/source.pdf',
                'size': '${storedById['file-big-1']!.length}',
                'createdTime': '2026-01-01T00:00:00.000Z',
                'appProperties': {
                  'inknotesPath': 'notebooks/nb-big/source.pdf',
                },
              },
          ];
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'files': files}));
          await request.response.close();
          return;
        }

        // Initiate resumable upload.
        if (request.method == 'POST' &&
            path == '/upload/drive/v3/files' &&
            qp['uploadType'] == 'resumable') {
          await request.drain<void>();
          initAttempts++;
          if (initAttempts == 1) {
            request.response
              ..statusCode = 429
              ..headers.set(HttpHeaders.retryAfterHeader, '0');
            await request.response.close();
            return;
          }
          sessionBuffers['sess-1'] = BytesBuilder(copy: false);
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${server.port}/upload/drive/v3/files'
              '?uploadType=resumable&upload_id=sess-1',
            );
          await request.response.close();
          return;
        }

        // Resumable PUT chunk.
        if (request.method == 'PUT' &&
            path == '/upload/drive/v3/files' &&
            qp['upload_id'] == 'sess-1') {
          final chunkBuilder = BytesBuilder(copy: false);
          await for (final c in request) {
            chunkBuilder.add(c);
          }
          final chunkBytes = chunkBuilder.takeBytes();
          final rangeHeader =
              request.headers.value(HttpHeaders.contentRangeHeader) ?? '';
          final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
              .firstMatch(rangeHeader)!;
          final start = int.parse(match.group(1)!);
          final end = int.parse(match.group(2)!);
          final total = int.parse(match.group(3)!);

          // Inject transient 401 -> 503 on second chunk.
          if (start > 0 && end + 1 < total) {
            chunk2Attempts++;
            if (chunk2Attempts == 1 && auth == 'Bearer tok-initial') {
              request.response.statusCode = HttpStatus.unauthorized;
              await request.response.close();
              return;
            }
            if (chunk2Attempts == 2) {
              request.response.statusCode = HttpStatus.serviceUnavailable;
              await request.response.close();
              return;
            }
          }

          observedChunkRanges.add(rangeHeader);
          sessionBuffers['sess-1']!.add(chunkBytes);

          if (end + 1 < total) {
            request.response
              ..statusCode = 308
              ..headers.set(HttpHeaders.rangeHeader, 'bytes=0-$end');
            await request.response.close();
            return;
          }

          storedById['file-big-1'] = sessionBuffers['sess-1']!.takeBytes();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'id': 'file-big-1'}));
          await request.response.close();
          return;
        }

        // Streaming media download.
        if (request.method == 'GET' &&
            path == '/drive/v3/files/file-big-1' &&
            qp['alt'] == 'media') {
          downloadAttempts++;
          if (downloadAttempts == 1) {
            request.response
              ..statusCode = HttpStatus.forbidden
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'error': {
                    'errors': [
                      {'reason': 'rateLimitExceeded'},
                    ],
                  },
                }),
              );
            await request.response.close();
            return;
          }
          final data = storedById['file-big-1']!;
          request.response.statusCode = HttpStatus.ok;
          request.response.contentLength = data.length;
          request.response.add(data);
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      final baseUrl = 'http://127.0.0.1:${server.port}';
      final oauth = GoogleDriveOAuthClient(
        clientId: 'test-client',
        tokenEndpoint: Uri.parse('$baseUrl/oauth/token'),
        tokenRetryDelay: Duration.zero,
      );
      final provider = GoogleDriveSyncProvider(
        config: GoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          apiBaseUrl: '$baseUrl/drive/v3',
          uploadBaseUrl: '$baseUrl/upload/drive/v3',
          allowInsecureHttp: true,
        ),
        tokens: GoogleDriveTokens(
          accessToken: 'tok-initial',
          refreshToken: 'rt-1',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        oauthClient: oauth,
        delayFn: (_) async {},
      );

      // 5.2 MiB payload (> 5 MiB default threshold, split into 2+2+1.2 MiB chunks).
      const payloadLen = 5 * 1024 * 1024 + 200 * 1024;
      final payload = _deterministicBytes(payloadLen, seed: 123);
      final srcFile = File(p.join(tempRoot.path, 'big_drive.pdf'));
      await srcFile.writeAsBytes(payload, flush: true);

      await provider.uploadFileFromFile('notebooks/nb-big/source.pdf', srcFile);

      expect(refreshCalls, 1);
      expect(initAttempts, 2);
      expect(observedChunkRanges, hasLength(3));
      expect(storedById['file-big-1'], equals(payload));

      // Download directly to disk: MUST reuse cached 'file-big-1' (no new lookup query!)
      final lookupBeforeDownload = lookupQueries;
      final dlDir = Directory(p.join(tempRoot.path, 'drive_dl'));
      await dlDir.create(recursive: true);
      final dlFile = File(p.join(dlDir.path, 'source.pdf'));
      final ok = await provider.downloadFileToFile(
        'notebooks/nb-big/source.pdf',
        dlFile,
      );
      expect(ok, isTrue);
      expect(lookupQueries, lookupBeforeDownload);
      expect(downloadAttempts, 2);
      expect(await dlFile.readAsBytes(), equals(payload));
      expect(dlDir.listSync().where((e) => e.path.contains('.part')), isEmpty);

      // Verify download cap enforcement cleans up .part files.
      final cappedProvider = GoogleDriveSyncProvider(
        config: GoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          apiBaseUrl: '$baseUrl/drive/v3',
          uploadBaseUrl: '$baseUrl/upload/drive/v3',
          allowInsecureHttp: true,
        ),
        tokens: GoogleDriveTokens(
          accessToken: expectedAccessTokenAfterRefresh,
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        ),
        maxBinaryResponseBytes: 1024 * 1024, // 1 MiB cap vs 5.2 MiB file
        delayFn: (_) async {},
      );
      final cappedDir = Directory(p.join(tempRoot.path, 'drive_cap_dl'));
      await cappedDir.create(recursive: true);
      final cappedDest = File(p.join(cappedDir.path, 'capped.pdf'));
      await expectLater(
        cappedProvider.downloadFileToFile(
          'notebooks/nb-big/source.pdf',
          cappedDest,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await cappedDest.exists(), isFalse);
      expect(cappedDir.listSync(), isEmpty);
    });
  });

  // ===========================================================================
  // 4. SyncSettingsDialog desktop .inkpack export (no RAM archive buffering)
  // ===========================================================================
  group('4. SyncSettingsDialog desktop .inkpack export', () {
    testWidgets(
      'writes directly via exportFullLibraryToInkpack without passing archive bytes to FilePicker.saveFile',
      (tester) async {
        final dirs = AppDirectories(overrideRootDir: tempRoot);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        await tester.runAsync(() async {
          final nb = await repo.createNotebook(title: 'Big Export Notebook');
          final pg = (await repo.getActivePages(nb.id)).single;
          await repo.savePageInk(
            notebookId: nb.id,
            pageId: pg.id,
            strokes: [
              Stroke(
                id: 's-1',
                style: const StrokeStyle(
                  toolType: InkToolType.ballpoint,
                  colorArgb: 0xFF000000,
                  baseWidth: 2.0,
                ),
                points: const [
                  StrokePoint(x: 10, y: 10, pressure: 0.5),
                  StrokePoint(x: 100, y: 100, pressure: 0.7),
                ],
              ),
            ],
          );
        });

        final destFile = File(p.join(tempRoot.path, 'desktop_backup.inkpack'));
        final prevPicker = FilePickerPlatform.instance;
        final fakePicker = _FakeFilePickerPlatform(saveTargetFile: destFile);
        FilePickerPlatform.instance = fakePicker;
        addTearDown(() {
          FilePickerPlatform.instance = prevPicker;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              localDatabaseProvider.overrideWithValue(db),
              pageStorageServiceProvider.overrideWithValue(storage),
              libraryRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const Scaffold(body: SyncSettingsDialog()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SyncSettingsDialog)),
        )!;
        final exportBtn = find.text(l10n.syncExportLibraryButton);
        await tester.ensureVisible(exportBtn);
        await tester.tap(exportBtn);

        for (var i = 0; i < 120; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          final fileReady = await tester.runAsync(
            () async =>
                fakePicker.saveFileCalls > 0 &&
                await destFile.exists() &&
                await destFile.length() > 0,
          );
          final settledUi = find
              .byType(CircularProgressIndicator)
              .evaluate()
              .isEmpty;
          if (fileReady == true && settledUi) break;
        }
        await tester.pump();

        expect(fakePicker.saveFileCalls, 1);
        expect(
          fakePicker.lastSavedBytesLength,
          0,
          reason: 'Desktop export must NOT pass full archive bytes via buildFullLibraryInkpackBytes() to FilePicker.saveFile',
        );

        final inspection = await tester.runAsync(() async {
          final svc = InkpackService(repository: repo, storage: storage);
          return svc.inspectInkpack(archiveFilePath: destFile.path);
        });
        expect(inspection!.notebookCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(db.close);
      },
    );
  });
}
