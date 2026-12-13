import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import 'page_objects.dart';

/// Geometric selection mode for the Lasso tool.
enum LassoMode {
  /// Draw a freeform closed loop around target strokes/objects.
  freehand,

  /// Drag an axis-aligned rectangle around target strokes/objects.
  rectangular;

  static LassoMode fromStorageName(String? value) {
    if (value == null) return LassoMode.freehand;
    for (final m in LassoMode.values) {
      if (m.name == value) return m;
    }
    return LassoMode.freehand;
  }
}

/// Interactive handle kinds rendered around an active Lasso selection box.
enum LassoHandleKind {
  topLeft,
  topRight,
  bottomRight,
  bottomLeft,
  rotateStem,
}

/// Per-type filter & enclosure settings for the Advanced Lasso.
final class LassoFilterConfig {
  const LassoFilterConfig({
    this.includeInk = true,
    this.includeShapes = true,
    this.includeText = true,
    this.includeImages = true,
    this.includeStickyNotes = true,
    this.fullSelectionOnly = false,
  });

  final bool includeInk;
  final bool includeShapes;
  final bool includeText;
  final bool includeImages;
  final bool includeStickyNotes;

  /// When true, selects only strokes/objects completely enclosed inside the
  /// lasso boundary. When false, partial intersections also select.
  final bool fullSelectionOnly;

  bool matchesObject(PageObject obj) => switch (obj) {
        ShapePageObject _ => includeShapes,
        TextPageObject _ => includeText,
        ImagePageObject _ => includeImages,
        StickyNotePageObject _ => includeStickyNotes,
        EquationPageObject _ => includeText,
        TapePageObject _ => includeStickyNotes || includeShapes,
        InternalLinkPageObject _ => includeText || includeShapes,
      };

  @override
  bool operator ==(Object other) =>
      other is LassoFilterConfig &&
      includeInk == other.includeInk &&
      includeShapes == other.includeShapes &&
      includeText == other.includeText &&
      includeImages == other.includeImages &&
      includeStickyNotes == other.includeStickyNotes &&
      fullSelectionOnly == other.fullSelectionOnly;

  @override
  int get hashCode => Object.hash(
        includeInk,
        includeShapes,
        includeText,
        includeImages,
        includeStickyNotes,
        fullSelectionOnly,
      );
}

/// Unified immutable lasso selection spanning both ink [Stroke]s and
/// [PageObject]s on a single page.
final class AdvancedLassoSelection {
  AdvancedLassoSelection({
    required List<String> strokeIds,
    required List<String> objectIds,
    required this.bounds,
    this.hasLockedObjects = false,
    this.allObjectsLocked = false,
  })  : strokeIds = List<String>.unmodifiable(strokeIds),
        objectIds = List<String>.unmodifiable(objectIds);

  static final AdvancedLassoSelection empty = AdvancedLassoSelection(
    strokeIds: const <String>[],
    objectIds: const <String>[],
    bounds: Rect2D.empty,
  );

  final List<String> strokeIds;
  final List<String> objectIds;
  final Rect2D bounds;
  final bool hasLockedObjects;
  final bool allObjectsLocked;

  int get totalCount => strokeIds.length + objectIds.length;
  bool get isEmpty => strokeIds.isEmpty && objectIds.isEmpty;
  bool get isNotEmpty => !isEmpty;

  /// Whether at least one selected item can be moved, resized, rotated, or deleted.
  bool get hasUnlockedContent =>
      strokeIds.isNotEmpty || (objectIds.isNotEmpty && !allObjectsLocked);

  /// Whether at least one selected [PageObject] exists (Lock/Unlock target).
  bool get hasObjects => objectIds.isNotEmpty;

  LassoSelection toCoreSelection() =>
      LassoSelection(strokeIds: strokeIds, bounds: bounds);
}

/// Internal cross-page clipboard snapshot for Cut / Copy / Paste across pages
/// of the same notebook.
final class LassoClipboardData {
  LassoClipboardData({
    required List<Stroke> strokes,
    required List<PageObject> objects,
    required this.bounds,
  })  : strokes = List<Stroke>.unmodifiable(strokes),
        objects = List<PageObject>.unmodifiable(objects);

  final List<Stroke> strokes;
  final List<PageObject> objects;
  final Rect2D bounds;

