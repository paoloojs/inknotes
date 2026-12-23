// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
@Tags(<String>['golden'])
library;

// Golden UI & Visual Regression Tests — STEM LaTeX Rendering & Library UI
//
// Covers:
//   - Rendered LaTeX formula block via PageObjectsLayer + LatexPainter
//     using the bundled InkNotesMath (STIXTwoMath-Regular.ttf) font
//   - LibraryScreen empty state (Locale('en'), AppTheme.light(), zero DB I/O)
//   - NotebookCard with deterministic date, title, page count, and cover color
//
// Canonical baseline platform: Windows (DirectWrite font rasterization).
// Linux/Ubuntu CI excludes the `golden` tag (`--exclude-tags golden`) to avoid
// cross-OS DirectWrite vs. FreeType anti-aliasing mismatches, while Windows CI
// enforces the full golden suite (`flutter test --tags golden`).
//
// To regenerate golden PNG baselines on Windows after an intentional visual
// change, run:
//   flutter test --update-goldens test/golden/

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/rendering/paper_template_painter.dart';
import 'package:ink_notes/features/library/domain/folder.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/notebook_card.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/l10n_helpers.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test_harness.dart';

void main() {
  group('STEM rendering & Library UI goldens', () {
    testWidgets('renders STEM LaTeX equation blocks with InkNotesMath', (
      tester,
    ) async {
      const surfaceSize = Size(520.0, 220.0);
      configureGoldenSurface(tester, surfaceSize);

      final page = EditorPageSession(
        id: 'golden-latex-page',
        width: surfaceSize.width,
        height: surfaceSize.height,
        style: const PageStyle(
          template: PaperTemplate.blank,
          background: PageBackground.white,
        ),
        initialObjects: const <PageObject>[
          EquationPageObject(
            id: 'eq-gaussian',
            x: 24.0,
            y: 16.0,
            width: 472.0,
            height: 92.0,
            latex: r'\int_{-\infty}^{\infty} e^{-\alpha x^2}\,dx = \sqrt{\frac{\pi}{\alpha}}',
            colorArgb: 0xFF0F172A,
            colorFollowsTheme: false,
            fontSizePt: 26.0,
          ),
          EquationPageObject(
            id: 'eq-maxwell',
            x: 24.0,
            y: 118.0,
            width: 472.0,
            height: 82.0,
            latex:
                r'\nabla \times \vec{E} = -\frac{\partial \vec{B}}{\partial t}',
            colorArgb: 0xFF1D4ED8,
            colorFollowsTheme: false,
            fontSizePt: 24.0,
          ),
        ],
      );
      addTearDown(page.dispose);

      await tester.pumpWidget(
        buildGoldenApp(
          home: Scaffold(
            backgroundColor: Colors.white,
            body: RepaintBoundary(
              key: const Key('golden_latex_root'),
              child: SizedBox.fromSize(
                size: surfaceSize,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    CustomPaint(
                      size: surfaceSize,
                      painter: PaperTemplatePainter(style: page.style),
                    ),
                    PageObjectsLayer(
                      page: page,
                      selectedObjectId: null,
                      interactive: false,
                      resolveImageFile: (_) async => null,
                      onSelectObject: (_) {},
                      onUpdateObject: (_) {},
                      onDeleteObject: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byKey(const Key('golden_latex_root')),
        matchesGoldenFile('goldens/stem_latex_formula.png'),
      );
    });

    testWidgets('renders LibraryScreen empty state deterministically', (
      tester,
    ) async {
      const surfaceSize = Size(960.0, 640.0);
      configureGoldenSurface(tester, surfaceSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentFoldersProvider.overrideWith(
              (ref) => Stream<List<Folder>>.value(const <Folder>[]),
            ),
            currentNotebooksProvider.overrideWith(
              (ref) => Stream<List<Notebook>>.value(const <Notebook>[]),
            ),
            favoritesCountProvider.overrideWith((ref) => Stream<int>.value(0)),
            trashItemsProvider.overrideWith(
              (ref) => Stream<List<TrashItem>>.value(const <TrashItem>[]),
            ),
            folderBreadcrumbProvider.overrideWith(
              (ref) async => const <Folder>[],
            ),
            autoBackupTriggerProvider.overrideWith((ref) async => null),
            libraryViewModeProvider.overrideWithValue(LibraryViewMode.grid),
            keepFoldersOnTopProvider.overrideWithValue(true),
          ],
          child: buildGoldenApp(
            home: const RepaintBoundary(
              key: Key('golden_library_empty_root'),
              child: LibraryScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byKey(const Key('golden_library_empty_root')),
        matchesGoldenFile('goldens/library_empty_state.png'),
      );
    });

    testWidgets('renders NotebookCard with deterministic metadata and cover', (
      tester,
    ) async {
      const surfaceSize = Size(280.0, 275.0);
      configureGoldenSurface(tester, surfaceSize);

      final fixedCreated = DateTime.utc(2026, 3, 10, 9, 0);
      final fixedUpdated = DateTime.utc(2026, 3, 15, 14, 45);
      final notebook = Notebook(
        id: 'golden-nb-electromagnetism',
        title: 'Electromagnetism & Optics',
        coverColorArgb: 0xFF1D4ED8,
        defaultTemplate: PaperTemplate.engineeringGrid,
        defaultBackground: PageBackground.white,
        isFavorite: true,
        isPinned: true,
        createdAt: fixedCreated,
        updatedAt: fixedUpdated,
      );

      await tester.pumpWidget(
        buildGoldenApp(
          home: Scaffold(
            backgroundColor: const Color(0xFFF1F5F9),
            body: RepaintBoundary(
              key: const Key('golden_notebook_card_root'),
              child: Container(
                color: const Color(0xFFF1F5F9),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(20),
                child: SizedBox(
                  width: 240.0,
                  height: 235.0,
                  child: Builder(
                    builder: (context) {
                      final l10n = AppLocalizations.of(context)!;
                      return NotebookCard(
                        notebook: notebook,
                        templateLabel: localizedPaperTemplateLabel(
                          l10n,
                          notebook.defaultTemplate,
                        ),
                        updatedLabel: '12 pages · 15/03/2026 14:45',
                        onOpen: () {},
                        onToggleFavorite: () {},
                        onTogglePinned: () {},
                        onMove: () {},
                        onRename: () {},
                        onExportPdf: () {},
                        onMoveToTrash: () {},
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byKey(const Key('golden_notebook_card_root')),
        matchesGoldenFile('goldens/library_notebook_card.png'),
      );
    });
  });
}
