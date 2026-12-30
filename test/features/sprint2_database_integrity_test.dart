// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/database_backup_service.dart';
import 'package:ink_notes/features/library/data/library_integrity_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_section_primitives.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/updates/state/update_checker_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Stroke _makeStroke(String id, {double x0 = 20, double y0 = 30}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
  ),
  points: [
    StrokePoint(x: x0, y: y0, pressure: 0.5),
    StrokePoint(x: x0 + 80, y: y0 + 40, pressure: 0.8),
  ],
);

void _seedLegacySchema(
  void Function(String sql) execute, {
  required int version,
}) {
  final ts = DateTime.utc(2026, 1, 15, 10, 0).millisecondsSinceEpoch ~/ 1000;

  execute('''
    CREATE TABLE folders (
      id TEXT NOT NULL PRIMARY KEY,
      parent_id TEXT NULL,
      name TEXT NOT NULL,
      color_argb INTEGER NOT NULL DEFAULT 4282071798,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER NULL
    );
  ''');

  final notebookTypeCol = version >= 2
      ? "notebook_type TEXT NOT NULL DEFAULT 'notebook',"
      : '';
  final isPinnedCol = version >= 3
      ? 'is_pinned INTEGER NOT NULL DEFAULT 0 CHECK ("is_pinned" IN (0, 1)),'
      : '';

  execute('''
    CREATE TABLE notebooks (
      id TEXT NOT NULL PRIMARY KEY,
      folder_id TEXT NULL,
      title TEXT NOT NULL,
      $notebookTypeCol
      cover_color_argb INTEGER NOT NULL DEFAULT 4280166715,
      default_template TEXT NOT NULL DEFAULT 'dotted',
      default_background TEXT NOT NULL DEFAULT 'white',
      source_pdf_rel_path TEXT NULL,
      is_favorite INTEGER NOT NULL DEFAULT 0 CHECK ("is_favorite" IN (0, 1)),
      $isPinnedCol
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER NULL
    );
  ''');

  execute('''
    CREATE TABLE pages (
      id TEXT NOT NULL PRIMARY KEY,
      notebook_id TEXT NOT NULL,
      page_index INTEGER NOT NULL,
      width_pt REAL NOT NULL DEFAULT 595.0,
      height_pt REAL NOT NULL DEFAULT 842.0,
      template_type TEXT NOT NULL DEFAULT 'dotted',
      background_type TEXT NOT NULL DEFAULT 'white',
      pdf_page_number INTEGER NULL,
      ink_file_rel_path TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER NULL
    );
  ''');

  // Seed valid rows plus intentionally dangling references from pre-v4 schema.
  execute('''
    INSERT INTO folders (id, parent_id, name, created_at, updated_at)
    VALUES
      ('f-root', NULL, 'Engineering', $ts, $ts),
      ('f-child', 'f-root', 'Physics', $ts, $ts),
      ('f-dangling', 'f-missing-parent', 'Recovered Folder', $ts, $ts);
  ''');

  if (version == 1) {
    execute('''
      INSERT INTO notebooks (id, folder_id, title, created_at, updated_at)
      VALUES
        ('nb-valid', 'f-child', 'Thermodynamics', $ts, $ts),
        ('nb-dangling', 'f-missing-folder', 'Loose Notes', $ts, $ts);
    ''');
  } else if (version == 2) {
    execute('''
      INSERT INTO notebooks (id, folder_id, title, notebook_type, created_at, updated_at)
      VALUES
        ('nb-valid', 'f-child', 'Thermodynamics', 'whiteboard', $ts, $ts),
        ('nb-dangling', 'f-missing-folder', 'Loose Notes', 'notebook', $ts, $ts);
    ''');
  } else {
    execute('''
      INSERT INTO notebooks (id, folder_id, title, notebook_type, is_pinned, created_at, updated_at)
      VALUES
        ('nb-valid', 'f-child', 'Thermodynamics', 'whiteboard', 1, $ts, $ts),
        ('nb-dangling', 'f-missing-folder', 'Loose Notes', 'notebook', 0, $ts, $ts);
    ''');
  }

  execute('''
    INSERT INTO pages (id, notebook_id, page_index, ink_file_rel_path, created_at, updated_at)
    VALUES
      ('pg-1', 'nb-valid', 0, 'notebooks/nb-valid/pages/pg-1.ink', $ts, $ts),
      ('pg-orphan', 'nb-nonexistent', 0, 'notebooks/nb-nonexistent/pages/pg-orphan.ink', $ts, $ts);
  ''');

  execute('PRAGMA user_version = $version;');
}

final class _FailingVacuumInterceptor extends drift.QueryInterceptor {
  bool failVacuumInto = true;
  bool walCheckpointCalled = false;

