// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/page_objects.dart';
import '../../rendering/stroke_renderer.dart';
import '../canvas_host.dart';
import '../tools/geometry_tool_controller.dart';
import 'gesture_session.dart';

enum _StrokeSubState { drawing, shapeAdjust }

/// Ephemeral gesture session for pen and highlighter strokes, owning the
/// incremental live-bake builder, lazy active outline, Hold-to-Shape timer &
/// shape-adjust sub-state, Scribble-to-Erase detection, and lossless commit.
final class StrokeSession implements GestureSession {
  StrokeSession({
    required this.host,
    required Vec2 startPos,
    required double pressure,
    required bool hasHardwarePressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
    required StrokeStyle style,
    required bool scribbleToEraseEnabled,
    required this._scribbleEraseShapesAndHighlighters,
    required this._holdToShapeEnabled,
    double zoom = 1.0,
    GeometryToolController? geometryTool,
  }) : _activeStyle = (hasHardwarePressure && style.simulatePressure)
           ? style.copyWith(simulatePressure: false)
           : style,
       _scribbleEnabled = scribbleToEraseEnabled,
       _holdTimerStartTsMicros = timestampMicros,
       _holdStillnessRadiusSq = _stillnessRadiusSqForZoom(zoom) {
    var effectiveStartPos = startPos;
    if (geometryTool != null && geometryTool.isVisible) {
      final snapThreshold =
          (RulerEngine.defaultSnapThresholdPt / zoom.clamp(0.75, 2.5)).clamp(
            10.0,
            26.0,
          );
      final lock = RulerEngine.findSnapTarget(
        startPos,
        geometryTool.state,
        thresholdPt: snapThreshold,
      );
      if (lock != null) {
        _geometryTool = geometryTool;
        _snapLock = lock;
        effectiveStartPos = lock.anchorPoint;
        geometryTool.updateSnapReadout(
          GeometrySnapReadout(
            lock: lock,
            currentPoint: lock.anchorPoint,
            distanceCm: lock.kind == GeometrySnapKind.segment ? 0.0 : null,
            angleDeg: lock.anchorAngleDeg,
            sweepAngleDeg: lock.kind == GeometrySnapKind.arc ? 0.0 : null,
          ),
        );
      }
    }
    _holdAnchorPos = effectiveStartPos;

    final effectiveStyle = _activeStyle!;
    _recordMotionSample(effectiveStartPos, timestampMicros);
    _inputFilter = StrokeInputFilter(
      style: effectiveStyle,
      hasHardwarePressure: hasHardwarePressure,
      minDistance: StrokeInputFilter.zeroLagMinDistance,
    );
    _outlineBuilder = IncrementalStrokeOutlineBuilder.supports(effectiveStyle)
        ? IncrementalStrokeOutlineBuilder(effectiveStyle)
        : null;
    final pt = _inputFilter!.push(
      StrokePoint(
        x: effectiveStartPos.x,
        y: effectiveStartPos.y,
        pressure: pressure,
        tiltX: tiltX,
        tiltY: tiltY,
        timestampMicros: timestampMicros,
      ),
      forceAccept: true,
    );
    if (pt != null) {
      _activePoints.add(pt);
      _outlineBuilder?.add(pt);
      _activeOutline =
          _outlineBuilder?.tail() ??
          StrokeOutlineBuilder.build(_activePoints, effectiveStyle);
    } else {
      _activeOutline = StrokeOutline.empty;
    }
    _activeOutlineDirty = false;
    host.notifyActiveLayer();
  }

  static const Uuid _uuid = Uuid();
  static const Duration holdToShapeDuration = Duration(milliseconds: 550);
  static const int _holdVelocityWindowMicros = 250000;
  static const double _maxHoldTriggerSpeedPtsPerSec = 8.0;

  static double _stillnessRadiusSqForZoom(double zoom) {
    final radius = 2.5 / zoom.clamp(0.5, 4.0);
    return radius * radius;
  }

  final CanvasHost host;
  final bool _scribbleEnabled;
  final bool _scribbleEraseShapesAndHighlighters;
  final bool _holdToShapeEnabled;
  final double _holdStillnessRadiusSq;

  _StrokeSubState _subState = _StrokeSubState.drawing;
  bool _isClosed = false;

