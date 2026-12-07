import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../editor/domain/latex_engine.dart';
import '../../../editor/domain/page_objects.dart';
import '../../../editor/rendering/shape_geometry.dart';
import 'pdf_latex_renderer.dart';

/// Pure-Dart vector PDF renderer for page objects (2D/3D/STEM shapes, images,
/// sticky notes, text boxes, LaTeX equations, and active-recall study tapes).
abstract final class PdfObjectsRenderer {
  /// Wraps [child] in a centered PDF rotation matching Flutter's clockwise
  /// [rotationRadians] convention (PDF's +Y axis points upward, so clockwise
  /// screen rotation is `-rotationRadians`).
  static pw.Widget maybeRotateWidget(double rotationRadians, pw.Widget child) {
    if (rotationRadians.abs() <= 1e-6) return child;
    return pw.Transform.rotate(
      angle: -rotationRadians,
      alignment: pw.Alignment.center,
      child: child,
    );
  }

  /// Paints a [ShapePageObject] (2D, 3D STEM solid, or parametric STEM shape)
  /// directly onto [canvas] in PDF coordinate space.
  static void paintShapeObject(
    PdfGraphics canvas,
    ShapePageObject obj, {
    required double pageHeight,
    required bool isDarkSurface,
  }) {
    final inset = (obj.strokeWidth * 0.5).clamp(0.5, 12.0);
    final left = obj.x + inset;
    final top = obj.y + inset;
    final right = math.max(left + 2.0, obj.x + obj.width - inset);
    final bottom = math.max(top + 2.0, obj.y + obj.height - inset);
    double pdfY(double y) => pageHeight - y;

    final spec = ShapeGeometry.buildForShape(
      obj,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );

    final cx = obj.x + obj.width * 0.5;
    final cy = obj.y + obj.height * 0.5;
    final rot = obj.rotationRadians;
    final hasRot = rot.abs() > 1e-6;
    final cosA = hasRot ? math.cos(rot) : 1.0;
    final sinA = hasRot ? math.sin(rot) : 0.0;

    (double, double) toPdfPt(Vec2 p) {
      if (!hasRot) return (p.x, pdfY(p.y));
      final dx = p.x - cx;
      final dy = p.y - cy;
      final rx = cx + dx * cosA - dy * sinA;
      final ry = cy + dx * sinA + dy * cosA;
      return (rx, pdfY(ry));
    }

    void tracePrimitive(ShapePathPrimitive prim) {
      if (prim.points.isEmpty) return;
      final (x0, y0) = toPdfPt(prim.points[0]);
      canvas.moveTo(x0, y0);
      for (var i = 1; i < prim.points.length; i++) {
        final (xi, yi) = toPdfPt(prim.points[i]);
        canvas.lineTo(xi, yi);
      }
      if (prim.closed) canvas.closePath();
    }

    canvas.saveContext();

    // 1. Optional translucent fill.
    final fillArgb = obj.fillColorArgb;
    if (fillArgb != null && spec.fillPolygons.isNotEmpty) {
      canvas.saveContext();
      canvas.setGraphicState(const PdfGraphicState(fillOpacity: 0.28));
      canvas.setFillColor(PdfColor.fromInt(fillArgb | 0xFF000000));
      for (final poly in spec.fillPolygons) {
        tracePrimitive(poly);
        canvas.fillPath();
      }
      canvas.restoreContext();
    }

    final strokeArgb =
        obj.resolvedStrokeColorArgb(isDarkBackground: isDarkSurface);
    canvas.setStrokeColor(PdfColor.fromInt(strokeArgb));
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);

    // 2. Hidden 3D edges (always dashed, subtle opacity).
    if (spec.hiddenStrokes.isNotEmpty) {
      canvas.saveContext();
      canvas.setGraphicState(const PdfGraphicState(strokeOpacity: 0.58));
      canvas.setLineWidth(math.max(0.8, obj.strokeWidth * 0.85));
      canvas.setLineDashPattern(<num>[
        math.max(3.5, obj.strokeWidth * 2.2),
        math.max(3.0, obj.strokeWidth * 1.9),
      ]);
      for (final prim in spec.hiddenStrokes) {
        tracePrimitive(prim);
        canvas.strokePath();
      }
      canvas.restoreContext();
    }

    // 3. Visible edges with configured line style.
    canvas.setLineWidth(obj.strokeWidth);
    switch (obj.lineStyle) {
      case StrokeLineType.solid:
        canvas.setLineDashPattern(const <num>[]);
      case StrokeLineType.dashed:
        canvas.setLineDashPattern(<num>[
          math.max(6.0, obj.strokeWidth * 3.4),
          math.max(4.5, obj.strokeWidth * 2.3),
        ]);
      case StrokeLineType.dotted:
        canvas.setLineDashPattern(<num>[
          math.max(0.4, obj.strokeWidth * 0.2),
          math.max(4.5, obj.strokeWidth * 2.4),
        ]);
    }
    for (final prim in spec.visibleStrokes) {
      tracePrimitive(prim);
      canvas.strokePath();
    }

