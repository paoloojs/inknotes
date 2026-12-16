import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import '../../rendering/shape_object_painter.dart';
import '../../state/editor_providers.dart';
import 'popover_stepper_slider.dart';

/// Complete dark floating popover for the extended 2D/3D STEM Shapes tool:
/// - Live shape preview reflecting shape, border style, border width, border
///   color, and fill color.
/// - 2-page 6x2 shape grid (Page 1: 12 2D shapes; Page 2: 9 3D STEM solids)
///   with swipe and clickable page-dot indicators.
/// - Segmented border style (`Solid`, `Dashed`, `Dotted`).
/// - Border width slider with `-`/`+` steppers.
/// - Border color (9 swatches + custom + HSV/Hex wheel) & Fill color (`No fill`
///   + swatches + custom + HSV/Hex wheel).
class ShapeSettingsPopover extends StatefulWidget {
  const ShapeSettingsPopover({
    super.key,
    required this.state,
    required this.notifier,
    this.onClose,
  });

  final EditorToolState state;
  final EditorToolNotifier notifier;
  final VoidCallback? onClose;

  static IconData iconFor(PresetShapeKind kind) => switch (kind) {
    PresetShapeKind.line => Icons.show_chart_rounded,
    PresetShapeKind.arrow => Icons.arrow_forward_rounded,
    PresetShapeKind.parabola => Icons.timeline_rounded,
    PresetShapeKind.square => Icons.crop_square_rounded,
    PresetShapeKind.roundedRect => Icons.rounded_corner_rounded,
    PresetShapeKind.circle => Icons.circle_outlined,
    PresetShapeKind.triangle => Icons.change_history_rounded,
    PresetShapeKind.rightTriangle => Icons.signal_cellular_0_bar_rounded,
    PresetShapeKind.diamond => Icons.diamond_outlined,
    PresetShapeKind.pentagon => Icons.pentagon_outlined,
    PresetShapeKind.hexagon => Icons.hexagon_outlined,
    PresetShapeKind.cartesianAxes => Icons.stacked_line_chart_rounded,
    PresetShapeKind.cuboid => Icons.view_in_ar_rounded,
    PresetShapeKind.squarePyramid => Icons.details_rounded,
    PresetShapeKind.triangularPrism => Icons.change_history_rounded,
    PresetShapeKind.sphere => Icons.language_rounded,
    PresetShapeKind.cone => Icons.filter_list_rounded,
    PresetShapeKind.cylinder => Icons.storage_rounded,
    PresetShapeKind.hollowCylinder => Icons.donut_large_rounded,
    PresetShapeKind.paraboloid => Icons.architecture_rounded,
    PresetShapeKind.frustum => Icons.category_outlined,
    PresetShapeKind.vector => Icons.north_east_rounded,
    PresetShapeKind.curlyBracket => Icons.data_object_rounded,
    PresetShapeKind.polyline => Icons.polyline_rounded,
  };

  @override
  State<ShapeSettingsPopover> createState() => _ShapeSettingsPopoverState();
}

