// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Deterministic controller for the magnified Precision Zoombox writing window.
///
/// Manages the page-space target rectangle (`targetRect`), magnification level,
/// horizontal/carriage-return navigation, auto-advance zone detection, and
/// exact uniform bidirectional coordinate mapping between the docked panel and
/// logical page coordinates — with zero widget `setState()` dependencies.
final class ZoomboxController extends ChangeNotifier {
  ZoomboxController({
    Size pageSize = const Size(595.0, 842.0),
    double magnification = defaultMagnification,
    this._autoAdvanceEnabled = true,
    double autoAdvanceZoneFraction = defaultAutoAdvanceZoneFraction,
    double horizontalOverlapFraction = defaultHorizontalOverlapFraction,
    Rect? initialTargetRect,
  }) : _pageSize = Size(
         math.max(1.0, pageSize.width),
         math.max(1.0, pageSize.height),
       ),
       _magnification = magnification
           .clamp(minMagnification, maxMagnification)
           .toDouble(),
       _autoAdvanceZoneFraction = autoAdvanceZoneFraction
           .clamp(0.05, 0.5)
           .toDouble(),
       _horizontalOverlapFraction = horizontalOverlapFraction
           .clamp(0.0, 0.8)
           .toDouble() {
    _targetRect = _clampRect(
      initialTargetRect ?? _defaultTargetRect(_pageSize),
      _pageSize,
    );
    _leftMarginX = _targetRect.left;
  }

  static const double minMagnification = 2.0;
  static const double maxMagnification = 4.0;
  static const double defaultMagnification = 2.5;
  static const double magnificationStep = 0.5;
  static const double defaultAutoAdvanceZoneFraction = 0.22;
  static const double defaultHorizontalOverlapFraction = 0.25;
  static const double minTargetWidth = 80.0;
  static const double minTargetHeight = 40.0;
  static const Duration defaultAutoAdvanceDebounce = Duration(
    milliseconds: 520,
  );

  bool _isEnabled = false;
  Size _pageSize;
  late Rect _targetRect;
  double _magnification;
  bool _autoAdvanceEnabled;
  final double _autoAdvanceZoneFraction;
  final double _horizontalOverlapFraction;
  late double _leftMarginX;

  bool get isEnabled => _isEnabled;
  Size get pageSize => _pageSize;
  Rect get targetRect => _targetRect;
  double get magnification => _magnification;
  bool get autoAdvanceEnabled => _autoAdvanceEnabled;
  double get autoAdvanceZoneFraction => _autoAdvanceZoneFraction;
  double get horizontalOverlapFraction => _horizontalOverlapFraction;
  double get leftMarginX => _leftMarginX;

  static Rect _defaultTargetRect(Size pageSize) => Rect.fromLTWH(
    pageSize.width * 0.08,
    pageSize.height * 0.12,
    pageSize.width * 0.42,
    pageSize.height * 0.14,
  );

  static Rect _clampRect(Rect rect, Size bounds) {
    final maxW = math.max(1.0, bounds.width);
    final maxH = math.max(1.0, bounds.height);
    final minW = math.min(minTargetWidth, maxW);
    final minH = math.min(minTargetHeight, maxH);

    final w = rect.width.clamp(minW, maxW).toDouble();
    final h = rect.height.clamp(minH, maxH).toDouble();
    final maxLeft = math.max(0.0, bounds.width - w);
    final maxTop = math.max(0.0, bounds.height - h);
    final left = rect.left.clamp(0.0, maxLeft).toDouble();
    final top = rect.top.clamp(0.0, maxTop).toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }

  void setEnabled(bool enabled) {
    if (_isEnabled == enabled) return;
    _isEnabled = enabled;
    notifyListeners();
  }

  void toggleEnabled() => setEnabled(!_isEnabled);

  void setPageSize(Size newPageSize, {bool resetRect = false}) {
    if (newPageSize.width <= 0 || newPageSize.height <= 0) return;
    if (!resetRect && newPageSize == _pageSize) return;
    _pageSize = newPageSize;
    if (resetRect) {
      _targetRect = _clampRect(_defaultTargetRect(_pageSize), _pageSize);
      _leftMarginX = _targetRect.left;
    } else {
      _targetRect = _clampRect(_targetRect, _pageSize);
      final maxLeft = math.max(0.0, _pageSize.width - _targetRect.width);
      _leftMarginX = _leftMarginX.clamp(0.0, maxLeft).toDouble();
    }
    notifyListeners();
  }

