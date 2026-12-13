import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/lasso_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/elements/data/elements_repository.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
  );
}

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

Future<void> _pumpWithRealIo(
  WidgetTester tester, {
  int ticks = 20,
  bool settle = true,
}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump(const Duration(milliseconds: 20));
  if (settle) {
    await tester.pumpAndSettle();
  }
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxTicks = 80,
}) async {
  for (var i = 0; i < maxTicks; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (finder.evaluate().isNotEmpty) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump(const Duration(milliseconds: 20));
}

Stroke _sampleStroke(String id) => Stroke(
      id: id,
      style: const StrokeStyle(
        toolType: InkToolType.ballpoint,
        colorArgb: 0xFF2563EB,
        baseWidth: 2.5,
      ),
      points: const <StrokePoint>[
        StrokePoint(x: 10.0, y: 10.0, pressure: 0.5, timestampMicros: 1000),
        StrokePoint(x: 60.0, y: 20.0, pressure: 0.6, timestampMicros: 2000),
        StrokePoint(x: 110.0, y: 50.0, pressure: 0.5, timestampMicros: 3000),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M20.3 Elements Library & Internal Hyperlinks Editor UI', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_m20_ui_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    testWidgets(
      '1. ElementsLibraryPanel opens from toolbar, searches/filters, stamps strokes+objects onto page, and Undo/Redo is atomic',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = ElementsRepository(directories: dirs);
        final opAmp = ReusableElement.fromSelection(
          id: 'el_opamp',
          title: 'Op-Amp',
          category: 'Circuits',
          tags: const <String>['analog', 'stem'],
          strokes: <Stroke>[_sampleStroke('s_opamp')],
          objects: const <PageObject>[
            ShapePageObject(
              id: 'obj_opamp_tri',
              x: 20,
              y: 10,
              width: 80,
              height: 60,
              shapeKind: PresetShapeKind.triangle,
            ),
          ],
        );
        final parabola = ReusableElement.fromSelection(
          id: 'el_parabola',
          title: 'Parabola',
          category: 'Math',
          tags: const <String>['calculus'],
          objects: const <PageObject>[
            ShapePageObject(
              id: 'obj_parabola',
              x: 0,
              y: 0,
              width: 90,
              height: 70,
              shapeKind: PresetShapeKind.parabola,
            ),
          ],
        );

        await tester.runAsync(() async {
          await repo.saveElement(opAmp);
          await repo.saveElement(parabola);
        });

        await tester.pumpWidget(_wrapApp(const EditorScreen(), dirs: dirs));
        await tester.pumpAndSettle();

        final canvasView = tester.widget<PageCanvasView>(
          find.byType(PageCanvasView),
        );
        final notebook = canvasView.notebookController;
        final page = notebook.currentPage;
        expect(page.canvasController.document.strokes, isEmpty);
        expect(page.objects, isEmpty);

        // Open Elements Library panel via toolbar button.
        final elementsBtn = find.byKey(const Key('toolbar_elements_button'));
        expect(elementsBtn, findsOneWidget);
        await tester.ensureVisible(elementsBtn);
        await tester.pumpAndSettle();
        await tester.tap(elementsBtn);
        await _pumpUntilFound(
          tester,
          find.byKey(const Key('element_card_el_opamp')),
        );

        expect(find.byKey(const Key('elements_library_panel')), findsOneWidget);
        expect(find.byKey(const Key('element_card_el_opamp')), findsOneWidget);
        expect(
          find.byKey(const Key('element_card_el_parabola')),
          findsOneWidget,
        );

        // Search by tag narrows catalog reactively.
        await tester.enterText(
          find.byKey(const Key('elements_search_field')),
          'analog',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('element_card_el_opamp')), findsOneWidget);
        expect(
          find.byKey(const Key('element_card_el_parabola')),
          findsNothing,
        );

        // Clear search and filter by category chip.
        await tester.tap(find.byKey(const Key('elements_search_clear_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('element_card_el_parabola')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('elements_category_Circuits')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('element_card_el_opamp')), findsOneWidget);
        expect(
          find.byKey(const Key('element_card_el_parabola')),
          findsNothing,
        );

        // Tap element card to stamp both strokes + objects onto active page.
        await tester.tap(find.byKey(const Key('element_card_el_opamp')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('elements_library_panel')), findsNothing);
        expect(page.canvasController.document.strokes, hasLength(1));
        expect(page.objects, hasLength(1));
        expect(page.objects.single, isA<ShapePageObject>());

        // ONE atomic Undo removes BOTH the stamped stroke and object.
        final undoBtn = find.byKey(const Key('toolbar_undo_button'));
        await tester.ensureVisible(undoBtn);
        await tester.pumpAndSettle();
        await tester.tap(undoBtn);
        await tester.pumpAndSettle();

        expect(page.canvasController.document.strokes, isEmpty);
        expect(page.objects, isEmpty);

        // ONE atomic Redo restores BOTH the stamped stroke and object.
        final redoBtn = find.byKey(const Key('toolbar_redo_button'));
        await tester.ensureVisible(redoBtn);
        await tester.pumpAndSettle();
        await tester.tap(redoBtn);
        await tester.pumpAndSettle();

        expect(page.canvasController.document.strokes, hasLength(1));
        expect(page.objects, hasLength(1));

        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpWithRealIo(tester);
      },
    );

    testWidgets(
      '2. Save to Elements works from ObjectMiniToolbar dialog and LassoFloatingToolbar exposes Save to Elements button',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // Verify LassoFloatingToolbar renders and invokes onSaveToElements.
        var lassoSaveTapped = false;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Center(
                child: LassoFloatingToolbar(
                  selection: AdvancedLassoSelection(
                    strokeIds: const <String>['s1'],
                    objectIds: const <String>[],
                    bounds: const Rect2D(10, 10, 100, 100),
                    hasLockedObjects: false,
                    allObjectsLocked: false,
                  ),
                  hasClipboard: false,
                  onDuplicate: () {},
                  onRecolor: (_, {colorFollowsTheme = false}) {},
                  onToggleLock: (_) {},
                  onScreenshot: () {},
                  onCut: () {},
                  onCopy: () {},
                  onPaste: () {},
                  onDelete: () {},
                  onSaveToElements: () => lassoSaveTapped = true,
                ),
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final lassoSaveBtn = find.byKey(
          const Key('lasso_save_to_elements_button'),
        );
        expect(lassoSaveBtn, findsOneWidget);
        await tester.tap(lassoSaveBtn);
        await tester.pump();
        expect(lassoSaveTapped, isTrue);

        // Mount EditorScreen, insert and select a StickyNote, and save it to Elements.
        await tester.pumpWidget(_wrapApp(const EditorScreen(), dirs: dirs));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(EditorScreen)),
        )!;
        final canvasView = tester.widget<PageCanvasView>(
          find.byType(PageCanvasView),
        );
        final page = canvasView.notebookController.currentPage;

        const note = StickyNotePageObject(
          id: 'note_save_el',
          x: 180,
          y: 220,
          width: 160,
          height: 120,
          text: 'Key Formula',
        );
        page.addObjectUndoable(note);
        await tester.pumpAndSettle();

        // Switch to Sticky Note object mode and tap the note to select it.
        final stickyBtn = find.text(l10n.toolbarStickyNote);
        await tester.ensureVisible(stickyBtn);
        await tester.pumpAndSettle();
        await tester.tap(stickyBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('obj_note_save_el')));
        await tester.pumpAndSettle();

        final objectSaveBtn = find.byKey(
          const Key('object_save_to_elements_button'),
        );
        expect(objectSaveBtn, findsOneWidget);
        await tester.tap(objectSaveBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('save_element_dialog')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('element_title_field')),
          'Formula Note',
        );
        await tester.enterText(
          find.byKey(const Key('element_category_field')),
          'Physics',
        );
        await tester.enterText(
          find.byKey(const Key('element_tags_field')),
          'exam, formula',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('save_element_confirm_button')));
        List<ReusableElement> saved = const <ReusableElement>[];
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          saved = await tester.runAsync(
                () => ElementsRepository(directories: dirs).listElements(),
              ) ??
              const <ReusableElement>[];
          if (saved.isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(saved, hasLength(1));
        expect(saved.single.title, 'Formula Note');
        expect(saved.single.category, 'Physics');
        expect(saved.single.tags, <String>['exam', 'formula']);
        expect(saved.single.objectCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpWithRealIo(tester);
      },
    );

    testWidgets(
      '3. Internal link created via dialog is undoable/redoable, navigates Page 1 -> Page 2, and Back pill returns to Page 1',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_wrapApp(const EditorScreen(), dirs: dirs));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(EditorScreen)),
        )!;
        final canvasView = tester.widget<PageCanvasView>(
          find.byType(PageCanvasView),
        );
        final notebook = canvasView.notebookController;

        // Add Page 2 and return to Page 1.
        await tester.tap(find.byTooltip(l10n.toolbarNewPage));
        await tester.pumpAndSettle();
        expect(notebook.pageCount, 2);
        expect(notebook.currentPageIndex, 1);

        await tester.tap(find.byKey(const Key('toolbar_prev_page_button')));
        await tester.pumpAndSettle();
        expect(notebook.currentPageIndex, 0);

        // Open CreateInternalLinkDialog from toolbar.
        final linkBtn = find.byKey(const Key('toolbar_insert_link_button'));
        expect(linkBtn, findsOneWidget);
        await tester.ensureVisible(linkBtn);
        await tester.pumpAndSettle();
        await tester.tap(linkBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('create_internal_link_dialog')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('internal_link_label_field')),
          'See Theorem 2',
        );
        await tester.pumpAndSettle();

        // Confirm (defaults to Page 2 when invoked from Page 1).
        await tester.tap(find.byKey(const Key('internal_link_confirm_button')));
        await tester.pumpAndSettle();

        final page1 = notebook.pages[0];
        final page2 = notebook.pages[1];
        expect(page1.objects, hasLength(1));
        final link = page1.objects.single as InternalLinkPageObject;
        expect(link.label, 'See Theorem 2');
        expect(link.targetPageId, page2.id);
        expect(link.targetPageIndex, 1);

        // Undo removes the link; Redo restores it.
        final undoBtn = find.byKey(const Key('toolbar_undo_button'));
        await tester.ensureVisible(undoBtn);
        await tester.pumpAndSettle();
        await tester.tap(undoBtn);
        await tester.pumpAndSettle();
        expect(page1.objects, isEmpty);

        final redoBtn = find.byKey(const Key('toolbar_redo_button'));
        await tester.ensureVisible(redoBtn);
        await tester.pumpAndSettle();
        await tester.tap(redoBtn);
        await tester.pumpAndSettle();
        expect(page1.objects, hasLength(1));

        // Back pill is hidden prior to navigation.
        expect(find.byKey(const Key('internal_link_back_pill')), findsNothing);

        // Tapping the link badge jumps from Page 1 to Page 2.
        final linkBadge = find.byKey(ValueKey('internal_link_tap_${link.id}'));
        expect(linkBadge, findsOneWidget);
        await tester.tap(linkBadge);
        await tester.pumpAndSettle();

        expect(notebook.currentPageIndex, 1);
        expect(notebook.canNavigateBack, isTrue);

        // Back pill appears with localized label and returns to Page 1 on tap.
        final backPill = find.byKey(const Key('internal_link_back_pill'));
        expect(backPill, findsOneWidget);
        expect(
          find.descendant(
            of: backPill,
            matching: find.text(l10n.internalLinkBackPillLabel(1)),
          ),
          findsOneWidget,
        );

        await tester.tap(backPill);
        await tester.pumpAndSettle();

        expect(notebook.currentPageIndex, 0);
        expect(notebook.canNavigateBack, isFalse);
        expect(find.byKey(const Key('internal_link_back_pill')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpWithRealIo(tester);
      },
    );

    testWidgets(
      '4. Tapping a broken internal link shows localized error message cleanly without crashing',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_wrapApp(const EditorScreen(), dirs: dirs));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(EditorScreen)),
        )!;
        final canvasView = tester.widget<PageCanvasView>(
          find.byType(PageCanvasView),
        );
        final notebook = canvasView.notebookController;

        const brokenLink = InternalLinkPageObject(
          id: 'broken_link_1',
          x: 200,
          y: 360,
          width: 180,
          height: 36,
          targetPageId: 'non_existent_page_id',
          targetPageIndex: 99,
          label: 'Deleted Section',
        );
        notebook.currentPage.addObjectUndoable(brokenLink);
        await tester.pumpAndSettle();

        final linkBadge = find.byKey(
          const ValueKey('internal_link_tap_broken_link_1'),
        );
        expect(linkBadge, findsOneWidget);
        await tester.tap(linkBadge);
        await tester.pumpAndSettle();

        expect(notebook.currentPageIndex, 0);
        expect(notebook.canNavigateBack, isFalse);
        expect(find.byKey(const Key('internal_link_back_pill')), findsNothing);
        expect(
          find.text(l10n.internalLinkBrokenPageNotFound),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpWithRealIo(tester);
      },
    );
  });
}
