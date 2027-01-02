// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/page_objects.dart';

/// Pure geometry, zoom-invariant handle metrics, and unbounded hit-test layout
/// helpers for [PageObjectsLayer] and its selection overlay.
abstract final class PageObjectHandleGeometry {
  /// Minimum touch hit-test square (in screen dp) guaranteed around every
  /// corner, side, and rotation handle across `50%–300%` zoom.
  static const double minTouchHitSizeDp = 44.0;

  /// Minimum object span (page logical pt) along an axis before displaying a
  /// mid-edge side resize handle along that edge (prevents overlap with corner
  /// handles on compact objects).
  static const double minSpanForSideHandlesPt = 84.0;

  /// Legacy compact hit-test box size (~28 screen dp) retained for backwards
  /// compatibility with callers querying visual handle footprints.
  static double resizeHitSizeForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (28.0 / safeZoom).clamp(6.0, 64.0);
  }

  /// Zoom-invariant interactive hit-test box size (in page logical coordinates)
  /// guaranteeing a `>= 44 x 44 dp` touch target across `50%–300%` zoom while
  /// keeping visual handles crisp and compact.
  static double interactiveHandleHitSizeForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (minTouchHitSizeDp / safeZoom).clamp(14.0, 126.0);
  }

  /// Zoom-invariant interactive hit-test box size for the dedicated rotation
  /// handle (`>= 48 x 48 dp` on screen across `50%–300%` zoom).
  static double rotateHandleHitSizeForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return math.max(
      interactiveHandleHitSizeForZoom(zoom),
      (48.0 / safeZoom).clamp(16.0, 138.0),
    );
  }

  /// Zoom-invariant visual circle diameter (~16 screen dp) for corner handles.
  static double resizeVisualDiameterForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (16.0 / safeZoom).clamp(4.0, 36.0);
  }

  /// Zoom-invariant handle border stroke width (in page logical coords).
  static double resizeBorderWidthForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (2.0 / safeZoom).clamp(0.8, 4.0);
  }

  /// Whether left/right side resize handles should be rendered for [obj].
  /// Always enabled on [TextPageObject] so users can adjust text-wrapping
  /// width even on single-line compact boxes.
  static bool showHorizontalSideHandles(PageObject obj) =>
      obj is TextPageObject || obj.height >= minSpanForSideHandlesPt;

  /// Whether top/bottom side resize handles should be rendered for [obj].
  /// Requires sufficient vertical span too so top and bottom `>= 44 dp` touch
  /// targets never overlap and occlude the body center of compact links or
  /// single-line text boxes.
  static bool showVerticalSideHandles(PageObject obj) =>
      obj.width >= minSpanForSideHandlesPt &&
      obj.height >= minSpanForSideHandlesPt;

  /// Computes the bounding rect (in page logical coordinates) where the
  /// floating mini-toolbar for [obj] is positioned as a direct sibling inside
  /// `PageObjectsLayer`'s unbounded stack.
  static Rect toolbarRectFor(
    PageObject obj,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) {
    final estWidth = obj.isLocked
        ? 48.0
        : switch (obj) {
            ShapePageObject _ => 360.0,
            TextPageObject _ => 430.0,
            StickyNotePageObject _ => 352.0,
            ImagePageObject _ => 210.0,
            EquationPageObject _ => 320.0,
            TapePageObject _ => 350.0,
            InternalLinkPageObject _ => 360.0,
          };
    const estHeight = 40.0;
    final bounds = obj.rotatedBounds;
    final preferredLeft = obj is ShapePageObject
        ? bounds.center.x - estWidth * 0.5
        : bounds.left;
    final aboveTop = bounds.top - estHeight - 10.0;
    final belowTop = bounds.bottom + 10.0;
    // When rotated upside-down, the local bottom rotation handle points upward,
    // so prefer placing the toolbar below to avoid overlapping it.
    final handlePointsUp =
        !obj.isLocked && math.cos(obj.rotationRadians) < -0.5;

    if (unbounded) {
      final top = handlePointsUp ? belowTop : aboveTop;
      return Rect.fromLTWH(preferredLeft, top, estWidth, estHeight);
    }

    final left = preferredLeft.clamp(
      4.0,
      math.max(4.0, pageWidth - estWidth - 4.0),
    );
    final maxTop = math.max(4.0, pageHeight - estHeight - 4.0);
    final double top;
    if (handlePointsUp) {
      top = belowTop <= maxTop
          ? belowTop
          : aboveTop.clamp(4.0, maxTop).toDouble();
    } else {
      top = aboveTop >= 4.0 ? aboveTop : belowTop.clamp(4.0, maxTop).toDouble();
    }
    return Rect.fromLTWH(left.toDouble(), top, estWidth, estHeight);
  }

  /// Rotates a local offset `(lx, ly)` around [obj]'s center by
  /// `obj.rotationRadians`.
  static Offset objectLocalToPage(PageObject obj, double lx, double ly) {
    final cx = obj.x + obj.width * 0.5;
    final cy = obj.y + obj.height * 0.5;
    final a = obj.rotationRadians;
    if (a == 0.0) return Offset(cx + lx, cy + ly);
    final cosA = math.cos(a);
    final sinA = math.sin(a);
    return Offset(cx + lx * cosA - ly * sinA, cy + lx * sinA + ly * cosA);
  }

  /// Computes the page-space center for corner or side handle `(sx, sy)` where
  /// `sx, sy ∈ {-1, 0, 1}` (not both 0).
  static Offset objectHandleCenterFor(
    PageObject obj,
    double sx,
    double sy,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) {
    final p = objectLocalToPage(
      obj,
      sx * obj.width * 0.5,
      sy * obj.height * 0.5,
    );
    if (unbounded) return p;
    return Offset(
      p.dx.clamp(10.0, math.max(10.0, pageWidth - 10.0)),
      p.dy.clamp(10.0, math.max(10.0, pageHeight - 10.0)),
    );
  }

  /// Computes both the stem anchor on the object edge and the page-space center
  /// for the dedicated rotation handle of [obj], flipping to the opposite edge
  /// when the default bottom placement would collide with a bounded page border
  /// and overlap the bottom resize handle.
  static ({Offset anchor, Offset center, bool flippedToTop})
  objectRotateHandlePlacementFor(
    PageObject obj,
    double zoom,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    final stemOffset = (26.0 / safeZoom).clamp(10.0, 56.0);
    final bottomAnchor = objectLocalToPage(obj, 0.0, obj.height * 0.5);
    final rawBottom = objectLocalToPage(
      obj,
      0.0,
      obj.height * 0.5 + stemOffset,
    );
    if (unbounded) {
      return (anchor: bottomAnchor, center: rawBottom, flippedToTop: false);
    }
    Offset clampToPage(Offset p) => Offset(
      p.dx.clamp(10.0, math.max(10.0, pageWidth - 10.0)),
      p.dy.clamp(10.0, math.max(10.0, pageHeight - 10.0)),
    );
    final clampedBottom = clampToPage(rawBottom);
    final bottomClearance = (clampedBottom - bottomAnchor).distance;
    if (bottomClearance < stemOffset * 0.65) {
      final topAnchor = objectLocalToPage(obj, 0.0, -obj.height * 0.5);
      final rawTop = objectLocalToPage(
        obj,
        0.0,
        -(obj.height * 0.5 + stemOffset),
      );
      final clampedTop = clampToPage(rawTop);
      if ((clampedTop - topAnchor).distance > bottomClearance + 2.0) {
        return (anchor: topAnchor, center: clampedTop, flippedToTop: true);
      }
    }
    return (anchor: bottomAnchor, center: clampedBottom, flippedToTop: false);
  }

  /// Computes the page-space center for the dedicated rotation handle of [obj].
  static Offset objectRotateHandleCenterFor(
    PageObject obj,
    double zoom,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => objectRotateHandlePlacementFor(
    obj,
    zoom,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  ).center;

  /// Returns all active resize handle descriptors `(key, sx, sy)` for [obj].
  static List<(String key, double sx, double sy)> activeResizeHandlesFor(
    PageObject obj, {
    bool includeAllSideHandles = false,
  }) {
    final handles = <(String, double, double)>[
      ('resize_handle_tl_${obj.id}', -1.0, -1.0),
      ('resize_handle_tr_${obj.id}', 1.0, -1.0),
      ('resize_handle_bl_${obj.id}', -1.0, 1.0),
      ('resize_handle_${obj.id}', 1.0, 1.0),
    ];
    if (includeAllSideHandles || showVerticalSideHandles(obj)) {
      handles.add(('resize_handle_t_${obj.id}', 0.0, -1.0));
      handles.add(('resize_handle_b_${obj.id}', 0.0, 1.0));
    }
    if (includeAllSideHandles || showHorizontalSideHandles(obj)) {
      handles.add(('resize_handle_l_${obj.id}', -1.0, 0.0));
      handles.add(('resize_handle_r_${obj.id}', 1.0, 0.0));
    }
    return handles;
  }

  static Object tapRegionGroupIdFor(String objectId) =>
      'page_object_region_$objectId';
}

