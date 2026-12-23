// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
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

PageRecord _clonePage(
  PageRecord source, {
  String? id,
  int? pageIndex,
  DateTime? updatedAt,
}) => PageRecord(
  id: id ?? source.id,
  notebookId: source.notebookId,
  pageIndex: pageIndex ?? source.pageIndex,
  widthPt: source.widthPt,
  heightPt: source.heightPt,
  style: source.style,
  pdfPageNumber: source.pdfPageNumber,
  inkFileRelPath: PageStorageService.relativeInkPath(
    source.notebookId,
    id ?? source.id,
  ),
  createdAt: source.createdAt,
  updatedAt: updatedAt ?? source.updatedAt,
);

Future<void> _stampNotebookAndPagesTime(
  _TestDevice device,
  String notebookId,
  DateTime utcTime,
) async {
  final nb = (await device.repo.getNotebook(notebookId))!;
  await device.repo.upsertNotebookRecord(nb.copyWith(updatedAt: utcTime));
  final pages = await device.repo.getActivePages(notebookId);
  for (final pg in pages) {
    await device.repo.upsertPageRecord(_clonePage(pg, updatedAt: utcTime));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Step 3 Adversarial TDD: Commutative & Backwards-Compatible Page Order Sync', () {
    test(
      '1. concurrent insertions on A ([p3, p1, p2, p4]) and B ([p5, p1, p2]) '
      'converge identically for both A->B->A and B->A->B with p4 always after p2',
      () async {
        Future<List<String>> runScenario({required bool aFirst}) async {
          final deviceA = await _TestDevice.create('ink_ord_ins_a_');
          final deviceB = await _TestDevice.create('ink_ord_ins_b_');
          final remoteDir = await Directory.systemTemp.createTemp(
            'ink_ord_ins_remote_',
          );
          try {
            final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);
            final engineA = ManifestSyncEngine(
              repository: deviceA.repo,
              storage: deviceA.storage,
              nodeId: 'dev-a',
            );
            final engineB = ManifestSyncEngine(
              repository: deviceB.repo,
              storage: deviceB.storage,
              nodeId: 'dev-b',
            );

            // Baseline: [p1, p2] synced on both A and B.
            final nb = await deviceA.repo.createNotebook(title: 'Insert Order');
            final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
            final p2 = await deviceA.repo.insertPage(
              notebookId: nb.id,
              pageIndex: 1,
            );
            await deviceA.repo.savePageInk(
              notebookId: nb.id,
              pageId: p1.id,
              strokes: <Stroke>[_sampleStroke('s-p1')],
            );
            await deviceA.repo.savePageInk(
              notebookId: nb.id,
              pageId: p2.id,
              strokes: <Stroke>[_sampleStroke('s-p2', x0: 40)],
            );

            expect((await engineA.syncWith(provider)).hasErrors, isFalse);
            expect((await engineB.syncWith(provider)).hasErrors, isFalse);

            // Create deterministic IDs for p3, p4 (on A) and p5 (on B) so the
            // two runs (A->B->A vs B->A->B) are directly comparable.
            final now = DateTime.now().toUtc();
            final p3 = _clonePage(p1, id: 'page-3-a-head', updatedAt: now);
            final p4 = _clonePage(p1, id: 'page-4-a-tail', updatedAt: now);
            final p5 = _clonePage(p1, id: 'page-5-b-head', updatedAt: now);

            // Device A: [p3, p1, p2, p4]
            await deviceA.repo.upsertPageRecord(_clonePage(p3, pageIndex: 0));
            await deviceA.repo.upsertPageRecord(_clonePage(p4, pageIndex: 3));
            await deviceA.repo.updatePageOrder(nb.id, <String>[
              p3.id,
              p1.id,
              p2.id,
              p4.id,
            ]);

            // Device B: [p5, p1, p2]
            await deviceB.repo.upsertPageRecord(_clonePage(p5, pageIndex: 0));
            await deviceB.repo.updatePageOrder(nb.id, <String>[
              p5.id,
              p1.id,
              p2.id,
            ]);

            if (aFirst) {
              expect((await engineA.syncWith(provider)).hasErrors, isFalse);
              expect((await engineB.syncWith(provider)).hasErrors, isFalse);
              expect((await engineA.syncWith(provider)).hasErrors, isFalse);
            } else {
              expect((await engineB.syncWith(provider)).hasErrors, isFalse);
              expect((await engineA.syncWith(provider)).hasErrors, isFalse);
              expect((await engineB.syncWith(provider)).hasErrors, isFalse);
            }

            final orderA = (await deviceA.repo.getActivePages(nb.id))
                .map((pg) => pg.id)
                .toList();
            final orderB = (await deviceB.repo.getActivePages(nb.id))
                .map((pg) => pg.id)
                .toList();
            expect(orderA, orderedEquals(orderB));
            expect(
              orderA.indexOf(p4.id),
              greaterThan(orderA.indexOf(p2.id)),
              reason:
                  'p4 was appended after p2 on Device A and must stay after p2 '
                  'regardless of concurrent head insertions (aFirst=$aFirst, '
                  'got $orderA).',
            );
            // Normalize p1/p2 UUIDs to stable labels for cross-run comparison.
            return orderA
                .map((id) => id == p1.id ? 'p1' : (id == p2.id ? 'p2' : id))
                .toList();
          } finally {
            await deviceA.dispose();
            await deviceB.dispose();
            await _deleteTempDirSafely(remoteDir);
          }
        }

        final orderAB = await runScenario(aFirst: true);
        final orderBA = await runScenario(aFirst: false);
        expect(
          orderAB,
          orderedEquals(orderBA),
          reason:
              'Concurrent page insertions must be commutative: A->B->A '
              '($orderAB) must equal B->A->B ($orderBA).',
        );
      },
    );

    test('2. reorder on A + newer non-order edit (isFavorite + stroke) on B '
        'WITHOUT sync_state.json base preserves A reorder via pageOrderHlc', () async {
      final deviceA = await _TestDevice.create('ink_ord_hlc_a_');
      final deviceB = await _TestDevice.create('ink_ord_hlc_b_');
      final remoteDir = await Directory.systemTemp.createTemp(
        'ink_ord_hlc_remote_',
      );
      addTearDown(() async {
        await deviceA.dispose();
        await deviceB.dispose();
        await _deleteTempDirSafely(remoteDir);
      });

      final t0 = DateTime.now().toUtc().subtract(const Duration(seconds: 45));
      final t1 = t0.add(const Duration(seconds: 10));
      final t2 = t0.add(const Duration(seconds: 25));
      var now = t0;

      final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);
      final engineA = ManifestSyncEngine(
        repository: deviceA.repo,
        storage: deviceA.storage,
        clock: () => now,
        nodeId: 'dev-a',
      );
      final engineB = ManifestSyncEngine(
        repository: deviceB.repo,
        storage: deviceB.storage,
        clock: () => now,
        nodeId: 'dev-b',
      );

      // 1. Baseline [p1, p2, p3] at T0 synced on A and B.
      final nb = await deviceA.repo.createNotebook(title: 'Quantum Order');
      final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
      final p2 = await deviceA.repo.insertPage(notebookId: nb.id, pageIndex: 1);
      final p3 = await deviceA.repo.insertPage(notebookId: nb.id, pageIndex: 2);
      await deviceA.repo.savePageInk(
        notebookId: nb.id,
        pageId: p1.id,
        strokes: <Stroke>[_sampleStroke('q1')],
      );
      await _stampNotebookAndPagesTime(deviceA, nb.id, t0);

      expect((await engineA.syncWith(provider)).hasErrors, isFalse);
      expect((await engineB.syncWith(provider)).hasErrors, isFalse);

      // 2. Simulate sync_state.json loss/quarantine on Device B (base == null).
      final bSyncStateFile = await deviceB.dirs.syncStateFile();
      if (await bSyncStateFile.exists()) {
        await bSyncStateFile.delete();
      }

      // 3. At T1: Device A reorders pages to [p3, p1, p2] and syncs.
      now = t1;
      await deviceA.repo.updatePageOrder(nb.id, <String>[p3.id, p1.id, p2.id]);
      await _stampNotebookAndPagesTime(deviceA, nb.id, t1);
      expect((await engineA.syncWith(provider)).hasErrors, isFalse);

      // 4. At T2 (> T1): Device B does a NON-ORDER edit (isFavorite + stroke)
      //    without touching page order.
      now = t2;
      final nbB = (await deviceB.repo.getNotebook(nb.id))!;
      await deviceB.repo.upsertNotebookRecord(
        nbB.copyWith(isFavorite: true, updatedAt: t2),
      );
      await deviceB.repo.savePageInk(
        notebookId: nb.id,
        pageId: p2.id,
        strokes: <Stroke>[_sampleStroke('b-non-order-edit', x0: 90)],
      );
      final p2B = (await deviceB.repo.getActivePages(nb.id))
          .firstWhere((pg) => pg.id == p2.id);
      await deviceB.repo.upsertPageRecord(_clonePage(p2B, updatedAt: t2));

      // 5. Device B syncs (base == null) -> A's reorder MUST win over B's
      //    newer non-order edit because pageOrderHlc on A (T1) > B (T0).
      final reportB = await engineB.syncWith(provider);
      expect(reportB.hasErrors, isFalse);

      final pagesBAfter = await deviceB.repo.getActivePages(nb.id);
      final conflictIdsB = reportB.conflictsCreated
          .map((c) => c.conflictPageId)
          .toSet();
      final originalOrderOnB = pagesBAfter
          .where((pg) => !conflictIdsB.contains(pg.id))
          .map((pg) => pg.id)
          .toList();
      expect(
        originalOrderOnB,
        orderedEquals(<String>[p3.id, p1.id, p2.id]),
        reason:
            'A dedicated pageOrderHlc must preserve A reorder [p3, p1, p2] '
            'even when B has a newer non-order edit and base == null.',
      );
      // Any non-destructive conflict copy of p2 must sit immediately after p2.
      for (final conflict in reportB.conflictsCreated) {
        final allIdsB = pagesBAfter.map((pg) => pg.id).toList();
        expect(
          allIdsB.indexOf(conflict.conflictPageId),
          allIdsB.indexOf(conflict.originalPageId) + 1,
        );
      }
      expect((await deviceB.repo.getNotebook(nb.id))!.isFavorite, isTrue);

      // Bilateral convergence back to A -> identical full page list.
      expect((await engineA.syncWith(provider)).hasErrors, isFalse);
      expect(
        (await deviceA.repo.getActivePages(nb.id)).map((pg) => pg.id).toList(),
        orderedEquals(pagesBAfter.map((pg) => pg.id).toList()),
      );
    });

    test('3. concurrent reorders on A and B at the exact same physical '
        'millisecond resolve deterministically and identically for A->B->A and B->A->B', () async {
      Future<List<String>> runConcurrentTie({required bool aFirst}) async {
        final deviceA = await _TestDevice.create('ink_ord_tie_a_');
        final deviceB = await _TestDevice.create('ink_ord_tie_b_');
        final remoteDir = await Directory.systemTemp.createTemp(
          'ink_ord_tie_remote_',
        );
        try {
          final t0 = DateTime.utc(2026, 6, 2, 12, 0, 0);
          final t1 = t0.add(const Duration(seconds: 15));
          var now = t0;

          final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);
          final engineA = ManifestSyncEngine(
            repository: deviceA.repo,
            storage: deviceA.storage,
            clock: () => now,
            nodeId: 'dev-a',
          );
          final engineB = ManifestSyncEngine(
            repository: deviceB.repo,
            storage: deviceB.storage,
            clock: () => now,
            nodeId: 'dev-b',
          );

          final nb = await deviceA.repo.createNotebook(title: 'Tie Reorder');
          final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
          final p2 = await deviceA.repo.insertPage(
            notebookId: nb.id,
            pageIndex: 1,
          );
          final p3 = await deviceA.repo.insertPage(
            notebookId: nb.id,
            pageIndex: 2,
          );
          await _stampNotebookAndPagesTime(deviceA, nb.id, t0);

          expect((await engineA.syncWith(provider)).hasErrors, isFalse);
          expect((await engineB.syncWith(provider)).hasErrors, isFalse);

          // Both A and B reorder concurrently at the EXACT same millisecond T1.
          now = t1;
          await deviceA.repo.updatePageOrder(nb.id, <String>[
            p3.id,
            p1.id,
            p2.id,
          ]);
          await _stampNotebookAndPagesTime(deviceA, nb.id, t1);

          await deviceB.repo.updatePageOrder(nb.id, <String>[
            p2.id,
            p3.id,
            p1.id,
          ]);
          await _stampNotebookAndPagesTime(deviceB, nb.id, t1);

          if (aFirst) {
            expect((await engineA.syncWith(provider)).hasErrors, isFalse);
            expect((await engineB.syncWith(provider)).hasErrors, isFalse);
            expect((await engineA.syncWith(provider)).hasErrors, isFalse);
          } else {
            expect((await engineB.syncWith(provider)).hasErrors, isFalse);
            expect((await engineA.syncWith(provider)).hasErrors, isFalse);
            expect((await engineB.syncWith(provider)).hasErrors, isFalse);
          }

          final orderA = (await deviceA.repo.getActivePages(nb.id))
              .map((pg) => pg.id)
              .toList();
          final orderB = (await deviceB.repo.getActivePages(nb.id))
              .map((pg) => pg.id)
              .toList();
          expect(orderA, orderedEquals(orderB));
          return orderA
              .map(
                (id) => id == p1.id
                    ? 'p1'
                    : (id == p2.id ? 'p2' : (id == p3.id ? 'p3' : id)),
              )
              .toList();
        } finally {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(remoteDir);
        }
      }

      final orderAB = await runConcurrentTie(aFirst: true);
      final orderBA = await runConcurrentTie(aFirst: false);
      expect(
        orderAB,
        orderedEquals(orderBA),
        reason:
            'Same-millisecond concurrent reorders must resolve to the exact '
            'same deterministic order regardless of sync direction '
            '(A->B->A=$orderAB vs B->A->B=$orderBA).',
      );
      // 'dev-b' > 'dev-a' in HLC nodeId tie-break -> B's [p2, p3, p1] wins.
      expect(orderAB, orderedEquals(<String>['p2', 'p3', 'p1']));
    });

    test('4. backwards compatibility: decodes v0.9.4/v0.9.5 manifest (no '
        'pageOrder/pageOrderHlc, including duplicate pageIndex tie-break) and '
        'writes schemaVersion=1 with pageOrder, pageOrderHlc, and dense pageIndex 0..N-1', () async {
      final deviceB = await _TestDevice.create('ink_ord_compat_b_');
      final remoteDir = await Directory.systemTemp.createTemp(
        'ink_ord_compat_remote_',
      );
      addTearDown(() async {
        await deviceB.dispose();
        await _deleteTempDirSafely(remoteDir);
      });

      final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);
      final engineB = ManifestSyncEngine(
        repository: deviceB.repo,
        storage: deviceB.storage,
        nodeId: 'dev-compat-b',
      );

      // 1. Upload a legacy v0.9.4/v0.9.5 manifest with NO pageOrder/pageOrderHlc
      //    and deliberately unsorted + duplicate pageIndex entries to verify
      //    deterministic `(pageIndex, id)` tie-break in _downloadWholeNotebook.
      const nbId = 'legacy-compat-nb-1';
      final legacyManifestJson = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'notebookId': nbId,
        'title': 'Legacy v0.9.5 Notes',
        'folderPath': const <String>[],
        'notebookType': 'notebook',
        'coverColorArgb': 0xFF1E293B,
        'defaultTemplate': 'dotted',
        'defaultBackground': 'white',
        'isFavorite': false,
        'isPinned': false,
        'createdAt': '2025-11-01T10:00:00.000Z',
        'updatedAt': '2025-11-01T10:05:00.000Z',
        'pages': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'pg-z-dup1',
            'pageIndex': 1,
            'widthPt': 595.0,
            'heightPt': 842.0,
            'templateType': 'dotted',
            'backgroundType': 'white',
            'updatedAt': '2025-11-01T10:05:00.000Z',
          },
          <String, Object?>{
            'id': 'pg-a-dup1',
            'pageIndex': 1,
            'widthPt': 595.0,
            'heightPt': 842.0,
            'templateType': 'dotted',
            'backgroundType': 'white',
            'updatedAt': '2025-11-01T10:05:00.000Z',
          },
          <String, Object?>{
            'id': 'pg-first',
            'pageIndex': 0,
            'widthPt': 595.0,
            'heightPt': 842.0,
            'templateType': 'dotted',
            'backgroundType': 'white',
            'updatedAt': '2025-11-01T10:05:00.000Z',
          },
        ],
        'assetHashes': const <String, String>{},
      });

      // Verify pure decoding of legacy manifest.
      final parsedLegacy = NotebookManifest.decodeJson(legacyManifestJson);
      expect(parsedLegacy.schemaVersion, 1);
      expect(parsedLegacy.pages, hasLength(3));

      await provider.uploadFile(
        PageStorageService.relativeManifestPath(nbId),
        Uint8List.fromList(utf8.encode(legacyManifestJson)),
      );

      // 2. Device B downloads legacy notebook -> duplicate pageIndex=1 must
      //    tie-break deterministically by id ('pg-a-dup1' before 'pg-z-dup1').
      final pull = await engineB.syncWith(provider);
      expect(pull.hasErrors, isFalse);
      expect(pull.downloadedNotebooks, 1);

      final downloadedPages = await deviceB.repo.getActivePages(nbId);
      expect(
        downloadedPages.map((pg) => pg.id).toList(),
        orderedEquals(<String>['pg-first', 'pg-a-dup1', 'pg-z-dup1']),
        reason:
            '_downloadWholeNotebook must tie-break equal pageIndex values '
            'deterministically by page id.',
      );
      expect(
        downloadedPages.map((pg) => pg.pageIndex).toList(),
        orderedEquals(<int>[0, 1, 2]),
      );

      // 3. Reorder locally on B and sync -> written manifest MUST keep
      //    schemaVersion=1, emit additive `pageOrder` + `pageOrderHlc`, AND
      //    keep `pages[i].pageIndex` dense 0..N-1 matching `pageOrder`.
      await deviceB.repo.updatePageOrder(nbId, <String>[
        'pg-z-dup1',
        'pg-first',
        'pg-a-dup1',
      ]);
      final push = await engineB.syncWith(provider);
      expect(push.hasErrors, isFalse);

      final writtenBytes = await provider.downloadFile(
        PageStorageService.relativeManifestPath(nbId),
      );
      expect(writtenBytes, isNotNull);
      final decoded =
          jsonDecode(utf8.decode(writtenBytes!)) as Map<String, Object?>;
      expect(decoded['schemaVersion'], 1);
      expect(
        decoded['pageOrder'],
        orderedEquals(<String>['pg-z-dup1', 'pg-first', 'pg-a-dup1']),
        reason: 'Serialized manifest must include additive `pageOrder` list.',
      );
      expect(
        decoded['pageOrderHlc'],
        isA<Map<String, Object?>>(),
        reason:
            'Serialized manifest must include additive `pageOrderHlc` object.',
      );

      final rawPages = (decoded['pages']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(rawPages, hasLength(3));
      for (var i = 0; i < rawPages.length; i++) {
        expect(rawPages[i]['pageIndex'], i);
        expect(rawPages[i]['id'], (decoded['pageOrder']! as List)[i]);
      }
    });
  });
}
