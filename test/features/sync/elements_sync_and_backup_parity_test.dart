// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/elements/data/elements_repository.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/elements/state/elements_providers.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/elements_sync_manifest.dart';
import 'package:ink_notes/features/sync/data/elements_sync_state_store.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }
}

Stroke _sampleStroke(
  String id, {
  double x0 = 10.0,
  double y0 = 20.0,
  int colorArgb = 0xFF1D4ED8,
  double width = 2.8,
}) => Stroke(
  id: id,
  zIndex: 0,
  style: StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: colorArgb,
    baseWidth: width,
    opacity: 1.0,
    smoothing: 0.45,
    streamline: 0.0,
    pressureSensitivity: 0.72,
    simulatePressure: false,
    colorFollowsTheme: false,
    lineType: StrokeLineType.solid,
    isUniformShape: false,
  ),
  points: <StrokePoint>[
    StrokePoint(x: x0, y: y0, pressure: 0.4, tiltX: 0.0, tiltY: 0.0),
    StrokePoint(
      x: x0 + 30.0,
      y: y0 + 14.0,
      pressure: 0.8,
      tiltX: 0.1,
      tiltY: 0.0,
    ),
    StrokePoint(
      x: x0 + 64.0,
      y: y0 + 8.0,
      pressure: 0.5,
      tiltX: 0.0,
      tiltY: 0.0,
    ),
  ],
);

ReusableElement _sampleElement({
  required String id,
  String title = 'Wheatstone Bridge',
  String category = 'Circuits',
  List<String> tags = const <String>['electronics', 'bridge'],
  DateTime? createdAt,
  DateTime? updatedAt,
  double strokeOffset = 10.0,
  int strokeColorArgb = 0xFF1D4ED8,
  String labelText = 'R1 = R2',
  bool includeStrokes = true,
  bool includeObjects = true,
}) {
  final created = (createdAt ?? DateTime.utc(2026, 12, 20, 10, 0)).toUtc();
  final updated = (updatedAt ?? created).toUtc();
  return ReusableElement(
    id: id,
    title: title,
    category: category,
    tags: tags,
    createdAt: created,
    updatedAt: updated,
    width: 160.0,
    height: 100.0,
    strokes: includeStrokes
        ? <Stroke>[
            _sampleStroke(
              's-$id',
              x0: strokeOffset,
              y0: strokeOffset,
              colorArgb: strokeColorArgb,
            ),
          ]
        : const <Stroke>[],
    objects: includeObjects
        ? <PageObject>[
            ShapePageObject(
              id: 'shape-$id',
              x: 4.0,
              y: 6.0,
              width: 80.0,
              height: 50.0,
              shapeKind: PresetShapeKind.diamond,
            ),
            TextPageObject(
              id: 'text-$id',
              x: 12.0,
              y: 62.0,
              width: 120.0,
              height: 28.0,
              text: labelText,
            ),
          ]
        : const <PageObject>[],
  );
}

final class _TestDevice {
  _TestDevice._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.libraryRepo,
    required this.elementsRepo,
    required this.inkpack,
    required this.syncEngine,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository libraryRepo;
  final ElementsRepository elementsRepo;
  final InkpackService inkpack;
  final ManifestSyncEngine syncEngine;

  static Future<_TestDevice> create(
    String prefix, {
    DateTime Function()? clock,
    String? nodeId,
    void Function()? onElementsMutated,
  }) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final libraryRepo = LibraryRepository(database: db, storage: storage);
    final elementsRepo = ElementsRepository(directories: dirs);
    final inkpack = InkpackService(
      repository: libraryRepo,
      storage: storage,
      elementsRepository: elementsRepo,
      onElementsMutated: onElementsMutated,
    );
    final syncEngine = ManifestSyncEngine(
      repository: libraryRepo,
      storage: storage,
      elementsRepository: elementsRepo,
      clock: clock,
      nodeId: nodeId,
    );
    return _TestDevice._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      libraryRepo: libraryRepo,
      elementsRepo: elementsRepo,
      inkpack: inkpack,
      syncEngine: syncEngine,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

/// Minimal in-memory non-conditional [SyncRemoteProvider] to verify elements
/// sync works identically through the base transport abstraction (mirroring
/// WebDAV / Google Drive / Syncthing parity without provider-specific code).
final class _InMemorySyncRemoteProvider implements SyncRemoteProvider {
  final Map<String, Uint8List> files = <String, Uint8List>{};

  @override
  String get providerId => 'in_memory_test';

