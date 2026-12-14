import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/sync/data/webdav_sync_provider.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_settings_dialog.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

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

Stroke _sampleStroke(
  String id, {
  double x0 = 12.0,
  double y0 = 24.0,
  int colorArgb = 0xFF1A1D24,
  double baseWidth = 2.6,
}) {
  return Stroke(
    id: id,
    zIndex: 1,
    style: StrokeStyle(
      toolType: InkToolType.fountainPen,
      colorArgb: colorArgb,
      baseWidth: baseWidth,
      opacity: 0.95,
      smoothing: 0.50,
      streamline: 0.0,
      pressureSensitivity: 0.72,
      simulatePressure: true,
      colorFollowsTheme: false,
      lineType: StrokeLineType.solid,
      isUniformShape: false,
    ),
    points: <StrokePoint>[
      StrokePoint(x: x0, y: y0, pressure: 0.45, tiltX: 0.1, tiltY: -0.1),
      StrokePoint(
        x: x0 + 36.0,
        y: y0 + 18.0,
        pressure: 0.75,
        tiltX: 0.12,
        tiltY: -0.05,
      ),
      StrokePoint(
        x: x0 + 84.0,
        y: y0 + 10.0,
        pressure: 0.60,
        tiltX: 0.04,
        tiltY: 0.0,
      ),
    ],
  );
}

final class _TestLibrary {
  _TestLibrary._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.repo,
    required this.inkpack,
    required this.syncEngine,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;
  final InkpackService inkpack;
  final ManifestSyncEngine syncEngine;

  static Future<_TestLibrary> create(String prefix) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final repo = LibraryRepository(database: db, storage: storage);
    final inkpack = InkpackService(repository: repo, storage: storage);
    final syncEngine = ManifestSyncEngine(repository: repo, storage: storage);
    return _TestLibrary._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      repo: repo,
      inkpack: inkpack,
      syncEngine: syncEngine,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

/// Minimal in-memory WebDAV server over loopback `dart:io` [HttpServer]
/// supporting Basic Auth, `PROPFIND` (`Depth: 0`, `1`, `infinity`), `MKCOL`,
/// `PUT`, `GET`, and `DELETE`.
final class _InMemoryWebDavServer {
  _InMemoryWebDavServer._({
    required this.server,
    required this.username,
    required this.password,
  });

  final HttpServer server;
  final String username;
  final String password;

  final Set<String> _collections = <String>{'dav'};
  final Map<String, ({Uint8List bytes, DateTime modifiedAt})> _files =
      <String, ({Uint8List bytes, DateTime modifiedAt})>{};

  String get baseUrl => 'http://127.0.0.1:${server.port}/dav';

  static Future<_InMemoryWebDavServer> start({
    required String username,
    required String password,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = _InMemoryWebDavServer._(
      server: server,
      username: username,
      password: password,
    );
    server.listen(instance._handleRequest);
    return instance;
  }

  Future<void> close() => server.close(force: true);

  String _normalizeKey(Uri uri) =>
      uri.pathSegments.where((s) => s.isNotEmpty).join('/');

  bool _isAuthorized(HttpRequest req) {
    final header = req.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.startsWith('Basic ')) {
      return false;
    }
    final expected = base64Encode(utf8.encode('$username:$password'));
    return header.substring('Basic '.length).trim() == expected;
  }

  Future<Uint8List> _readBody(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  void _ensureParentCollections(String key) {
    final segments = key.split('/');
    for (var i = 1; i < segments.length; i++) {
      _collections.add(segments.sublist(0, i).join('/'));
    }
  }

  static String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _encodeHref(String key, {required bool isCollection}) {
    if (key.isEmpty) return '/';
    final encoded = key.split('/').map(Uri.encodeComponent).join('/');
    return '/$encoded${isCollection ? '/' : ''}';
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    try {
      if (!_isAuthorized(req)) {
        res.statusCode = HttpStatus.unauthorized;
        res.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Basic realm="InkNotesTest"',
        );
        await res.close();
        return;
      }

      final key = _normalizeKey(req.uri);
      switch (req.method.toUpperCase()) {
        case 'MKCOL':
          if (_collections.contains(key)) {
            res.statusCode = HttpStatus.methodNotAllowed;
          } else {
            _ensureParentCollections(key);
            _collections.add(key);
            res.statusCode = HttpStatus.created;
          }
          await res.close();
          return;

        case 'PUT':
          final bytes = await _readBody(req);
          _ensureParentCollections(key);
          _files[key] = (bytes: bytes, modifiedAt: DateTime.now().toUtc());
          res.statusCode = HttpStatus.created;
          await res.close();
          return;

        case 'GET':
          final entry = _files[key];
          if (entry == null) {
            res.statusCode = HttpStatus.notFound;
          } else {
            res.statusCode = HttpStatus.ok;
            res.headers.contentType = ContentType.binary;
            res.contentLength = entry.bytes.length;
            res.add(entry.bytes);
          }
          await res.close();
          return;

        case 'DELETE':
          final removedFile = _files.remove(key) != null;
          final removedCol = _collections.remove(key);
          res.statusCode =
              (removedFile || removedCol) ? HttpStatus.noContent : HttpStatus.notFound;
          await res.close();
          return;

        case 'PROPFIND':
          await _readBody(req);
          final depth = (req.headers.value('Depth') ?? 'infinity').toLowerCase();
          final hasCollection = _collections.contains(key);
          final hasFile = _files.containsKey(key);
          final prefix = key.isEmpty ? '' : '$key/';
          final hasDescendants = _files.keys.any((k) => k.startsWith(prefix)) ||
              _collections.any((c) => c != key && c.startsWith(prefix));

          if (!hasCollection && !hasFile && !hasDescendants) {
            res.statusCode = HttpStatus.notFound;
            await res.close();
            return;
          }

          final buf = StringBuffer()
            ..write('<?xml version="1.0" encoding="utf-8"?>')
            ..write('<D:multistatus xmlns:D="DAV:">');

          if (hasCollection || hasDescendants) {
            buf
              ..write('<D:response>')
              ..write('<D:href>${_escapeXml(_encodeHref(key, isCollection: true))}</D:href>')
              ..write('<D:propstat><D:status>HTTP/1.1 200 OK</D:status>')
              ..write('<D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop>')
              ..write('</D:propstat></D:response>');
          }

          if (depth != '0') {
            final depthOneOnly = depth == '1';
            for (final col in _collections) {
              if (col == key || !col.startsWith(prefix)) continue;
              final remainder = col.substring(prefix.length);
              if (depthOneOnly && remainder.contains('/')) continue;
              buf
                ..write('<D:response>')
                ..write('<D:href>${_escapeXml(_encodeHref(col, isCollection: true))}</D:href>')
                ..write('<D:propstat><D:status>HTTP/1.1 200 OK</D:status>')
                ..write('<D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop>')
                ..write('</D:propstat></D:response>');
            }

            for (final entry in _files.entries) {
              final fileKey = entry.key;
              if (!fileKey.startsWith(prefix)) continue;
              final remainder = fileKey.substring(prefix.length);
              if (depthOneOnly && remainder.contains('/')) continue;
              final size = entry.value.bytes.length;
              final lastMod = HttpDate.format(entry.value.modifiedAt);
              final etag = '"${computeSha256Hex(entry.value.bytes).substring(0, 12)}"';
              buf
                ..write('<D:response>')
                ..write('<D:href>${_escapeXml(_encodeHref(fileKey, isCollection: false))}</D:href>')
                ..write('<D:propstat><D:status>HTTP/1.1 200 OK</D:status>')
                ..write('<D:prop>')
                ..write('<D:resourcetype/>')
                ..write('<D:getcontentlength>$size</D:getcontentlength>')
                ..write('<D:getlastmodified>${_escapeXml(lastMod)}</D:getlastmodified>')
                ..write('<D:getetag>${_escapeXml(etag)}</D:getetag>')
                ..write('</D:prop></D:propstat></D:response>');
            }
          }

          buf.write('</D:multistatus>');
          final xmlBytes = utf8.encode(buf.toString());
          res.statusCode = 207;
          res.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/xml; charset=utf-8',
          );
          res.contentLength = xmlBytes.length;
          res.add(xmlBytes);
          await res.close();
          return;

        default:
          res.statusCode = HttpStatus.methodNotAllowed;
          await res.close();
      }
    } catch (_) {
      res.statusCode = HttpStatus.internalServerError;
      await res.close();
    }
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Group 1: .inkpack Portable Archive (InkpackService)', () {
    test(
      '1. single-notebook export & import round-trips strokes, sidecar objects, sanitized image asset, source.pdf, and folder breadcrumb without library.sqlite',
      () async {
        final sourceLib = await _TestLibrary.create('ink_notes_m18_src_');
        final targetLib = await _TestLibrary.create('ink_notes_m18_dst_');
        final workDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_work_',
        );
        addTearDown(() async {
          await sourceLib.dispose();
          await targetLib.dispose();
          await _deleteTempDirSafely(workDir);
        });

        // Create nested folder hierarchy: STEM -> Thermodynamics.
        final rootFolder = await sourceLib.repo.createFolder(name: 'STEM');
        final subFolder = await sourceLib.repo.createFolder(
          name: 'Thermodynamics',
          parentId: rootFolder.id,
        );

        final nb = await sourceLib.repo.createNotebook(
          title: 'Lecture 01',
          folderId: subFolder.id,
        );
        final pages = await sourceLib.repo.getActivePages(nb.id);
        final page1 = pages.single;

        // Save vector stroke.
        final originalStroke = _sampleStroke(
          'stroke-thermo-1',
          x0: 42.0,
          y0: 88.0,
          colorArgb: 0xFF2563EB,
          baseWidth: 3.2,
        );
        await sourceLib.repo.savePageInk(
          notebookId: nb.id,
          pageId: page1.id,
          strokes: <Stroke>[originalStroke],
        );

        // Copy image asset and source.pdf into the notebook.
        final rawImageBytes = Uint8List.fromList(<int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x01, 0x02, 0x03, 0x04, 0xAA, 0xBB, 0xCC, 0xDD,
        ]);
        final srcImageFile = File(p.join(workDir.path, 'diagram.png'));
        await srcImageFile.writeAsBytes(rawImageBytes, flush: true);
        final copiedImgRelPath = await sourceLib.repo.copyImageForNotebook(
          notebookId: nb.id,
          sourceImagePath: srcImageFile.path,
        );

        final rawPdfBytes = Uint8List.fromList(
          utf8.encode('%PDF-1.4\n%InkNotes M18 sample PDF payload\n%%EOF\n'),
        );
        final srcPdfFile = File(p.join(workDir.path, 'slides.pdf'));
        await srcPdfFile.writeAsBytes(rawPdfBytes, flush: true);
        await sourceLib.repo.copyPdfForNotebook(
          notebookId: nb.id,
          sourcePdfPath: srcPdfFile.path,
        );

