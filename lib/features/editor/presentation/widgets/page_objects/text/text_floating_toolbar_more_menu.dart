// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../stylus_tap_target.dart';
import 'text_floating_toolbar_popovers.dart';

/// Non-focusable `•••` More menu popover for `TextFloatingToolbar` housing
/// clipboard actions, font family selector (`Sans`/`Serif`/`Mono`), indent
/// controls, box style shortcut, internal link insertion, save to elements,
/// set as default style, z-order, lock, duplicate, and delete.
class TextBarMorePopover extends StatelessWidget {
  const TextBarMorePopover({
    super.key,
    required this.textObject,
    required this.effectiveFontFamily,
    required this.onCut,
    required this.onCopy,
    required this.onPaste,
    required this.onPastePlainText,
    required this.onSelectFontFamily,
    required this.onIndentDecrease,
    required this.onIndentIncrease,
    required this.onOpenBoxStyle,
    required this.onSetDefaultStyle,
    required this.onToggleLock,
    required this.onDelete,
    this.onInsertInternalLink,
    this.onSaveAsElement,
    this.onDuplicate,
    this.onBringToFront,
    this.onSendToBack,
    this.onClaimPointer,
    this.maxWidth,
    this.maxHeight,
  });

  final TextPageObject textObject;
  final TextObjectFontFamily effectiveFontFamily;
  final VoidCallback onCut;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPastePlainText;
  final ValueChanged<TextObjectFontFamily> onSelectFontFamily;
  final VoidCallback onIndentDecrease;
  final VoidCallback onIndentIncrease;
  final VoidCallback onOpenBoxStyle;
  final VoidCallback onSetDefaultStyle;
  final VoidCallback onToggleLock;
  final VoidCallback onDelete;
  final VoidCallback? onInsertInternalLink;
  final VoidCallback? onSaveAsElement;
  final VoidCallback? onDuplicate;
  final VoidCallback? onBringToFront;
  final VoidCallback? onSendToBack;
  final ValueChanged<int>? onClaimPointer;
  final double? maxWidth;
  final double? maxHeight;

