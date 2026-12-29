// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../domain/space_cut.dart';
import 'canvas_diagnostics_tracker.dart';
import 'canvas_host.dart';
import 'sessions/eraser_session.dart';
import 'sessions/gesture_session.dart';
import 'sessions/laser_session.dart';
import 'sessions/lasso_gesture_session.dart';
import 'sessions/shape_create_session.dart';
import 'sessions/space_cut_session.dart';
import 'sessions/stroke_session.dart';
import 'tools/eraser_hover.dart';
import 'tools/geometry_tool_controller.dart';
import 'tools/laser_trail.dart';
import 'tools/lasso_selection_controller.dart';
import 'tools/polyline_draft_controller.dart';

/// Routes ephemeral pointer lifecycles (`start` / `update` / `end` / `cancel`)
/// to the active [GestureSession] and updates [CanvasDiagnosticsTracker].
final class CanvasGestureRouter {
  CanvasGestureRouter({
    required this._host,
    required this._diagnosticsTracker,
    required this._eraserHover,
    required this._laserTrail,
    required this._lassoSelection,
    required this._clearLassoSelection,
    required this._spaceCutPreview,
    required this._spaceCutActive,
    required this._geometryTool,
    required this._polylineDraft,
  });

  final CanvasHost _host;
  final CanvasDiagnosticsTracker _diagnosticsTracker;
  final EraserHover _eraserHover;
  final LaserTrail _laserTrail;
  final LassoSelectionController _lassoSelection;
  final void Function() _clearLassoSelection;
  final ValueNotifier<SpaceCutPreviewState?> _spaceCutPreview;
  final ValueNotifier<bool> _spaceCutActive;
  final GeometryToolController _geometryTool;
  final PolylineDraftController _polylineDraft;

  GestureSession? _activeSession;
  int? _activePointerId;

  bool get isSessionActive => _activeSession != null;
  int? get activePointerId => _activePointerId;

  StrokeSession? get stroke =>
      _activeSession is StrokeSession ? _activeSession! as StrokeSession : null;
  EraserSession? get eraser =>
      _activeSession is EraserSession ? _activeSession! as EraserSession : null;
  LassoGestureSession? get lasso => _activeSession is LassoGestureSession
      ? _activeSession! as LassoGestureSession
      : null;
  ShapeCreateSession? get shapeCreate => _activeSession is ShapeCreateSession
      ? _activeSession! as ShapeCreateSession
      : null;
  SpaceCutSession? get spaceCut => _activeSession is SpaceCutSession
      ? _activeSession! as SpaceCutSession
      : null;

