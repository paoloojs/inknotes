// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
@Tags(<String>['golden'])
library;

// Golden UI & Visual Regression Tests — Writing Tools & Canvas Overlays
//
// Covers InkNotes' real ink rendering pipeline & canvas overlay painters:
//   - Pen stroke with variable hardware pressure (fountainPen)
//   - Highlighter transparency & optical multiply blending beneath pen ink
//   - Active Lasso selection overlay + Precision Eraser hover reticle
//
// To regenerate golden PNG baselines on Windows after an intentional visual
// change, run:
//   flutter test --update-goldens test/golden/

import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/rendering/paper_template_painter.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test_harness.dart';

const Size _kCanvasSurfaceSize = Size(480.0, 320.0);

/// Feeds a deterministic sequence of pointer samples into [controller] through
/// the real pointer pipeline (`startPointer` -> `updatePointer` -> `endPointer`).
void _commitSimulatedStroke(
  CanvasController controller, {
  required int pointerId,
  required EditorToolState toolState,
  required List<({Vec2 pos, double pressure})> samples,
  bool hasHardwarePressure = true,
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  int startTimestampMicros = 0,
}) {
  assert(samples.length >= 2);
  final first = samples.first;
  controller.startPointer(
    pointerId: pointerId,
    pagePos: first.pos,
    pressure: first.pressure,
    hasHardwarePressure: hasHardwarePressure,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: startTimestampMicros,
    kind: kind,
    toolState: toolState,
  );

  for (var i = 1; i < samples.length - 1; i++) {
    final s = samples[i];
    controller.updatePointer(
      pointerId: pointerId,
      pagePos: s.pos,
      pressure: s.pressure,
      tiltX: 0.0,
      tiltY: 0.0,
      timestampMicros: startTimestampMicros + i * 8333,
      kind: kind,
    );
  }

  final last = samples.last;
  controller.endPointer(
    pointerId: pointerId,
    pagePos: last.pos,
    pressure: last.pressure,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: startTimestampMicros + (samples.length - 1) * 8333,
  );
}

Widget _buildCanvasStack({
  required CanvasController controller,
  required PaperTemplate template,
  bool includeOverlay = false,
}) {
  return RepaintBoundary(
    key: const Key('golden_canvas_root'),
    child: SizedBox.fromSize(
      size: _kCanvasSurfaceSize,
      child: Stack(
        textDirection: TextDirection.ltr,
        fit: StackFit.expand,
        children: <Widget>[
          CustomPaint(
            size: _kCanvasSurfaceSize,
            painter: PaperTemplatePainter(
              style: PageStyle(
                template: template,
                background: PageBackground.white,
              ),
            ),
          ),
          CustomPaint(
            size: _kCanvasSurfaceSize,
            painter: CommittedInkPainter(
              controller: controller,
              isDarkBackground: false,
            ),
          ),
          if (includeOverlay)
            CustomPaint(
              size: _kCanvasSurfaceSize,
              painter: ActiveOverlayPainter(
                controller: controller,
                isDarkBackground: false,
              ),
            ),
        ],
      ),
    ),
  );
}

