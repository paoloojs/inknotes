// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/state/editor_preferences_store.dart';
import 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'package:ink_notes/features/library/data/notebook_export_helper.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';

void main() {
  group('Milestone 5: EditorPreferencesStore & atomic preferences.json', () {
    late Directory tempDir;
    late AppDirectories dirs;
    late EditorPreferencesStore store;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ink_notes_m5_prefs_');
      dirs = AppDirectories(overrideRootDir: tempDir);
      store = EditorPreferencesStore(directories: dirs);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'persists and restores all EditorToolState fields across sessions',
      () async {
        const custom = EditorToolState(
          activeMode: EditorActiveMode.brushPen,
          lastPenMode: EditorActiveMode.brushPen,
          penColorArgb: 0xFF1D4ED8,
          penColorFollowsTheme: false,
          penLineType: StrokeLineType.dashed,
          highlighterColorArgb: 0xFF93C5FD,
          penWidth: 4.5,
          highlighterWidth: 22.0,
          eraserRadius: 18.0,
          eraseHighlightersOnly: true,
          smoothing: 0.48,
          streamline: 0.25,
          pressureSensitivity: 0.85,
          simulatePressure: false,
          scribbleToEraseEnabled: true,
          scribbleEraseShapesAndHighlighters: false,
          holdToShapeEnabled: false,
          selectedShapeKind: PresetShapeKind.arrow,
          shapeColorArgb: 0xFFDC2626,
          shapeColorFollowsTheme: false,
          shapeStrokeWidth: 3.5,
          selectedStickyColor: StickyNoteColor.blue,
          scrollDirection: PageScrollDirection.horizontal,
          rejectTouchForDrawing: false,
          paperTemplate: PaperTemplate.hexagonal,
          pageBackground: PageBackground.dark,
          showDiagnostics: true,
        );

        await store.save(custom);

        final prefsFile = await dirs.preferencesFile();
        expect(await prefsFile.exists(), isTrue);

        final reloaded = await EditorPreferencesStore(directories: dirs).load();
        expect(reloaded.activeMode, equals(EditorActiveMode.brushPen));
        expect(reloaded.lastPenMode, equals(EditorActiveMode.brushPen));
        expect(reloaded.penColorArgb, equals(0xFF1D4ED8));
        expect(reloaded.penColorFollowsTheme, isFalse);
        expect(reloaded.penLineType, equals(StrokeLineType.dashed));
        expect(reloaded.highlighterColorArgb, equals(0xFF93C5FD));
        expect(reloaded.penWidth, closeTo(4.5, 1e-6));
        expect(reloaded.highlighterWidth, closeTo(22.0, 1e-6));
        expect(reloaded.eraserRadius, closeTo(18.0, 1e-6));
        expect(reloaded.eraseHighlightersOnly, isTrue);
        expect(reloaded.smoothing, closeTo(0.48, 1e-6));
        expect(reloaded.streamline, closeTo(0.25, 1e-6));
        expect(reloaded.pressureSensitivity, closeTo(0.85, 1e-6));
        expect(reloaded.simulatePressure, isFalse);
        expect(reloaded.scribbleToEraseEnabled, isTrue);
        expect(reloaded.scribbleEraseShapesAndHighlighters, isFalse);
        expect(reloaded.holdToShapeEnabled, isFalse);
        expect(reloaded.selectedShapeKind, equals(PresetShapeKind.arrow));
        expect(reloaded.shapeColorArgb, equals(0xFFDC2626));
        expect(reloaded.shapeColorFollowsTheme, isFalse);
        expect(reloaded.shapeStrokeWidth, closeTo(3.5, 1e-6));
        expect(reloaded.selectedStickyColor, equals(StickyNoteColor.blue));
        expect(
          reloaded.scrollDirection,
          equals(PageScrollDirection.horizontal),
        );
        expect(reloaded.rejectTouchForDrawing, isFalse);
        expect(reloaded.paperTemplate, equals(PaperTemplate.hexagonal));
        expect(reloaded.pageBackground, equals(PageBackground.dark));
        expect(reloaded.showDiagnostics, isTrue);
      },
    );

    test('falls back silently to defaults when preferences.json is missing or corrupted', () async {
      // 1. Missing file -> defaults
      final missing = await store.load();
      expect(missing.activeMode, equals(const EditorToolState().activeMode));
      expect(missing.streamline, equals(const EditorToolState().streamline));

      // 2. Malformed JSON -> defaults (zero crash)
      final file = await dirs.preferencesFile();
      await file.writeAsString('{corrupted json :: not valid', flush: true);
      final malformed = await store.load();
      expect(malformed.activeMode, equals(const EditorToolState().activeMode));
      expect(malformed.rejectTouchForDrawing, isTrue);

      // 3. Valid JSON with wrong root type -> defaults
      await file.writeAsString('[1, 2, 3]', flush: true);
      final wrongRoot = await store.load();
      expect(wrongRoot.penWidth, equals(const EditorToolState().penWidth));

      // 4. Unknown enum values & out-of-range numbers -> clamped / defaulted safely
      await file.writeAsString(
        '{"activeMode":"nonexistent","lastPenMode":"eraser","penWidth":999,"streamline":-5,"scrollDirection":"diagonal"}',
        flush: true,
      );
      final sanitized = await store.load();
      expect(sanitized.activeMode, equals(EditorActiveMode.fountainPen));
      expect(sanitized.lastPenMode, equals(EditorActiveMode.fountainPen));
      expect(sanitized.penWidth, equals(18.0));
      expect(sanitized.streamline, equals(0.0));
      expect(sanitized.scrollDirection, equals(PageScrollDirection.vertical));
    });

    test(
      'EditorToolNotifier persists changes and restores them on restart',
      () async {
        // Session 1: change pen, thickness, streamline, scroll direction & palm rejection.
        final container1 = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        final notifier1 = container1.read(editorToolProvider.notifier);
        await notifier1.ensureLoaded();

        notifier1.selectPenType(EditorActiveMode.pencil);
        notifier1.setStrokeWidth(5.5);
        notifier1.setStreamline(0.18);
        notifier1.setScrollDirection(PageScrollDirection.horizontal);
        notifier1.togglePalmRejection();
        await notifier1.flushSave();
        container1.dispose();

        // Session 2 (simulated app restart): fresh ProviderContainer loads preferences.json.
        final container2 = ProviderContainer(
          overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
        );
        addTearDown(container2.dispose);
        final notifier2 = container2.read(editorToolProvider.notifier);
        await notifier2.ensureLoaded();

        final restored = container2.read(editorToolProvider);
        expect(restored.activeMode, equals(EditorActiveMode.pencil));
        expect(restored.lastPenMode, equals(EditorActiveMode.pencil));
        expect(restored.penWidth, closeTo(5.5, 1e-6));
        expect(restored.streamline, closeTo(0.18, 1e-6));
        expect(
          restored.scrollDirection,
          equals(PageScrollDirection.horizontal),
        );
        expect(restored.rejectTouchForDrawing, isFalse);
      },
    );

    test('migrates v0.2.0 preferences.json propagating global holdToShapeEnabled and streamline to all 3 pen slots', () {
      // Case A: v0.2.0 JSON with penSlots lacking per-slot holdToShapeEnabled / streamline.
      final legacyWithSlots = <String, dynamic>{
        'version': 1,
        'activeMode': 'fountainPen',
        'lastPenMode': 'fountainPen',
        'holdToShapeEnabled': false,
        'streamline': 0.25,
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
            'lineType': 'solid',
            'pressureSensitivity': 0.72,
          },
          <String, Object?>{
            'penMode': 'fountainPen',
            'colorArgb': 0xFFDC2626,
            'colorFollowsTheme': false,
            'width': 2.2,
            'lineType': 'solid',
            'pressureSensitivity': 0.72,
          },
        ],
      };

      final migrated = EditorPreferencesStore.fromJson(legacyWithSlots);
      expect(migrated.holdToShapeEnabled, isFalse);
      expect(migrated.streamline, closeTo(0.25, 1e-6));
      expect(migrated.penSlots.length, 3);
      for (var i = 0; i < 3; i++) {
        expect(
          migrated.penSlots[i].holdToShapeEnabled,
          isFalse,
          reason: 'slot $i must inherit global holdToShapeEnabled=false',
        );
        expect(
          migrated.penSlots[i].streamline,
          closeTo(0.25, 1e-6),
          reason: 'slot $i must inherit global streamline=0.25',
        );
      }

      // Case B: v0.2.0 JSON without penSlots list at all.
      final legacyNoSlots = <String, dynamic>{
        'version': 1,
        'holdToShapeEnabled': false,
        'streamline': 0.30,
      };
      final migratedNoSlots = EditorPreferencesStore.fromJson(legacyNoSlots);
      for (var i = 0; i < 3; i++) {
        expect(migratedNoSlots.penSlots[i].holdToShapeEnabled, isFalse);
        expect(migratedNoSlots.penSlots[i].streamline, closeTo(0.30, 1e-6));
      }
    });
  });

  group('Milestone 5: NotebookExportHelper utilities', () {
    test(
      'safePdfFileName sanitizes forbidden characters and falls back cleanly',
      () {
        expect(
          NotebookExportHelper.safePdfFileName('Analisi 1: Esercizi/2026?*'),
          equals('Analisi 1_ Esercizi_2026__.pdf'),
        );
        expect(
          NotebookExportHelper.safePdfFileName('   '),
          equals('quaderno.pdf'),
        );
      },
    );
  });
}
