import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../rendering/page_cache_budget.dart';
import '../rendering/page_ink_cache.dart';
import '../rendering/stroke_renderer.dart';

/// Diagnostic metrics updated live for testing stroke fluidity, pressure,
/// point decimation, and palm rejection.
final class InputDiagnostics {
  const InputDiagnostics({
    this.lastPointerKind,
    this.lastPressure = 0.0,
    this.hasHardwarePressure = false,
    this.rejectedTouchEvents = 0,
    this.lastStrokeRawPoints = 0,
    this.lastStrokeCommittedPoints = 0,
    this.strokeCount = 0,
    this.cacheRebuilds = 0,
  });

  final PointerDeviceKind? lastPointerKind;
  final double lastPressure;
  final bool hasHardwarePressure;
  final int rejectedTouchEvents;
  final int lastStrokeRawPoints;
  final int lastStrokeCommittedPoints;
  final int strokeCount;
  final int cacheRebuilds;

  InputDiagnostics copyWith({
    PointerDeviceKind? lastPointerKind,
    double? lastPressure,
    bool? hasHardwarePressure,
    int? rejectedTouchEvents,
    int? lastStrokeRawPoints,
    int? lastStrokeCommittedPoints,
    int? strokeCount,
    int? cacheRebuilds,
  }) =>
      InputDiagnostics(
        lastPointerKind: lastPointerKind ?? this.lastPointerKind,
        lastPressure: lastPressure ?? this.lastPressure,
        hasHardwarePressure: hasHardwarePressure ?? this.hasHardwarePressure,
        rejectedTouchEvents: rejectedTouchEvents ?? this.rejectedTouchEvents,
        lastStrokeRawPoints: lastStrokeRawPoints ?? this.lastStrokeRawPoints,
        lastStrokeCommittedPoints:
            lastStrokeCommittedPoints ?? this.lastStrokeCommittedPoints,
        strokeCount: strokeCount ?? this.strokeCount,
        cacheRebuilds: cacheRebuilds ?? this.cacheRebuilds,
      );
}

/// Ephemeral laser trail sample (never persisted to the page document).
final class LaserSample {
  const LaserSample({
    required this.position,
    required this.createdAtMs,
    this.isBreak = false,
  });

  final Vec2 position;
  final int createdAtMs;
  final bool isBreak;
}

enum _GestureSessionKind {
  none,
  drawing,
  shapeAdjust,
  erasing,
  lassoDraw,
  lassoDrag,
  laser,
  shapeCreate,
}

/// High-frequency (120Hz) controller for a single page canvas.
///
/// Decoupled from Riverpod so `PointerMoveEvent` updates repaint ONLY Layer 3
/// ([activeLayerListenable]) without rebuilding any Flutter widgets or Layer 2
/// ([committedLayerVersion]).
final class CanvasController {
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
  static const int laserLifetimeMs = 1500;
  static const int maxLaserSamples = 72;

  // Incremental live baking parameters for long opaque pen strokes (O(1)/frame).
  static const int _liveBakeTriggerTailPoints = 56;
  static const int _liveBakeKeepTailPoints = 20;
  static const int _liveBakeOverlapPoints = 14;

  final PageInkDocument document;
  final PageInkCache inkCache;

  /// Fires ONLY when Layer 2 (committed ink picture cache) must repaint.
  final ValueNotifier<int> committedLayerVersion = ValueNotifier<int>(0);

  /// Fires on every pointer move for Layer 3 (active stroke / eraser / lasso / shape preview).
  final _SignalNotifier _activeLayerSignal = _SignalNotifier();
  Listenable get activeLayerListenable => _activeLayerSignal;

  /// Fires ONLY for the dedicated Laser Pointer `RepaintBoundary`.
  final _SignalNotifier _laserLayerSignal = _SignalNotifier();
  Listenable get laserLayerListenable => _laserLayerSignal;

