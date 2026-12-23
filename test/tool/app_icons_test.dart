// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const List<int> _pngSignature = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
];

const List<int> _expectedIcoSizes = <int>[16, 24, 32, 48, 64, 128, 256];
const int _bmpInfoHeaderSize = 40;
const Set<int> _expectedMacosIconSizes = <int>{16, 32, 64, 128, 256, 512, 1024};
const String _macosAppIconDir =
    'macos/Runner/Assets.xcassets/AppIcon.appiconset';

({int width, int height, int bitDepth, int colorType}) _parsePngHeader(
  Uint8List bytes,
) {
  expect(
    bytes.length,
    greaterThanOrEqualTo(33),
    reason: 'PNG must contain 8-byte signature + 25-byte IHDR chunk',
  );
  for (var i = 0; i < _pngSignature.length; i++) {
    expect(bytes[i], _pngSignature[i], reason: 'PNG signature byte $i');
  }

  final data = ByteData.sublistView(bytes);
  final ihdrLength = data.getUint32(8, Endian.big);
  expect(ihdrLength, 13, reason: 'IHDR chunk data length must be 13 bytes');

  final chunkType = String.fromCharCodes(bytes.sublist(12, 16));
  expect(chunkType, 'IHDR');

  return (
    width: data.getUint32(16, Endian.big),
    height: data.getUint32(20, Endian.big),
    bitDepth: data.getUint8(24),
    colorType: data.getUint8(25),
  );
}

Future<({int width, int height, Uint8List rgba})> _decodePngRgba(
  Uint8List bytes,
) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(raw, isNotNull);
      return (
        width: image.width,
        height: image.height,
        rgba: raw!.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

int _pixelAlpha(Uint8List rgba, int width, int x, int y) =>
    rgba[(y * width + x) * 4 + 3];

bool _hasPngSignature(Uint8List bytes) {
  if (bytes.length < _pngSignature.length) return false;
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) return false;
  }
  return true;
}

void _verifyIcoBmpDibFrame(Uint8List slice, int width, int height) {
  expect(
    _hasPngSignature(slice),
    isFalse,
    reason: 'Frame ${width}px must be uncompressed BMP/DIB, not PNG',
  );
  final xorSize = width * height * 4;
  final andRowBytes = ((width + 31) ~/ 32) * 4;
  final andSize = andRowBytes * height;
  expect(
    slice.length,
    _bmpInfoHeaderSize + xorSize + andSize,
    reason: 'Frame ${width}px BMP/DIB byte length mismatch',
  );

  final dib = ByteData.sublistView(slice);
  expect(dib.getUint32(0, Endian.little), _bmpInfoHeaderSize);
  expect(dib.getInt32(4, Endian.little), width);
  expect(dib.getInt32(8, Endian.little), height * 2);
  expect(dib.getUint16(12, Endian.little), 1);
  expect(dib.getUint16(14, Endian.little), 32);
  expect(dib.getUint32(16, Endian.little), 0); // BI_RGB
  expect(dib.getUint32(20, Endian.little), anyOf(0, xorSize + andSize));

  int dibAlpha(int x, int y) {
    final dibRow = height - 1 - y;
    return slice[_bmpInfoHeaderSize + (dibRow * width + x) * 4 + 3];
  }

  // Windows 11-style rounded corners: outer corner transparent (with slight
  // AA edge coverage at 16px), center opaque.
  final cornerAlpha = dibAlpha(0, 0);
  expect(
    cornerAlpha,
    width >= 32 ? equals(0) : lessThan(32),
    reason: 'Frame ${width}px outer corner should be clipped',
  );
  expect(
    dibAlpha(width ~/ 2, height ~/ 2),
    255,
    reason: 'Frame ${width}px center should be opaque',
  );

  // Verify 1-bit bottom-up AND mask matches alpha==0 and zero-pads each row.
  final andBase = _bmpInfoHeaderSize + xorSize;
  for (var dibRow = 0; dibRow < height; dibRow++) {
    final xorRow = _bmpInfoHeaderSize + dibRow * width * 4;
    final andRow = andBase + dibRow * andRowBytes;
    for (var x = 0; x < width; x++) {
      final a = slice[xorRow + x * 4 + 3];
      final maskBit = (slice[andRow + (x >> 3)] >> (7 - (x & 7))) & 1;
      expect(
        maskBit,
        a == 0 ? 1 : 0,
        reason: 'Frame ${width}px AND mask mismatch at dibRow=$dibRow x=$x',
      );
    }
    for (var bit = width; bit < andRowBytes * 8; bit++) {
      final padBit = (slice[andRow + (bit >> 3)] >> (7 - (bit & 7))) & 1;
      expect(
        padBit,
        0,
        reason: 'Frame ${width}px AND mask padding bit non-zero at row=$dibRow',
      );
    }
  }
}