  StrokeInputFilter? _inputFilter;
  IncrementalStrokeOutlineBuilder? _outlineBuilder;
  StrokeStyle? _activeStyle;
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  final List<({Vec2 pos, int timestampMicros})> _recentMotionSamples =
      <({Vec2 pos, int timestampMicros})>[];
  StrokeOutline _activeOutline = StrokeOutline.empty;
  bool _activeOutlineDirty = false;
  ui.Picture? _liveBakedPicture;
  int _liveBakedPictureVersion = -1;
  bool _liveBakedPictureDark = false;
  int _rawSamplesInStroke = 1;
  Timer? _holdToShapeTimer;
  Vec2? _holdAnchorPos;
  int _holdTimerStartTsMicros;
  RecognizedShape? _recognizedShape;
  GeometryToolController? _geometryTool;
  GeometrySnapLock? _snapLock;

  StrokeStyle? get activeStyle => _activeStyle;
  List<StrokePoint> get activePoints => _activePoints;
  double? get lastFilteredPressure =>
      _activePoints.isNotEmpty ? _activePoints.last.pressure : null;

  StrokeOutline get activeOutline {
    if (_activeOutlineDirty) {
      _activeOutlineDirty = false;
      final style = _activeStyle;
      final builder = _outlineBuilder;
      if (style == null || _activePoints.isEmpty) {
        _activeOutline = StrokeOutline.empty;
      } else if (builder != null) {
        _activeOutline = builder.tail();
      } else {
        _activeOutline = StrokeOutlineBuilder.build(_activePoints, style);
      }
    }
    return _activeOutline;
  }

  bool get hasLiveBakedChunks => _outlineBuilder?.hasFinalizedChunks ?? false;
  int get liveBakedChunkCount => _outlineBuilder?.settledVersion ?? 0;

  int get liveTailPointCount {
    final builder = _outlineBuilder;
    if (builder != null && builder.hasFinalizedChunks) {
      return builder.liveTailSampleCount;
    }
    return _activePoints.length;
  }

  RecognizedShape? get recognizedShape => _recognizedShape;
  bool get isAdjustingHoldShape => _subState == _StrokeSubState.shapeAdjust;

