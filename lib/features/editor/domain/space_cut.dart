// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import 'page_objects.dart';

/// Immutable live preview snapshot emitted while a SpaceCut vertical drag is
/// in progress.
///
/// Tracks the initial horizontal cut line [cutY], the clamped vertical offset
/// [deltaY], the exact sets of affected stroke and page-object IDs, the upward
/// compaction limit [minAllowedDeltaY], and whether [deltaY] is currently
/// clamped against that ceiling.
final class SpaceCutPreviewState {
  const SpaceCutPreviewState({
    required this.cutY,
    required this.deltaY,
    this.affectedStrokeIds = const <String>{},
    this.affectedObjectIds = const <String>{},
    this.minAllowedDeltaY = 0.0,
    this.isClamped = false,
  });

  final double cutY;
  final double deltaY;
  final Set<String> affectedStrokeIds;
  final Set<String> affectedObjectIds;
  final double minAllowedDeltaY;
  final bool isClamped;

  /// Current Y coordinate of the dragged cut line (`cutY + deltaY`).
  double get currentY => cutY + deltaY;

  /// Whether at least one stroke or unlocked page object lies below [cutY].
  bool get hasAffectedItems =>
      affectedStrokeIds.isNotEmpty || affectedObjectIds.isNotEmpty;

  /// Total number of strokes and unlocked page objects affected by the cut.
  int get affectedCount => affectedStrokeIds.length + affectedObjectIds.length;
}

/// Deterministic, immutable commit plan for a SpaceCut vertical space
/// insertion (`deltaY > 0`) or compaction (`deltaY < 0`).
final class SpaceCutPlan {
  SpaceCutPlan({
    required this.cutY,
    required this.rawDeltaY,
    required this.deltaY,
    required this.minAllowedDeltaY,
    required this.isClamped,
    Iterable<Stroke> beforeStrokes = const <Stroke>[],
    Iterable<Stroke> afterStrokes = const <Stroke>[],
    Iterable<PageObject> beforeObjects = const <PageObject>[],
    Iterable<PageObject> afterObjects = const <PageObject>[],
  }) : beforeStrokes = List<Stroke>.unmodifiable(beforeStrokes),
       afterStrokes = List<Stroke>.unmodifiable(afterStrokes),
       beforeObjects = List<PageObject>.unmodifiable(beforeObjects),
       afterObjects = List<PageObject>.unmodifiable(afterObjects);

  final double cutY;
  final double rawDeltaY;
  final double deltaY;
  final double minAllowedDeltaY;
  final bool isClamped;
  final List<Stroke> beforeStrokes;
  final List<Stroke> afterStrokes;
  final List<PageObject> beforeObjects;
  final List<PageObject> afterObjects;

  /// Whether at least one stroke or unlocked page object is affected.
  bool get hasAffectedItems =>
      beforeStrokes.isNotEmpty || beforeObjects.isNotEmpty;

  /// Whether this plan shifts at least one item by at least
  /// [SpaceCutEngine.minCommitDeltaY] logical page units.
  bool get isEffective =>
      hasAffectedItems && deltaY.abs() >= SpaceCutEngine.minCommitDeltaY;

  /// IDs of strokes scheduled to be vertically translated.
  Set<String> get affectedStrokeIds => <String>{
    for (final s in beforeStrokes) s.id,
  };

  /// IDs of unlocked [PageObject]s scheduled to be vertically translated.
  Set<String> get affectedObjectIds => <String>{
    for (final o in beforeObjects) o.id,
  };

  /// Projects this plan into a [SpaceCutPreviewState] backed by unmodifiable
  /// ID sets.
  SpaceCutPreviewState toPreviewState() => SpaceCutPreviewState(
    cutY: cutY,
    deltaY: deltaY,
    affectedStrokeIds: Set<String>.unmodifiable(affectedStrokeIds),
    affectedObjectIds: Set<String>.unmodifiable(affectedObjectIds),
    minAllowedDeltaY: minAllowedDeltaY,
    isClamped: isClamped,
  );
}

