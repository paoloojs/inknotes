// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/page_objects.dart';
import '../../domain/space_cut.dart';
import '../canvas_host.dart';
import 'gesture_session.dart';

/// Ephemeral gesture session for the Insert / Remove Space (`SpaceCut`) tool.
///
/// On `PointerDown`, snapshots strokes and unlocked [PageObject]s whose top
/// edge lies at or below `cutY`, hides affected strokes from the cached static
/// layer via [activeNotifier] (without bumping `committedLayerVersion`), and
/// streams live drag offsets solely through [previewNotifier]. On `PointerUp`,
/// commits shifted strokes and objects in one atomic Undo/Redo command when
/// `|deltaY| >= SpaceCutEngine.minCommitDeltaY`.
final class SpaceCutSession implements GestureSession {
  SpaceCutSession({
    required this.host,
    required Vec2 startPos,
    required this.previewNotifier,
    required this.activeNotifier,
  }) {
    final rawCutY = startPos.y.isFinite ? startPos.y : 0.0;
    final cutY = host.isWhiteboard
        ? rawCutY
        : rawCutY.clamp(0.0, host.document.pageHeight).toDouble();
    final plan = SpaceCutEngine.computePlan(
      cutY: cutY,
      rawDeltaY: 0.0,
      strokes: host.document.strokes,
      objects: host.pageObjects.currentPageObjects,
      unbounded: host.isWhiteboard,
    );
    _cutY = cutY;
    _minAllowedDeltaY = plan.minAllowedDeltaY;
    _affectedStrokes = plan.beforeStrokes;
    _affectedObjects = plan.beforeObjects;
    _hiddenStrokeIds = Set<String>.unmodifiable(plan.affectedStrokeIds);
    _affectedObjectIds = Set<String>.unmodifiable(plan.affectedObjectIds);

    if (_hiddenStrokeIds.isNotEmpty) {
      activeNotifier.value = true;
    }
    previewNotifier.value = plan.toPreviewState();
  }

  final CanvasHost host;
  final ValueNotifier<SpaceCutPreviewState?> previewNotifier;
  final ValueNotifier<bool> activeNotifier;

  late final double _cutY;
  late final double _minAllowedDeltaY;
  List<Stroke> _affectedStrokes = const <Stroke>[];
  List<PageObject> _affectedObjects = const <PageObject>[];
  Set<String> _hiddenStrokeIds = const <String>{};
  Set<String> _affectedObjectIds = const <String>{};

  Set<String> get hiddenStrokeIds => _hiddenStrokeIds;
  List<Stroke> get affectedStrokes => _affectedStrokes;

  @override
  void update(PointerSample sample) {
    final rawDeltaY = sample.pagePos.y - _cutY;
    final clamped = SpaceCutEngine.clampDeltaY(
      rawDeltaY,
      minAllowedDeltaY: _minAllowedDeltaY,
    );
    previewNotifier.value = SpaceCutPreviewState(
      cutY: _cutY,
      deltaY: clamped.deltaY,
      affectedStrokeIds: _hiddenStrokeIds,
      affectedObjectIds: _affectedObjectIds,
      minAllowedDeltaY: _minAllowedDeltaY,
      isClamped: clamped.isClamped,
    );
  }

  @override
  void end(PointerSample sample) {
    final clamped = SpaceCutEngine.clampDeltaY(
      sample.pagePos.y - _cutY,
      minAllowedDeltaY: _minAllowedDeltaY,
    );
    final deltaY = clamped.deltaY;
    final beforeStrokes = _affectedStrokes;
    final beforeObjects = _affectedObjects;

    _clearPreviewState();

    if (deltaY.abs() >= SpaceCutEngine.minCommitDeltaY &&
        (beforeStrokes.isNotEmpty || beforeObjects.isNotEmpty)) {
      final afterStrokes = List<Stroke>.unmodifiable(<Stroke>[
        for (final s in beforeStrokes) SpaceCutEngine.shiftStrokeY(s, deltaY),
      ]);
      final afterObjects = List<PageObject>.unmodifiable(<PageObject>[
        for (final o in beforeObjects) SpaceCutEngine.shiftObjectY(o, deltaY),
      ]);
      host.document.executeSpaceCut(
        beforeStrokes: beforeStrokes,
        afterStrokes: afterStrokes,
        onApplySideEffects: afterObjects.isEmpty
            ? null
            : () =>
                  host.pageObjects.onUpdateObjectsForLasso?.call(afterObjects),
        onRevertSideEffects: beforeObjects.isEmpty
            ? null
            : () =>
                  host.pageObjects.onUpdateObjectsForLasso?.call(beforeObjects),
      );
      host.inkCache.invalidate();
      host.bumpCommittedLayer();
      host.notifyToolbar();
    }
  }

  @override
  void cancel() {
    _clearPreviewState();
  }

  void _clearPreviewState() {
    _hiddenStrokeIds = const <String>{};
    _affectedObjectIds = const <String>{};
    _affectedStrokes = const <Stroke>[];
    _affectedObjects = const <PageObject>[];
    previewNotifier.value = null;
    activeNotifier.value = false;
  }
}
