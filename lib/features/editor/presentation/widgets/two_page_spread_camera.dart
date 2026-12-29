// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../state/viewport/viewport_geometry.dart';
import '../../state/viewport_controller.dart';

/// Camera and coordinate-mapping controller for [TwoPageSpreadView].
///
/// Drives 60/120Hz pan/zoom transforms purely through [transformNotifier]
/// (`ValueNotifier<Matrix4>`) with zero widget `setState()`.
class TwoPageSpreadCamera {
  TwoPageSpreadCamera({
    required this.zoomNotifier,
    required this.onScheduleZoomUpdate,
  });

  static const double spineWidth = 14.0;
  static const double topSafeMargin = 76.0;
  static const double bottomSafeMargin = 24.0;
  static const double sideMargin = 28.0;

  final ValueNotifier<Matrix4> transformNotifier = ValueNotifier<Matrix4>(
    Matrix4.identity(),
  );
  final ValueNotifier<bool> isInteracting = ValueNotifier<bool>(false);

  ValueNotifier<double> zoomNotifier;
  final VoidCallback onScheduleZoomUpdate;

  Size viewportSize = Size.zero;
  Size spreadSize = Size.zero;
  double _scale = 1.0;
  Offset _panOffset = Offset.zero;
  bool isZoomLocked = false;
  int _activeInteractionCount = 0;

  PageSlot? leftSlot;
  PageSlot? rightSlot;

  double get scale => _scale;
  Offset get panOffset => _panOffset;

  void updateZoomNotifier(ValueNotifier<double> next) {
    zoomNotifier = next;
  }

  void dispose() {
    transformNotifier.dispose();
    isInteracting.dispose();
  }

  Matrix4 _buildTransformMatrix() => Matrix4.identity()
    ..translateByDouble(_panOffset.dx, _panOffset.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1);

  void _commitTransform({bool syncZoom = true}) {
    transformNotifier.value = _buildTransformMatrix();
    if (syncZoom) {
      syncZoomNotifier();
    }
  }

  void syncZoomNotifier() {
    if ((zoomNotifier.value - _scale).abs() > 1e-4) {
      zoomNotifier.value = _scale;
    }
  }

  void beginInteraction() {
    _activeInteractionCount++;
    if (!isInteracting.value) {
      isInteracting.value = true;
    }
  }

  void endInteraction() {
    if (_activeInteractionCount > 0) {
      _activeInteractionCount--;
    }
    if (_activeInteractionCount == 0 && isInteracting.value) {
      isInteracting.value = false;
      onScheduleZoomUpdate();
    }
  }

  ({double scale, Offset pan}) computeFitCamera({bool ignoreLock = false}) {
    final availW = math.max(120.0, viewportSize.width - sideMargin * 2);
    final availH = math.max(
      120.0,
      viewportSize.height - topSafeMargin - bottomSafeMargin,
    );
    final targetScale = (isZoomLocked && !ignoreLock)
        ? _scale
        : math
              .min(availW / spreadSize.width, availH / spreadSize.height)
              .clamp(
                ViewportController.minScale,
                math.min(1.45, ViewportController.maxScale),
              )
              .toDouble();
    final targetX = (viewportSize.width - spreadSize.width * targetScale) * 0.5;
    final targetY =
        topSafeMargin +
        math.max(0.0, (availH - spreadSize.height * targetScale) * 0.5);
    return (scale: targetScale, pan: Offset(targetX, targetY));
  }

  /// Fit-to-viewport scale for the current two-page spread (ignoring zoom lock).
  ///
  /// Returns `1.0` when the viewport or spread size is not yet initialized.
  double get currentFitScale {
    if (viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        spreadSize.width <= 0 ||
        spreadSize.height <= 0) {
      return 1.0;
    }
    return computeFitCamera(ignoreLock: true).scale;
  }

  /// Synchronously initializes the transform matrix during first layout without
  /// touching external [ValueNotifier] listeners during build.
  void applyInitialFit() {
    final fitted = computeFitCamera(ignoreLock: true);
    _scale = fitted.scale;
    _panOffset = fitted.pan;
    transformNotifier.value = _buildTransformMatrix();
  }

  void fitSpreadToViewport({bool ignoreLock = false}) {
    if (viewportSize.width <= 0 ||
        viewportSize.height <= 0 ||
        spreadSize.width <= 0 ||
        spreadSize.height <= 0) {
      return;
    }
    final fitted = computeFitCamera(ignoreLock: ignoreLock);
    _scale = fitted.scale;
    _panOffset = fitted.pan;
    _commitTransform();
    onScheduleZoomUpdate();
  }

  /// Zooms around the viewport center by [factor].
  void zoomBy(double factor) {
    if (isZoomLocked ||
        viewportSize == Size.zero ||
        !factor.isFinite ||
        factor <= 0) {
      return;
    }
    zoomAround(viewportSize.center(Offset.zero), factor);
  }