/// Pure-Dart geometric domain engine for SpaceCut (Insert / Remove vertical
/// space below a horizontal cut line on a single page).
final class SpaceCutEngine {
  const SpaceCutEngine._();

  /// Minimum absolute vertical displacement (in logical page units) required
  /// for a SpaceCut gesture to commit an Undo/Redo history entry.
  static const double minCommitDeltaY = 2.0;

  /// Deterministic inclusion rule for ink strokes: returns `true` iff [stroke]
  /// is non-empty and its axis-aligned bounding box starts at or below [cutY]
  /// (`stroke.bounds.top >= cutY`).
  ///
  /// Strokes straddling [cutY] (`top < cutY < bottom`) or lying strictly above
  /// [cutY] remain stationary.
  static bool isStrokeBelowCut(Stroke stroke, double cutY) =>
      !stroke.isEmpty && stroke.bounds.top >= cutY;

  /// Deterministic inclusion rule for interactive [PageObject]s (`Shape`,
  /// `Text`, `StickyNote`, `Image`): returns `true` iff [obj] is unlocked and
  /// its rotated axis-aligned bounding box starts at or below [cutY]
  /// (`obj.rotatedBounds.top >= cutY`).
  ///
  /// Locked objects are always excluded regardless of position.
  static bool isObjectBelowCut(PageObject obj, double cutY) =>
      !obj.isLocked && obj.rotatedBounds.top >= cutY;

  /// Returns a copy of [stroke] translated vertically by [deltaY] logical
  /// units, preserving every point's `x`, `pressure`, `tiltX`, `tiltY`, and
  /// `timestampMicros` as well as `id`, `style`, and `zIndex` losslessly.
  static Stroke shiftStrokeY(Stroke stroke, double deltaY) {
    if (deltaY == 0.0 || stroke.isEmpty) return stroke;
    final shiftedPoints = <StrokePoint>[
      for (final p in stroke.points) p.copyWith(y: p.y + deltaY),
    ];
    return Stroke(
      id: stroke.id,
      style: stroke.style,
      points: shiftedPoints,
      zIndex: stroke.zIndex,
    );
  }

  /// Returns a copy of [obj] translated vertically by [deltaY] logical units
  /// via [PageObject.copyWithRect], preserving rotation and all subtype fields.
  static PageObject shiftObjectY(PageObject obj, double deltaY) {
    if (deltaY == 0.0) return obj;
    return obj.copyWithRect(y: obj.y + deltaY);
  }

  /// Computes the most negative (upward compaction) `deltaY <= 0.0` permitted
  /// for a cut at [cutY].
  ///
  /// Guarantees that upward compaction:
  /// 1. Never moves the cut line above the page top (`cutY + deltaY >= 0`).
  /// 2. Never moves any affected stroke (`bounds.top`) or affected object
  ///    (`min(o.y, o.rotatedBounds.top)`) above `y = 0`.
  /// 3. Never collapses affected content into stationary content located
  ///    strictly above [cutY] (non-empty strokes with
  ///    `bounds.top < safeCutY && bounds.bottom <= safeCutY` and unlocked
  ///    objects with `rotatedBounds.top < safeCutY && rotatedBounds.bottom <= safeCutY`).
  static double computeMinAllowedDeltaY({
    required double cutY,
    required Iterable<Stroke> allStrokes,
    required Iterable<PageObject> allObjects,
    required Iterable<Stroke> affectedStrokes,
    required Iterable<PageObject> affectedObjects,
    bool unbounded = false,
  }) {
    final safeCutY = cutY.isFinite
        ? (unbounded ? cutY : math.max(0.0, cutY))
        : 0.0;
    final negSafeCutY = unbounded
        ? double.negativeInfinity
        : (safeCutY == 0.0 ? 0.0 : -safeCutY);

    var minAffectedTop = double.infinity;
    for (final s in affectedStrokes) {
      if (s.isEmpty) continue;
      if (s.bounds.top < minAffectedTop) {
        minAffectedTop = s.bounds.top;
      }
    }
    for (final o in affectedObjects) {
      final objTop = math.min(o.y, o.rotatedBounds.top);
      if (objTop < minAffectedTop) {
        minAffectedTop = objTop;
      }
    }
    if (!minAffectedTop.isFinite) {
      return negSafeCutY;
    }

    var ceilingY = unbounded ? double.negativeInfinity : 0.0;
    for (final s in allStrokes) {
      if (!s.isEmpty &&
          s.bounds.top < safeCutY &&
          s.bounds.bottom <= safeCutY &&
          s.bounds.bottom > ceilingY) {
        ceilingY = s.bounds.bottom;
      }
    }
    for (final o in allObjects) {
      if (!o.isLocked &&
          o.rotatedBounds.top < safeCutY &&
          o.rotatedBounds.bottom <= safeCutY &&
          o.rotatedBounds.bottom > ceilingY) {
        ceilingY = o.rotatedBounds.bottom;
      }
    }
    if (unbounded) {
      if (!ceilingY.isFinite) return double.negativeInfinity;
      final limit = math.min(
        0.0,
        math.min(safeCutY, ceilingY) - minAffectedTop,
      );
      return limit == 0.0 ? 0.0 : limit;
    }

    ceilingY = ceilingY.clamp(0.0, safeCutY);

    final limit = math.min(
      0.0,
      math.max(negSafeCutY, ceilingY - minAffectedTop),
    );
    return limit == 0.0 ? 0.0 : limit;
  }

