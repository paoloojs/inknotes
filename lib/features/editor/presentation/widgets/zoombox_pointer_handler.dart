// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/input_routing/page_object_routing_helper.dart';
import '../../rendering/input_routing/palm_rejection_arbiter.dart';
import '../../rendering/tool_hover_cursor.dart';
import '../../state/tools/stylus_side_button_controller.dart';
import '../../state/zoombox_controller.dart';

/// Encapsulates pointer, hover, palm-rejection, stylus side-button, callback
/// binding, and auto-advance handling for [ZoomboxPanel].
final class ZoomboxPointerHandler {
  ZoomboxPointerHandler({
    required this.readController,
    required this.readPage,
    required this.readToolState,
    required this.readAutoAdvanceDebounce,
    required this.isMounted,
    this.readOnSelectObject,
    this.readOnEraseAutoDeselect,
    StylusSideButtonController? stylusSideButtonController,
    PalmRejectionArbiter? palmRejectionArbiter,
  }) : _ownsStylusController = stylusSideButtonController == null,
       _stylusSideButtonController =
           stylusSideButtonController ?? StylusSideButtonController(),
       _palmRejection = palmRejectionArbiter ?? PalmRejectionArbiter();

  final ZoomboxController Function() readController;
  final EditorPageSession Function() readPage;
  final EditorToolState Function() readToolState;
  final Duration Function() readAutoAdvanceDebounce;
  final bool Function() isMounted;
  final ValueChanged<String?>? Function()? readOnSelectObject;
  final VoidCallback? Function()? readOnEraseAutoDeselect;

  final bool _ownsStylusController;
  final StylusSideButtonController _stylusSideButtonController;
  final PalmRejectionArbiter _palmRejection;

  final ValueNotifier<ToolHoverCursorState?> _toolHover =
      ValueNotifier<ToolHoverCursorState?>(null);

  int? _activePointerId;
  EditorActiveMode? _activePointerMode;
  bool _activePointerIsStylus = false;
  Timer? _autoAdvanceTimer;
  bool _hasEraserHover = false;
  bool _hasPolylineHover = false;

  ValueListenable<ToolHoverCursorState?> get toolHoverListenable => _toolHover;
  PalmRejectionArbiter get palmRejection => _palmRejection;

  static double _finite(double v, [double fallback = 0.0]) =>
      v.isFinite ? v : fallback;

  void cancelAutoAdvanceTimer() {
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;
  }

  void _scheduleAutoAdvance() {
    cancelAutoAdvanceTimer();
    _autoAdvanceTimer = Timer(readAutoAdvanceDebounce(), () {
      _autoAdvanceTimer = null;
      if (!isMounted()) return;
      final ctrl = readController();
      if (ctrl.isEnabled && ctrl.autoAdvanceEnabled) {
        ctrl.advanceOrCarriageReturn();
      }
    });
  }

  void clearHover({EditorPageSession? targetPage}) {
    if (_toolHover.value != null) _toolHover.value = null;
    final page = targetPage ?? readPage();
    if (_hasEraserHover) {
      _hasEraserHover = false;
      if (!page.canvasController.isDisposed) {
        page.canvasController.clearEraserHover();
      }
    }
    if (_hasPolylineHover) {
      _hasPolylineHover = false;
      if (!page.canvasController.isDisposed) {
        page.canvasController.polylineDraft.updateHover(null);
      }
    }
  }

  void handlePointerHover(PointerHoverEvent event, Size panelSize) {
    if (!event.localPosition.isFinite) return;
    final page = readPage();
    final ctrl = readController();
    final baseTs = readToolState();
    final isStylus = PalmRejectionArbiter.isStylusKind(event.kind);

    if (isStylus) {
      _palmRejection.recordStylusActivity(event.timeStamp.inMicroseconds);
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: baseTs.stylusSideButtonAction,
        binding: baseTs.stylusButtonBinding,
        readOnly: baseTs.readOnlyMode,
      );
    }

    final ts = isStylus
        ? _stylusSideButtonController.effectiveToolState(baseTs)
        : baseTs;

    if (ts.readOnlyMode || _activePointerId != null) {
      clearHover();
      return;
    }

    final quarterTurns = page.rotationQuarterTurns;
    if (ts.activeMode == EditorActiveMode.shape &&
        ts.selectedShapeKind == PresetShapeKind.polyline) {
      if (_toolHover.value != null) _toolHover.value = null;
      if (_hasEraserHover) {
        _hasEraserHover = false;
        page.canvasController.clearEraserHover();
      }
      final pt = ctrl.panelToPage(
        event.localPosition,
        panelSize,
        rotationQuarterTurns: quarterTurns,
      );
      _hasPolylineHover = true;
      page.canvasController.polylineDraft.updateHover(Vec2(pt.dx, pt.dy));
      return;
    }

