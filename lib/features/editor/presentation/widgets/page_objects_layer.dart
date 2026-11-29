import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/shape_object_painter.dart';
import 'shape_floating_toolbar.dart';

/// Non-interactive raster layer rendering [ImagePageObject] bitmaps beneath
/// committed & live ink layers so users can write and highlight directly on top
/// of imported screenshots, diagrams, and photos while selection borders and
/// handles remain interactive in [PageObjectsLayer] above ink.
class PageImageRasterLayer extends StatelessWidget {
  const PageImageRasterLayer({
    super.key,
    required this.page,
    required this.resolveImageFile,
  });

  final EditorPageSession page;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: page.sidecarRevision,
      builder: (context, _, _) {
        final images = <ImagePageObject>[
          for (final obj in page.objects)
            if (obj is ImagePageObject) obj,
        ];
        if (images.isEmpty) return const SizedBox.shrink();

        return IgnorePointer(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final img in images)
                Positioned(
                  key: ValueKey('img_raster_${img.id}'),
                  left: img.x,
                  top: img.y,
                  width: img.width,
                  height: img.height,
                  child: _ImageRasterTile(
                    image: img,
                    resolveImageFile: resolveImageFile,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ImageRasterTile extends StatefulWidget {
  const _ImageRasterTile({
    required this.image,
    required this.resolveImageFile,
  });

  final ImagePageObject image;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;

  @override
  State<_ImageRasterTile> createState() => _ImageRasterTileState();
}

class _ImageRasterTileState extends State<_ImageRasterTile> {
  File? _resolvedFile;
  String? _resolvedKey;

  @override
  void initState() {
    super.initState();
    _loadIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _ImageRasterTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadIfNeeded();
  }

  Future<void> _loadIfNeeded() async {
    final img = widget.image;
    final key = '${img.imageRelPath}|${img.fallbackAbsPath}';
    if (_resolvedKey == key && _resolvedFile != null) return;
    _resolvedKey = key;
    final file = await widget.resolveImageFile(img);
    if (!mounted || _resolvedKey != key) return;
    setState(() => _resolvedFile = file);
  }

  @override
  Widget build(BuildContext context) {
    final file = _resolvedFile;
    if (file == null) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Center(
          child: Icon(Icons.image_outlined, color: Color(0xFF64748B), size: 28),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image.file(
        file,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Color(0xFFEF4444)),
        ),
      ),
    );
  }
}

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

  final bool isThumbnail;

  /// When false, [ImagePageObject] pixels are rendered below ink by
  /// [PageImageRasterLayer] while this layer keeps selection borders, drag
  /// hit-testing, resize handles, and the contextual mini-toolbar above ink.
  final bool renderImageRasters;

  /// Computes a zoom-invariant hit-test box size (in page logical coordinates)
  /// so the bottom-right resize handle remains ~28 screen px at any zoom.
  static double resizeHitSizeForZoom(double zoom) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    return (28.0 / safeZoom).clamp(6.0, 64.0);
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
  static Rect toolbarRectFor(
    PageObject obj,
    double pageWidth,
    double pageHeight,
  ) {
    final estWidth = obj.isLocked
        ? 44.0
        : switch (obj) {
            ShapePageObject _ => 256.0,
            TextPageObject _ => 288.0,
            StickyNotePageObject _ => 204.0,
            ImagePageObject _ => 72.0,
          };
    const estHeight = 36.0;
    final bounds = obj is ShapePageObject ? obj.rotatedBounds : obj.bounds;
    final preferredLeft = obj is ShapePageObject
        ? bounds.center.x - estWidth * 0.5
        : bounds.left;
    final left = preferredLeft.clamp(
      4.0,
      math.max(4.0, pageWidth - estWidth - 4.0),
    );
    final aboveTop = bounds.top - estHeight - 10.0;
    final top = aboveTop >= 4.0
        ? aboveTop
        : (bounds.bottom + 10.0)
            .clamp(4.0, math.max(4.0, pageHeight - estHeight - 4.0));
    return Rect.fromLTWH(left.toDouble(), top.toDouble(), estWidth, estHeight);
  }

  /// Computes the center point (in page logical coordinates) of the bottom-right
  /// resize handle for [obj].
  static Offset resizeHandleCenterFor(
    PageObject obj,
    double pageWidth,
    double pageHeight,
  ) {
    if (obj is ShapePageObject) {
      return shapeCornerCenterFor(obj, 1.0, 1.0, pageWidth, pageHeight);
    }
    return Offset(
      (obj.x + obj.width).clamp(10.0, math.max(10.0, pageWidth - 10.0)),
      (obj.y + obj.height).clamp(10.0, math.max(10.0, pageHeight - 10.0)),
    );
  }

  /// Rotates a local offset `(lx, ly)` around [shape]'s center by
  /// `shape.rotationRadians`.
  static Offset shapeLocalToPage(ShapePageObject shape, double lx, double ly) {
    final cx = shape.x + shape.width * 0.5;
    final cy = shape.y + shape.height * 0.5;
    final a = shape.rotationRadians;
    if (a == 0.0) return Offset(cx + lx, cy + ly);
    final cosA = math.cos(a);
    final sinA = math.sin(a);
    return Offset(
      cx + lx * cosA - ly * sinA,
      cy + lx * sinA + ly * cosA,
    );
  }

  /// Computes the page-space center for corner `(sx, sy)` where `sx, sy ∈ {-1, 1}`.
  static Offset shapeCornerCenterFor(
    ShapePageObject shape,
    double sx,
    double sy,
    double pageWidth,
    double pageHeight,
  ) {
    final p = shapeLocalToPage(
      shape,
      sx * shape.width * 0.5,
      sy * shape.height * 0.5,
    );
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
    double pageHeight,
  ) {
    final safeZoom = zoom.clamp(0.35, 5.0);
    final stemOffset = (26.0 / safeZoom).clamp(10.0, 56.0);
    final p = shapeLocalToPage(shape, 0.0, shape.height * 0.5 + stemOffset);
    return Offset(
      p.dx.clamp(10.0, math.max(10.0, pageWidth - 10.0)),
      p.dy.clamp(10.0, math.max(10.0, pageHeight - 10.0)),
    );
  }

  static Object tapRegionGroupIdFor(String objectId) =>
      'page_object_region_$objectId';

  @override
  State<PageObjectsLayer> createState() => _PageObjectsLayerState();
}

class _PageObjectsLayerState extends State<PageObjectsLayer> {
  static const Uuid _uuid = Uuid();
  bool _isTransforming = false;
  PageObject? _transformBeforeSnapshot;
  int? _liveRotationDegrees;
  Offset? _rotateCenterPagePos;

