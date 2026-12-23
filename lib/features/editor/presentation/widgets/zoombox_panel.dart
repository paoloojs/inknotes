// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_router.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../state/zoombox_controller.dart';
import 'page_objects_layer.dart';

/// Localized user-visible labels and tooltips for [ZoomboxPanel].
final class ZoomboxPanelLabels {
  const ZoomboxPanelLabels({
    required this.title,
    required this.moveLeftTooltip,
    required this.moveRightTooltip,
    required this.carriageReturnTooltip,
    required this.autoAdvanceTooltip,
    required this.autoAdvanceLabel,
    required this.zoomOutTooltip,
    required this.zoomInTooltip,
    required this.closeTooltip,
  });

  final String title;
  final String moveLeftTooltip;
  final String moveRightTooltip;
  final String carriageReturnTooltip;
  final String autoAdvanceTooltip;
  final String autoAdvanceLabel;
  final String zoomOutTooltip;
  final String zoomInTooltip;
  final String closeTooltip;
}

/// Docked magnified writing panel synchronized with [ZoomboxController].
///
/// Renders a live magnified view of [page] cropped to
/// [ZoomboxController.targetRect] using the page's exact rendering layers
/// (PDF, template, image rasters, highlighters, active highlighter, pens,
/// active overlay, and laser), and routes writing/erasing pointer events
/// straight into [EditorPageSession.canvasController] with zero `setState()`
/// rebuilds on high-frequency pointer moves.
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
    this.onEraseAutoDeselect,
    this.autoAdvanceDebounce = ZoomboxController.defaultAutoAdvanceDebounce,
  });

  final ZoomboxController controller;
  final EditorPageSession page;
  final EditorToolState toolState;
  final ValueNotifier<double> zoomNotifier;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ZoomboxPanelLabels labels;
  final VoidCallback onClose;
  final VoidCallback? onEraseAutoDeselect;
  final Duration autoAdvanceDebounce;

  @override
  State<ZoomboxPanel> createState() => _ZoomboxPanelState();
}

class _ZoomboxPanelState extends State<ZoomboxPanel> {
  static const Color _accentColor = Color(0xFF2563EB);

  int? _activePointerId;
  EditorActiveMode? _activePointerMode;
  Timer? _autoAdvanceTimer;

  static bool _isStylusKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  void _cancelAutoAdvanceTimer() {
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;
  }

  void _scheduleAutoAdvance() {
    _cancelAutoAdvanceTimer();
    _autoAdvanceTimer = Timer(widget.autoAdvanceDebounce, () {
      _autoAdvanceTimer = null;
      if (!mounted) return;
      if (widget.controller.isEnabled && widget.controller.autoAdvanceEnabled) {
        widget.controller.advanceOrCarriageReturn();
      }
    });
  }

  double _computeScale(Size panelSize) {
    final target = widget.controller.targetRect;
    final content = widget.controller.computePanelContentRect(panelSize);
    if (target.width > 0 && content.width > 0) {
      return content.width / target.width;
    }
    return widget.controller.magnification;
  }

  void _handlePointerDown(PointerDownEvent event, Size panelSize) {
    _cancelAutoAdvanceTimer();
    final toolState = widget.toolState;
    if (toolState.readOnlyMode) return;

    final kind = event.kind;
    if (kind == PointerDeviceKind.touch && toolState.rejectTouchForDrawing) {
      widget.page.canvasController.recordRejectedTouch();
      return;
    }
    if (kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }

    final isStylus = _isStylusKind(kind);
    if (_activePointerId != null && _activePointerId != event.pointer) {
      if (isStylus) {
        widget.page.canvasController.cancelPointer(_activePointerId!);
        _activePointerId = null;
        _activePointerMode = null;
      } else {
        return;
      }
    }

    final pageOffset = widget.controller.panelToPage(
      event.localPosition,
      panelSize,
    );
    final scale = _computeScale(panelSize);
    final forceEraser = kind == PointerDeviceKind.invertedStylus;

    _activePointerId = event.pointer;
    _activePointerMode = toolState.activeMode;

    widget.page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: InputRouter.normalizePressure(event),
      hasHardwarePressure: InputRouter.hasHardwarePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: kind,
      toolState: toolState,
      forceEraser: forceEraser,
      zoom: scale,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );

    if (widget.page.canvasController.activePointerId == null) {
      _activePointerId = null;
      _activePointerMode = null;
    }
  }

  void _handlePointerMove(PointerMoveEvent event, Size panelSize) {
    if (_activePointerId != event.pointer) return;
    final pageOffset = widget.controller.panelToPage(
      event.localPosition,
      panelSize,
    );
    widget.page.canvasController.updatePointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: InputRouter.normalizePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: event.kind,
      rawPressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
    );
  }

  void _handlePointerUp(PointerUpEvent event, Size panelSize) {
    if (_activePointerId != event.pointer) return;
    final startedMode = _activePointerMode;
    _activePointerId = null;
    _activePointerMode = null;

    final pageOffset = widget.controller.panelToPage(
      event.localPosition,
      panelSize,
    );
    widget.page.canvasController.endPointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: InputRouter.normalizePressure(event),
      tiltX: event.tilt,
      tiltY: event.orientation,
      timestampMicros: event.timeStamp.inMicroseconds,
    );

    final toolState = widget.toolState;
    if (toolState.eraserAutoDeselect &&
        (startedMode == EditorActiveMode.strokeEraser ||
            toolState.activeMode == EditorActiveMode.strokeEraser)) {
      widget.onEraseAutoDeselect?.call();
    }

    final effectiveMode = startedMode ?? toolState.activeMode;
    final isWritingTool =
        effectiveMode.isPenTool ||
        effectiveMode == EditorActiveMode.highlighter;
    if (widget.controller.autoAdvanceEnabled &&
        isWritingTool &&
        widget.controller.isPointInAutoAdvanceZone(
          event.localPosition,
          panelSize,
        )) {
      _scheduleAutoAdvance();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (_activePointerId != event.pointer) return;
    _activePointerId = null;
    _activePointerMode = null;
    widget.page.canvasController.cancelPointer(event.pointer);
  }

  @override
  void didUpdateWidget(covariant ZoomboxPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      _cancelAutoAdvanceTimer();
      final activeId = _activePointerId;
      if (activeId != null) {
        oldWidget.page.canvasController.cancelPointer(activeId);
        _activePointerId = null;
        _activePointerMode = null;
      }
    }
  }

  @override
  void dispose() {
    _cancelAutoAdvanceTimer();
    final activeId = _activePointerId;
    if (activeId != null) {
      widget.page.canvasController.cancelPointer(activeId);
      _activePointerId = null;
      _activePointerMode = null;
    }
    super.dispose();
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.10);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final autoAdvanceOn = ctrl.autoAdvanceEnabled;
        final magLabel = '${ctrl.magnification.toStringAsFixed(1)}×';

        return Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(
              alpha: isDark ? 0.65 : 0.85,
            ),
            border: Border(bottom: BorderSide(color: dividerColor)),
          ),
          child: Row(
            children: [
              Icon(Icons.zoom_in_rounded, size: 16, color: colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                widget.labels.title,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  magLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_left'),
                          icon: Icons.chevron_left_rounded,
                          tooltip: widget.labels.moveLeftTooltip,
                          onTap: () {
                            _cancelAutoAdvanceTimer();
                            ctrl.advanceLeft();
                          },
                        ),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_right'),
                          icon: Icons.chevron_right_rounded,
                          tooltip: widget.labels.moveRightTooltip,
                          onTap: () {
                            _cancelAutoAdvanceTimer();
                            ctrl.advanceRight();
                          },
                        ),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_return'),
                          icon: Icons.keyboard_return_rounded,
                          tooltip: widget.labels.carriageReturnTooltip,
                          onTap: () {
                            _cancelAutoAdvanceTimer();
                            ctrl.carriageReturn();
                          },
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: widget.labels.autoAdvanceTooltip,
                          child: InkWell(
                            key: const Key('zoombox_btn_auto_advance'),
                            onTap: () {
                              _cancelAutoAdvanceTimer();
                              ctrl.toggleAutoAdvance();
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: autoAdvanceOn
                                    ? _accentColor.withValues(alpha: 0.18)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: autoAdvanceOn
                                      ? _accentColor
                                      : dividerColor,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.fast_forward_rounded,
                                    size: 14,
                                    color: autoAdvanceOn
                                        ? _accentColor
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    widget.labels.autoAdvanceLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: autoAdvanceOn
                                          ? _accentColor
                                          : colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_zoom_out'),
                          icon: Icons.remove_rounded,
                          tooltip: widget.labels.zoomOutTooltip,
                          onTap: ctrl.zoomOut,
                        ),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_zoom_in'),
                          icon: Icons.add_rounded,
                          tooltip: widget.labels.zoomInTooltip,
                          onTap: ctrl.zoomIn,
                        ),
                        const SizedBox(width: 4),
                        _ZoomboxIconButton(
                          key: const Key('zoombox_btn_close'),
                          icon: Icons.close_rounded,
                          tooltip: widget.labels.closeTooltip,
                          onTap: widget.onClose,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWritingSurface(BuildContext context) {
    final page = widget.page;
    final pageSize = Size(page.width, page.height);
    final dpr = View.maybeOf(context)?.devicePixelRatio ?? 1.5;

    final pageContentStack = SizedBox(
      width: pageSize.width,
      height: pageSize.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (page.hasPdf)
            RepaintBoundary(
              child: PdfPageLayer(
                key: ValueKey('zoombox_pdf_${page.id}'),
                document: page.pdfDocument!,
                pageNumber: page.pdfPageNumber!,
                pageWidth: page.width,
                pageHeight: page.height,
                zoomNotifier: widget.zoomNotifier,
                readingFilter: widget.toolState.pdfReadingFilter,
              ),
            ),
          if (!page.hasPdf || page.template != PaperTemplate.blank)
            RepaintBoundary(
              child: CustomPaint(
                size: pageSize,
                painter: PaperTemplatePainter(
                  style: page.style,
                  drawPaperFill: !page.hasPdf,
                ),
              ),
            ),
          RepaintBoundary(
            child: PageImageRasterLayer(
              page: page,
              resolveImageFile: widget.resolveImageFile,
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              size: pageSize,
              painter: CommittedInkPainter(
                controller: page.canvasController,
                isDarkBackground: page.isDarkBackground,
                layer: CommittedInkLayer.highlightersOnly,
                zoomListenable: widget.zoomNotifier,
                devicePixelRatio: dpr,
                useRasterCache: true,
              ),
            ),
          ),
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                size: pageSize,
                painter: ActiveHighlighterPainter(
                  controller: page.canvasController,
                  isDarkBackground: page.isDarkBackground,
                ),
              ),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              size: pageSize,
              painter: CommittedInkPainter(
                controller: page.canvasController,
                isDarkBackground: page.isDarkBackground,
                layer: CommittedInkLayer.pensOnly,
                zoomListenable: widget.zoomNotifier,
                devicePixelRatio: dpr,
                useRasterCache: true,
              ),
            ),
          ),
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                size: pageSize,
                painter: ActiveOverlayPainter(
                  controller: page.canvasController,
                  isDarkBackground: page.isDarkBackground,
                  includeHighlighter: false,
                ),
              ),
            ),
          ),
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                size: pageSize,
                painter: LaserOverlayPainter(controller: page.canvasController),
              ),
            ),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final panelSize = constraints.biggest;
        return Listener(
          key: const Key('zoombox_writing_surface'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _handlePointerDown(e, panelSize),
          onPointerMove: (e) => _handlePointerMove(e, panelSize),
          onPointerUp: (e) => _handlePointerUp(e, panelSize),
          onPointerCancel: _handlePointerCancel,
          child: MouseRegion(
            cursor: widget.toolState.readOnlyMode
                ? SystemMouseCursors.basic
                : SystemMouseCursors.precise,
            child: ClipRect(
              child: RepaintBoundary(
                child: ListenableBuilder(
                  listenable: widget.controller,
                  child: pageContentStack,
                  builder: (context, cachedPageStack) {
                    final ctrl = widget.controller;
                    final target = ctrl.targetRect;
                    final contentRect = ctrl.computePanelContentRect(panelSize);
                    final scale = target.width > 0 && contentRect.width > 0
                        ? contentRect.width / target.width
                        : 1.0;
                    final tx = contentRect.left - target.left * scale;
                    final ty = contentRect.top - target.top * scale;
                    final transform = Matrix4.identity()
                      ..translateByDouble(tx, ty, 0.0, 1.0)
                      ..scaleByDouble(scale, scale, 1.0, 1.0);

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: page.isDarkBackground
                              ? const Color(0xFF11151C)
                              : const Color(0xFFE9EDF4),
                        ),
                        Transform(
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
                        if (ctrl.autoAdvanceEnabled && panelSize.width > 0)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            right: 0,
                            width:
                                panelSize.width * ctrl.autoAdvanceZoneFraction,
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
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Icon(
                                      Icons.keyboard_double_arrow_right_rounded,
                                      size: 20,
                                      color: _accentColor.withValues(
                                        alpha: 0.45,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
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
            _buildHeader(context),
            Expanded(child: _buildWritingSurface(context)),
          ],
        ),
      ),
    );
  }
}

class _ZoomboxIconButton extends StatelessWidget {
  const _ZoomboxIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            icon,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