  void setTargetRect(Rect rect, {bool updateLeftMargin = false}) {
    final clamped = _clampRect(rect, _pageSize);
    final marginChanged = updateLeftMargin && _leftMarginX != clamped.left;
    final rectChanged = clamped != _targetRect;
    _targetRect = clamped;
    if (updateLeftMargin) {
      _leftMarginX = clamped.left;
    }
    if (rectChanged || marginChanged) {
      notifyListeners();
    }
  }

  void moveTargetBy(Offset pageDelta) {
    setTargetRect(_targetRect.shift(pageDelta), updateLeftMargin: true);
  }

  void resizeTargetBy(Offset bottomRightDelta) {
    final availW = math.max(1.0, _pageSize.width - _targetRect.left);
    final availH = math.max(1.0, _pageSize.height - _targetRect.top);
    final minW = math.min(minTargetWidth, availW);
    final minH = math.min(minTargetHeight, availH);

    final newW = (_targetRect.width + bottomRightDelta.dx)
        .clamp(minW, availW)
        .toDouble();
    final newH = (_targetRect.height + bottomRightDelta.dy)
        .clamp(minH, availH)
        .toDouble();
    setTargetRect(Rect.fromLTWH(_targetRect.left, _targetRect.top, newW, newH));
  }

  void setMagnification(double value, {bool adjustTargetRect = false}) {
    final next = value.clamp(minMagnification, maxMagnification).toDouble();
    if ((next - _magnification).abs() < 1e-9) return;
    final oldMag = _magnification;
    _magnification = next;
    if (adjustTargetRect) {
      final ratio = oldMag / next;
      _targetRect = _clampRect(
        Rect.fromLTWH(
          _targetRect.left,
          _targetRect.top,
          _targetRect.width * ratio,
          _targetRect.height * ratio,
        ),
        _pageSize,
      );
    }
    notifyListeners();
  }

  /// Resizes [targetRect] to match `panelSize / magnification` while keeping
  /// `topLeft` anchored and clamped to page bounds.
  void syncTargetSizeForPanel(Size panelSize) {
    if (panelSize.width <= 0 || panelSize.height <= 0) return;
    final desiredW = panelSize.width / _magnification;
    final desiredH = panelSize.height / _magnification;
    setTargetRect(
      Rect.fromLTWH(_targetRect.left, _targetRect.top, desiredW, desiredH),
    );
  }

  void zoomIn() => setMagnification(
    _magnification + magnificationStep,
    adjustTargetRect: true,
  );

  void zoomOut() => setMagnification(
    _magnification - magnificationStep,
    adjustTargetRect: true,
  );

  void setAutoAdvanceEnabled(bool enabled) {
    if (_autoAdvanceEnabled == enabled) return;
    _autoAdvanceEnabled = enabled;
    notifyListeners();
  }

  void toggleAutoAdvance() => setAutoAdvanceEnabled(!_autoAdvanceEnabled);

  /// Shifts [targetRect] right by one horizontal step preserving
  /// [horizontalOverlapFraction] overlap. Returns `true` if moved.
  bool advanceRight() {
    final step = _targetRect.width * (1.0 - _horizontalOverlapFraction);
    final maxLeft = math.max(0.0, _pageSize.width - _targetRect.width);
    final oldLeft = _targetRect.left;
    final newLeft = (oldLeft + step).clamp(0.0, maxLeft).toDouble();
    if (newLeft <= oldLeft + 0.5) return false;
    _targetRect = Rect.fromLTWH(
      newLeft,
      _targetRect.top,
      _targetRect.width,
      _targetRect.height,
    );
    notifyListeners();
    return true;
  }