  @override
  Future<void> runCustom(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final upper = statement.trim().toUpperCase();
    if (failVacuumInto && upper.startsWith('VACUUM INTO')) {
      throw StateError('Simulated VACUUM INTO failure');
    }
    if (upper.startsWith('PRAGMA WAL_CHECKPOINT')) {
      walCheckpointCalled = true;
    }
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final upper = statement.trim().toUpperCase();
    if (upper.startsWith('PRAGMA WAL_CHECKPOINT')) {
      walCheckpointCalled = true;
    }
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  group('Drift schema v4 migrations (v1/v2/v3 -> v4) & indexes', () {
    for (final startVersion in const <int>[1, 2, 3]) {
      test(
        'migrates raw v$startVersion schema cleanly to v4, sanitizes dangling FKs, and creates all indexes',
        () async {
          final tempDir = await Directory.systemTemp.createTemp(
            'ink_notes_migrate_v${startVersion}_',
          );
          addTearDown(() async {
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });

          final dbFile = File(p.join(tempDir.path, 'library.sqlite'));
          final db = LocalDatabase.forTesting(
            NativeDatabase(
              dbFile,
              setup: (rawDb) {
                final uv =
                    rawDb.select('PRAGMA user_version;').first.values.first
                        as int;
                if (uv == 0) {
                  _seedLegacySchema(rawDb.execute, version: startVersion);
                }
              },
            ),
          );
          addTearDown(db.close);

          // Trigger open + migration.
          final folders = await db.select(db.folders).get();
          final notebooks = await db.select(db.notebooks).get();
          final pages = await db.select(db.pages).get();

          // Verify user_version matches current schemaVersion.
          final uvRow = await db
              .customSelect('PRAGMA user_version;')
              .getSingle();
          expect(uvRow.data.values.first, db.schemaVersion);

          // Verify all valid folders & notebooks survived and dangling refs were sanitized.
          expect(folders.map((f) => f.id).toSet(), {
            'f-root',
            'f-child',
            'f-dangling',
          });
          final childFolder = folders.firstWhere((f) => f.id == 'f-child');
          expect(childFolder.parentId, 'f-root');
          final danglingFolder = folders.firstWhere(
            (f) => f.id == 'f-dangling',
          );
          expect(danglingFolder.parentId, isNull);

          expect(notebooks.map((n) => n.id).toSet(), {
            'nb-valid',
            'nb-dangling',
          });
          final validNb = notebooks.firstWhere((n) => n.id == 'nb-valid');
          expect(validNb.folderId, 'f-child');
          if (startVersion >= 2) {
            expect(validNb.notebookType, 'whiteboard');
          } else {
            expect(validNb.notebookType, 'notebook');
          }
          if (startVersion >= 3) {
            expect(validNb.isPinned, isTrue);
          } else {
            expect(validNb.isPinned, isFalse);
          }
          final danglingNb = notebooks.firstWhere((n) => n.id == 'nb-dangling');
          expect(danglingNb.folderId, isNull);

          // Valid page survived; orphan page row referencing nonexistent notebook was removed.
          expect(pages.map((pg) => pg.id).toList(), ['pg-1']);

          // Verify all indexes exist in sqlite_master after onUpgrade.
          final indexRows = await db
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'index';",
              )
              .get();
          final indexNames = indexRows
              .map((r) => r.read<String>('name'))
              .toSet();
          expect(indexNames, contains('idx_pages_notebook_order'));
          expect(indexNames, contains('idx_notebooks_folder'));
          expect(indexNames, contains('idx_folders_parent'));

          // Verify PRAGMA foreign_key_check returns 0 violations.
          final fkViolations = await db
              .customSelect('PRAGMA foreign_key_check;')
              .get();
          expect(fkViolations, isEmpty);

          // Verify live FK constraints are active on the migrated tables.
          await expectLater(
            db
                .into(db.pages)
                .insert(
                  PagesCompanion.insert(
                    id: 'pg-bad',
                    notebookId: 'nb-does-not-exist',
                    pageIndex: 0,
                    inkFileRelPath:
                        'notebooks/nb-does-not-exist/pages/pg-bad.ink',
                    createdAt: DateTime.now(),
                    updatedAt: DateTime.now(),
                  ),
                ),
            throwsA(isA<Object>()),
          );
        },
      );
    }
  });

