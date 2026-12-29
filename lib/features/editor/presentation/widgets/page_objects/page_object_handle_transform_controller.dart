// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/advanced_lasso.dart';
import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import 'item/page_object_drag_controller.dart';
import 'page_object_actions.dart';

/// Tracks active resize/rotation handle pointer gestures for
/// `PageObjectsLayer`, driving zero-rebuild live updates via [ValueNotifier]s
/// and committing a single atomic Undo/Redo step on release.
final class PageObjectHandleTransformController {
  PageObjectHandleTransformController({
    required this.readPage,
    required this.globalToPageLocal,
    required this.onClaimPointer,
    required this.onLiveUpdate,
    required this.onCommitTransform,
  });

  static const double _dragStartSlopPx = 1.0;

  final EditorPageSession Function() readPage;
  final Offset? Function(Offset globalPosition) globalToPageLocal;
  final ValueChanged<int>? Function() onClaimPointer;
  final ValueChanged<PageObject> onLiveUpdate;
  final void Function(PageObject before, PageObject after)? Function()
  onCommitTransform;

  final ValueNotifier<bool> isTransforming = ValueNotifier<bool>(false);
  final ValueNotifier<int?> liveRotationDegrees = ValueNotifier<int?>(null);

  PageObject? _beforeSnapshot;
  Offset? _rotateCenterPagePos;
  int? _activeHandlePointerId;
  Offset? _lastHandlePagePos;
  bool _handleTransformStarted = false;
  bool _isDisposed = false;

  bool get hasActiveHandlePointer => _activeHandlePointerId != null;

  static bool _isAllowedPrimaryPointer(PointerDownEvent event) =>
      event.kind != PointerDeviceKind.mouse ||
      (event.buttons & kPrimaryMouseButton) != 0;

