import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../domain/advanced_lasso.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../domain/space_cut.dart';
import 'page_objects/object_mini_toolbar.dart';
import 'page_objects/page_object_item.dart';
import 'page_objects/rotate_stem_painter.dart';
import 'shape_floating_toolbar.dart';

export 'page_objects/page_image_raster_layer.dart';

/// Interactive overlay layer displaying persisted [PageObject]s (preset shapes,
/// keyboard text boxes, imported local images, and colored sticky notes) in
/// exact logical `(page.width x page.height)` coordinates.
class PageObjectsLayer extends StatefulWidget {
  const PageObjectsLayer({
    super.key,
    required this.page,
    required this.selectedObjectId,
    required this.interactive,
    required this.resolveImageFile,
    required this.onSelectObject,
    required this.onUpdateObject,
    required this.onDeleteObject,
    this.onDuplicateObject,
    this.zoomListenable,
    this.onClaimPointer,
    this.onLiveUpdateObject,
    this.onCommitObjectTransform,
    this.onTextChanged,
    this.onEditEquation,
    this.onToggleTape,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.isThumbnail = false,
    this.renderImageRasters = true,
  });

  final EditorPageSession page;
  final String? selectedObjectId;
  final bool interactive;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ValueChanged<String?> onSelectObject;
  final ValueChanged<PageObject> onUpdateObject;
  final ValueChanged<String> onDeleteObject;
  final ValueChanged<PageObject>? onDuplicateObject;

  /// Optional viewport zoom scale notifier used to keep resize handles a
  /// comfortable, zoom-invariant screen size (e.g. at 50% and 300% zoom).
  final ValueListenable<double>? zoomListenable;

  /// Called synchronously during child [Listener.onPointerDown] so the parent
  /// canvas [Listener] knows this pointer belongs to an object, handle, or
  /// mini-toolbar and must NOT deselect or start a canvas gesture.
  final ValueChanged<int>? onClaimPointer;

  /// Called during continuous drag/resize frames without pushing to Undo.
  final ValueChanged<PageObject>? onLiveUpdateObject;

  /// Called once at the end of a drag/resize to commit a single Undo/Redo step.
  final void Function(PageObject before, PageObject after)?
      onCommitObjectTransform;

  /// Called when text changes inside a [TextPageObject] or [StickyNotePageObject].
  final ValueChanged<PageObject>? onTextChanged;

  /// Called when the user requests editing an [EquationPageObject]'s LaTeX.
  final ValueChanged<EquationPageObject>? onEditEquation;

  /// Called when the user taps a [TapePageObject] to toggle reveal/hide.
  final ValueChanged<TapePageObject>? onToggleTape;

  /// Called when the user activates an [InternalLinkPageObject] to navigate.
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;

  /// Called when the user requests editing an [InternalLinkPageObject].
  final ValueChanged<InternalLinkPageObject>? onEditInternalLink;

  /// Called when the user taps "Save to Elements" on a selected [PageObject].
  final ValueChanged<PageObject>? onSaveObjectAsElement;

  final bool isThumbnail;

  /// When false, [ImagePageObject] pixels are rendered below ink by
  /// `PageImageRasterLayer` while this layer keeps selection borders, drag
  /// hit-testing, resize handles, and the contextual mini-toolbar above ink.
  final bool renderImageRasters;