  /// Returns a cached [ui.Picture] of all settled live stroke chunks drawn in
  /// a single `nonZero` path (re-recorded ONLY when `builder.settledVersion`
  /// advances or [isDarkBackground] changes — O(1) per frame).
  ui.Picture? obtainLiveBakedPicture({required bool isDarkBackground}) {
    final style = _activeStyle;
    final builder = _outlineBuilder;
    if (style == null || builder == null || !builder.hasFinalizedChunks) {
      return null;
    }
    final version = builder.settledVersion;
    if (_liveBakedPicture != null &&
        _liveBakedPictureVersion == version &&
        _liveBakedPictureDark == isDarkBackground) {
      return _liveBakedPicture;
    }

    _liveBakedPicture?.dispose();
    var minX = -32.0;
    var minY = -32.0;
    var maxX = host.document.pageWidth + 32.0;
    var maxY = host.document.pageHeight + 32.0;
    for (final p in _activePoints) {
      if (p.x - 64.0 < minX) minX = p.x - 64.0;
      if (p.y - 64.0 < minY) minY = p.y - 64.0;
      if (p.x + 64.0 > maxX) maxX = p.x + 64.0;
      if (p.y + 64.0 > maxY) maxY = p.y + 64.0;
    }
    final cullRect = ui.Rect.fromLTRB(minX, minY, maxX, maxY);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, cullRect);
    StrokeRenderer.drawFinalizedChunks(
      canvas,
      builder.finalizedChunks,
      style,
      isDarkBackground: isDarkBackground,
    );
    _liveBakedPicture = recorder.endRecording();
    _liveBakedPictureVersion = version;
    _liveBakedPictureDark = isDarkBackground;
    return _liveBakedPicture;
  }

  @override
  void update(PointerSample sample) {
    if (_isClosed) return;
    switch (_subState) {
      case _StrokeSubState.drawing:
        _updateDrawing(sample);
      case _StrokeSubState.shapeAdjust:
        _updateShapeAdjust(sample.pagePos);
    }
  }

  @override
  void end(PointerSample sample) {
    if (_isClosed) return;
    _isClosed = true;
    switch (_subState) {
      case _StrokeSubState.drawing:
        _finishDrawing(sample);
      case _StrokeSubState.shapeAdjust:
        _finishShapeAdjust();
    }
  }

  @override
  void cancel() {
    _isClosed = true;
    _cancelHoldToShapeTimer();
    _clearGeometrySnap();
    _resetVisualState();
  }

  void _clearGeometrySnap() {
    _geometryTool?.clearSnapReadout();
    _geometryTool = null;
    _snapLock = null;
  }

  void _resetVisualState() {
    _clearLiveBake();
    _activePoints.clear();
    _recentMotionSamples.clear();
    _activeOutline = StrokeOutline.empty;
    _activeOutlineDirty = false;
    _activeStyle = null;
    _inputFilter = null;
    _recognizedShape = null;
  }

  void _commitStroke(StrokeStyle style) {
    final committedPoints = List<StrokePoint>.of(_activePoints);
    final stroke = Stroke(
      id: _uuid.v4(),
      style: style,
      points: committedPoints,
      zIndex: host.document.allocateZIndex(),
    );
    host.document.addStroke(stroke);
    host.diagnostics.value = host.diagnostics.value.copyWith(
      lastStrokeRawPoints: _rawSamplesInStroke,
      lastStrokeCommittedPoints: committedPoints.length,
      strokeCount: host.document.strokeCount,
      cacheRebuilds: host.inkCache.rebuildCount + 1,
    );
    host.bumpCommittedLayer();
    host.notifyToolbar();
  }

  void _clearLiveBake() {
    _outlineBuilder = null;
    _liveBakedPicture?.dispose();
    _liveBakedPicture = null;
    _liveBakedPictureVersion = -1;
  }

  void _updateDrawing(PointerSample sample) {
    final filter = _inputFilter;
    final style = _activeStyle;
    if (filter == null || style == null) return;

    _rawSamplesInStroke++;

    var pos = sample.pagePos;
    final snapLock = _snapLock;
    final geometryTool = _geometryTool;
    if (snapLock != null && geometryTool != null) {
      final snapped = RulerEngine.projectPoint(
        sample.pagePos,
        geometryTool.state,
        snapLock,
      );
      pos = snapped.projectedPoint;
      geometryTool.updateSnapReadout(
        GeometrySnapReadout(
          lock: snapLock,
          currentPoint: pos,
          distanceCm: snapped.distanceCm,
          angleDeg: snapped.angleDeg,
          sweepAngleDeg: snapped.sweepAngleDeg,
        ),
      );
    }

    _recordMotionSample(pos, sample.timestampMicros);

    // Monitor Hold-to-Shape stillness (550ms within zoom-aware radius).
    // Skip while magnetically snapped to a geometry tool edge or arc.
    if (snapLock == null && _holdToShapeEnabled && _activePoints.length >= 4) {
      final anchor = _holdAnchorPos;
      if (anchor == null ||
          anchor.distanceSquaredTo(pos) > _holdStillnessRadiusSq) {
        _holdAnchorPos = pos;
        _restartHoldToShapeTimer(sample.timestampMicros);
      }
    }

    final accepted = filter.push(
      StrokePoint(
        x: pos.x,
        y: pos.y,
        pressure: sample.pressure,
        tiltX: sample.tiltX,
        tiltY: sample.tiltY,
        timestampMicros: sample.timestampMicros,
      ),
    );
    if (accepted == null) return;

    _activePoints.add(accepted);
    _outlineBuilder?.add(accepted);
    // Defer tail outline construction until the frame actually paints
    // (`activeOutline` getter), avoiding redundant builds across batched
    // high-frequency PointerMove events within a single vsync.
    _activeOutlineDirty = true;
    host.notifyActiveLayer();
  }

  void _recordMotionSample(Vec2 pos, int timestampMicros) {
    _recentMotionSamples.add((pos: pos, timestampMicros: timestampMicros));
    final cutoff = timestampMicros - 700000;
    while (_recentMotionSamples.length > 2 &&
        _recentMotionSamples[1].timestampMicros < cutoff) {
      _recentMotionSamples.removeAt(0);
    }
    if (_recentMotionSamples.length > 128) {
      _recentMotionSamples.removeRange(0, _recentMotionSamples.length - 128);
    }
  }

  double _recentAverageSpeedPtsPerSec() {
    if (_recentMotionSamples.isEmpty) return 0.0;
    final latestTs = _recentMotionSamples.last.timestampMicros;
    final nowMicros = math.max(
      latestTs,
      _holdTimerStartTsMicros + holdToShapeDuration.inMicroseconds,
    );
    final windowStart = nowMicros - _holdVelocityWindowMicros;

    var firstInWindowIdx = _recentMotionSamples.length;
    for (var i = 0; i < _recentMotionSamples.length; i++) {
      if (_recentMotionSamples[i].timestampMicros >= windowStart) {
        firstInWindowIdx = i;
        break;
      }
    }
    if (firstInWindowIdx >= _recentMotionSamples.length) {
      return 0.0;
    }

    var distance = 0.0;
    Vec2 anchorPos;
    if (firstInWindowIdx > 0) {
      final prev = _recentMotionSamples[firstInWindowIdx - 1];
      final curr = _recentMotionSamples[firstInWindowIdx];
      final dt = curr.timestampMicros - prev.timestampMicros;
      if (dt > 0) {
        final frac = ((windowStart - prev.timestampMicros) / dt).clamp(
          0.0,
          1.0,
        );
        anchorPos = Vec2.lerp(prev.pos, curr.pos, frac);
      } else {
        anchorPos = curr.pos;
      }
      final entryDist = anchorPos.distanceTo(curr.pos);
      if (entryDist >= 0.2) {
        distance += entryDist;
        anchorPos = curr.pos;
      }
    } else {
      anchorPos = _recentMotionSamples[firstInWindowIdx].pos;
    }

    for (var i = firstInWindowIdx + 1; i < _recentMotionSamples.length; i++) {
      final p = _recentMotionSamples[i].pos;
      final d = anchorPos.distanceTo(p);
      if (d >= 0.2) {
        distance += d;
        anchorPos = p;
      }
    }

    const windowSec =
        _holdVelocityWindowMicros / Duration.microsecondsPerSecond;
    return distance / windowSec;
  }

  void _restartHoldToShapeTimer(int timestampMicros) {
    _holdToShapeTimer?.cancel();
    _holdTimerStartTsMicros = timestampMicros;
    _holdToShapeTimer = Timer(holdToShapeDuration, _tryTriggerHoldToShape);
  }

  void _cancelHoldToShapeTimer() {
    _holdToShapeTimer?.cancel();
    _holdToShapeTimer = null;
    _holdAnchorPos = null;
  }

  /// Attempts to snap the in-progress freehand stroke into a clean uniform
  /// geometric primitive (line, arrow, circle, ellipse, triangle, rectangle)
  /// once the nib has remained stationary for [holdToShapeDuration].
  void _tryTriggerHoldToShape() {
    if (_isClosed ||
        _subState != _StrokeSubState.drawing ||
        _snapLock != null ||
        !_holdToShapeEnabled ||
        _activeStyle == null ||
        _activePoints.length < 4) {
      return;
    }

    if (_recentAverageSpeedPtsPerSec() >= _maxHoldTriggerSpeedPtsPerSec) {
      return;
    }

    final shape = HoldToShapeRecognizer.recognize(_activePoints);
    if (shape == null) return;

    final shapePoints = shape.toStrokePoints();
    if (shapePoints.length < 2) return;

    final currentStyle = _activeStyle!;
    final uniformWidth = currentStyle.isHighlighter
        ? currentStyle.baseWidth
        : (PressureMapper.radiusFor(
                    pressure: shape.averagePressure,
                    style: currentStyle,
                  ) *
                  2.0)
              .clamp(0.8, 36.0);

    _clearLiveBake();
    _subState = _StrokeSubState.shapeAdjust;
    _recognizedShape = shape;
    _activeStyle = currentStyle.copyWith(
      baseWidth: uniformWidth,
      isUniformShape: !currentStyle.isHighlighter,
      simulatePressure: false,
      pressureSensitivity: 0.0,
    );
    _activePoints
      ..clear()
      ..addAll(shapePoints);
    _activeOutline = StrokeOutlineBuilder.build(_activePoints, _activeStyle!);
    _activeOutlineDirty = false;
    host.notifyActiveLayer();
  }

  /// Interactively updates the snapped Hold-to-Shape primitive (e.g., line or
  /// arrow tip, circle/ellipse radius, triangle vertex, or rectangle corner) as
  /// the user continues dragging before pen-up.
  void _updateShapeAdjust(Vec2 pagePos) {
    final shape = _recognizedShape;
    final style = _activeStyle;
    if (shape == null || style == null) return;

    final adjusted = shape.adjustedTo(pagePos);
    _recognizedShape = adjusted;
    final nextPts = adjusted.toStrokePoints();
    if (nextPts.length < 2) return;

    _activePoints
      ..clear()
      ..addAll(nextPts);
    _activeOutline = StrokeOutlineBuilder.build(_activePoints, style);
    _activeOutlineDirty = false;
    host.notifyActiveLayer();
  }

  void _finishShapeAdjust() {
    _cancelHoldToShapeTimer();
    final style = _activeStyle;
    if (style != null && _activePoints.isNotEmpty) {
      _commitStroke(style);
    }
    _resetVisualState();
    host.notifyActiveLayer();
  }

  void _finishDrawing(PointerSample sample) {
    _cancelHoldToShapeTimer();
    final filter = _inputFilter;
    final style = _activeStyle;
    final wasSnapped = _snapLock != null;
    var endPos = sample.pagePos;
    if (_snapLock != null && _geometryTool != null) {
      endPos = RulerEngine.projectPoint(
        sample.pagePos,
        _geometryTool!.state,
        _snapLock!,
      ).projectedPoint;
    }
    _clearGeometrySnap();

    if (filter != null && style != null && _activePoints.isNotEmpty) {
      // Avoid pen-up jump/shift: on stylus release, tablets often send a
      // lift-off PointerUpEvent at the same position as the last PointerMove
      // (with 0 pressure or slight drift). Compare against the last accepted
      // RAW coordinate (not the lagged filtered nib when streamline > 0) so a
      // stationary pen-up never re-pushes the same coordinate and snaps forward.
      final lastPt = _activePoints.last;
      final lastRawPos = filter.lastRawPosition ?? lastPt.position;
      if (lastRawPos.distanceSquaredTo(endPos) > 4.0) {
        final tail = filter.push(
          StrokePoint(
            x: endPos.x,
            y: endPos.y,
            pressure: lastPt.pressure,
            tiltX: sample.tiltX,
            tiltY: sample.tiltY,
            timestampMicros: sample.timestampMicros,
          ),
          forceAccept: true,
        );
        if (tail != null &&
            tail.position.distanceSquaredTo(lastPt.position) > 1e-4) {
          _activePoints.add(tail);
        }
      }

      // Check "Barrare per cancellare" (Scribble-to-erase) on both strokes and
      // preset ShapePageObjects in a single atomic Undo/Redo operation.
      if (!wasSnapped &&
          _scribbleEnabled &&
          ScribbleDetector.isScribbleGesture(_activePoints)) {
        final erasedStrokeIds = host.document.isEmpty
            ? const <String>[]
            : ScribbleDetector.detectErasedStrokeIds(
                points: _activePoints,
                index: host.document.spatialIndex,
                includeHighlighters: _scribbleEraseShapesAndHighlighters,
                alreadyVerifiedScribble: true,
              );

        final shapeTargets = _scribbleEraseShapesAndHighlighters
            ? (host.pageObjects.shapeTargetsProvider?.call() ??
                  const <ScribbleShapeTarget>[])
            : const <ScribbleShapeTarget>[];
        final erasedShapeIds = shapeTargets.isEmpty
            ? const <String>[]
            : ScribbleDetector.detectErasedShapeIds(
                points: _activePoints,
                shapes: shapeTargets,
                alreadyVerifiedScribble: true,
              );

        if (erasedStrokeIds.isNotEmpty || erasedShapeIds.isNotEmpty) {
          if (erasedShapeIds.isNotEmpty) {
            var removedShapesSnapshot = const <PageObject>[];
            host.document.removeStrokesWithCustomAction(
              strokeIds: erasedStrokeIds,
              onApply: () {
                removedShapesSnapshot =
                    host.pageObjects.onRemoveShapesForUndo?.call(
                      erasedShapeIds,
                    ) ??
                    const <PageObject>[];
              },
              onRevert: () {
                if (removedShapesSnapshot.isNotEmpty) {
                  host.pageObjects.onRestoreShapesForUndo?.call(
                    removedShapesSnapshot,
                  );
                }
              },
            );
          } else {
            host.document.removeStrokes(erasedStrokeIds);
          }

          host.diagnostics.value = host.diagnostics.value.copyWith(
            strokeCount: host.document.strokeCount,
            cacheRebuilds: host.inkCache.rebuildCount + 1,
          );
          host.bumpCommittedLayer();
          host.notifyToolbar();
          _resetVisualState();
          host.notifyActiveLayer();
          return;
        }
      }

      // Commit filtered/raw points losslessly (zero RDP decimation on pen-up)
      // so the cached stroke is pixel-identical to the live stroke.
      _commitStroke(style);
    }

    _resetVisualState();
    host.notifyActiveLayer();
  }
}
