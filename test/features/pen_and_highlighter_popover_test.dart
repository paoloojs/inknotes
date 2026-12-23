// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Pen 1/2/3 & Highlighter — Preferences & Slot Independence', () {
    test('EditorPreferencesStore loads legacy preferences.json safely with defaults for new slot fields', () {
      // Legacy JSON produced before per-slot holdToShapeEnabled, streamline,
      // customColors, and highlighterCustomColors existed.
      final legacyJson = <String, dynamic>{
        'version': 1,
        'activeMode': 'ballpoint',
        'lastPenMode': 'ballpoint',
        'activePenSlotIndex': 1,
        'penColorArgb': 0xFF1D4ED8,
        'penColorFollowsTheme': false,
        'penLineType': 'solid',
        'penWidth': 2.2,
        'streamline': 0.25,
        'holdToShapeEnabled': false,
        'penSlots': <Map<String, Object?>>[
          <String, Object?>{
            'penMode': 'fountainPen',
            'colorArgb': 0xFF1A1D24,
            'colorFollowsTheme': true,
            'width': 2.6,
            'lineType': 'solid',
            'pressureSensitivity': 0.72,
          },
          <String, Object?>{
            'penMode': 'ballpoint',
            'colorArgb': 0xFF1D4ED8,
            'colorFollowsTheme': false,
            'width': 2.2,
            'lineType': 'dashed',
            'pressureSensitivity': 0.5,
          },
        ],
      };

      final state = EditorPreferencesStore.fromJson(legacyJson);

      expect(state.penSlots.length, 3);
      expect(state.activePenSlotIndex, 1);
      // Slot 0 falls back to top-level legacy holdToShapeEnabled & streamline.
      expect(state.penSlots[0].holdToShapeEnabled, isFalse);
      expect(state.penSlots[0].streamline, closeTo(0.25, 1e-6));
      expect(state.penSlots[0].customColors, isEmpty);
      // Slot 1 preserves its legacy lineType and inherits top-level legacy
      // holdToShapeEnabled & streamline so migration never re-enables them.
      expect(state.penSlots[1].lineType, StrokeLineType.dashed);
      expect(state.penSlots[1].holdToShapeEnabled, isFalse);
      expect(state.penSlots[1].streamline, closeTo(0.25, 1e-6));
      expect(state.penSlots[1].customColors, isEmpty);
      // Missing slot 2 filled cleanly from defaults while propagating global
      // legacy holdToShapeEnabled & streamline.
      expect(
        state.penSlots[2],
        equals(
          EditorToolState.defaultPenSlots[2].copyWith(
            holdToShapeEnabled: false,
            streamline: 0.25,
          ),
        ),
      );
      expect(state.highlighterCustomColors, isEmpty);
    });

    test('EditorToolNotifier isolates all settings per Pen 1/2/3 slot and persists custom colors', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_pen_slots_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dirs = AppDirectories(overrideRootDir: tempDir);
      final container = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(editorToolProvider.notifier);
      await notifier.ensureLoaded();

      // Configure Pen 1 (index 0)
      notifier.selectPenSlot(0);
      notifier.selectPenType(EditorActiveMode.fountainPen);
      notifier.setPenLineType(StrokeLineType.dashed);
      notifier.setHoldToShape(false);
      notifier.setStrokeWidth(4.5);
      notifier.setStreamline(0.40);
      notifier.addCustomPenColor(0xFF123456);

      // Configure Pen 2 (index 1)
      notifier.selectPenSlot(1);
      notifier.selectPenType(EditorActiveMode.brushPen);
      notifier.setPenLineType(StrokeLineType.dotted);
      notifier.setHoldToShape(true);
      notifier.setStrokeWidth(7.0);
      notifier.setStreamline(0.75);
      notifier.setColor(0xFF06B6D4);

      // Configure Pen 3 (index 2)
      notifier.selectPenSlot(2);
      notifier.selectPenType(EditorActiveMode.pencil);
      notifier.setPenLineType(StrokeLineType.solid);
      notifier.setHoldToShape(false);
      notifier.setStrokeWidth(2.0);
      notifier.setStreamline(0.15);
      notifier.addCustomPenColor(0xFFABCDEF);

      // Configure Highlighter custom color & thickness
      notifier.setHighlighterWidth(22.0);
      notifier.addCustomHighlighterColor(0xFFFF66CC);

      // Switch back to Pen 1 and verify full isolation
      notifier.selectPenSlot(0);
      var s = container.read(editorToolProvider);
      expect(s.activeMode, EditorActiveMode.fountainPen);
      expect(s.penLineType, StrokeLineType.dashed);
      expect(s.holdToShapeEnabled, isFalse);
      expect(s.penWidth, closeTo(4.5, 1e-6));
      expect(s.streamline, closeTo(0.40, 1e-6));
      expect(s.penColorArgb, 0xFF123456);
      expect(s.activePenSlot.customColors, <int>[0xFF123456]);
      expect(s.toStrokeStyle().lineType, StrokeLineType.dashed);
      expect(s.toStrokeStyle().streamline, closeTo(0.40, 1e-6));

      // Switch to Pen 2 and verify full isolation
      notifier.selectPenSlot(1);
      s = container.read(editorToolProvider);
      expect(s.activeMode, EditorActiveMode.brushPen);
      expect(s.penLineType, StrokeLineType.dotted);
      expect(s.holdToShapeEnabled, isTrue);
      expect(s.penWidth, closeTo(7.0, 1e-6));
      expect(s.streamline, closeTo(0.75, 1e-6));
      expect(s.penColorArgb, 0xFF06B6D4);
      expect(s.activePenSlot.customColors, isEmpty);

      // Switch to Pen 3 and verify full isolation
      notifier.selectPenSlot(2);
      s = container.read(editorToolProvider);
      expect(s.activeMode, EditorActiveMode.pencil);
      expect(s.penLineType, StrokeLineType.solid);
      expect(s.holdToShapeEnabled, isFalse);
      expect(s.penWidth, closeTo(2.0, 1e-6));
      expect(s.streamline, closeTo(0.15, 1e-6));
      expect(s.penColorArgb, 0xFFABCDEF);
      expect(s.activePenSlot.customColors, <int>[0xFFABCDEF]);

      // Flush to disk & reload into a fresh store
      await notifier.flushSave();
      final prefsFile = await dirs.preferencesFile();
      expect(await prefsFile.exists(), isTrue);
      final rawMap =
          jsonDecode(await prefsFile.readAsString()) as Map<String, dynamic>;
      final reloaded = EditorPreferencesStore.fromJson(rawMap);

      expect(reloaded.penSlots[0].lineType, StrokeLineType.dashed);
      expect(reloaded.penSlots[0].holdToShapeEnabled, isFalse);
      expect(reloaded.penSlots[0].streamline, closeTo(0.40, 1e-6));
      expect(reloaded.penSlots[0].customColors, <int>[0xFF123456]);

      expect(reloaded.penSlots[1].penMode, EditorActiveMode.brushPen);
      expect(reloaded.penSlots[1].lineType, StrokeLineType.dotted);
      expect(reloaded.penSlots[1].holdToShapeEnabled, isTrue);
      expect(reloaded.penSlots[1].streamline, closeTo(0.75, 1e-6));

      expect(reloaded.penSlots[2].penMode, EditorActiveMode.pencil);
      expect(reloaded.penSlots[2].holdToShapeEnabled, isFalse);
      expect(reloaded.penSlots[2].customColors, <int>[0xFFABCDEF]);

      expect(reloaded.highlighterWidth, closeTo(22.0, 1e-6));
      expect(reloaded.highlighterColorArgb, 0xFFFF66CC);
      expect(reloaded.highlighterCustomColors, <int>[0xFFFF66CC]);
    });
  });

  group('Pen 1/2/3 & Highlighter Popovers — Widget Tests', () {
    testWidgets(
      '3 independent pen popovers: title, pen types, line styles, Hold for straight line, steppers, and + custom color saving',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_pen_popover_ui_'),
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
                // Retry once after handles release on Windows.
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

        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(Scaffold)),
        )!;

        // Pen 1 is active by default -> 1 tap opens Pen 1 popover.
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_1')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pen_settings_popover')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('pen_popover_title'))).data,
          equals(l10n.penSlotTitle(1)),
        );
        expect(find.byKey(const Key('pen_live_preview')), findsOneWidget);

        // Verify 9 predefined color swatches (adaptive + 8 fixed colors).
        expect(find.byKey(const Key('pen_color_adaptive')), findsOneWidget);
        expect(EditorToolState.penPopoverFixedPalette.length, 8);
        for (final argb in EditorToolState.penPopoverFixedPalette) {
          expect(
            find.byKey(Key('pen_color_${argb.toRadixString(16)}')),
            findsOneWidget,
          );
        }

        // Switch Pen 1 to Pencil + Dashed + toggle Hold for straight line OFF.
        await tester.tap(find.byKey(const Key('pen_type_pencil')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('pen_line_type_dashed')));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('pen_hold_straight_line_switch')),
        );
        await tester.pump();

        // Tap thickness + and stabilization + steppers.
        await tester.tap(find.byKey(const Key('pen_thickness_plus')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('pen_stabilization_plus')));
        await tester.pump();

        var state = container.read(editorToolProvider);
        expect(state.activeMode, EditorActiveMode.pencil);
        expect(state.penLineType, StrokeLineType.dashed);
        expect(state.holdToShapeEnabled, isFalse);
        expect(state.penWidth, closeTo(3.1, 1e-6));
        expect(state.streamline, closeTo(0.05, 1e-6));

        // Add & persist a custom color via `+` -> HSV/Hex dialog.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.ensureVisible(
          find.byKey(const Key('pen_add_custom_color_button')),
        );
        await tester.tap(find.byKey(const Key('pen_add_custom_color_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('color_picker_hex_field')),
          '12AB34',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('color_picker_save_button')));
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        state = container.read(editorToolProvider);
        expect(state.penColorArgb, 0xFF12AB34);
        expect(state.penColorFollowsTheme, isFalse);
        expect(state.penSlots[0].customColors, contains(0xFF12AB34));
        expect(
          find.byKey(const Key('pen_custom_color_ff12ab34')),
          findsOneWidget,
        );

        // Tap Pen 2 -> first tap selects Pen 2 and closes popover.
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_2')));
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pen_settings_popover')), findsNothing);
        expect(container.read(editorToolProvider).activePenSlotIndex, 1);

        // Second tap on active Pen 2 -> opens Pen 2 popover with independent state.
        await tester.tap(find.byKey(const Key('toolbar_pen_slot_2')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pen_settings_popover')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('pen_popover_title'))).data,
          equals(l10n.penSlotTitle(2)),
        );

        state = container.read(editorToolProvider);
        expect(state.activeMode, EditorActiveMode.ballpoint);
        expect(state.penLineType, StrokeLineType.solid);
        expect(state.holdToShapeEnabled, isTrue);
        expect(state.streamline, closeTo(0.0, 1e-6));
        expect(
          find.byKey(const Key('pen_custom_color_ff12ab34')),
          findsNothing,
        );

        // Flush pending debounced save before teardown.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Highlighter popover: live preview card, thickness steppers, 8 dedicated colors, and custom HSV color',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_hl_popover_ui_'),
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

        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(home: EditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(Scaffold)),
        )!;

        // 1st tap selects Highlighter mode; 2nd tap opens Highlighter popover.
        await tester.tap(find.byKey(const Key('toolbar_highlighter_button')));
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();
        expect(
          container.read(editorToolProvider).activeMode,
          EditorActiveMode.highlighter,
        );
        expect(
          find.byKey(const Key('highlighter_settings_popover')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('toolbar_highlighter_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('highlighter_settings_popover')),
          findsOneWidget,
        );

        // Live preview card renders localized sample text.
        expect(
          find.byKey(const Key('highlighter_preview_card')),
          findsOneWidget,
        );
        expect(find.text(l10n.highlighterPreviewSample), findsOneWidget);

        // Verify all 8 dedicated highlighter swatches exist.
        expect(EditorToolState.highlighterPopoverPalette.length, 8);
        for (final argb in EditorToolState.highlighterPopoverPalette) {
          expect(
            find.byKey(Key('highlighter_color_${argb.toRadixString(16)}')),
            findsOneWidget,
          );
        }

        // Tap thickness + and - steppers.
        await tester.tap(find.byKey(const Key('highlighter_thickness_plus')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).highlighterWidth,
          closeTo(18.0, 1e-6),
        );
        expect(find.text('18.0 pt'), findsOneWidget);

        await tester.tap(find.byKey(const Key('highlighter_thickness_minus')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).highlighterWidth,
          closeTo(16.0, 1e-6),
        );

        // Select Lavender swatch (0xFFC4B5FD).
        await tester.tap(find.byKey(const Key('highlighter_color_ffc4b5fd')));
        await tester.pump();
        expect(
          container.read(editorToolProvider).highlighterColorArgb,
          0xFFC4B5FD,
        );

        // Open Rainbow Color Wheel -> enter custom Hex -> Save & Apply.
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.tap(
          find.byKey(const Key('highlighter_color_wheel_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('color_picker_hex_field')),
          'FF88CC',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('color_picker_save_button')));
        await tester.pump();
        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpAndSettle();

        final state = container.read(editorToolProvider);
        expect(state.highlighterColorArgb, 0xFFFF88CC);
        expect(state.highlighterCustomColors, contains(0xFFFF88CC));
        expect(
          find.byKey(const Key('highlighter_custom_color_ffff88cc')),
          findsOneWidget,
        );

        await tester.runAsync(
          () => container.read(editorToolProvider.notifier).flushSave(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Responsive 3-zone EditorToolbar: zero overflow at 1440px and 900px, right controls stay inside viewport, no inline color swatches, mouse wheel scrolls center strip',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_toolbar_resp_'),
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

        Future<void> verifyAtWidth(double width) async {
          await tester.binding.setSurfaceSize(Size(width, 800));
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
            reason: 'No RenderFlex overflow or layout exception at ${width}px',
          );

          final l10n = AppLocalizations.of(
            tester.element(find.byType(Scaffold)),
          )!;

          // Inline color swatches must no longer be present in the toolbar.
          expect(find.byTooltip(l10n.toolbarAdaptiveInkTooltip), findsNothing);

          // Left-zone & right-zone controls must stay fully inside viewport.
          final palmRect = tester.getRect(
            find.byKey(const Key('toolbar_palm_reject_button')),
          );
          final overflowRect = tester.getRect(
            find.byKey(const Key('toolbar_overflow_menu_button')),
          );
          final sidebarRect = tester.getRect(
            find.byKey(const Key('toolbar_sidebar_button')),
          );

          expect(sidebarRect.left, greaterThanOrEqualTo(0.0));
          expect(palmRect.left, greaterThanOrEqualTo(0.0));
          expect(palmRect.right, lessThanOrEqualTo(width));
          expect(overflowRect.left, greaterThanOrEqualTo(0.0));
          expect(overflowRect.right, lessThanOrEqualTo(width));
          expect(palmRect.right, lessThanOrEqualTo(overflowRect.left + 1.0));
        }

        addTearDown(() => tester.binding.setSurfaceSize(null));

        // 1. Wide desktop window (1440px).
        await verifyAtWidth(1440);

        // 2. Standard Landscape window (900px) — fits completely with zero overflow.
        await verifyAtWidth(900);

        // 3. Narrow fallback (< 480px) — right zone stays visible & center scrolls via wheel.
        await verifyAtWidth(420);

        final scrollableFinder = find.descendant(
          of: find.byKey(const Key('toolbar_center_scroll')),
          matching: find.byType(Scrollable),
        );
        expect(scrollableFinder, findsOneWidget);
        final scrollState = tester.state<ScrollableState>(scrollableFinder);
        expect(scrollState.position.maxScrollExtent, greaterThan(0.0));
        final beforeOffset = scrollState.position.pixels;

        final centerRect = tester.getRect(
          find.byKey(const Key('toolbar_center_scroll')),
        );
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: centerRect.center,
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pump();
        expect(scrollState.position.pixels, greaterThan(beforeOffset));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
