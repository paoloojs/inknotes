// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_notebook_dialog.dart';
import 'package:ink_notes/features/library/presentation/widgets/export_pdf_dialog.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'support/e2e_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerNotebookAndPdfE2eTests();
}

void registerNotebookAndPdfE2eTests() {
  group('Notebook & PDF E2E', () {
    late FilePickerPlatform originalFilePicker;
    late E2eSandbox sandbox;
    late FakeFilePickerPlatform fakePicker;

    setUp(() async {
      originalFilePicker = FilePickerPlatform.instance;
      sandbox = await E2eSandbox.create('nb_pdf_');
      fakePicker = FakeFilePickerPlatform(saveOutputDir: sandbox.exportsDir);
      FilePickerPlatform.instance = fakePicker;
    });

    tearDown(() async {
      FilePickerPlatform.instance = originalFilePicker;
      await sandbox.dispose();
    });

    testWidgets(
      'Flow 1: create notebook, write variable-pressure stylus strokes, restart, and verify full persistence',
      (WidgetTester tester) async {
        const notebookTitle = 'E2E Thermodynamics Notes';

        await pumpInkNotesApp(tester, sandbox: sandbox);
        try {
          // 1. Open Speed-Dial FAB and create a new notebook.
          final fab = find.byKey(const Key('speed_dial_fab_button'));
          await pumpUntilFound(tester, fab);
          await tester.tap(fab);
          await tester.pump(const Duration(milliseconds: 250));

          final newNotebookPill = find.byKey(
            const Key('speed_dial_new_notebook'),
          );
          await pumpUntilFound(tester, newNotebookPill);
          await tester.tap(newNotebookPill);
          await pumpUntilFound(tester, find.byType(CreateNotebookDialog));

          final titleField = find.descendant(
            of: find.byType(CreateNotebookDialog),
            matching: find.byType(TextField),
          );
          await tester.enterText(titleField, notebookTitle);
          await tester.pump(const Duration(milliseconds: 80));

          final createBtn = find.descendant(
            of: find.byType(CreateNotebookDialog),
            matching: find.byType(FilledButton),
          );
          await tester.tap(createBtn);

          // 2. Wait for EditorScreen and draw 2 variable-pressure stylus strokes.
          await pumpUntilFound(tester, find.byType(EditorScreen));
          await pumpUntilFound(tester, find.byType(PageCanvasView));
          await tester.pump(const Duration(milliseconds: 250));

          await drawStylusStrokeOnCanvas(
            tester,
            pointerId: 101,
            startFraction: const Offset(0.32, 0.36),
            endFraction: const Offset(0.66, 0.40),
            steps: 20,
          );
          await drawStylusStrokeOnCanvas(
            tester,
            pointerId: 102,
            startFraction: const Offset(0.34, 0.52),
            endFraction: const Offset(0.68, 0.56),
            steps: 22,
          );

          final canvasBeforeClose = tester.state<PageCanvasViewState>(
            find.byType(PageCanvasView),
          );
          final liveStrokes = canvasBeforeClose
              .widget
              .notebookController
              .currentPage
              .canvasController
              .document
              .strokes;
          expect(liveStrokes.length, 2);
          final expectedPointCounts = <int>[
            for (final stroke in liveStrokes) stroke.points.length,
          ];
          expect(expectedPointCounts.every((c) => c >= 5), isTrue);

          // 3. Navigate back to Library (flushes pending autosave) and verify .ink on disk.
          await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
          await pumpUntilCondition(
            tester,
            () => find.byType(EditorScreen).evaluate().isEmpty,
            reason: 'EditorScreen should close completely back to Library.',
          );
          await pumpUntilFound(tester, find.text(notebookTitle));

          final inkFiles = await _findAllInkFiles(sandbox.appRootDir);
          expect(inkFiles.length, 1);
          final decodedDiskStrokes = InkBinaryCodec.decodeZlib(
            await inkFiles.single.readAsBytes(),
          );
          expect(decodedDiskStrokes.length, 2);
          for (var i = 0; i < 2; i++) {
            expect(decodedDiskStrokes[i].points.length, expectedPointCounts[i]);
          }

          // 4. Simulate cold app restart by unmounting and remounting ProviderScope.
          await unmountInkNotesApp(tester);
          await pumpInkNotesApp(tester, sandbox: sandbox);

          await pumpUntilFound(tester, find.text(notebookTitle));
          await tester.tap(find.text(notebookTitle));
          await pumpUntilFound(tester, find.byType(PageCanvasView));

          // Wait for page hydration from disk to populate strokes.
          await pumpUntilCondition(
            tester,
            () {
              final state = tester.state<PageCanvasViewState>(
                find.byType(PageCanvasView),
              );
              final nb = state.widget.notebookController;
              return nb.hasPages &&
                  nb.currentPage.canvasController.document.strokeCount == 2;
            },
            reason: 'Reopened notebook did not restore both persisted strokes.',
          );

          final canvasAfterRestart = tester.state<PageCanvasViewState>(
            find.byType(PageCanvasView),
          );
          final restoredStrokes = canvasAfterRestart
              .widget
              .notebookController
              .currentPage
              .canvasController
              .document
              .strokes;
          expect(restoredStrokes.length, 2);
          for (var i = 0; i < 2; i++) {
            expect(restoredStrokes[i].points.length, expectedPointCounts[i]);
          }
        } finally {
          await unmountInkNotesApp(tester);
        }
      },
    );

    testWidgets(
      'Flow 2: import 2-page PDF, annotate with pen and highlighter, export PDF and verify valid output',
      (WidgetTester tester) async {
        final sourcePdf = await sandbox.writeSamplePdf(
          fileName: 'lecture_notes.pdf',
          pageCount: 2,
        );
        fakePicker.nextPickedFile = sourcePdf;

        await pumpInkNotesApp(tester, sandbox: sandbox);
        try {
          // 1. Trigger Import PDF from Speed-Dial FAB.
          final fab = find.byKey(const Key('speed_dial_fab_button'));
          await pumpUntilFound(tester, fab);
          await tester.tap(fab);
          await tester.pump(const Duration(milliseconds: 250));

          final importPdfPill = find.byKey(const Key('speed_dial_import_pdf'));
          await pumpUntilFound(tester, importPdfPill);
          await tester.tap(importPdfPill);

          // 2. Wait for EditorScreen with 2 imported PDF pages.
          await pumpUntilFound(tester, find.byType(EditorScreen));
          await pumpUntilFound(tester, find.byType(PageCanvasView));
          await pumpUntilCondition(tester, () {
            final state = tester.state<PageCanvasViewState>(
              find.byType(PageCanvasView),
            );
            return state.widget.notebookController.pageCount == 2;
          }, reason: 'Imported PDF notebook should contain 2 pages.');
          await tester.pump(const Duration(milliseconds: 250));

          // 3. Draw a pen stroke and a highlighter stroke with synthetic stylus.
          await drawStylusStrokeOnCanvas(
            tester,
            pointerId: 201,
            startFraction: const Offset(0.32, 0.35),
            endFraction: const Offset(0.65, 0.38),
            steps: 16,
          );

          final highlighterBtn = find.byKey(
            const Key('toolbar_highlighter_button'),
          );
          await pumpUntilFound(tester, highlighterBtn);
          await tester.tap(highlighterBtn);
          await tester.pump(const Duration(milliseconds: 120));

          await drawStylusStrokeOnCanvas(
            tester,
            pointerId: 202,
            startFraction: const Offset(0.32, 0.48),
            endFraction: const Offset(0.68, 0.48),
            steps: 16,
            waveAmplitudePx: 2.0,
          );

          final canvasState = tester.state<PageCanvasViewState>(
            find.byType(PageCanvasView),
          );
          final doc = canvasState
              .widget
              .notebookController
              .currentPage
              .canvasController
              .document;
          expect(doc.strokeCount, 2);
          expect(
            doc.strokes.any((s) => s.style.toolType == InkToolType.highlighter),
            isTrue,
          );

          // 4. Export PDF via ExportPdfDialog and verify written file on disk.
          await tapEditorExportPdfAction(tester);
          await pumpUntilFound(tester, find.byType(ExportPdfDialog));

          final confirmExportBtn = find.byKey(
            const Key('export_pdf_confirm_button'),
          );
          await pumpUntilFound(tester, confirmExportBtn);
          await tester.tap(confirmExportBtn);

          await pumpUntilCondition(
            tester,
            () => fakePicker.savedFiles.isNotEmpty,
            timeout: const Duration(seconds: 30),
            reason: 'PDF export did not invoke FilePicker.saveFile.',
          );

          final exportedPdf = fakePicker.savedFiles.single;
          expect(await exportedPdf.exists(), isTrue);
          final bytes = await exportedPdf.readAsBytes();
          expect(bytes.length, greaterThan(1024));

          final header = latin1.decode(bytes.sublist(0, 5));
          expect(header, '%PDF-');
          final tailSlice = bytes.length > 1024
              ? bytes.sublist(bytes.length - 1024)
              : bytes;
          expect(latin1.decode(tailSlice), contains('%%EOF'));

          // Re-open exported PDF via pdfrx to verify structural validity & page count.
          final parsedDoc = await PdfDocument.openFile(exportedPdf.path);
          try {
            expect(parsedDoc.pages.length, 2);
          } finally {
            await parsedDoc.dispose();
          }
        } finally {
          await unmountInkNotesApp(tester);
        }
      },
    );
  });
}

Future<List<File>> _findAllInkFiles(Directory root) async {
  final files = <File>[];
  if (!await root.exists()) return files;
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is File && entity.path.toLowerCase().endsWith('.ink')) {
      files.add(entity);
    }
  }
  return files;
}
