// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';

/// Live measurement readout emitted while a stroke is magnetically snapped
/// to a geometry tool edge or protractor arc.
final class GeometrySnapReadout {
  const GeometrySnapReadout({
    required this.lock,
    required this.currentPoint,
    this.distanceCm,
    this.angleDeg,
    this.sweepAngleDeg,
  });

  final GeometrySnapLock lock;
  final Vec2 currentPoint;
  final double? distanceCm;
  final double? angleDeg;
  final double? sweepAngleDeg;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GeometrySnapReadout &&
          lock == other.lock &&
          currentPoint == other.currentPoint &&
          distanceCm == other.distanceCm &&
          angleDeg == other.angleDeg &&
          sweepAngleDeg == other.sweepAngleDeg);

  @override
  int get hashCode =>
      Object.hash(lock, currentPoint, distanceCm, angleDeg, sweepAngleDeg);
}

/// Persistent page-scoped controller for the interactive virtual geometry
/// tools (Ruler, 45° / 30°–60° Set Squares, and Protractor).
///
/// Separates visibility ([visibleListenable]) from high-frequency geometry
/// transforms ([stateListenable]) and live stroke-snap readouts
/// ([activeSnapReadoutListenable]) so dragging/rotating never triggers widget
/// rebuilds.
final class GeometryToolController {
  GeometryToolController({
    this._pageWidth = 595.0,
    this._pageHeight = 842.0,
    this.unbounded = false,
  }) {
    _state = ValueNotifier<GeometryToolState>(
      GeometryToolState(center: Vec2(_pageWidth * 0.5, _pageHeight * 0.5)),
    );
  }

  final double _pageWidth;
  final double _pageHeight;
  final bool unbounded;

  late final ValueNotifier<GeometryToolState> _state;
  final ValueNotifier<bool> _visible = ValueNotifier<bool>(false);
  final ValueNotifier<GeometrySnapReadout?> _activeSnapReadout =
      ValueNotifier<GeometrySnapReadout?>(null);

  ValueListenable<GeometryToolState> get stateListenable => _state;
  ValueListenable<bool> get visibleListenable => _visible;
  ValueListenable<GeometrySnapReadout?> get activeSnapReadoutListenable =>
      _activeSnapReadout;

  GeometryToolState get state => _state.value;
  bool get isVisible => _state.value.visible;
  GeometrySnapReadout? get activeSnapReadout => _activeSnapReadout.value;

  void setVisible(bool visible, {Vec2? center}) {
    final current = _state.value;
    final nextCenter = center != null ? _clampCenter(center) : current.center;
    if (current.visible == visible && nextCenter == current.center) {
      if (!visible) clearSnapReadout();
      return;
    }
    _state.value = current.copyWith(visible: visible, center: nextCenter);
    _visible.value = visible;
    if (!visible) {
      clearSnapReadout();
    }
  }

  void toggleVisible({Vec2? center}) => setVisible(!isVisible, center: center);

  void selectType(GeometryToolType type, {bool show = true}) {
    final current = _state.value;
    final nextVisible = show ? true : current.visible;
    clearSnapReadout();
    if (current.type == type && current.visible == nextVisible) return;
    _state.value = current.copyWith(type: type, visible: nextVisible);
    _visible.value = nextVisible;
  }

  void moveTo(Vec2 center) {
    final clamped = _clampCenter(center);
    final current = _state.value;
    if (clamped == current.center) return;
    _state.value = current.copyWith(center: clamped);
  }

  void translateBy(Vec2 delta) => moveTo(_state.value.center + delta);

  void setAngleRad(double rawAngleRad, {bool snapToCardinals = true}) {
    final nextAngle = snapToCardinals
        ? RulerEngine.snapAngleRad(rawAngleRad)
        : RulerEngine.normalizeAngleRad(rawAngleRad);
    final current = _state.value;
    if (nextAngle == current.angleRad) return;
    _state.value = current.copyWith(angleRad: nextAngle);
  }

  void rotateByDegrees(double deltaDeg) {
    final current = _state.value;
    final next = RulerEngine.rotateByDegrees(current, deltaDeg);
    if (next.angleRad == current.angleRad) return;
    _state.value = next;
  }

  void updateSnapReadout(GeometrySnapReadout? readout) {
    _activeSnapReadout.value = readout;
  }

  void clearSnapReadout() {
    if (_activeSnapReadout.value != null) {
      _activeSnapReadout.value = null;
    }
  }

  Vec2 _clampCenter(Vec2 center) {
    if (!center.x.isFinite || !center.y.isFinite) return _state.value.center;
    if (unbounded) return center;
    return Vec2(
      center.x.clamp(0.0, _pageWidth).toDouble(),
      center.y.clamp(0.0, _pageHeight).toDouble(),
    );
  }

  void dispose() {
    _state.dispose();
    _visible.dispose();
    _activeSnapReadout.dispose();
  }
}
