// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/rich_text_editing_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_box_smart_lists.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_floating_toolbar_actions.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_camera.dart';
import 'package:ink_notes/features/editor/rendering/input_router.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/canvas_hover_cursor_controller.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/cross_page_border_geometry.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/palm_rejection_arbiter.dart';
import 'package:ink_notes/features/editor/rendering/input_routing/viewport_navigation_handler.dart';
import 'package:ink_notes/features/editor/rendering/page_cache_budget.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_hydration_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_page_operations.dart';
import 'package:ink_notes/features/editor/state/notebook_editor/notebook_cross_page_lasso_transfer.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/viewport/viewport_visibility.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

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

Stroke _makeStroke(
  String id, {
  double x0 = 40,
  double y0 = 60,
  int zIndex = 0,
}) => Stroke(
  id: id,
  zIndex: zIndex,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.0,
  ),
  points: <StrokePoint>[
    StrokePoint(x: x0, y: y0, pressure: 0.5, timestampMicros: 1000),
    StrokePoint(x: x0 + 50, y: y0, pressure: 0.6, timestampMicros: 2000),
    StrokePoint(x: x0 + 100, y: y0, pressure: 0.5, timestampMicros: 3000),
  ],
);

Future<({Directory tempDir, LocalDatabase db, LibraryRepository repo})>
_createTempRepository({drift.QueryInterceptor? interceptor}) async {
  final tempDir = await Directory.systemTemp.createTemp('ink_pr_h2_');
  final dirs = AppDirectories(overrideRootDir: tempDir);
  drift.QueryExecutor executor = NativeDatabase.memory();
  if (interceptor != null) {
    executor = executor.interceptWith(interceptor);
  }
  final db = LocalDatabase.forTesting(executor);
  final storage = PageStorageService(directories: dirs);
  final repo = LibraryRepository(database: db, storage: storage);
  return (tempDir: tempDir, db: db, repo: repo);
}

