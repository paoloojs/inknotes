// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/stroke.dart';
import '../models/stroke_point.dart';
import '../models/stroke_style.dart';
import 'ink_format_exceptions.dart';

export 'ink_format_exceptions.dart' show UnsupportedFormatVersionException;

/// Thrown when a compressed `.ink` payload expands beyond the configured byte
/// limit (intentionally does not extend [FormatException]).
final class InkPayloadTooLargeException implements Exception {
  const InkPayloadTooLargeException({
    required this.maxBytes,
    required this.observedBytes,
  });

  final int maxBytes;
  final int observedBytes;

  @override
  String toString() =>
      'InkPayloadTooLargeException: Decompressed ink payload '
      '($observedBytes bytes) exceeds maximum allowed size ($maxBytes bytes).';
}

/// Compact, versioned pure-Dart binary codec for page strokes (`INK1` v1–v4).
abstract final class InkBinaryCodec {
  static const List<int> _magic = <int>[0x49, 0x4E, 0x4B, 0x31]; // "INK1"
  static const int currentVersion = 4;

  static const int maxDecompressedBytes = 128 * 1024 * 1024;
  static const double maxAbsCoordinate = 1e7;
  static const double maxBaseWidth = 500.0;
  static const int _zlibChunkSize = 16 * 1024;

  static const int _flagSimulatePressure = 1 << 0;
  static const int _flagColorFollowsTheme = 1 << 1;
  static const int _flagUniformShape = 1 << 2;
  static const int _flagHasTimestamps = 1 << 3;
  static const int _flagHighlighterTipShift = 4;
  static const int _flagHighlighterTipMask = 0x03 << _flagHighlighterTipShift;

  /// Decompresses a ZLib-encoded ink payload in 16 KB chunks, bounding output
  /// to [maxBytes] (throws [InkPayloadTooLargeException] or [FormatException]).
  static Uint8List decompressZlibBounded(
    List<int> compressed, {
    int maxBytes = maxDecompressedBytes,
  }) {
    if (maxBytes < 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be non-negative');
    }
    if (compressed.isEmpty) {
      throw const FormatException('Compressed ink payload is empty.');
    }
    final outputSink = _BoundedBytesSink(maxBytes);
    final inputSink = ZLibDecoder().startChunkedConversion(outputSink);
    try {
      for (var off = 0; off < compressed.length; off += _zlibChunkSize) {
        final end = off + _zlibChunkSize < compressed.length
            ? off + _zlibChunkSize
            : compressed.length;
        final chunk = compressed is Uint8List
            ? Uint8List.sublistView(compressed, off, end)
            : compressed.sublist(off, end);
        inputSink.add(chunk);
      }
      inputSink.close();
      return outputSink.takeBytes();
    } on InkPayloadTooLargeException {
      rethrow;
    } on FormatException {
      rethrow;
    } on Object catch (e) {
      throw FormatException('Failed to decompress ZLib ink payload: $e');
    }
  }

  static List<Stroke> decodeZlib(
    List<int> compressed, {
    int maxBytes = maxDecompressedBytes,
  }) => decode(decompressZlibBounded(compressed, maxBytes: maxBytes));

  static double _clampF(double v, double lo, double hi, [double fb = 0.0]) =>
      !v.isFinite ? fb : (v < lo ? lo : (v > hi ? hi : v));