  /// Computes a zoom-invariant hit-test box size (in page logical coordinates)
  /// so the bottom-right resize handle remains ~28 screen px at any zoom.
  static double resizeHitSizeForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (28.0 / safeZoom).clamp(6.0, 64.0);
  }

  /// Computes a generous zoom-invariant interactive hit-test box size (in page
  /// logical coordinates, ~40 screen px) around the crisp visual handle circle
  /// so Android styluses and fingers grab resize/rotate handles reliably.
  static double interactiveHandleHitSizeForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (40.0 / safeZoom).clamp(12.0, 84.0);
  }

  /// Computes a zoom-invariant visual circle diameter (in page logical coords)
  /// so the resize handle renders ~16 screen px at any zoom.
  static double resizeVisualDiameterForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (16.0 / safeZoom).clamp(4.0, 36.0);
  }

  /// Computes a zoom-invariant handle border stroke width (in page coords).
  static double resizeBorderWidthForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (2.0 / safeZoom).clamp(0.8, 4.0);
  }

  /// Computes the bounding rect (in page logical coordinates) where the
  /// floating mini-toolbar for [obj] is positioned as a direct sibling inside
  /// the main [Stack] so hit-testing always succeeds inside page bounds.
  ///
  /// When [unbounded] is true (infinite whiteboard), skips clamping to
  /// `[0, pageWidth] x [0, pageHeight]`.
  static Rect toolbarRectFor(
    PageObject obj,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) {
    final estWidth = obj.isLocked
        ? 48.0
        : switch (obj) {
            ShapePageObject _ => 284.0,
            TextPageObject _ => 340.0,
            StickyNotePageObject _ => 248.0,
            ImagePageObject _ => 112.0,
            EquationPageObject _ => 224.0,
            TapePageObject _ => 264.0,
            InternalLinkPageObject _ => 288.0,
          };
    const estHeight = 40.0;
    final bounds = obj.rotatedBounds;
    final preferredLeft = obj is ShapePageObject
        ? bounds.center.x - estWidth * 0.5
        : bounds.left;
    final aboveTop = bounds.top - estHeight - 10.0;
    final belowTop = bounds.bottom + 10.0;
    // When rotated upside-down, the local bottom rotation handle points upward,
    // so prefer placing the toolbar below to avoid overlapping it.
    final handlePointsUp = !obj.isLocked && math.cos(obj.rotationRadians) < -0.5;

    if (unbounded) {
      final top = handlePointsUp ? belowTop : aboveTop;
      return Rect.fromLTWH(preferredLeft, top, estWidth, estHeight);
    }

    final left = preferredLeft.clamp(
      4.0,
      math.max(4.0, pageWidth - estWidth - 4.0),
    );
    final maxTop = math.max(4.0, pageHeight - estHeight - 4.0);
    final double top;
    if (handlePointsUp) {
      top = belowTop <= maxTop
          ? belowTop
          : aboveTop.clamp(4.0, maxTop).toDouble();
    } else {
      top = aboveTop >= 4.0
          ? aboveTop
          : belowTop.clamp(4.0, maxTop).toDouble();
    }
    return Rect.fromLTWH(left.toDouble(), top, estWidth, estHeight);
  }

  /// Computes the center point (in page logical coordinates) of the bottom-right
  /// resize handle for [obj].
  static Offset resizeHandleCenterFor(
    PageObject obj,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) =>
      objectCornerCenterFor(
        obj,
        1.0,
        1.0,
        pageWidth,
        pageHeight,
        unbounded: unbounded,
      );

  /// Rotates a local offset `(lx, ly)` around [obj]'s center by
  /// `obj.rotationRadians`.
  static Offset objectLocalToPage(PageObject obj, double lx, double ly) {
    final cx = obj.x + obj.width * 0.5;
    final cy = obj.y + obj.height * 0.5;
    final a = obj.rotationRadians;
    if (a == 0.0) return Offset(cx + lx, cy + ly);
    final cosA = math.cos(a);
    final sinA = math.sin(a);
    return Offset(
      cx + lx * cosA - ly * sinA,
      cy + lx * sinA + ly * cosA,
    );
  }

  /// Rotates a local offset `(lx, ly)` around [shape]'s center by
  /// `shape.rotationRadians`.
  static Offset shapeLocalToPage(ShapePageObject shape, double lx, double ly) =>
      objectLocalToPage(shape, lx, ly);

  /// Computes the page-space center for corner `(sx, sy)` where `sx, sy ∈ {-1, 1}`.
  static Offset objectCornerCenterFor(
    PageObject obj,
    double sx,
    double sy,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) {
    final p = objectLocalToPage(
      obj,
      sx * obj.width * 0.5,
      sy * obj.height * 0.5,
    );
    if (unbounded) return p;
    return Offset(
      p.dx.clamp(10.0, math.max(10.0, pageWidth - 10.0)),
      p.dy.clamp(10.0, math.max(10.0, pageHeight - 10.0)),
    );
  }

  /// Computes the page-space center for corner `(sx, sy)` of [shape].
  static Offset shapeCornerCenterFor(
    ShapePageObject shape,
    double sx,
    double sy,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) =>
      objectCornerCenterFor(
        shape,
        sx,
        sy,
        pageWidth,
        pageHeight,
        unbounded: unbounded,
      );

  /// Computes the page-space center for the dedicated rotation handle of [obj].
  static Offset objectRotateHandleCenterFor(
    PageObject obj,
    double zoom,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    final stemOffset = (26.0 / safeZoom).clamp(10.0, 56.0);
    final p = objectLocalToPage(obj, 0.0, obj.height * 0.5 + stemOffset);
    if (unbounded) return p;
    return Offset(
      p.dx.clamp(10.0, math.max(10.0, pageWidth - 10.0)),
      p.dy.clamp(10.0, math.max(10.0, pageHeight - 10.0)),
    );
  }

  /// Computes the page-space center for the dedicated rotation handle of [shape].
  static Offset shapeRotateHandleCenterFor(
    ShapePageObject shape,
    double zoom,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) =>
      objectRotateHandleCenterFor(
        shape,
        zoom,
        pageWidth,
        pageHeight,
        unbounded: unbounded,
      );

  static Object tapRegionGroupIdFor(String objectId) =>
      'page_object_region_$objectId';

  @override
  State<PageObjectsLayer> createState() => _PageObjectsLayerState();
}