  void startPointer({
    required int pointerId,
    required Vec2 pagePos,
    required double pressure,
    required bool hasHardwarePressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
    required PointerDeviceKind kind,
    required EditorToolState toolState,
    required bool forceEraser,
    required double zoom,
    required double? rawPressure,
    required double pressureMin,
    required double pressureMax,
  }) {
    if (_activeSession != null) return;
    _activePointerId = pointerId;
    _lassoSelection.setZoomHintSilently(zoom);
    _diagnosticsTracker.markPointerStartTimestamp(timestampMicros);

    void recordStart({required double filteredPressure}) {
      _diagnosticsTracker.recordPointerStart(
        kind: kind,
        pressure: pressure,
        rawPressure: rawPressure,
        pressureMin: pressureMin,
        pressureMax: pressureMax,
        filteredPressure: filteredPressure,
        hasHardwarePressure: hasHardwarePressure,
      );
    }

    if (forceEraser || toolState.activeMode == EditorActiveMode.strokeEraser) {
      recordStart(filteredPressure: pressure);
      _clearLassoSelection();
      _activeSession = EraserSession(
        host: _host,
        startPos: pagePos,
        eraser: toolState.toEraser(),
        mode: toolState.eraserMode,
        wasForcedEraser: forceEraser,
        hover: _eraserHover,
      );
      return;
    }

    if (toolState.activeMode == EditorActiveMode.lasso) {
      recordStart(filteredPressure: pressure);
      _activeSession = LassoGestureSession(
        host: _host,
        selectionController: _lassoSelection,
        startPos: pagePos,
        toolState: toolState,
        zoom: zoom,
        clearSelection: _clearLassoSelection,
      );
      return;
    }

    _clearLassoSelection();
    if (toolState.activeMode == EditorActiveMode.laser) {
      recordStart(filteredPressure: pressure);
      _activeSession = LaserSession(_laserTrail, pagePos);
      return;
    }

    if (toolState.activeMode == EditorActiveMode.shape) {
      if (toolState.selectedShapeKind == PresetShapeKind.polyline) {
        recordStart(filteredPressure: pressure);
        _polylineDraft.addVertex(pagePos, toolState);
        _activePointerId = null;
        return;
      }
      recordStart(filteredPressure: pressure);
      _activeSession = ShapeCreateSession(
        host: _host,
        startPos: pagePos,
        toolState: toolState,
      );
      return;
    }

    if (toolState.activeMode == EditorActiveMode.insertSpace) {
      recordStart(filteredPressure: pressure);
      _activeSession = SpaceCutSession(
        host: _host,
        startPos: pagePos,
        previewNotifier: _spaceCutPreview,
        activeNotifier: _spaceCutActive,
      );
      return;
    }

    final strokeSession = StrokeSession(
      host: _host,
      startPos: pagePos,
      pressure: pressure,
      hasHardwarePressure: hasHardwarePressure,
      tiltX: tiltX,
      tiltY: tiltY,
      timestampMicros: timestampMicros,
      style: toolState.toStrokeStyle(),
      scribbleToEraseEnabled:
          toolState.scribbleToEraseEnabled && toolState.isPenActive,
      scribbleEraseShapesAndHighlighters:
          toolState.scribbleEraseShapesAndHighlighters,
      holdToShapeEnabled: toolState.holdToShapeEnabled,
      zoom: zoom,
      geometryTool: _geometryTool.isVisible ? _geometryTool : null,
    );
    _activeSession = strokeSession;
    recordStart(
      filteredPressure: strokeSession.lastFilteredPressure ?? pressure,
    );
  }

  void updatePointer({
    required int pointerId,
    required Vec2 pagePos,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
    required PointerDeviceKind kind,
    required double? rawPressure,
    required double? pressureMin,
    required double? pressureMax,
  }) {
    if (_activePointerId != pointerId) return;

    _activeSession?.update(
      PointerSample(
        pointerId: pointerId,
        pagePos: pagePos,
        pressure: pressure,
        tiltX: tiltX,
        tiltY: tiltY,
        timestampMicros: timestampMicros,
        kind: kind,
      ),
    );

    _diagnosticsTracker.recordPointerMoveIfDue(
      timestampMicros: timestampMicros,
      kind: kind,
      pressure: pressure,
      rawPressure: rawPressure,
      pressureMin: pressureMin,
      pressureMax: pressureMax,
      filteredPressure: stroke?.lastFilteredPressure ?? pressure,
    );
  }

  void endPointer({
    required int pointerId,
    required Vec2 pagePos,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
  }) {
    if (_activePointerId != pointerId) return;
    _activeSession?.end(
      PointerSample(
        pointerId: pointerId,
        pagePos: pagePos,
        pressure: pressure,
        tiltX: tiltX,
        tiltY: tiltY,
        timestampMicros: timestampMicros,
        kind: _diagnosticsTracker.lastPointerKind,
      ),
    );
    _activeSession = null;
    _activePointerId = null;
  }

  void cancelPointer(int pointerId) {
    if (_activePointerId != pointerId) return;
    _activeSession?.cancel();
    _activeSession = null;
    _activePointerId = null;
    _host.notifyActiveLayer();
  }

  void cancelActiveSilently() {
    _activeSession?.cancel();
    _activeSession = null;
    _activePointerId = null;
  }

  /// Cancels any active ephemeral gesture session and notifies the active layer.
  void cancelActiveAndNotify() {
    if (_activeSession == null) return;
    cancelActiveSilently();
    _host.notifyActiveLayer();
  }
}
