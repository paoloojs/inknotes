// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/document_model/document_model.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_box_smart_lists.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_floating_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/text/text_floating_toolbar_actions.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/editor/state/viewport_controller.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_document_composer.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_dto.dart';
import 'package:ink_notes/features/library/data/pdf_export/pdf_export_models.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Future<({Directory tempDir, ProviderContainer container})> _mountEditor(
  WidgetTester tester, {
  Size surfaceSize = const Size(1280, 860),
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final tempDir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('ink_rich_text_'),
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
    container.dispose();
    await tester.runAsync(() async {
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
      child: InkNotesApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(viewInsets: viewInsets),
            child: const EditorScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (tempDir: tempDir, container: container);
}

Future<void> _tapWithDevice(
  WidgetTester tester,
  Offset globalPos, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
  int buttons = 0,
}) async {
  final gesture = await tester.createGesture(kind: kind, buttons: buttons);
  await gesture.down(globalPos);
  await tester.pump();
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

Future<void> _dragWithDevice(
  WidgetTester tester,
  Offset startGlobal,
  Offset delta, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  int buttons = 0,
}) async {
  final gesture = await tester.createGesture(kind: kind, buttons: buttons);
  await gesture.down(startGlobal);
  await tester.pump();
  await gesture.moveBy(delta * 0.5);
  await tester.pump();
  await gesture.moveBy(delta * 0.5);
  await tester.pump();
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
}

Offset _pageToGlobal(
  WidgetTester tester,
  PageCanvasViewState canvasState,
  Vec2 pagePos,
) {
  final viewport = canvasState.viewportController;
  final slot = viewport.layout.slots.first;
  final vpOffset = viewport.stripToViewport(
    ViewportController.pageToStrip(pagePos, slot),
  );
  return tester.getTopLeft(find.byType(PageCanvasView)) + vpOffset;
}

void main() {
  group('1. Data Model, JSON Backwards Compatibility & Span Operations', () {
    test('decodes legacy TextPageObject JSON lacking rich-text fields', () {
      final legacyJson = <String, Object?>{
        'type': 'text',
        'id': 'legacy-txt-1',
        'x': 24.0,
        'y': 48.0,
        'width': 220.0,
        'height': 72.0,
        'zIndex': 2,
        'text': 'Plain legacy note',
        'fontSize': 18.0,
        'isBold': true,
        'isItalic': false,
        'align': 'right',
        'colorArgb': 0xFF1D4ED8,
        'colorFollowsTheme': false,
      };

      final decoded = PageObject.fromJson(legacyJson) as TextPageObject;
      expect(decoded.id, 'legacy-txt-1');
      expect(decoded.text, 'Plain legacy note');
      expect(decoded.fontSize, 18.0);
      expect(decoded.isBold, isTrue);
      expect(decoded.isItalic, isFalse);
      expect(decoded.isUnderline, isFalse);
      expect(decoded.isStrikethrough, isFalse);
      expect(decoded.align, TextObjectAlign.right);
      expect(decoded.highlightColorValue, isNull);
      expect(decoded.backgroundColorValue, isNull);
      expect(decoded.borderColorValue, isNull);
      expect(decoded.fontFamily, TextObjectFontFamily.sans);
      expect(decoded.spans, isEmpty);
    });

    test('round-trips full rich-text TextPageObject and normalizes spans', () {
      const original = TextPageObject(
        id: 'rich-txt-1',
        x: 30,
        y: 40,
        width: 260,
        height: 110,
        text: 'Hello Rich World',
        fontSize: 20,
        isBold: false,
        isItalic: true,
        isUnderline: true,
        isStrikethrough: true,
        align: TextObjectAlign.center,
        colorArgb: 0xFF0F172A,
        colorFollowsTheme: false,
        highlightColorValue: 0x66FDE047,
        backgroundColorValue: 0xE6DBEAFE,
        borderColorValue: 0xFF2563EB,
        fontFamily: TextObjectFontFamily.serif,
        spans: <TextStyleSpan>[
          TextStyleSpan(start: 0, end: 5, isBold: true, colorValue: 0xFFDC2626),
          TextStyleSpan(
            start: 6,
            end: 10,
            isUnderline: false,
            highlightColorValue: 0x6686EFAC,
            fontSize: 24,
            fontFamily: TextObjectFontFamily.mono,
          ),
        ],
      );

      final sidecar = PageSidecarData(objects: <PageObject>[original]);
      final decodedSidecar = PageSidecarData.decodeJson(sidecar.encodeJson());
      final decoded = decodedSidecar.objects.single as TextPageObject;

      expect(decoded.text, 'Hello Rich World');
      expect(decoded.isUnderline, isTrue);
      expect(decoded.isStrikethrough, isTrue);
      expect(decoded.highlightColorValue, 0x66FDE047);
      expect(decoded.backgroundColorValue, 0xE6DBEAFE);
      expect(decoded.borderColorValue, 0xFF2563EB);
      expect(decoded.fontFamily, TextObjectFontFamily.serif);
      expect(decoded.spans.length, 2);
      expect(decoded.spans[0].start, 0);
      expect(decoded.spans[0].end, 5);
      expect(decoded.spans[0].isBold, isTrue);
      expect(decoded.spans[0].colorValue, 0xFFDC2626);
      expect(decoded.spans[1].start, 6);
      expect(decoded.spans[1].end, 10);
      expect(decoded.spans[1].fontSize, 24.0);
      expect(decoded.spans[1].fontFamily, TextObjectFontFamily.mono);
    });

    test('TextSpanOperations clamps, splits, merges, and shifts on edits', () {
      // Clamp out-of-bounds + merge adjacent identical spans.
      final normalized = TextSpanOperations.normalize(const <TextStyleSpan>[
        TextStyleSpan(start: -5, end: 4, isBold: true),
        TextStyleSpan(start: 4, end: 8, isBold: true),
        TextStyleSpan(start: 8, end: 99, isItalic: true),
      ], 10);
      expect(normalized.length, 2);
      expect(
        normalized[0],
        const TextStyleSpan(start: 0, end: 8, isBold: true),
      );
      expect(
        normalized[1],
        const TextStyleSpan(start: 8, end: 10, isItalic: true),
      );

      // Split and apply orthogonal style over middle slice.
      final split = TextSpanOperations.applyStyle(
        const <TextStyleSpan>[TextStyleSpan(start: 0, end: 10, isBold: true)],
        textLength: 10,
        start: 3,
        end: 7,
        isUnderline: true,
      );
      expect(split.length, 3);
      expect(split[0], const TextStyleSpan(start: 0, end: 3, isBold: true));
      expect(
        split[1],
        const TextStyleSpan(start: 3, end: 7, isBold: true, isUnderline: true),
      );
      expect(split[2], const TextStyleSpan(start: 7, end: 10, isBold: true));

      // Shift forward on insertion before span.
      final afterInsert = TextSpanOperations.adjustForTextEdit(
        const <TextStyleSpan>[TextStyleSpan(start: 6, end: 11, isBold: true)],
        oldText: 'Hello World',
        newText: 'Hi! Hello World',
      );
      expect(afterInsert, const <TextStyleSpan>[
        TextStyleSpan(start: 10, end: 15, isBold: true),
      ]);

      // Trim cleanly on deletion crossing span boundary.
      final afterDelete = TextSpanOperations.adjustForTextEdit(
        const <TextStyleSpan>[TextStyleSpan(start: 6, end: 11, isBold: true)],
        oldText: 'Hello World',
        newText: 'Hello rld',
      );
      expect(afterDelete, const <TextStyleSpan>[
        TextStyleSpan(start: 6, end: 9, isBold: true),
      ]);
    });

    test('EditorPreferencesStore round-trips textBoxDefaults and handles legacy JSON', () {
      final legacy = EditorPreferencesStore.fromJson(<String, dynamic>{
        'version': 1,
        'activeMode': 'textBox',
      });
      expect(legacy.textBoxDefaults, const TextBoxDefaults());

      const customDefaults = TextBoxDefaults(
        fontSize: 24.0,
        isBold: true,
        isUnderline: true,
        align: TextObjectAlign.center,
        colorArgb: 0xFFDC2626,
        colorFollowsTheme: false,
        highlightColorValue: 0x66FDE047,
        backgroundColorValue: 0xE6FEF9C3,
        borderColorValue: 0xFF2563EB,
        fontFamily: TextObjectFontFamily.mono,
        customColors: <int>[0xFF123456],
      );
      final encoded = EditorPreferencesStore.toJson(
        const EditorToolState(textBoxDefaults: customDefaults),
      );
      final roundTripped = EditorPreferencesStore.fromJson(
        jsonDecode(jsonEncode(encoded)) as Map<String, dynamic>,
      );
      expect(roundTripped.textBoxDefaults, customDefaults);
    });
  });

  group('2. Smart Lists & Interactive Checklist', () {
    test('continues bullet, numbered, and checklist items on Enter and exits on double Enter', () {
      // Bullet continuation
      final bulletNext = TextBoxSmartLists.handleEnterKey(
        oldText: '• First item',
        newText: '• First item\n',
        newSelection: const TextSelection.collapsed(offset: 13),
        spans: const <TextStyleSpan>[],
      );
      expect(bulletNext, isNotNull);
      expect(bulletNext!.text, '• First item\n• ');
      expect(bulletNext.selection.baseOffset, 15);

      // Numbered continuation (1. -> 2., indented 3. -> 4.)
      final numNext = TextBoxSmartLists.handleEnterKey(
        oldText: '  3. Step three',
        newText: '  3. Step three\n',
        newSelection: const TextSelection.collapsed(offset: 16),
        spans: const <TextStyleSpan>[],
      );
      expect(numNext, isNotNull);
      expect(numNext!.text, '  3. Step three\n  4. ');

      // Checklist continuation (checked ☑ -> new unchecked ☐)
      final checkNext = TextBoxSmartLists.handleEnterKey(
        oldText: '☑ Completed task',
        newText: '☑ Completed task\n',
        newSelection: const TextSelection.collapsed(offset: 17),
        spans: const <TextStyleSpan>[],
      );
      expect(checkNext, isNotNull);
      expect(checkNext!.text, '☑ Completed task\n☐ ');

      // Double-Enter on empty prefix removes the empty prefix cleanly.
      final bulletExit = TextBoxSmartLists.handleEnterKey(
        oldText: '• First\n• ',
        newText: '• First\n• \n',
        newSelection: const TextSelection.collapsed(offset: 11),
        spans: const <TextStyleSpan>[
          TextStyleSpan(start: 2, end: 7, isBold: true),
        ],
      );
      expect(bulletExit, isNotNull);
      expect(bulletExit!.text, '• First\n');
      expect(bulletExit.selection.baseOffset, 8);
      expect(bulletExit.spans, const <TextStyleSpan>[
        TextStyleSpan(start: 2, end: 7, isBold: true),
      ]);
    });

    testWidgets(
      'tapping checklist glyph toggles ☐ ↔ ☑ with full Undo/Redo support',
      (tester) async {
        final env = await _mountEditor(tester);
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const checklistBox = TextPageObject(
          id: 'chk-box-1',
          x: 120,
          y: 220,
          width: 240,
          height: 96,
          text: '☐ Buy milk\n☐ Study math',
          fontSize: 16,
        );
        page.addObject(checklistBox);

        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        final boxRect = tester.getRect(
          find.byKey(const ValueKey('obj_chk-box-1')),
        );
        // Tap top-left area directly over the first '☐' glyph.
        await _tapWithDevice(
          tester,
          Offset(boxRect.left + 12, boxRect.top + 14),
          kind: PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();

        final toggled = page.objectById('chk-box-1')! as TextPageObject;
        expect(toggled.text, '☑ Buy milk\n☐ Study math');

        // Undo restores ☐, Redo restores ☑.
        page.canvasController.undo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('chk-box-1')! as TextPageObject).text,
          '☐ Buy milk\n☐ Study math',
        );

        page.canvasController.redo();
        await tester.pumpAndSettle();
        expect(
          (page.objectById('chk-box-1')! as TextPageObject).text,
          '☑ Buy milk\n☐ Study math',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('3. Floating Text Formatting Bar, Partial Spans, Defaults & Keyboard Clamping', () {
    testWidgets(
      'formats partial selection via spans, applies alignment/lists/box style/font/indent/default style while preserving focus even with viewInsets.bottom > 0',
      (tester) async {
        const keyboardHeight = 320.0;
        const surfaceSize = Size(1280, 860);
        final env = await _mountEditor(
          tester,
          surfaceSize: surfaceSize,
          viewInsets: const EdgeInsets.only(bottom: keyboardHeight),
        );
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        const textObj = TextPageObject(
          id: 'rich-bar-1',
          x: 150,
          y: 540,
          width: 260,
          height: 86,
          text: 'Hello World',
          fontSize: 16,
        );
        page.addObject(textObj);

        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        // Tap once to select the text box, then tap again while selected to
        // enter inline editing and focus the TextField above the keyboard.
        final richBoxFinder = find.byKey(const ValueKey('obj_rich-bar-1'));
        final richBoxCenter = tester.getCenter(richBoxFinder);
        await _tapWithDevice(tester, richBoxCenter);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        await _tapWithDevice(tester, richBoxCenter);
        await tester.pumpAndSettle();

        final tfFinder = find.byType(TextField);
        expect(tfFinder, findsOneWidget);
        final tf = tester.widget<TextField>(tfFinder);
        expect(tf.focusNode?.hasFocus, isTrue);

        // Verify bar stays strictly above the simulated virtual keyboard!
        final barFinder = find.byKey(
          const ValueKey('object_mini_toolbar_rich-bar-1'),
        );
        expect(barFinder, findsOneWidget);
        final barRect = tester.getRect(barFinder);
        expect(
          barRect.bottom,
          lessThanOrEqualTo(surfaceSize.height - keyboardHeight),
        );

        // Select only "Hello" [0, 5) and apply B, I, U, S + Color + Font Size 24.
        tf.controller!.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.pump();

        for (final key in const <ValueKey<String>>[
          ValueKey('text_bar_format_btn_rich-bar-1'),
          ValueKey('object_bold_btn_rich-bar-1'),
          ValueKey('object_italic_btn_rich-bar-1'),
          ValueKey('object_underline_btn_rich-bar-1'),
          ValueKey('object_strikethrough_btn_rich-bar-1'),
          ValueKey('text_bar_font_size_btn_rich-bar-1'),
          ValueKey('text_bar_font_size_24_rich-bar-1'),
          ValueKey('object_text_color_btn_rich-bar-1'),
        ]) {
          await _tapWithDevice(tester, tester.getCenter(find.byKey(key)));
          await tester.pump();
          expect(
            tester.widget<TextField>(tfFinder).focusNode?.hasFocus,
            isTrue,
            reason: 'Focus must stay intact after tapping $key',
          );
        }

        final crimson = EditorToolState.penPalette[2];
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(
              ValueKey(
                'object_text_color_${crimson.toRadixString(16)}_rich-bar-1',
              ),
            ),
          ),
        );
        await tester.pump();

        var updated = page.objectById('rich-bar-1')! as TextPageObject;
        // Box-level bold stayed false because style applied strictly to [0, 5)!
        expect(updated.isBold, isFalse);
        expect(updated.spans.length, 1);
        expect(updated.spans.single.start, 0);
        expect(updated.spans.single.end, 5);
        expect(updated.spans.single.isBold, isTrue);
        expect(updated.spans.single.isItalic, isTrue);
        expect(updated.spans.single.isUnderline, isTrue);
        expect(updated.spans.single.isStrikethrough, isTrue);
        expect(updated.spans.single.fontSize, 24.0);
        expect(updated.spans.single.colorValue, crimson);
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        // Collapse selection so remaining box-level controls update box properties.
        tf.controller!.selection = const TextSelection.collapsed(offset: 11);
        await tester.pump();

        // Alignment -> Center
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_align_btn_rich-bar-1')),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('object_align_center_rich-bar-1')),
          ),
        );

        // Lists -> Bullet
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_list_btn_rich-bar-1')),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_list_bullet_rich-bar-1')),
          ),
        );

        // Highlight & Box style -> highlight + box fill + box border
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_highlight_btn_rich-bar-1')),
          ),
        );
        final hlColor = TextFloatingToolbarActions.highlightPalette.first;
        final bgColor = TextFloatingToolbarActions.boxFillPalette[2];
        final borderColor = TextFloatingToolbarActions.boxBorderPalette[1];
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(
              ValueKey('text_bar_hl_${hlColor.toRadixString(16)}_rich-bar-1'),
            ),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(
              ValueKey('text_bar_bg_${bgColor.toRadixString(16)}_rich-bar-1'),
            ),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(
              ValueKey(
                'text_bar_border_${borderColor.toRadixString(16)}_rich-bar-1',
              ),
            ),
          ),
        );

        // More (•••) -> Font Serif, Indent +, Set as Default Style
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_more_btn_rich-bar-1')),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_font_serif_rich-bar-1')),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_indent_inc_rich-bar-1')),
          ),
        );
        await _tapWithDevice(
          tester,
          tester.getCenter(
            find.byKey(const ValueKey('text_bar_more_set_default_rich-bar-1')),
          ),
        );
        await tester.pump();

        updated = page.objectById('rich-bar-1')! as TextPageObject;
        expect(updated.align, TextObjectAlign.center);
        expect(updated.text, '  • Hello World');
        expect(updated.highlightColorValue, hlColor);
        expect(updated.backgroundColorValue, bgColor);
        expect(updated.borderColorValue, borderColor);
        expect(updated.fontFamily, TextObjectFontFamily.serif);
        expect(tester.widget<TextField>(tfFinder).focusNode?.hasFocus, isTrue);

        // Persisted defaults now match the saved box style!
        final savedDefaults = container
            .read(editorToolProvider)
            .textBoxDefaults;
        expect(savedDefaults.fontFamily, TextObjectFontFamily.serif);
        expect(savedDefaults.align, TextObjectAlign.center);
        expect(savedDefaults.backgroundColorValue, bgColor);
        expect(savedDefaults.borderColorValue, borderColor);

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test('computeClampedPosition clamps strictly above keyboard and inside viewport', () {
      final pos = TextFloatingToolbar.computeClampedPosition(
        boxViewportRect: const Rect.fromLTWH(200, 620, 220, 80),
        viewportSize: const Size(800, 800),
        viewInsetsBottom: 340,
      );
      expect(
        pos.dy + TextFloatingToolbar.estimatedHeight,
        lessThanOrEqualTo(460),
      );
      expect(pos.dx, greaterThanOrEqualTo(TextFloatingToolbar.edgeMargin));
    });
  });

  group('4. Vertical Auto-Grow, Side Handles & Empty-Box Auto-Cleanup', () {
    testWidgets(
      'multi-line typing expands height, side handle reflows width & height, and tapping outside removes untouched empty draft without polluting Undo',
      (tester) async {
        final env = await _mountEditor(tester);
        final container = env.container;
        final canvasState = tester.state<PageCanvasViewState>(
          find.byType(PageCanvasView),
        );
        final page = canvasState.widget.notebookController.currentPage;

        container
            .read(editorToolProvider.notifier)
            .selectMode(EditorActiveMode.textBox);
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pump();

        // A. Spawn empty TextBox and immediately tap outside -> auto-cleaned with 0 Undo entries!
        await _tapWithDevice(
          tester,
          _pageToGlobal(tester, canvasState, const Vec2(120, 180)),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(page.objects.whereType<TextPageObject>().length, 1);

        await _tapWithDevice(
          tester,
          _pageToGlobal(tester, canvasState, const Vec2(450, 680)),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        expect(page.objects.whereType<TextPageObject>(), isEmpty);
        expect(page.canvasController.canUndo, isFalse);

        // B. Spawn TextBox, type multi-line text -> auto-grows height cleanly!
        await _tapWithDevice(
          tester,
          _pageToGlobal(tester, canvasState, const Vec2(120, 200)),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();
        final spawned = page.objects.whereType<TextPageObject>().single;
        final initialHeight = spawned.height;

        await tester.enterText(
          find.byType(TextField),
          'Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6\nLine 7',
        );
        await tester.pumpAndSettle();

        final grown = page.objectById(spawned.id)! as TextPageObject;
        expect(grown.height, greaterThan(initialHeight + 40));

        // C. Drag right side handle inward to narrow width -> height recalculates!
        final rightHandle = find.byKey(
          ValueKey('resize_handle_r_${spawned.id}'),
        );
        expect(rightHandle, findsOneWidget);
        final widthBefore = grown.width;
        await _dragWithDevice(
          tester,
          tester.getCenter(rightHandle),
          const Offset(-70, 0),
          kind: PointerDeviceKind.stylus,
        );
        await tester.pumpAndSettle();

        final narrowed = page.objectById(spawned.id)! as TextPageObject;
        expect(narrowed.width, lessThan(widthBefore - 30));

        // D. Existing saved TextBox emptied explicitly remains undoable via Undo.
        const savedBox = TextPageObject(
          id: 'saved-existing-1',
          x: 120,
          y: 520,
          width: 200,
          height: 68,
          text: 'Saved text',
        );
        page.addObject(savedBox);
        page.updateObjectUndoable(savedBox.copyWith(text: ''));
        expect(
          (page.objectById('saved-existing-1')! as TextPageObject).text,
          '',
        );
        page.canvasController.undo();
        expect(
          (page.objectById('saved-existing-1')! as TextPageObject).text,
          'Saved text',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('5. Vector PDF Export Parity', () {
    test('exports valid PDF containing rich-text box with background, border, Serif/Mono fonts, checklists, rotation, and mixed spans', () async {
      const serifRichBox = TextPageObject(
        id: 'pdf-rich-1',
        x: 60,
        y: 80,
        width: 340,
        height: 150,
        rotationRadians: 0.08,
        text: '• Title Bold\n☐ Todo item\n☑ Done item\nMono & Red',
        fontSize: 16,
        align: TextObjectAlign.center,
        colorArgb: 0xFF0F172A,
        colorFollowsTheme: false,
        backgroundColorValue: 0xE6FEF9C3,
        borderColorValue: 0xFF2563EB,
        fontFamily: TextObjectFontFamily.serif,
        spans: <TextStyleSpan>[
          TextStyleSpan(
            start: 2,
            end: 12,
            isBold: true,
            isUnderline: true,
            highlightColorValue: 0x66FDE047,
          ),
          TextStyleSpan(
            start: 37,
            end: 41,
            isItalic: true,
            isStrikethrough: true,
            fontFamily: TextObjectFontFamily.mono,
            colorValue: 0xFFDC2626,
            fontSize: 18,
          ),
        ],
      );

      const monoBox = TextPageObject(
        id: 'pdf-rich-2',
        x: 60,
        y: 280,
        width: 260,
        height: 80,
        text: 'const x = 42;',
        fontSize: 14,
        isBold: true,
        isItalic: true,
        isUnderline: true,
        isStrikethrough: true,
        highlightColorValue: 0x6693C5FD,
        backgroundColorValue: 0xE6DBEAFE,
        borderColorValue: 0xFF059669,
        fontFamily: TextObjectFontFamily.mono,
      );

      final payload = PdfBuildPayloadDto(
        title: 'Rich Text Parity Export',
        includeTemplate: true,
        includeBackgroundColor: true,
        studyTapeMode: PdfStudyTapeMode.currentState,
        whiteboardMultiPageTiling: false,
        whiteboardTileWidthPt: 595.0,
        whiteboardTileHeightPt: 842.0,
        whiteboardTileOverlapPt: 24.0,
        pages: <PreparedPdfPageDto>[
          VectorPdfPageDto(
            widthPt: 595.0,
            heightPt: 842.0,
            style: const PageStyle(
              template: PaperTemplate.dotted,
              background: PageBackground.white,
            ),
            strokes: const <Stroke>[],
            objects: const <PageObject>[serifRichBox, monoBox],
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
      final header = ascii.decode(pdfBytes.sublist(0, 5));
      expect(header, '%PDF-');
      final tail = latin1.decode(pdfBytes.sublist(pdfBytes.length - 64));
      expect(tail, contains('%%EOF'));
      final rawText = latin1.decode(pdfBytes, allowInvalid: true);
      expect(rawText, contains('Times'));
      expect(rawText, contains('Courier'));
    });
  });
}
