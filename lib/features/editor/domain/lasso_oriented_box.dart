// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import 'advanced_lasso.dart';
import 'page_objects.dart';

/// Oriented bounding box (OBB) metadata attached to every non-empty
/// [AdvancedLassoSelection] (single/multiple strokes, single/multiple
/// [PageObject]s, and mixed selections).
///
/// Keeping [unrotatedBounds] and [rotationRadians] alongside the world AABB
/// (`AdvancedLassoSelection.bounds`) allows the Lasso dashed frame, corner
/// handles, rotation stem, and hit-testing to stay 1:1 aligned and symmetric
/// with the selection's true orientation before, during, and after transforms.
final class LassoOrientedBox {
  const LassoOrientedBox({
    required this.unrotatedBounds,
    required this.rotationRadians,
  });

  factory LassoOrientedBox.fromObject(PageObject obj) => LassoOrientedBox(
    unrotatedBounds: obj.bounds,
    rotationRadians: obj.rotationRadians,
  );

  factory LassoOrientedBox.fromBounds(
    Rect2D bounds, {
    double rotationRadians = 0.0,
  }) => LassoOrientedBox(
    unrotatedBounds: bounds,
    rotationRadians: AdvancedLassoEngine.normalizeRadians(rotationRadians),
  );

  final Rect2D unrotatedBounds;
  final double rotationRadians;

  Vec2 get center => unrotatedBounds.center;

  /// Returns a translated copy preserving size and [rotationRadians].
  LassoOrientedBox translated(Vec2 delta) => LassoOrientedBox(
    unrotatedBounds: Rect2D(
      unrotatedBounds.left + delta.x,
      unrotatedBounds.top + delta.y,
      unrotatedBounds.right + delta.x,
      unrotatedBounds.bottom + delta.y,
    ),
    rotationRadians: rotationRadians,
  );

  /// Returns a rotated copy preserving [unrotatedBounds] center and size.
  LassoOrientedBox rotatedBy(double deltaRadians) => LassoOrientedBox(
    unrotatedBounds: unrotatedBounds,
    rotationRadians: AdvancedLassoEngine.normalizeRadians(
      rotationRadians + deltaRadians,
    ),
  );

  Rect2D get frameRect =>
      AdvancedLassoEngine.selectionFrameRect(unrotatedBounds);

  /// Rotates [local] around [center] by `+rotationRadians` into page space.
  Vec2 localToWorld(Vec2 local) {
    if (rotationRadians == 0.0) return local;
    final c = center;
    final dx = local.x - c.x;
    final dy = local.y - c.y;
    final cosA = math.cos(rotationRadians);
    final sinA = math.sin(rotationRadians);
    return Vec2(c.x + dx * cosA - dy * sinA, c.y + dx * sinA + dy * cosA);
  }

  /// Rotates [world] around [center] by `-rotationRadians` into unrotated OBB
  /// local space.
  Vec2 worldToLocal(Vec2 world) {
    if (rotationRadians == 0.0) return world;
    final c = center;
    final dx = world.x - c.x;
    final dy = world.y - c.y;
    final cosA = math.cos(-rotationRadians);
    final sinA = math.sin(-rotationRadians);
    return Vec2(c.x + dx * cosA - dy * sinA, c.y + dx * sinA + dy * cosA);
  }

  /// Returns `true` when the top rotation stem would extend past the top edge
  /// of the page and should flip to the opposite side of the OBB.
  bool shouldFlipRotationStemDown({double zoom = 1.0}) {
    if (rotationRadians == 0.0) {
      return AdvancedLassoEngine.shouldFlipRotationStemDown(
        unrotatedBounds,
        zoom: zoom,
      );
    }
    final frame = frameRect;
    final stemLen = AdvancedLassoEngine.rotationStemLengthForZoom(zoom);
    final topTipWorld = localToWorld(Vec2(frame.center.x, frame.top - stemLen));
    return topTipWorld.y < 8.0;
  }

