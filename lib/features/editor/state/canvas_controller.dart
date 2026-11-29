import 'dart:async';
import 'dart:math' as math;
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
  lassoResize,
  lassoRotate,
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

  /// Providers wired by [EditorPageSession] so Scribble-to-erase and Advanced
  /// Lasso can query and mutate [PageObject]s together with ink strokes in ONE
  /// atomic Undo/Redo step.
  List<ScribbleShapeTarget> Function()? shapeTargetsProvider;
  List<PageObject> Function(Iterable<String> shapeIds)? onRemoveShapesForUndo;
  void Function(Iterable<PageObject> restored)? onRestoreShapesForUndo;
  List<PageObject> Function()? pageObjectsProvider;
  void Function(Iterable<PageObject> added)? onAddObjectsForLasso;
  void Function(Iterable<PageObject> updated)? onUpdateObjectsForLasso;
  List<PageObject> Function(Iterable<String> removedIds)?
      onRemoveObjectsForLasso;

  // --- Active gesture state ---
  _GestureSessionKind _session = _GestureSessionKind.none;
  int? _activePointerId;

  // Drawing + pen gesture state
  StrokeInputFilter? _inputFilter;
  StrokeStyle? _activeStyle;
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  StrokeOutline _activeOutline = StrokeOutline.empty;
  bool _activeOutlineDirty = false;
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

  // Advanced Lasso state (Freehand / Rectangular / Tap-to-select + transforms)
  final List<Vec2> _lassoTrail = <Vec2>[];
  LassoMode _activeLassoDrawMode = LassoMode.freehand;
  LassoFilterConfig _activeLassoFilter = const LassoFilterConfig();
  Vec2? _lassoDrawStartPos;
  double _lassoMaxDragDistSq = 0.0;
  Rect2D? _lassoRectPreview;
  AdvancedLassoSelection _advancedLassoSelection = AdvancedLassoSelection.empty;
  final Set<String> _hiddenForLassoDrag = <String>{};
  List<Stroke> _lassoTransformOriginalStrokes = const <Stroke>[];
  List<PageObject> _lassoTransformOriginalObjects = const <PageObject>[];
  Rect2D _lassoTransformInitialBounds = Rect2D.empty;
  Vec2? _lassoTransformStartPos;
  LassoHandleKind? _lassoActiveHandle;
  Transform2D _lassoLiveTransform = Transform2D.identity;
  Vec2 _lassoDragDelta = Vec2.zero;
  double? _lassoLiveRotationDegrees;
  double _lassoZoomHint = 1.0;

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
  StrokeOutline get activeOutline {
    if (_activeOutlineDirty) {
      _activeOutlineDirty = false;
      final style = _activeStyle;
      if (style == null || _activePoints.isEmpty) {
        _activeOutline = StrokeOutline.empty;
      } else {
        final tailStart = _liveTailStartIndex;
        final tailPts = tailStart == 0
            ? _activePoints
            : _activePoints.sublist(tailStart);
        _activeOutline = StrokeOutlineBuilder.build(tailPts, style);
      }
    }
    return _activeOutline;
  }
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
  LassoMode get activeLassoDrawMode => _activeLassoDrawMode;
  Rect2D? get lassoRectPreview => _lassoRectPreview;
  LassoSelection get lassoSelection =>
      _advancedLassoSelection.toCoreSelection();
  AdvancedLassoSelection get advancedLassoSelection => _advancedLassoSelection;
  bool get hasLassoSelection => _advancedLassoSelection.isNotEmpty;
  Set<String> get hiddenStrokeIds => _hiddenForLassoDrag;
  List<Stroke> get lassoDraggedStrokes => _lassoTransformOriginalStrokes;
  Vec2 get lassoDragDelta => _lassoDragDelta;
  Transform2D get lassoLiveTransform => _lassoLiveTransform;
  double? get lassoLiveRotationDegrees => _lassoLiveRotationDegrees;
  double get lassoZoomHint => _lassoZoomHint;
  bool get isLassoTransforming =>
      _session == _GestureSessionKind.lassoDrag ||
      _session == _GestureSessionKind.lassoResize ||
      _session == _GestureSessionKind.lassoRotate;

  /// Updates zoom hint used by Layer 3 to keep lasso handles zoom-invariant.
  void setLassoZoomHint(double zoom) {
    final clamped = zoom.clamp(0.4, 5.0);
    if ((_lassoZoomHint - clamped).abs() < 1e-3) return;
    _lassoZoomHint = clamped;
    if (_advancedLassoSelection.isNotEmpty) {
      _activeLayerSignal.notify();
    }
  }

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
    double zoom = 1.0,
  }) {
    if (_session != _GestureSessionKind.none) return;
    _activePointerId = pointerId;
    _lassoZoomHint = zoom.clamp(0.4, 5.0);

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
      _beginLasso(pagePos, toolState, zoom: zoom);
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
      case _GestureSessionKind.lassoResize:
        _updateLassoResize(pagePos);
      case _GestureSessionKind.lassoRotate:
        _updateLassoRotate(pagePos);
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
      case _GestureSessionKind.lassoResize:
      case _GestureSessionKind.lassoRotate:
        _finishLassoTransform();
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
        _activeOutlineDirty = false;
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
        _lassoDrawStartPos = null;
        _lassoRectPreview = null;
        _lassoMaxDragDistSq = 0.0;
      case _GestureSessionKind.lassoDrag:
      case _GestureSessionKind.lassoResize:
      case _GestureSessionKind.lassoRotate:
        if (_lassoTransformOriginalObjects.isNotEmpty) {
          onUpdateObjectsForLasso?.call(_lassoTransformOriginalObjects);
        }
        _hiddenForLassoDrag.clear();
        _lassoTransformOriginalStrokes = const <Stroke>[];
        _lassoTransformOriginalObjects = const <PageObject>[];
        _lassoTransformStartPos = null;
        _lassoActiveHandle = null;
        _lassoLiveTransform = Transform2D.identity;
        _lassoDragDelta = Vec2.zero;
        _lassoLiveRotationDegrees = null;
        _bumpCommittedLayer();
        _toolbarStateSignal.notify();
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
    }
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

  // --- Advanced Lasso (Freehand / Rectangular / Tap + Resize / 15° Rotate) ---

  List<PageObject> get _currentPageObjects =>
      pageObjectsProvider?.call() ?? const <PageObject>[];

  PageObject? _lookupPageObject(String id) {
    for (final o in _currentPageObjects) {
      if (o.id == id) return o;
    }
    return null;
  }

  void _beginLasso(
    Vec2 pagePos,
    EditorToolState toolState, {
    double zoom = 1.0,
  }) {
    if (_advancedLassoSelection.isNotEmpty &&
        _advancedLassoSelection.hasUnlockedContent) {
      final hitHandle = AdvancedLassoEngine.hitTestHandle(
        pagePos: pagePos,
        bounds: _advancedLassoSelection.bounds,
        zoom: zoom,
      );
      if (hitHandle != null) {
        _beginLassoTransformSession(
          kind: hitHandle == LassoHandleKind.rotateStem
              ? _GestureSessionKind.lassoRotate
              : _GestureSessionKind.lassoResize,
          pagePos: pagePos,
          handle: hitHandle,
        );
        return;
      }

      if (_advancedLassoSelection.bounds.inflate(8.0).contains(pagePos)) {
        _beginLassoTransformSession(
          kind: _GestureSessionKind.lassoDrag,
          pagePos: pagePos,
        );
        return;
      }
    }

    clearLassoSelection();
    _session = _GestureSessionKind.lassoDraw;
    _activeLassoDrawMode = toolState.lassoMode;
    _activeLassoFilter = toolState.toLassoFilterConfig();
    _lassoDrawStartPos = pagePos;
    _lassoMaxDragDistSq = 0.0;
    _lassoRectPreview = null;
    _lassoTrail
      ..clear()
      ..add(pagePos);
    _activeLayerSignal.notify();
  }

  void _beginLassoTransformSession({
    required _GestureSessionKind kind,
    required Vec2 pagePos,
    LassoHandleKind? handle,
  }) {
    _session = kind;
    _lassoTransformStartPos = pagePos;
    _lassoActiveHandle = handle;
    _lassoTransformInitialBounds = _advancedLassoSelection.bounds;
    _lassoLiveTransform = Transform2D.identity;
    _lassoDragDelta = Vec2.zero;
    _lassoLiveRotationDegrees =
        kind == _GestureSessionKind.lassoRotate ? 0.0 : null;

    _hiddenForLassoDrag
      ..clear()
      ..addAll(_advancedLassoSelection.strokeIds);
    _lassoTransformOriginalStrokes = <Stroke>[
      for (final id in _advancedLassoSelection.strokeIds) ?document.strokeById(id),
    ];
    _lassoTransformOriginalObjects = <PageObject>[
      for (final id in _advancedLassoSelection.objectIds)
        if (_lookupPageObject(id) case final obj? when !obj.isLocked) obj,
    ];

    _bumpCommittedLayer();
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  void _updateLassoDraw(Vec2 pagePos) {
    final start = _lassoDrawStartPos;
    if (start != null) {
      final dSq = start.distanceSquaredTo(pagePos);
      if (dSq > _lassoMaxDragDistSq) _lassoMaxDragDistSq = dSq;
    }

    if (_activeLassoDrawMode == LassoMode.rectangular) {
      if (start != null) {
        _lassoRectPreview = Rect2D.fromPoints(start, pagePos);
        _activeLayerSignal.notify();
      }
      return;
    }

    if (_lassoTrail.isEmpty ||
        _lassoTrail.last.distanceSquaredTo(pagePos) >= 9.0) {
      _lassoTrail.add(pagePos);
      _activeLayerSignal.notify();
    }
  }

  void _finishLassoDraw() {
    final start = _lassoDrawStartPos;
    final wasTap = _lassoMaxDragDistSq <
        AdvancedLassoEngine.tapSlopPt * AdvancedLassoEngine.tapSlopPt;

    if (wasTap && start != null) {
      _advancedLassoSelection = AdvancedLassoEngine.selectByTap(
        point: start,
        index: document.spatialIndex,
        objects: _currentPageObjects,
        filter: _activeLassoFilter,
      );
    } else if (_activeLassoDrawMode == LassoMode.rectangular &&
        _lassoRectPreview != null) {
      _advancedLassoSelection = AdvancedLassoEngine.selectRectangular(
        rect: _lassoRectPreview!,
        index: document.spatialIndex,
        objects: _currentPageObjects,
        filter: _activeLassoFilter,
      );
    } else if (_lassoTrail.length >= 3) {
      _advancedLassoSelection = AdvancedLassoEngine.selectFreehand(
        polygon: _lassoTrail,
        index: document.spatialIndex,
        objects: _currentPageObjects,
        filter: _activeLassoFilter,
      );
    }

    _lassoTrail.clear();
    _lassoDrawStartPos = null;
    _lassoRectPreview = null;
    _lassoMaxDragDistSq = 0.0;
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  void _updateLassoDrag(Vec2 pagePos) {
    final start = _lassoTransformStartPos;
    if (start == null) return;
    _lassoDragDelta = pagePos - start;
    _lassoLiveTransform =
        Transform2D.translation(_lassoDragDelta.x, _lassoDragDelta.y);
    _applyLiveObjectsTransform();
    _activeLayerSignal.notify();
  }

  void _updateLassoResize(Vec2 pagePos) {
    final handle = _lassoActiveHandle;
    if (handle == null) return;
    _lassoLiveTransform = AdvancedLassoEngine.computeCornerResizeTransform(
      initialBounds: _lassoTransformInitialBounds,
      draggedCorner: handle,
      pointerPos: pagePos,
    );
    _applyLiveObjectsTransform();
    _activeLayerSignal.notify();
  }

  void _updateLassoRotate(Vec2 pagePos) {
    final start = _lassoTransformStartPos;
    if (start == null) return;
    final rot = AdvancedLassoEngine.computeRotationTransform(
      initialBounds: _lassoTransformInitialBounds,
      dragStartPos: start,
      currentPos: pagePos,
    );
    _lassoLiveTransform = rot.matrix;
    _lassoLiveRotationDegrees = rot.snappedRadians * 180.0 / math.pi;
    _applyLiveObjectsTransform();
    _activeLayerSignal.notify();
  }

  void _applyLiveObjectsTransform() {
    if (_lassoTransformOriginalObjects.isEmpty) return;
    final transformed = <PageObject>[
      for (final obj in _lassoTransformOriginalObjects)
        AdvancedLassoEngine.transformPageObject(obj, _lassoLiveTransform),
    ];
    onUpdateObjectsForLasso?.call(transformed);
  }

  void _finishLassoTransform() {
    final matrix = _lassoLiveTransform;
    final origStrokes = _lassoTransformOriginalStrokes;
    final origObjects = _lassoTransformOriginalObjects;

    final isIdentity = (matrix.a - 1.0).abs() < 1e-4 &&
        matrix.b.abs() < 1e-4 &&
        matrix.c.abs() < 1e-4 &&
        (matrix.d - 1.0).abs() < 1e-4 &&
        matrix.tx.abs() < 0.25 &&
        matrix.ty.abs() < 0.25;

    _hiddenForLassoDrag.clear();
    _lassoTransformOriginalStrokes = const <Stroke>[];
    _lassoTransformOriginalObjects = const <PageObject>[];
    _lassoTransformStartPos = null;
    _lassoActiveHandle = null;
    _lassoLiveTransform = Transform2D.identity;
    _lassoDragDelta = Vec2.zero;
    _lassoLiveRotationDegrees = null;

    if (!isIdentity && (origStrokes.isNotEmpty || origObjects.isNotEmpty)) {
      final afterStrokes = <Stroke>[
        for (final s in origStrokes) s.transformed(matrix),
      ];
      final afterObjects = <PageObject>[
        for (final o in origObjects)
          AdvancedLassoEngine.transformPageObject(o, matrix),
      ];

      if (origObjects.isEmpty) {
        document.transformStrokes(
          origStrokes.map((s) => s.id),
          matrix,
        );
      } else {
        // Apply final stroke & object transforms atomically in one Undo/Redo step.
        if (afterStrokes.isNotEmpty) {
          document.replaceStrokesInternal(afterStrokes);
        }
        onUpdateObjectsForLasso?.call(afterObjects);
        document.pushAppliedCustomAction(
          onApply: () {
            if (afterStrokes.isNotEmpty) {
              document.replaceStrokesInternal(afterStrokes);
            }
            if (afterObjects.isNotEmpty) {
              onUpdateObjectsForLasso?.call(afterObjects);
            }
          },
          onRevert: () {
            if (origStrokes.isNotEmpty) {
              document.replaceStrokesInternal(origStrokes);
            }
            if (origObjects.isNotEmpty) {
              onUpdateObjectsForLasso?.call(origObjects);
            }
          },
        );
      }

      _refreshLassoSelection();
    } else if (origObjects.isNotEmpty) {
      // Snap objects back cleanly if transform ended at identity (e.g. 0° snap).
      onUpdateObjectsForLasso?.call(origObjects);
    }

    _bumpCommittedLayer();
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  void _refreshLassoSelection() {
    _advancedLassoSelection = AdvancedLassoEngine.rebuildSelection(
      strokeIds: _advancedLassoSelection.strokeIds,
      objectIds: _advancedLassoSelection.objectIds,
      lookupStroke: document.strokeById,
      lookupObject: _lookupPageObject,
    );
  }

  /// Programmatically selects a specific set of strokes/objects (useful for
  /// paste, duplicate, and deterministic unit tests).
  void setLassoSelection({
    Iterable<String> strokeIds = const <String>[],
    Iterable<String> objectIds = const <String>[],
  }) {
    _advancedLassoSelection = AdvancedLassoEngine.rebuildSelection(
      strokeIds: strokeIds,
      objectIds: objectIds,
      lookupStroke: document.strokeById,
      lookupObject: _lookupPageObject,
    );
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  void clearLassoSelection() {
    if (_advancedLassoSelection.isEmpty &&
        _lassoTrail.isEmpty &&
        _lassoRectPreview == null) {
      return;
    }
    _advancedLassoSelection = AdvancedLassoSelection.empty;
    _lassoTrail.clear();
    _lassoRectPreview = null;
    _lassoDrawStartPos = null;
    _hiddenForLassoDrag.clear();
    _lassoTransformOriginalStrokes = const <Stroke>[];
    _lassoTransformOriginalObjects = const <PageObject>[];
    _lassoLiveTransform = Transform2D.identity;
    _lassoDragDelta = Vec2.zero;
    _lassoLiveRotationDegrees = null;
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
  }

  /// Deletes all selected strokes and unlocked [PageObject]s in ONE atomic
  /// Undo/Redo step (locked objects remain protected).
  void deleteLassoSelection() {
    if (_advancedLassoSelection.isEmpty) return;
    final strokeIds = List<String>.of(_advancedLassoSelection.strokeIds);
    final unlockedObjIds = <String>[
      for (final id in _advancedLassoSelection.objectIds)
        if (_lookupPageObject(id) case final obj? when !obj.isLocked) id,
    ];
    if (strokeIds.isEmpty && unlockedObjIds.isEmpty) return;

    clearLassoSelection();

    if (unlockedObjIds.isEmpty) {
      document.removeStrokes(strokeIds);
    } else {
      var removedObjects = const <PageObject>[];
      document.removeStrokesWithCustomAction(
        strokeIds: strokeIds,
        onApply: () {
          removedObjects =
              onRemoveObjectsForLasso?.call(unlockedObjIds) ??
                  const <PageObject>[];
        },
        onRevert: () {
          if (removedObjects.isNotEmpty) {
            onAddObjectsForLasso?.call(removedObjects);
          }
        },
      );
    }

    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
  }

  /// Duplicates all selected strokes & unlocked [PageObject]s with a smart
  /// visible offset in ONE atomic Undo/Redo step and selects the duplicates.
  bool duplicateLassoSelection() {
    if (_advancedLassoSelection.isEmpty) return false;
    final offset = AdvancedLassoEngine.smartDuplicateOffset(
      bounds: _advancedLassoSelection.bounds,
      pageWidth: document.pageWidth,
      pageHeight: document.pageHeight,
    );
    final matrix = Transform2D.translation(offset.x, offset.y);

    final newStrokes = <Stroke>[];
    for (final id in _advancedLassoSelection.strokeIds) {
      final s = document.strokeById(id);
      if (s == null) continue;
      newStrokes.add(
        s.transformed(matrix).copyWith(
              id: _uuid.v4(),
              zIndex: document.allocateZIndex(),
            ),
      );
    }

    final newObjects = <PageObject>[];
    for (final id in _advancedLassoSelection.objectIds) {
      final o = _lookupPageObject(id);
      if (o == null || o.isLocked) continue;
      newObjects.add(
        AdvancedLassoEngine.transformPageObject(o, matrix)
            .copyWithId(_uuid.v4()),
      );
    }

    if (newStrokes.isEmpty && newObjects.isEmpty) return false;

    final newStrokeIds = <String>[for (final s in newStrokes) s.id];
    final newObjectIds = <String>[for (final o in newObjects) o.id];

    document.executeCustomAction(
      onApply: () {
        if (newStrokes.isNotEmpty) {
          document.insertStrokesInternal(newStrokes);
        }
        if (newObjects.isNotEmpty) {
          onAddObjectsForLasso?.call(newObjects);
        }
      },
      onRevert: () {
        if (newStrokeIds.isNotEmpty) {
          document.removeStrokeIdsInternal(newStrokeIds);
        }
        if (newObjectIds.isNotEmpty) {
          onRemoveObjectsForLasso?.call(newObjectIds);
        }
      },
    );

    setLassoSelection(strokeIds: newStrokeIds, objectIds: newObjectIds);
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
    return true;
  }

  /// Recolors all selected strokes and unlocked shapes/text boxes in ONE
  /// atomic Undo/Redo step.
  bool recolorLassoSelection(
    int colorArgb, {
    bool colorFollowsTheme = false,
  }) {
    if (_advancedLassoSelection.isEmpty) return false;

    final beforeStrokes = <Stroke>[];
    final afterStrokes = <Stroke>[];
    for (final id in _advancedLassoSelection.strokeIds) {
      final s = document.strokeById(id);
      if (s == null) continue;
      beforeStrokes.add(s);
      afterStrokes.add(
        s.copyWith(
          style: s.style.copyWith(
            colorArgb: colorArgb,
            colorFollowsTheme: s.style.isHighlighter ? false : colorFollowsTheme,
          ),
        ),
      );
    }

    final beforeObjects = <PageObject>[];
    final afterObjects = <PageObject>[];
    for (final id in _advancedLassoSelection.objectIds) {
      final o = _lookupPageObject(id);
      if (o == null || o.isLocked) continue;
      if (o is ShapePageObject) {
        beforeObjects.add(o);
        afterObjects.add(
          o.copyWith(
            strokeColorArgb: colorArgb,
            colorFollowsTheme: colorFollowsTheme,
          ),
        );
      } else if (o is TextPageObject) {
        beforeObjects.add(o);
        afterObjects.add(
          o.copyWith(
            colorArgb: colorArgb,
            colorFollowsTheme: colorFollowsTheme,
          ),
        );
      }
    }

    if (afterStrokes.isEmpty && afterObjects.isEmpty) return false;

    document.executeCustomAction(
      onApply: () {
        if (afterStrokes.isNotEmpty) {
          document.replaceStrokesInternal(afterStrokes);
        }
        if (afterObjects.isNotEmpty) {
          onUpdateObjectsForLasso?.call(afterObjects);
        }
      },
      onRevert: () {
        if (beforeStrokes.isNotEmpty) {
          document.replaceStrokesInternal(beforeStrokes);
        }
        if (beforeObjects.isNotEmpty) {
          onUpdateObjectsForLasso?.call(beforeObjects);
        }
      },
    );

    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
    return true;
  }

  /// Locks or unlocks all [PageObject]s in the active Lasso selection in ONE
  /// atomic Undo/Redo step.
  bool setLassoObjectsLocked(bool locked) {
    if (!_advancedLassoSelection.hasObjects) return false;
    final before = <PageObject>[];
    final after = <PageObject>[];
    for (final id in _advancedLassoSelection.objectIds) {
      final o = _lookupPageObject(id);
      if (o == null || o.isLocked == locked) continue;
      before.add(o);
      after.add(o.copyWithLocked(locked));
    }
    if (after.isEmpty) return false;

    document.executeCustomAction(
      onApply: () => onUpdateObjectsForLasso?.call(after),
      onRevert: () => onUpdateObjectsForLasso?.call(before),
    );
    _refreshLassoSelection();
    _activeLayerSignal.notify();
    _toolbarStateSignal.notify();
    return true;
  }

  /// Copies all selected strokes & objects into an immutable clipboard snapshot.
  LassoClipboardData? copyLassoSelection() {
    if (_advancedLassoSelection.isEmpty) return null;
    final strokes = <Stroke>[
      for (final id in _advancedLassoSelection.strokeIds)
        ?document.strokeById(id),
    ];
    final objects = <PageObject>[
      for (final id in _advancedLassoSelection.objectIds)
        ?_lookupPageObject(id),
    ];
    if (strokes.isEmpty && objects.isEmpty) return null;
    return LassoClipboardData(
      strokes: strokes,
      objects: objects,
      bounds: _advancedLassoSelection.bounds,
    );
  }

  /// Copies selected strokes & unlocked objects and deletes them in ONE atomic
  /// Undo/Redo step.
  LassoClipboardData? cutLassoSelection() {
    if (_advancedLassoSelection.isEmpty) return null;
    final strokes = <Stroke>[
      for (final id in _advancedLassoSelection.strokeIds)
        ?document.strokeById(id),
    ];
    final unlockedObjects = <PageObject>[
      for (final id in _advancedLassoSelection.objectIds)
        if (_lookupPageObject(id) case final obj? when !obj.isLocked) obj,
    ];
    if (strokes.isEmpty && unlockedObjects.isEmpty) return null;
    final clip = LassoClipboardData(
      strokes: strokes,
      objects: unlockedObjects,
      bounds: _advancedLassoSelection.bounds,
    );
    deleteLassoSelection();
    return clip;
  }

  /// Pastes [clipboard] onto this page in ONE atomic Undo/Redo step, assigning
  /// fresh UUIDs and selecting the pasted elements immediately.
  bool pasteLassoClipboard(
    LassoClipboardData clipboard, {
    bool applySamePageOffset = true,
  }) {
    if (clipboard.isEmpty) return false;

    Vec2 offset = Vec2.zero;
    if (applySamePageOffset) {
      offset = AdvancedLassoEngine.smartDuplicateOffset(
        bounds: clipboard.bounds,
        pageWidth: document.pageWidth,
        pageHeight: document.pageHeight,
      );
    } else {
      // Keep pasted selection comfortably inside target page dimensions.
      var dx = 0.0;
      var dy = 0.0;
      if (clipboard.bounds.right > document.pageWidth - 8.0) {
        dx = (document.pageWidth - 8.0) - clipboard.bounds.right;
      }
      if (clipboard.bounds.left + dx < 8.0) {
        dx = 8.0 - clipboard.bounds.left;
      }
      if (clipboard.bounds.bottom > document.pageHeight - 8.0) {
        dy = (document.pageHeight - 8.0) - clipboard.bounds.bottom;
      }
      if (clipboard.bounds.top + dy < 8.0) {
        dy = 8.0 - clipboard.bounds.top;
      }
      offset = Vec2(dx, dy);
    }

    final matrix = Transform2D.translation(offset.x, offset.y);
    final pastedStrokes = <Stroke>[
      for (final s in clipboard.strokes)
        s.transformed(matrix).copyWith(
              id: _uuid.v4(),
              zIndex: document.allocateZIndex(),
            ),
    ];
    final pastedObjects = <PageObject>[
      for (final o in clipboard.objects)
        AdvancedLassoEngine.transformPageObject(
          o.copyWithLocked(false),
          matrix,
        ).copyWithId(_uuid.v4()),
    ];

    if (pastedStrokes.isEmpty && pastedObjects.isEmpty) return false;

    final pastedStrokeIds = <String>[for (final s in pastedStrokes) s.id];
    final pastedObjectIds = <String>[for (final o in pastedObjects) o.id];

    document.executeCustomAction(
      onApply: () {
        if (pastedStrokes.isNotEmpty) {
          document.insertStrokesInternal(pastedStrokes);
        }
        if (pastedObjects.isNotEmpty) {
          onAddObjectsForLasso?.call(pastedObjects);
        }
      },
      onRevert: () {
        if (pastedStrokeIds.isNotEmpty) {
          document.removeStrokeIdsInternal(pastedStrokeIds);
        }
        if (pastedObjectIds.isNotEmpty) {
          onRemoveObjectsForLasso?.call(pastedObjectIds);
        }
      },
    );

    setLassoSelection(strokeIds: pastedStrokeIds, objectIds: pastedObjectIds);
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    _bumpCommittedLayer();
    _toolbarStateSignal.notify();
    return true;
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
