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
import '../../rendering/tool_hover_cursor.dart';
import '../../state/zoombox_controller.dart';
import 'zoombox_page_objects_layer.dart';
import 'zoombox_panel_header.dart';

export 'zoombox_panel_header.dart' show ZoomboxPanelLabels;

/// Docked magnified writing panel synchronized with [ZoomboxController].
///
/// Renders a live magnified view of [page] cropped to
/// [ZoomboxController.targetRect] using the page's exact rendering layers
/// (PDF, template, image rasters beneath ink, highlighters, active highlighter,
/// pens, strict read-through non-image page objects above committed ink, active
/// overlay, and laser), and routes writing/erasing pointer events straight into
/// [EditorPageSession.canvasController] with zero `setState()` rebuilds on
/// high-frequency pointer moves.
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
    this.hiddenObjectIds = const <String>{},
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
  final Set<String> hiddenObjectIds;

  @override
  State<ZoomboxPanel> createState() => _ZoomboxPanelState();
}

class _ZoomboxPanelState extends State<ZoomboxPanel> {
  static const Color _accentColor = Color(0xFF2563EB);

  int? _activePointerId;
  EditorActiveMode? _activePointerMode;
  Timer? _autoAdvanceTimer;
  final ValueNotifier<ToolHoverCursorState?> _toolHover =
      ValueNotifier<ToolHoverCursorState?>(null);
  bool _hasEraserHover = false;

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

  void _clearHover({EditorPageSession? targetPage}) {
    if (_toolHover.value != null) _toolHover.value = null;
    if (_hasEraserHover) {
      _hasEraserHover = false;
      (targetPage ?? widget.page).canvasController.clearEraserHover();
    }
  }

  static double _finite(double v, [double fallback = 0.0]) =>
      v.isFinite ? v : fallback;

  void _handlePointerHover(PointerHoverEvent event, Size panelSize) {
    if (!event.localPosition.isFinite) return;
    final ts = widget.toolState;
    if (ts.readOnlyMode || _activePointerId != null) {
      _clearHover();
      return;
    }
    if (ts.activeMode == EditorActiveMode.strokeEraser ||
        event.kind == PointerDeviceKind.invertedStylus) {
      if (_toolHover.value != null) _toolHover.value = null;
      final pt = widget.controller.panelToPage(event.localPosition, panelSize);
      _hasEraserHover = true;
      widget.page.canvasController.updateEraserHover(
        Vec2(pt.dx, pt.dy),
        radius: ts.eraserRadius,
        mode: ts.eraserMode,
      );
      return;
    }
    if (_hasEraserHover) {
      _hasEraserHover = false;
      widget.page.canvasController.clearEraserHover();
    }
    final nextHover = ToolHoverCursorGeometry.fromToolState(
      viewportPosition: event.localPosition,
      toolState: ts,
      zoom: _computeScale(panelSize),
      isDarkBackground:
          widget.page.isDarkBackground ||
          (widget.page.hasPdf && ts.pdfReadingFilter == PdfReadingFilter.night),
    );
    if (_toolHover.value != nextHover) _toolHover.value = nextHover;
  }

