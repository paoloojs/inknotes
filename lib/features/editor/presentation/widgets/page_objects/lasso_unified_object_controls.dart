// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../core/ink_engine/ink_engine.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../../../l10n/l10n_helpers.dart';
import '../../../domain/page_objects.dart';
import 'internal_link_color_picker.dart';
import 'shape_toolbar_popovers.dart';
import 'stylus_tap_target.dart';

/// Sub-popover kinds opened beneath the unified single-object Lasso toolbar.
enum UnifiedLassoSubPopover {
  none,
  borderColor,
  borderWidth,
  fillColor,
  textColor,
}

/// Inline object-specific style/formatting controls embedded directly inside
/// `LassoFloatingToolbar` when Lasso selects **1 single unlocked object** and
/// **0 strokes**, ensuring there is only ONE unified toolbar with zero overlap.
class LassoUnifiedObjectControls extends StatelessWidget {
  const LassoUnifiedObjectControls({
    super.key,
    required this.object,
    required this.openSub,
    required this.onToggleSub,
    required this.onUpdate,
    this.onClaimPointer,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
  });

  final PageObject object;
  final UnifiedLassoSubPopover openSub;
  final ValueChanged<UnifiedLassoSubPopover> onToggleSub;
  final ValueChanged<PageObject> onUpdate;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback? onEditEquation;
  final VoidCallback? onFollowInternalLink;
  final VoidCallback? onEditInternalLink;