  group('Live SQLite foreign key constraints on fresh v4 database', () {
    late Directory tempRoot;
    late AppDirectories dirs;
    late LocalDatabase db;
    late PageStorageService storage;
    late LibraryRepository repo;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('ink_notes_fk_v4_');
      dirs = AppDirectories(overrideRootDir: tempRoot);
      final dbFile = await dirs.databaseFile();
      db = LocalDatabase.forTesting(NativeDatabase(dbFile));
      storage = PageStorageService(directories: dirs);
      repo = LibraryRepository(database: db, storage: storage);
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('enforces FK on insert, cascades page deletion, and sets folder refs to NULL', () async {
      // Confirm PRAGMA foreign_keys = ON.
      final fkPragma = await db
          .customSelect('PRAGMA foreign_keys;')
          .getSingle();
      expect(fkPragma.data.values.first, 1);

      // Confirm indexes exist on fresh create too.
      final indexRows = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'index';")
          .get();
      final indexNames = indexRows.map((r) => r.read<String>('name')).toSet();
      expect(indexNames, contains('idx_pages_notebook_order'));
      expect(indexNames, contains('idx_notebooks_folder'));
      expect(indexNames, contains('idx_folders_parent'));

      // 1. Inserting a page referencing a non-existent notebook fails with SQLite FK error.
      await expectLater(
        db
            .into(db.pages)
            .insert(
              PagesCompanion.insert(
                id: 'orphan-page',
                notebookId: 'non-existent-notebook',
                pageIndex: 0,
                inkFileRelPath:
                    'notebooks/non-existent-notebook/pages/orphan-page.ink',
                createdAt: DateTime.now(),
                updatedAt: DateTime.now(),
              ),
            ),
        throwsA(
          predicate<Object>(
            (e) => e.toString().toUpperCase().contains('FOREIGN KEY'),
          ),
        ),
      );

      // 2. Deleting a folder sets child folder parent_id and child notebook folder_id to NULL.
      final parentFolder = await repo.createFolder(name: 'Parent');
      final childFolder = await repo.createFolder(
        name: 'Child',
        parentId: parentFolder.id,
      );
      final nb = await repo.createNotebook(
        title: 'Signals & Systems',
        folderId: parentFolder.id,
      );
      expect((await repo.getActivePages(nb.id)).length, 1);

      // Direct SQL delete of parent folder triggers ON DELETE SET NULL.
      await (db.delete(
        db.folders,
      )..where((f) => f.id.equals(parentFolder.id))).go();

      final reloadedChildFolder = await repo.getFolder(childFolder.id);
      expect(reloadedChildFolder, isNotNull);
      expect(reloadedChildFolder!.parentId, isNull);

      final reloadedNb = await repo.getNotebook(nb.id);
      expect(reloadedNb, isNotNull);
      expect(reloadedNb!.folderId, isNull);

      // 3. Upserting an existing notebook preserves its pages (no accidental cascade).
      await repo.upsertNotebookRecord(
        reloadedNb.copyWith(title: 'Signals & Systems (Updated)'),
      );
      expect((await repo.getActivePages(nb.id)).length, 1);

      // 4. Direct delete of parent notebook cascades to its pages (ON DELETE CASCADE).
      await (db.delete(db.notebooks)..where((n) => n.id.equals(nb.id))).go();
      final pagesAfterCascade = await (db.select(
        db.pages,
      )..where((pg) => pg.notebookId.equals(nb.id))).get();
      expect(pagesAfterCascade, isEmpty);

      // Zero FK violations overall.
      final fkViolations = await db
          .customSelect('PRAGMA foreign_key_check;')
          .get();
      expect(fkViolations, isEmpty);
    });
  });

