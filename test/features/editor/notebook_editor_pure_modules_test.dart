// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/rendering/page_cache_budget.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_autosave_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook/notebook_hydration_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook_editor/notebook_cross_page_lasso_transfer.dart';
import 'package:ink_notes/features/editor/state/notebook_editor/notebook_editor_state.dart';
import 'package:ink_notes/features/editor/state/notebook_editor/notebook_lifecycle_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook_editor/notebook_navigation_coordinator.dart';
import 'package:ink_notes/features/editor/state/notebook_editor/notebook_page_mutation_coordinator.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:uuid/uuid.dart';

EditorPageSession _makePage(
  String id, {
  double width = 595.0,
  double height = 842.0,
  int rotationQuarterTurns = 0,
  bool isBookmarked = false,
  bool isHydrated = true,
  bool isWhiteboard = false,
  String? outlineTitle,
  DateTime? deletedAt,
  PageStyle? style,
  Iterable<PageObject> initialObjects = const <PageObject>[],
  Iterable<Stroke> initialStrokes = const <Stroke>[],
}) {
  final page = EditorPageSession(
    id: id,
    width: width,
    height: height,
    rotationQuarterTurns: rotationQuarterTurns,
    isBookmarked: isBookmarked,
    isHydrated: isHydrated,
    isWhiteboard: isWhiteboard,
    outlineTitle: outlineTitle,
    deletedAt: deletedAt,
    style: style,
    initialObjects: initialObjects,
    initialStrokes: initialStrokes,
  );
  addTearDown(page.dispose);
  return page;
}

Stroke _makeStroke(
  String id, {
  int zIndex = 0,
  double x = 100,
  double y = 100,
}) {
  return Stroke(
    id: id,
    zIndex: zIndex,
    style: const StrokeStyle(
      toolType: InkToolType.ballpoint,
      colorArgb: 0xFF111111,
      baseWidth: 2.0,
    ),
    points: <StrokePoint>[
      StrokePoint(x: x, y: y, pressure: 0.5),
      StrokePoint(x: x + 40, y: y + 20, pressure: 0.5),
    ],
  );
}

NotebookAutosaveCoordinator _makeInMemoryAutosave(NotebookEditorState state) {
  final status = ValueNotifier<NotebookSaveStatus>(NotebookSaveStatus.idle);
  addTearDown(status.dispose);
  return NotebookAutosaveCoordinator(
    notebookId: null,
    repository: null,
    debounce: const Duration(milliseconds: 50),
    saveStatus: status,
    isDisposed: () => state.isDisposed,
    getPages: () => state.pages,
    getCurrentPageIndex: () => state.currentPageIndex,
    isPageHydrating: (_) => false,
    ensurePageLoaded: (_) async {},
  );
}