class _ShapeSettingsPopoverState extends State<ShapeSettingsPopover> {
  late final PageController _pageController;
  late int _currentPage;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.state.selectedShapeKind.is3D ? 1 : 0;
    _pageController = PageController(initialPage: _currentPage);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    if (page == _currentPage) return;
    setState(() => _currentPage = page);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _openColorPicker({
    required bool forFill,
    required bool emphasizeSave,
  }) async {
    final initial = forFill
        ? (widget.state.shapeFillColorArgb ?? 0xFF60A5FA)
        : widget.state.shapeColorArgb;
    final result = await showHsvColorPickerDialog(
      context,
      initialArgb: initial,
      emphasizeSave: emphasizeSave,
    );
    if (result == null) return;
    if (result.saveToPalette) {
      widget.notifier.addCustomShapeColor(result.argb, applyToFill: forFill);
    } else if (forFill) {
      widget.notifier.setShapeFillColor(result.argb);
    } else {
      widget.notifier.setShapeColor(result.argb);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = widget.state;
    final notifier = widget.notifier;

    final previewStrokeArgb = state.shapeColorFollowsTheme
        ? 0xFFF1F5F9
        : (state.shapeColorArgb == 0xFF1A1D24
              ? 0xFFF1F5F9
              : state.shapeColorArgb);

    final maxWidth = (MediaQuery.sizeOf(context).width - 24).clamp(
      240.0,
      420.0,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 680),
        child: Material(
          key: const Key('shape_settings_popover'),
          color: const Color(0xFF161C27).withValues(alpha: 0.98),
          elevation: 12,
          shadowColor: Colors.black.withValues(alpha: 0.50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFF2B3548)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header + 2D / 3D page tabs
                Row(
                  children: [
                    Text(
                      l10n.toolbarShapes,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF1F5F9),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _PageTabChip(
                      key: const Key('shape_page_tab_0'),
                      label: l10n.shapePage2D,
                      selected: _currentPage == 0,
                      onTap: () => _goToPage(0),
                    ),
                    const SizedBox(width: 5),
                    _PageTabChip(
                      key: const Key('shape_page_tab_1'),
                      label: l10n.shapePage3D,
                      selected: _currentPage == 1,
                      onTap: () => _goToPage(1),
                    ),
                    const Spacer(),
                    if (widget.onClose != null)
                      InkWell(
                        onTap: widget.onClose,
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 7),

                // 1. Live shape preview card
                Container(
                  key: const Key('shape_live_preview'),
                  height: 62,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E131B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF242D3E)),
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 112,
                      height: 48,
                      child: CustomPaint(
                        painter: _ShapeMiniPainter(
                          kind: state.selectedShapeKind,
                          strokeColorArgb: previewStrokeArgb,
                          strokeWidth: state.shapeStrokeWidth,
                          fillColorArgb: state.shapeFillColorArgb,
                          lineStyle: state.shapeLineStyle,
                          cartesianAxesMode: state.cartesianAxesMode,
                          bracketOrientation: state.curlyBracketOrientation,
                          polylineClosed: state.polylineClosed,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),

                // 2. 2-Page 6x2 shape grid (Page 1: 12 2D; Page 2: 9 3D STEM)
                SizedBox(
                  height: 98,
                  child: PageView(
                    key: const Key('shape_grid_pageview'),
                    controller: _pageController,
                    onPageChanged: (p) => setState(() => _currentPage = p),
                    children: [
                      _ShapeGridPage(
                        kinds: PresetShapeKind.shapes2D,
                        selectedKind: state.selectedShapeKind,
                        onSelect: notifier.setSelectedShapeKind,
                      ),
                      _ShapeGridPage(
                        kinds: PresetShapeKind.shapes3D,
                        selectedKind: state.selectedShapeKind,
                        onSelect: notifier.setSelectedShapeKind,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),

                // Page dot indicators (clickable)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var p = 0; p < 2; p++)
                      GestureDetector(
                        key: Key('shape_page_dot_$p'),
                        onTap: () => _goToPage(p),
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 3,
                          ),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            width: _currentPage == p ? 16 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: _currentPage == p
                                  ? const Color(0xFF60A5FA)
                                  : const Color(0xFF475569),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 7),

                // 2b. Parametric STEM Shapes section
                _StemShapesSection(state: state, notifier: notifier),
                const SizedBox(height: 7),

                // 3. Segmented Border Style (Solid, Dashed, Dotted)
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E131B),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF242D3E)),
                  ),
                  child: Row(
                    children: [
                      for (final lt in StrokeLineType.values)
                        Expanded(
                          child: _ShapeLineStyleSegment(
                            key: Key('shape_line_style_${lt.name}'),
                            lineType: lt,
                            label: localizedLineTypeLabel(l10n, lt),
                            selected: state.shapeLineStyle == lt,
                            onTap: () => notifier.setShapeLineStyle(lt),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 7),

                // 4. Border Width slider with `-` / `+` steppers
                PopoverStepperSlider(
                  label: l10n.shapePopoverBorderWidth,
                  valueText: '${state.shapeStrokeWidth.toStringAsFixed(1)} pt',
                  value: state.shapeStrokeWidth,
                  min: 1.0,
                  max: 12.0,
                  step: 0.5,
                  minusKey: const Key('shape_width_minus'),
                  plusKey: const Key('shape_width_plus'),
                  sliderKey: const Key('shape_width_slider'),
                  onChanged: notifier.setShapeStrokeWidth,
                ),

                const Divider(height: 12, color: Color(0xFF2B3548)),

                // 5. Border Color (9 swatches + custom + `+` + HSV wheel)
                Text(
                  l10n.shapePopoverBorderColor,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // 1st of 9 predefined swatches: Adaptive Ink
                    Tooltip(
                      message: l10n.shapePopoverAutoTooltip,
                      child: GestureDetector(
                        key: const Key('shape_border_color_adaptive'),
                        onTap: notifier.setAdaptiveShapeColor,
                        child: Container(
                          width: 25,
                          height: 25,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              stops: [0.5, 0.5],
                              colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                            ),
                            border: Border.all(
                              color: state.shapeColorFollowsTheme
                                  ? const Color(0xFF60A5FA)
                                  : Colors.white38,
                              width: state.shapeColorFollowsTheme ? 2.5 : 1.1,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Remaining 8 predefined swatches
                    for (final argb in EditorToolState.penPopoverFixedPalette)
                      _ShapeSwatchDot(
                        key: Key(
                          'shape_border_color_${argb.toRadixString(16)}',
                        ),
                        argb: argb,
                        selected:
                            !state.shapeColorFollowsTheme &&
                            state.shapeColorArgb == argb,
                        onTap: () => notifier.setShapeColor(argb),
                      ),
                    for (final customArgb in state.shapeCustomColors)
                      Tooltip(
                        message: l10n.penPopoverRemoveCustomColorHint,
                        child: _ShapeSwatchDot(
                          key: Key(
                            'shape_border_custom_${customArgb.toRadixString(16)}',
                          ),
                          argb: customArgb,
                          selected:
                              !state.shapeColorFollowsTheme &&
                              state.shapeColorArgb == customArgb,
                          onTap: () => notifier.setShapeColor(customArgb),
                          onLongPress: () =>
                              notifier.removeCustomShapeColor(customArgb),
                        ),
                      ),
                    _AddColorCircle(
                      key: const Key('shape_border_add_custom_color'),
                      tooltip: l10n.penPopoverAddCustomColorTooltip,
                      onTap: () =>
                          _openColorPicker(forFill: false, emphasizeSave: true),
                    ),
                    RainbowWheelButton(
                      key: const Key('shape_border_color_wheel'),
                      size: 25,
                      tooltip: l10n.penPopoverColorWheelTooltip,
                      onTap: () => _openColorPicker(
                        forFill: false,
                        emphasizeSave: false,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // 6. Fill Color (`No fill` + swatches + custom + HSV wheel)
                Text(
                  l10n.shapePopoverFillColor,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // No fill (`⊘`)
                    Tooltip(
                      message: l10n.shapePopoverNoFill,
                      child: GestureDetector(
                        key: const Key('shape_fill_none'),
                        onTap: () => notifier.setShapeFillColor(null),
                        child: Container(
                          width: 25,
                          height: 25,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E131B),
                            border: Border.all(
                              color: state.shapeFillColorArgb == null
                                  ? const Color(0xFF60A5FA)
                                  : Colors.white38,
                              width: state.shapeFillColorArgb == null
                                  ? 2.5
                                  : 1.1,
                            ),
                          ),
                          child: const Icon(
                            Icons.block_rounded,
                            size: 14,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                    ),
                    for (final argb in EditorToolState.penPopoverFixedPalette)
                      _ShapeSwatchDot(
                        key: Key('shape_fill_color_${argb.toRadixString(16)}'),
                        argb: argb,
                        selected: state.shapeFillColorArgb == argb,
                        onTap: () => notifier.setShapeFillColor(argb),
                      ),
                    for (final customArgb in state.shapeCustomColors)
                      _ShapeSwatchDot(
                        key: Key(
                          'shape_fill_custom_${customArgb.toRadixString(16)}',
                        ),
                        argb: customArgb,
                        selected: state.shapeFillColorArgb == customArgb,
                        onTap: () => notifier.setShapeFillColor(customArgb),
                        onLongPress: () =>
                            notifier.removeCustomShapeColor(customArgb),
                      ),
                    RainbowWheelButton(
                      key: const Key('shape_fill_color_wheel'),
                      size: 25,
                      tooltip: l10n.penPopoverColorWheelTooltip,
                      onTap: () =>
                          _openColorPicker(forFill: true, emphasizeSave: false),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShapeGridPage extends StatelessWidget {
  const _ShapeGridPage({
    required this.kinds,
    required this.selectedKind,
    required this.onSelect,
  });

  final List<PresetShapeKind> kinds;
  final PresetShapeKind selectedKind;
  final ValueChanged<PresetShapeKind> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final row1 = kinds.take(6).toList();
    final row2 = kinds.skip(6).take(6).toList();

    Widget buildRow(List<PresetShapeKind> rowKinds) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var col = 0; col < 6; col++) ...[
            if (col > 0) const SizedBox(width: 6),
            Expanded(
              child: col < rowKinds.length
                  ? _ShapeGridTile(
                      key: Key('shape_kind_${rowKinds[col].name}'),
                      kind: rowKinds[col],
                      tooltip: localizedShapeKindLabel(l10n, rowKinds[col]),
                      selected: selectedKind == rowKinds[col],
                      onTap: () => onSelect(rowKinds[col]),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ],
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Expanded(child: buildRow(row1)),
        const SizedBox(height: 6),
        Expanded(child: buildRow(row2)),
      ],
    );
  }
}

class _ShapeGridTile extends StatelessWidget {
  const _ShapeGridTile({
    super.key,
    required this.kind,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final PresetShapeKind kind;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFF2F3A4E),
              ),
            ),
            child: SizedBox.expand(
              child: CustomPaint(
                painter: _ShapeMiniPainter(
                  kind: kind,
                  strokeColorArgb: selected ? 0xFFFFFFFF : 0xFFCBD5E1,
                  strokeWidth: 1.6,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShapeMiniPainter extends CustomPainter {
  const _ShapeMiniPainter({
    required this.kind,
    required this.strokeColorArgb,
    required this.strokeWidth,
    this.fillColorArgb,
    this.lineStyle = StrokeLineType.solid,
    this.cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    this.bracketOrientation = CurlyBracketOrientation.left,
    this.polylineClosed = false,
  });

  final PresetShapeKind kind;
  final int strokeColorArgb;
  final double strokeWidth;
  final int? fillColorArgb;
  final StrokeLineType lineStyle;
  final CartesianAxesMode cartesianAxesMode;
  final CurlyBracketOrientation bracketOrientation;
  final bool polylineClosed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1.0 || size.height <= 1.0) return;
    ShapeVectorPainter.drawShape(
      canvas,
      bounds: Offset.zero & size,
      kind: kind,
      strokeColorArgb: strokeColorArgb,
      strokeWidth: strokeWidth,
      fillColorArgb: fillColorArgb,
      lineStyle: lineStyle,
      cartesianAxesMode: cartesianAxesMode,
      bracketOrientation: bracketOrientation,
      polylineClosed: polylineClosed,
    );
  }

  @override
  bool shouldRepaint(covariant _ShapeMiniPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.strokeColorArgb != strokeColorArgb ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.fillColorArgb != fillColorArgb ||
      oldDelegate.lineStyle != lineStyle ||
      oldDelegate.cartesianAxesMode != cartesianAxesMode ||
      oldDelegate.bracketOrientation != bracketOrientation ||
      oldDelegate.polylineClosed != polylineClosed;
}

class _StemShapesSection extends StatelessWidget {
  const _StemShapesSection({required this.state, required this.notifier});

  final EditorToolState state;
  final EditorToolNotifier notifier;

  String _bracketOrientationLabel(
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
    final selected = state.selectedShapeKind;

    return Container(
      key: const Key('shape_stem_section'),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF0E131B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF242D3E)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.shapeSectionStem,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF94A3B8),
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var i = 0; i < PresetShapeKind.shapesStem.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _StemShapeTile(
                    key:
                        PresetShapeKind.shapesStem[i] ==
                            PresetShapeKind.cartesianAxes
                        ? const Key('shape_stem_cartesianAxes')
                        : Key(
                            'shape_kind_${PresetShapeKind.shapesStem[i].name}',
                          ),
                    kind: PresetShapeKind.shapesStem[i],
                    label: localizedShapeKindLabel(
                      l10n,
                      PresetShapeKind.shapesStem[i],
                    ),
                    selected: selected == PresetShapeKind.shapesStem[i],
                    cartesianAxesMode: state.cartesianAxesMode,
                    bracketOrientation: state.curlyBracketOrientation,
                    polylineClosed: state.polylineClosed,
                    onTap: () => notifier.setSelectedShapeKind(
                      PresetShapeKind.shapesStem[i],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (selected == PresetShapeKind.cartesianAxes) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_axes_fourQuadrant'),
                    label: l10n.shapeAxesFourQuadrant,
                    selected:
                        state.cartesianAxesMode ==
                        CartesianAxesMode.fourQuadrant,
                    onTap: () => notifier.setCartesianAxesMode(
                      CartesianAxesMode.fourQuadrant,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_axes_firstQuadrant'),
                    label: l10n.shapeAxesFirstQuadrant,
                    selected:
                        state.cartesianAxesMode ==
                        CartesianAxesMode.firstQuadrant,
                    onTap: () => notifier.setCartesianAxesMode(
                      CartesianAxesMode.firstQuadrant,
                    ),
                  ),
                ),
              ],
            ),
          ] else if (selected == PresetShapeKind.curlyBracket) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                for (
                  var i = 0;
                  i < CurlyBracketOrientation.values.length;
                  i++
                ) ...[
                  if (i > 0) const SizedBox(width: 5),
                  Expanded(
                    child: _StemOptionChip(
                      key: Key(
                        'shape_bracket_${CurlyBracketOrientation.values[i].name}',
                      ),
                      label: _bracketOrientationLabel(
                        l10n,
                        CurlyBracketOrientation.values[i],
                      ),
                      selected:
                          state.curlyBracketOrientation ==
                          CurlyBracketOrientation.values[i],
                      onTap: () => notifier.setCurlyBracketOrientation(
                        CurlyBracketOrientation.values[i],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ] else if (selected == PresetShapeKind.polyline) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_polyline_open'),
                    label: l10n.shapePolylineOpen,
                    selected: !state.polylineClosed,
                    onTap: () => notifier.setPolylineClosed(false),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _StemOptionChip(
                    key: const Key('shape_polyline_closed'),
                    label: l10n.shapePolylineClosed,
                    selected: state.polylineClosed,
                    onTap: () => notifier.setPolylineClosed(true),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StemShapeTile extends StatelessWidget {
  const _StemShapeTile({
    super.key,
    required this.kind,
    required this.label,
    required this.selected,
    required this.cartesianAxesMode,
    required this.bracketOrientation,
    required this.polylineClosed,
    required this.onTap,
  });

  final PresetShapeKind kind;
  final String label;
  final bool selected;
  final CartesianAxesMode cartesianAxesMode;
  final CurlyBracketOrientation bracketOrientation;
  final bool polylineClosed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Material(
        color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFF2F3A4E),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 24,
                  width: 34,
                  child: CustomPaint(
                    painter: _ShapeMiniPainter(
                      kind: kind,
                      strokeColorArgb: selected ? 0xFFFFFFFF : 0xFFCBD5E1,
                      strokeWidth: 1.6,
                      cartesianAxesMode: cartesianAxesMode,
                      bracketOrientation: bracketOrientation,
                      polylineClosed: polylineClosed,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : const Color(0xFFCBD5E1),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StemOptionChip extends StatelessWidget {
  const _StemOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : const Color(0xFF2F3A4E),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}

class _PageTabChip extends StatelessWidget {
  const _PageTabChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFF1F2736),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : const Color(0xFF2F3A4E),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }
}

class _ShapeLineStyleSegment extends StatelessWidget {
  const _ShapeLineStyleSegment({
    super.key,
    required this.lineType,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final StrokeLineType lineType;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : const Color(0xFFCBD5E1);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 20,
              height: 10,
              child: CustomPaint(
                painter: _SegmentLinePainter(lineType: lineType, color: fg),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentLinePainter extends CustomPainter {
  const _SegmentLinePainter({required this.lineType, required this.color});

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
        canvas.drawLine(Offset(1, y), Offset(7, y), paint);
        canvas.drawLine(Offset(12, y), Offset(size.width - 1, y), paint);
      case StrokeLineType.dotted:
        paint.style = PaintingStyle.fill;
        for (final x in <double>[3, 10, 17]) {
          canvas.drawCircle(Offset(x, y), 1.5, paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _SegmentLinePainter oldDelegate) =>
      oldDelegate.lineType != lineType || oldDelegate.color != color;
}

class _ShapeSwatchDot extends StatelessWidget {
  const _ShapeSwatchDot({
    super.key,
    required this.argb,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final int argb;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final color = Color(argb);
    final isLight = color.computeLuminance() > 0.6;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: 25,
        height: 25,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : Colors.white30,
            width: selected ? 2.5 : 1.1,
          ),
        ),
        child: selected
            ? Icon(
                Icons.check_rounded,
                size: 13,
                color: isLight ? const Color(0xFF0F172A) : Colors.white,
              )
            : null,
      ),
    );
  }
}

class _AddColorCircle extends StatelessWidget {
  const _AddColorCircle({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(25),
        child: Container(
          width: 25,
          height: 25,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF1F2736),
            border: Border.all(color: const Color(0xFF475569), width: 1.2),
          ),
          child: const Icon(
            Icons.add_rounded,
            size: 15,
            color: Color(0xFFE2E8F0),
          ),
        ),
      ),
    );
  }
}
