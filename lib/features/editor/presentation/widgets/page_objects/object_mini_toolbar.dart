// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/page_objects.dart';
import 'internal_link_color_picker.dart';
import 'object_mini_toolbar_controls.dart';
import 'stylus_tap_target.dart';

/// Floating contextual mini-toolbar displayed near a selected [PageObject]
/// (text boxes, sticky notes, images, equations, study tapes, internal links)
/// for formatting, duplicate, z-order, lock, save-to-elements, and delete.
///
/// Strictly non-focusable (`canRequestFocus: false`,
/// `descendantsAreFocusable: false`) so tapping any formatting control never
/// steals focus from an active [TextField] or closes the virtual keyboard.
class ObjectMiniToolbar extends StatefulWidget {
  const ObjectMiniToolbar({
    super.key,
    required this.object,
    required this.onUpdate,
    required this.onDelete,
    this.onClaimPointer,
    this.onDuplicate,
    this.onBringToFront,
    this.onSendToBack,
    this.onEditText,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveAsElement,
  });

  final PageObject object;
  final ValueChanged<PageObject> onUpdate;
  final VoidCallback onDelete;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback? onDuplicate;
  final VoidCallback? onBringToFront;
  final VoidCallback? onSendToBack;
  final VoidCallback? onEditText;
  final VoidCallback? onEditEquation;
  final VoidCallback? onFollowInternalLink;
  final VoidCallback? onEditInternalLink;
  final VoidCallback? onSaveAsElement;

  @override
  State<ObjectMiniToolbar> createState() => _ObjectMiniToolbarState();
}

class _ObjectMiniToolbarState extends State<ObjectMiniToolbar> {
  bool _showTextColors = false;

