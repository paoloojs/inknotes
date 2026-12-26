// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:pdf/pdf.dart';

import '../../../../core/ink_engine/ink_engine.dart';

/// Pure-Dart vector PDF stroke renderer supporting smooth Bézier variable-width
/// ink contours, translucent highlighters, Hold-to-Shape uniform primitives,
/// dashed/dotted line patterns, and adaptive dark/light colors.
abstract final class PdfStrokeRenderer {
  /// Paints a single [stroke] onto [canvas] in PDF coordinate space.
  static void paintVectorStroke(
    PdfGraphics canvas,
    Stroke stroke, {
    required double pageHeight,
    required bool isDarkBackground,
  }) {
    if (stroke.points.isEmpty) return;
    final style = stroke.style;
    final outline = StrokeOutlineBuilder.build(stroke.points, style);
    if (outline.isEmpty) return;

    final argb = style.resolvedColorArgb(isDarkBackground: isDarkBackground);
    final pdfColor = PdfColor.fromInt(argb);
    double pdfY(double y) => pageHeight - y;

    canvas.saveContext();

    // Highlighters: OKLCH perceptual tint + zero-streak darken/lighten blend +
    // full parity across Round, Chisel 22°, and Rectangle tip geometries.
    if (style.isHighlighter) {
      final pts = outline.centerline;
      if (pts.isEmpty) {
        canvas.restoreContext();
        return;
      }

      final calibratedArgb = OklchHighlighterColor.calibrateTintArgb(
        style.colorArgb,
        isDarkBackground: isDarkBackground,
        opacity: style.opacity,
      );
      final hlColor = PdfColor.fromInt(calibratedArgb);
      final blendMode = isDarkBackground
          ? PdfBlendMode.lighten
          : PdfBlendMode.darken;
      canvas.setGraphicState(
        PdfGraphicState(
          fillOpacity: 1.0,
          strokeOpacity: 1.0,
          blendMode: blendMode,
        ),
      );

      if (style.highlighterTip != HighlighterTip.round) {
        final ribbon = HighlighterTipGeometry.buildRibbon(
          pts,
          width: style.baseWidth,
          tip: style.highlighterTip,
        );
        if (!ribbon.isEmpty) {
          canvas.setFillColor(hlColor);
          for (final polygon in ribbon.polygons) {
            if (polygon.length < 3) continue;
            canvas.moveTo(polygon.first.x, pdfY(polygon.first.y));
            for (var i = 1; i < polygon.length; i++) {
              canvas.lineTo(polygon[i].x, pdfY(polygon[i].y));
            }
            canvas.closePath();
          }
          canvas.fillPath();
        }
        canvas.restoreContext();
        return;
      }

      if (pts.length == 1) {
        canvas.setFillColor(hlColor);
        canvas.drawEllipse(
          pts.first.x,
          pdfY(pts.first.y),
          style.baseWidth * 0.5,
          style.baseWidth * 0.5,
        );
        canvas.fillPath();
        canvas.restoreContext();
        return;
      }

      canvas.setStrokeColor(hlColor);
      canvas.setLineWidth(style.baseWidth);
      canvas.setLineCap(PdfLineCap.round);
      canvas.setLineJoin(PdfLineJoin.round);
      _traceSmoothOpenPath(canvas, pts, pageHeight);
      canvas.strokePath();
      canvas.restoreContext();
      return;
    }

    // Patterned pen strokes (dashed/dotted) draw along smooth centerline.
    if (style.lineType != StrokeLineType.solid && !outline.isDot) {
      final pts = outline.centerline;
      if (pts.isEmpty) {
        canvas.restoreContext();
        return;
      }

      if (style.opacity < 0.999) {
        canvas.setGraphicState(
          PdfGraphicState(
            strokeOpacity: style.opacity,
            fillOpacity: style.opacity,
          ),
        );
      }

      if (pts.length == 1) {
        canvas.setFillColor(pdfColor);
        canvas.drawEllipse(
          pts.first.x,
          pdfY(pts.first.y),
          style.baseWidth * 0.5,
          style.baseWidth * 0.5,
        );
        canvas.fillPath();
        canvas.restoreContext();
        return;
      }

      canvas.setStrokeColor(pdfColor);
      canvas.setLineWidth(style.baseWidth);
      canvas.setLineCap(PdfLineCap.round);
      canvas.setLineJoin(PdfLineJoin.round);

      if (style.lineType == StrokeLineType.dashed) {
        final dash = (style.baseWidth * 3.0).clamp(4.0, 28.0);
        final gap = (style.baseWidth * 2.2).clamp(3.5, 22.0);
        canvas.setLineDashPattern(<num>[dash, gap]);
      } else if (style.lineType == StrokeLineType.dotted) {
        final gap = (style.baseWidth * 2.2).clamp(4.0, 22.0);
        canvas.setLineDashPattern(<num>[0.1, gap]);
      }

      _traceSmoothOpenPath(canvas, pts, pageHeight);
      canvas.strokePath();
      canvas.restoreContext();
      return;
    }

    // Hold-to-Shape uniform primitives: constant width with round caps/joins.
    if (style.isUniformShape &&
        !style.isHighlighter &&
        style.lineType == StrokeLineType.solid &&
        stroke.points.length >= 2) {
      if (style.opacity < 0.999) {
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: style.opacity));
      }
      canvas.setStrokeColor(pdfColor);
      canvas.setLineWidth(style.baseWidth);
      canvas.setLineCap(PdfLineCap.round);
      canvas.setLineJoin(PdfLineJoin.round);