  /// Shifts [targetRect] left by one horizontal step preserving
  /// [horizontalOverlapFraction] overlap. Returns `true` if moved.
  bool advanceLeft() {
    final step = _targetRect.width * (1.0 - _horizontalOverlapFraction);
    final maxLeft = math.max(0.0, _pageSize.width - _targetRect.width);
    final oldLeft = _targetRect.left;
    final newLeft = (oldLeft - step).clamp(0.0, maxLeft).toDouble();
    if (newLeft >= oldLeft - 0.5) return false;
    _targetRect = Rect.fromLTWH(
      newLeft,
      _targetRect.top,
      _targetRect.width,
      _targetRect.height,
    );
    notifyListeners();
    return true;
  }

  /// Moves [targetRect] to [leftMarginX] on the next line down (`top + height`),
  /// clamped to page bounds. Returns `true` if position changed.
  bool carriageReturn() {
    final maxLeft = math.max(0.0, _pageSize.width - _targetRect.width);
    final maxTop = math.max(0.0, _pageSize.height - _targetRect.height);
    final oldLeft = _targetRect.left;
    final oldTop = _targetRect.top;
    final newLeft = _leftMarginX.clamp(0.0, maxLeft).toDouble();
    final newTop = (oldTop + _targetRect.height).clamp(0.0, maxTop).toDouble();
    final changed =
        (newLeft - oldLeft).abs() > 0.5 || (newTop - oldTop).abs() > 0.5;
    if (!changed) return false;
    _targetRect = Rect.fromLTWH(
      newLeft,
      newTop,
      _targetRect.width,
      _targetRect.height,
    );
    notifyListeners();
    return true;
  }

  /// Advances right along the current line, or performs [carriageReturn] when
  /// already at the right page edge.
  bool advanceOrCarriageReturn() {
    if (_targetRect.right >= _pageSize.width - 1.0) {
      return carriageReturn();
    }
    if (advanceRight()) return true;
    return carriageReturn();
  }

  /// Returns `true` when [panelLocalPos] falls inside the rightmost
  /// [autoAdvanceZoneFraction] strip of [panelSize].
  bool isPointInAutoAdvanceZone(Offset panelLocalPos, Size panelSize) =>
      panelSize.width > 0 &&
      panelLocalPos.dx >= panelSize.width * (1.0 - _autoAdvanceZoneFraction);

  /// Computes the uniformly-scaled rectangle inside [panelSize] displaying
  /// [targetRect] with aspect ratio preserved (centered letterbox/pillarbox).
  Rect computePanelContentRect(Size panelSize) {
    if (panelSize.width <= 0 ||
        panelSize.height <= 0 ||
        _targetRect.width <= 0 ||
        _targetRect.height <= 0) {
      return Rect.zero;
    }
    final scale = math.min(
      panelSize.width / _targetRect.width,
      panelSize.height / _targetRect.height,
    );
    final contentW = _targetRect.width * scale;
    final contentH = _targetRect.height * scale;
    return Rect.fromLTWH(
      (panelSize.width - contentW) * 0.5,
      (panelSize.height - contentH) * 0.5,
      contentW,
      contentH,
    );
  }

  /// Maps a local coordinate inside the Zoombox writing surface into logical
  /// page coordinates.
  Offset panelToPage(Offset panelLocalPos, Size panelSize) {
    final contentRect = computePanelContentRect(panelSize);
    if (contentRect.width <= 0 || contentRect.height <= 0) {
      return _targetRect.topLeft;
    }
    final nx = (panelLocalPos.dx - contentRect.left) / contentRect.width;
    final ny = (panelLocalPos.dy - contentRect.top) / contentRect.height;
    return Offset(
      _targetRect.left + nx * _targetRect.width,
      _targetRect.top + ny * _targetRect.height,
    );
  }

  /// Inverse of [panelToPage]: maps a logical page coordinate into local
  /// Zoombox writing surface coordinates.
  Offset pageToPanel(Offset pagePos, Size panelSize) {
    final contentRect = computePanelContentRect(panelSize);
    if (_targetRect.width <= 0 || _targetRect.height <= 0) {
      return Offset.zero;
    }
    final nx = (pagePos.dx - _targetRect.left) / _targetRect.width;
    final ny = (pagePos.dy - _targetRect.top) / _targetRect.height;
    return Offset(
      contentRect.left + nx * contentRect.width,
      contentRect.top + ny * contentRect.height,
    );
  }
}
