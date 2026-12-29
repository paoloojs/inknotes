// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/viewport_controller.dart';

/// Routing policy for an active canvas gesture across paginated page borders.
enum CrossPageToolPolicy {
  /// Pen / Highlighter: clip cleanly at exit border, suspend in gap, start a
  /// fresh stroke on entry border of the next page.
  handoffStroke,

  /// Whole-Stroke / Precision Eraser (including inverted stylus and barrel
  /// side-button eraser): commit cleanly on exit without triggering
  /// `eraserAutoDeselect`, suspend in gap, resume erasing on the next page.
  handoffEraser,

  /// Laser pointer: finish trail cleanly at exit border (allowing natural
  /// fade), suspend in gap, and seamlessly continue trail on the next page.
  handoffLaser,

  /// Single-page anchored tools (Shape creation, freehand/rect Lasso drawing):
  /// remain anchored on the `PointerDown` page with coordinates clamped inside
  /// `[0..pageW, 0..pageH]`.
  clampSinglePage,

  /// Unbounded or self-managed tools (Whiteboard, SpaceCut, Lasso selection
  /// drag/resize/rotate including Cross-Page Lasso Transfer).
  passthrough,
}

/// Parametric Liang-Barsky clip interval for segment `a -> b` against a page's
/// `[0..width] x [0..height]` bounds.
final class PageBorderClipResult {
  const PageBorderClipResult({
    required this.tEnter,
    required this.tExit,
    required this.enterPoint,
    required this.exitPoint,
  });

  final double tEnter;
  final double tExit;
  final Vec2 enterPoint;
  final Vec2 exitPoint;
}

/// Immutable pointer kinematics snapshot in surface space for border
/// intersection interpolation across page boundaries.
final class PointerKinematicsSnapshot {
  const PointerKinematicsSnapshot({
    required this.surfacePos,
    required this.pressure,
    required this.tiltX,
    required this.tiltY,
    required this.timestampMicros,
    required this.rawPressure,
    required this.pressureMin,
    required this.pressureMax,
  });

  factory PointerKinematicsSnapshot.fromEvent(
    PointerEvent event, {
    required Offset surfacePos,
    required double normalizedPressure,
  }) => PointerKinematicsSnapshot(
    surfacePos: surfacePos.isFinite ? surfacePos : Offset.zero,
    pressure: normalizedPressure.isFinite
        ? normalizedPressure.clamp(0.05, 1.0)
        : 0.5,
    tiltX: event.tilt.isFinite ? event.tilt : 0.0,
    tiltY: event.orientation.isFinite ? event.orientation : 0.0,
    timestampMicros: event.timeStamp.inMicroseconds,
    rawPressure: event.pressure.isFinite ? event.pressure : null,
    pressureMin: event.pressureMin.isFinite ? event.pressureMin : 0.0,
    pressureMax: event.pressureMax.isFinite ? event.pressureMax : 1.0,
  );

  final Offset surfacePos;
  final double pressure;
  final double tiltX;
  final double tiltY;
  final int timestampMicros;
  final double? rawPressure;
  final double pressureMin;
  final double pressureMax;

  /// Linearly interpolates between `this` and [next] at parameter [t] in `[0, 1]`.
  PointerKinematicsSnapshot lerpTo(PointerKinematicsSnapshot next, double t) {
    final c = t.clamp(0.0, 1.0).toDouble();
    final double? raw;
    if (rawPressure != null && next.rawPressure != null) {
      raw = rawPressure! + (next.rawPressure! - rawPressure!) * c;
    } else {
      raw = next.rawPressure ?? rawPressure;
    }
    return PointerKinematicsSnapshot(
      surfacePos: Offset.lerp(surfacePos, next.surfacePos, c)!,
      pressure: pressure + (next.pressure - pressure) * c,
      tiltX: tiltX + (next.tiltX - tiltX) * c,
      tiltY: tiltY + (next.tiltY - tiltY) * c,
      timestampMicros:
          timestampMicros +
          ((next.timestampMicros - timestampMicros) * c).round(),
      rawPressure: raw,
      pressureMin: next.pressureMin,
      pressureMax: next.pressureMax,
    );
  }
}

/// Pure geometric helpers for closed page-bounds hit-testing, coordinate
/// clamping, and Liang-Barsky border intersection.
abstract final class CrossPageBorderGeometry {
  /// Resolves the initial [CrossPageToolPolicy] for a gesture.
  static CrossPageToolPolicy resolvePolicy({
    required EditorToolState toolState,
    required bool forceEraser,
    required bool isWhiteboard,
  }) {
    if (isWhiteboard) return CrossPageToolPolicy.passthrough;
    if (forceEraser || toolState.activeMode == EditorActiveMode.strokeEraser) {
      return CrossPageToolPolicy.handoffEraser;
    }
    if (toolState.isPenActive ||
        toolState.activeMode == EditorActiveMode.highlighter) {
      return CrossPageToolPolicy.handoffStroke;
    }
    if (toolState.activeMode == EditorActiveMode.laser) {
      return CrossPageToolPolicy.handoffLaser;
    }
    if (toolState.activeMode == EditorActiveMode.shape ||
        toolState.activeMode == EditorActiveMode.lasso) {
      return CrossPageToolPolicy.clampSinglePage;
    }
    return CrossPageToolPolicy.passthrough;
  }

