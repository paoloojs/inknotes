// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/presentation/widgets/notebook_card.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/presentation/widgets/inkpack_collision_dialog.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Stroke _makeStroke(String id, {double x = 10, double y = 20}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
  ),
  points: [
    StrokePoint(x: x, y: y, pressure: 0.5),
    StrokePoint(x: x + 60, y: y + 30, pressure: 0.7),
  ],
);

final class _FailOnNthNotebookInsertInterceptor extends drift.QueryInterceptor {
  _FailOnNthNotebookInsertInterceptor({required this.failOnInsertNumber});

  final int failOnInsertNumber;
  int _notebookInsertCount = 0;

  @override
  Future<int> runInsert(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final normalized = statement.toLowerCase();
    if (normalized.contains('into "notebooks"') ||
        normalized.contains('into notebooks')) {
      _notebookInsertCount++;
      if (_notebookInsertCount == failOnInsertNumber) {
        throw StateError(
          'Simulated mid-import SQLite failure on notebook #$failOnInsertNumber',
        );
      }
    }
    return super.runInsert(executor, statement, args);
  }
}

void _seedV4Schema(void Function(String sql) execute) {
  final ts = DateTime.utc(2026, 2, 10, 12, 0).millisecondsSinceEpoch ~/ 1000;
  execute('''
    CREATE TABLE folders (
      id TEXT NOT NULL PRIMARY KEY,
      parent_id TEXT NULL REFERENCES folders(id) ON DELETE SET NULL,
      name TEXT NOT NULL,
      color_argb INTEGER NOT NULL DEFAULT 4282071798,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER NULL
    );
  ''');
  execute('''
    CREATE TABLE notebooks (
      id TEXT NOT NULL PRIMARY KEY,
      folder_id TEXT NULL REFERENCES folders(id) ON DELETE SET NULL,
      title TEXT NOT NULL,
      notebook_type TEXT NOT NULL DEFAULT 'notebook',
      cover_color_argb INTEGER NOT NULL DEFAULT 4280166715,
      default_template TEXT NOT NULL DEFAULT 'dotted',
      default_background TEXT NOT NULL DEFAULT 'white',
      source_pdf_rel_path TEXT NULL,
      is_favorite INTEGER NOT NULL DEFAULT 0 CHECK ("is_favorite" IN (0, 1)),
      is_pinned INTEGER NOT NULL DEFAULT 0 CHECK ("is_pinned" IN (0, 1)),
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER NULL
    );
  ''');
  execute('''
    CREATE TABLE pages (
      id TEXT NOT NULL PRIMARY KEY,
      notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,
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
  execute('''
    INSERT INTO folders (id, parent_id, name, created_at, updated_at)
    VALUES ('f-1', NULL, 'Physics', $ts, $ts);
  ''');
  execute('''
    INSERT INTO notebooks (id, folder_id, title, is_pinned, created_at, updated_at)
    VALUES ('nb-v4', 'f-1', 'Electromagnetism', 1, $ts, $ts);
  ''');
  execute('''
    INSERT INTO pages (id, notebook_id, page_index, ink_file_rel_path, created_at, updated_at)
    VALUES ('pg-v4', 'nb-v4', 0, 'notebooks/nb-v4/pages/pg-v4.ink', $ts, $ts);
  ''');
  execute('PRAGMA user_version = 4;');
}

Widget _localizedApp(Locale locale, Widget child) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: child),
);

void main() {
  group('Inkpack transactional import, collision policies & Drift v4->v5', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'inknotes_inkpack_tx_test_',
      );
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('1. Mid-import DB failure rolls back ALL SQLite rows and leaves ZERO orphan files', () async {
      final srcDir = Directory(p.join(tempRoot.path, 'src'));
      final srcDirs = AppDirectories(overrideRootDir: srcDir);
      final srcDb = LocalDatabase.forTesting(NativeDatabase.memory());
      final srcStorage = PageStorageService(directories: srcDirs);
      final srcRepo = LibraryRepository(database: srcDb, storage: srcStorage);
      final srcInkpack = InkpackService(
        repository: srcRepo,
        storage: srcStorage,
        tempBaseDir: tempRoot,
      );

      final folder = await srcRepo.createFolder(name: 'STEM');
      final nb1 = await srcRepo.createNotebook(
        title: 'Calculus I',
        folderId: folder.id,
      );
      final nb1Pages = await srcRepo.getActivePages(nb1.id);
      await srcRepo.savePageInk(
        notebookId: nb1.id,
        pageId: nb1Pages.first.id,
        strokes: [_makeStroke('s-calc')],
      );
      await srcRepo.savePageSidecar(
        notebookId: nb1.id,
        pageId: nb1Pages.first.id,
        data: const PageSidecarData(outlineTitle: 'Limits'),
      );

      final nb2 = await srcRepo.createNotebook(title: 'Linear Algebra');
      final nb2Pages = await srcRepo.getActivePages(nb2.id);
      await srcRepo.savePageInk(
        notebookId: nb2.id,
        pageId: nb2Pages.first.id,
        strokes: [_makeStroke('s-lin')],
      );

      final archivePath = p.join(tempRoot.path, 'two_notebooks.inkpack');
      await srcInkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );
      await srcDb.close();

      final dstDir = Directory(p.join(tempRoot.path, 'dst'));
      final dstDirs = AppDirectories(overrideRootDir: dstDir);
      final interceptor = _FailOnNthNotebookInsertInterceptor(
        failOnInsertNumber: 2,
      );
      final dstDb = LocalDatabase.forTesting(
        NativeDatabase.memory().interceptWith(interceptor),
      );
      final dstStorage = PageStorageService(directories: dstDirs);
      final dstRepo = LibraryRepository(database: dstDb, storage: dstStorage);
      final dstInkpack = InkpackService(
        repository: dstRepo,
        storage: dstStorage,
        tempBaseDir: tempRoot,
      );

      await expectLater(
        dstInkpack.importInkpack(archiveFilePath: archivePath),
        throwsA(isA<StateError>()),
      );

      expect(await dstRepo.getAllActiveNotebooks(), isEmpty);
      expect(await dstRepo.getAllActiveFolders(), isEmpty);

      final notebooksDir = Directory(p.join(dstDir.path, 'notebooks'));
      if (await notebooksDir.exists()) {
        expect(await notebooksDir.list().toList(), isEmpty);
      }

      await dstDb.close();
    });

    test('2. Mid-import FS failure on 2nd notebook and mid-overwrite DB failure restore pre-existing notebook 100% intact', () async {
      // Prepare local library with an existing notebook (original ink + sidecar).
      final libDir = Directory(p.join(tempRoot.path, 'lib_overwrite_fail'));
      final dirs = AppDirectories(overrideRootDir: libDir);
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      final inkpack = InkpackService(
        repository: repo,
        storage: storage,
        tempBaseDir: tempRoot,
      );

      final nbExisting = await repo.createNotebook(title: 'Original Local');
      final existingPage = (await repo.getActivePages(nbExisting.id)).single;
      await repo.savePageInk(
        notebookId: nbExisting.id,
        pageId: existingPage.id,
        strokes: [_makeStroke('local-precious-stroke')],
      );
      await repo.savePageSidecar(
        notebookId: nbExisting.id,
        pageId: existingPage.id,
        data: const PageSidecarData(outlineTitle: 'Local Heading'),
      );

      // Build an archive containing a modified version of nbExisting + a 2nd notebook.
      final srcDir = Directory(p.join(tempRoot.path, 'src_overwrite'));
      final srcDirs = AppDirectories(overrideRootDir: srcDir);
      final srcDb = LocalDatabase.forTesting(NativeDatabase.memory());
      final srcStorage = PageStorageService(directories: srcDirs);
      final srcRepo = LibraryRepository(database: srcDb, storage: srcStorage);
      final srcInkpack = InkpackService(
        repository: srcRepo,
        storage: srcStorage,
        tempBaseDir: tempRoot,
      );

      await srcRepo.upsertNotebookRecord(
        nbExisting.copyWith(title: 'Archive Replacement'),
      );
      await srcRepo.insertPage(
        notebookId: nbExisting.id,
        pageId: 'archive-page-1',
        pageIndex: 0,
      );
      await srcRepo.savePageInk(
        notebookId: nbExisting.id,
        pageId: 'archive-page-1',
        strokes: [_makeStroke('archive-stroke')],
      );
      final nbSecond = await srcRepo.createNotebook(title: 'Second Archive');
      final secondPage = (await srcRepo.getActivePages(nbSecond.id)).single;
      await srcRepo.savePageInk(
        notebookId: nbSecond.id,
        pageId: secondPage.id,
        strokes: [_makeStroke('second-stroke')],
      );

      final archivePath = p.join(tempRoot.path, 'overwrite_bundle.inkpack');
      await srcInkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );
      await srcDb.close();

      // Inject a failure right before installing the 2nd notebook on disk,
      // AFTER nbExisting was moved to rollback backup and replaced on disk!
      await expectLater(
        inkpack.importInkpack(
          archiveFilePath: archivePath,
          collisionPolicy: InkpackCollisionPolicy.overwrite,
          onCommitStageForTesting: (notebookId, stage) async {
            if (notebookId == nbSecond.id && stage == 'before_fs_install') {
              throw const FileSystemException('Simulated disk full');
            }
          },
        ),
        throwsA(isA<FileSystemException>()),
      );

      // Pre-existing notebook must be 100% restored in SQLite AND on disk.
      final restoredNb = await repo.getNotebook(nbExisting.id);
      expect(restoredNb, isNotNull);
      expect(restoredNb!.title, 'Original Local');
      final restoredPages = await repo.getActivePages(nbExisting.id);
      expect(restoredPages.map((pg) => pg.id), [existingPage.id]);
      final restoredStrokes = await repo.loadPageInk(restoredPages.single);
      expect(restoredStrokes.map((s) => s.id), ['local-precious-stroke']);
      final restoredSidecar = await repo.loadPageSidecar(
        notebookId: nbExisting.id,
        pageId: existingPage.id,
      );
      expect(restoredSidecar.outlineTitle, 'Local Heading');

      // Second notebook was never committed and no rollback/orphan dir remains.
      expect(await repo.getNotebook(nbSecond.id), isNull);
      final notebooksDir = Directory(p.join(libDir.path, 'notebooks'));
      final dirNames = (await notebooksDir.list().toList())
          .map((e) => p.basename(e.path))
          .toList();
      expect(dirNames, [nbExisting.id]);

      await db.close();
    });

    test('3. inspectInkpack & mixed collision policies (skip / overwrite / importAsCopy with clean title & isImportedCopy=true)', () async {
      // Seed local library with 3 notebooks that will collide.
      final libDir = Directory(p.join(tempRoot.path, 'lib_mixed'));
      final dirs = AppDirectories(overrideRootDir: libDir);
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      final inkpack = InkpackService(
        repository: repo,
        storage: storage,
        tempBaseDir: tempRoot,
      );

      final nbSkip = await repo.createNotebook(title: 'Keep Local');
      final skipPg = (await repo.getActivePages(nbSkip.id)).single;
      await repo.savePageInk(
        notebookId: nbSkip.id,
        pageId: skipPg.id,
        strokes: [_makeStroke('keep-local-stroke')],
      );

      final nbOverwrite = await repo.createNotebook(title: 'Old Local');
      final ovPg = (await repo.getActivePages(nbOverwrite.id)).single;
      await repo.savePageInk(
        notebookId: nbOverwrite.id,
        pageId: ovPg.id,
        strokes: [_makeStroke('old-local-stroke')],
      );

      final nbCopy = await repo.createNotebook(title: 'Quantum Mechanics');
      final copyPg = (await repo.getActivePages(nbCopy.id)).single;
      await repo.savePageInk(
        notebookId: nbCopy.id,
        pageId: copyPg.id,
        strokes: [_makeStroke('orig-qm-stroke')],
      );

      // Export archive from a second library with updated versions of those 3 IDs.
      final srcDir = Directory(p.join(tempRoot.path, 'src_mixed'));
      final srcDirs = AppDirectories(overrideRootDir: srcDir);
      final srcDb = LocalDatabase.forTesting(NativeDatabase.memory());
      final srcStorage = PageStorageService(directories: srcDirs);
      final srcRepo = LibraryRepository(database: srcDb, storage: srcStorage);
      final srcInkpack = InkpackService(
        repository: srcRepo,
        storage: srcStorage,
        tempBaseDir: tempRoot,
      );

      for (final entry in [
        (nbSkip.copyWith(title: 'Archive Skip'), 'arch-skip-pg', 's-skip'),
        (
          nbOverwrite.copyWith(title: 'Updated Overwrite'),
          'arch-ov-pg',
          's-ov',
        ),
        (nbCopy.copyWith(title: 'Quantum Mechanics'), 'arch-cp-pg', 's-cp'),
      ]) {
        await srcRepo.upsertNotebookRecord(entry.$1);
        await srcRepo.insertPage(
          notebookId: entry.$1.id,
          pageId: entry.$2,
          pageIndex: 0,
        );
        await srcRepo.savePageInk(
          notebookId: entry.$1.id,
          pageId: entry.$2,
          strokes: [_makeStroke(entry.$3)],
        );
      }

      final archivePath = p.join(tempRoot.path, 'mixed_collisions.inkpack');
      await srcInkpack.exportFullLibraryToInkpack(
        destinationFilePath: archivePath,
      );
      await srcDb.close();

      // Preflight inspection detects all 3 collisions without mutating DB.
      final inspection = await inkpack.inspectInkpack(
        archiveFilePath: archivePath,
      );
      expect(inspection.hasCollisions, isTrue);
      expect(inspection.notebookCount, 3);
      expect(inspection.collisions, hasLength(3));
      expect(inspection.collisions.map((c) => c.notebookId).toSet(), {
        nbSkip.id,
        nbOverwrite.id,
        nbCopy.id,
      });

      // Import with mixed per-notebook policies.
      final result = await inkpack.importInkpack(
        archiveFilePath: archivePath,
        collisionPoliciesByNotebookId: {
          nbSkip.id: InkpackCollisionPolicy.skip,
          nbOverwrite.id: InkpackCollisionPolicy.overwrite,
          nbCopy.id: InkpackCollisionPolicy.importAsCopy,
        },
      );

      expect(result.skippedDueToCollisionCount, 1);
      expect(result.overwrittenDueToCollisionCount, 1);
      expect(result.copiedDueToCollisionCount, 1);
      expect(result.importedNotebooks, hasLength(2));

      // 1. Skip: original local untouched.
      final afterSkip = await repo.getNotebook(nbSkip.id);
      expect(afterSkip!.title, 'Keep Local');
      expect(afterSkip.isImportedCopy, isFalse);
      final afterSkipStrokes = await repo.loadPageInk(
        (await repo.getActivePages(nbSkip.id)).single,
      );
      expect(afterSkipStrokes.map((s) => s.id), ['keep-local-stroke']);

      // 2. Overwrite: replaced in place with archive version & isImportedCopy=false.
      final afterOverwrite = await repo.getNotebook(nbOverwrite.id);
      expect(afterOverwrite!.title, 'Updated Overwrite');
      expect(afterOverwrite.isImportedCopy, isFalse);
      final afterOvPages = await repo.getActivePages(nbOverwrite.id);
      expect(afterOvPages.map((pg) => pg.id), ['arch-ov-pg']);
      final afterOvStrokes = await repo.loadPageInk(afterOvPages.single);
      expect(afterOvStrokes.map((s) => s.id), ['s-ov']);

      // 3. ImportAsCopy: fresh UUID, clean title (NO "(Imported)"), isImportedCopy=true!
      final copyNb = result.importedNotebooks.firstWhere(
        (n) => n.id != nbOverwrite.id,
      );
      expect(copyNb.id, isNot(nbCopy.id));
      expect(copyNb.title, 'Quantum Mechanics');
      expect(copyNb.title, isNot(contains('(Imported)')));
      expect(copyNb.isImportedCopy, isTrue);
      final persistedCopy = await repo.getNotebook(copyNb.id);
      expect(persistedCopy!.isImportedCopy, isTrue);
      expect(persistedCopy.title, 'Quantum Mechanics');

      // Original nbCopy remains intact with isImportedCopy=false.
      final origCopy = await repo.getNotebook(nbCopy.id);
      expect(origCopy!.isImportedCopy, isFalse);
      expect(
        (await repo.loadPageInk((await repo.getActivePages(nbCopy.id)).single))
            .map((s) => s.id),
        ['orig-qm-stroke'],
      );

      await db.close();
    });

    test('4. Drift v4 -> v5 migration preserves all data and adds is_imported_copy = 0', () async {
      final dbFile = File(p.join(tempRoot.path, 'legacy_v4.sqlite'));
      final db = LocalDatabase.forTesting(
        NativeDatabase(
          dbFile,
          setup: (rawDb) {
            final version =
                rawDb.select('PRAGMA user_version;').first.values.first as int;
            if (version == 0) {
              _seedV4Schema(rawDb.execute);
            }
          },
        ),
      );

      expect(db.schemaVersion, 5);
      final cols = await db.customSelect('PRAGMA table_info(notebooks);').get();
      final colNames = cols.map((r) => r.read<String>('name')).toSet();
      expect(colNames, contains('is_imported_copy'));

      final rows = await db
          .customSelect(
            'SELECT id, title, is_pinned, is_imported_copy FROM notebooks;',
          )
          .get();
      expect(rows, hasLength(1));
      expect(rows.single.read<String>('id'), 'nb-v4');
      expect(rows.single.read<String>('title'), 'Electromagnetism');
      expect(rows.single.read<int>('is_pinned'), 1);
      expect(rows.single.read<int>('is_imported_copy'), 0);

      await db.close();
    });

    testWidgets(
      '5. InkpackCollisionDialog & NotebookCard imported badge localize cleanly in EN and IT',
      (tester) async {
        const collisions = [
          InkpackCollisionEntry(
            notebookId: 'nb-1',
            incomingTitle: 'Calculus I',
            existingTitle: 'Calculus I (Local)',
            incomingPageCount: 3,
            existingPageCount: 2,
          ),
          InkpackCollisionEntry(
            notebookId: 'nb-2',
            incomingTitle: 'Physics',
            existingTitle: 'Physics',
            incomingPageCount: 1,
            existingPageCount: 4,
          ),
        ];

        for (final locale in const [Locale('en'), Locale('it')]) {
          Map<String, InkpackCollisionPolicy>? chosen;
          await tester.pumpWidget(
            _localizedApp(
              locale,
              Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    chosen = await showInkpackCollisionDialog(
                      context,
                      collisions: collisions,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(tester.element(find.text('Open')))!;
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();

          expect(find.text(l10n.inkpackCollisionDialogTitle), findsOneWidget);
          expect(find.text(l10n.inkpackCollisionActionSkip), findsAtLeast(1));
          expect(
            find.text(l10n.inkpackCollisionActionOverwrite),
            findsAtLeast(1),
          );
          expect(find.text(l10n.inkpackCollisionActionCopy), findsAtLeast(1));

          // Apply "skip" to all, then override nb-2 to "overwrite".
          await tester.tap(find.byKey(const Key('inkpack_apply_all_skip')));
          await tester.pumpAndSettle();
          final nb2Overwrite = find.byKey(
            const Key('inkpack_choice_nb-2_overwrite'),
          );
          await tester.ensureVisible(nb2Overwrite);
          await tester.pumpAndSettle();
          await tester.tap(nb2Overwrite);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('inkpack_collision_confirm_button')),
          );
          await tester.pumpAndSettle();

          expect(chosen, {
            'nb-1': InkpackCollisionPolicy.skip,
            'nb-2': InkpackCollisionPolicy.overwrite,
          });

          // Verify NotebookCard renders localized "Imported" / "Importato" badge.
          final importedNotebook = Notebook(
            id: 'nb-imported-ui',
            title: 'Thermodynamics',
            isImportedCopy: true,
            createdAt: DateTime.utc(2026, 3, 1),
            updatedAt: DateTime.utc(2026, 3, 1),
          );
          await tester.pumpWidget(
            _localizedApp(
              locale,
              SizedBox(
                width: 240,
                height: 280,
                child: NotebookCard(
                  notebook: importedNotebook,
                  templateLabel: 'Dotted',
                  updatedLabel: 'Today',
                  onOpen: () {},
                  onToggleFavorite: () {},
                  onMove: () {},
                  onRename: () {},
                  onExportPdf: () {},
                  onMoveToTrash: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('imported_copy_badge_nb-imported-ui')),
            findsOneWidget,
          );
          expect(find.text(l10n.notebookImportedBadge), findsOneWidget);
          expect(find.text('Thermodynamics'), findsOneWidget);
        }
      },
    );
  });
}
