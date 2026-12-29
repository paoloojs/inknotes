// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/widgets/custom_color_picker_dialog.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/create_internal_link_dialog.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_document_actions.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/rich_text_editing_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_overlay.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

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

Widget _wrapApp(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(body: child),
);

final class _FakeFilePickerPlatform extends FilePickerPlatform {
  int saveFileCalls = 0;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    void Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saveFileCalls++;
    return null;
  }
}

void main() {
  group('PR-H2.4 Widget Hardening — StickyNote, Handles, Zoombox, Async UI & Read-Only', () {
    testWidgets(
      'StickyNotePageObject Undo with multi-char selection [2..10] clamps safely without RangeError',
      (tester) async {
        final page = EditorPageSession(id: 'sticky-undo');
        addTearDown(page.dispose);
        const sticky = StickyNotePageObject(
          id: 'sn-1',
          x: 40,
          y: 40,
          width: 180,
          height: 150,
          text: 'Hello World!',
        );
        page.addObject(sticky);

        await tester.pumpWidget(
          _wrapApp(
            SizedBox(
              width: 595,
              height: 842,
              child: PageObjectsLayer(
                page: page,
                selectedObjectId: 'sn-1',
                interactive: true,
                resolveImageFile: (_) async => null,
                onSelectObject: (_) {},
                onUpdateObject: page.updateObjectUndoable,
                onDeleteObject: page.removeObjectUndoable,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('obj_sn-1')));
        await tester.pumpAndSettle();

        final tfFinder = find.byType(TextField);
        expect(tfFinder, findsOneWidget);
        final ctrl = tester.widget<TextField>(tfFinder).controller!;
        ctrl.selection = const TextSelection(baseOffset: 2, extentOffset: 10);
        await tester.pump();

        page.updateObject(sticky.copyWith(text: 'Hi!'));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(ctrl.text, 'Hi!');
        expect(ctrl.selection.baseOffset, lessThanOrEqualTo(3));
        expect(ctrl.selection.extentOffset, lessThanOrEqualTo(3));
      },
    );

    testWidgets(
      'side handle dragged below hitSize + 36 stays mounted mid-drag and Layer dispose resets isTransforming',
      (tester) async {
        final page = EditorPageSession(id: 'handle-drag');
        addTearDown(page.dispose);
        const shape = ShapePageObject(
          id: 'sh-1',
          x: 100,
          y: 100,
          width: 160,
          height: 120,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
        );
        page.addObject(shape);
        final registry = ActiveTextEditingRegistry();
        addTearDown(registry.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SizedBox(
              width: 595,
              height: 842,
              child: PageObjectsLayer(
                page: page,
                selectedObjectId: 'sh-1',
                interactive: true,
                activeTextBindingNotifier: registry,
                resolveImageFile: (_) async => null,
                onSelectObject: (_) {},
                onUpdateObject: page.updateObjectUndoable,
                onLiveUpdateObject: page.updateObject,
                onCommitObjectTransform: (b, a) =>
                    page.commitObjectUpdateUndoable(before: b, after: a),
                onDeleteObject: page.removeObjectUndoable,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rightHandle = find.byKey(
          const ValueKey('hit_resize_handle_r_sh-1'),
        );
        expect(rightHandle, findsOneWidget);

        final gesture = await tester.startGesture(
          tester.getCenter(rightHandle),
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pump();

        await gesture.moveBy(const Offset(-110, 0));
        await tester.pump();
        expect(page.objectById('sh-1')!.width, lessThan(80.0));
        expect(registry.isTransforming.value, isTrue);
        expect(rightHandle, findsOneWidget);

        await tester.pumpWidget(_wrapApp(const SizedBox.shrink()));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(registry.isTransforming.value, isFalse);

        await gesture.up();
      },
    );

    testWidgets(
      'ZoomboxOverlay disabled mid-drag clears drag state and accepts subsequent drags',
      (tester) async {
        final zb = ZoomboxController(pageSize: const Size(595, 842));
        addTearDown(zb.dispose);
        zb.setEnabled(true);
        final claimed = <int>[];

        await tester.pumpWidget(
          _wrapApp(
            SizedBox(
              width: 595,
              height: 842,
              child: ZoomboxOverlay(
                controller: zb,
                pageSize: const Size(595, 842),
                onClaimPointer: claimed.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dragHandle = find.byKey(const Key('zoombox_overlay_drag_handle'));
        expect(dragHandle, findsOneWidget);

        final g1 = await tester.startGesture(
          tester.getCenter(dragHandle),
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pump();
        await g1.moveBy(const Offset(20, 10));
        await tester.pump();

        zb.setEnabled(false);
        await tester.pump();
        expect(dragHandle, findsNothing);

        zb.setEnabled(true);
        await tester.pump();
        final beforeRect = zb.targetRect;
        final g2 = await tester.startGesture(
          tester.getCenter(dragHandle),
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await tester.pump();
        await g2.moveBy(const Offset(30, 15));
        await tester.pump();
        await g2.up();
        await tester.pump();

        expect(zb.targetRect.left, greaterThan(beforeRect.left));
        await g1.up();
      },
    );

    testWidgets(
      'CreateInternalLinkDialog A -> B -> A race with late B response never saves B pageId as current notebook',
      (tester) async {
        late Directory tempDir;
        late LocalDatabase db;
        late LibraryRepository repo;
        late String nbAId;
        late String nbBId;
        late String aPageId;
        late String bPageId;
        final actualGate = Completer<void>();
        final requestedB = Completer<void>();
        late NotebookEditorController nbCtrl;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('ink_pr_h2_lnk_');
          final dirs = AppDirectories(overrideRootDir: tempDir);
          final storage = PageStorageService(directories: dirs);
          final targetHolder = <String>[''];
          final dynInterceptor = _DynamicDelayedPagesInterceptor(
            targetNotebookId: () => targetHolder[0],
            gate: actualGate,
            onRequested: () {
              if (!requestedB.isCompleted) requestedB.complete();
            },
          );
          db = LocalDatabase.forTesting(
            NativeDatabase.memory().interceptWith(dynInterceptor),
          );
          repo = LibraryRepository(database: db, storage: storage);
          final nbA = await repo.createNotebook(title: 'Notebook A');
          final nbB = await repo.createNotebook(title: 'Notebook B');
          nbAId = nbA.id;
          nbBId = nbB.id;
          bPageId = (await repo.getActivePages(nbBId)).first.id;

          nbCtrl = NotebookEditorController(
            notebookId: nbAId,
            repository: repo,
          );
          await nbCtrl.loadPersistedNotebook();
          aPageId = nbCtrl.pages.first.id;

          targetHolder[0] = nbBId;
          dynInterceptor.active = true;
        });

        addTearDown(() async {
          nbCtrl.dispose();
          await tester.runAsync(() async {
            await db.close();
            await _deleteDirSafely(tempDir);
          });
        });

        CreateInternalLinkResult? dialogResult;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  dialogResult = await showCreateInternalLinkDialog(
                    context,
                    notebookController: nbCtrl,
                    repository: repo,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('internal_link_notebook_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Notebook B').last);
        await tester.pump();
        await tester.runAsync(() => requestedB.future);
        await tester.pump(const Duration(milliseconds: 20));

        // Switch back B -> A while CircularProgressIndicator is spinning (do NOT pumpAndSettle!).
        await tester.tap(
          find.byKey(const Key('internal_link_notebook_dropdown')),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Current notebook').last);
        await tester.pump(const Duration(milliseconds: 300));

        actualGate.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('internal_link_confirm_button')));
        await tester.pumpAndSettle();

        expect(dialogResult, isNotNull);
        expect(dialogResult!.targetNotebookId, isNull);
        expect(dialogResult!.targetPageId, aPageId);
        expect(dialogResult!.targetPageId, isNot(bPageId));
      },
    );

    testWidgets(
      'Read-Only Mode disables and blocks clearPage, deletePage, + Page, and Text tool selection',
      (tester) async {
        late Directory tempDir;
        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('ink_pr_h2_ro_');
        });
        addTearDown(() => tester.runAsync(() => _deleteDirSafely(tempDir)));
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir),
            ),
          ],
        );
        addTearDown(container.dispose);

        final nb = NotebookEditorController();
        nb.addBlankPage();
        nb.selectPage(0);
        addTearDown(nb.dispose);

        container.read(editorToolProvider.notifier).setReadOnlyMode(true);
        final modeBefore = container.read(editorToolProvider).activeMode;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: _wrapApp(
              SizedBox(
                width: 1200,
                child: EditorToolbar(
                  notebookController: nb,
                  isThumbnailsOpen: false,
                  onToggleThumbnails: () {},
                  onImportPdf: () {},
                  onInsertImage: () {},
                  onEditCurrentPageTemplate: () {},
                  onExportCurrentPagePdf: () {},
                  onResetZoom: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toolbar_add_page_button')));
        await tester.pump();
        expect(nb.pageCount, 2);

        await tester.tap(find.byKey(const Key('toolbar_text_button')));
        await tester.pump();
        expect(container.read(editorToolProvider).activeMode, modeBefore);
        expect(
          container.read(editorToolProvider).activeMode,
          isNot(EditorActiveMode.textBox),
        );

        await tester.tap(find.byKey(const Key('toolbar_overflow_menu_button')));
        await tester.pumpAndSettle();

        final clearItem = tester.widget<PopupMenuItem<Object?>>(
          find.byKey(const Key('overflow_menu_clear_page')),
        );
        final deleteItem = tester.widget<PopupMenuItem<Object?>>(
          find.byKey(const Key('overflow_menu_delete_page')),
        );
        expect(clearItem.enabled, isFalse);
        expect(deleteItem.enabled, isFalse);
      },
    );

    testWidgets(
      'ShapeFloatingToolbar color picker and EditorDocumentActions PDF export closed during await do not crash or invoke saveFile',
      (tester) async {
        const shape = ShapePageObject(
          id: 'sh-cp',
          x: 20,
          y: 20,
          width: 100,
          height: 80,
          shapeKind: PresetShapeKind.square,
          strokeColorArgb: 0xFF1A1D24,
        );
        var updates = 0;
        final showToolbar = ValueNotifier<bool>(true);
        addTearDown(showToolbar.dispose);

        await tester.pumpWidget(
          _wrapApp(
            ValueListenableBuilder<bool>(
              valueListenable: showToolbar,
              builder: (_, visible, _) => visible
                  ? ShapeFloatingToolbar(
                      shape: shape,
                      onUpdate: (_) => updates++,
                      onDuplicate: () {},
                      onDelete: () {},
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_color_sh-cp')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(RainbowWheelButton));
        await tester.pumpAndSettle();

        showToolbar.value = false;
        await tester.pump();

        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(updates, 0);

        // Part B: EditorDocumentActions PDF export closed while ExportPdfDialog is open ->
        // after unmount, confirming dialog must NOT invoke FilePicker.saveFile or touch ref!
        final fakePicker = _FakeFilePickerPlatform();
        final prevPicker = FilePickerPlatform.instance;
        FilePickerPlatform.instance = fakePicker;
        addTearDown(() => FilePickerPlatform.instance = prevPicker);

        final nb = NotebookEditorController();
        addTearDown(nb.dispose);

        final container = ProviderContainer();
        addTearDown(container.dispose);

        late EditorDocumentActions actions;
        final selectedObj = ValueNotifier<String?>(null);
        addTearDown(selectedObj.dispose);
        var hostMounted = true;
        final showHost = ValueNotifier<bool>(true);
        addTearDown(showHost.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: _wrapApp(
              ValueListenableBuilder<bool>(
                valueListenable: showHost,
                builder: (_, visible, _) => visible
                    ? Consumer(
                        builder: (context, ref, _) {
                          actions = EditorDocumentActions(
                            getContext: () => context,
                            isMounted: () => hostMounted && context.mounted,
                            notebookController: nb,
                            ref: ref,
                            selectedObjectId: selectedObj,
                            isReadOnly: () => false,
                            computeVisiblePageCenter: (_) =>
                                const Offset(200, 200),
                            onResetViewport: () {},
                            showMessage: (_) {},
                          );
                          return const SizedBox(width: 40, height: 40);
                        },
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final exportFuture = actions.handleExportPdf();
        await tester.pumpAndSettle();

        // Unmount the editor host while ExportPdfDialog is still open!
        hostMounted = false;
        showHost.value = false;
        await tester.pump();

        // Confirm dialog -> must abort cleanly with 0 FilePicker.saveFile calls and 0 exceptions!
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        await exportFuture;

        expect(tester.takeException(), isNull);
        expect(fakePicker.saveFileCalls, 0);
      },
    );
  });
}

final class _DynamicDelayedPagesInterceptor extends drift.QueryInterceptor {
  _DynamicDelayedPagesInterceptor({
    required this.targetNotebookId,
    required this.gate,
    required this.onRequested,
  });

  final String Function() targetNotebookId;
  final Completer<void> gate;
  final VoidCallback onRequested;
  bool active = false;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final target = targetNotebookId();
    if (active &&
        target.isNotEmpty &&
        statement.contains('pages') &&
        args.contains(target)) {
      onRequested();
      await gate.future;
    }
    return super.runSelect(executor, statement, args);
  }
}