final class _SqlHookInterceptor extends drift.QueryInterceptor {
  bool active = false;
  final List<String> events = <String>[];
  Future<void> Function(String sql, List<Object?> args)? onSelect;
  Future<void> Function(String sql, List<Object?> args)? onInsert;
  Future<void> Function(String sql, List<Object?> args)? onUpdate;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (active && onSelect != null) {
      await onSelect!(statement, args);
    }
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (active) {
      events.add('insert:start');
      if (onInsert != null) await onInsert!(statement, args);
    }
    final res = await super.runInsert(executor, statement, args);
    if (active) events.add('insert:end');
    return res;
  }

  @override
  Future<int> runUpdate(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (active) {
      if (statement.contains('pages') && statement.contains('template')) {
        events.add('updateStyle');
      }
      if (onUpdate != null) await onUpdate!(statement, args);
    }
    return super.runUpdate(executor, statement, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PR-H2.1 Editor Integrity, Undo/Redo, Autosave & Lifecycle', () {
    test('draft TextBox coalesced typing survives Undo -> Redo intact', () {
      final page = EditorPageSession(id: 'draft-page');
      addTearDown(page.dispose);

      const draft = TextPageObject(
        id: 'tb-draft',
        x: 40,
        y: 60,
        width: 220,
        height: 44,
        text: '',
      );
      page.addDraftTextObject(draft);
      expect(page.objectById('tb-draft'), isNotNull);

      page.updateObjectUndoable(
        draft.copyWith(text: 'H'),
        coalesceKey: 'text_tb-draft',
      );
      page.updateObjectUndoable(
        draft.copyWith(text: 'Hi'),
        coalesceKey: 'text_tb-draft',
      );
      page.updateObjectUndoable(
        draft.copyWith(text: 'Hi!'),
        coalesceKey: 'text_tb-draft',
      );
      expect((page.objectById('tb-draft')! as TextPageObject).text, 'Hi!');

      page.canvasController.undo();
      expect(page.objectById('tb-draft'), isNull);

      page.canvasController.redo();
      final restored = page.objectById('tb-draft') as TextPageObject?;
      expect(restored, isNotNull);
      expect(restored!.text, 'Hi!');
    });

    test('dispose() flushes dirty unhydrated page metadata + lastOpenedPageIndex without losing on-disk objects', () async {
      final env = await _createTempRepository();
      addTearDown(() async {
        await env.db.close();
        await _deleteDirSafely(env.tempDir);
      });

      final nb = await env.repo.createNotebook(title: 'DisposeFlush');
      final pages = await env.repo.getActivePages(nb.id);
      final pageIds = <String>[pages.first.id];
      for (var i = 1; i <= 5; i++) {
        final rec = await env.repo.insertPage(notebookId: nb.id, pageIndex: i);
        pageIds.add(rec.id);
      }
      final targetPageId = pageIds[5];
      const persistedObj = TextPageObject(
        id: 'disk-note',
        x: 20,
        y: 20,
        width: 120,
        height: 40,
        text: 'Persisted on disk',
      );
      await env.repo.savePageSidecar(
        notebookId: nb.id,
        pageId: targetPageId,
        data: const PageSidecarData(
          objects: <PageObject>[persistedObj],
          outlineTitle: 'Chapter 5',
        ),
      );

      final ctrl = NotebookEditorController(
        notebookId: nb.id,
        repository: env.repo,
        autosaveDebounce: const Duration(minutes: 5),
      );
      await ctrl.loadPersistedNotebook(initialPageIndex: 0);
      expect(ctrl.pages[5].isHydrated, isFalse);

      ctrl.toggleBookmark(5);
      ctrl.rotatePage90(5);
      ctrl.setCurrentPageIndexFromScroll(4);

      final chainBefore = ctrl.pendingSaveChainForTesting;
      ctrl.dispose();
      await chainBefore;
      await ctrl.pendingSaveChainForTesting;

      final savedSidecar = await env.repo.loadPageSidecar(
        notebookId: nb.id,
        pageId: targetPageId,
      );
      expect(savedSidecar.isBookmarked, isTrue);
      expect(savedSidecar.rotationQuarterTurns, 1);
      expect(savedSidecar.outlineTitle, 'Chapter 5');
      expect(savedSidecar.objects.map((o) => o.id), contains('disk-note'));

      final savedIndex = await env.repo.storage.loadLastOpenedPageIndex(nb.id);
      expect(savedIndex, 4);
    });

    test('dispose() during loadPersistedNotebook aborts cleanly with zero SQLite inserts', () async {
      final selectStarted = Completer<void>();
      final selectGate = Completer<void>();
      final hook = _SqlHookInterceptor()
        ..onSelect = (sql, _) async {
          if (sql.contains('notebooks') && !selectStarted.isCompleted) {
            selectStarted.complete();
            await selectGate.future;
          }
        };
      final env = await _createTempRepository(interceptor: hook);
      addTearDown(() async {
        await env.db.close();
        await _deleteDirSafely(env.tempDir);
      });

      final nb = await env.repo.createNotebook(title: 'LoadRace');
      // Remove the starter page so loadPersistedStubs would insert one if NOT guarded!
      final initialPages = await env.repo.getActivePages(nb.id);
      await env.repo.purgePage(initialPages.first.id);

      hook.active = true;
      final ctrl = NotebookEditorController(
        notebookId: nb.id,
        repository: env.repo,
      );
      final loadFuture = ctrl.loadPersistedNotebook();
      await selectStarted.future;

      ctrl.dispose();
      selectGate.complete();
      await loadFuture;

      expect(ctrl.pages, isEmpty);
      expect(hook.events.where((e) => e.startsWith('insert')), isEmpty);
    });

    test('importImageToPage and persistDuplicatedPage abort cleanly when page is deleted or controller disposed', () async {
      final env = await _createTempRepository();
      addTearDown(() async {
        await env.db.close();
        await _deleteDirSafely(env.tempDir);
      });

      final nb = await env.repo.createNotebook(title: 'ImageAndDupRace');
      final fakeImg = File(p.join(env.tempDir.path, 'sample.png'));
      await fakeImg.writeAsBytes(<int>[137, 80, 78, 71]);

      final page = EditorPageSession(id: 'dead-page');
      final otherPage = EditorPageSession(id: 'alive-page');
      addTearDown(page.dispose);
      addTearDown(otherPage.dispose);

      // Page is no longer present in livePages by identity -> importImageToPage returns null.
      final imported = await NotebookPageOperations.importImageToPage(
        page: page,
        sourceImagePath: fakeImg.path,
        notebookId: nb.id,
        repository: env.repo,
        uuid: const Uuid(),
        isDisposed: () => false,
        getPages: () => <EditorPageSession>[otherPage],
      );
      expect(imported, isNull);
      expect(page.objects, isEmpty);

      // Disposing before/during import also aborts cleanly.
      final importedWhenDisposed =
          await NotebookPageOperations.importImageToPage(
            page: otherPage,
            sourceImagePath: fakeImg.path,
            notebookId: nb.id,
            repository: env.repo,
            uuid: const Uuid(),
            isDisposed: () => true,
            getPages: () => <EditorPageSession>[otherPage],
          );
      expect(importedWhenDisposed, isNull);
      expect(otherPage.objects, isEmpty);

      // persistDuplicatedPage aborts when copy is removed from livePages before insertPage.
      final copySession = EditorPageSession(id: 'deleted-copy');
      final hydration = NotebookHydrationCoordinator(
        cacheBudget: PageCacheBudget(),
      );
      addTearDown(hydration.dispose);
      addTearDown(copySession.dispose);

      await NotebookPageOperations.persistDuplicatedPage(
        repository: env.repo,
        notebookId: nb.id,
        source: otherPage,
        copy: copySession,
        copiedStrokes: const <Stroke>[],
        wasUnhydrated: false,
        insertIndex: 1,
        getPages: () => <EditorPageSession>[otherPage],
        ensurePageLoaded: (_) async {},
        hydration: hydration,
        uuid: const Uuid(),
        isDisposed: () => false,
      );
      final activeInDb = await env.repo.getActivePages(nb.id);
      expect(activeInDb.any((r) => r.id == 'deleted-copy'), isFalse);
    });

    test('setPageStyleAt is serialized on _saveChain after addBlankPage insertPage', () async {
      final insertStarted = Completer<void>();
      final releaseInsert = Completer<void>();
      final hook = _SqlHookInterceptor()
        ..onInsert = (sql, _) async {
          if (sql.contains('pages') && !insertStarted.isCompleted) {
            insertStarted.complete();
            await releaseInsert.future;
          }
        };
      final env = await _createTempRepository(interceptor: hook);
      addTearDown(() async {
        await env.db.close();
        await _deleteDirSafely(env.tempDir);
      });

      final nb = await env.repo.createNotebook(title: 'SaveChainOrder');
      final ctrl = NotebookEditorController(
        notebookId: nb.id,
        repository: env.repo,
      );
      await ctrl.loadPersistedNotebook();

      hook.active = true;
      final added = ctrl.addBlankPage();
      ctrl.setPageStyleAt(
        ctrl.currentPageIndex,
        const PageStyle(
          template: PaperTemplate.grid,
          background: PageBackground.dark,
        ),
      );

      await insertStarted.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(hook.events, <String>['insert:start']);

      releaseInsert.complete();
      await ctrl.pendingSaveChainForTesting;

      expect(hook.events, <String>[
        'insert:start',
        'insert:end',
        'updateStyle',
      ]);
      final pagesInDb = await env.repo.getActivePages(nb.id);
      final saved = pagesInDb.firstWhere((r) => r.id == added.id);
      expect(saved.style.template, PaperTemplate.grid);
      expect(saved.style.background, PageBackground.dark);

      ctrl.dispose();
    });

    test('duplicatePageAsync and NotebookSearchService resolve pages by stable pageId under concurrent mutation', () async {
      final env = await _createTempRepository();
      addTearDown(() async {
        await env.db.close();
        await _deleteDirSafely(env.tempDir);
      });

      final nb = await env.repo.createNotebook(title: 'DupStable');
      await env.repo.insertPage(notebookId: nb.id, pageIndex: 1);
      await env.repo.insertPage(notebookId: nb.id, pageIndex: 2);
      await env.repo.insertPage(notebookId: nb.id, pageIndex: 3);
      final p4Rec = await env.repo.insertPage(notebookId: nb.id, pageIndex: 4);
      await env.repo.savePageSidecar(
        notebookId: nb.id,
        pageId: p4Rec.id,
        data: const PageSidecarData(outlineTitle: 'Target Page 4'),
      );

      final ctrl = NotebookEditorController(
        notebookId: nb.id,
        repository: env.repo,
      );
      await ctrl.loadPersistedNotebook(initialPageIndex: 0);

      final dupFuture = ctrl.duplicatePageAsync(4);
      ctrl.addBlankPage(insertIndex: 0);
      final copy = await dupFuture;

      expect(copy, isNotNull);
      expect(copy!.outlineTitle, 'Target Page 4');
      final p4Idx = ctrl.pages.indexWhere((pg) => pg.id == p4Rec.id);
      expect(ctrl.pages[p4Idx + 1].id, copy.id);

      // Search resolves current live page index even if a page is inserted mid-search.
      var insertedDuringSearch = false;
      final search = NotebookSearchService(
        pdfTextExtractor: (pg) async {
          if (!insertedDuringSearch) {
            insertedDuringSearch = true;
            ctrl.addBlankPage(insertIndex: 0);
          }
          return pg.id == p4Rec.id ? 'QuantumNeedle' : null;
        },
      );
      final hits = await search.search(notebook: ctrl, query: 'QuantumNeedle');
      expect(hits, hasLength(1));
      expect(hits.single.pageId, p4Rec.id);
      expect(
        hits.single.pageIndex,
        ctrl.pages.indexWhere((pg) => pg.id == p4Rec.id),
      );

      await ctrl.pendingSaveChainForTesting;
      ctrl.dispose();
    });

    test('Cross-Page Lasso Transfer to unhydrated page uses fresh UUIDs and promotes zIndex above hydrated disk strokes', () async {
      final source = EditorPageSession(
        id: 'src',
        initialStrokes: <Stroke>[_makeStroke('shared-id', zIndex: 0)],
        initialObjects: const <PageObject>[
          TextPageObject(
            id: 'shared-obj',
            x: 20,
            y: 20,
            width: 100,
            height: 40,
            zIndex: 0,
            text: 'Transferred',
          ),
        ],
      );
      final target = EditorPageSession(id: 'dst', isHydrated: false);
      addTearDown(source.dispose);
      addTearDown(target.dispose);

      source.canvasController.setLassoSelection(
        strokeIds: const <String>['shared-id'],
        objectIds: const <String>['shared-obj'],
      );

      final hydrationDone = Completer<void>();
      final transferred = NotebookCrossPageLassoTransfer.transfer(
        pages: <EditorPageSession>[source, target],
        sourcePageIndex: 0,
        targetPageIndex: 1,
        uuid: const Uuid(),
        ensurePageLoaded: (_) async {
          target.hydrateFromStorage(
            strokes: <Stroke>[_makeStroke('shared-id', zIndex: 10)],
            sidecar: const PageSidecarData(
              objects: <PageObject>[
                TextPageObject(
                  id: 'shared-obj',
                  x: 10,
                  y: 10,
                  width: 80,
                  height: 30,
                  zIndex: 10,
                  text: 'Pre-existing on disk',
                ),
              ],
            ),
          );
          hydrationDone.complete();
        },
      );
      expect(transferred, isTrue);
      await hydrationDone.future;
      await Future<void>.delayed(Duration.zero);

      expect(target.canvasController.document.strokeCount, 2);
      expect(target.objects.length, 2);

      final diskStroke = target.canvasController.document.strokeById(
        'shared-id',
      )!;
      final movedStrokeId =
          target.canvasController.advancedLassoSelection.strokeIds.single;
      expect(movedStrokeId, isNot('shared-id'));
      final movedStroke = target.canvasController.document.strokeById(
        movedStrokeId,
      )!;
      expect(movedStroke.zIndex, greaterThan(diskStroke.zIndex));

      final diskObj = target.objectById('shared-obj')!;
      final movedObjId =
          target.canvasController.advancedLassoSelection.objectIds.single;
      expect(movedObjId, isNot('shared-obj'));
      final movedObj = target.objectById(movedObjId)!;
      expect(movedObj.zIndex, greaterThan(diskObj.zIndex));
    });

    test('pasteClipboard and duplicateSelection allocate zIndex strictly above existing page objects', () {
      final page = EditorPageSession(
        id: 'z-order-page',
        initialObjects: const <PageObject>[
          TextPageObject(
            id: 'obj-low',
            x: 20,
            y: 20,
            width: 80,
            height: 30,
            zIndex: 1,
            text: 'Low',
          ),
          TextPageObject(
            id: 'obj-high',
            x: 140,
            y: 20,
            width: 80,
            height: 30,
            zIndex: 9,
            text: 'High',
          ),
        ],
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      cc.setLassoSelection(objectIds: const <String>['obj-low']);
      final clip = cc.copyLassoSelection()!;
      expect(cc.duplicateLassoSelection(), isTrue);
      final dupId = cc.advancedLassoSelection.objectIds.single;
      expect(page.objectById(dupId)!.zIndex, greaterThan(9));

      final maxBeforePaste = page.objects
          .map((o) => o.zIndex)
          .reduce((a, b) => a > b ? a : b);
      expect(cc.pasteLassoClipboard(clip), isTrue);
      final pastedId = cc.advancedLassoSelection.objectIds.single;
      expect(page.objectById(pastedId)!.zIndex, greaterThan(maxBeforePaste));
    });

    test('undo() mid-EraserSession and clearLassoSelection() mid-LassoGestureSession cancel cleanly and restore live objects', () {
      final page = EditorPageSession(
        id: 'session-cancel',
        initialStrokes: <Stroke>[_makeStroke('s1', x0: 40, y0: 100, zIndex: 0)],
        initialObjects: const <PageObject>[
          TextPageObject(
            id: 'o1',
            x: 40,
            y: 200,
            width: 100,
            height: 40,
            zIndex: 0,
            text: 'Moved',
          ),
        ],
      );
      addTearDown(page.dispose);
      final cc = page.canvasController;

      const eraserTool = EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.wholeStroke,
        eraserRadius: 18.0,
      );
      cc.startPointer(
        pointerId: 1,
        pagePos: const Vec2(60, 100),
        pressure: 0.5,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.stylus,
        toolState: eraserTool,
      );
      expect(cc.isSessionActive, isTrue);
      expect(cc.document.strokeCount, 0);

      cc.undo();
      expect(cc.isSessionActive, isFalse);
      expect(cc.document.strokeCount, 1);

      cc.setLassoSelection(objectIds: const <String>['o1']);
      const lassoTool = EditorToolState(activeMode: EditorActiveMode.lasso);
      cc.startPointer(
        pointerId: 2,
        pagePos: const Vec2(70, 220),
        pressure: 0.5,
        hasHardwarePressure: true,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 2000,
        kind: PointerDeviceKind.stylus,
        toolState: lassoTool,
      );
      cc.updatePointer(
        pointerId: 2,
        pagePos: const Vec2(170, 260),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 3000,
        kind: PointerDeviceKind.stylus,
      );
      expect(cc.isLassoTransforming, isTrue);
      expect(page.objectById('o1')!.x, closeTo(140, 1e-3));

      cc.clearLassoSelection();
      expect(cc.isSessionActive, isFalse);
      expect(cc.isLassoTransforming, isFalse);
      expect(page.objectById('o1')!.x, closeTo(40, 1e-3));
      expect(page.objectById('o1')!.y, closeTo(200, 1e-3));
    });
  });

  group('PR-H2.2 Rich-Text, UTF-16 Surrogates & Smart Lists', () {
    test('RichTextEditingController.handleUserTextChanged and paste() into empty box preserve 100% of spans', () async {
      const emptyBox = TextPageObject(
        id: 'tb-empty',
        x: 0,
        y: 0,
        width: 240,
        height: 60,
        text: '',
      );
      final ctrl = RichTextEditingController(
        model: emptyBox,
        isDarkBackground: false,
      );
      addTearDown(ctrl.dispose);

      ctrl.setPendingTypingStyle(
        const TextStyleSpan(start: 0, end: 1, isBold: true),
      );
      ctrl.value = const TextEditingValue(
        text: 'Hello',
        selection: TextSelection.collapsed(offset: 5),
      );
      final typed = ctrl.handleUserTextChanged(emptyBox);
      expect(typed.text, 'Hello');
      expect(typed.spans.length, 1);
      expect(typed.spans.single.start, 0);
      expect(typed.spans.single.end, 5);
      expect(typed.spans.single.isBold, isTrue);

      const listBox = TextPageObject(
        id: 'tb-list',
        x: 0,
        y: 0,
        width: 240,
        height: 60,
        text: '• hi',
        spans: <TextStyleSpan>[TextStyleSpan(start: 2, end: 4, isItalic: true)],
      );
      final listCtrl = RichTextEditingController(
        model: listBox,
        isDarkBackground: false,
      );
      addTearDown(listCtrl.dispose);
      listCtrl.value = const TextEditingValue(
        text: '• hi\n',
        selection: TextSelection.collapsed(offset: 5),
      );
      final afterEnter = listCtrl.handleUserTextChanged(listBox);
      expect(afterEnter.text, '• hi\n• ');
      expect(afterEnter.spans.length, 1);
      expect(afterEnter.spans.single.start, 2);
      expect(afterEnter.spans.single.end, 4);
      expect(afterEnter.spans.single.isItalic, isTrue);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return <String, Object?>{'text': 'BoldText'};
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
        TextBoxRichClipboard.clear();
      });
      TextBoxRichClipboard.record(
        plainText: 'BoldText',
        sourceSpans: const <TextStyleSpan>[
          TextStyleSpan(start: 0, end: 8, isBold: true, colorValue: 0xFFDC2626),
        ],
        selectionStart: 0,
        selectionEnd: 8,
      );

      final pasted = await TextFloatingToolbarActions.paste(
        obj: emptyBox,
        binding: null,
        page: null,
        plainTextOnly: false,
      );
      expect(pasted, isNotNull);
      expect(pasted!.text, 'BoldText');
      expect(pasted.spans.length, 1);
      expect(pasted.spans.single.start, 0);
      expect(pasted.spans.single.end, 8);
      expect(pasted.spans.single.isBold, isTrue);
      expect(pasted.spans.single.colorValue, 0xFFDC2626);
    });

    test('adjustForTextEdit never splits UTF-16 surrogate pairs on shared high-surrogate emojis', () {
      final spans1 = TextSpanOperations.adjustForTextEdit(
        const <TextStyleSpan>[TextStyleSpan(start: 0, end: 2, isBold: true)],
        oldText: '😀',
        newText: '😂',
        typingStyle: const TextStyleSpan(start: 0, end: 1, isItalic: true),
      );
      expect(spans1.length, 1);
      expect(spans1.single.start, 0);
      expect(spans1.single.end, 2);
      expect(spans1.single.isItalic, isTrue);

      final spans2 = TextSpanOperations.adjustForTextEdit(
        const <TextStyleSpan>[TextStyleSpan(start: 0, end: 2, isBold: true)],
        oldText: '😀',
        newText: '🔥😀',
      );
      expect(spans2.length, 1);
      expect(spans2.single.start, 2);
      expect(spans2.single.end, 4);
      expect(spans2.single.isBold, isTrue);
    });

    test('applyRangeReplacements does not expand previous span on pure insertion at span.end', () {
      final remapped = TextSpanOperations.applyRangeReplacements(
        const <TextStyleSpan>[TextStyleSpan(start: 0, end: 5, isBold: true)],
        edits: const <TextRangeReplacement>[
          TextRangeReplacement(start: 5, end: 5, replacementLength: 3),
        ],
        oldTextLength: 5,
        newTextLength: 8,
      );
      expect(remapped.length, 1);
      expect(remapped.single.start, 0);
      expect(remapped.single.end, 5);
    });

    test('TextBoxSmartLists.handleEnterKey works on intermediate list lines and double-Enter exit', () {
      final cont = TextBoxSmartLists.handleEnterKey(
        oldText: '• a\n• b',
        newText: '• a\n\n• b',
        newSelection: const TextSelection.collapsed(offset: 4),
        spans: const <TextStyleSpan>[],
      );
      expect(cont, isNotNull);
      expect(cont!.text, '• a\n• \n• b');
      expect(cont.selection, const TextSelection.collapsed(offset: 6));

      final exit = TextBoxSmartLists.handleEnterKey(
        oldText: '• \n• b',
        newText: '• \n\n• b',
        newSelection: const TextSelection.collapsed(offset: 3),
        spans: const <TextStyleSpan>[],
      );
      expect(exit, isNotNull);
      expect(exit!.text, '\n• b');
      expect(exit.selection, const TextSelection.collapsed(offset: 0));
    });

    test('collapsed caret inside formatted span updates pendingTypingStyle instead of no-op', () {
      final page = EditorPageSession(id: 'caret-span-page');
      addTearDown(page.dispose);
      const box = TextPageObject(
        id: 'tb-span',
        x: 0,
        y: 0,
        width: 220,
        height: 50,
        text: 'Hello',
        isBold: false,
        spans: <TextStyleSpan>[
          TextStyleSpan(start: 0, end: 5, isBold: true, colorValue: 0xFFDC2626),
        ],
      );
      final ctrl = RichTextEditingController(
        model: box,
        isDarkBackground: false,
      );
      final focus = FocusNode();
      addTearDown(ctrl.dispose);
      addTearDown(focus.dispose);
      ctrl.selection = const TextSelection.collapsed(offset: 2);
      final binding = ActiveTextEditingBinding(
        objectId: box.id,
        page: page,
        controller: ctrl,
        focusNode: focus,
      );

      expect(
        TextFloatingToolbarActions.effectiveStyle(box, binding).isBold,
        isTrue,
      );
      TextFloatingToolbarActions.applyInlineOrBoxStyle(
        obj: box,
        binding: binding,
        page: page,
        isBold: false,
      );
      expect(ctrl.pendingTypingStyle, isNotNull);
      expect(ctrl.pendingTypingStyle!.isBold, isFalse);
      expect(
        TextFloatingToolbarActions.effectiveStyle(box, binding).isBold,
        isFalse,
      );
    });

    test('cut and paste return null safely without throwing if controller disposes during await Clipboard', () async {
      final clipboardGate = Completer<String?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              final text = await clipboardGate.future;
              return <String, Object?>{'text': text};
            }
            if (call.method == 'Clipboard.setData') {
              await clipboardGate.future;
              return null;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final page = EditorPageSession(id: 'clip-dispose');
      addTearDown(page.dispose);
      const box = TextPageObject(
        id: 'tb-clip',
        x: 0,
        y: 0,
        width: 200,
        height: 50,
        text: 'Hello',
      );
      page.addObject(box);

      final ctrl = RichTextEditingController(
        model: box,
        isDarkBackground: false,
      );
      final focus = FocusNode();
      addTearDown(focus.dispose);
      ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
      final binding = ActiveTextEditingBinding(
        objectId: box.id,
        page: page,
        controller: ctrl,
        focusNode: focus,
      );

      final pasteFuture = TextFloatingToolbarActions.paste(
        obj: box,
        binding: binding,
        page: page,
        plainTextOnly: true,
      );
      ctrl.dispose();
      expect(ctrl.isDisposed, isTrue);
      clipboardGate.complete('Incoming');

      expect(await pasteFuture, isNull);
      expect(
        () => ctrl.applyProgrammaticEdit(
          updatedModel: box.copyWith(text: 'Nope'),
          nextSelection: const TextSelection.collapsed(offset: 4),
        ),
        returnsNormally,
      );
    });
  });

  group('PR-H2.3 Numeric Sanitization, Viewport & Input Safety', () {
    test('normalizeRadians terminates in O(1) for infinity, NaN, and 1e18', () {
      expect(AdvancedLassoEngine.normalizeRadians(double.infinity), 0.0);
      expect(
        AdvancedLassoEngine.normalizeRadians(double.negativeInfinity),
        0.0,
      );
      expect(AdvancedLassoEngine.normalizeRadians(double.nan), 0.0);
      final huge = AdvancedLassoEngine.normalizeRadians(1e18);
      expect(huge.isFinite, isTrue);
      expect(huge, greaterThan(-3.141592653589794));
      expect(huge, lessThanOrEqualTo(3.141592653589794));
    });

    test('ViewportController, ViewportCullingTracker, and TwoPageSpreadCamera ignore NaN/<=0 without poisoning camera', () {
      final viewport = ViewportController();
      addTearDown(viewport.dispose);
      final page = EditorPageSession(id: 'vp-page');
      addTearDown(page.dispose);
      viewport.updateViewportSize(const Size(1280, 900));
      viewport.updateLayout(<EditorPageSession>[
        page,
      ], PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      final initialScale = viewport.scale;
      final initialPan = viewport.panOffset;

      viewport.zoomAround(const Offset(double.nan, 100), 1.5);
      viewport.zoomAround(const Offset(100, 100), double.nan);
      viewport.zoomAround(const Offset(100, 100), 0.0);
      viewport.zoomAround(const Offset(100, 100), -2.0);
      viewport.pinchZoom(
        prevCenter: const Offset(double.nan, 100),
        nextCenter: const Offset(110, 100),
        scaleDelta: 1.2,
      );
      viewport.pinchZoom(
        prevCenter: const Offset(100, 100),
        nextCenter: const Offset(110, 100),
        scaleDelta: double.nan,
      );
      viewport.panBy(const Offset(double.nan, 20));
      viewport.scrollByWheel(
        scrollDelta: const Offset(0, double.infinity),
        isShiftPressed: false,
      );
      viewport.centerWorldPoint(const Offset(double.nan, 0));

      expect(viewport.scale, initialScale);
      expect(viewport.panOffset, initialPan);

      final tracker = ViewportCullingTracker();
      expect(
        tracker.markIfCrossed(
          panOffset: const Offset(double.nan, 0),
          scale: 1.0,
        ),
        isFalse,
      );
      expect(
        tracker.markIfCrossed(panOffset: Offset.zero, scale: 0.0),
        isFalse,
      );
      expect(
        tracker.markIfCrossed(panOffset: Offset.zero, scale: double.nan),
        isFalse,
      );

      final zoomNotifier = ValueNotifier<double>(1.0);
      addTearDown(zoomNotifier.dispose);
      final spreadCam = TwoPageSpreadCamera(
        zoomNotifier: zoomNotifier,
        onScheduleZoomUpdate: () {},
      );
      addTearDown(spreadCam.dispose);
      spreadCam.viewportSize = const Size(1280, 900);
      spreadCam.spreadSize = const Size(1204, 842);
      spreadCam.applyInitialFit();
      final sScale = spreadCam.scale;
      final sPan = spreadCam.panOffset;

      spreadCam.zoomAround(const Offset(double.nan, 10), 1.5);
      spreadCam.zoomAround(const Offset(100, 100), -1.0);
      spreadCam.panBy(const Offset(double.infinity, 0));
      spreadCam.pinchZoom(
        prevCenter: const Offset(100, 100),
        nextCenter: const Offset(double.nan, 100),
        scaleDelta: 1.1,
      );
      expect(spreadCam.scale, sScale);
      expect(spreadCam.panOffset, sPan);
    });

    test('NaN pointer pressure/tilt/orientation and wheel/scale signals are sanitized cleanly', () {
      const badEvent = PointerDownEvent(
        pointer: 1,
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 100),
        pressure: double.nan,
        pressureMin: double.nan,
        pressureMax: double.infinity,
        tilt: double.nan,
        orientation: double.infinity,
      );
      expect(PalmRejectionArbiter.normalizePressure(badEvent), 0.5);
      expect(PalmRejectionArbiter.hasHardwarePressure(badEvent), isFalse);

      final snap = PointerKinematicsSnapshot.fromEvent(
        badEvent,
        surfacePos: const Offset(double.nan, 10),
        normalizedPressure: double.nan,
      );
      expect(snap.surfacePos, Offset.zero);
      expect(snap.pressure, 0.5);
      expect(snap.tiltX, 0.0);
      expect(snap.tiltY, 0.0);
      expect(snap.rawPressure, isNull);
      expect(snap.pressureMin, 0.0);
      expect(snap.pressureMax, 1.0);

      final nav = CanvasNavigationGestureHandler(trackFlingVelocity: false);
      addTearDown(nav.dispose);
      var called = 0;
      nav.handlePointerSignal(
        const PointerScrollEvent(
          position: Offset(100, 100),
          scrollDelta: Offset(0, double.nan),
        ),
        isCtrlPressed: true,
        isShiftPressed: false,
        isZoomLocked: false,
        onZoomAround: (_, _) => called++,
        onScroll: (_, _) => called++,
      );
      nav.handlePointerSignal(
        const PointerScaleEvent(position: Offset(100, 100), scale: double.nan),
        isCtrlPressed: false,
        isShiftPressed: false,
        isZoomLocked: false,
        onZoomAround: (_, _) => called++,
        onScroll: (_, _) => called++,
      );
      expect(called, 0);
    });

    test('CanvasHoverCursorController.dispose() after CanvasController.dispose() does not throw', () {
      final page = EditorPageSession(id: 'hover-dispose');
      final hover = CanvasHoverCursorController();
      final slot = PageSlot(
        index: 0,
        page: page,
        rect: const Rect.fromLTWH(0, 0, 595, 842),
      );

      hover.updateHover(
        event: const PointerHoverEvent(position: Offset(100, 100)),
        effectiveToolState: const EditorToolState(
          activeMode: EditorActiveMode.strokeEraser,
        ),
        hasPages: true,
        isMousePanning: false,
        viewportToSurface: (p) => p,
        slots: <PageSlot>[slot],
      );

      page.dispose();
      expect(page.canvasController.isDisposed, isTrue);
      expect(() => hover.dispose(), returnsNormally);
    });

    test('second simultaneous non-stylus pointer does not freeze page', () {
      final notebook = NotebookEditorController();
      final viewport = ViewportController(
        currentPageIndexProvider: () => notebook.currentPageIndex,
      );
      viewport.updateViewportSize(const Size(1280, 900));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      const toolState = EditorToolState(
        activeMode: EditorActiveMode.ballpoint,
        rejectTouchForDrawing: false,
        holdToShapeEnabled: false,
        scribbleToEraseEnabled: false,
      );
      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => toolState,
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => false,
        isCtrlPressed: () => false,
        isShiftPressed: () => false,
      );
      addTearDown(() {
        router.dispose();
        viewport.dispose();
        notebook.dispose();
      });

      final slot = viewport.layout.slots.first;
      final p1Start = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(100, 100),
      );
      final p1End = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(200, 100),
      );
      final p2Pos = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(150, 200),
      );

      router.handlePointerDown(
        PointerDownEvent(
          pointer: 1,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: p1Start,
          timeStamp: const Duration(milliseconds: 10),
        ),
      );
      expect(notebook.currentPage.canvasController.activePointerId, 1);

      router.handlePointerDown(
        PointerDownEvent(
          pointer: 2,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: p2Pos,
          timeStamp: const Duration(milliseconds: 15),
        ),
      );
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 1,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: p1End,
          timeStamp: const Duration(milliseconds: 20),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 1,
          kind: PointerDeviceKind.mouse,
          position: p1End,
          timeStamp: const Duration(milliseconds: 25),
        ),
      );
      expect(notebook.currentPage.canvasController.isSessionActive, isFalse);
      expect(notebook.currentPage.canvasController.document.strokeCount, 1);
    });

    test('3-finger tap Redo works during post-stylus cooldown while fast pinch still triggers 0 Undo', () {
      var undoCount = 0;
      var redoCount = 0;
      var clockMicros = 1000000;
      final notebook = NotebookEditorController();
      final viewport = ViewportController(
        currentPageIndexProvider: () => notebook.currentPageIndex,
      );
      viewport.updateViewportSize(const Size(1280, 900));
      viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
      viewport.fitPageToViewport(0);

      const toolState = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        multiFingerUndoRedoEnabled: true,
        palmCooldownMs: 1100,
        rejectTouchForDrawing: true,
      );
      final router = InputRouter(
        viewport: viewport,
        notebook: notebook,
        readToolState: () => toolState,
        readSelectedObjectId: () => null,
        onUnfocusText: () {},
        isSpacePressed: () => false,
        isCtrlPressed: () => false,
        isShiftPressed: () => false,
        nowMicros: () => clockMicros,
        onMultiFingerUndo: () => undoCount++,
        onMultiFingerRedo: () => redoCount++,
      );
      addTearDown(() {
        router.dispose();
        viewport.dispose();
        notebook.dispose();
      });

      final slot = viewport.layout.slots.first;
      final sPos = viewport.stripToViewport(
        slot.rect.topLeft + const Offset(120, 120),
      );
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 10,
          kind: PointerDeviceKind.stylus,
          position: sPos,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 20000;
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 10,
          kind: PointerDeviceKind.stylus,
          position: sPos,
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );

      clockMicros += 200000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 21,
          kind: PointerDeviceKind.touch,
          position: const Offset(300, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 15000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 22,
          kind: PointerDeviceKind.touch,
          position: const Offset(360, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 15000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 23,
          kind: PointerDeviceKind.touch,
          position: const Offset(420, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 30000;
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 21,
          kind: PointerDeviceKind.touch,
          position: const Offset(300, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 22,
          kind: PointerDeviceKind.touch,
          position: const Offset(360, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 23,
          kind: PointerDeviceKind.touch,
          position: const Offset(420, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      expect(redoCount, 1);
      expect(undoCount, 0);

      clockMicros += 100000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 31,
          kind: PointerDeviceKind.touch,
          position: const Offset(300, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 15000;
      router.handlePointerDown(
        PointerDownEvent(
          pointer: 32,
          kind: PointerDeviceKind.touch,
          position: const Offset(400, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 15000;
      router.handlePointerMove(
        PointerMoveEvent(
          pointer: 32,
          kind: PointerDeviceKind.touch,
          position: const Offset(460, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      clockMicros += 20000;
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 31,
          kind: PointerDeviceKind.touch,
          position: const Offset(300, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      router.handlePointerUp(
        PointerUpEvent(
          pointer: 32,
          kind: PointerDeviceKind.touch,
          position: const Offset(460, 300),
          timeStamp: Duration(microseconds: clockMicros),
        ),
      );
      expect(undoCount, 0);
      expect(redoCount, 1);
    });

    test(
      'palm contact after stylus tap-down does not cancel stylus tap-spawn',
      () {
        var clockMicros = 1000000;
        final notebook = NotebookEditorController();
        final viewport = ViewportController(
          currentPageIndexProvider: () => notebook.currentPageIndex,
        );
        viewport.updateViewportSize(const Size(1280, 900));
        viewport.updateLayout(notebook.pages, PageScrollDirection.vertical);
        viewport.fitPageToViewport(0);

        const toolState = EditorToolState(
          activeMode: EditorActiveMode.textBox,
          rejectTouchForDrawing: true,
        );
        String? selectedId;
        final router = InputRouter(
          viewport: viewport,
          notebook: notebook,
          readToolState: () => toolState,
          readSelectedObjectId: () => selectedId,
          onSelectObject: (id) => selectedId = id,
          onUnfocusText: () {},
          isSpacePressed: () => false,
          isCtrlPressed: () => false,
          isShiftPressed: () => false,
          nowMicros: () => clockMicros,
        );
        addTearDown(() {
          router.dispose();
          viewport.dispose();
          notebook.dispose();
        });

        final slot = viewport.layout.slots.first;
        final tapPos = viewport.stripToViewport(
          slot.rect.topLeft + const Offset(200, 200),
        );

        router.handlePointerDown(
          PointerDownEvent(
            pointer: 50,
            kind: PointerDeviceKind.stylus,
            position: tapPos,
            timeStamp: Duration(microseconds: clockMicros),
          ),
        );
        expect(router.hasPendingSpawn, isTrue);
        expect(router.isStylusDown, isTrue);

        clockMicros += 10000;
        router.handlePointerDown(
          PointerDownEvent(
            pointer: 51,
            kind: PointerDeviceKind.touch,
            position: tapPos + const Offset(80, 80),
            timeStamp: Duration(microseconds: clockMicros),
          ),
        );
        expect(router.hasPendingSpawn, isTrue);

        clockMicros += 20000;
        router.handlePointerUp(
          PointerUpEvent(
            pointer: 50,
            kind: PointerDeviceKind.stylus,
            position: tapPos,
            timeStamp: Duration(microseconds: clockMicros),
          ),
        );
        expect(
          notebook.currentPage.objects.whereType<TextPageObject>(),
          hasLength(1),
        );
        expect(selectedId, isNotNull);
      },
    );
  });
}
