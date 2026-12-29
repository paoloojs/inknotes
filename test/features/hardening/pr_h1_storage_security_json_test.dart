// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/elements/data/elements_repository.dart';
import 'package:ink_notes/features/elements/data/elements_tombstone_store.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/elements/state/elements_providers.dart';
import 'package:ink_notes/features/library/data/library_integrity_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_archive_extractor.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_models.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_security.dart';
import 'package:ink_notes/features/sync/data/inkpack_import_helpers.dart';
import 'package:ink_notes/features/sync/data/secure_credential_store.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

Future<void> _deleteDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var i = 0; i < 6; i++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }
}

Stroke _makeStroke(String id, {double x0 = 10, double y0 = 20}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.0,
  ),
  points: <StrokePoint>[
    StrokePoint(x: x0, y: y0, pressure: 0.5, timestampMicros: 1000),
    StrokePoint(x: x0 + 30, y: y0 + 15, pressure: 0.7, timestampMicros: 2000),
  ],
);

final class _FlakyCredentialStore implements SecureCredentialStore {
  final InMemorySecureCredentialStore backing = InMemorySecureCredentialStore();
  Object? Function(String operation)? errorFactory;
  int deleteCalls = 0;
  int deleteAllCalls = 0;
  int writeCalls = 0;
  int readCalls = 0;

  void _maybeThrow(String op) {
    final err = errorFactory?.call(op);
    if (err is Exception) throw err;
    if (err is Error) throw err;
  }

  @override
  Future<String?> read(String key) async {
    readCalls++;
    _maybeThrow('read');
    return backing.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    writeCalls++;
    _maybeThrow('write');
    await backing.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    deleteCalls++;
    _maybeThrow('delete');
    await backing.delete(key);
  }

  @override
  Future<void> deleteAll() async {
    deleteAllCalls++;
    _maybeThrow('deleteAll');
    await backing.deleteAll();
  }
}