  void _beginTransform(PageObject obj) {
    final latest = widget.page.objectById(obj.id) ?? obj;
    _transformBeforeSnapshot = latest;
    if (!_isTransforming && mounted) {
      setState(() => _isTransforming = true);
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
    if ((_isTransforming || _liveRotationDegrees != null) && mounted) {
      setState(() {
        _isTransforming = false;
        _liveRotationDegrees = null;
      });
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
    final dx = source.x + source.width + 20.0 <= widget.page.width ? 20.0 : -20.0;
    final dy = source.y + source.height + 20.0 <= widget.page.height ? 20.0 : -20.0;
    final nextX = (source.x + dx)
        .clamp(4.0, math.max(4.0, widget.page.width - source.width - 4.0))
        .toDouble();
    final nextY = (source.y + dy)
        .clamp(4.0, math.max(4.0, widget.page.height - source.height - 4.0))
        .toDouble();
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

  void _resizeShapeCorner(
    ShapePageObject selectedObj,
    double sx,
    double sy,
    Offset worldDelta,
  ) {
    final latest = widget.page.objectById(selectedObj.id);
    final shape = latest is ShapePageObject ? latest : selectedObj;
    final a = shape.rotationRadians;
    final cosA = math.cos(a);
    final sinA = math.sin(a);

    // Project page delta onto shape's local axes.
    final localDx = worldDelta.dx * cosA + worldDelta.dy * sinA;
    final localDy = -worldDelta.dx * sinA + worldDelta.dy * cosA;

    // Anchor opposite corner in page coordinates so it stays stationary.
    final anchorWorld = PageObjectsLayer.shapeLocalToPage(
      shape,
      -sx * shape.width * 0.5,
      -sy * shape.height * 0.5,
    );

    final nextW = (shape.width + sx * localDx)
        .clamp(32.0, widget.page.width)
        .toDouble();
    final nextH = (shape.height + sy * localDy)
        .clamp(32.0, widget.page.height)
        .toDouble();

    final halfLocalX = sx * nextW * 0.5;
    final halfLocalY = sy * nextH * 0.5;
    final newCenterX =
        anchorWorld.dx + halfLocalX * cosA - halfLocalY * sinA;
    final newCenterY =
        anchorWorld.dy + halfLocalX * sinA + halfLocalY * cosA;

    final nextX = (newCenterX - nextW * 0.5)
        .clamp(0.0, math.max(0.0, widget.page.width - nextW))
        .toDouble();
    final nextY = (newCenterY - nextH * 0.5)
        .clamp(0.0, math.max(0.0, widget.page.height - nextH))
        .toDouble();

    _liveUpdate(
      shape.copyWith(x: nextX, y: nextY, width: nextW, height: nextH),
    );
  }

  void _updateShapeRotation(
    ShapePageObject selectedObj,
    Offset globalPosition,
  ) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final latest = widget.page.objectById(selectedObj.id);
    final shape = latest is ShapePageObject ? latest : selectedObj;
    final center = _rotateCenterPagePos ??
        Offset(shape.x + shape.width * 0.5, shape.y + shape.height * 0.5);
    final pagePos = box.globalToLocal(globalPosition);
    final dx = pagePos.dx - center.dx;
    final dy = pagePos.dy - center.dy;
    if (dx * dx + dy * dy < 4.0) return;

    var angle = math.atan2(dy, dx) - math.pi * 0.5;
    // Normalize to (-pi, pi].
    while (angle <= -math.pi) {
      angle += math.pi * 2.0;
    }
    while (angle > math.pi) {
      angle -= math.pi * 2.0;
    }

    // Continuous rotation with subtle magnetic snap within ±4° of 15° steps.
    const snapStep = math.pi / 12.0;
    const snapTolerance = 4.0 * math.pi / 180.0;
    final nearest = (angle / snapStep).round() * snapStep;
    if ((angle - nearest).abs() <= snapTolerance) {
      angle = nearest;
    }
    if (angle.abs() < 1e-6) angle = 0.0;

    var deg = (angle * 180.0 / math.pi).round();
    if (deg < 0) deg += 360;
    if (deg >= 360) deg -= 360;
    if (_liveRotationDegrees != deg && mounted) {
      setState(() => _liveRotationDegrees = deg);
    }
    _liveUpdate(shape.copyWith(rotationRadians: angle));
  }

  Widget _buildShapeHandles(ShapePageObject shape) {
    Widget buildForZoom(double zoom) {
      final hitSize = PageObjectsLayer.resizeHitSizeForZoom(zoom);
      final visualSize = PageObjectsLayer.resizeVisualDiameterForZoom(zoom);
      final borderW = PageObjectsLayer.resizeBorderWidthForZoom(zoom);

      final corners = <(String, double, double, MouseCursor)>[
        ('resize_handle_tl_${shape.id}', -1.0, -1.0, SystemMouseCursors.resizeUpLeftDownRight),
        ('resize_handle_tr_${shape.id}', 1.0, -1.0, SystemMouseCursors.resizeUpRightDownLeft),
        ('resize_handle_bl_${shape.id}', -1.0, 1.0, SystemMouseCursors.resizeUpRightDownLeft),
        ('resize_handle_${shape.id}', 1.0, 1.0, SystemMouseCursors.resizeUpLeftDownRight),
      ];

      final bottomCenter = PageObjectsLayer.shapeLocalToPage(
        shape,
        0.0,
        shape.height * 0.5,
      );
      final rotateCenter = PageObjectsLayer.shapeRotateHandleCenterFor(
        shape,
        zoom,
        widget.page.width,
        widget.page.height,
      );
      final rotateHit = (hitSize * 1.15).clamp(24.0, 72.0);
      final rotateVisual = (visualSize * 1.35).clamp(14.0, 42.0);

      return Stack(
        clipBehavior: Clip.none,
        children: [
          // Subtle connector line from bottom-center to rotation handle.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _RotateStemPainter(
                  start: bottomCenter,
                  end: rotateCenter,
                  strokeWidth: (1.4 / zoom.clamp(0.5, 4.0)).clamp(0.8, 2.5),
                ),
              ),
            ),
          ),
          // 4 corner resize handles.
          for (final (keyName, sx, sy, cursor) in corners)
            Builder(
              builder: (_) {
                final center = PageObjectsLayer.shapeCornerCenterFor(
                  shape,
                  sx,
                  sy,
                  widget.page.width,
                  widget.page.height,
                );
                return Positioned(
                  left: center.dx - hitSize * 0.5,
                  top: center.dy - hitSize * 0.5,
                  width: hitSize,
                  height: hitSize,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) =>
                        widget.onClaimPointer?.call(e.pointer),
                    child: MouseRegion(
                      cursor: cursor,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (_) {
                          final latest =
                              widget.page.objectById(shape.id) ?? shape;
                          _beginTransform(latest);
                        },
                        onPanUpdate: (details) =>
                            _resizeShapeCorner(shape, sx, sy, details.delta),
                        onPanEnd: (_) => _endTransform(),
                        onPanCancel: _endTransform,
                        child: Center(
                          child: Container(
                            key: ValueKey(keyName),
                            width: visualSize,
                            height: visualSize,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF2563EB),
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
                );
              },
            ),
          // Dedicated rotation handle.
          Positioned(
            left: rotateCenter.dx - rotateHit * 0.5,
            top: rotateCenter.dy - rotateHit * 0.5,
            width: rotateHit,
            height: rotateHit,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) {
                    final latest = widget.page.objectById(shape.id);
                    final current = latest is ShapePageObject ? latest : shape;
                    _rotateCenterPagePos = Offset(
                      current.x + current.width * 0.5,
                      current.y + current.height * 0.5,
                    );
                    _beginTransform(current);
                  },
                  onPanUpdate: (details) =>
                      _updateShapeRotation(shape, details.globalPosition),
                  onPanEnd: (_) => _endTransform(),
                  onPanCancel: _endTransform,
                  child: Center(
                    child: Container(
                      key: ValueKey('rotate_handle_${shape.id}'),
                      width: rotateVisual,
                      height: rotateVisual,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: borderW),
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
          // Live angle badge while rotating.
          if (_liveRotationDegrees != null)
            Positioned(
              left: (rotateCenter.dx + rotateVisual * 0.7)
                  .clamp(4.0, math.max(4.0, widget.page.width - 48.0)),
              top: (rotateCenter.dy - 12.0)
                  .clamp(4.0, math.max(4.0, widget.page.height - 24.0)),
              child: IgnorePointer(
                child: Container(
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
                    '$_liveRotationDegrees°',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
        ],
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

  Widget _buildResizeHandle(PageObject selectedObj, Offset handleCenter) {
    Widget buildForZoom(double zoom) {
      final hitSize = PageObjectsLayer.resizeHitSizeForZoom(zoom);
      final visualSize = PageObjectsLayer.resizeVisualDiameterForZoom(zoom);
      final borderW = PageObjectsLayer.resizeBorderWidthForZoom(zoom);

      return Positioned(
        left: handleCenter.dx - hitSize * 0.5,
        top: handleCenter.dy - hitSize * 0.5,
        width: hitSize,
        height: hitSize,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeDownRight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) {
                final latest =
                    widget.page.objectById(selectedObj.id) ?? selectedObj;
                _beginTransform(latest);
              },
              onPanUpdate: (details) {
                final obj =
                    widget.page.objectById(selectedObj.id) ?? selectedObj;
                final minH = obj is TextPageObject || obj is StickyNotePageObject
                    ? 44.0
                    : 32.0;
                final nextW = (obj.width + details.delta.dx)
                    .clamp(48.0, widget.page.width)
                    .toDouble();
                final nextH = (obj.height + details.delta.dy)
                    .clamp(minH, widget.page.height)
                    .toDouble();
                _liveUpdate(obj.copyWithRect(width: nextW, height: nextH));
              },
              onPanEnd: (_) => _endTransform(),
              onPanCancel: _endTransform,
              child: Center(
                child: Container(
                  key: ValueKey('resize_handle_${selectedObj.id}'),
                  width: visualSize,
                  height: visualSize,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: borderW),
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

        PageObject? selectedObj;
        if (!widget.isThumbnail && widget.selectedObjectId != null) {
          for (final o in objects) {
            if (o.id == widget.selectedObjectId) {
              selectedObj = o;
              break;
            }
          }
        }

        final toolbarRect = selectedObj == null
            ? null
            : PageObjectsLayer.toolbarRectFor(
                selectedObj,
                widget.page.width,
                widget.page.height,
              );
        final handleCenter = selectedObj == null
            ? null
            : PageObjectsLayer.resizeHandleCenterFor(
                selectedObj,
                widget.page.width,
                widget.page.height,
              );

        return IgnorePointer(
          ignoring: widget.isThumbnail || !widget.interactive,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final obj in objects)
                _PageObjectItem(
                  key: ValueKey('obj_${obj.id}'),
                  object: obj,
                  page: widget.page,
                  isSelected:
                      !widget.isThumbnail && obj.id == widget.selectedObjectId,
                  isThumbnail: widget.isThumbnail,
                  renderImageRaster: widget.renderImageRasters,
                  resolveImageFile: widget.resolveImageFile,
                  onClaimPointer: widget.onClaimPointer,
                  onSelect: () => widget.onSelectObject(obj.id),
                  onDragStart: () => _beginTransform(obj),
                  onLiveUpdate: _liveUpdate,
                  onDragEnd: _endTransform,
                  onTextChanged: widget.onTextChanged ?? widget.onUpdateObject,
                ),

              // 4 corner resize handles + dedicated rotation handle for Shapes,
              // or single bottom-right zoom-invariant handle for other objects.
              if (selectedObj != null && !selectedObj.isLocked)
                if (selectedObj is ShapePageObject)
                  Positioned.fill(child: _buildShapeHandles(selectedObj))
                else if (handleCenter != null)
                  _buildResizeHandle(selectedObj, handleCenter),

              // Contextual mini-toolbar hidden while dragging/resizing/rotating
              // and sharing TapRegion + pointer-claim with the selected object.
              if (selectedObj != null &&
                  toolbarRect != null &&
                  !_isTransforming)
                Positioned(
                  left: toolbarRect.left,
                  top: toolbarRect.top,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) =>
                        widget.onClaimPointer?.call(e.pointer),
                    child: TapRegion(
                      groupId:
                          PageObjectsLayer.tapRegionGroupIdFor(selectedObj.id),
                      child: Focus(
                        canRequestFocus: false,
                        descendantsAreFocusable: false,
                        child: selectedObj is ShapePageObject
                            ? ShapeFloatingToolbar(
                                shape: selectedObj,
                                onUpdate: widget.onUpdateObject,
                                onDuplicate: () => _duplicateShape(
                                  selectedObj as ShapePageObject,
                                ),
                                onDelete: () =>
                                    widget.onDeleteObject(selectedObj!.id),
                              )
                            : _ObjectMiniToolbar(
                                object: selectedObj,
                                onUpdate: widget.onUpdateObject,
                                onDelete: () =>
                                    widget.onDeleteObject(selectedObj!.id),
                              ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RotateStemPainter extends CustomPainter {
  const _RotateStemPainter({
    required this.start,
    required this.end,
    required this.strokeWidth,
  });

  final Offset start;
  final Offset end;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF2563EB).withValues(alpha: 0.72)
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(start, end, paint);
  }

  @override
  bool shouldRepaint(covariant _RotateStemPainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _PageObjectItem extends StatefulWidget {
  const _PageObjectItem({
    super.key,
    required this.object,
    required this.page,
    required this.isSelected,
    required this.isThumbnail,
    required this.renderImageRaster,
    required this.resolveImageFile,
    required this.onSelect,
    required this.onDragStart,
    required this.onLiveUpdate,
    required this.onDragEnd,
    required this.onTextChanged,
    this.onClaimPointer,
  });

  final PageObject object;
  final EditorPageSession page;
  final bool isSelected;
  final bool isThumbnail;
  final bool renderImageRaster;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ValueChanged<int>? onClaimPointer;
  final VoidCallback onSelect;
  final VoidCallback onDragStart;
  final ValueChanged<PageObject> onLiveUpdate;
  final VoidCallback onDragEnd;
  final ValueChanged<PageObject> onTextChanged;

  @override
  State<_PageObjectItem> createState() => _PageObjectItemState();
}

class _PageObjectItemState extends State<_PageObjectItem> {
  TextEditingController? _textController;
  FocusNode? _focusNode;
  File? _resolvedImageFile;
  String? _resolvedImageKey;

  bool get _supportsTextEditing =>
      !widget.object.isLocked &&
      (widget.object is TextPageObject ||
          widget.object is StickyNotePageObject);

  @override
  void initState() {
    super.initState();
    _syncTextController();
    _loadImageIfNeeded();
    if (widget.isSelected && !widget.isThumbnail && _supportsTextEditing) {
      _requestTextFocusPostFrame();
    }
  }

  @override
  void didUpdateWidget(covariant _PageObjectItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTextController();
    _loadImageIfNeeded();
    if (!oldWidget.isSelected &&
        widget.isSelected &&
        !widget.isThumbnail &&
        _supportsTextEditing) {
      _requestTextFocusPostFrame();
    }
  }

  void _requestTextFocusPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isSelected || widget.isThumbnail) return;
      final node = _focusNode;
      if (node != null && !node.hasFocus) {
        node.requestFocus();
      }
    });
  }

  void _syncTextController() {
    final obj = widget.object;
    String? text;
    if (obj is TextPageObject) {
      text = obj.text;
    } else if (obj is StickyNotePageObject) {
      text = obj.text;
    }

    if (text != null) {
      _focusNode ??= FocusNode(debugLabel: 'page_obj_${obj.id}');
      if (_textController == null) {
        _textController = TextEditingController(text: text);
      } else if (_textController!.text != text) {
        final sel = _textController!.selection;
        _textController!.text = text;
        if (sel.baseOffset >= 0 && sel.baseOffset <= text.length) {
          _textController!.selection = sel;
        }
      }
    } else {
      _textController?.dispose();
      _textController = null;
      _focusNode?.dispose();
      _focusNode = null;
    }
  }

  Future<void> _loadImageIfNeeded() async {
    if (!widget.renderImageRaster) return;
    final obj = widget.object;
    if (obj is! ImagePageObject) return;
    final key = '${obj.imageRelPath}|${obj.fallbackAbsPath}';
    if (_resolvedImageKey == key && _resolvedImageFile != null) return;
    _resolvedImageKey = key;
    final file = await widget.resolveImageFile(obj);
    if (!mounted || _resolvedImageKey != key) return;
    setState(() => _resolvedImageFile = file);
  }

  @override
  void dispose() {
    _textController?.dispose();
    _focusNode?.dispose();
    super.dispose();
  }

  void _moveBy(Offset delta) {
    final obj = widget.page.objectById(widget.object.id) ?? widget.object;
    var worldDelta = delta;
    if (obj is ShapePageObject && obj.rotationRadians != 0.0) {
      final cosA = math.cos(obj.rotationRadians);
      final sinA = math.sin(obj.rotationRadians);
      worldDelta = Offset(
        delta.dx * cosA - delta.dy * sinA,
        delta.dx * sinA + delta.dy * cosA,
      );
    }
    final nextX = (obj.x + worldDelta.dx)
        .clamp(0.0, math.max(0.0, widget.page.width - 24.0))
        .toDouble();
    final nextY = (obj.y + worldDelta.dy)
        .clamp(0.0, math.max(0.0, widget.page.height - 24.0))
        .toDouble();
    widget.onLiveUpdate(obj.copyWithRect(x: nextX, y: nextY));
  }

  void _handleDragStart(DragStartDetails _) {
    widget.onSelect();
    widget.onDragStart();
  }

  void _handleDragUpdate(DragUpdateDetails details) => _moveBy(details.delta);

  void _handleDragEnd([DragEndDetails? _]) => widget.onDragEnd();

  static InputDecoration _transparentTextFieldDecoration({
    required String hintText,
    required TextStyle hintStyle,
  }) =>
      InputDecoration(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        filled: false,
        fillColor: Colors.transparent,
        hoverColor: Colors.transparent,
        isCollapsed: true,
        contentPadding: EdgeInsets.zero,
        hintText: hintText,
        hintStyle: hintStyle,
      );

  @override
  Widget build(BuildContext context) {
    final obj = widget.object;

    final body = switch (obj) {
      ShapePageObject shape => CustomPaint(
          size: Size(shape.width, shape.height),
          painter: SingleShapeObjectPainter(
            shape: shape,
            isDarkBackground: widget.page.isDarkBackground,
          ),
        ),
      TextPageObject textObj => _buildTextBox(textObj),
      ImagePageObject _ => _buildImageBox(),
      StickyNotePageObject sticky => _buildStickyNote(sticky),
    };

    final decorated = Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Container(
          decoration: widget.isSelected
              ? BoxDecoration(
                  border: Border.all(
                    color: obj.isLocked
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF2563EB),
                    width: 1.4,
                  ),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: body,
        ),
        if (obj.isLocked && !widget.isThumbnail)
          Positioned(
            right: -6,
            top: -6,
            child: IgnorePointer(
              child: Container(
                key: ValueKey('lock_badge_${obj.id}'),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.22),
                      blurRadius: 3,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.lock_rounded,
                  size: 10,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
    );

    // Selected TextBox and StickyNote separate their dedicated drag bar from
    // the TextField body so clicks/typing never fight an outer pan recognizer.
    final useDedicatedDragHandle =
        _supportsTextEditing && widget.isSelected && !widget.isThumbnail;

    final Widget interactiveChild;
    if (obj.isLocked) {
      interactiveChild = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onSelect,
            child: decorated,
          ),
        ),
      );
    } else if (useDedicatedDragHandle) {
      interactiveChild = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
        child: TapRegion(
          groupId: PageObjectsLayer.tapRegionGroupIdFor(obj.id),
          child: decorated,
        ),
      );
    } else {
      interactiveChild = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onSelect,
            onPanStart: _handleDragStart,
            onPanUpdate: _handleDragUpdate,
            onPanEnd: _handleDragEnd,
            onPanCancel: _handleDragEnd,
            child: decorated,
          ),
        ),
      );
    }

    final Widget positionedChild =
        obj is ShapePageObject && obj.rotationRadians != 0.0
            ? Transform.rotate(
                angle: obj.rotationRadians,
                alignment: Alignment.center,
                child: interactiveChild,
              )
            : interactiveChild;

    return Positioned(
      left: obj.x,
      top: obj.y,
      width: obj.width,
      height: obj.height,
      child: positionedChild,
    );
  }

  Widget _buildTextBox(TextPageObject textObj) {
    final l10n = AppLocalizations.of(context)!;
    final textColor = Color(
      textObj.resolvedColorArgb(isDarkBackground: widget.page.isDarkBackground),
    );
    final align = switch (textObj.align) {
      TextObjectAlign.left => TextAlign.left,
      TextObjectAlign.center => TextAlign.center,
      TextObjectAlign.right => TextAlign.right,
    };
    final style = TextStyle(
      fontSize: textObj.fontSize,
      fontWeight: textObj.isBold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: textObj.isItalic ? FontStyle.italic : FontStyle.normal,
      color: textColor,
      height: 1.3,
    );

    if (widget.isThumbnail || !widget.isSelected || textObj.isLocked) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          textObj.text.isEmpty ? l10n.objectTextPlaceholder : textObj.text,
          textAlign: align,
          style: textObj.text.isEmpty
              ? style.copyWith(color: textColor.withValues(alpha: 0.35))
              : style,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Dedicated top drag handle so moving a selected TextBox never competes
        // with TextField focus, caret placement, or text selection.
        MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(
            key: ValueKey('drag_handle_${textObj.id}'),
            behavior: HitTestBehavior.opaque,
            onPanStart: _handleDragStart,
            onPanUpdate: _handleDragUpdate,
            onPanEnd: _handleDragEnd,
            onPanCancel: _handleDragEnd,
            child: Container(
              height: 13,
              color: const Color(0xFF2563EB).withValues(alpha: 0.08),
              alignment: Alignment.center,
              child: Container(
                width: 26,
                height: 3,
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 3, 6, 4),
            child: TextField(
              controller: _textController,
              focusNode: _focusNode,
              maxLines: null,
              expands: true,
              textAlign: align,
              style: style,
              cursorColor: textColor,
              onTap: () {
                widget.onSelect();
                if (_focusNode != null && !_focusNode!.hasFocus) {
                  _focusNode!.requestFocus();
                }
              },
              onTapOutside: (_) {},
              decoration: _transparentTextFieldDecoration(
                hintText: l10n.objectTextHint,
                hintStyle: style.copyWith(
                  color: textColor.withValues(alpha: 0.38),
                ),
              ),
              onChanged: (value) {
                final latest = widget.page.objectById(textObj.id);
                final current = latest is TextPageObject ? latest : textObj;
                widget.onTextChanged(current.copyWith(text: value));
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildImageBox() {
    if (!widget.renderImageRaster) {
      return const SizedBox.expand();
    }
    final file = _resolvedImageFile;
    if (file == null) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Center(
          child: Icon(Icons.image_outlined, color: Color(0xFF64748B), size: 28),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image.file(
        file,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Color(0xFFEF4444)),
        ),
      ),
    );
  }

  Widget _buildStickyNote(StickyNotePageObject sticky) {
    final l10n = AppLocalizations.of(context)!;
    final fill = Color(sticky.noteColor.fillArgb);
    final accent = Color(sticky.noteColor.borderArgb);
    // Always dark, high-contrast ink on light pastel sticky note backgrounds.
    const stickyInkColor = Color(0xFF0F172A);
    final textStyle = TextStyle(
      fontSize: sticky.fontSize,
      color: stickyInkColor,
      height: 1.32,
    );

    final topBar = Container(
      height: 18,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.28),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(5),
        ),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 24,
        height: 3,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top sticky strip doubles as dedicated drag bar when selected.
          if (widget.isSelected && !widget.isThumbnail && !sticky.isLocked)
            MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: GestureDetector(
                key: ValueKey('drag_handle_${sticky.id}'),
                behavior: HitTestBehavior.opaque,
                onPanStart: _handleDragStart,
                onPanUpdate: _handleDragUpdate,
                onPanEnd: _handleDragEnd,
                onPanCancel: _handleDragEnd,
                child: topBar,
              ),
            )
          else
            topBar,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
              child: widget.isThumbnail || !widget.isSelected || sticky.isLocked
                  ? Text(
                      sticky.text.isEmpty ? l10n.objectStickyHint : sticky.text,
                      style: sticky.text.isEmpty
                          ? textStyle.copyWith(
                              color: const Color(0xFF475569),
                            )
                          : textStyle,
                    )
                  : TextField(
                      controller: _textController,
                      focusNode: _focusNode,
                      maxLines: null,
                      expands: true,
                      style: textStyle,
                      cursorColor: stickyInkColor,
                      onTap: () {
                        widget.onSelect();
                        if (_focusNode != null && !_focusNode!.hasFocus) {
                          _focusNode!.requestFocus();
                        }
                      },
                      onTapOutside: (_) {},
                      decoration: _transparentTextFieldDecoration(
                        hintText: l10n.objectStickyHint,
                        hintStyle: textStyle.copyWith(
                          color: const Color(0xFF475569),
                        ),
                      ),
                      onChanged: (value) {
                        final latest = widget.page.objectById(sticky.id);
                        final current =
                            latest is StickyNotePageObject ? latest : sticky;
                        widget.onTextChanged(current.copyWith(text: value));
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ObjectMiniToolbar extends StatelessWidget {
  const _ObjectMiniToolbar({
    required this.object,
    required this.onUpdate,
    required this.onDelete,
  });

  final PageObject object;
  final ValueChanged<PageObject> onUpdate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final obj = object;

    return Material(
      color: const Color(0xFF161C27).withValues(alpha: 0.96),
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (obj.isLocked) ...[
              _MiniBtn(
                key: ValueKey('object_lock_btn_${obj.id}'),
                icon: Icons.lock_open_rounded,
                tooltip: l10n.objectUnlock,
                color: const Color(0xFFF59E0B),
                onTap: () => onUpdate(obj.copyWithLocked(false)),
              ),
            ] else ...[
              if (obj is TextPageObject) ...[
              _MiniBtn(
                icon: Icons.remove_rounded,
                tooltip: l10n.objectFontDecrease,
                onTap: () => onUpdate(
                  obj.copyWith(fontSize: (obj.fontSize - 2).clamp(10.0, 48.0)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(
                  '${obj.fontSize.round()}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              _MiniBtn(
                icon: Icons.add_rounded,
                tooltip: l10n.objectFontIncrease,
                onTap: () => onUpdate(
                  obj.copyWith(fontSize: (obj.fontSize + 2).clamp(10.0, 48.0)),
                ),
              ),
              _MiniBtn(
                icon: Icons.format_bold_rounded,
                tooltip: l10n.objectBold,
                active: obj.isBold,
                onTap: () => onUpdate(obj.copyWith(isBold: !obj.isBold)),
              ),
              _MiniBtn(
                icon: Icons.format_italic_rounded,
                tooltip: l10n.objectItalic,
                active: obj.isItalic,
                onTap: () => onUpdate(obj.copyWith(isItalic: !obj.isItalic)),
              ),
              _MiniBtn(
                icon: Icons.format_align_left_rounded,
                tooltip: l10n.objectAlignLeft,
                active: obj.align == TextObjectAlign.left,
                onTap: () => onUpdate(obj.copyWith(align: TextObjectAlign.left)),
              ),
              _MiniBtn(
                icon: Icons.format_align_center_rounded,
                tooltip: l10n.objectAlignCenter,
                active: obj.align == TextObjectAlign.center,
                onTap: () =>
                    onUpdate(obj.copyWith(align: TextObjectAlign.center)),
              ),
              _MiniBtn(
                icon: Icons.format_align_right_rounded,
                tooltip: l10n.objectAlignRight,
                active: obj.align == TextObjectAlign.right,
                onTap: () =>
                    onUpdate(obj.copyWith(align: TextObjectAlign.right)),
              ),
            ],
            if (obj is StickyNotePageObject) ...[
              for (final c in StickyNoteColor.values)
                Tooltip(
                  message: localizedStickyNoteColorLabel(l10n, c),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onUpdate(obj.copyWith(noteColor: c)),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: Color(c.fillArgb),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: obj.noteColor == c
                              ? Colors.white
                              : const Color(0xFF64748B),
                          width: obj.noteColor == c ? 2.0 : 1.0,
                        ),
                      ),
                    ),
                  ),
                ),
              _MiniBtn(
                icon: Icons.remove_rounded,
                tooltip: l10n.objectFontMinus,
                onTap: () => onUpdate(
                  obj.copyWith(fontSize: (obj.fontSize - 1).clamp(10.0, 28.0)),
                ),
              ),
              _MiniBtn(
                icon: Icons.add_rounded,
                tooltip: l10n.objectFontPlus,
                onTap: () => onUpdate(
                  obj.copyWith(fontSize: (obj.fontSize + 1).clamp(10.0, 28.0)),
                ),
              ),
            ],
              _MiniBtn(
                key: ValueKey('object_lock_btn_${obj.id}'),
                icon: Icons.lock_outline_rounded,
                tooltip: l10n.objectLock,
                onTap: () => onUpdate(obj.copyWithLocked(true)),
              ),
              _MiniBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: l10n.objectDelete,
                color: const Color(0xFFF87171),
                onTap: onDelete,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        canRequestFocus: false,
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF2563EB) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: 15,
            color: color ?? (active ? Colors.white : const Color(0xFFCBD5E1)),
          ),
        ),
      ),
    );
  }
}