  void _handlePointerDown(PointerDownEvent event, Size panelSize) {
    if (!event.localPosition.isFinite) return;
    _clearHover();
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
    if (!pageOffset.isFinite) return;
    final rawScale = _computeScale(panelSize);
    _activePointerId = event.pointer;
    _activePointerMode = toolState.activeMode;
    widget.page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: InputRouter.normalizePressure(event),
      hasHardwarePressure: InputRouter.hasHardwarePressure(event),
      tiltX: _finite(event.tilt),
      tiltY: _finite(event.orientation),
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: kind,
      toolState: toolState,
      forceEraser: kind == PointerDeviceKind.invertedStylus,
      zoom: (rawScale.isFinite && rawScale > 0) ? rawScale : 1.0,
      rawPressure: event.pressure.isFinite ? event.pressure : null,
      pressureMin: _finite(event.pressureMin),
      pressureMax: _finite(event.pressureMax, 1.0),
    );
    if (widget.page.canvasController.activePointerId != event.pointer) {
      _activePointerId = null;
      _activePointerMode = null;
    }
  }

  void _handlePointerMove(PointerMoveEvent event, Size panelSize) {
    if (_activePointerId != event.pointer || !event.localPosition.isFinite) {
      return;
    }
    final pageOffset = widget.controller.panelToPage(
      event.localPosition,
      panelSize,
    );
    if (!pageOffset.isFinite) return;
    widget.page.canvasController.updatePointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: InputRouter.normalizePressure(event),
      tiltX: _finite(event.tilt),
      tiltY: _finite(event.orientation),
      timestampMicros: event.timeStamp.inMicroseconds,
      kind: event.kind,
      rawPressure: event.pressure.isFinite ? event.pressure : null,
      pressureMin: _finite(event.pressureMin),
      pressureMax: _finite(event.pressureMax, 1.0),
    );
  }

  void _handlePointerUp(PointerUpEvent event, Size panelSize) {
    if (_activePointerId != event.pointer) return;
    if (!event.localPosition.isFinite) {
      _cancelActivePointer(widget.page);
      return;
    }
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
      tiltX: _finite(event.tilt),
      tiltY: _finite(event.orientation),
      timestampMicros: event.timeStamp.inMicroseconds,
    );
    final style = widget.toolState;
    if (style.eraserAutoDeselect &&
        (startedMode == EditorActiveMode.strokeEraser ||
            style.activeMode == EditorActiveMode.strokeEraser)) {
      widget.onEraseAutoDeselect?.call();
    }
    final effectiveMode = startedMode ?? style.activeMode;
    final isWriting =
        effectiveMode.isPenTool ||
        effectiveMode == EditorActiveMode.highlighter;
    if (widget.controller.autoAdvanceEnabled &&
        isWriting &&
        widget.controller.isPointInAutoAdvanceZone(
          event.localPosition,
          panelSize,
        )) {
      _scheduleAutoAdvance();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (_activePointerId == event.pointer) _cancelActivePointer(widget.page);
  }

  void _cancelActivePointer(EditorPageSession page) {
    final activeId = _activePointerId;
    if (activeId == null) return;
    page.canvasController.cancelPointer(activeId);
    _activePointerId = null;
    _activePointerMode = null;
  }

  @override
  void didUpdateWidget(covariant ZoomboxPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      _clearHover(targetPage: oldWidget.page);
      _cancelAutoAdvanceTimer();
      _cancelActivePointer(oldWidget.page);
    } else if (oldWidget.toolState.readOnlyMode !=
            widget.toolState.readOnlyMode ||
        oldWidget.toolState.activeMode != widget.toolState.activeMode) {
      _clearHover();
    }
  }

  @override
  void dispose() {
    _clearHover();
    _toolHover.dispose();
    _cancelAutoAdvanceTimer();
    _cancelActivePointer(widget.page);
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
          onPointerHover: (e) => _handlePointerHover(e, panelSize),
          onPointerDown: (e) => _handlePointerDown(e, panelSize),
          onPointerMove: (e) => _handlePointerMove(e, panelSize),
          onPointerUp: (e) => _handlePointerUp(e, panelSize),
          onPointerCancel: _handlePointerCancel,
          child: MouseRegion(
            cursor: widget.toolState.readOnlyMode
                ? SystemMouseCursors.basic
                : SystemMouseCursors.precise,
            onExit: (_) => _clearHover(),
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
                          cursorListenable: _toolHover,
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
              onCancelAutoAdvance: _cancelAutoAdvanceTimer,
              onClose: widget.onClose,
            ),
            Expanded(child: _buildWritingSurface(context)),
          ],
        ),
      ),
    );
  }
}