      final pts = stroke.points;
      final isClosed =
          pts.length >= 4 &&
          pts.first.position.distanceSquaredTo(pts.last.position) <= 4.0;
      final limit = isClosed ? pts.length - 1 : pts.length;
      canvas.moveTo(pts.first.x, pdfY(pts.first.y));
      for (var i = 1; i < limit; i++) {
        canvas.lineTo(pts[i].x, pdfY(pts[i].y));
      }
      if (isClosed) {
        canvas.closePath();
      }
      canvas.strokePath();
      canvas.restoreContext();
      return;
    }

    // Solid pen stroke: filled variable-width Bézier contour (or dot).
    if (style.opacity < 0.999) {
      canvas.setGraphicState(PdfGraphicState(fillOpacity: style.opacity));
    }
    canvas.setFillColor(pdfColor);

    if (outline.isDot && outline.dotCenter != null) {
      canvas.drawEllipse(
        outline.dotCenter!.x,
        pdfY(outline.dotCenter!.y),
        outline.dotRadius,
        outline.dotRadius,
      );
      canvas.fillPath();
      canvas.restoreContext();
      return;
    }

    _traceSmoothClosedPolygon(canvas, outline.polygon, pageHeight);
    canvas.fillPath();
    canvas.restoreContext();
  }

  /// Appends a quadratic Bézier curve `(p0, ctrl, p1)` to [canvas] using its
  /// exact degree-elevated cubic Bézier equivalent in PDF coordinates.
  static void _quadToPdfCubic(
    PdfGraphics canvas,
    Vec2 p0,
    Vec2 ctrl,
    Vec2 p1,
    double pageHeight,
  ) {
    final c1x = p0.x + (2.0 / 3.0) * (ctrl.x - p0.x);
    final c1y = p0.y + (2.0 / 3.0) * (ctrl.y - p0.y);
    final c2x = p1.x + (2.0 / 3.0) * (ctrl.x - p1.x);
    final c2y = p1.y + (2.0 / 3.0) * (ctrl.y - p1.y);
    canvas.curveTo(
      c1x,
      pageHeight - c1y,
      c2x,
      pageHeight - c2y,
      p1.x,
      pageHeight - p1.y,
    );
  }

  static void _traceSmoothOpenPath(
    PdfGraphics canvas,
    List<Vec2> pts,
    double pageHeight,
  ) {
    var cursor = pts.first;
    canvas.moveTo(cursor.x, pageHeight - cursor.y);

    if (pts.length == 2) {
      final mid = Vec2.lerp(pts[0], pts[1], 0.5);
      _quadToPdfCubic(canvas, cursor, mid, pts[1], pageHeight);
      return;
    }

    for (var i = 1; i < pts.length - 1; i++) {
      final curr = pts[i];
      final next = pts[i + 1];
      final mid = Vec2.lerp(curr, next, 0.5);
      _quadToPdfCubic(canvas, cursor, curr, mid, pageHeight);
      cursor = mid;
    }

    final prev = pts[pts.length - 2];
    final last = pts.last;
    final tailCtrl = Vec2.lerp(prev, last, 0.75);
    _quadToPdfCubic(canvas, cursor, tailCtrl, last, pageHeight);
  }

  static void _traceSmoothClosedPolygon(
    PdfGraphics canvas,
    List<Vec2> polygon,
    double pageHeight,
  ) {
    final n = polygon.length;
    if (n < 3) return;

    var cursor = Vec2.lerp(polygon[n - 1], polygon[0], 0.5);
    canvas.moveTo(cursor.x, pageHeight - cursor.y);

    for (var i = 0; i < n; i++) {
      final curr = polygon[i];
      final next = polygon[(i + 1) % n];
      final mid = Vec2.lerp(curr, next, 0.5);
      _quadToPdfCubic(canvas, cursor, curr, mid, pageHeight);
      cursor = mid;
    }
    canvas.closePath();
  }
}
