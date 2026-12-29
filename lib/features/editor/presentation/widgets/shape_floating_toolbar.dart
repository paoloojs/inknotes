// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/page_objects.dart';
import 'page_objects/shape_toolbar_popovers.dart';
import 'page_objects/stylus_tap_target.dart';

enum _ShapeBarSubPopover { none, borderColor, borderWidth, fillColor }

/// Floating contextual action bar displayed for a selected [ShapePageObject]
/// with full direct-editing parity (border color, fill color, border width,
/// border dash style, parametric STEM controls, duplicate, z-order, lock,
/// save-to-elements, and delete).
class ShapeFloatingToolbar extends StatefulWidget {
  const ShapeFloatingToolbar({
    super.key,
    required this.shape,
    required this.onUpdate,
    required this.onDuplicate,
    required this.onDelete,
    this.onClaimPointer,
    this.onBringToFront,
    this.onSendToBack,
    this.onSaveAsElement,
  });

  final ShapePageObject shape;
  final ValueChanged<ShapePageObject> onUpdate;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback? onBringToFront;
  final VoidCallback? onSendToBack;
  final VoidCallback? onSaveAsElement;

  @override
  State<ShapeFloatingToolbar> createState() => _ShapeFloatingToolbarState();
}

class _ShapeFloatingToolbarState extends State<ShapeFloatingToolbar> {
  _ShapeBarSubPopover _openSub = _ShapeBarSubPopover.none;
  final List<int> _sessionCustomColors = <int>[];

