// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings/shape_color_sections.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings/shape_grid_section.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings/shape_settings_preview.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings/shape_stem_section.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings/shape_style_controls.dart';
import 'package:ink_notes/features/editor/presentation/widgets/shape_settings_popover.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapLocalized(Widget child, {ProviderContainer? container}) {
  final app = MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(body: Center(child: child)),
  );
  if (container == null) return app;
  return UncontrolledProviderScope(container: container, child: app);
}

Future<({ProviderContainer container, Directory tempDir})> _createToolContainer(
  WidgetTester tester,
) async {
  final tempDir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('ink_shape_modules_'),
  );
  final container = ProviderContainer(
    overrides: [
      appDirectoriesProvider.overrideWithValue(
        AppDirectories(overrideRootDir: tempDir!),
      ),
    ],
  );
  await tester.runAsync(
    () => container.read(editorToolProvider.notifier).ensureLoaded(),
  );
  return (container: container, tempDir: tempDir);
}

Future<void> _disposeToolContainer(
  WidgetTester tester,
  ProviderContainer container,
  Directory tempDir,
) async {
  await tester.runAsync(() async {
    await container.read(editorToolProvider.notifier).flushSave();
    container.dispose();
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    }
  });
}

void main() {
  group('shape_settings_preview pure helpers & painters', () {
    test(
      'ShapeSettingsPopover.iconFor matches shapeIconForKind for all kinds',
      () {
        for (final kind in PresetShapeKind.values) {
          expect(ShapeSettingsPopover.iconFor(kind), shapeIconForKind(kind));
        }
      },
    );

    test(
      'initialShapeGridPageForKind maps 3D solids to page 1 and others to 0',
      () {
        for (final kind in PresetShapeKind.shapes2D) {
          expect(initialShapeGridPageForKind(kind), 0);
        }
        for (final kind in PresetShapeKind.shapes3D) {
          expect(initialShapeGridPageForKind(kind), 1);
        }
        for (final kind in PresetShapeKind.shapesStem) {
          expect(initialShapeGridPageForKind(kind), 0);
        }
      },
    );

    test(
      'resolveShapePreviewStrokeArgb keeps contrast on dark preview surface',
      () {
        expect(
          resolveShapePreviewStrokeArgb(
            followsTheme: true,
            strokeColorArgb: 0xFF2563EB,
          ),
          0xFFF1F5F9,
        );
        expect(
          resolveShapePreviewStrokeArgb(
            followsTheme: false,
            strokeColorArgb: 0xFF1A1D24,
          ),
          0xFFF1F5F9,
        );
        expect(
          resolveShapePreviewStrokeArgb(
            followsTheme: false,
            strokeColorArgb: 0xFFDC2626,
          ),
          0xFFDC2626,
        );
      },
    );

    test('computeShapePopoverMaxWidth clamps between 240 and 420', () {
      expect(computeShapePopoverMaxWidth(200), 240.0);
      expect(computeShapePopoverMaxWidth(360), 336.0);
      expect(computeShapePopoverMaxWidth(1280), 420.0);
    });

    test(
      'ShapeMiniPainter.shouldRepaint detects all visual property changes',
      () {
        const base = ShapeMiniPainter(
          kind: PresetShapeKind.square,
          strokeColorArgb: 0xFFF1F5F9,
          strokeWidth: 2.0,
        );
        expect(base.shouldRepaint(base), isFalse);
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.circle,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 2.0,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFDC2626,
            strokeWidth: 2.0,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 4.0,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 2.0,
            fillColorArgb: 0xFF60A5FA,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 2.0,
            lineStyle: StrokeLineType.dashed,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 2.0,
            cartesianAxesMode: CartesianAxesMode.firstQuadrant,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 2.0,
            bracketOrientation: CurlyBracketOrientation.right,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const ShapeMiniPainter(
            kind: PresetShapeKind.square,
            strokeColorArgb: 0xFFF1F5F9,
            strokeWidth: 2.0,
            polylineClosed: true,
          ).shouldRepaint(base),
          isTrue,
        );

        // Zero/degenerate size guard must not throw.
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        base.paint(canvas, const Size(1.0, 1.0));
        recorder.endRecording().dispose();
      },
    );

    test(
      'SegmentLinePainter.shouldRepaint detects lineType and color changes',
      () {
        const base = SegmentLinePainter(
          lineType: StrokeLineType.solid,
          color: Colors.white,
        );
        expect(base.shouldRepaint(base), isFalse);
        expect(
          const SegmentLinePainter(
            lineType: StrokeLineType.dotted,
            color: Colors.white,
          ).shouldRepaint(base),
          isTrue,
        );
        expect(
          const SegmentLinePainter(
            lineType: StrokeLineType.solid,
            color: Color(0xFFCBD5E1),
          ).shouldRepaint(base),
          isTrue,
        );
      },
    );
  });

  group('ShapePopoverHeader & ShapeGridPager', () {
    testWidgets('switches tabs and invokes close callback', (tester) async {
      int? selectedPage;
      var closed = false;

      await tester.pumpWidget(
        _wrapLocalized(
          SizedBox(
            width: 360,
            child: ShapePopoverHeader(
              currentPage: 0,
              onSelectPage: (p) => selectedPage = p,
              onClose: () => closed = true,
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('shape_page_tab_1')));
      expect(selectedPage, 1);

      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(closed, isTrue);
    });

    testWidgets('switches 2D -> 3D page via dots and selects shapes', (
      tester,
    ) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      var currentPage = 0;
      PresetShapeKind? selectedKind;

      await tester.pumpWidget(
        _wrapLocalized(
          StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 360,
              child: ShapeGridPager(
                pageController: controller,
                currentPage: currentPage,
                selectedKind: selectedKind ?? PresetShapeKind.square,
                onPageChanged: (p) => setState(() => currentPage = p),
                onSelectPage: (p) {
                  setState(() => currentPage = p);
                  controller.jumpToPage(p);
                },
                onSelectKind: (k) => setState(() => selectedKind = k),
              ),
            ),
          ),
        ),
      );

      for (final kind in PresetShapeKind.shapes2D) {
        expect(find.byKey(Key('shape_kind_${kind.name}')), findsOneWidget);
      }

      await tester.tap(find.byKey(const Key('shape_page_dot_1')));
      await tester.pumpAndSettle();

      for (final kind in PresetShapeKind.shapes3D) {
        expect(find.byKey(Key('shape_kind_${kind.name}')), findsOneWidget);
      }

      await tester.tap(find.byKey(const Key('shape_kind_cone')));
      await tester.pump();
      expect(selectedKind, PresetShapeKind.cone);
    });
  });

  group('ShapeStemSection', () {
    test('stemShapeTileKey keeps cartesianAxes distinct from 2D grid key', () {
      expect(
        stemShapeTileKey(PresetShapeKind.cartesianAxes),
        const Key('shape_stem_cartesianAxes'),
      );
      expect(
        stemShapeTileKey(PresetShapeKind.vector),
        const Key('shape_kind_vector'),
      );
      expect(
        stemShapeTileKey(PresetShapeKind.curlyBracket),
        const Key('shape_kind_curlyBracket'),
      );
      expect(
        stemShapeTileKey(PresetShapeKind.polyline),
        const Key('shape_kind_polyline'),
      );
    });

    testWidgets('exposes contextual options for axes, bracket, and polyline', (
      tester,
    ) async {
      final env = await _createToolContainer(tester);
      addTearDown(
        () => _disposeToolContainer(tester, env.container, env.tempDir),
      );

      await tester.pumpWidget(
        _wrapLocalized(
          Consumer(
            builder: (context, ref, _) {
              final state = ref.watch(editorToolProvider);
              final notifier = ref.read(editorToolProvider.notifier);
              return SizedBox(
                width: 360,
                child: ShapeStemSection(state: state, notifier: notifier),
              );
            },
          ),
          container: env.container,
        ),
      );

      // Select Cartesian Axes -> quadrant chips appear.
      await tester.tap(find.byKey(const Key('shape_stem_cartesianAxes')));
      await tester.pump();
      expect(find.byKey(const Key('shape_axes_fourQuadrant')), findsOneWidget);
      expect(find.byKey(const Key('shape_axes_firstQuadrant')), findsOneWidget);
      await tester.tap(find.byKey(const Key('shape_axes_firstQuadrant')));
      await tester.pump();
      expect(
        env.container.read(editorToolProvider).cartesianAxesMode,
        CartesianAxesMode.firstQuadrant,
      );

      // Select Curly Bracket -> 4 orientation chips appear.
      await tester.tap(find.byKey(const Key('shape_kind_curlyBracket')));
      await tester.pump();
      for (final orientation in CurlyBracketOrientation.values) {
        expect(
          find.byKey(Key('shape_bracket_${orientation.name}')),
          findsOneWidget,
        );
      }
      await tester.tap(find.byKey(const Key('shape_bracket_top')));
      await tester.pump();
      expect(
        env.container.read(editorToolProvider).curlyBracketOrientation,
        CurlyBracketOrientation.top,
      );

      // Select Polyline -> Open / Closed chips appear.
      await tester.tap(find.byKey(const Key('shape_kind_polyline')));
      await tester.pump();
      expect(find.byKey(const Key('shape_polyline_open')), findsOneWidget);
      expect(find.byKey(const Key('shape_polyline_closed')), findsOneWidget);
      await tester.tap(find.byKey(const Key('shape_polyline_closed')));
      await tester.pump();
      expect(env.container.read(editorToolProvider).polylineClosed, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('ShapeLineStyleSelector, ShapeBorderWidthControl & Color Sections', () {
    testWidgets('line style and border width controls update values', (
      tester,
    ) async {
      var lineStyle = StrokeLineType.solid;
      var width = 2.5;

      await tester.pumpWidget(
        _wrapLocalized(
          StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ShapeLineStyleSelector(
                    selectedStyle: lineStyle,
                    onSelect: (lt) => setState(() => lineStyle = lt),
                  ),
                  ShapeBorderWidthControl(
                    strokeWidth: width,
                    onChanged: (w) => setState(() => width = w),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('shape_line_style_dotted')));
      await tester.pump();
      expect(lineStyle, StrokeLineType.dotted);

      await tester.tap(find.byKey(const Key('shape_width_plus')));
      await tester.pump();
      expect(width, closeTo(3.0, 1e-9));

      await tester.tap(find.byKey(const Key('shape_width_minus')));
      await tester.pump();
      expect(width, closeTo(2.5, 1e-9));
    });

    testWidgets('border and fill color sections trigger all swatch callbacks', (
      tester,
    ) async {
      const customArgb = 0xFF9333EA;
      var adaptiveTapped = false;
      int? selectedBorder;
      int? removedBorderCustom;
      var borderAddTapped = false;
      var borderWheelTapped = false;
      int? selectedFill = 0xFF2563EB;
      int? removedFillCustom;
      var fillWheelTapped = false;

      await tester.pumpWidget(
        _wrapLocalized(
          SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShapeBorderColorSection(
                  followsTheme: false,
                  selectedColorArgb: EditorToolState.penPopoverFixedPalette[0],
                  customColors: const [customArgb],
                  onSelectAdaptive: () => adaptiveTapped = true,
                  onSelectColor: (c) => selectedBorder = c,
                  onRemoveCustomColor: (c) => removedBorderCustom = c,
                  onOpenAddCustomPicker: () => borderAddTapped = true,
                  onOpenColorWheel: () => borderWheelTapped = true,
                ),
                ShapeFillColorSection(
                  selectedFillColorArgb: selectedFill,
                  customColors: const [customArgb],
                  onSelectFillColor: (c) => selectedFill = c,
                  onRemoveCustomColor: (c) => removedFillCustom = c,
                  onOpenColorWheel: () => fillWheelTapped = true,
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('shape_border_color_adaptive')));
      expect(adaptiveTapped, isTrue);

      final fixedArgb = EditorToolState.penPopoverFixedPalette[2];
      await tester.tap(
        find.byKey(Key('shape_border_color_${fixedArgb.toRadixString(16)}')),
      );
      expect(selectedBorder, fixedArgb);

      await tester.longPress(
        find.byKey(Key('shape_border_custom_${customArgb.toRadixString(16)}')),
      );
      expect(removedBorderCustom, customArgb);

      await tester.tap(find.byKey(const Key('shape_border_add_custom_color')));
      expect(borderAddTapped, isTrue);

      await tester.tap(find.byKey(const Key('shape_border_color_wheel')));
      expect(borderWheelTapped, isTrue);

      await tester.tap(find.byKey(const Key('shape_fill_none')));
      expect(selectedFill, isNull);

      await tester.longPress(
        find.byKey(Key('shape_fill_custom_${customArgb.toRadixString(16)}')),
      );
      expect(removedFillCustom, customArgb);

      await tester.tap(find.byKey(const Key('shape_fill_color_wheel')));
      expect(fillWheelTapped, isTrue);
    });

    testWidgets(
      'ShapeSettingsPopover initializes on 3D page when 3D shape active',
      (tester) async {
        final env = await _createToolContainer(tester);
        addTearDown(
          () => _disposeToolContainer(tester, env.container, env.tempDir),
        );

        env.container
            .read(editorToolProvider.notifier)
            .setSelectedShapeKind(PresetShapeKind.cylinder);

        var closed = false;
        await tester.pumpWidget(
          _wrapLocalized(
            Consumer(
              builder: (context, ref, _) => ShapeSettingsPopover(
                state: ref.watch(editorToolProvider),
                notifier: ref.read(editorToolProvider.notifier),
                onClose: () => closed = true,
              ),
            ),
            container: env.container,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('shape_settings_popover')), findsOneWidget);
        expect(find.byKey(const Key('shape_live_preview')), findsOneWidget);
        expect(find.byKey(const Key('shape_kind_cylinder')), findsOneWidget);

        await tester.tap(find.byIcon(Icons.close_rounded));
        expect(closed, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