  static Uint8List encode(List<Stroke> strokes) {
    final builder = BytesBuilder(copy: false);
    final header = ByteData(10);
    for (var i = 0; i < 4; i++) {
      header.setUint8(i, _magic[i]);
    }
    header.setUint16(4, currentVersion, Endian.little);
    header.setUint32(6, strokes.length, Endian.little);
    builder.add(header.buffer.asUint8List());
    const lim = maxAbsCoordinate;

    for (final stroke in strokes) {
      final idBytes = utf8.encode(stroke.id);
      if (idBytes.length > 0xFFFF) {
        throw ArgumentError.value(
          stroke.id,
          'stroke.id',
          'UTF-8 stroke ID length (${idBytes.length}) exceeds 65535-byte limit.',
        );
      }
      final meta = ByteData(37 + idBytes.length);
      var offset = 0;
      meta.setUint16(offset, idBytes.length, Endian.little);
      offset += 2;
      for (final b in idBytes) {
        meta.setUint8(offset++, b);
      }

      final st = stroke.style;
      final bw = (st.baseWidth.isFinite && st.baseWidth > 0.0)
          ? st.baseWidth.clamp(1e-4, maxBaseWidth).toDouble()
          : 1.0;
      void putF32(double v) {
        meta.setFloat32(offset, v, Endian.little);
        offset += 4;
      }

      meta.setUint8(offset++, st.toolType.index);
      meta.setUint32(offset, st.colorArgb, Endian.little);
      offset += 4;
      putF32(bw);
      putF32(_clampF(st.opacity, 0.0, 1.0, 1.0));
      putF32(_clampF(st.smoothing, -lim, lim));
      putF32(_clampF(st.streamline, -lim, lim));
      putF32(_clampF(st.pressureSensitivity, -lim, lim, 0.7));

      final hasTimestamps =
          stroke.points.isNotEmpty &&
          stroke.points.any((pt) => pt.timestampMicros != 0);

      var flags = 0;
      if (st.simulatePressure) flags |= _flagSimulatePressure;
      if (st.colorFollowsTheme) flags |= _flagColorFollowsTheme;
      if (st.isUniformShape) flags |= _flagUniformShape;
      if (hasTimestamps) flags |= _flagHasTimestamps;
      if (st.isHighlighter && st.highlighterTip != HighlighterTip.round) {
        flags |= (st.highlighterTip.index & 0x03) << _flagHighlighterTipShift;
      }
      meta.setUint8(offset++, flags);
      meta.setUint8(offset++, st.lineType.index);
      meta.setInt32(offset, stroke.zIndex, Endian.little);
      offset += 4;
      meta.setUint32(offset, stroke.points.length, Endian.little);
      builder.add(meta.buffer.asUint8List());

      final ptBytes = ByteData(stroke.points.length * 20);
      var pOff = 0;
      for (final pt in stroke.points) {
        final sp = _clampF(pt.pressure, 0.0, 10.0, 0.5);
        final stx = _clampF(pt.tiltX, -lim, lim);
        final sty = _clampF(pt.tiltY, -lim, lim);
        ptBytes.setFloat32(pOff, _clampF(pt.x, -lim, lim), Endian.little);
        ptBytes.setFloat32(pOff + 4, _clampF(pt.y, -lim, lim), Endian.little);
        ptBytes.setFloat32(pOff + 8, sp, Endian.little);
        ptBytes.setFloat32(pOff + 12, stx, Endian.little);
        ptBytes.setFloat32(pOff + 16, sty, Endian.little);
        pOff += 20;
      }
      builder.add(ptBytes.buffer.asUint8List());

      if (hasTimestamps) {
        final tsBuilder = BytesBuilder();
        final baseTs = ByteData(8)
          ..setInt64(0, stroke.points.first.timestampMicros, Endian.little);
        tsBuilder.add(baseTs.buffer.asUint8List());
        var prevTs = stroke.points.first.timestampMicros;
        for (var i = 1; i < stroke.points.length; i++) {
          final currentTs = stroke.points[i].timestampMicros;
          final delta = currentTs - prevTs;
          prevTs = currentTs;
          _writeVarUint64(tsBuilder, (delta << 1) ^ (delta >> 63));
        }
        builder.add(tsBuilder.takeBytes());
      }
    }
    return builder.takeBytes();
  }

  static void _writeVarUint64(BytesBuilder builder, int value) {
    var v = value;
    while (true) {
      final byte = v & 0x7F;
      v = v >>> 7;
      if (v == 0) {
        builder.addByte(byte);
        break;
      }
      builder.addByte(byte | 0x80);
    }
  }

  static List<Stroke> decode(Uint8List bytes) {
    if (bytes.length < 10) {
      throw const FormatException('Ink binary payload is too short.');
    }
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < 4; i++) {
      if (data.getUint8(i) != _magic[i]) {
        throw const FormatException('Invalid ink binary magic header.');
      }
    }
    final version = data.getUint16(4, Endian.little);
    if (version < 1) {
      throw FormatException('Invalid ink binary version: $version');
    }
    if (version > currentVersion) {
      throw UnsupportedFormatVersionException(
        foundVersion: version,
        maxSupportedVersion: currentVersion,
      );
    }

    final strokeCount = data.getUint32(6, Endian.little);
    var offset = 10;