void main() {
  group('PR-H1.1 Credentials & Keystore Hardening', () {
    test('SyncCredentialMigration never leaves secrets in sync_preferences.json.bak and purges pre-existing .bak', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_mig_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final prefsFile = await dirs.syncPreferencesFile();
      final bakFile = PageStorageService.backupFileFor(prefsFile);

      const secretWebDav = 'WEBDAV-SECRET-PLAIN-123';
      const secretClient = 'GOCSPX-CLIENT-SECRET-456';
      const secretAccess = 'ya29.ACCESS-TOKEN-789';

      final legacyJson = jsonEncode(<String, Object?>{
        'version': 1,
        'mode': SyncMode.webdav.name,
        'webdavUrl': 'https://dav.example.com',
        'webdavPassword': secretWebDav,
        'googleDriveClientSecret': secretClient,
        'googleDriveAccessToken': secretAccess,
      });
      await prefsFile.writeAsString(legacyJson, flush: true);
      // Simulate a pre-existing `.bak` that also holds legacy secrets.
      await bakFile.writeAsString(legacyJson, flush: true);

      final credentials = SyncCredentialStore(InMemorySecureCredentialStore());
      final migration = SyncCredentialMigration(
        directories: dirs,
        credentials: credentials,
      );

      final result = await migration.migrateIfNeeded();
      expect(result.didMigrateAny, isTrue);
      expect(result.migratedWebDavPassword, isTrue);
      expect(result.migratedClientSecret, isTrue);
      expect(result.migratedGoogleDriveTokens, isTrue);

      // Neither sync_preferences.json nor .bak may retain any secret.
      expect(await bakFile.exists(), isFalse);
      final scrubbed = await prefsFile.readAsString();
      expect(scrubbed, isNot(contains(secretWebDav)));
      expect(scrubbed, isNot(contains(secretClient)));
      expect(scrubbed, isNot(contains(secretAccess)));

      // Even if an older version left a leaked .bak after prefs was scrubbed,
      // a subsequent migration pass purges it without rewriting prefs.
      await bakFile.writeAsString(legacyJson, flush: true);
      final second = await migration.migrateIfNeeded();
      expect(second.didMigrateAny, isFalse);
      expect(await bakFile.exists(), isFalse);
    });

    test('ResilientSecureCredentialStore recovers primary after transient PlatformException, deletes on primary, and latches only on structural failures', () async {
      final warnings = <String>[];
      final primary = _FlakyCredentialStore();
      final fallback = InMemorySecureCredentialStore();
      final resilient = ResilientSecureCredentialStore(
        primary: primary,
        fallback: fallback,
        onWarning: warnings.add,
      );
      final store = SyncCredentialStore(resilient);

      // Seed primary while healthy.
      await store.writeWebDavPassword('initial-primary-pass');
      expect(
        await primary.backing.read(SyncCredentialStore.webDavPasswordKey),
        'initial-primary-pass',
      );

      // Inject a transient PlatformException (e.g. locked Android Keystore).
      primary.errorFactory = (_) =>
          PlatformException(code: 'LOCKED', message: 'Keystore locked');
      await store.writeGoogleDriveClientSecret('transient-secret');
      expect(resilient.isUsingFallback, isFalse);
      expect(await store.readGoogleDriveClientSecret(), 'transient-secret');

      // Primary recovers: subsequent writes go to primary and clear fallback.
      primary.errorFactory = null;
      await store.writeGoogleDriveClientSecret('recovered-primary-secret');
      expect(
        await primary.backing.read(
          SyncCredentialStore.googleDriveClientSecretKey,
        ),
        'recovered-primary-secret',
      );
      expect(
        await fallback.read(SyncCredentialStore.googleDriveClientSecretKey),
        isNull,
      );

      // Delete operations ALWAYS attempt primary (and clear fallback) so
      // logout never leaves residual secrets in the OS keystore.
      await store.deleteWebDavPassword();
      await store.deleteGoogleDriveClientSecret();
      expect(
        await primary.backing.read(SyncCredentialStore.webDavPasswordKey),
        isNull,
      );
      expect(
        await primary.backing.read(
          SyncCredentialStore.googleDriveClientSecretKey,
        ),
        isNull,
      );
      expect(primary.deleteCalls, greaterThanOrEqualTo(2));

      // Structural failures (UnsupportedError / MissingPluginException)
      // permanently latch fallback.
      primary.errorFactory = (_) => UnsupportedError('no OS keystore');
      await store.writeWebDavPassword('fallback-only-pass');
      expect(resilient.isUsingFallback, isTrue);
      final writeCallsAfterLatch = primary.writeCalls;
      final deleteCallsAfterLatch = primary.deleteCalls;

      await store.writeWebDavPassword('fallback-only-pass-2');
      await store.deleteWebDavPassword();
      expect(primary.writeCalls, writeCallsAfterLatch);
      expect(primary.deleteCalls, deleteCallsAfterLatch);

      final missingPrimary = _FlakyCredentialStore()
        ..errorFactory = (_) => MissingPluginException('missing');
      final missingResilient = ResilientSecureCredentialStore(
        primary: missingPrimary,
        onWarning: warnings.add,
      );
      await missingResilient.write('k', 'v');
      expect(missingResilient.isUsingFallback, isTrue);
    });
  });

  group('PR-H1.2 Path Confinement & .inkpack Security', () {
    test('AppDirectories, PageStorageService, and InkpackSecurity reject empty/dot root paths, colons/ADS, control chars, trailing dots/spaces, and reserved Windows device names', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_pth_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final storage = PageStorageService(directories: dirs);

      for (final emptyOrRoot in const <String>['', '.', './.', './', r'.\.']) {
        await expectLater(
          dirs.resolveRelativeFile(emptyOrRoot),
          throwsA(isA<FormatException>()),
          reason: 'resolveRelativeFile must reject "$emptyOrRoot"',
        );
      }

      const unsafeSegments = <String>[
        'page:stream',
        'file.ink:ads',
        'C:foo',
        'bad\x01char',
        'bad\nnewline',
        'bad\x1fctrl',
        'trailing.',
        'trailing ',
        'CON',
        'con.ink',
        'PRN',
        'AUX.json',
        'NUL',
        'nul.tar.gz',
        'COM1',
        'COM1.ink',
        'com9.json',
        'LPT1',
        'lpt9.ink',
      ];

      for (final seg in unsafeSegments) {
        expect(
          () => AppDirectories.normalizeRelativePath('notebooks/nb/$seg'),
          throwsA(isA<FormatException>()),
          reason: 'normalizeRelativePath must reject "$seg"',
        );
        expect(
          () => InkpackSecurity.validateSingleSegment(seg, 'pageId'),
          throwsA(isA<InkpackException>()),
          reason: 'InkpackSecurity.validateSingleSegment must reject "$seg"',
        );
        await expectLater(
          storage.savePageStrokes(
            notebookId: 'nb-safe',
            pageId: seg,
            strokes: <Stroke>[_makeStroke('s1')],
          ),
          throwsA(isA<FormatException>()),
          reason: 'savePageStrokes must reject unsafe pageId "$seg"',
        );
        await expectLater(
          storage.savePageSidecar(
            notebookId: 'nb-safe',
            pageId: seg,
            data: const PageSidecarData(isBookmarked: true),
          ),
          throwsA(isA<FormatException>()),
          reason: 'savePageSidecar must reject unsafe pageId "$seg"',
        );
        await expectLater(
          storage.loadPageSidecar(notebookId: 'nb-safe', pageId: seg),
          throwsA(isA<FormatException>()),
          reason: 'loadPageSidecar must reject unsafe pageId "$seg"',
        );
      }

      // Also reject path traversal in pageId on savePageStrokes / savePageSidecar.
      for (final traversal in const <String>[
        '../escape',
        r'..\escape',
        'a/b',
        '..',
        '.',
      ]) {
        await expectLater(
          storage.savePageStrokes(
            notebookId: 'nb-safe',
            pageId: traversal,
            strokes: <Stroke>[_makeStroke('s1')],
          ),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          storage.savePageSidecar(
            notebookId: 'nb-safe',
            pageId: traversal,
            data: const PageSidecarData(isBookmarked: true),
          ),
          throwsA(isA<FormatException>()),
        );
      }

      // Legitimate names that share prefixes with reserved names remain valid.
      expect(
        AppDirectories.normalizeRelativePath(
          'notebooks/console/pages/com10.ink',
        ),
        'notebooks/console/pages/com10.ink',
      );
    });

    test('InkpackImportHelpers.rewriteSidecarForImport strips cross-notebook image paths not present in availableAssetFileNames', () {
      const sidecar = PageSidecarData(
        objects: <PageObject>[
          ImagePageObject(
            id: 'img-valid',
            x: 10,
            y: 10,
            width: 100,
            height: 80,
            imageRelPath: 'notebooks/source-nb/assets/chart.png',
            fallbackAbsPath: '/tmp/secret.png',
          ),
          ImagePageObject(
            id: 'img-cross-nb',
            x: 20,
            y: 20,
            width: 100,
            height: 80,
            imageRelPath: 'notebooks/victim-nb/assets/private.png',
            fallbackAbsPath: '/etc/passwd',
          ),
        ],
      );

      final rewritten = InkpackImportHelpers.rewriteSidecarForImport(
        sidecar,
        targetNotebookId: 'target-nb',
        availableAssetFileNames: const <String>{'chart.png'},
      );

      final imgValid = rewritten.objects[0] as ImagePageObject;
      final imgCross = rewritten.objects[1] as ImagePageObject;
      expect(imgValid.imageRelPath, 'notebooks/target-nb/assets/chart.png');
      expect(imgValid.fallbackAbsPath, isNull);
      expect(imgCross.imageRelPath, isEmpty);
      expect(imgCross.fallbackAbsPath, isNull);
    });

    test('InkpackArchiveExtractor rejects 0-byte multi-file ZIP bombs exceeding maxEntryCount', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_zip_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final archive = Archive();
      for (var i = 0; i < 25; i++) {
        archive.addFile(ArchiveFile('empty_$i.txt', 0, const <int>[]));
      }
      final zipBytes = ZipEncoder().encode(archive);
      final zipFile = File(p.join(tempDir.path, 'bomb.inkpack'));
      await zipFile.writeAsBytes(zipBytes, flush: true);

      final stagingDir = Directory(p.join(tempDir.path, 'staging'));
      expect(
        () => InkpackArchiveExtractor.extractAndStage(
          archiveFilePath: zipFile.path,
          stagingDirPath: stagingDir.path,
          maxDecompressedBytes: 1024 * 1024,
          maxEntryCount: 10,
        ),
        throwsA(
          isA<InkpackException>().having(
            (e) => e.message,
            'message',
            contains('maximum allowed entry count'),
          ),
        ),
      );
    });
  });

  group('PR-H1.3 Storage Atomicity, .bak Recovery & LibraryIntegrityService', () {
    test('PageStorageService serializes concurrent writes to the same path without .tmp collisions or leftovers', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_con_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final storage = PageStorageService(directories: dirs);

      await Future.wait<void>(<Future<void>>[
        for (var i = 0; i < 12; i++)
          storage.savePageStrokes(
            notebookId: 'nb-race',
            pageId: 'pg-race',
            strokes: <Stroke>[_makeStroke('stroke-$i', x0: i * 5.0)],
          ),
      ]);

      final relPath = PageStorageService.relativeInkPath('nb-race', 'pg-race');
      final loaded = await storage.loadPageStrokesWithRecovery(relPath);
      expect(loaded.wasCorrupted, isFalse);
      expect(loaded.strokes, hasLength(1));

      final pagesDir = await dirs.notebookPagesDir('nb-race');
      final leftoverTemps = pagesDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftoverTemps, isEmpty);
    });

    test('loadPageStrokesWithRecovery treats 0-byte .ink as corrupt and auto-restores from .ink.bak', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_0b_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final storage = PageStorageService(directories: dirs);

      final relPath = await storage.savePageStrokes(
        notebookId: 'nb-zero',
        pageId: 'pg-zero',
        strokes: <Stroke>[_makeStroke('v1-backup')],
      );
      await storage.savePageStrokes(
        notebookId: 'nb-zero',
        pageId: 'pg-zero',
        strokes: <Stroke>[_makeStroke('v2-primary')],
      );

      final inkFile = await storage.resolveFile(relPath);
      await inkFile.writeAsBytes(const <int>[], flush: true);

      final result = await storage.loadPageStrokesWithRecovery(relPath);
      expect(result.wasCorrupted, isTrue);
      expect(result.restoredFromBackup, isTrue);
      expect(result.quarantinedCorruptPath, isNotNull);
      expect(await File(result.quarantinedCorruptPath!).exists(), isTrue);
      expect(result.strokes.map((s) => s.id), <String>['v1-backup']);
    });

    test('loadPageSidecar quarantines corrupt .json and auto-restores from .json.bak (also when primary .json is missing)', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_sc_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final storage = PageStorageService(directories: dirs);

      await storage.savePageSidecar(
        notebookId: 'nb-sc',
        pageId: 'pg-sc',
        data: const PageSidecarData(
          isBookmarked: true,
          outlineTitle: 'Backup Heading v1',
        ),
      );
      await storage.savePageSidecar(
        notebookId: 'nb-sc',
        pageId: 'pg-sc',
        data: const PageSidecarData(
          isBookmarked: true,
          outlineTitle: 'Primary Heading v2',
        ),
      );

      final sidecarFile = await storage.resolveFile(
        PageStorageService.relativeSidecarPath('nb-sc', 'pg-sc'),
      );

      // 1) Corrupt primary `.json` -> quarantined and restored from `.json.bak`.
      await sidecarFile.writeAsString('{corrupt-json', flush: true);
      final restoredFromCorrupt = await storage.loadPageSidecar(
        notebookId: 'nb-sc',
        pageId: 'pg-sc',
      );
      expect(restoredFromCorrupt.isBookmarked, isTrue);
      expect(restoredFromCorrupt.outlineTitle, 'Backup Heading v1');

      final quarantined = sidecarFile.parent
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).contains('.json.corrupt.'))
          .toList();
      expect(quarantined, hasLength(1));

      // 2) Missing primary `.json` with intact `.json.bak` -> auto-restored.
      await sidecarFile.delete();
      expect(await sidecarFile.exists(), isFalse);
      final restoredFromMissing = await storage.loadPageSidecar(
        notebookId: 'nb-sc',
        pageId: 'pg-sc',
      );
      expect(restoredFromMissing.isBookmarked, isTrue);
      expect(restoredFromMissing.outlineTitle, 'Backup Heading v1');
      expect(await sidecarFile.exists(), isTrue);
    });

    test('LibraryIntegrityService eliminates false-positive missing .ink on blank/unannotated PDF pages, recovers valid .ink.tmp, and protects assets when sidecar is unreadable', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_int_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final storage = PageStorageService(directories: dirs);
      final db = LocalDatabase.forTesting(
        NativeDatabase(File(p.join(tempDir.path, 'library.sqlite'))),
      );
      addTearDown(db.close);
      final repo = LibraryRepository(database: db, storage: storage);
      final integrity = LibraryIntegrityService(
        database: db,
        directories: dirs,
        storage: storage,
      );

      // 1) Blank notebook page + unannotated PDF notebook page -> ZERO missing issues.
      await repo.createNotebook(title: 'Blank NB');
      final pdfNb = await repo.createNotebook(title: 'PDF NB');
      final pdfPage = (await repo.getActivePages(pdfNb.id)).single;
      final pdfRel = PageStorageService.relativeSourcePdfPath(pdfNb.id);
      final pdfFile = await storage.resolveFile(pdfRel);
      await pdfFile.parent.create(recursive: true);
      await pdfFile.writeAsBytes(const <int>[
        0x25,
        0x50,
        0x44,
        0x46,
      ], flush: true);
      await (db.update(db.notebooks)..where((n) => n.id.equals(pdfNb.id)))
          .write(NotebooksCompanion(sourcePdfRelPath: drift.Value(pdfRel)));
      await (db.update(db.pages)..where((pg) => pg.id.equals(pdfPage.id)))
          .write(const PagesCompanion(pdfPageNumber: drift.Value(1)));

      final blankReport = await integrity.scan();
      expect(blankReport.isHealthy, isTrue);
      expect(blankReport.missingFiles, isEmpty);

      // 2) Recoverable `.ink.tmp` (primary `.ink` missing) must NOT be flagged
      //    as orphan and must be promoted on repair().
      final tmpNb = await repo.createNotebook(title: 'Temp NB');
      final tmpPage = (await repo.getActivePages(tmpNb.id)).single;
      final tmpInkTarget = await storage.resolveFile(tmpPage.inkFileRelPath);
      await tmpInkTarget.parent.create(recursive: true);
      final validZlib = ZLibCodec(level: 6)
          .encode(InkBinaryCodec.encode(<Stroke>[_makeStroke('from-tmp')]));
      final inkTmp = PageStorageService.tempFileFor(tmpInkTarget);
      await inkTmp.writeAsBytes(validZlib, flush: true);

      final scanWithTmp = await integrity.scan();
      expect(scanWithTmp.orphanFiles, isEmpty);
      expect(scanWithTmp.missingFiles, isEmpty);

      final repairWithTmp = await integrity.repair(report: scanWithTmp);
      expect(repairWithTmp.quarantinedOrphans, isEmpty);
      expect(await tmpInkTarget.exists(), isTrue);
      expect(
        (await storage.loadPageStrokes(tmpPage.inkFileRelPath)).single.id,
        'from-tmp',
      );

      // 3) Unreadable sidecar `.json` (and no readable `.json.bak`) suspends
      //    orphan asset quarantine in that notebook's `assets/` folder.
      final imgNb = await repo.createNotebook(title: 'Corrupt Sidecar NB');
      final imgPage = (await repo.getActivePages(imgNb.id)).single;
      final assetsDir = await dirs.notebookAssetsDir(imgNb.id);
      final referencedAsset = File(p.join(assetsDir.path, 'diagram.png'));
      await referencedAsset.writeAsBytes(const <int>[
        137,
        80,
        78,
        71,
      ], flush: true);

      final sidecarFile = await storage.resolveFile(
        PageStorageService.relativeSidecarPath(imgNb.id, imgPage.id),
      );
      await sidecarFile.parent.create(recursive: true);
      await sidecarFile.writeAsString('{broken sidecar json', flush: true);

      final scanBrokenSidecar = await integrity.scan();
      expect(
        scanBrokenSidecar.orphanFiles.where(
          (o) => o.relativePath.endsWith('diagram.png'),
        ),
        isEmpty,
      );
      final repairBroken = await integrity.repair(report: scanBrokenSidecar);
      expect(repairBroken.quarantinedOrphans, isEmpty);
      expect(await referencedAsset.exists(), isTrue);
    });
  });

  group('PR-H1.4 Defensive JSON Parsing & Geometry Sanitization', () {
    test('PageSidecarData & PageObject.fromJson handle wrong types and non-finite/non-positive geometry across all 7 subtypes and TextStyleSpan without dropping valid sibling objects', () {
      final rawSidecar = jsonEncode(<String, Object?>{
        'version': 1,
        'rotationQuarterTurns': 'not-a-number',
        'isBookmarked': 1,
        'isConflictCopy': 'yes',
        'conflictSourcePageIndex': -3,
        'objects': <Object?>[
          // Bad object with wrong id type -> skipped cleanly.
          <String, Object?>{'type': 'shape', 'id': 42, 'isLocked': 1},
          // Shape with wrong field types and non-positive width/strokeWidth.
          <String, Object?>{
            'type': 'shape',
            'id': 's1',
            'x': 'bad',
            'y': null,
            'width': -10,
            'height': 0,
            'zIndex': 'nope',
            'isLocked': 1,
            'rotationRadians': 'bad',
            'shapeKind': 99,
            'strokeColorArgb': 'red',
            'strokeWidth': 0,
            'fillColorArgb': 'blue',
            'colorFollowsTheme': 'true',
            'lineStyle': 7,
            'axesMode': 3,
            'axesTicks': 'lots',
            'vectorStart': <Object?>['x', 0.5],
            'vectorEnd': <Object?>[0.5, 'y'],
            'bracketOrientation': 123,
            'polylinePoints': <Object?>[
              <Object?>['bad', 0.1],
              <Object?>[0.2, 0.3],
            ],
            'polylineClosed': 'yes',
          },
          // Text with wrong types & malformed spans.
          <String, Object?>{
            'type': 'text',
            'id': 't1',
            'width': 0,
            'height': -5,
            'text': 'Hello',
            'fontSize': -12,
            'isBold': 1,
            'align': 42,
            'colorArgb': 'black',
            'fontFamily': 999,
            'spans': <Object?>[
              <String, Object?>{
                'start': 0,
                'end': 3,
                'isBold': true,
                'fontSize': -4,
              },
              <String, Object?>{'start': 'a', 'end': 'b'},
            ],
          },
          // Image with wrong types & invalid geometry.
          <String, Object?>{
            'type': 'image',
            'id': 'i1',
            'width': -1,
            'height': 0,
            'imageRelPath': 123,
            'fallbackAbsPath': false,
          },
          // Sticky note with wrong types & invalid fontSize.
          <String, Object?>{
            'type': 'sticky',
            'id': 'st1',
            'width': 0,
            'height': -20,
            'text': 123,
            'noteColor': 5,
            'fontSize': 0,
          },
          // Equation with wrong types & invalid fontSizePt.
          <String, Object?>{
            'type': 'equation',
            'id': 'eq1',
            'width': -50,
            'height': 0,
            'latex': 123,
            'colorArgb': 'green',
            'colorFollowsTheme': 0,
            'fontSizePt': -8,
          },
          // Tape with wrong types & invalid geometry.
          <String, Object?>{
            'type': 'tape',
            'id': 'tp1',
            'width': 0,
            'height': -1,
            'colorArgb': 'amber',
            'isRevealed': 'yes',
            'label': 77,
          },
          // Internal link with wrong types & invalid geometry.
          <String, Object?>{
            'type': 'internal_link',
            'id': 'lk1',
            'width': 0,
            'height': -2,
            'label': 99,
            'colorArgb': 'blue',
          },
        ],
      });

      final sidecar = PageSidecarData.decodeJson(rawSidecar);
      expect(sidecar.rotationQuarterTurns, 0);
      expect(sidecar.isBookmarked, isFalse);
      expect(sidecar.isConflictCopy, isFalse);
      expect(sidecar.conflictSourcePageIndex, isNull);
      expect(sidecar.objects, hasLength(7));

      for (final obj in sidecar.objects) {
        expect(obj.x.isFinite, isTrue);
        expect(obj.y.isFinite, isTrue);
        expect(obj.width.isFinite && obj.width > 0, isTrue);
        expect(obj.height.isFinite && obj.height > 0, isTrue);
        expect(obj.rotationRadians.isFinite, isTrue);
      }

      final shape = sidecar.objects[0] as ShapePageObject;
      expect(shape.strokeWidth, greaterThan(0));
      expect(shape.polylinePoints, hasLength(1));

      final text = sidecar.objects[1] as TextPageObject;
      expect(text.fontSize, greaterThan(0));
      expect(text.spans, hasLength(1));

      final sticky = sidecar.objects[3] as StickyNotePageObject;
      expect(sticky.fontSize, greaterThan(0));

      final eq = sidecar.objects[4] as EquationPageObject;
      expect(eq.fontSizePt, greaterThan(0));

      // Direct NaN/Infinity tests on PageObject.fromJson & TextStyleSpan.fromJson.
      final nanShape = PageObject.fromJson(<String, Object?>{
        'type': 'shape',
        'id': 'nan-s',
        'x': double.nan,
        'y': double.infinity,
        'width': double.nan,
        'height': double.negativeInfinity,
        'zIndex': double.nan,
        'rotationRadians': double.infinity,
        'strokeColorArgb': double.nan,
        'strokeWidth': double.nan,
        'axesTicks': double.infinity,
      }) as ShapePageObject?;
      expect(nanShape, isNotNull);
      expect(nanShape!.x.isFinite, isTrue);
      expect(nanShape.y.isFinite, isTrue);
      expect(nanShape.width, greaterThan(0));
      expect(nanShape.height, greaterThan(0));
      expect(nanShape.rotationRadians.isFinite, isTrue);
      expect(nanShape.strokeWidth, greaterThan(0));

      final nanSpan = TextStyleSpan.fromJson(<String, Object?>{
        'start': 0,
        'end': 5,
        'isBold': true,
        'colorValue': double.nan,
        'highlightColorValue': double.infinity,
        'fontSize': double.nan,
      });
      expect(nanSpan, isNotNull);
      expect(nanSpan!.colorValue, isNull);
      expect(nanSpan.highlightColorValue, isNull);
      expect(nanSpan.fontSize, isNull);
    });

    test('ElementsRepository preserves valid elements when elements/index.json contains a malformed entry', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_eidx_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final repo = ElementsRepository(directories: dirs);

      final elem = ReusableElement.fromSelection(
        id: 'valid-elem',
        title: 'Resistor',
        strokes: <Stroke>[_makeStroke('r1')],
        now: DateTime.utc(2026, 5, 1),
      );
      await repo.saveElement(elem);

      // Inject a malformed entry with wrong field types into index.json.
      final indexFile = File(
        p.join((await repo.elementsDir()).path, 'index.json'),
      );
      final parsed =
          jsonDecode(await indexFile.readAsString()) as Map<String, Object?>;
      final list = List<Object?>.of(parsed['elements']! as List<Object?>);
      list.insert(0, <String, Object?>{
        'id': 'broken-elem',
        'title': 12345,
        'category': 999,
        'width': 'not-num',
        'height': false,
        'strokeCount': 'many',
        'objectCount': <String>[],
      });
      list.insert(0, <String, Object?>{
        'id': 42,
        'category': <String, Object?>{},
      });
      parsed['elements'] = list;
      await indexFile.writeAsString(jsonEncode(parsed), flush: true);

      final loaded = await repo.listElements();
      expect(loaded.map((e) => e.id), contains('valid-elem'));
    });

    test('EditorPreferencesStore preserves valid preferences when enum fields have non-String JSON types', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_pref_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final store = EditorPreferencesStore(directories: dirs);
      final prefsFile = await dirs.preferencesFile();
      await prefsFile.writeAsString(
        jsonEncode(<String, Object?>{
          'version': 1,
          'penWidth': 6.5,
          'keepScreenOn': true,
          'eraserMode': 123,
          'lassoMode': true,
          'paperTemplate': <int>[1, 2],
          'pageBackground': <String, Object?>{'bad': true},
          'pdfReadingFilter': 0,
          'language': 42,
          'highlighterTip': false,
          'pageLayoutMode': 99,
          'stylusSideButtonAction': 1,
          'textBoxDefaults': <String, Object?>{
            'fontSize': 24.0,
            'isBold': true,
            'align': 999,
            'fontFamily': false,
          },
        }),
        flush: true,
      );

      final loaded = await store.load();
      expect(loaded.penWidth, 6.5);
      expect(loaded.keepScreenOn, isTrue);
      expect(loaded.textBoxDefaults.fontSize, 24.0);
      expect(loaded.textBoxDefaults.isBold, isTrue);
      expect(loaded.textBoxDefaults.align, TextObjectAlign.left);
      expect(loaded.textBoxDefaults.fontFamily, TextObjectFontFamily.sans);
    });
  });

  group('PR-H1.5 Elements Durability, Concurrency & ID Unification', () {
    test('ElementsTombstoneStore serializes concurrent loadAllWithReport/recordDeletion and recovers from .bak', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_tmb_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final store = ElementsTombstoneStore(directories: dirs);

      await Future.wait<void>(<Future<void>>[
        for (var i = 0; i < 8; i++)
          store.recordDeletion('elem-$i').then((_) {}),
        for (var i = 0; i < 8; i++) store.loadAllWithReport().then((_) {}),
      ]);

      final afterConcurrent = await store.loadAllWithReport();
      expect(afterConcurrent.wasCorrupted, isFalse);
      expect(afterConcurrent.tombstones.keys, hasLength(8));

      // Record one more so `.bak` is guaranteed to contain all 8 prior tombstones.
      await store.recordDeletion('elem-8');
      final tombstoneFile = await dirs.syncElementsTombstonesFile();
      final bakFile = File('${tombstoneFile.path}.bak');
      expect(await bakFile.exists(), isTrue);

      // Corrupt primary file -> must quarantine primary and recover from .bak.
      await tombstoneFile.writeAsString('{truncated', flush: true);
      final recovered = await store.loadAllWithReport();
      expect(recovered.wasCorrupted, isTrue);
      expect(recovered.quarantinedFilePath, isNotNull);
      expect(recovered.tombstones.keys, contains('elem-0'));
      expect(recovered.tombstones.keys, contains('elem-7'));

      // Missing primary with valid `.bak` -> auto-restored.
      await tombstoneFile.delete();
      final fromMissing = await store.loadAllWithReport();
      expect(fromMissing.tombstones.keys, contains('elem-0'));
      expect(await tombstoneFile.exists(), isTrue);
    });

    test('ElementsRepository unifies strict ID validation, rejects ghost empty elements on missing payloads, and updates index.json before deleting payloads', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_erp_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final repo = ElementsRepository(directories: dirs);

      const badIds = <String>[
        ' leading',
        'trailing ',
        'trailing.',
        'bad*star',
        'bad?q',
        'bad"quote',
        'bad<lt',
        'bad>gt',
        'bad|pipe',
        'bad:colon',
        'CON',
        'NUL',
        'COM1.ink',
        'foo.sqlite',
        'FOO.SQLITE.bak',
        'a/b',
        '../x',
      ];
      for (final id in badIds) {
        expect(
          ElementsRepository.isValidElementId(id),
          isFalse,
          reason: 'ElementsRepository.isValidElementId must reject "$id"',
        );
        expect(
          ElementTombstone.isValidElementTombstoneId(id),
          isFalse,
          reason: 'ElementTombstone must reject "$id"',
        );
      }

      // Missing payload files for an element with strokeCount > 0 must NOT
      // produce an empty ghost element.
      final elem = ReusableElement.fromSelection(
        id: 'ghost-check',
        title: 'Circuit',
        strokes: <Stroke>[_makeStroke('s1')],
        now: DateTime.utc(2026, 5, 2),
      );
      await repo.saveElement(elem);

      final dir = await repo.elementsDir();
      final inkFile = File(p.join(dir.path, 'ghost-check.ink'));
      expect(await inkFile.exists(), isTrue);
      await inkFile.delete();

      expect(await repo.getElement('ghost-check'), isNull);
      expect(await repo.listElements(), isEmpty);

      // Save another element and verify delete removes it cleanly from index
      // and payloads + records tombstone without error.
      final elem2 = ReusableElement.fromSelection(
        id: 'clean-delete',
        title: 'OpAmp',
        strokes: <Stroke>[_makeStroke('s2')],
        now: DateTime.utc(2026, 5, 3),
      );
      await repo.saveElement(elem2);
      final deleted = await repo.deleteElement('clean-delete');
      expect(deleted, isTrue);
      expect(await repo.getElement('clean-delete'), isNull);
      expect(
        await File(p.join(dir.path, 'clean-delete.ink')).exists(),
        isFalse,
      );
      // Verify index.json is updated before payload deletion: even if a
      // payload handle is busy (blocking File.delete on Windows), index.json
      // is already scrubbed so no dangling entry remains.
      final elem3 = ReusableElement.fromSelection(
        id: 'order-check',
        title: 'Inductor',
        strokes: <Stroke>[_makeStroke('s3')],
        now: DateTime.utc(2026, 5, 4),
      );
      await repo.saveElement(elem3);
      final busyInk = File(p.join(dir.path, 'order-check.ink'));
      final handle = await busyInk.open();
      try {
        final removed = await repo.deleteElement('order-check');
        expect(removed, isTrue);
        final rawIndex = await File(p.join(dir.path, 'index.json'))
            .readAsString();
        expect(rawIndex, isNot(contains('order-check')));
      } finally {
        await handle.close();
      }
    });

    test('ElementsListNotifier discards stale slow reload snapshot after a faster deleteElement', () async {
      final tempDir = await Directory.systemTemp.createTemp('ink_pr_h1_prv_');
      addTearDown(() => _deleteDirSafely(tempDir));

      final dirs = AppDirectories(overrideRootDir: tempDir);
      Completer<void>? slowGate;
      final repo = ElementsRepository(
        directories: dirs,
        onAfterListElementsForTesting: () async {
          final gate = slowGate;
          if (gate != null) {
            slowGate = null;
            await gate.future;
          }
        },
      );

      final elem = ReusableElement.fromSelection(
        id: 'race-elem',
        title: 'Diode',
        strokes: <Stroke>[_makeStroke('d1')],
        now: DateTime.utc(2026, 5, 4),
      );
      await repo.saveElement(elem);

      final container = ProviderContainer(
        overrides: [elementsRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final initial = await container.read(elementsListProvider.future);
      expect(initial.map((e) => e.id), <String>['race-elem']);

      // Start a slow reload that captures the pre-delete snapshot and pauses.
      final gate = Completer<void>();
      slowGate = gate;
      final notifier = container.read(elementsListProvider.notifier);
      final slowReloadFuture = notifier.reload();

      // Allow the slow reload to capture its stale pre-delete snapshot.
      await Future<void>.delayed(const Duration(milliseconds: 25));

      // Now complete a fast delete while the slow reload is still in flight.
      final deleted = await notifier.deleteElement('race-elem');
      expect(deleted, isTrue);
      expect(container.read(elementsListProvider).value, isEmpty);

      // Unblock the slow reload: its stale snapshot MUST be discarded.
      gate.complete();
      await slowReloadFuture;

      expect(container.read(elementsListProvider).value, isEmpty);
    });
  });
}
