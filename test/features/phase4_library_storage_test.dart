// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/rendering/page_ink_cache.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/database_backup_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late AppDirectories dirs;
  late LocalDatabase db;
  late PageStorageService storage;
  late LibraryRepository repo;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('ink_notes_phase4_test_');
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

  test(
    'Drift CRUD, soft-delete Trash recovery, and .ink ZLib binary storage',
    () async {
      final folder = await repo.createFolder(name: 'Matematica');
      final notebook = await repo.createNotebook(
        title: 'Analisi 1',
        folderId: folder.id,
        defaultTemplate: PaperTemplate.hexagonal,
        defaultBackground: PageBackground.cream,
      );

      final pages = await repo.getActivePages(notebook.id);
      expect(pages.length, 1);
      expect(pages.first.style.template, PaperTemplate.hexagonal);
      expect(pages.first.style.background, PageBackground.cream);

      // Save compressed binary .ink strokes and reload.
      final sampleStroke = Stroke(
        id: 'st-1',
        style: const StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1A1D24,
          baseWidth: 2.8,
          colorFollowsTheme: true,
          lineType: StrokeLineType.dashed,
        ),
        points: const [
          StrokePoint(x: 20, y: 30, pressure: 0.5),
          StrokePoint(x: 120, y: 80, pressure: 0.9),
        ],
      );
      await repo.savePageInk(
        notebookId: notebook.id,
        pageId: pages.first.id,
        strokes: [sampleStroke],
      );

      final reloaded = await repo.loadPageInk(pages.first);
      expect(reloaded.length, 1);
      expect(reloaded.first.style.colorFollowsTheme, isTrue);
      expect(reloaded.first.style.lineType, StrokeLineType.dashed);

      // Soft-delete notebook -> verify Trash stream -> restore -> active again.
      await repo.softDeleteNotebook(notebook.id);
      final activeAfterDelete = await repo
          .watchNotebooks(folderId: folder.id)
          .first;
      expect(activeAfterDelete, isEmpty);

      final trash = await repo.watchTrashItems().first;
      expect(trash.length, 1);
      expect(trash.first.title, 'Analisi 1');

      await repo.restoreNotebook(notebook.id);
      final activeAfterRestore = await repo
          .watchNotebooks(folderId: folder.id)
          .first;
      expect(activeAfterRestore.length, 1);
      expect(activeAfterRestore.first.id, notebook.id);
    },
  );

  test(
    'NotebookEditorController silently autosaves ink and reloads cleanly',
    () async {
      final notebook = await repo.createNotebook(
        title: 'Autosave Test',
        defaultTemplate: PaperTemplate.dotted,
        defaultBackground: PageBackground.dark,
      );

      final editor = NotebookEditorController(
        notebookId: notebook.id,
        repository: repo,
        autosaveDebounce: const Duration(milliseconds: 20),
      );
      await editor.loadPersistedNotebook();
      expect(editor.pageCount, 1);
      expect(editor.currentPage.background, PageBackground.dark);

      // Simulate a committed stroke via CanvasController.
      editor.currentPage.canvasController.document.addStroke(
        Stroke(
          id: 'auto-s1',
          style: const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.5,
            colorFollowsTheme: true,
          ),
          points: const [StrokePoint(x: 40, y: 40), StrokePoint(x: 140, y: 90)],
        ),
      );
      editor.currentPage.canvasController.committedLayerVersion.value++;
      await editor.flushPendingSaves();
      editor.dispose();

      // Open a brand new editor instance and confirm strokes persisted on disk.
      final editor2 = NotebookEditorController(
        notebookId: notebook.id,
        repository: repo,
      );
      await editor2.loadPersistedNotebook();
      expect(editor2.currentPage.canvasController.document.strokeCount, 1);
      expect(
        editor2.currentPage.canvasController.document.strokes.first.id,
        'auto-s1',
      );
      editor2.dispose();
    },
  );

  test('NotebookEditorController persists page objects, rotation, and bookmarks in sidecar JSON', () async {
    final notebook = await repo.createNotebook(title: 'Objects Persistence');
    final editor = NotebookEditorController(
      notebookId: notebook.id,
      repository: repo,
      autosaveDebounce: const Duration(milliseconds: 15),
    );
    await editor.loadPersistedNotebook();

    editor.currentPage.addObject(
      const TextPageObject(
        id: 't1',
        x: 50,
        y: 60,
        width: 180,
        height: 70,
        text: 'Nota persistita',
        isItalic: true,
      ),
    );
    editor.currentPage.addObject(
      const StickyNotePageObject(
        id: 's1',
        x: 260,
        y: 80,
        width: 160,
        height: 140,
        text: 'Post-it azzurro',
        noteColor: StickyNoteColor.blue,
      ),
    );
    editor.rotatePage90(0);
    editor.toggleBookmark(0);
    await editor.flushPendingSaves();
    editor.dispose();

    final reloaded = NotebookEditorController(
      notebookId: notebook.id,
      repository: repo,
    );
    await reloaded.loadPersistedNotebook();
    expect(reloaded.currentPage.rotationQuarterTurns, 1);
    expect(reloaded.currentPage.isBookmarked, isTrue);
    expect(reloaded.currentPage.objects.length, 2);
    expect(
      (reloaded.currentPage.objects[0] as TextPageObject).text,
      'Nota persistita',
    );
    expect(
      (reloaded.currentPage.objects[1] as StickyNotePageObject).noteColor,
      StickyNoteColor.blue,
    );
    reloaded.dispose();
  });

  test(
    'DatabaseBackupService creates valid SQLite snapshots with rotation',
    () async {
      await repo.createNotebook(title: 'Backup Sample');

      var fakeNow = DateTime.utc(2026, 11, 22, 10, 0, 0);
      final backupService = DatabaseBackupService(
        database: db,
        directories: dirs,
        backupInterval: const Duration(hours: 1),
        maxBackups: 2,
        clock: () => fakeNow,
      );

      final b1 = await backupService.createBackupIfDue();
      expect(b1, isNotNull);

      // Within interval -> skipped automatically.
      fakeNow = fakeNow.add(const Duration(minutes: 20));
      final skipped = await backupService.createBackupIfDue();
      expect(skipped, isNull);

      // Advance past interval twice -> should rotate to maxBackups == 2.
      fakeNow = fakeNow.add(const Duration(hours: 2));
      final b2 = await backupService.createBackupIfDue();
      expect(b2, isNotNull);

      fakeNow = fakeNow.add(const Duration(hours: 2));
      final b3 = await backupService.createBackupIfDue();
      expect(b3, isNotNull);

      final allBackups = await backupService.listValidBackups();
      expect(allBackups.length, 2);
    },
  );

  test(
    'PdfExportService generates valid vector PDF with/without template',
    () async {
      const exporter = PdfExportService();
      final page = ExportablePageData(
        widthPt: 595,
        heightPt: 842,
        style: const PageStyle(
          template: PaperTemplate.grid,
          background: PageBackground.cream,
        ),
        strokes: [
          Stroke(
            id: 'pdf-s1',
            style: const StrokeStyle(
              toolType: InkToolType.fountainPen,
              colorArgb: 0xFF1D4ED8,
              baseWidth: 3.0,
            ),
            points: const [
              StrokePoint(x: 50, y: 100, pressure: 0.4),
              StrokePoint(x: 200, y: 150, pressure: 0.8),
              StrokePoint(x: 350, y: 120, pressure: 0.5),
            ],
          ),
          Stroke(
            id: 'pdf-dashed',
            style: const StrokeStyle(
              toolType: InkToolType.ballpoint,
              colorArgb: 0xFF1A1D24,
              baseWidth: 2.0,
              colorFollowsTheme: true,
              lineType: StrokeLineType.dashed,
            ),
            points: const [
              StrokePoint(x: 60, y: 240),
              StrokePoint(x: 320, y: 240),
            ],
          ),
        ],
      );

      final withTemplate = await exporter.buildPdfBytes(
        title: 'Test PDF',
        pages: [page],
        options: const PdfExportOptions(includeTemplate: true),
      );
      final withoutTemplate = await exporter.buildPdfBytes(
        title: 'Test PDF',
        pages: [page],
        options: const PdfExportOptions(includeTemplate: false),
      );

      expect(utf8.decode(withTemplate.sublist(0, 5)), '%PDF-');
      expect(utf8.decode(withoutTemplate.sublist(0, 5)), '%PDF-');
      expect(withTemplate.length, greaterThan(withoutTemplate.length));

      final outFile = await exporter.exportToFile(
        title: 'Test PDF',
        pages: [page],
        destinationPath: p.join(tempRoot.path, 'exported.pdf'),
        options: const PdfExportOptions(includeTemplate: true),
      );
      expect(await outFile.exists(), isTrue);
      expect(await outFile.length(), withTemplate.length);
    },
  );

  test(
    'LibraryRepository supports notebookType, Favorites filter, and sorting',
    () async {
      final folder = await repo.createFolder(name: 'Archivio');
      final nbZ = await repo.createNotebook(
        title: 'Zeta Appunti',
        notebookType: NotebookType.notebook,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final nbA = await repo.createNotebook(
        title: 'Alfa Quaderno',
        folderId: folder.id,
        notebookType: NotebookType.notebook,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final wb = await repo.createNotebook(
        title: 'Lavagna Brainstorm',
        notebookType: NotebookType.whiteboard,
      );

      expect(nbZ.notebookType, NotebookType.notebook);
      expect(wb.notebookType, NotebookType.whiteboard);

      // Mark Alfa (inside folder) as favorite -> Favorites view shows across folders.
      await repo.toggleFavorite(nbA.id, true);
      expect(await repo.watchFavoritesCount().first, 1);

      final favs = await repo.watchNotebooks(favoritesOnly: true).first;
      expect(favs.map((n) => n.id), [nbA.id]);

      // Name A-Z sort across all folders.
      final byName = await repo
          .watchNotebooks(allFolders: true, sort: LibrarySortOption.nameAsc)
          .first;
      expect(byName.map((n) => n.title), [
        'Alfa Quaderno',
        'Lavagna Brainstorm',
        'Zeta Appunti',
      ]);

      // Type sort clusters notebooks first, then whiteboards.
      final byType = await repo
          .watchNotebooks(allFolders: true, sort: LibrarySortOption.typeAsc)
          .first;
      expect(byType.last.notebookType, NotebookType.whiteboard);
      expect(byType.first.notebookType, NotebookType.notebook);
    },
  );

  testWidgets(
    'LibraryScreen creates and renames a folder via TextPromptDialog without lifecycle errors',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final widgetDb = LocalDatabase.forTesting(NativeDatabase.memory());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            localDatabaseProvider.overrideWithValue(widgetDb),
          ],
          child: const InkNotesApp(),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

      // Open "New folder" dialog, type a name, confirm, and settle exit animation.
      await tester.tap(find.text(l10n.libraryNewFolder));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, 'Università');
      await tester.tap(find.text(l10n.commonCreate));
      await tester.pumpAndSettle();

      expect(find.text('Università'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Create a notebook at root, move it into "Università", open the folder,
      // verify it moved, then move it back to root.
      final widgetRepo = LibraryRepository(
        database: widgetDb,
        storage: storage,
      );
      await tester.runAsync(
        () => widgetRepo.createNotebook(title: 'Appunti Fisica'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Appunti Fisica'), findsOneWidget);

      await tester.tap(find.byTooltip(l10n.notebookCardOptionsTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.notebookCardMoveTo));
      await tester.pumpAndSettle();

      expect(find.text(l10n.moveNotebookRootTitle), findsOneWidget);
      expect(find.text(l10n.moveNotebookCurrentBadge), findsOneWidget);

      // Move into folder "Università".
      await tester.tap(find.text('Università').last);
      await tester.pumpAndSettle();
      expect(find.text('Appunti Fisica'), findsNothing);

      // Open folder "Università" and confirm notebook is inside.
      await tester.tap(find.text('Università'));
      await tester.pumpAndSettle();
      expect(find.text('Appunti Fisica'), findsOneWidget);

      // Move notebook back out to root Library.
      await tester.tap(find.byTooltip(l10n.notebookCardOptionsTooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.notebookCardMoveTo));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.moveNotebookRootTitle));
      await tester.pumpAndSettle();
      expect(find.text('Appunti Fisica'), findsNothing);

      // Return to root via breadcrumb and confirm notebook is back at root.
      await tester.tap(find.text(l10n.libraryAllNotebooks));
      await tester.pumpAndSettle();
      expect(find.text('Appunti Fisica'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Unmount widget tree and flush Drift's StreamQueryStore zero-duration cleanup timers.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(widgetDb.close);
    },
  );

  test('AppDirectories.resolveRelativeFile resolves POSIX and legacy Windows paths identically', () async {
    expect(
      PageStorageService.relativeInkPath('a', 'b'),
      'notebooks/a/pages/b.ink',
    );
    expect(
      PageStorageService.relativeSidecarPath('a', 'b'),
      'notebooks/a/pages/b.json',
    );
    expect(
      PageStorageService.relativeSourcePdfPath('a'),
      'notebooks/a/source.pdf',
    );
    expect(
      PageStorageService.relativeImageAssetPath('a', 'img.png'),
      'notebooks/a/assets/img.png',
    );

    final pagesDir = await dirs.notebookPagesDir('a');
    final diskFile = File(p.join(pagesDir.path, 'b.ink'));
    await diskFile.writeAsBytes(const <int>[1, 2, 3, 4], flush: true);

    final posixResolved = await dirs.resolveRelativeFile(
      'notebooks/a/pages/b.ink',
    );
    final windowsResolved = await dirs.resolveRelativeFile(
      r'notebooks\a\pages\b.ink',
    );

    expect(posixResolved.path, diskFile.path);
    expect(windowsResolved.path, diskFile.path);
    expect(await posixResolved.exists(), isTrue);
    expect(await windowsResolved.exists(), isTrue);
    expect(await windowsResolved.readAsBytes(), const <int>[1, 2, 3, 4]);

    // Copied image assets also persist POSIX relative paths with no backslashes.
    final srcImg = File(p.join(tempRoot.path, 'sample.png'));
    await srcImg.writeAsBytes(const <int>[137, 80, 78, 71], flush: true);
    final relImgPath = await storage.copyImageAsset(
      notebookId: 'a',
      sourceFilePath: srcImg.path,
    );
    expect(relImgPath, startsWith('notebooks/a/assets/'));
    expect(relImgPath.contains(r'\'), isFalse);
  });

  test('PageInkCache avoids false cache-hits when hiddenStrokeIds changes (including swapped IDs)', () {
    Stroke makeStroke(String id, double y) => Stroke(
      id: id,
      style: const StrokeStyle(
        toolType: InkToolType.ballpoint,
        colorArgb: 0xFF1A1D24,
        baseWidth: 2.0,
      ),
      points: [
        StrokePoint(x: 20, y: y, pressure: 0.5),
        StrokePoint(x: 120, y: y + 10, pressure: 0.7),
      ],
    );

    final doc = PageInkDocument(
      initialStrokes: [
        makeStroke('s1', 20),
        makeStroke('s2', 60),
        makeStroke('s3', 100),
        makeStroke('s4', 140),
      ],
    );
    final cache = PageInkCache();
    addTearDown(cache.dispose);

    cache.obtainPictures(doc, hiddenStrokeIds: const {'s1', 's2'});
    expect(cache.rebuildCount, 1);

    // Same hidden set in different iteration order -> valid cache hit.
    cache.obtainPictures(doc, hiddenStrokeIds: const {'s2', 's1'});
    expect(cache.rebuildCount, 1);

    // Two IDs swapped -> must rebuild.
    cache.obtainPictures(doc, hiddenStrokeIds: const {'s3', 's4'});
    expect(cache.rebuildCount, 2);

    // Single ID swapped -> must rebuild.
    cache.obtainPictures(doc, hiddenStrokeIds: const {'s1', 's3'});
    expect(cache.rebuildCount, 3);

    // Caller mutating the same Set instance in place -> must rebuild.
    final mutableHidden = <String>{'s1', 's4'};
    cache.obtainPictures(doc, hiddenStrokeIds: mutableHidden);
    expect(cache.rebuildCount, 4);
    mutableHidden
      ..remove('s4')
      ..add('s2');
    cache.obtainPictures(doc, hiddenStrokeIds: mutableHidden);
    expect(cache.rebuildCount, 5);

    // Empty set -> rebuild once, then cache hit.
    cache.obtainPictures(doc);
    expect(cache.rebuildCount, 6);
    cache.obtainPictures(doc, hiddenStrokeIds: const <String>{});
    expect(cache.rebuildCount, 6);
  });

  test('Library and Editor PDF export helpers produce identical ExportablePageData and PDF bytes', () async {
    // Minimal valid 1x1 red PNG image.
    final tinyPng = Uint8List.fromList(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
      ),
    );
    final externalImage = File(p.join(tempRoot.path, 'photo.png'));
    await externalImage.writeAsBytes(tinyPng, flush: true);

    final notebook = await repo.createNotebook(title: 'Export Parity');
    final editor = NotebookEditorController(
      notebookId: notebook.id,
      repository: repo,
      autosaveDebounce: const Duration(milliseconds: 10),
    );
    await editor.loadPersistedNotebook();

    // Add ink (using exact Float32-representable values so in-memory and
    // persisted .ink strokes match bit-for-bit), shape, text box, sticky note,
    // image, and 90-degree rotation.
    editor.currentPage.canvasController.document.addStroke(
      Stroke(
        id: 'parity-stroke',
        style: const StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1D4ED8,
          baseWidth: 2.5,
        ),
        points: const [
          StrokePoint(x: 40, y: 50, pressure: 0.5),
          StrokePoint(x: 180, y: 120, pressure: 0.75),
        ],
      ),
    );
    editor.currentPage.canvasController.committedLayerVersion.value++;

    editor.currentPage.addObject(
      const ShapePageObject(
        id: 'shape-1',
        x: 60,
        y: 160,
        width: 120,
        height: 80,
        zIndex: 1,
        shapeKind: PresetShapeKind.diamond,
        strokeColorArgb: 0xFFDC2626,
      ),
    );
    editor.currentPage.addObject(
      const TextPageObject(
        id: 'text-1',
        x: 80,
        y: 270,
        width: 220,
        height: 60,
        zIndex: 2,
        text: 'Formula di Eulero',
        isBold: true,
      ),
    );
    editor.currentPage.addObject(
      const StickyNotePageObject(
        id: 'sticky-1',
        x: 320,
        y: 160,
        width: 150,
        height: 130,
        zIndex: 3,
        text: 'Ricorda esame',
        noteColor: StickyNoteColor.pink,
      ),
    );
    final imgObj = await editor.importImageToCurrentPage(externalImage.path);
    expect(imgObj, isNotNull);
    expect(imgObj!.imageRelPath.contains(r'\'), isFalse);

    editor.rotatePage90(0);
    await editor.flushPendingSaves();

    final editorExportPage = await ExportablePageData.fromSessionWithImages(
      editor.currentPage,
      resolveImageFile: editor.resolveImageFile,
    );
    editor.dispose();

    final persistedPages = await repo.getActivePages(notebook.id);
    expect(persistedPages.length, 1);
    final libraryExportPage = await ExportablePageData.fromPersistedPage(
      page: persistedPages.first,
      repository: repo,
    );

    expect(libraryExportPage.strokes.length, 1);
    expect(libraryExportPage.objects.length, 4);
    expect(libraryExportPage.rotationQuarterTurns, 1);
    expect(libraryExportPage.imageBytesByObjectId[imgObj.id], equals(tinyPng));
    expect(
      libraryExportPage.rotationQuarterTurns,
      editorExportPage.rotationQuarterTurns,
    );
    expect(
      libraryExportPage.objects.map((o) => o.id).toList(),
      editorExportPage.objects.map((o) => o.id).toList(),
    );

    const exporter = PdfExportService();
    final editorPdf = await exporter.buildPdfBytes(
      title: notebook.title,
      pages: [editorExportPage],
    );
    final libraryPdf = await exporter.buildPdfBytes(
      title: notebook.title,
      pages: [libraryExportPage],
    );

    expect(utf8.decode(libraryPdf.sublist(0, 5)), '%PDF-');
    String normalizePdf(Uint8List bytes) => latin1
        .decode(bytes)
        .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '/CreationDate ()')
        .replaceAll(RegExp(r'/ID\s*\[[^\]]*\]'), '/ID []');

    final normalizedLibraryPdf = normalizePdf(libraryPdf);
    final normalizedEditorPdf = normalizePdf(editorPdf);
    expect(normalizedLibraryPdf, contains('/Rotate 90'));
    expect(normalizedLibraryPdf, contains('/Subtype/Image'));
    expect(normalizedLibraryPdf, equals(normalizedEditorPdf));
  });

  group('Orphan .tmp validation and quarantine on recovery', () {
    Stroke makeStroke(String id, {double x0 = 20, double y0 = 30}) => Stroke(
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

    Uint8List encodeCompressedInk(List<Stroke> strokes) {
      final raw = InkBinaryCodec.encode(strokes);
      return Uint8List.fromList(ZLibCodec(level: 6).encode(raw));
    }

    test(
      'promotes valid INK1 orphan .tmp to primary .ink and removes .tmp',
      () async {
        const nbId = 'nb-valid-tmp';
        const pgId = 'pg-valid-tmp';
        final relPath = PageStorageService.relativeInkPath(nbId, pgId);
        final target = await storage.resolveFile(relPath);
        await target.parent.create(recursive: true);

        final tmp = PageStorageService.tempFileFor(target);
        final validBytes = encodeCompressedInk([
          makeStroke('recovered-1', x0: 10, y0: 20),
          makeStroke('recovered-2', x0: 40, y0: 60),
        ]);
        await tmp.writeAsBytes(validBytes, flush: true);

        expect(await target.exists(), isFalse);
        expect(await tmp.exists(), isTrue);

        final recovered = await storage.recoverOrphanTempFile(target);
        expect(recovered, isTrue);
        expect(await target.exists(), isTrue);
        expect(await tmp.exists(), isFalse);

        final corruptFiles = target.parent
            .listSync()
            .where((e) => p.basename(e.path).contains('.corrupt.'))
            .toList();
        expect(corruptFiles, isEmpty);

        final loaded = await storage.loadPageStrokes(relPath);
        expect(loaded.map((s) => s.id).toList(), [
          'recovered-1',
          'recovered-2',
        ]);
      },
    );

    test('quarantines corrupt/truncated/empty orphan .tmp while preserving existing primary .ink and .bak', () async {
      const nbId = 'nb-corrupt-tmp-with-primary';
      const pgId = 'pg-1';

      final relPath = await storage.savePageStrokes(
        notebookId: nbId,
        pageId: pgId,
        strokes: [makeStroke('bak-v1', x0: 12, y0: 18)],
      );
      await storage.savePageStrokes(
        notebookId: nbId,
        pageId: pgId,
        strokes: [makeStroke('primary-v2', x0: 55, y0: 75)],
      );

      final target = await storage.resolveFile(relPath);
      final bak = PageStorageService.backupFileFor(target);
      final tmp = PageStorageService.tempFileFor(target);
      final originalPrimaryBytes = await target.readAsBytes();
      final originalBakBytes = await bak.readAsBytes();

      // 1) Truncated / garbage .ink.tmp alongside valid primary and .bak.
      const corruptBytes = <int>[0x78, 0x9C, 0xDE, 0xAD, 0xBE, 0xEF];
      await tmp.writeAsBytes(corruptBytes, flush: true);

      final recoveredCorrupt = await storage.recoverOrphanTempFile(target);
      expect(recoveredCorrupt, isFalse);
      expect(await tmp.exists(), isFalse);
      expect(await target.exists(), isTrue);
      expect(await target.readAsBytes(), equals(originalPrimaryBytes));
      expect(await bak.exists(), isTrue);
      expect(await bak.readAsBytes(), equals(originalBakBytes));

      final quarantinedAfterFirst = target.parent
          .listSync()
          .whereType<File>()
          .where(
            (f) => p
                .basename(f.path)
                .startsWith('${p.basename(target.path)}.corrupt.'),
          )
          .toList();
      expect(quarantinedAfterFirst.length, 1);
      expect(
        await quarantinedAfterFirst.single.readAsBytes(),
        equals(corruptBytes),
      );

      // 2) Empty (0-byte) .ink.tmp is also quarantined without touching primary/.bak.
      await tmp.writeAsBytes(const <int>[], flush: true);
      final recoveredEmpty = await storage.recoverOrphanTempFile(target);
      expect(recoveredEmpty, isFalse);
      expect(await tmp.exists(), isFalse);
      expect(await target.readAsBytes(), equals(originalPrimaryBytes));
      expect(await bak.readAsBytes(), equals(originalBakBytes));

      final quarantinedAfterSecond = target.parent
          .listSync()
          .whereType<File>()
          .where(
            (f) => p
                .basename(f.path)
                .startsWith('${p.basename(target.path)}.corrupt.'),
          )
          .toList();
      expect(quarantinedAfterSecond.length, 2);

      // Primary .ink and .bak remain fully readable.
      final loadedPrimary = await storage.loadPageStrokes(relPath);
      expect(loadedPrimary.map((s) => s.id).toList(), ['primary-v2']);
      final loadedBak = InkBinaryCodec.decodeZlib(await bak.readAsBytes());
      expect(loadedBak.map((s) => s.id).toList(), ['bak-v1']);
    });

    test('quarantines corrupt orphan .tmp when primary is missing and preserves/restores valid .bak', () async {
      const nbId = 'nb-corrupt-tmp-missing-primary';
      const pgId = 'pg-1';

      final relPath = await storage.savePageStrokes(
        notebookId: nbId,
        pageId: pgId,
        strokes: [makeStroke('bak-survivor', x0: 25, y0: 35)],
      );
      await storage.savePageStrokes(
        notebookId: nbId,
        pageId: pgId,
        strokes: [makeStroke('v2-lost-in-crash', x0: 90, y0: 110)],
      );

      final target = await storage.resolveFile(relPath);
      final bak = PageStorageService.backupFileFor(target);
      final tmp = PageStorageService.tempFileFor(target);
      final originalBakBytes = await bak.readAsBytes();

      // Simulate crash after target deletion with a truncated/invalid .tmp left behind.
      await target.delete();
      final validZlib = encodeCompressedInk([makeStroke('truncated')]);
      final truncatedZlib = validZlib.sublist(0, validZlib.length ~/ 2);
      await tmp.writeAsBytes(truncatedZlib, flush: true);

      expect(await target.exists(), isFalse);
      expect(await bak.exists(), isTrue);
      expect(await tmp.exists(), isTrue);

      // Direct recoverOrphanTempFile must NOT promote corrupt .tmp and must leave .bak intact.
      final promoted = await storage.recoverOrphanTempFile(target);
      expect(promoted, isFalse);
      expect(await tmp.exists(), isFalse);
      expect(await target.exists(), isFalse);
      expect(await bak.exists(), isTrue);
      expect(await bak.readAsBytes(), equals(originalBakBytes));

      final quarantined = target.parent
          .listSync()
          .whereType<File>()
          .where(
            (f) => p
                .basename(f.path)
                .startsWith('${p.basename(target.path)}.corrupt.'),
          )
          .toList();
      expect(quarantined.length, 1);
      expect(await quarantined.single.readAsBytes(), equals(truncatedZlib));

      // Now repeat with loadPageStrokesWithRecovery: corrupt .tmp is quarantined
      // and valid .bak is restored cleanly.
      await tmp.writeAsBytes(const <int>[0x49, 0x4E, 0x4B, 0x31], flush: true);
      final result = await storage.loadPageStrokesWithRecovery(relPath);
      expect(result.recoveredFromTemp, isFalse);
      expect(result.wasCorrupted, isTrue);
      expect(result.restoredFromBackup, isTrue);
      expect(result.quarantinedCorruptPath, isNotNull);
      expect(await File(result.quarantinedCorruptPath!).exists(), isTrue);
      expect(await tmp.exists(), isFalse);
      expect(result.strokes.map((s) => s.id).toList(), ['bak-survivor']);
      expect(await target.exists(), isTrue);
      expect(await bak.exists(), isTrue);
      expect(await bak.readAsBytes(), equals(originalBakBytes));
    });

    test('validates .json sidecar orphan .tmp files and quarantines corrupt JSON .tmp without clobbering primary', () async {
      const nbId = 'nb-sidecar-tmp';
      const pgId = 'pg-1';
      final sidecarRel = PageStorageService.relativeSidecarPath(nbId, pgId);
      final sidecarFile = await storage.resolveFile(sidecarRel);
      await sidecarFile.parent.create(recursive: true);
      final sidecarTmp = PageStorageService.tempFileFor(sidecarFile);

      // 1) Valid orphan JSON .tmp when primary is missing -> promoted.
      const validSidecar = PageSidecarData(
        isBookmarked: true,
        outlineTitle: 'Recovered heading',
      );
      await sidecarTmp.writeAsString(validSidecar.encodeJson(), flush: true);

      final loadedValid = await storage.loadPageSidecar(
        notebookId: nbId,
        pageId: pgId,
      );
      expect(loadedValid.isBookmarked, isTrue);
      expect(loadedValid.outlineTitle, 'Recovered heading');
      expect(await sidecarFile.exists(), isTrue);
      expect(await sidecarTmp.exists(), isFalse);

      // 2) Corrupt truncated JSON .tmp alongside existing primary -> quarantined, primary intact.
      final primaryContents = await sidecarFile.readAsString();
      await sidecarTmp.writeAsString(
        '{"isBookmarked": true, "objects": [',
        flush: true,
      );

      final promotedCorrupt = await storage.recoverOrphanTempFile(sidecarFile);
      expect(promotedCorrupt, isFalse);
      expect(await sidecarTmp.exists(), isFalse);
      expect(await sidecarFile.readAsString(), equals(primaryContents));

      final quarantinedJson = sidecarFile.parent
          .listSync()
          .whereType<File>()
          .where(
            (f) => p
                .basename(f.path)
                .startsWith('${p.basename(sidecarFile.path)}.corrupt.'),
          )
          .toList();
      expect(quarantinedJson.length, 1);

      final reloaded = await storage.loadPageSidecar(
        notebookId: nbId,
        pageId: pgId,
      );
      expect(reloaded.isBookmarked, isTrue);
      expect(reloaded.outlineTitle, 'Recovered heading');
    });
  });
}
