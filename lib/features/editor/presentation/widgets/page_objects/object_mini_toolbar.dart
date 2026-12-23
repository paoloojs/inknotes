// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/page_objects.dart';

/// Floating contextual mini-toolbar displayed near a selected [PageObject]
/// (text boxes, sticky notes, images, equations, and study tapes) for
/// formatting, lock, and delete actions.
class ObjectMiniToolbar extends StatelessWidget {
  const ObjectMiniToolbar({
    super.key,
    required this.object,
    required this.onUpdate,
    required this.onDelete,
    this.onClaimPointer,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveAsElement,
  });

  final PageObject object;
  final ValueChanged<PageObject> onUpdate;
  final VoidCallback onDelete;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback? onEditEquation;
  final VoidCallback? onFollowInternalLink;
  final VoidCallback? onEditInternalLink;
  final VoidCallback? onSaveAsElement;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = object;

    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Material(
        color: const Color(0xFF161C27).withValues(alpha: 0.96),
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0xFF2B3548)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (obj.isLocked) ...[
                _MiniBtn(
                  key: ValueKey('object_lock_btn_${obj.id}'),
                  icon: Icons.lock_open_rounded,
                  tooltip: l10n.objectUnlock,
                  color: const Color(0xFFF59E0B),
                  onClaimPointer: onClaimPointer,
                  onTap: () => onUpdate(obj.copyWithLocked(false)),
                ),
              ] else ...[
                if (obj is TextPageObject) ...[
                  _MiniBtn(
                    icon: Icons.remove_rounded,
                    tooltip: l10n.objectFontDecrease,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(
                      obj.copyWith(
                        fontSize: (obj.fontSize - 2).clamp(10.0, 48.0),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(
                      '${obj.fontSize.round()}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  _MiniBtn(
                    icon: Icons.add_rounded,
                    tooltip: l10n.objectFontIncrease,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(
                      obj.copyWith(
                        fontSize: (obj.fontSize + 2).clamp(10.0, 48.0),
                      ),
                    ),
                  ),
                  _MiniBtn(
                    icon: Icons.format_bold_rounded,
                    tooltip: l10n.objectBold,
                    active: obj.isBold,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(obj.copyWith(isBold: !obj.isBold)),
                  ),
                  _MiniBtn(
                    icon: Icons.format_italic_rounded,
                    tooltip: l10n.objectItalic,
                    active: obj.isItalic,
                    onClaimPointer: onClaimPointer,
                    onTap: () =>
                        onUpdate(obj.copyWith(isItalic: !obj.isItalic)),
                  ),
                  _MiniBtn(
                    icon: Icons.format_align_left_rounded,
                    tooltip: l10n.objectAlignLeft,
                    active: obj.align == TextObjectAlign.left,
                    onClaimPointer: onClaimPointer,
                    onTap: () =>
                        onUpdate(obj.copyWith(align: TextObjectAlign.left)),
                  ),
                  _MiniBtn(
                    icon: Icons.format_align_center_rounded,
                    tooltip: l10n.objectAlignCenter,
                    active: obj.align == TextObjectAlign.center,
                    onClaimPointer: onClaimPointer,
                    onTap: () =>
                        onUpdate(obj.copyWith(align: TextObjectAlign.center)),
                  ),
                  _MiniBtn(
                    icon: Icons.format_align_right_rounded,
                    tooltip: l10n.objectAlignRight,
                    active: obj.align == TextObjectAlign.right,
                    onClaimPointer: onClaimPointer,
                    onTap: () =>
                        onUpdate(obj.copyWith(align: TextObjectAlign.right)),
                  ),
                ],
                if (obj is StickyNotePageObject) ...[
                  for (final c in StickyNoteColor.values)
                    Tooltip(
                      message: localizedStickyNoteColorLabel(l10n, c),
                      child: _MiniColorSwatch(
                        color: Color(c.fillArgb),
                        selected: obj.noteColor == c,
                        onClaimPointer: onClaimPointer,
                        onTap: () => onUpdate(obj.copyWith(noteColor: c)),
                      ),
                    ),
                  _MiniBtn(
                    icon: Icons.remove_rounded,
                    tooltip: l10n.objectFontMinus,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(
                      obj.copyWith(
                        fontSize: (obj.fontSize - 1).clamp(10.0, 28.0),
                      ),
                    ),
                  ),
                  _MiniBtn(
                    icon: Icons.add_rounded,
                    tooltip: l10n.objectFontPlus,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(
                      obj.copyWith(
                        fontSize: (obj.fontSize + 1).clamp(10.0, 28.0),
                      ),
                    ),
                  ),
                ],
                if (obj is EquationPageObject) ...[
                  _MiniBtn(
                    key: ValueKey('object_edit_equation_btn_${obj.id}'),
                    icon: Icons.functions_rounded,
                    tooltip: l10n.objectEditEquation,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onEditEquation?.call(),
                  ),
                  _MiniBtn(
                    icon: Icons.remove_rounded,
                    tooltip: l10n.objectFontDecrease,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(
                      obj.copyWith(
                        fontSizePt: (obj.fontSizePt - 2).clamp(12.0, 64.0),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(
                      '${obj.fontSizePt.round()}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  _MiniBtn(
                    icon: Icons.add_rounded,
                    tooltip: l10n.objectFontIncrease,
                    onClaimPointer: onClaimPointer,
                    onTap: () => onUpdate(
                      obj.copyWith(
                        fontSizePt: (obj.fontSizePt + 2).clamp(12.0, 64.0),
                      ),
                    ),
                  ),
                ],
                if (obj is TapePageObject) ...[
                  _MiniBtn(
                    icon: obj.isRevealed
                        ? Icons.visibility_off_rounded
                        : Icons.visibility_rounded,
                    tooltip: obj.isRevealed
                        ? l10n.studyTapeHideTooltip
                        : l10n.studyTapeRevealTooltip,
                    active: obj.isRevealed,
                    onClaimPointer: onClaimPointer,
                    onTap: () =>
                        onUpdate(obj.copyWith(isRevealed: !obj.isRevealed)),
                  ),
                  for (final colorArgb in TapePageObject.palette)
                    _MiniColorSwatch(
                      color: Color(colorArgb),
                      selected: obj.colorArgb == colorArgb,
                      onClaimPointer: onClaimPointer,
                      onTap: () => onUpdate(obj.copyWith(colorArgb: colorArgb)),
                    ),
                ],
                if (obj is InternalLinkPageObject) ...[
                  if (onFollowInternalLink != null)
                    Semantics(
                      button: true,
                      label: l10n.internalLinkFollowTooltip(
                        obj.label.trim().isEmpty
                            ? l10n.internalLinkDefaultLabel(
                                (obj.targetPageIndex ?? 0) + 1,
                              )
                            : obj.label.trim(),
                      ),
                      child: _MiniBtn(
                        key: ValueKey('object_follow_link_btn_${obj.id}'),
                        icon: Icons.open_in_new_rounded,
                        tooltip: l10n.internalLinkFollowTooltip(
                          obj.label.trim().isEmpty
                              ? l10n.internalLinkDefaultLabel(
                                  (obj.targetPageIndex ?? 0) + 1,
                                )
                              : obj.label.trim(),
                        ),
                        onClaimPointer: onClaimPointer,
                        onTap: onFollowInternalLink!,
                      ),
                    ),
                  if (onEditInternalLink != null)
                    Semantics(
                      button: true,
                      label: l10n.internalLinkEditTitle,
                      child: _MiniBtn(
                        key: ValueKey('object_edit_link_btn_${obj.id}'),
                        icon: Icons.edit_outlined,
                        tooltip: l10n.internalLinkEditTitle,
                        onClaimPointer: onClaimPointer,
                        onTap: onEditInternalLink!,
                      ),
                    ),
                  for (final colorArgb in InternalLinkPageObject.palette)
                    _MiniColorSwatch(
                      color: Color(colorArgb),
                      selected: obj.colorArgb == colorArgb,
                      onClaimPointer: onClaimPointer,
                      onTap: () => onUpdate(obj.copyWith(colorArgb: colorArgb)),
                    ),
                ],
                if (onSaveAsElement != null)
                  Semantics(
                    button: true,
                    label: l10n.elementsSaveAction,
                    child: _MiniBtn(
                      key: const Key('object_save_to_elements_button'),
                      icon: Icons.bookmark_add_outlined,
                      tooltip: l10n.elementsSaveAction,
                      onClaimPointer: onClaimPointer,
                      onTap: onSaveAsElement!,
                    ),
                  ),
                _MiniBtn(
                  key: ValueKey('object_lock_btn_${obj.id}'),
                  icon: Icons.lock_outline_rounded,
                  tooltip: l10n.objectLock,
                  onClaimPointer: onClaimPointer,
                  onTap: () => onUpdate(obj.copyWithLocked(true)),
                ),
                _MiniBtn(
                  icon: Icons.delete_outline_rounded,
                  tooltip: l10n.objectDelete,
                  color: const Color(0xFFF87171),
                  onClaimPointer: onClaimPointer,
                  onTap: onDelete,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Stylus-safe tap target backed by raw [Listener] events so Android stylus
/// taps (including `buttons == 0`, barrel-button flicker, or slight tip drift)
/// trigger reliably without [TapGestureRecognizer] rejection or focus theft.
class _StylusTapTarget extends StatefulWidget {
  const _StylusTapTarget({
    required this.onTap,
    required this.builder,
    this.onClaimPointer,
  });

  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;
  final Widget Function(BuildContext context, bool hovered, bool pressed)
  builder;

  @override
  State<_StylusTapTarget> createState() => _StylusTapTargetState();
}

class _StylusTapTargetState extends State<_StylusTapTarget> {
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
    return Semantics(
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
    );
  }
}

class _MiniColorSwatch extends StatelessWidget {
  const _MiniColorSwatch({
    required this.color,
    required this.selected,
    required this.onTap,
    this.onClaimPointer,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    return _StylusTapTarget(
      onClaimPointer: onClaimPointer,
      onTap: onTap,
      builder: (context, hovered, pressed) => SizedBox(
        width: 24,
        height: 28,
        child: Center(
          child: Container(
            width: 16,
            height: 16,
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

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.onClaimPointer,
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: _StylusTapTarget(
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
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 15,
              color: color ?? (active ? Colors.white : const Color(0xFFCBD5E1)),
            ),
          );
        },
      ),
    );
  }
}
