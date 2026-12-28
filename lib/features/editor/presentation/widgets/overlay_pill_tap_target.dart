// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'toolbar/toolbar_hover_tooltip.dart';

/// Touch- and stylus-safe interactive wrapper for floating editor HUD pills
/// (e.g. `← Back to page N`, directional `Back to page`).
///
/// Solves three real tablet issues on Android 16 / stylus digitizers:
/// 1. Guarantees a `>= 44×44 dp` opaque hit-test zone centered on the visual
///    pill so finger taps near the pill edges never fall through to the canvas
///    `Listener` and its post-stylus palm cooldown.
/// 2. Fires [onTap] immediately on raw `PointerUp` within [tapSlopPx] for
///    touch, stylus (including Android `buttons == 0` stylus events rejected by
///    `TapGestureRecognizer`), inverted stylus, and primary mouse clicks —
///    avoiding gesture-arena delays while deduplicating against [InkWell.onTap]
///    so keyboard/Semantics activation and Material ripples still work cleanly.
/// 3. Uses [ToolbarHoverTooltip] (`TooltipTriggerMode.longPress` + 550 ms hover
///    delay) instead of a bare `Tooltip` (`waitDuration: Duration.zero`) so
///    stylus hover never spawns instant tooltip interference.
class OverlayPillTapTarget extends StatefulWidget {
  const OverlayPillTapTarget({
    super.key,
    required this.tooltip,
    required this.onTap,
    required this.backgroundColor,
    required this.borderColor,
    required this.shadowColor,
    required this.child,
    this.pillKey,
    this.semanticLabel,
    this.borderRadius = 20.0,
    this.borderWidth = 1.2,
    this.elevation = 6.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.preferTooltipBelow = true,
  });

  static const double minTouchTargetDp = 44.0;
  static const double tapSlopPx = 24.0;

  final String tooltip;
  final VoidCallback onTap;
  final Color backgroundColor;
  final Color borderColor;
  final Color shadowColor;
  final Widget child;
  final Key? pillKey;
  final String? semanticLabel;
  final double borderRadius;
  final double borderWidth;
  final double elevation;
  final EdgeInsetsGeometry padding;
  final bool preferTooltipBelow;

  @override
  State<OverlayPillTapTarget> createState() => _OverlayPillTapTargetState();
}

class _OverlayPillTapTargetState extends State<OverlayPillTapTarget> {
  int? _activePointerId;
  Offset? _downGlobalPos;
  bool _suppressNextInkWellTap = false;

  static bool _isAllowedPointer(PointerDownEvent event) =>
      event.kind != PointerDeviceKind.mouse ||
      (event.buttons & kPrimaryMouseButton) != 0;

  void _handlePointerDown(PointerDownEvent event) {
    if (!_isAllowedPointer(event)) return;
    _suppressNextInkWellTap = false;
    if (_activePointerId != null && _activePointerId != event.pointer) return;
    _activePointerId = event.pointer;
    _downGlobalPos = event.position;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointerId || _downGlobalPos == null) return;
    if ((event.position - _downGlobalPos!).distance >
        OverlayPillTapTarget.tapSlopPx) {
      _activePointerId = null;
      _downGlobalPos = null;
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointerId) return;
    final start = _downGlobalPos;
    _activePointerId = null;
    _downGlobalPos = null;
    if (start != null &&
        (event.position - start).distance > OverlayPillTapTarget.tapSlopPx) {
      return;
    }
    _suppressNextInkWellTap = true;
    scheduleMicrotask(() => _suppressNextInkWellTap = false);
    widget.onTap();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointerId) return;
    _activePointerId = null;
    _downGlobalPos = null;
  }

  void _handleInkWellTap() {
    if (_suppressNextInkWellTap) {
      _suppressNextInkWellTap = false;
      return;
    }
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final pill = Material(
      key: widget.pillKey,
      color: widget.backgroundColor,
      elevation: widget.elevation,
      shadowColor: widget.shadowColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        side: BorderSide(color: widget.borderColor, width: widget.borderWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _handleInkWellTap,
        child: Padding(padding: widget.padding, child: widget.child),
      ),
    );

    final interactive = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: OverlayPillTapTarget.minTouchTargetDp,
          minHeight: OverlayPillTapTarget.minTouchTargetDp,
        ),
        child: Center(widthFactor: 1.0, heightFactor: 1.0, child: pill),
      ),
    );

    final withTooltip = ToolbarHoverTooltip(
      message: widget.tooltip,
      preferBelow: widget.preferTooltipBelow,
      formatShortcuts: false,
      child: interactive,
    );

    final semanticLabel = widget.semanticLabel;
    if (semanticLabel == null) {
      return withTooltip;
    }

    return Semantics(
      container: true,
      button: true,
      enabled: true,
      label: semanticLabel,
      tooltip: widget.tooltip,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: withTooltip,
    );
  }
}
