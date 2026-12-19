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

const List<int> _expectedIcoSizes = <int>[16, 32, 48, 64, 128, 256];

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

    test(
      'windows/runner/resources/app_icon.ico has all 6 PNG frames (16..256)',
      () async {
        final file = File('windows/runner/resources/app_icon.ico');
        expect(file.existsSync(), isTrue);

        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThanOrEqualTo(6 + 16 * 6));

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
          expect(
            payloadOffset + payloadLength,
            lessThanOrEqualTo(bytes.length),
          );

          ranges.add((
            start: payloadOffset,
            end: payloadOffset + payloadLength,
          ));
          discoveredSizes.add(width);

          final pngSlice = bytes.sublist(
            payloadOffset,
            payloadOffset + payloadLength,
          );
          final pngHeader = _parsePngHeader(pngSlice);
          expect(pngHeader.width, width);
          expect(pngHeader.height, height);

          final decoded = await _decodePngRgba(pngSlice);
          expect(decoded.width, width);
          expect(decoded.height, height);
          // Windows 11-style rounded corners: outer corner transparent (with
          // slight AA edge coverage at 16px), center opaque.
          final cornerAlpha = _pixelAlpha(decoded.rgba, width, 0, 0);
          expect(
            cornerAlpha,
            width >= 32 ? equals(0) : lessThan(32),
            reason: 'Frame ${width}px outer corner should be clipped',
          );
          expect(
            _pixelAlpha(decoded.rgba, width, width ~/ 2, height ~/ 2),
            255,
            reason: 'Frame ${width}px center should be opaque',
          );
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
      },
    );
  });
}