  /// Fires when toolbar-relevant status changes (undo/redo availability,
  /// lasso selection presence, diagnostics).
  final _DiagnosticsNotifier _diagnostics =
      _DiagnosticsNotifier(const InputDiagnostics());
  ValueNotifier<InputDiagnostics> get diagnostics => _diagnostics;
  int _lastDiagnosticsUpdateMicros = 0;

  static const int _diagnosticsThrottleMicros = 100000; // 100ms (max 10Hz)

  final _SignalNotifier _toolbarStateSignal = _SignalNotifier();
  Listenable get toolbarStateListenable => _toolbarStateSignal;

  /// Optional callback fired when a preset shape drag finishes.
  void Function(ShapePageObject shape)? onShapeCreated;

  /// Optional callback fired when an erasing gesture completes (`PointerUp`).
  /// [wasForcedEraser] is true when erasing was triggered via an inverted
  /// stylus tail while another tool remained selected.
  void Function({required bool didErase, required bool wasForcedEraser})?
      onEraseGestureCompleted;

  /// Providers wired by [EditorPageSession] so Scribble-to-erase can detect and
  /// remove preset [ShapePageObject]s together with ink strokes in ONE Undo/Redo step.
  List<ScribbleShapeTarget> Function()? shapeTargetsProvider;
  List<PageObject> Function(Iterable<String> shapeIds)? onRemoveShapesForUndo;
  void Function(Iterable<PageObject> restored)? onRestoreShapesForUndo;

  // --- Active gesture state ---
  _GestureSessionKind _session = _GestureSessionKind.none;
  int? _activePointerId;

  // Drawing + pen gesture state
  StrokeInputFilter? _inputFilter;
  StrokeStyle? _activeStyle;
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  StrokeOutline _activeOutline = StrokeOutline.empty;
  final List<StrokeOutline> _liveBakedOutlines = <StrokeOutline>[];
  int _liveBakedEndIndex = 0;
  int _liveBakedVersion = 0;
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

  // Eraser state (supports both PrecisionEraser and Whole-Stroke StrokeEraser)
  EraserStrategy? _activeEraser;
  EraserMode _activeEraserMode = EraserMode.wholeStroke;
  bool _wasForcedEraser = false;
  Vec2? _eraserCursor;
  Vec2? _eraserHoverCursor;
  double _eraserHoverRadius = 12.0;
  EraserMode _eraserHoverMode = EraserMode.wholeStroke;

  /// Pre-existing strokes removed or split during the current erase gesture.
  final Map<String, Stroke> _erasedOriginals = <String, Stroke>{};

  /// Newly created split fragments still alive in the current erase gesture.
  final Map<String, Stroke> _erasedCreated = <String, Stroke>{};

  // Lasso state
  final List<Vec2> _lassoTrail = <Vec2>[];
  LassoSelection _lassoSelection = LassoSelection.empty;
  final Set<String> _hiddenForLassoDrag = <String>{};
  List<Stroke> _lassoDraggedStrokes = const <Stroke>[];
  Vec2? _lassoDragStart;
  Vec2 _lassoDragDelta = Vec2.zero;

  // Laser pointer ephemeral trail state (~1.5s fade, never persisted)
  final List<LaserSample> _laserSamples = <LaserSample>[];
  Timer? _laserFadeTimer;

  // Preset shape drag creation preview
  Vec2? _shapeCreateStart;
  ShapePageObject? _activeShapePreview;

  // --- Read-only getters for painters & UI ---
  bool get isSessionActive => _session != _GestureSessionKind.none;
  int? get activePointerId => _activePointerId;

  StrokeStyle? get activeStyle => _activeStyle;
  List<StrokePoint> get activePoints => _activePoints;
  StrokeOutline get activeOutline => _activeOutline;
  bool get hasLiveBakedChunks => _liveBakedOutlines.isNotEmpty;
  int get liveBakedChunkCount => _liveBakedOutlines.length;
  int get liveTailPointCount =>
      _activePoints.length - _liveTailStartIndex;
  List<StrokePoint> get activeTailPoints {
    final start = _liveTailStartIndex;
    if (start <= 0) return _activePoints;
    if (start >= _activePoints.length) return const <StrokePoint>[];
    return _activePoints.sublist(start);
  }
  RecognizedShape? get recognizedShape => _recognizedShape;
  bool get isAdjustingHoldShape => _session == _GestureSessionKind.shapeAdjust;