  /// Returns `true` if [pos] lies inside the closed rectangle
  /// `[0..width] x [0..height]`.
  static bool isInsidePage(Vec2 pos, double width, double height) =>
      pos.x >= 0.0 && pos.x <= width && pos.y >= 0.0 && pos.y <= height;

  /// Clamps [pos] into the closed rectangle `[0..width] x [0..height]`.
  static Vec2 clampToPage(Vec2 pos, double width, double height) => Vec2(
    pos.x.clamp(0.0, width).toDouble(),
    pos.y.clamp(0.0, height).toDouble(),
  );

  /// Closed-interval rectangle containment (`left <= x <= right` and
  /// `top <= y <= bottom`), avoiding Flutter's half-open `Rect.contains` edge
  /// drop at `right`/`bottom`.
  static bool containsClosed(Rect rect, Offset pos) =>
      pos.dx >= rect.left &&
      pos.dx <= rect.right &&
      pos.dy >= rect.top &&
      pos.dy <= rect.bottom;

  /// Resolves the exact [PageSlot] containing [surfacePos] with zero edge slop
  /// on paginated surfaces (or returns the single slot on infinite whiteboards).
  static PageSlot? findStrictSlot(
    List<PageSlot> slots,
    Offset surfacePos, {
    required bool isWhiteboard,
  }) {
    if (slots.isEmpty) return null;
    if (isWhiteboard) return slots.first;
    for (final slot in slots) {
      if (containsClosed(slot.rect, surfacePos)) return slot;
    }
    return null;
  }

  /// Clips segment [a] -> [b] against the closed page rectangle
  /// `[0..width] x [0..height]` using the Liang-Barsky algorithm.
  ///
  /// Returns `null` when the segment never intersects the page bounds.
  static PageBorderClipResult? clipSegmentToPageBounds({
    required Vec2 a,
    required Vec2 b,
    required double width,
    required double height,
  }) {
    if (width < 0.0 || height < 0.0) return null;
    final dx = b.x - a.x;
    final dy = b.y - a.y;

    var t0 = 0.0;
    var t1 = 1.0;

    bool clipEdge(double p, double q) {
      if (p == 0.0) return q >= 0.0;
      final r = q / p;
      if (p < 0.0) {
        if (r > t1) return false;
        if (r > t0) t0 = r;
      } else {
        if (r < t0) return false;
        if (r < t1) t1 = r;
      }
      return true;
    }

    if (!clipEdge(-dx, a.x)) return null;
    if (!clipEdge(dx, width - a.x)) return null;
    if (!clipEdge(-dy, a.y)) return null;
    if (!clipEdge(dy, height - a.y)) return null;

    final enter = clampToPage(
      Vec2(a.x + t0 * dx, a.y + t0 * dy),
      width,
      height,
    );
    final exit = clampToPage(Vec2(a.x + t1 * dx, a.y + t1 * dy), width, height);
    return PageBorderClipResult(
      tEnter: t0,
      tExit: t1,
      enterPoint: enter,
      exitPoint: exit,
    );
  }
}

/// Concise `CanvasController` pointer forwarding helpers for [PageSlot].
extension CrossPageSlotPointerDispatch on PageSlot {
  void startCanvasPointer(
    int pointerId,
    Vec2 pagePos,
    PointerKinematicsSnapshot s,
    EditorToolState toolState, {
    required bool forceEraser,
    required bool hasHardwarePressure,
    required double zoom,
    required PointerDeviceKind kind,
  }) => page.canvasController.startPointer(
    pointerId: pointerId,
    pagePos: pagePos,
    pressure: s.pressure,
    hasHardwarePressure: hasHardwarePressure,
    tiltX: s.tiltX,
    tiltY: s.tiltY,
    timestampMicros: s.timestampMicros,
    kind: kind,
    toolState: toolState,
    forceEraser: forceEraser,
    zoom: zoom,
    rawPressure: s.rawPressure,
    pressureMin: s.pressureMin,
    pressureMax: s.pressureMax,
  );

  void updateCanvasPointer(
    int pointerId,
    Vec2 pagePos,
    PointerKinematicsSnapshot s, {
    required PointerDeviceKind kind,
  }) => page.canvasController.updatePointer(
    pointerId: pointerId,
    pagePos: pagePos,
    pressure: s.pressure,
    tiltX: s.tiltX,
    tiltY: s.tiltY,
    timestampMicros: s.timestampMicros,
    kind: kind,
    rawPressure: s.rawPressure,
    pressureMin: s.pressureMin,
    pressureMax: s.pressureMax,
  );

  void endCanvasPointer(
    int pointerId,
    Vec2 pagePos,
    PointerKinematicsSnapshot s,
  ) => page.canvasController.endPointer(
    pointerId: pointerId,
    pagePos: pagePos,
    pressure: s.pressure,
    tiltX: s.tiltX,
    tiltY: s.tiltY,
    timestampMicros: s.timestampMicros,
  );
}
