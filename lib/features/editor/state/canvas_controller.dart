import 'dart:async';
import 'dart:ui' as ui;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../rendering/page_cache_budget.dart';
import '../rendering/page_ink_cache.dart';
import '../rendering/stroke_renderer.dart';
import 'canvas_host.dart';
import 'input_diagnostics.dart';
import 'page_objects_bridge.dart';
import 'sessions/eraser_session.dart';
import 'sessions/gesture_session.dart';
import 'sessions/laser_session.dart';
import 'sessions/lasso_gesture_session.dart';
import 'sessions/shape_create_session.dart';
import 'tools/eraser_hover.dart';
import 'tools/laser_trail.dart';
import 'tools/lasso_selection_controller.dart';

export 'input_diagnostics.dart';
export 'tools/laser_trail.dart' show LaserSample;

enum _GestureSessionKind {
  none,
  drawing,
  shapeAdjust,
}

/// High-frequency (120Hz) controller for a single page canvas.
///
/// Decoupled from Riverpod so `PointerMoveEvent` updates repaint ONLY Layer 3
/// ([activeLayerListenable]) without rebuilding any Flutter widgets or Layer 2
/// ([committedLayerVersion]).
final class CanvasController implements CanvasHost {
  CanvasController({
    double pageWidth = 595.0,
    double pageHeight = 842.0,
    Iterable<Stroke> initialStrokes = const <Stroke>[],
    PageCacheBudget? cacheBudget,
  })  : document = PageInkDocument(
          pageWidth: pageWidth,
          pageHeight: pageHeight,
          initialStrokes: initialStrokes,
        ),
        inkCache = PageInkCache(budget: cacheBudget) {
    if (document.strokeCount > 0) {
      diagnostics.value = diagnostics.value.copyWith(
        strokeCount: document.strokeCount,
      );
    }
  }

  static const Uuid _uuid = Uuid();
  static const Duration holdToShapeDuration = Duration(milliseconds: 450);
  static const int laserLifetimeMs = LaserTrail.lifetimeMs;
  static const int maxLaserSamples = LaserTrail.maxSamples;

  @override
  final PageInkDocument document;
  @override
  final PageInkCache inkCache;

  /// Fires ONLY when Layer 2 (committed ink picture cache) must repaint.
  final ValueNotifier<int> committedLayerVersion = ValueNotifier<int>(0);

  /// Fires on every pointer move for Layer 3 (active stroke / eraser / lasso / shape preview).
  final _SignalNotifier _activeLayerSignal = _SignalNotifier();
  Listenable get activeLayerListenable => _activeLayerSignal;

  /// Persistent page-scoped laser trail state & listenable.
  final LaserTrail _laserTrail = LaserTrail();

  /// Persistent page-scoped eraser hover cursor state.
  final EraserHover _eraserHover = EraserHover();

  /// Persistent page-scoped lasso selection, commands, and clipboard controller.
  late final LassoSelectionController _lassoSelection =
      LassoSelectionController(this);

  /// Fires ONLY for the dedicated Laser Pointer `RepaintBoundary`.
  Listenable get laserLayerListenable => _laserTrail.layerListenable;

  /// Fires when toolbar-relevant status changes (undo/redo availability,
  /// lasso selection presence, diagnostics).
  final _DiagnosticsNotifier _diagnostics =
      _DiagnosticsNotifier(const InputDiagnostics());
  @override
  ValueNotifier<InputDiagnostics> get diagnostics => _diagnostics;
  int _lastDiagnosticsUpdateMicros = 0;

  static const int _diagnosticsThrottleMicros = 100000; // 100ms (max 10Hz)

  final _SignalNotifier _toolbarStateSignal = _SignalNotifier();
  Listenable get toolbarStateListenable => _toolbarStateSignal;

  final PageObjectsBridge _pageObjects = PageObjectsBridge();
  @override
  PageObjectsBridge get pageObjects => _pageObjects;