void main() {
  group('NotebookEditorPolicies & NotebookEditorState', () {
    test(
      'sanitizePageDimension keeps positive finite values and falls back',
      () {
        expect(
          NotebookEditorPolicies.sanitizePageDimension(612.0, 595.0),
          612.0,
        );
        expect(NotebookEditorPolicies.sanitizePageDimension(0.0, 595.0), 595.0);
        expect(
          NotebookEditorPolicies.sanitizePageDimension(-10.0, 595.0),
          595.0,
        );
        expect(
          NotebookEditorPolicies.sanitizePageDimension(double.nan, 595.0),
          595.0,
        );
        expect(
          NotebookEditorPolicies.sanitizePageDimension(double.infinity, 842.0),
          842.0,
        );
      },
    );

    test(
      'resolveInitialPageIndex prioritizes pageId > index > saved and clamps',
      () {
        final pages = <EditorPageSession>[
          _makePage('p0'),
          _makePage('p1'),
          _makePage('p2'),
        ];

        expect(
          NotebookEditorPolicies.resolveInitialPageIndex(
            pages: const <EditorPageSession>[],
            savedPageIndex: 5,
          ),
          0,
        );
        expect(
          NotebookEditorPolicies.resolveInitialPageIndex(
            pages: pages,
            savedPageIndex: 0,
            initialPageId: '  p2  ',
            initialPageIndex: 1,
          ),
          2,
        );
        expect(
          NotebookEditorPolicies.resolveInitialPageIndex(
            pages: pages,
            savedPageIndex: 0,
            initialPageId: 'missing-id',
            initialPageIndex: 1,
          ),
          1,
        );
        expect(
          NotebookEditorPolicies.resolveInitialPageIndex(
            pages: pages,
            savedPageIndex: 2,
            initialPageId: '   ',
          ),
          2,
        );
        expect(
          NotebookEditorPolicies.resolveInitialPageIndex(
            pages: pages,
            savedPageIndex: 99,
          ),
          2,
        );
        expect(
          NotebookEditorPolicies.resolveInitialPageIndex(
            pages: pages,
            savedPageIndex: -4,
          ),
          0,
        );
      },
    );

    test(
      'computePostDeletePageIndex preserves active page across deletions',
      () {
        expect(
          NotebookEditorPolicies.computePostDeletePageIndex(
            deletedIndex: 0,
            currentPageIndex: 0,
            remainingPageCount: 0,
          ),
          0,
        );
        expect(
          NotebookEditorPolicies.computePostDeletePageIndex(
            deletedIndex: 2,
            currentPageIndex: 2,
            remainingPageCount: 2,
          ),
          1,
        );
        expect(
          NotebookEditorPolicies.computePostDeletePageIndex(
            deletedIndex: 0,
            currentPageIndex: 2,
            remainingPageCount: 3,
          ),
          1,
        );
        expect(
          NotebookEditorPolicies.computePostDeletePageIndex(
            deletedIndex: 3,
            currentPageIndex: 1,
            remainingPageCount: 3,
          ),
          1,
        );
      },
    );

    test('resolveReplacementDimensions respects odd quarter-turn rotation', () {
      final rotated = _makePage(
        'rot',
        width: 500,
        height: 800,
        rotationQuarterTurns: 1,
      );
      final dims = NotebookEditorPolicies.resolveReplacementDimensions(
        removed: rotated,
        defaultWidth: 595,
        defaultHeight: 842,
      );
      expect(dims.width, 800);
      expect(dims.height, 500);
    });

    test('normalizeOutlineTitle and nextRotationQuarterTurns', () {
      expect(NotebookEditorPolicies.normalizeOutlineTitle(null), isNull);
      expect(NotebookEditorPolicies.normalizeOutlineTitle('   '), isNull);
      expect(
        NotebookEditorPolicies.normalizeOutlineTitle('  Chapter 1 \n'),
        'Chapter 1',
      );

      expect(NotebookEditorPolicies.nextRotationQuarterTurns(0), 1);
      expect(NotebookEditorPolicies.nextRotationQuarterTurns(1), 2);
      expect(NotebookEditorPolicies.nextRotationQuarterTurns(2), 3);
      expect(NotebookEditorPolicies.nextRotationQuarterTurns(3), 0);
    });

    test(
      'NotebookEditorState sanitizes dimensions and exposes derived getters',
      () {
        final state = NotebookEditorState(
          title: 'Physics',
          notebookType: NotebookType.whiteboard,
          defaultStyle: const PageStyle(),
          defaultPageWidth: double.nan,
          defaultPageHeight: -100,
        );
        expect(state.defaultPageWidth, NotebookEditorPolicies.defaultA4Width);
        expect(state.defaultPageHeight, NotebookEditorPolicies.defaultA4Height);
        expect(state.isWhiteboard, isTrue);
        expect(state.hasPages, isFalse);
        expect(state.computeCurrentPageContentBounds(), isNull);

        state.pages.addAll(<EditorPageSession>[
          _makePage('a', isBookmarked: true, isHydrated: true),
          _makePage('b', isBookmarked: false, isHydrated: false),
        ]);
        expect(state.pageCount, 2);
        expect(state.bookmarkedCount, 1);
        expect(state.hydratedPageCount, 1);
        expect(state.canGoPrevious, isFalse);
        expect(state.canGoNext, isTrue);
      },
    );
  });

  group('NotebookCrossPageLassoTransfer', () {
    test(
      'copyPageObjectWithIdAndZIndex updates id and zIndex for all 7 subtypes',
      () {
        final objects = <PageObject>[
          const ShapePageObject(
            id: 'old-1',
            x: 10,
            y: 20,
            width: 100,
            height: 80,
            zIndex: 1,
            shapeKind: PresetShapeKind.square,
            strokeColorArgb: 0xFF000000,
          ),
          const TextPageObject(
            id: 'old-2',
            x: 10,
            y: 20,
            width: 120,
            height: 40,
            zIndex: 2,
            text: 'Hello',
          ),
          const ImagePageObject(
            id: 'old-3',
            x: 10,
            y: 20,
            width: 200,
            height: 150,
            zIndex: 3,
            imageRelPath: 'assets/a.png',
          ),
          const StickyNotePageObject(
            id: 'old-4',
            x: 10,
            y: 20,
            width: 140,
            height: 140,
            zIndex: 4,
            text: 'Reminder',
          ),
          const EquationPageObject(
            id: 'old-5',
            x: 10,
            y: 20,
            width: 160,
            height: 60,
            zIndex: 5,
            latex: r'E = mc^2',
          ),
          const TapePageObject(
            id: 'old-6',
            x: 10,
            y: 20,
            width: 100,
            height: 30,
            zIndex: 6,
            isRevealed: true,
          ),
          const InternalLinkPageObject(
            id: 'old-7',
            x: 10,
            y: 20,
            width: 110,
            height: 32,
            zIndex: 7,
            label: 'Go to Ch 2',
            targetPageId: 'p2',
          ),
        ];

        for (var i = 0; i < objects.length; i++) {
          final original = objects[i];
          final copied =
              NotebookCrossPageLassoTransfer.copyPageObjectWithIdAndZIndex(
                original,
                id: 'new-$i',
                zIndex: 100 + i,
              );
          expect(copied.runtimeType, original.runtimeType);
          expect(copied.id, 'new-$i');
          expect(copied.zIndex, 100 + i);
          expect(copied.x, original.x);
          expect(copied.y, original.y);
        }
      },
    );

    test('computeClampedTransform clamps bounded pages and leaves whiteboards free', () {
      final stroke = _makeStroke('s1', x: 50, y: 50);
      final boundedPage = _makePage('bounded', width: 595, height: 842);
      final whiteboardPage = _makePage(
        'wb',
        width: 595,
        height: 842,
        isWhiteboard: true,
      );

      final boundedTransform =
          NotebookCrossPageLassoTransfer.computeClampedTransform(
            strokes: <Stroke>[stroke],
            objects: const <PageObject>[],
            targetPage: boundedPage,
            targetOffset: const Vec2(2000, 2000),
          );
      final boundedResult = stroke.transformed(boundedTransform).bounds;
      expect(boundedResult.right, lessThanOrEqualTo(boundedPage.width));
      expect(boundedResult.bottom, lessThanOrEqualTo(boundedPage.height));

      final wbTransform =
          NotebookCrossPageLassoTransfer.computeClampedTransform(
            strokes: <Stroke>[stroke],
            objects: const <PageObject>[],
            targetPage: whiteboardPage,
            targetOffset: const Vec2(2000, 2000),
          );
      final wbResult = stroke.transformed(wbTransform).bounds;
      expect(wbResult.left, closeTo(stroke.bounds.left + 2000, 1e-6));
      expect(wbResult.top, closeTo(stroke.bounds.top + 2000, 1e-6));
    });

    test('transfer skips locked objects, resolves ID collisions, and supports atomic undo', () {
      final stroke = _makeStroke('shared-stroke', x: 40, y: 40);
      final unlockedObj = const TextPageObject(
        id: 'shared-obj',
        x: 50,
        y: 60,
        width: 100,
        height: 40,
        zIndex: 1,
        text: 'Unlocked',
      );
      final lockedObj = const TextPageObject(
        id: 'locked-obj',
        x: 70,
        y: 80,
        width: 100,
        height: 40,
        zIndex: 2,
        text: 'Locked',
        isLocked: true,
      );
      final source = _makePage(
        'src',
        initialStrokes: <Stroke>[stroke],
        initialObjects: <PageObject>[unlockedObj, lockedObj],
      );
      final target = _makePage(
        'dst',
        initialStrokes: <Stroke>[_makeStroke('shared-stroke', x: 10, y: 10)],
        initialObjects: const <PageObject>[
          TextPageObject(
            id: 'shared-obj',
            x: 10,
            y: 10,
            width: 80,
            height: 30,
            zIndex: 0,
            text: 'Existing',
          ),
        ],
      );
      source.canvasController.setLassoSelection(
        strokeIds: const <String>['shared-stroke'],
        objectIds: const <String>['shared-obj', 'locked-obj'],
      );

      final pages = <EditorPageSession>[source, target];
      expect(
        NotebookCrossPageLassoTransfer.transfer(
          pages: pages,
          sourcePageIndex: 0,
          targetPageIndex: 0,
          uuid: const Uuid(),
          ensurePageLoaded: (_) async {},
        ),
        isFalse,
      );

      final transferred = NotebookCrossPageLassoTransfer.transfer(
        pages: pages,
        sourcePageIndex: 0,
        targetPageIndex: 1,
        uuid: const Uuid(),
        ensurePageLoaded: (_) async {},
        targetOffset: const Vec2(20, 30),
      );
      expect(transferred, isTrue);

      // Source lost stroke + unlocked object, retained locked object.
      expect(source.canvasController.document.strokeCount, 0);
      expect(source.objects.map((o) => o.id).toList(), <String>['locked-obj']);

      // Target gained collision-renamed stroke + object, both selected.
      expect(target.canvasController.document.strokeCount, 2);
      expect(target.objects.length, 2);
      expect(
        target.canvasController.advancedLassoSelection.strokeIds.length,
        1,
      );
      expect(
        target.canvasController.advancedLassoSelection.strokeIds.single,
        isNot('shared-stroke'),
      );
      expect(
        target.canvasController.advancedLassoSelection.objectIds.length,
        1,
      );
      expect(
        target.canvasController.advancedLassoSelection.objectIds.single,
        isNot('shared-obj'),
      );

      // Single undo on source restores both stroke and unlocked object.
      source.canvasController.undo();
      expect(source.canvasController.document.strokeCount, 1);
      expect(source.objects.length, 2);

      // Single undo on target reverts both transferred stroke and object.
      target.canvasController.undo();
      expect(target.canvasController.document.strokeCount, 1);
      expect(target.objects.length, 1);
    });
  });

  group('NotebookNavigationCoordinator', () {
    test(
      'resolveHistoryEntryIndex tracks moved pages and skips deleted pages',
      () {
        final p0 = _makePage('p0');
        final p1 = _makePage('p1', deletedAt: DateTime.utc(2026, 1, 1));
        final p2 = _makePage('p2');
        final pages = <EditorPageSession>[p2, p1, p0];

        expect(
          NotebookNavigationCoordinator.resolveHistoryEntryIndex(
            const NavigationHistoryEntry(pageId: 'p0', pageIndex: 0),
            pages,
          ),
          2,
        );
        expect(
          NotebookNavigationCoordinator.resolveHistoryEntryIndex(
            const NavigationHistoryEntry(pageId: 'p1', pageIndex: 1),
            pages,
          ),
          isNull,
        );
        expect(
          NotebookNavigationCoordinator.resolveHistoryEntryIndex(
            const NavigationHistoryEntry(pageId: '', pageIndex: 0),
            pages,
          ),
          0,
        );
        expect(
          NotebookNavigationCoordinator.resolveHistoryEntryIndex(
            const NavigationHistoryEntry(pageId: '', pageIndex: 1),
            pages,
          ),
          isNull,
        );
      },
    );

    test('history cap, navigateBack skipping deleted pages, and scroll vs selectPage', () {
      final state = NotebookEditorState(
        title: 'Nav',
        notebookType: NotebookType.notebook,
        defaultStyle: const PageStyle(),
        defaultPageWidth: 595,
        defaultPageHeight: 842,
      );
      state.pages.addAll(<EditorPageSession>[
        _makePage('p0'),
        _makePage('p1'),
        _makePage('p2'),
      ]);

      var notifications = 0;
      final windowLoads = <int>[];
      final autosave = _makeInMemoryAutosave(state);
      final nav = NotebookNavigationCoordinator(
        state: state,
        notebookId: null,
        repository: null,
        autosave: autosave,
        ensureWindowLoaded: (idx) async => windowLoads.add(idx),
        flushPendingSaves: () async {},
        onNotify: () => notifications++,
        maxHistoryLength: 2,
      );

      // Same-page selectPage bumps navigationRevision and notifies.
      nav.selectPage(0);
      expect(state.navigationRevision, 1);
      expect(notifications, 1);

      // setCurrentPageIndexFromScroll ignores same-page and does not bump rev.
      nav.setCurrentPageIndexFromScroll(0);
      expect(notifications, 1);
      nav.setCurrentPageIndexFromScroll(2);
      expect(state.currentPageIndex, 2);
      expect(state.navigationRevision, 1);
      expect(notifications, 2);

      // jumpToPageNumber validates 1-based bounds.
      expect(nav.jumpToPageNumber(0), isFalse);
      expect(nav.jumpToPageNumber(4), isFalse);
      expect(nav.jumpToPageNumber(2), isTrue);
      expect(state.currentPageIndex, 1);
      expect(state.navigationRevision, 2);

      // History enforces maxHistoryLength = 2 (FIFO eviction).
      nav.pushNavigationHistory(
        const NavigationHistoryEntry(pageId: 'p0', pageIndex: 0),
      );
      nav.pushNavigationHistory(
        const NavigationHistoryEntry(pageId: 'p2', pageIndex: 2),
      );
      nav.pushNavigationHistory(
        const NavigationHistoryEntry(pageId: 'deleted-id', pageIndex: 9),
      );
      expect(nav.navigationHistory.length, 2);
      expect(nav.navigationHistory.first.pageId, 'p2');

      // navigateBack skips missing 'deleted-id' and jumps to 'p2'.
      expect(nav.navigateBack(), isTrue);
      expect(state.currentPageIndex, 2);
      expect(nav.canNavigateBack, isFalse);

      // clearNavigationHistory is a no-op when already empty.
      final beforeClear = notifications;
      nav.clearNavigationHistory();
      expect(notifications, beforeClear);
      expect(windowLoads, isNotEmpty);
    });
  });

  group('NotebookLifecycleCoordinator.mergeUnhydratedSidecar', () {
    test('merges in-memory edits over disk sidecar and deduplicates z-sorted objects', () {
      final inMemoryObj = const TextPageObject(
        id: 'obj-1',
        x: 10,
        y: 10,
        width: 100,
        height: 30,
        zIndex: 5,
        text: 'Local override',
      );
      final page = _makePage(
        'unhydrated',
        isHydrated: false,
        rotationQuarterTurns: 2,
        isBookmarked: true,
        outlineTitle: '  Local Heading  ',
        initialObjects: <PageObject>[inMemoryObj],
      );

      final diskSidecar = const PageSidecarData(
        objects: <PageObject>[
          TextPageObject(
            id: 'obj-1',
            x: 0,
            y: 0,
            width: 50,
            height: 20,
            zIndex: 1,
            text: 'Stale disk copy',
          ),
          StickyNotePageObject(
            id: 'obj-2',
            x: 20,
            y: 20,
            width: 80,
            height: 80,
            zIndex: 2,
            text: 'From disk',
          ),
        ],
        rotationQuarterTurns: 1,
        isBookmarked: false,
        outlineTitle: 'Disk Heading',
        isConflictCopy: true,
        conflictSourcePageIndex: 3,
      );

      final merged = NotebookLifecycleCoordinator.mergeUnhydratedSidecar(
        page: page,
        diskSidecar: diskSidecar,
      );

      expect(page.isHydrated, isFalse);
      expect(merged.outlineTitle, 'Local Heading');
      expect(merged.rotationQuarterTurns, 2);
      expect(merged.isBookmarked, isTrue);
      expect(merged.isConflictCopy, isTrue);
      expect(merged.conflictSourcePageIndex, 3);
      expect(merged.objects.map((o) => o.id).toList(), <String>[
        'obj-2',
        'obj-1',
      ]);
      expect((merged.objects.last as TextPageObject).text, 'Local override');
    });
  });

  group('NotebookPageMutationCoordinator', () {
    test(
      'movePage preserves active page and deletePage replaces last page',
      () {
        final state = NotebookEditorState(
          title: 'Mut',
          notebookType: NotebookType.notebook,
          defaultStyle: const PageStyle(),
          defaultPageWidth: 595,
          defaultPageHeight: 842,
        );
        final autosave = _makeInMemoryAutosave(state);
        final hydration = NotebookHydrationCoordinator(
          cacheBudget: PageCacheBudget(),
        );
        addTearDown(hydration.dispose);

        var notifications = 0;
        final mutations = NotebookPageMutationCoordinator(
          state: state,
          notebookId: null,
          repository: null,
          autosave: autosave,
          hydration: hydration,
          uuid: const Uuid(),
          attachPage: (page, {int? insertAt}) {
            if (insertAt != null) {
              state.pages.insert(insertAt, page);
            } else {
              state.pages.add(page);
            }
          },
          ensurePageLoaded: (_) async {},
          onNotify: () => notifications++,
        );

        final p0 = EditorPageSession(id: 'p0', width: 595, height: 842);
        final p1 = EditorPageSession(id: 'p1', width: 595, height: 842);
        final p2 = EditorPageSession(id: 'p2', width: 595, height: 842);
        state.pages.addAll(<EditorPageSession>[p0, p1, p2]);
        state.currentPageIndex = 1; // active = p1

        // Move p1 to index 2 -> active follows p1 to index 2.
        mutations.movePage(1, 2);
        expect(state.pages.map((p) => p.id).toList(), <String>[
          'p0',
          'p2',
          'p1',
        ]);
        expect(state.currentPageIndex, 2);
        expect(state.templateRevision, 1);

        // No-op outline/style updates do not notify.
        final beforeNoOp = notifications;
        mutations.setPageOutlineTitle(2, '   ');
        mutations.setPageStyleAt(2, state.pages[2].style);
        expect(notifications, beforeNoOp);

        // Valid outline, bookmark, rotation update state and revisions.
        mutations.setPageOutlineTitle(2, '  Summary ');
        expect(state.pages[2].outlineTitle, 'Summary');
        mutations.toggleBookmark(2);
        expect(state.pages[2].isBookmarked, isTrue);
        mutations.rotatePage90(2);
        expect(state.pages[2].rotationQuarterTurns, 1);

        // Delete until only last rotated page remains, then delete it:
        // replacement page inherits rotated visual dimensions (842 x 595).
        mutations.deletePage(0);
        mutations.deletePage(0);
        expect(state.pages.length, 1);
        expect(state.pages.single.id, 'p1');

        mutations.deletePage(0);
        expect(state.pages.length, 1);
        expect(state.pages.single.id, isNot('p1'));
        expect(state.pages.single.width, 842);
        expect(state.pages.single.height, 595);
        expect(state.currentPageIndex, 0);

        for (final remaining in state.pages) {
          remaining.dispose();
        }
      },
    );
  });
}