  /// Local unrotated coordinates of [kind] before applying [rotationRadians].
  Vec2 localHandlePosition(LassoHandleKind kind, {double zoom = 1.0}) {
    final frame = frameRect;
    final stemLen = AdvancedLassoEngine.rotationStemLengthForZoom(zoom);
    return switch (kind) {
      LassoHandleKind.topLeft => Vec2(frame.left, frame.top),
      LassoHandleKind.topRight => Vec2(frame.right, frame.top),
      LassoHandleKind.bottomRight => Vec2(frame.right, frame.bottom),
      LassoHandleKind.bottomLeft => Vec2(frame.left, frame.bottom),
      LassoHandleKind.rotateStem =>
        shouldFlipRotationStemDown(zoom: zoom)
            ? Vec2(frame.center.x, frame.bottom + stemLen)
            : Vec2(frame.center.x, frame.top - stemLen),
    };
  }

  /// Local unrotated anchor point on the frame border for the rotation stem.
  Vec2 localRotationStemAnchor({double zoom = 1.0}) {
    final frame = frameRect;
    return shouldFlipRotationStemDown(zoom: zoom)
        ? Vec2(frame.center.x, frame.bottom)
        : Vec2(frame.center.x, frame.top);
  }

  /// Page-space center of [kind].
  Vec2 handlePosition(LassoHandleKind kind, {double zoom = 1.0}) =>
      localToWorld(localHandlePosition(kind, zoom: zoom));

  /// Page-space anchor on the OBB frame border for the rotation stem.
  Vec2 rotationStemAnchor({double zoom = 1.0}) =>
      localToWorld(localRotationStemAnchor(zoom: zoom));

  /// Page-space bounding rect around the rotation handle hit area.
  Rect2D rotationHandlePageRect({double zoom = 1.0}) {
    final pos = handlePosition(LassoHandleKind.rotateStem, zoom: zoom);
    final r = AdvancedLassoEngine.rotateHandleHitRadiusForZoom(zoom);
    return Rect2D.fromCenter(pos, r, r);
  }

  /// Hit-tests the rotation handle and 4 corner handles in exact OBB space.
  LassoHandleKind? hitTestHandle(Vec2 pagePos, {double zoom = 1.0}) {
    final localPos = worldToLocal(pagePos);
    final cornerR = AdvancedLassoEngine.handleHitRadiusForZoom(zoom);
    final rotateR = AdvancedLassoEngine.rotateHandleHitRadiusForZoom(zoom);

    final rotatePos = localHandlePosition(
      LassoHandleKind.rotateStem,
      zoom: zoom,
    );
    if (rotatePos.distanceSquaredTo(localPos) <= rotateR * rotateR) {
      return LassoHandleKind.rotateStem;
    }

    for (final corner in const <LassoHandleKind>[
      LassoHandleKind.topLeft,
      LassoHandleKind.topRight,
      LassoHandleKind.bottomRight,
      LassoHandleKind.bottomLeft,
    ]) {
      final pos = localHandlePosition(corner, zoom: zoom);
      if (pos.distanceSquaredTo(localPos) <= cornerR * cornerR) {
        return corner;
      }
    }
    return null;
  }

  /// Returns `true` when [pagePos] lies inside the inflated OBB body.
  bool containsPoint(Vec2 pagePos, {double inflate = 8.0}) =>
      unrotatedBounds.inflate(inflate).contains(worldToLocal(pagePos));

