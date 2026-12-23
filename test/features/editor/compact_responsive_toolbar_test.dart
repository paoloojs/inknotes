// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/editor_toolbar.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

void _deleteTempDirSyncSafely(Directory dir) {
  if (!dir.existsSync()) return;
  try {
    dir.deleteSync(recursive: true);
  } on FileSystemException {
    // Best-effort cleanup on Windows test runner.
  }
}

Future<void> _unmountAndFlush(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  group('PR3 — Compact Responsive InkNotes Toolbar', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_resp_tb_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() {
      _deleteTempDirSyncSafely(tempDir);
    });

    ProviderContainer createContainer() => ProviderContainer(
      overrides: [
        appDirectoriesProvider.overrideWithValue(dirs),
        screenWakeLockServiceProvider.overrideWithValue(
          const NoopScreenWakeLockService(),
        ),
      ],
    );

    testWidgets(
      '1. Portrait & Landscape tablet viewports (600x960, 768x1024, 1280x800) fit without scroll or overflow, while 420x800 uses horizontal scroll fallback',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));

        for (final size in const <Size>[
          Size(600, 960),
          Size(768, 1024),
          Size(1280, 800),
        ]) {
          final container = createContainer();
          await tester.runAsync(
            () => container.read(editorToolProvider.notifier).ensureLoaded(),
          );
          await tester.binding.setSurfaceSize(size);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const InkNotesApp(home: EditorScreen()),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Zero RenderFlex overflow at ${size.width}x${size.height}',
          );

          // Center strip fits with zero horizontal scrolling on all 3 tablet viewports.
          final scrollableFinder = find.descendant(
            of: find.byKey(const Key('toolbar_center_scroll')),
            matching: find.byType(Scrollable),
          );
          expect(scrollableFinder, findsOneWidget);
          final scrollState = tester.state<ScrollableState>(scrollableFinder);
          expect(
            scrollState.position.maxScrollExtent,
            closeTo(0.0, 0.5),
            reason:
                'No horizontal scroll needed at ${size.width}x${size.height}',
          );

          // All primary tools, both Hubs, and right-zone controls stay inside viewport.
          const requiredKeys = <Key>[
            Key('toolbar_sidebar_button'),
            Key('toolbar_search_button'),
            Key('toolbar_highlighter_button'),
            Key('toolbar_eraser_button'),
            Key('toolbar_lasso_button'),
            Key('toolbar_shape_button'),
            Key('toolbar_text_button'),
            Key('toolbar_insert_hub_button'),
            Key('toolbar_study_hub_button'),
            Key('toolbar_study_hub_chevron'),
            Key('toolbar_palm_reject_button'),
            Key('toolbar_add_page_button'),
            Key('toolbar_export_button'),
            Key('toolbar_overflow_menu_button'),
          ];
          for (final key in requiredKeys) {
            final finder = find.byKey(key);
            expect(
              finder,
              findsOneWidget,
              reason: '$key should be mounted at ${size.width}x${size.height}',
            );
            final rect = tester.getRect(finder);
            expect(rect.left, greaterThanOrEqualTo(0.0));
            expect(rect.right, lessThanOrEqualTo(size.width));
          }

          // All toolbar tooltips use longPress trigger mode (no accidental touch popups).
          final toolbarTooltips = tester.widgetList<Tooltip>(
            find.descendant(
              of: find.byType(EditorToolbar),
              matching: find.byType(Tooltip),
            ),
          );
          expect(toolbarTooltips, isNotEmpty);
          for (final tooltip in toolbarTooltips) {
            expect(tooltip.triggerMode, TooltipTriggerMode.longPress);
          }

          await _unmountAndFlush(tester);
          container.dispose();
        }

        // Narrow fallback (< 480 dp): 420x800 renders with zero overflow and scrolls cleanly.
        final narrowContainer = createContainer();
        await tester.runAsync(
          () =>
              narrowContainer.read(editorToolProvider.notifier).ensureLoaded(),
        );
        await tester.binding.setSurfaceSize(const Size(420, 800));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: narrowContainer,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final narrowScroll = find.descendant(
          of: find.byKey(const Key('toolbar_center_scroll')),
          matching: find.byType(Scrollable),
        );
        expect(narrowScroll, findsOneWidget);
        final narrowState = tester.state<ScrollableState>(narrowScroll);
        expect(narrowState.position.maxScrollExtent, greaterThan(0.0));

        await tester.drag(narrowScroll, const Offset(-140, 0));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(narrowState.position.pixels, greaterThan(0.0));

        await _unmountAndFlush(tester);
        narrowContainer.dispose();
      },
    );

    testWidgets(
      '2. Adaptive 3-slot Pen: Landscape shows all 3 slots; Portrait shows 1 active slot + quick 1/2/3 switcher without opening popover',
      (tester) async {
        final container = createContainer();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // Landscape (1280x800): all 3 pen slots visible directly.
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('toolbar_pen_slot_1')), findsOneWidget);
        expect(find.byKey(const Key('toolbar_pen_slot_2')), findsOneWidget);
        expect(find.byKey(const Key('toolbar_pen_slot_3')), findsOneWidget);
        expect(
          find.byKey(const Key('toolbar_pen_slot_quick_switch')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('toolbar_pen_slot_2')));
        await tester.pumpAndSettle();
        expect(container.read(editorToolProvider).activePenSlotIndex, 1);
        expect(find.byKey(const Key('pen_settings_popover')), findsNothing);

        // Portrait (600x960): compacts to 1 active slot + quick 1/2/3 switcher.
        await tester.binding.setSurfaceSize(const Size(600, 960));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('toolbar_compact_active_pen_slot')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('toolbar_pen_slot_2')), findsOneWidget);
        expect(find.byKey(const Key('toolbar_pen_slot_1')), findsNothing);
        expect(find.byKey(const Key('toolbar_pen_slot_3')), findsNothing);
        expect(
          find.byKey(const Key('toolbar_pen_slot_quick_switch')),
          findsOneWidget,
        );

        // Quick switch cycles 2 -> 3 -> 1 without opening PenSettingsPopover.
        await tester.tap(
          find.byKey(const Key('toolbar_pen_slot_quick_switch')),
        );
        await tester.pumpAndSettle();
        expect(container.read(editorToolProvider).activePenSlotIndex, 2);
        expect(find.byKey(const Key('toolbar_pen_slot_3')), findsOneWidget);
        expect(find.byKey(const Key('pen_settings_popover')), findsNothing);

        await tester.tap(
          find.byKey(const Key('toolbar_pen_slot_quick_switch')),
        );
        await tester.pumpAndSettle();
        expect(container.read(editorToolProvider).activePenSlotIndex, 0);
        expect(find.byKey(const Key('toolbar_pen_slot_1')), findsOneWidget);
        expect(find.byKey(const Key('pen_settings_popover')), findsNothing);

        // Tapping the active pen slot itself opens PenSettingsPopover.
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pen_settings_popover')), findsOneWidget);

        await _unmountAndFlush(tester);
        container.dispose();
      },
    );

    testWidgets(
      '3. Sticky Sheet & Study Hub remembers selected tool for 1-tap Pen <-> Study Tape toggling and opens chooser on 2nd tap or chevron',
      (tester) async {
        final container = createContainer();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open Study Hub chooser via chevron and pick Study Tape.
        await tester.tap(find.byKey(const Key('toolbar_study_hub_chevron')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toolbar_study_hub_popover')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('toolbar_study_hub_item_study_tape')),
        );
        await tester.pumpAndSettle();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.studyTape,
        );
        expect(
          container
              .read(editorToolProvider)
              .toolbarPreferences
              .lastStudyHubTool,
          StudyHubTool.studyTape,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('toolbar_study_hub_button')),
            matching: find.byIcon(Icons.visibility_off_outlined),
          ),
          findsOneWidget,
        );

        // Switch back to Pen -> Study Hub still displays Study Tape icon.
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_1')));
        await tester.pumpAndSettle();
        expect(container.read(editorToolProvider).isPenActive, isTrue);
        expect(
          find.descendant(
            of: find.byKey(const Key('toolbar_study_hub_button')),
            matching: find.byIcon(Icons.visibility_off_outlined),
          ),
          findsOneWidget,
        );

        // 1 single tap on Study Hub button reactivates Study Tape directly!
        await tester.tap(find.byKey(const Key('toolbar_study_hub_button')));
        await tester.pumpAndSettle();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.studyTape,
        );
        expect(
          find.byKey(const Key('toolbar_study_hub_popover')),
          findsNothing,
        );

        // 2nd tap while Study Tape is already active opens the Hub chooser.
        await tester.tap(find.byKey(const Key('toolbar_study_hub_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toolbar_study_hub_popover')),
          findsOneWidget,
        );

        // Pick Ruler/Geometry from the Hub -> shows overlay & updates sticky icon.
        await tester.tap(
          find.byKey(const Key('toolbar_study_hub_item_geometry')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('geometry_tool_overlay')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('toolbar_study_hub_button')),
            matching: find.byIcon(Icons.straighten_rounded),
          ),
          findsOneWidget,
        );

        await _unmountAndFlush(tester);
        container.dispose();
      },
    );

    testWidgets(
      '4. Insert & STEM Hub and Document Overflow (•••) expose all secondary features cleanly',
      (tester) async {
        final container = createContainer();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Wide Landscape promotes Equation and Sticky Note to 1st level.
        expect(
          find.byKey(const Key('toolbar_equation_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('toolbar_sticky_note_button')),
          findsOneWidget,
        );

        // Portrait (600x960): all 5 Insert & STEM items are reachable in 2 taps via Hub.
        await tester.binding.setSurfaceSize(const Size(600, 960));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('toolbar_insert_hub_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toolbar_insert_hub_popover')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('toolbar_insert_hub_sticky_note')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('toolbar_insert_hub_photo')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('toolbar_insert_hub_equation')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('toolbar_insert_hub_elements')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('toolbar_insert_hub_internal_link')),
          findsOneWidget,
        );

        // Activate Sticky Note from Insert Hub.
        await tester.tap(
          find.byKey(const Key('toolbar_insert_hub_sticky_note')),
        );
        await tester.pumpAndSettle();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.stickyNote,
        );

        // Open Overflow (•••) menu -> verify Template, Import PDF, Spread, Zoombox, Read-Only.
        await tester.tap(find.byKey(const Key('toolbar_overflow_menu_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('overflow_menu_template')), findsOneWidget);
        expect(
          find.byKey(const Key('overflow_menu_import_pdf')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('overflow_menu_page_layout')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('overflow_menu_zoombox')), findsOneWidget);
        expect(
          find.byKey(const Key('overflow_menu_read_only')),
          findsOneWidget,
        );

        // Toggle Zoombox from Overflow menu.
        await tester.tap(find.byKey(const Key('overflow_menu_zoombox')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zoombox_panel')), findsOneWidget);
        await tester.tap(find.byKey(const Key('zoombox_btn_close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zoombox_panel')), findsNothing);

        // Toggle Two-Page Spread from Overflow menu.
        await tester.tap(find.byKey(const Key('toolbar_overflow_menu_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('overflow_menu_page_layout')));
        await tester.pumpAndSettle();
        expect(find.byType(TwoPageSpreadView), findsOneWidget);

        // Toggle Read-Only ON from Overflow menu, then exit via 1-tap Read-Only badge.
        await tester.tap(find.byKey(const Key('toolbar_overflow_menu_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('overflow_menu_read_only')));
        await tester.pumpAndSettle();
        expect(container.read(editorToolProvider).readOnlyMode, isTrue);
        expect(
          find.byKey(const Key('toolbar_read_only_button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('toolbar_read_only_button')));
        await tester.pumpAndSettle();
        expect(container.read(editorToolProvider).readOnlyMode, isFalse);

        await _unmountAndFlush(tester);
        container.dispose();
      },
    );

    testWidgets(
      '5. Floating Undo/Redo pill works without colliding with Zoom pill, and 1/N page indicator moves between top bar (Landscape) and bottom pill (Portrait)',
      (tester) async {
        final container = createContainer();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).ensureLoaded(),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // Landscape (1280x800): 1/N in top toolbar, Undo/Redo floating bottom-left.
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('toolbar_top_page_indicator')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('bottom_zoom_page_indicator')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('floating_undo_redo_pill')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(EditorToolbar),
            matching: find.byKey(const Key('toolbar_undo_button')),
          ),
          findsNothing,
        );

        // Draw a stylus stroke and verify floating Undo / Redo pill operates on it.
        final canvasView = tester.widget<PageCanvasView>(
          find.byType(PageCanvasView),
        );
        final page = canvasView.notebookController.currentPage;
        final gesture = await tester.startGesture(
          const Offset(600, 380),
          kind: PointerDeviceKind.stylus,
        );
        await gesture.moveBy(const Offset(90, 35));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(page.canvasController.document.strokes, hasLength(1));

        await tester.tap(find.byKey(const Key('toolbar_undo_button')));
        await tester.pumpAndSettle();
        expect(page.canvasController.document.strokes, isEmpty);

        await tester.tap(find.byKey(const Key('toolbar_redo_button')));
        await tester.pumpAndSettle();
        expect(page.canvasController.document.strokes, hasLength(1));

        // Portrait (600x960): 1/N moves to bottom pill next to zoom, zero overlap with Undo/Redo.
        await tester.binding.setSurfaceSize(const Size(600, 960));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('toolbar_top_page_indicator')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('bottom_zoom_page_indicator')),
          findsOneWidget,
        );

        final undoRect = tester.getRect(
          find.byKey(const Key('floating_undo_redo_pill')),
        );
        final pagePillRect = tester.getRect(
          find.byKey(const Key('bottom_zoom_page_indicator')),
        );
        final zoomRect = tester.getRect(
          find.byKey(const Key('floating_zoom_pill')),
        );
        expect(undoRect.overlaps(pagePillRect), isFalse);
        expect(undoRect.overlaps(zoomRect), isFalse);
        expect(pagePillRect.overlaps(zoomRect), isFalse);

        await _unmountAndFlush(tester);
        container.dispose();
      },
    );

    test('6. EditorPreferencesStore round-trips ToolbarPreferences and loads legacy preferences.json safely', () async {
      final store = EditorPreferencesStore(directories: dirs);

      // 1. Round-trip with custom sticky Study Hub tool and pinned slots.
      const custom = EditorToolState(
        toolbarPreferences: ToolbarPreferences(
          lastStudyHubTool: StudyHubTool.studyTape,
          pinnedSlots: <ToolbarSlotId>[
            ToolbarSlotId.equation,
            ToolbarSlotId.elements,
            ToolbarSlotId.internalLink,
          ],
        ),
      );
      await store.save(custom);

      final reloaded = await EditorPreferencesStore(directories: dirs).load();
      expect(
        reloaded.toolbarPreferences.lastStudyHubTool,
        StudyHubTool.studyTape,
      );
      expect(reloaded.toolbarPreferences.pinnedSlots, <ToolbarSlotId>[
        ToolbarSlotId.equation,
        ToolbarSlotId.elements,
        ToolbarSlotId.internalLink,
      ]);

      // 2. Legacy preferences.json lacking the `toolbar` key loads safe defaults.
      final prefsFile = await dirs.preferencesFile();
      await prefsFile.writeAsString(
        '{"version":1,"activeMode":"ballpoint","penWidth":3.2,"rejectTouchForDrawing":true}',
        flush: true,
      );
      final legacyLoaded = await EditorPreferencesStore(directories: dirs)
          .load();
      expect(legacyLoaded.activeMode, EditorActiveMode.ballpoint);
      expect(legacyLoaded.penWidth, closeTo(3.2, 1e-6));
      expect(
        legacyLoaded.toolbarPreferences,
        equals(const ToolbarPreferences()),
      );

      // 3. Malformed `toolbar` field sanitizes unknown values cleanly.
      final sanitized = EditorPreferencesStore.fromJson(<String, dynamic>{
        'version': 1,
        'toolbar': <String, Object?>{
          'lastStudyHubTool': 'future_unknown_tool',
          'pinnedSlots': <Object?>[
            'equation',
            'not_a_real_slot',
            42,
            'equation',
            'stickyNote',
          ],
        },
      });
      expect(
        sanitized.toolbarPreferences.lastStudyHubTool,
        StudyHubTool.geometry,
      );
      expect(sanitized.toolbarPreferences.pinnedSlots, <ToolbarSlotId>[
        ToolbarSlotId.equation,
        ToolbarSlotId.stickyNote,
      ]);
    });
  });
}
