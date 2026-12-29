// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import 'advanced_lasso.dart';
import 'page_objects.dart';

/// Pure-Dart geometry helpers that construct and preserve tight
/// [LassoOrientedBox] frames across **every** non-empty Lasso selection type
/// (1 stroke, N strokes, 1 [PageObject], N [PageObject]s, or mixed), plus
/// polygon/rect hit-matching helpers for [AdvancedLassoEngine].
abstract final class LassoObbFitter {
  /// Returns `true` when [m] is effectively an identity transform.
  static bool isIdentityTransform(Transform2D m) =>
      (m.a - 1.0).abs() < 1e-4 &&
      m.b.abs() < 1e-4 &&
      m.c.abs() < 1e-4 &&
      (m.d - 1.0).abs() < 1e-4 &&
      m.tx.abs() < 0.25 &&
      m.ty.abs() < 0.25;

  /// Computes the resulting OBB orientation angle (in `(-pi, pi]`) after
  /// applying [transform] to a selection previously oriented at
  /// [previousRadians].
  static double nextRotationForTransform(
    double previousRadians,
    Transform2D transform,
  ) {
    final det = transform.a * transform.d - transform.b * transform.c;
    final cosP = math.cos(previousRadians);
    final sinP = math.sin(previousRadians);
    final ux = transform.a * cosP + transform.c * sinP;
    final uy = transform.b * cosP + transform.d * sinP;
    if (ux * ux + uy * uy < 1e-12) {
      return AdvancedLassoEngine.normalizeRadians(previousRadians);
    }
    var angle = math.atan2(uy, ux);
    if (det < 0.0) {
      final mirrored = AdvancedLassoEngine.normalizeRadians(-previousRadians);
      if (math.cos(angle - mirrored) < 0.0) {
        angle += math.pi;
      }
    }
    return AdvancedLassoEngine.normalizeRadians(angle);
  }

  /// Fits the tightest [LassoOrientedBox] oriented at [rotationRadians]
  /// enclosing all [strokes] and [objects].
  static LassoOrientedBox? fitToSelection({
    required List<Stroke> strokes,
    required List<PageObject> objects,
    required Rect2D worldBounds,
    double rotationRadians = 0.0,
  }) {
    if (strokes.isEmpty && objects.isEmpty) return null;
    if (strokes.isEmpty && objects.length == 1) {
      return LassoOrientedBox.fromObject(objects.first);
    }

    final theta = AdvancedLassoEngine.normalizeRadians(rotationRadians);
    if (theta == 0.0) {
      return worldBounds.isEmpty
          ? null
          : LassoOrientedBox.fromBounds(worldBounds);
    }

    final cosT = math.cos(theta);
    final sinT = math.sin(theta);
    var minLx = double.infinity;
    var minLy = double.infinity;
    var maxLx = double.negativeInfinity;
    var maxLy = double.negativeInfinity;
    var hasSamples = false;

    for (final stroke in strokes) {
      final pad = stroke.style.maxRadius;
      for (final p in stroke.points) {
        final lx = p.x * cosT + p.y * sinT;
        final ly = -p.x * sinT + p.y * cosT;
        if (lx - pad < minLx) minLx = lx - pad;
        if (lx + pad > maxLx) maxLx = lx + pad;
        if (ly - pad < minLy) minLy = ly - pad;
        if (ly + pad > maxLy) maxLy = ly + pad;
        hasSamples = true;
      }
    }

    for (final obj in objects) {
      for (final c in obj.rotatedCorners()) {
        final lx = c.x * cosT + c.y * sinT;
        final ly = -c.x * sinT + c.y * cosT;
        if (lx < minLx) minLx = lx;
        if (lx > maxLx) maxLx = lx;
        if (ly < minLy) minLy = ly;
        if (ly > maxLy) maxLy = ly;
        hasSamples = true;
      }
    }

    if (!hasSamples || !minLx.isFinite || !minLy.isFinite) {
      return worldBounds.isEmpty
          ? null
          : LassoOrientedBox.fromBounds(worldBounds, rotationRadians: theta);
    }

    final cLx = (minLx + maxLx) * 0.5;
    final cLy = (minLy + maxLy) * 0.5;
    final cx = cLx * cosT - cLy * sinT;
    final cy = cLx * sinT + cLy * cosT;
    final halfW = (maxLx - minLx) * 0.5;
    final halfH = (maxLy - minLy) * 0.5;

    return LassoOrientedBox(
      unrotatedBounds: Rect2D(cx - halfW, cy - halfH, cx + halfW, cy + halfH),
      rotationRadians: theta,
    );
  }

