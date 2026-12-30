// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_routing/palm_rejection_arbiter.dart';
import '../../rendering/tool_hover_cursor.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/zoombox_controller.dart';
import 'zoombox_page_objects_layer.dart';
import 'zoombox_panel_header.dart';
import 'zoombox_pointer_handler.dart';

export 'zoombox_panel_header.dart' show ZoomboxPanelLabels;

/// Docked magnified writing panel synchronized with [ZoomboxController].
///
/// Renders a live magnified view of [page] cropped to
/// [ZoomboxController.targetRect] (honoring [EditorPageSession.rotationQuarterTurns],
/// crisp vector ink with `useRasterCache: false`, and Zoombox-scaled PDF
/// backdrops) and routes writing/erasing/shape pointer events straight into
/// [EditorPageSession.canvasController] via [ZoomboxPointerHandler] with zero
/// `setState()` rebuilds on high-frequency pointer moves.
class ZoomboxPanel extends StatefulWidget {
  const ZoomboxPanel({
    super.key,
    required this.controller,
    required this.page,
    required this.toolState,
    required this.zoomNotifier,
    required this.resolveImageFile,
    required this.labels,
    required this.onClose,
    this.onSelectObject,
    this.onEraseAutoDeselect,
    this.stylusSideButtonController,
    this.palmRejectionArbiter,
    this.autoAdvanceDebounce = ZoomboxController.defaultAutoAdvanceDebounce,
    this.hiddenObjectIds = const <String>{},
  });

  final ZoomboxController controller;
  final EditorPageSession page;
  final EditorToolState toolState;
  final ValueNotifier<double> zoomNotifier;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ZoomboxPanelLabels labels;
  final VoidCallback onClose;
  final ValueChanged<String?>? onSelectObject;
  final VoidCallback? onEraseAutoDeselect;
  final StylusSideButtonController? stylusSideButtonController;
  final PalmRejectionArbiter? palmRejectionArbiter;
  final Duration autoAdvanceDebounce;
  final Set<String> hiddenObjectIds;

  @override
  State<ZoomboxPanel> createState() => _ZoomboxPanelState();
}

class _ZoomboxPanelState extends State<ZoomboxPanel> {
  static const Color _accentColor = Color(0xFF2563EB);

  late final ZoomboxPointerHandler _pointerHandler;
  late final ValueNotifier<double> _pdfScaleNotifier;

  @override
  void initState() {
    super.initState();
    _pdfScaleNotifier = ValueNotifier<double>(widget.controller.magnification);
    _pointerHandler = ZoomboxPointerHandler(
      readController: () => widget.controller,
      readPage: () => widget.page,
      readToolState: () => widget.toolState,
      readAutoAdvanceDebounce: () => widget.autoAdvanceDebounce,
      isMounted: () => mounted,
      readOnSelectObject: () => widget.onSelectObject,
      readOnEraseAutoDeselect: () => widget.onEraseAutoDeselect,
      stylusSideButtonController: widget.stylusSideButtonController,
      palmRejectionArbiter: widget.palmRejectionArbiter,
    );
  }

