// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Stylus-safe tap target backed by raw [Listener] events so Android stylus
/// taps (including `buttons == 0`, barrel-button flicker, or slight tip drift)
/// trigger reliably without [TapGestureRecognizer] rejection or focus theft.
class StylusTapTarget extends StatefulWidget {
  const StylusTapTarget({
    super.key,
    required this.onTap,
    required this.builder,
    this.onClaimPointer,
  });

  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;
  final Widget Function(BuildContext context, bool hovered, bool pressed)
  builder;

  @override
  State<StylusTapTarget> createState() => _StylusTapTargetState();
}

class _StylusTapTargetState extends State<StylusTapTarget> {
  static const double _maxTapDriftPx = 28.0;

  int? _activePointerId;
  Offset? _downGlobalPos;
  bool _hovered = false;
  bool _pressed = false;

  void _handlePointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    widget.onClaimPointer?.call(event.pointer);
    _activePointerId = event.pointer;
    _downGlobalPos = event.position;
    if (!_pressed) {
      setState(() => _pressed = true);
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointerId || _downGlobalPos == null) return;
    if ((event.position - _downGlobalPos!).distance > _maxTapDriftPx) {
      _activePointerId = null;
      _downGlobalPos = null;
      if (_pressed) {
        setState(() => _pressed = false);
      }
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointerId) return;
    final start = _downGlobalPos;
    _activePointerId = null;
    _downGlobalPos = null;
    if (_pressed) {
      setState(() => _pressed = false);
    }
    if (start != null && (event.position - start).distance <= _maxTapDriftPx) {
      widget.onTap();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointerId) return;
    _activePointerId = null;
    _downGlobalPos = null;
    if (_pressed) {
      setState(() => _pressed = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Semantics(
        button: true,
        onTap: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            if (!_hovered) setState(() => _hovered = true);
          },
          onExit: (_) {
            if (_hovered) setState(() => _hovered = false);
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: _handlePointerUp,
            onPointerCancel: _handlePointerCancel,
            child: widget.builder(context, _hovered, _pressed),
          ),
        ),
      ),
    );
  }
}

/// Reusable non-focusable dark floating toolbar icon button powered by
/// [StylusTapTarget].
class ObjectMiniIconButton extends StatelessWidget {
  const ObjectMiniIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.onClaimPointer,
    this.active = false,
    this.color,
    this.iconSize = 15.0,
    this.minWidth = 28.0,
    this.minHeight = 28.0,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;
  final bool active;
  final Color? color;
  final double iconSize;
  final double minWidth;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: StylusTapTarget(
        onClaimPointer: onClaimPointer,
        onTap: onTap,
        builder: (context, hovered, pressed) {
          final Color bg;
          if (active) {
            bg = const Color(0xFF2563EB);
          } else if (pressed) {
            bg = Colors.white.withValues(alpha: 0.18);
          } else if (hovered) {
            bg = Colors.white.withValues(alpha: 0.10);
          } else {
            bg = Colors.transparent;
          }
          return Container(
            constraints: BoxConstraints(
              minWidth: minWidth,
              minHeight: minHeight,
            ),
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: iconSize,
              color: color ?? (active ? Colors.white : const Color(0xFFCBD5E1)),
            ),
          );
        },
      ),
    );
  }
}

/// Reusable non-focusable color swatch pill powered by [StylusTapTarget].
class ObjectMiniColorSwatch extends StatelessWidget {
  const ObjectMiniColorSwatch({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
    this.onClaimPointer,
    this.size = 16.0,
    this.hitWidth = 24.0,
    this.hitHeight = 28.0,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;
  final double size;
  final double hitWidth;
  final double hitHeight;

  @override
  Widget build(BuildContext context) {
    return StylusTapTarget(
      onClaimPointer: onClaimPointer,
      onTap: onTap,
      builder: (context, hovered, pressed) => SizedBox(
        width: hitWidth,
        height: hitHeight,
        child: Center(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected || hovered || pressed
                    ? Colors.white
                    : const Color(0xFF64748B),
                width: selected ? 2.0 : 1.0,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact vertical divider used between groups inside floating object bars.
class ObjectToolbarSeparator extends StatelessWidget {
  const ObjectToolbarSeparator({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      color: const Color(0xFF2B3548),
    );
  }
}
