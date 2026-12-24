// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_study_tape_body.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_image_raster_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_selection_overlay.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_page_objects_layer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_panel.dart';
import 'package:ink_notes/features/editor/rendering/page_canvas_painters.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(Widget child, {required AppDirectories dirs}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(localeOverride: const Locale('en'), home: child),
  );
}

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

ZoomboxPanelLabels _labelsFrom(BuildContext context) {
  final l10n = AppLocalizations.of(context)!;
  return ZoomboxPanelLabels(
    title: l10n.zoomboxTitle,
    moveLeftTooltip: l10n.zoomboxMoveLeftTooltip,
    moveRightTooltip: l10n.zoomboxMoveRightTooltip,
    carriageReturnTooltip: l10n.zoomboxCarriageReturnTooltip,
    autoAdvanceTooltip: l10n.zoomboxAutoAdvanceTooltip,
    autoAdvanceLabel: l10n.zoomboxAutoAdvanceLabel,
    zoomOutTooltip: l10n.zoomboxZoomOutTooltip,
    zoomInTooltip: l10n.zoomboxZoomInTooltip,
    closeTooltip: l10n.zoomboxCloseTooltip,
  );
}

List<PageObject> _buildSampleObjects() => const <PageObject>[
  ImagePageObject(
    id: 'img_1',
    x: 30.0,
    y: 95.0,
    width: 90.0,
    height: 60.0,
    zIndex: 0,
    imageRelPath: 'assets/sample.png',
  ),
  TextPageObject(
    id: 'text_1',
    x: 40.0,
    y: 105.0,
    width: 180.0,
    height: 70.0,
    zIndex: 1,
    text: '☑ Rich Heading\n☐ Next step',
    fontSize: 15.0,
    fontFamily: TextObjectFontFamily.serif,
    backgroundColorValue: 0xFFFEF3C7,
    borderColorValue: 0xFFD97706,
    highlightColorValue: 0x55FDE047,
    spans: <TextStyleSpan>[
      TextStyleSpan(
        start: 2,
        end: 6,
        isBold: true,
        isItalic: true,
        colorValue: 0xFF1D4ED8,
      ),
      TextStyleSpan(start: 17, end: 21, isBold: true, colorValue: 0xFFDC2626),
    ],
  ),
  StickyNotePageObject(
    id: 'sticky_1',
    x: 110.0,
    y: 110.0,
    width: 110.0,
    height: 80.0,
    zIndex: 2,
    text: 'Formula note',
    noteColor: StickyNoteColor.yellow,
  ),
  ShapePageObject(
    id: 'shape_1',
    x: 60.0,
    y: 120.0,
    width: 100.0,
    height: 50.0,
    zIndex: 3,
    shapeKind: PresetShapeKind.roundedRect,
    strokeColorArgb: 0xFF2563EB,
    fillColorArgb: 0x222563EB,
  ),
  EquationPageObject(
    id: 'eq_1',
    x: 150.0,
    y: 100.0,
    width: 120.0,
    height: 48.0,
    zIndex: 4,
    latex: r'\int_0^1 x^2\,dx',
  ),
  TapePageObject(
    id: 'tape_1',
    x: 70.0,
    y: 135.0,
    width: 120.0,
    height: 32.0,
    zIndex: 5,
    isRevealed: false,
    label: 'Hidden proof',
  ),
  InternalLinkPageObject(
    id: 'link_1',
    x: 180.0,
    y: 130.0,
    width: 130.0,
    height: 36.0,
    zIndex: 6,
    targetPageIndex: 2,
    label: 'Theorem 3',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ZoomboxPanel PageObject parity', () {
    testWidgets(
      '1. renders all PageObject types in exact z-order with strict read-through isolation and hiddenObjectIds support',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 520));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync(
          'inknotes_zoombox_parity_1_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final page = EditorPageSession(
          id: 'parity-page-1',
          width: 595.0,
          height: 842.0,
          initialObjects: _buildSampleObjects(),
        );
        addTearDown(page.dispose);

        final controller = ZoomboxController(
          pageSize: const Size(595.0, 842.0),
          magnification: 2.5,
          initialTargetRect: const Rect.fromLTWH(20.0, 90.0, 300.0, 120.0),
        )..setEnabled(true);
        addTearDown(controller.dispose);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        Future<void> pumpPanel({
          Set<String> hiddenObjectIds = const <String>{},
        }) async {
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    width: 900.0,
                    height: 300.0,
                    child: Builder(
                      builder: (context) => ZoomboxPanel(
                        controller: controller,
                        page: page,
                        toolState: const EditorToolState(
                          activeMode: EditorActiveMode.ballpoint,
                          holdToShapeEnabled: false,
                        ),
                        zoomNotifier: zoomNotifier,
                        resolveImageFile: (_) async => null,
                        labels: _labelsFrom(context),
                        onClose: () {},
                        hiddenObjectIds: hiddenObjectIds,
                      ),
                    ),
                  ),
                ),
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();
        }

        await pumpPanel();

        final panelFinder = find.byKey(const Key('zoombox_panel'));
        final objectsLayerFinder = find.descendant(
          of: panelFinder,
          matching: find.byKey(const Key('zoombox_page_objects_layer')),
        );
        expect(objectsLayerFinder, findsOneWidget);

        // ImagePageObject is rendered in Layer 1c (beneath ink) and NOT
        // duplicated inside ZoomboxPageObjectsLayer.
        expect(
          find.descendant(
            of: panelFinder,
            matching: find.byKey(const ValueKey('img_raster_img_1')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: objectsLayerFinder,
            matching: find.byKey(const ValueKey('zoombox_obj_img_1')),
          ),
          findsNothing,
        );

        // All 6 non-image PageObject types are mounted inside ZoomboxPageObjectsLayer.
        for (final id in const <String>[
          'text_1',
          'sticky_1',
          'shape_1',
          'eq_1',
          'tape_1',
          'link_1',
        ]) {
          expect(
            find.descendant(
              of: objectsLayerFinder,
              matching: find.byKey(ValueKey('zoombox_obj_$id')),
            ),
            findsOneWidget,
            reason: 'Expected $id to render inside ZoomboxPageObjectsLayer',
          );
        }

        // Verify TextPageObject renders formatted rich-text spans + box chrome.
        final textObjFinder = find.descendant(
          of: objectsLayerFinder,
          matching: find.byKey(const ValueKey('zoombox_obj_text_1')),
        );
        final richTextWidget = tester.widget<RichText>(
          find
              .descendant(of: textObjFinder, matching: find.byType(RichText))
              .first,
        );
        final rootSpan = richTextWidget.text as TextSpan;
        expect(rootSpan.toPlainText(), '☑ Rich Heading\n☐ Next step');
        expect(rootSpan.children, isNotNull);
        final allLeafSpans = <TextSpan>[];
        void collect(InlineSpan span) {
          if (span is TextSpan) {
            if (span.text != null && span.text!.isNotEmpty) {
              allLeafSpans.add(span);
            }
            if (span.children != null) {
              for (final c in span.children!) {
                collect(c);
              }
            }
          }
        }

        collect(rootSpan);
        // Checked checklist line applies strikethrough + muted alpha while
        // preserving rich bold/italic span overrides.
        expect(
          allLeafSpans.any(
            (s) =>
                s.text == 'Rich' &&
                s.style?.fontWeight == FontWeight.w700 &&
                s.style?.fontStyle == FontStyle.italic &&
                s.style?.decoration == TextDecoration.lineThrough,
          ),
          isTrue,
        );
        // Unchecked line preserves exact custom span color and bold weight.
        expect(
          allLeafSpans.any(
            (s) =>
                s.text == 'Next' &&
                s.style?.fontWeight == FontWeight.w700 &&
                s.style?.color == const Color(0xFFDC2626),
          ),
          isTrue,
        );
        final decoratedBox = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: textObjFinder,
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final boxDec = decoratedBox.decoration as BoxDecoration;
        expect(boxDec.color, const Color(0xFFFEF3C7));
        expect(boxDec.border, isNotNull);

        // Verify strict read-through: zero TextField, zero selection overlay,
        // zero handles, and wrapped in RepaintBoundary + IgnorePointer + ExcludeFocus.
        expect(
          find.descendant(of: panelFinder, matching: find.byType(TextField)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: panelFinder,
            matching: find.byType(PageObjectSelectionOverlay),
          ),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: objectsLayerFinder,
            matching: find.byType(IgnorePointer),
          ),
          findsWidgets,
        );
        expect(
          find.ancestor(
            of: objectsLayerFinder,
            matching: find.byType(ExcludeFocus),
          ),
          findsWidgets,
        );
        expect(
          find.ancestor(
            of: objectsLayerFinder,
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );

        // Verify exact Z-order inside ZoomboxPageContentStack:
        // PageImageRasterLayer < CommittedInk(pens) < ZoomboxPageObjectsLayer < ActiveOverlayPainter.
        final contentStack = tester.widget<Stack>(
          find
              .descendant(
                of: find.byType(ZoomboxPageContentStack),
                matching: find.byType(Stack),
              )
              .first,
        );
        int indexOfMatching(bool Function(Widget w) predicate) =>
            contentStack.children.indexWhere(predicate);

        final imgIdx = indexOfMatching(
          (w) => w is RepaintBoundary && w.child is PageImageRasterLayer,
        );
        final penIdx = indexOfMatching(
          (w) =>
              w is RepaintBoundary &&
              w.child is CustomPaint &&
              (w.child! as CustomPaint).painter is CommittedInkPainter &&
              ((w.child! as CustomPaint).painter! as CommittedInkPainter)
                      .layer ==
                  CommittedInkLayer.pensOnly,
        );
        final objIdx = indexOfMatching((w) => w is ZoomboxPageObjectsLayer);
        final activeIdx = indexOfMatching(
          (w) =>
              w is RepaintBoundary &&
              w.child is IgnorePointer &&
              (w.child! as IgnorePointer).child is CustomPaint &&
              ((w.child! as IgnorePointer).child! as CustomPaint).painter
                  is ActiveOverlayPainter,
        );
        expect(imgIdx, greaterThanOrEqualTo(0));
        expect(penIdx, greaterThan(imgIdx));
        expect(objIdx, greaterThan(penIdx));
        expect(activeIdx, greaterThan(objIdx));

        // Verify hiddenObjectIds filters both image and non-image objects.
        await pumpPanel(hiddenObjectIds: const <String>{'img_1', 'shape_1'});
        expect(
          find.descendant(
            of: panelFinder,
            matching: find.byKey(const ValueKey('img_raster_img_1')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: objectsLayerFinder,
            matching: find.byKey(const ValueKey('zoombox_obj_shape_1')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: objectsLayerFinder,
            matching: find.byKey(const ValueKey('zoombox_obj_text_1')),
          ),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      '2. syncs geometric Transform with ZoomboxController pan/zoom (2.0x -> 4.0x) and updates immediately on sidecarRevision / Undo',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 520));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync(
          'inknotes_zoombox_parity_2_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final page = EditorPageSession(
          id: 'parity-page-2',
          width: 595.0,
          height: 842.0,
          initialObjects: _buildSampleObjects(),
        );
        addTearDown(page.dispose);

        final controller = ZoomboxController(
          pageSize: const Size(595.0, 842.0),
          magnification: 2.0,
          initialTargetRect: const Rect.fromLTWH(20.0, 90.0, 280.0, 110.0),
        )..setEnabled(true);
        addTearDown(controller.dispose);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 900.0,
                  height: 300.0,
                  child: Builder(
                    builder: (context) => ZoomboxPanel(
                      controller: controller,
                      page: page,
                      toolState: const EditorToolState(
                        activeMode: EditorActiveMode.ballpoint,
                        holdToShapeEnabled: false,
                      ),
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                      labels: _labelsFrom(context),
                      onClose: () {},
                    ),
                  ),
                ),
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final surfaceSize = tester
            .getRect(find.byKey(const Key('zoombox_writing_surface')))
            .size;

        void expectTransformMatchesPageToPanel() {
          final transformWidget = tester.widget<Transform>(
            find.byKey(const Key('zoombox_page_transform')),
          );
          final matrix = transformWidget.transform;
          final samplePagePt = const Offset(120.0, 140.0);
          final transformed = MatrixUtils.transformPoint(matrix, samplePagePt);
          final expected = controller.pageToPanel(samplePagePt, surfaceSize);
          expect(transformed.dx, closeTo(expected.dx, 1e-4));
          expect(transformed.dy, closeTo(expected.dy, 1e-4));
        }

        expectTransformMatchesPageToPanel();
        final scaleAt2x = tester
            .widget<Transform>(find.byKey(const Key('zoombox_page_transform')))
            .transform
            .getMaxScaleOnAxis();

        // Move Zoombox target frame -> Transform updates in sync.
        controller.moveTargetBy(const Offset(45.0, 30.0));
        await tester.pump();
        expectTransformMatchesPageToPanel();

        // Zoom from 2.0x to 4.0x -> Transform scale increases cleanly and stays
        // aligned with ZoomboxController.pageToPanel.
        controller.setMagnification(4.0, adjustTargetRect: true);
        await tester.pump();
        final scaleAt4x = tester
            .widget<Transform>(find.byKey(const Key('zoombox_page_transform')))
            .transform
            .getMaxScaleOnAxis();
        expect(scaleAt4x, greaterThan(scaleAt2x * 1.5));
        expectTransformMatchesPageToPanel();

        // Toggle Study Tape revealed state -> reflected immediately inside Zoombox.
        final tapePaintFinder = find.descendant(
          of: find.byKey(const ValueKey('zoombox_obj_tape_1')),
          matching: find.byType(CustomPaint),
        );
        StudyTapePainter readTapePainter() =>
            tester.widget<CustomPaint>(tapePaintFinder.first).painter!
                as StudyTapePainter;

        expect(readTapePainter().isRevealed, isFalse);
        page.toggleStudyTapeRevealed('tape_1');
        await tester.pump();
        expect(readTapePainter().isRevealed, isTrue);

        // Add object via undoable action, then Undo & Redo -> Zoombox updates immediately.
        const addedShape = ShapePageObject(
          id: 'undo_shape',
          x: 90.0,
          y: 120.0,
          width: 60.0,
          height: 40.0,
          shapeKind: PresetShapeKind.circle,
        );
        page.addObjectUndoable(addedShape);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('zoombox_obj_undo_shape')),
          findsOneWidget,
        );

        page.canvasController.undo();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('zoombox_obj_undo_shape')),
          findsNothing,
        );

        page.canvasController.redo();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('zoombox_obj_undo_shape')),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      '3. stylus writing directly over TextPageObject, ShapePageObject, and TapePageObject maps via panelToPage with zero focus or tap interference',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 520));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync(
          'inknotes_zoombox_parity_3_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final page = EditorPageSession(
          id: 'parity-page-3',
          width: 595.0,
          height: 842.0,
          initialObjects: _buildSampleObjects(),
        );
        addTearDown(page.dispose);

        final controller = ZoomboxController(
          pageSize: const Size(595.0, 842.0),
          magnification: 2.5,
          autoAdvanceEnabled: false,
          initialTargetRect: const Rect.fromLTWH(20.0, 90.0, 300.0, 120.0),
        )..setEnabled(true);
        addTearDown(controller.dispose);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 900.0,
                  height: 300.0,
                  child: Builder(
                    builder: (context) => ZoomboxPanel(
                      controller: controller,
                      page: page,
                      toolState: const EditorToolState(
                        activeMode: EditorActiveMode.ballpoint,
                        holdToShapeEnabled: false,
                      ),
                      zoomNotifier: zoomNotifier,
                      resolveImageFile: (_) async => null,
                      labels: _labelsFrom(context),
                      onClose: () {},
                    ),
                  ),
                ),
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        final surfaceRect = tester.getRect(
          find.byKey(const Key('zoombox_writing_surface')),
        );
        final surfaceSize = surfaceRect.size;

        // Draw a stylus stroke starting directly inside TextPageObject ('text_1':
        // x: 40..220, y: 105..175), crossing ShapePageObject ('shape_1') and
        // TapePageObject ('tape_1': x: 70..190, y: 135..167).
        const pageStart = Offset(55.0, 125.0);
        const pageEnd = Offset(155.0, 150.0);
        final localStart = controller.pageToPanel(pageStart, surfaceSize);
        final localEnd = controller.pageToPanel(pageEnd, surfaceSize);

        final sidecarRevBefore = page.sidecarRevision.value;
        final gesture = await tester.startGesture(
          surfaceRect.topLeft + localStart,
          kind: PointerDeviceKind.stylus,
        );
        const steps = 8;
        for (var i = 1; i <= steps; i++) {
          final pt = Offset.lerp(localStart, localEnd, i / steps)!;
          await gesture.moveTo(surfaceRect.topLeft + pt);
          await tester.pump(const Duration(milliseconds: 12));
        }
        await gesture.up();
        await tester.pump();

        // Stroke committed accurately at mapped page coordinates.
        expect(page.canvasController.document.strokes, hasLength(1));
        final committed = page.canvasController.document.strokes.single;
        expect(committed.points.first.x, closeTo(pageStart.dx, 4.0));
        expect(committed.points.first.y, closeTo(pageStart.dy, 4.0));
        expect(committed.points.last.x, closeTo(pageEnd.dx, 4.0));
        expect(committed.points.last.y, closeTo(pageEnd.dy, 4.0));

        // Objects were never mutated, focused, or toggled during stylus stroke.
        expect(page.sidecarRevision.value, sidecarRevBefore);
        final tapeAfter = page.objectById('tape_1')! as TapePageObject;
        expect(tapeAfter.isRevealed, isFalse);

        final primaryFocus = FocusManager.instance.primaryFocus;
        final panelElement = tester.element(
          find.byKey(const Key('zoombox_panel')),
        );
        var focusInsidePanel = false;
        if (primaryFocus?.context != null) {
          primaryFocus!.context!.visitAncestorElements((ancestor) {
            if (ancestor == panelElement) {
              focusInsidePanel = true;
              return false;
            }
            return true;
          });
        }
        expect(focusInsidePanel, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      '4. clips partially off-frame and rotated objects cleanly with zero layout overflow on tablet Portrait and Landscape viewports',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync(
          'inknotes_zoombox_parity_4_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final page = EditorPageSession(
          id: 'parity-page-4',
          width: 595.0,
          height: 842.0,
          initialObjects: <PageObject>[
            ..._buildSampleObjects(),
            const TextPageObject(
              id: 'edge_rotated_text',
              x: -20.0,
              y: 80.0,
              width: 240.0,
              height: 90.0,
              rotationRadians: 0.45,
              text: 'Partially off-frame rotated text spanning Zoombox edge',
              backgroundColorValue: 0xFFE0E7FF,
              borderColorValue: 0xFF4F46E5,
            ),
            const StickyNotePageObject(
              id: 'edge_sticky',
              x: 240.0,
              y: 140.0,
              width: 180.0,
              height: 140.0,
              rotationRadians: -0.35,
              text: 'Overlapping right/bottom Zoombox clip edge',
            ),
          ],
        );
        addTearDown(page.dispose);

        final controller = ZoomboxController(
          pageSize: const Size(595.0, 842.0),
          magnification: 3.0,
          initialTargetRect: const Rect.fromLTWH(0.0, 90.0, 260.0, 100.0),
        )..setEnabled(true);
        addTearDown(controller.dispose);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        const viewports = <({String label, Size size, double dockHeight})>[
          (label: 'tablet Portrait', size: Size(768, 1024), dockHeight: 320.0),
          (label: 'tablet Landscape', size: Size(1280, 800), dockHeight: 272.0),
        ];

        for (final vp in viewports) {
          await tester.binding.setSurfaceSize(vp.size);
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: Column(
                  children: [
                    const Expanded(child: SizedBox.expand()),
                    SizedBox(
                      height: vp.dockHeight,
                      child: Builder(
                        builder: (context) => ZoomboxPanel(
                          controller: controller,
                          page: page,
                          toolState: const EditorToolState(
                            activeMode: EditorActiveMode.ballpoint,
                            holdToShapeEnabled: false,
                          ),
                          zoomNotifier: zoomNotifier,
                          resolveImageFile: (_) async => null,
                          labels: _labelsFrom(context),
                          onClose: () {},
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'No overflow/layout exception on ${vp.label}',
          );

          final writingSurface = find.byKey(
            const Key('zoombox_writing_surface'),
          );
          final pageTransform = find.byKey(const Key('zoombox_page_transform'));
          expect(writingSurface, findsOneWidget);
          expect(pageTransform, findsOneWidget);

          // Strict ClipRect guards the writing surface around the transformed
          // page stack so partially off-frame/rotated objects never paint outside.
          final clipBetween = find.descendant(
            of: writingSurface,
            matching: find.ancestor(
              of: pageTransform,
              matching: find.byType(ClipRect),
            ),
          );
          expect(
            clipBetween,
            findsWidgets,
            reason: 'Expected ClipRect clipping Zoombox surface on ${vp.label}',
          );
        }

        await tester.binding.setSurfaceSize(null);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
