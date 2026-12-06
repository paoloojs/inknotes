import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/platform/android_intent_service.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/toolbar_action_buttons.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_autosave_coordinator.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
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

Stroke _sampleStroke(String id, {double x0 = 10.0, double y0 = 20.0}) {
  return Stroke(
    id: id,
    zIndex: 1,
    style: const StrokeStyle(
      toolType: InkToolType.fountainPen,
      colorArgb: 0xFF1A1D24,
      baseWidth: 2.6,
      opacity: 0.95,
      smoothing: 0.50,
      streamline: 0.0,
      pressureSensitivity: 0.72,
      simulatePressure: true,
      colorFollowsTheme: true,
      lineType: StrokeLineType.dashed,
      isUniformShape: false,
    ),
    points: <StrokePoint>[
      StrokePoint(x: x0, y: y0, pressure: 0.45, tiltX: 0.1, tiltY: -0.1),
      StrokePoint(
        x: x0 + 40.0,
        y: y0 + 25.0,
        pressure: 0.75,
        tiltX: 0.15,
        tiltY: -0.05,
      ),
      StrokePoint(
        x: x0 + 90.0,
        y: y0 + 15.0,
        pressure: 0.60,
        tiltX: 0.05,
        tiltY: 0.0,
      ),
    ],
  );
}

