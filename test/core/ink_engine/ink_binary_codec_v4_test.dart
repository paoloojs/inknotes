// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';

/// Builds a genuine legacy `INK1` payload for [version] in `{1, 2, 3}` so
/// backwards-compatibility decoding can be tested against exact on-disk bytes.
Uint8List _encodeLegacyInk1({
  required int version,
  required List<Stroke> strokes,
  int extraFlags = 0,
}) {
  assert(version >= 1 && version <= 3);
  final builder = BytesBuilder(copy: false);

  final header = ByteData(10)
    ..setUint8(0, 0x49) // 'I'
    ..setUint8(1, 0x4E) // 'N'
    ..setUint8(2, 0x4B) // 'K'
    ..setUint8(3, 0x31) // '1'
    ..setUint16(4, version, Endian.little)
    ..setUint32(6, strokes.length, Endian.little);
  builder.add(header.buffer.asUint8List());

  for (final stroke in strokes) {
    final idBytes = utf8.encode(stroke.id);
    final metaSize =
        2 +
        idBytes.length +
        30 +
        (version >= 2 ? 1 : 0) +
        (version >= 3 ? 4 : 0);
    final meta = ByteData(metaSize);
    var offset = 0;

    meta.setUint16(offset, idBytes.length, Endian.little);
    offset += 2;
    for (final b in idBytes) {
      meta.setUint8(offset++, b);
    }

    meta.setUint8(offset++, stroke.style.toolType.index);
    meta.setUint32(offset, stroke.style.colorArgb, Endian.little);
    offset += 4;
    meta.setFloat32(offset, stroke.style.baseWidth, Endian.little);
    offset += 4;
    meta.setFloat32(offset, stroke.style.opacity, Endian.little);
    offset += 4;
    meta.setFloat32(offset, stroke.style.smoothing, Endian.little);
    offset += 4;
    meta.setFloat32(offset, stroke.style.streamline, Endian.little);
    offset += 4;

    if (version >= 3) {
      meta.setFloat32(offset, stroke.style.pressureSensitivity, Endian.little);
      offset += 4;
    }

    var flags = extraFlags;
    if (stroke.style.simulatePressure) flags |= 1 << 0;
    if (version >= 2 && stroke.style.colorFollowsTheme) flags |= 1 << 1;
    if (version >= 3 && stroke.style.isUniformShape) flags |= 1 << 2;
    meta.setUint8(offset++, flags);

    if (version >= 2) {
      meta.setUint8(offset++, stroke.style.lineType.index);
    }

    meta.setInt32(offset, stroke.zIndex, Endian.little);
    offset += 4;
    meta.setUint32(offset, stroke.points.length, Endian.little);
    offset += 4;
    assert(offset == metaSize);

    builder.add(meta.buffer.asUint8List());

    final ptBytes = ByteData(stroke.points.length * 20);
    var pOff = 0;
    for (final pt in stroke.points) {
      ptBytes.setFloat32(pOff, pt.x, Endian.little);
      ptBytes.setFloat32(pOff + 4, pt.y, Endian.little);
      ptBytes.setFloat32(pOff + 8, pt.pressure, Endian.little);
      ptBytes.setFloat32(pOff + 12, pt.tiltX, Endian.little);
      ptBytes.setFloat32(pOff + 16, pt.tiltY, Endian.little);
      pOff += 20;
    }
    builder.add(ptBytes.buffer.asUint8List());
  }

  return builder.takeBytes();
}

