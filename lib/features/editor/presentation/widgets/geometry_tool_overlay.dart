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
import 'geometry_tool_popover.dart';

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
    this.zoomListenable,
    this.onClaimPointer,
  });

  final GeometryToolController controller;
  final double pageWidth;
  final double pageHeight;
  final bool isDarkBackground;
  final bool interactive;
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

    final maxLeft = math.max(4.0, widget.pageWidth - _miniBarWidth - 4.0);
    final maxTop = math.max(4.0, widget.pageHeight - _miniBarHeight - 4.0);

    final left = ((minX + maxX) * 0.5 - _miniBarWidth * 0.5)
        .clamp(4.0, maxLeft)
        .toDouble();

    final belowTop = maxY + 12.0;
    final aboveTop = minY - _miniBarHeight - 12.0;
    final handleIsBelow = rotateHandlePos.dy > maxY - 4.0;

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
              formatCm: formatCm,
              formatDeg: formatDeg,
            ),
          ),
        ),
      ),
    );

    return SizedBox(
      key: const Key('geometry_tool_overlay'),
      width: widget.pageWidth,
      height: widget.pageHeight,
      child: ValueListenableBuilder<GeometryToolState>(
        valueListenable: widget.controller.stateListenable,
        child: visualLayer,
        builder: (context, state, cachedVisualLayer) {
          return Stack(
            clipBehavior: Clip.none,
            children: [
              cachedVisualLayer!,
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !widget.interactive,
                  child: _buildInteractiveControls(context, state, l10n),
                ),
              ),
            ],
          );
        },
      ),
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

      return Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. Exact interior body hit-region (inset by 5 pt so outer snap
          // edges pass pointer events straight through to the ink canvas).
          Positioned.fill(
            child: _GeometryBodyHitRegion(
              state: state,
              insetPt: _bodyHitInsetPt,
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
              child: _GeometryMiniBar(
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
        ],
      );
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

class _GeometryMiniBar extends StatelessWidget {
  const _GeometryMiniBar({
    required this.activeType,
    required this.l10n,
    required this.onSelectType,
    required this.onRotate45,
    required this.onRotate90,
    required this.onHide,
  });

  final GeometryToolType activeType;
  final AppLocalizations? l10n;
  final ValueChanged<GeometryToolType> onSelectType;
  final VoidCallback onRotate45;
  final VoidCallback onRotate90;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF161C27).withValues(alpha: 0.96),
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.40),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MiniTypeButton(
              key: const Key('geometry_type_ruler'),
              type: GeometryToolType.ruler,
              tooltip: l10n?.geometryToolRuler ?? 'Ruler',
              selected: activeType == GeometryToolType.ruler,
              onTap: () => onSelectType(GeometryToolType.ruler),
            ),
            _MiniTypeButton(
              key: const Key('geometry_type_setSquare45'),
              type: GeometryToolType.setSquare45,
              tooltip: l10n?.geometryToolSetSquare45 ?? '45° Square',
              selected: activeType == GeometryToolType.setSquare45,
              onTap: () => onSelectType(GeometryToolType.setSquare45),
            ),
            _MiniTypeButton(
              key: const Key('geometry_type_setSquare3060'),
              type: GeometryToolType.setSquare3060,
              tooltip: l10n?.geometryToolSetSquare3060 ?? '30°/60° Square',
              selected: activeType == GeometryToolType.setSquare3060,
              onTap: () => onSelectType(GeometryToolType.setSquare3060),
            ),
            _MiniTypeButton(
              key: const Key('geometry_type_protractor'),
              type: GeometryToolType.protractor,
              tooltip: l10n?.geometryToolProtractor ?? 'Protractor',
              selected: activeType == GeometryToolType.protractor,
              onTap: () => onSelectType(GeometryToolType.protractor),
            ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: const Color(0xFF334155),
            ),
            _MiniTextButton(
              key: const Key('geometry_rotate_45_button'),
              label: l10n?.geometryToolRotate45 ?? '+45°',
              tooltip: l10n?.geometryToolRotate45Tooltip ?? 'Rotate +45°',
              onTap: onRotate45,
            ),
            const SizedBox(width: 2),
            _MiniTextButton(
              key: const Key('geometry_rotate_90_button'),
              label: l10n?.geometryToolRotate90 ?? '+90°',
              tooltip: l10n?.geometryToolRotate90Tooltip ?? 'Rotate +90°',
              onTap: onRotate90,
            ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: const Color(0xFF334155),
            ),
            Tooltip(
              message:
                  l10n?.geometryToolHideTooltip ?? 'Hide geometry tool (R)',
              child: InkWell(
                key: const Key('geometry_close_button'),
                onTap: onHide,
                borderRadius: BorderRadius.circular(6),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: Color(0xFFFCA5A5),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniTypeButton extends StatelessWidget {
  const _MiniTypeButton({
    super.key,
    required this.type,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final GeometryToolType type;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF2563EB).withValues(alpha: 0.38)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: selected
                ? Border.all(color: const Color(0xFF60A5FA), width: 1.0)
                : null,
          ),
          child: GeometryToolGlyph(
            type: type,
            size: 15,
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}

class _MiniTextButton extends StatelessWidget {
  const _MiniTextButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFFE2E8F0),
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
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
    required super.child,
  });

  final GeometryToolState state;
  final double insetPt;

  @override
  _RenderGeometryBodyHitRegion createRenderObject(BuildContext context) =>
      _RenderGeometryBodyHitRegion(state: state, insetPt: insetPt);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGeometryBodyHitRegion renderObject,
  ) {
    renderObject
      ..state = state
      ..insetPt = insetPt;
  }
}

class _RenderGeometryBodyHitRegion extends RenderProxyBox {
  _RenderGeometryBodyHitRegion({required this.state, required this.insetPt});

  GeometryToolState state;
  double insetPt;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    if (!RulerEngine.hitTestBody(
      Vec2(position.dx, position.dy),
      state,
      insetPt: insetPt,
    )) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}
