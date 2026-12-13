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
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveAsElement,
  });

  final PageObject object;
  final ValueChanged<PageObject> onUpdate;
  final VoidCallback onDelete;
  final VoidCallback? onEditEquation;
  final VoidCallback? onFollowInternalLink;
  final VoidCallback? onEditInternalLink;
  final VoidCallback? onSaveAsElement;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = object;

    return Material(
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
                onTap: () => onUpdate(obj.copyWithLocked(false)),
              ),
            ] else ...[
              if (obj is TextPageObject) ...[
                _MiniBtn(
                  icon: Icons.remove_rounded,
                  tooltip: l10n.objectFontDecrease,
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
                  onTap: () => onUpdate(obj.copyWith(isBold: !obj.isBold)),
                ),
                _MiniBtn(
                  icon: Icons.format_italic_rounded,
                  tooltip: l10n.objectItalic,
                  active: obj.isItalic,
                  onTap: () => onUpdate(obj.copyWith(isItalic: !obj.isItalic)),
                ),
                _MiniBtn(
                  icon: Icons.format_align_left_rounded,
                  tooltip: l10n.objectAlignLeft,
                  active: obj.align == TextObjectAlign.left,
                  onTap: () =>
                      onUpdate(obj.copyWith(align: TextObjectAlign.left)),
                ),
                _MiniBtn(
                  icon: Icons.format_align_center_rounded,
                  tooltip: l10n.objectAlignCenter,
                  active: obj.align == TextObjectAlign.center,
                  onTap: () =>
                      onUpdate(obj.copyWith(align: TextObjectAlign.center)),
                ),
                _MiniBtn(
                  icon: Icons.format_align_right_rounded,
                  tooltip: l10n.objectAlignRight,
                  active: obj.align == TextObjectAlign.right,
                  onTap: () =>
                      onUpdate(obj.copyWith(align: TextObjectAlign.right)),
                ),
              ],
              if (obj is StickyNotePageObject) ...[
                for (final c in StickyNoteColor.values)
                  Tooltip(
                    message: localizedStickyNoteColorLabel(l10n, c),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onUpdate(obj.copyWith(noteColor: c)),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: Color(c.fillArgb),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: obj.noteColor == c
                                ? Colors.white
                                : const Color(0xFF64748B),
                            width: obj.noteColor == c ? 2.0 : 1.0,
                          ),
                        ),
                      ),
                    ),
                  ),
                _MiniBtn(
                  icon: Icons.remove_rounded,
                  tooltip: l10n.objectFontMinus,
                  onTap: () => onUpdate(
                    obj.copyWith(
                      fontSize: (obj.fontSize - 1).clamp(10.0, 28.0),
                    ),
                  ),
                ),
                _MiniBtn(
                  icon: Icons.add_rounded,
                  tooltip: l10n.objectFontPlus,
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
                  onTap: () => onEditEquation?.call(),
                ),
                _MiniBtn(
                  icon: Icons.remove_rounded,
                  tooltip: l10n.objectFontDecrease,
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
                  onTap: () => onUpdate(
                    obj.copyWith(isRevealed: !obj.isRevealed),
                  ),
                ),
                for (final colorArgb in TapePageObject.palette)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onUpdate(obj.copyWith(colorArgb: colorArgb)),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: Color(colorArgb),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: obj.colorArgb == colorArgb
                              ? Colors.white
                              : const Color(0xFF64748B),
                          width: obj.colorArgb == colorArgb ? 2.0 : 1.0,
                        ),
                      ),
                    ),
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
                      onTap: onEditInternalLink!,
                    ),
                  ),
                for (final colorArgb in InternalLinkPageObject.palette)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onUpdate(obj.copyWith(colorArgb: colorArgb)),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: Color(colorArgb),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: obj.colorArgb == colorArgb
                              ? Colors.white
                              : const Color(0xFF64748B),
                          width: obj.colorArgb == colorArgb ? 2.0 : 1.0,
                        ),
                      ),
                    ),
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
                    onTap: onSaveAsElement!,
                  ),
                ),
              _MiniBtn(
                key: ValueKey('object_lock_btn_${obj.id}'),
                icon: Icons.lock_outline_rounded,
                tooltip: l10n.objectLock,
                onTap: () => onUpdate(obj.copyWithLocked(true)),
              ),
              _MiniBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: l10n.objectDelete,
                color: const Color(0xFFF87171),
                onTap: onDelete,
              ),
            ],
          ],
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
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        canRequestFocus: false,
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF2563EB) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: 15,
            color: color ?? (active ? Colors.white : const Color(0xFFCBD5E1)),
          ),
        ),
      ),
    );
  }
}