  /// Optional callback fired when a preset shape drag finishes.
  void Function(ShapePageObject shape)? get onShapeCreated =>
      _pageObjects.onShapeCreated;
  set onShapeCreated(void Function(ShapePageObject shape)? value) =>
      _pageObjects.onShapeCreated = value;

  /// Optional callback fired when an erasing gesture completes (`PointerUp`).
  /// [wasForcedEraser] is true when erasing was triggered via an inverted
  /// stylus tail while another tool remained selected.
  void Function({required bool didErase, required bool wasForcedEraser})?
      get onEraseGestureCompleted => _pageObjects.onEraseGestureCompleted;
  set onEraseGestureCompleted(
    void Function({required bool didErase, required bool wasForcedEraser})?
        value,
  ) =>
      _pageObjects.onEraseGestureCompleted = value;

  /// Providers wired by [EditorPageSession] so Scribble-to-erase and Advanced
  /// Lasso can query and mutate [PageObject]s together with ink strokes in ONE
  /// atomic Undo/Redo step.
  List<ScribbleShapeTarget> Function()? get shapeTargetsProvider =>
      _pageObjects.shapeTargetsProvider;
  set shapeTargetsProvider(List<ScribbleShapeTarget> Function()? value) =>
      _pageObjects.shapeTargetsProvider = value;

  List<PageObject> Function(Iterable<String> shapeIds)?
      get onRemoveShapesForUndo => _pageObjects.onRemoveShapesForUndo;
  set onRemoveShapesForUndo(
    List<PageObject> Function(Iterable<String> shapeIds)? value,
  ) =>
      _pageObjects.onRemoveShapesForUndo = value;

  void Function(Iterable<PageObject> restored)? get onRestoreShapesForUndo =>
      _pageObjects.onRestoreShapesForUndo;
  set onRestoreShapesForUndo(
    void Function(Iterable<PageObject> restored)? value,
  ) =>
      _pageObjects.onRestoreShapesForUndo = value;

  List<PageObject> Function()? get pageObjectsProvider =>
      _pageObjects.pageObjectsProvider;
  set pageObjectsProvider(List<PageObject> Function()? value) =>
      _pageObjects.pageObjectsProvider = value;

  void Function(Iterable<PageObject> added)? get onAddObjectsForLasso =>
      _pageObjects.onAddObjectsForLasso;
  set onAddObjectsForLasso(void Function(Iterable<PageObject> added)? value) =>
      _pageObjects.onAddObjectsForLasso = value;

  void Function(Iterable<PageObject> updated)? get onUpdateObjectsForLasso =>
      _pageObjects.onUpdateObjectsForLasso;
  set onUpdateObjectsForLasso(
    void Function(Iterable<PageObject> updated)? value,
  ) =>
      _pageObjects.onUpdateObjectsForLasso = value;

  List<PageObject> Function(Iterable<String> removedIds)?
      get onRemoveObjectsForLasso => _pageObjects.onRemoveObjectsForLasso;
  set onRemoveObjectsForLasso(
    List<PageObject> Function(Iterable<String> removedIds)? value,
  ) =>
      _pageObjects.onRemoveObjectsForLasso = value;

  // --- Active gesture state ---
  _GestureSessionKind _session = _GestureSessionKind.none;
  GestureSession? _activeSession;
  int? _activePointerId;

  // Drawing + pen gesture state
  StrokeInputFilter? _inputFilter;
  IncrementalStrokeOutlineBuilder? _outlineBuilder;
  StrokeStyle? _activeStyle;
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  StrokeOutline _activeOutline = StrokeOutline.empty;
  bool _activeOutlineDirty = false;
  ui.Picture? _liveBakedPicture;
  int _liveBakedPictureVersion = -1;
  bool _liveBakedPictureDark = false;
  int _rawSamplesInStroke = 0;
  bool _activeScribbleEnabled = false;
  bool _activeScribbleEraseShapesAndHighlighters = true;
  bool _activeHoldToShapeEnabled = false;
  Timer? _holdToShapeTimer;
  Vec2? _holdAnchorPos;
  RecognizedShape? _recognizedShape;

