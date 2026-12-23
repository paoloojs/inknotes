// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../models/geometry.dart';
import '../models/stroke.dart';

/// Spatial acceleration structure for fast stroke hit-testing and viewport culling.
abstract interface class SpatialIndex {
  void insert(Stroke stroke);
  void remove(String strokeId);
  void rebuild(Iterable<Stroke> strokes);
  void clear();

  /// Returns all strokes whose bounding boxes overlap [region].
  List<Stroke> queryRect(Rect2D region);

  /// Returns all strokes within [radius] of [point] (exact segment distance).
  List<Stroke> hitTestPoint(Vec2 point, double radius);

  /// Returns all strokes intersecting the swept capsule [from]->[to] with [radius].
  List<Stroke> hitTestSegment(Vec2 from, Vec2 to, double radius);
}
