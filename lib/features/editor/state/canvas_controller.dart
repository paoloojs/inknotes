import 'dart:ui' as ui;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../rendering/page_cache_budget.dart';
import '../rendering/page_ink_cache.dart';
import 'canvas_host.dart';
import 'input_diagnostics.dart';
import 'page_objects_bridge.dart';
import 'sessions/eraser_session.dart';
import 'sessions/gesture_session.dart';
import 'sessions/laser_session.dart';
import 'sessions/lasso_gesture_session.dart';
import 'sessions/shape_create_session.dart';
import 'sessions/stroke_session.dart';
import 'tools/eraser_hover.dart';
import 'tools/laser_trail.dart';
import 'tools/lasso_selection_controller.dart';

export 'input_diagnostics.dart';
export 'tools/laser_trail.dart' show LaserSample;

/// High-frequency facade and gesture router for a single page canvas.
///
/// Owns page-level infrastructure (`document`, `inkCache`, listenables,
/// diagnostics, and `PageObjectsBridge`), delegates persistent tool state to
/// dedicated controllers (`LaserTrail`, `EraserHover`, `LassoSelectionController`),
/// and dispatches ephemeral pointer gestures to [GestureSession] instances.
final class CanvasController
    with PageObjectsBridgeForwarders
    implements CanvasHost {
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
      diagnostics.value =
          diagnostics.value.copyWith(strokeCount: document.strokeCount);
    }
  }

  static const Duration holdToShapeDuration = StrokeSession.holdToShapeDuration;
  static const int laserLifetimeMs = LaserTrail.lifetimeMs;
  static const int maxLaserSamples = LaserTrail.maxSamples;
  static const int _diagnosticsThrottleMicros = 100000; // 100ms (max 10Hz)

  @override
  final PageInkDocument document;
  @override
  final PageInkCache inkCache;

  final ValueNotifier<int> committedLayerVersion = ValueNotifier<int>(0);
  final _SignalNotifier _activeLayerSignal = _SignalNotifier();
  final _SignalNotifier _toolbarStateSignal = _SignalNotifier();
  final _DiagnosticsNotifier _diagnostics =
      _DiagnosticsNotifier(const InputDiagnostics());
  final PageObjectsBridge _pageObjects = PageObjectsBridge();

  final LaserTrail _laserTrail = LaserTrail();
  final EraserHover _eraserHover = EraserHover();
  late final LassoSelectionController _lassoSelection =
      LassoSelectionController(this);

  int _lastDiagnosticsUpdateMicros = 0;
  GestureSession? _activeSession;
  int? _activePointerId;

  Listenable get activeLayerListenable => _activeLayerSignal;
  Listenable get laserLayerListenable => _laserTrail.layerListenable;
  Listenable get toolbarStateListenable => _toolbarStateSignal;
  @override
  ValueNotifier<InputDiagnostics> get diagnostics => _diagnostics;
  @override
  PageObjectsBridge get pageObjects => _pageObjects;

  // --- Read-only getters for painters & UI ---
  bool get isSessionActive => _activeSession != null;
  int? get activePointerId => _activePointerId;
  bool get canUndo => document.canUndo;
  bool get canRedo => document.canRedo;

  StrokeSession? get _stroke =>
      _activeSession is StrokeSession ? _activeSession! as StrokeSession : null;
  EraserSession? get _eraser =>
      _activeSession is EraserSession ? _activeSession! as EraserSession : null;
  LassoGestureSession? get _lasso => _activeSession is LassoGestureSession
      ? _activeSession! as LassoGestureSession
      : null;

  StrokeStyle? get activeStyle => _stroke?.activeStyle;
  List<StrokePoint> get activePoints =>
      _stroke?.activePoints ?? const <StrokePoint>[];
  StrokeOutline get activeOutline =>
      _stroke?.activeOutline ?? StrokeOutline.empty;
  bool get hasLiveBakedChunks => _stroke?.hasLiveBakedChunks ?? false;
  int get liveBakedChunkCount => _stroke?.liveBakedChunkCount ?? 0;
  int get liveTailPointCount => _stroke?.liveTailPointCount ?? 0;
  List<StrokePoint> get activeTailPoints =>
      _stroke?.activeTailPoints ?? const <StrokePoint>[];
  RecognizedShape? get recognizedShape => _stroke?.recognizedShape;
  bool get isAdjustingHoldShape => _stroke?.isAdjustingHoldShape ?? false;
  ui.Picture? obtainLiveBakedPicture({required bool isDarkBackground}) =>
      _stroke?.obtainLiveBakedPicture(isDarkBackground: isDarkBackground);

  Vec2? get eraserCursor => _eraser?.cursor ?? _eraserHover.cursor;
  double get eraserRadius => _eraser?.radius ?? _eraserHover.radius;
  EraserMode get eraserCursorMode =>
      (_eraser?.hasActiveEraser ?? false) ? _eraser!.mode : _eraserHover.mode;
  bool get isEraserActivelyDragging => _activeSession is EraserSession;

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

  void clearEraserHover() => _eraserHover.clear(
        isErasing: isEraserActivelyDragging,
        notifyActiveLayer: notifyActiveLayer,
      );

  List<Vec2> get lassoTrail => _lasso?.trail ?? const <Vec2>[];
  LassoMode get activeLassoDrawMode => _lassoSelection.lastDrawMode;
  Rect2D? get lassoRectPreview => _lasso?.rectPreview;
  LassoSelection get lassoSelection => _lassoSelection.coreSelection;
  AdvancedLassoSelection get advancedLassoSelection =>
      _lassoSelection.selection;
  bool get hasLassoSelection => _lassoSelection.hasSelection;
  Set<String> get hiddenStrokeIds => _lasso?.hiddenStrokeIds ?? const <String>{};
  List<Stroke> get lassoDraggedStrokes =>
      _lasso?.draggedStrokes ?? const <Stroke>[];
  Vec2 get lassoDragDelta => _lasso?.dragDelta ?? Vec2.zero;
  Transform2D get lassoLiveTransform =>
      _lasso?.liveTransform ?? Transform2D.identity;
  double? get lassoLiveRotationDegrees => _lasso?.liveRotationDegrees;
  double get lassoZoomHint => _lassoSelection.zoomHint;
  bool get isLassoTransforming => _lasso?.isTransforming ?? false;
  void setLassoZoomHint(double zoom) => _lassoSelection.setZoomHint(zoom);

  List<LaserSample> get laserSamples => _laserTrail.samples;
  void pruneExpiredLaserSamples([int? nowMs]) => _laserTrail.pruneExpired(nowMs);

  ShapePageObject? get activeShapePreview => _activeSession is ShapeCreateSession
      ? (_activeSession! as ShapeCreateSession).preview
      : null;

  void recordRejectedTouch() {
    diagnostics.value = diagnostics.value.copyWith(
      lastPointerKind: PointerDeviceKind.touch,
      rejectedTouchEvents: diagnostics.value.rejectedTouchEvents + 1,
    );
  }

  // --- Pointer gesture router ---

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
    if (_activeSession != null) return;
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

    clearLassoSelection();
    if (toolState.activeMode == EditorActiveMode.laser) {
      _activeSession = LaserSession(_laserTrail, pagePos);
      return;
    }
    if (toolState.activeMode == EditorActiveMode.shape) {
      _activeSession = ShapeCreateSession(
        host: this,
        startPos: pagePos,
        toolState: toolState,
      );
      return;
    }

    _activeSession = StrokeSession(
      host: this,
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

    if (_diagnostics.isObserved &&
        (timestampMicros - _lastDiagnosticsUpdateMicros).abs() >=
            _diagnosticsThrottleMicros) {
      _lastDiagnosticsUpdateMicros = timestampMicros;
      _diagnostics.value = _diagnostics.value.copyWith(
        lastPointerKind: kind,
        lastPressure: pressure,
      );
    }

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
        kind: diagnostics.value.lastPointerKind ?? PointerDeviceKind.unknown,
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
    notifyActiveLayer();
  }

  // --- Lasso selection & commands ---

  void setLassoSelection({
    Iterable<String> strokeIds = const <String>[],
    Iterable<String> objectIds = const <String>[],
  }) =>
      _lassoSelection.setSelection(strokeIds: strokeIds, objectIds: objectIds);

  void clearLassoSelection() {
    final activeLasso = _lasso;
    _lassoSelection.clear(
      hasActivePreview: activeLasso?.hasActivePreview ?? false,
      onClearPreview: activeLasso?.clearVisualPreview,
    );
  }

  void deleteLassoSelection() =>
      _lassoSelection.deleteSelection(onClearSelection: clearLassoSelection);

  bool duplicateLassoSelection() => _lassoSelection.duplicateSelection();

  bool recolorLassoSelection(int colorArgb, {bool colorFollowsTheme = false}) =>
      _lassoSelection.recolorSelection(
        colorArgb,
        colorFollowsTheme: colorFollowsTheme,
      );

  bool setLassoObjectsLocked(bool locked) =>
      _lassoSelection.setObjectsLocked(locked);

  LassoClipboardData? copyLassoSelection() => _lassoSelection.copySelection();

  LassoClipboardData? cutLassoSelection() =>
      _lassoSelection.cutSelection(onClearSelection: clearLassoSelection);

  bool pasteLassoClipboard(
    LassoClipboardData clipboard, {
    bool applySamePageOffset = true,
  }) =>
      _lassoSelection.pasteClipboard(
        clipboard,
        applySamePageOffset: applySamePageOffset,
      );

  // --- History, page operations & CanvasHost signals ---

  void undo() {
    clearLassoSelection();
    if (!document.undo()) return;
    _commitDocumentMutation();
  }

  void redo() {
    clearLassoSelection();
    if (!document.redo()) return;
    _commitDocumentMutation();
  }

  void clearPage() {
    clearLassoSelection();
    if (document.isEmpty) return;
    document.clearPage();
    _commitDocumentMutation();
  }

  void hydrateInitialStrokes(Iterable<Stroke> strokes) {
    final incoming = <Stroke>[
      for (final s in strokes)
        if (document.strokeById(s.id) == null) s,
    ];
    if (incoming.isEmpty) return;
    document.insertStrokesInternal(incoming);
    diagnostics.value =
        diagnostics.value.copyWith(strokeCount: document.strokeCount);
    bumpCommittedLayer();
  }

  void _commitDocumentMutation() {
    diagnostics.value = diagnostics.value.copyWith(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    bumpCommittedLayer();
    notifyToolbar();
  }

  @override
  void notifyActiveLayer() => _activeLayerSignal.notify();

  @override
  void notifyToolbar() => _toolbarStateSignal.notify();

  @override
  void bumpCommittedLayer() => committedLayerVersion.value++;

  void notifyHistoryChanged() => notifyToolbar();

  void dispose() {
    _activeSession?.cancel();
    _activeSession = null;
    _activePointerId = null;
    _laserTrail.dispose();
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
