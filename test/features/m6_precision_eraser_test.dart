// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/precision_eraser.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/state/canvas_controller.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Stroke _makeHorizontalStroke({
  required String id,
  double y = 100.0,
  double startX = 0.0,
  double endX = 200.0,
  int steps = 20,
  StrokeStyle? style,
  int zIndex = 0,
  double startPressure = 0.2,
  double endPressure = 1.0,
}) {
  final pts = <StrokePoint>[];
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    pts.add(
      StrokePoint(
        x: startX + (endX - startX) * t,
        y: y,
        pressure: startPressure + (endPressure - startPressure) * t,
        tiltX: 0.1 + 0.4 * t,
        tiltY: 0.2 + 0.3 * t,
        timestampMicros: (t * 100000).round(),
      ),
    );
  }
  return Stroke(
    id: id,
    style:
        style ??
        const StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF1D4ED8,
          baseWidth: 3.2,
          opacity: 1.0,
          lineType: StrokeLineType.dashed,
        ),
    points: pts,
    zIndex: zIndex,
  );
}

void main() {
  group('Milestone 6: PrecisionEraser pure-Dart splitting engine', () {
    test(
      'cutting the middle of a multi-point stroke splits into 2 clean strokes',
      () {
        final doc = PageInkDocument();
        final original = _makeHorizontalStroke(
          id: 's_mid',
          startX: 0,
          endX: 200,
          y: 100,
          steps: 20,
          zIndex: 7,
        );
        doc.addStroke(original);

        var counter = 0;
        final eraser = PrecisionEraser(
          radius: 10.0,
          idGenerator: () => 'frag_${++counter}',
        );

        final res = eraser.erasePoint(const Vec2(100, 100), doc.spatialIndex);
        expect(res.removedStrokeIds, equals(<String>['s_mid']));
        expect(res.addedStrokes.length, equals(2));

        final left = res.addedStrokes[0];
        final right = res.addedStrokes[1];

        // Exact boundary cuts at x = 90 and x = 110.
        expect(left.points.first.x, closeTo(0.0, 1e-4));
        expect(left.points.last.x, closeTo(90.0, 1e-3));
        expect(right.points.first.x, closeTo(110.0, 1e-3));
        expect(right.points.last.x, closeTo(200.0, 1e-4));

        // Style, zIndex, and interpolated pressure/tilt preserved accurately.
        for (final frag in res.addedStrokes) {
          expect(frag.style, equals(original.style));
          expect(frag.zIndex, equals(7));
          expect(frag.points.length, greaterThanOrEqualTo(2));
        }
        // Pressure ramped linearly 0.2..1.0 across x=0..200 => at x=90: 0.2+0.45*0.8 = 0.56.
        expect(left.points.last.pressure, closeTo(0.56, 1e-3));
        // At x=110: 0.2+0.55*0.8 = 0.64.
        expect(right.points.first.pressure, closeTo(0.64, 1e-3));
      },
    );

    test('cutting a 2-point straight line (e.g. Hold-to-Shape) splits cleanly into 2', () {
      final doc = PageInkDocument();
      final line = _makeHorizontalStroke(
        id: 's_line',
        startX: 0,
        endX: 200,
        y: 50,
        steps: 1, // Only 2 endpoints!
        startPressure: 0.4,
        endPressure: 0.8,
      );
      doc.addStroke(line);

      final eraser = PrecisionEraser(radius: 15.0);
      final res = eraser.eraseSegment(
        const Vec2(100, 10),
        const Vec2(100, 90),
        doc.spatialIndex,
      );

      expect(res.removedStrokeIds, equals(<String>['s_line']));
      expect(res.addedStrokes.length, equals(2));
      expect(res.addedStrokes[0].points.first.x, closeTo(0.0, 1e-4));
      expect(res.addedStrokes[0].points.last.x, closeTo(85.0, 1e-3));
      expect(res.addedStrokes[1].points.first.x, closeTo(115.0, 1e-3));
      expect(res.addedStrokes[1].points.last.x, closeTo(200.0, 1e-4));
    });

    test('cutting at the start or end trims into 1 shortened stroke', () {
      final doc = PageInkDocument();
      final sHead = _makeHorizontalStroke(
        id: 's_head',
        y: 50,
        startX: 0,
        endX: 100,
      );
      final sTail = _makeHorizontalStroke(
        id: 's_tail',
        y: 150,
        startX: 0,
        endX: 100,
      );
      doc.addStroke(sHead);
      doc.addStroke(sTail);

      final eraser = PrecisionEraser(radius: 12.0);

      // Trim head of sHead (x <= 12).
      final headRes = eraser.erasePoint(const Vec2(0, 50), doc.spatialIndex);
      expect(headRes.removedStrokeIds, equals(<String>['s_head']));
      expect(headRes.addedStrokes.length, equals(1));
      expect(headRes.addedStrokes.first.points.first.x, closeTo(12.0, 1e-3));
      expect(headRes.addedStrokes.first.points.last.x, closeTo(100.0, 1e-3));

      // Trim tail of sTail (x >= 88).
      final tailRes = eraser.erasePoint(const Vec2(100, 150), doc.spatialIndex);
      expect(tailRes.removedStrokeIds, equals(<String>['s_tail']));
      expect(tailRes.addedStrokes.length, equals(1));
      expect(tailRes.addedStrokes.first.points.first.x, closeTo(0.0, 1e-3));
      expect(tailRes.addedStrokes.first.points.last.x, closeTo(88.0, 1e-3));
    });

    test(
      'erasing an entire stroke produces 0 fragments (including 1-point dots)',
      () {
        final doc = PageInkDocument();
        final shortStroke = _makeHorizontalStroke(
          id: 's_short',
          startX: 45,
          endX: 55,
          y: 50,
          steps: 4,
        );
        final dotStroke = Stroke(
          id: 's_dot',
          style: const StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF000000,
            baseWidth: 2.0,
          ),
          points: const <StrokePoint>[StrokePoint(x: 50, y: 50)],
        );
        doc.addStroke(shortStroke);
        doc.addStroke(dotStroke);

        final eraser = PrecisionEraser(radius: 15.0);
        final res = eraser.erasePoint(const Vec2(50, 50), doc.spatialIndex);

        expect(
          res.removedStrokeIds.toSet(),
          equals(<String>{'s_short', 's_dot'}),
        );
        expect(res.addedStrokes, isEmpty);
      },
    );

    test('filters out degenerate sub-pixel / 1-point micro-fragments', () {
      final doc = PageInkDocument();
      // Stroke spans x=0..100; erasing at x=90.5 with radius=10 leaves only 0.5px tail at right.
      final stroke = _makeHorizontalStroke(
        id: 's_micro',
        startX: 0,
        endX: 100,
        y: 60,
        steps: 10,
      );
      doc.addStroke(stroke);

      final eraser = PrecisionEraser(radius: 10.0, minFragmentLength: 1.0);
      final res = eraser.erasePoint(const Vec2(90.5, 60), doc.spatialIndex);

      expect(res.removedStrokeIds, equals(<String>['s_micro']));
      // Only the left fragment [0..80.5] survives; right 0.5px dust is discarded!
      expect(res.addedStrokes.length, equals(1));
      expect(res.addedStrokes.first.points.first.x, closeTo(0.0, 1e-3));
      expect(res.addedStrokes.first.points.last.x, closeTo(80.5, 1e-3));
    });

    test(
      'eraseHighlightersOnly cuts highlighters while leaving pen ink untouched',
      () {
        final doc = PageInkDocument();
        final pen = _makeHorizontalStroke(
          id: 'pen_1',
          y: 80,
          startX: 0,
          endX: 150,
          style: const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF1A1D24,
            baseWidth: 2.5,
          ),
        );
        final hi = _makeHorizontalStroke(
          id: 'hi_1',
          y: 80,
          startX: 0,
          endX: 150,
          style: const StrokeStyle(
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFFE066,
            baseWidth: 16.0,
            opacity: 0.38,
          ),
        );
        doc.addStroke(pen);
        doc.addStroke(hi);

        final eraser = PrecisionEraser(
          radius: 10.0,
          eraseHighlightersOnly: true,
        );
        final res = eraser.erasePoint(const Vec2(75, 80), doc.spatialIndex);

        expect(res.removedStrokeIds, equals(<String>['hi_1']));
        expect(res.addedStrokes.length, equals(2));
        expect(res.addedStrokes.every((s) => s.style.isHighlighter), isTrue);
      },
    );

    test('spatial pre-check skips distant strokes cleanly', () {
      final doc = PageInkDocument();
      for (var i = 0; i < 60; i++) {
        doc.addStroke(
          _makeHorizontalStroke(
            id: 'far_$i',
            y: 400.0 + i * 5.0,
            startX: 0,
            endX: 200,
          ),
        );
      }
      final eraser = PrecisionEraser(radius: 10.0);
      final res = eraser.eraseSegment(
        const Vec2(10, 20),
        const Vec2(180, 20),
        doc.spatialIndex,
      );
      expect(res.hasChanges, isFalse);
    });
  });

  group('Milestone 6: Atomic Undo/Redo, Cancel Rollback, Hover & Auto-Deselect', () {
    test('multi-step precision erase gesture commits ONE atomic Undo/Redo step', () {
      final ctrl = CanvasController();
      addTearDown(ctrl.dispose);

      final s1 = _makeHorizontalStroke(
        id: 'orig_1',
        y: 100,
        startX: 0,
        endX: 200,
      );
      final s2 = _makeHorizontalStroke(
        id: 'orig_2',
        y: 160,
        startX: 80,
        endX: 100,
        steps: 4,
      );
      ctrl.document.addStroke(s1);
      ctrl.document.addStroke(s2);
      expect(ctrl.document.strokeCount, equals(2));

      const precisionTool = EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.precision,
        eraserRadius: 12.0,
      );

      // Single continuous erase gesture:
      // 1) Down cuts orig_1 at x=60 -> 2 fragments
      // 2) Move re-cuts the right fragment of orig_1 at x=140 -> 3 fragments total
      // 3) Move sweeps down across orig_2 (80..100) -> completely erases orig_2
      ctrl.startPointer(
        pointerId: 1,
        pagePos: const Vec2(60, 100),
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.stylus,
        toolState: precisionTool,
      );
      expect(ctrl.document.strokeCount, equals(3));

      ctrl.updatePointer(
        pointerId: 1,
        pagePos: const Vec2(140, 100),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 16000,
        kind: PointerDeviceKind.stylus,
      );
      // Swept capsule from (60,100) to (140,100) cuts [48..152] leaving 2 fragments + orig_2.
      expect(ctrl.document.strokeCount, equals(3));

      ctrl.updatePointer(
        pointerId: 1,
        pagePos: const Vec2(90, 160),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 32000,
        kind: PointerDeviceKind.stylus,
      );
      // orig_2 (80..100) completely erased -> 2 fragments remain from orig_1.
      expect(ctrl.document.strokeCount, equals(2));

      var callbackCount = 0;
      var lastDidErase = false;
      ctrl.pageObjects.onEraseGestureCompleted =
          ({required bool didErase, required bool wasForcedEraser}) {
            callbackCount++;
            lastDidErase = didErase;
          };

      ctrl.endPointer(
        pointerId: 1,
        pagePos: const Vec2(90, 160),
        pressure: 0.5,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 48000,
      );

      expect(callbackCount, equals(1));
      expect(lastDidErase, isTrue);

      final postEraseIds = ctrl.document.strokes.map((s) => s.id).toSet();
      expect(postEraseIds.length, equals(2));
      expect(postEraseIds.contains('orig_1'), isFalse);
      expect(postEraseIds.contains('orig_2'), isFalse);

      // ONE single Undo restores BOTH original strokes and removes all fragments.
      ctrl.undo();
      expect(ctrl.document.strokeCount, equals(2));
      expect(
        ctrl.document.strokes.map((s) => s.id).toSet(),
        equals(<String>{'orig_1', 'orig_2'}),
      );

      // ONE single Redo restores the exact post-erase fragments.
      ctrl.redo();
      expect(ctrl.document.strokeCount, equals(2));
      expect(
        ctrl.document.strokes.map((s) => s.id).toSet(),
        equals(postEraseIds),
      );
    });

    test('cancelPointer mid-precision-erase reverts all fragments cleanly', () {
      final ctrl = CanvasController();
      addTearDown(ctrl.dispose);

      ctrl.document.addStroke(
        _makeHorizontalStroke(id: 'keep_me', y: 100, startX: 0, endX: 200),
      );
      final initialUndoCount = ctrl.document.canUndo;
      expect(initialUndoCount, isTrue);

      const precisionTool = EditorToolState(
        activeMode: EditorActiveMode.strokeEraser,
        eraserMode: EraserMode.precision,
        eraserRadius: 10.0,
      );

      ctrl.startPointer(
        pointerId: 2,
        pagePos: const Vec2(100, 100),
        pressure: 0.5,
        hasHardwarePressure: false,
        tiltX: 0,
        tiltY: 0,
        timestampMicros: 1000,
        kind: PointerDeviceKind.touch,
        toolState: precisionTool,
      );
      expect(ctrl.document.strokeCount, equals(2));

      // Second finger arrives -> cancelPointer rolls back completely.
      ctrl.cancelPointer(2);
      expect(ctrl.document.strokeCount, equals(1));
      expect(ctrl.document.strokes.single.id, equals('keep_me'));
    });

    test('hover cursor updates radius and mode without mutating strokes', () {
      final ctrl = CanvasController();
      addTearDown(ctrl.dispose);

      expect(ctrl.eraserCursor, isNull);
      ctrl.updateEraserHover(
        const Vec2(120, 240),
        radius: 28.0,
        mode: EraserMode.precision,
      );
      expect(ctrl.eraserCursor, equals(const Vec2(120, 240)));
      expect(ctrl.eraserRadius, equals(28.0));
      expect(ctrl.eraserCursorMode, equals(EraserMode.precision));
      expect(ctrl.isEraserActivelyDragging, isFalse);

      ctrl.clearEraserHover();
      expect(ctrl.eraserCursor, isNull);
    });
  });

  group(
    'Milestone 6: Eraser Preferences Persistence & Auto-Deselect State',
    () {
      late Directory tempDir;
      late AppDirectories dirs;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('ink_notes_m6_prefs_');
        dirs = AppDirectories(overrideRootDir: tempDir);
      });

      tearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      test(
        'persists eraserMode, eraserRadius, highlightersOnly, and autoDeselect',
        () async {
          final container1 = ProviderContainer(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
          );
          final notifier1 = container1.read(editorToolProvider.notifier);
          await notifier1.ensureLoaded();

          notifier1.selectMode(EditorActiveMode.highlighter);
          notifier1.selectMode(EditorActiveMode.strokeEraser);
          notifier1.setEraserMode(EraserMode.precision);
          notifier1.setEraserRadius(24.0);
          notifier1.setEraseHighlightersOnly(true);
          notifier1.setEraserAutoDeselect(true);
          await notifier1.flushSave();
          container1.dispose();

          final container2 = ProviderContainer(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
          );
          addTearDown(container2.dispose);
          final notifier2 = container2.read(editorToolProvider.notifier);
          await notifier2.ensureLoaded();

          final restored = container2.read(editorToolProvider);
          expect(restored.activeMode, equals(EditorActiveMode.strokeEraser));
          expect(
            restored.lastWritingMode,
            equals(EditorActiveMode.highlighter),
          );
          expect(restored.eraserMode, equals(EraserMode.precision));
          expect(restored.eraserRadius, closeTo(24.0, 1e-6));
          expect(restored.eraseHighlightersOnly, isTrue);
          expect(restored.eraserAutoDeselect, isTrue);

          // Auto-deselect restores the previous writing tool (highlighter).
          notifier2.returnToPreviousWritingTool();
          expect(
            container2.read(editorToolProvider).activeMode,
            equals(EditorActiveMode.highlighter),
          );
          await notifier2.flushSave();
        },
      );

      test(
        'legacy preferences.json without M6 keys falls back cleanly',
        () async {
          final file = await dirs.preferencesFile();
          await file.parent.create(recursive: true);
          await file.writeAsString(
            '{"version":1,"activeMode":"pencil","lastPenMode":"pencil","eraserRadius":14}',
            flush: true,
          );

          final loaded = await EditorPreferencesStore(directories: dirs).load();
          expect(loaded.eraserMode, equals(EraserMode.wholeStroke));
          expect(loaded.eraserAutoDeselect, isFalse);
          expect(loaded.lastWritingMode, equals(EditorActiveMode.pencil));
          expect(loaded.eraserRadius, closeTo(14.0, 1e-6));
        },
      );
    },
  );

  group('Milestone 6: EraserSettingsPopover Widget Integration', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ink_notes_m6_widget_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets(
      'tapping Eraser opens popover on second tap and updates all M6 options',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold)),
        );

        final eraserBtn = find.byKey(const Key('toolbar_eraser_button'));
        expect(eraserBtn, findsOneWidget);

        // 1st tap: activates Eraser without popping menu immediately.
        await tester.tap(eraserBtn);
        await tester.pump();
        expect(
          container.read(editorToolProvider).activeMode,
          equals(EditorActiveMode.strokeEraser),
        );
        expect(find.byKey(const Key('eraser_settings_popover')), findsNothing);

        // 2nd tap on already-selected Eraser: opens compact popover.
        await tester.tap(eraserBtn);
        await tester.pump();
        expect(
          find.byKey(const Key('eraser_settings_popover')),
          findsOneWidget,
        );

        // Switch to Precision mode.
        await tester.tap(find.byKey(const Key('eraser_mode_precision')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).eraserMode,
          equals(EraserMode.precision),
        );

        // Pick size preset L (28 pt).
        await tester.tap(find.byKey(const Key('eraser_size_l')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).eraserRadius,
          closeTo(28.0, 1e-6),
        );

        // Toggle Erase Highlighters Only.
        await tester.tap(
          find.byKey(const Key('eraser_highlighters_only_switch')),
        );
        await tester.pump();
        expect(
          container.read(editorToolProvider).eraseHighlightersOnly,
          isTrue,
        );

        // Toggle Auto-Deselect.
        await tester.tap(find.byKey(const Key('eraser_auto_deselect_switch')));
        await tester.pump();
        expect(container.read(editorToolProvider).eraserAutoDeselect, isTrue);

        // Flush debounced preferences write inside runAsync before FakeAsync
        // advances past the 350ms debounce timer.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
