import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_export_service.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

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

final class _LoadTestLibrary {
  _LoadTestLibrary._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.repo,
    required this.inkpack,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;
  final InkpackService inkpack;

  static Future<_LoadTestLibrary> create(
    String prefix, {
    required Directory tempBaseDir,
  }) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final repo = LibraryRepository(database: db, storage: storage);
    final inkpack = InkpackService(
      repository: repo,
      storage: storage,
      tempBaseDir: tempBaseDir,
    );
    return _LoadTestLibrary._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      repo: repo,
      inkpack: inkpack,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

const List<int> _kColorPalette = <int>[
  0xFF1A1D24,
  0xFF2563EB,
  0xFFDC2626,
  0xFF059669,
  0xFFD97706,
  0xFF7C3AED,
];

/// Deterministically generates [strokeCount] strokes, each with
/// [pointsPerStroke] sampled points covering all tool types, line patterns,
/// colors, variable pressure, tilt, and timestamps.
List<Stroke> _generateDeterministicStrokes({
  required String idPrefix,
  required int strokeCount,
  required int pointsPerStroke,
  int seedOffset = 0,
}) {
  final strokes = <Stroke>[];
  var tsMicros = 1000000 + seedOffset * 100000;

  for (var s = 0; s < strokeCount; s++) {
    final idx = s + seedOffset;
    final toolType = InkToolType.values[idx % InkToolType.values.length];
    final lineType = toolType == InkToolType.highlighter
        ? StrokeLineType.solid
        : StrokeLineType.values[(idx ~/ InkToolType.values.length) %
            StrokeLineType.values.length];
    final colorArgb = _kColorPalette[idx % _kColorPalette.length];
    final baseWidth = toolType == InkToolType.highlighter
        ? 14.0
        : 1.5 + (idx % 6) * 0.65;
    final opacity = toolType == InkToolType.highlighter
        ? 0.35
        : (toolType == InkToolType.pencil ? 0.65 : 0.95);

    final startX = 24.0 + ((s * 37) % 140);
    final startY = 28.0 + ((s * 19) % 740);
    final amplitude = 6.0 + (idx % 5) * 3.5;
    final freq = 0.08 + (idx % 4) * 0.03;

    final points = <StrokePoint>[];
    for (var j = 0; j < pointsPerStroke; j++) {
      final t = j / math.max(1, pointsPerStroke - 1);
      final x = startX + t * 400.0;
      final y = startY + math.sin(j * freq + idx * 0.4) * amplitude;
      final pressure =
          (0.20 + 0.70 * (0.5 + 0.5 * math.sin(j * 0.11 + idx))).clamp(0.0, 1.0);
      final tiltX = 0.35 * math.cos(j * 0.07 + idx * 0.2);
      final tiltY = 0.30 * math.sin(j * 0.09 + idx * 0.3);
      points.add(
        StrokePoint(
          x: x,
          y: y,
          pressure: pressure,
          tiltX: tiltX,
          tiltY: tiltY,
          timestampMicros: tsMicros,
        ),
      );
      tsMicros += 4000;
    }

    strokes.add(
      Stroke(
        id: '${idPrefix}_s_$s',
        zIndex: s,
        style: StrokeStyle(
          toolType: toolType,
          colorArgb: colorArgb,
          baseWidth: baseWidth,
          opacity: opacity,
          smoothing: 0.35 + (idx % 5) * 0.1,
          streamline: 0.0,
          pressureSensitivity: 0.55 + (idx % 4) * 0.1,
          simulatePressure: idx.isEven,
          colorFollowsTheme: idx % 3 == 0,
          lineType: lineType,
          isUniformShape: idx % 11 == 0,
        ),
        points: points,
      ),
    );
  }

  return strokes;
}

void _expectStrokeMatchesFloat32(
  Stroke actual,
  Stroke expected, {
  required String contextLabel,
}) {
  expect(actual.id, expected.id, reason: '$contextLabel id');
  expect(actual.zIndex, expected.zIndex, reason: '$contextLabel zIndex');
  expect(
    actual.style.toolType,
    expected.style.toolType,
    reason: '$contextLabel toolType',
  );
  expect(
    actual.style.colorArgb,
    expected.style.colorArgb,
    reason: '$contextLabel colorArgb',
  );
  expect(
    actual.style.lineType,
    expected.style.lineType,
    reason: '$contextLabel lineType',
  );
  expect(
    actual.style.simulatePressure,
    expected.style.simulatePressure,
    reason: '$contextLabel simulatePressure',
  );
  expect(
    actual.style.colorFollowsTheme,
    expected.style.colorFollowsTheme,
    reason: '$contextLabel colorFollowsTheme',
  );
  expect(
    actual.style.isUniformShape,
    expected.style.isUniformShape,
    reason: '$contextLabel isUniformShape',
  );
  expect(
    actual.style.baseWidth,
    closeTo(expected.style.baseWidth, 1e-4),
    reason: '$contextLabel baseWidth',
  );
  expect(
    actual.style.opacity,
    closeTo(expected.style.opacity, 1e-4),
    reason: '$contextLabel opacity',
  );
  expect(
    actual.style.smoothing,
    closeTo(expected.style.smoothing, 1e-4),
    reason: '$contextLabel smoothing',
  );
  expect(
    actual.style.streamline,
    closeTo(expected.style.streamline, 1e-4),
    reason: '$contextLabel streamline',
  );
  expect(
    actual.style.pressureSensitivity,
    closeTo(expected.style.pressureSensitivity, 1e-4),
    reason: '$contextLabel pressureSensitivity',
  );
  expect(
    actual.points.length,
    expected.points.length,
    reason: '$contextLabel point count',
  );

  final sampleIndices = <int>{
    0,
    expected.points.length ~/ 2,
    expected.points.length - 1,
  };
  for (final ptIdx in sampleIndices) {
    final aPt = actual.points[ptIdx];
    final ePt = expected.points[ptIdx];
    expect(aPt.x, closeTo(ePt.x, 1e-3), reason: '$contextLabel pt[$ptIdx].x');
    expect(aPt.y, closeTo(ePt.y, 1e-3), reason: '$contextLabel pt[$ptIdx].y');
    expect(
      aPt.pressure,
      closeTo(ePt.pressure, 1e-4),
      reason: '$contextLabel pt[$ptIdx].pressure',
    );
    expect(
      aPt.tiltX,
      closeTo(ePt.tiltX, 1e-4),
      reason: '$contextLabel pt[$ptIdx].tiltX',
    );
    expect(
      aPt.tiltY,
      closeTo(ePt.tiltY, 1e-4),
      reason: '$contextLabel pt[$ptIdx].tiltY',
    );
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Sprint 1 — Performance Load & Stress Suite', () {
    test(
      '1. Dense page INK1 isolate encode/decode round-trips 52,500 points faithfully',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'ink_notes_sprint1_ink1_',
        );
        addTearDown(() => _deleteTempDirSafely(tempRoot));

        final dirs = AppDirectories(overrideRootDir: tempRoot);
        final storage = PageStorageService(directories: dirs);

        const strokeCount = 250;
        const pointsPerStroke = 210;
        const expectedTotalPoints = strokeCount * pointsPerStroke; // 52,500
        const notebookId = 'nb-sprint1-dense';
        const pageId = 'page-dense-52500';

        final strokes = _generateDeterministicStrokes(
          idPrefix: 'dense',
          strokeCount: strokeCount,
          pointsPerStroke: pointsPerStroke,
        );

        final encodeSw = Stopwatch()..start();
        final relPath = await storage.savePageStrokes(
          notebookId: notebookId,
          pageId: pageId,
          strokes: strokes,
        );
        encodeSw.stop();

        final inkFile = await dirs.resolveRelativeFile(relPath);
        expect(await inkFile.exists(), isTrue);
        final fileBytes = await inkFile.length();
        expect(fileBytes, greaterThan(0));
        expect(await PageStorageService.tempFileFor(inkFile).exists(), isFalse);

        final decodeSw = Stopwatch()..start();
        final decoded = await storage.loadPageStrokes(relPath);
        decodeSw.stop();

        expect(decoded.length, strokeCount);
        final totalDecodedPoints = decoded.fold<int>(
          0,
          (sum, s) => sum + s.points.length,
        );
        expect(totalDecodedPoints, expectedTotalPoints);

        // Spot-check first, middle, and last strokes for full style + point fidelity.
        for (final idx in const <int>[0, strokeCount ~/ 2, strokeCount - 1]) {
          _expectStrokeMatchesFloat32(
            decoded[idx],
            strokes[idx],
            contextLabel: 'stroke[$idx]',
          );
        }

        // Generous upper bounds to catch severe regressions without CI flakiness.
        expect(encodeSw.elapsedMilliseconds, lessThan(15000));
        expect(decodeSw.elapsedMilliseconds, lessThan(15000));

        // ignore: avoid_print
        print(
          '[Sprint1 Load] INK1 $totalDecodedPoints pts: '
          'encode=${encodeSw.elapsedMilliseconds}ms, '
          'decode=${decodeSw.elapsedMilliseconds}ms, '
          'fileBytes=$fileBytes',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      '2. Streaming .inkpack export & import round-trips 120 pages + assets with zero leftover staging files',
      () async {
        final stagingBaseDir = await Directory.systemTemp.createTemp(
          'ink_notes_sprint1_stage_',
        );
        final workDir = await Directory.systemTemp.createTemp(
          'ink_notes_sprint1_work_',
        );
        final sourceLib = await _LoadTestLibrary.create(
          'ink_notes_sprint1_src_',
          tempBaseDir: stagingBaseDir,
        );
        final targetLib = await _LoadTestLibrary.create(
          'ink_notes_sprint1_dst_',
          tempBaseDir: stagingBaseDir,
        );

        addTearDown(() async {
          await sourceLib.dispose();
          await targetLib.dispose();
          await _deleteTempDirSafely(workDir);
          await _deleteTempDirSafely(stagingBaseDir);
        });

        const pageCount = 120;
        const strokesPerPage = 6;
        const pointsPerStroke = 25;

        final folder = await sourceLib.repo.createFolder(name: 'STEM Archive');
        final nb = await sourceLib.repo.createNotebook(
          title: 'Sprint 1 Stress 120 Pages',
          folderId: folder.id,
          createStarterPage: false,
        );

        // Stage 2 synthetic PNG image assets inside the source notebook.
        final assetBytesA = Uint8List.fromList(<int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          for (var b = 0; b < 512; b++) (b * 37 + 13) & 0xFF,
        ]);
        final assetBytesB = Uint8List.fromList(<int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          for (var b = 0; b < 512; b++) (b * 53 + 7) & 0xFF,
        ]);
        final srcImgFileA = File(p.join(workDir.path, 'diagram_a.png'));
        final srcImgFileB = File(p.join(workDir.path, 'diagram_b.png'));
        await srcImgFileA.writeAsBytes(assetBytesA, flush: true);
        await srcImgFileB.writeAsBytes(assetBytesB, flush: true);

        final relImgA = await sourceLib.repo.copyImageForNotebook(
          notebookId: nb.id,
          sourceImagePath: srcImgFileA.path,
        );
        final relImgB = await sourceLib.repo.copyImageForNotebook(
          notebookId: nb.id,
          sourceImagePath: srcImgFileB.path,
        );

        const spotCheckIndices = <int>{0, pageCount ~/ 2, pageCount - 1};
        final expectedStrokesByIndex = <int, List<Stroke>>{};
        final expectedSidecarsByIndex = <int, PageSidecarData>{};

        for (var i = 0; i < pageCount; i++) {
          final template =
              PaperTemplate.values[i % PaperTemplate.values.length];
          final background =
              PageBackground.values[i % PageBackground.values.length];
          final page = await sourceLib.repo.insertPage(
            notebookId: nb.id,
            pageIndex: i,
            style: PageStyle(template: template, background: background),
          );

          final pageStrokes = _generateDeterministicStrokes(
            idPrefix: 'p$i',
            strokeCount: strokesPerPage,
            pointsPerStroke: pointsPerStroke,
            seedOffset: i * 13,
          );
          await sourceLib.repo.savePageInk(
            notebookId: nb.id,
            pageId: page.id,
            strokes: pageStrokes,
          );

          final objects = <PageObject>[
            TextPageObject(
              id: 'txt-$i',
              x: 36.0,
              y: 42.0,
              width: 260.0,
              height: 54.0,
              text: 'Page ${i + 1}: E = mc^2 + p^2 c^2',
              fontSize: 15.0,
              isBold: i.isEven,
            ),
            if (spotCheckIndices.contains(i))
              ShapePageObject(
                id: 'shape-$i',
                x: 320.0,
                y: 64.0,
                width: 180.0,
                height: 140.0,
                shapeKind: PresetShapeKind.cartesianAxes,
                cartesianAxesMode: CartesianAxesMode.fourQuadrant,
                cartesianTickCount: 4,
              ),
            if (i == 0)
              ImagePageObject(
                id: 'img-first',
                x: 48.0,
                y: 220.0,
                width: 240.0,
                height: 160.0,
                imageRelPath: relImgA,
              ),
            if (i == pageCount - 1)
              ImagePageObject(
                id: 'img-last',
                x: 48.0,
                y: 220.0,
                width: 240.0,
                height: 160.0,
                imageRelPath: relImgB,
              ),
          ];

          final sidecar = PageSidecarData(
            objects: objects,
            rotationQuarterTurns: i % 4,
            isBookmarked: i % 15 == 0,
            outlineTitle: i % 10 == 0 ? 'Section ${i ~/ 10 + 1}' : null,
          );
          await sourceLib.repo.savePageSidecar(
            notebookId: nb.id,
            pageId: page.id,
            data: sidecar,
          );

          if (spotCheckIndices.contains(i)) {
            expectedStrokesByIndex[i] = pageStrokes;
            expectedSidecarsByIndex[i] = sidecar;
          }
        }

        final archivePath = p.join(workDir.path, 'stress_120_pages.inkpack');
        final exportSw = Stopwatch()..start();
        final exportResult = await sourceLib.inkpack.exportNotebookToInkpack(
          notebookId: nb.id,
          destinationFilePath: archivePath,
        );
        exportSw.stop();

        expect(exportResult.notebookCount, 1);
        expect(exportResult.pageCount, pageCount);
        expect(exportResult.assetCount, 2);
        expect(exportResult.totalBytes, greaterThan(0));

        final archiveFile = File(archivePath);
        expect(await archiveFile.exists(), isTrue);
        expect(await archiveFile.length(), exportResult.totalBytes);

        // No leftover .tmp files next to the exported .inkpack archive.
        final leftoverWorkTemps = workDir
            .listSync()
            .where((e) => e.path.toLowerCase().endsWith('.tmp'))
            .toList();
        expect(leftoverWorkTemps, isEmpty);

        final importSw = Stopwatch()..start();
        final importResult = await targetLib.inkpack.importInkpack(
          archiveFilePath: archivePath,
        );
        importSw.stop();

        expect(importResult.importedNotebooks, hasLength(1));
        expect(importResult.importedPagesCount, pageCount);
        expect(importResult.importedFoldersCount, 1);

        final importedNb = importResult.importedNotebooks.single;
        final importedPages = await targetLib.repo.getActivePages(importedNb.id);
        expect(importedPages, hasLength(pageCount));
        for (var i = 0; i < pageCount; i++) {
          expect(importedPages[i].pageIndex, i);
        }

        // Spot-check first, middle, and last imported pages (.ink strokes + .json sidecars + assets).
        for (final idx in spotCheckIndices) {
          final importedPage = importedPages[idx];
          final decodedStrokes = await targetLib.repo.loadPageInk(importedPage);
          final expectedStrokes = expectedStrokesByIndex[idx]!;
          expect(decodedStrokes.length, expectedStrokes.length);
          for (var s = 0; s < expectedStrokes.length; s++) {
            _expectStrokeMatchesFloat32(
              decodedStrokes[s],
              expectedStrokes[s],
              contextLabel: 'page[$idx].stroke[$s]',
            );
          }

          final importedSidecar = await targetLib.repo.loadPageSidecar(
            notebookId: importedNb.id,
            pageId: importedPage.id,
          );
          final expectedSidecar = expectedSidecarsByIndex[idx]!;
          expect(importedSidecar.outlineTitle, expectedSidecar.outlineTitle);
          expect(importedSidecar.isBookmarked, expectedSidecar.isBookmarked);
          expect(
            importedSidecar.rotationQuarterTurns,
            expectedSidecar.rotationQuarterTurns,
          );
          expect(importedSidecar.objects.length, expectedSidecar.objects.length);

          final importedText =
              importedSidecar.objects.whereType<TextPageObject>().single;
          final expectedText =
              expectedSidecar.objects.whereType<TextPageObject>().single;
          expect(importedText.text, expectedText.text);
          expect(importedText.isBold, expectedText.isBold);

          final importedImages =
              importedSidecar.objects.whereType<ImagePageObject>().toList();
          if (idx == 0 || idx == pageCount - 1) {
            expect(importedImages, hasLength(1));
            final resolvedAsset =
                await targetLib.storage.resolveImageFile(importedImages.single);
            expect(resolvedAsset, isNotNull);
            expect(await resolvedAsset!.exists(), isTrue);
            final expectedBytes = idx == 0 ? assetBytesA : assetBytesB;
            expect(await resolvedAsset.readAsBytes(), expectedBytes);
          }
        }

        // Zero leftover staging temp files/directories in stagingBaseDir.
        expect(stagingBaseDir.listSync(), isEmpty);

        // Generous upper bounds for 120-page streaming pack + unpack.
        expect(exportSw.elapsedMilliseconds, lessThan(30000));
        expect(importSw.elapsedMilliseconds, lessThan(30000));

        // ignore: avoid_print
        print(
          '[Sprint1 Load] Inkpack $pageCount pages: '
          'export=${exportSw.elapsedMilliseconds}ms, '
          'import=${importSw.elapsedMilliseconds}ms, '
          'archiveBytes=${exportResult.totalBytes}',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      '3. Background-isolate multi-page vector PDF export renders 24 rich STEM pages cleanly',
      () async {
        final workDir = await Directory.systemTemp.createTemp(
          'ink_notes_sprint1_pdf_',
        );
        addTearDown(() => _deleteTempDirSafely(workDir));

        const pageCount = 24;
        const templates = <PaperTemplate>[
          PaperTemplate.lined,
          PaperTemplate.grid,
          PaperTemplate.dotted,
          PaperTemplate.cornell,
          PaperTemplate.engineeringGrid,
          PaperTemplate.hexagonal,
          PaperTemplate.isometric,
          PaperTemplate.blank,
        ];
        const stemShapes = <PresetShapeKind>[
          PresetShapeKind.cartesianAxes,
          PresetShapeKind.vector,
          PresetShapeKind.curlyBracket,
          PresetShapeKind.polyline,
          PresetShapeKind.cuboid,
          PresetShapeKind.cylinder,
        ];
        const equations = <String>[
          r'\int_{0}^{\infty} e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}',
          r'\nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}',
          r'\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}',
          r'i\hbar \frac{\partial \psi}{\partial t} = \hat{H}\psi',
        ];

        final pages = <ExportablePageData>[];
        for (var i = 0; i < pageCount; i++) {
          final template = templates[i % templates.length];
          final background =
              PageBackground.values[i % PageBackground.values.length];
          final shapeKind = stemShapes[i % stemShapes.length];

          // Dense mix of pen, highlighter, fountain, pencil, and dashed strokes.
          final strokes = _generateDeterministicStrokes(
            idPrefix: 'pdf_p$i',
            strokeCount: 16,
            pointsPerStroke: 40,
            seedOffset: i * 7,
          );

          final objects = <PageObject>[
            ShapePageObject(
              id: 'pdf_shape_$i',
              x: 42.0,
              y: 52.0,
              width: 220.0,
              height: 170.0,
              shapeKind: shapeKind,
              strokeColorArgb: 0xFF2563EB,
              strokeWidth: 2.2,
              fillColorArgb: shapeKind.isOpenPath ? null : 0xFF93C5FD,
              cartesianAxesMode: CartesianAxesMode.fourQuadrant,
              cartesianTickCount: 4,
              vectorStartNorm: const Vec2(0.1, 0.85),
              vectorEndNorm: const Vec2(0.9, 0.15),
              bracketOrientation: CurlyBracketOrientation.top,
              polylinePoints: const <Vec2>[
                Vec2(0.1, 0.9),
                Vec2(0.5, 0.12),
                Vec2(0.9, 0.86),
              ],
              polylineClosed: true,
            ),
            TextPageObject(
              id: 'pdf_text_$i',
              x: 290.0,
              y: 56.0,
              width: 255.0,
              height: 110.0,
              text:
                  'Page ${i + 1} (${template.name})\nVector STEM notes & derivation checkpoints.',
              fontSize: 14.0,
              isBold: i.isEven,
            ),
            StickyNotePageObject(
              id: 'pdf_sticky_$i',
              x: 290.0,
              y: 190.0,
              width: 190.0,
              height: 110.0,
              text: 'Check boundary conditions at t = ${i + 1}s',
              noteColor: StickyNoteColor.values[i % StickyNoteColor.values.length],
              fontSize: 13.0,
            ),
            EquationPageObject(
              id: 'pdf_eq_$i',
              x: 48.0,
              y: 260.0,
              width: 320.0,
              height: 78.0,
              latex: equations[i % equations.length],
              fontSizePt: 20.0,
            ),
            TapePageObject(
              id: 'pdf_tape_$i',
              x: 48.0,
              y: 365.0,
              width: 240.0,
              height: 42.0,
              colorArgb: TapePageObject.palette[i % TapePageObject.palette.length],
              isRevealed: i.isOdd,
              label: 'Recall #${i + 1}',
            ),
          ];

          pages.add(
            ExportablePageData(
              widthPt: 595.0,
              heightPt: 842.0,
              style: PageStyle(template: template, background: background),
              strokes: strokes,
              objects: objects,
            ),
          );
        }

        const exporter = PdfExportService();

        final buildSw = Stopwatch()..start();
        final pdfBytes = await exporter.buildPdfBytes(
          title: 'Sprint 1 Multi-Page STEM Export',
          pages: pages,
        );
        buildSw.stop();

        expect(pdfBytes, isNotEmpty);
        expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');

        final pdfLatin1 = latin1.decode(pdfBytes, allowInvalid: true);
        final pageCountInPdf =
            RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(pdfLatin1).length;
        expect(pageCountInPdf, pageCount);

        final destPath = p.join(workDir.path, 'sprint1_24_pages.pdf');
        final exportFileSw = Stopwatch()..start();
        final exportedFile = await exporter.exportToFile(
          title: 'Sprint 1 Multi-Page STEM Export',
          pages: pages,
          destinationPath: destPath,
        );
        exportFileSw.stop();

        expect(await exportedFile.exists(), isTrue);
        final diskBytes = await exportedFile.readAsBytes();
        expect(diskBytes, isNotEmpty);
        expect(String.fromCharCodes(diskBytes.take(5)), '%PDF-');
        expect(diskBytes.length, pdfBytes.length);

        final diskLatin1 = latin1.decode(diskBytes, allowInvalid: true);
        final diskPageCount =
            RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(diskLatin1).length;
        expect(diskPageCount, pageCount);

        // Zero leftover .tmp files in destination directory.
        final leftoverTemps = workDir
            .listSync()
            .where((e) => e.path.toLowerCase().endsWith('.tmp'))
            .toList();
        expect(leftoverTemps, isEmpty);

        // Generous upper bounds for 24-page rich vector PDF export.
        expect(buildSw.elapsedMilliseconds, lessThan(30000));
        expect(exportFileSw.elapsedMilliseconds, lessThan(30000));

        // ignore: avoid_print
        print(
          '[Sprint1 Load] PDF $pageCount pages: '
          'build=${buildSw.elapsedMilliseconds}ms, '
          'exportToFile=${exportFileSw.elapsedMilliseconds}ms, '
          'pdfBytes=${pdfBytes.length}',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
