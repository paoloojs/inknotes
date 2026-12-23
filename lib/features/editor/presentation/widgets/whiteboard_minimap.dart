// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/viewport_controller.dart';

/// Compact interactive overview minimap for infinite whiteboards.
///
/// Isolated inside a [RepaintBoundary] and driven purely by
/// `Listenable.merge([viewport, committedLayerVersion, sidecarRevision])` via
/// [CustomPaint] (zero `setState()` calls). Supports tap and drag navigation
/// via [ViewportController.centerWorldPoint].
class WhiteboardMinimap extends StatefulWidget {
  const WhiteboardMinimap({
    super.key = const Key('whiteboard_minimap'),
    required this.viewport,
    required this.page,
    this.width = 172.0,
    this.height = 122.0,
  });

  final ViewportController viewport;
  final EditorPageSession page;
  final double width;
  final double height;

  @override
  State<WhiteboardMinimap> createState() => _WhiteboardMinimapState();
}

class _WhiteboardMinimapState extends State<WhiteboardMinimap> {
  static const double _headerHeight = 20.0;
  static const EdgeInsets _plotPadding = EdgeInsets.all(6.0);

  /// Snapshot of the minimap world-to-local transform held only for the
  /// duration of an active pointer drag so panning the viewport never causes
  /// feedback-loop jitter while dragging.
  _MinimapTransform? _dragLockedTransform;

  /// Cached content bounds and world-space preview [ui.Picture] so 60–120 Hz
  /// pan/zoom repaints stay strictly O(1).
  final _MinimapCache _cache = _MinimapCache();

