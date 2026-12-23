// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart' as db;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/repository/library_record_mapper.dart';
import 'package:ink_notes/features/library/data/repository/library_repository_policies.dart';
import 'package:ink_notes/features/library/domain/folder.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/sync/domain/notebook_tombstone.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

void main() {
  final baseTime = DateTime.utc(2026, 3, 15, 10, 0, 0);

  Folder makeFolder(
    String id,
    String name, {
    String? parentId,
    DateTime? deletedAt,
  }) => Folder(
    id: id,
    name: name,
    parentId: parentId,
    createdAt: baseTime,
    updatedAt: baseTime,
    deletedAt: deletedAt,
  );

  Notebook makeNotebook(
    String id,
    String title, {
    NotebookType notebookType = NotebookType.notebook,
    String? sourcePdfRelPath,
    bool isPinned = false,
    DateTime? deletedAt,
  }) => Notebook(
    id: id,
    title: title,
    notebookType: notebookType,
    sourcePdfRelPath: sourcePdfRelPath,
    isPinned: isPinned,
    createdAt: baseTime,
    updatedAt: baseTime,
    deletedAt: deletedAt,
  );

  PageRecord makePage(
    String id,
    String notebookId,
    int pageIndex, {
    DateTime? deletedAt,
  }) => PageRecord(
    id: id,
    notebookId: notebookId,
    pageIndex: pageIndex,
    widthPt: 595.0,
    heightPt: 842.0,
    style: const PageStyle(),
    inkFileRelPath: 'notebooks/$notebookId/pages/$id.ink',
    createdAt: baseTime,
    updatedAt: baseTime,
    deletedAt: deletedAt,
  );

  group('LibraryRepositoryPolicies (pure)', () {
    test(
      'normalizes entity names, search queries, and image import titles',
      () {
        expect(
          LibraryRepositoryPolicies.normalizeEntityName('  Analisi II  '),
          'Analisi II',
        );
        expect(
          LibraryRepositoryPolicies.normalizeSearchQuery('  PhYsIcS 101  '),
          'physics 101',
        );
        expect(
          LibraryRepositoryPolicies.resolveImportedImagesTitle('   '),
          LibraryRepositoryPolicies.defaultSharedImagesTitle,
        );
        expect(
          LibraryRepositoryPolicies.resolveImportedImagesTitle('  Lab Scans '),
          'Lab Scans',
        );
      },
    );

    test(
      'ranks file types deterministically and sorts pinned before typeAsc',
      () {
        final nbPlainB = makeNotebook('n2', 'beta');
        final nbPlainA = makeNotebook('n1', 'Alpha');
        final nbBoard = makeNotebook(
          'w1',
          'Canvas',
          notebookType: NotebookType.whiteboard,
        );
        final nbPdf = makeNotebook(
          'p1',
          'Datasheet',
          sourcePdfRelPath: 'notebooks/p1/source.pdf',
        );
        final nbPinnedPdf = makeNotebook(
          'p0',
          'Zeta PDF',
          sourcePdfRelPath: 'notebooks/p0/source.pdf',
          isPinned: true,
        );
        final nbPinnedPlain = makeNotebook('n0', 'Pinned Note', isPinned: true);

        expect(LibraryRepositoryPolicies.fileTypeSortRank(nbPlainA), 0);
        expect(LibraryRepositoryPolicies.fileTypeSortRank(nbBoard), 1);
        expect(LibraryRepositoryPolicies.fileTypeSortRank(nbPdf), 2);

        final input = [
          nbPdf,
          nbPlainB,
          nbPinnedPdf,
          nbBoard,
          nbPlainA,
          nbPinnedPlain,
        ];
        final sorted = LibraryRepositoryPolicies.applyNotebookSort(
          List<Notebook>.of(input),
          LibrarySortOption.typeAsc,
        );
        expect(sorted.map((n) => n.id).toList(), [
          'n0',
          'p0',
          'n1',
          'n2',
          'w1',
          'p1',
        ]);

        // Non-typeAsc options preserve DB order without re-sorting.
        final unchanged = LibraryRepositoryPolicies.applyNotebookSort(
          List<Notebook>.of(input),
          LibrarySortOption.modifiedDesc,
        );
        expect(
          unchanged.map((n) => n.id).toList(),
          input.map((n) => n.id).toList(),
        );
      },
    );

    test(
      'effectiveRestoreTimestamp prevents 1-second SQLite truncation race',
      () {
        final now = DateTime.utc(2026, 3, 15, 10, 0, 5, 420);
        expect(
          LibraryRepositoryPolicies.effectiveRestoreTimestamp(now, null),
          now,
        );

        // Strictly older tombstone -> keep `now` unchanged.
        final olderTombstone = NotebookTombstone(
          notebookId: 'nb-1',
          deletedAtUtcMs: DateTime.utc(
            2026,
            3,
            15,
            10,
            0,
            4,
            999,
          ).millisecondsSinceEpoch,
          deviceId: 'dev-a',
        );
        expect(
          LibraryRepositoryPolicies.effectiveRestoreTimestamp(
            now,
            olderTombstone,
          ),
          now,
        );

        // Same-second tombstone -> advance to next whole second so SQLite
        // 1-second persistence remains strictly newer than the tombstone.
        final sameSecondTombstone = NotebookTombstone(
          notebookId: 'nb-1',
          deletedAtUtcMs: DateTime.utc(
            2026,
            3,
            15,
            10,
            0,
            5,
            100,
          ).millisecondsSinceEpoch,
          deviceId: 'dev-a',
        );
        final bumped = LibraryRepositoryPolicies.effectiveRestoreTimestamp(
          now,
          sameSecondTombstone,
        );
        expect(
          bumped.toUtc().millisecondsSinceEpoch,
          DateTime.utc(2026, 3, 15, 10, 0, 6).millisecondsSinceEpoch,
        );
      },
    );

    test(
      'buildTrashItems hides pages of trashed notebooks and sorts newest first',
      () {
        final t1 = DateTime.utc(2026, 3, 15, 10, 0, 1);
        final t2 = DateTime.utc(2026, 3, 15, 10, 0, 2);
        final t3 = DateTime.utc(2026, 3, 15, 10, 0, 3);
        final t4 = DateTime.utc(2026, 3, 15, 10, 0, 4);

        final items = LibraryRepositoryPolicies.buildTrashItems(
          deletedFolders: [
            makeFolder('f-active', 'Active'),
            makeFolder('f-del', 'Old Folder', deletedAt: t1),
          ],
          allNotebooks: [
            makeNotebook('nb-active', 'Active Book'),
            makeNotebook(
              'nb-del-pdf',
              'Trashed PDF',
              sourcePdfRelPath: 'notebooks/nb-del-pdf/source.pdf',
              deletedAt: t3,
            ),
          ],
          deletedPages: [
            makePage('pg-visible', 'nb-active', 2, deletedAt: t4),
            makePage('pg-hidden-trashed-nb', 'nb-del-pdf', 0, deletedAt: t2),
            makePage('pg-hidden-orphan', 'nb-missing', 1, deletedAt: t2),
            makePage('pg-active', 'nb-active', 0),
          ],
        );

        expect(items.map((e) => e.id).toList(), [
          'pg-visible',
          'nb-del-pdf',
          'f-del',
        ]);
        expect(items[0].kind, TrashItemKind.page);
        expect(items[0].pageIndex, 2);
        expect(items[0].parentNotebookId, 'nb-active');
        expect(items[0].parentNotebookTitle, 'Active Book');
        expect(items[1].kind, TrashItemKind.notebook);
        expect(items[1].hasPdf, isTrue);
        expect(items[2].kind, TrashItemKind.folder);
        expect(items[2].title, 'Old Folder');
      },
    );

    test('trashItemListsEqual detects structural differences accurately', () {
      final a = [
        TrashItem(
          id: '1',
          kind: TrashItemKind.notebook,
          title: 'Notes',
          hasPdf: true,
          deletedAt: baseTime,
        ),
      ];
      final same = [
        TrashItem(
          id: '1',
          kind: TrashItemKind.notebook,
          title: 'Notes',
          hasPdf: true,
          deletedAt: baseTime,
        ),
      ];
      final diffPdf = [
        TrashItem(
          id: '1',
          kind: TrashItemKind.notebook,
          title: 'Notes',
          hasPdf: false,
          deletedAt: baseTime,
        ),
      ];

      expect(LibraryRepositoryPolicies.trashItemListsEqual(a, same), isTrue);
      expect(
        LibraryRepositoryPolicies.trashItemListsEqual(a, diffPdf),
        isFalse,
      );
      expect(
        LibraryRepositoryPolicies.trashItemListsEqual(a, const []),
        isFalse,
      );
    });

    test(
      'buildFolderBreadcrumb resolves hierarchy and guards against cycles',
      () {
        final root = makeFolder('root', 'Root');
        final child = makeFolder('child', 'Child', parentId: 'root');
        final leaf = makeFolder('leaf', 'Leaf', parentId: 'child');

        final map = {'root': root, 'child': child, 'leaf': leaf};
        expect(
          LibraryRepositoryPolicies.buildFolderBreadcrumb(
            folderId: null,
            foldersById: map,
          ),
          isEmpty,
        );
        expect(
          LibraryRepositoryPolicies.buildFolderBreadcrumb(
            folderId: 'leaf',
            foldersById: map,
          ).map((f) => f.id).toList(),
          ['root', 'child', 'leaf'],
        );

        // Two-node cycle A <-> B must terminate cleanly without infinite loop.
        final cycA = makeFolder('a', 'A', parentId: 'b');
        final cycB = makeFolder('b', 'B', parentId: 'a');
        final cycTrail = LibraryRepositoryPolicies.buildFolderBreadcrumb(
          folderId: 'a',
          foldersById: {'a': cycA, 'b': cycB},
        );
        expect(cycTrail.map((f) => f.id).toList(), ['b', 'a']);

        // Self-cycle C -> C must terminate after visiting C once.
        final selfC = makeFolder('c', 'C', parentId: 'c');
        final selfTrail = LibraryRepositoryPolicies.buildFolderBreadcrumb(
          folderId: 'c',
          foldersById: {'c': selfC},
        );
        expect(selfTrail.map((f) => f.id).toList(), ['c']);
      },
    );
  });

  group('LibraryRecordMapper (pure)', () {
    test('maps rows to domain models with unknown enum fallbacks', () {
      final folder = LibraryRecordMapper.mapFolder(
        db.Folder(
          id: 'f1',
          parentId: null,
          name: 'Signals',
          colorArgb: 0xFF123456,
          createdAt: baseTime,
          updatedAt: baseTime,
          deletedAt: null,
        ),
      );
      expect(folder.id, 'f1');
      expect(folder.name, 'Signals');

      final notebook = LibraryRecordMapper.mapNotebook(
        db.Notebook(
          id: 'nb1',
          folderId: 'f1',
          title: 'DSP',
          notebookType: 'unknown_future_type',
          coverColorArgb: 0xFF000000,
          defaultTemplate: 'unknown_template',
          defaultBackground: 'unknown_bg',
          sourcePdfRelPath: null,
          isFavorite: true,
          isPinned: true,
          isImportedCopy: true,
          createdAt: baseTime,
          updatedAt: baseTime,
          deletedAt: null,
        ),
      );
      expect(notebook.notebookType, NotebookType.notebook);
      expect(notebook.defaultTemplate, PaperTemplate.dotted);
      expect(notebook.defaultBackground, PageBackground.white);
      expect(notebook.isFavorite, isTrue);
      expect(notebook.isPinned, isTrue);
      expect(notebook.isImportedCopy, isTrue);

      final page = LibraryRecordMapper.mapPage(
        db.Page(
          id: 'pg1',
          notebookId: 'nb1',
          pageIndex: 3,
          widthPt: 612,
          heightPt: 792,
          templateType: 'cornell',
          backgroundType: 'dark',
          pdfPageNumber: 4,
          inkFileRelPath: 'notebooks/nb1/pages/pg1.ink',
          createdAt: baseTime,
          updatedAt: baseTime,
          deletedAt: null,
        ),
      );
      expect(page.style.template, PaperTemplate.cornell);
      expect(page.style.background, PageBackground.dark);
      expect(page.pdfPageNumber, 4);
    });

    test('builds upsert companions with normalized names and titles', () {
      final folderCompanion = LibraryRecordMapper.folderUpsertCompanion(
        makeFolder('f1', '  Controls  '),
      );
      expect(folderCompanion.name, const Value('Controls'));

      final notebookCompanion = LibraryRecordMapper.notebookUpsertCompanion(
        makeNotebook('nb1', '  Control Theory  '),
      );
      expect(notebookCompanion.title, const Value('Control Theory'));

      final pageCompanion = LibraryRecordMapper.pageUpsertCompanion(
        makePage('pg1', 'nb1', 0),
      );
      expect(
        pageCompanion.inkFileRelPath,
        const Value('notebooks/nb1/pages/pg1.ink'),
      );
    });
  });

  group('LibraryRepository extracted stores (Drift + filesystem edge cases)', () {
    late Directory tempRoot;
    late db.LocalDatabase database;
    late PageStorageService storage;
    late LibraryRepository repo;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('ink_notes_repo_split_');
      final dirs = AppDirectories(overrideRootDir: tempRoot);
      final dbFile = await dirs.databaseFile();
      database = db.LocalDatabase.forTesting(NativeDatabase(dbFile));
      storage = PageStorageService(directories: dirs);
      repo = LibraryRepository(database: database, storage: storage);
    });

    tearDown(() async {
      await database.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
      'ensureFolderByName deduplicates case-insensitively per parent',
      () async {
        final f1 = await repo.ensureFolderByName('  Physics  ');
        final f2 = await repo.ensureFolderByName('physics');
        expect(f2.id, f1.id);

        final child = await repo.ensureFolderByName('Physics', parentId: f1.id);
        expect(child.id, isNot(f1.id));
        expect(child.parentId, f1.id);
      },
    );

    test(
      'getFolderBreadcrumb terminates cleanly on cyclic parent links',
      () async {
        final a = await repo.createFolder(name: 'A');
        final b = await repo.createFolder(name: 'B', parentId: a.id);
        // Introduce a cycle directly in SQLite to verify cycle-safe traversal.
        await (database.update(database.folders)
              ..where((f) => f.id.equals(a.id)))
            .write(db.FoldersCompanion(parentId: Value(b.id)));

        final trail = await repo.getFolderBreadcrumb(b.id);
        expect(trail.map((f) => f.id).toList(), [a.id, b.id]);
      },
    );

    test(
      'purgeFolder re-parents child folders to root and purges notebooks',
      () async {
        final parent = await repo.createFolder(name: 'Parent');
        final child = await repo.createFolder(
          name: 'Child',
          parentId: parent.id,
        );
        final nb = await repo.createNotebook(
          title: 'Inside',
          folderId: parent.id,
        );

        await repo.purgeFolder(parent.id);

        expect(await repo.getFolder(parent.id), isNull);
        expect(await repo.getNotebook(nb.id), isNull);
        final reloadedChild = await repo.getFolder(child.id);
        expect(reloadedChild, isNotNull);
        expect(reloadedChild!.parentId, isNull);
      },
    );

    test('softDeleteNotebook is idempotent and restoreNotebook falls back to root when parent is trashed', () async {
      final folder = await repo.createFolder(name: 'Courses');
      final nb = await repo.createNotebook(
        title: 'Thermodynamics',
        folderId: folder.id,
      );

      expect(await repo.softDeleteNotebook(nb.id), isTrue);
      expect(await repo.softDeleteNotebook(nb.id), isFalse);
      expect(await repo.softDeleteNotebook('non-existent'), isFalse);

      await repo.softDeleteFolder(folder.id);
      await repo.restoreNotebook(nb.id);

      final restored = await repo.getNotebook(nb.id);
      expect(restored, isNotNull);
      expect(restored!.deletedAt, isNull);
      expect(restored.folderId, isNull);
    });

    test('toggleNotebookPinned returns false for missing notebook', () async {
      expect(await repo.toggleNotebookPinned('missing-id'), isFalse);
      final nb = await repo.createNotebook(title: 'Pin Me');
      expect(await repo.toggleNotebookPinned(nb.id), isTrue);
      expect(await repo.toggleNotebookPinned(nb.id), isFalse);
    });

    test('insertPage, softDeletePage, restorePage, and emptyTrash keep indices dense', () async {
      final nb = await repo.createNotebook(title: 'Multi');
      final first = (await repo.getActivePages(nb.id)).single;
      final third = await repo.insertPage(notebookId: nb.id, pageIndex: 1);
      final middle = await repo.insertPage(notebookId: nb.id, pageIndex: 1);

      final ordered = await repo.getActivePages(nb.id);
      expect(ordered.map((pg) => pg.id).toList(), [
        first.id,
        middle.id,
        third.id,
      ]);
      expect(ordered.map((pg) => pg.pageIndex).toList(), [0, 1, 2]);

      await repo.softDeletePage(middle.id, nb.id);
      final afterDelete = await repo.getActivePages(nb.id);
      expect(afterDelete.map((pg) => pg.id).toList(), [first.id, third.id]);
      expect(afterDelete.map((pg) => pg.pageIndex).toList(), [0, 1]);

      final trashBefore = await repo.watchTrashItems().first;
      expect(trashBefore.length, 1);
      expect(trashBefore.single.kind, TrashItemKind.page);
      expect(trashBefore.single.id, middle.id);

      await repo.restorePage(middle.id);
      final afterRestore = await repo.getActivePages(nb.id);
      expect(afterRestore.map((pg) => pg.id).toList(), [
        first.id,
        third.id,
        middle.id,
      ]);
      expect(afterRestore.map((pg) => pg.pageIndex).toList(), [0, 1, 2]);

      // Empty trash purges deleted pages, notebooks, and folders cleanly.
      await repo.softDeletePage(middle.id, nb.id);
      final folder = await repo.createFolder(name: 'Temp');
      await repo.softDeleteFolder(folder.id);
      await repo.emptyTrash();

      expect(await repo.watchTrashItems().first, isEmpty);
      expect(await repo.getFolder(folder.id), isNull);
    });

    test('importImagesAsNotebook rejects empty list and rolls back on missing image', () async {
      await expectLater(
        repo.importImagesAsNotebook(imagePaths: const [], title: 'Empty'),
        throwsArgumentError,
      );

      final missingPath = p.join(tempRoot.path, 'does_not_exist.png');
      await expectLater(
        repo.importImagesAsNotebook(imagePaths: [missingPath], title: '   '),
        throwsA(isA<FileSystemException>()),
      );

      expect(await repo.getAllNotebooksIncludingTrashed(), isEmpty);
      expect(await repo.tombstoneStore.loadAll(), isEmpty);
    });
  });
}
