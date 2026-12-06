import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects_layer.dart';
import 'package:ink_notes/features/editor/rendering/shape_geometry.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Extended 2D + 3D STEM Shapes — Models, Geometry, Lasso & PDF', () {
    test('PresetShapeKind exposes 12 2D shapes, 9 3D solids, and 4 STEM shapes', () {
      expect(PresetShapeKind.shapes2D.length, 12);
      expect(PresetShapeKind.shapes3D.length, 9);
      expect(PresetShapeKind.shapesStem.length, 4);
      expect(PresetShapeKind.values.length, 24);
      for (final kind in PresetShapeKind.shapes2D) {
        expect(kind.is3D, isFalse);
      }
      for (final kind in PresetShapeKind.shapes3D) {
        expect(kind.is3D, isTrue);
      }
    });

    test(
      'Backwards-compatible JSON round-trip for all 21 shapes, lineStyle, fillColorValue, and rotationRadians',
      () {
        final objects = <PageObject>[
          for (var i = 0; i < PresetShapeKind.values.length; i++)
            ShapePageObject(
              id: 'shape_$i',
              x: 20.0 + i * 5,
              y: 30.0 + i * 3,
              width: 120.0,
              height: 90.0,
              shapeKind: PresetShapeKind.values[i],
              strokeColorArgb: 0xFF2563EB,
              colorFollowsTheme: i.isEven,
              strokeWidth: 2.5,
              fillColorArgb: i % 3 == 0 ? null : 0xFF22C55E,
              lineStyle:
                  StrokeLineType.values[i % StrokeLineType.values.length],
              rotationRadians: (i - 10) * 0.17,
              zIndex: i,
            ),
        ];

        final sidecar = PageSidecarData(objects: objects);
        final decoded = PageSidecarData.decodeJson(sidecar.encodeJson());

        expect(decoded.objects.length, PresetShapeKind.values.length);
        for (var i = 0; i < PresetShapeKind.values.length; i++) {
          final orig = objects[i] as ShapePageObject;
          final roundTripped = decoded.objects[i] as ShapePageObject;
          expect(roundTripped.id, orig.id);
          expect(roundTripped.shapeKind, orig.shapeKind);
          expect(roundTripped.lineStyle, orig.lineStyle);
          expect(roundTripped.fillColorArgb, orig.fillColorArgb);
          expect(roundTripped.fillColorValue, orig.fillColorValue);
          expect(
            roundTripped.rotationRadians,
            closeTo(orig.rotationRadians, 1e-9),
          );
          expect(roundTripped.colorFollowsTheme, orig.colorFollowsTheme);
          expect(roundTripped.strokeColorArgb, orig.strokeColorArgb);
        }

        // Legacy JSON without lineStyle/rotationRadians and using fillColorValue alias
        final legacyJson = <String, Object?>{
          'type': 'shape',
          'id': 'legacy-1',
          'x': 50.0,
          'y': 60.0,
          'width': 100.0,
          'height': 80.0,
          'shapeKind': 'square',
          'strokeColorArgb': 0xFF1A1D24,
          'strokeWidth': 2.0,
          'fillColorValue': 0xFFEF4444,
        };
        final legacy = PageObject.fromJson(legacyJson) as ShapePageObject;
        expect(legacy.shapeKind, PresetShapeKind.square);
        expect(legacy.lineStyle, StrokeLineType.solid);
        expect(legacy.rotationRadians, 0.0);
        expect(legacy.fillColorArgb, 0xFFEF4444);
        expect(legacy.fillColorValue, 0xFFEF4444);
      },
    );

    test(
      'ShapeGeometry builds visible strokes for all 21 shapes and dashed hidden edges for all 9 3D solids',
      () {
        for (final kind in PresetShapeKind.values) {
          final spec = ShapeGeometry.build(
            kind: kind,
            left: 0,
            top: 0,
            right: 140,
            bottom: 110,
            strokeWidth: 2.0,
          );
          expect(
            spec.visibleStrokes,
            isNotEmpty,
            reason: '${kind.name} must produce visible strokes',
          );
          if (kind.is3D) {
            expect(
              spec.hiddenStrokes,
              isNotEmpty,
              reason:
                  '3D solid ${kind.name} must produce dashed hidden back edges',
            );
            expect(
              spec.fillPolygons,
              isNotEmpty,
              reason: '3D solid ${kind.name} must produce fill silhouette',
            );
          }
        }
      },
    );

    test(
      'EditorPreferencesStore persists shape lineStyle, fillColorArgb, and custom colors with legacy fallback',
      () async {
        final tmp = await Directory.systemTemp.createTemp('ink_shape_prefs_');
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tmp),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          if (await tmp.exists()) await tmp.delete(recursive: true);
        });
        final store = container.read(editorPreferencesStoreProvider);

        // Legacy file without new shape keys loads safely
        final legacyFile = File('${tmp.path}/preferences.json');
        await legacyFile.writeAsString(
          jsonEncode(<String, Object?>{
            'version': 1,
            'activeMode': 'shape',
            'shapeStrokeWidth': 3.5,
          }),
        );
        final loadedLegacy = await store.load();
        expect(loadedLegacy.shapeLineStyle, StrokeLineType.solid);
        expect(loadedLegacy.shapeFillColorArgb, isNull);
        expect(loadedLegacy.shapeCustomColors, isEmpty);

        // Save & reload with new shape keys
        const updated = EditorToolState(
          selectedShapeKind: PresetShapeKind.sphere,
          shapeLineStyle: StrokeLineType.dashed,
          shapeFillColorArgb: 0xFF3B82F6,
          shapeCustomColors: <int>[0xFF14B8A6],
        );
        await store.save(updated);
        final reloaded = await store.load();
        expect(reloaded.selectedShapeKind, PresetShapeKind.sphere);
        expect(reloaded.shapeLineStyle, StrokeLineType.dashed);
        expect(reloaded.shapeFillColorArgb, 0xFF3B82F6);
        expect(reloaded.shapeCustomColors, <int>[0xFF14B8A6]);

        // Pure JSON round-trip with null fill (No fill)
        final noFillJson = EditorPreferencesStore.toJson(
          updated.copyWith(clearShapeFill: true),
        );
        final decodedNoFill = EditorPreferencesStore.fromJson(noFillJson);
        expect(decodedNoFill.shapeFillColorArgb, isNull);
      },
    );

    test(
      'AdvancedLassoEngine hit-tests and rotates ShapePageObject respecting rotationRadians',
      () {
        // Wide flat rectangle rotated 90° becomes tall vertical rectangle.
        const shape = ShapePageObject(
          id: 'rot-rect',
          x: 100,
          y: 180,
          width: 200,
          height: 40,
          shapeKind: PresetShapeKind.square,
          rotationRadians: math.pi / 2,
        );
        final emptyIndex = QuadTreeSpatialIndex(
          bounds: const Rect2D(0, 0, 794, 1123),
        );

        // Center is (200, 200). After 90° rotation, it spans x:[180, 220], y:[100, 300].
        final hitRotated = AdvancedLassoEngine.selectByTap(
          point: const Vec2(200, 120),
          index: emptyIndex,
          objects: const [shape],
        );
        expect(hitRotated.objectIds, contains('rot-rect'));

        // Point that was inside unrotated rect (120, 200) is now outside rotated rect.
        final missOldArea = AdvancedLassoEngine.selectByTap(
          point: const Vec2(120, 200),
          index: emptyIndex,
          objects: const [shape],
        );
        expect(missOldArea.objectIds, isEmpty);

        // Applying an additional 45° affine rotation accumulates rotationRadians.
        final xform = Transform2D.rotationAround(
          math.pi / 4,
          const Vec2(200, 200),
        );
        final rotated = AdvancedLassoEngine.transformPageObject(shape, xform)
            as ShapePageObject;
        expect(rotated.rotationRadians, closeTo(3 * math.pi / 4, 1e-6));
      },
    );

    test(
      'PdfExportService exports rotated 2D & 3D STEM shapes with fill, No fill, and dashed/dotted borders',
      () async {
        final shapes = <PageObject>[
          const ShapePageObject(
            id: 'pdf-1',
            x: 60,
            y: 60,
            width: 140,
            height: 110,
            shapeKind: PresetShapeKind.cuboid,
            strokeColorArgb: 0xFF1D4ED8,
            colorFollowsTheme: false,
            strokeWidth: 2.2,
            fillColorArgb: 0xFF60A5FA,
            lineStyle: StrokeLineType.solid,
            rotationRadians: 0.35,
          ),
          const ShapePageObject(
            id: 'pdf-2',
            x: 240,
            y: 80,
            width: 120,
            height: 120,
            shapeKind: PresetShapeKind.sphere,
            strokeColorArgb: 0xFFDC2626,
            colorFollowsTheme: false,
            strokeWidth: 2.0,
            fillColorArgb: null, // No fill
            lineStyle: StrokeLineType.dashed,
            rotationRadians: -0.42,
          ),
          const ShapePageObject(
            id: 'pdf-3',
            x: 400,
            y: 80,
            width: 140,
            height: 100,
            shapeKind: PresetShapeKind.cartesianAxes,
            strokeColorArgb: 0xFF15803D,
            colorFollowsTheme: false,
            strokeWidth: 2.0,
            lineStyle: StrokeLineType.dotted,
            rotationRadians: 0.15,
          ),
          const ShapePageObject(
            id: 'pdf-4',
            x: 80,
            y: 260,
            width: 130,
            height: 110,
            shapeKind: PresetShapeKind.hollowCylinder,
            strokeColorArgb: 0xFF7C3AED,
            colorFollowsTheme: false,
            strokeWidth: 2.0,
            fillColorArgb: 0xFFF59E0B,
            lineStyle: StrokeLineType.solid,
            rotationRadians: 0.5,
          ),
        ];

        const exporter = PdfExportService();
        final pdfBytes = await exporter.buildPdfBytes(
          title: 'STEM Shapes Export',
          pages: [
            ExportablePageData(
              widthPt: 794,
              heightPt: 1123,
              style: const PageStyle(template: PaperTemplate.grid),
              strokes: const <Stroke>[],
              objects: shapes,
            ),
          ],
        );

        expect(pdfBytes.length, greaterThan(1000));
        expect(utf8.decode(pdfBytes.sublist(0, 5)), '%PDF-');
      },
    );
  });

  group('Shape Popover (2D/3D 2-Page Grid) — Widget Tests', () {
    testWidgets(
      'Opens ShapeSettingsPopover, switches 2D -> 3D page, selects sphere, line style, width, border & fill / No fill',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_shape_pop_'),
        );
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              AppDirectories(overrideRootDir: tempDir!),
            ),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );
        addTearDown(() async {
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
        });

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Shapes button -> activates Shape mode and opens ShapeSettingsPopover.
        final shapeBtn = find.byKey(const Key('toolbar_shape_button'));
        expect(shapeBtn, findsOneWidget);
        await tester.tap(shapeBtn);
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        // Live preview and all 12 2D shapes visible on Page 1.
        expect(find.byKey(const Key('shape_live_preview')), findsOneWidget);
        for (final kind in PresetShapeKind.shapes2D) {
          expect(find.byKey(Key('shape_kind_${kind.name}')), findsOneWidget);
        }

        // Switch to Page 2 (3D STEM solids) via clickable page dot.
        await tester.tap(find.byKey(const Key('shape_page_dot_1')));
        await tester.pumpAndSettle();
        for (final kind in PresetShapeKind.shapes3D) {
          expect(find.byKey(Key('shape_kind_${kind.name}')), findsOneWidget);
        }

        // Select Sphere 3D solid.
        await tester.tap(find.byKey(const Key('shape_kind_sphere')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).selectedShapeKind,
          PresetShapeKind.sphere,
        );

        // Select Dashed border style.
        await tester.tap(find.byKey(const Key('shape_line_style_dashed')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).shapeLineStyle,
          StrokeLineType.dashed,
        );

        // Increment border width via `+` stepper.
        final widthBefore = container.read(editorToolProvider).shapeStrokeWidth;
        await tester.tap(find.byKey(const Key('shape_width_plus')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).shapeStrokeWidth,
          greaterThan(widthBefore),
        );

        // Pick a border color swatch.
        final blueArgb = EditorToolState.penPopoverFixedPalette[1];
        await tester.tap(
          find.byKey(Key('shape_border_color_${blueArgb.toRadixString(16)}')),
        );
        await tester.pump();
        expect(container.read(editorToolProvider).shapeColorArgb, blueArgb);
        expect(
          container.read(editorToolProvider).shapeColorFollowsTheme,
          isFalse,
        );

        // Pick a fill color swatch, then reset to `No fill`.
        final greenArgb = EditorToolState.penPopoverFixedPalette[3];
        await tester.tap(
          find.byKey(Key('shape_fill_color_${greenArgb.toRadixString(16)}')),
        );
        await tester.pump();
        expect(container.read(editorToolProvider).shapeFillColorArgb, greenArgb);

        await tester.tap(find.byKey(const Key('shape_fill_none')));
        await tester.pump();
        expect(container.read(editorToolProvider).shapeFillColorArgb, isNull);

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('Canvas Shape Selection, Rotation Handle & 7-Action Floating Bar', () {
    testWidgets(
      'Renders 4 corner handles + rotation handle, rotates with Undo/Redo, and exercises all 7 floating bar actions',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final page = EditorPageSession(
          id: 'p-1',
          width: 794,
          height: 1123,
          initialObjects: const [
            ShapePageObject(
              id: 'shape-1',
              x: 240,
              y: 260,
              width: 140,
              height: 120,
              shapeKind: PresetShapeKind.cuboid,
              strokeColorArgb: 0xFF1A1D24,
              colorFollowsTheme: true,
              strokeWidth: 2.5,
              fillColorArgb: null,
              lineStyle: StrokeLineType.solid,
              rotationRadians: 0.0,
            ),
          ],
        );

        String? selectedId = 'shape-1';
        StateSetter? hostSetState;

        await tester.pumpWidget(
          ProviderScope(
            child: InkNotesApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    hostSetState = setState;
                    return SizedBox(
                      width: page.width,
                      height: page.height,
                      child: PageObjectsLayer(
                        page: page,
                        selectedObjectId: selectedId,
                        interactive: true,
                        resolveImageFile: (_) async => null,
                        onSelectObject: (id) => setState(() => selectedId = id),
                        onUpdateObject: page.updateObjectUndoable,
                        onLiveUpdateObject: page.updateObject,
                        onCommitObjectTransform: (before, after) =>
                            page.commitObjectUpdateUndoable(
                              before: before,
                              after: after,
                            ),
                        onDuplicateObject: (dup) {
                          page.addObjectUndoable(dup);
                          setState(() => selectedId = dup.id);
                        },
                        onDeleteObject: (id) {
                          page.removeObjectUndoable(id);
                          setState(() {
                            if (selectedId == id) selectedId = null;
                          });
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 4 corner resize handles + rotation handle + floating bar all present.
        expect(
          find.byKey(const ValueKey('resize_handle_tl_shape-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('resize_handle_tr_shape-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('resize_handle_bl_shape-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('resize_handle_shape-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('rotate_handle_shape-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('shape_floating_toolbar_shape-1')),
          findsOneWidget,
        );

        // Rotate via dedicated rotation handle -> updates rotationRadians + atomic Undo/Redo.
        final rotCenter = tester.getCenter(
          find.byKey(const ValueKey('rotate_handle_shape-1')),
        );
        final rotGesture = await tester.startGesture(
          rotCenter,
          kind: PointerDeviceKind.mouse,
        );
        await rotGesture.moveBy(const Offset(90, -60));
        await tester.pump();
        await rotGesture.up();
        await tester.pumpAndSettle();

        final rotatedShape = page.objectById('shape-1') as ShapePageObject;
        expect(rotatedShape.rotationRadians.abs(), greaterThan(0.25));
        expect(page.canvasController.canUndo, isTrue);

        // Undo restores 0.0, Redo restores rotated angle.
        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).rotationRadians,
          closeTo(0.0, 1e-6),
        );
        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).rotationRadians,
          closeTo(rotatedShape.rotationRadians, 1e-6),
        );

        // 1. Border Color via floating bar inline palette
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_color_shape-1')),
        );
        await tester.pumpAndSettle();
        final redArgb = EditorToolState.penPopoverFixedPalette[2];
        await tester.tap(
          find.byKey(Key('shape_bar_border_${redArgb.toRadixString(16)}')),
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).strokeColorArgb,
          redArgb,
        );
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_color_shape-1')),
        );
        await tester.pumpAndSettle();

        // 4. Border Style cycles Solid -> Dashed -> Dotted
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_style_shape-1')),
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).lineStyle,
          StrokeLineType.dashed,
        );
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_style_shape-1')),
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).lineStyle,
          StrokeLineType.dotted,
        );

        // 5. Border Width popover (`+` button)
        final beforeW =
            (page.objectById('shape-1') as ShapePageObject).strokeWidth;
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_width_shape-1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('shape_bar_width_plus')));
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).strokeWidth,
          greaterThan(beforeW),
        );
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_border_width_shape-1')),
        );
        await tester.pumpAndSettle();

        // 6. Fill Color (swatch -> then No fill)
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_fill_color_shape-1')),
        );
        await tester.pumpAndSettle();
        final fillBlue = EditorToolState.penPopoverFixedPalette[1];
        await tester.tap(
          find.byKey(Key('shape_bar_fill_${fillBlue.toRadixString(16)}')),
        );
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).fillColorArgb,
          fillBlue,
        );
        await tester.tap(find.byKey(const Key('shape_bar_fill_none')));
        await tester.pumpAndSettle();
        expect(
          (page.objectById('shape-1') as ShapePageObject).fillColorArgb,
          isNull,
        );
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_fill_color_shape-1')),
        );
        await tester.pumpAndSettle();

        // 3. Lock / Unlock
        await tester.tap(find.byKey(const ValueKey('object_lock_btn_shape-1')));
        await tester.pumpAndSettle();
        expect(page.objectById('shape-1')!.isLocked, isTrue);
        expect(
          find.byKey(const ValueKey('rotate_handle_shape-1')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('lock_badge_shape-1')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('object_lock_btn_shape-1')));
        await tester.pumpAndSettle();
        expect(page.objectById('shape-1')!.isLocked, isFalse);
        expect(
          find.byKey(const ValueKey('rotate_handle_shape-1')),
          findsOneWidget,
        );

        // 2. Duplicate + Undo/Redo
        await tester.tap(
          find.byKey(const ValueKey('shape_bar_duplicate_shape-1')),
        );
        await tester.pumpAndSettle();
        expect(page.objects.length, 2);
        final dupId = selectedId!;
        expect(dupId, isNot('shape-1'));
        final dupShape = page.objectById(dupId) as ShapePageObject;
        expect(dupShape.shapeKind, PresetShapeKind.cuboid);
        expect(dupShape.lineStyle, StrokeLineType.dotted);
        expect(
          dupShape.rotationRadians,
          closeTo(rotatedShape.rotationRadians, 1e-6),
        );

        page.canvasController.undo();
        hostSetState!(() => selectedId = 'shape-1');
        await tester.pumpAndSettle();
        expect(page.objects.length, 1);

        page.canvasController.redo();
        hostSetState!(() => selectedId = dupId);
        await tester.pumpAndSettle();
        expect(page.objects.length, 2);

        // 7. Delete + Undo/Redo
        await tester.tap(find.byKey(ValueKey('shape_bar_delete_$dupId')));
        await tester.pumpAndSettle();
        expect(page.objects.length, 1);
        expect(page.objectById(dupId), isNull);

        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(page.objects.length, 2);
        expect(page.objectById(dupId), isNotNull);

        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(page.objects.length, 1);
      },
    );
  });
}
