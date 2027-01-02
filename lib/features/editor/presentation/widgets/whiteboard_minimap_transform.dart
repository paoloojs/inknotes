// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../state/viewport_controller.dart';

/// Pure geometric mapping between whiteboard world coordinates and minimap
/// local canvas pixels, shared identically by painter and pointer hit-testing.
final class WhiteboardMinimapTransform {
  const WhiteboardMinimapTransform({
    required this.worldFrame,
    required this.mapScale,
    required this.offsetX,
    required this.offsetY,
  });

  static const double minWorldSpanW = 1200.0;
  static const double minWorldSpanH = 800.0;

  final Rect worldFrame;
  final double mapScale;
  final double offsetX;
  final double offsetY;

  static WhiteboardMinimapTransform? compute({
    required Size canvasSize,
    required EdgeInsets padding,
    required Rect2D? contentBounds,
    required ViewportController viewport,
  }) {
    final innerW = canvasSize.width - padding.horizontal;
    final innerH = canvasSize.height - padding.vertical;
    if (innerW <= 1.0 || innerH <= 1.0) return null;

    var frame = viewport.visibleWorldRect;
    if (!frame.isFinite || frame.isEmpty) {
      frame = const Rect.fromLTWH(-600, -400, 1200, 800);
    }

    if (contentBounds != null && !contentBounds.isEmpty) {
      final contentRect = Rect.fromLTRB(
        contentBounds.left,
        contentBounds.top,
        contentBounds.right,
        contentBounds.bottom,
      );
      if (contentRect.isFinite) {
        frame = frame.expandToInclude(contentRect);
      }
    }

    final cx = frame.center.dx;
    final cy = frame.center.dy;
    final spanW = math.max(frame.width, minWorldSpanW);
    final spanH = math.max(frame.height, minWorldSpanH);
    final margin = math.max(120.0, math.max(spanW, spanH) * 0.14);
    final paddedFrame = Rect.fromCenter(
      center: Offset(cx, cy),
      width: spanW + margin * 2.0,
      height: spanH + margin * 2.0,
    );

    final mapScale = math.min(
      innerW / paddedFrame.width,
      innerH / paddedFrame.height,
    );
    if (!mapScale.isFinite || mapScale <= 0.0) return null;

    final drawnW = paddedFrame.width * mapScale;
    final drawnH = paddedFrame.height * mapScale;
    final offsetX =
        padding.left + (innerW - drawnW) * 0.5 - paddedFrame.left * mapScale;
    final offsetY =
        padding.top + (innerH - drawnH) * 0.5 - paddedFrame.top * mapScale;

    return WhiteboardMinimapTransform(
      worldFrame: paddedFrame,
      mapScale: mapScale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
  }

  Offset worldToLocal(Offset worldPoint) => Offset(
    worldPoint.dx * mapScale + offsetX,
    worldPoint.dy * mapScale + offsetY,
  );

  Rect worldRectToLocal(Rect worldRect) => Rect.fromLTRB(
    worldRect.left * mapScale + offsetX,
    worldRect.top * mapScale + offsetY,
    worldRect.right * mapScale + offsetX,
    worldRect.bottom * mapScale + offsetY,
  );

  Offset localToWorld(Offset localPoint) => Offset(
    (localPoint.dx - offsetX) / mapScale,
    (localPoint.dy - offsetY) / mapScale,
  );
}
