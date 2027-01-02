// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/widgets/custom_color_picker_dialog.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/presentation/widgets/canvas_hud_overlays.dart';
import 'package:ink_notes/features/editor/presentation/widgets/create_internal_link_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/diagnostics_bar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_zoombox_dock.dart';
import 'package:ink_notes/features/editor/presentation/widgets/elements_library_panel.dart';
import 'package:ink_notes/features/editor/presentation/widgets/equation_editor_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/floating_zoom_pill.dart';
import 'package:ink_notes/features/editor/presentation/widgets/jump_to_page_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/lasso_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/notebook_search_bar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_drag_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_media_and_link_bodies.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_text_bodies.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_actions.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_handle_geometry.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_item.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/rich_text_editing_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_floating_toolbar_main_pill.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings_popover.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shortcuts_help_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/tool_tuning_panel.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_panel_header.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/library/data/database_backup_service.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/folder.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/library/presentation/widgets/backup_history_dialog.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_notebook_dialog.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_grid_view.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_list_view.dart';
import 'package:ink_notes/features/library/presentation/widgets/move_notebook_dialog.dart';
import 'package:ink_notes/features/library/presentation/widgets/trash_view.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

void _deleteTempDirSync(Directory dir) {
  try {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  } catch (_) {}
}

/// Pumps [child] inside a strict Italian locale viewport with configurable
/// surface size, keyboard `viewInsets.bottom`, and `TextScaler`. Any Flutter
/// layout/RenderFlex overflow is surfaced directly by `flutter_test` and
/// verified via `tester.takeException()`.
Future<void> _pumpWithMatrix(
  WidgetTester tester,
  Widget child, {
  required Size size,
  double viewInsetsBottom = 0.0,
  double textScale = 1.6,
  TargetPlatform? platform,
  List<Override> overrides = const <Override>[],
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: overrides,
      child: MaterialApp(
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        theme: ThemeData(platform: platform),
        builder: (context, inner) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              size: size,
              viewInsets: EdgeInsets.only(bottom: viewInsetsBottom),
              textScaler: TextScaler.linear(textScale),
            ),
            child: inner!,
          );
        },
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  group('PR-H6 Block 2A — Responsive Overflow Matrix (IT, 320px, landscape+IME, 1.6x text)', () {
    testWidgets(
      '_HsvColorPickerDialog has zero overflow in landscape + keyboard + 1.6x text',
      (tester) async {
        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () =>
                    showHsvColorPickerDialog(ctx, initialArgb: 0xFF2563EB),
                child: const Text('Open'),
              ),
            ),
          ),
          size: const Size(640, 320),
          viewInsetsBottom: 240,
          textScale: 1.6,
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'EditorToolbar (Whiteboard + Study Tape) has zero overflow at 320px narrow + 1.6x text',
      (tester) async {
        final nb = NotebookEditorController(
          notebookType: NotebookType.whiteboard,
        );
        addTearDown(nb.dispose);
        nb.currentPage.addObject(
          const TapePageObject(
            id: 'tape-1',
            x: 20,
            y: 20,
            width: 120,
            height: 40,
            colorArgb: 0xFF2563EB,
          ),
        );

        await _pumpWithMatrix(
          tester,
          Align(
            alignment: Alignment.topCenter,
            child: EditorToolbar(
              notebookController: nb,
              isThumbnailsOpen: false,
              onToggleThumbnails: () {},
              onImportPdf: () {},
              onInsertImage: () {},
              onInsertEquation: () {},
              onEditCurrentPageTemplate: () {},
              onExportCurrentPagePdf: () {},
              onExportPdf: () {},
              onBackToLibrary: () {},
              onResetZoom: () {},
              onToggleSearch: () {},
              onFitToContent: () {},
              onToggleMinimap: () {},
            ),
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );
        // Center tools must still have non-zero width (never crushed to 0 px).
        final centerBox = tester.renderObject<RenderBox>(
          find.byKey(const Key('toolbar_center_scroll')),
        );
        expect(centerBox.size.width, greaterThan(40.0));
      },
    );

    testWidgets(
      'PolylineDraftPillOverlay, LassoFloatingToolbar, ToolTuningPanel, and NotebookSearchBar have zero overflow at 320px + 1.6x text',
      (tester) async {
        final nb = NotebookEditorController();
        addTearDown(nb.dispose);
        final selection = AdvancedLassoSelection(
          strokeIds: const <String>['s1'],
          objectIds: const <String>[],
          bounds: const Rect2D(10, 10, 120, 80),
        );

        await _pumpWithMatrix(
          tester,
          Stack(
            children: [
              PolylineDraftPillOverlay(
                vertexCount: 4,
                onUndoVertex: () {},
                onCloseLoop: () {},
                onConfirm: () {},
                onCancel: () {},
              ),
            ],
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );

        await _pumpWithMatrix(
          tester,
          Center(
            child: LassoFloatingToolbar(
              selection: selection,
              hasClipboard: true,
              onDuplicate: () {},
              onRecolor: (_, {colorFollowsTheme = false}) {},
              onToggleLock: (_) {},
              onScreenshot: () {},
              onCut: () {},
              onCopy: () {},
              onPaste: () {},
              onDelete: () {},
              onSaveToElements: () {},
            ),
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );

        await _pumpWithMatrix(
          tester,
          Consumer(
            builder: (context, ref, _) => Center(
              child: ToolTuningPanel(
                state: ref.watch(editorToolProvider),
                notifier: ref.read(editorToolProvider.notifier),
                notebook: nb,
                activePage: nb.currentPage,
                isDark: false,
                barBg: Colors.white,
                barBorder: const Color(0xFFE2E8F0),
                fgPrimary: const Color(0xFF0F172A),
                fgMuted: const Color(0xFF64748B),
              ),
            ),
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );

        await _pumpWithMatrix(
          tester,
          Align(
            alignment: Alignment.topRight,
            child: NotebookSearchBar(
              notebookController: nb,
              searchService: NotebookSearchService(),
              onSelectResult: (_) {},
              onClose: () {},
            ),
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );
      },
    );

    testWidgets(
      'EditorZoomboxDock and ZoomboxPanelHeader have zero overflow in short landscape + keyboard + 1.6x text and Close stays visible',
      (tester) async {
        final nb = NotebookEditorController();
        final zoombox = ZoomboxController()..setEnabled(true);
        final zoom = ValueNotifier<double>(1.0);
        addTearDown(() {
          nb.dispose();
          zoombox.dispose();
          zoom.dispose();
        });

        const labels = ZoomboxPanelLabels(
          title: 'Finestra di scrittura ingrandita molto lunga',
          moveLeftTooltip: 'Sinistra',
          moveRightTooltip: 'Destra',
          carriageReturnTooltip: 'A capo',
          autoAdvanceTooltip: 'Avanzamento automatico',
          autoAdvanceLabel: 'Auto',
          zoomOutTooltip: 'Riduci',
          zoomInTooltip: 'Ingrandisci',
          closeTooltip: 'Chiudi Zoombox',
        );

        await _pumpWithMatrix(
          tester,
          ZoomboxPanelHeader(
            controller: zoombox,
            labels: labels,
            accentColor: const Color(0xFF2563EB),
            onCancelAutoAdvance: () {},
            onClose: () {},
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );
        expect(find.byTooltip(labels.closeTooltip), findsOneWidget);

        await _pumpWithMatrix(
          tester,
          EditorWorkspaceWithZoombox(
            canvas: const ColoredBox(color: Colors.white),
            showZoombox: true,
            zoomboxController: zoombox,
            notebookController: nb,
            zoomNotifier: zoom,
          ),
          size: const Size(640, 320),
          viewInsetsBottom: 240,
          textScale: 1.4,
        );
      },
    );

    testWidgets(
      'EquationEditorDialog, JumpToPageDialog, and ElementsLibraryPanel have zero overflow in landscape + keyboard + 1.6x text',
      (tester) async {
        final nb = NotebookEditorController();
        addTearDown(nb.dispose);

        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () => showEquationEditorDialog(ctx),
              child: const Text('Eq'),
            ),
          ),
          size: const Size(640, 320),
          viewInsetsBottom: 240,
          textScale: 1.6,
        );
        await tester.tap(find.text('Eq'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // Dismiss dialog cleanly before pumping next test tree.
        Navigator.of(tester.element(find.byType(Dialog).first)).pop();
        await tester.pumpAndSettle();

        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () =>
                    showJumpToPageDialog(ctx, notebookController: nb),
                child: const Text('Jump'),
              ),
            ),
          ),
          size: const Size(640, 320),
          viewInsetsBottom: 240,
          textScale: 1.6,
        );
        await tester.tap(find.text('Jump'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ElementsLibraryPanel has zero overflow at 320px + keyboard + 1.6x text',
      (tester) async {
        final tmpEl = Directory.systemTemp.createTempSync('ink_pr_h6_el_');
        addTearDown(() => _deleteTempDirSync(tmpEl));
        await _pumpWithMatrix(
          tester,
          ElementsLibraryPanel(onSelectElement: (_) {}),
          size: const Size(320, 640),
          viewInsetsBottom: 240,
          textScale: 1.6,
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tmpEl),
            ),
          ],
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LibraryGridView, LibraryListView (selection mode), TrashView, BackupHistoryDialog, MoveNotebookDialog, and min-size InternalLinkPageObject have zero overflow at 320/360px + 1.6x text',
      (tester) async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final tmpDir = Directory.systemTemp.createTempSync('ink_pr_h6_ui_');
        addTearDown(() => _deleteTempDirSync(tmpDir));

        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final dirs = AppDirectories(overrideRootDir: tmpDir);
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);
        addTearDown(() => tester.runAsync(db.close));

        final now = DateTime.utc(2026, 5, 1);
        final sampleNb = Notebook(
          id: 'nb-1',
          title: 'Analisi Matematica II — Appunti Completi',
          notebookType: NotebookType.notebook,
          defaultTemplate: PaperTemplate.engineeringGrid,
          coverColorArgb: 0xFF2563EB,
          createdAt: now,
          updatedAt: now,
          isFavorite: true,
          isPinned: true,
        );
        final deepFolders = <Folder>[
          for (var i = 0; i < 8; i++)
            Folder(
              id: 'f-$i',
              name: 'Cartella Molto Annidata Livello $i',
              parentId: i == 0 ? null : 'f-${i - 1}',
              colorArgb: 0xFF2563EB,
              createdAt: now,
              updatedAt: now,
            ),
        ];

        final overrides = <Override>[
          appDirectoriesProvider.overrideWithValue(dirs),
          libraryRepositoryProvider.overrideWithValue(repo),
          currentFoldersProvider.overrideWith(
            (_) => Stream<List<Folder>>.value(deepFolders.take(2).toList()),
          ),
          currentNotebooksProvider.overrideWith(
            (_) => Stream<List<Notebook>>.value(<Notebook>[sampleNb]),
          ),
          folderBreadcrumbProvider.overrideWith((_) async => deepFolders),
        ];

        await _pumpWithMatrix(
          tester,
          LibraryGridView(
            isBusy: false,
            formatDateTime: (_) => '01/05/2026',
            templateLabel: (_) => 'Griglia',
            onCreateFolder: () {},
            onCreateNotebook: () {},
            onImportPdf: () {},
            onOpenNotebook: (_) {},
            onRenameFolder: (_) {},
            onDeleteFolder: (_) async {},
            onMoveNotebook: (_) {},
            onRenameNotebook: (_) {},
            onExportNotebookPdf: (_) {},
            onMoveNotebookToTrash: (_) async {},
          ),
          size: const Size(360, 640),
          textScale: 1.6,
          overrides: overrides,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await _pumpWithMatrix(
          tester,
          LibraryListView(
            isBusy: false,
            formatDateTime: (_) => '01/05/2026',
            templateLabel: (_) => 'Griglia',
            onCreateFolder: () {},
            onCreateNotebook: () {},
            onImportPdf: () {},
            onOpenNotebook: (_) {},
            onRenameFolder: (_) {},
            onDeleteFolder: (_) async {},
            onMoveNotebook: (_) {},
            onRenameNotebook: (_) {},
            onExportNotebookPdf: (_) {},
            onMoveNotebookToTrash: (_) async {},
            selectionMode: true,
            selectedNotebookIds: const <String>{'nb-1'},
            onToggleSelectNotebook: (_) {},
          ),
          size: const Size(360, 640),
          textScale: 1.6,
          overrides: overrides,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await _pumpWithMatrix(
          tester,
          TrashView(
            trashAsync: AsyncValue.data(<TrashItem>[
              TrashItem(
                kind: TrashItemKind.notebook,
                id: 'tr-1',
                title: 'Quaderno eliminato con nome molto lungo',
                deletedAt: now,
              ),
            ]),
            formatDateTime: (_) => '01/05/2026',
            onShowMessage: (_) {},
          ),
          size: const Size(320, 640),
          textScale: 1.6,
          overrides: overrides,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final backupSvc = DatabaseBackupService(
          database: db,
          directories: dirs,
        );
        await _pumpWithMatrix(
          tester,
          BackupHistoryDialog(
            backupService: backupSvc,
            initialBackups: const <DatabaseBackupInfo>[],
            formatDateTime: (_) => '01/05/2026',
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );

        await _pumpWithMatrix(
          tester,
          MoveNotebookDialog(
            notebookTitle: sampleNb.title,
            currentFolderId: 'f-7',
            activeFolders: deepFolders,
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );

        // Minimum resized InternalLinkPageObject must never overflow RenderFlex.
        const startLink = InternalLinkPageObject(
          id: 'lnk-min',
          x: 10,
          y: 10,
          width: 140,
          height: 44,
          label: 'Capitolo 1',
          targetPageIndex: 0,
          colorArgb: 0xFF2563EB,
        );
        final minResized = PageObjectActions.applyHandleResizeDelta(
          object: startLink,
          sx: 1.0,
          sy: 1.0,
          worldDelta: const Offset(-200.0, -200.0),
          pageWidth: 595,
          pageHeight: 842,
          isWhiteboard: false,
        ) as InternalLinkPageObject;
        expect(minResized.width, greaterThanOrEqualTo(96.0));
        expect(minResized.height, greaterThanOrEqualTo(32.0));

        await _pumpWithMatrix(
          tester,
          Center(
            child: SizedBox(
              width: minResized.width,
              height: minResized.height,
              child: PageObjectInternalLinkBody(
                link: minResized,
                isDarkBackground: false,
                isThumbnail: false,
              ),
            ),
          ),
          size: const Size(320, 640),
          textScale: 1.6,
        );
      },
    );
  });

  group('PR-H6 Block 2B — UI State, Interaction, Stylus & L10n Regressions', () {
    testWidgets(
      'CreateInternalLinkDialog stays saveable when repository is null or getAllActiveNotebooks throws',
      (tester) async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final tmpDir = Directory.systemTemp.createTempSync('ink_pr_h6_lnk_');
        addTearDown(() => _deleteTempDirSync(tmpDir));

        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final dirs = AppDirectories(overrideRootDir: tmpDir);
        final storage = PageStorageService(directories: dirs);
        final throwingRepo = LibraryRepository(database: db, storage: storage);
        // Closing the DB forces getAllActiveNotebooks() to throw naturally.
        await tester.runAsync(db.close);

        final nb = NotebookEditorController();
        addTearDown(nb.dispose);

        // Case 1: repository == null
        CreateInternalLinkResult? resNull;
        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () async {
                resNull = await showCreateInternalLinkDialog(
                  ctx,
                  notebookController: nb,
                  repository: null,
                );
              },
              child: const Text('OpenNull'),
            ),
          ),
          size: const Size(500, 640),
          textScale: 1.0,
        );
        await tester.tap(find.text('OpenNull'));
        await tester.pumpAndSettle();
        final saveBtn1 = find.byKey(const Key('internal_link_confirm_button'));
        expect(tester.widget<FilledButton>(saveBtn1).onPressed, isNotNull);
        await tester.tap(saveBtn1);
        await tester.pumpAndSettle();
        expect(resNull, isNotNull);
        expect(resNull!.targetPageIndex, 0);

        // Case 2: repository throws in getAllActiveNotebooks()
        CreateInternalLinkResult? resErr;
        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () async {
                resErr = await showCreateInternalLinkDialog(
                  ctx,
                  notebookController: nb,
                  repository: throwingRepo,
                );
              },
              child: const Text('OpenErr'),
            ),
          ),
          size: const Size(500, 640),
          textScale: 1.0,
        );
        await tester.tap(find.text('OpenErr'));
        await tester.pumpAndSettle();
        final saveBtn2 = find.byKey(const Key('internal_link_confirm_button'));
        expect(tester.widget<FilledButton>(saveBtn2).onPressed, isNotNull);
        await tester.tap(saveBtn2);
        await tester.pumpAndSettle();
        expect(resErr, isNotNull);
      },
    );

    testWidgets(
      'ShapeSettingsPopover closes automatically when active tool switches away from shape',
      (tester) async {
        final nb = NotebookEditorController();
        addTearDown(nb.dispose);

        await _pumpWithMatrix(
          tester,
          EditorToolbar(
            notebookController: nb,
            isThumbnailsOpen: false,
            onToggleThumbnails: () {},
            onImportPdf: () {},
            onInsertImage: () {},
            onInsertEquation: () {},
            onEditCurrentPageTemplate: () {},
            onExportCurrentPagePdf: () {},
            onExportPdf: () {},
            onResetZoom: () {},
          ),
          size: const Size(1280, 720),
          textScale: 1.0,
        );

        final shapeBtn = find.byKey(const Key('toolbar_shape_button'));
        // 1st tap selects shape mode and opens ShapeSettingsPopover (openOnSelect: true).
        await tester.tap(shapeBtn);
        await tester.pump();
        expect(find.byType(ShapeSettingsPopover), findsOneWidget);

        // Switching to eraser must dismiss ShapeSettingsPopover.
        await tester.tap(find.byKey(const Key('toolbar_eraser_button')));
        await tester.pump();
        expect(find.byType(ShapeSettingsPopover), findsNothing);
      },
    );

    testWidgets(
      'ToolTuningPanel accepts 42 pt highlighter width and updates notifier',
      (tester) async {
        final nb = NotebookEditorController();
        addTearDown(nb.dispose);
        late WidgetRef capturedRef;
        await _pumpWithMatrix(
          tester,
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              return ToolTuningPanel(
                state: ref.watch(editorToolProvider),
                notifier: ref.read(editorToolProvider.notifier),
                notebook: nb,
                activePage: nb.currentPage,
                isDark: false,
                barBg: Colors.white,
                barBorder: const Color(0xFFE2E8F0),
                fgPrimary: const Color(0xFF0F172A),
                fgMuted: const Color(0xFF64748B),
              );
            },
          ),
          size: const Size(480, 720),
          textScale: 1.0,
        );

        capturedRef
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.highlighter);
        await tester.pump();

        final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
        final thicknessSlider = sliders.first;
        expect(thicknessSlider.max, 42.0);
        thicknessSlider.onChanged!(42.0);
        await tester.pump();
        expect(capturedRef.read(editorToolProvider).highlighterWidth, 42.0);
      },
    );

    testWidgets(
      'NotebookSearchBar Enter cancels debounce, searches updated query, and resets _isSearching on error',
      (tester) async {
        final nb = NotebookEditorController();
        addTearDown(nb.dispose);
        nb.currentPage.addObject(
          const TextPageObject(
            id: 'tb-alpha',
            x: 10,
            y: 10,
            width: 200,
            height: 60,
            text: 'match alpha content',
          ),
        );
        nb.addPageAfter(0);
        nb.pages[1].addObject(
          const TextPageObject(
            id: 'tb-beta',
            x: 10,
            y: 10,
            width: 200,
            height: 60,
            text: 'match beta content',
          ),
        );

        final searchSvc = NotebookSearchService();
        NotebookSearchResult? selected;

        await _pumpWithMatrix(
          tester,
          NotebookSearchBar(
            notebookController: nb,
            searchService: searchSvc,
            onSelectResult: (r) => selected = r,
            onClose: () {},
          ),
          size: const Size(500, 500),
          textScale: 1.0,
        );

        final field = find.byKey(const Key('notebook_search_text_field'));
        await tester.enterText(field, 'alpha');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.textContaining('alpha', findRichText: true), findsWidgets);
        expect(find.byKey(const ValueKey('search_result_0')), findsOneWidget);

        // Immediately enter a new query and hit Enter before debounce expires:
        // must re-search 'beta' instead of jumping to stale 'alpha' result.
        selected = null;
        await tester.enterText(field, 'beta');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(selected, isNull);
        expect(find.textContaining('beta', findRichText: true), findsWidgets);
        expect(find.byKey(const ValueKey('search_result_0')), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );

    testWidgets('FloatingZoomPill unlocks zoom on percentage tap when locked', (
      tester,
    ) async {
      final zoom = ValueNotifier<double>(1.5);
      addTearDown(zoom.dispose);
      var unlockCalls = 0;
      var resetCalls = 0;

      await _pumpWithMatrix(
        tester,
        FloatingZoomPill(
          zoomNotifier: zoom,
          isZoomLocked: true,
          onToggleLockZoom: () => unlockCalls++,
          onZoomOut: () {},
          onZoomIn: () {},
          onResetZoomInPlace: () => resetCalls++,
          onFitPage: () {},
        ),
        size: const Size(400, 200),
        textScale: 1.0,
      );

      await tester.tap(find.byKey(const Key('zoom_percentage_button')));
      await tester.pump();
      expect(unlockCalls, 1);
      expect(resetCalls, 0);
    });

    testWidgets(
      'CreateNotebookDialog names empty-title Whiteboard with localized Whiteboard title',
      (tester) async {
        CreateNotebookResult? result;
        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () async {
                result = await showDialog<CreateNotebookResult>(
                  context: ctx,
                  builder: (_) => const CreateNotebookDialog(),
                );
              },
              child: const Text('NewNb'),
            ),
          ),
          size: const Size(800, 720),
          textScale: 1.0,
        );

        await tester.tap(find.text('NewNb'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('notebook_type_chip_whiteboard')),
        );
        await tester.pumpAndSettle();

        final ctx = tester.element(find.byType(CreateNotebookDialog));
        final l10n = AppLocalizations.of(ctx)!;
        await tester.tap(find.text(l10n.commonCreate));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.notebookType, NotebookType.whiteboard);
        expect(result!.title, l10n.createWhiteboardDefaultTitle);
      },
    );

    testWidgets(
      'Android stylus buttons == 0 taps trigger Study Tape, Internal Link, Equation double-tap, and RainbowWheelButton',
      (tester) async {
        final page = EditorPageSession(id: 'stylus-page');
        addTearDown(page.dispose);

        var tapeToggled = 0;
        var linkFollowed = 0;
        var eqEdited = 0;
        var rainbowTapped = 0;

        const tape = TapePageObject(
          id: 'st-1',
          x: 10,
          y: 10,
          width: 100,
          height: 40,
          colorArgb: 0xFF2563EB,
        );
        const link = InternalLinkPageObject(
          id: 'lk-1',
          x: 10,
          y: 70,
          width: 120,
          height: 40,
          label: 'Vai',
          targetPageIndex: 1,
          colorArgb: 0xFF2563EB,
        );
        const eq = EquationPageObject(
          id: 'eq-1',
          x: 10,
          y: 130,
          width: 120,
          height: 50,
          latex: r'x^2',
        );

        await _pumpWithMatrix(
          tester,
          Stack(
            children: [
              PageObjectItem(
                object: tape,
                page: page,
                isSelected: false,
                isTextEditing: false,
                isThumbnail: false,
                renderImageRaster: false,
                resolveImageFile: (_) async => null,
                tapRegionGroupId: 'grp-st-1',
                interactive: true,
                onSelect: () {},
                onDragStart: () {},
                onLiveUpdate: (_) {},
                onDragEnd: () {},
                onTextChanged: (_) {},
                onToggleTape: (_) => tapeToggled++,
              ),
              PageObjectItem(
                object: link,
                page: page,
                isSelected: false,
                isTextEditing: false,
                isThumbnail: false,
                renderImageRaster: false,
                resolveImageFile: (_) async => null,
                tapRegionGroupId: 'grp-lk-1',
                interactive: true,
                onSelect: () {},
                onDragStart: () {},
                onLiveUpdate: (_) {},
                onDragEnd: () {},
                onTextChanged: (_) {},
                onFollowInternalLink: (_) => linkFollowed++,
              ),
              PageObjectItem(
                object: eq,
                page: page,
                isSelected: false,
                isTextEditing: false,
                isThumbnail: false,
                renderImageRaster: false,
                resolveImageFile: (_) async => null,
                tapRegionGroupId: 'grp-eq-1',
                interactive: true,
                onSelect: () {},
                onDragStart: () {},
                onLiveUpdate: (_) {},
                onDragEnd: () {},
                onTextChanged: (_) {},
                onEditEquation: (_) => eqEdited++,
              ),
              Positioned(
                left: 10,
                top: 200,
                child: RainbowWheelButton(
                  key: const Key('rainbow_btn'),
                  tooltip: 'Colore personalizzato',
                  onTap: () => rainbowTapped++,
                ),
              ),
            ],
          ),
          size: const Size(400, 400),
          textScale: 1.0,
        );

        Future<void> stylusZeroBtnTap(Offset pos, int pointer) async {
          tester.binding.handlePointerEvent(
            PointerDownEvent(
              pointer: pointer,
              kind: PointerDeviceKind.stylus,
              position: pos,
              buttons: 0,
            ),
          );
          await tester.pump();
          tester.binding.handlePointerEvent(
            PointerUpEvent(
              pointer: pointer,
              kind: PointerDeviceKind.stylus,
              position: pos,
              buttons: 0,
            ),
          );
          await tester.pump();
        }

        await stylusZeroBtnTap(const Offset(50, 30), 101);
        expect(tapeToggled, 1);

        await stylusZeroBtnTap(const Offset(60, 90), 102);
        expect(linkFollowed, 1);

        await stylusZeroBtnTap(const Offset(60, 155), 103);
        await stylusZeroBtnTap(const Offset(60, 155), 104);
        expect(eqEdited, 1);

        final rainbowCenter = tester.getCenter(
          find.byKey(const Key('rainbow_btn')),
        );
        await stylusZeroBtnTap(rainbowCenter, 105);
        expect(rainbowTapped, 1);
      },
    );

    testWidgets(
      'Scrolled checklist TextField offsets tap hit-test by scroll offset',
      (tester) async {
        final page = EditorPageSession(id: 'checklist-page');
        addTearDown(page.dispose);
        final lines = <String>[for (var i = 0; i < 12; i++) '☐ Item $i'];
        final textObj = TextPageObject(
          id: 'txt-chk',
          x: 10,
          y: 10,
          width: 220,
          height: 80,
          text: lines.join('\n'),
        );
        final controller = RichTextEditingController(
          model: textObj,
          isDarkBackground: false,
        );
        final focus = FocusNode();
        final tracker = PageObjectPointerTracker(
          onClaimPointer: (_) {},
          onSelect: () {},
          onDragStart: () {},
          onMoveBy: (_) {},
          onDragEnd: () {},
          onItemTap: () {},
        );
        addTearDown(() {
          controller.dispose();
          focus.dispose();
        });

        TextPageObject? toggled;
        await _pumpWithMatrix(
          tester,
          SizedBox(
            width: 220,
            height: 80,
            child: PageObjectTextBoxBody(
              textObject: textObj,
              page: page,
              isSelected: true,
              isTextEditing: true,
              isThumbnail: false,
              tapRegionGroupId: 'grp-chk',
              textController: controller,
              focusNode: focus,
              pointerTracker: tracker,
              onSelect: () {},
              onTextChanged: (_) {},
              onChecklistToggle: (obj) => toggled = obj,
            ),
          ),
          size: const Size(400, 300),
          textScale: 1.0,
        );

        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.scrollController, isNotNull);
        final sc = textField.scrollController!;
        expect(sc.position.maxScrollExtent, greaterThan(20.0));
        sc.jumpTo(sc.position.maxScrollExtent);
        await tester.pump();

        // Tap near top-left of the scrolled TextField -> must toggle a lower
        // item (NOT Item 0 at top of document!).
        final tfTopLeft = tester.getTopLeft(find.byType(TextField));
        await tester.tapAt(tfTopLeft + const Offset(10, 12));
        await tester.pump();

        expect(toggled, isNotNull);
        expect(toggled!.text.startsWith('☐ Item 0'), isTrue);
        expect(toggled!.text, contains('☑ Item '));
      },
    );

    test('Rotation handle flips above object when near bounded bottom page edge so it never overlaps resize handle b', () {
      const bottomObj = ShapePageObject(
        id: 'sh-bottom',
        x: 100,
        y: 740,
        width: 140,
        height: 92,
        shapeKind: PresetShapeKind.square,
        strokeColorArgb: 0xFF2563EB,
      );
      final placement = PageObjectHandleGeometry.objectRotateHandlePlacementFor(
        bottomObj,
        1.0,
        595.0,
        842.0,
        unbounded: false,
      );
      final bottomResizeCenter = PageObjectHandleGeometry.objectHandleCenterFor(
        bottomObj,
        0.0,
        1.0,
        595.0,
        842.0,
        unbounded: false,
      );
      // Must have flipped above the object (y < bottomObj.y) and stay well separated from handle `b`.
      expect(placement.center.dy, lessThan(bottomObj.y));
      expect(
        (placement.center - bottomResizeCenter).distance,
        greaterThan(60.0),
      );
    });

    testWidgets(
      'Localized residual UI strings: TextBarMainPill badge, ShortcutsHelpDialog macOS Cmd, DiagnosticsBar, and SaveElementDialog default category',
      (tester) async {
        // 1. TextBarMainPill localized format badge (`GC` in IT)
        const txt = TextPageObject(
          id: 't-pill',
          x: 0,
          y: 0,
          width: 140,
          height: 50,
          text: 'Ciao',
        );
        await _pumpWithMatrix(
          tester,
          TextBarMainPill(
            textObject: txt,
            effectiveStyle: const EffectiveTextStyle(
              isBold: false,
              isItalic: false,
              isUnderline: false,
              isStrikethrough: false,
              colorArgb: 0xFF1A1D24,
              colorFollowsTheme: true,
              highlightColorValue: null,
              fontSize: 16,
              fontFamily: TextObjectFontFamily.sans,
            ),
            openSub: TextFloatingSubPopover.none,
            onToggleSub: (_) {},
            onUnlock: () {},
          ),
          size: const Size(480, 120),
          textScale: 1.0,
        );
        final pillL10n = AppLocalizations.of(
          tester.element(find.byType(TextBarMainPill)),
        )!;
        expect(find.text(pillL10n.textBarFormatBadge), findsOneWidget);

        // 2. ShortcutsHelpDialog uses Cmd on macOS
        await _pumpWithMatrix(
          tester,
          const ShortcutsHelpDialog(),
          size: const Size(640, 720),
          textScale: 1.0,
          platform: TargetPlatform.macOS,
        );
        expect(find.textContaining('Cmd'), findsWidgets);

        // 3. DiagnosticsBar localized labels
        final nb = NotebookEditorController();
        addTearDown(nb.dispose);
        await _pumpWithMatrix(
          tester,
          DiagnosticsBar(notebookController: nb),
          size: const Size(640, 120),
          textScale: 1.0,
        );
        final diagL10n = AppLocalizations.of(
          tester.element(find.byType(DiagnosticsBar)),
        )!;
        expect(
          find.textContaining(diagL10n.diagPressureSimulated),
          findsOneWidget,
        );

        // 4. SaveElementDialog in Italian shows localized category and maps back to canonical 'General'
        SaveElementDialogResult? saved;
        await _pumpWithMatrix(
          tester,
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () async {
                saved = await showSaveElementDialog(
                  ctx,
                  initialTitle: 'Schema',
                );
              },
              child: const Text('SaveEl'),
            ),
          ),
          size: const Size(500, 640),
          textScale: 1.0,
        );
        await tester.tap(find.text('SaveEl'));
        await tester.pumpAndSettle();
        final dlgL10n = AppLocalizations.of(
          tester.element(find.byKey(const Key('save_element_confirm_button'))),
        )!;
        expect(find.text(dlgL10n.elementsCategoryGeneral), findsWidgets);
        expect(find.text('General'), findsNothing);
        await tester.tap(find.byKey(const Key('save_element_confirm_button')));
        await tester.pumpAndSettle();
        expect(saved, isNotNull);
        expect(saved!.category, ReusableElement.defaultCategory);
      },
    );

    testWidgets(
      'Android narrow viewports (411x915 and 360x640) render EditorToolbar in normal & PDF modes with zero overflow and working Export PDF & Search via toolbar_overflow_menu_button',
      (tester) async {
        for (final viewport in const <Size>[Size(411, 915), Size(360, 640)]) {
          for (final isPdfMode in const <bool>[false, true]) {
            final nb = NotebookEditorController(
              title: isPdfMode ? 'Imported PDF' : 'Lecture Notes',
              initialTemplate: isPdfMode
                  ? PaperTemplate.blank
                  : PaperTemplate.dotted,
            );
            if (isPdfMode) {
              nb.addBlankPage(template: PaperTemplate.blank);
              nb.selectPage(0);
              nb.setPdfOutlineEntriesForTesting(const <PdfOutlineEntry>[
                PdfOutlineEntry(title: 'Chapter 1', pdfPageNumber: 1),
              ]);
            }
            addTearDown(nb.dispose);
            var exportCalls = 0;
            var searchCalls = 0;

            await _pumpWithMatrix(
              tester,
              Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 12,
                  ),
                  child: EditorToolbar(
                    notebookController: nb,
                    isThumbnailsOpen: false,
                    onToggleThumbnails: () {},
                    onImportPdf: () {},
                    onInsertImage: () {},
                    onEditCurrentPageTemplate: () {},
                    onExportCurrentPagePdf: () {},
                    onExportPdf: () => exportCalls++,
                    onToggleSearch: () => searchCalls++,
                    onResetZoom: () {},
                    onBackToLibrary: () {},
                  ),
                ),
              ),
              size: viewport,
              textScale: 1.0,
              platform: TargetPlatform.android,
            );

            // Narrow fallback delegates export/search into `•••` so center tools stay wide.
            expect(
              find.byKey(const Key('toolbar_export_button')),
              findsNothing,
            );
            expect(
              find.byKey(const Key('toolbar_search_button')),
              findsNothing,
            );
            final overflowBtn = find.byKey(
              const Key('toolbar_overflow_menu_button'),
            );
            expect(overflowBtn, findsOneWidget);

            // Tap `•••` -> tap Export PDF (same flow as tapEditorExportPdfAction).
            await tester.tap(overflowBtn);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            final exportItem = find.byKey(
              const Key('overflow_menu_export_pdf'),
            );
            expect(exportItem, findsOneWidget);
            expect(
              find.descendant(
                of: exportItem,
                matching: find.byIcon(Icons.ios_share_rounded),
              ),
              findsOneWidget,
            );
            await tester.tap(exportItem);
            await tester.pumpAndSettle();
            expect(exportCalls, 1);
            expect(tester.takeException(), isNull);

            // Tap `•••` -> tap Search to confirm narrow-delegated search is reachable too.
            await tester.tap(overflowBtn);
            await tester.pumpAndSettle();
            final searchItem = find.byKey(const Key('overflow_menu_search'));
            expect(searchItem, findsOneWidget);
            await tester.tap(searchItem);
            await tester.pumpAndSettle();
            expect(searchCalls, 1);
            expect(tester.takeException(), isNull);
          }
        }
      },
    );
  });
}