  /// Resets zoom to 100% (`scale = 1.0`) anchored at the viewport center.
  void resetZoomInPlace() {
    if (isZoomLocked || viewportSize == Size.zero) return;
    if ((_scale - 1.0).abs() < 1e-4) return;
    zoomAround(viewportSize.center(Offset.zero), 1.0 / _scale);
  }

  Offset _clampPan(Offset raw) => ViewportController.clampPanOffset(
    raw: raw,
    stripSize: spreadSize,
    viewport: viewportSize,
    scale: _scale,
  );

  void panBy(Offset delta) {
    if (viewportSize == Size.zero || !delta.isFinite) return;
    _panOffset = _clampPan(_panOffset + delta);
    _commitTransform(syncZoom: false);
  }

  /// Instantaneously restores the spread camera from [matrix] via
  /// [transformNotifier] with zero widget `setState()`.
  void restoreTransformMatrix(Matrix4 matrix) {
    final extracted = ViewportGeometry.extractCameraFromMatrix(matrix);
    if (extracted == null) return;
    final scaleChanged = (extracted.scale - _scale).abs() > 1e-6;
    final panChanged =
        (extracted.panOffset - _panOffset).distanceSquared > 1e-9;
    if (!scaleChanged && !panChanged) return;
    _scale = extracted.scale;
    _panOffset = extracted.panOffset;
    _commitTransform(syncZoom: scaleChanged);
  }

  void zoomAround(Offset focalViewportPos, double factor) {
    if (isZoomLocked ||
        !focalViewportPos.isFinite ||
        !factor.isFinite ||
        factor <= 0) {
      return;
    }
    final nextScale = (_scale * factor)
        .clamp(ViewportController.minScale, ViewportController.maxScale)
        .toDouble();
    if (!nextScale.isFinite || (nextScale - _scale).abs() < 1e-4) return;

    final spreadPointBefore = (focalViewportPos - _panOffset) / _scale;
    final nextPan = _clampPan(focalViewportPos - spreadPointBefore * nextScale);
    if (!nextPan.isFinite) return;
    _scale = nextScale;
    _panOffset = nextPan;
    _commitTransform();
    onScheduleZoomUpdate();
  }

  void pinchZoom({
    required Offset prevCenter,
    required Offset nextCenter,
    required double scaleDelta,
  }) {
    if (!prevCenter.isFinite ||
        !nextCenter.isFinite ||
        !scaleDelta.isFinite ||
        scaleDelta <= 0) {
      return;
    }
    if (isZoomLocked) {
      panBy(nextCenter - prevCenter);
      return;
    }

    const minAllowedScale = ViewportController.minScale;
    const maxAllowedScale = ViewportController.maxScale;
    final rawNextScale = _scale * scaleDelta;
    final nextScale = rawNextScale.clamp(minAllowedScale, maxAllowedScale);

    Offset effectiveCenter = nextCenter;
    if (rawNextScale < minAllowedScale) {
      if (_scale <= minAllowedScale + 1e-4) {
        effectiveCenter = scaleDelta < 0.98 ? prevCenter : nextCenter;
      } else {
        final f = ((minAllowedScale - _scale) / (rawNextScale - _scale)).clamp(
          0.0,
          1.0,
        );
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    } else if (rawNextScale > maxAllowedScale) {
      if (_scale >= maxAllowedScale - 1e-4) {
        effectiveCenter = scaleDelta > 1.02 ? prevCenter : nextCenter;
      } else {
        final f = ((maxAllowedScale - _scale) / (rawNextScale - _scale)).clamp(
          0.0,
          1.0,
        );
        effectiveCenter = Offset.lerp(prevCenter, nextCenter, f)!;
      }
    }

    final spreadPointBefore = (prevCenter - _panOffset) / _scale;
    _scale = nextScale;
    _panOffset = _clampPan(effectiveCenter - spreadPointBefore * _scale);
    _commitTransform();
  }

  Offset viewportToSpread(Offset viewportPos) =>
      (viewportPos - _panOffset) / _scale;

  PageSlot? hitTestSpreadSlot(Offset spreadPos, {double edgeSlop = 14.0}) {
    final left = leftSlot;
    final right = rightSlot;
    if (left != null && left.rect.contains(spreadPos)) return left;
    if (right != null && right.rect.contains(spreadPos)) return right;
    if (edgeSlop > 0) {
      final hitLeft =
          left != null && left.rect.inflate(edgeSlop).contains(spreadPos);
      final hitRight =
          right != null && right.rect.inflate(edgeSlop).contains(spreadPos);
      if (hitLeft && hitRight) {
        final distLeft = (spreadPos.dx - left.rect.right).abs();
        final distRight = (spreadPos.dx - right.rect.left).abs();
        return distLeft <= distRight ? left : right;
      }
      if (hitLeft) return left;
      if (hitRight) return right;
    }
    return null;
  }
}