  group('LibraryIntegrityService scan() & non-destructive repair()', () {
    late Directory tempRoot;
    late AppDirectories dirs;
    late LocalDatabase db;
    late PageStorageService storage;
    late LibraryRepository repo;
    late LocalLogService logService;
    late LibraryIntegrityService integrity;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'ink_notes_integrity_test_',
      );
      dirs = AppDirectories(overrideRootDir: tempRoot);
      final dbFile = await dirs.databaseFile();
      db = LocalDatabase.forTesting(NativeDatabase(dbFile));
      storage = PageStorageService(directories: dirs);
      repo = LibraryRepository(database: db, storage: storage);
      logService = LocalLogService(
        rootDirectory: tempRoot,
        clock: () => DateTime.utc(2026, 12, 6, 23, 30, 0),
      );
      integrity = LibraryIntegrityService(
        database: db,
        directories: dirs,
        storage: storage,
        logService: logService,
        clock: () => DateTime.utc(2026, 12, 6, 23, 30, 0),
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('clean healthy library (including trashed notebook, sidecar assets, and .bak) reports 0 issues', () async {
      final folder = await repo.createFolder(name: 'STEM');
      final activeNb = await repo.createNotebook(
        title: 'Active Notebook',
        folderId: folder.id,
      );
      final activePage = (await repo.getActivePages(activeNb.id)).single;

      // Save strokes twice so both `.ink` and `.ink.bak` exist.
      await repo.savePageInk(
        notebookId: activeNb.id,
        pageId: activePage.id,
        strokes: [_makeStroke('s1')],
      );
      await repo.savePageInk(
        notebookId: activeNb.id,
        pageId: activePage.id,
        strokes: [_makeStroke('s1'), _makeStroke('s2', x0: 40)],
      );

      // Save session metadata and an image asset referenced by sidecar JSON.
      await storage.saveLastOpenedPageIndex(activeNb.id, 0);
      final externalImg = File(p.join(tempRoot.path, 'diagram.png'));
      await externalImg.writeAsBytes(const <int>[137, 80, 78, 71], flush: true);
      final assetRel = await repo.copyImageForNotebook(
        notebookId: activeNb.id,
        sourceImagePath: externalImg.path,
      );
      await repo.savePageSidecar(
        notebookId: activeNb.id,
        pageId: activePage.id,
        data: PageSidecarData(
          objects: [
            ImagePageObject(
              id: 'img-1',
              x: 10,
              y: 10,
              width: 100,
              height: 80,
              imageRelPath: assetRel,
            ),
          ],
        ),
      );

      // Create a second notebook with valid ink and move it to Trash.
      final trashedNb = await repo.createNotebook(title: 'Trashed Notes');
      final trashedPage = (await repo.getActivePages(trashedNb.id)).single;
      await repo.savePageInk(
        notebookId: trashedNb.id,
        pageId: trashedPage.id,
        strokes: [_makeStroke('trashed-s1')],
      );
      await repo.softDeleteNotebook(trashedNb.id);

      final report = await integrity.scan();
      expect(report.isHealthy, isTrue);
      expect(report.hasIssues, isFalse);
      expect(report.totalIssues, 0);
      expect(report.checkedFolders, 1);
      expect(report.checkedNotebooks, 2);
      expect(report.checkedPages, 2);
      expect(report.missingFiles, isEmpty);
      expect(report.orphanFiles, isEmpty);
      expect(report.recoverableCorruptPages, isEmpty);
      expect(report.unrecoverableCorruptPages, isEmpty);
    });

    test('detects missing .ink and missing source.pdf without deleting DB records on repair', () async {
      final nb = await repo.createNotebook(title: 'Missing Ink NB');
      final page = (await repo.getActivePages(nb.id)).single;
      // Save ink twice so `.ink.bak` exists, then delete primary `.ink` to
      // simulate a genuinely lost `.ink` (as opposed to an unannotated blank page).
      await repo.savePageInk(
        notebookId: nb.id,
        pageId: page.id,
        strokes: [_makeStroke('lost-v1')],
      );
      await repo.savePageInk(
        notebookId: nb.id,
        pageId: page.id,
        strokes: [_makeStroke('lost-v2', x0: 40)],
      );
      final inkFile = await storage.resolveFile(page.inkFileRelPath);
      await inkFile.delete();
      // Also attach a sourcePdfRelPath pointing to a nonexistent PDF.
      final pdfRel = PageStorageService.relativeSourcePdfPath(nb.id);
      await (db.update(db.notebooks)..where((n) => n.id.equals(nb.id))).write(
        NotebooksCompanion(sourcePdfRelPath: drift.Value(pdfRel)),
      );

      final report = await integrity.scan();
      expect(report.hasIssues, isTrue);
      expect(report.hasRepairableIssues, isFalse);
      expect(report.missingFiles.length, 2);
      expect(report.missingFiles.map((m) => m.kind).toSet(), {
        MissingFileKind.pageInk,
        MissingFileKind.sourcePdf,
      });
      expect(
        report.missingFiles
            .firstWhere((m) => m.kind == MissingFileKind.pageInk)
            .pageId,
        page.id,
      );

      // Repair must remain non-destructive and keep DB rows intact.
      final repairResult = await integrity.repair(report: report);
      expect(repairResult.totalRepaired, 0);
      expect(repairResult.unresolvedMissingFiles.length, 2);
      expect(await repo.getNotebook(nb.id), isNotNull);
      expect((await repo.getActivePages(nb.id)).length, 1);
    });

    test('detects orphan files and moves them non-destructively to quarantine preserving content', () async {
      final nb = await repo.createNotebook(title: 'Clean NB');
      final page = (await repo.getActivePages(nb.id)).single;
      await repo.savePageInk(
        notebookId: nb.id,
        pageId: page.id,
        strokes: [_makeStroke('keep-me')],
      );

      // Create two orphan files inside notebooks/:
      // 1) Stray file inside an unknown notebook folder
      final orphanDir = Directory(
        p.join((await dirs.notebooksDir()).path, 'ghost-notebook', 'pages'),
      );
      await orphanDir.create(recursive: true);
      final orphan1 = File(p.join(orphanDir.path, 'stray-page.ink'));
      const orphan1Payload = 'preserved orphan payload #1';
      await orphan1.writeAsString(orphan1Payload, flush: true);

      // 2) Unreferenced asset inside an active notebook's assets/ folder
      final assetsDir = await dirs.notebookAssetsDir(nb.id);
      final orphan2 = File(p.join(assetsDir.path, 'unused-photo.png'));
      const orphan2Payload = <int>[1, 2, 3, 4, 5, 6, 7];
      await orphan2.writeAsBytes(orphan2Payload, flush: true);

      final scanBefore = await integrity.scan();
      expect(scanBefore.orphanFiles.length, 2);
      expect(scanBefore.hasRepairableIssues, isTrue);

      final repairResult = await integrity.repair(report: scanBefore);
      expect(repairResult.hasErrors, isFalse);
      expect(repairResult.quarantinedOrphans.length, 2);
      expect(repairResult.quarantineDirectoryPath, isNotNull);

      // Original locations are gone, quarantined files exist with identical content.
      expect(await orphan1.exists(), isFalse);
      expect(await orphan2.exists(), isFalse);

      final q1 = repairResult.quarantinedOrphans.firstWhere(
        (r) => r.originalRelativePath.endsWith('stray-page.ink'),
      );
      expect(await File(q1.quarantinedPath).readAsString(), orphan1Payload);
      expect(
        p.isWithin(p.join(tempRoot.path, 'quarantine'), q1.quarantinedPath),
        isTrue,
      );

      final q2 = repairResult.quarantinedOrphans.firstWhere(
        (r) => r.originalRelativePath.endsWith('unused-photo.png'),
      );
      expect(await File(q2.quarantinedPath).readAsBytes(), orphan2Payload);

      // Re-scanning after repair reports 0 issues.
      final scanAfter = await integrity.scan();
      expect(scanAfter.isHealthy, isTrue);
      expect(scanAfter.orphanFiles, isEmpty);
    });

    test('detects corrupt .ink with valid .bak, quarantines corrupt file, and restores readable strokes', () async {
      final nb = await repo.createNotebook(title: 'Recoverable NB');
      final page = (await repo.getActivePages(nb.id)).single;

      // First save writes primary `.ink`; second save creates `.ink.bak` with v1 strokes.
      await repo.savePageInk(
        notebookId: nb.id,
        pageId: page.id,
        strokes: [_makeStroke('v1-backup-stroke', x0: 15, y0: 25)],
      );
      await repo.savePageInk(
        notebookId: nb.id,
        pageId: page.id,
        strokes: [_makeStroke('v2-primary-stroke', x0: 50, y0: 60)],
      );

      // Corrupt primary `.ink` on disk while leaving `.ink.bak` intact.
      final inkFile = await storage.resolveFile(page.inkFileRelPath);
      const corruptBytes = <int>[0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x42];
      await inkFile.writeAsBytes(corruptBytes, flush: true);

      final scanBefore = await integrity.scan();
      expect(scanBefore.recoverableCorruptPages.length, 1);
      expect(scanBefore.unrecoverableCorruptPages, isEmpty);
      expect(scanBefore.recoverableCorruptPages.single.pageId, page.id);
      expect(scanBefore.recoverableCorruptPages.single.hasValidBackup, isTrue);

      final repairResult = await integrity.repair(report: scanBefore);
      expect(repairResult.hasErrors, isFalse);
      expect(repairResult.restoredPages.length, 1);
      final restored = repairResult.restoredPages.single;
      expect(restored.pageId, page.id);
      expect(restored.quarantinedCorruptPath, isNotNull);
      expect(
        await File(restored.quarantinedCorruptPath!).readAsBytes(),
        equals(corruptBytes),
      );

      // Page strokes now decode cleanly from the restored `.bak` payload.
      final reloadedStrokes = await repo.loadPageInk(page);
      expect(reloadedStrokes.map((s) => s.id).toList(), ['v1-backup-stroke']);

      // Subsequent scan is completely healthy (`.corrupt.<ts>` is not flagged as orphan).
      final scanAfter = await integrity.scan();
      expect(scanAfter.isHealthy, isTrue);
      expect(scanAfter.totalIssues, 0);
    });

    test('detects corrupt .ink without valid .bak as unrecoverable and leaves file untouched on repair', () async {
      final nb = await repo.createNotebook(title: 'Unrecoverable NB');
      final page = (await repo.getActivePages(nb.id)).single;
      final inkFile = await storage.resolveFile(page.inkFileRelPath);
      await inkFile.parent.create(recursive: true);

      const corruptBytes = <int>[0x10, 0x20, 0x30, 0x40];
      await inkFile.writeAsBytes(corruptBytes, flush: true);

      final scanBefore = await integrity.scan();
      expect(scanBefore.recoverableCorruptPages, isEmpty);
      expect(scanBefore.unrecoverableCorruptPages.length, 1);
      expect(scanBefore.unrecoverableCorruptPages.single.pageId, page.id);
      expect(scanBefore.hasRepairableIssues, isFalse);

      final repairResult = await integrity.repair(report: scanBefore);
      expect(repairResult.totalRepaired, 0);
      expect(repairResult.unrecoverableCorruptPages.length, 1);
      // Corrupt file must NOT be deleted or destroyed when no valid backup exists.
      expect(await inkFile.exists(), isTrue);
      expect(await inkFile.readAsBytes(), equals(corruptBytes));
    });
  });

