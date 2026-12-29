// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import 'viewport_strip_layout.dart';

/// Pure stateless coordinate conversions, pan/zoom clamp rules, and camera
/// framing calculations shared by [ViewportController].
abstract final class ViewportGeometry {
  static const double minScale = 0.4;
  static const double whiteboardMinScale = 0.15;
  static const double maxScale = 5.0;

  static const double pageTopSafeMargin = 82.0;
  static const double pageBottomSafeMargin = 62.0;
  static const double pageSideMargin = 40.0;

  static const double fitContentTopSafe = 72.0;
  static const double fitContentBottomSafe = 56.0;

  /// Builds the 2D camera transform matrix (translate then scale around topLeft).
  static Matrix4 buildTransformMatrix({
    required Offset panOffset,
    required double scale,
  }) => Matrix4.identity()
    ..translateByDouble(panOffset.dx, panOffset.dy, 0, 1)
    ..scaleByDouble(scale, scale, 1, 1);

  /// Extracts `(scale, panOffset)` from a 2D translate-then-scale camera
  /// [matrix], returning `null` if any component is non-finite or scale `<= 0`.
  static ({double scale, Offset panOffset})? extractCameraFromMatrix(
    Matrix4 matrix,
  ) {
    final storage = matrix.storage;
    final scale = storage[0];
    final tx = storage[12];
    final ty = storage[13];
    if (!scale.isFinite || scale <= 0 || !tx.isFinite || !ty.isFinite) {
      return null;
    }
    return (scale: scale, panOffset: Offset(tx, ty));
  }

  /// Maps a viewport local coordinate into continuous strip logical space.
  static Offset viewportToStrip(
    Offset viewportPos, {
    required Offset panOffset,
    required double scale,
  }) => (viewportPos - panOffset) / scale;

  /// Maps a continuous strip logical coordinate into viewport local space.
  static Offset stripToViewport(
    Offset stripPos, {
    required Offset panOffset,
    required double scale,
  }) => stripPos * scale + panOffset;

  /// Maps a strip logical coordinate into [slot.page]'s unrotated logical space
  /// (`0..page.width x 0..page.height`), honoring clockwise `rotationQuarterTurns`.
  static Vec2 stripToPage(Offset stripPos, PageSlot slot) {
    final vx = stripPos.dx - slot.rect.left;
    final vy = stripPos.dy - slot.rect.top;
    final w = slot.page.width;
    final h = slot.page.height;
    return switch (((slot.page.rotationQuarterTurns % 4) + 4) % 4) {
      1 => Vec2(vy, h - vx),
      2 => Vec2(w - vx, h - vy),
      3 => Vec2(w - vy, vx),
      _ => Vec2(vx, vy),
    };
  }

  /// Inverse of [stripToPage]: maps a point in [slot.page]'s unrotated logical
  /// space into continuous strip coordinates.
  static Offset pageToStrip(Vec2 pagePos, PageSlot slot) {
    final w = slot.page.width;
    final h = slot.page.height;
    final (vx, vy) = switch (((slot.page.rotationQuarterTurns % 4) + 4) % 4) {
      1 => (h - pagePos.y, pagePos.x),
      2 => (w - pagePos.x, h - pagePos.y),
      3 => (pagePos.y, w - pagePos.x),
      _ => (pagePos.x, pagePos.y),
    };
    return Offset(slot.rect.left + vx, slot.rect.top + vy);
  }

