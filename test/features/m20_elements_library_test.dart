// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/elements/data/elements_repository.dart';
import 'package:ink_notes/features/elements/domain/reusable_element.dart';
import 'package:ink_notes/features/elements/state/elements_providers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart'
    show appDirectoriesProvider;
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

Stroke _sampleStroke({
  required String id,
  required double offsetX,
  required double offsetY,
  InkToolType toolType = InkToolType.fountainPen,
  int colorArgb = 0xFF1D4ED8,
  double baseWidth = 3.0,
  StrokeLineType lineType = StrokeLineType.solid,
  bool colorFollowsTheme = false,
  int zIndex = 0,
}) => Stroke(
  id: id,
  zIndex: zIndex,
  style: StrokeStyle(
    toolType: toolType,
    colorArgb: colorArgb,
    baseWidth: baseWidth,
    opacity: toolType == InkToolType.highlighter ? 0.35 : 1.0,
    smoothing: 0.5,
    streamline: 0.0,
    pressureSensitivity: 0.75,
    simulatePressure: false,
    colorFollowsTheme: colorFollowsTheme,
    lineType: lineType,
  ),
  points: <StrokePoint>[
    StrokePoint(
      x: offsetX,
      y: offsetY,
      pressure: 0.3,
      tiltX: 0.1,
      tiltY: -0.05,
    ),
    StrokePoint(
      x: offsetX + 40.0,
      y: offsetY + 15.0,
      pressure: 0.85,
      tiltX: 0.2,
      tiltY: 0.05,
    ),
    StrokePoint(
      x: offsetX + 80.0,
      y: offsetY + 50.0,
      pressure: 0.55,
      tiltX: 0.0,
      tiltY: 0.15,
    ),
  ],
);

Rect2D _unionBounds(List<Stroke> strokes, List<PageObject> objects) {
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;

  void include(Rect2D r) {
    if (r.left < minX) minX = r.left;
    if (r.top < minY) minY = r.top;
    if (r.right > maxX) maxX = r.right;
    if (r.bottom > maxY) maxY = r.bottom;
  }

  for (final s in strokes) {
    include(s.bounds);
  }
  for (final o in objects) {
    include(o.rotatedBounds);
  }
  return Rect2D(minX, minY, maxX, maxY);
}