  void resetOnSelectionChange([String? nextSelectedObjectId]) {
    if (_isDisposed) return;
    if (_activeHandlePointerId == null &&
        _beforeSnapshot != null &&
        nextSelectedObjectId == _beforeSnapshot!.id) {
      return;
    }
    final hadActive =
        _activeHandlePointerId != null ||
        _beforeSnapshot != null ||
        isTransforming.value;
    if (!hadActive) return;
    _activeHandlePointerId = null;
    _lastHandlePagePos = null;
    _handleTransformStarted = false;
    final expectedBefore = _beforeSnapshot;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_isDisposed || !identical(_beforeSnapshot, expectedBefore)) return;
        endTransform();
      });
      return;
    }
    endTransform();
  }

  void beginTransform(PageObject obj) {
    if (_isDisposed) return;
    final latest = readPage().objectById(obj.id) ?? obj;
    _beforeSnapshot = latest;
    if (!isTransforming.value) isTransforming.value = true;
  }

  void endTransform() {
    if (_isDisposed) return;
    final before = _beforeSnapshot;
    _beforeSnapshot = null;
    _rotateCenterPagePos = null;
    if (isTransforming.value) isTransforming.value = false;
    if (liveRotationDegrees.value != null) liveRotationDegrees.value = null;
    if (before != null) {
      final after = readPage().objectById(before.id);
      if (after != null) {
        onCommitTransform()?.call(before, after);
      }
    }
  }

  void handleResizePointerDown(PointerDownEvent event) {
    if (!_isAllowedPrimaryPointer(event)) return;
    onClaimPointer()?.call(event.pointer);
    if (_activeHandlePointerId != null) return;
    _activeHandlePointerId = event.pointer;
    _lastHandlePagePos = globalToPageLocal(event.position);
    _handleTransformStarted = false;
  }

  void handleResizePointerMove(
    PointerMoveEvent event,
    PageObject obj,
    double sx,
    double sy,
  ) {
    if (event.pointer != _activeHandlePointerId) return;
    final nextPagePos = globalToPageLocal(event.position);
    final prevPagePos = _lastHandlePagePos;
    if (nextPagePos == null || prevPagePos == null) return;
    final worldDelta = nextPagePos - prevPagePos;
    if (!_handleTransformStarted) {
      if (worldDelta.distance < _dragStartSlopPx) return;
      final latest = readPage().objectById(obj.id) ?? obj;
      beginTransform(latest);
      _handleTransformStarted = true;
    }
    _lastHandlePagePos = nextPagePos;
    final page = readPage();
    final current = page.objectById(obj.id) ?? obj;
    onLiveUpdate(
      PageObjectActions.applyHandleResizeDelta(
        object: current,
        sx: sx,
        sy: sy,
        worldDelta: worldDelta,
        isWhiteboard: page.isWhiteboard,
        pageWidth: page.width,
        pageHeight: page.height,
        isDarkBackground: page.isDarkBackground,
      ),
    );
  }

  void handleRotatePointerDown(PointerDownEvent event) {
    if (!_isAllowedPrimaryPointer(event)) return;
    onClaimPointer()?.call(event.pointer);
    if (_activeHandlePointerId != null) return;
    _activeHandlePointerId = event.pointer;
    _lastHandlePagePos = globalToPageLocal(event.position);
    _handleTransformStarted = false;
  }

  void handleRotatePointerMove(PointerMoveEvent event, PageObject obj) {
    if (event.pointer != _activeHandlePointerId) return;
    final nextPagePos = globalToPageLocal(event.position);
    final prevPagePos = _lastHandlePagePos;
    if (!_handleTransformStarted) {
      if (nextPagePos != null &&
          prevPagePos != null &&
          (nextPagePos - prevPagePos).distance < _dragStartSlopPx) {
        return;
      }
      final current = readPage().objectById(obj.id) ?? obj;
      _rotateCenterPagePos = Offset(
        current.x + current.width * 0.5,
        current.y + current.height * 0.5,
      );
      beginTransform(current);
      _handleTransformStarted = true;
    }
    _lastHandlePagePos = nextPagePos;
    if (nextPagePos == null) return;
    final current = readPage().objectById(obj.id) ?? obj;
    final center =
        _rotateCenterPagePos ??
        Offset(
          current.x + current.width * 0.5,
          current.y + current.height * 0.5,
        );
    final dx = nextPagePos.dx - center.dx;
    final dy = nextPagePos.dy - center.dy;
    if (dx * dx + dy * dy < 4.0) return;

    var angle = AdvancedLassoEngine.normalizeRadians(
      math.atan2(dy, dx) - math.pi * 0.5,
    );
    angle = AdvancedLassoEngine.magneticSnapAngleRadians(angle);

    var deg = (angle * 180.0 / math.pi).round();
    if (deg < 0) deg += 360;
    if (deg >= 360) deg -= 360;
    if (liveRotationDegrees.value != deg) liveRotationDegrees.value = deg;
    onLiveUpdate(current.copyWithRotation(angle));
  }

  void handleMovePointerDown(PointerDownEvent event) {
    if (!_isAllowedPrimaryPointer(event)) return;
    onClaimPointer()?.call(event.pointer);
    if (_activeHandlePointerId != null) return;
    _activeHandlePointerId = event.pointer;
    _lastHandlePagePos = globalToPageLocal(event.position);
    _handleTransformStarted = false;
  }

  void handleMovePointerMove(PointerMoveEvent event, PageObject obj) {
    if (event.pointer != _activeHandlePointerId) return;
    final nextPagePos = globalToPageLocal(event.position);
    final prevPagePos = _lastHandlePagePos;
    if (nextPagePos == null || prevPagePos == null) return;
    final worldDelta = nextPagePos - prevPagePos;
    if (!_handleTransformStarted) {
      if (worldDelta.distance < _dragStartSlopPx) return;
      final latest = readPage().objectById(obj.id) ?? obj;
      beginTransform(latest);
      _handleTransformStarted = true;
    }
    _lastHandlePagePos = nextPagePos;
    final page = readPage();
    final current = page.objectById(obj.id) ?? obj;
    final next = PageObjectItemGeometry.computeMovedPosition(
      x: current.x,
      y: current.y,
      localDelta: worldDelta,
      rotationRadians: 0.0,
      isWhiteboard: page.isWhiteboard,
      pageWidth: page.width,
      pageHeight: page.height,
    );
    onLiveUpdate(current.copyWithRect(x: next.x, y: next.y));
  }

  void handleHandlePointerEnd(int pointerId) {
    if (_isDisposed || pointerId != _activeHandlePointerId) return;
    _activeHandlePointerId = null;
    _lastHandlePagePos = null;
    if (_handleTransformStarted) {
      _handleTransformStarted = false;
      endTransform();
    }
  }

  void dispose() {
    _isDisposed = true;
    _activeHandlePointerId = null;
    _lastHandlePagePos = null;
    _beforeSnapshot = null;
    _rotateCenterPagePos = null;
    _handleTransformStarted = false;
    isTransforming.dispose();
    liveRotationDegrees.dispose();
  }
}