  @override
  void didUpdateWidget(covariant ShapeFloatingToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shape.id != widget.shape.id || widget.shape.isLocked) {
      _openSub = _ShapeBarSubPopover.none;
    }
  }

  void _toggleSub(_ShapeBarSubPopover target) {
    setState(() {
      _openSub = _openSub == target ? _ShapeBarSubPopover.none : target;
    });
  }

  void _cycleBorderStyle() {
    final values = StrokeLineType.values;
    final next = values[(widget.shape.lineStyle.index + 1) % values.length];
    widget.onUpdate(widget.shape.copyWith(lineStyle: next));
  }

  void _toggleAxesMode() {
    final next =
        widget.shape.cartesianAxesMode == CartesianAxesMode.fourQuadrant
        ? CartesianAxesMode.firstQuadrant
        : CartesianAxesMode.fourQuadrant;
    widget.onUpdate(widget.shape.copyWith(cartesianAxesMode: next));
  }

  void _cycleBracketOrientation() {
    final values = CurlyBracketOrientation.values;
    final next =
        values[(widget.shape.bracketOrientation.index + 1) % values.length];
    widget.onUpdate(widget.shape.copyWith(bracketOrientation: next));
  }

  void _togglePolylineClosed() {
    widget.onUpdate(
      widget.shape.copyWith(polylineClosed: !widget.shape.polylineClosed),
    );
  }

  String _bracketOrientationTooltip(
    AppLocalizations l10n,
    CurlyBracketOrientation orientation,
  ) => switch (orientation) {
    CurlyBracketOrientation.left => l10n.shapeBracketLeft,
    CurlyBracketOrientation.right => l10n.shapeBracketRight,
    CurlyBracketOrientation.top => l10n.shapeBracketTop,
    CurlyBracketOrientation.bottom => l10n.shapeBracketBottom,
  };

  Future<void> _openColorPicker({
    required bool forFill,
    required bool emphasizeSave,
  }) async {
    final initial = forFill
        ? (widget.shape.fillColorArgb ?? 0xFF60A5FA)
        : widget.shape.strokeColorArgb;
    final result = await showHsvColorPickerDialog(
      context,
      initialArgb: initial,
      emphasizeSave: emphasizeSave,
    );
    if (!mounted || result == null) return;
    final opaque = 0xFF000000 | (result.argb & 0x00FFFFFF);
    if (result.saveToPalette && !_sessionCustomColors.contains(opaque)) {
      setState(() => _sessionCustomColors.add(opaque));
    }
    if (forFill) {
      widget.onUpdate(widget.shape.copyWith(fillColorArgb: opaque));
    } else {
      widget.onUpdate(
        widget.shape.copyWith(
          strokeColorArgb: opaque,
          colorFollowsTheme: false,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final shape = widget.shape;
    final claim = widget.onClaimPointer;

    if (shape.isLocked) {
      return Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Material(
          key: Key('shape_floating_toolbar_${shape.id}'),
          color: const Color(0xFF161C27).withValues(alpha: 0.96),
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: Color(0xFF2B3548)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: ObjectMiniIconButton(
              key: ValueKey('object_lock_btn_${shape.id}'),
              icon: Icons.lock_open_rounded,
              tooltip: l10n.objectUnlock,
              color: const Color(0xFFF59E0B),
              onClaimPointer: claim,
              onTap: () => widget.onUpdate(shape.copyWithLocked(false)),
            ),
          ),
        ),
      );
    }

    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            key: Key('shape_floating_toolbar_${shape.id}'),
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
                  // 1. Border Color swatch
                  Tooltip(
                    message: l10n.shapeBarBorderColor,
                    child: StylusTapTarget(
                      key: ValueKey('shape_bar_border_color_${shape.id}'),
                      onClaimPointer: claim,
                      onTap: () => _toggleSub(_ShapeBarSubPopover.borderColor),
                      builder: (context, hovered, pressed) => Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: _openSub == _ShapeBarSubPopover.borderColor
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
                                    colors: [
                                      Color(0xFF1A1D24),
                                      Color(0xFFF8FAFC),
                                    ],
                                  ),
                                  border: Border.all(
                                    color: Colors.white70,
                                    width: 1.2,
                                  ),
                                )
                              : BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(shape.strokeColorArgb),
                                  border: Border.all(
                                    color: Colors.white70,
                                    width: 1.2,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),

                  // 2. Duplicate
                  ObjectMiniIconButton(
                    key: ValueKey('shape_bar_duplicate_${shape.id}'),
                    icon: Icons.copy_rounded,
                    tooltip: l10n.shapeBarDuplicate,
                    onClaimPointer: claim,
                    onTap: widget.onDuplicate,
                  ),

                  // 3. Lock
                  ObjectMiniIconButton(
                    key: ValueKey('object_lock_btn_${shape.id}'),
                    icon: Icons.lock_outline_rounded,
                    tooltip: l10n.objectLock,
                    onClaimPointer: claim,
                    onTap: () => widget.onUpdate(shape.copyWithLocked(true)),
                  ),

                  // 4. Border Style (cycle Solid / Dashed / Dotted)
                  Tooltip(
                    message: l10n.shapeBarBorderStyle(
                      localizedLineTypeLabel(l10n, shape.lineStyle),
                    ),
                    child: StylusTapTarget(
                      key: ValueKey('shape_bar_border_style_${shape.id}'),
                      onClaimPointer: claim,
                      onTap: _cycleBorderStyle,
                      builder: (context, hovered, pressed) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 6,
                        ),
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

                  // 5. Border Width quick popover
                  ObjectMiniIconButton(
                    key: ValueKey('shape_bar_border_width_${shape.id}'),
                    icon: Icons.line_weight_rounded,
                    tooltip: l10n.shapeBarBorderWidth,
                    active: _openSub == _ShapeBarSubPopover.borderWidth,
                    onClaimPointer: claim,
                    onTap: () => _toggleSub(_ShapeBarSubPopover.borderWidth),
                  ),

                  // 6. Fill Color (paint bucket -> No fill + swatches + wheel)
                  ObjectMiniIconButton(
                    key: ValueKey('shape_bar_fill_color_${shape.id}'),
                    icon: Icons.format_color_fill_rounded,
                    tooltip: l10n.shapeBarFillColor,
                    active: _openSub == _ShapeBarSubPopover.fillColor,
                    color: shape.fillColorArgb != null
                        ? Color(shape.fillColorArgb!)
                        : null,
                    onClaimPointer: claim,
                    onTap: () => _toggleSub(_ShapeBarSubPopover.fillColor),
                  ),

                  // 6b. Contextual parametric STEM shape controls
                  if (shape.shapeKind == PresetShapeKind.cartesianAxes)
                    ObjectMiniIconButton(
                      key: Key('shape_bar_axes_mode_${shape.id}'),
                      icon:
                          shape.cartesianAxesMode ==
                              CartesianAxesMode.fourQuadrant
                          ? Icons.grid_4x4_rounded
                          : Icons.stacked_line_chart_rounded,
                      tooltip:
                          shape.cartesianAxesMode ==
                              CartesianAxesMode.fourQuadrant
                          ? l10n.shapeAxesFirstQuadrant
                          : l10n.shapeAxesFourQuadrant,
                      active:
                          shape.cartesianAxesMode ==
                          CartesianAxesMode.firstQuadrant,
                      onClaimPointer: claim,
                      onTap: _toggleAxesMode,
                    ),
                  if (shape.shapeKind == PresetShapeKind.curlyBracket)
                    ObjectMiniIconButton(
                      key: Key('shape_bar_bracket_orient_${shape.id}'),
                      icon: Icons.rotate_right_rounded,
                      tooltip: _bracketOrientationTooltip(
                        l10n,
                        shape.bracketOrientation,
                      ),
                      onClaimPointer: claim,
                      onTap: _cycleBracketOrientation,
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
                      onClaimPointer: claim,
                      onTap: _togglePolylineClosed,
                    ),

                  // 6c. Z-order (Bring to front / Send to back)
                  if (widget.onBringToFront != null)
                    ObjectMiniIconButton(
                      key: ValueKey('object_bring_front_btn_${shape.id}'),
                      icon: Icons.flip_to_front_rounded,
                      tooltip: l10n.objectBringToFront,
                      onClaimPointer: claim,
                      onTap: widget.onBringToFront!,
                    ),
                  if (widget.onSendToBack != null)
                    ObjectMiniIconButton(
                      key: ValueKey('object_send_back_btn_${shape.id}'),
                      icon: Icons.flip_to_back_rounded,
                      tooltip: l10n.objectSendToBack,
                      onClaimPointer: claim,
                      onTap: widget.onSendToBack!,
                    ),

                  // 6d. Save to Elements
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

                  // 7. Delete
                  ObjectMiniIconButton(
                    key: ValueKey('shape_bar_delete_${shape.id}'),
                    icon: Icons.delete_outline_rounded,
                    tooltip: l10n.objectDelete,
                    color: const Color(0xFFF87171),
                    onClaimPointer: claim,
                    onTap: widget.onDelete,
                  ),
                ],
              ),
            ),
          ),

          if (_openSub == _ShapeBarSubPopover.borderColor)
            ShapeColorSubPopover(
              shape: shape,
              forFill: false,
              customColors: _sessionCustomColors,
              onClaimPointer: claim,
              onUpdate: widget.onUpdate,
              onOpenColorPicker: ({required emphasizeSave}) => _openColorPicker(
                forFill: false,
                emphasizeSave: emphasizeSave,
              ),
            ),
          if (_openSub == _ShapeBarSubPopover.fillColor)
            ShapeColorSubPopover(
              shape: shape,
              forFill: true,
              customColors: _sessionCustomColors,
              onClaimPointer: claim,
              onUpdate: widget.onUpdate,
              onOpenColorPicker: ({required emphasizeSave}) =>
                  _openColorPicker(forFill: true, emphasizeSave: emphasizeSave),
            ),
          if (_openSub == _ShapeBarSubPopover.borderWidth)
            ShapeWidthSubPopover(
              shape: shape,
              onClaimPointer: claim,
              onUpdate: widget.onUpdate,
            ),
        ],
      ),
    );
  }
}
