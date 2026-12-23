// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import 'popover_stepper_slider.dart';

enum _ShapeBarSubPopover { none, borderColor, borderWidth, fillColor }

/// Floating contextual action bar positioned above a selected [ShapePageObject]
/// with 7 quick actions:
/// 1. Border Color (swatch -> inline palette + HSV/Hex wheel + `+`)
/// 2. Duplicate (atomic Undo)
/// 3. Lock / Unlock
/// 4. Border Style (cycles Solid / Dashed / Dotted)
/// 5. Border Width (quick slider with `-` / `+`)
/// 6. Fill Color (paint bucket -> inline palette with `No fill` + HSV/Hex wheel)
/// 7. Delete (atomic Undo)
class ShapeFloatingToolbar extends StatefulWidget {
  const ShapeFloatingToolbar({
    super.key,
    required this.shape,
    required this.onUpdate,
    required this.onDuplicate,
    required this.onDelete,
    this.onSaveAsElement,
  });

  final ShapePageObject shape;
  final ValueChanged<ShapePageObject> onUpdate;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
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
    if (result == null) return;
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

    if (shape.isLocked) {
      return Material(
        key: Key('shape_floating_toolbar_${shape.id}'),
        color: const Color(0xFF161C27).withValues(alpha: 0.96),
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0xFF2B3548)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: _ShapeBarIconButton(
            key: ValueKey('object_lock_btn_${shape.id}'),
            icon: Icons.lock_open_rounded,
            tooltip: l10n.objectUnlock,
            color: const Color(0xFFF59E0B),
            onTap: () => widget.onUpdate(shape.copyWithLocked(false)),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Main 7-action horizontal bar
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
                  child: InkWell(
                    key: ValueKey('shape_bar_border_color_${shape.id}'),
                    canRequestFocus: false,
                    onTap: () => _toggleSub(_ShapeBarSubPopover.borderColor),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: _openSub == _ShapeBarSubPopover.borderColor
                            ? const Color(0xFF2563EB)
                            : Colors.transparent,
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
                _ShapeBarIconButton(
                  key: ValueKey('shape_bar_duplicate_${shape.id}'),
                  icon: Icons.copy_rounded,
                  tooltip: l10n.shapeBarDuplicate,
                  onTap: widget.onDuplicate,
                ),

                // 3. Lock
                _ShapeBarIconButton(
                  key: ValueKey('object_lock_btn_${shape.id}'),
                  icon: Icons.lock_outline_rounded,
                  tooltip: l10n.objectLock,
                  onTap: () => widget.onUpdate(shape.copyWithLocked(true)),
                ),

                // 4. Border Style (cycle Solid / Dashed / Dotted)
                Tooltip(
                  message: l10n.shapeBarBorderStyle(
                    localizedLineTypeLabel(l10n, shape.lineStyle),
                  ),
                  child: InkWell(
                    key: ValueKey('shape_bar_border_style_${shape.id}'),
                    canRequestFocus: false,
                    onTap: _cycleBorderStyle,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 6,
                      ),
                      child: SizedBox(
                        width: 18,
                        height: 12,
                        child: CustomPaint(
                          painter: _MiniLineStylePainter(
                            lineType: shape.lineStyle,
                            color: const Color(0xFFE2E8F0),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                // 5. Border Width quick popover
                _ShapeBarIconButton(
                  key: ValueKey('shape_bar_border_width_${shape.id}'),
                  icon: Icons.line_weight_rounded,
                  tooltip: l10n.shapeBarBorderWidth,
                  active: _openSub == _ShapeBarSubPopover.borderWidth,
                  onTap: () => _toggleSub(_ShapeBarSubPopover.borderWidth),
                ),

                // 6. Fill Color (paint bucket -> No fill + swatches + wheel)
                _ShapeBarIconButton(
                  key: ValueKey('shape_bar_fill_color_${shape.id}'),
                  icon: Icons.format_color_fill_rounded,
                  tooltip: l10n.shapeBarFillColor,
                  active: _openSub == _ShapeBarSubPopover.fillColor,
                  color: shape.fillColorArgb != null
                      ? Color(shape.fillColorArgb!)
                      : null,
                  onTap: () => _toggleSub(_ShapeBarSubPopover.fillColor),
                ),

                // 6b. Contextual parametric STEM shape controls
                if (shape.shapeKind == PresetShapeKind.cartesianAxes)
                  _ShapeBarIconButton(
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
                    onTap: _toggleAxesMode,
                  ),
                if (shape.shapeKind == PresetShapeKind.curlyBracket)
                  _ShapeBarIconButton(
                    key: Key('shape_bar_bracket_orient_${shape.id}'),
                    icon: Icons.rotate_right_rounded,
                    tooltip: _bracketOrientationTooltip(
                      l10n,
                      shape.bracketOrientation,
                    ),
                    onTap: _cycleBracketOrientation,
                  ),
                if (shape.shapeKind == PresetShapeKind.polyline)
                  _ShapeBarIconButton(
                    key: Key('shape_bar_polyline_closed_${shape.id}'),
                    icon: shape.polylineClosed
                        ? Icons.pentagon_outlined
                        : Icons.polyline_rounded,
                    tooltip: shape.polylineClosed
                        ? l10n.shapePolylineOpen
                        : l10n.shapePolylineClosed,
                    active: shape.polylineClosed,
                    onTap: _togglePolylineClosed,
                  ),

                // 6c. Save to Elements
                if (widget.onSaveAsElement != null)
                  Semantics(
                    button: true,
                    label: l10n.elementsSaveAction,
                    child: _ShapeBarIconButton(
                      key: const Key('object_save_to_elements_button'),
                      icon: Icons.bookmark_add_outlined,
                      tooltip: l10n.elementsSaveAction,
                      onTap: widget.onSaveAsElement!,
                    ),
                  ),

                // 7. Delete
                _ShapeBarIconButton(
                  key: ValueKey('shape_bar_delete_${shape.id}'),
                  icon: Icons.delete_outline_rounded,
                  tooltip: l10n.objectDelete,
                  color: const Color(0xFFF87171),
                  onTap: widget.onDelete,
                ),
              ],
            ),
          ),
        ),

        // Inline contextual sub-popover (Border Color / Border Width / Fill Color)
        if (_openSub == _ShapeBarSubPopover.borderColor)
          _buildColorSubPopover(l10n, forFill: false),
        if (_openSub == _ShapeBarSubPopover.fillColor)
          _buildColorSubPopover(l10n, forFill: true),
        if (_openSub == _ShapeBarSubPopover.borderWidth)
          _buildWidthSubPopover(l10n),
      ],
    );
  }

