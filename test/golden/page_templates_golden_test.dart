// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
@Tags(<String>['golden'])
library;

// Golden UI & Visual Regression Tests — Page Templates
//
// Covers InkNotes' pure-vector PaperTemplatePainter across:
//   - blank
//   - lined
//   - grid
//   - dotted
//   - engineering_grid (millimetrato)
//
// To regenerate golden PNG baselines on Windows after an intentional visual
// change, run:
//   flutter test --update-goldens test/golden/

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/rendering/paper_template_painter.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test_harness.dart';

const Size _kTemplateSurfaceSize = Size(420.0, 594.0);

void main() {
  final cases = <({PaperTemplate template, String goldenName})>[
    (template: PaperTemplate.blank, goldenName: 'template_blank.png'),
    (template: PaperTemplate.lined, goldenName: 'template_lined.png'),
    (template: PaperTemplate.grid, goldenName: 'template_grid.png'),
    (template: PaperTemplate.dotted, goldenName: 'template_dotted.png'),
    (
      template: PaperTemplate.engineeringGrid,
      goldenName: 'template_engineering_grid.png',
    ),
  ];

  group('Page template goldens', () {
    for (final testCase in cases) {
      testWidgets(
        'renders ${testCase.template.name} template deterministically',
        (tester) async {
          configureGoldenSurface(tester, _kTemplateSurfaceSize);

          await tester.pumpWidget(
            RepaintBoundary(
              key: const Key('golden_template_root'),
              child: SizedBox.fromSize(
                size: _kTemplateSurfaceSize,
                child: CustomPaint(
                  size: _kTemplateSurfaceSize,
                  painter: PaperTemplatePainter(
                    style: PageStyle(
                      template: testCase.template,
                      background: PageBackground.white,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          await expectLater(
            find.byKey(const Key('golden_template_root')),
            matchesGoldenFile('goldens/${testCase.goldenName}'),
          );
        },
      );
    }
  });
}