        // Save sidecar with TextPageObject and ImagePageObject (including local fallbackAbsPath to verify sanitization).
        await sourceLib.repo.savePageSidecar(
          notebookId: nb.id,
          pageId: page1.id,
          data: PageSidecarData(
            outlineTitle: 'First Law',
            objects: <PageObject>[
              const TextPageObject(
                id: 'txt-1',
                x: 20,
                y: 30,
                width: 240,
                height: 60,
                text: 'dU = dQ - dW',
                fontSize: 18.0,
                isBold: true,
              ),
              ImagePageObject(
                id: 'img-1',
                x: 50,
                y: 120,
                width: 200,
                height: 150,
                imageRelPath: copiedImgRelPath,
                fallbackAbsPath: srcImageFile.path,
              ),
            ],
          ),
        );

        // Export single notebook to .inkpack file.
        final archivePath = p.join(workDir.path, 'lecture_01.inkpack');
        final exportResult = await sourceLib.inkpack.exportNotebookToInkpack(
          notebookId: nb.id,
          destinationFilePath: archivePath,
        );
        expect(exportResult.notebookCount, 1);
        expect(exportResult.pageCount, 1);
        expect(exportResult.totalBytes, greaterThan(0));
        expect(await File(archivePath).exists(), isTrue);

        // Verify library.sqlite is NOT present anywhere inside the ZIP archive.
        final archiveBytes = await File(archivePath).readAsBytes();
        final decodedZip = ZipDecoder().decodeBytes(archiveBytes);
        for (final entry in decodedZip.files) {
          expect(
            entry.name.toLowerCase().contains('.sqlite'),
            isFalse,
            reason: '.inkpack must never embed SQLite files: ${entry.name}',
          );
        }

        // Import into a brand-new isolated library.
        final importResult = await targetLib.inkpack.importInkpack(
          archiveFilePath: archivePath,
        );
        expect(importResult.importedNotebooks.length, 1);
        expect(importResult.importedPagesCount, 1);
        expect(importResult.renamedDueToCollisionCount, 0);

        final importedNb = importResult.importedNotebooks.single;
        expect(importedNb.title, 'Lecture 01');
        expect(importedNb.sourcePdfRelPath, isNotNull);

        // Verify folder breadcrumb recreation: STEM -> Thermodynamics.
        final breadcrumb = await targetLib.repo.getFolderBreadcrumb(
          importedNb.folderId,
        );
        expect(breadcrumb.map((f) => f.name).toList(), <String>[
          'STEM',
          'Thermodynamics',
        ]);

        // Verify lossless stroke round-trip.
        final importedPages = await targetLib.repo.getActivePages(importedNb.id);
        expect(importedPages.length, 1);
        final importedStrokes = await targetLib.repo.loadPageInk(
          importedPages.single,
        );
        expect(importedStrokes.length, 1);
        final roundTrippedStroke = importedStrokes.single;
        expect(roundTrippedStroke.id, originalStroke.id);
        expect(roundTrippedStroke.style.colorArgb, originalStroke.style.colorArgb);
        expect(
          roundTrippedStroke.style.baseWidth,
          closeTo(originalStroke.style.baseWidth, 1e-4),
        );
        expect(roundTrippedStroke.points.length, originalStroke.points.length);
        for (var i = 0; i < originalStroke.points.length; i++) {
          expect(
            roundTrippedStroke.points[i].x,
            closeTo(originalStroke.points[i].x, 1e-3),
          );
          expect(
            roundTrippedStroke.points[i].y,
            closeTo(originalStroke.points[i].y, 1e-3),
          );
          expect(
            roundTrippedStroke.points[i].pressure,
            closeTo(originalStroke.points[i].pressure, 1e-3),
          );
        }

        // Verify sidecar objects, stripped fallbackAbsPath, rewritten imageRelPath, and exact asset bytes.
        final importedSidecar = await targetLib.repo.loadPageSidecar(
          notebookId: importedNb.id,
          pageId: importedPages.single.id,
        );
        expect(importedSidecar.outlineTitle, 'First Law');
        final importedText = importedSidecar.objects
            .whereType<TextPageObject>()
            .single;
        expect(importedText.text, 'dU = dQ - dW');
        expect(importedText.isBold, isTrue);

        final importedImage = importedSidecar.objects
            .whereType<ImagePageObject>()
            .single;
        expect(importedImage.fallbackAbsPath, isNull);
        expect(
          importedImage.imageRelPath.startsWith('notebooks/${importedNb.id}/assets/'),
          isTrue,
        );
        final resolvedImg = await targetLib.storage.resolveImageFile(
          importedImage,
        );
        expect(resolvedImg, isNotNull);
        expect(await resolvedImg!.readAsBytes(), orderedEquals(rawImageBytes));

