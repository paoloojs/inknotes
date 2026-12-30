// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

/// Immutable 2D vector / point in logical page coordinates.
final class Vec2 {
  const Vec2(this.x, this.y);

  static const Vec2 zero = Vec2(0, 0);

  final double x;
  final double y;

  double get lengthSquared => x * x + y * y;
  double get length => math.sqrt(lengthSquared);

  Vec2 operator +(Vec2 other) => Vec2(x + other.x, y + other.y);
  Vec2 operator -(Vec2 other) => Vec2(x - other.x, y - other.y);
  Vec2 operator *(double scalar) => Vec2(x * scalar, y * scalar);
  Vec2 operator /(double scalar) => Vec2(x / scalar, y / scalar);
  Vec2 operator -() => Vec2(-x, -y);

  double dot(Vec2 other) => x * other.x + y * other.y;
  double cross(Vec2 other) => x * other.y - y * other.x;

  double distanceSquaredTo(Vec2 other) {
    final dx = x - other.x;
    final dy = y - other.y;
    return dx * dx + dy * dy;
  }

  double distanceTo(Vec2 other) => math.sqrt(distanceSquaredTo(other));

  /// Returns a unit vector in the same direction, or [Vec2.zero] if degenerate.
  Vec2 normalized() {
    final len = length;
    if (len <= 1e-9) return Vec2.zero;
    return Vec2(x / len, y / len);
  }

  /// Perpendicular vector rotated 90 degrees counter-clockwise.
  Vec2 get perpendicular => Vec2(-y, x);

  static Vec2 lerp(Vec2 a, Vec2 b, double t) =>
      Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);

  @override
  bool operator ==(Object other) =>
      other is Vec2 && x == other.x && y == other.y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'Vec2($x, $y)';
}

/// Immutable axis-aligned bounding box in logical page coordinates.
final class Rect2D {
  const Rect2D(this.left, this.top, this.right, this.bottom);

  static const Rect2D empty = Rect2D(
    double.infinity,
    double.infinity,
    double.negativeInfinity,
    double.negativeInfinity,
  );

  factory Rect2D.fromPoints(Vec2 a, Vec2 b) => Rect2D(
    math.min(a.x, b.x),
    math.min(a.y, b.y),
    math.max(a.x, b.x),
    math.max(a.y, b.y),
  );

  factory Rect2D.fromCenter(Vec2 center, double halfWidth, double halfHeight) =>
      Rect2D(
        center.x - halfWidth,
        center.y - halfHeight,
        center.x + halfWidth,
        center.y + halfHeight,
      );

  factory Rect2D.fromIterable(Iterable<Vec2> points, {double padding = 0}) {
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

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => isEmpty ? 0.0 : math.max(0.0, right - left);
  double get height => isEmpty ? 0.0 : math.max(0.0, bottom - top);
  bool get isEmpty => left > right || top > bottom;
  Vec2 get center =>
      isEmpty ? Vec2.zero : Vec2((left + right) * 0.5, (top + bottom) * 0.5);

  Rect2D inflate(double delta) => isEmpty
      ? Rect2D.empty
      : Rect2D(left - delta, top - delta, right + delta, bottom + delta);

  Rect2D union(Rect2D other) {
    if (isEmpty) return other;
    if (other.isEmpty) return this;
    return Rect2D(
      math.min(left, other.left),
      math.min(top, other.top),
      math.max(right, other.right),
      math.max(bottom, other.bottom),
    );
  }

  bool contains(Vec2 p) =>
      !isEmpty && p.x >= left && p.x <= right && p.y >= top && p.y <= bottom;

  bool overlaps(Rect2D other) {
    if (isEmpty || other.isEmpty) return false;
    return left <= other.right &&
        right >= other.left &&
        top <= other.bottom &&
        bottom >= other.top;
  }

  @override
  bool operator ==(Object other) =>
      other is Rect2D &&
      left == other.left &&
      top == other.top &&
      right == other.right &&
      bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'Rect2D($left, $top, $right, $bottom)';
}

/// Immutable 2D affine transformation matrix:
/// [ a  c  tx ]
/// [ b  d  ty ]
/// [ 0  0   1 ]
final class Transform2D {
  const Transform2D({
    required this.a,
    required this.b,
    required this.c,
    required this.d,
    required this.tx,
    required this.ty,
  });

  static const Transform2D identity = Transform2D(
    a: 1,
    b: 0,
    c: 0,
    d: 1,
    tx: 0,
    ty: 0,
  );

  factory Transform2D.translation(double dx, double dy) =>
      Transform2D(a: 1, b: 0, c: 0, d: 1, tx: dx, ty: dy);