/// Builds a v4 single-stroke payload with custom raw timestamp bytes appended
/// immediately after the `ptCount * 20` point float section.
Uint8List _buildV4WithCustomTimestampBytes({
  required List<StrokePoint> points,
  required List<int> rawTimestampBytes,
  bool setTimestampFlag = true,
  int? overridePtCount,
}) {
  final idBytes = utf8.encode('s1');
  final metaSize = 2 + idBytes.length + 35;
  final header = ByteData(10)
    ..setUint8(0, 0x49)
    ..setUint8(1, 0x4E)
    ..setUint8(2, 0x4B)
    ..setUint8(3, 0x31)
    ..setUint16(4, 4, Endian.little)
    ..setUint32(6, 1, Endian.little);

  final meta = ByteData(metaSize);
  var offset = 0;
  meta.setUint16(offset, idBytes.length, Endian.little);
  offset += 2;
  for (final b in idBytes) {
    meta.setUint8(offset++, b);
  }
  meta.setUint8(offset++, InkToolType.ballpoint.index);
  meta.setUint32(offset, 0xFF1A1D24, Endian.little);
  offset += 4;
  meta.setFloat32(offset, 2.5, Endian.little);
  offset += 4;
  meta.setFloat32(offset, 1.0, Endian.little);
  offset += 4;
  meta.setFloat32(offset, 0.2, Endian.little);
  offset += 4;
  meta.setFloat32(offset, 0.0, Endian.little);
  offset += 4;
  meta.setFloat32(offset, 0.7, Endian.little);
  offset += 4;
  meta.setUint8(offset++, setTimestampFlag ? (1 << 3) : 0);
  meta.setUint8(offset++, StrokeLineType.solid.index);
  meta.setInt32(offset, 0, Endian.little);
  offset += 4;
  meta.setUint32(offset, overridePtCount ?? points.length, Endian.little);

  final ptBytes = ByteData(points.length * 20);
  var pOff = 0;
  for (final pt in points) {
    ptBytes.setFloat32(pOff, pt.x, Endian.little);
    ptBytes.setFloat32(pOff + 4, pt.y, Endian.little);
    ptBytes.setFloat32(pOff + 8, pt.pressure, Endian.little);
    ptBytes.setFloat32(pOff + 12, pt.tiltX, Endian.little);
    ptBytes.setFloat32(pOff + 16, pt.tiltY, Endian.little);
    pOff += 20;
  }

  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(meta.buffer.asUint8List())
        ..add(ptBytes.buffer.asUint8List())
        ..add(Uint8List.fromList(rawTimestampBytes)))
      .takeBytes();
}