  @override
  void didUpdateWidget(covariant WhiteboardMinimap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.page, widget.page)) {
      _dragLockedTransform = null;
      _cache.invalidate();
    }
  }

  @override
  void dispose() {
    _cache.dispose();
    super.dispose();
  }

  Size get _plotSize =>
      Size(widget.width, math.max(24.0, widget.height - _headerHeight));

  void _navigateToLocalPoint(
    Offset localPosition, {
    required bool useLockedTransform,
  }) {
    final transform =
        (useLockedTransform ? _dragLockedTransform : null) ??
        _MinimapTransform.compute(
          canvasSize: _plotSize,
          padding: _plotPadding,
          contentBounds: _cache.obtainContentBounds(widget.page),
          viewport: widget.viewport,
        );
    if (transform == null) return;
    final worldPoint = transform.localToWorld(localPosition);
    widget.viewport.centerWorldPoint(worldPoint);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.94);
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final headerFg = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return RepaintBoundary(
      child: Material(
        color: cardBg,
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.40 : 0.14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: _headerHeight,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: border.withValues(alpha: 0.7)),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.map_outlined, size: 12, color: headerFg),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        l10n.whiteboardMinimapTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: headerFg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) => _navigateToLocalPoint(
                      details.localPosition,
                      useLockedTransform: false,
                    ),
                    onPanStart: (details) {
                      _dragLockedTransform = _MinimapTransform.compute(
                        canvasSize: _plotSize,
                        padding: _plotPadding,
                        contentBounds: _cache.obtainContentBounds(widget.page),
                        viewport: widget.viewport,
                      );
                      _navigateToLocalPoint(
                        details.localPosition,
                        useLockedTransform: true,
                      );
                    },
                    onPanUpdate: (details) => _navigateToLocalPoint(
                      details.localPosition,
                      useLockedTransform: true,
                    ),
                    onPanEnd: (_) => _dragLockedTransform = null,
                    onPanCancel: () => _dragLockedTransform = null,
                    child: CustomPaint(
                      size: _plotSize,
                      painter: _WhiteboardMinimapPainter(
                        viewport: widget.viewport,
                        page: widget.page,
                        cache: _cache,
                        isDarkUi: isDark,
                        padding: _plotPadding,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pure geometric mapping between whiteboard world coordinates and minimap
/// local canvas pixels, shared identically by painter and pointer hit-testing.
final class _MinimapTransform {
  const _MinimapTransform({
    required this.worldFrame,
    required this.mapScale,
    required this.offsetX,
    required this.offsetY,
  });

  static const double minWorldSpanW = 1200.0;
  static const double minWorldSpanH = 800.0;

  final Rect worldFrame;
  final double mapScale;
  final double offsetX;
  final double offsetY;

  static _MinimapTransform? compute({
    required Size canvasSize,
    required EdgeInsets padding,
    required Rect2D? contentBounds,
    required ViewportController viewport,
  }) {
    final innerW = canvasSize.width - padding.horizontal;
    final innerH = canvasSize.height - padding.vertical;
    if (innerW <= 1.0 || innerH <= 1.0) return null;

    var frame = viewport.visibleWorldRect;
    if (!frame.isFinite || frame.isEmpty) {
      frame = const Rect.fromLTWH(-600, -400, 1200, 800);
    }

    if (contentBounds != null && !contentBounds.isEmpty) {
      final contentRect = Rect.fromLTRB(
        contentBounds.left,
        contentBounds.top,
        contentBounds.right,
        contentBounds.bottom,
      );
      if (contentRect.isFinite) {
        frame = frame.expandToInclude(contentRect);
      }
    }

    // Ensure a generous minimum world span centered on the union rect.
    final cx = frame.center.dx;
    final cy = frame.center.dy;
    final spanW = math.max(frame.width, minWorldSpanW);
    final spanH = math.max(frame.height, minWorldSpanH);
    final margin = math.max(120.0, math.max(spanW, spanH) * 0.14);
    final paddedFrame = Rect.fromCenter(
      center: Offset(cx, cy),
      width: spanW + margin * 2.0,
      height: spanH + margin * 2.0,
    );

    final mapScale = math.min(
      innerW / paddedFrame.width,
      innerH / paddedFrame.height,
    );
    if (!mapScale.isFinite || mapScale <= 0.0) return null;

    final drawnW = paddedFrame.width * mapScale;
    final drawnH = paddedFrame.height * mapScale;
    final offsetX =
        padding.left + (innerW - drawnW) * 0.5 - paddedFrame.left * mapScale;
    final offsetY =
        padding.top + (innerH - drawnH) * 0.5 - paddedFrame.top * mapScale;

    return _MinimapTransform(
      worldFrame: paddedFrame,
      mapScale: mapScale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
  }

  Offset worldToLocal(Offset worldPoint) => Offset(
    worldPoint.dx * mapScale + offsetX,
    worldPoint.dy * mapScale + offsetY,
  );

  Rect worldRectToLocal(Rect worldRect) => Rect.fromLTRB(
    worldRect.left * mapScale + offsetX,
    worldRect.top * mapScale + offsetY,
    worldRect.right * mapScale + offsetX,
    worldRect.bottom * mapScale + offsetY,
  );

  Offset localToWorld(Offset localPoint) => Offset(
    (localPoint.dx - offsetX) / mapScale,
    (localPoint.dy - offsetY) / mapScale,
  );
}

/// Caches the whiteboard's content bounds and world-space minimap preview
/// [ui.Picture] keyed by `(page.id, document.revision, sidecarRevision, isDarkBackground)`
/// so high-frequency pan/zoom repaints avoid O(N) stroke scans and path rebuilds.
final class _MinimapCache {
  static const int _maxRenderedStrokes = 600;
  static const int _maxPointsPerStroke = 8;

  bool _disposed = false;

  // Content bounds cache entry.
  EditorPageSession? _boundsPage;
  String? _boundsPageId;
  int _boundsDocRevision = -1;
  int _boundsSidecarRevision = -1;
  Rect2D? _cachedContentBounds;

  // World-space preview picture cache entry.
  EditorPageSession? _picturePage;
  String? _picturePageId;
  int _pictureDocRevision = -1;
  int _pictureSidecarRevision = -1;
  bool _pictureIsDarkBackground = false;
  double _pictureBakedScale = 0.0;
  bool _hasPictureEntry = false;
  ui.Picture? _cachedPicture;

  Rect2D? obtainContentBounds(EditorPageSession page) {
    final docRev = page.canvasController.document.revision;
    final sidecarRev = page.sidecarRevision.value;
    if (identical(_boundsPage, page) &&
        _boundsPageId == page.id &&
        _boundsDocRevision == docRev &&
        _boundsSidecarRevision == sidecarRev) {
      return _cachedContentBounds;
    }

    final bounds = page.computeContentBounds();
    if (!_disposed) {
      _boundsPage = page;
      _boundsPageId = page.id;
      _boundsDocRevision = docRev;
      _boundsSidecarRevision = sidecarRev;
      _cachedContentBounds = bounds;
    }
    return bounds;
  }

  ui.Picture? obtainPreviewPicture(
    EditorPageSession page, {
    required Rect2D? contentBounds,
    required double mapScale,
  }) {
    if (_disposed || !mapScale.isFinite || mapScale <= 0.0) {
      return null;
    }

    final docRev = page.canvasController.document.revision;
    final sidecarRev = page.sidecarRevision.value;
    final isDarkPaper = page.isDarkBackground;

    if (_hasPictureEntry &&
        identical(_picturePage, page) &&
        _picturePageId == page.id &&
        _pictureDocRevision == docRev &&
        _pictureSidecarRevision == sidecarRev &&
        _pictureIsDarkBackground == isDarkPaper) {
      if (_cachedPicture == null) {
        return null;
      }
      final scaleRatio = mapScale / _pictureBakedScale;
      if (scaleRatio >= 0.5 && scaleRatio <= 2.0) {
        return _cachedPicture;
      }
    }

    _disposePicture();

    final strokes = page.canvasController.document.strokes;
    final objects = page.objects;
    if (strokes.isEmpty && objects.isEmpty) {
      _picturePage = page;
      _picturePageId = page.id;
      _pictureDocRevision = docRev;
      _pictureSidecarRevision = sidecarRev;
      _pictureIsDarkBackground = isDarkPaper;
      _pictureBakedScale = mapScale;
      _hasPictureEntry = true;
      return null;
    }

    final invScale = 1.0 / mapScale;
    final ui.Rect cullRect;
    if (contentBounds != null) {
      final pad = math.max(64.0, 16.0 * invScale);
      final rawCull = ui.Rect.fromLTRB(
        contentBounds.left - pad,
        contentBounds.top - pad,
        contentBounds.right + pad,
        contentBounds.bottom + pad,
      );
      cullRect = rawCull.isFinite ? rawCull : ui.Rect.largest;
    } else {
      cullRect = ui.Rect.largest;
    }

    final recorder = ui.PictureRecorder();
    final picCanvas = ui.Canvas(recorder, cullRect);

    // 1. Simplified page objects previews in world coordinates.
    final minObjWorldSize = 2.5 * invScale;
    for (final obj in objects) {
      final b = obj.rotatedBounds;
      var r = Rect.fromLTRB(b.left, b.top, b.right, b.bottom);
      if (r.width < minObjWorldSize || r.height < minObjWorldSize) {
        r = Rect.fromCenter(
          center: r.center,
          width: math.max(minObjWorldSize, r.width),
          height: math.max(minObjWorldSize, r.height),
        );
      }

      switch (obj) {
        case final StickyNotePageObject sticky:
          picCanvas.drawRect(
            r,
            Paint()..color = Color(sticky.noteColor.fillArgb),
          );
          picCanvas.drawRect(
            r,
            Paint()
              ..color = Color(sticky.noteColor.borderArgb)
                  .withValues(alpha: 0.7)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.7 * invScale,
          );
        case final ShapePageObject shape:
          final strokeColor = Color(
            shape.resolvedStrokeColorArgb(isDarkBackground: isDarkPaper),
          );
          if (shape.shapeKind == PresetShapeKind.polyline &&
              shape.polylinePoints.length >= 2) {
            final path = Path();
            for (var i = 0; i < shape.polylinePoints.length; i++) {
              final pt = _shapeNormToWorld(shape, shape.polylinePoints[i]);
              if (i == 0) {
                path.moveTo(pt.dx, pt.dy);
              } else {
                path.lineTo(pt.dx, pt.dy);
              }
            }
            if (shape.polylineClosed) {
              path.close();
              if (shape.fillColorArgb != null) {
                picCanvas.drawPath(
                  path,
                  Paint()
                    ..color = Color(shape.fillColorArgb!)
                        .withValues(alpha: 0.45),
                );
              }
            }
            picCanvas.drawPath(
              path,
              Paint()
                ..color = strokeColor.withValues(alpha: 0.90)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.05 * invScale
                ..strokeCap = StrokeCap.round
                ..strokeJoin = StrokeJoin.round
                ..isAntiAlias = true,
            );
          } else if (shape.shapeKind == PresetShapeKind.vector) {
            final startPt = _shapeNormToWorld(shape, shape.vectorStartNorm);
            final endPt = _shapeNormToWorld(shape, shape.vectorEndNorm);
            final vecPaint = Paint()
              ..color = strokeColor.withValues(alpha: 0.92)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.15 * invScale
              ..strokeCap = StrokeCap.round
              ..isAntiAlias = true;
            picCanvas.drawLine(startPt, endPt, vecPaint);
            final dx = endPt.dx - startPt.dx;
            final dy = endPt.dy - startPt.dy;
            final len = math.sqrt(dx * dx + dy * dy);
            if (len >= 3.0 * invScale) {
              final angle = math.atan2(dy, dx);
              final headLen = math.min(3.5 * invScale, len * 0.45);
              picCanvas.drawLine(
                endPt,
                Offset(
                  endPt.dx - headLen * math.cos(angle - 0.55),
                  endPt.dy - headLen * math.sin(angle - 0.55),
                ),
                vecPaint,
              );
              picCanvas.drawLine(
                endPt,
                Offset(
                  endPt.dx - headLen * math.cos(angle + 0.55),
                  endPt.dy - headLen * math.sin(angle + 0.55),
                ),
                vecPaint,
              );
            }
          } else {
            if (shape.fillColorArgb != null) {
              picCanvas.drawRect(
                r,
                Paint()
                  ..color = Color(shape.fillColorArgb!).withValues(alpha: 0.45),
              );
            }
            picCanvas.drawRect(
              r,
              Paint()
                ..color = strokeColor.withValues(alpha: 0.85)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 0.85 * invScale,
            );
          }
        case ImagePageObject _:
          picCanvas.drawRect(
            r,
            Paint()
              ..color =
                  (isDarkPaper
                          ? const Color(0xFF38BDF8)
                          : const Color(0xFF0EA5E9))
                      .withValues(alpha: 0.25),
          );
          picCanvas.drawRect(
            r,
            Paint()
              ..color =
                  (isDarkPaper
                          ? const Color(0xFF7DD3FC)
                          : const Color(0xFF0284C7))
                      .withValues(alpha: 0.65)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.7 * invScale,
          );
        case final TextPageObject textObj:
          final textColor = Color(
            textObj.resolvedColorArgb(isDarkBackground: isDarkPaper),
          );
          picCanvas.drawRect(
            r,
            Paint()..color = textColor.withValues(alpha: 0.22),
          );
        case final EquationPageObject eq:
          final eqColor = Color(
            eq.resolvedColorArgb(isDarkBackground: isDarkPaper),
          );
          picCanvas.drawRect(
            r,
            Paint()..color = eqColor.withValues(alpha: 0.18),
          );
          picCanvas.drawRect(
            r,
            Paint()
              ..color = eqColor.withValues(alpha: 0.65)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.75 * invScale,
          );
        case final TapePageObject tape:
          final tapeColor = Color(tape.colorArgb);
          picCanvas.drawRect(
            r,
            Paint()
              ..color = tapeColor.withValues(
                alpha: tape.isRevealed ? 0.18 : 0.85,
              ),
          );
          picCanvas.drawRect(
            r,
            Paint()
              ..color = tapeColor.withValues(alpha: 0.90)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.75 * invScale,
          );
        case final InternalLinkPageObject link:
          final linkColor = Color(link.colorArgb);
          final rr = RRect.fromRectAndRadius(
            r,
            Radius.circular(2.0 * invScale),
          );
          picCanvas.drawRRect(
            rr,
            Paint()..color = linkColor.withValues(alpha: 0.30),
          );
          picCanvas.drawRRect(
            rr,
            Paint()
              ..color = linkColor.withValues(alpha: 0.92)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.85 * invScale,
          );
      }
    }

    // 2. Simplified stroke previews (capped stride & vertices) in world coordinates.
    if (strokes.isNotEmpty) {
      final strokeStep = strokes.length > _maxRenderedStrokes
          ? (strokes.length / _maxRenderedStrokes).ceil()
          : 1;
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;
      final dotPaint = Paint()..style = PaintingStyle.fill;
      final penStrokeWidth = 1.05 * invScale;
      final hlStrokeWidth = 2.0 * invScale;
      final penDotRadius = 0.9 * invScale;
      final hlDotRadius = 1.4 * invScale;

      for (var i = 0; i < strokes.length; i += strokeStep) {
        final stroke = strokes[i];
        final pts = stroke.points;
        if (pts.isEmpty) continue;

        final baseColor = Color(
          stroke.style.resolvedColorArgb(isDarkBackground: isDarkPaper),
        );
        final isHighlighter = stroke.style.isHighlighter;
        final color = isHighlighter
            ? baseColor.withValues(alpha: 0.35)
            : baseColor.withValues(alpha: 0.85);

        if (pts.length == 1) {
          dotPaint.color = color;
          picCanvas.drawCircle(
            Offset(pts.first.x, pts.first.y),
            isHighlighter ? hlDotRadius : penDotRadius,
            dotPaint,
          );
          continue;
        }

        final path = Path()..moveTo(pts.first.x, pts.first.y);
        if (pts.length <= _maxPointsPerStroke) {
          for (var j = 1; j < pts.length; j++) {
            path.lineTo(pts[j].x, pts[j].y);
          }
        } else {
          final stride = (pts.length - 1) / (_maxPointsPerStroke - 1);
          for (var k = 1; k < _maxPointsPerStroke - 1; k++) {
            final src = pts[(k * stride).round()];
            path.lineTo(src.x, src.y);
          }
          path.lineTo(pts.last.x, pts.last.y);
        }

        strokePaint
          ..color = color
          ..strokeWidth = isHighlighter ? hlStrokeWidth : penStrokeWidth;
        picCanvas.drawPath(path, strokePaint);
      }
    }

    _cachedPicture = recorder.endRecording();
    _picturePage = page;
    _picturePageId = page.id;
    _pictureDocRevision = docRev;
    _pictureSidecarRevision = sidecarRev;
    _pictureIsDarkBackground = isDarkPaper;
    _pictureBakedScale = mapScale;
    _hasPictureEntry = true;
    return _cachedPicture;
  }

  void invalidate() {
    _boundsPage = null;
    _boundsPageId = null;
    _boundsDocRevision = -1;
    _boundsSidecarRevision = -1;
    _cachedContentBounds = null;
    _picturePage = null;
    _picturePageId = null;
    _pictureDocRevision = -1;
    _pictureSidecarRevision = -1;
    _pictureIsDarkBackground = false;
    _pictureBakedScale = 0.0;
    _hasPictureEntry = false;
    _disposePicture();
  }

  void dispose() {
    _disposed = true;
    invalidate();
  }

  void _disposePicture() {
    _cachedPicture?.dispose();
    _cachedPicture = null;
  }

  static Offset _shapeNormToWorld(ShapePageObject shape, Vec2 norm) {
    var wx = shape.x + norm.x * shape.width;
    var wy = shape.y + norm.y * shape.height;
    if (shape.rotationRadians.abs() > 1e-6) {
      final cx = shape.x + shape.width * 0.5;
      final cy = shape.y + shape.height * 0.5;
      final dx = wx - cx;
      final dy = wy - cy;
      final cosA = math.cos(shape.rotationRadians);
      final sinA = math.sin(shape.rotationRadians);
      wx = cx + dx * cosA - dy * sinA;
      wy = cy + dx * sinA + dy * cosA;
    }
    return Offset(wx, wy);
  }
}

final class _WhiteboardMinimapPainter extends CustomPainter {
  _WhiteboardMinimapPainter({
    required this.viewport,
    required this.page,
    required this.cache,
    required this.isDarkUi,
    required this.padding,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           viewport,
           page.canvasController.committedLayerVersion,
           page.sidecarRevision,
         ]),
       );

  final ViewportController viewport;
  final EditorPageSession page;
  final _MinimapCache cache;
  final bool isDarkUi;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // 1. Paper surface tint matching the whiteboard's selected paper background.
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Color(page.style.backgroundColorArgb),
    );

    final contentBounds = cache.obtainContentBounds(page);
    final transform = _MinimapTransform.compute(
      canvasSize: size,
      padding: padding,
      contentBounds: contentBounds,
      viewport: viewport,
    );
    if (transform == null) {
      canvas.restore();
      return;
    }

    // 2. Subtle origin (0, 0) crosshair tick.
    final origin = transform.worldToLocal(Offset.zero);
    if ((Offset.zero & size).inflate(6.0).contains(origin)) {
      final originPaint = Paint()
        ..color =
            (page.isDarkBackground
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF64748B))
                .withValues(alpha: 0.45)
        ..strokeWidth = 0.9;
      canvas.drawLine(
        Offset(origin.dx - 4.0, origin.dy),
        Offset(origin.dx + 4.0, origin.dy),
        originPaint,
      );
      canvas.drawLine(
        Offset(origin.dx, origin.dy - 4.0),
        Offset(origin.dx, origin.dy + 4.0),
        originPaint,
      );
    }

    // 3. Cached world-space objects & strokes preview (O(1) on pan/zoom).
    final previewPicture = cache.obtainPreviewPicture(
      page,
      contentBounds: contentBounds,
      mapScale: transform.mapScale,
    );
    if (previewPicture != null) {
      canvas.save();
      canvas.translate(transform.offsetX, transform.offsetY);
      canvas.scale(transform.mapScale, transform.mapScale);
      canvas.drawPicture(previewPicture);
      canvas.restore();
    }

    // 4. Highlighted translucent accent rectangle showing visibleWorldRect.
    final visibleWorld = viewport.visibleWorldRect;
    if (visibleWorld.isFinite && !visibleWorld.isEmpty) {
      final rawVpRect = transform.worldRectToLocal(visibleWorld);
      final vpRect = Rect.fromCenter(
        center: rawVpRect.center,
        width: math.max(6.0, rawVpRect.width),
        height: math.max(6.0, rawVpRect.height),
      );
      final vpRRect = RRect.fromRectAndRadius(vpRect, const Radius.circular(2));
      final accent = isDarkUi
          ? const Color(0xFF60A5FA)
          : const Color(0xFF2563EB);
      canvas.drawRRect(
        vpRRect,
        Paint()
          ..color = accent.withValues(alpha: isDarkUi ? 0.22 : 0.14)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRRect(
        vpRRect,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..isAntiAlias = true,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WhiteboardMinimapPainter oldDelegate) =>
      oldDelegate.viewport != viewport ||
      oldDelegate.page != page ||
      oldDelegate.cache != cache ||
      oldDelegate.isDarkUi != isDarkUi ||
      oldDelegate.padding != padding;
}