  bool get isEmpty => strokes.isEmpty && objects.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

/// Pure-Dart Advanced Lasso engine providing Freehand, Rectangular, and
/// Tap-to-Select hit-testing with per-type filters, Full Selection Only,
/// zoom-invariant 4-corner proportional resize, 15° snap rotation stem with
/// automatic downward flip when `bounds.top < 36pt`, and smart duplicate offset.
abstract final class AdvancedLassoEngine {
  /// Padding added around selection bounds for the dashed frame and handles.
  static const double framePaddingPt = 6.0;

  /// Page-space threshold below which the rotation stem flips downward so it
  /// stays reachable near the top edge of the page.
  static const double autoFlipTopThresholdPt = 36.0;

  /// Base stem length (screen px at 100% zoom).
  static const double rotationStemScreenPx = 28.0;

  /// Angle snap increment in degrees.
  static const double rotationSnapDegrees = 15.0;

  /// Magnetic snap tolerance in degrees around each [rotationSnapDegrees] step.
  static const double rotationMagneticToleranceDegrees = 4.0;

  /// Visual diameter of each corner handle in screen px (zoom-invariant).
  static const double handleVisualScreenPx = 12.0;

  /// Touch/mouse hit radius around each corner handle in screen px (zoom-invariant).
  static const double handleHitRadiusScreenPx = 15.0;

  /// Generous touch/mouse hit radius around the dedicated rotation handle in
  /// screen px (zoom-invariant).
  static const double rotateHandleHitRadiusScreenPx = 20.0;

  /// Minimum pointer travel (page logical pt) before a drag becomes a marquee
  /// instead of Tap-to-select.
  static const double tapSlopPt = 6.0;

  /// Returns true when the rotation stem must flip downward because
  /// `bounds.top` is too close to the top edge of the page (`< 36pt` at
  /// `zoom >= 1.0`, scaling smoothly when zoomed out so the handle stays visible).
  static bool shouldFlipRotationStemDown(Rect2D bounds, {double zoom = 1.0}) {
    final threshold = math.max(
      autoFlipTopThresholdPt,
      framePaddingPt + rotationStemLengthForZoom(zoom) + 2.0,
    );
    return bounds.top < threshold;
  }