  factory Transform2D.scaleAround(double sx, double sy, Vec2 pivot) =>
      Transform2D(
        a: sx,
        b: 0,
        c: 0,
        d: sy,
        tx: pivot.x - pivot.x * sx,
        ty: pivot.y - pivot.y * sy,
      );

  factory Transform2D.rotationAround(double radians, Vec2 pivot) {
    final cosA = math.cos(radians);
    final sinA = math.sin(radians);
    return Transform2D(
      a: cosA,
      b: sinA,
      c: -sinA,
      d: cosA,
      tx: pivot.x - pivot.x * cosA + pivot.y * sinA,
      ty: pivot.y - pivot.x * sinA - pivot.y * cosA,
    );
  }

  final double a;
  final double b;
  final double c;
  final double d;
  final double tx;
  final double ty;

  Vec2 apply(Vec2 p) => Vec2(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty);

  /// Average uniform scale factor (useful for scaling stroke base widths).
  double get averageScale {
    final sx = math.sqrt(a * a + b * b);
    final sy = math.sqrt(c * c + d * d);
    return (sx + sy) * 0.5;
  }

  Transform2D compose(Transform2D next) => Transform2D(
    a: next.a * a + next.c * b,
    b: next.b * a + next.d * b,
    c: next.a * c + next.c * d,
    d: next.b * c + next.d * d,
    tx: next.a * tx + next.c * ty + next.tx,
    ty: next.b * tx + next.d * ty + next.ty,
  );
}

/// Pure geometry helper functions for hit-testing and lasso selection.
abstract final class GeometryUtils {
  /// Squared minimum distance from point [p] to line segment [a]-[b].
  static double pointToSegmentDistanceSquared(Vec2 p, Vec2 a, Vec2 b) {
    final abx = b.x - a.x;
    final aby = b.y - a.y;
    final lenSq = abx * abx + aby * aby;
    if (lenSq <= 1e-12) {
      return p.distanceSquaredTo(a);
    }
    var t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq;
    if (t < 0.0) {
      t = 0.0;
    } else if (t > 1.0) {
      t = 1.0;
    }
    final projX = a.x + t * abx;
    final projY = a.y + t * aby;
    final dx = p.x - projX;
    final dy = p.y - projY;
    return dx * dx + dy * dy;
  }

  /// Squared minimum distance between two line segments [p1]-[p2] and [q1]-[q2].
  static double segmentToSegmentDistanceSquared(
    Vec2 p1,
    Vec2 p2,
    Vec2 q1,
    Vec2 q2,
  ) {
    if (segmentsIntersect(p1, p2, q1, q2)) {
      return 0.0;
    }
    final d1 = pointToSegmentDistanceSquared(p1, q1, q2);
    final d2 = pointToSegmentDistanceSquared(p2, q1, q2);
    final d3 = pointToSegmentDistanceSquared(q1, p1, p2);
    final d4 = pointToSegmentDistanceSquared(q2, p1, p2);
    return math.min(math.min(d1, d2), math.min(d3, d4));
  }

  /// Returns true if segments [p1]-[p2] and [q1]-[q2] intersect (including touch).
  static bool segmentsIntersect(Vec2 p1, Vec2 p2, Vec2 q1, Vec2 q2) {
    double orient(Vec2 a, Vec2 b, Vec2 c) =>
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

    bool onSegment(Vec2 a, Vec2 b, Vec2 c) =>
        c.x >= math.min(a.x, b.x) - 1e-9 &&
        c.x <= math.max(a.x, b.x) + 1e-9 &&
        c.y >= math.min(a.y, b.y) - 1e-9 &&
        c.y <= math.max(a.y, b.y) + 1e-9;

    final o1 = orient(p1, p2, q1);
    final o2 = orient(p1, p2, q2);
    final o3 = orient(q1, q2, p1);
    final o4 = orient(q1, q2, p2);

    if (((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) &&
        ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0))) {
      return true;
    }

    if (o1.abs() <= 1e-9 && onSegment(p1, p2, q1)) return true;
    if (o2.abs() <= 1e-9 && onSegment(p1, p2, q2)) return true;
    if (o3.abs() <= 1e-9 && onSegment(q1, q2, p1)) return true;
    if (o4.abs() <= 1e-9 && onSegment(q1, q2, p2)) return true;

    return false;
  }

  /// Ray-casting point-in-polygon test.
  static bool pointInPolygon(Vec2 point, List<Vec2> polygon) {
    if (polygon.length < 3) return false;
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final pi = polygon[i];
      final pj = polygon[j];
      final intersects =
          ((pi.y > point.y) != (pj.y > point.y)) &&
          (point.x < (pj.x - pi.x) * (point.y - pi.y) / (pj.y - pi.y) + pi.x);
      if (intersects) {
        inside = !inside;
      }
    }
    return inside;
  }
}