  @override
  void didUpdateWidget(covariant ObjectMiniToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.id != widget.object.id || widget.object.isLocked) {
      _showTextColors = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = widget.object;
    final claim = widget.onClaimPointer;

    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            key: ValueKey('object_mini_toolbar_${obj.id}'),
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
                    ObjectMiniIconButton(
                      key: ValueKey('object_lock_btn_${obj.id}'),
                      icon: Icons.lock_open_rounded,
                      tooltip: l10n.objectUnlock,
                      color: const Color(0xFFF59E0B),
                      onClaimPointer: claim,
                      onTap: () => widget.onUpdate(obj.copyWithLocked(false)),
                    ),
                  ] else ...[
                    if (obj is TextPageObject)
                      TextObjectMiniControls(
                        textObject: obj,
                        showTextColors: _showTextColors,
                        onToggleTextColors: () =>
                            setState(() => _showTextColors = !_showTextColors),
                        onClaimPointer: claim,
                        onUpdate: widget.onUpdate,
                      ),
                    if (obj is StickyNotePageObject) ...[
                      if (widget.onEditText != null)
                        ObjectMiniIconButton(
                          key: ValueKey('object_edit_text_btn_${obj.id}'),
                          icon: Icons.edit_outlined,
                          tooltip: l10n.objectEditText,
                          onClaimPointer: claim,
                          onTap: widget.onEditText!,
                        ),
                      for (final c in StickyNoteColor.values)
                        Tooltip(
                          message: localizedStickyNoteColorLabel(l10n, c),
                          child: ObjectMiniColorSwatch(
                            key: ValueKey('sticky_color_${c.name}_${obj.id}'),
                            color: Color(c.fillArgb),
                            selected: obj.noteColor == c,
                            onClaimPointer: claim,
                            onTap: () =>
                                widget.onUpdate(obj.copyWith(noteColor: c)),
                          ),
                        ),
                      ObjectMiniIconButton(
                        key: ValueKey('object_font_dec_${obj.id}'),
                        icon: Icons.remove_rounded,
                        tooltip: l10n.objectFontMinus,
                        onClaimPointer: claim,
                        onTap: () => widget.onUpdate(
                          obj.copyWith(
                            fontSize: (obj.fontSize - 1).clamp(10.0, 28.0),
                          ),
                        ),
                      ),
                      ObjectMiniIconButton(
                        key: ValueKey('object_font_inc_${obj.id}'),
                        icon: Icons.add_rounded,
                        tooltip: l10n.objectFontPlus,
                        onClaimPointer: claim,
                        onTap: () => widget.onUpdate(
                          obj.copyWith(
                            fontSize: (obj.fontSize + 1).clamp(10.0, 28.0),
                          ),
                        ),
                      ),
                    ],
                    if (obj is EquationPageObject) ...[
                      ObjectMiniIconButton(
                        key: ValueKey('object_edit_equation_btn_${obj.id}'),
                        icon: Icons.functions_rounded,
                        tooltip: l10n.objectEditEquation,
                        onClaimPointer: claim,
                        onTap: () => widget.onEditEquation?.call(),
                      ),
                      ObjectMiniIconButton(
                        icon: Icons.remove_rounded,
                        tooltip: l10n.objectFontDecrease,
                        onClaimPointer: claim,
                        onTap: () => widget.onUpdate(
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
                      ObjectMiniIconButton(
                        icon: Icons.add_rounded,
                        tooltip: l10n.objectFontIncrease,
                        onClaimPointer: claim,
                        onTap: () => widget.onUpdate(
                          obj.copyWith(
                            fontSizePt: (obj.fontSizePt + 2).clamp(12.0, 64.0),
                          ),
                        ),
                      ),
                    ],
                    if (obj is TapePageObject) ...[
                      ObjectMiniIconButton(
                        icon: obj.isRevealed
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        tooltip: obj.isRevealed
                            ? l10n.studyTapeHideTooltip
                            : l10n.studyTapeRevealTooltip,
                        active: obj.isRevealed,
                        onClaimPointer: claim,
                        onTap: () => widget.onUpdate(
                          obj.copyWith(isRevealed: !obj.isRevealed),
                        ),
                      ),
                      for (final colorArgb in TapePageObject.palette)
                        ObjectMiniColorSwatch(
                          color: Color(colorArgb),
                          selected: obj.colorArgb == colorArgb,
                          onClaimPointer: claim,
                          onTap: () => widget.onUpdate(
                            obj.copyWith(colorArgb: colorArgb),
                          ),
                        ),
                    ],
                    if (obj is InternalLinkPageObject) ...[
                      if (widget.onFollowInternalLink != null)
                        Semantics(
                          button: true,
                          label: l10n.internalLinkFollowTooltip(
                            obj.label.trim().isEmpty
                                ? l10n.internalLinkDefaultLabel(
                                    (obj.targetPageIndex ?? 0) + 1,
                                  )
                                : obj.label.trim(),
                          ),
                          child: ObjectMiniIconButton(
                            key: ValueKey('object_follow_link_btn_${obj.id}'),
                            icon: Icons.open_in_new_rounded,
                            tooltip: l10n.internalLinkFollowTooltip(
                              obj.label.trim().isEmpty
                                  ? l10n.internalLinkDefaultLabel(
                                      (obj.targetPageIndex ?? 0) + 1,
                                    )
                                  : obj.label.trim(),
                            ),
                            onClaimPointer: claim,
                            onTap: widget.onFollowInternalLink!,
                          ),
                        ),
                      if (widget.onEditInternalLink != null)
                        Semantics(
                          button: true,
                          label: l10n.internalLinkEditTitle,
                          child: ObjectMiniIconButton(
                            key: ValueKey('object_edit_link_btn_${obj.id}'),
                            icon: Icons.edit_outlined,
                            tooltip: l10n.internalLinkEditTitle,
                            onClaimPointer: claim,
                            onTap: widget.onEditInternalLink!,
                          ),
                        ),
                      InternalLinkMiniColorControls(
                        link: obj,
                        onClaimPointer: claim,
                        onUpdate: widget.onUpdate,
                      ),
                    ],
                    if (widget.onDuplicate != null)
                      ObjectMiniIconButton(
                        key: ValueKey('object_duplicate_btn_${obj.id}'),
                        icon: Icons.copy_rounded,
                        tooltip: l10n.lassoActionDuplicate,
                        onClaimPointer: claim,
                        onTap: widget.onDuplicate!,
                      ),
                    if (widget.onBringToFront != null)
                      ObjectMiniIconButton(
                        key: ValueKey('object_bring_front_btn_${obj.id}'),
                        icon: Icons.flip_to_front_rounded,
                        tooltip: l10n.objectBringToFront,
                        onClaimPointer: claim,
                        onTap: widget.onBringToFront!,
                      ),
                    if (widget.onSendToBack != null)
                      ObjectMiniIconButton(
                        key: ValueKey('object_send_back_btn_${obj.id}'),
                        icon: Icons.flip_to_back_rounded,
                        tooltip: l10n.objectSendToBack,
                        onClaimPointer: claim,
                        onTap: widget.onSendToBack!,
                      ),
                    if (widget.onSaveAsElement != null)
                      Semantics(
                        button: true,
                        label: l10n.elementsSaveAction,
                        child: ObjectMiniIconButton(
                          key: const Key('object_save_to_elements_button'),
                          icon: Icons.bookmark_add_outlined,
                          tooltip: l10n.elementsSaveAction,
                          onClaimPointer: claim,
                          onTap: widget.onSaveAsElement!,
                        ),
                      ),
                    ObjectMiniIconButton(
                      key: ValueKey('object_lock_btn_${obj.id}'),
                      icon: Icons.lock_outline_rounded,
                      tooltip: l10n.objectLock,
                      onClaimPointer: claim,
                      onTap: () => widget.onUpdate(obj.copyWithLocked(true)),
                    ),
                    ObjectMiniIconButton(
                      key: ValueKey('object_delete_btn_${obj.id}'),
                      icon: Icons.delete_outline_rounded,
                      tooltip: l10n.objectDelete,
                      color: const Color(0xFFF87171),
                      onClaimPointer: claim,
                      onTap: widget.onDelete,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_showTextColors && obj is TextPageObject && !obj.isLocked)
            TextObjectColorPopover(
              textObject: obj,
              onClaimPointer: claim,
              onUpdate: (updated) {
                widget.onUpdate(updated);
                setState(() => _showTextColors = false);
              },
            ),
        ],
      ),
    );
  }
}