  // --- Read-only getters for painters & UI ---
  bool get isSessionActive =>
      _activeSession != null || _session != _GestureSessionKind.none;
  int? get activePointerId => _activePointerId;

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
  bool get isAdjustingHoldShape => _session == _GestureSessionKind.shapeAdjust;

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
      document.pageWidth + 32.0,
      document.pageHeight + 32.0,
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

  void _clearLiveBake() {
    _outlineBuilder = null;
    _liveBakedPicture?.dispose();
    _liveBakedPicture = null;
    _liveBakedPictureVersion = -1;
  }

  EraserSession? get _activeEraserSession =>
      _activeSession is EraserSession ? _activeSession! as EraserSession : null;

  Vec2? get eraserCursor =>
      _activeEraserSession?.cursor ?? _eraserHover.cursor;
  double get eraserRadius =>
      _activeEraserSession?.radius ?? _eraserHover.radius;
  EraserMode get eraserCursorMode =>
      (_activeEraserSession?.hasActiveEraser ?? false)
          ? _activeEraserSession!.mode
          : _eraserHover.mode;
  bool get isEraserActivelyDragging => _activeSession is EraserSession;

  /// Updates the hover-only eraser cursor on Layer 3 without rebuilding widgets.
  void updateEraserHover(
    Vec2 pagePos, {
    required double radius,
    required EraserMode mode,
  }) =>
      _eraserHover.update(
        pagePos,
        radius: radius,
        mode: mode,
        isErasing: isEraserActivelyDragging,
        notifyActiveLayer: notifyActiveLayer,
      );

  /// Clears any hover-only eraser cursor from Layer 3.
  void clearEraserHover() => _eraserHover.clear(
        isErasing: isEraserActivelyDragging,
        notifyActiveLayer: notifyActiveLayer,
      );

  LassoGestureSession? get _activeLassoSession =>
      _activeSession is LassoGestureSession
          ? _activeSession! as LassoGestureSession
          : null;

  List<Vec2> get lassoTrail => _activeLassoSession?.trail ?? const <Vec2>[];
  LassoMode get activeLassoDrawMode => _lassoSelection.lastDrawMode;
  Rect2D? get lassoRectPreview => _activeLassoSession?.rectPreview;
  LassoSelection get lassoSelection => _lassoSelection.coreSelection;
  AdvancedLassoSelection get advancedLassoSelection =>
      _lassoSelection.selection;
  bool get hasLassoSelection => _lassoSelection.hasSelection;
  Set<String> get hiddenStrokeIds =>
      _activeLassoSession?.hiddenStrokeIds ?? const <String>{};
  List<Stroke> get lassoDraggedStrokes =>
      _activeLassoSession?.draggedStrokes ?? const <Stroke>[];
  Vec2 get lassoDragDelta => _activeLassoSession?.dragDelta ?? Vec2.zero;
  Transform2D get lassoLiveTransform =>
      _activeLassoSession?.liveTransform ?? Transform2D.identity;
  double? get lassoLiveRotationDegrees =>
      _activeLassoSession?.liveRotationDegrees;
  double get lassoZoomHint => _lassoSelection.zoomHint;
  bool get isLassoTransforming => _activeLassoSession?.isTransforming ?? false;

  /// Updates zoom hint used by Layer 3 to keep lasso handles zoom-invariant.
  void setLassoZoomHint(double zoom) => _lassoSelection.setZoomHint(zoom);

  List<LaserSample> get laserSamples => _laserTrail.samples;

  /// Drops laser samples older than [laserLifetimeMs] immediately. Safe to call
  /// right before painting.
  void pruneExpiredLaserSamples([int? nowMs]) => _laserTrail.pruneExpired(nowMs);

