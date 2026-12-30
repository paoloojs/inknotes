// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../rendering/geometry_tool_painter.dart';
import '../../state/tools/geometry_tool_controller.dart';
import 'geometry_tool_mini_bar.dart';

/// Interactive page-space overlay for InkNotes' virtual geometry tools
/// (Ruler, 45° Set Square, 30°/60° Set Square, Protractor).
///
/// Mounted conditionally by [PageCanvasView] only when
/// [GeometryToolController.visibleListenable] is `true` (zero overhead when
/// hidden). Uses [ValueListenableBuilder] and a custom [CustomPainter] so
/// dragging and rotating trigger zero `setState()` calls.
class GeometryToolOverlay extends StatefulWidget {
  const GeometryToolOverlay({
    super.key,
    required this.controller,
    required this.pageWidth,
    required this.pageHeight,
    required this.isDarkBackground,
    this.interactive = true,
    this.unbounded = false,
    this.zoomListenable,
    this.onClaimPointer,
  });

  final GeometryToolController controller;
  final double pageWidth;
  final double pageHeight;
  final bool isDarkBackground;
  final bool interactive;
  final bool unbounded;
  final ValueListenable<double>? zoomListenable;
  final ValueChanged<int>? onClaimPointer;

  @override
  State<GeometryToolOverlay> createState() => _GeometryToolOverlayState();
}

class _GeometryToolOverlayState extends State<GeometryToolOverlay> {
  static const double _bodyHitInsetPt = 5.0;
  static const double _miniBarWidth = 248.0;
  static const double _miniBarHeight = 34.0;

  double? _rotateStartOffset;
  Vec2? _rotatePivot;

  double get _currentZoom =>
      (widget.zoomListenable?.value ?? 1.0).clamp(0.35, 5.0);

  Offset? _globalToPage(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(globalPosition);
  }

  void _onRotateStart(DragStartDetails details) {
    final local = _globalToPage(details.globalPosition);
    if (local == null) return;
    final state = widget.controller.state;
    final pointerAngle = math.atan2(
      local.dy - state.center.y,
      local.dx - state.center.x,
    );
    _rotatePivot = state.center;
    _rotateStartOffset = pointerAngle - state.angleRad;
  }

  void _onRotateUpdate(DragUpdateDetails details) {
    final startOffset = _rotateStartOffset;
    if (startOffset == null) return;
    final local = _globalToPage(details.globalPosition);
    if (local == null) return;
    final pivot = _rotatePivot ?? widget.controller.state.center;
    final pointerAngle = math.atan2(local.dy - pivot.y, local.dx - pivot.x);
    widget.controller.setAngleRad(
      pointerAngle - startOffset,
      snapToCardinals: true,
    );
  }

  void _onRotateEnd() {
    _rotateStartOffset = null;
    _rotatePivot = null;
  }

  Offset _rotateHandleCenter(GeometryToolState state, double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    final stemOffset = (22.0 / safeZoom).clamp(12.0, 44.0);
    final Vec2 localPos;
    switch (state.type) {
      case GeometryToolType.ruler:
        localPos = Vec2(state.lengthPt * 0.5 + stemOffset, 0.0);
      case GeometryToolType.setSquare45:
        final leg = RulerEngine.setSquare45LegPt(state);
        localPos = Vec2(-leg / 3.0, -2.0 * leg / 3.0 - stemOffset);
      case GeometryToolType.setSquare3060:
        final (:shortLeg, :longLeg) = RulerEngine.setSquare3060LegsPt(state);
        localPos = Vec2(-longLeg / 3.0, -2.0 * shortLeg / 3.0 - stemOffset);
      case GeometryToolType.protractor:
        localPos = Vec2(0.0, -state.radiusPt - stemOffset);
    }
    final pagePt = RulerEngine.localToPage(localPos, state);
    if (widget.unbounded) {
      return Offset(
        pagePt.x.isFinite ? pagePt.x : state.center.x,
        pagePt.y.isFinite ? pagePt.y : state.center.y,
      );
    }
    const margin = 14.0;
    return Offset(
      pagePt.x
          .clamp(margin, math.max(margin, widget.pageWidth - margin))
          .toDouble(),
      pagePt.y
          .clamp(margin, math.max(margin, widget.pageHeight - margin))
          .toDouble(),
    );
  }

