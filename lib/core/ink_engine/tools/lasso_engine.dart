// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../models/geometry.dart';
import '../models/stroke.dart';
import '../spatial/spatial_index.dart';

/// Immutable lasso selection snapshot.
final class LassoSelection {
  LassoSelection({required List<String> strokeIds, required this.bounds})
    : strokeIds = List<String>.unmodifiable(strokeIds);

  static final LassoSelection empty = LassoSelection(
    strokeIds: const <String>[],
    bounds: Rect2D.empty,
  );

  final List<String> strokeIds;
  final Rect2D bounds;

  bool get isEmpty => strokeIds.isEmpty;
  bool get isNotEmpty => strokeIds.isNotEmpty;
}

/// Pure Dart lasso hit-testing and affine transformation engine.
abstract final class LassoEngine {
  /// Selects all strokes in [index] whose geometry falls inside [polygon].
  ///
  /// A stroke is selected if at least [insideRatioThreshold] (default 50%) of
  /// its points lie inside the closed lasso polygon.
  static LassoSelection selectStrokes({
    required List<Vec2> polygon,
    required SpatialIndex index,
    double insideRatioThreshold = 0.5,
  }) {
    if (polygon.length < 3) return LassoSelection.empty;

    final lassoBounds = Rect2D.fromIterable(polygon);
    if (lassoBounds.width < 2.0 && lassoBounds.height < 2.0) {
      return LassoSelection.empty;
    }

    final candidates = index.queryRect(lassoBounds);
    final selectedIds = <String>[];
    var combinedBounds = Rect2D.empty;

    for (final stroke in candidates) {
      final pts = stroke.points;
      if (pts.isEmpty) continue;

      var insideCount = 0;
      for (final p in pts) {
        if (GeometryUtils.pointInPolygon(p.position, polygon)) {
          insideCount++;
        }
      }

      if (insideCount / pts.length >= insideRatioThreshold) {
        selectedIds.add(stroke.id);
        combinedBounds = combinedBounds.union(stroke.bounds);
      }
    }

    if (selectedIds.isEmpty) return LassoSelection.empty;
    return LassoSelection(strokeIds: selectedIds, bounds: combinedBounds);
  }

  /// Applies an affine [transform] to [strokes], returning new immutable copies.
  static List<Stroke> transformStrokes(
    Iterable<Stroke> strokes,
    Transform2D transform,
  ) => [for (final s in strokes) s.transformed(transform)];
}
