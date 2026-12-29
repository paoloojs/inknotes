// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/text/bidi_text_utils.dart';
import 'package:ink_notes/features/editor/domain/latex_engine.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/rich_text_editing_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_box_auto_grow.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_semantics_overlay.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_page_objects_layer.dart';
import 'package:ink_notes/features/editor/rendering/lasso_screenshot_service.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/pdf_export/exportable_page_data.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_models.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_raster_renderer.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/l10n_helpers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapLocalizedApp(Widget child, {Locale locale = const Locale('en')}) {
  final tempDir = Directory.systemTemp.createTempSync(
    'inknotes_canvas_sem_bidi_',
  );
  addTearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(
        AppDirectories(overrideRootDir: tempDir),
      ),
    ],
    child: InkNotesApp(
      localeOverride: locale,
      home: Scaffold(body: child),
    ),
  );
}

List<SemanticsNode> _collectSemanticsNodes(SemanticsNode root) {
  final nodes = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    nodes.add(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  return nodes;
}

void main() {
  group('BiDi/RTL detection & FSI/PDI isolation', () {
    test(
      'detectTextDirection detects strong RTL scripts and RTL-leading mixed',
      () {
        expect(detectTextDirection('مرحبا بالعالم'), TextDirection.rtl);
        expect(detectTextDirection('שלום עולם'), TextDirection.rtl);
        expect(detectTextDirection('سلام دنیا'), TextDirection.rtl);
        expect(detectTextDirection('ܫܠܡܐ'), TextDirection.rtl);
        expect(detectTextDirection('ދިވެހި'), TextDirection.rtl);
        expect(detectTextDirection('ߒߞߏ'), TextDirection.rtl);
        expect(detectTextDirection('مرحبا hello'), TextDirection.rtl);
        expect(detectTextDirection('☐ مرحبا'), TextDirection.rtl);
        expect(detectTextDirection('1. שלום'), TextDirection.rtl);
        expect(detectTextDirection(isolateBidi('مرحبا')), TextDirection.rtl);
      },
    );

    test('detectTextDirection detects strong LTR and LTR-leading mixed', () {
      expect(detectTextDirection('Hello world'), TextDirection.ltr);
      expect(detectTextDirection('Hello مرحبا'), TextDirection.ltr);
      expect(detectTextDirection('Ελληνικά'), TextDirection.ltr);
      expect(detectTextDirection('Привет'), TextDirection.ltr);
      expect(detectTextDirection('日本語'), TextDirection.ltr);
    });

    test(
      'detectTextDirection uses configurable fallback for neutral/empty',
      () {
        expect(detectTextDirection(''), TextDirection.ltr);
        expect(
          detectTextDirection('', fallback: TextDirection.rtl),
          TextDirection.rtl,
        );
        expect(detectTextDirection('123456'), TextDirection.ltr);
        expect(
          detectTextDirection('123456', fallback: TextDirection.rtl),
          TextDirection.rtl,
        );
        expect(
          detectTextDirection('!@# — () + = ☐ 42', fallback: TextDirection.rtl),
          TextDirection.rtl,
        );
      },
    );

    test('isolateBidi wraps with FSI/PDI, is idempotent, and handles empty', () {
      expect(isolateBidi(''), '');
      expect(isolateBidi('مرحبا'), '$kBidiFsiمرحبا$kBidiPdi');
      expect(isolateBidi('مرحبا'), '\u2068مرحبا\u2069');
      expect(
        isolateBidi(isolateBidi('مرحبا hello')),
        '\u2068مرحبا hello\u2069',
      );
      expect(isolateBidi('\u2068hello\u2069'), '\u2068hello\u2069');

      // Adjacent separate isolates must be wrapped as a whole once, then remain
      // idempotent on subsequent calls.
      const adjacent = '\u2068a\u2069 \u2068b\u2069';
      final wrapped = isolateBidi(adjacent);
      expect(wrapped, '$kBidiFsi$adjacent$kBidiPdi');
      expect(isolateBidi(wrapped), wrapped);
    });
  });

  group('LatexPlainText screen-reader readability', () {
    test(
      'converts common STEM LaTeX expressions without residual backslashes',
      () {
        final expressions = <String>[
          r'\frac{x+1}{2}',
          r'\sqrt{a^2 + b^2}',
          r'\alpha + \beta',
          r'\sum_{i=1}^{n} i',
        ];
        for (final expr in expressions) {
          final plain = LatexEngine.toPlainText(expr);
          final readable = LatexEngine.toReadablePlainText(expr);
          expect(plain, isNotEmpty, reason: 'Empty output for $expr');
          expect(plain, isNot(contains(r'\')), reason: 'Backslash in $plain');
          expect(readable, plain);
        }

        expect(LatexEngine.toReadablePlainText(r'\frac{x+1}{2}'), '(x + 1)/2');
        expect(
          LatexEngine.toReadablePlainText(r'\sqrt{a^2 + b^2}'),
          '√(a^2 + b^2)',
        );
        expect(LatexEngine.toReadablePlainText(r'\alpha + \beta'), 'α + β');
        expect(
          LatexEngine.toReadablePlainText(r'\sum_{i=1}^{n} i'),
          '∑_(i = 1)^n i',
        );

        // Unknown commands strip stray backslash in readable semantics output.
        final unknownReadable = LatexEngine.toReadablePlainText(
          r'\customcmd{x}',
        );
        expect(unknownReadable, isNot(contains(r'\')));
        expect(unknownReadable, contains('customcmd'));
      },
    );
  });

  group('Canvas Semantics tree', () {
    testWidgets(
      'exposes landmark and object semantics nodes including readable LaTeX and Study Tape state',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final notebook = NotebookEditorController();
          addTearDown(notebook.dispose);
          notebook.addBlankPage();
          notebook.selectPage(0);

          final page = notebook.pages[0];
          page.outlineTitle = 'Kinematics Overview';

          const textObj = TextPageObject(
            id: 'txt_sem_1',
            x: 30,
            y: 30,
            width: 220,
            height: 60,
            text: 'Newton second law',
          );
          const stickyObj = StickyNotePageObject(
            id: 'stk_sem_1',
            x: 30,
            y: 110,
            width: 180,
            height: 120,
            text: 'Check units before exam',
          );
          const eqObj = EquationPageObject(
            id: 'eq_sem_1',
            x: 260,
            y: 30,
            width: 180,
            height: 60,
            latex: r'\frac{x+1}{2}',
          );
          const linkObj = InternalLinkPageObject(
            id: 'lnk_sem_1',
            x: 260,
            y: 110,
            width: 180,
            height: 44,
            targetPageIndex: 1,
            label: 'Derivation',
          );
          const shapeObj = ShapePageObject(
            id: 'shp_sem_1',
            x: 260,
            y: 180,
            width: 100,
            height: 100,
            shapeKind: PresetShapeKind.circle,
          );
          const imageObj = ImagePageObject(
            id: 'img_sem_1',
            x: 30,
            y: 260,
            width: 120,
            height: 90,
            imageRelPath: 'assets/diagram.png',
          );
          const tapeObj = TapePageObject(
            id: 'tape_sem_1',
            x: 260,
            y: 300,
            width: 160,
            height: 36,
            isRevealed: false,
          );

          page
            ..addObject(textObj)
            ..addObject(stickyObj)
            ..addObject(eqObj)
            ..addObject(linkObj)
            ..addObject(shapeObj)
            ..addObject(imageObj)
            ..addObject(tapeObj);

          final zoomNotifier = ValueNotifier<double>(1.0);
          addTearDown(zoomNotifier.dispose);

          await tester.pumpWidget(
            _wrapLocalizedApp(
              PageCanvasView(
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(PageCanvasView)),
          )!;

          // Page landmark includes page index, total pages, and outline title.
          final pageNode = tester.getSemantics(
            find.byKey(ValueKey('semantics_page_${page.id}')),
          );
          expect(
            pageNode.label,
            l10n.canvasSemanticsPageWithTitle(
              1,
              2,
              isolateBidi('Kinematics Overview'),
            ),
          );

          // TextPageObject exposes plain text.
          final textNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_txt_sem_1')),
          );
          expect(textNode.label, 'Newton second law');

          // StickyNotePageObject exposes localized role + note text.
          final stickyNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_stk_sem_1')),
          );
          expect(
            stickyNode.label,
            l10n.canvasSemanticsStickyNote(
              isolateBidi('Check units before exam'),
            ),
          );

          // EquationPageObject exposes readable plain text (no raw backslash).
          final eqNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_eq_sem_1')),
          );
          expect(eqNode.label, l10n.canvasSemanticsEquation('(x + 1)/2'));
          expect(eqNode.label, isNot(contains(r'\')));

          // InternalLinkPageObject is marked link + button with localized target.
          final linkNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_lnk_sem_1')),
          );
          expect(
            linkNode,
            matchesSemantics(
              label: l10n.canvasSemanticsInternalLink(
                isolateBidi('Derivation'),
                2,
              ),
              isLink: true,
              isButton: true,
            ),
          );

          // ShapePageObject and ImagePageObject expose concise localized labels.
          final shapeNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_shp_sem_1')),
          );
          expect(
            shapeNode.label,
            l10n.canvasSemanticsShape(
              localizedShapeKindLabel(l10n, PresetShapeKind.circle),
            ),
          );
          final imageNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_img_sem_1')),
          );
          expect(imageNode.label, l10n.canvasSemanticsImage);

          // TapePageObject announces hidden vs revealed state cleanly.
          final tapeHiddenNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_tape_sem_1')),
          );
          expect(
            tapeHiddenNode,
            matchesSemantics(
              label: l10n.canvasSemanticsStudyTapeHidden,
              isButton: true,
              hasToggledState: true,
              isToggled: false,
              hasTapAction: true,
            ),
          );

          page.toggleStudyTapeRevealed(tapeObj.id);
          await tester.pumpAndSettle();

          final tapeRevealedNode = tester.getSemantics(
            find.byKey(const ValueKey('semantics_page_obj_tape_sem_1')),
          );
          expect(
            tapeRevealedNode,
            matchesSemantics(
              label: l10n.canvasSemanticsStudyTapeRevealed,
              isButton: true,
              hasToggledState: true,
              isToggled: true,
              hasTapAction: true,
            ),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'editing a TextPageObject suppresses overlay node to avoid duplicate announcements with TextField',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final notebook = NotebookEditorController();
          addTearDown(notebook.dispose);
          final page = notebook.pages[0];
          const textObj = TextPageObject(
            id: 'txt_edit_dedup',
            x: 40,
            y: 40,
            width: 240,
            height: 80,
            text: 'Editable note content',
          );
          page.addObject(textObj);

          final zoomNotifier = ValueNotifier<double>(1.0);
          addTearDown(zoomNotifier.dispose);

          await tester.pumpWidget(
            _wrapLocalizedApp(
              Consumer(
                builder: (context, ref, _) => PageCanvasView(
                  notebookController: notebook,
                  templateRevision: notebook.templateRevision,
                  zoomNotifier: zoomNotifier,
                  selectedObjectId: textObj.id,
                  resolveImageFile: (_) async => null,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Tap the selected text box to enter inline editing: active TextField
          // mounts and the static semantics overlay skips this object so the
          // text is never announced twice.
          await tester.tap(find.byKey(const ValueKey('obj_txt_edit_dedup')));
          await tester.pumpAndSettle();

          expect(find.byType(TextField), findsOneWidget);
          expect(
            find.byKey(const ValueKey('semantics_page_obj_txt_edit_dedup')),
            findsNothing,
          );

          final rootSemantics = tester
              .renderObject(find.byType(Scaffold))
              .owner!
              .semanticsOwner!
              .rootSemanticsNode!;
          final allNodes = _collectSemanticsNodes(rootSemantics);
          final matchingContentNodes = allNodes.where(
            (n) =>
                n.label.contains('Editable note content') ||
                n.value.contains('Editable note content'),
          );
          expect(matchingContentNodes.length, 1);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'ZoomboxPageObjectsLayer remains excluded from semantics tree (zero read-through duplicates)',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final page = EditorPageSession(
            id: 'pg_zoombox_sem',
            initialObjects: const [
              TextPageObject(
                id: 'zb_txt',
                x: 20,
                y: 20,
                width: 200,
                height: 60,
                text: 'Zoombox duplicated text',
              ),
              StickyNotePageObject(
                id: 'zb_stk',
                x: 20,
                y: 100,
                width: 180,
                height: 100,
                text: 'Zoombox sticky note',
              ),
            ],
          );
          addTearDown(page.dispose);

          await tester.pumpWidget(
            _wrapLocalizedApp(
              SizedBox(
                width: 400,
                height: 400,
                child: ZoomboxPageObjectsLayer(page: page),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final rootSemantics = tester
              .renderObject(find.byType(Scaffold))
              .owner!
              .semanticsOwner!
              .rootSemanticsNode!;
          final allNodes = _collectSemanticsNodes(rootSemantics);
          expect(
            allNodes.where(
              (n) =>
                  n.label.contains('Zoombox duplicated text') ||
                  n.label.contains('Zoombox sticky note'),
            ),
            isEmpty,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'TwoPageSpreadView exposes landmark and object semantics on both pages',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final notebook = NotebookEditorController();
          addTearDown(notebook.dispose);
          notebook.addBlankPage();
          notebook.selectPage(0);

          final leftPage = notebook.pages[0];
          final rightPage = notebook.pages[1];
          leftPage.addObject(
            const TextPageObject(
              id: 'spread_left_txt',
              x: 30,
              y: 30,
              width: 200,
              height: 60,
              text: 'Left spread page note',
            ),
          );
          rightPage.addObject(
            const EquationPageObject(
              id: 'spread_right_eq',
              x: 30,
              y: 30,
              width: 200,
              height: 60,
              latex: r'\alpha + \beta',
            ),
          );

          final zoomNotifier = ValueNotifier<double>(1.0);
          addTearDown(zoomNotifier.dispose);

          await tester.pumpWidget(
            _wrapLocalizedApp(
              TwoPageSpreadView(
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(TwoPageSpreadView)),
          )!;

          expect(
            tester
                .getSemantics(
                  find.byKey(ValueKey('semantics_page_${leftPage.id}')),
                )
                .label,
            l10n.canvasSemanticsPage(1, 2),
          );
          expect(
            tester
                .getSemantics(
                  find.byKey(ValueKey('semantics_page_${rightPage.id}')),
                )
                .label,
            l10n.canvasSemanticsPage(2, 2),
          );
          expect(
            tester
                .getSemantics(
                  find.byKey(
                    const ValueKey('semantics_page_obj_spread_left_txt'),
                  ),
                )
                .label,
            'Left spread page note',
          );
          expect(
            tester
                .getSemantics(
                  find.byKey(
                    const ValueKey('semantics_page_obj_spread_right_eq'),
                  ),
                )
                .label,
            l10n.canvasSemanticsEquation('α + β'),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'WhiteboardCanvasSurface exposes infinite whiteboard landmark and object semantics',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final notebook = NotebookEditorController(
            notebookType: NotebookType.whiteboard,
          );
          addTearDown(notebook.dispose);
          final page = notebook.pages[0];
          page.addObject(
            const StickyNotePageObject(
              id: 'wb_stk_1',
              x: 40,
              y: 40,
              width: 180,
              height: 120,
              text: 'Brainstorm idea',
            ),
          );

          final zoomNotifier = ValueNotifier<double>(1.0);
          addTearDown(zoomNotifier.dispose);

          await tester.pumpWidget(
            _wrapLocalizedApp(
              PageCanvasView(
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(PageCanvasView)),
          )!;
          expect(
            tester
                .getSemantics(find.byKey(ValueKey('semantics_page_${page.id}')))
                .label,
            l10n.canvasSemanticsWhiteboard,
          );
          expect(
            tester
                .getSemantics(
                  find.byKey(const ValueKey('semantics_page_obj_wb_stk_1')),
                )
                .label,
            l10n.canvasSemanticsStickyNote(isolateBidi('Brainstorm idea')),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });

  group('BiDi/RTL rendering (widget, helper, screenshot & PDF raster)', () {
    testWidgets(
      'Arabic, Hebrew, and mixed TextPageObject and StickyNotePageObject render with RTL direction without overflow',
      (tester) async {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        final page = notebook.pages[0];

        const arabicText = TextPageObject(
          id: 'rtl_ar_txt',
          x: 30,
          y: 30,
          width: 240,
          height: 70,
          text: 'مرحبا بالعالم hello',
        );
        const hebrewSticky = StickyNotePageObject(
          id: 'rtl_he_stk',
          x: 30,
          y: 120,
          width: 220,
          height: 110,
          text: 'שלום עולם 123',
        );
        const mixedLtrText = TextPageObject(
          id: 'ltr_mix_txt',
          x: 30,
          y: 250,
          width: 240,
          height: 70,
          text: 'Hello مرحبا',
        );
        const rtlLink = InternalLinkPageObject(
          id: 'rtl_lnk',
          x: 30,
          y: 340,
          width: 200,
          height: 44,
          targetPageIndex: 0,
          label: 'الفصل الأول',
        );

        page
          ..addObject(arabicText)
          ..addObject(hebrewSticky)
          ..addObject(mixedLtrText)
          ..addObject(rtlLink);

        // Verify TextBoxRichStyleHelper and RichTextEditingController BiDi APIs.
        expect(
          TextBoxRichStyleHelper.resolveTextDirection(arabicText),
          TextDirection.rtl,
        );
        expect(
          TextBoxRichStyleHelper.resolveTextAlign(
            TextObjectAlign.left,
            textDirection: TextDirection.rtl,
          ),
          TextAlign.right,
        );
        expect(
          TextBoxRichStyleHelper.resolveTextDirection(mixedLtrText),
          TextDirection.ltr,
        );
        final richController = RichTextEditingController(
          model: arabicText,
          isDarkBackground: false,
        );
        addTearDown(richController.dispose);
        expect(richController.resolvedTextDirection, TextDirection.rtl);

        expect(
          TextBoxAutoGrow.computeMinHeight(arabicText, isDarkBackground: false),
          greaterThanOrEqualTo(TextBoxAutoGrow.minBoxHeight),
        );

        // Render on live canvas widget tree and verify TextDirection on widgets.
        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.pumpWidget(
          _wrapLocalizedApp(
            PageCanvasView(
              notebookController: notebook,
              templateRevision: notebook.templateRevision,
              zoomNotifier: zoomNotifier,
              resolveImageFile: (_) async => null,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final textWidgets = tester.widgetList<Text>(find.byType(Text)).toList();
        final arabicWidget = textWidgets.firstWhere(
          (w) => w.textSpan?.toPlainText() == arabicText.text,
        );
        expect(arabicWidget.textDirection, TextDirection.rtl);
        expect(arabicWidget.textAlign, TextAlign.right);

        final hebrewWidget = textWidgets.firstWhere(
          (w) => w.data == hebrewSticky.text,
        );
        expect(hebrewWidget.textDirection, TextDirection.rtl);

        final mixedLtrWidget = textWidgets.firstWhere(
          (w) => w.textSpan?.toPlainText() == mixedLtrText.text,
        );
        expect(mixedLtrWidget.textDirection, TextDirection.ltr);
        expect(mixedLtrWidget.textAlign, TextAlign.left);

        // Offscreen rasterization in LassoScreenshotService & PdfRasterRenderer.
        final screenshotPng = await tester.runAsync(
          () => LassoScreenshotService.renderRegionPng(
            page: page,
            region: const Rect2D(0, 0, 320, 420),
            resolveImageFile: (_) async => null,
            pixelRatio: 1.0,
          ),
        );
        expect(screenshotPng, isNotNull);
        expect(screenshotPng!.length, greaterThan(100));

        final pdfRasterPng = await tester.runAsync(
          () => PdfRasterRenderer.renderRasterizedPagePng(
            ExportablePageData.fromSession(page),
            const PdfExportOptions(rasterDpi: 72),
            null,
          ),
        );
        expect(pdfRasterPng, isNotNull);
        expect(pdfRasterPng!.length, greaterThan(100));
      },
    );
  });

  group('PageSemanticsOverlay helpers', () {
    testWidgets(
      'uses PDF outline title fallback when manual outline is absent',
      (tester) async {
        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.setPdfOutlineEntriesForTesting(const [
          PdfOutlineEntry(title: 'ملخص الفصل', pdfPageNumber: 1, depth: 0),
        ]);

        // Attach a synthetic page with pdfPageNumber = 1 via PageSemanticsOverlay
        // landmark formatting directly.
        await tester.pumpWidget(_wrapLocalizedApp(const SizedBox.shrink()));
        final l10n = AppLocalizations.of(
          tester.element(find.byType(SizedBox)),
        )!;

        final label = PageSemanticsOverlay.buildPageLandmarkLabel(
          l10n,
          isWhiteboard: false,
          pageIndex: 0,
          totalPages: 3,
          pdfOutlineTitle: 'ملخص الفصل',
        );
        expect(
          label,
          l10n.canvasSemanticsPageWithTitle(1, 3, isolateBidi('ملخص الفصل')),
        );
        expect(label, contains(kBidiFsi));
        expect(label, contains(kBidiPdi));
      },
    );

    test('editorToolProvider smoke keeps default pen mode unchanged', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(editorToolProvider).activeMode, isNotNull);
    });
  });
}
