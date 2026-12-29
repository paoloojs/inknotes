// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/zoombox_controller.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'zoombox_overlay_geometry.dart';

enum _ZoomboxOverlayDragKind { move, resize }

/// Interactive page-space overlay showing the magnified [ZoomboxController]
/// target rectangle on the active page.
///
/// Placed inside the page `UnboundedObjectsStack` in logical page coordinates.
/// Uses [ListenableBuilder] (zero `setState()` during drag/resize), provides
/// zoom-invariant `>= 44×44 dp` touch targets for drag (`===`) and resize
/// handles, and claims pointers via [onClaimPointer] before `InputRouter` sees
/// them so moving or resizing never draws ink, increments rejected touches, or
/// pans the underlying page.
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

  static bool _isAllowedPointer(PointerDownEvent event) =>
      event.kind != PointerDeviceKind.mouse ||
      (event.buttons & kPrimaryMouseButton) != 0;

  Offset? _globalToPage(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(globalPosition);
  }

  void _clearDragState() {
    _activePointerId = null;
    _dragKind = null;
    _lastPagePos = null;
  }

  @override
  void didUpdateWidget(covariant ZoomboxOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _clearDragState();
    }
  }

  @override
  void dispose() {
    _clearDragState();
    super.dispose();
  }

  void _onHandlePointerDown(
    PointerDownEvent event,
    _ZoomboxOverlayDragKind kind,
  ) {
    if (!widget.controller.isEnabled || !_isAllowedPointer(event)) return;
    if (_activePointerId != null && _activePointerId != event.pointer) return;
    widget.onClaimPointer?.call(event.pointer);
    _activePointerId = event.pointer;
    _dragKind = kind;
    _lastPagePos = _globalToPage(event.position);
  }

  void _onHandlePointerMove(PointerMoveEvent event) {
    if (!widget.controller.isEnabled) {
      _clearDragState();
      return;
    }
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
    _clearDragState();
  }

  Widget _buildEdgeDragStrip(Rect stripRect) {
    return Positioned.fromRect(
      rect: stripRect,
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
    final safeZoom = ZoomboxOverlayGeometry.safeZoom(zoom);
    final rect = widget.controller.targetRect;
    final pageSize = widget.pageSize;

    final borderWidth = ZoomboxOverlayGeometry.borderWidthForZoom(zoom);
    final dragVisual = ZoomboxOverlayGeometry.dragVisualSizeForZoom(zoom);
    final resizeVisual = ZoomboxOverlayGeometry.resizeVisualSizeForZoom(zoom);
    final dragHitRect = ZoomboxOverlayGeometry.dragHandleHitRect(
      rect,
      pageSize,
      zoom,
    );
    final resizeHitRect = ZoomboxOverlayGeometry.resizeHandleHitRect(
      rect,
      pageSize,
      zoom,
    );
    final edgeStrips = ZoomboxOverlayGeometry.edgeDragRects(rect, zoom);
    final autoAdvanceWidth = widget.controller.autoAdvanceEnabled
        ? rect.width * widget.controller.autoAdvanceZoneFraction
        : 0.0;

    return UnboundedHitTestBox(
      child: SizedBox(
        width: pageSize.width,
        height: pageSize.height,
        child: UnboundedObjectsStack(
          clipBehavior: Clip.none,
          children: [
            // 1. Visual target frame (interior remains 100% transparent to ink).
            Positioned.fromRect(
              rect: rect,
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
            for (final strip in edgeStrips) _buildEdgeDragStrip(strip),

            // 3. Top-center drag pill (`>= 56×44 dp` zoom-invariant hit zone).
            Positioned.fromRect(
              rect: dragHitRect,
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
                  child: Center(
                    child: SizedBox(
                      width: dragVisual.width,
                      height: dragVisual.height,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: _accentColor,
                          borderRadius: BorderRadius.circular(
                            dragVisual.height * 0.5,
                          ),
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
                            size: (dragVisual.height * 0.68).clamp(10.0, 20.0),
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 4. Bottom-right resize knob (`>= 44×44 dp` zoom-invariant hit zone).
            Positioned.fromRect(
              rect: resizeHitRect,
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
                  child: Center(
                    child: SizedBox(
                      width: resizeVisual,
                      height: resizeVisual,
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
                            size: (resizeVisual * 0.56).clamp(8.0, 16.0),
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (!widget.controller.isEnabled) {
          _clearDragState();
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