  Offset _miniBarOrigin(GeometryToolState state, Offset rotateHandlePos) {
    final poly = RulerEngine.bodyPolygonPage(state);
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final p in poly) {
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
    }
    if (!minX.isFinite) {
      minX = state.center.x;
      maxX = state.center.x;
      minY = state.center.y;
      maxY = state.center.y;
    }

    final belowTop = maxY + 12.0;
    final aboveTop = minY - _miniBarHeight - 12.0;
    final handleIsBelow = rotateHandlePos.dy > maxY - 4.0;

    if (widget.unbounded) {
      final left = (minX + maxX) * 0.5 - _miniBarWidth * 0.5;
      final top = handleIsBelow ? aboveTop : belowTop;
      return Offset(left.isFinite ? left : 0.0, top.isFinite ? top : 0.0);
    }

    final maxLeft = math.max(4.0, widget.pageWidth - _miniBarWidth - 4.0);
    final maxTop = math.max(4.0, widget.pageHeight - _miniBarHeight - 4.0);

    final left = ((minX + maxX) * 0.5 - _miniBarWidth * 0.5)
        .clamp(4.0, maxLeft)
        .toDouble();

    final double top;
    if (handleIsBelow) {
      top = aboveTop >= 4.0 ? aboveTop : belowTop.clamp(4.0, maxTop).toDouble();
    } else {
      top = belowTop <= maxTop
          ? belowTop
          : aboveTop.clamp(4.0, maxTop).toDouble();
    }

    return Offset(left, top);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final formatCm = l10n?.geometryReadoutCm ?? (String v) => '$v cm';
    final formatDeg = l10n?.geometryReadoutDeg ?? (String v) => '$v°';

