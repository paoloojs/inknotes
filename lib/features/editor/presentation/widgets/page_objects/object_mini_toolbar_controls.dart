// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../domain/editor_tool_state.dart';
import '../../../domain/page_objects.dart';
import 'stylus_tap_target.dart';

/// Non-focusable inline text-color palette popover displayed beneath
/// `ObjectMiniToolbar` for a selected [TextPageObject].
class TextObjectColorPopover extends StatelessWidget {
  const TextObjectColorPopover({
    super.key,
    required this.textObject,
    required this.onUpdate,
    this.onClaimPointer,
  });

  final TextPageObject textObject;
  final ValueChanged<TextPageObject> onUpdate;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => onClaimPointer?.call(e.pointer),
          child: Material(
            key: ValueKey('object_text_color_popover_${textObject.id}'),
            color: const Color(0xFF161C27).withValues(alpha: 0.98),
            elevation: 10,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: Color(0xFF2B3548)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Tooltip(
                    message: l10n.objectAutoAdaptive,
                    child: StylusTapTarget(
                      key: ValueKey(
                        'object_text_color_adaptive_${textObject.id}',
                      ),
                      onClaimPointer: onClaimPointer,
                      onTap: () => onUpdate(
                        textObject.copyWith(
                          colorArgb: 0xFF1A1D24,
                          colorFollowsTheme: true,
                        ),
                      ),
                      builder: (context, hovered, pressed) => Container(
                        width: 22,
                        height: 22,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            stops: [0.5, 0.5],
                            colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                          ),
                          border: Border.all(
                            color:
                                textObject.colorFollowsTheme ||
                                    hovered ||
                                    pressed
                                ? const Color(0xFF60A5FA)
                                : Colors.white54,
                            width: textObject.colorFollowsTheme ? 2.2 : 1.0,
                          ),
                        ),
                      ),
                    ),
                  ),
                  for (final argb in EditorToolState.penPalette)
                    ObjectMiniColorSwatch(
                      key: ValueKey(
                        'object_text_color_${argb.toRadixString(16)}_${textObject.id}',
                      ),
                      color: Color(argb),
                      selected:
                          !textObject.colorFollowsTheme &&
                          textObject.colorArgb == argb,
                      onClaimPointer: onClaimPointer,
                      onTap: () => onUpdate(
                        textObject.copyWith(
                          colorArgb: argb,
                          colorFollowsTheme: false,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inline text-formatting button group (font size, bold, italic, align, color)
/// used inside `ObjectMiniToolbar`.
class TextObjectMiniControls extends StatelessWidget {
  const TextObjectMiniControls({
    super.key,
    required this.textObject,
    required this.showTextColors,
    required this.onToggleTextColors,
    required this.onUpdate,
    this.onClaimPointer,
  });

  final TextPageObject textObject;
  final bool showTextColors;
  final VoidCallback onToggleTextColors;
  final ValueChanged<TextPageObject> onUpdate;
  final ValueChanged<int>? onClaimPointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = textObject;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ObjectMiniIconButton(
          key: ValueKey('object_font_dec_${obj.id}'),
          icon: Icons.remove_rounded,
          tooltip: l10n.objectFontDecrease,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            obj.copyWith(fontSize: (obj.fontSize - 2).clamp(10.0, 48.0)),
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
        ObjectMiniIconButton(
          key: ValueKey('object_font_inc_${obj.id}'),
          icon: Icons.add_rounded,
          tooltip: l10n.objectFontIncrease,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            obj.copyWith(fontSize: (obj.fontSize + 2).clamp(10.0, 48.0)),
          ),
        ),
        ObjectMiniIconButton(
          key: ValueKey('object_bold_btn_${obj.id}'),
          icon: Icons.format_bold_rounded,
          tooltip: l10n.objectBold,
          active: obj.isBold,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(obj.copyWith(isBold: !obj.isBold)),
        ),
        ObjectMiniIconButton(
          key: ValueKey('object_italic_btn_${obj.id}'),
          icon: Icons.format_italic_rounded,
          tooltip: l10n.objectItalic,
          active: obj.isItalic,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(obj.copyWith(isItalic: !obj.isItalic)),
        ),
        ObjectMiniIconButton(
          key: ValueKey('object_align_left_${obj.id}'),
          icon: Icons.format_align_left_rounded,
          tooltip: l10n.objectAlignLeft,
          active: obj.align == TextObjectAlign.left,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(obj.copyWith(align: TextObjectAlign.left)),
        ),
        ObjectMiniIconButton(
          key: ValueKey('object_align_center_${obj.id}'),
          icon: Icons.format_align_center_rounded,
          tooltip: l10n.objectAlignCenter,
          active: obj.align == TextObjectAlign.center,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(obj.copyWith(align: TextObjectAlign.center)),
        ),
        ObjectMiniIconButton(
          key: ValueKey('object_align_right_${obj.id}'),
          icon: Icons.format_align_right_rounded,
          tooltip: l10n.objectAlignRight,
          active: obj.align == TextObjectAlign.right,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(obj.copyWith(align: TextObjectAlign.right)),
        ),
        Tooltip(
          message: l10n.objectTextColor,
          child: StylusTapTarget(
            key: ValueKey('object_text_color_btn_${obj.id}'),
            onClaimPointer: onClaimPointer,
            onTap: onToggleTextColors,
            builder: (context, hovered, pressed) => Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: showTextColors
                    ? const Color(0xFF2563EB)
                    : (pressed
                          ? Colors.white.withValues(alpha: 0.18)
                          : (hovered
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.transparent)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Container(
                width: 14,
                height: 14,
                decoration: obj.colorFollowsTheme
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          stops: [0.5, 0.5],
                          colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                        ),
                        border: Border.all(color: Colors.white70, width: 1.2),
                      )
                    : BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(obj.colorArgb),
                        border: Border.all(color: Colors.white70, width: 1.2),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