  group('SettingsDialog Verify & Repair Library UI', () {
    late Directory tempRoot;
    late AppDirectories dirs;
    late LocalDatabase db;
    late PageStorageService storage;
    late LibraryRepository repo;
    late LocalLogService logService;
    late LibraryIntegrityService integrityService;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'ink_notes_settings_integrity_ui_',
      );
      dirs = AppDirectories(overrideRootDir: tempRoot);
      final dbFile = await dirs.databaseFile();
      db = LocalDatabase.forTesting(NativeDatabase(dbFile));
      storage = PageStorageService(directories: dirs);
      repo = LibraryRepository(database: db, storage: storage);
      logService = LocalLogService(
        rootDirectory: tempRoot,
        clock: () => DateTime.utc(2026, 12, 6, 23, 45, 0),
      );
      integrityService = LibraryIntegrityService(
        database: db,
        directories: dirs,
        storage: storage,
        logService: logService,
        clock: () => DateTime.utc(2026, 12, 6, 23, 45, 0),
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    Future<void> waitForFinder(
      WidgetTester tester,
      Finder finder, {
      Duration timeout = const Duration(seconds: 15),
    }) async {
      final sw = Stopwatch()..start();
      while (sw.elapsed < timeout) {
        if (finder.evaluate().isNotEmpty) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      if (finder.evaluate().isNotEmpty) return;

      final loadingBanners = find
          .byType(SettingsLoadingBanner)
          .evaluate()
          .map((e) => (e.widget as SettingsLoadingBanner).message)
          .toList();
      final statusBoxes = find.byType(SettingsStatusMessageBox).evaluate().map((
        e,
      ) {
        final box = e.widget as SettingsStatusMessageBox;
        return '${box.tone.name}: ${box.message}';
      }).toList();
      fail(
        'Timed out after ${sw.elapsed.inMilliseconds}ms waiting for $finder '
        '(SettingsLoadingBanner: $loadingBanners, '
        'SettingsStatusMessageBox: $statusBoxes)',
      );
    }

    testWidgets(
      'verifies library, surfaces repairable issues, runs non-destructive repair, and updates status',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // Seed 1 recoverable corrupt page + 1 orphan file.
        late final String pageId;
        late final String nbId;
        await tester.runAsync(() async {
          final nb = await repo.createNotebook(title: 'UI Integrity Test');
          nbId = nb.id;
          final page = (await repo.getActivePages(nb.id)).single;
          pageId = page.id;

          await repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: [_makeStroke('ui-bak-stroke')],
          );
          await repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: [_makeStroke('ui-primary-stroke')],
          );
          final inkFile = await storage.resolveFile(page.inkFileRelPath);
          await inkFile.writeAsBytes(const <int>[
            0xFF,
            0xEE,
            0xDD,
          ], flush: true);

          final strayFile = File(
            p.join((await dirs.notebooksDir()).path, 'stray_orphan.bin'),
          );
          await strayFile.writeAsBytes(utf8.encode('orphan-data'), flush: true);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              appVersionProvider.overrideWith((ref) async => '0.8.0'),
            ],
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: Center(
                  child: SettingsDialog(
                    onOpenBackups: () {},
                    logService: logService,
                    integrityService: integrityService,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final verifyBtn = find.byKey(
          const Key('settings_verify_library_button'),
        );
        expect(verifyBtn, findsOneWidget);
        await tester.ensureVisible(verifyBtn);
        await tester.pumpAndSettle();

        // Tap Verify library -> waits deterministically for real async scan + isolate validation.
        await tester.tap(verifyBtn);
        await tester.pump();
        await waitForFinder(
          tester,
          find.byKey(const Key('settings_integrity_scan_summary')),
        );

        expect(
          find.byKey(const Key('settings_integrity_status_banner')),
          findsOneWidget,
        );
        final repairBtn = find.byKey(
          const Key('settings_repair_library_button'),
        );
        expect(repairBtn, findsOneWidget);
        await tester.ensureVisible(repairBtn);
        await tester.pumpAndSettle();

        // Tap Repair library -> restores .bak and quarantines orphan, then refreshes scan.
        await tester.tap(repairBtn);
        await tester.pump();
        await waitForFinder(
          tester,
          find.byKey(const Key('settings_integrity_repair_summary')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_integrity_repair_summary')),
          findsOneWidget,
        );
        // After repair, zero repairable issues remain so Repair button disappears.
        expect(
          find.byKey(const Key('settings_repair_library_button')),
          findsNothing,
        );

        // Confirm on-disk state was genuinely repaired.
        await tester.runAsync(() async {
          final pages = await repo.getActivePages(nbId);
          expect(pages.single.id, pageId);
          final strokes = await repo.loadPageInk(pages.single);
          expect(strokes.map((s) => s.id).toList(), ['ui-bak-stroke']);
        });

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'displays healthy summary with no repair button when library has zero issues',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.runAsync(() async {
          final nb = await repo.createNotebook(title: 'Healthy UI NB');
          final page = (await repo.getActivePages(nb.id)).single;
          await repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: [_makeStroke('healthy-stroke')],
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              appVersionProvider.overrideWith((ref) async => '0.8.0'),
            ],
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: Center(
                  child: SettingsDialog(
                    onOpenBackups: () {},
                    logService: logService,
                    integrityService: integrityService,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final verifyBtn = find.byKey(
          const Key('settings_verify_library_button'),
        );
        await tester.ensureVisible(verifyBtn);
        await tester.pumpAndSettle();

        await tester.tap(verifyBtn);
        await tester.pump();
        await waitForFinder(
          tester,
          find.byKey(const Key('settings_integrity_scan_summary')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_repair_library_button')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('DatabaseBackupService wal_checkpoint & PRAGMA quick_check integrity', () {
    late Directory tempRoot;
    late AppDirectories dirs;
    late LocalLogService logService;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'ink_notes_backup_integrity_',
      );
      dirs = AppDirectories(overrideRootDir: tempRoot);
      logService = LocalLogService(
        rootDirectory: tempRoot,
        clock: () => DateTime.utc(2026, 12, 8, 10, 0, 0),
      );
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
      'accepts a healthy SQLite backup passing PRAGMA quick_check',
      () async {
        final dbFile = await dirs.databaseFile();
        final db = LocalDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(db.close);

        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);
        await repo.createNotebook(title: 'Healthy Backup Notebook');

        final backupService = DatabaseBackupService(
          database: db,
          directories: dirs,
          clock: () => DateTime.utc(2026, 12, 8, 10, 0, 0),
          logService: logService,
        );

        final backup = await backupService.createBackupIfDue(force: true);
        expect(backup, isNotNull);
        expect(await backup!.file.exists(), isTrue);
        expect(await backupService.validateBackupFile(backup.file), isTrue);

        final validBackups = await backupService.listValidBackups();
        expect(validBackups.map((b) => b.file.path), [backup.file.path]);
        expect(await logService.readLogs(), isEmpty);
      },
    );

    test('rejects and discards a corrupt backup even when SQLite 3 header bytes are valid', () async {
      final dbFile = await dirs.databaseFile();
      final interceptor = _FailingVacuumInterceptor();
      final db = LocalDatabase.forTesting(
        NativeDatabase(dbFile).interceptWith(interceptor),
      );
      addTearDown(db.close);

      // Touch the DB so schema is initialized, then point backupService at
      // a separate directory whose library.sqlite has a valid 16-byte
      // "SQLite format 3\0" header followed by corrupt garbage bytes.
      await db.select(db.notebooks).get();

      final corruptRoot = await Directory.systemTemp.createTemp(
        'ink_notes_corrupt_backup_src_',
      );
      addTearDown(() async {
        if (await corruptRoot.exists()) {
          await corruptRoot.delete(recursive: true);
        }
      });
      final corruptDirs = AppDirectories(overrideRootDir: corruptRoot);
      final corruptSourceFile = await corruptDirs.databaseFile();
      await corruptSourceFile.parent.create(recursive: true);

      final sqliteHeaderBytes = <int>[...utf8.encode('SQLite format 3'), 0x00];
      final corruptPayload = <int>[
        ...sqliteHeaderBytes,
        ...List<int>.filled(4096 - sqliteHeaderBytes.length, 0xA5),
      ];
      await corruptSourceFile.writeAsBytes(corruptPayload, flush: true);

      // Also plant a corrupt pre-existing snapshot with a valid SQLite header
      // inside backupsDir to verify listValidBackups() rejects it too.
      final backupsDir = await corruptDirs.backupsDir();
      final plantedCorrupt = File(
        p.join(backupsDir.path, 'library_backup_1700000000000.sqlite'),
      );
      await plantedCorrupt.writeAsBytes(corruptPayload, flush: true);

      final backupService = DatabaseBackupService(
        database: db,
        directories: corruptDirs,
        clock: () => DateTime.utc(2026, 12, 8, 10, 5, 0),
        logService: logService,
      );

      // 1. Direct validation & listing reject the header-valid corrupt file.
      expect(await backupService.validateBackupFile(plantedCorrupt), isFalse);
      expect(await backupService.listValidBackups(), isEmpty);

      // 2. End-to-end backup creation falls back to copying corruptSourceFile,
      //    fails PRAGMA quick_check, deletes the temp file, and returns null.
      final created = await backupService.createBackupIfDue(force: true);
      expect(created, isNull);
      expect(interceptor.walCheckpointCalled, isTrue);

      // Verify no new .sqlite or .tmp file remains in backupsDir (and no lock).
      final remainingNames = await backupsDir
          .list()
          .where((e) => e is File)
          .map((e) => p.basename(e.path))
          .toList();
      expect(remainingNames, ['library_backup_1700000000000.sqlite']);

      // Verify quick_check failure was logged to LocalLogService.
      final logs = await logService.readLogs();
      expect(logs, contains('DatabaseBackupService'));
      expect(logs.toLowerCase(), contains('quickcheck'));
    });

    test('runs PRAGMA wal_checkpoint(TRUNCATE) before fallback file copy when VACUUM INTO fails', () async {
      final dbFile = await dirs.databaseFile();
      final interceptor = _FailingVacuumInterceptor();
      final db = LocalDatabase.forTesting(
        NativeDatabase(
          dbFile,
          setup: (rawDb) {
            rawDb.execute('PRAGMA journal_mode = WAL;');
          },
        ).interceptWith(interceptor),
      );
      addTearDown(db.close);

      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      final createdNb = await repo.createNotebook(
        title: 'WAL Checkpointed Notebook',
      );

      final backupService = DatabaseBackupService(
        database: db,
        directories: dirs,
        clock: () => DateTime.utc(2026, 12, 8, 10, 10, 0),
        logService: logService,
      );

      final backup = await backupService.createBackupIfDue(force: true);
      expect(interceptor.walCheckpointCalled, isTrue);
      expect(backup, isNotNull);
      expect(await backup!.file.exists(), isTrue);

      // Open the fallback backup snapshot independently and verify the
      // WAL-committed notebook row was flushed into the copied snapshot.
      final verifyExecutor = NativeDatabase(
        backup.file,
        enableMigrations: false,
        cachePreparedStatements: false,
        setup: (rawDb) => rawDb.execute('PRAGMA query_only = ON;'),
      );
      try {
        await verifyExecutor.ensureOpen(_TestReadOnlyUser());
        final rows = await verifyExecutor.runSelect(
          'SELECT id FROM notebooks;',
          const <Object?>[],
        );
        expect(rows.map((r) => r['id']), contains(createdNb.id));
      } finally {
        await verifyExecutor.close();
      }
    });

    test(
      'rejects a real SQLite backup whose interior B-tree page is corrupted',
      () async {
        final dbFile = await dirs.databaseFile();
        final db = LocalDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(db.close);

        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);
        await repo.createNotebook(title: 'Intact Before Corruption');

        final backupService = DatabaseBackupService(
          database: db,
          directories: dirs,
          clock: () => DateTime.utc(2026, 12, 8, 10, 15, 0),
          logService: logService,
        );

        final healthy = await backupService.createBackupIfDue(force: true);
        expect(healthy, isNotNull);
        final bytes = await healthy!.file.readAsBytes();
        // Keep page 1 (including the full 100-byte SQLite header and
        // sqlite_master) intact, but overwrite page 2's B-tree page header and
        // cell area with invalid bytes so PRAGMA quick_check detects structural
        // B-tree corruption.
        expect(bytes.length, greaterThanOrEqualTo(8192));
        final corrupted = List<int>.from(bytes);
        for (var i = 4096; i < 8192; i++) {
          corrupted[i] = 0xFF;
        }
        await healthy.file.writeAsBytes(corrupted, flush: true);

        expect(await backupService.validateBackupFile(healthy.file), isFalse);
        expect(await backupService.listValidBackups(), isEmpty);
        expect(
          (await logService.readLogs()).toLowerCase(),
          anyOf(contains('quick_check'), contains('quickcheck')),
        );
      },
    );
  });
}

final class _TestReadOnlyUser implements drift.QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    drift.QueryExecutor executor,
    drift.OpeningDetails details,
  ) async {}
}