  /// Minimum squared distance from [point] to any segment of [stroke].
  static double minStrokeDistanceSq(Stroke stroke, Vec2 point) {
    final pts = stroke.points;
    if (pts.isEmpty) return double.infinity;
    if (pts.length == 1) return pts.first.position.distanceSquaredTo(point);
    var best = double.infinity;
    for (var i = 0; i < pts.length - 1; i++) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        point,
        pts[i].position,
        pts[i + 1].position,
      );
      if (dSq < best) best = dSq;
    }
    return best;
  }

  /// Returns `true` when [stroke] matches freehand [polygon].
  static bool strokeMatchesPolygon(
    Stroke stroke,
    List<Vec2> polygon, {
    required bool fullOnly,
  }) {
    final pts = stroke.points;
    if (pts.isEmpty) return false;

    if (fullOnly) {
      for (final p in pts) {
        if (!GeometryUtils.pointInPolygon(p.position, polygon)) return false;
      }
      return true;
    }

    for (final p in pts) {
      if (GeometryUtils.pointInPolygon(p.position, polygon)) return true;
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i].position;
      final b = pts[i + 1].position;
      for (var j = 0, k = polygon.length - 1; j < polygon.length; k = j++) {
        if (GeometryUtils.segmentsIntersect(a, b, polygon[k], polygon[j])) {
          return true;
        }
      }
    }
    return false;
  }

  /// Returns `true` when [obj] matches freehand [polygon].
  static bool objectMatchesPolygon(
    PageObject obj,
    List<Vec2> polygon, {
    required bool fullOnly,
  }) {
    final corners = obj.rotatedCorners();

    if (fullOnly) {
      for (final c in corners) {
        if (!GeometryUtils.pointInPolygon(c, polygon)) return false;
      }
      return true;
    }

    for (final c in corners) {
      if (GeometryUtils.pointInPolygon(c, polygon)) return true;
    }
    if (GeometryUtils.pointInPolygon(obj.bounds.center, polygon)) return true;
    for (final v in polygon) {
      if (obj.containsPoint(v)) return true;
    }
    for (var i = 0; i < 4; i++) {
      final a = corners[i];
      final b = corners[(i + 1) % 4];
      for (var j = 0, k = polygon.length - 1; j < polygon.length; k = j++) {
        if (GeometryUtils.segmentsIntersect(a, b, polygon[k], polygon[j])) {
          return true;
        }
      }
    }
    return false;
  }

  /// Returns `true` when [stroke] matches rectangular marquee [rect].
  static bool strokeMatchesRect(
    Stroke stroke,
    Rect2D rect, {
    required bool fullOnly,
  }) {
    final pts = stroke.points;
    if (pts.isEmpty) return false;

    if (fullOnly) {
      for (final p in pts) {
        if (!rect.contains(p.position)) return false;
      }
      return true;
    }

    for (final p in pts) {
      if (rect.contains(p.position)) return true;
    }

    final corners = <Vec2>[
      Vec2(rect.left, rect.top),
      Vec2(rect.right, rect.top),
      Vec2(rect.right, rect.bottom),
      Vec2(rect.left, rect.bottom),
    ];
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i].position;
      final b = pts[i + 1].position;
      for (var j = 0; j < 4; j++) {
        if (GeometryUtils.segmentsIntersect(
          a,
          b,
          corners[j],
          corners[(j + 1) % 4],
        )) {
          return true;
        }
      }
    }
    return false;
  }
}
