// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:path/path.dart' as p;

File _fixtureFile(int version) =>
    File(p.join('test', 'fixtures', 'ink1', 'ink1_v$version.ink'));

int _readHeaderVersionFromZlib(Uint8List zlibBytes) {
  final raw = InkBinaryCodec.decompressZlibBounded(zlibBytes);
  final data = ByteData.sublistView(raw);
  expect(
    String.fromCharCodes(raw.sublist(0, 4)),
    'INK1',
    reason: 'Fixture must start with ASCII INK1 magic header',
  );
  return data.getUint16(4, Endian.little);
}

void main() {
  group('Checked-in INK1 binary fixtures (v1–v4) non-regression', () {
    test('all four v1–v4 binary fixture files exist with matching header versions', () {
      for (
        var version = 1;
        version <= InkBinaryCodec.currentVersion;
        version++
      ) {
        final file = _fixtureFile(version);
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Missing binary fixture ${file.path}',
        );
        final bytes = file.readAsBytesSync();
        expect(bytes, isNotEmpty);
        expect(
          _readHeaderVersionFromZlib(bytes),
          version,
          reason:
              'Fixture ink1_v$version.ink must declare header version $version',
        );
      }
    });

    test(
      'decodes ink1_v1.ink losslessly with v2–v4 backwards-compatible defaults',
      () {
        final strokes = InkBinaryCodec.decodeZlib(
          _fixtureFile(1).readAsBytesSync(),
        );
        expect(strokes, hasLength(2));

        final s0 = strokes[0];
        expect(s0.id, 'v1-ballpoint');
        expect(s0.zIndex, 0);
        expect(s0.style.toolType, InkToolType.ballpoint);
        expect(s0.style.colorArgb, 0xFF1E293B);
        expect(s0.style.baseWidth, closeTo(2.5, 1e-5));
        expect(s0.style.opacity, closeTo(1.0, 1e-5));
        expect(s0.style.smoothing, closeTo(0.4, 1e-5));
        expect(s0.style.streamline, closeTo(0.1, 1e-5));
        expect(s0.style.simulatePressure, isFalse);
        // v2/v3/v4 defaults
        expect(s0.style.colorFollowsTheme, isFalse);
        expect(s0.style.lineType, StrokeLineType.solid);
        expect(s0.style.pressureSensitivity, closeTo(0.70, 1e-5));
        expect(s0.style.isUniformShape, isFalse);
        expect(s0.points, hasLength(3));
        expect(s0.points.every((pt) => pt.timestampMicros == 0), isTrue);

        final s1 = strokes[1];
        expect(s1.id, 'v1-fountain');
        expect(s1.zIndex, 1);
        expect(s1.style.toolType, InkToolType.fountainPen);
        expect(s1.style.simulatePressure, isTrue);
        expect(s1.points, hasLength(2));
        expect(s1.points[0].tiltX, closeTo(0.25, 1e-5));
        expect(s1.points[0].tiltY, closeTo(-0.15, 1e-5));
      },
    );

    test('decodes ink1_v2.ink losslessly (colorFollowsTheme + lineType + v3/v4 defaults)', () {
      final strokes = InkBinaryCodec.decodeZlib(
        _fixtureFile(2).readAsBytesSync(),
      );
      expect(strokes, hasLength(2));

      final s0 = strokes[0];
      expect(s0.id, 'v2-dashed-themed');
      expect(s0.zIndex, 2);
      expect(s0.style.colorFollowsTheme, isTrue);
      expect(s0.style.lineType, StrokeLineType.dashed);
      expect(s0.style.pressureSensitivity, closeTo(0.70, 1e-5));
      expect(s0.style.isUniformShape, isFalse);
      expect(s0.points.every((pt) => pt.timestampMicros == 0), isTrue);

      final s1 = strokes[1];
      expect(s1.id, 'v2-highlighter-dotted');
      expect(s1.zIndex, 3);
      expect(s1.style.toolType, InkToolType.highlighter);
      expect(s1.style.opacity, closeTo(0.35, 1e-5));
      expect(s1.style.colorFollowsTheme, isFalse);
      expect(s1.style.lineType, StrokeLineType.dotted);
    });

    test('decodes ink1_v3.ink losslessly (pencil + pressureSensitivity + isUniformShape + v4 default)', () {
      final strokes = InkBinaryCodec.decodeZlib(
        _fixtureFile(3).readAsBytesSync(),
      );
      expect(strokes, hasLength(2));

      final s0 = strokes[0];
      expect(s0.id, 'v3-pencil');
      expect(s0.zIndex, 4);
      expect(s0.style.toolType, InkToolType.pencil);
      expect(s0.style.pressureSensitivity, closeTo(0.85, 1e-5));
      expect(s0.style.colorFollowsTheme, isTrue);
      expect(s0.style.isUniformShape, isFalse);
      expect(s0.points.every((pt) => pt.timestampMicros == 0), isTrue);

      final s1 = strokes[1];
      expect(s1.id, 'v3-uniform-shape');
      expect(s1.zIndex, 5);
      expect(s1.style.pressureSensitivity, closeTo(0.40, 1e-5));
      expect(s1.style.lineType, StrokeLineType.dashed);
      expect(s1.style.isUniformShape, isTrue);
      expect(s1.points, hasLength(3));
    });

    test('decodes ink1_v4.ink losslessly (ZigZag/LEB128 positive & negative timestamp deltas + untimed stroke)', () {
      final strokes = InkBinaryCodec.decodeZlib(
        _fixtureFile(4).readAsBytesSync(),
      );
      expect(strokes, hasLength(2));

      final s0 = strokes[0];
      expect(s0.id, 'v4-timed-fountain');
      expect(s0.zIndex, 6);
      expect(s0.style.toolType, InkToolType.fountainPen);
      expect(s0.style.pressureSensitivity, closeTo(0.65, 1e-5));
      expect(s0.style.colorFollowsTheme, isTrue);
      expect(s0.points.map((pt) => pt.timestampMicros).toList(), <int>[
        1700000000000000,
        1700000000008333,
        1700000000016667,
        1700000000016167,
      ]);

      final s1 = strokes[1];
      expect(s1.id, 'v4-untimed-pencil');
      expect(s1.zIndex, 7);
      expect(s1.style.toolType, InkToolType.pencil);
      expect(s1.style.lineType, StrokeLineType.dotted);
      expect(s1.points.map((pt) => pt.timestampMicros).toList(), <int>[0, 0]);
    });

    test('PageStorageService loads all v1–v4 fixtures cleanly without recovery/corruption warnings', () async {
      final tempRoot = await Directory.systemTemp.createTemp('ink1_fixtures_');
      try {
        final dirs = AppDirectories(overrideRootDir: tempRoot);
        final storage = PageStorageService(directories: dirs);

        for (
          var version = 1;
          version <= InkBinaryCodec.currentVersion;
          version++
        ) {
          final relPath = PageStorageService.relativeInkPath(
            'nb-fixtures',
            'page-v$version',
          );
          final target = await storage.resolveFile(relPath);
          await target.parent.create(recursive: true);
          await _fixtureFile(version).copy(target.path);

          final result = await storage.loadPageStrokesWithRecovery(relPath);
          expect(result.wasCorrupted, isFalse);
          expect(result.unsupportedFormatVersion, isFalse);
          expect(result.payloadTooLarge, isFalse);
          expect(result.strokes, hasLength(2));
        }
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });
}
