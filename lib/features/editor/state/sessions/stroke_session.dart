import 'dart:async';
import 'dart:ui' as ui;

import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/page_objects.dart';
import '../../rendering/stroke_renderer.dart';
import '../canvas_host.dart';
import 'gesture_session.dart';

enum _StrokeSubState {
  drawing,
  shapeAdjust,
}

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
  })  : _activeStyle = style,
        _scribbleEnabled = scribbleToEraseEnabled,
        _holdAnchorPos = startPos {
    // Keep calibrated minDistance = 0.5 untouched!
    _inputFilter = StrokeInputFilter(
      style: style,
      hasHardwarePressure: hasHardwarePressure,
      minDistance: 0.5,
    );
    _outlineBuilder = IncrementalStrokeOutlineBuilder.supports(style)
        ? IncrementalStrokeOutlineBuilder(style)
        : null;

    final pt = _inputFilter!.push(
      StrokePoint(
        x: startPos.x,
        y: startPos.y,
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
      _activeOutline = _outlineBuilder?.tail() ??
          StrokeOutlineBuilder.build(_activePoints, style);
    } else {
      _activeOutline = StrokeOutline.empty;
    }
    _activeOutlineDirty = false;
    host.notifyActiveLayer();
  }

  static const Uuid _uuid = Uuid();
  static const Duration holdToShapeDuration = Duration(milliseconds: 450);

  final CanvasHost host;
  final bool _scribbleEnabled;
  final bool _scribbleEraseShapesAndHighlighters;
  final bool _holdToShapeEnabled;

  _StrokeSubState _subState = _StrokeSubState.drawing;
  bool _isClosed = false;

  StrokeInputFilter? _inputFilter;
  IncrementalStrokeOutlineBuilder? _outlineBuilder;
  StrokeStyle? _activeStyle;
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  StrokeOutline _activeOutline = StrokeOutline.empty;
  bool _activeOutlineDirty = false;
  ui.Picture? _liveBakedPicture;
  int _liveBakedPictureVersion = -1;
  bool _liveBakedPictureDark = false;
  int _rawSamplesInStroke = 1;
  Timer? _holdToShapeTimer;
  Vec2? _holdAnchorPos;
  RecognizedShape? _recognizedShape;

  StrokeStyle? get activeStyle => _activeStyle;
  List<StrokePoint> get activePoints => _activePoints;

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

  List<StrokePoint> get activeTailPoints => _activePoints;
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
    final cullRect = ui.Rect.fromLTRB(
      -32.0,
      -32.0,
      host.document.pageWidth + 32.0,
      host.document.pageHeight + 32.0,
    );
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
    _clearLiveBake();
    _activePoints.clear();
    _activeOutline = StrokeOutline.empty;
    _activeOutlineDirty = false;
    _activeStyle = null;
    _inputFilter = null;
    _recognizedShape = null;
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

    // Monitor Hold-to-Shape stillness (~450ms within 4.5pt radius).
    if (_holdToShapeEnabled && _activePoints.length >= 4) {
      final anchor = _holdAnchorPos;
      if (anchor == null || anchor.distanceSquaredTo(sample.pagePos) > 20.25) {
        _holdAnchorPos = sample.pagePos;
        _restartHoldToShapeTimer();
      }
    }

    final accepted = filter.push(
      StrokePoint(
        x: sample.pagePos.x,
        y: sample.pagePos.y,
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

  void _restartHoldToShapeTimer() {
    _holdToShapeTimer?.cancel();
    _holdToShapeTimer = Timer(holdToShapeDuration, _tryTriggerHoldToShape);
  }

  void _cancelHoldToShapeTimer() {
    _holdToShapeTimer?.cancel();
    _holdToShapeTimer = null;
    _holdAnchorPos = null;
  }

  void _tryTriggerHoldToShape() {
    if (_isClosed ||
        _subState != _StrokeSubState.drawing ||
        !_holdToShapeEnabled ||
        _activeStyle == null ||
        _activePoints.length < 4) {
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

    _clearLiveBake();
    _activePoints.clear();
    _activeOutline = StrokeOutline.empty;
    _activeOutlineDirty = false;
    _activeStyle = null;
    _inputFilter = null;
    _recognizedShape = null;
    host.notifyActiveLayer();
  }

  void _finishDrawing(PointerSample sample) {
    _cancelHoldToShapeTimer();
    final filter = _inputFilter;
    final style = _activeStyle;
    if (filter != null && style != null && _activePoints.isNotEmpty) {
      // Avoid pen-up jump/shift: on stylus release, Windows tablets often send
      // a lift-off PointerUpEvent with 0 pressure or slight drift. Only append
      // a final filtered sample if the pointer actually traveled further than
      // 2.0 logical px since the last recorded move, inheriting the previous
      // pressure so the tail never pinches or snaps on pen release.
      final lastPt = _activePoints.last;
      if (lastPt.position.distanceSquaredTo(sample.pagePos) > 4.0) {
        final tail = filter.push(
          StrokePoint(
            x: sample.pagePos.x,
            y: sample.pagePos.y,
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
      if (_scribbleEnabled &&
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
                    host.pageObjects.onRemoveShapesForUndo
                            ?.call(erasedShapeIds) ??
                        const <PageObject>[];
              },
              onRevert: () {
                if (removedShapesSnapshot.isNotEmpty) {
                  host.pageObjects.onRestoreShapesForUndo
                      ?.call(removedShapesSnapshot);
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

          _clearLiveBake();
          _activePoints.clear();
          _activeOutline = StrokeOutline.empty;
          _activeOutlineDirty = false;
          _activeStyle = null;
          _inputFilter = null;
          host.notifyActiveLayer();
          return;
        }
      }

      // Commit filtered/raw points losslessly (zero RDP decimation on pen-up)
      // so the cached stroke is pixel-identical to the live stroke.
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

    _clearLiveBake();
    _activePoints.clear();
    _activeOutline = StrokeOutline.empty;
    _activeOutlineDirty = false;
    _activeStyle = null;
    _inputFilter = null;
    host.notifyActiveLayer();
  }
}