    if (_hasPolylineHover) {
      _hasPolylineHover = false;
      page.canvasController.polylineDraft.updateHover(null);
    }

    if (ts.activeMode == EditorActiveMode.strokeEraser ||
        event.kind == PointerDeviceKind.invertedStylus) {
      if (_toolHover.value != null) _toolHover.value = null;
      final pt = ctrl.panelToPage(
        event.localPosition,
        panelSize,
        rotationQuarterTurns: quarterTurns,
      );
      _hasEraserHover = true;
      page.canvasController.updateEraserHover(
        Vec2(pt.dx, pt.dy),
        radius: ts.eraserRadius,
        mode: ts.eraserMode,
      );
      return;
    }

    if (_hasEraserHover) {
      _hasEraserHover = false;
      page.canvasController.clearEraserHover();
    }

    final nextHover = ToolHoverCursorGeometry.fromToolState(
      viewportPosition: event.localPosition,
      toolState: ts,
      zoom: ctrl.computePanelScale(
        panelSize,
        rotationQuarterTurns: quarterTurns,
      ),
      isDarkBackground:
          page.isDarkBackground ||
          (page.hasPdf && ts.pdfReadingFilter == PdfReadingFilter.night),
      pageRotationQuarterTurns: quarterTurns,
    );
    if (_toolHover.value != nextHover) _toolHover.value = nextHover;
  }

  void handlePointerDown(PointerDownEvent event, Size panelSize) {
    if (!event.localPosition.isFinite) return;
    clearHover();
    cancelAutoAdvanceTimer();

    final page = readPage();
    final ctrl = readController();
    final baseToolState = readToolState();
    if (baseToolState.readOnlyMode) return;

    final kind = event.kind;
    final isStylus = PalmRejectionArbiter.isStylusKind(kind);
    final nowMicros = event.timeStamp.inMicroseconds;

    if (kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }

    if (isStylus) {
      _palmRejection.recordStylusActivity(nowMicros);
      _stylusSideButtonController.updateFromPointerButtons(
        buttons: event.buttons,
        configuredAction: baseToolState.stylusSideButtonAction,
        binding: baseToolState.stylusButtonBinding,
        readOnly: baseToolState.readOnlyMode,
      );
      if (_palmRejection.shouldPreemptActivePointer(
        activePointerId: _activePointerId,
        incomingStylusPointerId: event.pointer,
      )) {
        cancelActivePointer(page);
      }
    } else if (kind == PointerDeviceKind.touch) {
      final decision = _palmRejection.classifyTouchDown(
        nowMicros: nowMicros,
        palmCooldownMs: baseToolState.palmCooldownMs,
        rejectTouchForDrawing: baseToolState.rejectTouchForDrawing,
      );
      if (decision != TouchDownDecision.allowDrawing) {
        page.canvasController.recordRejectedTouch();
        return;
      }
      if (_activePointerId != null && _activePointerId != event.pointer) {
        return;
      }
    } else if (_activePointerId != null && _activePointerId != event.pointer) {
      return;
    }

    final effectiveToolState = isStylus
        ? _stylusSideButtonController.effectiveToolState(baseToolState)
        : baseToolState;
    final forceEraser =
        kind == PointerDeviceKind.invertedStylus ||
        (isStylus &&
            _stylusSideButtonController.currentLatch ==
                StylusSideButtonAction.eraser);

    // Filter non-drawing object tools (TextBox, StickyNote, StudyTape,
    // InternalLink) so they never fall through to StrokeSession and draw ink.
    if (!forceEraser &&
        DeferredTapSpawnController.isTapSpawnMode(
          effectiveToolState.activeMode,
        )) {
      return;
    }

    // Bind shape commit and erase-completion callbacks even on untouched pages
    // (single source of truth for onEraseAutoDeselect — no duplicate call).
    PageObjectRoutingHelper.bindPageCallbacks(
      page: page,
      readToolState: readToolState,
      onSelectObject: readOnSelectObject?.call(),
      onClearHoverCursor: clearHover,
      onEraseAutoDeselect: readOnEraseAutoDeselect?.call(),
    );

    final quarterTurns = page.rotationQuarterTurns;
    final pageOffset = ctrl.panelToPage(
      event.localPosition,
      panelSize,
      rotationQuarterTurns: quarterTurns,
    );
    if (!pageOffset.isFinite) return;

    final rawScale = ctrl.computePanelScale(
      panelSize,
      rotationQuarterTurns: quarterTurns,
    );
    _activePointerId = event.pointer;
    _activePointerMode = effectiveToolState.activeMode;
    _activePointerIsStylus = isStylus;
    if (isStylus) {
      _palmRejection.engageStylusLock();
    }

    page.canvasController.startPointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: PalmRejectionArbiter.normalizePressure(event),
      hasHardwarePressure: PalmRejectionArbiter.hasHardwarePressure(event),
      tiltX: _finite(event.tilt),
      tiltY: _finite(event.orientation),
      timestampMicros: nowMicros,
      kind: kind,
      toolState: effectiveToolState,
      forceEraser: forceEraser,
      zoom: (rawScale.isFinite && rawScale > 0) ? rawScale : 1.0,
      rawPressure: event.pressure.isFinite ? event.pressure : null,
      pressureMin: _finite(event.pressureMin),
      pressureMax: _finite(event.pressureMax, 1.0),
    );
    if (page.canvasController.activePointerId != event.pointer) {
      if (_activePointerIsStylus) {
        _palmRejection.releaseStylusLock();
      }
      _activePointerId = null;
      _activePointerMode = null;
      _activePointerIsStylus = false;
    }
  }

  void handlePointerMove(PointerMoveEvent event, Size panelSize) {
    if (_activePointerId != event.pointer || !event.localPosition.isFinite) {
      return;
    }
    final page = readPage();
    final ctrl = readController();
    final nowMicros = event.timeStamp.inMicroseconds;
    if (PalmRejectionArbiter.isStylusKind(event.kind)) {
      _palmRejection.recordStylusActivity(nowMicros);
    }
    final pageOffset = ctrl.panelToPage(
      event.localPosition,
      panelSize,
      rotationQuarterTurns: page.rotationQuarterTurns,
    );
    if (!pageOffset.isFinite) return;
    page.canvasController.updatePointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: PalmRejectionArbiter.normalizePressure(event),
      tiltX: _finite(event.tilt),
      tiltY: _finite(event.orientation),
      timestampMicros: nowMicros,
      kind: event.kind,
      rawPressure: event.pressure.isFinite ? event.pressure : null,
      pressureMin: _finite(event.pressureMin),
      pressureMax: _finite(event.pressureMax, 1.0),
    );
  }

  void handlePointerUp(PointerUpEvent event, Size panelSize) {
    final page = readPage();
    final baseTs = readToolState();
    final isStylus = PalmRejectionArbiter.isStylusKind(event.kind);
    if (isStylus) {
      _palmRejection.recordStylusActivity(event.timeStamp.inMicroseconds);
      _stylusSideButtonController.releasePointerLatch(
        configuredAction: baseTs.stylusSideButtonAction,
        readOnly: baseTs.readOnlyMode,
      );
    }
    if (_activePointerId != event.pointer) return;
    if (!event.localPosition.isFinite) {
      cancelActivePointer(page);
      return;
    }
    final startedMode = _activePointerMode;
    final wasStylus = _activePointerIsStylus;
    _activePointerId = null;
    _activePointerMode = null;
    _activePointerIsStylus = false;
    if (wasStylus) {
      _palmRejection.releaseStylusLock();
    }

    final ctrl = readController();
    final quarterTurns = page.rotationQuarterTurns;
    final pageOffset = ctrl.panelToPage(
      event.localPosition,
      panelSize,
      rotationQuarterTurns: quarterTurns,
    );
    page.canvasController.endPointer(
      pointerId: event.pointer,
      pagePos: Vec2(pageOffset.dx, pageOffset.dy),
      pressure: PalmRejectionArbiter.normalizePressure(event),
      tiltX: _finite(event.tilt),
      tiltY: _finite(event.orientation),
      timestampMicros: event.timeStamp.inMicroseconds,
    );

    final effectiveMode = startedMode ?? baseTs.activeMode;
    final isWriting =
        effectiveMode.isPenTool ||
        effectiveMode == EditorActiveMode.highlighter;
    if (ctrl.autoAdvanceEnabled &&
        isWriting &&
        ctrl.isPointInAutoAdvanceZone(
          event.localPosition,
          panelSize,
          rotationQuarterTurns: quarterTurns,
        )) {
      _scheduleAutoAdvance();
    }
  }

  void handlePointerCancel(PointerCancelEvent event) {
    if (PalmRejectionArbiter.isStylusKind(event.kind)) {
      final baseTs = readToolState();
      _stylusSideButtonController.releasePointerLatch(
        configuredAction: baseTs.stylusSideButtonAction,
        readOnly: baseTs.readOnlyMode,
      );
    }
    if (_activePointerId == event.pointer) {
      cancelActivePointer(readPage());
    }
  }

  void cancelActivePointer(EditorPageSession page) {
    final activeId = _activePointerId;
    if (activeId == null) return;
    if (!page.canvasController.isDisposed) {
      page.canvasController.cancelPointer(activeId);
    }
    if (_activePointerIsStylus) {
      _palmRejection.releaseStylusLock();
    }
    _activePointerId = null;
    _activePointerMode = null;
    _activePointerIsStylus = false;
  }

  void dispose() {
    clearHover();
    _toolHover.dispose();
    cancelAutoAdvanceTimer();
    cancelActivePointer(readPage());
    _palmRejection.reset();
    if (_ownsStylusController) {
      _stylusSideButtonController.dispose();
    }
  }
}