void main() {
  const defaultStyle = StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.5,
    opacity: 0.9,
    smoothing: 0.3,
    streamline: 0.1,
    pressureSensitivity: 0.75,
    simulatePressure: false,
    colorFollowsTheme: true,
    lineType: StrokeLineType.solid,
    isUniformShape: false,
  );

  group('InkBinaryCodec v4 round-trip', () {
    test('writes version 4 header and preserves exact v3 byte offsets', () {
      final stroke = Stroke(
        id: 's1',
        style: defaultStyle,
        points: <StrokePoint>[
          StrokePoint(
            x: 12.5,
            y: 34.25,
            pressure: 0.65,
            tiltX: 0.1,
            tiltY: -0.2,
            timestampMicros: 1734350000000000,
          ),
          StrokePoint(
            x: 15.0,
            y: 36.5,
            pressure: 0.7,
            tiltX: 0.12,
            tiltY: -0.18,
            timestampMicros: 1734350000004167,
          ),
        ],
      );

      final encoded = InkBinaryCodec.encode(<Stroke>[stroke]);
      final data = ByteData.sublistView(encoded);

      expect(InkBinaryCodec.currentVersion, equals(4));
      expect(data.getUint16(4, Endian.little), equals(4));
      expect(data.getUint32(6, Endian.little), equals(1));
      // Verify exact metadata & point float offsets match v3 contract:
      expect(data.getFloat32(19, Endian.little), closeTo(2.5, 1e-6));
      expect(data.getFloat32(23, Endian.little), closeTo(0.9, 1e-6));
      expect(data.getFloat32(49, Endian.little), closeTo(12.5, 1e-6));
      expect(data.getFloat32(53, Endian.little), closeTo(34.25, 1e-6));
      expect(data.getFloat32(57, Endian.little), closeTo(0.65, 1e-6));
    });

    test('round-trips realistic epoch microsecond timestamps, single-point, '
        'mixed zero/non-zero strokes, empty strokes, and ZLib', () {
      const epochBase = 1734350000000000;
      final rng = math.Random(42);
      var ts = epochBase;
      final realisticPoints = List<StrokePoint>.generate(64, (i) {
        if (i > 0) {
          // Mix of 240Hz (~4167us) and 120Hz (~8333us) with realistic jitter
          final step = (i.isEven ? 4167 : 8333) + (rng.nextInt(401) - 200);
          ts += step;
        }
        return StrokePoint(
          x: 100.0 + i * 2.25,
          y: 200.0 + math.sin(i * 0.15) * 18.0,
          pressure: 0.25 + (i / 64.0) * 0.7,
          tiltX: -0.3 + i * 0.01,
          tiltY: 0.25 - i * 0.005,
          timestampMicros: ts,
        );
      });

      final strokes = <Stroke>[
        Stroke(
          id: 'realistic-120-240hz',
          zIndex: 1,
          style: defaultStyle,
          points: realisticPoints,
        ),
        Stroke(
          id: 'single-point-ts',
          zIndex: 2,
          style: StrokeStyle(
            toolType: InkToolType.ballpoint,
            colorArgb: 0xFF0055AA,
            baseWidth: 3.0,
          ),
          points: <StrokePoint>[
            StrokePoint(
              x: 42.0,
              y: 84.0,
              pressure: 0.8,
              timestampMicros: epochBase + 987654321,
            ),
          ],
        ),
        Stroke(
          id: 'all-zero-timestamps',
          zIndex: 3,
          style: StrokeStyle(
            toolType: InkToolType.highlighter,
            colorArgb: 0xFFFFEB3B,
            baseWidth: 16.0,
            opacity: 0.35,
            isUniformShape: true,
          ),
          points: <StrokePoint>[
            StrokePoint(x: 10.0, y: 20.0, pressure: 0.5),
            StrokePoint(x: 50.0, y: 20.0, pressure: 0.5),
            StrokePoint(x: 90.0, y: 20.0, pressure: 0.5),
          ],
        ),
        Stroke(
          id: 'empty-stroke',
          zIndex: 4,
          style: defaultStyle,
          points: <StrokePoint>[],
        ),
        Stroke(
          id: 'zero-first-nonzero-second',
          zIndex: 5,
          style: StrokeStyle(
            toolType: InkToolType.pencil,
            colorArgb: 0xFF333333,
            baseWidth: 2.0,
            lineType: StrokeLineType.dashed,
          ),
          points: <StrokePoint>[
            StrokePoint(x: 1.0, y: 2.0, pressure: 0.4, timestampMicros: 0),
            StrokePoint(x: 3.0, y: 4.0, pressure: 0.6, timestampMicros: 8333),
            StrokePoint(x: 5.0, y: 6.0, pressure: 0.5, timestampMicros: 16666),
          ],
        ),
      ];

      final raw = InkBinaryCodec.encode(strokes);
      final decoded = InkBinaryCodec.decode(raw);

      final compressed = ZLibEncoder().convert(raw);
      final decodedZlib = InkBinaryCodec.decodeZlib(compressed);

      for (final result in <List<Stroke>>[decoded, decodedZlib]) {
        expect(result.length, equals(strokes.length));
        for (var s = 0; s < strokes.length; s++) {
          final orig = strokes[s];
          final dec = result[s];
          expect(dec.id, equals(orig.id));
          expect(dec.zIndex, equals(orig.zIndex));
          expect(dec.style.toolType, equals(orig.style.toolType));
          expect(dec.style.colorArgb, equals(orig.style.colorArgb));
          expect(dec.style.baseWidth, closeTo(orig.style.baseWidth, 1e-5));
          expect(dec.style.opacity, closeTo(orig.style.opacity, 1e-5));
          expect(dec.style.isUniformShape, equals(orig.style.isUniformShape));
          expect(dec.style.lineType, equals(orig.style.lineType));
          expect(dec.points.length, equals(orig.points.length));

          for (var p = 0; p < orig.points.length; p++) {
            expect(dec.points[p].x, closeTo(orig.points[p].x, 1e-4));
            expect(dec.points[p].y, closeTo(orig.points[p].y, 1e-4));
            expect(
              dec.points[p].pressure,
              closeTo(orig.points[p].pressure, 1e-5),
            );
            expect(dec.points[p].tiltX, closeTo(orig.points[p].tiltX, 1e-5));
            expect(dec.points[p].tiltY, closeTo(orig.points[p].tiltY, 1e-5));
            expect(
              dec.points[p].timestampMicros,
              equals(orig.points[p].timestampMicros),
              reason: 'stroke "${orig.id}" point $p timestamp mismatch',
            );
          }
        }
      }
    });

    test('long stroke (2,500 points) preserves exact timestamps with compact size '
        'and 0-byte overhead when all timestamps are zero', () {
      const ptCount = 2500;
      const epochBase = 1734350000000000;
      final rng = math.Random(1337);

      var ts = epochBase;
      final withTsPoints = <StrokePoint>[];
      final zeroTsPoints = <StrokePoint>[];

      for (var i = 0; i < ptCount; i++) {
        if (i > 0) {
          // Typical 240Hz/120Hz stylus sampling (4167..8333 us)
          ts += 4167 + rng.nextInt(4167);
        }
        final x = 20.0 + (i % 500) * 1.1;
        final y = 30.0 + (i ~/ 500) * 15.0;
        withTsPoints.add(
          StrokePoint(x: x, y: y, pressure: 0.5, timestampMicros: ts),
        );
        zeroTsPoints.add(
          StrokePoint(x: x, y: y, pressure: 0.5, timestampMicros: 0),
        );
      }

      final strokeWithTs = Stroke(
        id: 'long-ts',
        style: defaultStyle,
        points: withTsPoints,
      );
      final strokeZeroTs = Stroke(
        id: 'long-ts',
        style: defaultStyle,
        points: zeroTsPoints,
      );

      final bytesWithTs = InkBinaryCodec.encode(<Stroke>[strokeWithTs]);
      final bytesZeroTs = InkBinaryCodec.encode(<Stroke>[strokeZeroTs]);
      final bytesLegacyV3 = _encodeLegacyInk1(
        version: 3,
        strokes: <Stroke>[strokeZeroTs],
      );

      // Zero overhead when all timestamps are 0 (exact same byte count as v3).
      expect(bytesZeroTs.length, equals(bytesLegacyV3.length));

      // Timestamp overhead for 2,500 points should be far smaller than
      // raw 2500 * 8 = 20,000 bytes (expect ~2-3 bytes per delta -> < 8,000 B).
      final tsOverheadBytes = bytesWithTs.length - bytesZeroTs.length;
      const rawInt64Bytes = ptCount * 8;
      expect(tsOverheadBytes, greaterThan(8));
      expect(
        tsOverheadBytes,
        lessThan(rawInt64Bytes ~/ 2),
        reason:
            'Compact timestamp overhead ($tsOverheadBytes B) must be < 50% '
            'of raw int64 ($rawInt64Bytes B)',
      );
      // Average bytes per delta should be <= 3.0 bytes for 120-240Hz deltas.
      final avgBytesPerDelta = (tsOverheadBytes - 8) / (ptCount - 1);
      expect(avgBytesPerDelta, lessThanOrEqualTo(3.0));

      // Verify exact bit-for-bit timestamp round-trip for every point.
      final decoded = InkBinaryCodec.decode(bytesWithTs);
      expect(decoded.length, equals(1));
      expect(decoded.first.points.length, equals(ptCount));
      for (var i = 0; i < ptCount; i++) {
        expect(
          decoded.first.points[i].timestampMicros,
          equals(withTsPoints[i].timestampMicros),
        );
      }
    });

    test('round-trips edge-case deltas: zero, negative, large jumps, and '
        'extreme signed 64-bit boundaries', () {
      const minInt64 = -9223372036854775808; // 0x8000000000000000
      const maxInt64 = 9223372036854775807; // 0x7FFFFFFFFFFFFFFF

      const edgeTimestamps = <int>[
        1734350000000000, // realistic epoch
        1734350000000000, // zero delta (duplicate timestamp)
        1734350000000001, // +1 us
        1734350000000000, // -1 us
        1734349999995000, // -5000 us (backwards clock step)
        1734349998995000, // -1 second
        1734350003995000, // +5 seconds
        1734353603995000, // +1 hour
        1734440003995000, // +1 day
        0, // jump to 0
        -1, // negative timestamp
        -1000000000000, // deep negative timestamp
        0, // back to 0
        maxInt64, // delta = +maxInt64 (ZigZag = 0xFFFFFFFFFFFFFFFE, 10 bytes)
        0, // delta = -maxInt64 (10 bytes)
        minInt64, // delta = minInt64 (ZigZag = 0xFFFFFFFFFFFFFFFF, 10 bytes)
        maxInt64, // wrap-around jump minInt64 -> maxInt64 (delta = -1)
        minInt64, // wrap-around jump maxInt64 -> minInt64 (delta = +1)
        minInt64 + 1, // +1 from minInt64
        maxInt64 - 1, // near maxInt64
        -42, // arbitrary negative
        42, // arbitrary positive
      ];

      final points = List<StrokePoint>.generate(
        edgeTimestamps.length,
        (i) => StrokePoint(
          x: i * 10.0,
          y: i * 5.0,
          pressure: 0.5,
          timestampMicros: edgeTimestamps[i],
        ),
      );

      final stroke = Stroke(
        id: 'edge-deltas',
        style: defaultStyle,
        points: points,
      );

      final encoded = InkBinaryCodec.encode(<Stroke>[stroke]);
      final decoded = InkBinaryCodec.decode(encoded);

      expect(decoded.length, equals(1));
      expect(decoded.first.points.length, equals(edgeTimestamps.length));
      for (var i = 0; i < edgeTimestamps.length; i++) {
        expect(
          decoded.first.points[i].timestampMicros,
          equals(edgeTimestamps[i]),
          reason: 'Edge timestamp mismatch at index $i',
        );
      }
    });
  });

  group('InkBinaryCodec backwards compatibility (v1, v2, v3)', () {
    final samplePoints = const <StrokePoint>[
      StrokePoint(x: 10.0, y: 20.0, pressure: 0.4, tiltX: 0.1, tiltY: -0.1),
      StrokePoint(x: 35.5, y: 42.25, pressure: 0.85, tiltX: -0.2, tiltY: 0.3),
      StrokePoint(x: 80.0, y: 95.0, pressure: 0.6, tiltX: 0.0, tiltY: 0.0),
    ];

    test('losslessly decodes genuine INK1 v1 payloads (raw & ZLib)', () {
      final v1Stroke = Stroke(
        id: 'legacy-v1',
        zIndex: 7,
        style: const StrokeStyle(
          toolType: InkToolType.fountainPen,
          colorArgb: 0xFF123456,
          baseWidth: 3.25,
          opacity: 0.85,
          smoothing: 0.4,
          streamline: 0.2,
          simulatePressure: true,
        ),
        points: samplePoints,
      );

      // Include reserved bit 3 in extraFlags to verify v1 decoder ignores it.
      final raw = _encodeLegacyInk1(
        version: 1,
        strokes: <Stroke>[v1Stroke],
        extraFlags: 1 << 3,
      );
      final compressed = ZLibEncoder().convert(raw);

      for (final decoded in <List<Stroke>>[
        InkBinaryCodec.decode(raw),
        InkBinaryCodec.decodeZlib(compressed),
      ]) {
        expect(decoded.length, equals(1));
        final s = decoded.first;
        expect(s.id, equals('legacy-v1'));
        expect(s.zIndex, equals(7));
        expect(s.style.toolType, equals(InkToolType.fountainPen));
        expect(s.style.colorArgb, equals(0xFF123456));
        expect(s.style.baseWidth, closeTo(3.25, 1e-5));
        expect(s.style.opacity, closeTo(0.85, 1e-5));
        expect(s.style.smoothing, closeTo(0.4, 1e-5));
        expect(s.style.streamline, closeTo(0.2, 1e-5));
        expect(s.style.pressureSensitivity, closeTo(0.70, 1e-5));
        expect(s.style.simulatePressure, isTrue);
        expect(s.style.colorFollowsTheme, isFalse);
        expect(s.style.isUniformShape, isFalse);
        expect(s.style.lineType, equals(StrokeLineType.solid));
        expect(s.points.length, equals(3));
        for (var i = 0; i < 3; i++) {
          expect(s.points[i].x, closeTo(samplePoints[i].x, 1e-5));
          expect(s.points[i].y, closeTo(samplePoints[i].y, 1e-5));
          expect(s.points[i].pressure, closeTo(samplePoints[i].pressure, 1e-5));
          expect(s.points[i].tiltX, closeTo(samplePoints[i].tiltX, 1e-5));
          expect(s.points[i].tiltY, closeTo(samplePoints[i].tiltY, 1e-5));
          expect(s.points[i].timestampMicros, equals(0));
        }
      }
    });

    test('losslessly decodes genuine INK1 v2 payloads (raw & ZLib)', () {
      final v2Stroke = Stroke(
        id: 'legacy-v2',
        zIndex: -3,
        style: const StrokeStyle(
          toolType: InkToolType.ballpoint,
          colorArgb: 0xFFAA2211,
          baseWidth: 1.75,
          opacity: 1.0,
          smoothing: 0.25,
          streamline: 0.0,
          simulatePressure: false,
          colorFollowsTheme: true,
          lineType: StrokeLineType.dashed,
        ),
        points: samplePoints,
      );

      final raw = _encodeLegacyInk1(
        version: 2,
        strokes: <Stroke>[v2Stroke],
        extraFlags: 1 << 3,
      );
      final compressed = ZLibEncoder().convert(raw);

      for (final decoded in <List<Stroke>>[
        InkBinaryCodec.decode(raw),
        InkBinaryCodec.decodeZlib(compressed),
      ]) {
        expect(decoded.length, equals(1));
        final s = decoded.first;
        expect(s.id, equals('legacy-v2'));
        expect(s.zIndex, equals(-3));
        expect(s.style.toolType, equals(InkToolType.ballpoint));
        expect(s.style.colorArgb, equals(0xFFAA2211));
        expect(s.style.baseWidth, closeTo(1.75, 1e-5));
        expect(s.style.pressureSensitivity, closeTo(0.70, 1e-5));
        expect(s.style.simulatePressure, isFalse);
        expect(s.style.colorFollowsTheme, isTrue);
        expect(s.style.isUniformShape, isFalse);
        expect(s.style.lineType, equals(StrokeLineType.dashed));
        expect(s.points.length, equals(3));
        for (var i = 0; i < 3; i++) {
          expect(s.points[i].x, closeTo(samplePoints[i].x, 1e-5));
          expect(s.points[i].y, closeTo(samplePoints[i].y, 1e-5));
          expect(s.points[i].timestampMicros, equals(0));
        }
      }
    });

    test('losslessly decodes genuine INK1 v3 payloads (raw & ZLib)', () {
      final v3Stroke = Stroke(
        id: 'legacy-v3',
        zIndex: 42,
        style: const StrokeStyle(
          toolType: InkToolType.pencil,
          colorArgb: 0xFF445566,
          baseWidth: 4.5,
          opacity: 0.72,
          smoothing: 0.15,
          streamline: 0.05,
          pressureSensitivity: 0.92,
          simulatePressure: true,
          colorFollowsTheme: true,
          lineType: StrokeLineType.dotted,
          isUniformShape: true,
        ),
        points: samplePoints,
      );

      final raw = _encodeLegacyInk1(
        version: 3,
        strokes: <Stroke>[v3Stroke],
        extraFlags: 1 << 3,
      );
      final compressed = ZLibEncoder().convert(raw);

      for (final decoded in <List<Stroke>>[
        InkBinaryCodec.decode(raw),
        InkBinaryCodec.decodeZlib(compressed),
      ]) {
        expect(decoded.length, equals(1));
        final s = decoded.first;
        expect(s.id, equals('legacy-v3'));
        expect(s.zIndex, equals(42));
        expect(s.style.toolType, equals(InkToolType.pencil));
        expect(s.style.colorArgb, equals(0xFF445566));
        expect(s.style.baseWidth, closeTo(4.5, 1e-5));
        expect(s.style.opacity, closeTo(0.72, 1e-5));
        expect(s.style.pressureSensitivity, closeTo(0.92, 1e-5));
        expect(s.style.simulatePressure, isTrue);
        expect(s.style.colorFollowsTheme, isTrue);
        expect(s.style.isUniformShape, isTrue);
        expect(s.style.lineType, equals(StrokeLineType.dotted));
        expect(s.points.length, equals(3));
        for (var i = 0; i < 3; i++) {
          expect(s.points[i].x, closeTo(samplePoints[i].x, 1e-5));
          expect(s.points[i].y, closeTo(samplePoints[i].y, 1e-5));
          expect(s.points[i].timestampMicros, equals(0));
        }
      }
    });
  });

  group('InkBinaryCodec v4 corruption and truncation handling', () {
    test('exhaustive byte-by-byte truncation of a timestamped v4 payload '
        'always throws FormatException (never RangeError)', () {
      final payload = InkBinaryCodec.encode(<Stroke>[
        Stroke(
          id: 'ts-stroke-1',
          style: defaultStyle,
          points: <StrokePoint>[
            StrokePoint(x: 10, y: 20, timestampMicros: 1734350000000000),
            StrokePoint(x: 15, y: 25, timestampMicros: 1734350000004167),
            StrokePoint(x: 20, y: 30, timestampMicros: 1734350000012500),
            StrokePoint(x: 25, y: 35, timestampMicros: 1734350001012500),
          ],
        ),
        Stroke(
          id: 'ts-stroke-2',
          style: defaultStyle,
          points: <StrokePoint>[
            StrokePoint(x: 100, y: 200, timestampMicros: 0),
            StrokePoint(x: 110, y: 210, timestampMicros: 0),
          ],
        ),
        Stroke(
          id: 'ts-stroke-3',
          style: defaultStyle,
          points: <StrokePoint>[
            StrokePoint(x: 300, y: 400, timestampMicros: 1734350009000000),
          ],
        ),
      ]);

      // Sanity check full payload succeeds.
      expect(InkBinaryCodec.decode(payload).length, equals(3));

      for (var cut = 0; cut < payload.length; cut++) {
        final truncated = Uint8List.sublistView(payload, 0, cut);
        expect(
          () => InkBinaryCodec.decode(truncated),
          throwsA(isA<FormatException>()),
          reason:
              'Truncated v4 payload at $cut/${payload.length} bytes must '
              'throw FormatException',
        );
      }
    });

    test('rejects overlong/unterminated LEB128 varint (11 x 0x80)', () {
      const points = <StrokePoint>[
        StrokePoint(x: 1, y: 2),
        StrokePoint(x: 3, y: 4),
      ];
      // 8-byte base timestamp (0) + 11 continuation bytes (0x80)
      final rawTs = <int>[
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
        0x80,
      ];
      final malformed = _buildV4WithCustomTimestampBytes(
        points: points,
        rawTimestampBytes: rawTs,
      );

      expect(
        () => InkBinaryCodec.decode(malformed),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects invalid 10th byte in LEB128 (shift 63) and accepts 0x01', () {
      const points = <StrokePoint>[
        StrokePoint(x: 1, y: 2),
        StrokePoint(x: 3, y: 4),
      ];

      for (final badTenthByte in <int>[0x02, 0x03, 0x7F, 0x80, 0x81, 0xFF]) {
        final rawTs = <int>[
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          badTenthByte,
        ];
        final malformed = _buildV4WithCustomTimestampBytes(
          points: points,
          rawTimestampBytes: rawTs,
        );
        expect(
          () => InkBinaryCodec.decode(malformed),
          throwsA(isA<FormatException>()),
          reason:
              '10th LEB128 byte 0x${badTenthByte.toRadixString(16)} at shift 63 '
              'must throw FormatException',
        );
      }

      // Valid 10th byte 0x01 (encodes ZigZag 0xFFFFFFFFFFFFFFFF -> delta = minInt64)
      final validTenth = _buildV4WithCustomTimestampBytes(
        points: points,
        rawTimestampBytes: <int>[
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0xFF,
          0x01,
        ],
      );
      final decoded = InkBinaryCodec.decode(validTenth);
      expect(decoded.first.points[0].timestampMicros, equals(0));
      expect(
        decoded.first.points[1].timestampMicros,
        equals(-9223372036854775808),
      );
    });

    test('rejects inflated ptCount when _flagHasTimestamps is set', () {
      const points = <StrokePoint>[
        StrokePoint(x: 10, y: 20),
        StrokePoint(x: 30, y: 40),
      ];
      // Valid payload for 2 points has 2*20 + 8 + 1 = 49 bytes after ptCount.
      // Claiming 3 points needs at least 3*20 + 8 + 2 = 70 bytes -> must fail.
      for (final badPtCount in <int>[3, 100, 0x10000000, 0xFFFFFFFF]) {
        final inflated = _buildV4WithCustomTimestampBytes(
          points: points,
          rawTimestampBytes: <int>[0, 0, 0, 0, 0, 0, 0, 0, 0x00],
          overridePtCount: badPtCount,
        );
        expect(
          () => InkBinaryCodec.decode(inflated),
          throwsA(isA<FormatException>()),
          reason:
              'Inflated ptCount=$badPtCount with _flagHasTimestamps must throw',
        );
      }

      // Single-point stroke with _flagHasTimestamps set but only 7 bytes of
      // base timestamp (20 + 7 = 27 < 28 required bytes).
      final shortSinglePoint = _buildV4WithCustomTimestampBytes(
        points: const <StrokePoint>[StrokePoint(x: 1, y: 2)],
        rawTimestampBytes: <int>[0, 0, 0, 0, 0, 0, 0],
      );
      expect(
        () => InkBinaryCodec.decode(shortSinglePoint),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects version 0 with FormatException and future versions with UnsupportedFormatVersionException', () {
      final zeroHeader = ByteData(10)
        ..setUint8(0, 0x49)
        ..setUint8(1, 0x4E)
        ..setUint8(2, 0x4B)
        ..setUint8(3, 0x31)
        ..setUint16(4, 0, Endian.little)
        ..setUint32(6, 0, Endian.little);
      expect(
        () => InkBinaryCodec.decode(zeroHeader.buffer.asUint8List()),
        throwsA(isA<FormatException>()),
        reason: 'Version 0 must throw FormatException',
      );
      for (final futureVersion in <int>[5, 65535]) {
        final header = ByteData(10)
          ..setUint8(0, 0x49)
          ..setUint8(1, 0x4E)
          ..setUint8(2, 0x4B)
          ..setUint8(3, 0x31)
          ..setUint16(4, futureVersion, Endian.little)
          ..setUint32(6, 0, Endian.little);
        expect(
          () => InkBinaryCodec.decode(header.buffer.asUint8List()),
          throwsA(
            isA<UnsupportedFormatVersionException>().having(
              (e) => e.foundVersion,
              'foundVersion',
              futureVersion,
            ),
          ),
          reason:
              'Version $futureVersion must throw UnsupportedFormatVersionException',
        );
      }
    });
  });
}