class _PageObjectsLayerState extends State<PageObjectsLayer> {
  static const Uuid _uuid = Uuid();
  static const double _handleDragStartSlopPx = 1.0;

  final ValueNotifier<bool> _isTransforming = ValueNotifier<bool>(false);
  final ValueNotifier<int?> _liveRotationDegrees = ValueNotifier<int?>(null);
  PageObject? _transformBeforeSnapshot;
  Offset? _rotateCenterPagePos;

  int? _activeHandlePointerId;
  Offset? _lastHandlePagePos;
  bool _handleTransformStarted = false;

  @override
  void didUpdateWidget(covariant PageObjectsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedObjectId != widget.selectedObjectId &&
        _activeHandlePointerId != null) {
      _activeHandlePointerId = null;
      _lastHandlePagePos = null;
      if (_handleTransformStarted) {
        _handleTransformStarted = false;
        _endTransform();
      }
    }
  }

  @override
  void dispose() {
    _isTransforming.dispose();
    _liveRotationDegrees.dispose();
    super.dispose();
  }

  static bool _isAllowedPrimaryPointer(PointerDownEvent event) =>
      event.kind != PointerDeviceKind.mouse ||
      (event.buttons & kPrimaryMouseButton) != 0;

  Offset? _globalToPageLocal(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(globalPosition);
  }

  void _handleResizePointerDown(PointerDownEvent event) {
    if (!_isAllowedPrimaryPointer(event)) return;
    widget.onClaimPointer?.call(event.pointer);
    if (_activeHandlePointerId != null) return;
    _activeHandlePointerId = event.pointer;
    _lastHandlePagePos = _globalToPageLocal(event.position);
    _handleTransformStarted = false;
  }

  void _handleResizePointerMove(
    PointerMoveEvent event,
    PageObject obj,
    double sx,
    double sy,
  ) {
    if (event.pointer != _activeHandlePointerId) return;
    final nextPagePos = _globalToPageLocal(event.position);
    final prevPagePos = _lastHandlePagePos;
    if (nextPagePos == null || prevPagePos == null) return;
    final worldDelta = nextPagePos - prevPagePos;
    if (!_handleTransformStarted) {
      if (worldDelta.distance < _handleDragStartSlopPx) return;
      final latest = widget.page.objectById(obj.id) ?? obj;
      _beginTransform(latest);
      _handleTransformStarted = true;
    }
    _lastHandlePagePos = nextPagePos;
    _resizeObjectCorner(obj, sx, sy, worldDelta);
  }

  void _handleRotatePointerDown(PointerDownEvent event) {
    if (!_isAllowedPrimaryPointer(event)) return;
    widget.onClaimPointer?.call(event.pointer);
    if (_activeHandlePointerId != null) return;
    _activeHandlePointerId = event.pointer;
    _lastHandlePagePos = _globalToPageLocal(event.position);
    _handleTransformStarted = false;
  }

  void _handleRotatePointerMove(PointerMoveEvent event, PageObject obj) {
    if (event.pointer != _activeHandlePointerId) return;
    final nextPagePos = _globalToPageLocal(event.position);
    final prevPagePos = _lastHandlePagePos;
    if (!_handleTransformStarted) {
      if (nextPagePos != null &&
          prevPagePos != null &&
          (nextPagePos - prevPagePos).distance < _handleDragStartSlopPx) {
        return;
      }
      final current = widget.page.objectById(obj.id) ?? obj;
      _rotateCenterPagePos = Offset(
        current.x + current.width * 0.5,
        current.y + current.height * 0.5,
      );
      _beginTransform(current);
      _handleTransformStarted = true;
    }
    _lastHandlePagePos = nextPagePos;
    _updateObjectRotation(obj, event.position);
  }

  void _handleHandlePointerEnd(int pointerId) {
    if (pointerId != _activeHandlePointerId) return;
    _activeHandlePointerId = null;
    _lastHandlePagePos = null;
    if (_handleTransformStarted) {
      _handleTransformStarted = false;
      _endTransform();
    }
  }

  void _beginTransform(PageObject obj) {
    final latest = widget.page.objectById(obj.id) ?? obj;
    _transformBeforeSnapshot = latest;
    if (!_isTransforming.value) {
      _isTransforming.value = true;
    }
  }

  void _liveUpdate(PageObject updated) {
    final handler = widget.onLiveUpdateObject ?? widget.onUpdateObject;
    handler(updated);
  }

  void _endTransform() {
    final before = _transformBeforeSnapshot;
    _transformBeforeSnapshot = null;
    _rotateCenterPagePos = null;
    if (_isTransforming.value) {
      _isTransforming.value = false;
    }
    if (_liveRotationDegrees.value != null) {
      _liveRotationDegrees.value = null;
    }
    if (before != null) {
      final after = widget.page.objectById(before.id);
      if (after != null) {
        widget.onCommitObjectTransform?.call(before, after);
      }
    }
  }

  void _duplicateShape(ShapePageObject shape) {
    final latest = widget.page.objectById(shape.id);
    final source = latest is ShapePageObject ? latest : shape;
    final double nextX;
    final double nextY;
    if (widget.page.isWhiteboard) {
      nextX = source.x + 20.0;
      nextY = source.y + 20.0;
    } else {
      final dx =
          source.x + source.width + 20.0 <= widget.page.width ? 20.0 : -20.0;
      final dy =
          source.y + source.height + 20.0 <= widget.page.height ? 20.0 : -20.0;
      nextX = (source.x + dx)
          .clamp(4.0, math.max(4.0, widget.page.width - source.width - 4.0))
          .toDouble();
      nextY = (source.y + dy)
          .clamp(4.0, math.max(4.0, widget.page.height - source.height - 4.0))
          .toDouble();
    }
    final duplicate = ShapePageObject(
      id: _uuid.v4(),
      x: nextX,
      y: nextY,
      width: source.width,
      height: source.height,
      shapeKind: source.shapeKind,
      strokeColorArgb: source.strokeColorArgb,
      colorFollowsTheme: source.colorFollowsTheme,
      strokeWidth: source.strokeWidth,
      fillColorArgb: source.fillColorArgb,
      lineStyle: source.lineStyle,
      rotationRadians: source.rotationRadians,
      zIndex: widget.page.nextObjectZIndex(),
    );
    final handler = widget.onDuplicateObject;
    if (handler != null) {
      handler(duplicate);
    } else {
      widget.page.addObjectUndoable(duplicate);
      widget.onSelectObject(duplicate.id);
    }
  }

  void _resizeObjectCorner(
    PageObject selectedObj,
    double sx,
    double sy,
    Offset worldDelta,
  ) {
    final obj = widget.page.objectById(selectedObj.id) ?? selectedObj;
    final a = obj.rotationRadians;
    final cosA = math.cos(a);
    final sinA = math.sin(a);

    // Project page delta onto the object's local axes.
    final localDx = worldDelta.dx * cosA + worldDelta.dy * sinA;
    final localDy = -worldDelta.dx * sinA + worldDelta.dy * cosA;

    // Anchor opposite corner in page coordinates so it stays stationary.
    final anchorWorld = PageObjectsLayer.objectLocalToPage(
      obj,
      -sx * obj.width * 0.5,
      -sy * obj.height * 0.5,
    );

    final minW = obj is ShapePageObject ? 32.0 : 48.0;
    final minH = obj is TextPageObject || obj is StickyNotePageObject
        ? 44.0
        : (obj is TapePageObject || obj is InternalLinkPageObject ? 24.0 : 32.0);
    final isUnbounded = widget.page.isWhiteboard;
    final nextW = isUnbounded
        ? math.max(minW, obj.width + sx * localDx)
        : (obj.width + sx * localDx).clamp(minW, widget.page.width).toDouble();
    final nextH = isUnbounded
        ? math.max(minH, obj.height + sy * localDy)
        : (obj.height + sy * localDy)
            .clamp(minH, widget.page.height)
            .toDouble();

    final halfLocalX = sx * nextW * 0.5;
    final halfLocalY = sy * nextH * 0.5;
    final newCenterX =
        anchorWorld.dx + halfLocalX * cosA - halfLocalY * sinA;
    final newCenterY =
        anchorWorld.dy + halfLocalX * sinA + halfLocalY * cosA;

    final nextX = isUnbounded
        ? newCenterX - nextW * 0.5
        : (newCenterX - nextW * 0.5)
            .clamp(0.0, math.max(0.0, widget.page.width - nextW))
            .toDouble();
    final nextY = isUnbounded
        ? newCenterY - nextH * 0.5
        : (newCenterY - nextH * 0.5)
            .clamp(0.0, math.max(0.0, widget.page.height - nextH))
            .toDouble();

    _liveUpdate(
      obj.copyWithRect(x: nextX, y: nextY, width: nextW, height: nextH),
    );
  }

  void _updateObjectRotation(
    PageObject selectedObj,
    Offset globalPosition,
  ) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final current = widget.page.objectById(selectedObj.id) ?? selectedObj;
    final center = _rotateCenterPagePos ??
        Offset(current.x + current.width * 0.5, current.y + current.height * 0.5);
    final pagePos = box.globalToLocal(globalPosition);
    final dx = pagePos.dx - center.dx;
    final dy = pagePos.dy - center.dy;
    if (dx * dx + dy * dy < 4.0) return;

    var angle = AdvancedLassoEngine.normalizeRadians(
      math.atan2(dy, dx) - math.pi * 0.5,
    );
    // Continuous rotation with subtle magnetic snap within ±4° of 15° steps.
    angle = AdvancedLassoEngine.magneticSnapAngleRadians(angle);

    var deg = (angle * 180.0 / math.pi).round();
    if (deg < 0) deg += 360;
    if (deg >= 360) deg -= 360;
    if (_liveRotationDegrees.value != deg) {
      _liveRotationDegrees.value = deg;
    }
    _liveUpdate(current.copyWithRotation(angle));
  }

  Widget _buildObjectHandles(PageObject obj) {
    final isShape = obj is ShapePageObject;
    Widget buildForZoom(double zoom) {
      final hitSize = PageObjectsLayer.interactiveHandleHitSizeForZoom(zoom);
      final visualSize = PageObjectsLayer.resizeVisualDiameterForZoom(zoom);
      final borderW = PageObjectsLayer.resizeBorderWidthForZoom(zoom);

      final corners = isShape
          ? <(String, double, double, MouseCursor)>[
              (
                'resize_handle_tl_${obj.id}',
                -1.0,
                -1.0,
                SystemMouseCursors.resizeUpLeftDownRight,
              ),
              (
                'resize_handle_tr_${obj.id}',
                1.0,
                -1.0,
                SystemMouseCursors.resizeUpRightDownLeft,
              ),
              (
                'resize_handle_bl_${obj.id}',
                -1.0,
                1.0,
                SystemMouseCursors.resizeUpRightDownLeft,
              ),
              (
                'resize_handle_${obj.id}',
                1.0,
                1.0,
                SystemMouseCursors.resizeUpLeftDownRight,
              ),
            ]
          : <(String, double, double, MouseCursor)>[
              (
                'resize_handle_${obj.id}',
                1.0,
                1.0,
                SystemMouseCursors.resizeDownRight,
              ),
            ];

      final isUnbounded = widget.page.isWhiteboard;
      final bottomCenter = PageObjectsLayer.objectLocalToPage(
        obj,
        0.0,
        obj.height * 0.5,
      );
      final rotateCenter = PageObjectsLayer.objectRotateHandleCenterFor(
        obj,
        zoom,
        widget.page.width,
        widget.page.height,
        unbounded: isUnbounded,
      );
      final rotateHit = (hitSize * 1.15).clamp(32.0, 92.0);
      final rotateVisual = (visualSize * 1.35).clamp(14.0, 42.0);

      final handleChildren = <Widget>[
          // Subtle connector line from bottom-center to rotation handle.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: RotateStemPainter(
                  start: bottomCenter,
                  end: rotateCenter,
                  strokeWidth: (1.4 / zoom.clamp(0.5, 4.0)).clamp(0.8, 2.5),
                ),
              ),
            ),
          ),
          // Resize handle(s): 4 corners for Shapes, bottom-right for other objects.
          for (final (keyName, sx, sy, cursor) in corners)
            Builder(
              builder: (_) {
                final center = PageObjectsLayer.objectCornerCenterFor(
                  obj,
                  sx,
                  sy,
                  widget.page.width,
                  widget.page.height,
                  unbounded: isUnbounded,
                );
                return Positioned(
                  left: center.dx - hitSize * 0.5,
                  top: center.dy - hitSize * 0.5,
                  width: hitSize,
                  height: hitSize,
                  child: TapRegion(
                    groupId: PageObjectsLayer.tapRegionGroupIdFor(obj.id),
                    child: Focus(
                      canRequestFocus: false,
                      descendantsAreFocusable: false,
                      child: MouseRegion(
                        cursor: cursor,
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: _handleResizePointerDown,
                          onPointerMove: (e) =>
                              _handleResizePointerMove(e, obj, sx, sy),
                          onPointerUp: (e) =>
                              _handleHandlePointerEnd(e.pointer),
                          onPointerCancel: (e) =>
                              _handleHandlePointerEnd(e.pointer),
                          child: Center(
                            child: Container(
                              key: ValueKey(keyName),
                              width: visualSize,
                              height: visualSize,
                              decoration: BoxDecoration(
                                color: isShape
                                    ? Colors.white
                                    : const Color(0xFF2563EB),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isShape
                                      ? const Color(0xFF2563EB)
                                      : Colors.white,
                                  width: borderW,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.24),
                                    blurRadius: 4 / zoom.clamp(0.5, 4.0),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          // Dedicated rotation handle (universal across all unlocked PageObjects).
          Positioned(
            left: rotateCenter.dx - rotateHit * 0.5,
            top: rotateCenter.dy - rotateHit * 0.5,
            width: rotateHit,
            height: rotateHit,
            child: TapRegion(
              groupId: PageObjectsLayer.tapRegionGroupIdFor(obj.id),
              child: Focus(
                canRequestFocus: false,
                descendantsAreFocusable: false,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _handleRotatePointerDown,
                    onPointerMove: (e) => _handleRotatePointerMove(e, obj),
                    onPointerUp: (e) => _handleHandlePointerEnd(e.pointer),
                    onPointerCancel: (e) => _handleHandlePointerEnd(e.pointer),
                    child: Center(
                      child: Container(
                        key: ValueKey('rotate_handle_${obj.id}'),
                        width: rotateVisual,
                        height: rotateVisual,
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB),
                          shape: BoxShape.circle,
                          border:
                              Border.all(color: Colors.white, width: borderW),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28),
                              blurRadius: 5 / zoom.clamp(0.5, 4.0),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.rotate_right_rounded,
                          size: (rotateVisual * 0.62).clamp(9.0, 24.0),
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Live angle badge while rotating (isolated rebuild via ValueNotifier).
          Positioned(
            left: isUnbounded
                ? rotateCenter.dx + rotateVisual * 0.7
                : (rotateCenter.dx + rotateVisual * 0.7)
                    .clamp(4.0, math.max(4.0, widget.page.width - 48.0)),
            top: isUnbounded
                ? rotateCenter.dy - 12.0
                : (rotateCenter.dy - 12.0)
                    .clamp(4.0, math.max(4.0, widget.page.height - 24.0)),
            child: IgnorePointer(
              child: ValueListenableBuilder<int?>(
                valueListenable: _liveRotationDegrees,
                builder: (context, degrees, _) {
                  if (degrees == null) return const SizedBox.shrink();
                  return Container(
                    key: ValueKey('rotate_badge_${obj.id}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: Text(
                      '$degrees°',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ];

      return isUnbounded
          ? _UnboundedObjectsStack(
              clipBehavior: Clip.none,
              children: handleChildren,
            )
          : Stack(
              clipBehavior: Clip.none,
              children: handleChildren,
            );
    }

    final zoomListenable = widget.zoomListenable;
    if (zoomListenable == null) {
      return buildForZoom(1.0);
    }
    return ValueListenableBuilder<double>(
      valueListenable: zoomListenable,
      builder: (context, zoom, _) => buildForZoom(zoom),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.page.sidecarRevision,
      builder: (context, _, _) {
        final objects = widget.page.objects;
        if (objects.isEmpty) return const SizedBox.shrink();

        Widget buildObjectsStack(SpaceCutPreviewState? spaceCutPreview) {
          PageObject? selectedObj;
          if (!widget.isThumbnail &&
              widget.interactive &&
              widget.selectedObjectId != null) {
            for (final o in objects) {
              if (o.id == widget.selectedObjectId) {
                selectedObj = o;
                break;
              }
            }
          }

          final isUnbounded = widget.page.isWhiteboard;
          final isSpaceCutActive = spaceCutPreview != null;
          final toolbarRect = selectedObj == null || isSpaceCutActive
              ? null
              : PageObjectsLayer.toolbarRectFor(
                  selectedObj,
                  widget.page.width,
                  widget.page.height,
                  unbounded: isUnbounded,
                );

          final stackChildren = <Widget>[
            for (final obj in objects)
              PageObjectItem(
                key: ValueKey('obj_${obj.id}'),
                object: (isSpaceCutActive &&
                        spaceCutPreview.affectedObjectIds.contains(obj.id))
                    ? obj.copyWithRect(y: obj.y + spaceCutPreview.deltaY)
                    : obj,
                page: widget.page,
                isSelected: !widget.isThumbnail &&
                    widget.interactive &&
                    obj.id == widget.selectedObjectId,
                isThumbnail: widget.isThumbnail,
                interactive: widget.interactive,
                renderImageRaster: widget.renderImageRasters,
                resolveImageFile: widget.resolveImageFile,
                tapRegionGroupId:
                    PageObjectsLayer.tapRegionGroupIdFor(obj.id),
                onClaimPointer: widget.onClaimPointer,
                onEditEquation: widget.onEditEquation,
                onFollowInternalLink: widget.onFollowInternalLink,
                onEditInternalLink: widget.onEditInternalLink,
                onToggleTape: (tape) {
                  final handler = widget.onToggleTape;
                  if (handler != null) {
                    handler(tape);
                  } else {
                    widget.page.toggleStudyTapeRevealed(tape.id);
                  }
                },
                onSelect: () => widget.onSelectObject(obj.id),
                onDragStart: () => _beginTransform(obj),
                onLiveUpdate: _liveUpdate,
                onDragEnd: _endTransform,
                onTextChanged: widget.onTextChanged ?? widget.onUpdateObject,
              ),

            // Resize handle(s) + dedicated universal rotation handle for
            // every unlocked selected PageObject (shapes, text, sticky, image,
            // equation, study tape).
            if (widget.interactive &&
                selectedObj != null &&
                !selectedObj.isLocked &&
                !isSpaceCutActive)
              Positioned.fill(child: _buildObjectHandles(selectedObj)),

            // Contextual mini-toolbar hidden while dragging/resizing/rotating
            // and sharing TapRegion + pointer-claim with the selected object.
            if (widget.interactive && selectedObj != null && toolbarRect != null)
              Positioned(
                left: toolbarRect.left,
                top: toolbarRect.top,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _isTransforming,
                  builder: (context, isTransforming, _) {
                    if (isTransforming) return const SizedBox.shrink();
                    final activeObj = selectedObj!;
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) =>
                          widget.onClaimPointer?.call(e.pointer),
                      child: TapRegion(
                        groupId: PageObjectsLayer.tapRegionGroupIdFor(
                          activeObj.id,
                        ),
                        child: Focus(
                          canRequestFocus: false,
                          descendantsAreFocusable: false,
                          child: activeObj is ShapePageObject
                              ? ShapeFloatingToolbar(
                                  shape: activeObj,
                                  onUpdate: widget.onUpdateObject,
                                  onDuplicate: () =>
                                      _duplicateShape(activeObj),
                                  onDelete: () =>
                                      widget.onDeleteObject(activeObj.id),
                                  onSaveAsElement:
                                      widget.onSaveObjectAsElement == null
                                          ? null
                                          : () => widget
                                              .onSaveObjectAsElement!(
                                              activeObj,
                                            ),
                                )
                              : ObjectMiniToolbar(
                                  object: activeObj,
                                  onUpdate: widget.onUpdateObject,
                                  onDelete: () =>
                                      widget.onDeleteObject(activeObj.id),
                                  onClaimPointer: widget.onClaimPointer,
                                  onEditEquation:
                                      activeObj is EquationPageObject
                                          ? () => widget.onEditEquation
                                              ?.call(activeObj)
                                          : null,
                                  onFollowInternalLink:
                                      activeObj is InternalLinkPageObject &&
                                              widget.onFollowInternalLink !=
                                                  null
                                          ? () => widget
                                              .onFollowInternalLink!(
                                              activeObj,
                                            )
                                          : null,
                                  onEditInternalLink:
                                      activeObj is InternalLinkPageObject &&
                                              widget.onEditInternalLink != null
                                          ? () => widget.onEditInternalLink!(
                                                activeObj,
                                              )
                                          : null,
                                  onSaveAsElement:
                                      widget.onSaveObjectAsElement == null
                                          ? null
                                          : () => widget
                                              .onSaveObjectAsElement!(
                                              activeObj,
                                            ),
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ];

          final stack = isUnbounded
              ? _UnboundedObjectsStack(
                  clipBehavior: Clip.none,
                  children: stackChildren,
                )
              : Stack(
                  clipBehavior: Clip.none,
                  children: stackChildren,
                );

          if (widget.isThumbnail) {
            return IgnorePointer(
              ignoring: true,
              child: stack,
            );
          }

          final hasStudyTape = objects.any((o) => o is TapePageObject);
          final hasInternalLinks =
              objects.any((o) => o is InternalLinkPageObject);
          final ignoreWholeStack =
              !widget.interactive && !hasStudyTape && !hasInternalLinks;
          if (!ignoreWholeStack) {
            return stack;
          }
          return IgnorePointer(
            ignoring: true,
            child: stack,
          );
        }

        if (widget.isThumbnail) {
          return buildObjectsStack(null);
        }

        return ValueListenableBuilder<SpaceCutPreviewState?>(
          valueListenable: widget.page.canvasController.spaceCutPreview,
          builder: (context, preview, _) => buildObjectsStack(preview),
        );
      },
    );
  }
}

/// [Stack] whose [RenderStack] delegates [hitTest] straight to children without
/// clipping hits to `[0, size.width] x [0, size.height]`, enabling whiteboard
/// objects, handles, and mini-toolbars at negative or distant positive coords.
class _UnboundedObjectsStack extends Stack {
  const _UnboundedObjectsStack({
    super.clipBehavior,
    super.children,
  });

  @override
  RenderStack createRenderObject(BuildContext context) =>
      _RenderUnboundedObjectsStack(
        alignment: alignment,
        textDirection: textDirection ?? Directionality.maybeOf(context),
        fit: fit,
        clipBehavior: clipBehavior,
      );
}

class _RenderUnboundedObjectsStack extends RenderStack {
  _RenderUnboundedObjectsStack({
    super.alignment,
    super.textDirection,
    super.fit,
    super.clipBehavior,
  });

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);
}