  Widget _buildColorSubPopover(AppLocalizations l10n, {required bool forFill}) {
    final shape = widget.shape;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Material(
        key: Key(
          forFill
              ? 'shape_bar_fill_color_popover'
              : 'shape_bar_border_color_popover',
        ),
        color: const Color(0xFF161C27).withValues(alpha: 0.98),
        elevation: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF2B3548)),
        ),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 270),
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (forFill)
                Tooltip(
                  message: l10n.shapePopoverNoFill,
                  child: GestureDetector(
                    key: const Key('shape_bar_fill_none'),
                    onTap: () =>
                        widget.onUpdate(shape.copyWith(clearFill: true)),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0E131B),
                        border: Border.all(
                          color: shape.fillColorArgb == null
                              ? const Color(0xFF60A5FA)
                              : Colors.white38,
                          width: shape.fillColorArgb == null ? 2.4 : 1.0,
                        ),
                      ),
                      child: const Icon(
                        Icons.block_rounded,
                        size: 13,
                        color: Color(0xFFCBD5E1),
                      ),
                    ),
                  ),
                )
              else
                Tooltip(
                  message: l10n.objectAutoAdaptive,
                  child: GestureDetector(
                    key: const Key('shape_bar_border_adaptive'),
                    onTap: () => widget.onUpdate(
                      shape.copyWith(
                        strokeColorArgb: 0xFF1A1D24,
                        colorFollowsTheme: true,
                      ),
                    ),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          stops: [0.5, 0.5],
                          colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                        ),
                        border: Border.all(
                          color: shape.colorFollowsTheme
                              ? const Color(0xFF60A5FA)
                              : Colors.white38,
                          width: shape.colorFollowsTheme ? 2.4 : 1.0,
                        ),
                      ),
                    ),
                  ),
                ),
              for (final argb in EditorToolState.penPopoverFixedPalette)
                GestureDetector(
                  key: Key(
                    'shape_bar_${forFill ? 'fill' : 'border'}_${argb.toRadixString(16)}',
                  ),
                  onTap: () => widget.onUpdate(
                    forFill
                        ? shape.copyWith(fillColorArgb: argb)
                        : shape.copyWith(
                            strokeColorArgb: argb,
                            colorFollowsTheme: false,
                          ),
                  ),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(argb),
                      border: Border.all(
                        color:
                            (forFill
                                ? shape.fillColorArgb == argb
                                : (!shape.colorFollowsTheme &&
                                      shape.strokeColorArgb == argb))
                            ? const Color(0xFF60A5FA)
                            : Colors.white30,
                        width:
                            (forFill
                                ? shape.fillColorArgb == argb
                                : (!shape.colorFollowsTheme &&
                                      shape.strokeColorArgb == argb))
                            ? 2.4
                            : 1.0,
                      ),
                    ),
                  ),
                ),
              for (final customArgb in _sessionCustomColors)
                GestureDetector(
                  onTap: () => widget.onUpdate(
                    forFill
                        ? shape.copyWith(fillColorArgb: customArgb)
                        : shape.copyWith(
                            strokeColorArgb: customArgb,
                            colorFollowsTheme: false,
                          ),
                  ),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(customArgb),
                      border: Border.all(color: Colors.white54, width: 1.2),
                    ),
                  ),
                ),
              Tooltip(
                message: l10n.penPopoverAddCustomColorTooltip,
                child: InkWell(
                  onTap: () =>
                      _openColorPicker(forFill: forFill, emphasizeSave: true),
                  borderRadius: BorderRadius.circular(22),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF1F2736),
                      border: Border.all(color: const Color(0xFF475569)),
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      size: 13,
                      color: Color(0xFFE2E8F0),
                    ),
                  ),
                ),
              ),
              RainbowWheelButton(
                size: 22,
                tooltip: l10n.penPopoverColorWheelTooltip,
                onTap: () =>
                    _openColorPicker(forFill: forFill, emphasizeSave: false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWidthSubPopover(AppLocalizations l10n) {
    final shape = widget.shape;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Material(
        key: const Key('shape_bar_border_width_popover'),
        color: const Color(0xFF161C27).withValues(alpha: 0.98),
        elevation: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF2B3548)),
        ),
        child: Container(
          width: 240,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: PopoverStepperSlider(
            label: l10n.shapePopoverBorderWidth,
            valueText: '${shape.strokeWidth.toStringAsFixed(1)} pt',
            value: shape.strokeWidth,
            min: 1.0,
            max: 12.0,
            step: 0.5,
            minusKey: const Key('shape_bar_width_minus'),
            plusKey: const Key('shape_bar_width_plus'),
            onChanged: (w) => widget.onUpdate(shape.copyWith(strokeWidth: w)),
          ),
        ),
      ),
    );
  }
}

class _ShapeBarIconButton extends StatelessWidget {
  const _ShapeBarIconButton({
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
          padding: const EdgeInsets.all(4.5),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF2563EB) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: 15.5,
            color: color ?? (active ? Colors.white : const Color(0xFFCBD5E1)),
          ),
        ),
      ),
    );
  }
}

class _MiniLineStylePainter extends CustomPainter {
  const _MiniLineStylePainter({required this.lineType, required this.color});

  final StrokeLineType lineType;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * 0.5;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    switch (lineType) {
      case StrokeLineType.solid:
        canvas.drawLine(Offset(1, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dashed:
        canvas.drawLine(Offset(1, y), Offset(6.5, y), paint);
        canvas.drawLine(Offset(11.5, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dotted:
        paint.style = PaintingStyle.fill;
        for (final x in <double>[2.5, 9, 15.5]) {
          canvas.drawCircle(Offset(x, y), 1.5, paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniLineStylePainter oldDelegate) =>
      oldDelegate.lineType != lineType || oldDelegate.color != color;
}