void main() {
  group('Writing tools goldens', () {
    testWidgets('fountain pen stroke with variable pressure', (tester) async {
      configureGoldenSurface(tester, _kCanvasSurfaceSize);

      final controller = CanvasController(
        pageWidth: _kCanvasSurfaceSize.width,
        pageHeight: _kCanvasSurfaceSize.height,
      );
      addTearDown(controller.dispose);

      // Primary dark calligraphic sine wave sweeping light -> heavy -> light pressure.
      const primaryPen = EditorToolState(
        activeMode: EditorActiveMode.fountainPen,
        lastPenMode: EditorActiveMode.fountainPen,
        lastWritingMode: EditorActiveMode.fountainPen,
        penColorArgb: 0xFF1A1D24,
        penColorFollowsTheme: false,
        penWidth: 5.0,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.85,
        simulatePressure: false,
        holdToShapeEnabled: false,
        scribbleToEraseEnabled: false,
      );

      final waveSamples = <({Vec2 pos, double pressure})>[];
      const waveCount = 120;
      for (var i = 0; i < waveCount; i++) {
        final t = i / (waveCount - 1);
        final x = 44.0 + t * 392.0;
        final y = 110.0 + 48.0 * math.sin(t * math.pi * 2.5);
        final pressure =
            (0.14 + 0.84 * math.pow(math.sin(t * math.pi * 2.0).abs(), 0.85))
                .clamp(0.10, 0.98)
                .toDouble();
        waveSamples.add((pos: Vec2(x, y), pressure: pressure));
      }
      _commitSimulatedStroke(
        controller,
        pointerId: 1,
        toolState: primaryPen,
        samples: waveSamples,
      );

      // Secondary cobalt accent curve with tapering tails and a thick central swell.
      final accentPen = primaryPen.copyWith(
        penColorArgb: 0xFF1D4ED8,
        penWidth: 4.2,
      );
      final loopSamples = <({Vec2 pos, double pressure})>[];
      const loopCount = 96;
      for (var i = 0; i < loopCount; i++) {
        final t = i / (loopCount - 1);
        final x = 72.0 + t * 336.0 + 18.0 * math.sin(t * math.pi * 4.0);
        final y = 228.0 + 36.0 * math.cos(t * math.pi * 2.0);
        final pressure = (0.12 + 0.82 * math.sin(t * math.pi))
            .clamp(0.10, 0.96)
            .toDouble();
        loopSamples.add((pos: Vec2(x, y), pressure: pressure));
      }
      _commitSimulatedStroke(
        controller,
        pointerId: 2,
        toolState: accentPen,
        samples: loopSamples,
        startTimestampMicros: 2_000_000,
      );

      await tester.pumpWidget(
        _buildCanvasStack(
          controller: controller,
          template: PaperTemplate.blank,
        ),
      );
      await tester.pump();

      await expectLater(
        find.byKey(const Key('golden_canvas_root')),
        matchesGoldenFile('goldens/tool_pen_variable_pressure.png'),
      );
    });

    testWidgets(
      'highlighter with transparency and optical multiply blending beneath ink',
      (tester) async {
        configureGoldenSurface(tester, _kCanvasSurfaceSize);

        final controller = CanvasController(
          pageWidth: _kCanvasSurfaceSize.width,
          pageHeight: _kCanvasSurfaceSize.height,
        );
        addTearDown(controller.dispose);

        // 1. Committed dark pen strokes (two horizontal handwritten-style waves).
        const penTool = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          lastPenMode: EditorActiveMode.fountainPen,
          lastWritingMode: EditorActiveMode.fountainPen,
          penColorArgb: 0xFF0F172A,
          penColorFollowsTheme: false,
          penWidth: 3.4,
          pressureSensitivity: 0.70,
          simulatePressure: false,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        for (var row = 0; row < 2; row++) {
          final baseY = row == 0 ? 118.0 : 196.0;
          final pts = <({Vec2 pos, double pressure})>[];
          for (var i = 0; i < 90; i++) {
            final t = i / 89.0;
            final x = 56.0 + t * 368.0;
            final y =
                baseY +
                12.0 * math.sin(t * math.pi * 8.0 + row * 1.1) +
                5.0 * math.cos(t * math.pi * 3.0);
            final pressure = 0.45 + 0.35 * math.sin(t * math.pi * 4.0).abs();
            pts.add((pos: Vec2(x, y), pressure: pressure));
          }
          _commitSimulatedStroke(
            controller,
            pointerId: 10 + row,
            toolState: penTool,
            samples: pts,
            startTimestampMicros: row * 1_500_000,
          );
        }

        // 2. Translucent yellow highlighter band across the upper dark ink wave.
        const yellowHighlighter = EditorToolState(
          activeMode: EditorActiveMode.highlighter,
          lastWritingMode: EditorActiveMode.highlighter,
          highlighterColorArgb: 0xFFFFE066,
          highlighterWidth: 26.0,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );
        _commitSimulatedStroke(
          controller,
          pointerId: 20,
          toolState: yellowHighlighter,
          hasHardwarePressure: false,
          samples: <({Vec2 pos, double pressure})>[
            for (var i = 0; i <= 40; i++)
              (pos: Vec2(50.0 + (i / 40.0) * 380.0, 118.0), pressure: 0.5),
          ],
          startTimestampMicros: 4_000_000,
        );

        // 3. Second translucent sky-cyan highlighter crossing diagonally over both
        //    dark ink rows and overlapping the yellow band to verify multiply blend.
        final cyanHighlighter = yellowHighlighter.copyWith(
          highlighterColorArgb: 0xFF7DD3FC,
          highlighterWidth: 24.0,
        );
        _commitSimulatedStroke(
          controller,
          pointerId: 21,
          toolState: cyanHighlighter,
          hasHardwarePressure: false,
          samples: <({Vec2 pos, double pressure})>[
            for (var i = 0; i <= 48; i++)
              (
                pos: Vec2(
                  110.0 + (i / 48.0) * 260.0,
                  64.0 + (i / 48.0) * 192.0,
                ),
                pressure: 0.5,
              ),
          ],
          startTimestampMicros: 5_500_000,
        );

        // 4. Translucent pink highlighter across the lower row.
        final pinkHighlighter = yellowHighlighter.copyWith(
          highlighterColorArgb: 0xFFF9A8D4,
          highlighterWidth: 24.0,
        );
        _commitSimulatedStroke(
          controller,
          pointerId: 22,
          toolState: pinkHighlighter,
          hasHardwarePressure: false,
          samples: <({Vec2 pos, double pressure})>[
            for (var i = 0; i <= 40; i++)
              (pos: Vec2(62.0 + (i / 40.0) * 356.0, 196.0), pressure: 0.5),
          ],
          startTimestampMicros: 7_000_000,
        );

        await tester.pumpWidget(
          _buildCanvasStack(
            controller: controller,
            template: PaperTemplate.blank,
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(const Key('golden_canvas_root')),
          matchesGoldenFile('goldens/tool_highlighter_blending.png'),
        );
      },
    );

    testWidgets(
      'active lasso selection overlay and precision eraser hover reticle',
      (tester) async {
        configureGoldenSurface(tester, _kCanvasSurfaceSize);

        final controller = CanvasController(
          pageWidth: _kCanvasSurfaceSize.width,
          pageHeight: _kCanvasSurfaceSize.height,
        );
        addTearDown(controller.dispose);

        const penTool = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          lastPenMode: EditorActiveMode.fountainPen,
          lastWritingMode: EditorActiveMode.fountainPen,
          penColorArgb: 0xFF1A1D24,
          penColorFollowsTheme: false,
          penWidth: 3.2,
          pressureSensitivity: 0.72,
          simulatePressure: false,
          holdToShapeEnabled: false,
          scribbleToEraseEnabled: false,
        );

        // Stroke 1 & 2 on the left: will be enclosed by the active lasso selection.
        _commitSimulatedStroke(
          controller,
          pointerId: 30,
          toolState: penTool,
          samples: <({Vec2 pos, double pressure})>[
            for (var i = 0; i <= 48; i++)
              (
                pos: Vec2(
                  74.0 + (i / 48.0) * 140.0,
                  136.0 - 30.0 * math.sin((i / 48.0) * math.pi),
                ),
                pressure: 0.55 + 0.30 * math.sin((i / 48.0) * math.pi),
              ),
          ],
          startTimestampMicros: 0,
        );
        _commitSimulatedStroke(
          controller,
          pointerId: 31,
          toolState: penTool.copyWith(penColorArgb: 0xFF1D4ED8),
          samples: <({Vec2 pos, double pressure})>[
            for (var i = 0; i <= 48; i++)
              (
                pos: Vec2(
                  82.0 + (i / 48.0) * 124.0,
                  182.0 + 24.0 * math.sin((i / 48.0) * math.pi * 2.0),
                ),
                pressure: 0.50 + 0.25 * math.cos((i / 48.0) * math.pi).abs(),
              ),
          ],
          startTimestampMicros: 1_000_000,
        );

        // Stroke 3 on the right: unselected, targeted by the precision eraser reticle.
        _commitSimulatedStroke(
          controller,
          pointerId: 32,
          toolState: penTool.copyWith(penColorArgb: 0xFFDC2626),
          samples: <({Vec2 pos, double pressure})>[
            for (var i = 0; i <= 48; i++)
              (
                pos: Vec2(
                  292.0 + (i / 48.0) * 136.0,
                  164.0 + 38.0 * math.sin((i / 48.0) * math.pi * 1.5),
                ),
                pressure: 0.62,
              ),
          ],
          startTimestampMicros: 2_000_000,
        );

        final committed = controller.document.strokes;
        expect(committed.length, 3);

        // Select the first two strokes to activate the real Lasso bounding box,
        // dashed frame, 4 corner resize handles, and top rotation stem/handle.
        controller.setLassoZoomHint(1.0);
        controller.setLassoSelection(
          strokeIds: <String>[committed[0].id, committed[1].id],
        );

        // Position the real bi-color Precision Eraser reticle over stroke 3.
        controller.updateEraserHover(
          const Vec2(356.0, 174.0),
          radius: 18.0,
          mode: EraserMode.precision,
        );

        await tester.pumpWidget(
          _buildCanvasStack(
            controller: controller,
            template: PaperTemplate.dotted,
            includeOverlay: true,
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(const Key('golden_canvas_root')),
          matchesGoldenFile('goldens/tool_eraser_and_lasso_state.png'),
        );
      },
    );
  });
}