  /// Clamps [rawDeltaY] against [minAllowedDeltaY] for upward compaction.
  ///
  /// Non-finite inputs return `(deltaY: 0.0, isClamped: false)`. Downward
  /// expansion (`rawDeltaY >= 0`) is never clamped.
  static ({double deltaY, bool isClamped}) clampDeltaY(
    double rawDeltaY, {
    required double minAllowedDeltaY,
  }) {
    if (!rawDeltaY.isFinite) {
      return (deltaY: 0.0, isClamped: false);
    }
    if (minAllowedDeltaY.isFinite && rawDeltaY < minAllowedDeltaY) {
      return (
        deltaY: minAllowedDeltaY == 0.0 ? 0.0 : minAllowedDeltaY,
        isClamped: true,
      );
    }
    return (deltaY: rawDeltaY == 0.0 ? 0.0 : rawDeltaY, isClamped: false);
  }

  /// Computes a full [SpaceCutPlan] for a horizontal cut at [cutY] dragged by
  /// [rawDeltaY] over the page's [strokes] and [objects].
  static SpaceCutPlan computePlan({
    required double cutY,
    required double rawDeltaY,
    required Iterable<Stroke> strokes,
    required Iterable<PageObject> objects,
    bool unbounded = false,
  }) {
    final strokeList = strokes is List<Stroke>
        ? strokes
        : strokes.toList(growable: false);
    final objectList = objects is List<PageObject>
        ? objects
        : objects.toList(growable: false);

    final beforeStrokes = <Stroke>[
      for (final s in strokeList)
        if (isStrokeBelowCut(s, cutY)) s,
    ];
    final beforeObjects = <PageObject>[
      for (final o in objectList)
        if (isObjectBelowCut(o, cutY)) o,
    ];

    final minAllowedDeltaY = computeMinAllowedDeltaY(
      cutY: cutY,
      allStrokes: strokeList,
      allObjects: objectList,
      affectedStrokes: beforeStrokes,
      affectedObjects: beforeObjects,
      unbounded: unbounded,
    );
    final clamped = clampDeltaY(rawDeltaY, minAllowedDeltaY: minAllowedDeltaY);

    final afterStrokes = <Stroke>[
      for (final s in beforeStrokes) shiftStrokeY(s, clamped.deltaY),
    ];
    final afterObjects = <PageObject>[
      for (final o in beforeObjects) shiftObjectY(o, clamped.deltaY),
    ];

    return SpaceCutPlan(
      cutY: cutY,
      rawDeltaY: rawDeltaY,
      deltaY: clamped.deltaY,
      minAllowedDeltaY: minAllowedDeltaY,
      isClamped: clamped.isClamped,
      beforeStrokes: beforeStrokes,
      afterStrokes: afterStrokes,
      beforeObjects: beforeObjects,
      afterObjects: afterObjects,
    );
  }
}
