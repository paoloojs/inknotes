// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../state/zoombox_controller.dart';

enum _ZoomboxOverlayDragKind { move, resize }

/// Interactive page-space overlay showing the magnified [ZoomboxController]
/// target rectangle on the active page.
///
/// Placed inside the page `Stack` in logical page coordinates. Uses
/// [ListenableBuilder] (zero `setState()` during drag/resize) and claims
/// pointers via [onClaimPointer] so moving or resizing the target frame never
/// triggers ink strokes on the underlying canvas.
class ZoomboxOverlay extends StatefulWidget {
  const ZoomboxOverlay({
    super.key,
    required this.controller,
    required this.pageSize,
    this.zoomListenable,
    this.onClaimPointer,
  });

  final ZoomboxController controller;
  final Size pageSize;
  final ValueListenable<double>? zoomListenable;
  final ValueChanged<int>? onClaimPointer;

  @override
  State<ZoomboxOverlay> createState() => _ZoomboxOverlayState();
}

class _ZoomboxOverlayState extends State<ZoomboxOverlay> {
  static const Color _accentColor = Color(0xFF2563EB);

  int? _activePointerId;
  _ZoomboxOverlayDragKind? _dragKind;
  Offset? _lastPagePos;

  Offset? _globalToPage(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(globalPosition);
  }

  void _onHandlePointerDown(
    PointerDownEvent event,
    _ZoomboxOverlayDragKind kind,
  ) {
    widget.onClaimPointer?.call(event.pointer);
    if (_activePointerId != null && _activePointerId != event.pointer) return;
    _activePointerId = event.pointer;
    _dragKind = kind;
    _lastPagePos = _globalToPage(event.position);
  }

  void _onHandlePointerMove(PointerMoveEvent event) {
    if (_activePointerId != event.pointer || _dragKind == null) return;
    final current = _globalToPage(event.position);
    final prev = _lastPagePos;
    if (current == null || prev == null) return;
    final delta = current - prev;
    if (delta == Offset.zero) return;
    _lastPagePos = current;
    switch (_dragKind!) {
      case _ZoomboxOverlayDragKind.move:
        widget.controller.moveTargetBy(delta);
      case _ZoomboxOverlayDragKind.resize:
        widget.controller.resizeTargetBy(delta);
    }
  }

  void _onHandlePointerEnd(int pointerId) {
    if (_activePointerId != pointerId) return;
    _activePointerId = null;
    _dragKind = null;
    _lastPagePos = null;
  }