/// [Stack] whose [RenderStack] delegates [hitTest] straight to children without
/// clipping hits to `[0, size.width] x [0, size.height]`, ensuring out-of-bounds
/// handles, rotation stems, and mini-toolbars near page borders or on infinite
/// whiteboards always pass hit-testing.
class UnboundedObjectsStack extends Stack {
  const UnboundedObjectsStack({
    super.key,
    super.fit,
    super.clipBehavior = Clip.none,
    super.children,
  });

  @override
  RenderStack createRenderObject(BuildContext context) =>
      _RenderUnboundedObjectsStack(
        alignment: alignment,
        textDirection: textDirection ?? Directionality.maybeOf(context),
        fit: fit,
        clipBehavior: clipBehavior,
      );
}

class _RenderUnboundedObjectsStack extends RenderStack {
  _RenderUnboundedObjectsStack({
    super.alignment,
    super.textDirection,
    super.fit,
    super.clipBehavior,
  });

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}

/// Proxy box forwarding [hitTest] directly to [hitTestChildren] without
/// rejecting negative or out-of-bounds coordinates.
class UnboundedHitTestBox extends SingleChildRenderObjectWidget {
  const UnboundedHitTestBox({
    super.key,
    required super.child,
    this.isRepaintBoundary = false,
  });

  final bool isRepaintBoundary;

  @override
  RenderUnboundedHitTestBox createRenderObject(BuildContext context) =>
      RenderUnboundedHitTestBox(isRepaintBoundary);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderUnboundedHitTestBox renderObject,
  ) {
    renderObject.repaintBoundary = isRepaintBoundary;
  }
}

class RenderUnboundedHitTestBox extends RenderProxyBox {
  RenderUnboundedHitTestBox(this._isRepaintBoundary);

  bool _isRepaintBoundary;

  set repaintBoundary(bool value) {
    if (_isRepaintBoundary == value) return;
    _isRepaintBoundary = value;
    markNeedsCompositingBitsUpdate();
  }

  @override
  bool get isRepaintBoundary => _isRepaintBoundary;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}
