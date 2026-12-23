// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_integrity_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/domain/manifest_compatibility.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_report_message_formatter.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/app_localizations_en.dart';
import 'package:ink_notes/l10n/app_localizations_it.dart';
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

Uint8List _buildRawInkHeader({required int version, int strokeCount = 0}) {
  final data = ByteData(10)
    ..setUint8(0, 0x49) // 'I'
    ..setUint8(1, 0x4E) // 'N'
    ..setUint8(2, 0x4B) // 'K'
    ..setUint8(3, 0x31) // '1'
    ..setUint16(4, version, Endian.little)
    ..setUint32(6, strokeCount, Endian.little);
  return data.buffer.asUint8List();
}

Uint8List _buildZlibFutureInk({int version = 99}) {
  final raw = _buildRawInkHeader(version: version, strokeCount: 0);
  final compressed = ZLibCodec(level: 6).encode(raw);
  return compressed is Uint8List ? compressed : Uint8List.fromList(compressed);
}

Uint8List _buildZlibValidV4Ink(Stroke stroke) {
  final raw = InkBinaryCodec.encode(<Stroke>[stroke]);
  final compressed = ZLibCodec(level: 6).encode(raw);
  return compressed is Uint8List ? compressed : Uint8List.fromList(compressed);
}

Stroke _sampleStroke(String id) => Stroke(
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
  points: const <StrokePoint>[
    StrokePoint(x: 12.0, y: 18.0, pressure: 0.5, timestampMicros: 1000),
    StrokePoint(x: 42.0, y: 36.0, pressure: 0.7, timestampMicros: 2500),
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

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group(
    '1. InkBinaryCodec UnsupportedFormatVersionException vs FormatException',
    () {
      test('throws UnsupportedFormatVersionException (not FormatException) for future versions', () {
        for (final futureVersion in <int>[
          InkBinaryCodec.currentVersion + 1,
          99,
          65535,
        ]) {
          final raw = _buildRawInkHeader(version: futureVersion);
          expect(
            () => InkBinaryCodec.decode(raw),
            throwsA(
              isA<UnsupportedFormatVersionException>()
                  .having((e) => e.foundVersion, 'foundVersion', futureVersion)
                  .having(
                    (e) => e.maxSupportedVersion,
                    'maxSupportedVersion',
                    InkBinaryCodec.currentVersion,
                  )
                  .having(
                    (e) => e is FormatException,
                    'isFormatException',
                    false,
                  ),
            ),
          );

          final zlibBytes = _buildZlibFutureInk(version: futureVersion);
          expect(
            () => InkBinaryCodec.decodeZlib(zlibBytes),
            throwsA(
              isA<UnsupportedFormatVersionException>().having(
                (e) => e.foundVersion,
                'foundVersion',
                futureVersion,
              ),
            ),
          );
        }
      });

      test(
        'keeps throwing FormatException for version 0 and corrupt payloads',
        () {
          final zeroVersion = _buildRawInkHeader(version: 0);
          expect(
            () => InkBinaryCodec.decode(zeroVersion),
            throwsA(isA<FormatException>()),
          );
          expect(
            () => InkBinaryCodec.decode(Uint8List.fromList(<int>[1, 2, 3, 4])),
            throwsA(isA<FormatException>()),
          );
        },
      );
    },
  );

  group('2. PageStorageService & LibraryIntegrityService never quarantine future .ink', () {
    test('PageStorageService leaves future .ink, .bak, and .tmp untouched with zero quarantine', () async {
      final device = await _TestDevice.create('ink_future_storage_');
      try {
        const nbId = 'nb-future';
        const pageId = 'page-future';
        final relPath = PageStorageService.relativeInkPath(nbId, pageId);
        final pagesDir = await device.dirs.notebookPagesDir(nbId);
        final inkFile = File(p.join(pagesDir.path, '$pageId.ink'));
        final bakFile = PageStorageService.backupFileFor(inkFile);
        final tmpFile = PageStorageService.tempFileFor(inkFile);

        final futureBytes = _buildZlibFutureInk(version: 99);
        final validBakBytes = _buildZlibValidV4Ink(_sampleStroke('bak-1'));

        await inkFile.writeAsBytes(futureBytes, flush: true);
        await bakFile.writeAsBytes(validBakBytes, flush: true);
        await tmpFile.writeAsBytes(futureBytes, flush: true);

        final result = await device.storage.loadPageStrokesWithRecovery(
          relPath,
        );

        expect(result.unsupportedFormatVersion, isTrue);
        expect(result.unsupportedVersionFound, 99);
        expect(result.maxSupportedVersion, InkBinaryCodec.currentVersion);
        expect(result.wasCorrupted, isFalse);
        expect(result.restoredFromBackup, isFalse);
        expect(result.strokes, isEmpty);

        // Original future-version .ink, .bak, and .tmp must be intact.
        expect(await inkFile.exists(), isTrue);
        expect(await inkFile.readAsBytes(), equals(futureBytes));
        expect(await bakFile.readAsBytes(), equals(validBakBytes));
        expect(await tmpFile.exists(), isTrue);

        final corruptFiles = pagesDir
            .listSync()
            .where((e) => p.basename(e.path).contains('.corrupt.'))
            .toList();
        expect(corruptFiles, isEmpty);
      } finally {
        await device.dispose();
      }
    });

    test('LibraryIntegrityService scan & repair never quarantine or restore .bak over future .ink', () async {
      final device = await _TestDevice.create('ink_future_integrity_');
      try {
        final nb = await device.repo.createNotebook(title: 'Future NB');
        final page = (await device.repo.getActivePages(nb.id)).first;
        final inkFile = await device.storage.resolveFile(page.inkFileRelPath);
        final bakFile = PageStorageService.backupFileFor(inkFile);

        final futureBytes = _buildZlibFutureInk(version: 42);
        final validBakBytes = _buildZlibValidV4Ink(_sampleStroke('bak-int'));
        await inkFile.parent.create(recursive: true);
        await inkFile.writeAsBytes(futureBytes, flush: true);
        await bakFile.writeAsBytes(validBakBytes, flush: true);

        final integrity = LibraryIntegrityService(
          database: device.db,
          directories: device.dirs,
          storage: device.storage,
        );

        final report = await integrity.scan();
        expect(report.recoverableCorruptPages, isEmpty);

        final repairResult = await integrity.repair(report: report);
        expect(repairResult.restoredPages, isEmpty);
        expect(await inkFile.readAsBytes(), equals(futureBytes));

        final corruptFiles = inkFile.parent
            .listSync()
            .where((e) => p.basename(e.path).contains('.corrupt.'))
            .toList();
        expect(corruptFiles, isEmpty);
      } finally {
        await device.dispose();
      }
    });
  });

  group('3. Hydration + Autosave write protection for future .ink', () {
    test('NotebookEditorController emits unsupportedFormatVersion notice and blocks autosave overwrite', () async {
      final device = await _TestDevice.create('ink_future_autosave_');
      try {
        final nb = await device.repo.createNotebook(title: 'Future Editor');
        final pageRecord = (await device.repo.getActivePages(nb.id)).first;
        final inkFile = await device.storage.resolveFile(
          pageRecord.inkFileRelPath,
        );
        final futureBytes = _buildZlibFutureInk(version: 77);
        await inkFile.parent.create(recursive: true);
        await inkFile.writeAsBytes(futureBytes, flush: true);

        final controller = NotebookEditorController(
          notebookId: nb.id,
          repository: device.repo,
        );
        try {
          await controller.loadPersistedNotebook();
          await controller.ensurePageLoaded(0);

          final notice = controller.lastCorruptionNotice.value;
          expect(notice, isNotNull);
          expect(notice!.unsupportedFormatVersion, isTrue);
          expect(notice.foundFormatVersion, 77);
          expect(
            notice.maxSupportedFormatVersion,
            InkBinaryCodec.currentVersion,
          );

          final activePage = controller.pages.first;
          expect(activePage.isInkWriteProtected, isTrue);

          // Simulate user attempting to draw on the write-protected page and
          // triggering autosave flush: disk file MUST remain byte-identical.
          activePage.canvasController.startPointer(
            pointerId: 1,
            pagePos: const Vec2(20, 20),
            pressure: 0.5,
            hasHardwarePressure: true,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 1000,
            kind: PointerDeviceKind.stylus,
            toolState: const EditorToolState(),
          );
          activePage.canvasController.updatePointer(
            pointerId: 1,
            pagePos: const Vec2(60, 45),
            pressure: 0.6,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 9000,
            kind: PointerDeviceKind.stylus,
          );
          activePage.canvasController.endPointer(
            pointerId: 1,
            pagePos: const Vec2(90, 55),
            pressure: 0.4,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: 17000,
          );
          await controller.flushPendingSaves();

          expect(await inkFile.readAsBytes(), equals(futureBytes));
        } finally {
          controller.dispose();
        }
      } finally {
        await device.dispose();
      }
    });
  });

  group('4. NotebookManifest minReaderVersion & ManifestSyncEngine safety', () {
    test('NotebookManifest omits minReaderVersion when null and ManifestCompatibility checks reader bounds', () {
      final now = DateTime.utc(2026, 12, 17);
      final standard = NotebookManifest(
        notebookId: 'nb-1',
        title: 'Standard',
        createdAt: now,
        updatedAt: now,
      );
      expect(standard.schemaVersion, 1);
      expect(standard.minReaderVersion, isNull);
      expect(standard.toJson().containsKey('minReaderVersion'), isFalse);
      expect(ManifestCompatibility.check(standard).isSupported, isTrue);

      final futureMinReader = standard.copyWith(minReaderVersion: 2);
      final roundTripped = NotebookManifest.decodeJson(
        futureMinReader.encodeJson(),
      );
      expect(roundTripped.schemaVersion, 1);
      expect(roundTripped.minReaderVersion, 2);
      final compat = ManifestCompatibility.check(roundTripped);
      expect(compat.isSupported, isFalse);
      expect(compat.foundVersion, 2);
      expect(compat.maxSupportedVersion, NotebookManifest.currentReaderVersion);

      // Future schemaVersion=2 that explicitly declares minReaderVersion=1
      // must remain readable by v1 clients.
      final forwardCompatible = NotebookManifest.decodeJson(
        jsonEncode(<String, Object?>{
          'schemaVersion': 2,
          'minReaderVersion': 1,
          'notebookId': 'nb-compat',
          'title': 'Forward Compat',
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
          'pages': const <Object?>[],
          'assetHashes': const <String, Object?>{},
        }),
      );
      expect(
        ManifestCompatibility.check(forwardCompatible).isSupported,
        isTrue,
      );
    });

    test('ManifestSyncEngine skips remote notebook with minReaderVersion > 1 while converging other notebooks A<->B', () async {
      final devA = await _TestDevice.create('sync_compat_a_');
      final devB = await _TestDevice.create('sync_compat_b_');
      final remoteDir = await Directory.systemTemp.createTemp(
        'sync_compat_remote_',
      );
      try {
        final remoteProvider = LocalFolderSyncProvider(
          rootDirectory: remoteDir,
        );
        final now = DateTime.utc(2026, 12, 17, 12, 0);

        // Seed a future-manifest notebook directly on the remote.
        const futureNbId = 'nb-future-manifest';
        final futureManifest = NotebookManifest(
          schemaVersion: 1,
          minReaderVersion: 2,
          notebookId: futureNbId,
          title: 'Future Reader Notebook',
          createdAt: now,
          updatedAt: now,
        );
        final futureManifestBytes = Uint8List.fromList(
          utf8.encode(futureManifest.encodeJson()),
        );
        await remoteProvider.uploadFile(
          'notebooks/$futureNbId/manifest.json',
          futureManifestBytes,
        );

        // Create a normal notebook on Device A.
        final normalNb = await devA.repo.createNotebook(title: 'Normal NB');
        final normalPage = (await devA.repo.getActivePages(normalNb.id)).first;
        await devA.repo.savePageInk(
          notebookId: normalNb.id,
          pageId: normalPage.id,
          strokes: <Stroke>[_sampleStroke('s-normal')],
        );

        final engineA = ManifestSyncEngine(
          repository: devA.repo,
          storage: devA.storage,
        );
        final engineB = ManifestSyncEngine(
          repository: devB.repo,
          storage: devB.storage,
        );

        final reportA = await engineA.syncWith(remoteProvider);
        expect(reportA.hasErrors, isFalse);
        expect(reportA.unsupportedFormatWarningsCount, 1);
        expect(
          reportA.warnings.any(
            (w) =>
                w.kind == SyncWarningKind.unsupportedFormatVersion &&
                w.notebookId == futureNbId &&
                w.foundFormatVersion == 2,
          ),
          isTrue,
        );
        // Future notebook was NOT downloaded locally and remote was NOT modified.
        expect(await devA.repo.getNotebook(futureNbId), isNull);
        expect(
          await remoteProvider.downloadFile(
            'notebooks/$futureNbId/manifest.json',
          ),
          equals(futureManifestBytes),
        );

        // Device B syncs: skips future notebook cleanly AND receives Normal NB.
        final reportB = await engineB.syncWith(remoteProvider);
        expect(reportB.hasErrors, isFalse);
        expect(reportB.unsupportedFormatWarningsCount, 1);
        expect(await devB.repo.getNotebook(futureNbId), isNull);
        final syncedNormalB = await devB.repo.getNotebook(normalNb.id);
        expect(syncedNormalB, isNotNull);
        expect(syncedNormalB!.title, 'Normal NB');
      } finally {
        await devA.dispose();
        await devB.dispose();
        await _deleteTempDirSafely(remoteDir);
      }
    });

    test('ManifestSyncEngine skips remote notebook containing future INK1 v99 page without touching local files', () async {
      final devA = await _TestDevice.create('sync_ink_future_a_');
      final devB = await _TestDevice.create('sync_ink_future_b_');
      final remoteDir = await Directory.systemTemp.createTemp(
        'sync_ink_future_remote_',
      );
      try {
        final remoteProvider = LocalFolderSyncProvider(
          rootDirectory: remoteDir,
        );
        final now = DateTime.utc(2026, 12, 17, 13, 0);

        // Seed a shared notebook locally on devA with valid ink + backup,
        // then simulate another newer client upgrading its remote .ink to v99.
        final sharedNb = await devA.repo.createNotebook(title: 'Shared NB');
        final sharedPage = (await devA.repo.getActivePages(sharedNb.id)).first;
        await devA.repo.savePageInk(
          notebookId: sharedNb.id,
          pageId: sharedPage.id,
          strokes: <Stroke>[_sampleStroke('local-v4')],
        );
        final localInkFile = await devA.storage.resolveFile(
          sharedPage.inkFileRelPath,
        );
        final localInkBefore = await localInkFile.readAsBytes();
        final localBakFile = PageStorageService.backupFileFor(localInkFile);
        await localBakFile.writeAsBytes(localInkBefore, flush: true);

        final futureInkBytes = _buildZlibFutureInk(version: 99);
        final futureInkSha = sha256.convert(futureInkBytes).toString();
        await remoteProvider.uploadFile(
          'notebooks/${sharedNb.id}/pages/${sharedPage.id}.ink',
          futureInkBytes,
        );
        final remoteSharedManifest = NotebookManifest(
          schemaVersion: 1,
          notebookId: sharedNb.id,
          title: 'Shared NB',
          createdAt: sharedNb.createdAt,
          updatedAt: now.add(const Duration(minutes: 5)),
          pages: <ManifestPageEntry>[
            ManifestPageEntry(
              id: sharedPage.id,
              pageIndex: 0,
              widthPt: sharedPage.widthPt,
              heightPt: sharedPage.heightPt,
              templateType: sharedPage.style.template.name,
              backgroundType: sharedPage.style.background.name,
              inkSha256: futureInkSha,
              updatedAt: now.add(const Duration(minutes: 5)),
            ),
          ],
        );
        await remoteProvider.uploadFile(
          'notebooks/${sharedNb.id}/manifest.json',
          Uint8List.fromList(utf8.encode(remoteSharedManifest.encodeJson())),
        );

        // Also add a normal notebook on devA to prove convergence continues.
        final normalNb = await devA.repo.createNotebook(title: 'Healthy NB');
        final normalPage = (await devA.repo.getActivePages(normalNb.id)).first;
        await devA.repo.savePageInk(
          notebookId: normalNb.id,
          pageId: normalPage.id,
          strokes: <Stroke>[_sampleStroke('healthy-1')],
        );

        final engineA = ManifestSyncEngine(
          repository: devA.repo,
          storage: devA.storage,
        );
        final engineB = ManifestSyncEngine(
          repository: devB.repo,
          storage: devB.storage,
        );

        final reportA = await engineA.syncWith(remoteProvider);
        expect(reportA.hasErrors, isFalse);
        expect(reportA.unsupportedFormatWarningsCount, 1);
        expect(
          reportA.warnings.any(
            (w) =>
                w.kind == SyncWarningKind.unsupportedFormatVersion &&
                w.notebookId == sharedNb.id &&
                w.foundFormatVersion == 99,
          ),
          isTrue,
        );
        // Local .ink and .bak remain untouched and zero quarantine created.
        expect(await localInkFile.readAsBytes(), equals(localInkBefore));
        expect(await localBakFile.readAsBytes(), equals(localInkBefore));
        final corruptFiles = localInkFile.parent
            .listSync()
            .where((e) => p.basename(e.path).contains('.corrupt.'))
            .toList();
        expect(corruptFiles, isEmpty);

        // Healthy NB converged to devB.
        final reportB = await engineB.syncWith(remoteProvider);
        expect(reportB.hasErrors, isFalse);
        expect(reportB.unsupportedFormatWarningsCount, 1);
        expect(await devB.repo.getNotebook(normalNb.id), isNotNull);
      } finally {
        await devA.dispose();
        await devB.dispose();
        await _deleteTempDirSafely(remoteDir);
      }
    });
  });

  group('5. InkpackService & localized EN/IT messaging', () {
    test('InkpackService throws UnsupportedFormatVersionException for future INK1 page without mutating library', () async {
      final device = await _TestDevice.create('inkpack_future_');
      try {
        const nbId = 'nb-pack-future';
        const pageId = 'page-pack-future';
        final now = DateTime.utc(2026, 12, 17).toIso8601String();
        final futureInk = _buildZlibFutureInk(version: 88);
        final inkSha = sha256.convert(futureInk).toString();

        final archive = Archive();
        final rootMeta = utf8.encode(
          jsonEncode(<String, Object?>{
            'formatVersion': 1,
            'scope': 'notebook',
            'exportedAt': now,
            'folders': const <Object?>[],
            'notebookIds': <String>[nbId],
          }),
        );
        final nbManifest = utf8.encode(
          jsonEncode(<String, Object?>{
            'schemaVersion': 1,
            'notebookId': nbId,
            'title': 'Future Pack NB',
            'folderPath': const <String>[],
            'notebookType': 'notebook',
            'coverColorArgb': 0xFF1E293B,
            'defaultTemplate': 'dotted',
            'defaultBackground': 'white',
            'isFavorite': false,
            'isPinned': false,
            'createdAt': now,
            'updatedAt': now,
            'pages': <Map<String, Object?>>[
              <String, Object?>{
                'id': pageId,
                'pageIndex': 0,
                'widthPt': 595.0,
                'heightPt': 842.0,
                'templateType': 'dotted',
                'backgroundType': 'white',
                'inkSha256': inkSha,
                'updatedAt': now,
              },
            ],
            'assetHashes': const <String, Object?>{},
          }),
        );
        archive.addFile(ArchiveFile('inkpack.json', rootMeta.length, rootMeta));
        archive.addFile(
          ArchiveFile(
            'notebooks/$nbId/manifest.json',
            nbManifest.length,
            nbManifest,
          ),
        );
        archive.addFile(
          ArchiveFile(
            'notebooks/$nbId/pages/$pageId.ink',
            futureInk.length,
            futureInk,
          ),
        );

        final zipBytes = ZipEncoder().encode(archive);
        final archiveFile = File(p.join(device.rootDir.path, 'future.inkpack'));
        await archiveFile.writeAsBytes(zipBytes, flush: true);

        final service = InkpackService(
          repository: device.repo,
          storage: device.storage,
        );

        await expectLater(
          () => service.importInkpack(archiveFilePath: archiveFile.path),
          throwsA(
            isA<UnsupportedFormatVersionException>()
                .having((e) => e.foundVersion, 'foundVersion', 88)
                .having(
                  (e) => e.maxSupportedVersion,
                  'maxSupportedVersion',
                  InkBinaryCodec.currentVersion,
                ),
          ),
        );
        expect(await device.repo.getAllActiveNotebooks(), isEmpty);
      } finally {
        await device.dispose();
      }
    });

    test('SyncReportMessageFormatter & Inkpack error formatter output localized EN/IT update notices', () {
      final report = SyncReport(
        uploadedNotebooks: 0,
        downloadedNotebooks: 1,
        uploadedPages: 0,
        downloadedPages: 1,
        conflictsCreated: const <SyncConflictRecord>[],
        errors: const <String>[],
        warnings: const <SyncWarning>[
          SyncWarning(
            kind: SyncWarningKind.unsupportedFormatVersion,
            notebookId: 'nb-future',
            message: 'unsupported_format_version:99',
            foundFormatVersion: 99,
            maxSupportedFormatVersion: 4,
          ),
        ],
        completedAt: DateTime.utc(2026, 12, 17),
      );

      final en = AppLocalizationsEn();
      final it = AppLocalizationsIt();

      final enFeedback = formatSyncReportFeedback(en, report);
      final itFeedback = formatSyncReportFeedback(it, report);

      expect(
        enFeedback.message,
        contains(en.syncUnsupportedFormatVersionWarning(1)),
      );
      expect(enFeedback.message.toLowerCase(), contains('update'));
      expect(enFeedback.message.toLowerCase(), isNot(contains('corrupt')));

      expect(
        itFeedback.message,
        contains(it.syncUnsupportedFormatVersionWarning(1)),
      );
      expect(itFeedback.message.toLowerCase(), contains('aggiorn'));
      expect(itFeedback.message.toLowerCase(), isNot(contains('corrott')));

      const err = UnsupportedFormatVersionException(
        foundVersion: 99,
        maxSupportedVersion: 4,
      );
      expect(
        formatInkpackErrorFeedback(en, err),
        en.inkpackUnsupportedFormatVersionMessage(99, 4),
      );
      expect(
        formatInkpackErrorFeedback(it, err),
        it.inkpackUnsupportedFormatVersionMessage(99, 4),
      );
    });

    testWidgets(
      'EditorScreen shows localized update notice when opening a page with future INK1 version',
      (WidgetTester tester) async {
        late _TestDevice device;
        late String nbId;
        await tester.runAsync(() async {
          device = await _TestDevice.create('editor_future_notice_');
          final nb = await device.repo.createNotebook(title: 'Future Canvas');
          nbId = nb.id;
          final page = (await device.repo.getActivePages(nb.id)).first;
          final inkFile = await device.storage.resolveFile(page.inkFileRelPath);
          await inkFile.parent.create(recursive: true);
          await inkFile.writeAsBytes(
            _buildZlibFutureInk(version: 99),
            flush: true,
          );
        });
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(device.dispose);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(device.dirs),
              localDatabaseProvider.overrideWithValue(device.db),
              pageStorageServiceProvider.overrideWithValue(device.storage),
              libraryRepositoryProvider.overrideWithValue(device.repo),
            ],
            child: MaterialApp(
              locale: const Locale('it'),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: EditorScreen(notebookId: nbId),
            ),
          ),
        );

        final expectedIt = AppLocalizationsIt()
            .pageUnsupportedFormatVersionMessage(
              1,
              99,
              InkBinaryCodec.currentVersion,
            );
        for (var attempt = 0; attempt < 25; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (find.text(expectedIt).evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text(expectedIt), findsOneWidget);
      },
    );
  });
}
