// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'geometry.dart';

/// Single sampled input point along a stroke.
///
/// Coordinates are stored in logical page units (e.g., PDF points where A4 is
/// 595 x 842). [pressure] is normalized to `0.0..1.0`.
final class StrokePoint {
  const StrokePoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.tiltX = 0.0,
    this.tiltY = 0.0,
    this.timestampMicros = 0,
  });

  final double x;
  final double y;
  final double pressure;
  final double tiltX;
  final double tiltY;
  final int timestampMicros;

  Vec2 get position => Vec2(x, y);

  StrokePoint copyWith({
    double? x,
    double? y,
    double? pressure,
    double? tiltX,
    double? tiltY,
    int? timestampMicros,
  }) => StrokePoint(
    x: x ?? this.x,
    y: y ?? this.y,
    pressure: pressure ?? this.pressure,
    tiltX: tiltX ?? this.tiltX,
    tiltY: tiltY ?? this.tiltY,
    timestampMicros: timestampMicros ?? this.timestampMicros,
  );

  StrokePoint transformed(Transform2D matrix) {
    final p = matrix.apply(position);
    return StrokePoint(
      x: p.x,
      y: p.y,
      pressure: pressure,
      tiltX: tiltX,
      tiltY: tiltY,
      timestampMicros: timestampMicros,
    );
  }

  static StrokePoint lerp(StrokePoint a, StrokePoint b, double t) =>
      StrokePoint(
        x: a.x + (b.x - a.x) * t,
        y: a.y + (b.y - a.y) * t,
        pressure: a.pressure + (b.pressure - a.pressure) * t,
        tiltX: a.tiltX + (b.tiltX - a.tiltX) * t,
        tiltY: a.tiltY + (b.tiltY - a.tiltY) * t,
        timestampMicros:
            a.timestampMicros +
            ((b.timestampMicros - a.timestampMicros) * t).round(),
      );

  @override
  bool operator ==(Object other) =>
      other is StrokePoint &&
      x == other.x &&
      y == other.y &&
      pressure == other.pressure &&
      tiltX == other.tiltX &&
      tiltY == other.tiltY &&
      timestampMicros == other.timestampMicros;

  @override
  int get hashCode =>
      Object.hash(x, y, pressure, tiltX, tiltY, timestampMicros);
}