  int get _liveTailStartIndex => _liveBakedOutlines.isEmpty
      ? 0
      : math.max(0, _liveBakedEndIndex - _liveBakeOverlapPoints);

  /// Only opaque solid pen strokes use incremental chunk baking; translucent
  /// tools (highlighter, pencil) and dashed/dotted patterns stay on the full
  /// integral path to guarantee zero alpha-overlap or dash-phase artifacts.
  static bool _supportsIncrementalBake(StrokeStyle style) =>
      !style.isHighlighter &&
      !style.isPencil &&
      !style.isUniformShape &&
      style.opacity >= 0.999 &&
      style.lineType == StrokeLineType.solid;

  /// Returns a cached [ui.Picture] of settled live stroke chunks (re-recorded
  /// only when a new chunk bakes or [isDarkBackground] changes — O(1) per frame).
  ui.Picture? obtainLiveBakedPicture({required bool isDarkBackground}) {
    final style = _activeStyle;
    if (style == null || _liveBakedOutlines.isEmpty) return null;
    if (_liveBakedPicture != null &&
        _liveBakedPictureVersion == _liveBakedVersion &&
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
    for (final outline in _liveBakedOutlines) {
      StrokeRenderer.drawRawStroke(
        canvas,
        _activePoints,
        style,
        prebuiltOutline: outline,
        isDarkBackground: isDarkBackground,
      );
    }
    _liveBakedPicture = recorder.endRecording();
    _liveBakedPictureVersion = _liveBakedVersion;
    _liveBakedPictureDark = isDarkBackground;
    return _liveBakedPicture;
  }

  void _clearLiveBake() {
    _liveBakedOutlines.clear();
    _liveBakedEndIndex = 0;
    _liveBakedVersion = 0;
    _liveBakedPicture?.dispose();
    _liveBakedPicture = null;
    _liveBakedPictureVersion = -1;
  }

  Vec2? get eraserCursor => _eraserCursor ?? _eraserHoverCursor;
  double get eraserRadius => _activeEraser?.radius ?? _eraserHoverRadius;
  EraserMode get eraserCursorMode =>
      _activeEraser != null ? _activeEraserMode : _eraserHoverMode;
  bool get isEraserActivelyDragging => _session == _GestureSessionKind.erasing;

  /// Updates the hover-only eraser cursor on Layer 3 without rebuilding widgets.
  void updateEraserHover(
    Vec2 pagePos, {
    required double radius,
    required EraserMode mode,
  }) {
    _eraserHoverCursor = pagePos;
    _eraserHoverRadius = radius;
    _eraserHoverMode = mode;
    if (_session != _GestureSessionKind.erasing) {
      _activeLayerSignal.notify();
    }
  }

  /// Clears any hover-only eraser cursor from Layer 3.
  void clearEraserHover() {
    if (_eraserHoverCursor == null) return;
    _eraserHoverCursor = null;
    if (_session != _GestureSessionKind.erasing) {
      _activeLayerSignal.notify();
    }
  }

  List<Vec2> get lassoTrail => _lassoTrail;
  LassoSelection get lassoSelection => _lassoSelection;
  bool get hasLassoSelection => _lassoSelection.isNotEmpty;
  Set<String> get hiddenStrokeIds => _hiddenForLassoDrag;
  List<Stroke> get lassoDraggedStrokes => _lassoDraggedStrokes;
  Vec2 get lassoDragDelta => _lassoDragDelta;

  List<LaserSample> get laserSamples => _laserSamples;
  ShapePageObject? get activeShapePreview => _activeShapePreview;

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
  }) {
    if (_session != _GestureSessionKind.none) return;
    _activePointerId = pointerId;

    _lastDiagnosticsUpdateMicros = timestampMicros;
    diagnostics.value = diagnostics.value.copyWith(
      lastPointerKind: kind,
      lastPressure: pressure,
      hasHardwarePressure: hasHardwarePressure,
    );

    if (forceEraser || toolState.activeMode == EditorActiveMode.strokeEraser) {
      clearLassoSelection();
      _beginEraser(
        pagePos,
        toolState.toEraser(),
        mode: toolState.eraserMode,
        wasForcedEraser: forceEraser,
      );
      return;
    }

    if (toolState.activeMode == EditorActiveMode.lasso) {
      _beginLasso(pagePos);
      return;
    }

    if (toolState.activeMode == EditorActiveMode.laser) {
      clearLassoSelection();
      _beginLaser(pagePos);
      return;
    }

    if (toolState.activeMode == EditorActiveMode.shape) {
      clearLassoSelection();
      _beginShapeCreate(pagePos, toolState);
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
      case _GestureSessionKind.erasing:
        _updateEraser(pagePos);
      case _GestureSessionKind.lassoDraw:
        _updateLassoDraw(pagePos);
      case _GestureSessionKind.lassoDrag:
        _updateLassoDrag(pagePos);
      case _GestureSessionKind.laser:
        _updateLaser(pagePos);
      case _GestureSessionKind.shapeCreate:
        _updateShapeCreate(pagePos);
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
      case _GestureSessionKind.erasing:
        _finishEraser();
      case _GestureSessionKind.lassoDraw:
        _finishLassoDraw();
      case _GestureSessionKind.lassoDrag:
        _finishLassoDrag();
      case _GestureSessionKind.laser:
        _finishLaser();
      case _GestureSessionKind.shapeCreate:
        _finishShapeCreate();
    }

    _session = _GestureSessionKind.none;
    _activePointerId = null;
  }

  void cancelPointer(int pointerId) {
    if (_activePointerId != pointerId) return;

    _cancelHoldToShapeTimer();
    switch (_session) {
      case _GestureSessionKind.drawing:
      case _GestureSessionKind.shapeAdjust:
        _clearLiveBake();
        _activePoints.clear();
        _activeOutline = StrokeOutline.empty;
        _activeStyle = null;
        _inputFilter = null;
        _recognizedShape = null;
      case _GestureSessionKind.erasing:
        final hadChanges =
            _erasedOriginals.isNotEmpty || _erasedCreated.isNotEmpty;
        if (_erasedCreated.isNotEmpty) {
          document.removeStrokeIdsInternal(_erasedCreated.keys);
          _erasedCreated.clear();
        }
        if (_erasedOriginals.isNotEmpty) {
          document.insertStrokesInternal(_erasedOriginals.values);
          _erasedOriginals.clear();
        }
        if (hadChanges) {
          diagnostics.value = diagnostics.value.copyWith(
            strokeCount: document.strokeCount,
            cacheRebuilds: inkCache.rebuildCount + 1,
          );
          _bumpCommittedLayer();
        }
        _eraserCursor = null;
        _activeEraser = null;
        _wasForcedEraser = false;
      case _GestureSessionKind.lassoDraw:
        _lassoTrail.clear();
      case _GestureSessionKind.lassoDrag:
        _hiddenForLassoDrag.clear();
        _lassoDraggedStrokes = const <Stroke>[];
        _lassoDragDelta = Vec2.zero;
        _lassoDragStart = null;
        _bumpCommittedLayer();
      case _GestureSessionKind.laser:
        break;
      case _GestureSessionKind.shapeCreate:
        _shapeCreateStart = null;
        _activeShapePreview = null;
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
      _activeOutline = StrokeOutlineBuilder.build(_activePoints, style);
    }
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

    if (_supportsIncrementalBake(style)) {
      // Periodically bake settled prefix segments into a cached chunk so
      // long continuous strokes (400+ pts) stay strictly O(1) per frame.
      if (_activePoints.length - _liveBakedEndIndex >=
          _liveBakeTriggerTailPoints) {
        final sliceStart = _liveBakedOutlines.isEmpty
            ? 0
            : math.max(0, _liveBakedEndIndex - _liveBakeOverlapPoints);
        final sliceEnd = _activePoints.length - _liveBakeKeepTailPoints;
        if (sliceEnd - sliceStart >= 8) {
          _liveBakedOutlines.add(
            StrokeOutlineBuilder.build(
              _activePoints.sublist(sliceStart, sliceEnd),
              style,
            ),
          );
          _liveBakedEndIndex = sliceEnd;
          _liveBakedVersion++;
        }
      }
      final tailStart = _liveTailStartIndex;
      final tailPts = tailStart == 0
          ? _activePoints
          : _activePoints.sublist(tailStart);
      _activeOutline = StrokeOutlineBuilder.build(tailPts, style);
    } else {
      _activeOutline = StrokeOutlineBuilder.build(_activePoints, style);
    }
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
    _activeStyle = null;
    _inputFilter = null;
    _activeLayerSignal.notify();
  }

  // --- Ephemeral Laser Pointer (~1.5s fade, capped buffer, never persisted) ---

  void _beginLaser(Vec2 pagePos) {
    _session = _GestureSessionKind.laser;
    final now = DateTime.now().millisecondsSinceEpoch;
    pruneExpiredLaserSamples(now);
    _laserSamples.add(
      LaserSample(position: pagePos, createdAtMs: now, isBreak: true),
    );
    _enforceLaserCap();
    _ensureLaserFadeTimer();
    _laserLayerSignal.notify();
  }

  void _updateLaser(Vec2 pagePos) {
    if (_laserSamples.isNotEmpty &&
        _laserSamples.last.position.distanceSquaredTo(pagePos) < 9.0) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    pruneExpiredLaserSamples(now);
    _laserSamples.add(LaserSample(position: pagePos, createdAtMs: now));
    _enforceLaserCap();
    _ensureLaserFadeTimer();
    _laserLayerSignal.notify();
  }

  void _finishLaser() {
    // Trail continues fading naturally via _laserFadeTimer until empty.
    _ensureLaserFadeTimer();
  }

  void _enforceLaserCap() {
    if (_laserSamples.length > maxLaserSamples) {
      _laserSamples.removeRange(0, _laserSamples.length - maxLaserSamples);
    }
  }

  /// Drops laser samples older than [laserLifetimeMs] immediately. Safe to call
  /// right before painting.
  void pruneExpiredLaserSamples([int? nowMs]) {
    if (_laserSamples.isEmpty) return;
    final cutoff = (nowMs ?? DateTime.now().millisecondsSinceEpoch) -
        laserLifetimeMs;
    var dropCount = 0;
    while (dropCount < _laserSamples.length &&
        _laserSamples[dropCount].createdAtMs < cutoff) {
      dropCount++;
    }
    if (dropCount > 0) {
      _laserSamples.removeRange(0, dropCount);
    }
    _enforceLaserCap();
  }

  void _ensureLaserFadeTimer() {
    if (_laserFadeTimer != null) return;
    _laserFadeTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _pruneLaserTrail(),
    );
  }

  void _pruneLaserTrail() {
    pruneExpiredLaserSamples();
    if (_laserSamples.isEmpty) {
      _laserFadeTimer?.cancel();
      _laserFadeTimer = null;
    }
    _laserLayerSignal.notify();
  }

  // --- Preset Shape Drag Creation ---

  void _beginShapeCreate(Vec2 pagePos, EditorToolState toolState) {
    _session = _GestureSessionKind.shapeCreate;
    _shapeCreateStart = pagePos;
    _activeShapePreview = ShapePageObject(
      id: _uuid.v4(),
      x: pagePos.x,
      y: pagePos.y,
      width: 2.0,
      height: 2.0,
      shapeKind: toolState.selectedShapeKind,
      strokeColorArgb: toolState.shapeColorArgb,
      strokeWidth: toolState.shapeStrokeWidth,
      colorFollowsTheme: toolState.shapeColorFollowsTheme,
    );
    _activeLayerSignal.notify();
  }

  void _updateShapeCreate(Vec2 pagePos) {
    final start = _shapeCreateStart;
    final preview = _activeShapePreview;
    if (start == null || preview == null) return;

    final left = math.min(start.x, pagePos.x);
    final top = math.min(start.y, pagePos.y);
    final w = math.max(8.0, (pagePos.x - start.x).abs());
    final h = math.max(8.0, (pagePos.y - start.y).abs());
    _activeShapePreview = preview.copyWithRect(
      x: left,
      y: top,
      width: w,
      height: h,
    );
    _activeLayerSignal.notify();
  }

  void _finishShapeCreate() {
    final created = _activeShapePreview;
    _shapeCreateStart = null;
    _activeShapePreview = null;
    _activeLayerSignal.notify();

    if (created != null && (created.width >= 12.0 || created.height >= 12.0)) {
      onShapeCreated?.call(created);
    } else if (created != null) {
      // Single click spawns a neat default-sized shape centered at tap.
      const defaultW = 110.0;
      const defaultH = 90.0;
      onShapeCreated?.call(
        created.copyWithRect(
          x: math.max(8.0, created.x - defaultW * 0.5),
          y: math.max(8.0, created.y - defaultH * 0.5),
          width: defaultW,
          height: defaultH,
        ),
      );
    }
  }

  // --- Eraser (Precision partial-stroke & Whole-Stroke) implementation ---

  void _beginEraser(
    Vec2 pagePos,
    EraserStrategy eraser, {
    required EraserMode mode,
    required bool wasForcedEraser,
  }) {
    _session = _GestureSessionKind.erasing;
    _activeEraser = eraser;
    _activeEraserMode = mode;
    _wasForcedEraser = wasForcedEraser;
    _eraserCursor = pagePos;
    _eraserHoverRadius = eraser.radius;
    _eraserHoverMode = mode;
    _erasedOriginals.clear();
    _erasedCreated.clear();

    final result = eraser.erasePoint(pagePos, document.spatialIndex);
    _applyTransientErase(result);
    _activeLayerSignal.notify();
  }

  void _updateEraser(Vec2 pagePos) {
    final eraser = _activeEraser;
    final prev = _eraserCursor;
    if (eraser == null || prev == null) return;

    final result = eraser.eraseSegment(prev, pagePos, document.spatialIndex);
    _eraserCursor = pagePos;
    _applyTransientErase(result);
    _activeLayerSignal.notify();
  }

  void _applyTransientErase(EraserStepResult result) {
    if (!result.hasChanges) return;
    final removed = document.removeStrokesTransient(result.removedStrokeIds);
    if (removed.isEmpty && result.addedStrokes.isEmpty) return;

    for (final s in removed) {
      if (_erasedCreated.remove(s.id) == null) {
        _erasedOriginals[s.id] = s;
      }
    }

    if (result.addedStrokes.isNotEmpty) {
      document.insertStrokesInternal(result.addedStrokes);
      for (final s in result.addedStrokes) {
        _erasedCreated[s.id] = s;
      }
    }

    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
  }

  void _finishEraser() {
    final hadChanges =
        _erasedOriginals.isNotEmpty || _erasedCreated.isNotEmpty;
    if (hadChanges) {
      final removedOrig = List<Stroke>.of(_erasedOriginals.values);
      final addedFinal = List<Stroke>.of(_erasedCreated.values);
      _erasedOriginals.clear();
      _erasedCreated.clear();

      if (addedFinal.isEmpty) {
        document.commitTransientRemovals(removedOrig);
      } else {
        document.pushAppliedCustomAction(
          onApply: () {
            if (removedOrig.isNotEmpty) {
              document.removeStrokeIdsInternal(removedOrig.map((s) => s.id));
            }
            if (addedFinal.isNotEmpty) {
              document.insertStrokesInternal(addedFinal);
            }
          },
          onRevert: () {
            if (addedFinal.isNotEmpty) {
              document.removeStrokeIdsInternal(addedFinal.map((s) => s.id));
            }
            if (removedOrig.isNotEmpty) {
              document.insertStrokesInternal(removedOrig);
            }
          },
        );
      }
      _toolbarStateSignal.notify();
    }

    final forced = _wasForcedEraser;
    _eraserCursor = null;
    _activeEraser = null;
    _wasForcedEraser = false;
    _activeLayerSignal.notify();

    onEraseGestureCompleted?.call(
      didErase: hadChanges,
      wasForcedEraser: forced,
    );
  }

  // --- Lasso selection & drag implementation ---

  void _beginLasso(Vec2 pagePos) {
    if (_lassoSelection.isNotEmpty &&
        _lassoSelection.bounds.inflate(8.0).contains(pagePos)) {
      _session = _GestureSessionKind.lassoDrag;
      _lassoDragStart = pagePos;
      _lassoDragDelta = Vec2.zero;
      _hiddenForLassoDrag
        ..clear()
        ..addAll(_lassoSelection.strokeIds);
      _lassoDraggedStrokes = [
        for (final id in _lassoSelection.strokeIds) ?document.strokeById(id),
      ];
      _bumpCommittedLayer();
      _activeLayerSignal.notify();
      return;
    }

    clearLassoSelection();
    _session = _GestureSessionKind.lassoDraw;
    _lassoTrail
      ..clear()
      ..add(pagePos);
    _activeLayerSignal.notify();
  }

  void _updateLassoDraw(Vec2 pagePos) {
    if (_lassoTrail.isEmpty ||
        _lassoTrail.last.distanceSquaredTo(pagePos) >= 9.0) {
      _lassoTrail.add(pagePos);
      _activeLayerSignal.notify();
    }
  }

  void _finishLassoDraw() {
    if (_lassoTrail.length >= 3) {
      _lassoSelection = LassoEngine.selectStrokes(
        polygon: _lassoTrail,
        index: document.spatialIndex,
      );
    }
    _lassoTrail.clear();
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  void _updateLassoDrag(Vec2 pagePos) {
    final start = _lassoDragStart;
    if (start == null) return;
    _lassoDragDelta = pagePos - start;
    _activeLayerSignal.notify();
  }

  void _finishLassoDrag() {
    final delta = _lassoDragDelta;
    final ids = _lassoSelection.strokeIds;

    _hiddenForLassoDrag.clear();
    _lassoDraggedStrokes = const <Stroke>[];
    _lassoDragStart = null;
    _lassoDragDelta = Vec2.zero;

    if (ids.isNotEmpty && delta.lengthSquared > 0.25) {
      final matrix = Transform2D.translation(delta.x, delta.y);
      document.transformStrokes(ids, matrix);
      var nextBounds = Rect2D.empty;
      for (final id in ids) {
        final s = document.strokeById(id);
        if (s != null) nextBounds = nextBounds.union(s.bounds);
      }
      _lassoSelection = LassoSelection(strokeIds: ids, bounds: nextBounds);
      _toolbarStateSignal.notify();
    }

    _bumpCommittedLayer();
    _activeLayerSignal.notify();
  }

  void clearLassoSelection() {
    if (_lassoSelection.isEmpty && _lassoTrail.isEmpty) return;
    _lassoSelection = LassoSelection.empty;
    _lassoTrail.clear();
    _hiddenForLassoDrag.clear();
    _lassoDraggedStrokes = const <Stroke>[];
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  void deleteLassoSelection() {
    if (_lassoSelection.isEmpty) return;
    final ids = _lassoSelection.strokeIds;
    clearLassoSelection();
    document.removeStrokes(ids);
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
  }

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

  void _bumpCommittedLayer() {
    committedLayerVersion.value++;
  }

  /// Notifies toolbar listeners (e.g., Undo/Redo buttons) when page-level
  /// non-ink commands (such as [PageObject] edits) are recorded in [document].
  void notifyHistoryChanged() {
    _toolbarStateSignal.notify();
  }

  void dispose() {
    _cancelHoldToShapeTimer();
    _laserFadeTimer?.cancel();
    _laserFadeTimer = null;
    _clearLiveBake();
    inkCache.dispose();
    committedLayerVersion.dispose();
    _activeLayerSignal.dispose();
    _laserLayerSignal.dispose();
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