  @override
  Future<SyncConnectionResult> testConnection() async =>
      const SyncConnectionResult(ok: true, message: 'OK');

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) async {
    final norm = prefix.isEmpty
        ? ''
        : AppDirectories.normalizeRelativePath(prefix);
    final out = <SyncRemoteFile>[];
    for (final entry in files.entries) {
      if (norm.isEmpty || entry.key == norm || entry.key.startsWith('$norm/')) {
        out.add(
          SyncRemoteFile(
            relativePath: entry.key,
            sizeBytes: entry.value.length,
          ),
        );
      }
    }
    out.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return out;
  }

  @override
  Future<Uint8List?> downloadFile(String relativePath) async {
    final norm = AppDirectories.normalizeRelativePath(relativePath);
    final bytes = files[norm];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final norm = AppDirectories.normalizeRelativePath(relativePath);
    files[norm] = Uint8List.fromList(bytes);
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    final norm = AppDirectories.normalizeRelativePath(relativePath);
    files.remove(norm);
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Elements manifest schema, SHA-256 & security', () {
    test(
      'generates deterministic sorted JSON with POSIX paths and round-trips',
      () {
        final inkBytes = Uint8List.fromList(
          InkBinaryCodec.encode(<Stroke>[_sampleStroke('s1')]),
        );
        final inkHash = ElementsManifestSecurity.sha256Hex(inkBytes);
        final objBytes = ElementsManifestSecurity.encodeSanitizedObjectsBytes(
          <PageObject>[
            ShapePageObject(
              id: 'sh1',
              x: 0,
              y: 0,
              width: 50,
              height: 40,
              shapeKind: PresetShapeKind.circle,
            ),
          ],
        );
        final objHash = ElementsManifestSecurity.sha256Hex(objBytes);

        final entryB = ElementsManifestEntry(
          id: 'elem-b',
          title: 'Op-Amp',
          category: 'Analog',
          tags: const <String>['amplifier', 'ic'],
          createdAt: DateTime.utc(2026, 12, 20, 8, 0),
          updatedAt: DateTime.utc(2026, 12, 20, 9, 0),
          width: 100.0,
          height: 60.0,
          strokeCount: 1,
          objectCount: 1,
          inkPath: 'elements/elem-b.ink',
          inkSha256: inkHash,
          objectsPath: 'elements/elem-b.objects.json',
          objectsSha256: objHash,
        );
        final entryA = ElementsManifestEntry(
          id: 'elem-a',
          title: 'Resistor',
          category: 'Circuits',
          tags: const <String>['passive'],
          createdAt: DateTime.utc(2026, 12, 20, 7, 0),
          updatedAt: DateTime.utc(2026, 12, 20, 7, 30),
          width: 80.0,
          height: 30.0,
          strokeCount: 1,
          objectCount: 0,
          inkPath: 'elements/elem-a.ink',
          inkSha256: inkHash,
        );

        final manifest = ElementsManifest(
          updatedAt: DateTime.utc(2026, 12, 20, 12, 0),
          elements: <ElementsManifestEntry>[entryB, entryA],
          tombstones: <String, ElementTombstone>{
            'z-del': ElementTombstone(
              elementId: 'z-del',
              deletedAtUtcMs: DateTime.utc(
                2026,
                12,
                20,
                11,
                0,
              ).millisecondsSinceEpoch,
              deviceId: 'dev-a',
            ),
            'a-del': ElementTombstone(
              elementId: 'a-del',
              deletedAtUtcMs: DateTime.utc(
                2026,
                12,
                20,
                10,
                0,
              ).millisecondsSinceEpoch,
              deviceId: 'dev-a',
            ),
          },
        );

        final encoded1 = manifest.encodeJson();
        final decoded = ElementsManifest.decodeJson(encoded1);
        final encoded2 = decoded.encodeJson();

        expect(encoded2, equals(encoded1));
        expect(decoded.elements.map((e) => e.id).toList(), <String>[
          'elem-a',
          'elem-b',
        ]);
        expect(decoded.tombstones.keys.toList(), <String>['a-del', 'z-del']);
        expect(decoded.elements[0].inkPath, 'elements/elem-a.ink');
        expect(decoded.elements[1].objectsPath, 'elements/elem-b.objects.json');
      },
    );

    test('rejects path traversal, backslashes, absolute paths, and prefixes outside elements/', () {
      const badPaths = <String>[
        '../elements/elem-1.ink',
        'elements/../notebooks/elem-1.ink',
        'elements\\elem-1.ink',
        '/elements/elem-1.ink',
        r'C:\elements\elem-1.ink',
        'notebooks/elem-1.ink',
        'elements/other-id.ink',
        'elements/elem-1.sqlite',
      ];
      for (final bad in badPaths) {
        expect(
          () => ElementsManifestSecurity.validateElementPayloadPath(
            bad,
            elementId: 'elem-1',
            expectedSuffix: '.ink',
          ),
          throwsA(isA<FormatException>()),
          reason: 'Path "$bad" must be rejected',
        );
      }

      const badIds = <String>[
        '',
        '..',
        '../escape',
        'a/b',
        r'a\b',
        'C:evil',
        'library.sqlite',
      ];
      for (final badId in badIds) {
        expect(
          ElementsManifestSecurity.isValidElementId(badId),
          isFalse,
          reason: 'Element ID "$badId" must be rejected',
        );
      }
    });

    test(
      'throws UnsupportedFormatVersionException for future minReaderVersion',
      () {
        final raw = jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'minReaderVersion': 99,
          'updatedAt': '2026-12-20T10:00:00.000Z',
          'elements': const <Object?>[],
        });
        expect(
          () => ElementsManifest.decodeJson(raw),
          throwsA(isA<UnsupportedFormatVersionException>()),
        );
      },
    );

    test('quarantines corrupt sync_elements_state.json and sync_elements_tombstones.json without losing local elements', () async {
      final device = await _TestDevice.create(
        'inknotes_elem_quarantine_',
        clock: () => DateTime.utc(2026, 12, 27, 20, 15, 30, 123),
      );
      addTearDown(device.dispose);

      final elem = _sampleElement(id: 'elem-safe');
      await device.elementsRepo.saveElement(elem);

      // Corrupt both local state files.
      final stateFile = await device.dirs.syncElementsStateFile();
      await stateFile.writeAsString('{broken-json', flush: true);
      final tombFile = await device.dirs.syncElementsTombstonesFile();
      await tombFile.writeAsString('not-valid-json', flush: true);

      final logger = LocalLogService(rootDirectory: device.rootDir);
      final stateStore = ElementsSyncStateStore(
        storage: device.storage,
        logger: logger,
        clock: () => DateTime.utc(2026, 12, 27, 20, 15, 30, 123),
      );
      final stateLoad = await stateStore.loadWithReport();
      expect(stateLoad.wasCorrupted, isTrue);
      expect(stateLoad.quarantinedFilePath, isNotNull);
      expect(File(stateLoad.quarantinedFilePath!).existsSync(), isTrue);
      expect(
        p.basename(stateLoad.quarantinedFilePath!),
        startsWith('sync_elements_state.json.corrupt.'),
      );

      final tombLoad = await device.elementsRepo.tombstoneStore
          .loadAllWithReport();
      expect(tombLoad.wasCorrupted, isTrue);
      expect(tombLoad.quarantinedFilePath, isNotNull);
      expect(File(tombLoad.quarantinedFilePath!).existsSync(), isTrue);
      expect(
        p.basename(tombLoad.quarantinedFilePath!),
        startsWith('sync_elements_tombstones.json.corrupt.'),
      );

      // Local element remains 100% intact and quarantine was logged!
      final loaded = await device.elementsRepo.getElement('elem-safe');
      expect(loaded, isNotNull);
      expect(loaded!.title, 'Wheatstone Bridge');
      expect(loaded.strokes.length, 1);
      expect(loaded.objects.length, 2);
      expect(logger.readLogsSync(), contains('sync_elements_state.json'));
    });
  });

  group('.inkpack Elements export, restore & backwards compatibility', () {
    test('exports notebook + Elements library into .inkpack and restores cleanly into empty device', () async {
      final src = await _TestDevice.create('inknotes_inkpack_elem_src_');
      final dst = await _TestDevice.create('inknotes_inkpack_elem_dst_');
      addTearDown(src.dispose);
      addTearDown(dst.dispose);

      // Create a notebook with a stroke + two reusable elements.
      final nb = await src.libraryRepo.createNotebook(title: 'Physics 101');
      final pages = await src.libraryRepo.getActivePages(nb.id);
      await src.storage.savePageStrokes(
        notebookId: nb.id,
        pageId: pages.first.id,
        strokes: <Stroke>[_sampleStroke('nb-s1')],
      );

      final elem1 = _sampleElement(
        id: 'elem-circuit-1',
        title: 'RLC Filter',
        category: 'Electronics',
        tags: const <String>['RLC', 'analog'],
      );
      final elem2 = _sampleElement(
        id: 'elem-note-2',
        title: 'Formula Box',
        category: 'Physics',
        tags: const <String>['kinematics'],
        includeStrokes: false,
        includeObjects: true,
        labelText: 'F = m * a',
      );
      await src.elementsRepo.saveElement(elem1);
      await src.elementsRepo.saveElement(elem2);

      final archivePath = p.join(src.rootDir.path, 'full_backup.inkpack');
      final exportResult = await src.inkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );
      expect(exportResult.notebookCount, 1);
      expect(exportResult.elementsCount, 2);

      // Inspect ZIP entries directly.
      final zipArchive = ZipDecoder().decodeBytes(
        await File(archivePath).readAsBytes(),
      );
      final zipPaths = zipArchive.files.map((f) => f.name).toSet();
      expect(zipPaths, contains('elements/manifest.json'));
      expect(zipPaths, contains('elements/elem-circuit-1.ink'));
      expect(zipPaths, contains('elements/elem-circuit-1.objects.json'));
      expect(zipPaths, contains('elements/elem-note-2.objects.json'));
      expect(zipPaths, isNot(contains('elements/elem-note-2.ink')));

      // Inspect before import reports elementsCount cleanly.
      final inspect = await dst.inkpack.inspectInkpack(
        archiveFilePath: archivePath,
      );
      expect(inspect.elementsCount, 2);
      expect(inspect.notebookCount, 1);

      // Restore into clean destination device.
      final importResult = await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
      );
      expect(importResult.importedNotebooks.length, 1);
      expect(importResult.importedElementsCount, 2);
      expect(importResult.skippedElementsCount, 0);

      final restored = await dst.elementsRepo.listElements();
      expect(restored.length, 2);
      final r1 = restored.firstWhere((e) => e.id == 'elem-circuit-1');
      expect(r1.title, 'RLC Filter');
      expect(r1.category, 'Electronics');
      expect(r1.tags, <String>['RLC', 'analog']);
      expect(r1.strokes.length, 1);
      expect(r1.strokes.first.points.length, 3);
      expect(r1.objects.length, 2);

      final r2 = restored.firstWhere((e) => e.id == 'elem-note-2');
      expect(r2.title, 'Formula Box');
      expect(r2.category, 'Physics');
      expect(r2.tags, <String>['kinematics']);
      expect(r2.strokes, isEmpty);
      expect(r2.objects.length, 2);
      expect((r2.objects[1] as TextPageObject).text, 'F = m * a');
    });

    test('re-import is idempotent (0 duplicates), preserves additional local elements, and handles modified IDs non-destructively', () async {
      final src = await _TestDevice.create('inknotes_inkpack_idemp_src_');
      final dst = await _TestDevice.create('inknotes_inkpack_idemp_dst_');
      addTearDown(src.dispose);
      addTearDown(dst.dispose);

      await src.libraryRepo.createNotebook(title: 'Calculus');
      final elemShared = _sampleElement(
        id: 'elem-shared',
        title: 'Integral Table',
        updatedAt: DateTime.utc(2026, 12, 20, 12, 0),
      );
      await src.elementsRepo.saveElement(elemShared);

      final archivePath = p.join(src.rootDir.path, 'backup.inkpack');
      await src.inkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );

      // Destination already has an extra local element.
      final localOnly = _sampleElement(
        id: 'elem-local-only',
        title: 'Local Diagram',
        category: 'Personal',
      );
      await dst.elementsRepo.saveElement(localOnly);

      // First import.
      final first = await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPolicy: InkpackCollisionPolicy.skip,
      );
      expect(first.importedElementsCount, 1);
      expect((await dst.elementsRepo.listElements()).length, 2);

      // Second import of exact same archive (all notebooks skipped, elements identical).
      final second = await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPolicy: InkpackCollisionPolicy.skip,
      );
      expect(second.importedElementsCount, 0);
      expect(second.skippedElementsCount, 1);
      final afterReimport = await dst.elementsRepo.listElements();
      expect(afterReimport.length, 2);
      expect(afterReimport.map((e) => e.id).toSet(), <String>{
        'elem-shared',
        'elem-local-only',
      });

      // Local has a STRICTLY NEWER version of elem-shared -> re-importing older backup must NOT overwrite it.
      await dst.elementsRepo.saveElement(
        elemShared.copyWith(
          title: 'Integral Table v2 (Newer Local)',
          updatedAt: DateTime.utc(2026, 12, 21, 12, 0),
        ),
      );
      await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPolicy: InkpackCollisionPolicy.skip,
      );
      final preservedNewer = await dst.elementsRepo.getElement('elem-shared');
      expect(preservedNewer!.title, 'Integral Table v2 (Newer Local)');

      // Local has an OLDER version -> importing newer backup updates it atomically.
      await dst.elementsRepo.saveElement(
        elemShared.copyWith(
          title: 'Integral Table v0 (Older Local)',
          updatedAt: DateTime.utc(2026, 12, 19, 12, 0),
        ),
      );
      await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPolicy: InkpackCollisionPolicy.skip,
      );
      final updatedFromBackup = await dst.elementsRepo.getElement(
        'elem-shared',
      );
      expect(updatedFromBackup!.title, 'Integral Table');

      // Equal timestamp, divergent content -> preserves BOTH via deterministic copy ID (and stays idempotent on repeat).
      await dst.elementsRepo.saveElement(
        elemShared.copyWith(
          title: 'Integral Table Divergent Same-Time',
          updatedAt: DateTime.utc(2026, 12, 20, 12, 0),
        ),
      );
      await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPolicy: InkpackCollisionPolicy.skip,
      );
      final afterDivergent1 = await dst.elementsRepo.listElements();
      expect(afterDivergent1.length, 3);
      await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPolicy: InkpackCollisionPolicy.skip,
      );
      final afterDivergent2 = await dst.elementsRepo.listElements();
      expect(afterDivergent2.length, 3);
    });

    test('imports legacy .inkpack archive without elements/ cleanly and omits elements/ when library is empty', () async {
      final src = await _TestDevice.create('inknotes_inkpack_legacy_src_');
      final dst = await _TestDevice.create('inknotes_inkpack_legacy_dst_');
      addTearDown(src.dispose);
      addTearDown(dst.dispose);

      await src.libraryRepo.createNotebook(title: 'Legacy Notebook');

      // Export with 0 local elements -> archive must NOT contain any elements/ entry.
      final archivePath = p.join(
        src.rootDir.path,
        'legacy_no_elements.inkpack',
      );
      final exportRes = await src.inkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );
      expect(exportRes.elementsCount, 0);

      final zip = ZipDecoder().decodeBytes(
        await File(archivePath).readAsBytes(),
      );
      expect(zip.files.where((f) => f.name.startsWith('elements/')), isEmpty);

      // Import into destination that already has a local element -> succeeds and keeps local element untouched.
      await dst.elementsRepo.saveElement(_sampleElement(id: 'dst-elem'));
      final importRes = await dst.inkpack.importInkpack(
        archiveFilePath: archivePath,
      );
      expect(importRes.importedNotebooks.length, 1);
      expect(importRes.importedElementsCount, 0);
      expect(
        (await dst.elementsRepo.getElement('dst-elem'))?.title,
        'Wheatstone Bridge',
      );
    });

    test('invalidates elementsListProvider automatically when restoring via inkpackServiceProvider', () async {
      final src = await _TestDevice.create('inknotes_inkpack_prov_src_');
      final dstRoot = await Directory.systemTemp.createTemp(
        'inknotes_inkpack_prov_dst_',
      );
      addTearDown(src.dispose);
      addTearDown(() => _deleteTempDirSafely(dstRoot));

      await src.libraryRepo.createNotebook(title: 'Lab Notes');
      await src.elementsRepo.saveElement(
        _sampleElement(id: 'prov-elem', title: 'Bode Plot Template'),
      );
      final archivePath = p.join(src.rootDir.path, 'prov_backup.inkpack');
      await src.inkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );

      final dstDb = LocalDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dstDb.close);
      final container = ProviderContainer(
        overrides: [
          appDirectoriesProvider.overrideWithValue(
            AppDirectories(overrideRootDir: dstRoot),
          ),
          localDatabaseProvider.overrideWithValue(dstDb),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(elementsListProvider.future);
      expect(initial, isEmpty);

      await container
          .read(inkpackServiceProvider)
          .importInkpack(archiveFilePath: archivePath);

      final refreshed = await container.read(elementsListProvider.future);
      expect(refreshed.length, 1);
      expect(refreshed.first.id, 'prov-elem');
      expect(refreshed.first.title, 'Bode Plot Template');
    });

    test('rejects .inkpack with tampered element SHA-256 or unverified elements/ entry', () async {
      final src = await _TestDevice.create('inknotes_inkpack_tamper_src_');
      final dst = await _TestDevice.create('inknotes_inkpack_tamper_dst_');
      addTearDown(src.dispose);
      addTearDown(dst.dispose);

      await src.libraryRepo.createNotebook(title: 'Secure Notes');
      await src.elementsRepo.saveElement(_sampleElement(id: 'elem-auth'));

      final bytes = await src.inkpack.buildFullLibraryInkpackBytes();
      final decoded = ZipDecoder().decodeBytes(bytes);

      // 1. Add an undeclared stray file under elements/.
      final tampered = Archive();
      for (final file in decoded.files) {
        tampered.addFile(ArchiveFile(file.name, file.size, file.content));
      }
      final strayBytes = utf8.encode('sneaky');
      tampered.addFile(
        ArchiveFile('elements/stray.txt', strayBytes.length, strayBytes),
      );
      final tamperedZip = Uint8List.fromList(ZipEncoder().encode(tampered));

      await expectLater(
        () => dst.inkpack.importInkpackBytes(tamperedZip),
        throwsA(isA<InkpackException>()),
      );

      // 2. Corrupt the .ink payload bytes without updating its SHA-256.
      final badShaArchive = Archive();
      for (final file in decoded.files) {
        if (file.name == 'elements/elem-auth.ink') {
          final mutated = Uint8List.fromList(file.content as List<int>);
          mutated[mutated.length - 1] ^= 0xFF;
          badShaArchive.addFile(
            ArchiveFile(file.name, mutated.length, mutated),
          );
        } else {
          badShaArchive.addFile(
            ArchiveFile(file.name, file.size, file.content),
          );
        }
      }
      final badShaZip = Uint8List.fromList(ZipEncoder().encode(badShaArchive));

      await expectLater(
        () => dst.inkpack.importInkpackBytes(badShaZip),
        throwsA(isA<InkpackException>()),
      );
      expect(await dst.elementsRepo.listElements(), isEmpty);
    });
  });

  group('ManifestSyncEngine 2-device Elements sync parity', () {
    test('syncs newly created element from Device A to Device B via SyncRemoteProvider', () async {
      final remote = _InMemorySyncRemoteProvider();
      final devA = await _TestDevice.create(
        'inknotes_sync_elem_a_',
        nodeId: 'dev-a',
      );
      final devB = await _TestDevice.create(
        'inknotes_sync_elem_b_',
        nodeId: 'dev-b',
      );
      addTearDown(devA.dispose);
      addTearDown(devB.dispose);

      final elem = _sampleElement(
        id: 'elem-sync-1',
        title: 'MOSFET Symbol',
        category: 'Circuits',
        tags: const <String>['transistor', 'analog'],
      );
      await devA.elementsRepo.saveElement(elem);

      final reportA = await devA.syncEngine.syncWith(remote);
      expect(reportA.hasErrors, isFalse);
      expect(reportA.uploadedElements, 1);
      expect(remote.files.keys, contains('elements/manifest.json'));
      final uploadedManifest = ElementsManifest.decodeJson(
        utf8.decode(remote.files['elements/manifest.json']!),
      );
      final uploadedEntry = uploadedManifest.elements.single;
      expect(uploadedEntry.inkPath, isNotNull);
      expect(uploadedEntry.objectsPath, isNotNull);
      expect(remote.files.keys, contains(uploadedEntry.inkPath));
      expect(remote.files.keys, contains(uploadedEntry.objectsPath));

      final reportB = await devB.syncEngine.syncWith(remote);
      expect(reportB.hasErrors, isFalse);
      expect(reportB.downloadedElements, 1);

      final onB = await devB.elementsRepo.getElement('elem-sync-1');
      expect(onB, isNotNull);
      expect(onB!.title, 'MOSFET Symbol');
      expect(onB.category, 'Circuits');
      expect(onB.tags, <String>['transistor', 'analog']);
      expect(onB.strokes.length, 1);
      expect(onB.objects.length, 2);
    });

    test('converges deterministically on concurrent offline edits (distinct + same element) with zero data loss', () async {
      final remoteDir = await Directory.systemTemp.createTemp(
        'inknotes_sync_elem_remote_',
      );
      addTearDown(() => _deleteTempDirSafely(remoteDir));
      final remote = LocalFolderSyncProvider(rootDirectory: remoteDir);

      final devA = await _TestDevice.create(
        'inknotes_sync_conf_a_',
        nodeId: 'dev-a',
      );
      final devB = await _TestDevice.create(
        'inknotes_sync_conf_b_',
        nodeId: 'dev-b',
      );
      addTearDown(devA.dispose);
      addTearDown(devB.dispose);

      // Initial baseline synced on both devices.
      final baseElem = _sampleElement(
        id: 'elem-shared',
        title: 'Base Schematic',
        updatedAt: DateTime.utc(2026, 12, 20, 10, 0),
        labelText: 'V0',
      );
      await devA.elementsRepo.saveElement(baseElem);
      await devA.syncEngine.syncWith(remote);
      await devB.syncEngine.syncWith(remote);

      // Offline edits on BOTH devices:
      // - Distinct new elements: elem-only-a and elem-only-b
      // - Same element edited offline on both A (t=11:00) and B (t=12:00)
      await devA.elementsRepo.saveElement(
        _sampleElement(id: 'elem-only-a', title: 'From A'),
      );
      await devA.elementsRepo.saveElement(
        baseElem.copyWith(
          title: 'Schematic Edited on A',
          updatedAt: DateTime.utc(2026, 12, 20, 11, 0),
          objects: <PageObject>[
            TextPageObject(
              id: 'text-a',
              x: 0,
              y: 0,
              width: 100,
              height: 30,
              text: 'Edit A',
            ),
          ],
        ),
      );

      await devB.elementsRepo.saveElement(
        _sampleElement(id: 'elem-only-b', title: 'From B'),
      );
      await devB.elementsRepo.saveElement(
        baseElem.copyWith(
          title: 'Schematic Edited on B',
          updatedAt: DateTime.utc(2026, 12, 20, 12, 0),
          objects: <PageObject>[
            TextPageObject(
              id: 'text-b',
              x: 0,
              y: 0,
              width: 100,
              height: 30,
              text: 'Edit B',
            ),
          ],
        ),
      );

      // Bilateral sync pass: A -> B -> A.
      final rA1 = await devA.syncEngine.syncWith(remote);
      expect(rA1.hasErrors, isFalse);

      final rB1 = await devB.syncEngine.syncWith(remote);
      expect(rB1.hasErrors, isFalse);
      expect(rB1.elementConflictsCreated, 1);

      final rA2 = await devA.syncEngine.syncWith(remote);
      expect(rA2.hasErrors, isFalse);

      // Subsequent sync is an idempotent no-op with 0 additional conflicts.
      final rB2 = await devB.syncEngine.syncWith(remote);
      expect(rB2.hasErrors, isFalse);
      expect(rB2.elementConflictsCreated, 0);

      final listA = await devA.elementsRepo.listElements();
      final listB = await devB.elementsRepo.listElements();

      // Both devices converged to the exact same 4 elements (shared winner +
      // preserved conflict copy + elem-only-a + elem-only-b) with ZERO data loss.
      expect(listA.length, 4);
      expect(listB.length, 4);
      expect(
        listA.map((e) => e.id).toSet(),
        equals(listB.map((e) => e.id).toSet()),
      );
      expect(
        listA.map((e) => e.title).toSet(),
        equals(<String>{
          'Schematic Edited on B',
          'Schematic Edited on A',
          'From A',
          'From B',
        }),
      );
      expect(
        listB.map((e) => e.title).toSet(),
        equals(listA.map((e) => e.title).toSet()),
      );
    });

    test('propagates deletion tombstone without resurrection, and strictly newer offline edit beats tombstone', () async {
      final remote = _InMemorySyncRemoteProvider();
      var nowUtc = DateTime.utc(2026, 12, 20, 10, 0);

      final devA = await _TestDevice.create(
        'inknotes_sync_tomb_a_',
        clock: () => nowUtc,
        nodeId: 'dev-a',
      );
      final devB = await _TestDevice.create(
        'inknotes_sync_tomb_b_',
        clock: () => nowUtc,
        nodeId: 'dev-b',
      );
      addTearDown(devA.dispose);
      addTearDown(devB.dispose);

      final elemDel = _sampleElement(
        id: 'elem-to-delete',
        title: 'Ephemeral Sticker',
        updatedAt: DateTime.utc(2026, 12, 20, 10, 0),
      );
      final elemResurrect = _sampleElement(
        id: 'elem-to-resurrect',
        title: 'Resurrected Diagram',
        updatedAt: DateTime.utc(2026, 12, 20, 10, 0),
      );
      await devA.elementsRepo.saveElement(elemDel);
      await devA.elementsRepo.saveElement(elemResurrect);
      await devA.syncEngine.syncWith(remote);
      await devB.syncEngine.syncWith(remote);

      // At 11:00 Device A deletes BOTH elements.
      nowUtc = DateTime.utc(2026, 12, 20, 11, 0);
      await devA.elementsRepo.deleteElement(
        'elem-to-delete',
        deletedAt: DateTime.utc(2026, 12, 20, 11, 0),
      );
      await devA.elementsRepo.deleteElement(
        'elem-to-resurrect',
        deletedAt: DateTime.utc(2026, 12, 20, 11, 0),
      );
      final delSyncA = await devA.syncEngine.syncWith(remote);
      expect(delSyncA.hasErrors, isFalse);
      expect(delSyncA.deletedElements, 2);

      // Meanwhile offline at 12:00 (strictly newer than 11:00 deletion),
      // Device B edits `elem-to-resurrect` while leaving `elem-to-delete` untouched.
      nowUtc = DateTime.utc(2026, 12, 20, 12, 0);
      await devB.elementsRepo.saveElement(
        elemResurrect.copyWith(
          title: 'Resurrected Diagram v2',
          updatedAt: DateTime.utc(2026, 12, 20, 12, 0),
        ),
      );

      // Device B syncs: `elem-to-delete` is removed locally, `elem-to-resurrect` wins & clears tombstone!
      final syncB = await devB.syncEngine.syncWith(remote);
      expect(syncB.hasErrors, isFalse);
      expect(await devB.elementsRepo.getElement('elem-to-delete'), isNull);
      final resurrectedOnB = await devB.elementsRepo.getElement(
        'elem-to-resurrect',
      );
      expect(resurrectedOnB?.title, 'Resurrected Diagram v2');

      // Device A syncs again: `elem-to-delete` stays deleted (no resurrection!)
      // and `elem-to-resurrect` comes back with v2 and cleared tombstone!
      final syncA2 = await devA.syncEngine.syncWith(remote);
      expect(syncA2.hasErrors, isFalse);
      expect(await devA.elementsRepo.getElement('elem-to-delete'), isNull);
      final resurrectedOnA = await devA.elementsRepo.getElement(
        'elem-to-resurrect',
      );
      expect(resurrectedOnA?.title, 'Resurrected Diagram v2');

      // Verify remote manifest keeps tombstone for elem-to-delete and cleared tombstone for elem-to-resurrect.
      final remoteManifest = ElementsManifest.decodeJson(
        utf8.decode(remote.files['elements/manifest.json']!),
      );
      expect(remoteManifest.tombstones.containsKey('elem-to-delete'), isTrue);
      expect(
        remoteManifest.tombstones.containsKey('elem-to-resurrect'),
        isFalse,
      );
      expect(remote.files.containsKey('elements/elem-to-delete.ink'), isFalse);
    });

    test('handles legacy remote without elements/manifest.json cleanly (no-op when empty, pushes when populated)', () async {
      final remote = _InMemorySyncRemoteProvider();
      final dev = await _TestDevice.create(
        'inknotes_sync_legacy_rem_',
        nodeId: 'dev-a',
      );
      addTearDown(dev.dispose);

      await dev.libraryRepo.createNotebook(title: 'Notebook Only');

      // Empty local elements + legacy remote -> no error and does not create elements/manifest.json.
      final r1 = await dev.syncEngine.syncWith(remote);
      expect(r1.hasErrors, isFalse);
      expect(r1.uploadedNotebooks, 1);
      expect(r1.uploadedElements, 0);
      expect(remote.files.containsKey('elements/manifest.json'), isFalse);

      // Add a local element -> sync creates elements/manifest.json cleanly.
      await dev.elementsRepo.saveElement(_sampleElement(id: 'elem-first'));
      final r2 = await dev.syncEngine.syncWith(remote);
      expect(r2.hasErrors, isFalse);
      expect(r2.uploadedElements, 1);
      expect(remote.files.containsKey('elements/manifest.json'), isTrue);
    });

    test('quarantines corrupt remote elements/manifest.json without destroying local elements', () async {
      final remote = _InMemorySyncRemoteProvider();
      remote.files['elements/manifest.json'] = Uint8List.fromList(
        utf8.encode('{not valid json'),
      );

      final dev = await _TestDevice.create(
        'inknotes_sync_corrupt_rem_',
        nodeId: 'dev-a',
      );
      addTearDown(dev.dispose);

      await dev.elementsRepo.saveElement(
        _sampleElement(id: 'local-precious', title: 'Do Not Lose Me'),
      );

      final report = await dev.syncEngine.syncWith(remote);
      expect(report.hasCorruptSyncStateWarning, isTrue);

      // Local element is untouched and corrupt manifest snapshot is quarantined.
      final kept = await dev.elementsRepo.getElement('local-precious');
      expect(kept?.title, 'Do Not Lose Me');
      final elementsDir = await dev.dirs.elementsDir();
      final quarantineFiles = elementsDir
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('manifest.json.corrupt.'))
          .toList();
      expect(quarantineFiles, isNotEmpty);
    });
  });
}
