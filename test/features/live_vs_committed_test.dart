// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/rendering/stroke_renderer.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';

/// A pixel counts as "ink" when it differs substantially from white paper.
bool _ink(Uint8List d, int i) => 765 - (d[i] + d[i + 1] + d[i + 2]) > 384;

/// Counts ink pixels in [a] with no ink pixel in [b] within [tol] px,
/// plus the symmetric count for [b] against [a].
int _maskMismatch(Uint8List a, Uint8List b, int w, int h, {int tol = 1}) {
  bool near(Uint8List m, int x, int y) {
    for (var dy = -tol; dy <= tol; dy++) {
      for (var dx = -tol; dx <= tol; dx++) {
        final xx = x + dx;
        final yy = y + dy;
        if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
        if (_ink(m, (yy * w + xx) * 4)) return true;
      }
    }
    return false;
  }

  var n = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      if (_ink(a, i) && !near(b, x, y)) n++;
      if (_ink(b, i) && !near(a, x, y)) n++;
    }
  }
  return n;
}

/// Drives [CanvasController] with a realistic ~900-point 120 Hz stroke,
/// rasterizes the live view (baked chunks + live tail) immediately before
/// `endPointer`, then rasterizes the committed view after `endPointer`, and
/// compares both bitmaps using both the mask mismatch metric and AA diff count.
Future<_PixelDiffResult> _measureLiveVsCommitted({
  required EditorActiveMode mode,
  required bool hasHardwarePressure,
  required ui.PointerDeviceKind kind,
  required double penWidth,
  int totalSamples = 900,
  int channelTolerance = 24,
}) async {
  const width = 600;
  const height = 800;
  const size = ui.Size(600.0, 800.0);

  final controller = CanvasController(
    pageWidth: size.width,
    pageHeight: size.height,
  );
  addTearDown(controller.dispose);

  final toolState = EditorToolState(
    activeMode: mode,
    lastPenMode: mode,
    lastWritingMode: mode,
    penWidth: penWidth,
    penColorArgb: 0xFF1A1D24,
    penColorFollowsTheme: false,
    smoothing: 0.35,
    streamline: 0.0,
    pressureSensitivity: 0.72,
    simulatePressure: true,
    scribbleToEraseEnabled: false,
    holdToShapeEnabled: false,
  );

  final samples = <({Vec2 pos, double pressure, int ts})>[];
  for (var i = 0; i < totalSamples; i++) {
    final t = i / (totalSamples - 1);
    final x = 300.0 + 230.0 * math.sin(t * math.pi * 5.0);
    final y = 60.0 + t * 680.0 + 24.0 * math.sin(t * math.pi * 14.0);
    final pressure = hasHardwarePressure
        ? (0.18 + 0.74 * (0.5 + 0.5 * math.sin(t * math.pi * 11.0))).clamp(
            0.10,
            0.98,
          )
        : 0.5;
    samples.add((pos: Vec2(x, y), pressure: pressure, ts: i * 8333));
  }

  final first = samples.first;
  controller.startPointer(
    pointerId: 1,
    pagePos: first.pos,
    pressure: first.pressure,
    hasHardwarePressure: hasHardwarePressure,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: first.ts,
    kind: kind,
    toolState: toolState,
  );

  for (var i = 1; i < samples.length; i++) {
    final s = samples[i];
    controller.updatePointer(
      pointerId: 1,
      pagePos: s.pos,
      pressure: s.pressure,
      tiltX: 0.0,
      tiltY: 0.0,
      timestampMicros: s.ts,
      kind: kind,
    );
  }

  final bakedChunks = controller.liveBakedChunkCount;
  final activePointCount = controller.activePoints.length;

  // Rasterize LIVE view (baked chunks + lazy live tail) right before PointerUp.
  final liveBytes = await _rasterize(width, height, (canvas) {
    ActiveOverlayPainter(
      controller: controller,
      isDarkBackground: false,
      includeHighlighter: false,
    ).paint(canvas, size);
  });

  // Commit stroke at the exact final point (no extra lift-off segment).
  final last = samples.last;
  controller.endPointer(
    pointerId: 1,
    pagePos: last.pos,
    pressure: last.pressure,
    tiltX: 0.0,
    tiltY: 0.0,
    timestampMicros: last.ts + 8333,
  );

  // Rasterize COMMITTED view from PageInkCache.
  final committedBytes = await _rasterize(width, height, (canvas) {
    CommittedInkPainter(
      controller: controller,
      isDarkBackground: false,
      layer: CommittedInkLayer.pensOnly,
    ).paint(canvas, size);
  });

  final stats = _compareBitmaps(
    liveBytes,
    committedBytes,
    width,
    height,
    channelTolerance: channelTolerance,
  );

  return _PixelDiffResult(
    maskMismatch: stats.maskMismatch,
    diffPixels: stats.diffPixels,
    strokePixels: stats.strokePixels,
    maxChannelDiff: stats.maxChannelDiff,
    bakedChunks: bakedChunks,
    activePointCount: activePointCount,
    committedPointCount: controller.document.strokes.single.points.length,
  );
}