  Widget _menuActionRow({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    return StylusTapTarget(
      key: key,
      onClaimPointer: onClaimPointer,
      onTap: onTap,
      builder: (context, hovered, pressed) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
        decoration: BoxDecoration(
          color: pressed
              ? Colors.white.withValues(alpha: 0.16)
              : (hovered
                    ? Colors.white.withValues(alpha: 0.09)
                    : Colors.transparent),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color ?? const Color(0xFFCBD5E1)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: color ?? const Color(0xFFE2E8F0),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fontChip({
    required String objectId,
    required TextObjectFontFamily family,
    required String label,
  }) {
    final active = effectiveFontFamily == family;
    return StylusTapTarget(
      key: ValueKey('text_bar_font_${family.name}_$objectId'),
      onClaimPointer: onClaimPointer,
      onTap: () => onSelectFontFamily(family),
      builder: (context, hovered, pressed) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFF2563EB)
              : (pressed
                    ? Colors.white.withValues(alpha: 0.18)
                    : (hovered
                          ? Colors.white.withValues(alpha: 0.10)
                          : const Color(0xFF0F172A))),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: active ? const Color(0xFF60A5FA) : const Color(0xFF334155),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? Colors.white : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final id = textObject.id;

    final effectiveW = math.min(
      288.0,
      math.max(
        160.0,
        (maxWidth ?? MediaQuery.sizeOf(context).width - 20.0) - 16,
      ),
    );
    final effectiveH = math.min(340.0, math.max(100.0, maxHeight ?? 340.0));

    return TextBarSubPillContainer(
      key: ValueKey('text_bar_more_popover_$id'),
      onClaimPointer: onClaimPointer,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: effectiveW,
          maxHeight: effectiveH,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Clipboard compact icon strip
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ObjectMiniIconButton(
                      key: ValueKey('text_bar_more_cut_$id'),
                      icon: Icons.content_cut_rounded,
                      tooltip: l10n.lassoActionCut,
                      onClaimPointer: onClaimPointer,
                      onTap: onCut,
                    ),
                    ObjectMiniIconButton(
                      key: ValueKey('text_bar_more_copy_$id'),
                      icon: Icons.content_copy_rounded,
                      tooltip: l10n.lassoActionCopy,
                      onClaimPointer: onClaimPointer,
                      onTap: onCopy,
                    ),
                    ObjectMiniIconButton(
                      key: ValueKey('text_bar_more_paste_$id'),
                      icon: Icons.content_paste_rounded,
                      tooltip: l10n.lassoActionPaste,
                      onClaimPointer: onClaimPointer,
                      onTap: onPaste,
                    ),
                    ObjectMiniIconButton(
                      key: ValueKey('text_bar_more_paste_plain_$id'),
                      icon: Icons.content_paste_go_rounded,
                      tooltip: l10n.textBarPastePlainText,
                      onClaimPointer: onClaimPointer,
                      onTap: onPastePlainText,
                    ),
                    const ObjectToolbarSeparator(),
                    ObjectMiniIconButton(
                      key: ValueKey('text_bar_indent_dec_$id'),
                      icon: Icons.format_indent_decrease_rounded,
                      tooltip: l10n.textBarIndentDecrease,
                      onClaimPointer: onClaimPointer,
                      onTap: onIndentDecrease,
                    ),
                    ObjectMiniIconButton(
                      key: ValueKey('text_bar_indent_inc_$id'),
                      icon: Icons.format_indent_increase_rounded,
                      tooltip: l10n.textBarIndentIncrease,
                      onClaimPointer: onClaimPointer,
                      onTap: onIndentIncrease,
                    ),
                  ],
                ),
              ),
              const Divider(height: 8, color: Color(0xFF2B3548)),

              // Font family selector (Sans / Serif / Mono)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l10n.textBarFontFamilyLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _fontChip(
                      objectId: id,
                      family: TextObjectFontFamily.sans,
                      label: l10n.textBarFontSans,
                    ),
                    _fontChip(
                      objectId: id,
                      family: TextObjectFontFamily.serif,
                      label: l10n.textBarFontSerif,
                    ),
                    _fontChip(
                      objectId: id,
                      family: TextObjectFontFamily.mono,
                      label: l10n.textBarFontMono,
                    ),
                  ],
                ),
              ),
              const Divider(height: 8, color: Color(0xFF2B3548)),

              _menuActionRow(
                key: ValueKey('text_bar_more_box_style_$id'),
                icon: Icons.palette_outlined,
                label: l10n.textBarBoxStyleAction,
                onTap: onOpenBoxStyle,
              ),
              if (onInsertInternalLink != null)
                _menuActionRow(
                  key: ValueKey('text_bar_more_insert_link_$id'),
                  icon: Icons.link_rounded,
                  label: l10n.textBarInsertInternalLink,
                  onTap: onInsertInternalLink!,
                ),
              if (onSaveAsElement != null)
                Semantics(
                  button: true,
                  label: l10n.elementsSaveAction,
                  child: _menuActionRow(
                    key: const Key('object_save_to_elements_button'),
                    icon: Icons.bookmark_add_outlined,
                    label: l10n.elementsSaveAction,
                    onTap: onSaveAsElement!,
                  ),
                ),
              _menuActionRow(
                key: ValueKey('text_bar_more_set_default_$id'),
                icon: Icons.star_outline_rounded,
                label: l10n.textBarSetDefaultStyle,
                onTap: onSetDefaultStyle,
              ),
              const Divider(height: 8, color: Color(0xFF2B3548)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ObjectMiniIconButton(
                    key: ValueKey('object_lock_btn_$id'),
                    icon: textObject.isLocked
                        ? Icons.lock_open_rounded
                        : Icons.lock_outline_rounded,
                    tooltip: textObject.isLocked
                        ? l10n.objectUnlock
                        : l10n.objectLock,
                    color: textObject.isLocked ? const Color(0xFFF59E0B) : null,
                    onClaimPointer: onClaimPointer,
                    onTap: onToggleLock,
                  ),
                  if (onDuplicate != null)
                    ObjectMiniIconButton(
                      key: ValueKey('object_duplicate_btn_$id'),
                      icon: Icons.copy_rounded,
                      tooltip: l10n.lassoActionDuplicate,
                      onClaimPointer: onClaimPointer,
                      onTap: onDuplicate!,
                    ),
                  if (onBringToFront != null)
                    ObjectMiniIconButton(
                      key: ValueKey('object_bring_front_btn_$id'),
                      icon: Icons.flip_to_front_rounded,
                      tooltip: l10n.objectBringToFront,
                      onClaimPointer: onClaimPointer,
                      onTap: onBringToFront!,
                    ),
                  if (onSendToBack != null)
                    ObjectMiniIconButton(
                      key: ValueKey('object_send_back_btn_$id'),
                      icon: Icons.flip_to_back_rounded,
                      tooltip: l10n.objectSendToBack,
                      onClaimPointer: onClaimPointer,
                      onTap: onSendToBack!,
                    ),
                  ObjectMiniIconButton(
                    key: ValueKey('object_delete_btn_$id'),
                    icon: Icons.delete_outline_rounded,
                    tooltip: l10n.objectDelete,
                    color: const Color(0xFFF87171),
                    onClaimPointer: onClaimPointer,
                    onTap: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
