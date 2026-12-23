// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import 'viewport_strip_layout.dart';
import 'viewport_visibility.dart';

/// Manages low-frequency secondary [ValueNotifier]s and interaction state for
/// [ViewportCameraEngine] so 60/120Hz pan/zoom frames avoid unnecessary widget
/// rebuilds.
final class ViewportStatusNotifiers {
  ViewportStatusNotifiers({
    this._zoomNotifier,
    this.onActivePageChanged,
    this.currentPageIndexProvider,
  });

  final ValueNotifier<double>? _zoomNotifier;
  final ValueChanged<int>? onActivePageChanged;
  final int Function()? currentPageIndexProvider;

  final ViewportCullingTracker _cullingTracker = ViewportCullingTracker();

  /// Increments only when layout changes or pan/zoom crosses a culling bucket.
  final ValueNotifier<int> cullingRevision = ValueNotifier<int>(0);

  /// Fires only when the active page crosses the off-screen edge threshold.
  final ValueNotifier<OffscreenDirection?> offscreenDirection =
      ValueNotifier<OffscreenDirection?>(null);

  /// Fires only on `false <-> true` interaction state transitions.
  final ValueNotifier<bool> interactingListenable = ValueNotifier<bool>(false);

  int _activeInteractionCount = 0;
  bool _isDisposed = false;

  bool get isDisposed => _isDisposed;
  bool get hasActiveGesture => _activeInteractionCount > 0;

  void beginInteraction({required bool isMotionActive}) {
    _activeInteractionCount++;
    syncInteracting(isMotionActive: isMotionActive);
  }

  void endInteraction({required bool isMotionActive}) {
    if (_activeInteractionCount > 0) {
      _activeInteractionCount--;
      syncInteracting(isMotionActive: isMotionActive);
    }
  }

  void syncInteracting({required bool isMotionActive}) {
    if (_isDisposed) return;
    final next = _activeInteractionCount > 0 || isMotionActive;
    if (interactingListenable.value != next) {
      interactingListenable.value = next;
    }
  }

  void clearOffscreenDirection() {
    if (!_isDisposed) {
      offscreenDirection.value = null;
    }
  }

  void bumpCullingRevision() {
    if (!_isDisposed) {
      cullingRevision.value++;
    }
  }

  void updateCullingBucketIfCrossed({
    required Offset panOffset,
    required double scale,
    bool force = false,
  }) {
    if (_cullingTracker.markIfCrossed(
      panOffset: panOffset,
      scale: scale,
      force: force,
    )) {
      bumpCullingRevision();
    }
  }

  void syncZoom(double scale) {
    final notifier = _zoomNotifier;
    if (notifier != null && (notifier.value - scale).abs() > 1e-5) {
      notifier.value = scale;
    }
  }

  void syncActivePage({
    required StripLayout layout,
    required Size viewportSize,
    required Offset panOffset,
    required double scale,
  }) {
    final callback = onActivePageChanged;
    if (callback == null || layout.slots.isEmpty) return;
    final current = currentPageIndexProvider?.call() ?? 0;
    final next = ViewportVisibility.computeActivePageIndex(
      layout: layout,
      viewportSize: viewportSize,
      panOffset: panOffset,
      scale: scale,
      fallbackIndex: current,
    );
    if (next != current) {
      callback(next);
    }
  }

  void syncOffscreenDirection({
    required StripLayout layout,
    required Size viewportSize,
    required Offset panOffset,
    required double scale,
    required bool isWhiteboard,
  }) {
    if (_isDisposed) return;
    final activeIdx = currentPageIndexProvider?.call() ?? 0;
    final next = ViewportVisibility.computeOffscreenDirection(
      layout: layout,
      viewportSize: viewportSize,
      panOffset: panOffset,
      scale: scale,
      isWhiteboard: isWhiteboard,
      pageIndex: activeIdx,
    );
    if (offscreenDirection.value != next) {
      offscreenDirection.value = next;
    }
  }

  void markDisposing() {
    _isDisposed = true;
    _activeInteractionCount = 0;
  }

  void disposeNotifiers() {
    cullingRevision.dispose();
    offscreenDirection.dispose();
    interactingListenable.dispose();
  }
}
