// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'geometry.dart';
import 'stroke_point.dart';
import 'stroke_style.dart';

/// Immutable committed stroke on a page.
final class Stroke {
  Stroke({
    required this.id,
    required this.style,
    required List<StrokePoint> points,
    this.zIndex = 0,
    Rect2D? bounds,
  }) : points = List<StrokePoint>.unmodifiable(points),
       bounds = bounds ?? computeBounds(points, style.maxRadius);

  final String id;
  final StrokeStyle style;
  final List<StrokePoint> points;
  final int zIndex;
  final Rect2D bounds;

  bool get isEmpty => points.isEmpty;

  static Rect2D computeBounds(List<StrokePoint> points, double padding) {
    if (points.isEmpty) return Rect2D.empty;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var hasAny = false;
    for (final p in points) {
      if (!p.x.isFinite || !p.y.isFinite) continue;
      hasAny = true;
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    if (!hasAny) return Rect2D.empty;
    final pad = padding.isFinite ? padding : 0.0;
    return Rect2D(minX - pad, minY - pad, maxX + pad, maxY + pad);
  }

  Stroke transformed(Transform2D matrix) {
    final scale = matrix.averageScale;
    final nextStyle = (scale - 1.0).abs() > 1e-4
        ? style.copyWith(baseWidth: (style.baseWidth * scale).clamp(0.4, 120.0))
        : style;
    final transformedPoints = [for (final p in points) p.transformed(matrix)];
    return Stroke(
      id: id,
      style: nextStyle,
      points: transformedPoints,
      zIndex: zIndex,
    );
  }

  Stroke copyWith({
    String? id,
    StrokeStyle? style,
    List<StrokePoint>? points,
    int? zIndex,
  }) {
    final nextStyle = style ?? this.style;
    final nextPoints = points ?? this.points;
    return Stroke(
      id: id ?? this.id,
      style: nextStyle,
      points: nextPoints,
      zIndex: zIndex ?? this.zIndex,
    );
  }
}