  Widget _buildEdgeDragStrip({
    required double left,
    required double top,
    required double width,
    required double height,
  }) {
    return Positioned(
      left: left,
      top: top,
      width: math.max(1.0, width),
      height: math.max(1.0, height),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) =>
            _onHandlePointerDown(e, _ZoomboxOverlayDragKind.move),
        onPointerMove: _onHandlePointerMove,
        onPointerUp: (e) => _onHandlePointerEnd(e.pointer),
        onPointerCancel: (e) => _onHandlePointerEnd(e.pointer),
        child: const MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: SizedBox.expand(),
        ),
      ),
    );
  }

  Widget _buildOverlayContent(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    final rect = widget.controller.targetRect;
    final pageW = widget.pageSize.width;
    final pageH = widget.pageSize.height;

    final borderWidth = (2.0 / safeZoom).clamp(1.2, 3.5);
    final edgeHit = (10.0 / safeZoom).clamp(6.0, 14.0);
    final handleSize = (22.0 / safeZoom).clamp(14.0, 32.0);
    final dragHandleW = (handleSize * 1.75).clamp(24.0, 56.0);
    final dragHandleH = handleSize;

    final dragLeft = (rect.left + (rect.width - dragHandleW) * 0.5)
        .clamp(0.0, math.max(0.0, pageW - dragHandleW))
        .toDouble();
    final dragTop = (rect.top - dragHandleH * 0.5)
        .clamp(0.0, math.max(0.0, pageH - dragHandleH))
        .toDouble();

    final resizeLeft = (rect.right - handleSize * 0.5)
        .clamp(0.0, math.max(0.0, pageW - handleSize))
        .toDouble();
    final resizeTop = (rect.bottom - handleSize * 0.5)
        .clamp(0.0, math.max(0.0, pageH - handleSize))
        .toDouble();

    final autoAdvanceWidth = widget.controller.autoAdvanceEnabled
        ? rect.width * widget.controller.autoAdvanceZoneFraction
        : 0.0;

    return SizedBox(
      width: pageW,
      height: pageH,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. Visual target frame (fill + border + optional auto-advance band).
          Positioned(
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
            child: IgnorePointer(
              child: Container(
                key: const Key('zoombox_target_frame'),
                decoration: BoxDecoration(
                  color: _accentColor.withValues(alpha: 0.08),
                  border: Border.all(
                    color: _accentColor.withValues(alpha: 0.85),
                    width: borderWidth,
                  ),
                  borderRadius: BorderRadius.circular(3.0),
                ),
                child: autoAdvanceWidth > 0.5
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          width: autoAdvanceWidth,
                          decoration: BoxDecoration(
                            color: _accentColor.withValues(alpha: 0.14),
                            border: Border(
                              left: BorderSide(
                                color: _accentColor.withValues(alpha: 0.45),
                                width: (1.0 / safeZoom).clamp(0.75, 2.0),
                              ),
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
            ),
          ),

          // 2. Draggable frame borders (move target box without blocking interior ink).
          _buildEdgeDragStrip(
            left: rect.left,
            top: (rect.top - edgeHit * 0.5)
                .clamp(0.0, math.max(0.0, pageH - edgeHit))
                .toDouble(),
            width: rect.width,
            height: edgeHit,
          ),
          _buildEdgeDragStrip(
            left: rect.left,
            top: (rect.bottom - edgeHit * 0.5)
                .clamp(0.0, math.max(0.0, pageH - edgeHit))
                .toDouble(),
            width: rect.width,
            height: edgeHit,
          ),
          _buildEdgeDragStrip(
            left: (rect.left - edgeHit * 0.5)
                .clamp(0.0, math.max(0.0, pageW - edgeHit))
                .toDouble(),
            top: rect.top,
            width: edgeHit,
            height: rect.height,
          ),
          _buildEdgeDragStrip(
            left: (rect.right - edgeHit * 0.5)
                .clamp(0.0, math.max(0.0, pageW - edgeHit))
                .toDouble(),
            top: rect.top,
            width: edgeHit,
            height: rect.height,
          ),

          // 3. Top-center drag handle.
          Positioned(
            left: dragLeft,
            top: dragTop,
            width: dragHandleW,
            height: dragHandleH,
            child: Listener(
              key: const Key('zoombox_overlay_drag_handle'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) =>
                  _onHandlePointerDown(e, _ZoomboxOverlayDragKind.move),
              onPointerMove: _onHandlePointerMove,
              onPointerUp: (e) => _onHandlePointerEnd(e.pointer),
              onPointerCancel: (e) => _onHandlePointerEnd(e.pointer),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _accentColor,
                    borderRadius: BorderRadius.circular(dragHandleH * 0.5),
                    border: Border.all(
                      color: Colors.white,
                      width: (1.5 / safeZoom).clamp(1.0, 2.5),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: (4.0 / safeZoom).clamp(2.0, 8.0),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      Icons.drag_handle_rounded,
                      size: (dragHandleH * 0.68).clamp(10.0, 20.0),
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 4. Bottom-right resize handle.
          Positioned(
            left: resizeLeft,
            top: resizeTop,
            width: handleSize,
            height: handleSize,
            child: Listener(
              key: const Key('zoombox_overlay_resize_handle'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) =>
                  _onHandlePointerDown(e, _ZoomboxOverlayDragKind.resize),
              onPointerMove: _onHandlePointerMove,
              onPointerUp: (e) => _onHandlePointerEnd(e.pointer),
              onPointerCancel: (e) => _onHandlePointerEnd(e.pointer),
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeUpLeftDownRight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _accentColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white,
                      width: (1.5 / safeZoom).clamp(1.0, 2.5),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: (4.0 / safeZoom).clamp(2.0, 8.0),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      Icons.open_in_full_rounded,
                      size: (handleSize * 0.56).clamp(8.0, 16.0),
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (!widget.controller.isEnabled) {
          return const SizedBox.shrink();
        }
        final zoomListenable = widget.zoomListenable;
        if (zoomListenable == null) {
          return _buildOverlayContent(1.0);
        }
        return ValueListenableBuilder<double>(
          valueListenable: zoomListenable,
          builder: (context, zoom, _) => _buildOverlayContent(zoom),
        );
      },
    );
  }
}