  /// Computes a proportional scaling [Transform2D] anchored at the rotated
  /// corner opposite [draggedCorner].
  Transform2D computeCornerResizeTransform({
    required LassoHandleKind draggedCorner,
    required Vec2 pointerPos,
    double minScale = 0.15,
    double maxScale = 6.0,
  }) {
    final frame = frameRect;
    final (localAnchor, localCorner) = switch (draggedCorner) {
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

    final diag = localCorner - localAnchor;
    final diagLenSq = diag.lengthSquared;
    if (diagLenSq <= 1e-4) return Transform2D.identity;

    final localPointer = worldToLocal(pointerPos);
    final rawScale = (localPointer - localAnchor).dot(diag) / diagLenSq;
    final scale = rawScale.clamp(minScale, maxScale).toDouble();
    final worldAnchor = localToWorld(localAnchor);
    return Transform2D.scaleAround(scale, scale, worldAnchor);
  }

  /// Computes a smooth continuous rotation [Transform2D] around [center],
  /// snapping the resulting object angle magnetically to [snapDegrees] steps
  /// within `±[magneticToleranceDegrees]` without jumps on repeated drags.
  ({Transform2D matrix, double snappedRadians}) computeRotationTransform({
    required Vec2 dragStartPos,
    required Vec2 currentPos,
    double snapDegrees = AdvancedLassoEngine.rotationSnapDegrees,
    double magneticToleranceDegrees =
        AdvancedLassoEngine.rotationMagneticToleranceDegrees,
  }) {
    final pivot = center;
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
    final rawDelta = AdvancedLassoEngine.normalizeRadians(
      currAngle - startAngle,
    );
    if (rawDelta.abs() < 1e-6) {
      return (matrix: Transform2D.identity, snappedRadians: 0.0);
    }
    final rawTarget = AdvancedLassoEngine.normalizeRadians(
      rotationRadians + rawDelta,
    );
    final snappedTarget = AdvancedLassoEngine.normalizeRadians(
      AdvancedLassoEngine.magneticSnapAngleRadians(
        rawTarget,
        snapDegrees: snapDegrees,
        toleranceDegrees: magneticToleranceDegrees,
      ),
    );
    final snappedDelta = AdvancedLassoEngine.normalizeRadians(
      snappedTarget - rotationRadians,
    );
    return (
      matrix: Transform2D.rotationAround(snappedDelta, pivot),
      snappedRadians: snappedDelta,
    );
  }
}

/// Unified OBB-aware geometry facade delegating to [LassoOrientedBox] across
/// all non-empty selections, with fallback to [AdvancedLassoEngine].
abstract final class LassoSelectionGeometry {
  static LassoHandleKind? hitTestHandle({
    required AdvancedLassoSelection selection,
    required Vec2 pagePos,
    double zoom = 1.0,
  }) {
    final obb = selection.orientedBox;
    if (obb != null) return obb.hitTestHandle(pagePos, zoom: zoom);
    return AdvancedLassoEngine.hitTestHandle(
      pagePos: pagePos,
      bounds: selection.bounds,
      zoom: zoom,
    );
  }

  static bool containsPoint({
    required AdvancedLassoSelection selection,
    required Vec2 pagePos,
    double inflate = 8.0,
  }) {
    final obb = selection.orientedBox;
    if (obb != null) return obb.containsPoint(pagePos, inflate: inflate);
    return selection.bounds.inflate(inflate).contains(pagePos);
  }

  static Transform2D computeCornerResizeTransform({
    required Rect2D initialBounds,
    required LassoOrientedBox? orientedBox,
    required LassoHandleKind draggedCorner,
    required Vec2 pointerPos,
  }) {
    if (orientedBox != null) {
      return orientedBox.computeCornerResizeTransform(
        draggedCorner: draggedCorner,
        pointerPos: pointerPos,
      );
    }
    return AdvancedLassoEngine.computeCornerResizeTransform(
      initialBounds: initialBounds,
      draggedCorner: draggedCorner,
      pointerPos: pointerPos,
    );
  }

  static ({Transform2D matrix, double snappedRadians})
  computeRotationTransform({
    required Rect2D initialBounds,
    required LassoOrientedBox? orientedBox,
    required Vec2 dragStartPos,
    required Vec2 currentPos,
  }) {
    if (orientedBox != null) {
      return orientedBox.computeRotationTransform(
        dragStartPos: dragStartPos,
        currentPos: currentPos,
      );
    }
    return AdvancedLassoEngine.computeRotationTransform(
      initialBounds: initialBounds,
      dragStartPos: dragStartPos,
      currentPos: currentPos,
    );
  }

  /// Applies [transform] to an unlocked [PageObject] (translation, proportional
  /// scale, center orbit around pivot, and local [PageObject.rotationRadians]).
  static PageObject transformPageObject(PageObject obj, Transform2D transform) {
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
        ? AdvancedLassoEngine.normalizeRadians(obj.rotationRadians + deltaRot)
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
        fontSize: scaled ? (t.fontSize * scale).clamp(8.0, 72.0) : t.fontSize,
        rotationRadians: nextRotation,
      ),
      StickyNotePageObject sn => sn.copyWith(
        x: newX,
        y: newY,
        width: newW,
        height: newH,
        fontSize: scaled ? (sn.fontSize * scale).clamp(8.0, 40.0) : sn.fontSize,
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
}