({int maskMismatch, int diffPixels, int strokePixels, int maxChannelDiff})
_compareBitmaps(
  Uint8List a,
  Uint8List b,
  int width,
  int height, {
  int channelTolerance = 24,
}) {
  var diffPixels = 0;
  var strokePixels = 0;
  var maxChannelDiff = 0;

  for (var i = 0; i < a.length; i += 4) {
    final lr = a[i];
    final lg = a[i + 1];
    final lb = a[i + 2];
    final la = a[i + 3];

    final cr = b[i];
    final cg = b[i + 1];
    final cb = b[i + 2];
    final ca = b[i + 3];

    final liveHasInk = lr < 255 || lg < 255 || lb < 255;
    final committedHasInk = cr < 255 || cg < 255 || cb < 255;
    if (liveHasInk || committedHasInk) {
      strokePixels++;
    }

    final dr = (lr - cr).abs();
    final dg = (lg - cg).abs();
    final db = (lb - cb).abs();
    final da = (la - ca).abs();
    final pixelMax = math.max(math.max(dr, dg), math.max(db, da));
    if (pixelMax > maxChannelDiff) {
      maxChannelDiff = pixelMax;
    }
    if (pixelMax > channelTolerance) {
      diffPixels++;
    }
  }

  return (
    maskMismatch: _maskMismatch(a, b, width, height, tol: 1),
    diffPixels: diffPixels,
    strokePixels: strokePixels,
    maxChannelDiff: maxChannelDiff,
  );
}

Future<Uint8List> _rasterize(
  int width,
  int height,
  void Function(ui.Canvas canvas) paint,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return byteData!.buffer.asUint8List();
}

final class _PixelDiffResult {
  const _PixelDiffResult({
    required this.maskMismatch,
    required this.diffPixels,
    required this.strokePixels,
    required this.maxChannelDiff,
    required this.bakedChunks,
    required this.activePointCount,
    required this.committedPointCount,
  });

  final int maskMismatch;
  final int diffPixels;
  final int strokePixels;
  final int maxChannelDiff;
  final int bakedChunks;
  final int activePointCount;
  final int committedPointCount;