        // Verify source.pdf bytes round-tripped cleanly.
        final resolvedPdf = await targetLib.storage.resolveFile(
          importedNb.sourcePdfRelPath!,
        );
        expect(await resolvedPdf.exists(), isTrue);
        expect(await resolvedPdf.readAsBytes(), orderedEquals(rawPdfBytes));
      },
    );

    test(
      '2. full-library export & non-destructive ID-collision import back into the SAME library preserves original and suffixes copy',
      () async {
        final lib = await _TestLibrary.create('ink_notes_m18_collision_');
        addTearDown(lib.dispose);

        final original = await lib.repo.createNotebook(title: 'Linear Algebra');
        final originalPages = await lib.repo.getActivePages(original.id);
        await lib.repo.savePageInk(
          notebookId: original.id,
          pageId: originalPages.single.id,
          strokes: <Stroke>[_sampleStroke('la-stroke-1')],
        );

        final fullArchiveBytes = await lib.inkpack.buildFullLibraryInkpackBytes();
        final importResult = await lib.inkpack.importInkpackBytes(
          fullArchiveBytes,
        );

        expect(importResult.renamedDueToCollisionCount, 1);
        expect(importResult.importedNotebooks.length, 1);

        final importedCopy = importResult.importedNotebooks.single;
        expect(importedCopy.id, isNot(original.id));
        expect(importedCopy.title, 'Linear Algebra (Imported)');

        // Original notebook remains completely untouched.
        final stillOriginal = await lib.repo.getNotebook(original.id);
        expect(stillOriginal, isNotNull);
        expect(stillOriginal!.title, 'Linear Algebra');
        final origStrokes = await lib.repo.loadPageInk(
          (await lib.repo.getActivePages(original.id)).single,
        );
        expect(origStrokes.single.id, 'la-stroke-1');

        // Imported copy has working pages and identical strokes.
        final copyPages = await lib.repo.getActivePages(importedCopy.id);
        expect(copyPages.length, 1);
        final copyStrokes = await lib.repo.loadPageInk(copyPages.single);
        expect(copyStrokes.length, 1);
        expect(copyStrokes.single.id, 'la-stroke-1');
      },
    );

    test(
      '3. security: Zip-Slip archive containing ../evil.txt is rejected with InkpackException',
      () async {
        final targetLib = await _TestLibrary.create('ink_notes_m18_zipslip_');
        addTearDown(targetLib.dispose);

        final evilArchive = Archive()
          ..addFile(
            ArchiveFile('../evil.txt', 4, utf8.encode('pwn!')),
          );
        final encoded = Uint8List.fromList(ZipEncoder().encode(evilArchive));

        await expectLater(
          targetLib.inkpack.importInkpackBytes(encoded),
          throwsA(isA<InkpackException>()),
        );
        expect(await targetLib.repo.getAllActiveNotebooks(), isEmpty);
      },
    );

    test(
      '4. security: Zip-Bomb limit rejects valid archive exceeding maxDecompressedBytes',
      () async {
        final sourceLib = await _TestLibrary.create('ink_notes_m18_bomb_src_');
        final targetLib = await _TestLibrary.create('ink_notes_m18_bomb_dst_');
        addTearDown(() async {
          await sourceLib.dispose();
          await targetLib.dispose();
        });

        final nb = await sourceLib.repo.createNotebook(title: 'Big Notes');
        final page = (await sourceLib.repo.getActivePages(nb.id)).single;
        await sourceLib.repo.savePageInk(
          notebookId: nb.id,
          pageId: page.id,
          strokes: <Stroke>[_sampleStroke('bomb-s1')],
        );

        final validBytes = await sourceLib.inkpack.buildNotebookInkpackBytes(
          nb.id,
        );

        await expectLater(
          targetLib.inkpack.importInkpackBytes(
            validBytes,
            maxDecompressedBytes: 64,
          ),
          throwsA(isA<InkpackException>()),
        );
        expect(await targetLib.repo.getAllActiveNotebooks(), isEmpty);
      },
    );

    test(
      '5. integrity: modifying 1 byte of a .ink entry fails SHA-256 verification and leaves target library untouched',
      () async {
        final sourceLib = await _TestLibrary.create('ink_notes_m18_tamper_src_');
        final targetLib = await _TestLibrary.create('ink_notes_m18_tamper_dst_');
        addTearDown(() async {
          await sourceLib.dispose();
          await targetLib.dispose();
        });

        final folder = await sourceLib.repo.createFolder(name: 'Chemistry');
        final nb = await sourceLib.repo.createNotebook(
          title: 'Organic Chem',
          folderId: folder.id,
        );
        final page = (await sourceLib.repo.getActivePages(nb.id)).single;
        await sourceLib.repo.savePageInk(
          notebookId: nb.id,
          pageId: page.id,
          strokes: <Stroke>[_sampleStroke('chem-s1')],
        );

        final validBytes = await sourceLib.inkpack.buildNotebookInkpackBytes(
          nb.id,
        );
        final decoded = ZipDecoder().decodeBytes(validBytes);
        final tamperedArchive = Archive();
        var flipped = false;

        for (final file in decoded.files) {
          if (!file.isFile) continue;
          final raw = Uint8List.fromList(file.content as List<int>);
          if (!flipped && file.name.endsWith('.ink') && raw.isNotEmpty) {
            raw[raw.length - 1] ^= 0xFF;
            flipped = true;
          }
          tamperedArchive.addFile(ArchiveFile(file.name, raw.length, raw));
        }
        expect(flipped, isTrue);

        final tamperedBytes = Uint8List.fromList(
          ZipEncoder().encode(tamperedArchive),
        );

        await expectLater(
          targetLib.inkpack.importInkpackBytes(tamperedBytes),
          throwsA(isA<InkpackException>()),
        );

        // Target library must remain completely untouched.
        expect(await targetLib.repo.getAllActiveNotebooks(), isEmpty);
        expect(await targetLib.repo.getAllActiveFolders(), isEmpty);
      },
    );

    test(
      '5b. streaming export & import round-trips multi-page notebook, multi-chunk PDF, and multiple assets with SHA-256 verification and zero leftover staging files',
      () async {
        final sourceLib = await _TestLibrary.create('ink_notes_m18_stream_src_');
        final targetLib = await _TestLibrary.create('ink_notes_m18_stream_dst_');
        final workDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_stream_work_',
        );
        final stagingBaseDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_stream_stage_',
        );
        addTearDown(() async {
          await sourceLib.dispose();
          await targetLib.dispose();
          await _deleteTempDirSafely(workDir);
          await _deleteTempDirSafely(stagingBaseDir);
        });

        final sourceInkpack = InkpackService(
          repository: sourceLib.repo,
          storage: sourceLib.storage,
          tempBaseDir: stagingBaseDir,
        );
        final targetInkpack = InkpackService(
          repository: targetLib.repo,
          storage: targetLib.storage,
          tempBaseDir: stagingBaseDir,
        );

        final nb = await sourceLib.repo.createNotebook(title: 'Quantum Mechanics');
        final page1 = (await sourceLib.repo.getActivePages(nb.id)).single;
        final page2 = await sourceLib.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
        );
        final page3 = await sourceLib.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 2,
        );

        await sourceLib.repo.savePageInk(
          notebookId: nb.id,
          pageId: page1.id,
          strokes: <Stroke>[_sampleStroke('qm-p1-s1', x0: 15, y0: 25)],
        );
        await sourceLib.repo.savePageInk(
          notebookId: nb.id,
          pageId: page2.id,
          strokes: <Stroke>[
            _sampleStroke('qm-p2-s1', x0: 40, y0: 60),
            _sampleStroke('qm-p2-s2', x0: 120, y0: 95, colorArgb: 0xFFDC2626),
          ],
        );
        await sourceLib.repo.savePageInk(
          notebookId: nb.id,
          pageId: page3.id,
          strokes: <Stroke>[_sampleStroke('qm-p3-s1', x0: 80, y0: 140)],
        );

        // Multi-chunk (>256 KB) PDF payload to exercise chunked SHA-256 and streamed ZIP I/O.
        final pdfHeader = utf8.encode('%PDF-1.4\n%Multi-chunk streaming test\n');
        final pdfFooter = utf8.encode('\n%%EOF\n');
        final largePdfBytes = Uint8List(260 * 1024);
        largePdfBytes.setRange(0, pdfHeader.length, pdfHeader);
        for (var i = pdfHeader.length;
            i < largePdfBytes.length - pdfFooter.length;
            i++) {
          largePdfBytes[i] = (i * 31 + 17) & 0xFF;
        }
        largePdfBytes.setRange(
          largePdfBytes.length - pdfFooter.length,
          largePdfBytes.length,
          pdfFooter,
        );
        final srcPdf = File(p.join(workDir.path, 'quantum.pdf'));
        await srcPdf.writeAsBytes(largePdfBytes, flush: true);
        await sourceLib.repo.copyPdfForNotebook(
          notebookId: nb.id,
          sourcePdfPath: srcPdf.path,
        );

        // Multiple multi-chunk image assets.
        final asset1Bytes = Uint8List.fromList(
          List<int>.generate(96 * 1024, (i) => (i * 13 + 7) & 0xFF),
        );
        final asset2Bytes = Uint8List.fromList(
          List<int>.generate(80 * 1024, (i) => (i * 29 + 3) & 0xFF),
        );
        final srcImg1 = File(p.join(workDir.path, 'wavefunction.png'));
        final srcImg2 = File(p.join(workDir.path, 'potential.png'));
        await srcImg1.writeAsBytes(asset1Bytes, flush: true);
        await srcImg2.writeAsBytes(asset2Bytes, flush: true);

        final img1Rel = await sourceLib.repo.copyImageForNotebook(
          notebookId: nb.id,
          sourceImagePath: srcImg1.path,
        );
        final img2Rel = await sourceLib.repo.copyImageForNotebook(
          notebookId: nb.id,
          sourceImagePath: srcImg2.path,
        );

        await sourceLib.repo.savePageSidecar(
          notebookId: nb.id,
          pageId: page1.id,
          data: PageSidecarData(
            outlineTitle: 'Schrodinger Equation',
            objects: <PageObject>[
              ImagePageObject(
                id: 'img-qm-1',
                x: 10,
                y: 20,
                width: 180,
                height: 120,
                imageRelPath: img1Rel,
              ),
            ],
          ),
        );
        await sourceLib.repo.savePageSidecar(
          notebookId: nb.id,
          pageId: page3.id,
          data: PageSidecarData(
            outlineTitle: 'Harmonic Oscillator',
            objects: <PageObject>[
              ImagePageObject(
                id: 'img-qm-2',
                x: 30,
                y: 40,
                width: 210,
                height: 140,
                imageRelPath: img2Rel,
              ),
            ],
          ),
        );

        final archivePath = p.join(workDir.path, 'quantum.inkpack');
        // Pre-create an existing file at archivePath to also verify atomic overwrite.
        await File(archivePath).writeAsString('stale-archive');

        final exportResult = await sourceInkpack.exportNotebookToInkpack(
          notebookId: nb.id,
          destinationFilePath: archivePath,
        );
        expect(exportResult.notebookCount, 1);
        expect(exportResult.pageCount, 3);
        expect(exportResult.assetCount, 2);
        expect(exportResult.totalBytes, await File(archivePath).length());

        // Zero leftover .tmp files in export dir or staging base dir.
        final workFiles = await workDir.list(followLinks: false).toList();
        expect(
          workFiles.where((e) => e.path.endsWith('.tmp')),
          isEmpty,
        );
        expect(await stagingBaseDir.list(followLinks: false).toList(), isEmpty);

        // Streamed import from disk.
        final importResult = await targetInkpack.importInkpack(
          archiveFilePath: archivePath,
        );
        expect(importResult.importedNotebooks.length, 1);
        expect(importResult.importedPagesCount, 3);
        expect(importResult.renamedDueToCollisionCount, 0);

        // Zero leftover staging temp directories/files after import.
        expect(await stagingBaseDir.list(followLinks: false).toList(), isEmpty);
        final targetAllEntities = await targetLib.rootDir
            .list(recursive: true, followLinks: false)
            .toList();
        expect(
          targetAllEntities.where((e) => e.path.endsWith('.tmp')),
          isEmpty,
        );

        // Verify all 3 pages, strokes, PDF, and both assets byte-for-byte.
        final importedNb = importResult.importedNotebooks.single;
        final importedPages = await targetLib.repo.getActivePages(importedNb.id);
        expect(importedPages.length, 3);
        expect(
          (await targetLib.repo.loadPageInk(importedPages[0]))
              .map((s) => s.id)
              .toList(),
          <String>['qm-p1-s1'],
        );
        expect(
          (await targetLib.repo.loadPageInk(importedPages[1]))
              .map((s) => s.id)
              .toList(),
          <String>['qm-p2-s1', 'qm-p2-s2'],
        );
        expect(
          (await targetLib.repo.loadPageInk(importedPages[2]))
              .map((s) => s.id)
              .toList(),
          <String>['qm-p3-s1'],
        );

        final importedPdf = await targetLib.storage.resolveFile(
          importedNb.sourcePdfRelPath!,
        );
        expect(
          computeSha256Hex(await importedPdf.readAsBytes()),
          computeSha256Hex(largePdfBytes),
        );

        final sc1 = await targetLib.repo.loadPageSidecar(
          notebookId: importedNb.id,
          pageId: importedPages[0].id,
        );
        final sc3 = await targetLib.repo.loadPageSidecar(
          notebookId: importedNb.id,
          pageId: importedPages[2].id,
        );
        final resolvedImg1 = await targetLib.storage.resolveImageFile(
          sc1.objects.whereType<ImagePageObject>().single,
        );
        final resolvedImg2 = await targetLib.storage.resolveImageFile(
          sc3.objects.whereType<ImagePageObject>().single,
        );
        expect(
          computeSha256Hex(await resolvedImg1!.readAsBytes()),
          computeSha256Hex(asset1Bytes),
        );
        expect(
          computeSha256Hex(await resolvedImg2!.readAsBytes()),
          computeSha256Hex(asset2Bytes),
        );
      },
    );

    test(
      '5c. streaming security: rejects zip-slip variants, exact & normalized duplicates, SQLite entries, tampered asset SHA-256, and cleans up staging dir on every failure',
      () async {
        final sourceLib = await _TestLibrary.create('ink_notes_m18_sec_src_');
        final targetLib = await _TestLibrary.create('ink_notes_m18_sec_dst_');
        final workDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_sec_work_',
        );
        final stagingBaseDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_sec_stage_',
        );
        addTearDown(() async {
          await sourceLib.dispose();
          await targetLib.dispose();
          await _deleteTempDirSafely(workDir);
          await _deleteTempDirSafely(stagingBaseDir);
        });

        final targetInkpack = InkpackService(
          repository: targetLib.repo,
          storage: targetLib.storage,
          tempBaseDir: stagingBaseDir,
        );

        Future<void> expectRejectedArchiveFile(
          String name,
          Uint8List zipBytes, {
          int maxDecompressedBytes = InkpackService.defaultMaxDecompressedBytes,
        }) async {
          final file = File(p.join(workDir.path, name));
          await file.writeAsBytes(zipBytes, flush: true);
          await expectLater(
            targetInkpack.importInkpack(
              archiveFilePath: file.path,
              maxDecompressedBytes: maxDecompressedBytes,
            ),
            throwsA(isA<InkpackException>()),
            reason: 'Expected archive "$name" to be rejected',
          );
          expect(
            await stagingBaseDir.list(followLinks: false).toList(),
            isEmpty,
            reason: 'Staging dir must have zero leftovers after "$name" fails',
          );
          expect(await targetLib.repo.getAllActiveNotebooks(), isEmpty);
        }

        // 1. Zip-Slip variants: relative traversal, absolute path, Windows drive, NUL byte.
        for (final entry in <String, String>{
          'zipslip_rel.inkpack': 'notebooks/../../evil.txt',
          'zipslip_abs.inkpack': '/etc/passwd',
          'zipslip_drive.inkpack': r'C:\Windows\evil.txt',
          'zipslip_backslash.inkpack': r'notebooks\..\..\evil.txt',
          'zipslip_nul.inkpack': 'inkpack\u0000.json',
        }.entries) {
          final a = Archive()
            ..addFile(ArchiveFile.bytes(entry.value, utf8.encode('bad')));
          await expectRejectedArchiveFile(
            entry.key,
            ZipEncoder().encodeBytes(a),
          );
        }

        // 2. Exact duplicate raw ZIP entry (bypassing Archive.add deduplication).
        final dupOut = OutputMemoryStream();
        final dupEncoder = ZipEncoder();
        dupEncoder.startEncode(dupOut);
        dupEncoder.add(ArchiveFile.bytes('inkpack.json', utf8.encode('{}')));
        dupEncoder.add(ArchiveFile.bytes('inkpack.json', utf8.encode('{}')));
        dupEncoder.endEncode();
        await expectRejectedArchiveFile(
          'duplicate_exact.inkpack',
          dupOut.getBytes(),
        );

        // 3. Normalized duplicate ZIP entry ("a/b.json" and "./a/b.json").
        final normDupArchive = Archive()
          ..addFile(ArchiveFile.bytes('notebooks/n1/manifest.json', utf8.encode('{}')))
          ..addFile(ArchiveFile.bytes('./notebooks/n1/manifest.json', utf8.encode('{}')));
        await expectRejectedArchiveFile(
          'duplicate_normalized.inkpack',
          ZipEncoder().encodeBytes(normDupArchive),
        );

        // 4. Forbidden SQLite file embedded in archive.
        final sqliteArchive = Archive()
          ..addFile(ArchiveFile.bytes('notebooks/n1/library.sqlite', utf8.encode('SQLite')));
        await expectRejectedArchiveFile(
          'forbidden_sqlite.inkpack',
          ZipEncoder().encodeBytes(sqliteArchive),
        );

        // 5. Tampered asset SHA-256 in a real exported archive.
        final nb = await sourceLib.repo.createNotebook(title: 'Tamper Asset Test');
        final srcImg = File(p.join(workDir.path, 'pic.png'));
        await srcImg.writeAsBytes(
          Uint8List.fromList(List<int>.generate(1024, (i) => i & 0xFF)),
          flush: true,
        );
        await sourceLib.repo.copyImageForNotebook(
          notebookId: nb.id,
          sourceImagePath: srcImg.path,
        );
        final validArchivePath = p.join(workDir.path, 'valid_asset.inkpack');
        await sourceLib.inkpack.exportNotebookToInkpack(
          notebookId: nb.id,
          destinationFilePath: validArchivePath,
        );

        final decoded = ZipDecoder().decodeBytes(
          await File(validArchivePath).readAsBytes(),
        );
        final tamperedArchive = Archive();
        var tamperedAsset = false;
        for (final f in decoded.files) {
          if (!f.isFile) continue;
          final raw = Uint8List.fromList(f.readBytes() ?? const <int>[]);
          if (!tamperedAsset && f.name.contains('/assets/') && raw.isNotEmpty) {
            raw[0] ^= 0x5A;
            tamperedAsset = true;
          }
          tamperedArchive.addFile(ArchiveFile.bytes(f.name, raw));
        }
        expect(tamperedAsset, isTrue);
        await expectRejectedArchiveFile(
          'tampered_asset.inkpack',
          ZipEncoder().encodeBytes(tamperedArchive),
        );
      },
    );

    test(
      '5d. streaming size-cap & zip-bomb protection enforces default 256 MB cap and aborts mid-stream on highly compressible bombs or lying headers with zero leftover staging files',
      () async {
        expect(InkpackService.defaultMaxDecompressedBytes, 256 * 1024 * 1024);

        final targetLib = await _TestLibrary.create('ink_notes_m18_cap_dst_');
        final workDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_cap_work_',
        );
        final stagingBaseDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_cap_stage_',
        );
        addTearDown(() async {
          await targetLib.dispose();
          await _deleteTempDirSafely(workDir);
          await _deleteTempDirSafely(stagingBaseDir);
        });

        final targetInkpack = InkpackService(
          repository: targetLib.repo,
          storage: targetLib.storage,
          tempBaseDir: stagingBaseDir,
        );

        // Highly compressible 512 KB zero-filled payload (~600 bytes compressed).
        final bombPayload = Uint8List(512 * 1024);
        final bombArchive = Archive()
          ..addFile(ArchiveFile.bytes('inkpack.json', utf8.encode('{}')))
          ..addFile(ArchiveFile.bytes('notebooks/n1/source.pdf', bombPayload));
        final bombZipBytes = ZipEncoder().encodeBytes(bombArchive);
        expect(bombZipBytes.length, lessThan(4096));

        final bombFile = File(p.join(workDir.path, 'bomb.inkpack'));
        await bombFile.writeAsBytes(bombZipBytes, flush: true);

        await expectLater(
          targetInkpack.importInkpack(
            archiveFilePath: bombFile.path,
            maxDecompressedBytes: 64 * 1024,
          ),
          throwsA(isA<InkpackException>()),
        );
        expect(await stagingBaseDir.list(followLinks: false).toList(), isEmpty);

        // Craft a lying header where the central directory uncompressedSize is
        // patched down to 16 bytes even though the deflate stream expands to 512 KB.
        final lyingBytes = Uint8List.fromList(bombZipBytes);
        final payloadSize = bombPayload.length;
        var patchedCount = 0;
        for (var i = 0; i <= lyingBytes.length - 4; i++) {
          final val = lyingBytes[i] |
              (lyingBytes[i + 1] << 8) |
              (lyingBytes[i + 2] << 16) |
              (lyingBytes[i + 3] << 24);
          if (val == payloadSize) {
            lyingBytes[i] = 16;
            lyingBytes[i + 1] = 0;
            lyingBytes[i + 2] = 0;
            lyingBytes[i + 3] = 0;
            patchedCount++;
          }
        }
        expect(patchedCount, greaterThan(0));

        final lyingFile = File(p.join(workDir.path, 'lying_size.inkpack'));
        await lyingFile.writeAsBytes(lyingBytes, flush: true);

        await expectLater(
          targetInkpack.importInkpack(
            archiveFilePath: lyingFile.path,
            maxDecompressedBytes: 64 * 1024,
          ),
          throwsA(isA<InkpackException>()),
        );
        expect(await stagingBaseDir.list(followLinks: false).toList(), isEmpty);
        expect(await targetLib.repo.getAllActiveNotebooks(), isEmpty);
      },
    );
  });

  group(
    'Group 2: NotebookManifest, Syncthing-Safe LocalFolderSyncProvider & 3-Way Merge (ManifestSyncEngine)',
    () {
      test(
        '6. Syncthing-safe external folder sync replicates notebook & folder between Device A and Device B without syncing library.sqlite',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_m18_devA_');
          final deviceB = await _TestLibrary.create('ink_notes_m18_devB_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_m18_syncthing_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(syncDir);
          });

          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);
          final conn = await provider.testConnection();
          expect(conn.ok, isTrue);

          // Uploading SQLite files MUST be rejected.
          await expectLater(
            provider.uploadFile(
              'library.sqlite',
              Uint8List.fromList(<int>[1, 2, 3]),
            ),
            throwsFormatException,
          );

          // Device A creates a notebook inside folder "Physics" with strokes + sidecar.
          final physicsFolder = await deviceA.repo.createFolder(name: 'Physics');
          final nbA = await deviceA.repo.createNotebook(
            title: 'Electromagnetism',
            folderId: physicsFolder.id,
          );
          final pageA = (await deviceA.repo.getActivePages(nbA.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nbA.id,
            pageId: pageA.id,
            strokes: <Stroke>[_sampleStroke('em-stroke-1', x0: 30, y0: 40)],
          );
          await deviceA.repo.savePageSidecar(
            notebookId: nbA.id,
            pageId: pageA.id,
            data: const PageSidecarData(
              outlineTitle: 'Maxwell Equations',
              objects: <PageObject>[
                TextPageObject(
                  id: 'em-txt-1',
                  x: 10,
                  y: 10,
                  width: 220,
                  height: 50,
                  text: 'div E = rho / eps0',
                ),
              ],
            ),
          );

          // Exercise NotebookManifest helper directly as well.
          final localManifest = await NotebookManifest.buildFromLocal(
            repository: deviceA.repo,
            storage: deviceA.storage,
            notebook: nbA,
          );
          await localManifest.writeAtomicallyToLocal(deviceA.storage);
          expect(computeSha256Hex(utf8.encode('inknotes')).length, 64);

          // Device A uploads to shared Syncthing folder.
          final reportA = await deviceA.syncEngine.syncWith(provider);
          expect(reportA.hasErrors, isFalse);
          expect(reportA.uploadedNotebooks, 1);

          // Verify library.sqlite is NOT present anywhere inside syncDir.
          final syncedEntities = await syncDir
              .list(recursive: true, followLinks: false)
              .toList();
          for (final entity in syncedEntities) {
            expect(
              entity.path.toLowerCase().contains('.sqlite'),
              isFalse,
              reason: 'Sync folder must never contain SQLite files: ${entity.path}',
            );
          }

          // Device B (empty SQLite) syncs and reconstructs folder + notebook + strokes.
          final reportB = await deviceB.syncEngine.syncWith(provider);
          expect(reportB.hasErrors, isFalse);
          expect(reportB.downloadedNotebooks, 1);

          final nbB = await deviceB.repo.getNotebook(nbA.id);
          expect(nbB, isNotNull);
          expect(nbB!.title, 'Electromagnetism');

          final breadcrumbB = await deviceB.repo.getFolderBreadcrumb(
            nbB.folderId,
          );
          expect(breadcrumbB.map((f) => f.name).toList(), <String>['Physics']);

          final pagesB = await deviceB.repo.getActivePages(nbB.id);
          expect(pagesB.length, 1);
          final strokesB = await deviceB.repo.loadPageInk(pagesB.single);
          expect(strokesB.length, 1);
          expect(strokesB.single.id, 'em-stroke-1');

          final sidecarB = await deviceB.repo.loadPageSidecar(
            notebookId: nbB.id,
            pageId: pagesB.single.id,
          );
          expect(sidecarB.outlineTitle, 'Maxwell Equations');
          expect(
            sidecarB.objects.whereType<TextPageObject>().single.text,
            'div E = rho / eps0',
          );
        },
      );

      test(
        '7. 3-way merge: remote-only update propagates cleanly to Device B without conflict',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_m18_3way_A_');
          final deviceB = await _TestLibrary.create('ink_notes_m18_3way_B_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_m18_3way_dir_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(syncDir);
          });

          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

          // Establish identical baseline on Device A and Device B.
          final nbA = await deviceA.repo.createNotebook(title: 'Calculus');
          final page1 = (await deviceA.repo.getActivePages(nbA.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nbA.id,
            pageId: page1.id,
            strokes: <Stroke>[_sampleStroke('calc-v1', x0: 10, y0: 10)],
          );

          expect((await deviceA.syncEngine.syncWith(provider)).hasErrors, isFalse);
          expect((await deviceB.syncEngine.syncWith(provider)).hasErrors, isFalse);

          // Device A edits Page 1 and syncs.
          await deviceA.repo.savePageInk(
            notebookId: nbA.id,
            pageId: page1.id,
            strokes: <Stroke>[
              _sampleStroke('calc-v1', x0: 10, y0: 10),
              _sampleStroke('calc-v2', x0: 120, y0: 90),
            ],
          );
          final pushA = await deviceA.syncEngine.syncWith(provider);
          expect(pushA.hasErrors, isFalse);
          expect(pushA.hasConflicts, isFalse);

          // Device B syncs and receives Device A's update cleanly with zero conflicts.
          final pullB = await deviceB.syncEngine.syncWith(provider);
          expect(pullB.hasErrors, isFalse);
          expect(pullB.conflictsCreated, isEmpty);
          expect(pullB.downloadedPages, greaterThanOrEqualTo(1));

          final pagesB = await deviceB.repo.getActivePages(nbA.id);
          expect(pagesB.length, 1);
          final strokesB = await deviceB.repo.loadPageInk(pagesB.single);
          expect(
            strokesB.map((s) => s.id).toList(),
            <String>['calc-v1', 'calc-v2'],
          );
        },
      );

      test(
        '8. 3-way merge: concurrent offline edits create a non-destructive [Conflict] page copy with zero data loss',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_m18_conf_A_');
          final deviceB = await _TestLibrary.create('ink_notes_m18_conf_B_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_m18_conf_dir_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(syncDir);
          });

          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

          // Establish shared baseline across both devices.
          final nb = await deviceA.repo.createNotebook(title: 'Signals');
          final page1 = (await deviceA.repo.getActivePages(nb.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: page1.id,
            strokes: <Stroke>[_sampleStroke('base-stroke')],
          );

          expect((await deviceA.syncEngine.syncWith(provider)).hasErrors, isFalse);
          expect((await deviceB.syncEngine.syncWith(provider)).hasErrors, isFalse);

          // Offline divergent edits on Page 1 on BOTH devices.
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: page1.id,
            strokes: <Stroke>[_sampleStroke('remote-edit-A', x0: 25, y0: 25)],
          );
          await deviceB.repo.savePageInk(
            notebookId: nb.id,
            pageId: page1.id,
            strokes: <Stroke>[_sampleStroke('local-edit-B', x0: 150, y0: 150)],
          );

          // Device A syncs first, then Device B syncs.
          final reportA = await deviceA.syncEngine.syncWith(provider);
          expect(reportA.hasErrors, isFalse);

          final reportB = await deviceB.syncEngine.syncWith(provider);
          expect(reportB.hasErrors, isFalse);
          expect(reportB.conflictsCreated.length, 1);

          final conflict = reportB.conflictsCreated.single;
          expect(conflict.notebookId, nb.id);
          expect(conflict.originalPageId, page1.id);
          expect(conflict.conflictPageTitle, contains('[Conflict]'));

          // Device B now has 2 active pages: its own preserved Page 1 + the [Conflict] copy containing Device A's strokes.
          final pagesB = await deviceB.repo.getActivePages(nb.id);
          expect(pagesB.length, 2);

          final preservedLocalPage = pagesB.firstWhere((pg) => pg.id == page1.id);
          final localStrokes = await deviceB.repo.loadPageInk(preservedLocalPage);
          expect(localStrokes.map((s) => s.id), contains('local-edit-B'));

          final conflictPage = pagesB.firstWhere(
            (pg) => pg.id == conflict.conflictPageId,
          );
          final conflictStrokes = await deviceB.repo.loadPageInk(conflictPage);
          expect(conflictStrokes.map((s) => s.id), contains('remote-edit-A'));

          final conflictSidecar = await deviceB.repo.loadPageSidecar(
            notebookId: nb.id,
            pageId: conflictPage.id,
          );
          expect(conflictSidecar.outlineTitle, isNotNull);
          expect(conflictSidecar.outlineTitle!, contains('[Conflict]'));
        },
      );
    },
  );

  group(
    'Group 3: Pure-Dart WebDAV Adapter (WebDavSyncProvider) & Invariant #4 (Zero Automatic Network Traffic)',
    () {
      test(
        '9. WebDAV Basic Auth, full sync round-trip over local HttpServer, no persisted password, and HTTPS enforcement',
        () async {
          final previousHttpOverrides = HttpOverrides.current;
          HttpOverrides.global = null;
          addTearDown(() {
            HttpOverrides.global = previousHttpOverrides;
          });

          const validUser = 'alice';
          const validPass = 'top-secret-webdav-pass';

          final server = await _InMemoryWebDavServer.start(
            username: validUser,
            password: validPass,
          );
          final deviceA = await _TestLibrary.create('ink_notes_m18_dav_A_');
          final deviceB = await _TestLibrary.create('ink_notes_m18_dav_B_');
          addTearDown(() async {
            await server.close();
            await deviceA.dispose();
            await deviceB.dispose();
          });

          // a. testConnection succeeds with valid Basic Auth and fails with wrong credentials.
          final validProvider = WebDavSyncProvider(
            config: WebDavConfig(
              baseUrl: server.baseUrl,
              username: validUser,
              password: validPass,
              remoteRootPath: 'InkNotes',
              allowInsecureHttp: true,
            ),
          );
          final okConn = await validProvider.testConnection();
          expect(okConn.ok, isTrue, reason: okConn.message);

          final badCredsProvider = WebDavSyncProvider(
            config: WebDavConfig(
              baseUrl: server.baseUrl,
              username: validUser,
              password: 'wrong-password',
              remoteRootPath: 'InkNotes',
              allowInsecureHttp: true,
            ),
          );
          final failConn = await badCredsProvider.testConnection();
          expect(failConn.ok, isFalse);

          // b. Full ManifestSyncEngine round-trip (Device A upload -> Device B download) over local WebDAV server.
          final nbA = await deviceA.repo.createNotebook(title: 'WebDAV Notes');
          final pageA = (await deviceA.repo.getActivePages(nbA.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nbA.id,
            pageId: pageA.id,
            strokes: <Stroke>[_sampleStroke('dav-stroke-1', x0: 64, y0: 32)],
          );

          final pushReport = await deviceA.syncEngine.syncWith(validProvider);
          expect(pushReport.hasErrors, isFalse);
          expect(pushReport.uploadedNotebooks, 1);

          final pullReport = await deviceB.syncEngine.syncWith(validProvider);
          expect(pullReport.hasErrors, isFalse);
          expect(pullReport.downloadedNotebooks, 1);

          final nbB = await deviceB.repo.getNotebook(nbA.id);
          expect(nbB, isNotNull);
          expect(nbB!.title, 'WebDAV Notes');
          final pagesB = await deviceB.repo.getActivePages(nbB.id);
          final strokesB = await deviceB.repo.loadPageInk(pagesB.single);
          expect(strokesB.single.id, 'dav-stroke-1');

          // c. Offline-first default: SyncPreferences defaults to SyncMode.disabled.
          const defaultPrefs = SyncPreferences();
          expect(defaultPrefs.mode, SyncMode.disabled);

          // d. SyncPreferencesStore never persists WebDAV passwords to sync_preferences.json.
          final store = SyncPreferencesStore(
            directories: deviceA.dirs,
            storage: deviceA.storage,
          );
          const savedPrefs = SyncPreferences(
            mode: SyncMode.webdav,
            webdavUrl: 'https://cloud.example.com/dav/',
            webdavUsername: validUser,
          );
          await store.save(savedPrefs);
          final prefsFile = await deviceA.dirs.syncPreferencesFile();
          expect(await prefsFile.exists(), isTrue);
          final rawJson = await prefsFile.readAsString();
          expect(rawJson.toLowerCase(), isNot(contains('password')));
          expect(rawJson, isNot(contains(validPass)));

          final reloaded = await store.load();
          expect(reloaded, savedPrefs);

          // e. HTTPS enforcement rejects plain http:// for non-loopback hosts when allowInsecureHttp == false.
          final insecureProvider = WebDavSyncProvider(
            config: const WebDavConfig(
              baseUrl: 'http://example.com/dav',
              username: validUser,
              password: validPass,
              allowInsecureHttp: false,
            ),
          );
          await expectLater(
            insecureProvider.listFiles(),
            throwsFormatException,
          );
          final insecureConn = await insecureProvider.testConnection();
          expect(insecureConn.ok, isFalse);
        },
      );
    },
  );

  group('Group 4: SyncSettingsDialog Widget Test', () {
    testWidgets(
      '10. displays offline-first notice, toggles provider modes, and exports a real .inkpack archive with status feedback',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempRoot = Directory.systemTemp.createTempSync(
          'ink_notes_m18_ui_',
        );
        final exportDir = Directory.systemTemp.createTempSync(
          'ink_notes_m18_ui_export_',
        );
        final exportArchivePath = p.join(exportDir.path, 'backup.inkpack');

        final uiDirs = AppDirectories(overrideRootDir: tempRoot);
        final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final widgetRepo = LibraryRepository(
          database: widgetDb,
          storage: PageStorageService(directories: uiDirs),
        );

        addTearDown(() {
          if (tempRoot.existsSync()) {
            try {
              tempRoot.deleteSync(recursive: true);
            } catch (_) {}
          }
          if (exportDir.existsSync()) {
            try {
              exportDir.deleteSync(recursive: true);
            } catch (_) {}
          }
        });

        // Pre-populate a notebook with a stroke so .inkpack export writes real content.
        await tester.runAsync(() async {
          final nb = await widgetRepo.createNotebook(title: 'Dialog Export Note');
          final page = (await widgetRepo.getActivePages(nb.id)).single;
          await widgetRepo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: <Stroke>[_sampleStroke('ui-stroke-1')],
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(uiDirs),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              localDatabaseProvider.overrideWithValue(widgetDb),
              libraryRepositoryProvider.overrideWithValue(widgetRepo),
            ],
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: Center(
                  child: SyncSettingsDialog(
                    pickExportArchivePath: () async => exportArchivePath,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SyncSettingsDialog)),
        )!;

        // Offline-first notice and .inkpack Export / Import buttons are visible.
        expect(find.text(l10n.syncOfflineFirstNotice), findsOneWidget);
        expect(find.byKey(const Key('sync_export_inkpack_button')), findsOneWidget);
        expect(find.byKey(const Key('sync_import_inkpack_button')), findsOneWidget);

        // Default mode is Disabled: neither Syncthing nor WebDAV fields are shown.
        expect(
          find.byKey(const Key('sync_syncthing_folder_field')),
          findsNothing,
        );
        expect(find.byKey(const Key('sync_webdav_url_field')), findsNothing);

        // Switch to Syncthing -> Syncthing folder field appears.
        await tester.tap(find.byKey(const Key('sync_mode_syncthing')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sync_syncthing_folder_field')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('sync_webdav_url_field')), findsNothing);

        // Switch to WebDAV -> WebDAV URL field, Test Connection, and Sync Now appear.
        await tester.tap(find.byKey(const Key('sync_mode_webdav')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sync_webdav_url_field')), findsOneWidget);
        expect(find.byKey(const Key('sync_webdav_test_button')), findsOneWidget);
        expect(find.byKey(const Key('sync_webdav_now_button')), findsOneWidget);

        // Tap Export Library (.inkpack) and verify archive creation + status banner feedback.
        final exportBtn = find.byKey(const Key('sync_export_inkpack_button'));
        await tester.ensureVisible(exportBtn);
        await tester.tap(exportBtn);
        await tester.pump();

        // Alternate real OS I/O turns and FakeAsync microtask pumps until export finishes.
        final exportedFile = File(exportArchivePath);
        for (var attempt = 0; attempt < 60; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (exportedFile.existsSync() &&
              exportedFile.lengthSync() > 0 &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        expect(exportedFile.existsSync(), isTrue);
        expect(exportedFile.lengthSync(), greaterThan(0));

        final statusBanner = find.byKey(const Key('sync_status_banner'));
        expect(statusBanner, findsOneWidget);
        expect(
          find.descendant(
            of: statusBanner,
            matching: find.textContaining(exportArchivePath),
          ),
          findsOneWidget,
        );

        // Cleanly unmount widget tree, let queued preference writes settle, and close Drift DB.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await widgetDb.close();
        });
      },
    );

    testWidgets(
      '11. SyncSettingsDialog displays live progress indicator & Cancel button during sync and cancels cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempRoot = Directory.systemTemp.createTempSync(
          'ink_notes_m18_cancel_ui_',
        );
        final remoteDir = Directory.systemTemp.createTempSync(
          'ink_notes_m18_cancel_remote_',
        );
        final uiDirs = AppDirectories(overrideRootDir: tempRoot);
        final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final storage = PageStorageService(directories: uiDirs);
        final widgetRepo = LibraryRepository(
          database: widgetDb,
          storage: storage,
        );

        addTearDown(() {
          if (tempRoot.existsSync()) {
            try {
              tempRoot.deleteSync(recursive: true);
            } catch (_) {}
          }
          if (remoteDir.existsSync()) {
            try {
              remoteDir.deleteSync(recursive: true);
            } catch (_) {}
          }
        });

        await tester.runAsync(() async {
          for (var i = 1; i <= 3; i++) {
            final nb = await widgetRepo.createNotebook(title: 'Lecture $i');
            final page = (await widgetRepo.getActivePages(nb.id)).single;
            await widgetRepo.savePageInk(
              notebookId: nb.id,
              pageId: page.id,
              strokes: <Stroke>[_sampleStroke('cancel-ui-$i')],
            );
          }
        });

        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        final uploadReachedGate = Completer<void>();
        final innerProvider = LocalFolderSyncProvider(rootDirectory: remoteDir);
        final gatedProvider = _GatedSyncProvider(
          delegate: innerProvider,
          gateOnUploadCount: 2,
          onGateReached: () {
            if (!uploadReachedGate.isCompleted) {
              uploadReachedGate.complete();
            }
          },
          gate: gate.future,
        );

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(uiDirs),
            autoBackupTriggerProvider.overrideWith((ref) async => null),
            localDatabaseProvider.overrideWithValue(widgetDb),
            pageStorageServiceProvider.overrideWithValue(storage),
            libraryRepositoryProvider.overrideWithValue(widgetRepo),
          ],
        );
        addTearDown(() {
          if (!gate.isCompleted) {
            gate.complete();
          }
          container.dispose();
        });

        await tester.runAsync(() async {
          container.read(syncPreferencesProvider);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await container
              .read(syncPreferencesProvider.notifier)
              .setMode(SyncMode.syncthingFolder);
          await container
              .read(syncPreferencesProvider.notifier)
              .setSyncthingFolderPath(remoteDir.path);
          await container
              .read(syncPreferencesProvider.notifier)
              .flushPendingSaves();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: Center(
                  child: SyncSettingsDialog(
                    providerFactory: (_, _) => gatedProvider,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Start sync -> blocks at gated upload while showing progress + Cancel.
        final syncNowBtn = find.byKey(const Key('sync_syncthing_now_button'));
        expect(syncNowBtn, findsOneWidget);
        await tester.ensureVisible(syncNowBtn);
        await tester.tap(syncNowBtn);
        await tester.pump();

        final gateDeadline = DateTime.now().add(const Duration(seconds: 15));
        while (!uploadReachedGate.isCompleted &&
            DateTime.now().isBefore(gateDeadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(uploadReachedGate.isCompleted, isTrue);

        expect(find.byKey(const Key('sync_progress_indicator')), findsOneWidget);
        final cancelBtn = find.byKey(const Key('sync_cancel_button'));
        expect(cancelBtn, findsOneWidget);

        // Tap Cancel button and release the blocked upload so cancellation
        // finishes cleanly.
        await tester.ensureVisible(cancelBtn);
        await tester.tap(cancelBtn);
        await tester.pump();
        gate.complete();

        final finishDeadline = DateTime.now().add(const Duration(seconds: 15));
        while (container.read(syncRunProvider).isRunning &&
            DateTime.now().isBefore(finishDeadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final lastReport = container.read(syncRunProvider).lastReport;
        expect(lastReport, isNotNull);
        expect(lastReport!.cancelled, isTrue);
        expect(lastReport.hasErrors, isFalse);
        expect(find.byKey(const Key('sync_progress_indicator')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('sync_status_banner')),
            matching: find.textContaining('cancelled'),
          ),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await widgetDb.close();
        });
      },
    );
  });

  group('Group 5: Sync Progress Reporting & Cooperative Cancellation', () {
    test(
      '12. onProgress emits monotonically advancing phases, fractions, notebook counts, and page counts',
      () async {
        final deviceA = await _TestLibrary.create('ink_notes_m18_prog_A_');
        final deviceB = await _TestLibrary.create('ink_notes_m18_prog_B_');
        final syncDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_prog_dir_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(syncDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

        // Create 2 notebooks with 3 total pages on Device A.
        final nb1 = await deviceA.repo.createNotebook(title: 'Notebook Alpha');
        final p1 = (await deviceA.repo.getActivePages(nb1.id)).single;
        final p2 = await deviceA.repo.insertPage(
          notebookId: nb1.id,
          pageIndex: 1,
        );
        await deviceA.repo.savePageInk(
          notebookId: nb1.id,
          pageId: p1.id,
          strokes: <Stroke>[_sampleStroke('prog-1')],
        );
        await deviceA.repo.savePageInk(
          notebookId: nb1.id,
          pageId: p2.id,
          strokes: <Stroke>[_sampleStroke('prog-2')],
        );

        final nb2 = await deviceA.repo.createNotebook(title: 'Notebook Beta');
        final p3 = (await deviceA.repo.getActivePages(nb2.id)).single;
        await deviceA.repo.savePageInk(
          notebookId: nb2.id,
          pageId: p3.id,
          strokes: <Stroke>[_sampleStroke('prog-3')],
        );

        final eventsA = <SyncProgress>[];
        final reportA = await deviceA.syncEngine.syncWith(
          provider,
          onProgress: eventsA.add,
        );
        expect(reportA.hasErrors, isFalse);
        expect(reportA.cancelled, isFalse);
        expect(reportA.uploadedNotebooks, 2);
        expect(reportA.uploadedPages, 3);

        // Verify phases appear in order and fraction is monotonically
        // non-decreasing from 0.0 to 1.0.
        expect(eventsA.first.phase, SyncPhase.preparing);
        expect(eventsA.last.phase, SyncPhase.completed);
        expect(eventsA.last.fraction, 1.0);
        expect(
          eventsA.map((e) => e.phase).toSet(),
          containsAll(<SyncPhase>[
            SyncPhase.preparing,
            SyncPhase.scanningLocal,
            SyncPhase.fetchingRemote,
            SyncPhase.syncingNotebooks,
            SyncPhase.finalizing,
            SyncPhase.completed,
          ]),
        );

        var prevFraction = -1.0;
        for (final ev in eventsA) {
          final frac = ev.fraction;
          expect(frac, isNotNull);
          expect(frac!, greaterThanOrEqualTo(prevFraction));
          expect(frac, lessThanOrEqualTo(1.0));
          prevFraction = frac;
        }

        final syncingEvents = eventsA
            .where((e) => e.phase == SyncPhase.syncingNotebooks)
            .toList();
        expect(syncingEvents, isNotEmpty);
        expect(syncingEvents.last.processedNotebooks, 2);
        expect(syncingEvents.last.totalNotebooks, 2);
        expect(syncingEvents.last.processedPages, 3);
        expect(syncingEvents.last.totalPages, 3);

        // Download on Device B also emits monotonic progress across all phases.
        final eventsB = <SyncProgress>[];
        final reportB = await deviceB.syncEngine.syncWith(
          provider,
          onProgress: eventsB.add,
        );
        expect(reportB.hasErrors, isFalse);
        expect(reportB.downloadedNotebooks, 2);
        expect(reportB.downloadedPages, 3);
        expect(eventsB.first.phase, SyncPhase.preparing);
        expect(eventsB.last.phase, SyncPhase.completed);
        var prevB = -1.0;
        for (final ev in eventsB) {
          expect(ev.fraction, isNotNull);
          expect(ev.fraction!, greaterThanOrEqualTo(prevB));
          prevB = ev.fraction!;
        }
      },
    );

    test(
      '13. mid-sync cancellation stops cleanly after first notebook, leaves DB/files/state uncorrupted, and allows subsequent sync to finish cleanly',
      () async {
        final deviceA = await _TestLibrary.create('ink_notes_m18_cancel_A_');
        final deviceB = await _TestLibrary.create('ink_notes_m18_cancel_B_');
        final syncDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_cancel_dir_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(syncDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

        // Seed 3 distinct notebooks on Device A and push them to remote.
        for (var i = 1; i <= 3; i++) {
          final nb = await deviceA.repo.createNotebook(title: 'Course 0$i');
          final page = (await deviceA.repo.getActivePages(nb.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: <Stroke>[_sampleStroke('course-stroke-$i')],
          );
        }
        final seedReport = await deviceA.syncEngine.syncWith(provider);
        expect(seedReport.hasErrors, isFalse);
        expect(seedReport.uploadedNotebooks, 3);

        // Device B starts downloading and cancels via onProgress as soon as the
        // first notebook completes.
        final token = SyncCancellationToken();
        var listenerFired = false;
        token.addListener(() => listenerFired = true);

        final progressEvents = <SyncProgress>[];
        final cancelledReport = await deviceB.syncEngine.syncWith(
          provider,
          cancellationToken: token,
          onProgress: (progress) {
            progressEvents.add(progress);
            if (progress.phase == SyncPhase.syncingNotebooks &&
                progress.processedNotebooks >= 1 &&
                !token.isCancelled) {
              token.cancel();
            }
          },
        );

        expect(listenerFired, isTrue);
        expect(cancelledReport.cancelled, isTrue);
        expect(cancelledReport.hasErrors, isFalse);
        expect(cancelledReport.downloadedNotebooks, 1);
        expect(progressEvents.last.phase, SyncPhase.cancelled);

        // Local DB has exactly 1 completely intact notebook (zero partial rows).
        final activeAfterCancel = await deviceB.repo.getAllActiveNotebooks();
        expect(activeAfterCancel, hasLength(1));
        final firstPages = await deviceB.repo.getActivePages(
          activeAfterCancel.single.id,
        );
        expect(firstPages, hasLength(1));
        final firstStrokes = await deviceB.repo.loadPageInk(firstPages.single);
        expect(firstStrokes, hasLength(1));

        // sync_state.json is valid JSON containing exactly the 1 completed
        // notebook.
        final stateStore = SyncStateStore(storage: deviceB.storage);
        final savedState = await stateStore.load();
        expect(savedState.keys, <String>[activeAfterCancel.single.id]);

        // Subsequent full sync completes the remaining 2 notebooks cleanly.
        final resumeReport = await deviceB.syncEngine.syncWith(provider);
        expect(resumeReport.cancelled, isFalse);
        expect(resumeReport.hasErrors, isFalse);
        expect(resumeReport.downloadedNotebooks, 2);
        expect(resumeReport.uploadedNotebooks, 0);
        expect(resumeReport.conflictsCreated, isEmpty);

        final allActiveB = await deviceB.repo.getAllActiveNotebooks();
        expect(allActiveB, hasLength(3));
        for (final nb in allActiveB) {
          final pages = await deviceB.repo.getActivePages(nb.id);
          expect(pages, hasLength(1));
          final strokes = await deviceB.repo.loadPageInk(pages.single);
          expect(strokes, hasLength(1));
        }
      },
    );
  });

  group(
    'Group 6: Sync Robustness (Corrupt SyncState, Page Reorder, Anti-Loss Guard, Remote Lock & Conflict Convergence)',
    () {
      test(
        '14. corrupt sync_state.json (invalid JSON and bad schema) is quarantined, logged, emits corruptSyncState warning, and preserves all data',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_corrupt_a_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_corrupt_remote_',
          );
          final logDir = await Directory.systemTemp.createTemp(
            'ink_notes_corrupt_logs_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await _deleteTempDirSafely(syncDir);
            await _deleteTempDirSafely(logDir);
          });

          final fixedNow = DateTime.utc(2026, 7, 1, 10, 30, 0);
          final logger = LocalLogService(
            rootDirectory: logDir,
            clock: () => fixedNow,
          );
          final engine = ManifestSyncEngine(
            repository: deviceA.repo,
            storage: deviceA.storage,
            clock: () => fixedNow,
            logger: logger,
            nodeId: 'dev-corrupt-a',
          );
          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

          // Establish synced notebook first.
          final nb = await deviceA.repo.createNotebook(title: 'Quantum Lab');
          final page = (await deviceA.repo.getActivePages(nb.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: <Stroke>[_sampleStroke('q-stroke-1')],
          );
          final initialReport = await engine.syncWith(provider);
          expect(initialReport.hasErrors, isFalse);
          expect(initialReport.hasWarnings, isFalse);

          // Corrupt sync_state.json with truncated/invalid JSON.
          final syncStateFile = await deviceA.dirs.syncStateFile();
          const brokenJson = '{"schemaVersion": 1, "notebooks": {broken';
          await syncStateFile.writeAsString(brokenJson, flush: true);

          final report1 = await engine.syncWith(provider);
          expect(report1.hasErrors, isFalse);
          expect(report1.hasWarnings, isTrue);
          expect(report1.hasCorruptSyncStateWarning, isTrue);
          final warning1 = report1.warnings.singleWhere(
            (w) => w.kind == SyncWarningKind.corruptSyncState,
          );
          expect(warning1.detailPath, isNotNull);
          expect(
            p.basename(warning1.detailPath!),
            startsWith('sync_state.json.corrupt.'),
          );

          // Quarantined file exists on disk and preserves original broken payload.
          final quarantineFile1 = File(warning1.detailPath!);
          expect(await quarantineFile1.exists(), isTrue);
          expect(await quarantineFile1.readAsString(), brokenJson);

          // LocalLogService recorded both ERROR and WARN details.
          final logs1 = await logger.readLogs();
          expect(logs1, contains('[ERROR]'));
          expect(logs1, contains('SyncStateStore'));
          expect(logs1, contains('sync_state.json.corrupt.'));

          // Zero local/remote data loss & fresh valid sync_state.json persisted.
          final activeAfter1 = await deviceA.repo.getAllActiveNotebooks();
          expect(activeAfter1, hasLength(1));
          final strokesAfter1 = await deviceA.repo.loadPageInk(
            (await deviceA.repo.getActivePages(nb.id)).single,
          );
          expect(strokesAfter1.map((s) => s.id), <String>['q-stroke-1']);
          final reloadedState1 = await SyncStateStore(
            storage: deviceA.storage,
            logger: logger,
            clock: () => fixedNow,
          ).loadWithReport();
          expect(reloadedState1.wasCorrupted, isFalse);
          expect(reloadedState1.manifests.containsKey(nb.id), isTrue);

          // Now corrupt sync_state.json with valid JSON but unexpected schema type.
          const badSchemaJson = '{"schemaVersion": 1, "notebooks": "not-a-map"}';
          await syncStateFile.writeAsString(badSchemaJson, flush: true);

          final report2 = await engine.syncWith(provider);
          expect(report2.hasErrors, isFalse);
          expect(report2.hasCorruptSyncStateWarning, isTrue);
          final warning2 = report2.warnings.singleWhere(
            (w) => w.kind == SyncWarningKind.corruptSyncState,
          );
          expect(warning2.detailPath, isNotNull);
          expect(await File(warning2.detailPath!).readAsString(), badSchemaJson);
          expect(await deviceA.repo.getAllActiveNotebooks(), hasLength(1));
        },
      );

      test(
        '15. page reordering syncs from Device A to Device B (persisted in SQLite) and merges cleanly alongside concurrent stroke edits without false conflicts',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_reorder_a_');
          final deviceB = await _TestLibrary.create('ink_notes_reorder_b_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_reorder_remote_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(syncDir);
          });

          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

          // 1. Device A creates a 3-page notebook with distinct strokes, syncs to B.
          final nb = await deviceA.repo.createNotebook(title: 'Algorithms');
          final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
          final p2 = await deviceA.repo.insertPage(
            notebookId: nb.id,
            pageIndex: 1,
          );
          final p3 = await deviceA.repo.insertPage(
            notebookId: nb.id,
            pageIndex: 2,
          );
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p1.id,
            strokes: <Stroke>[_sampleStroke('alg-p1')],
          );
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p2.id,
            strokes: <Stroke>[_sampleStroke('alg-p2', x0: 40)],
          );
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p3.id,
            strokes: <Stroke>[_sampleStroke('alg-p3', x0: 80)],
          );

          final manifestBefore = await NotebookManifest.buildFromLocal(
            repository: deviceA.repo,
            storage: deviceA.storage,
            notebook: nb,
          );

          expect((await deviceA.syncEngine.syncWith(provider)).hasErrors, isFalse);
          expect((await deviceB.syncEngine.syncWith(provider)).hasErrors, isFalse);

          final initialPagesB = await deviceB.repo.getActivePages(nb.id);
          expect(
            initialPagesB.map((pg) => pg.id).toList(),
            <String>[p1.id, p2.id, p3.id],
          );

          // 2. Device A reorders pages to [p3, p1, p2], while Device B edits strokes on p2.
          await deviceA.repo.updatePageOrder(nb.id, <String>[p3.id, p1.id, p2.id]);
          final manifestAfter = await NotebookManifest.buildFromLocal(
            repository: deviceA.repo,
            storage: deviceA.storage,
            notebook: nb,
          );
          expect(manifestAfter.pageOrderHash, isNot(manifestBefore.pageOrderHash));
          final p1Before = manifestBefore.pages.firstWhere((e) => e.id == p1.id);
          final p1After = manifestAfter.pages.firstWhere((e) => e.id == p1.id);
          expect(p1After.combinedHash, isNot(p1Before.combinedHash));
          expect(p1After.contentHash, p1Before.contentHash);

          await deviceB.repo.savePageInk(
            notebookId: nb.id,
            pageId: p2.id,
            strokes: <Stroke>[
              _sampleStroke('alg-p2', x0: 40),
              _sampleStroke('alg-p2-edit-b', x0: 120),
            ],
          );

          // 3. A syncs -> B syncs -> A syncs: order [p3, p1, p2] and B's stroke
          //    edit both converge with ZERO false conflicts!
          final pushA = await deviceA.syncEngine.syncWith(provider);
          expect(pushA.hasErrors, isFalse);
          expect(pushA.conflictsCreated, isEmpty);

          final mergeB = await deviceB.syncEngine.syncWith(provider);
          expect(mergeB.hasErrors, isFalse);
          expect(mergeB.conflictsCreated, isEmpty);

          final pagesBAfter = await deviceB.repo.getActivePages(nb.id);
          expect(
            pagesBAfter.map((pg) => pg.id).toList(),
            <String>[p3.id, p1.id, p2.id],
          );
          expect(
            pagesBAfter.map((pg) => pg.pageIndex).toList(),
            <int>[0, 1, 2],
          );

          final pullA = await deviceA.syncEngine.syncWith(provider);
          expect(pullA.hasErrors, isFalse);
          expect(pullA.conflictsCreated, isEmpty);

          final pagesAAfter = await deviceA.repo.getActivePages(nb.id);
          expect(
            pagesAAfter.map((pg) => pg.id).toList(),
            <String>[p3.id, p1.id, p2.id],
          );
          final p2StrokesOnA = await deviceA.repo.loadPageInk(
            pagesAAfter.firstWhere((pg) => pg.id == p2.id),
          );
          expect(
            p2StrokesOnA.map((s) => s.id).toList(),
            <String>['alg-p2', 'alg-p2-edit-b'],
          );
        },
      );

      test(
        '16. anti-trash safety guard preserves local page when remote .ink still exists despite manifest omission, and safe page deletion writes manifest before deleting remote .ink',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_guard_a_');
          final deviceB = await _TestLibrary.create('ink_notes_guard_b_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_guard_remote_',
          );
          final logDir = await Directory.systemTemp.createTemp(
            'ink_notes_guard_logs_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(syncDir);
            await _deleteTempDirSafely(logDir);
          });

          final loggerB = LocalLogService(rootDirectory: logDir);
          final engineB = ManifestSyncEngine(
            repository: deviceB.repo,
            storage: deviceB.storage,
            logger: loggerB,
            nodeId: 'guard-dev-b',
          );
          final baseProvider = LocalFolderSyncProvider(rootDirectory: syncDir);

          // 1. Sync a 2-page notebook (p1, p2) from A to B.
          final nb = await deviceA.repo.createNotebook(title: 'Safety Guard');
          final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
          final p2 = await deviceA.repo.insertPage(
            notebookId: nb.id,
            pageIndex: 1,
          );
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p1.id,
            strokes: <Stroke>[_sampleStroke('sg-p1')],
          );
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p2.id,
            strokes: <Stroke>[_sampleStroke('sg-p2', x0: 60)],
          );

          expect(
            (await deviceA.syncEngine.syncWith(baseProvider)).hasErrors,
            isFalse,
          );
          expect((await engineB.syncWith(baseProvider)).hasErrors, isFalse);

          // 2. Simulate an inconsistent/truncated remote manifest that drops p2
          //    while p2's remote `.ink` file STILL EXISTS on the server.
          final manifestRelPath = PageStorageService.relativeManifestPath(nb.id);
          final p2InkRelPath = PageStorageService.relativeInkPath(nb.id, p2.id);
          final remoteManifestBytes = await baseProvider.downloadFile(
            manifestRelPath,
          );
          final remoteManifest = NotebookManifest.decodeJson(
            utf8.decode(remoteManifestBytes!),
          );
          final tamperedManifest = remoteManifest.copyWith(
            pages: remoteManifest.pages
                .where((entry) => entry.id != p2.id)
                .toList(),
            revision: (remoteManifest.revision ?? 1) + 1,
          );
          await baseProvider.uploadFile(
            manifestRelPath,
            Uint8List.fromList(utf8.encode(tamperedManifest.encodeJson())),
          );
          expect(await baseProvider.downloadFile(p2InkRelPath), isNotNull);

          // 3. Device B syncs -> MUST NOT trash p2, MUST warn & log.
          final guardReport = await engineB.syncWith(baseProvider);
          expect(guardReport.hasErrors, isFalse);
          expect(guardReport.preservedLocalPagesCount, 1);
          final guardWarning = guardReport.warnings.singleWhere(
            (w) => w.kind == SyncWarningKind.remotePageStillExists,
          );
          expect(guardWarning.notebookId, nb.id);
          expect(guardWarning.pageId, p2.id);

          final activePagesB = await deviceB.repo.getActivePages(nb.id);
          expect(activePagesB.map((pg) => pg.id).toList(), <String>[p1.id, p2.id]);
          final p2StrokesB = await deviceB.repo.loadPageInk(
            activePagesB.firstWhere((pg) => pg.id == p2.id),
          );
          expect(p2StrokesB.map((s) => s.id), <String>['sg-p2']);

          final logsB = await loggerB.readLogs();
          expect(logsB, contains('[WARN]'));
          expect(logsB, contains(p2.id));

          // 4. Now perform a real page deletion on A through a recording provider
          //    and verify manifest upload strictly precedes remote `.ink` delete.
          await deviceA.repo.softDeletePage(p2.id, nb.id);
          final ops = <({String op, String path})>[];
          final recordingProvider = _RecordingSyncProvider(
            delegate: baseProvider,
            ops: ops,
          );
          final delReportA = await deviceA.syncEngine.syncWith(recordingProvider);
          expect(delReportA.hasErrors, isFalse);

          final manifestUploadIdx = ops.indexWhere(
            (e) => e.op == 'upload' && e.path == manifestRelPath,
          );
          final inkDeleteIdx = ops.indexWhere(
            (e) => e.op == 'delete' && e.path == p2InkRelPath,
          );
          expect(manifestUploadIdx, greaterThanOrEqualTo(0));
          expect(inkDeleteIdx, greaterThan(manifestUploadIdx));
          expect(await baseProvider.downloadFile(p2InkRelPath), isNull);

          // 5. Device B syncs again -> remote `.ink` is genuinely gone, so p2
          //    is now safely soft-deleted locally with zero warnings.
          final cleanDeleteB = await engineB.syncWith(baseProvider);
          expect(cleanDeleteB.hasErrors, isFalse);
          expect(cleanDeleteB.preservedLocalPagesCount, 0);
          expect(
            (await deviceB.repo.getActivePages(nb.id)).map((pg) => pg.id).toList(),
            <String>[p1.id],
          );
        },
      );

      test(
        '17. remote sync lock skips cleanly when held by another device, takes over expired lock, releases in finally, and respects ConditionalSyncRemoteProvider races',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_lock_a_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_lock_remote_',
          );
          final logDir = await Directory.systemTemp.createTemp(
            'ink_notes_lock_logs_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await _deleteTempDirSafely(syncDir);
            await _deleteTempDirSafely(logDir);
          });

          var currentNow = DateTime.utc(2026, 7, 1, 12, 0, 0);
          final logger = LocalLogService(
            rootDirectory: logDir,
            clock: () => currentNow,
          );
          final engine = ManifestSyncEngine(
            repository: deviceA.repo,
            storage: deviceA.storage,
            clock: () => currentNow,
            remoteLockTtl: const Duration(minutes: 5),
            logger: logger,
            nodeId: 'device-a',
          );
          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

          final nb = await deviceA.repo.createNotebook(title: 'Locked Notes');
          final page = (await deviceA.repo.getActivePages(nb.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: <Stroke>[_sampleStroke('lock-s1')],
          );

          // 1. Place an ACTIVE lock owned by another device (expires in +4 min).
          final activePeerLock = SyncRemoteLock(
            lockId: 'peer-lock-active',
            ownerDeviceId: 'device-peer',
            acquiredAtUtcMs: currentNow.millisecondsSinceEpoch,
            expiresAtUtcMs: currentNow
                .add(const Duration(minutes: 4))
                .millisecondsSinceEpoch,
          );
          await provider.uploadFile(
            SyncRemoteLock.remotePath,
            Uint8List.fromList(utf8.encode(activePeerLock.encodeJson())),
          );

          final skippedReport = await engine.syncWith(provider);
          expect(skippedReport.hasErrors, isFalse);
          expect(skippedReport.hasRemoteLockWarning, isTrue);
          expect(skippedReport.uploadedNotebooks, 0);
          expect(skippedReport.downloadedNotebooks, 0);
          expect(
            await provider.downloadFile(
              PageStorageService.relativeManifestPath(nb.id),
            ),
            isNull,
          );
          // Peer's active lock was NOT deleted or overwritten.
          final lockStillThere = SyncRemoteLock.tryDecodeBytes(
            (await provider.downloadFile(SyncRemoteLock.remotePath))!,
          );
          expect(lockStillThere?.lockId, 'peer-lock-active');

          // 2. Advance clock past TTL (+6 min) -> stale lock takeover succeeds
          //    and lock is released in finally.
          currentNow = currentNow.add(const Duration(minutes: 6));
          final takeoverReport = await engine.syncWith(provider);
          expect(takeoverReport.hasErrors, isFalse);
          expect(takeoverReport.hasRemoteLockWarning, isFalse);
          expect(takeoverReport.uploadedNotebooks, 1);
          expect(await provider.downloadFile(SyncRemoteLock.remotePath), isNull);

          final logs = await logger.readLogs();
          expect(logs, contains('Remote sync lock is currently held'));
          expect(logs, contains('Taking over expired remote sync lock'));

          // 3. ConditionalSyncRemoteProvider race: precondition failure on
          //    If-None-Match skips non-destructively with remoteLockActive.
          final racingProvider = _ConditionalRaceSyncProvider(
            delegate: provider,
            failNextConditionalLockWrite: true,
          );
          final raceReport = await engine.syncWith(racingProvider);
          expect(raceReport.hasErrors, isFalse);
          expect(raceReport.hasRemoteLockWarning, isTrue);
          expect(raceReport.uploadedNotebooks, 0);
        },
      );

      test(
        '18. full A <-> B convergence after concurrent offline conflict on the same page produces identical state on both devices with zero infinite duplication',
        () async {
          final deviceA = await _TestLibrary.create('ink_notes_conv_a_');
          final deviceB = await _TestLibrary.create('ink_notes_conv_b_');
          final syncDir = await Directory.systemTemp.createTemp(
            'ink_notes_conv_remote_',
          );
          addTearDown(() async {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(syncDir);
          });

          final provider = LocalFolderSyncProvider(rootDirectory: syncDir);

          // 1. Establish identical baseline on A and B.
          final nb = await deviceA.repo.createNotebook(title: 'Convergence Lab');
          final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p1.id,
            strokes: <Stroke>[_sampleStroke('conv-base')],
          );
          expect((await deviceA.syncEngine.syncWith(provider)).hasErrors, isFalse);
          expect((await deviceB.syncEngine.syncWith(provider)).hasErrors, isFalse);

          // 2. Concurrent offline edits on p1.
          await deviceA.repo.savePageInk(
            notebookId: nb.id,
            pageId: p1.id,
            strokes: <Stroke>[_sampleStroke('conv-edit-A', x0: 20, y0: 20)],
          );
          await deviceB.repo.savePageInk(
            notebookId: nb.id,
            pageId: p1.id,
            strokes: <Stroke>[_sampleStroke('conv-edit-B', x0: 140, y0: 140)],
          );

          // 3. Sync cycle: A -> B (creates conflict) -> A (converges) -> B -> A.
          final r1A = await deviceA.syncEngine.syncWith(provider);
          expect(r1A.hasErrors, isFalse);
          expect(r1A.conflictsCreated, isEmpty);

          final r2B = await deviceB.syncEngine.syncWith(provider);
          expect(r2B.hasErrors, isFalse);
          expect(r2B.conflictsCreated, hasLength(1));
          final conflictId = r2B.conflictsCreated.single.conflictPageId;

          final r3A = await deviceA.syncEngine.syncWith(provider);
          expect(r3A.hasErrors, isFalse);
          expect(r3A.conflictsCreated, isEmpty);

          final r4B = await deviceB.syncEngine.syncWith(provider);
          expect(r4B.hasErrors, isFalse);
          expect(r4B.conflictsCreated, isEmpty);
          expect(r4B.uploadedPages, 0);
          expect(r4B.downloadedPages, 0);

          final r5A = await deviceA.syncEngine.syncWith(provider);
          expect(r5A.hasErrors, isFalse);
          expect(r5A.conflictsCreated, isEmpty);
          expect(r5A.uploadedPages, 0);
          expect(r5A.downloadedPages, 0);

          // 4. Both devices converged to the exact same 2 pages in identical
          //    order with identical strokes & [Conflict] title.
          final pagesA = await deviceA.repo.getActivePages(nb.id);
          final pagesB = await deviceB.repo.getActivePages(nb.id);
          expect(pagesA, hasLength(2));
          expect(pagesB, hasLength(2));
          expect(
            pagesA.map((pg) => pg.id).toList(),
            orderedEquals(pagesB.map((pg) => pg.id).toList()),
          );
          expect(pagesA.map((pg) => pg.id).toList(), <String>[p1.id, conflictId]);

          for (var i = 0; i < pagesA.length; i++) {
            final strokesA = await deviceA.repo.loadPageInk(pagesA[i]);
            final strokesB = await deviceB.repo.loadPageInk(pagesB[i]);
            expect(
              strokesA.map((s) => s.id).toList(),
              orderedEquals(strokesB.map((s) => s.id).toList()),
            );
          }

          final conflictSidecarA = await deviceA.repo.loadPageSidecar(
            notebookId: nb.id,
            pageId: conflictId,
          );
          final conflictSidecarB = await deviceB.repo.loadPageSidecar(
            notebookId: nb.id,
            pageId: conflictId,
          );
          expect(conflictSidecarA.outlineTitle, contains('[Conflict]'));
          expect(conflictSidecarA.outlineTitle, conflictSidecarB.outlineTitle);
        },
      );
    },
  );
}

