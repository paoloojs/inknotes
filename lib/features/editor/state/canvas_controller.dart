// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../domain/space_cut.dart';
import '../rendering/page_cache_budget.dart';
import '../rendering/page_ink_cache.dart';
import 'canvas_diagnostics_tracker.dart';
import 'canvas_gesture_router.dart';
import 'canvas_host.dart';
import 'input_diagnostics.dart';
import 'page_objects_bridge.dart';
import 'sessions/stroke_session.dart';
import 'tools/eraser_hover.dart';
import 'tools/geometry_tool_controller.dart';
import 'tools/laser_trail.dart';
import 'tools/lasso_selection_controller.dart';
import 'tools/polyline_draft_controller.dart';

export 'input_diagnostics.dart';
export 'tools/laser_trail.dart' show LaserSample;

/// High-frequency facade and gesture router for a single page canvas.
///
/// Owns page-level infrastructure (`document`, `inkCache`, listenables,
/// diagnostics tracker, and `PageObjectsBridge`), delegates persistent tool
/// state to dedicated controllers (`LaserTrail`, `EraserHover`,
/// `LassoSelectionController`), and routes ephemeral pointer gestures via
/// [CanvasGestureRouter].
final class CanvasController implements CanvasHost {
  CanvasController({
    double pageWidth = 595.0,
    double pageHeight = 842.0,
    Iterable<Stroke> initialStrokes = const <Stroke>[],
    PageCacheBudget? cacheBudget,
  }) : document = PageInkDocument(
         pageWidth: pageWidth,
         pageHeight: pageHeight,
         initialStrokes: initialStrokes,
       ),
       inkCache = PageInkCache(budget: cacheBudget) {
    _diagnosticsTracker = CanvasDiagnosticsTracker(
      initialStrokeCount: document.strokeCount,
    );
  }

  static const Duration holdToShapeDuration = StrokeSession.holdToShapeDuration;
  static const int laserLifetimeMs = LaserTrail.lifetimeMs;
  static const int maxLaserSamples = LaserTrail.maxSamples;

  @override
  final PageInkDocument document;
  @override
  final PageInkCache inkCache;

  final ValueNotifier<int> committedLayerVersion = ValueNotifier<int>(0);
  final ValueNotifier<SpaceCutPreviewState?> _spaceCutPreview =
      ValueNotifier<SpaceCutPreviewState?>(null);
  final ValueNotifier<bool> _spaceCutActive = ValueNotifier<bool>(false);
  final _SignalNotifier _activeLayerSignal = _SignalNotifier();
  final _SignalNotifier _toolbarStateSignal = _SignalNotifier();
  bool _isDisposed = false;
  late final CanvasDiagnosticsTracker _diagnosticsTracker;
  final PageObjectsBridge _pageObjects = PageObjectsBridge();

  final LaserTrail _laserTrail = LaserTrail();
  final EraserHover _eraserHover = EraserHover();
  late final LassoSelectionController _lassoSelection =
      LassoSelectionController(this);
  late final GeometryToolController _geometryTool = GeometryToolController(
    pageWidth: document.pageWidth,
    pageHeight: document.pageHeight,
  );
  late final PolylineDraftController _polylineDraft = PolylineDraftController(
    this,
  );
  late final CanvasGestureRouter _gestureRouter = CanvasGestureRouter(
    host: this,
    diagnosticsTracker: _diagnosticsTracker,
    eraserHover: _eraserHover,
    laserTrail: _laserTrail,
    lassoSelection: _lassoSelection,
    clearLassoSelection: clearLassoSelection,
    spaceCutPreview: _spaceCutPreview,
    spaceCutActive: _spaceCutActive,
    geometryTool: _geometryTool,
    polylineDraft: _polylineDraft,
  );

  Listenable get activeLayerListenable => _activeLayerSignal;
  Listenable get laserLayerListenable => _laserTrail.layerListenable;
  Listenable get toolbarStateListenable => _toolbarStateSignal;
  ValueListenable<SpaceCutPreviewState?> get spaceCutPreview =>
      _spaceCutPreview;
  ValueListenable<bool> get spaceCutActiveListenable => _spaceCutActive;
  GeometryToolController get geometryTool => _geometryTool;
  PolylineDraftController get polylineDraft => _polylineDraft;
  @override
  ValueNotifier<InputDiagnostics> get diagnostics =>
      _diagnosticsTracker.notifier;
  @override
  PageObjectsBridge get pageObjects => _pageObjects;

