// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/precision_eraser.dart';
import 'package:ink_notes/features/editor/presentation/widgets/highlighter_settings_popover.dart';
import 'package:ink_notes/features/editor/rendering/highlighter_compositor.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/rendering/stroke_path_cache.dart';
import 'package:ink_notes/features/editor/rendering/stroke_renderer.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_document_composer.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_dto.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_raster_renderer.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

/// Forwarding [ui.Canvas] spy that records every `saveLayer` invocation and
/// its exact bounding rect while delegating all drawing to a real canvas.
final class _SaveLayerSpyCanvas implements ui.Canvas {
  _SaveLayerSpyCanvas(this._inner);

  final ui.Canvas _inner;
  final List<ui.Rect?> saveLayerBounds = <ui.Rect?>[];

  int get saveLayerCount => saveLayerBounds.length;

  @override
  void saveLayer(ui.Rect? bounds, ui.Paint paint) {
    saveLayerBounds.add(bounds);
    _inner.saveLayer(bounds, paint);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #save) return _inner.save();
    if (name == #restore) return _inner.restore();
    if (name == #drawPath) {
      return _inner.drawPath(
        invocation.positionalArguments[0] as ui.Path,
        invocation.positionalArguments[1] as ui.Paint,
      );
    }
    if (name == #drawCircle) {
      return _inner.drawCircle(
        invocation.positionalArguments[0] as ui.Offset,
        invocation.positionalArguments[1] as double,
        invocation.positionalArguments[2] as ui.Paint,
      );
    }
    if (name == #drawRect) {
      return _inner.drawRect(
        invocation.positionalArguments[0] as ui.Rect,
        invocation.positionalArguments[1] as ui.Paint,
      );
    }
    if (name == #drawPicture) {
      return _inner.drawPicture(
        invocation.positionalArguments[0] as ui.Picture,
      );
    }
    if (name == #drawLine) {
      return _inner.drawLine(
        invocation.positionalArguments[0] as ui.Offset,
        invocation.positionalArguments[1] as ui.Offset,
        invocation.positionalArguments[2] as ui.Paint,
      );
    }
    if (name == #clipRect) {
      return _inner.clipRect(invocation.positionalArguments[0] as ui.Rect);
    }
    return super.noSuchMethod(invocation);
  }
}

Future<Uint8List> _rasterizeRgba(
  int width,
  int height, {
  required ui.Color background,
  required void Function(ui.Canvas canvas) paint,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = background,
  );
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

List<int> _pixelAt(Uint8List rgba, int width, int x, int y) {
  final i = (y * width + x) * 4;
  return <int>[rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]];
}

Stroke _makeHighlighterStroke({
  required String id,
  required int colorArgb,
  required List<StrokePoint> points,
  HighlighterTip tip = HighlighterTip.round,
  double width = 24.0,
  double opacity = 0.38,
}) => Stroke(
  id: id,
  style: StrokeStyle(
    toolType: InkToolType.highlighter,
    colorArgb: colorArgb,
    baseWidth: width,
    opacity: opacity,
    smoothing: 0.35,
    streamline: 0.0,
    highlighterTip: tip,
  ),
  points: points,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OKLCH color math & perceptual highlighter calibration', () {
    test('round-trips sRGB <-> Linear RGB <-> OKLab <-> OKLCH within tight tolerance', () {
      const testColors = <int>[
        0xFF000000,
        0xFFFFFFFF,
        0xFF808080,
        0xFFFF0000,
        0xFF00FF00,
        0xFF0000FF,
        0xFFFFE066,
        0xFF86EFAC,
        0xFF93C5FD,
        0xFFF9A8D4,
        0xFFFDBA74,
        0xFFC4B5FD,
        0xFF1D4ED8,
        0xFF7C3AED,
        0xFF0A1F44,
      ];

      for (final argb in testColors) {
        final lab = OklchHighlighterColor.argbToOklab(argb);
        final lch = OklchHighlighterColor.oklabToOklch(lab);
        final backLab = OklchHighlighterColor.oklchToOklab(lch);
        final backFromLab = OklchHighlighterColor.oklabToArgb(lab);
        final backFromLch = OklchHighlighterColor.oklchToArgb(lch);

        expect(backLab.l, closeTo(lab.l, 1e-9));
        expect(backLab.a, closeTo(lab.a, 1e-9));
        expect(backLab.b, closeTo(lab.b, 1e-9));

        for (final candidate in <int>[backFromLab, backFromLch]) {
          final dr = (((argb >> 16) & 0xFF) - ((candidate >> 16) & 0xFF)).abs();
          final dg = (((argb >> 8) & 0xFF) - ((candidate >> 8) & 0xFF)).abs();
          final db = ((argb & 0xFF) - (candidate & 0xFF)).abs();
          expect(
            math.max(dr, math.max(dg, db)),
            lessThanOrEqualTo(1),
            reason:
                'Round-trip channel drift too large for 0x${argb.toRadixString(16)} '
                '-> 0x${candidate.toRadixString(16)}',
          );
        }
      }

      // Verify sRGB <-> Linear transfer round-trip across [0, 1].
      for (var i = 0; i <= 255; i++) {
        final s = i / 255.0;
        final lin = OklchHighlighterColor.srgbToLinear(s);
        final back = OklchHighlighterColor.linearToSrgb(lin);
        expect(back, closeTo(s, 1e-7));
      }
    });

    test('produces distinct, readable light vs dark calibrated tints for palette and custom colors', () {
      final colors = <int>[
        ...EditorToolState.highlighterPopoverPalette,
        0xFFFF0000, // Custom pure red
        0xFF00FF00, // Custom pure neon lime
        0xFF0A1F44, // Custom deep navy
        0xFF111111, // Custom near-black
        0xFFEC4899, // Custom hot pink
      ];

      for (final baseArgb in colors) {
        final lightTint = OklchHighlighterColor.calibrateTintArgb(
          baseArgb,
          isDarkBackground: false,
        );
        final darkTint = OklchHighlighterColor.calibrateTintArgb(
          baseArgb,
          isDarkBackground: true,
        );

        // Always opaque 0xFF for single-pass saveLayer darken/lighten compositing.
        expect((lightTint >>> 24) & 0xFF, equals(0xFF));
        expect((darkTint >>> 24) & 0xFF, equals(0xFF));
        expect(lightTint, isNot(equals(darkTint)));

        final lightLch = OklchHighlighterColor.argbToOklch(lightTint);
        final darkLch = OklchHighlighterColor.argbToOklch(darkTint);

        // Light surface tint must stay luminous so dark text (#1A1D24) stays crisp.
        expect(lightLch.l, greaterThanOrEqualTo(0.83));
        expect(lightLch.l, lessThanOrEqualTo(0.96));
        expect(lightLch.c, lessThanOrEqualTo(0.16));

        // Dark surface / PDF Night tint must lift clearly above #1C222D while
        // staying well below light ink (#F1F5F9).
        expect(darkLch.l, greaterThanOrEqualTo(0.33));
        expect(darkLch.l, lessThanOrEqualTo(0.53));
        expect(darkLch.c, lessThanOrEqualTo(0.16));
      }
    });
  });

  group('HighlighterTip geometry (Round, Chisel 22°, Rectangle)', () {
    void expectFiniteValidRibbon(HighlighterTipRibbon ribbon) {
      expect(ribbon.isEmpty, isFalse);
      for (final poly in ribbon.polygons) {
        expect(poly.length, greaterThanOrEqualTo(3));
        for (final v in poly) {
          expect(v.x.isFinite, isTrue);
          expect(v.y.isFinite, isTrue);
        }
      }
    }

    ({double minX, double maxX, double minY, double maxY}) ribbonBounds(
      HighlighterTipRibbon ribbon,
    ) {
      var minX = double.infinity;
      var maxX = double.negativeInfinity;
      var minY = double.infinity;
      var maxY = double.negativeInfinity;
      for (final poly in ribbon.polygons) {
        for (final v in poly) {
          if (v.x < minX) minX = v.x;
          if (v.x > maxX) maxX = v.x;
          if (v.y < minY) minY = v.y;
          if (v.y > maxY) maxY = v.y;
        }
      }
      return (minX: minX, maxX: maxX, minY: minY, maxY: maxY);
    }

    test('produces valid finite geometry across 1pt, 2pt, straight, and tight curves with zero NaN', () {
      final testCases = <String, List<Vec2>>{
        'single_point': const <Vec2>[Vec2(50, 80)],
        'duplicate_points': const <Vec2>[Vec2(50, 80), Vec2(50, 80)],
        'two_point_horizontal': const <Vec2>[Vec2(20, 100), Vec2(200, 100)],
        'two_point_vertical': const <Vec2>[Vec2(100, 20), Vec2(100, 200)],
        'straight_diagonal': const <Vec2>[
          Vec2(10, 10),
          Vec2(60, 40),
          Vec2(110, 70),
        ],
        'tight_hairpin_curve': <Vec2>[
          for (var i = 0; i <= 24; i++)
            Vec2(
              100.0 + math.cos(i * math.pi / 12.0) * 14.0,
              100.0 + math.sin(i * math.pi / 12.0) * 14.0,
            ),
        ],
        'sharp_reversal': const <Vec2>[
          Vec2(20, 60),
          Vec2(120, 60),
          Vec2(25, 62),
        ],
      };

      for (final tip in const <HighlighterTip>[
        HighlighterTip.chisel,
        HighlighterTip.rectangle,
      ]) {
        for (final entry in testCases.entries) {
          final ribbon = HighlighterTipGeometry.buildRibbon(
            entry.value,
            width: 20.0,
            tip: tip,
          );
          expectFiniteValidRibbon(ribbon);

          final path = HighlighterCompositor.buildTipPath(
            entry.value,
            width: 20.0,
            tip: tip,
          );
          final rect = path.getBounds();
          expect(rect.isFinite, isTrue, reason: '${tip.name}/${entry.key}');
          expect(rect.width, greaterThan(0.0));
          expect(rect.height, greaterThan(0.0));
        }
      }

      // Round tip returns empty ribbon (handled by legacy centerline stroke path).
      expect(
        HighlighterTipGeometry.buildRibbon(
          const <Vec2>[Vec2(0, 0), Vec2(100, 0)],
          width: 20.0,
          tip: HighlighterTip.round,
        ).isEmpty,
        isTrue,
      );
    });

    test('Chisel 22° and Rectangle produce genuinely distinct nib geometry', () {
      const width = 24.0;

      // Vertical stroke: Rectangle has full width (24pt), Chisel 22° is slender
      // along X (~24 * sin(22°) + thickness << 24pt).
      const verticalPts = <Vec2>[Vec2(100, 20), Vec2(100, 220)];
      final rectVert = ribbonBounds(
        HighlighterTipGeometry.buildRibbon(
          verticalPts,
          width: width,
          tip: HighlighterTip.rectangle,
        ),
      );
      final chiselVert = ribbonBounds(
        HighlighterTipGeometry.buildRibbon(
          verticalPts,
          width: width,
          tip: HighlighterTip.chisel,
        ),
      );

      expect(rectVert.maxX - rectVert.minX, closeTo(width, 1e-3));
      expect(chiselVert.maxX - chiselVert.minX, lessThan(width * 0.65));

      // Horizontal stroke: Rectangle ends flush at x=20 and x=220, whereas
      // Chisel 22° overhangs cleanly with 22° beveled caps.
      const horizPts = <Vec2>[Vec2(20, 100), Vec2(220, 100)];
      final rectHoriz = ribbonBounds(
        HighlighterTipGeometry.buildRibbon(
          horizPts,
          width: width,
          tip: HighlighterTip.rectangle,
        ),
      );
      final chiselHoriz = ribbonBounds(
        HighlighterTipGeometry.buildRibbon(
          horizPts,
          width: width,
          tip: HighlighterTip.chisel,
        ),
      );

      expect(rectHoriz.minX, closeTo(20.0, 1e-3));
      expect(rectHoriz.maxX, closeTo(220.0, 1e-3));
      expect(chiselHoriz.minX, lessThan(18.0));
      expect(chiselHoriz.maxX, greaterThan(222.0));
    });
  });

  group('Zero-streak per-color compositing & early-out saveLayer check', () {
    test('overlapping same-color highlighters produce identical RGBA pixels (0 streaking) while different colors mix on light & dark paper', () async {
      const w = 220;
      const h = 140;
      const yellow = 0xFFFFE066;
      const skyBlue = 0xFF93C5FD;

      for (final isDark in const <bool>[false, true]) {
        final bg = isDark
            ? const ui.Color(0xFF1A202C)
            : const ui.Color(0xFFFFFFFF);

        for (final tip in HighlighterTip.values) {
          final strokeA = _makeHighlighterStroke(
            id: 'hl-a-${tip.name}',
            colorArgb: yellow,
            tip: tip,
            width: 28.0,
            points: const <StrokePoint>[
              StrokePoint(x: 20, y: 70, pressure: 0.5),
              StrokePoint(x: 190, y: 70, pressure: 0.5),
            ],
          );
          final strokeB = _makeHighlighterStroke(
            id: 'hl-b-${tip.name}',
            colorArgb: yellow,
            tip: tip,
            width: 28.0,
            points: const <StrokePoint>[
              StrokePoint(x: 110, y: 20, pressure: 0.5),
              StrokePoint(x: 110, y: 120, pressure: 0.5),
            ],
          );

          final rgba = await _rasterizeRgba(
            w,
            h,
            background: bg,
            paint: (canvas) {
              StrokeRenderer.drawHighlighters(
                canvas,
                <Stroke>[strokeA, strokeB],
                isDarkBackground: isDark,
                clipBounds: const ui.Rect.fromLTWH(0, 0, 220, 140),
              );
            },
          );

          // Single-stroke area on stroke A (x=50, y=70) vs overlap intersection
          // of stroke A and stroke B (x=110, y=70): MUST be exact same RGBA.
          final singlePx = _pixelAt(rgba, w, 50, 70);
          final overlapPx = _pixelAt(rgba, w, 110, 70);
          final bgPx = _pixelAt(rgba, w, 5, 5);

          expect(singlePx, isNot(equals(bgPx)));
          expect(
            overlapPx,
            equals(singlePx),
            reason:
                'Same-color overlap must have zero streaking '
                '(isDark=$isDark, tip=${tip.name})',
          );
        }

        // Also verify LIVE active highlighter crossing a COMMITTED highlighter
        // of the same color produces zero streaking.
        final committed = _makeHighlighterStroke(
          id: 'committed-yellow',
          colorArgb: yellow,
          tip: HighlighterTip.chisel,
          width: 28.0,
          points: const <StrokePoint>[
            StrokePoint(x: 20, y: 70, pressure: 0.5),
            StrokePoint(x: 190, y: 70, pressure: 0.5),
          ],
        );
        final livePts = const <StrokePoint>[
          StrokePoint(x: 110, y: 20, pressure: 0.5),
          StrokePoint(x: 110, y: 120, pressure: 0.5),
        ];
        final liveRgba = await _rasterizeRgba(
          w,
          h,
          background: bg,
          paint: (canvas) {
            StrokeRenderer.drawHighlighters(
              canvas,
              <Stroke>[committed],
              isDarkBackground: isDark,
              clipBounds: const ui.Rect.fromLTWH(0, 0, 220, 140),
            );
            HighlighterCompositor.drawActiveHighlighter(
              canvas,
              livePts,
              committed.style,
              isDarkBackground: isDark,
              clipBounds: const ui.Rect.fromLTWH(0, 0, 220, 140),
            );
          },
        );
        expect(
          _pixelAt(liveRgba, w, 110, 70),
          equals(_pixelAt(liveRgba, w, 50, 70)),
          reason:
              'Live over committed same-color must have 0 streaking (isDark=$isDark)',
        );

        // Two DIFFERENT colors MUST blend naturally at their intersection.
        final yellowStroke = _makeHighlighterStroke(
          id: 'mix-yellow',
          colorArgb: yellow,
          width: 28.0,
          points: const <StrokePoint>[
            StrokePoint(x: 20, y: 70, pressure: 0.5),
            StrokePoint(x: 190, y: 70, pressure: 0.5),
          ],
        );
        final blueStroke = _makeHighlighterStroke(
          id: 'mix-blue',
          colorArgb: skyBlue,
          width: 28.0,
          points: const <StrokePoint>[
            StrokePoint(x: 110, y: 20, pressure: 0.5),
            StrokePoint(x: 110, y: 120, pressure: 0.5),
          ],
        );
        final mixRgba = await _rasterizeRgba(
          w,
          h,
          background: bg,
          paint: (canvas) {
            StrokeRenderer.drawHighlighters(
              canvas,
              <Stroke>[yellowStroke, blueStroke],
              isDarkBackground: isDark,
              clipBounds: const ui.Rect.fromLTWH(0, 0, 220, 140),
            );
          },
        );

        final yellowOnly = _pixelAt(mixRgba, w, 50, 70);
        final blueOnly = _pixelAt(mixRgba, w, 110, 35);
        final mixed = _pixelAt(mixRgba, w, 110, 70);
        expect(mixed, isNot(equals(yellowOnly)));
        expect(mixed, isNot(equals(blueOnly)));
      }
    });

    test('executes 0 saveLayer calls when page has no highlighters, 1 tight saveLayer per color group', () {
      final penOnly = <Stroke>[
        Stroke(
          id: 'pen-1',
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 3.0,
          ),
          points: const <StrokePoint>[
            StrokePoint(x: 10, y: 10, pressure: 0.5),
            StrokePoint(x: 100, y: 40, pressure: 0.7),
          ],
        ),
      ];

      final rec0 = ui.PictureRecorder();
      final spy0 = _SaveLayerSpyCanvas(
        ui.Canvas(rec0, const ui.Rect.fromLTWH(0, 0, 595, 842)),
      );
      StrokeRenderer.drawStrokes(
        spy0,
        penOnly,
        clipBounds: const ui.Rect.fromLTWH(0, 0, 595, 842),
      );
      rec0.endRecording().dispose();
      expect(spy0.saveLayerCount, equals(0));

      // Two same-color highlighters -> exactly 1 tight saveLayer.
      final sameColor = <Stroke>[
        _makeHighlighterStroke(
          id: 'y1',
          colorArgb: 0xFFFFE066,
          points: const <StrokePoint>[
            StrokePoint(x: 50, y: 60),
            StrokePoint(x: 150, y: 60),
          ],
        ),
        _makeHighlighterStroke(
          id: 'y2',
          colorArgb: 0xFFFFE066,
          points: const <StrokePoint>[
            StrokePoint(x: 80, y: 40),
            StrokePoint(x: 80, y: 100),
          ],
        ),
      ];
      final rec1 = ui.PictureRecorder();
      final spy1 = _SaveLayerSpyCanvas(
        ui.Canvas(rec1, const ui.Rect.fromLTWH(0, 0, 595, 842)),
      );
      StrokeRenderer.drawHighlighters(
        spy1,
        sameColor,
        pathCache: StrokePathCache(),
        clipBounds: const ui.Rect.fromLTWH(0, 0, 595, 842),
      );
      rec1.endRecording().dispose();
      expect(spy1.saveLayerCount, equals(1));
      final tightRect = spy1.saveLayerBounds.single!;
      expect(tightRect.width, lessThan(250.0));
      expect(tightRect.height, lessThan(200.0));

      // Two different-color highlighters -> 2 saveLayer calls.
      final twoColors = <Stroke>[
        sameColor.first,
        _makeHighlighterStroke(
          id: 'b1',
          colorArgb: 0xFF93C5FD,
          points: const <StrokePoint>[
            StrokePoint(x: 200, y: 200),
            StrokePoint(x: 300, y: 200),
          ],
        ),
      ];
      final rec2 = ui.PictureRecorder();
      final spy2 = _SaveLayerSpyCanvas(
        ui.Canvas(rec2, const ui.Rect.fromLTWH(0, 0, 595, 842)),
      );
      StrokeRenderer.drawHighlighters(
        spy2,
        twoColors,
        clipBounds: const ui.Rect.fromLTWH(0, 0, 595, 842),
      );
      rec2.endRecording().dispose();
      expect(spy2.saveLayerCount, equals(2));
    });

    test('CommittedInkPainter skips saveLayer on pen-only documents', () {
      final controller = CanvasController(pageWidth: 595, pageHeight: 842);
      addTearDown(controller.dispose);
      controller.document.addStroke(
        Stroke(
          id: 'p1',
          style: const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.5,
          ),
          points: const <StrokePoint>[
            StrokePoint(x: 20, y: 20),
            StrokePoint(x: 120, y: 40),
          ],
        ),
      );

      final rec = ui.PictureRecorder();
      final spy = _SaveLayerSpyCanvas(
        ui.Canvas(rec, const ui.Rect.fromLTWH(0, 0, 595, 842)),
      );
      CommittedInkPainter(
        controller: controller,
        isDarkBackground: false,
      ).paint(spy, const Size(595, 842));
      rec.endRecording().dispose();
      expect(spy.saveLayerCount, equals(0));
    });
  });

  group('UI popover, preferences, INK1 v4 persistence & PDF export', () {
    testWidgets(
      'HighlighterSettingsPopover selects Round, Chisel 22°, and Rectangle via stable keys',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_hl_tips_ui_'),
        );
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir!),
            ),
          ],
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            await container.read(editorToolProvider.notifier).flushSave();
            container.dispose();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    final toolState = ref.watch(editorToolProvider);
                    final notifier = ref.read(editorToolProvider.notifier);
                    return HighlighterSettingsPopover(
                      state: toolState,
                      notifier: notifier,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          container.read(editorToolProvider).highlighterTip,
          HighlighterTip.round,
        );

        await tester.tap(find.byKey(const Key('highlighter_tip_chisel')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).highlighterTip,
          HighlighterTip.chisel,
        );
        expect(
          container
              .read(editorToolProvider)
              .toStrokeStyle(overrideMode: EditorActiveMode.highlighter)
              .highlighterTip,
          HighlighterTip.chisel,
        );

        await tester.tap(find.byKey(const Key('highlighter_tip_rectangle')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).highlighterTip,
          HighlighterTip.rectangle,
        );

        await tester.tap(find.byKey(const Key('highlighter_tip_round')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).highlighterTip,
          HighlighterTip.round,
        );

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
      },
    );

    test('EditorPreferencesStore round-trips all 3 tips and defaults legacy JSON to Round', () async {
      // Legacy preferences.json without highlighterTip key.
      final legacy = EditorPreferencesStore.fromJson(<String, dynamic>{
        'version': 1,
        'highlighterColorArgb': 0xFF86EFAC,
        'highlighterWidth': 20.0,
      });
      expect(legacy.highlighterTip, HighlighterTip.round);

      // Unknown tip name falls back safely to Round.
      final unknown = EditorPreferencesStore.fromJson(<String, dynamic>{
        'version': 1,
        'highlighterTip': 'future_tip_v2',
      });
      expect(unknown.highlighterTip, HighlighterTip.round);

      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_hl_prefs_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = EditorPreferencesStore(
        directories: AppDirectories(overrideRootDir: tempDir),
      );
      for (final tip in HighlighterTip.values) {
        await store.save(EditorToolState(highlighterTip: tip));
        final loaded = await store.load();
        expect(loaded.highlighterTip, tip);
      }
    });

    test('INK1 v4 preserves all 3 highlighter tips across codec, PageStorageService, PrecisionEraser, and ReusableElement', () async {
      expect(InkBinaryCodec.currentVersion, equals(4));

      final strokes = <Stroke>[
        _makeHighlighterStroke(
          id: 'hl-round',
          colorArgb: 0xFFFFE066,
          tip: HighlighterTip.round,
          points: const <StrokePoint>[
            StrokePoint(x: 10, y: 20, pressure: 0.5),
            StrokePoint(x: 120, y: 20, pressure: 0.5),
          ],
        ),
        _makeHighlighterStroke(
          id: 'hl-chisel',
          colorArgb: 0xFF86EFAC,
          tip: HighlighterTip.chisel,
          points: const <StrokePoint>[
            StrokePoint(x: 10, y: 60, pressure: 0.5, timestampMicros: 1000000),
            StrokePoint(x: 140, y: 60, pressure: 0.5, timestampMicros: 1008333),
          ],
        ),
        _makeHighlighterStroke(
          id: 'hl-rect',
          colorArgb: 0xFF93C5FD,
          tip: HighlighterTip.rectangle,
          points: const <StrokePoint>[
            StrokePoint(x: 10, y: 100, pressure: 0.5),
            StrokePoint(x: 140, y: 100, pressure: 0.5),
          ],
        ),
      ];

      final raw = InkBinaryCodec.encode(strokes);
      final decoded = InkBinaryCodec.decode(raw);
      expect(
        decoded.map((s) => s.style.highlighterTip).toList(),
        <HighlighterTip>[
          HighlighterTip.round,
          HighlighterTip.chisel,
          HighlighterTip.rectangle,
        ],
      );

      // Verify PageStorageService atomic save/load round-trip.
      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_hl_storage_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final storage = PageStorageService(
        directories: AppDirectories(overrideRootDir: tempDir),
      );
      final relPath = await storage.savePageStrokes(
        notebookId: 'nb1',
        pageId: 'p1',
        strokes: strokes,
      );
      final loaded = await storage.loadPageStrokes(relPath);
      expect(
        loaded.map((s) => s.style.highlighterTip).toList(),
        <HighlighterTip>[
          HighlighterTip.round,
          HighlighterTip.chisel,
          HighlighterTip.rectangle,
        ],
      );

      // Verify PrecisionEraser split fragments preserve highlighterTip.
      final split = PrecisionEraser(radius: 10.0)
          .splitStrokeByPoint(strokes[1], const Vec2(75, 60));
      expect(split, isNotNull);
      expect(split!.length, equals(2));
      for (final frag in split) {
        expect(frag.style.highlighterTip, HighlighterTip.chisel);
      }

      // Verify ReusableElement instantiation preserves highlighterTip.
      final element = ReusableElement.fromSelection(
        id: 'el-1',
        title: 'Highlight Set',
        strokes: strokes,
      );
      final inst = element.instantiateAt(center: const Vec2(200, 200));
      expect(
        inst.strokes.map((s) => s.style.highlighterTip).toList(),
        <HighlighterTip>[
          HighlighterTip.round,
          HighlighterTip.chisel,
          HighlighterTip.rectangle,
        ],
      );
    });

    test('exports valid vector PDF and rasterized page PNG with all 3 tips on light and dark backgrounds', () async {
      final strokes = <Stroke>[
        _makeHighlighterStroke(
          id: 'pdf-round',
          colorArgb: 0xFFFFE066,
          tip: HighlighterTip.round,
          points: const <StrokePoint>[
            StrokePoint(x: 40, y: 80, pressure: 0.5),
            StrokePoint(x: 240, y: 80, pressure: 0.5),
          ],
        ),
        _makeHighlighterStroke(
          id: 'pdf-chisel',
          colorArgb: 0xFF86EFAC,
          tip: HighlighterTip.chisel,
          points: const <StrokePoint>[
            StrokePoint(x: 40, y: 140, pressure: 0.5),
            StrokePoint(x: 140, y: 132, pressure: 0.5),
            StrokePoint(x: 240, y: 145, pressure: 0.5),
          ],
        ),
        _makeHighlighterStroke(
          id: 'pdf-rect',
          colorArgb: 0xFFF9A8D4,
          tip: HighlighterTip.rectangle,
          points: const <StrokePoint>[
            StrokePoint(x: 40, y: 200, pressure: 0.5),
            StrokePoint(x: 240, y: 200, pressure: 0.5),
          ],
        ),
        _makeHighlighterStroke(
          id: 'pdf-chisel-dot',
          colorArgb: 0xFFC4B5FD,
          tip: HighlighterTip.chisel,
          points: const <StrokePoint>[
            StrokePoint(x: 300, y: 140, pressure: 0.5),
          ],
        ),
      ];

      final payload = PdfBuildPayloadDto(
        title: 'OKLCH Highlighters',
        includeTemplate: true,
        includeBackgroundColor: true,
        studyTapeMode: PdfStudyTapeMode.currentState,
        whiteboardMultiPageTiling: false,
        whiteboardTileWidthPt: 595.0,
        whiteboardTileHeightPt: 842.0,
        whiteboardTileOverlapPt: 18.0,
        pages: <PreparedPdfPageDto>[
          VectorPdfPageDto(
            widthPt: 595.0,
            heightPt: 842.0,
            style: const PageStyle(
              template: PaperTemplate.blank,
              background: PageBackground.white,
            ),
            strokes: strokes,
            objects: const <PageObject>[],
            imageBytesByObjectId: const <String, Uint8List>{},
            rotationQuarterTurns: 0,
            hasPdf: false,
            pdfBackdropPngBytes: null,
            isWhiteboard: false,
          ),
          VectorPdfPageDto(
            widthPt: 595.0,
            heightPt: 842.0,
            style: const PageStyle(
              template: PaperTemplate.blank,
              background: PageBackground.dark,
            ),
            strokes: strokes,
            objects: const <PageObject>[],
            imageBytesByObjectId: const <String, Uint8List>{},
            rotationQuarterTurns: 0,
            hasPdf: false,
            pdfBackdropPngBytes: null,
            isWhiteboard: false,
          ),
        ],
      );

      final pdfBytes = await buildPdfBytesInIsolate(payload);
      expect(pdfBytes.length, greaterThan(500));
      expect(ascii.decode(pdfBytes.sublist(0, 5)), equals('%PDF-'));
      // Confirm PDF graphics states emitted Darken and Lighten blend modes.
      final pdfAscii = latin1.decode(pdfBytes);
      expect(pdfAscii, contains('/Darken'));
      expect(pdfAscii, contains('/Lighten'));

      // Rasterized PDF path produces a valid PNG too.
      final pngBytes = await PdfRasterRenderer.renderRasterizedPagePng(
        ExportablePageData(
          widthPt: 360.0,
          heightPt: 260.0,
          style: const PageStyle(
            template: PaperTemplate.blank,
            background: PageBackground.white,
          ),
          strokes: strokes,
        ),
        const PdfExportOptions(rasterizePages: true, rasterDpi: 96.0),
        null,
      );
      expect(pngBytes, isNotNull);
      expect(pngBytes!.length, greaterThan(100));
      expect(pngBytes.sublist(0, 4), equals(<int>[0x89, 0x50, 0x4E, 0x47]));
    });
  });
}