    final visualLayer = Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: GeometryToolPainter(
              controller: widget.controller,
              isDarkBackground: widget.isDarkBackground,
              readZoom: () => _currentZoom,
              zoomListenable: widget.zoomListenable,
              unbounded: widget.unbounded,
              formatCm: formatCm,
              formatDeg: formatDeg,
            ),
          ),
        ),
      ),
    );

    final content = ValueListenableBuilder<GeometryToolState>(
      valueListenable: widget.controller.stateListenable,
      child: visualLayer,
      builder: (context, state, cachedVisualLayer) {
        final children = <Widget>[
          cachedVisualLayer!,
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !widget.interactive,
              child: _buildInteractiveControls(context, state, l10n),
            ),
          ),
        ];
        return widget.unbounded
            ? _UnboundedGeometryStack(
                clipBehavior: Clip.none,
                children: children,
              )
            : Stack(clipBehavior: Clip.none, children: children);
      },
    );

    if (widget.unbounded) {
      return _UnboundedGeometryProxy(
        key: const Key('geometry_tool_overlay'),
        child: content,
      );
    }

    return SizedBox(
      key: const Key('geometry_tool_overlay'),
      width: widget.pageWidth,
      height: widget.pageHeight,
      child: content,
    );
  }

  Widget _buildInteractiveControls(
    BuildContext context,
    GeometryToolState state,
    AppLocalizations? l10n,
  ) {
    final zoomListenable = widget.zoomListenable;
    Widget buildHandles(double zoom) {
      final safeZoom = zoom.clamp(0.35, 5.0);
      final handleCenter = _rotateHandleCenter(state, safeZoom);
      final handleHit = (34.0 / safeZoom).clamp(24.0, 64.0);
      final handleVisual = (22.0 / safeZoom).clamp(16.0, 38.0);
      final handleBorder = (1.8 / safeZoom).clamp(1.0, 3.2);
      final miniBarPos = _miniBarOrigin(state, handleCenter);

      final handleChildren = <Widget>[
        // 1. Exact interior body hit-region (inset by 5 pt so outer snap
        // edges pass pointer events straight through to the ink canvas).
        Positioned.fill(
          child: _GeometryBodyHitRegion(
            state: state,
            insetPt: _bodyHitInsetPt,
            unbounded: widget.unbounded,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (details) => widget.controller.translateBy(
                    Vec2(details.delta.dx, details.delta.dy),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),

        // 2. Dedicated zoom-invariant rotation handle.
        Positioned(
          left: handleCenter.dx - handleHit * 0.5,
          top: handleCenter.dy - handleHit * 0.5,
          width: handleHit,
          height: handleHit,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
            child: Tooltip(
              message:
                  l10n?.geometryToolRotateHandleTooltip ??
                  'Drag to rotate (snaps to 0°/45°/90°)',
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: _onRotateStart,
                  onPanUpdate: _onRotateUpdate,
                  onPanEnd: (_) => _onRotateEnd(),
                  onPanCancel: _onRotateEnd,
                  child: Center(
                    child: Container(
                      key: const Key('geometry_rotate_handle'),
                      width: handleVisual,
                      height: handleVisual,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white,
                          width: handleBorder,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.28),
                            blurRadius: (5.0 / safeZoom).clamp(2.0, 9.0),
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.rotate_right_rounded,
                        size: (handleVisual * 0.62).clamp(10.0, 22.0),
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // 3. Compact floating mini-bar (type switcher, +45°, +90°, Hide).
        Positioned(
          left: miniBarPos.dx,
          top: miniBarPos.dy,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
            child: GeometryToolMiniBar(
              activeType: state.type,
              l10n: l10n,
              onSelectType: (type) =>
                  widget.controller.selectType(type, show: true),
              onRotate45: () => widget.controller.rotateByDegrees(45.0),
              onRotate90: () => widget.controller.rotateByDegrees(90.0),
              onHide: () => widget.controller.setVisible(false),
            ),
          ),
        ),
      ];

      return widget.unbounded
          ? _UnboundedGeometryStack(
              clipBehavior: Clip.none,
              children: handleChildren,
            )
          : Stack(clipBehavior: Clip.none, children: handleChildren);
    }

    if (zoomListenable == null) {
      return buildHandles(1.0);
    }
    return ValueListenableBuilder<double>(
      valueListenable: zoomListenable,
      builder: (context, zoom, _) => buildHandles(zoom),
    );
  }
}

/// Custom hit-test proxy that only accepts pointer hits strictly inside
/// [RulerEngine.hitTestBody] shrunk inward by [insetPt], allowing edge-band
/// strokes to pass cleanly through to the drawing canvas beneath.
class _GeometryBodyHitRegion extends SingleChildRenderObjectWidget {
  const _GeometryBodyHitRegion({
    required this.state,
    required this.insetPt,
    this.unbounded = false,
    required super.child,
  });

  final GeometryToolState state;
  final double insetPt;
  final bool unbounded;

  @override
  _RenderGeometryBodyHitRegion createRenderObject(BuildContext context) =>
      _RenderGeometryBodyHitRegion(
        state: state,
        insetPt: insetPt,
        unbounded: unbounded,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGeometryBodyHitRegion renderObject,
  ) {
    renderObject
      ..state = state
      ..insetPt = insetPt
      ..unbounded = unbounded;
  }
}

class _RenderGeometryBodyHitRegion extends RenderProxyBox {
  _RenderGeometryBodyHitRegion({
    required this.state,
    required this.insetPt,
    required this.unbounded,
  });

  GeometryToolState state;
  double insetPt;
  bool unbounded;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!unbounded && !size.contains(position)) return false;
    if (!RulerEngine.hitTestBody(
      Vec2(position.dx, position.dy),
      state,
      insetPt: insetPt,
    )) {
      return false;
    }
    if (unbounded) {
      if (hitTestChildren(result, position: position)) {
        result.add(BoxHitTestEntry(this, position));
        return true;
      }
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return super.hitTest(result, position: position);
  }
}

class _UnboundedGeometryProxy extends SingleChildRenderObjectWidget {
  const _UnboundedGeometryProxy({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderUnboundedGeometryProxy();
}

class _RenderUnboundedGeometryProxy extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}

class _UnboundedGeometryStack extends Stack {
  const _UnboundedGeometryStack({super.clipBehavior, super.children});

  @override
  RenderStack createRenderObject(BuildContext context) =>
      _RenderUnboundedGeometryStack(
        alignment: alignment,
        textDirection: textDirection ?? Directionality.maybeOf(context),
        fit: fit,
        clipBehavior: clipBehavior,
      );
}

class _RenderUnboundedGeometryStack extends RenderStack {
  _RenderUnboundedGeometryStack({
    super.alignment,
    super.textDirection,
    super.fit,
    super.clipBehavior,
  });

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}
