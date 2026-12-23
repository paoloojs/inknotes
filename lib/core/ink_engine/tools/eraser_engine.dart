// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../models/geometry.dart';
import '../models/stroke.dart';
import '../spatial/spatial_index.dart';

/// Result produced by an eraser sweep step.
///
/// Designed so v1 (`StrokeEraser`) returns whole strokes to remove, while a
/// future v2 (`PrecisionEraser`) can also supply split replacement strokes.
final class EraserStepResult {
  const EraserStepResult({
    this.removedStrokeIds = const <String>[],
    this.addedStrokes = const <Stroke>[],
  });

  static const EraserStepResult empty = EraserStepResult();

  final List<String> removedStrokeIds;
  final List<Stroke> addedStrokes;

  bool get hasChanges => removedStrokeIds.isNotEmpty || addedStrokes.isNotEmpty;
}

/// Extension point for eraser algorithms (`StrokeEraser` in v1,
/// `PrecisionEraser` in v2).
abstract interface class EraserStrategy {
  double get radius;

  EraserStepResult erasePoint(Vec2 point, SpatialIndex index);
  EraserStepResult eraseSegment(Vec2 from, Vec2 to, SpatialIndex index);
}

/// Whole-stroke eraser (v1): removes any stroke whose geometry intersects the
/// eraser trail capsule (`from -> to` inflated by [radius]).
final class StrokeEraser implements EraserStrategy {
  const StrokeEraser({this.radius = 10.0, this.eraseHighlightersOnly = false});

  @override
  final double radius;

  /// Optional mode to erase only highlighter strokes while keeping pen ink.
  final bool eraseHighlightersOnly;

  @override
  EraserStepResult erasePoint(Vec2 point, SpatialIndex index) {
    final hits = index.hitTestPoint(point, radius);
    return _filterHits(hits);
  }

  @override
  EraserStepResult eraseSegment(Vec2 from, Vec2 to, SpatialIndex index) {
    final hits = index.hitTestSegment(from, to, radius);
    return _filterHits(hits);
  }

  EraserStepResult _filterHits(List<Stroke> hits) {
    if (hits.isEmpty) return EraserStepResult.empty;
    final ids = <String>[];
    for (final stroke in hits) {
      if (eraseHighlightersOnly && !stroke.style.isHighlighter) continue;
      ids.add(stroke.id);
    }
    if (ids.isEmpty) return EraserStepResult.empty;
    return EraserStepResult(removedStrokeIds: ids);
  }
}
