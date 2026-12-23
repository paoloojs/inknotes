// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import '../canvas_host.dart';
import 'gesture_session.dart';

/// Ephemeral gesture session for drag-creating a preset [ShapePageObject].
final class ShapeCreateSession implements GestureSession {
  ShapeCreateSession({
    required this.host,
    required Vec2 startPos,
    required EditorToolState toolState,
    String? id,
  }) : _start = startPos,
       _preview = ShapePageObject(
         id: id ?? _uuid.v4(),
         x: startPos.x,
         y: startPos.y,
         width: 2.0,
         height: 2.0,
         shapeKind: toolState.selectedShapeKind,
         strokeColorArgb: toolState.shapeColorArgb,
         strokeWidth: toolState.shapeStrokeWidth,
         fillColorArgb: toolState.shapeFillColorArgb,
         colorFollowsTheme: toolState.shapeColorFollowsTheme,
         lineStyle: toolState.shapeLineStyle,
         cartesianAxesMode: toolState.cartesianAxesMode,
         bracketOrientation: toolState.curlyBracketOrientation,
         polylineClosed: toolState.polylineClosed,
       ) {
    host.notifyActiveLayer();
  }

  static const Uuid _uuid = Uuid();

  final CanvasHost host;
  Vec2? _start;
  ShapePageObject? _preview;

  ShapePageObject? get preview => _preview;

  @override
  void update(PointerSample sample) {
    final start = _start;
    final preview = _preview;
    if (start == null || preview == null) return;

    final pagePos = sample.pagePos;
    if (preview.shapeKind == PresetShapeKind.vector) {
      const pad = 12.0;
      final minX = math.min(start.x, pagePos.x) - pad;
      final minY = math.min(start.y, pagePos.y) - pad;
      final maxX = math.max(start.x, pagePos.x) + pad;
      final maxY = math.max(start.y, pagePos.y) + pad;
      final w = math.max(24.0, maxX - minX);
      final h = math.max(24.0, maxY - minY);
      _preview = preview.copyWith(
        x: minX,
        y: minY,
        width: w,
        height: h,
        vectorStartNorm: Vec2(
          ((start.x - minX) / w).clamp(0.0, 1.0),
          ((start.y - minY) / h).clamp(0.0, 1.0),
        ),
        vectorEndNorm: Vec2(
          ((pagePos.x - minX) / w).clamp(0.0, 1.0),
          ((pagePos.y - minY) / h).clamp(0.0, 1.0),
        ),
      );
      host.notifyActiveLayer();
      return;
    }

    final left = math.min(start.x, pagePos.x);
    final top = math.min(start.y, pagePos.y);
    final w = math.max(8.0, (pagePos.x - start.x).abs());
    final h = math.max(8.0, (pagePos.y - start.y).abs());
    _preview = preview.copyWithRect(x: left, y: top, width: w, height: h);
    host.notifyActiveLayer();
  }

  @override
  void end(PointerSample sample) {
    final start = _start;
    final created = _preview;
    _start = null;
    _preview = null;
    host.notifyActiveLayer();

    if (created == null) return;

    if (created.shapeKind == PresetShapeKind.vector) {
      final dragDist = start != null ? start.distanceTo(sample.pagePos) : 0.0;
      if (dragDist >= 12.0 && start != null) {
        final endPos = sample.pagePos;
        const pad = 12.0;
        final minX = math.min(start.x, endPos.x) - pad;
        final minY = math.min(start.y, endPos.y) - pad;
        final maxX = math.max(start.x, endPos.x) + pad;
        final maxY = math.max(start.y, endPos.y) + pad;
        final w = math.max(24.0, maxX - minX);
        final h = math.max(24.0, maxY - minY);
        host.pageObjects.onShapeCreated?.call(
          created.copyWith(
            x: minX,
            y: minY,
            width: w,
            height: h,
            vectorStartNorm: Vec2(
              ((start.x - minX) / w).clamp(0.0, 1.0),
              ((start.y - minY) / h).clamp(0.0, 1.0),
            ),
            vectorEndNorm: Vec2(
              ((endPos.x - minX) / w).clamp(0.0, 1.0),
              ((endPos.y - minY) / h).clamp(0.0, 1.0),
            ),
          ),
        );
      } else {
        // Single-click tap fallback: spawn a clean default diagonal vector.
        const defaultW = 110.0;
        const defaultH = 90.0;
        final tapX = start?.x ?? created.x;
        final tapY = start?.y ?? created.y;
        host.pageObjects.onShapeCreated?.call(
          created.copyWith(
            x: math.max(8.0, tapX - defaultW * 0.5),
            y: math.max(8.0, tapY - defaultH * 0.5),
            width: defaultW,
            height: defaultH,
            vectorStartNorm: const Vec2(0.08, 0.85),
            vectorEndNorm: const Vec2(0.92, 0.15),
          ),
        );
      }
      return;
    }

    if (created.width >= 12.0 || created.height >= 12.0) {
      host.pageObjects.onShapeCreated?.call(created);
    } else {
      // Single click spawns a neat default-sized shape centered at tap.
      const defaultW = 110.0;
      const defaultH = 90.0;
      host.pageObjects.onShapeCreated?.call(
        created.copyWithRect(
          x: math.max(8.0, created.x - defaultW * 0.5),
          y: math.max(8.0, created.y - defaultH * 0.5),
          width: defaultW,
          height: defaultH,
        ),
      );
    }
  }

  @override
  void cancel() {
    _start = null;
    _preview = null;
  }
}
