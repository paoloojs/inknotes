// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_objects.dart';
import '../../state/editor_providers.dart';
import 'shape_settings/shape_color_sections.dart';
import 'shape_settings/shape_grid_section.dart';
import 'shape_settings/shape_settings_preview.dart';
import 'shape_settings/shape_stem_section.dart';
import 'shape_settings/shape_style_controls.dart';

/// Complete dark floating popover for the extended 2D/3D STEM Shapes tool:
/// - Live shape preview reflecting shape, border style, border width, border
///   color, and fill color.
/// - 2-page 6x2 shape grid (Page 1: 12 2D shapes; Page 2: 9 3D STEM solids)
///   with swipe and clickable page-dot indicators.
/// - Parametric STEM shapes strip with contextual axes/bracket/polyline options.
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

  static IconData iconFor(PresetShapeKind kind) => shapeIconForKind(kind);

  @override
  State<ShapeSettingsPopover> createState() => _ShapeSettingsPopoverState();
}

class _ShapeSettingsPopoverState extends State<ShapeSettingsPopover> {
  late final PageController _pageController;
  late int _currentPage;

  @override
  void initState() {
    super.initState();
    _currentPage = initialShapeGridPageForKind(widget.state.selectedShapeKind);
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
    final state = widget.state;
    final notifier = widget.notifier;

    final previewStrokeArgb = resolveShapePreviewStrokeArgb(
      followsTheme: state.shapeColorFollowsTheme,
      strokeColorArgb: state.shapeColorArgb,
    );

    final maxWidth = computeShapePopoverMaxWidth(
      MediaQuery.sizeOf(context).width,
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
                ShapePopoverHeader(
                  currentPage: _currentPage,
                  onSelectPage: _goToPage,
                  onClose: widget.onClose,
                ),
                const SizedBox(height: 7),
                ShapeLivePreviewCard(
                  kind: state.selectedShapeKind,
                  strokeColorArgb: previewStrokeArgb,
                  strokeWidth: state.shapeStrokeWidth,
                  fillColorArgb: state.shapeFillColorArgb,
                  lineStyle: state.shapeLineStyle,
                  cartesianAxesMode: state.cartesianAxesMode,
                  bracketOrientation: state.curlyBracketOrientation,
                  polylineClosed: state.polylineClosed,
                ),
                const SizedBox(height: 7),
                ShapeGridPager(
                  pageController: _pageController,
                  currentPage: _currentPage,
                  selectedKind: state.selectedShapeKind,
                  onPageChanged: (p) => setState(() => _currentPage = p),
                  onSelectPage: _goToPage,
                  onSelectKind: notifier.setSelectedShapeKind,
                ),
                const SizedBox(height: 7),
                ShapeStemSection(state: state, notifier: notifier),
                const SizedBox(height: 7),
                ShapeLineStyleSelector(
                  selectedStyle: state.shapeLineStyle,
                  onSelect: notifier.setShapeLineStyle,
                ),
                const SizedBox(height: 7),
                ShapeBorderWidthControl(
                  strokeWidth: state.shapeStrokeWidth,
                  onChanged: notifier.setShapeStrokeWidth,
                ),
                const Divider(height: 12, color: Color(0xFF2B3548)),
                ShapeBorderColorSection(
                  followsTheme: state.shapeColorFollowsTheme,
                  selectedColorArgb: state.shapeColorArgb,
                  customColors: state.shapeCustomColors,
                  onSelectAdaptive: notifier.setAdaptiveShapeColor,
                  onSelectColor: notifier.setShapeColor,
                  onRemoveCustomColor: notifier.removeCustomShapeColor,
                  onOpenAddCustomPicker: () =>
                      _openColorPicker(forFill: false, emphasizeSave: true),
                  onOpenColorWheel: () =>
                      _openColorPicker(forFill: false, emphasizeSave: false),
                ),
                const SizedBox(height: 10),
                ShapeFillColorSection(
                  selectedFillColorArgb: state.shapeFillColorArgb,
                  customColors: state.shapeCustomColors,
                  onSelectFillColor: notifier.setShapeFillColor,
                  onRemoveCustomColor: notifier.removeCustomShapeColor,
                  onOpenColorWheel: () =>
                      _openColorPicker(forFill: true, emphasizeSave: false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