  /// Projects a page-space [Rect2D] onto screen/viewport coordinates.
  static Rect pageRectToViewport(
    Rect2D pageRect,
    PageSlot slot, {
    required Offset panOffset,
    required double scale,
  }) {
    final corners = <Offset>[
      stripToViewport(
        pageToStrip(Vec2(pageRect.left, pageRect.top), slot),
        panOffset: panOffset,
        scale: scale,
      ),
      stripToViewport(
        pageToStrip(Vec2(pageRect.right, pageRect.top), slot),
        panOffset: panOffset,
        scale: scale,
      ),
      stripToViewport(
        pageToStrip(Vec2(pageRect.right, pageRect.bottom), slot),
        panOffset: panOffset,
        scale: scale,
      ),
      stripToViewport(
        pageToStrip(Vec2(pageRect.left, pageRect.bottom), slot),
        panOffset: panOffset,
        scale: scale,
      ),
    ];
    var minX = corners.first.dx;
    var maxX = corners.first.dx;
    var minY = corners.first.dy;
    var maxY = corners.first.dy;
    for (var i = 1; i < corners.length; i++) {
      final c = corners[i];
      if (c.dx < minX) minX = c.dx;
      if (c.dx > maxX) maxX = c.dx;
      if (c.dy < minY) minY = c.dy;
      if (c.dy > maxY) maxY = c.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Clamps a raw pan offset so the strip stays comfortably reachable inside
  /// the viewport while allowing generous overscroll padding past all 4 edges.
  static Offset clampPanOffset({
    required Offset raw,
    required Size stripSize,
    required Size viewport,
    required double scale,
  }) {
    if (!raw.isFinite || !scale.isFinite || scale <= 0) return Offset.zero;
    if (viewport == Size.zero || stripSize == Size.zero) return raw;
    final scaledW = stripSize.width * scale;
    final scaledH = stripSize.height * scale;
    final padX = math.max(120.0, viewport.width + 64.0);
    final padY = math.max(120.0, viewport.height + 64.0);

    final minX = viewport.width - scaledW - padX;
    final maxX = padX;
    final minY = viewport.height - scaledH - padY;
    final maxY = padY;

    return Offset(
      minX <= maxX ? raw.dx.clamp(minX, maxX).toDouble() : raw.dx,
      minY <= maxY ? raw.dy.clamp(minY, maxY).toDouble() : raw.dy,
    );
  }

  /// Clamps [raw] when bounded, or returns [raw] untouched in whiteboard mode.
  static Offset clampPanIfBounded({
    required Offset raw,
    required bool isWhiteboard,
    required Size stripSize,
    required Size viewport,
    required double scale,
  }) {
    if (isWhiteboard) return raw;
    return clampPanOffset(
      raw: raw,
      stripSize: stripSize,
      viewport: viewport,
      scale: scale,
    );
  }

  /// Computes the fit-to-viewport scale for [slotRect] inside [viewportSize].
  ///
  /// Returns `1.0` when [viewportSize] is zero or [slotRect] is degenerate.
  static double computeFitScaleForSlot({
    required Rect slotRect,
    required Size viewportSize,
  }) {
    if (viewportSize == Size.zero ||
        slotRect.width <= 0 ||
        slotRect.height <= 0) {
      return 1.0;
    }
    final availW = math.max(120.0, viewportSize.width - pageSideMargin * 2);
    final availH = math.max(
      120.0,
      viewportSize.height - pageTopSafeMargin - pageBottomSafeMargin,
    );
    return math
        .min(availW / slotRect.width, availH / slotRect.height)
        .clamp(0.45, 1.45)
        .toDouble();
  }

  /// Computes the centered pan offset for [slotRect] at [scale].
  static Offset computeCenteredPanOffsetForSlot({
    required Rect slotRect,
    required Size viewportSize,
    required double scale,
  }) {
    final availH = math.max(
      120.0,
      viewportSize.height - pageTopSafeMargin - pageBottomSafeMargin,
    );
    final targetX =
        (viewportSize.width - slotRect.width * scale) * 0.5 -
        slotRect.left * scale;
    final targetY =
        pageTopSafeMargin +
        math.max(0.0, (availH - slotRect.height * scale) * 0.5) -
        slotRect.top * scale;
    return Offset(targetX, targetY);
  }

  /// Computes the target `(scale, panOffset)` to frame [contentBounds] inside
  /// [viewportSize], or centers world `(0, 0)` at `1.0` when null.
  static ({double scale, Offset panOffset}) computeFitToContentCamera({
    required Rect? contentBounds,
    required Size viewportSize,
    required double currentScale,
    required bool isZoomLocked,
    required double minAllowedScale,
    required double maxAllowedScale,
    double paddingPt = 48.0,
  }) {
    if (contentBounds == null) {
      final targetScale = isZoomLocked ? currentScale : 1.0;
      final targetOffset = Offset(
        viewportSize.width * 0.5,
        viewportSize.height * 0.5,
      );
      return (scale: targetScale, panOffset: targetOffset);
    }

    final availW = math.max(80.0, viewportSize.width - 32.0);
    final availH = math.max(
      80.0,
      viewportSize.height - fitContentTopSafe - fitContentBottomSafe,
    );
    final paddedW = math.max(1.0, contentBounds.width + paddingPt * 2);
    final paddedH = math.max(1.0, contentBounds.height + paddingPt * 2);
    final targetScale = isZoomLocked
        ? currentScale
        : math
              .min(availW / paddedW, availH / paddedH)
              .clamp(minAllowedScale, maxAllowedScale)
              .toDouble();
    final viewCenter = Offset(
      viewportSize.width * 0.5,
      fitContentTopSafe + availH * 0.5,
    );
    final targetOffset = viewCenter - contentBounds.center * targetScale;
    return (scale: targetScale, panOffset: targetOffset);
  }

  /// Computes the scroll delta applied to panOffset for a mouse wheel event.
  static Offset computeWheelPanDelta({
    required Offset scrollDelta,
    required PageScrollDirection scrollDirection,
    required bool isShiftPressed,
  }) {
    if (!scrollDelta.isFinite) return Offset.zero;
    final horizontalMode = scrollDirection == PageScrollDirection.horizontal;
    return (horizontalMode != isShiftPressed)
        ? Offset(scrollDelta.dy, scrollDelta.dx)
        : scrollDelta;
  }

  /// Computes the next `(scale, panOffset)` for an anchored zoom around
  /// [focalViewportPos], returning `null` if scale did not meaningfully change.
  static ({double scale, Offset panOffset})? computeZoomAroundCamera({
    required Offset focalViewportPos,
    required double factor,
    required double currentScale,
    required Offset currentPanOffset,
    required double minAllowedScale,
    required double maxAllowedScale,
    required bool isWhiteboard,
    required Size stripSize,
    required Size viewportSize,
  }) {
    if (!focalViewportPos.isFinite ||
        !factor.isFinite ||
        factor <= 0 ||
        !currentScale.isFinite ||
        currentScale <= 0 ||
        !currentPanOffset.isFinite) {
      return null;
    }
    final nextScale = (currentScale * factor).clamp(
      minAllowedScale,
      maxAllowedScale,
    );
    if (!nextScale.isFinite || (nextScale - currentScale).abs() < 1e-4) {
      return null;
    }

    final stripPointBefore =
        (focalViewportPos - currentPanOffset) / currentScale;
    final nextPan = clampPanIfBounded(
      raw: focalViewportPos - stripPointBefore * nextScale,
      isWhiteboard: isWhiteboard,
      stripSize: stripSize,
      viewport: viewportSize,
      scale: nextScale,
    );
    if (!nextPan.isFinite) return null;
    return (scale: nextScale, panOffset: nextPan);
  }

  /// Computes the next `(scale, panOffset)` for a 2-finger pinch-zoom gesture,
  /// freezing focal drift when pinching past zoom limits while preserving pure
  /// 2-finger panning.
  static ({double scale, Offset panOffset}) computePinchZoomCamera({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
    required double currentScale,
    required Offset currentPanOffset,
    required double minAllowedScale,
    required double maxAllowedScale,
    required bool isWhiteboard,
    required Size stripSize,
    required Size viewportSize,
  }) {
    if (!prevCenter.isFinite ||
        !nextCenter.isFinite ||
        !scaleDelta.isFinite ||
        scaleDelta <= 0 ||
        !currentScale.isFinite ||
        currentScale <= 0 ||
        !currentPanOffset.isFinite) {
      return (scale: currentScale, panOffset: currentPanOffset);
    }
    final rawNextScale = currentScale * scaleDelta;
    final nextScale = rawNextScale.clamp(minAllowedScale, maxAllowedScale);

    Offset effectiveCenter = nextCenter;
    if (rawNextScale < minAllowedScale) {
      if (currentScale <= minAllowedScale + 1e-4) {
        effectiveCenter = scaleDelta < 0.98 ? prevCenter : nextCenter;
      } else {
        final f =
            ((minAllowedScale - currentScale) / (rawNextScale - currentScale))
                .clamp(0.0, 1.0);
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    } else if (rawNextScale > maxAllowedScale) {
      if (currentScale >= maxAllowedScale - 1e-4) {
        effectiveCenter = scaleDelta > 1.02 ? prevCenter : nextCenter;
      } else {
        final f =
            ((maxAllowedScale - currentScale) / (rawNextScale - currentScale))
                .clamp(0.0, 1.0);
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    }

    final stripPointBefore = (prevCenter - currentPanOffset) / currentScale;
    final nextPan = clampPanIfBounded(
      raw: effectiveCenter - stripPointBefore * nextScale,
      isWhiteboard: isWhiteboard,
      stripSize: stripSize,
      viewport: viewportSize,
      scale: nextScale,
    );
    return (scale: nextScale, panOffset: nextPan);
  }
}
