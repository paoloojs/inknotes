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
  })  : _start = startPos,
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
    final left = math.min(start.x, pagePos.x);
    final top = math.min(start.y, pagePos.y);
    final w = math.max(8.0, (pagePos.x - start.x).abs());
    final h = math.max(8.0, (pagePos.y - start.y).abs());
    _preview = preview.copyWithRect(
      x: left,
      y: top,
      width: w,
      height: h,
    );
    host.notifyActiveLayer();
  }

  @override
  void end(PointerSample sample) {
    final created = _preview;
    _start = null;
    _preview = null;
    host.notifyActiveLayer();

    if (created != null && (created.width >= 12.0 || created.height >= 12.0)) {
      host.pageObjects.onShapeCreated?.call(created);
    } else if (created != null) {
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