/// Wrapper recording the exact order of `uploadFile` and `deleteFile` calls.
final class _RecordingSyncProvider implements SyncRemoteProvider {
  _RecordingSyncProvider({
    required this.delegate,
    required this.ops,
  });

  final SyncRemoteProvider delegate;
  final List<({String op, String path})> ops;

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
    ops.add((op: 'upload', path: relativePath));
    await delegate.uploadFile(relativePath, bytes);
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    ops.add((op: 'delete', path: relativePath));
    await delegate.deleteFile(relativePath);
  }
}

/// Wrapper implementing [ConditionalSyncRemoteProvider] to deterministically
/// test optimistic-concurrency lock races (`If-None-Match` / `If-Match`).
final class _ConditionalRaceSyncProvider
    implements ConditionalSyncRemoteProvider {
  _ConditionalRaceSyncProvider({
    required this.delegate,
    this.failNextConditionalLockWrite = false,
  });

  final SyncRemoteProvider delegate;
  bool failNextConditionalLockWrite;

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
    return SyncRemoteObject(bytes: bytes, etag: computeSha256Hex(bytes));
  }

  @override
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  }) async {
    if (relativePath == SyncRemoteLock.remotePath &&
        failNextConditionalLockWrite) {
      failNextConditionalLockWrite = false;
      return false;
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
  Future<void> deleteFile(String relativePath) =>
      delegate.deleteFile(relativePath);
}

/// Wrapper around [SyncRemoteProvider] that pauses on the N-th `uploadFile`
/// call so widget tests can deterministically observe progress & click Cancel.
final class _GatedSyncProvider implements SyncRemoteProvider {
  _GatedSyncProvider({
    required this.delegate,
    required this.gateOnUploadCount,
    required this.onGateReached,
    required this.gate,
  });

  final SyncRemoteProvider delegate;
  final int gateOnUploadCount;
  final void Function() onGateReached;
  final Future<void> gate;
  int _uploadCalls = 0;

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
    _uploadCalls++;
    if (_uploadCalls == gateOnUploadCount) {
      onGateReached();
      await gate;
    }
    await delegate.uploadFile(relativePath, bytes);
  }

  @override
  Future<void> deleteFile(String relativePath) =>
      delegate.deleteFile(relativePath);
}