  String _bracketTooltip(
    AppLocalizations l10n,
    CurlyBracketOrientation orientation,
  ) => switch (orientation) {
    CurlyBracketOrientation.left => l10n.shapeBracketLeft,
    CurlyBracketOrientation.right => l10n.shapeBracketRight,
    CurlyBracketOrientation.top => l10n.shapeBracketTop,
    CurlyBracketOrientation.bottom => l10n.shapeBracketBottom,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = object;
    if (obj.isLocked) return const SizedBox.shrink();

    final controls = switch (obj) {
      ShapePageObject shape => <Widget>[
        Tooltip(
          message: l10n.shapeBarBorderColor,
          child: StylusTapTarget(
            key: ValueKey('shape_bar_border_color_${shape.id}'),
            onClaimPointer: onClaimPointer,
            onTap: () => onToggleSub(UnifiedLassoSubPopover.borderColor),
            builder: (context, hovered, pressed) => Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: openSub == UnifiedLassoSubPopover.borderColor
                    ? const Color(0xFF2563EB)
                    : (pressed
                          ? Colors.white.withValues(alpha: 0.18)
                          : (hovered
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.transparent)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Container(
                width: 15,
                height: 15,
                decoration: shape.colorFollowsTheme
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
                        color: Color(shape.strokeColorArgb),
                        border: Border.all(color: Colors.white70, width: 1.2),
                      ),
              ),
            ),
          ),
        ),
        Tooltip(
          message: l10n.shapeBarBorderStyle(
            localizedLineTypeLabel(l10n, shape.lineStyle),
          ),
          child: StylusTapTarget(
            key: ValueKey('shape_bar_border_style_${shape.id}'),
            onClaimPointer: onClaimPointer,
            onTap: () {
              final values = StrokeLineType.values;
              final next = values[(shape.lineStyle.index + 1) % values.length];
              onUpdate(shape.copyWith(lineStyle: next));
            },
            builder: (context, hovered, pressed) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
              decoration: BoxDecoration(
                color: pressed
                    ? Colors.white.withValues(alpha: 0.18)
                    : (hovered
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.transparent),
                borderRadius: BorderRadius.circular(6),
              ),
              child: SizedBox(
                width: 18,
                height: 12,
                child: CustomPaint(
                  painter: ShapeMiniLineStylePainter(
                    lineType: shape.lineStyle,
                    color: const Color(0xFFE2E8F0),
                  ),
                ),
              ),
            ),
          ),
        ),
        ObjectMiniIconButton(
          key: ValueKey('shape_bar_border_width_${shape.id}'),
          icon: Icons.line_weight_rounded,
          tooltip: l10n.shapeBarBorderWidth,
          active: openSub == UnifiedLassoSubPopover.borderWidth,
          onClaimPointer: onClaimPointer,
          onTap: () => onToggleSub(UnifiedLassoSubPopover.borderWidth),
        ),
        ObjectMiniIconButton(
          key: ValueKey('shape_bar_fill_color_${shape.id}'),
          icon: Icons.format_color_fill_rounded,
          tooltip: l10n.shapeBarFillColor,
          active: openSub == UnifiedLassoSubPopover.fillColor,
          color: shape.fillColorArgb != null
              ? Color(shape.fillColorArgb!)
              : null,
          onClaimPointer: onClaimPointer,
          onTap: () => onToggleSub(UnifiedLassoSubPopover.fillColor),
        ),
        if (shape.shapeKind == PresetShapeKind.cartesianAxes)
          ObjectMiniIconButton(
            key: Key('shape_bar_axes_mode_${shape.id}'),
            icon: shape.cartesianAxesMode == CartesianAxesMode.fourQuadrant
                ? Icons.grid_4x4_rounded
                : Icons.stacked_line_chart_rounded,
            tooltip: shape.cartesianAxesMode == CartesianAxesMode.fourQuadrant
                ? l10n.shapeAxesFirstQuadrant
                : l10n.shapeAxesFourQuadrant,
            active: shape.cartesianAxesMode == CartesianAxesMode.firstQuadrant,
            onClaimPointer: onClaimPointer,
            onTap: () => onUpdate(
              shape.copyWith(
                cartesianAxesMode:
                    shape.cartesianAxesMode == CartesianAxesMode.fourQuadrant
                    ? CartesianAxesMode.firstQuadrant
                    : CartesianAxesMode.fourQuadrant,
              ),
            ),
          ),
        if (shape.shapeKind == PresetShapeKind.curlyBracket)
          ObjectMiniIconButton(
            key: Key('shape_bar_bracket_orient_${shape.id}'),
            icon: Icons.rotate_right_rounded,
            tooltip: _bracketTooltip(l10n, shape.bracketOrientation),
            onClaimPointer: onClaimPointer,
            onTap: () {
              final values = CurlyBracketOrientation.values;
              final next =
                  values[(shape.bracketOrientation.index + 1) % values.length];
              onUpdate(shape.copyWith(bracketOrientation: next));
            },
          ),
        if (shape.shapeKind == PresetShapeKind.polyline)
          ObjectMiniIconButton(
            key: Key('shape_bar_polyline_closed_${shape.id}'),
            icon: shape.polylineClosed
                ? Icons.pentagon_outlined
                : Icons.polyline_rounded,
            tooltip: shape.polylineClosed
                ? l10n.shapePolylineOpen
                : l10n.shapePolylineClosed,
            active: shape.polylineClosed,
            onClaimPointer: onClaimPointer,
            onTap: () =>
                onUpdate(shape.copyWith(polylineClosed: !shape.polylineClosed)),
          ),
      ],
      TextPageObject textObj => <Widget>[
        ObjectMiniIconButton(
          icon: Icons.remove_rounded,
          tooltip: l10n.objectFontDecrease,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            textObj.copyWith(
              fontSize: (textObj.fontSize - 2).clamp(10.0, 64.0),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            '${textObj.fontSize.round()}',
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
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            textObj.copyWith(
              fontSize: (textObj.fontSize + 2).clamp(10.0, 64.0),
            ),
          ),
        ),
        ObjectMiniIconButton(
          icon: Icons.format_bold_rounded,
          tooltip: l10n.objectBold,
          active: textObj.isBold,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(textObj.copyWith(isBold: !textObj.isBold)),
        ),
        ObjectMiniIconButton(
          icon: Icons.format_italic_rounded,
          tooltip: l10n.objectItalic,
          active: textObj.isItalic,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(textObj.copyWith(isItalic: !textObj.isItalic)),
        ),
        ObjectMiniIconButton(
          icon: Icons.format_underlined_rounded,
          tooltip: l10n.textBarUnderline,
          active: textObj.isUnderline,
          onClaimPointer: onClaimPointer,
          onTap: () =>
              onUpdate(textObj.copyWith(isUnderline: !textObj.isUnderline)),
        ),
        ObjectMiniIconButton(
          icon: Icons.format_strikethrough_rounded,
          tooltip: l10n.textBarStrikethrough,
          active: textObj.isStrikethrough,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            textObj.copyWith(isStrikethrough: !textObj.isStrikethrough),
          ),
        ),
        ObjectMiniIconButton(
          icon: switch (textObj.align) {
            TextObjectAlign.left => Icons.format_align_left_rounded,
            TextObjectAlign.center => Icons.format_align_center_rounded,
            TextObjectAlign.right => Icons.format_align_right_rounded,
          },
          tooltip: l10n.textBarAlignmentTooltip,
          onClaimPointer: onClaimPointer,
          onTap: () {
            final values = TextObjectAlign.values;
            final next = values[(textObj.align.index + 1) % values.length];
            onUpdate(textObj.copyWith(align: next));
          },
        ),
        ObjectMiniIconButton(
          icon: Icons.font_download_outlined,
          tooltip: l10n.textBarFontFamilyLabel,
          active: textObj.fontFamily != TextObjectFontFamily.sans,
          onClaimPointer: onClaimPointer,
          onTap: () {
            final values = TextObjectFontFamily.values;
            final next = values[(textObj.fontFamily.index + 1) % values.length];
            onUpdate(textObj.copyWith(fontFamily: next));
          },
        ),
        ObjectMiniIconButton(
          icon: Icons.palette_outlined,
          tooltip: l10n.objectTextColor,
          active: openSub == UnifiedLassoSubPopover.textColor,
          onClaimPointer: onClaimPointer,
          onTap: () => onToggleSub(UnifiedLassoSubPopover.textColor),
        ),
      ],
      StickyNotePageObject sticky => <Widget>[
        for (final c in StickyNoteColor.values)
          Tooltip(
            message: localizedStickyNoteColorLabel(l10n, c),
            child: ObjectMiniColorSwatch(
              color: Color(c.fillArgb),
              selected: sticky.noteColor == c,
              onClaimPointer: onClaimPointer,
              onTap: () => onUpdate(sticky.copyWith(noteColor: c)),
            ),
          ),
        ObjectMiniIconButton(
          icon: Icons.remove_rounded,
          tooltip: l10n.objectFontMinus,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            sticky.copyWith(fontSize: (sticky.fontSize - 1).clamp(10.0, 28.0)),
          ),
        ),
        ObjectMiniIconButton(
          icon: Icons.add_rounded,
          tooltip: l10n.objectFontPlus,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            sticky.copyWith(fontSize: (sticky.fontSize + 1).clamp(10.0, 28.0)),
          ),
        ),
      ],
      EquationPageObject eq => <Widget>[
        if (onEditEquation != null)
          ObjectMiniIconButton(
            icon: Icons.functions_rounded,
            tooltip: l10n.objectEditEquation,
            onClaimPointer: onClaimPointer,
            onTap: onEditEquation!,
          ),
        ObjectMiniIconButton(
          icon: Icons.remove_rounded,
          tooltip: l10n.objectFontDecrease,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            eq.copyWith(fontSizePt: (eq.fontSizePt - 2).clamp(12.0, 64.0)),
          ),
        ),
        ObjectMiniIconButton(
          icon: Icons.add_rounded,
          tooltip: l10n.objectFontIncrease,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(
            eq.copyWith(fontSizePt: (eq.fontSizePt + 2).clamp(12.0, 64.0)),
          ),
        ),
      ],
      TapePageObject tape => <Widget>[
        ObjectMiniIconButton(
          icon: tape.isRevealed
              ? Icons.visibility_off_rounded
              : Icons.visibility_rounded,
          tooltip: tape.isRevealed
              ? l10n.studyTapeHideTooltip
              : l10n.studyTapeRevealTooltip,
          active: tape.isRevealed,
          onClaimPointer: onClaimPointer,
          onTap: () => onUpdate(tape.copyWith(isRevealed: !tape.isRevealed)),
        ),
        for (final colorArgb in TapePageObject.palette)
          ObjectMiniColorSwatch(
            color: Color(colorArgb),
            selected: tape.colorArgb == colorArgb,
            onClaimPointer: onClaimPointer,
            onTap: () => onUpdate(tape.copyWith(colorArgb: colorArgb)),
          ),
      ],
      InternalLinkPageObject link => <Widget>[
        if (onFollowInternalLink != null)
          ObjectMiniIconButton(
            icon: Icons.open_in_new_rounded,
            tooltip: l10n.internalLinkFollowTooltip(
              link.label.trim().isEmpty
                  ? l10n.internalLinkDefaultLabel(
                      (link.targetPageIndex ?? 0) + 1,
                    )
                  : link.label.trim(),
            ),
            onClaimPointer: onClaimPointer,
            onTap: onFollowInternalLink!,
          ),
        if (onEditInternalLink != null)
          ObjectMiniIconButton(
            icon: Icons.edit_outlined,
            tooltip: l10n.internalLinkEditTitle,
            onClaimPointer: onClaimPointer,
            onTap: onEditInternalLink!,
          ),
        InternalLinkMiniColorControls(
          link: link,
          onClaimPointer: onClaimPointer,
          onUpdate: onUpdate,
        ),
      ],
      ImagePageObject _ => const <Widget>[],
    };

    if (controls.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [...controls, const ObjectToolbarSeparator()],
    );
  }
}