    canvas.restoreContext();
  }

  /// Paints an [EquationPageObject] onto [canvas] inside its local [size] box.
  static void paintEquationObject(
    PdfGraphics canvas,
    EquationPageObject eq, {
    required PdfPoint size,
    required PdfFont romanFont,
    required PdfFont italicFont,
    required bool isDarkSurface,
  }) {
    final trimmed = eq.latex.trim();
    if (trimmed.isEmpty || size.x <= 2.0 || size.y <= 2.0) return;

    final root = LatexEngine.parse(trimmed);
    final argb = eq.resolvedColorArgb(isDarkBackground: isDarkSurface);
    final color = PdfColor.fromInt(argb | 0xFF000000);

    final pad = math.min(6.0, math.min(size.x, size.y) * 0.15);
    final availW = math.max(2.0, size.x - pad * 2.0);
    final availH = math.max(2.0, size.y - pad * 2.0);

    var layout = PdfLatexRenderer.layout(
      root,
      fontSize: eq.fontSizePt,
      romanFont: romanFont,
      italicFont: italicFont,
    );
    if (layout.width <= 0.0 || layout.height <= 0.0) return;

    final scale = math.min(
      1.0,
      math.min(availW / layout.width, availH / layout.height),
    );
    if (!scale.isFinite || scale <= 0.0) return;
    if (scale < 0.999) {
      layout = PdfLatexRenderer.layout(
        root,
        fontSize: math.max(4.0, eq.fontSizePt * scale),
        romanFont: romanFont,
        italicFont: italicFont,
      );
    }

    final originX = (size.x - layout.width) * 0.5;
    final baselineTopDownY = (size.y - layout.height) * 0.5 + layout.ascent;

    canvas.saveContext();
    canvas.drawRect(0.0, 0.0, size.x, size.y);
    canvas.clipPath();
    canvas.setFillColor(color);
    canvas.setStrokeColor(color);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);
    layout.paint(
      canvas,
      originX: originX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: size.y,
      color: color,
    );
    canvas.restoreContext();
  }

  /// Paints an active-recall [TapePageObject] strip onto [canvas].
  static void paintTapeObject(
    PdfGraphics canvas,
    TapePageObject tape, {
    required PdfPoint size,
    required PdfFont? labelFont,
  }) {
    if (size.x <= 1.0 || size.y <= 1.0) return;
    final radius = math.min(6.0, math.min(size.x, size.y) * 0.25);
    final rgb = tape.colorArgb & 0x00FFFFFF;
    final r = (rgb >> 16) & 0xFF;
    final g = (rgb >> 8) & 0xFF;
    final b = rgb & 0xFF;
    final luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
    final fgColor = luminance < 0.55
        ? const PdfColor.fromInt(0xFFFFFFFF)
        : const PdfColor.fromInt(0xFF0F172A);
    final baseColor = PdfColor.fromInt(tape.colorArgb | 0xFF000000);

    canvas.saveContext();

    if (!tape.isRevealed) {
      // 1. Opaque tinted fill covering underlying ink/PDF content.
      canvas.saveContext();
      canvas.setGraphicState(const PdfGraphicState(fillOpacity: 0.94));
      canvas.setFillColor(baseColor);
      canvas.drawRRect(0.0, 0.0, size.x, size.y, radius, radius);
      canvas.fillPath();
      canvas.restoreContext();

      // 2. Clipped subtle 45-degree diagonal stripe lines.
      canvas.saveContext();
      canvas.drawRRect(0.0, 0.0, size.x, size.y, radius, radius);
      canvas.clipPath();
      canvas.setGraphicState(const PdfGraphicState(strokeOpacity: 0.16));
      canvas.setStrokeColor(fgColor);
      canvas.setLineWidth(1.2);
      const step = 10.0;
      for (var dx = -size.y; dx < size.x + size.y; dx += step) {
        canvas.moveTo(dx, 0.0);
        canvas.lineTo(dx + size.y, size.y);
      }
      canvas.strokePath();
      canvas.restoreContext();

      // 3. Crisp outer border.
      canvas.saveContext();
      canvas.setGraphicState(const PdfGraphicState(strokeOpacity: 0.85));
      canvas.setStrokeColor(fgColor);
      canvas.setLineWidth(1.1);
      canvas.drawRRect(
        0.55,
        0.55,
        math.max(0.5, size.x - 1.1),
        math.max(0.5, size.y - 1.1),
        radius,
        radius,
      );
      canvas.strokePath();
      canvas.restoreContext();

      // 4. Optional sanitized label.
      final cleanLabel =
          PdfLatexRenderer.sanitizeWinAnsi(tape.label?.trim() ?? '');
      if (cleanLabel.isNotEmpty && labelFont != null) {
        final fontSize = math.min(11.0, math.max(7.0, size.y * 0.42));
        final metrics = labelFont.stringMetrics(cleanLabel) * fontSize;
        final textY = (size.y - (metrics.ascent + metrics.descent)) * 0.5;
        canvas.saveContext();
        canvas.drawRRect(
          4.0,
          2.0,
          math.max(1.0, size.x - 8.0),
          math.max(1.0, size.y - 4.0),
          2.0,
          2.0,
        );
        canvas.clipPath();
        canvas.setFillColor(fgColor);
        canvas.drawString(labelFont, fontSize, cleanLabel, 8.0, textY);
        canvas.restoreContext();
      }

      canvas.restoreContext();
      return;
    }

    // Revealed state: light translucent fill + thin dashed border so
    // underlying handwritten notes remain completely legible.
    canvas.saveContext();
    canvas.setGraphicState(const PdfGraphicState(fillOpacity: 0.10));
    canvas.setFillColor(baseColor);
    canvas.drawRRect(0.0, 0.0, size.x, size.y, radius, radius);
    canvas.fillPath();
    canvas.restoreContext();

    canvas.saveContext();
    canvas.setGraphicState(const PdfGraphicState(strokeOpacity: 0.55));
    canvas.setStrokeColor(baseColor);
    canvas.setLineWidth(1.1);
    canvas.setLineDashPattern(const <num>[5.0, 3.5]);
    canvas.drawRRect(
      0.55,
      0.55,
      math.max(0.5, size.x - 1.1),
      math.max(0.5, size.y - 1.1),
      radius,
      radius,
    );
    canvas.strokePath();
    canvas.restoreContext();

    canvas.restoreContext();
  }

  /// Builds the positioned `package:pdf` widget for a non-shape [PageObject],
  /// honoring universal [PageObject.rotationRadians], or `null` if [obj] is
  /// drawn on the vector canvas pass or has no renderable content.
  static pw.Widget? buildPositionedObjectWidget(
    PageObject obj, {
    required Map<String, pw.MemoryImage> pdfImages,
    required PdfFont? eqRomanFont,
    required PdfFont? eqItalicFont,
    required PdfFont? tapeLabelFont,
    required bool isDarkSurface,
  }) {
    if (obj is ImagePageObject && pdfImages.containsKey(obj.id)) {
      return pw.Positioned(
        left: obj.x,
        top: obj.y,
        child: maybeRotateWidget(
          obj.rotationRadians,
          pw.SizedBox(
            width: obj.width,
            height: obj.height,
            child: pw.Image(
              pdfImages[obj.id]!,
              fit: pw.BoxFit.cover,
            ),
          ),
        ),
      );
    }

    if (obj is StickyNotePageObject) {
      return pw.Positioned(
        left: obj.x,
        top: obj.y,
        child: maybeRotateWidget(
          obj.rotationRadians,
          pw.Container(
            width: obj.width,
            height: obj.height,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromInt(obj.noteColor.fillArgb),
              border: pw.Border.all(
                color: PdfColor.fromInt(obj.noteColor.borderArgb),
                width: 1.0,
              ),
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Text(
              obj.text,
              style: pw.TextStyle(
                fontSize: obj.fontSize,
                color: const PdfColor.fromInt(0xFF1E293B),
              ),
            ),
          ),
        ),
      );
    }

    if (obj is TextPageObject && obj.text.isNotEmpty) {
      return pw.Positioned(
        left: obj.x,
        top: obj.y,
        child: maybeRotateWidget(
          obj.rotationRadians,
          pw.SizedBox(
            width: obj.width,
            height: obj.height,
            child: pw.Padding(
              padding: const pw.EdgeInsets.all(4),
              child: pw.Text(
                obj.text,
                textAlign: switch (obj.align) {
                  TextObjectAlign.left => pw.TextAlign.left,
                  TextObjectAlign.center => pw.TextAlign.center,
                  TextObjectAlign.right => pw.TextAlign.right,
                },
                style: pw.TextStyle(
                  fontSize: obj.fontSize,
                  fontWeight:
                      obj.isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
                  fontStyle:
                      obj.isItalic ? pw.FontStyle.italic : pw.FontStyle.normal,
                  color: PdfColor.fromInt(
                    obj.resolvedColorArgb(
                      isDarkBackground: isDarkSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (obj is EquationPageObject &&
        obj.latex.trim().isNotEmpty &&
        eqRomanFont != null &&
        eqItalicFont != null) {
      return pw.Positioned(
        left: obj.x,
        top: obj.y,
        child: maybeRotateWidget(
          obj.rotationRadians,
          pw.CustomPaint(
            size: PdfPoint(obj.width, obj.height),
            painter: (PdfGraphics canvas, PdfPoint size) {
              paintEquationObject(
                canvas,
                obj,
                size: size,
                romanFont: eqRomanFont,
                italicFont: eqItalicFont,
                isDarkSurface: isDarkSurface,
              );
            },
          ),
        ),
      );
    }

    if (obj is TapePageObject) {
      return pw.Positioned(
        left: obj.x,
        top: obj.y,
        child: maybeRotateWidget(
          obj.rotationRadians,
          pw.CustomPaint(
            size: PdfPoint(obj.width, obj.height),
            painter: (PdfGraphics canvas, PdfPoint size) {
              paintTapeObject(
                canvas,
                obj,
                size: size,
                labelFont: tapeLabelFont,
              );
            },
          ),
        ),
      );
    }

    return null;
  }
}