void main() {
  group(
    'Group 1: Path Confinement (AppDirectories & PageStorageService)',
    () {
      test(
        'normalizeRelativePath and resolveRelativeFile reject traversal, absolute paths, and NUL bytes',
        () async {
          final tempRoot = await Directory.systemTemp.createTemp(
            'ink_notes_m17_5_paths_',
          );
          addTearDown(() => _deleteTempDirSafely(tempRoot));
          final dirs = AppDirectories(overrideRootDir: tempRoot);

          const forbiddenPaths = <String>[
            '../secret',
            'notebooks/../../etc/passwd',
            '/etc/passwd',
            r'C:\Windows\win.ini',
            'notebooks/nb1/pages/a\x00b.ink',
          ];

          for (final badPath in forbiddenPaths) {
            expect(
              () => AppDirectories.normalizeRelativePath(badPath),
              throwsFormatException,
              reason: 'normalizeRelativePath must reject "$badPath"',
            );
            await expectLater(
              dirs.resolveRelativeFile(badPath),
              throwsFormatException,
              reason: 'resolveRelativeFile must reject "$badPath"',
            );
          }

          final root = await dirs.rootDir();
          final posixNormalized = AppDirectories.normalizeRelativePath(
            'notebooks/a/pages/p.ink',
          );
          final windowsNormalized = AppDirectories.normalizeRelativePath(
            r'notebooks\a\pages\p.ink',
          );
          expect(posixNormalized, 'notebooks/a/pages/p.ink');
          expect(windowsNormalized, 'notebooks/a/pages/p.ink');

          final posixFile = await dirs.resolveRelativeFile(
            'notebooks/a/pages/p.ink',
          );
          final windowsFile = await dirs.resolveRelativeFile(
            r'notebooks\a\pages\p.ink',
          );
          expect(p.isWithin(root.path, posixFile.path), isTrue);
          expect(p.isWithin(root.path, windowsFile.path), isTrue);
          expect(windowsFile.path, posixFile.path);
        },
      );

      test(
        'PageStorageService.resolveImageFile blocks untrusted external fallbackAbsPath by default',
        () async {
          final tempContainer = await Directory.systemTemp.createTemp(
            'ink_notes_m17_5_img_',
          );
          addTearDown(() => _deleteTempDirSafely(tempContainer));

          final appRoot = Directory(p.join(tempContainer.path, 'app_root'));
          final externalDir = Directory(p.join(tempContainer.path, 'external'));
          await externalDir.create(recursive: true);

          final externalSecret = File(p.join(externalDir.path, 'secret.png'));
          await externalSecret.writeAsBytes(const <int>[1, 2, 3, 4], flush: true);

          final dirs = AppDirectories(overrideRootDir: appRoot);
          final storage = PageStorageService(directories: dirs);

          // Untrusted external fallbackAbsPath outside appRoot is rejected by default.
          final untrustedImg = ImagePageObject(
            id: 'img-external',
            x: 10,
            y: 10,
            width: 100,
            height: 100,
            imageRelPath: '',
            fallbackAbsPath: externalSecret.path,
          );
          expect(await storage.resolveImageFile(untrustedImg), isNull);

          final missingRelWithExternalFallback = ImagePageObject(
            id: 'img-missing-rel',
            x: 10,
            y: 10,
            width: 100,
            height: 100,
            imageRelPath: 'notebooks/nb1/assets/missing.png',
            fallbackAbsPath: externalSecret.path,
          );
          expect(
            await storage.resolveImageFile(missingRelWithExternalFallback),
            isNull,
          );

          // Explicit opt-in still allows standalone fallback resolution when requested.
          final optedIn = await storage.resolveImageFile(
            untrustedImg,
            allowExternalFallback: true,
          );
          expect(optedIn, isNotNull);
          expect(optedIn!.path, externalSecret.path);

          // In-root asset resolves normally and stays strictly within rootDir.
          final copiedRelPath = await storage.copyImageAsset(
            notebookId: 'nb1',
            sourceFilePath: externalSecret.path,
          );
          final trustedImg = ImagePageObject(
            id: 'img-trusted',
            x: 10,
            y: 10,
            width: 100,
            height: 100,
            imageRelPath: copiedRelPath,
          );
          final resolved = await storage.resolveImageFile(trustedImg);
          final root = await dirs.rootDir();
          expect(resolved, isNotNull);
          expect(await resolved!.exists(), isTrue);
          expect(p.isWithin(root.path, resolved.path), isTrue);
        },
      );
    },
  );

  group(
    'Group 2: Atomic Write, .bak Rolling Backup, Orphan .tmp Recovery & .corrupt Quarantine',
    () {
      late Directory tempRoot;
      late AppDirectories dirs;
      late PageStorageService storage;

      setUp(() async {
        tempRoot = await Directory.systemTemp.createTemp(
          'ink_notes_m17_5_storage_',
        );
        dirs = AppDirectories(overrideRootDir: tempRoot);
        storage = PageStorageService(directories: dirs);
      });

      tearDown(() => _deleteTempDirSafely(tempRoot));

      test(
        'saving a page twice creates and updates .bak holding the previous valid .ink snapshot',
        () async {
          const nbId = 'nb-bak';
          const pgId = 'pg-1';

          final relPath = await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('stroke-v1', x0: 15, y0: 25)],
          );

          final target = await storage.resolveFile(relPath);
          final tmp = PageStorageService.tempFileFor(target);
          final bak = PageStorageService.backupFileFor(target);

          expect(await target.exists(), isTrue);
          expect(await tmp.exists(), isFalse);

          // Second save writes v2 to target and rolls v1 into .bak.
          await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('stroke-v2', x0: 80, y0: 95)],
          );

          expect(await target.exists(), isTrue);
          expect(await tmp.exists(), isFalse);
          expect(await bak.exists(), isTrue);

          final currentStrokes = await storage.loadPageStrokes(relPath);
          expect(currentStrokes.length, 1);
          expect(currentStrokes.single.id, 'stroke-v2');

          final backupStrokes = InkBinaryCodec.decodeZlib(
            await bak.readAsBytes(),
          );
          expect(backupStrokes.length, 1);
          expect(backupStrokes.single.id, 'stroke-v1');
        },
      );

      test(
        'loadPageStrokesWithRecovery promotes orphan .ink.tmp when target .ink is missing',
        () async {
          const nbId = 'nb-tmp';
          const pgId = 'pg-orphan';
          final relPath = PageStorageService.relativeInkPath(nbId, pgId);
          final target = await storage.resolveFile(relPath);
          await target.parent.create(recursive: true);

          final raw = InkBinaryCodec.encode(
            <Stroke>[_sampleStroke('orphan-stroke', x0: 33, y0: 44)],
          );
          final compressed = ZLibCodec(level: 6).encode(raw);
          final tmp = PageStorageService.tempFileFor(target);
          await tmp.writeAsBytes(compressed, flush: true);

          expect(await target.exists(), isFalse);
          expect(await tmp.exists(), isTrue);

          final result = await storage.loadPageStrokesWithRecovery(relPath);
          expect(result.recoveredFromTemp, isTrue);
          expect(result.wasCorrupted, isFalse);
          expect(result.restoredFromBackup, isFalse);
          expect(result.quarantinedCorruptPath, isNull);
          expect(result.strokes.length, 1);
          expect(result.strokes.single.id, 'orphan-stroke');
          expect(await target.exists(), isTrue);
          expect(await tmp.exists(), isFalse);
        },
      );

      test(
        'loadPageStrokesWithRecovery quarantines corrupt target and restores valid .bak',
        () async {
          const nbId = 'nb-corrupt-bak';
          const pgId = 'pg-restore';

          final relPath = await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('backup-v1', x0: 12, y0: 34)],
          );
          await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('current-v2', x0: 56, y0: 78)],
          );

          final target = await storage.resolveFile(relPath);
          final bak = PageStorageService.backupFileFor(target);
          expect(await bak.exists(), isTrue);

          // Corrupt the primary .ink file with truncated garbage bytes.
          await target.writeAsBytes(
            const <int>[0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01],
            flush: true,
          );

          final result = await storage.loadPageStrokesWithRecovery(relPath);
          expect(result.wasCorrupted, isTrue);
          expect(result.restoredFromBackup, isTrue);
          expect(result.quarantinedCorruptPath, isNotNull);
          expect(result.quarantinedCorruptPath!, contains('.corrupt.'));
          expect(await File(result.quarantinedCorruptPath!).exists(), isTrue);
          expect(result.strokes.length, 1);
          expect(result.strokes.single.id, 'backup-v1');

          // Primary .ink is now healthy again with the restored backup content.
          final reloaded = await storage.loadPageStrokes(relPath);
          expect(reloaded.length, 1);
          expect(reloaded.single.id, 'backup-v1');
        },
      );

      test(
        'loadPageStrokesWithRecovery quarantines corrupt target without .bak and returns empty strokes',
        () async {
          const nbId = 'nb-corrupt-nobak';
          const pgId = 'pg-empty';
          final relPath = PageStorageService.relativeInkPath(nbId, pgId);
          final target = await storage.resolveFile(relPath);
          await target.parent.create(recursive: true);

          await target.writeAsBytes(
            const <int>[0x49, 0x4E, 0x4B, 0x31, 0xFF, 0xFF],
            flush: true,
          );
          final bak = PageStorageService.backupFileFor(target);
          if (await bak.exists()) {
            await bak.delete();
          }

          final result = await storage.loadPageStrokesWithRecovery(relPath);
          expect(result.wasCorrupted, isTrue);
          expect(result.restoredFromBackup, isFalse);
          expect(result.quarantinedCorruptPath, isNotNull);
          expect(result.quarantinedCorruptPath!, contains('.corrupt.'));
          expect(await File(result.quarantinedCorruptPath!).exists(), isTrue);
          expect(result.strokes, isEmpty);
        },
      );

      test(
        'InkPayloadTooLargeException does not trigger .corrupt quarantine or overwrite original/.bak files',
        () async {
          const nbId = 'nb-too-large';
          const pgId = 'pg-huge';

          final relPath = await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('v1-backup', x0: 5, y0: 5)],
          );
          await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[
              for (var i = 0; i < 20; i++)
                _sampleStroke('v2-dense-$i', x0: i * 10.0, y0: i * 5.0),
            ],
          );

          final target = await storage.resolveFile(relPath);
          final bak = PageStorageService.backupFileFor(target);
          final originalBytes = await target.readAsBytes();
          final originalBakBytes = await bak.readAsBytes();

          // Force a small limit so InkBinaryCodec throws InkPayloadTooLargeException.
          final result = await storage.loadPageStrokesWithRecovery(
            relPath,
            maxDecompressedBytes: 64,
          );
          expect(result.payloadTooLarge, isTrue);
          expect(result.maxAllowedBytes, 64);
          expect(result.wasCorrupted, isFalse);
          expect(result.restoredFromBackup, isFalse);
          expect(result.quarantinedCorruptPath, isNull);
          expect(result.strokes, isEmpty);

          // Original .ink and .bak files must remain byte-for-byte untouched
          // and zero .corrupt.* files may be created.
          expect(await target.exists(), isTrue);
          expect(await target.readAsBytes(), originalBytes);
          expect(await bak.readAsBytes(), originalBakBytes);

          final corruptFiles = target.parent
              .listSync()
              .where((e) => p.basename(e.path).contains('.corrupt.'))
              .toList();
          expect(corruptFiles, isEmpty);
        },
      );

      test(
        'deletePageFile purges .ink, .json, and all companion .bak, .tmp, and .corrupt.* files',
        () async {
          const nbId = 'nb-purge';
          const pgId = 'pg-purge-1';

          final inkRelPath = await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('purge-v1')],
          );
          await storage.savePageStrokes(
            notebookId: nbId,
            pageId: pgId,
            strokes: <Stroke>[_sampleStroke('purge-v2')],
          );
          await storage.savePageSidecar(
            notebookId: nbId,
            pageId: pgId,
            data: const PageSidecarData(isBookmarked: true),
          );
          await storage.savePageSidecar(
            notebookId: nbId,
            pageId: pgId,
            data: const PageSidecarData(
              isBookmarked: true,
              outlineTitle: 'Updated heading',
            ),
          );

          final inkFile = await storage.resolveFile(inkRelPath);
          final jsonFile = await storage.resolveFile(
            PageStorageService.relativeSidecarPath(nbId, pgId),
          );
          final extraCompanions = <File>[
            PageStorageService.tempFileFor(inkFile),
            PageStorageService.tempFileFor(jsonFile),
            File('${inkFile.path}.corrupt.1700000000000'),
            File('${inkFile.path}.corrupt.1700000000001.1'),
            File('${jsonFile.path}.corrupt.1700000000002'),
          ];
          for (final file in extraCompanions) {
            await file.writeAsBytes(const <int>[1, 2, 3], flush: true);
            expect(await file.exists(), isTrue);
          }

          // Create an unrelated sibling page to ensure purge only targets pg-purge-1.
          final otherRelPath = await storage.savePageStrokes(
            notebookId: nbId,
            pageId: 'pg-keep',
            strokes: <Stroke>[_sampleStroke('keep-me')],
          );
          final otherFile = await storage.resolveFile(otherRelPath);

          await storage.deletePageFile(inkRelPath);

          expect(await inkFile.exists(), isFalse);
          expect(await PageStorageService.backupFileFor(inkFile).exists(), isFalse);
          expect(await jsonFile.exists(), isFalse);
          expect(await PageStorageService.backupFileFor(jsonFile).exists(), isFalse);
          for (final file in extraCompanions) {
            expect(
              await file.exists(),
              isFalse,
              reason: 'Expected companion ${file.path} to be removed on purge',
            );
          }
          expect(await otherFile.exists(), isTrue);
        },
      );
    },
  );

  group('Group 3: Codec Hardening (InkBinaryCodec)', () {
    test(
      'decode rejects NaN and Infinity injected into style and point floats',
      () {
        // Stroke with 2-byte UTF-8 id ('s1'):
        // Header (10B) + idLen (2B) + id (2B) + tool (1B) + color (4B) = 19B.
        // Offset 19: baseWidth (f32)
        // Offset 23: opacity (f32)
        // Offset 27: smoothing (f32)
        // Offset 31: streamline (f32)
        // Offset 35: pressureSensitivity (f32)
        // Offset 39: flags (1B), 40: lineType (1B), 41: zIndex (4B), 45: ptCount (4B)
        // Offset 49: pt0.x (f32), 53: pt0.y (f32), 57: pt0.pressure (f32)
        final validEncoded = InkBinaryCodec.encode(
          <Stroke>[_sampleStroke('s1')],
        );

        // Sanity check: unmodified payload decodes cleanly.
        expect(InkBinaryCodec.decode(validEncoded).length, 1);

        final badOffsets = <String, int>{
          'style.baseWidth': 19,
          'style.opacity': 23,
          'point.x': 49,
          'point.y': 53,
          'point.pressure': 57,
        };
        const nonFiniteValues = <double>[
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ];

        for (final entry in badOffsets.entries) {
          for (final badVal in nonFiniteValues) {
            final mutated = Uint8List.fromList(validEncoded);
            ByteData.sublistView(mutated).setFloat32(
              entry.value,
              badVal,
              Endian.little,
            );
            expect(
              () => InkBinaryCodec.decode(mutated),
              throwsFormatException,
              reason: 'decode must reject ${entry.key} = $badVal',
            );
          }
        }
      },
    );

    test(
      'decompressZlibBounded and decodeZlib reject zip/zlib decompression bombs with InkPayloadTooLargeException',
      () {
        expect(InkBinaryCodec.maxDecompressedBytes, 128 * 1024 * 1024);

        // 2 MB of zeroes compresses down to a few KB via zlib.
        final bombPayload = Uint8List(2 * 1024 * 1024);
        final compressedBomb = ZLibCodec(level: 9).encode(bombPayload);
        expect(compressedBomb.length, lessThan(16 * 1024));

        expect(
          () => InkBinaryCodec.decompressZlibBounded(
            compressedBomb,
            maxBytes: 64 * 1024,
          ),
          throwsA(isA<InkPayloadTooLargeException>()),
        );
        expect(
          () => InkBinaryCodec.decodeZlib(
            compressedBomb,
            maxBytes: 64 * 1024,
          ),
          throwsA(isA<InkPayloadTooLargeException>()),
        );
      },
    );

    test(
      'valid INK1 v3 payload round-trips losslessly through ZLibCodec and decodeZlib',
      () {
        final original = <Stroke>[
          _sampleStroke('roundtrip-1', x0: 12.5, y0: 48.25),
          _sampleStroke('roundtrip-2', x0: -120.0, y0: 310.75),
        ];

        final raw = InkBinaryCodec.encode(original);
        final compressed = ZLibCodec(level: 6).encode(raw);
        final decoded = InkBinaryCodec.decodeZlib(compressed);

        expect(decoded.length, original.length);
        for (var i = 0; i < original.length; i++) {
          final a = original[i];
          final b = decoded[i];
          expect(b.id, a.id);
          expect(b.zIndex, a.zIndex);
          expect(b.style.toolType, a.style.toolType);
          expect(b.style.colorArgb, a.style.colorArgb);
          expect(b.style.baseWidth, closeTo(a.style.baseWidth, 1e-4));
          expect(b.style.opacity, closeTo(a.style.opacity, 1e-4));
          expect(
            b.style.pressureSensitivity,
            closeTo(a.style.pressureSensitivity, 1e-4),
          );
          expect(b.style.colorFollowsTheme, a.style.colorFollowsTheme);
          expect(b.style.lineType, a.style.lineType);
          expect(b.points.length, a.points.length);
          for (var j = 0; j < a.points.length; j++) {
            expect(b.points[j].x, closeTo(a.points[j].x, 1e-4));
            expect(b.points[j].y, closeTo(a.points[j].y, 1e-4));
            expect(b.points[j].pressure, closeTo(a.points[j].pressure, 1e-4));
            expect(b.points[j].tiltX, closeTo(a.points[j].tiltX, 1e-4));
            expect(b.points[j].tiltY, closeTo(a.points[j].tiltY, 1e-4));
          }
        }
      },
    );
  });

  group(
    'Group 4: Resilient Autosave & ToolbarSaveStatusBadge Error/Retry UI',
    () {
      test(
        'isolates per-page failures, preserves dirty page & error status, and recovers on retryPendingSaves',
        () async {
          final tempRoot = await Directory.systemTemp.createTemp(
            'ink_notes_m17_5_autosave_',
          );
          addTearDown(() => _deleteTempDirSafely(tempRoot));

          final dirs = AppDirectories(overrideRootDir: tempRoot);
          final db = LocalDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final storage = PageStorageService(directories: dirs);
          final repo = LibraryRepository(database: db, storage: storage);

          final notebook = await repo.createNotebook(
            title: 'Resilient Autosave',
          );
          await repo.insertPage(notebookId: notebook.id, pageIndex: 1);
          final pageRecords = await repo.getActivePages(notebook.id);
          expect(pageRecords.length, 2);

          final page1Record = pageRecords[0];
          final page2Record = pageRecords[1];

          final session1 = EditorPageSession(
            id: page1Record.id,
            inkFileRelPath: page1Record.inkFileRelPath,
            isHydrated: true,
          );
          final session2 = EditorPageSession(
            id: page2Record.id,
            inkFileRelPath: page2Record.inkFileRelPath,
            isHydrated: true,
          );
          addTearDown(() {
            session1.dispose();
            session2.dispose();
          });
          final sessions = <EditorPageSession>[session1, session2];

          final saveStatus = ValueNotifier<NotebookSaveStatus>(
            NotebookSaveStatus.idle,
          );
          addTearDown(saveStatus.dispose);

          final coordinator = NotebookAutosaveCoordinator(
            notebookId: notebook.id,
            repository: repo,
            debounce: const Duration(milliseconds: 500),
            saveStatus: saveStatus,
            isDisposed: () => false,
            getPages: () => sessions,
            getCurrentPageIndex: () => 0,
            isPageHydrating: (_) => false,
            ensurePageLoaded: (_) async {},
          );
          addTearDown(coordinator.cancelTimer);

          coordinator.attachPageListeners(session1);
          coordinator.attachPageListeners(session2);

          // Block writes to page 1 by placing a directory at its `.ink.tmp` path.
          final page1File = await storage.resolveFile(page1Record.inkFileRelPath);
          await page1File.parent.create(recursive: true);
          final page1Blocker = Directory(
            PageStorageService.tempFileFor(page1File).path,
          );
          await page1Blocker.create(recursive: true);

          // Dirty both pages.
          session1.canvasController.hydrateInitialStrokes(
            <Stroke>[_sampleStroke('page1-stroke', x0: 10, y0: 20)],
          );
          session2.canvasController.hydrateInitialStrokes(
            <Stroke>[_sampleStroke('page2-stroke', x0: 50, y0: 60)],
          );
          expect(coordinator.hasDirtyPages, isTrue);

          await coordinator.flushPendingSaves();

          // Page 2 MUST be saved even though page 1 failed.
          final savedPage2Strokes = await storage.loadPageStrokes(
            page2Record.inkFileRelPath,
          );
          expect(savedPage2Strokes.length, 1);
          expect(savedPage2Strokes.single.id, 'page2-stroke');

          // Page 1 remains dirty; status MUST be error (never saved) with error detail.
          expect(coordinator.hasDirtyPages, isTrue);
          expect(saveStatus.value, NotebookSaveStatus.error);
          expect(coordinator.lastSaveError, isNotNull);

          // Remove the obstacle and retry pending saves.
          await page1Blocker.delete(recursive: true);
          await coordinator.retryPendingSaves();

          final savedPage1Strokes = await storage.loadPageStrokes(
            page1Record.inkFileRelPath,
          );
          expect(savedPage1Strokes.length, 1);
          expect(savedPage1Strokes.single.id, 'page1-stroke');
          expect(coordinator.hasDirtyPages, isFalse);
          expect(saveStatus.value, NotebookSaveStatus.saved);
        },
      );

      testWidgets(
        'ToolbarSaveStatusBadge displays error state and invokes onRetry when Retry is tapped',
        (WidgetTester tester) async {
          final saveStatus = ValueNotifier<NotebookSaveStatus>(
            NotebookSaveStatus.idle,
          );
          addTearDown(saveStatus.dispose);
          var retryCount = 0;

          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('en'),
              home: Scaffold(
                body: Center(
                  child: ToolbarSaveStatusBadge(
                    saveStatus: saveStatus,
                    isDark: false,
                    onRetry: () => retryCount++,
                  ),
                ),
              ),
            ),
          );

          final l10n = AppLocalizations.of(
            tester.element(find.byType(ToolbarSaveStatusBadge)),
          )!;

          expect(find.byKey(const Key('editor_save_error_badge')), findsNothing);
          expect(
            find.byKey(const Key('editor_save_retry_button')),
            findsNothing,
          );

          saveStatus.value = NotebookSaveStatus.error;
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('editor_save_error_badge')),
            findsOneWidget,
          );
          expect(find.text(l10n.saveStatusFailed), findsOneWidget);
          expect(
            find.byKey(const Key('editor_save_retry_button')),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('editor_save_retry_button')));
          await tester.pump();
          expect(retryCount, 1);

          // Transitioning back to saved hides error badge and shows saved label.
          saveStatus.value = NotebookSaveStatus.saved;
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('editor_save_error_badge')), findsNothing);
          expect(find.text(l10n.saveStatusSaved), findsOneWidget);
        },
      );
    },
  );

  group(
    'Group 5: Static Android Hardening & Release Fail-Fast Verification',
    () {
      test(
        'AndroidManifest.xml disables cloud backup and retains fragile user data & largeHeap',
        () async {
          final manifestFile = File('android/app/src/main/AndroidManifest.xml');
          expect(await manifestFile.exists(), isTrue);
          final manifest = await manifestFile.readAsString();

          expect(
            manifest,
            contains('android.permission.INTERNET'),
          );
          expect(manifest, contains('android:allowBackup="false"'));
          expect(manifest, contains('android:hasFragileUserData="true"'));
          expect(manifest, contains('android:largeHeap="true"'));
        },
      );

      test(
        'android/app/build.gradle.kts uses canonical io.github.paoloojs.inknotes namespace & applicationId',
        () async {
          final gradleFile = File('android/app/build.gradle.kts');
          expect(await gradleFile.exists(), isTrue);
          final gradle = await gradleFile.readAsString();

          expect(gradle, contains('namespace = "io.github.paoloojs.inknotes"'));
          expect(
            gradle,
            contains('applicationId = "io.github.paoloojs.inknotes"'),
          );
        },
      );

      test(
        'MainActivity.kt lives under io.github.paoloojs.inknotes with background executor, 100 MB cap & cache cleanup',
        () async {
          final newActivity = File(
            'android/app/src/main/kotlin/io/github/paoloojs/inknotes/MainActivity.kt',
          );
          final oldActivity = File(
            'android/app/src/main/kotlin/com/personal/inknotes/ink_notes/MainActivity.kt',
          );

          expect(await newActivity.exists(), isTrue);
          expect(await oldActivity.exists(), isFalse);

          final source = await newActivity.readAsString();
          expect(source, contains('package io.github.paoloojs.inknotes'));
          expect(source, contains('Executors.newSingleThreadExecutor'));
          expect(source, contains('100L * 1024L * 1024L'));
          expect(source, contains('cleanupIncomingCache'));
          expect(source, contains('initialIntentInFlight'));
          expect(source, contains('file_too_large'));
        },
      );

      test(
        'IncomingIntentPayload parses Android >100 MB file_too_large error payloads cleanly',
        () {
          final payload = IncomingIntentPayload.fromMap(
            const <String, Object?>{
              'action': 'VIEW',
              'files': <Object?>[],
              'errorCode': kAndroidIntentErrorFileTooLarge,
              'maxSizeMb': 100,
              'oversizedFiles': <String>['huge_textbook.pdf'],
            },
          );
          expect(payload, isNotNull);
          expect(payload!.isEmpty, isTrue);
          expect(payload.hasOversizedFiles, isTrue);
          expect(payload.hasActionableContent, isTrue);
          expect(payload.maxSizeMb, 100);
          expect(payload.oversizedFileNames, <String>['huge_textbook.pdf']);
        },
      );

      test(
        '.github/workflows/release.yml fails fast on refs/tags/v* when Android signing secrets are absent',
        () async {
          final workflowFile = File('.github/workflows/release.yml');
          expect(await workflowFile.exists(), isTrue);
          final workflow = await workflowFile.readAsString();

          expect(workflow, contains('refs/tags/v*'));
          expect(workflow, contains('exit 1'));
          expect(workflow, contains('ANDROID_KEYSTORE_BASE64'));
        },
      );
    },
  );
}