void main() {
  Future<Directory> createTempDir() async {
    final dir = await Directory.systemTemp.createTemp('inknotes_m20_elements_');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    return dir;
  }

  group('ReusableElement domain model', () {
    test('fromSelection normalizes strokes and rotated/unrotated objects to (0, 0)', () {
      final stroke = _sampleStroke(id: 's1', offsetX: 200.0, offsetY: 300.0);
      final emptyStroke = Stroke(
        id: 'empty',
        style: stroke.style,
        points: const <StrokePoint>[],
      );
      final shape = ShapePageObject(
        id: 'o1',
        x: 260.0,
        y: 340.0,
        width: 100.0,
        height: 60.0,
        rotationRadians: math.pi / 4,
        shapeKind: PresetShapeKind.square,
      );
      final text = TextPageObject(
        id: 'o2',
        x: 180.0,
        y: 280.0,
        width: 90.0,
        height: 30.0,
        text: 'R = 10kΩ',
      );

      final now = DateTime.utc(2026, 6, 15, 10, 30);
      final element = ReusableElement.fromSelection(
        id: 'el-resistor',
        title: '  RC Low-Pass Filter  ',
        category: '   ',
        tags: <String>[' Circuits ', 'circuits', '', '  Analog'],
        strokes: <Stroke>[stroke, emptyStroke],
        objects: <PageObject>[shape, text],
        now: now,
      );

      expect(element.title, 'RC Low-Pass Filter');
      expect(element.category, 'General');
      expect(element.tags, <String>['Circuits', 'Analog']);
      expect(element.strokeCount, 1);
      expect(element.objectCount, 2);
      expect(element.isNotEmpty, isTrue);
      expect(element.isEmpty, isFalse);
      expect(element.createdAt, now);
      expect(element.updatedAt, now);

      final normalizedBounds = _unionBounds(element.strokes, element.objects);
      expect(normalizedBounds.left, closeTo(0.0, 1e-6));
      expect(normalizedBounds.top, closeTo(0.0, 1e-6));
      expect(normalizedBounds.right, closeTo(element.width, 1e-6));
      expect(normalizedBounds.bottom, closeTo(element.height, 1e-6));
      expect(element.bounds, Rect2D(0.0, 0.0, element.width, element.height));
    });

    test('fromSelection on empty selection yields default 120x80 bounds', () {
      final element = ReusableElement.fromSelection(
        id: 'el-empty',
        title: 'Empty',
      );
      expect(element.isEmpty, isTrue);
      expect(element.isNotEmpty, isFalse);
      expect(element.width, 120.0);
      expect(element.height, 80.0);
      expect(element.strokeCount, 0);
      expect(element.objectCount, 0);
    });

    test('instantiateAt centers geometry and generates fresh unique IDs and zIndices', () {
      final element = ReusableElement.fromSelection(
        id: 'el-circuit',
        title: 'Op-Amp',
        strokes: <Stroke>[
          _sampleStroke(id: 'orig-s1', offsetX: 100.0, offsetY: 150.0),
          _sampleStroke(id: 'orig-s2', offsetX: 130.0, offsetY: 170.0),
        ],
        objects: <PageObject>[
          const ShapePageObject(
            id: 'orig-o1',
            x: 110.0,
            y: 160.0,
            width: 80.0,
            height: 60.0,
            shapeKind: PresetShapeKind.triangle,
          ),
          const TextPageObject(
            id: 'orig-o2',
            x: 140.0,
            y: 190.0,
            width: 40.0,
            height: 20.0,
            text: '+/-',
          ),
        ],
      );

      const targetCenter = Vec2(500.0, 400.0);
      final first = element.instantiateAt(
        center: targetCenter,
        startZIndex: 10,
      );
      final second = element.instantiateAt(
        center: targetCenter,
        startZIndex: 20,
      );

      expect(first.strokes.length, 2);
      expect(first.objects.length, 2);

      final placedBounds = _unionBounds(first.strokes, first.objects);
      expect(placedBounds.center.x, closeTo(targetCenter.x, 1e-5));
      expect(placedBounds.center.y, closeTo(targetCenter.y, 1e-5));
      expect(placedBounds.width, closeTo(element.width, 1e-5));
      expect(placedBounds.height, closeTo(element.height, 1e-5));

      expect(first.strokes[0].zIndex, 10);
      expect(first.strokes[1].zIndex, 11);
      expect(first.objects[0].zIndex, 10);
      expect(first.objects[1].zIndex, 11);

      final allIds = <String>{
        ...first.strokes.map((s) => s.id),
        ...first.objects.map((o) => o.id),
        ...second.strokes.map((s) => s.id),
        ...second.objects.map((o) => o.id),
      };
      expect(allIds.length, 8);
      expect(allIds, isNot(contains('orig-s1')));
      expect(allIds, isNot(contains('orig-o1')));

      var seq = 0;
      final custom = element.instantiateAt(
        center: const Vec2(200.0, 200.0),
        idGenerator: () => 'gen-${++seq}',
      );
      expect(custom.strokes.map((s) => s.id), <String>['gen-1', 'gen-2']);
      expect(custom.objects.map((o) => o.id), <String>['gen-3', 'gen-4']);
    });
  });

  group('ElementsRepository persistence & resilience', () {
    test('save and load round-trip preserves INK1 strokes and PageObject types', () async {
      final tempDir = await createTempDir();
      final dirs = AppDirectories(overrideRootDir: tempDir);
      final repo = ElementsRepository(directories: dirs);

      final stroke1 = _sampleStroke(
        id: 'st-1',
        offsetX: 50.0,
        offsetY: 60.0,
        toolType: InkToolType.fountainPen,
        colorArgb: 0xFFDC2626,
        baseWidth: 2.75,
        lineType: StrokeLineType.dashed,
        colorFollowsTheme: true,
      );
      final stroke2 = _sampleStroke(
        id: 'st-2',
        offsetX: 70.0,
        offsetY: 85.0,
        toolType: InkToolType.highlighter,
        colorArgb: 0xFFFACC15,
        baseWidth: 14.0,
      );

      const shapeObj = ShapePageObject(
        id: 'obj-shape',
        x: 40.0,
        y: 50.0,
        width: 120.0,
        height: 80.0,
        shapeKind: PresetShapeKind.cartesianAxes,
        strokeColorArgb: 0xFF0F172A,
        strokeWidth: 2.0,
        fillColorArgb: 0x223B82F6,
        lineStyle: StrokeLineType.dotted,
        cartesianTickCount: 6,
      );
      const textObj = TextPageObject(
        id: 'obj-text',
        x: 60.0,
        y: 140.0,
        width: 110.0,
        height: 32.0,
        text: 'Transfer Function',
        fontSize: 18.0,
        isBold: true,
        isItalic: true,
        align: TextObjectAlign.center,
        colorArgb: 0xFF1E3A8A,
        colorFollowsTheme: false,
      );
      const eqObj = EquationPageObject(
        id: 'obj-eq',
        x: 80.0,
        y: 180.0,
        width: 140.0,
        height: 48.0,
        latex: r'H(s) = \frac{1}{1 + sRC}',
        colorArgb: 0xFF111827,
        fontSizePt: 24.0,
      );
      const stickyObj = StickyNotePageObject(
        id: 'obj-sticky',
        x: 180.0,
        y: 70.0,
        width: 130.0,
        height: 110.0,
        text: 'Check cutoff frequency',
        noteColor: StickyNoteColor.blue,
        fontSize: 13.5,
      );

      final createdAt = DateTime.utc(2026, 7, 1, 12, 0);
      final element = ReusableElement.fromSelection(
        id: 'elem-filter-1',
        title: 'Bode Template',
        category: 'Control Systems',
        tags: <String>['Laplace', 'Bode', 'STEM'],
        strokes: <Stroke>[stroke1, stroke2],
        objects: <PageObject>[shapeObj, textObj, eqObj, stickyObj],
        now: createdAt,
      );

      await repo.saveElement(element);

      // Reload from a fresh repository instance pointing to the same directory.
      final freshRepo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );
      final loaded = await freshRepo.getElement('elem-filter-1');

      expect(loaded, isNotNull);
      expect(loaded!.id, 'elem-filter-1');
      expect(loaded.title, 'Bode Template');
      expect(loaded.category, 'Control Systems');
      expect(loaded.tags, <String>['Laplace', 'Bode', 'STEM']);
      expect(loaded.createdAt, createdAt);
      expect(loaded.width, closeTo(element.width, 1e-6));
      expect(loaded.height, closeTo(element.height, 1e-6));

      expect(loaded.strokes.length, 2);
      expect(loaded.strokes[0].style.toolType, InkToolType.fountainPen);
      expect(loaded.strokes[0].style.colorArgb, 0xFFDC2626);
      expect(loaded.strokes[0].style.baseWidth, closeTo(2.75, 1e-4));
      expect(loaded.strokes[0].style.lineType, StrokeLineType.dashed);
      expect(loaded.strokes[0].style.colorFollowsTheme, isTrue);
      expect(loaded.strokes[0].points.length, 3);
      expect(loaded.strokes[0].points[1].pressure, closeTo(0.85, 1e-4));
      expect(
        loaded.strokes[0].points[1].x,
        closeTo(element.strokes[0].points[1].x, 1e-3),
      );
      expect(
        loaded.strokes[0].points[1].y,
        closeTo(element.strokes[0].points[1].y, 1e-3),
      );
      expect(loaded.strokes[1].style.toolType, InkToolType.highlighter);
      expect(loaded.strokes[1].style.opacity, closeTo(0.35, 1e-4));

      expect(loaded.objects.length, 4);
      expect(loaded.objects[0], isA<ShapePageObject>());
      final loadedShape = loaded.objects[0] as ShapePageObject;
      expect(loadedShape.shapeKind, PresetShapeKind.cartesianAxes);
      expect(loadedShape.cartesianTickCount, 6);
      expect(loadedShape.lineStyle, StrokeLineType.dotted);

      expect(loaded.objects[1], isA<TextPageObject>());
      final loadedText = loaded.objects[1] as TextPageObject;
      expect(loadedText.text, 'Transfer Function');
      expect(loadedText.isBold, isTrue);
      expect(loadedText.isItalic, isTrue);
      expect(loadedText.align, TextObjectAlign.center);

      expect(loaded.objects[2], isA<EquationPageObject>());
      final loadedEq = loaded.objects[2] as EquationPageObject;
      expect(loadedEq.latex, r'H(s) = \frac{1}{1 + sRC}');
      expect(loadedEq.fontSizePt, 24.0);

      expect(loaded.objects[3], isA<StickyNotePageObject>());
      final loadedSticky = loaded.objects[3] as StickyNotePageObject;
      expect(loadedSticky.text, 'Check cutoff frequency');
      expect(loadedSticky.noteColor, StickyNoteColor.blue);
    });

    test('search by title/tag/category, category filter, sorting, and listCategories', () async {
      final tempDir = await createTempDir();
      final repo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );

      final e1 = ReusableElement.fromSelection(
        id: 'e1',
        title: 'Wheatstone Bridge',
        category: 'Circuits',
        tags: <String>['Resistor', 'DC'],
        strokes: <Stroke>[_sampleStroke(id: 's1', offsetX: 0, offsetY: 0)],
        now: DateTime.utc(2026, 1, 1, 10),
      );
      final e2 = ReusableElement.fromSelection(
        id: 'e2',
        title: 'Free Body Diagram',
        category: 'Physics',
        tags: <String>['Mechanics', 'Vectors'],
        strokes: <Stroke>[_sampleStroke(id: 's2', offsetX: 0, offsetY: 0)],
        now: DateTime.utc(2026, 1, 3, 10),
      );
      final e3 = ReusableElement.fromSelection(
        id: 'e3',
        title: 'MOSFET Amplifier',
        category: 'Circuits',
        tags: <String>['Transistor', 'Analog'],
        objects: const <PageObject>[
          TextPageObject(
            id: 't1',
            x: 0,
            y: 0,
            width: 50,
            height: 20,
            text: 'M1',
          ),
        ],
        now: DateTime.utc(2026, 1, 2, 10),
      );

      await repo.saveElement(e1);
      await repo.saveElement(e2);
      await repo.saveElement(e3);

      // Sorted by updatedAt desc: e2 (Jan 3), e3 (Jan 2), e1 (Jan 1).
      final all = await repo.listElements();
      expect(all.map((e) => e.id), <String>['e2', 'e3', 'e1']);

      // Search by title (case-insensitive).
      final byTitle = await repo.listElements(query: 'mosfet');
      expect(byTitle.map((e) => e.id), <String>['e3']);

      // Search by tag.
      final byTag = await repo.listElements(query: 'resistor');
      expect(byTag.map((e) => e.id), <String>['e1']);

      // Search by category substring.
      final byCategoryQuery = await repo.listElements(query: 'phys');
      expect(byCategoryQuery.map((e) => e.id), <String>['e2']);

      // Exact case-insensitive category filter.
      final circuitsOnly = await repo.listElements(category: 'circuits');
      expect(circuitsOnly.map((e) => e.id), <String>['e3', 'e1']);

      // Combined category + query filter.
      final combined = await repo.listElements(
        category: 'Circuits',
        query: 'analog',
      );
      expect(combined.map((e) => e.id), <String>['e3']);

      // Distinct sorted categories.
      expect(await repo.listCategories(), <String>['Circuits', 'Physics']);
    });

    test('renameElement updates title, category, and tags across repository restarts', () async {
      final tempDir = await createTempDir();
      final repo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );

      final initial = ReusableElement.fromSelection(
        id: 'el-rename',
        title: 'Draft Diagram',
        category: 'General',
        tags: <String>['wip'],
        strokes: <Stroke>[_sampleStroke(id: 's-r', offsetX: 10, offsetY: 10)],
        now: DateTime.utc(2025, 5, 1),
      );
      await repo.saveElement(initial);

      final renamed = await repo.renameElement(
        'el-rename',
        title: '  Op-Amp Integrator  ',
        category: '  Electronics ',
        tags: <String>['OpAmp', 'Analog', 'opamp'],
      );
      expect(renamed, isNotNull);
      expect(renamed!.title, 'Op-Amp Integrator');
      expect(renamed.category, 'Electronics');
      expect(renamed.tags, <String>['OpAmp', 'Analog']);
      expect(renamed.strokes.length, 1);
      expect(
        renamed.updatedAt.isAfter(initial.updatedAt) ||
            renamed.updatedAt.isAtSameMomentAs(initial.updatedAt),
        isTrue,
      );

      // Verify persistence with a brand new repository instance.
      final freshRepo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );
      final reloaded = await freshRepo.getElement('el-rename');
      expect(reloaded, isNotNull);
      expect(reloaded!.title, 'Op-Amp Integrator');
      expect(reloaded.category, 'Electronics');
      expect(reloaded.tags, <String>['OpAmp', 'Analog']);
      expect(reloaded.strokes.length, 1);

      // Missing element returns null.
      expect(
        await freshRepo.renameElement('does-not-exist', title: 'Nope'),
        isNull,
      );
    });

    test('deleteElement removes entry from index and deletes payload files on disk', () async {
      final tempDir = await createTempDir();
      final repo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );

      final el = ReusableElement.fromSelection(
        id: 'el-del',
        title: 'Disposable',
        strokes: <Stroke>[_sampleStroke(id: 'sd', offsetX: 0, offsetY: 0)],
        objects: const <PageObject>[
          StickyNotePageObject(
            id: 'od',
            x: 10,
            y: 10,
            width: 80,
            height: 80,
            text: 'note',
          ),
        ],
      );
      await repo.saveElement(el);

      final dir = await repo.elementsDir();
      final inkFile = File(p.join(dir.path, 'el-del.ink'));
      final objectsFile = File(p.join(dir.path, 'el-del.objects.json'));
      expect(await inkFile.exists(), isTrue);
      expect(await objectsFile.exists(), isTrue);

      final deleted = await repo.deleteElement('el-del');
      expect(deleted, isTrue);
      expect(await inkFile.exists(), isFalse);
      expect(await objectsFile.exists(), isFalse);
      expect(await repo.getElement('el-del'), isNull);
      expect(await repo.listElements(), isEmpty);

      // Deleting again returns false.
      expect(await repo.deleteElement('el-del'), isFalse);
    });

    test('rejects path traversal and invalid element IDs', () async {
      final tempDir = await createTempDir();
      final repo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );

      for (final badId in <String>[
        '',
        '   ',
        '..',
        '../evil',
        'sub/elem',
        r'sub\elem',
        'bad\x00id',
      ]) {
        expect(ElementsRepository.isValidElementId(badId), isFalse);
        await expectLater(() => repo.getElement(badId), throwsFormatException);
        await expectLater(
          () => repo.deleteElement(badId),
          throwsFormatException,
        );
        final badElement = ReusableElement.fromSelection(
          id: badId,
          title: 'Bad',
        );
        await expectLater(
          () => repo.saveElement(badElement),
          throwsFormatException,
        );
      }
    });

    test('recovers from corrupt index.json using index.json.bak and falls back cleanly without .bak', () async {
      final tempDir = await createTempDir();
      final repo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );

      final first = ReusableElement.fromSelection(
        id: 'el-1',
        title: 'First Saved',
        strokes: <Stroke>[_sampleStroke(id: 's1', offsetX: 0, offsetY: 0)],
        now: DateTime.utc(2026, 2, 1),
      );
      final second = ReusableElement.fromSelection(
        id: 'el-2',
        title: 'Second Saved',
        strokes: <Stroke>[_sampleStroke(id: 's2', offsetX: 0, offsetY: 0)],
        now: DateTime.utc(2026, 2, 2),
      );

      // First save creates index.json; second save creates index.json.bak containing el-1.
      await repo.saveElement(first);
      await repo.saveElement(second);

      final dir = await repo.elementsDir();
      final indexFile = File(p.join(dir.path, 'index.json'));
      final backupFile = File(p.join(dir.path, 'index.json.bak'));
      expect(await backupFile.exists(), isTrue);

      // Corrupt primary index.json -> should recover el-1 from index.json.bak.
      await indexFile.writeAsString('{not valid json!!!', flush: true);
      final recovered = await repo.listElements();
      expect(recovered.map((e) => e.id), <String>['el-1']);

      // Remove backup too -> should return empty list cleanly without throwing.
      await backupFile.delete();
      final fallback = await repo.listElements();
      expect(fallback, isEmpty);
    });

    test('handles corrupt .ink and .objects.json payloads gracefully without crashing', () async {
      final tempDir = await createTempDir();
      final repo = ElementsRepository(
        directories: AppDirectories(overrideRootDir: tempDir),
      );

      final healthy = ReusableElement.fromSelection(
        id: 'el-healthy',
        title: 'Healthy Element',
        strokes: <Stroke>[_sampleStroke(id: 'sh', offsetX: 0, offsetY: 0)],
        now: DateTime.utc(2026, 3, 3),
      );
      final corruptInkOnly = ReusableElement.fromSelection(
        id: 'el-bad-ink',
        title: 'Corrupt Ink Only',
        strokes: <Stroke>[_sampleStroke(id: 'sbi', offsetX: 0, offsetY: 0)],
        now: DateTime.utc(2026, 3, 2),
      );
      final corruptObjOnly = ReusableElement.fromSelection(
        id: 'el-bad-obj',
        title: 'Corrupt Objects Only',
        objects: const <PageObject>[
          TextPageObject(
            id: 'to',
            x: 0,
            y: 0,
            width: 60,
            height: 20,
            text: 'hi',
          ),
        ],
        now: DateTime.utc(2026, 3, 1),
      );
      final mixedPartialCorrupt = ReusableElement.fromSelection(
        id: 'el-mixed',
        title: 'Mixed Element',
        strokes: <Stroke>[_sampleStroke(id: 'sm', offsetX: 0, offsetY: 0)],
        objects: const <PageObject>[
          TextPageObject(
            id: 'tm',
            x: 0,
            y: 0,
            width: 60,
            height: 20,
            text: 'ok',
          ),
        ],
        now: DateTime.utc(2026, 3, 4),
      );

      await repo.saveElement(healthy);
      await repo.saveElement(corruptInkOnly);
      await repo.saveElement(corruptObjOnly);
      await repo.saveElement(mixedPartialCorrupt);

      final dir = await repo.elementsDir();
      await File(p.join(dir.path, 'el-bad-ink.ink'))
          .writeAsBytes(<int>[0xDE, 0xAD, 0xBE, 0xEF, 0x01], flush: true);
      await File(p.join(dir.path, 'el-bad-obj.objects.json'))
          .writeAsString('<<<corrupt json>>>', flush: true);
      await File(p.join(dir.path, 'el-mixed.objects.json'))
          .writeAsString('{broken', flush: true);

      final listed = await repo.listElements();
      final ids = listed.map((e) => e.id).toList();
      expect(ids, contains('el-healthy'));
      expect(ids, contains('el-mixed'));
      expect(ids, isNot(contains('el-bad-ink')));
      expect(ids, isNot(contains('el-bad-obj')));

      final mixedLoaded = listed.firstWhere((e) => e.id == 'el-mixed');
      expect(mixedLoaded.strokes.length, 1);
      expect(mixedLoaded.objects, isEmpty);
    });
  });

  group('Riverpod elements providers', () {
    test('elementsListProvider, search, category, and filteredElementsProvider work reactively', () async {
      final tempDir = await createTempDir();
      final container = ProviderContainer(
        overrides: [
          appDirectoriesProvider.overrideWithValue(
            AppDirectories(overrideRootDir: tempDir),
          ),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(elementsListProvider.future);
      expect(initial, isEmpty);

      final notifier = container.read(elementsListProvider.notifier);
      await notifier.saveElement(
        ReusableElement.fromSelection(
          id: 'p1',
          title: 'Diode Bridge',
          category: 'Circuits',
          tags: <String>['Rectifier'],
          strokes: <Stroke>[_sampleStroke(id: 'ps1', offsetX: 0, offsetY: 0)],
          now: DateTime.utc(2026, 4, 1),
        ),
      );
      await notifier.saveElement(
        ReusableElement.fromSelection(
          id: 'p2',
          title: 'Unit Circle',
          category: 'Math',
          tags: <String>['Trigonometry'],
          objects: const <PageObject>[
            ShapePageObject(
              id: 'po1',
              x: 0,
              y: 0,
              width: 100,
              height: 100,
              shapeKind: PresetShapeKind.circle,
            ),
          ],
          now: DateTime.utc(2026, 4, 2),
        ),
      );

      expect(container.read(elementsCategoriesProvider), <String>[
        'Circuits',
        'Math',
      ]);
      expect(
        container.read(filteredElementsProvider).asData?.value.map((e) => e.id),
        <String>['p2', 'p1'],
      );

      // Filter by category.
      container
          .read(elementsSelectedCategoryProvider.notifier)
          .select('Circuits');
      expect(
        container.read(filteredElementsProvider).asData?.value.map((e) => e.id),
        <String>['p1'],
      );

      // Filter by search query matching tag while category is cleared.
      container.read(elementsSelectedCategoryProvider.notifier).clear();
      container.read(elementsSearchQueryProvider.notifier).setQuery('trig');
      expect(
        container.read(filteredElementsProvider).asData?.value.map((e) => e.id),
        <String>['p2'],
      );

      // Clear search query -> both visible.
      container.read(elementsSearchQueryProvider.notifier).clear();
      expect(container.read(filteredElementsProvider).asData?.value.length, 2);

      // Rename updates list & categories reactively.
      await notifier.renameElement(
        'p1',
        title: 'Full-Wave Rectifier',
        category: 'Power Electronics',
      );
      expect(container.read(elementsCategoriesProvider), <String>[
        'Math',
        'Power Electronics',
      ]);
      expect(
        container
            .read(elementsListProvider)
            .asData
            ?.value
            .firstWhere((e) => e.id == 'p1')
            .title,
        'Full-Wave Rectifier',
      );

      // Delete removes element reactively.
      final removed = await notifier.deleteElement('p2');
      expect(removed, isTrue);
      expect(
        container.read(filteredElementsProvider).asData?.value.map((e) => e.id),
        <String>['p1'],
      );

      // Reload keeps persisted state consistent.
      await notifier.reload();
      expect(
        container.read(elementsListProvider).asData?.value.map((e) => e.id),
        <String>['p1'],
      );
    });
  });
}