  /// Zoom-invariant handle visual radius in logical page coordinates across
  /// `50%–300%` (clamped safely for extreme zoom levels).
  static double handleVisualRadiusForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.5, 3.0);
    return (handleVisualScreenPx * 0.5) / safeZoom;
  }

  /// Zoom-invariant corner handle hit-test radius in logical page coordinates.
  static double handleHitRadiusForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.5, 3.0);
    return handleHitRadiusScreenPx / safeZoom;
  }

  /// Zoom-invariant rotation handle hit-test radius in logical page coordinates.
  static double rotateHandleHitRadiusForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.5, 3.0);
    return rotateHandleHitRadiusScreenPx / safeZoom;
  }

  /// Zoom-invariant rotation stem length in logical page coordinates.
  static double rotationStemLengthForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.5, 3.0);
    return rotationStemScreenPx / safeZoom;
  }

  /// Returns the inflated selection frame rect in logical page coordinates.
  static Rect2D selectionFrameRect(Rect2D bounds) =>
      bounds.inflate(framePaddingPt);

  /// Returns the center position of [kind] in logical page coordinates.
  static Vec2 handlePosition(
    Rect2D bounds,
    LassoHandleKind kind, {
    double zoom = 1.0,
  }) {
    final frame = selectionFrameRect(bounds);
    final stemLen = rotationStemLengthForZoom(zoom);
    return switch (kind) {
      LassoHandleKind.topLeft => Vec2(frame.left, frame.top),
      LassoHandleKind.topRight => Vec2(frame.right, frame.top),
      LassoHandleKind.bottomRight => Vec2(frame.right, frame.bottom),
      LassoHandleKind.bottomLeft => Vec2(frame.left, frame.bottom),
      LassoHandleKind.rotateStem =>
        shouldFlipRotationStemDown(bounds, zoom: zoom)
            ? Vec2(frame.center.x, frame.bottom + stemLen)
            : Vec2(frame.center.x, frame.top - stemLen),
    };
  }

  /// Returns the stem anchor point on the selection frame border.
  static Vec2 rotationStemAnchor(Rect2D bounds, {double zoom = 1.0}) {
    final frame = selectionFrameRect(bounds);
    return shouldFlipRotationStemDown(bounds, zoom: zoom)
        ? Vec2(frame.center.x, frame.bottom)
        : Vec2(frame.center.x, frame.top);
  }

  /// Returns the page-space bounding rect covering the rotation handle and its
  /// generous hit-test zone (used to ensure floating toolbars never overlap it).
  static Rect2D rotationHandlePageRect(Rect2D bounds, {double zoom = 1.0}) {
    final center = handlePosition(
      bounds,
      LassoHandleKind.rotateStem,
      zoom: zoom,
    );
    final r = rotateHandleHitRadiusForZoom(zoom);
    return Rect2D.fromCenter(center, r, r);
  }

  /// Hit-tests the rotation stem and 4 corner handles around [bounds].
  static LassoHandleKind? hitTestHandle({
    required Vec2 pagePos,
    required Rect2D bounds,
    double zoom = 1.0,
  }) {
    final cornerHitRadius = handleHitRadiusForZoom(zoom);
    final cornerHitRadiusSq = cornerHitRadius * cornerHitRadius;
    final rotateHitRadius = rotateHandleHitRadiusForZoom(zoom);
    final rotateHitRadiusSq = rotateHitRadius * rotateHitRadius;

    // Check rotation stem first so it always wins cleanly over corners & drag.
    final rotatePos = handlePosition(
      bounds,
      LassoHandleKind.rotateStem,
      zoom: zoom,
    );
    if (rotatePos.distanceSquaredTo(pagePos) <= rotateHitRadiusSq) {
      return LassoHandleKind.rotateStem;
    }

    const corners = <LassoHandleKind>[
      LassoHandleKind.topLeft,
      LassoHandleKind.topRight,
      LassoHandleKind.bottomRight,
      LassoHandleKind.bottomLeft,
    ];
    for (final kind in corners) {
      final pos = handlePosition(bounds, kind, zoom: zoom);
      if (pos.distanceSquaredTo(pagePos) <= cornerHitRadiusSq) {
        return kind;
      }
    }
    return null;
  }

  /// Snaps [rawRadians] to exact [snapDegrees] (default `15°`) increments.
  static double snapAngleRadians(
    double rawRadians, {
    double snapDegrees = rotationSnapDegrees,
  }) {
    final deg = rawRadians * 180.0 / math.pi;
    final snappedDeg = (deg / snapDegrees).round() * snapDegrees;
    return snappedDeg * math.pi / 180.0;
  }

  /// Smooth continuous rotation with subtle magnetic snap within
  /// `±[toleranceDegrees]` (default `±4°`) of `[snapDegrees]` (default `15°`)
  /// increments.
  static double magneticSnapAngleRadians(
    double rawRadians, {
    double snapDegrees = rotationSnapDegrees,
    double toleranceDegrees = rotationMagneticToleranceDegrees,
  }) {
    final step = snapDegrees * math.pi / 180.0;
    final tolerance = toleranceDegrees * math.pi / 180.0;
    final nearest = (rawRadians / step).round() * step;
    var angle =
        (rawRadians - nearest).abs() <= tolerance ? nearest : rawRadians;
    if (angle.abs() < 1e-6) angle = 0.0;
    return angle;
  }

  /// Normalizes an angle in radians into `(-pi, pi]`.
  static double normalizeRadians(double radians) {
    var angle = radians;
    while (angle <= -math.pi) {
      angle += math.pi * 2.0;
    }
    while (angle > math.pi) {
      angle -= math.pi * 2.0;
    }
    if (angle.abs() < 1e-6) return 0.0;
    return angle;
  }

  /// Computes a proportional scaling [Transform2D] anchored at the corner
  /// opposite [draggedCorner].
  static Transform2D computeCornerResizeTransform({
    required Rect2D initialBounds,
    required LassoHandleKind draggedCorner,
    required Vec2 pointerPos,
    double minScale = 0.15,
    double maxScale = 6.0,
  }) {
    final frame = selectionFrameRect(initialBounds);
    final (anchor, initialCorner) = switch (draggedCorner) {
      LassoHandleKind.topLeft => (
          Vec2(frame.right, frame.bottom),
          Vec2(frame.left, frame.top),
        ),
      LassoHandleKind.topRight => (
          Vec2(frame.left, frame.bottom),
          Vec2(frame.right, frame.top),
        ),
      LassoHandleKind.bottomRight => (
          Vec2(frame.left, frame.top),
          Vec2(frame.right, frame.bottom),
        ),
      LassoHandleKind.bottomLeft => (
          Vec2(frame.right, frame.top),
          Vec2(frame.left, frame.bottom),
        ),
      LassoHandleKind.rotateStem => (frame.center, frame.center),
    };

    final diag = initialCorner - anchor;
    final diagLenSq = diag.lengthSquared;
    if (diagLenSq <= 1e-4) return Transform2D.identity;

    // Project pointer offset onto the corner diagonal so scaling feels smooth,
    // monotonic, and proportional regardless of aspect ratio.
    final current = pointerPos - anchor;
    final rawScale = current.dot(diag) / diagLenSq;
    final scale = rawScale.clamp(minScale, maxScale).toDouble();
    return Transform2D.scaleAround(scale, scale, anchor);
  }

  /// Computes a smooth continuous rotation [Transform2D] around
  /// `initialBounds.center` with magnetic snapping to [snapDegrees] (default
  /// `15°`) increments within `±[magneticToleranceDegrees]` (default `±4°`).
  static ({Transform2D matrix, double snappedRadians}) computeRotationTransform({
    required Rect2D initialBounds,
    required Vec2 dragStartPos,
    required Vec2 currentPos,
    double snapDegrees = rotationSnapDegrees,
    double magneticToleranceDegrees = rotationMagneticToleranceDegrees,
  }) {
    final pivot = initialBounds.center;
    if (currentPos.distanceSquaredTo(pivot) < 4.0) {
      return (matrix: Transform2D.identity, snappedRadians: 0.0);
    }
    final startAngle = math.atan2(
      dragStartPos.y - pivot.y,
      dragStartPos.x - pivot.x,
    );
    final currAngle = math.atan2(
      currentPos.y - pivot.y,
      currentPos.x - pivot.x,
    );
    var delta = currAngle - startAngle;
    // Normalize delta into (-pi, pi] to avoid sudden jumps across +/-180 deg.
    while (delta > math.pi) {
      delta -= math.pi * 2.0;
    }
    while (delta <= -math.pi) {
      delta += math.pi * 2.0;
    }
    final snapped = magneticSnapAngleRadians(
      delta,
      snapDegrees: snapDegrees,
      toleranceDegrees: magneticToleranceDegrees,
    );
    return (
      matrix: Transform2D.rotationAround(snapped, pivot),
      snappedRadians: snapped,
    );
  }

  /// Applies [transform] to an unlocked [PageObject] (translation, proportional
  /// scale, center orbit around pivot, and local [PageObject.rotationRadians]).
  static PageObject transformPageObject(
    PageObject obj,
    Transform2D transform,
  ) {
    if (obj.isLocked) return obj;
    final oldCenter = obj.bounds.center;
    final newCenter = transform.apply(oldCenter);
    final scale = transform.averageScale.clamp(0.15, 6.0);

    final minW = obj is TextPageObject || obj is StickyNotePageObject
        ? 48.0
        : 24.0;
    final minH = obj is TextPageObject || obj is StickyNotePageObject
        ? 44.0
        : 24.0;
    final newW = math.max(minW, obj.width * scale);
    final newH = math.max(minH, obj.height * scale);
    final newX = newCenter.x - newW * 0.5;
    final newY = newCenter.y - newH * 0.5;

    final scaled = (scale - 1.0).abs() > 1e-4;
    final deltaRot = math.atan2(transform.b, transform.a);
    final nextRotation = deltaRot.abs() > 1e-6
        ? normalizeRadians(obj.rotationRadians + deltaRot)
        : obj.rotationRadians;
    return switch (obj) {
      ShapePageObject s => s.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          strokeWidth: scaled
              ? (s.strokeWidth * scale).clamp(0.8, 24.0)
              : s.strokeWidth,
          rotationRadians: nextRotation,
        ),
      TextPageObject t => t.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          fontSize:
              scaled ? (t.fontSize * scale).clamp(8.0, 72.0) : t.fontSize,
          rotationRadians: nextRotation,
        ),
      StickyNotePageObject sn => sn.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          fontSize:
              scaled ? (sn.fontSize * scale).clamp(8.0, 40.0) : sn.fontSize,
          rotationRadians: nextRotation,
        ),
      ImagePageObject img => img.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          rotationRadians: nextRotation,
        ),
      EquationPageObject eq => eq.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          fontSizePt: scaled
              ? (eq.fontSizePt * scale).clamp(10.0, 72.0)
              : eq.fontSizePt,
          rotationRadians: nextRotation,
        ),
      TapePageObject tape => tape.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          rotationRadians: nextRotation,
        ),
      InternalLinkPageObject link => link.copyWith(
          x: newX,
          y: newY,
          width: newW,
          height: newH,
          rotationRadians: nextRotation,
        ),
    };
  }

  /// Computes a smart visible offset for Duplicate / Paste so duplicates never
  /// land directly on top of the source or completely off the page.
  static Vec2 smartDuplicateOffset({
    required Rect2D bounds,
    required double pageWidth,
    required double pageHeight,
    double step = 24.0,
  }) {
    final dx = (bounds.right + step <= pageWidth - 6.0)
        ? step
        : (bounds.left - step >= 6.0 ? -step : 0.0);
    final dy = (bounds.bottom + step <= pageHeight - 6.0)
        ? step
        : (bounds.top - step >= 6.0 ? -step : 0.0);
    return Vec2(dx, dy);
  }

  /// Selects strokes & unlocked [PageObject]s using a closed freehand [polygon].
  static AdvancedLassoSelection selectFreehand({
    required List<Vec2> polygon,
    required SpatialIndex index,
    required List<PageObject> objects,
    LassoFilterConfig filter = const LassoFilterConfig(),
  }) {
    if (polygon.length < 3) return AdvancedLassoSelection.empty;
    final polyBounds = Rect2D.fromIterable(polygon);
    if (polyBounds.width < 2.0 && polyBounds.height < 2.0) {
      return AdvancedLassoSelection.empty;
    }

    final strokeIds = <String>[];
    final objectIds = <String>[];
    var combined = Rect2D.empty;

    if (filter.includeInk) {
      final candidates = index.queryRect(polyBounds);
      for (final stroke in candidates) {
        if (_strokeMatchesPolygon(
          stroke,
          polygon,
          fullOnly: filter.fullSelectionOnly,
        )) {
          strokeIds.add(stroke.id);
          combined = combined.union(stroke.bounds);
        }
      }
    }

    for (final obj in objects) {
      if (obj.isLocked || !filter.matchesObject(obj)) continue;
      final b = obj.rotatedBounds;
      if (!b.overlaps(polyBounds)) continue;
      if (_objectMatchesPolygon(
        obj,
        polygon,
        fullOnly: filter.fullSelectionOnly,
      )) {
        objectIds.add(obj.id);
        combined = combined.union(b);
      }
    }

    if (strokeIds.isEmpty && objectIds.isEmpty) {
      return AdvancedLassoSelection.empty;
    }
    return AdvancedLassoSelection(
      strokeIds: strokeIds,
      objectIds: objectIds,
      bounds: combined,
    );
  }

  /// Selects strokes & unlocked [PageObject]s using an axis-aligned [rect].
  static AdvancedLassoSelection selectRectangular({
    required Rect2D rect,
    required SpatialIndex index,
    required List<PageObject> objects,
    LassoFilterConfig filter = const LassoFilterConfig(),
  }) {
    if (rect.width < 2.0 && rect.height < 2.0) {
      return AdvancedLassoSelection.empty;
    }

    final strokeIds = <String>[];
    final objectIds = <String>[];
    var combined = Rect2D.empty;

    if (filter.includeInk) {
      final candidates = index.queryRect(rect);
      for (final stroke in candidates) {
        if (_strokeMatchesRect(
          stroke,
          rect,
          fullOnly: filter.fullSelectionOnly,
        )) {
          strokeIds.add(stroke.id);
          combined = combined.union(stroke.bounds);
        }
      }
    }

    for (final obj in objects) {
      if (obj.isLocked || !filter.matchesObject(obj)) continue;
      final b = obj.rotatedBounds;
      final matches = filter.fullSelectionOnly
          ? (b.left >= rect.left &&
              b.right <= rect.right &&
              b.top >= rect.top &&
              b.bottom <= rect.bottom)
          : b.overlaps(rect);
      if (matches) {
        objectIds.add(obj.id);
        combined = combined.union(b);
      }
    }

    if (strokeIds.isEmpty && objectIds.isEmpty) {
      return AdvancedLassoSelection.empty;
    }
    return AdvancedLassoSelection(
      strokeIds: strokeIds,
      objectIds: objectIds,
      bounds: combined,
    );
  }

  /// Tap-to-select a single topmost matching [PageObject] (including locked
  /// objects so users can unlock them) or the closest ink [Stroke] at [point].
  static AdvancedLassoSelection selectByTap({
    required Vec2 point,
    required SpatialIndex index,
    required List<PageObject> objects,
    LassoFilterConfig filter = const LassoFilterConfig(),
    double hitRadius = 10.0,
  }) {
    // 1. Check topmost matching PageObject (reverse order = highest z-index first).
    final sorted = List<PageObject>.of(objects)
      ..sort((a, b) => b.zIndex.compareTo(a.zIndex));
    for (final obj in sorted) {
      if (!filter.matchesObject(obj)) continue;
      if (obj.containsPoint(point, inflate: 4.0)) {
        return AdvancedLassoSelection(
          strokeIds: const <String>[],
          objectIds: <String>[obj.id],
          bounds: obj.rotatedBounds,
          hasLockedObjects: obj.isLocked,
          allObjectsLocked: obj.isLocked,
        );
      }
    }

    // 2. Check closest ink stroke if ink filter is enabled.
    if (filter.includeInk) {
      final hits = index.hitTestPoint(point, hitRadius);
      if (hits.isNotEmpty) {
        Stroke best = hits.first;
        var bestDistSq = _minStrokeDistanceSq(best, point);
        for (var i = 1; i < hits.length; i++) {
          final candidate = hits[i];
          final dSq = _minStrokeDistanceSq(candidate, point);
          if (dSq < bestDistSq - 1e-4 ||
              ((dSq - bestDistSq).abs() <= 1e-4 &&
                  candidate.zIndex > best.zIndex)) {
            best = candidate;
            bestDistSq = dSq;
          }
        }
        return AdvancedLassoSelection(
          strokeIds: <String>[best.id],
          objectIds: const <String>[],
          bounds: best.bounds,
        );
      }
    }

    return AdvancedLassoSelection.empty;
  }

  /// Recomputes [AdvancedLassoSelection] bounds and lock flags from live state.
  static AdvancedLassoSelection rebuildSelection({
    required Iterable<String> strokeIds,
    required Iterable<String> objectIds,
    required Stroke? Function(String id) lookupStroke,
    required PageObject? Function(String id) lookupObject,
  }) {
    final liveStrokes = <String>[];
    final liveObjects = <String>[];
    var bounds = Rect2D.empty;
    var lockedCount = 0;

    for (final id in strokeIds) {
      final s = lookupStroke(id);
      if (s != null) {
        liveStrokes.add(id);
        bounds = bounds.union(s.bounds);
      }
    }
    for (final id in objectIds) {
      final o = lookupObject(id);
      if (o != null) {
        liveObjects.add(id);
        bounds = bounds.union(o.rotatedBounds);
        if (o.isLocked) lockedCount++;
      }
    }

    if (liveStrokes.isEmpty && liveObjects.isEmpty) {
      return AdvancedLassoSelection.empty;
    }
    return AdvancedLassoSelection(
      strokeIds: liveStrokes,
      objectIds: liveObjects,
      bounds: bounds,
      hasLockedObjects: lockedCount > 0,
      allObjectsLocked:
          liveObjects.isNotEmpty && lockedCount == liveObjects.length,
    );
  }

  static double _minStrokeDistanceSq(Stroke stroke, Vec2 point) {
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

  static bool _strokeMatchesPolygon(
    Stroke stroke,
    List<Vec2> polygon, {
    required bool fullOnly,
  }) {
    final pts = stroke.points;
    if (pts.isEmpty) return false;

    if (fullOnly) {
      for (final p in pts) {
        if (!GeometryUtils.pointInPolygon(p.position, polygon)) {
          return false;
        }
      }
      return true;
    }

    for (final p in pts) {
      if (GeometryUtils.pointInPolygon(p.position, polygon)) {
        return true;
      }
    }
    // Also detect segment-edge crossings (e.g. straight line crossing loop).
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

  static bool _objectMatchesPolygon(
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

  static bool _strokeMatchesRect(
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