void main() {
  group('Generated app icon binary headers & payloads', () {
    test(
      'assets/branding/inknotes_icon_512.png is a valid opaque 512x512 PNG',
      () async {
        final file = File('assets/branding/inknotes_icon_512.png');
        expect(file.existsSync(), isTrue);

        final bytes = file.readAsBytesSync();
        final header = _parsePngHeader(bytes);
        expect(header.width, 512);
        expect(header.height, 512);
        expect(header.bitDepth, 8);
        expect(header.colorType, anyOf(2, 6));

        final decoded = await _decodePngRgba(bytes);
        expect(decoded.width, 512);
        expect(decoded.height, 512);

        // Full-bleed opaque corners for OAuth consent screen / branding use.
        expect(_pixelAlpha(decoded.rgba, 512, 0, 0), 255);
        expect(_pixelAlpha(decoded.rgba, 512, 511, 0), 255);
        expect(_pixelAlpha(decoded.rgba, 512, 0, 511), 255);
        expect(_pixelAlpha(decoded.rgba, 512, 511, 511), 255);
        expect(_pixelAlpha(decoded.rgba, 512, 256, 256), 255);
      },
    );

    test('windows/runner/resources/app_icon.ico has 6 BMP/DIB frames (16..128) '
        'and a 256px PNG frame', () async {
      final file = File('windows/runner/resources/app_icon.ico');
      expect(file.existsSync(), isTrue);

      final bytes = file.readAsBytesSync();
      expect(
        bytes.length,
        greaterThanOrEqualTo(6 + 16 * _expectedIcoSizes.length),
      );

      final data = ByteData.sublistView(bytes);
      final idReserved = data.getUint16(0, Endian.little);
      final idType = data.getUint16(2, Endian.little);
      final idCount = data.getUint16(4, Endian.little);

      expect(idReserved, 0, reason: 'ICONDIR.idReserved must be 0');
      expect(idType, 1, reason: 'ICONDIR.idType must be 1 (ICO)');
      expect(idCount, _expectedIcoSizes.length);

      final dirEnd = 6 + 16 * idCount;
      final discoveredSizes = <int>[];
      final ranges = <({int start, int end})>[];

      for (var i = 0; i < idCount; i++) {
        final entry = 6 + i * 16;
        final rawW = data.getUint8(entry);
        final rawH = data.getUint8(entry + 1);
        final width = rawW == 0 ? 256 : rawW;
        final height = rawH == 0 ? 256 : rawH;
        final planes = data.getUint16(entry + 4, Endian.little);
        final bitCount = data.getUint16(entry + 6, Endian.little);
        final payloadLength = data.getUint32(entry + 8, Endian.little);
        final payloadOffset = data.getUint32(entry + 12, Endian.little);

        expect(width, height, reason: 'ICO frame $i must be square');
        expect(planes, 1);
        expect(bitCount, 32);
        expect(payloadLength, greaterThan(0));
        expect(payloadOffset, greaterThanOrEqualTo(dirEnd));
        expect(payloadOffset + payloadLength, lessThanOrEqualTo(bytes.length));

        ranges.add((start: payloadOffset, end: payloadOffset + payloadLength));
        discoveredSizes.add(width);

        final slice = bytes.sublist(
          payloadOffset,
          payloadOffset + payloadLength,
        );
        if (width == 256) {
          final pngHeader = _parsePngHeader(slice);
          expect(pngHeader.width, width);
          expect(pngHeader.height, height);

          final decoded = await _decodePngRgba(slice);
          expect(decoded.width, width);
          expect(decoded.height, height);
          expect(
            _pixelAlpha(decoded.rgba, width, 0, 0),
            0,
            reason: 'Frame 256px outer corner should be clipped',
          );
          expect(
            _pixelAlpha(decoded.rgba, width, width ~/ 2, height ~/ 2),
            255,
            reason: 'Frame 256px center should be opaque',
          );
        } else {
          _verifyIcoBmpDibFrame(slice, width, height);
        }
      }

      expect(discoveredSizes, _expectedIcoSizes);

      ranges.sort((a, b) => a.start.compareTo(b.start));
      for (var i = 1; i < ranges.length; i++) {
        expect(
          ranges[i].start,
          greaterThanOrEqualTo(ranges[i - 1].end),
          reason: 'ICO frame payloads must not overlap',
        );
      }
    });

    test(
      '$_macosAppIconDir matches Contents.json with valid squircle PNGs (16..1024)',
      () async {
        final appIconDir = Directory(_macosAppIconDir);
        expect(appIconDir.existsSync(), isTrue);

        final contentsFile = File('$_macosAppIconDir/Contents.json');
        expect(contentsFile.existsSync(), isTrue);

        final decodedJson = jsonDecode(contentsFile.readAsStringSync());
        expect(decodedJson, isA<Map<String, Object?>>());
        final images = (decodedJson as Map<String, Object?>)['images'];
        expect(images, isA<List<Object?>>());
        expect(images as List<Object?>, isNotEmpty);

        final expectedByFilename = <String, int>{};
        for (final rawEntry in images) {
          expect(rawEntry, isA<Map<String, Object?>>());
          final entry = rawEntry as Map<String, Object?>;
          final filename = entry['filename'] as String?;
          final sizeStr = entry['size'] as String?;
          final scaleStr = entry['scale'] as String?;
          expect(filename, isNotNull);
          expect(sizeStr, isNotNull);
          expect(scaleStr, isNotNull);

          final sizeMatch = RegExp(r'^(\d+)x(\d+)$').firstMatch(sizeStr!);
          final scaleMatch = RegExp(r'^(\d+)x$').firstMatch(scaleStr!);
          expect(sizeMatch, isNotNull, reason: 'Invalid size: $sizeStr');
          expect(scaleMatch, isNotNull, reason: 'Invalid scale: $scaleStr');

          final ptW = int.parse(sizeMatch!.group(1)!);
          final ptH = int.parse(sizeMatch.group(2)!);
          final scale = int.parse(scaleMatch!.group(1)!);
          expect(ptW, ptH, reason: 'macOS icon entry $filename must be square');
          final px = ptW * scale;

          if (expectedByFilename.containsKey(filename)) {
            expect(
              expectedByFilename[filename],
              px,
              reason: 'Conflicting pixel sizes for $filename in Contents.json',
            );
          } else {
            expectedByFilename[filename!] = px;
          }
        }

        expect(
          expectedByFilename.values.toSet(),
          _expectedMacosIconSizes,
          reason: 'Contents.json must cover 16..1024 macOS icon sizes',
        );

        final actualPngNames = appIconDir
            .listSync()
            .whereType<File>()
            .map((f) => f.uri.pathSegments.last)
            .where((name) => name.toLowerCase().endsWith('.png'))
            .toSet();
        expect(
          actualPngNames,
          expectedByFilename.keys.toSet(),
          reason: 'AppIcon.appiconset PNG files must match Contents.json 1:1',
        );

        final sortedEntries = expectedByFilename.entries.toList()
          ..sort((a, b) => a.value.compareTo(b.value));
        for (final entry in sortedEntries) {
          final filename = entry.key;
          final expectedSize = entry.value;
          final file = File('$_macosAppIconDir/$filename');
          expect(file.existsSync(), isTrue, reason: 'Missing $filename');

          final bytes = file.readAsBytesSync();
          final header = _parsePngHeader(bytes);
          expect(
            header.width,
            expectedSize,
            reason: '$filename IHDR width mismatch',
          );
          expect(
            header.height,
            expectedSize,
            reason: '$filename IHDR height mismatch',
          );
          expect(header.bitDepth, 8, reason: '$filename must be 8-bit PNG');
          expect(
            header.colorType,
            6,
            reason: '$filename must be RGBA (alpha required for Dock padding)',
          );

          final decoded = await _decodePngRgba(bytes);
          expect(decoded.width, expectedSize);
          expect(decoded.height, expectedSize);

          final last = expectedSize - 1;
          final mid = expectedSize ~/ 2;
          // ~10% transparent Dock padding around corners and outer edges.
          for (final (x, y) in <(int, int)>[
            (0, 0),
            (last, 0),
            (0, last),
            (last, last),
            (mid, 0),
            (mid, last),
            (0, mid),
            (last, mid),
          ]) {
            expect(
              _pixelAlpha(decoded.rgba, expectedSize, x, y),
              0,
              reason: '$filename outer Dock padding pixel ($x,$y) should be 0',
            );
          }

          if (expectedSize >= 64) {
            // Inner body bounding-box corner is clipped by the macOS squircle,
            // while the squircle interior remains opaque.
            final inset = (expectedSize * 0.10).round();
            expect(
              _pixelAlpha(decoded.rgba, expectedSize, inset, inset),
              0,
              reason: '$filename squircle corner ($inset,$inset) must be clear',
            );
            expect(
              _pixelAlpha(decoded.rgba, expectedSize, inset + 2, mid),
              255,
              reason: '$filename squircle body edge must be opaque',
            );
          }

          expect(
            _pixelAlpha(decoded.rgba, expectedSize, mid, mid),
            255,
            reason: '$filename center pixel should be opaque',
          );
        }
      },
    );
  });
}