  // --- Read-only getters for painters & UI ---
  bool get isDisposed => _isDisposed;
  bool get isSessionActive => _gestureRouter.isSessionActive;
  int? get activePointerId => _gestureRouter.activePointerId;
  bool get canUndo => document.canUndo;
  bool get canRedo => document.canRedo;

  StrokeStyle? get activeStyle => _gestureRouter.stroke?.activeStyle;
  List<StrokePoint> get activePoints =>
      _gestureRouter.stroke?.activePoints ?? const <StrokePoint>[];
  StrokeOutline get activeOutline =>
      _gestureRouter.stroke?.activeOutline ?? StrokeOutline.empty;
  bool get hasLiveBakedChunks =>
      _gestureRouter.stroke?.hasLiveBakedChunks ?? false;
  int get liveBakedChunkCount =>
      _gestureRouter.stroke?.liveBakedChunkCount ?? 0;
  int get liveTailPointCount => _gestureRouter.stroke?.liveTailPointCount ?? 0;
  RecognizedShape? get recognizedShape =>
      _gestureRouter.stroke?.recognizedShape;
  bool get isAdjustingHoldShape =>
      _gestureRouter.stroke?.isAdjustingHoldShape ?? false;
  ui.Picture? obtainLiveBakedPicture({required bool isDarkBackground}) =>
      _gestureRouter.stroke?.obtainLiveBakedPicture(
        isDarkBackground: isDarkBackground,
      );

  Vec2? get eraserCursor =>
      _gestureRouter.eraser?.cursor ?? _eraserHover.cursor;
  double get eraserRadius =>
      _gestureRouter.eraser?.radius ?? _eraserHover.radius;
  EraserMode get eraserCursorMode =>
      (_gestureRouter.eraser?.hasActiveEraser ?? false)
      ? _gestureRouter.eraser!.mode
      : _eraserHover.mode;
  bool get isEraserActivelyDragging => _gestureRouter.eraser != null;