    void requireBytes(int count, String field) {
      if (count < 0 || count > bytes.length - offset) {
        throw FormatException(
          'Truncated ink binary payload while reading $field '
          '(need $count bytes at offset $offset, payload length ${bytes.length}).',
        );
      }
    }

    // Fixed metadata size after stroke ID bytes:
    // v1: tool(1) + color(4) + baseWidth(4) + opacity(4) + smoothing(4) +
    //     streamline(4) + flags(1) + zIndex(4) + ptCount(4) = 30 bytes
    // v2: + lineType(1) = 31 bytes
    // v3: + pressureSensitivity(4) = 35 bytes
    // v4: same 35 bytes metadata; optional timestamp block follows points
    final metaBytesAfterId =
        30 + (version >= 2 ? 1 : 0) + (version >= 3 ? 4 : 0);
    final minStrokeBytes = 2 + metaBytesAfterId;
    final maxPossibleStrokes = (bytes.length - offset) ~/ minStrokeBytes;
    if (strokeCount > maxPossibleStrokes) {
      throw FormatException(
        'Invalid ink binary stroke count ($strokeCount exceeds maximum '
        '$maxPossibleStrokes for payload length ${bytes.length}).',
      );
    }

    final strokes = <Stroke>[];

    for (var s = 0; s < strokeCount; s++) {
      requireBytes(2, 'stroke id length');
      final idLen = data.getUint16(offset, Endian.little);
      offset += 2;

      requireBytes(idLen, 'stroke id');
      final id = utf8.decode(
        Uint8List.sublistView(bytes, offset, offset + idLen),
      );
      offset += idLen;

      requireBytes(metaBytesAfterId, 'stroke metadata');

      final toolIdx = data.getUint8(offset++);
      final toolType =
          InkToolType.values[toolIdx.clamp(0, InkToolType.values.length - 1)];
      final colorArgb = data.getUint32(offset, Endian.little);
      offset += 4;
      final baseWidth = data.getFloat32(offset, Endian.little);
      offset += 4;
      final opacity = data.getFloat32(offset, Endian.little);
      offset += 4;
      final smoothing = data.getFloat32(offset, Endian.little);
      offset += 4;
      final streamline = data.getFloat32(offset, Endian.little);
      offset += 4;

      var pressureSensitivity = 0.70;
      if (version >= 3) {
        pressureSensitivity = data.getFloat32(offset, Endian.little);
        offset += 4;
      }

      if (!baseWidth.isFinite || baseWidth <= 0.0 || baseWidth > maxBaseWidth) {
        throw FormatException(
          'Invalid ink binary stroke baseWidth ($baseWidth) for stroke "$id".',
        );
      }
      if (!opacity.isFinite || opacity < 0.0 || opacity > 1.0) {
        throw FormatException(
          'Invalid ink binary stroke opacity ($opacity) for stroke "$id".',
        );
      }
      if (!smoothing.isFinite ||
          !streamline.isFinite ||
          !pressureSensitivity.isFinite) {
        throw FormatException(
          'Non-finite ink binary style parameter for stroke "$id".',
        );
      }

      final flags = data.getUint8(offset++);
      final simulatePressure = (flags & _flagSimulatePressure) != 0;
      final colorFollowsTheme = version >= 2
          ? (flags & _flagColorFollowsTheme) != 0
          : false;
      final isUniformShape = version >= 3
          ? (flags & _flagUniformShape) != 0
          : false;
      final hasTimestamps = version >= 4 && (flags & _flagHasTimestamps) != 0;
      var highlighterTip = HighlighterTip.round;
      if (version >= 4 && toolType == InkToolType.highlighter) {
        final tipBits =
            (flags & _flagHighlighterTipMask) >>> _flagHighlighterTipShift;
        if (tipBits < HighlighterTip.values.length) {
          highlighterTip = HighlighterTip.values[tipBits];
        }
      }

      var lineType = StrokeLineType.solid;
      if (version >= 2) {
        final lineTypeIdx = data.getUint8(offset++);
        lineType = StrokeLineType
            .values[lineTypeIdx.clamp(0, StrokeLineType.values.length - 1)];
      }

      final zIndex = data.getInt32(offset, Endian.little);
      offset += 4;
      final ptCount = data.getUint32(offset, Endian.little);
      offset += 4;

      const bytesPerPoint = 20;
      final remaining = bytes.length - offset;
      // When hasTimestamps && ptCount > 0, minimum bytes required is:
      // ptCount * 20 (floats) + 8 (base int64) + (ptCount - 1) (min 1B varints)
      // = ptCount * 21 + 7.
      final maxPossiblePoints = hasTimestamps
          ? (remaining >= 28 ? (remaining - 7) ~/ 21 : 0)
          : remaining ~/ bytesPerPoint;
      if (ptCount > maxPossiblePoints) {
        throw FormatException(
          'Invalid ink binary point count ($ptCount exceeds remaining '
          '$remaining bytes at offset $offset).',
        );
      }

      final points = <StrokePoint>[];
      for (var i = 0; i < ptCount; i++) {
        final x = data.getFloat32(offset, Endian.little);
        final y = data.getFloat32(offset + 4, Endian.little);
        final pressure = data.getFloat32(offset + 8, Endian.little);
        final tiltX = data.getFloat32(offset + 12, Endian.little);
        final tiltY = data.getFloat32(offset + 16, Endian.little);
        offset += bytesPerPoint;

        if (!x.isFinite ||
            !y.isFinite ||
            x.abs() > maxAbsCoordinate ||
            y.abs() > maxAbsCoordinate) {
          throw FormatException(
            'Invalid ink binary point coordinates ($x, $y) at point $i of '
            'stroke "$id".',
          );
        }
        if (!pressure.isFinite || pressure < 0.0 || pressure > 10.0) {
          throw FormatException(
            'Invalid ink binary point pressure ($pressure) at point $i of '
            'stroke "$id".',
          );
        }
        if (!tiltX.isFinite || !tiltY.isFinite) {
          throw FormatException(
            'Non-finite ink binary point tilt ($tiltX, $tiltY) at point $i of '
            'stroke "$id".',
          );
        }

        points.add(
          StrokePoint(
            x: x,
            y: y,
            pressure: pressure,
            tiltX: tiltX,
            tiltY: tiltY,
          ),
        );
      }

      if (hasTimestamps && ptCount > 0) {
        requireBytes(8, 'stroke base timestamp');
        var currentTs = data.getInt64(offset, Endian.little);
        offset += 8;
        points[0] = points[0].copyWith(timestampMicros: currentTs);

        for (var i = 1; i < ptCount; i++) {
          var u = 0;
          var shift = 0;
          while (true) {
            if (offset >= bytes.length) {
              throw FormatException(
                'Truncated ink binary payload while reading timestamp delta '
                'for point $i of stroke "$id" at offset $offset '
                '(payload length ${bytes.length}).',
              );
            }
            final byte = bytes[offset++];
            if (shift == 63) {
              if ((byte & 0x80) != 0 || byte > 1) {
                throw FormatException(
                  'Malformed ink binary timestamp varint '
                  '(byte 0x${byte.toRadixString(16)} at shift 63, '
                  'point $i of stroke "$id").',
                );
              }
              u |= byte << 63;
              break;
            }
            u |= (byte & 0x7F) << shift;
            if ((byte & 0x80) == 0) {
              break;
            }
            shift += 7;
          }
          final delta = (u >>> 1) ^ -(u & 1);
          currentTs += delta;
          points[i] = points[i].copyWith(timestampMicros: currentTs);
        }
      }

      strokes.add(
        Stroke(
          id: id,
          zIndex: zIndex,
          style: StrokeStyle(
            toolType: toolType,
            colorArgb: colorArgb,
            baseWidth: baseWidth,
            opacity: opacity,
            smoothing: smoothing,
            streamline: streamline,
            pressureSensitivity: pressureSensitivity,
            simulatePressure: simulatePressure,
            colorFollowsTheme: colorFollowsTheme,
            lineType: lineType,
            isUniformShape: isUniformShape,
            highlighterTip: highlighterTip,
          ),
          points: points,
        ),
      );
    }

    return strokes;
  }
}

final class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _totalBytes = 0;

  @override
  void add(List<int> data) {
    _totalBytes += data.length;
    if (_totalBytes > maxBytes) {
      throw InkPayloadTooLargeException(
        maxBytes: maxBytes,
        observedBytes: _totalBytes,
      );
    }
    _builder.add(data);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}