  void _syncPdfScale(double scale) {
    if (!scale.isFinite || scale <= 0.0) return;
    if ((_pdfScaleNotifier.value - scale).abs() <= 0.05) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if ((_pdfScaleNotifier.value - scale).abs() > 0.05) {
        _pdfScaleNotifier.value = scale;
      }
    });
  }

  @override
  void didUpdateWidget(covariant ZoomboxPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      _pointerHandler.clearHover(targetPage: oldWidget.page);
      _pointerHandler.cancelAutoAdvanceTimer();
      _pointerHandler.cancelActivePointer(oldWidget.page);
    } else if (oldWidget.toolState.readOnlyMode !=
            widget.toolState.readOnlyMode ||
        oldWidget.toolState.activeMode != widget.toolState.activeMode) {
      _pointerHandler.clearHover();
    }
  }

  @override
  void dispose() {
    _pointerHandler.dispose();
    _pdfScaleNotifier.dispose();
    super.dispose();
  }

  Widget _buildWritingSurface(BuildContext context) {
    final page = widget.page;
    final pageSize = Size(page.width, page.height);
    final dpr = View.maybeOf(context)?.devicePixelRatio ?? 1.5;

    final pageContentStack = ZoomboxPageContentStack(
      page: page,
      pdfReadingFilter: widget.toolState.pdfReadingFilter,
      zoomNotifier: widget.zoomNotifier,
      pdfZoomNotifier: _pdfScaleNotifier,
      devicePixelRatio: dpr,
      resolveImageFile: widget.resolveImageFile,
      hiddenObjectIds: widget.hiddenObjectIds,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final panelSize = constraints.biggest;
        return Listener(
          key: const Key('zoombox_writing_surface'),
          behavior: HitTestBehavior.opaque,
          onPointerHover: (e) =>
              _pointerHandler.handlePointerHover(e, panelSize),
          onPointerDown: (e) => _pointerHandler.handlePointerDown(e, panelSize),
          onPointerMove: (e) => _pointerHandler.handlePointerMove(e, panelSize),
          onPointerUp: (e) => _pointerHandler.handlePointerUp(e, panelSize),
          onPointerCancel: _pointerHandler.handlePointerCancel,
          child: MouseRegion(
            cursor: widget.toolState.readOnlyMode
                ? SystemMouseCursors.basic
                : SystemMouseCursors.precise,
            onExit: (_) => _pointerHandler.clearHover(),
            child: ClipRect(
              child: RepaintBoundary(
                child: ListenableBuilder(
                  listenable: widget.controller,
                  child: pageContentStack,
                  builder: (context, cachedPageStack) {
                    final ctrl = widget.controller;
                    final quarterTurns = page.rotationQuarterTurns;
                    final contentRect = ctrl.computePanelContentRect(
                      panelSize,
                      rotationQuarterTurns: quarterTurns,
                    );
                    final scale = ctrl.computePanelScale(
                      panelSize,
                      rotationQuarterTurns: quarterTurns,
                    );
                    _syncPdfScale(scale);
                    final transform = ctrl.computePageTransformMatrix(
                      panelSize,
                      rotationQuarterTurns: quarterTurns,
                    );
                    final autoAdvanceWidth =
                        contentRect.width * ctrl.autoAdvanceZoneFraction;

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: page.isDarkBackground
                              ? const Color(0xFF11151C)
                              : const Color(0xFFE9EDF4),
                        ),
                        Transform(
                          key: const Key('zoombox_page_transform'),
                          alignment: Alignment.topLeft,
                          transform: transform,
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: pageSize.width,
                            maxWidth: pageSize.width,
                            minHeight: pageSize.height,
                            maxHeight: pageSize.height,
                            child: cachedPageStack,
                          ),
                        ),
                        if (ctrl.autoAdvanceEnabled &&
                            contentRect.width > 0 &&
                            contentRect.height > 0)
                          Positioned(
                            left: contentRect.right - autoAdvanceWidth,
                            top: contentRect.top,
                            width: autoAdvanceWidth,
                            height: contentRect.height,
                            child: IgnorePointer(
                              child: Container(
                                key: const Key('zoombox_auto_advance_zone'),
                                decoration: BoxDecoration(
                                  color: _accentColor.withValues(alpha: 0.10),
                                  border: Border(
                                    left: BorderSide(
                                      color: _accentColor.withValues(
                                        alpha: 0.40,
                                      ),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.keyboard_double_arrow_right_rounded,
                                  size: 20,
                                  color: _accentColor.withValues(alpha: 0.45),
                                ),
                              ),
                            ),
                          ),
                        ToolHoverCursorOverlay(
                          key: const Key('zoombox_tool_hover_cursor'),
                          cursorListenable: _pointerHandler.toolHoverListenable,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final topBorderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.12);

    return Material(
      key: const Key('zoombox_panel'),
      elevation: 8,
      color: theme.colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: topBorderColor, width: 1.2)),
        ),
        child: Column(
          children: [
            ZoomboxPanelHeader(
              controller: widget.controller,
              labels: widget.labels,
              accentColor: _accentColor,
              onCancelAutoAdvance: _pointerHandler.cancelAutoAdvanceTimer,
              onClose: widget.onClose,
            ),
            Expanded(child: _buildWritingSurface(context)),
          ],
        ),
      ),
    );
  }
}