  void updateEraserHover(
    Vec2 pagePos, {
    required double radius,
    required EraserMode mode,
  }) => _eraserHover.update(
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

  List<Vec2> get lassoTrail => _gestureRouter.lasso?.trail ?? const <Vec2>[];
  LassoMode get activeLassoDrawMode => _lassoSelection.lastDrawMode;
  Rect2D? get lassoRectPreview => _gestureRouter.lasso?.rectPreview;
  LassoSelection get lassoSelection => _lassoSelection.coreSelection;
  AdvancedLassoSelection get advancedLassoSelection =>
      _lassoSelection.selection;
  bool get hasLassoSelection => _lassoSelection.hasSelection;
  Set<String> get hiddenStrokeIds {
    final lassoHidden = _gestureRouter.lasso?.hiddenStrokeIds;
    if (lassoHidden != null && lassoHidden.isNotEmpty) return lassoHidden;
    return _gestureRouter.spaceCut?.hiddenStrokeIds ?? const <String>{};
  }

  List<Stroke> get spaceCutAffectedStrokes =>
      _gestureRouter.spaceCut?.affectedStrokes ?? const <Stroke>[];
  List<Stroke> get lassoDraggedStrokes =>
      _gestureRouter.lasso?.draggedStrokes ?? const <Stroke>[];
  Vec2 get lassoDragDelta => _gestureRouter.lasso?.dragDelta ?? Vec2.zero;
  Transform2D get lassoLiveTransform =>
      _gestureRouter.lasso?.liveTransform ?? Transform2D.identity;
  double? get lassoLiveRotationDegrees =>
      _gestureRouter.lasso?.liveRotationDegrees;
  double get lassoZoomHint => _lassoSelection.zoomHint;
  bool get isLassoTransforming => _gestureRouter.lasso?.isTransforming ?? false;
  void setLassoZoomHint(double zoom) => _lassoSelection.setZoomHint(zoom);
  List<LaserSample> get laserSamples => _laserTrail.samples;
  void pruneExpiredLaserSamples([int? nowMs]) =>
      _laserTrail.pruneExpired(nowMs);
  ShapePageObject? get activeShapePreview =>
      _gestureRouter.shapeCreate?.preview;
  void recordRejectedTouch() => _diagnosticsTracker.recordRejectedTouch();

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
    double? rawPressure,
    double pressureMin = 0.0,
    double pressureMax = 1.0,
  }) => _gestureRouter.startPointer(
    pointerId: pointerId,
    pagePos: pagePos,
    pressure: pressure,
    hasHardwarePressure: hasHardwarePressure,
    tiltX: tiltX,
    tiltY: tiltY,
    timestampMicros: timestampMicros,
    kind: kind,
    toolState: toolState,
    forceEraser: forceEraser,
    zoom: zoom,
    rawPressure: rawPressure,
    pressureMin: pressureMin,
    pressureMax: pressureMax,
  );

  void updatePointer({
    required int pointerId,
    required Vec2 pagePos,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
    required PointerDeviceKind kind,
    double? rawPressure,
    double? pressureMin,
    double? pressureMax,
  }) => _gestureRouter.updatePointer(
    pointerId: pointerId,
    pagePos: pagePos,
    pressure: pressure,
    tiltX: tiltX,
    tiltY: tiltY,
    timestampMicros: timestampMicros,
    kind: kind,
    rawPressure: rawPressure,
    pressureMin: pressureMin,
    pressureMax: pressureMax,
  );

  void endPointer({
    required int pointerId,
    required Vec2 pagePos,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int timestampMicros,
  }) => _gestureRouter.endPointer(
    pointerId: pointerId,
    pagePos: pagePos,
    pressure: pressure,
    tiltX: tiltX,
    tiltY: tiltY,
    timestampMicros: timestampMicros,
  );

  void cancelPointer(int pointerId) => _gestureRouter.cancelPointer(pointerId);

  // --- Lasso selection & commands ---

  void setLassoSelection({
    Iterable<String> strokeIds = const <String>[],
    Iterable<String> objectIds = const <String>[],
    double rotationRadians = 0.0,
  }) => _lassoSelection.setSelection(
    strokeIds: strokeIds,
    objectIds: objectIds,
    rotationRadians: rotationRadians,
  );

  void clearLassoSelection() {
    if (_gestureRouter.lasso?.isTransforming ?? false) {
      _gestureRouter.cancelActiveAndNotify();
    }
    final activeLasso = _gestureRouter.lasso;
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
  }) => _lassoSelection.pasteClipboard(
    clipboard,
    applySamePageOffset: applySamePageOffset,
  );

  // --- History, page operations & CanvasHost signals ---

  void undo() {
    _gestureRouter.cancelActiveAndNotify();
    clearLassoSelection();
    if (!document.undo()) return;
    _commitDocumentMutation();
  }

  void redo() {
    _gestureRouter.cancelActiveAndNotify();
    clearLassoSelection();
    if (!document.redo()) return;
    _commitDocumentMutation();
  }

  void clearPage() {
    _gestureRouter.cancelActiveAndNotify();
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
    _diagnosticsTracker.recordStrokeCount(document.strokeCount);
    bumpCommittedLayer();
  }

  void _commitDocumentMutation() {
    _diagnosticsTracker.recordDocumentMutation(
      strokeCount: document.strokeCount,
      cacheRebuilds: inkCache.rebuildCount + 1,
    );
    bumpCommittedLayer();
    notifyToolbar();
  }

  @override
  void notifyActiveLayer() => _activeLayerSignal.notifyIf(!_isDisposed);

  @override
  void notifyToolbar() => _toolbarStateSignal.notifyIf(!_isDisposed);

  @override
  void bumpCommittedLayer() {
    if (!_isDisposed) committedLayerVersion.value++;
  }

  void notifyHistoryChanged() => notifyToolbar();

  void dispose() {
    _isDisposed = true;
    _gestureRouter.cancelActiveSilently();
    _spaceCutPreview.dispose();
    _spaceCutActive.dispose();
    _laserTrail.dispose();
    _geometryTool.dispose();
    _polylineDraft.dispose();
    inkCache.dispose();
    committedLayerVersion.dispose();
    _activeLayerSignal.dispose();
    _toolbarStateSignal.dispose();
    _diagnosticsTracker.dispose();
  }
}

final class _SignalNotifier extends ChangeNotifier {
  void notifyIf(bool active) {
    if (active) notifyListeners();
  }
}