  ShapePageObject? get activeShapePreview => _activeSession is ShapeCreateSession
      ? (_activeSession! as ShapeCreateSession).preview
      : null;

  bool get canUndo => document.canUndo;
  bool get canRedo => document.canRedo;

  /// Records a palm/touch rejection event for diagnostic telemetry.
  void recordRejectedTouch() {
    diagnostics.value = diagnostics.value.copyWith(
      lastPointerKind: PointerDeviceKind.touch,
      rejectedTouchEvents: diagnostics.value.rejectedTouchEvents + 1,
    );
  }

  /// Starts a drawing, erasing, lasso, laser, or preset shape session at [pagePos].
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
    bool forceEraser = false,
    double zoom = 1.0,
  }) {
    if (isSessionActive) return;
    _activePointerId = pointerId;
    _lassoSelection.setZoomHintSilently(zoom);

    _lastDiagnosticsUpdateMicros = timestampMicros;
    diagnostics.value = diagnostics.value.copyWith(
      lastPointerKind: kind,
      lastPressure: pressure,
      hasHardwarePressure: hasHardwarePressure,
    );

    if (forceEraser || toolState.activeMode == EditorActiveMode.strokeEraser) {
      clearLassoSelection();
      _activeSession = EraserSession(
        host: this,
        startPos: pagePos,
        eraser: toolState.toEraser(),
        mode: toolState.eraserMode,
        wasForcedEraser: forceEraser,
        hover: _eraserHover,
      );
      return;
    }

    if (toolState.activeMode == EditorActiveMode.lasso) {
      _activeSession = LassoGestureSession(
        host: this,
        selectionController: _lassoSelection,
        startPos: pagePos,
        toolState: toolState,
        zoom: zoom,
        clearSelection: clearLassoSelection,
      );
      return;
    }

    if (toolState.activeMode == EditorActiveMode.laser) {
      clearLassoSelection();
      _activeSession = LaserSession(_laserTrail, pagePos);
      return;
    }

    if (toolState.activeMode == EditorActiveMode.shape) {
      clearLassoSelection();
      _activeSession = ShapeCreateSession(
        host: this,
        startPos: pagePos,
        toolState: toolState,
        id: _uuid.v4(),
      );
      return;
    }

    clearLassoSelection();
    _beginStroke(
      pagePos: pagePos,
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
  }) {
    if (_activePointerId != pointerId) return;

    // Avoid 120Hz widget rebuilds on PointerMove: update diagnostics only when
    // actively observed (diagnostics bar visible) and throttled to >= 100ms.
    if (_diagnostics.isObserved &&
        (timestampMicros - _lastDiagnosticsUpdateMicros).abs() >=
            _diagnosticsThrottleMicros) {
      _lastDiagnosticsUpdateMicros = timestampMicros;
      _diagnostics.value = _diagnostics.value.copyWith(
        lastPointerKind: kind,
        lastPressure: pressure,
      );
    }

    final activeSession = _activeSession;
    if (activeSession != null) {
      activeSession.update(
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
      return;
    }

    switch (_session) {
      case _GestureSessionKind.none:
        return;
      case _GestureSessionKind.drawing:
        _updateStroke(
          pagePos: pagePos,
          pressure: pressure,
          tiltX: tiltX,
          tiltY: tiltY,
          timestampMicros: timestampMicros,
        );
      case _GestureSessionKind.shapeAdjust:
        _updateShapeAdjust(pagePos);
    }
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

    final activeSession = _activeSession;
    if (activeSession != null) {
      activeSession.end(
        PointerSample(
          pointerId: pointerId,
          pagePos: pagePos,
          pressure: pressure,
          tiltX: tiltX,
          tiltY: tiltY,
          timestampMicros: timestampMicros,
          kind: diagnostics.value.lastPointerKind ?? PointerDeviceKind.unknown,
        ),
      );
      _activeSession = null;
      _activePointerId = null;
      return;
    }

    switch (_session) {
      case _GestureSessionKind.none:
        break;
      case _GestureSessionKind.drawing:
        _finishStroke(
          pagePos: pagePos,
          pressure: pressure,
          tiltX: tiltX,
          tiltY: tiltY,
          timestampMicros: timestampMicros,
        );
      case _GestureSessionKind.shapeAdjust:
        _finishShapeAdjust();
    }

    _session = _GestureSessionKind.none;
    _activePointerId = null;
  }

  void cancelPointer(int pointerId) {
    if (_activePointerId != pointerId) return;

    final activeSession = _activeSession;
    if (activeSession != null) {
      activeSession.cancel();
      _activeSession = null;
      _activePointerId = null;
      _activeLayerSignal.notify();
      return;
    }

    _cancelHoldToShapeTimer();
    switch (_session) {
      case _GestureSessionKind.drawing:
      case _GestureSessionKind.shapeAdjust:
        _clearLiveBake();
        _activePoints.clear();
        _activeOutline = StrokeOutline.empty;
        _activeOutlineDirty = false;
        _activeStyle = null;
        _inputFilter = null;
        _recognizedShape = null;
      case _GestureSessionKind.none:
        break;
    }

    _session = _GestureSessionKind.none;
    _activePointerId = null;
    _activeLayerSignal.notify();
  }

  // --- Drawing + Pen Gestures implementation ---

  void _beginStroke({
    required Vec2 pagePos,
    required double pressure,
    required bool hasHardwarePressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
    required StrokeStyle style,
    required bool scribbleToEraseEnabled,
    required bool scribbleEraseShapesAndHighlighters,
    required bool holdToShapeEnabled,
  }) {
    _session = _GestureSessionKind.drawing;
    _clearLiveBake();
    _activeStyle = style;
    _activePoints.clear();
    _rawSamplesInStroke = 1;
    _activeScribbleEnabled = scribbleToEraseEnabled;
    _activeScribbleEraseShapesAndHighlighters =
        scribbleEraseShapesAndHighlighters;
    _activeHoldToShapeEnabled = holdToShapeEnabled;
    _recognizedShape = null;
    _holdAnchorPos = pagePos;
    _cancelHoldToShapeTimer();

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
        x: pagePos.x,
        y: pagePos.y,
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
    _activeLayerSignal.notify();
  }

  void _updateStroke({
    required Vec2 pagePos,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
  }) {
    final filter = _inputFilter;
    final style = _activeStyle;
    if (filter == null || style == null) return;

    _rawSamplesInStroke++;

    // Monitor Hold-to-Shape stillness (~450ms within 4.5pt radius).
    if (_activeHoldToShapeEnabled && _activePoints.length >= 4) {
      final anchor = _holdAnchorPos;
      if (anchor == null || anchor.distanceSquaredTo(pagePos) > 20.25) {
        _holdAnchorPos = pagePos;
        _restartHoldToShapeTimer();
      }
    }

    final accepted = filter.push(
      StrokePoint(
        x: pagePos.x,
        y: pagePos.y,
        pressure: pressure,
        tiltX: tiltX,
        tiltY: tiltY,
        timestampMicros: timestampMicros,
      ),
    );
    if (accepted == null) return;

    _activePoints.add(accepted);
    _outlineBuilder?.add(accepted);
    // Defer tail outline construction until the frame actually paints
    // (`activeOutline` getter), avoiding redundant builds across batched
    // high-frequency PointerMove events within a single vsync.
    _activeOutlineDirty = true;
    _activeLayerSignal.notify();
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
    if (_session != _GestureSessionKind.drawing ||
        !_activeHoldToShapeEnabled ||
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
    _session = _GestureSessionKind.shapeAdjust;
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
    _activeLayerSignal.notify();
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
    _activeLayerSignal.notify();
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
        zIndex: document.allocateZIndex(),
      );
      document.addStroke(stroke);

      diagnostics.value = diagnostics.value.copyWith(
        lastStrokeRawPoints: _rawSamplesInStroke,
        lastStrokeCommittedPoints: committedPoints.length,
        strokeCount: document.strokeCount,
        cacheRebuilds: inkCache.rebuildCount + 1,
      );
      _bumpCommittedLayer();
      _toolbarStateSignal.notify();
    }

    _clearLiveBake();
    _activePoints.clear();
    _activeOutline = StrokeOutline.empty;
    _activeOutlineDirty = false;
    _activeStyle = null;
    _inputFilter = null;
    _recognizedShape = null;
    _activeLayerSignal.notify();
  }

  void _finishStroke({
    required Vec2 pagePos,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
  }) {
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
      if (lastPt.position.distanceSquaredTo(pagePos) > 4.0) {
        final tail = filter.push(
          StrokePoint(
            x: pagePos.x,
            y: pagePos.y,
            pressure: lastPt.pressure,
            tiltX: tiltX,
            tiltY: tiltY,
            timestampMicros: timestampMicros,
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
      if (_activeScribbleEnabled &&
          ScribbleDetector.isScribbleGesture(_activePoints)) {
        final erasedStrokeIds = document.isEmpty
            ? const <String>[]
            : ScribbleDetector.detectErasedStrokeIds(
                points: _activePoints,
                index: document.spatialIndex,
                includeHighlighters: _activeScribbleEraseShapesAndHighlighters,
                alreadyVerifiedScribble: true,
              );

        final shapeTargets = _activeScribbleEraseShapesAndHighlighters
            ? (shapeTargetsProvider?.call() ?? const <ScribbleShapeTarget>[])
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
            document.removeStrokesWithCustomAction(
              strokeIds: erasedStrokeIds,
              onApply: () {
                removedShapesSnapshot =
                    onRemoveShapesForUndo?.call(erasedShapeIds) ??
                        const <PageObject>[];
              },
              onRevert: () {
                if (removedShapesSnapshot.isNotEmpty) {
                  onRestoreShapesForUndo?.call(removedShapesSnapshot);
                }
              },
            );
          } else {
            document.removeStrokes(erasedStrokeIds);
          }

          diagnostics.value = diagnostics.value.copyWith(
            strokeCount: document.strokeCount,
            cacheRebuilds: inkCache.rebuildCount + 1,
          );
          _bumpCommittedLayer();
          _toolbarStateSignal.notify();

          _clearLiveBake();
          _activePoints.clear();
          _activeOutline = StrokeOutline.empty;
          _activeOutlineDirty = false;
          _activeStyle = null;
          _inputFilter = null;
          _activeLayerSignal.notify();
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
        zIndex: document.allocateZIndex(),
      );
      document.addStroke(stroke);

      diagnostics.value = diagnostics.value.copyWith(
        lastStrokeRawPoints: _rawSamplesInStroke,
        lastStrokeCommittedPoints: committedPoints.length,
        strokeCount: document.strokeCount,
        cacheRebuilds: inkCache.rebuildCount + 1,
      );
      _bumpCommittedLayer();
      _toolbarStateSignal.notify();
    }

    _clearLiveBake();
    _activePoints.clear();
    _activeOutline = StrokeOutline.empty;
    _activeOutlineDirty = false;
    _activeStyle = null;
    _inputFilter = null;
    _activeLayerSignal.notify();
  }

  // --- Advanced Lasso selection & commands (delegated to LassoSelectionController) ---

  /// Programmatically selects a specific set of strokes/objects (useful for
  /// paste, duplicate, and deterministic unit tests).
  void setLassoSelection({
    Iterable<String> strokeIds = const <String>[],
    Iterable<String> objectIds = const <String>[],
  }) =>
      _lassoSelection.setSelection(
        strokeIds: strokeIds,
        objectIds: objectIds,
      );

  void clearLassoSelection() {
    final activeLasso = _activeLassoSession;
    _lassoSelection.clear(
      hasActivePreview: activeLasso?.hasActivePreview ?? false,
      onClearPreview: activeLasso?.clearVisualPreview,
    );
  }

  /// Deletes all selected strokes and unlocked [PageObject]s in ONE atomic
  /// Undo/Redo step (locked objects remain protected).
  void deleteLassoSelection() => _lassoSelection.deleteSelection(
        onClearSelection: clearLassoSelection,
      );

  /// Duplicates all selected strokes & unlocked [PageObject]s with a smart
  /// visible offset in ONE atomic Undo/Redo step and selects the duplicates.
  bool duplicateLassoSelection() => _lassoSelection.duplicateSelection();

  /// Recolors all selected strokes and unlocked shapes/text boxes in ONE
  /// atomic Undo/Redo step.
  bool recolorLassoSelection(
    int colorArgb, {
    bool colorFollowsTheme = false,
  }) =>
      _lassoSelection.recolorSelection(
        colorArgb,
        colorFollowsTheme: colorFollowsTheme,
      );

  /// Locks or unlocks all [PageObject]s in the active Lasso selection in ONE
  /// atomic Undo/Redo step.
  bool setLassoObjectsLocked(bool locked) =>
      _lassoSelection.setObjectsLocked(locked);

  /// Copies all selected strokes & objects into an immutable clipboard snapshot.
  LassoClipboardData? copyLassoSelection() => _lassoSelection.copySelection();

  /// Copies selected strokes & unlocked objects and deletes them in ONE atomic
  /// Undo/Redo step.
  LassoClipboardData? cutLassoSelection() => _lassoSelection.cutSelection(
        onClearSelection: clearLassoSelection,
      );

  /// Pastes [clipboard] onto this page in ONE atomic Undo/Redo step, assigning
  /// fresh UUIDs and selecting the pasted elements immediately.
  bool pasteLassoClipboard(
    LassoClipboardData clipboard, {
    bool applySamePageOffset = true,
  }) =>
      _lassoSelection.pasteClipboard(
        clipboard,
        applySamePageOffset: applySamePageOffset,
      );

  // --- History & page operations ---

  void undo() {
    clearLassoSelection();
    if (!document.undo()) return;
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
  }

  void redo() {
    clearLassoSelection();
    if (!document.redo()) return;
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
  }

  void clearPage() {
    clearLassoSelection();
    if (document.isEmpty) return;
    document.clearPage();
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
  }

  /// Loads persisted strokes into [document] during lazy page hydration without
  /// pushing to the Undo/Redo history stack.
  void hydrateInitialStrokes(Iterable<Stroke> strokes) {
    final incoming = <Stroke>[];
    for (final s in strokes) {
      if (document.strokeById(s.id) == null) {
        incoming.add(s);
      }
    }
    if (incoming.isEmpty) return;
    document.insertStrokesInternal(incoming);
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
    );
    _bumpCommittedLayer();
  }

  @override
  void notifyActiveLayer() => _activeLayerSignal.notify();

  @override
  void notifyToolbar() => _toolbarStateSignal.notify();

  @override
  void bumpCommittedLayer() => _bumpCommittedLayer();

  void _bumpCommittedLayer() {
    committedLayerVersion.value++;
  }

  /// Notifies toolbar listeners (e.g., Undo/Redo buttons) when page-level
  /// non-ink commands (such as [PageObject] edits) are recorded in [document].
  void notifyHistoryChanged() {
    _toolbarStateSignal.notify();
  }

  void dispose() {
    _activeSession?.cancel();
    _activeSession = null;
    _cancelHoldToShapeTimer();
    _laserTrail.dispose();
    _clearLiveBake();
    inkCache.dispose();
    committedLayerVersion.dispose();
    _activeLayerSignal.dispose();
    _toolbarStateSignal.dispose();
    diagnostics.dispose();
  }
}

final class _SignalNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

final class _DiagnosticsNotifier extends ValueNotifier<InputDiagnostics> {
  _DiagnosticsNotifier(super.value);

  bool get isObserved => hasListeners;
}