  double get diffPercent =>
      strokePixels == 0 ? 0.0 : (diffPixels * 100.0) / strokePixels;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CanvasController lazy activeOutline optimization', () {
    test(
      'defers tail outline build until read and caches within the same frame',
      () {
        final controller = CanvasController();
        addTearDown(controller.dispose);

        const toolState = EditorToolState(
          activeMode: EditorActiveMode.fountainPen,
          scribbleToEraseEnabled: false,
          holdToShapeEnabled: false,
        );

        controller.startPointer(
          pointerId: 1,
          pagePos: const Vec2(20, 40),
          pressure: 0.5,
          hasHardwarePressure: true,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 0,
          kind: ui.PointerDeviceKind.stylus,
          toolState: toolState,
        );

        final initialOutline = controller.activeOutline;
        expect(initialOutline.isDot, isTrue);

        for (var i = 1; i <= 10; i++) {
          controller.updatePointer(
            pointerId: 1,
            pagePos: Vec2(20.0 + i * 8.0, 40.0 + math.sin(i * 0.4) * 12.0),
            pressure: 0.3 + i * 0.05,
            tiltX: 0,
            tiltY: 0,
            timestampMicros: i * 8333,
            kind: ui.PointerDeviceKind.stylus,
          );
        }

        final firstRead = controller.activeOutline;
        final secondRead = controller.activeOutline;
        expect(firstRead.isDot, isFalse);
        expect(firstRead.polygon, isNotEmpty);
        expect(identical(firstRead, secondRead), isTrue);

        controller.endPointer(
          pointerId: 1,
          pagePos: controller.activePoints.last.position,
          pressure: 0.8,
          tiltX: 0,
          tiltY: 0,
          timestampMicros: 11 * 8333,
        );
        expect(controller.activeOutline.isEmpty, isTrue);
      },
    );
  });

  group('T2: live (incremental chunks + tail) vs committed pixel parity', () {
    test('short stroke without chunk baking has 0 pixel diff (harness sanity check)', () async {
      final result = await _measureLiveVsCommitted(
        mode: EditorActiveMode.fountainPen,
        hasHardwarePressure: true,
        kind: ui.PointerDeviceKind.stylus,
        penWidth: 3.0,
        totalSamples: 10,
        channelTolerance: 0,
      );
      expect(result.bakedChunks, equals(0));
      expect(result.strokePixels, greaterThan(0));
      expect(result.maskMismatch, equals(0));
      expect(result.diffPixels, equals(0));
      expect(result.maxChannelDiff, equals(0));
    });

    final cases =
        <
          ({
            String name,
            EditorActiveMode mode,
            bool hasHardwarePressure,
            ui.PointerDeviceKind kind,
            double penWidth,
          })
        >[
          (
            name: 'fountainPen + hardware pressure',
            mode: EditorActiveMode.fountainPen,
            hasHardwarePressure: true,
            kind: ui.PointerDeviceKind.stylus,
            penWidth: 3.0,
          ),
          (
            name: 'fountainPen + simulated pressure (mouse)',
            mode: EditorActiveMode.fountainPen,
            hasHardwarePressure: false,
            kind: ui.PointerDeviceKind.mouse,
            penWidth: 3.0,
          ),
          (
            name: 'brushPen + hardware pressure',
            mode: EditorActiveMode.brushPen,
            hasHardwarePressure: true,
            kind: ui.PointerDeviceKind.stylus,
            penWidth: 4.5,
          ),
          (
            name: 'ballpoint + hardware pressure',
            mode: EditorActiveMode.ballpoint,
            hasHardwarePressure: true,
            kind: ui.PointerDeviceKind.stylus,
            penWidth: 2.6,
          ),
        ];

    for (final c in cases) {
      test(c.name, () async {
        final result = await _measureLiveVsCommitted(
          mode: c.mode,
          hasHardwarePressure: c.hasHardwarePressure,
          kind: c.kind,
          penWidth: c.penWidth,
        );

        // ignore: avoid_print
        print(
          '[T2 live_vs_committed] ${c.name}: '
          'maskMismatch=${result.maskMismatch}, '
          'aaDiff=${result.diffPixels} / ${result.strokePixels} stroke px '
          '(${result.diffPercent.toStringAsFixed(4)}%), '
          'maxChannelDiff=${result.maxChannelDiff}, '
          'bakedChunks=${result.bakedChunks}, '
          'pts=${result.activePointCount}->${result.committedPointCount}',
        );

        // Must have emitted finalized chunks; otherwise the test is vacuous.
        expect(result.bakedChunks, greaterThanOrEqualTo(1));
        expect(result.committedPointCount, equals(result.activePointCount));
        expect(result.maskMismatch, equals(0));
        expect(result.diffPercent, lessThanOrEqualTo(0.1));
      });
    }
  });

  group('T3: chunk union + tail raster parity with full stroke', () {
    final styles = <String, StrokeStyle>{
      'fountainPen': const StrokeStyle(
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 3.2,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.72,
      ),
      'brushPen': const StrokeStyle(
        toolType: InkToolType.brushPen,
        colorArgb: 0xFF1A1D24,
        baseWidth: 4.5,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.85,
      ),
      'ballpoint': const StrokeStyle(
        toolType: InkToolType.ballpoint,
        colorArgb: 0xFF1A1D24,
        baseWidth: 2.6,
        smoothing: 0.35,
        streamline: 0.0,
        pressureSensitivity: 0.72,
      ),
    };

    for (final entry in styles.entries) {
      test(
        '${entry.key}: single nonZero chunk path + tail matches finish() outline',
        () async {
          const width = 600;
          const height = 800;
          final style = entry.value;
          final pts = <StrokePoint>[
            for (var i = 0; i < 400; i++)
              StrokePoint(
                x: 300.0 + 210.0 * math.sin(i / 399.0 * math.pi * 4.0),
                y: 60.0 + (i / 399.0) * 660.0 + 20.0 * math.sin(i * 0.25),
                pressure: (0.20 + 0.72 * (0.5 + 0.5 * math.sin(i * 0.22)))
                    .clamp(0.10, 0.98),
                timestampMicros: i * 8333,
              ),
          ];

          final builder = IncrementalStrokeOutlineBuilder(style);
          for (final p in pts) {
            builder.add(p);
          }
          expect(builder.finalizedChunks.length, greaterThanOrEqualTo(5));

          final tailOutline = builder.tail();
          final fullOutline = builder.finish();

          final unionBytes = await _rasterize(width, height, (canvas) {
            StrokeRenderer.drawFinalizedChunks(
              canvas,
              builder.finalizedChunks,
              style,
            );
            StrokeRenderer.drawRawStroke(
              canvas,
              pts,
              style,
              prebuiltOutline: tailOutline,
            );
          });

          final fullBytes = await _rasterize(width, height, (canvas) {
            StrokeRenderer.drawRawStroke(
              canvas,
              pts,
              style,
              prebuiltOutline: fullOutline,
            );
          });

          final stats = _compareBitmaps(unionBytes, fullBytes, width, height);
          final pct = stats.strokePixels == 0
              ? 0.0
              : (stats.diffPixels * 100.0) / stats.strokePixels;

          // ignore: avoid_print
          print(
            '[T3 chunk_union] ${entry.key}: '
            'maskMismatch=${stats.maskMismatch}, '
            'aaDiff=${stats.diffPixels} / ${stats.strokePixels} '
            '(${pct.toStringAsFixed(4)}%), '
            'chunks=${builder.finalizedChunks.length}',
          );

          expect(stats.maskMismatch, equals(0));
          expect(pct, lessThanOrEqualTo(0.1));
        },
      );
    }
  });
}
