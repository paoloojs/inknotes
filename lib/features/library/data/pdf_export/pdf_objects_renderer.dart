// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../../core/document_model/document_model.dart';
import '../../../../core/ink_engine/ink_engine.dart';
import '../../../editor/domain/latex_engine.dart';
import '../../../editor/rendering/shape_geometry.dart';
import 'pdf_export_dto.dart';
import 'pdf_latex_renderer.dart';

/// Pure-Dart vector PDF renderer for page objects (2D/3D/STEM shapes, images,
/// sticky notes, text boxes, LaTeX equations, active-recall study tapes, and
/// internal hyperlink pills).
abstract final class PdfObjectsRenderer {
  /// Wraps [child] in a centered PDF rotation matching Flutter's clockwise
  /// [rotationRadians] convention (PDF's +Y axis points upward, so clockwise
  /// screen rotation is `-rotationRadians`).
  static pw.Widget maybeRotateWidget(double rotationRadians, pw.Widget child) {
    if (!rotationRadians.isFinite || rotationRadians.abs() <= 1e-6) {
      return child;
    }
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

    final strokeArgb = obj.resolvedStrokeColorArgb(
      isDarkBackground: isDarkSurface,
    );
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
    PdfFont? mathFont,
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
      mathFont: mathFont,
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
        mathFont: mathFont,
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
      final cleanLabel = PdfLatexRenderer.sanitizeWinAnsi(
        tape.label?.trim() ?? '',
      );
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

  /// Paints an [InternalLinkPageObject] pill/badge onto [canvas] inside its
  /// local [size] box. Strictly pure-Dart and resilient to empty labels,
  /// non-ASCII text, tiny dimensions, and light/dark paper surfaces.
  static void paintInternalLinkObject(
    PdfGraphics canvas,
    InternalLinkPageObject link, {
    required PdfPoint size,
    required PdfFont? labelFont,
    PdfFont? subtitleFont,
    required bool isDarkSurface,
    String Function(int pageNumber)? pageLabelBuilder,
  }) {
    if (!size.x.isFinite ||
        !size.y.isFinite ||
        size.x <= 1.0 ||
        size.y <= 1.0) {
      return;
    }

    final maxR = math.min(10.0, math.min(size.x * 0.48, size.y * 0.48));
    final radius = math.max(0.5, maxR);
    final accentColor = PdfColor.fromInt(link.colorArgb | 0xFF000000);
    final fgColor = _resolveLinkForegroundColor(
      link.colorArgb,
      isDarkSurface: isDarkSurface,
    );

    canvas.saveContext();

    // 1. Light translucent tinted background pill.
    canvas.saveContext();
    canvas.setGraphicState(
      PdfGraphicState(fillOpacity: isDarkSurface ? 0.22 : 0.12),
    );
    canvas.setFillColor(accentColor);
    canvas.drawRRect(0.0, 0.0, size.x, size.y, radius, radius);
    canvas.fillPath();
    canvas.restoreContext();

    // 2. Crisp rounded accent border.
    final borderW = math
        .min(1.2, math.min(size.x, size.y) * 0.15)
        .clamp(0.5, 1.2);
    final halfBorder = borderW * 0.5;
    if (size.x > borderW + 0.5 && size.y > borderW + 0.5) {
      canvas.saveContext();
      canvas.setGraphicState(
        PdfGraphicState(strokeOpacity: isDarkSurface ? 0.78 : 0.65),
      );
      canvas.setStrokeColor(accentColor);
      canvas.setLineWidth(borderW);
      final innerR = math.max(0.25, radius - halfBorder);
      canvas.drawRRect(
        halfBorder,
        halfBorder,
        size.x - borderW,
        size.y - borderW,
        innerR,
        innerR,
      );
      canvas.strokePath();
      canvas.restoreContext();
    }

    // Clip interior icon and text strictly within the pill bounds.
    canvas.drawRRect(0.0, 0.0, size.x, size.y, radius, radius);
    canvas.clipPath();

    final padX = math.min(8.0, size.x * 0.12);
    var textLeft = padX;

    // 3. Vector link-jump arrow accent badge on the left when space permits.
    if (size.x >= 18.0 && size.y >= 10.0) {
      final iconR = math.min(8.5, math.min(size.y * 0.30, size.x * 0.22));
      final iconCx = padX + iconR;
      final iconCy = size.y * 0.5;

      canvas.saveContext();
      canvas.setGraphicState(
        PdfGraphicState(fillOpacity: isDarkSurface ? 0.30 : 0.18),
      );
      canvas.setFillColor(accentColor);
      canvas.drawRRect(
        iconCx - iconR,
        iconCy - iconR,
        iconR * 2.0,
        iconR * 2.0,
        iconR,
        iconR,
      );
      canvas.fillPath();
      canvas.restoreContext();

      // North-east jump arrow (PDF +Y points upward).
      final d = iconR * 0.42;
      canvas.saveContext();
      canvas.setStrokeColor(fgColor);
      canvas.setLineWidth(math.max(0.75, iconR * 0.18));
      canvas.setLineCap(PdfLineCap.round);
      canvas.setLineJoin(PdfLineJoin.round);
      canvas.moveTo(iconCx - d, iconCy - d);
      canvas.lineTo(iconCx + d, iconCy + d);
      canvas.moveTo(iconCx - d * 0.1, iconCy + d);
      canvas.lineTo(iconCx + d, iconCy + d);
      canvas.lineTo(iconCx + d, iconCy - d * 0.1);
      canvas.strokePath();
      canvas.restoreContext();

      textLeft = iconCx + iconR + math.min(6.0, size.x * 0.06);
    }

    // 4. Sanitized primary label (+ optional subtle cross-notebook subtitle).
    final availW = size.x - textLeft - padX;
    if (labelFont != null && availW >= 6.0 && size.y >= 8.0) {
      final rawLabel = formatInternalLinkPdfLabel(
        link,
        pageLabelBuilder: pageLabelBuilder,
      );
      var cleanLabel = PdfLatexRenderer.sanitizeWinAnsi(rawLabel).trim();
      if (cleanLabel.isEmpty) {
        final pageIdx = link.targetPageIndex;
        cleanLabel = (pageIdx != null && pageIdx >= 0)
            ? (pageLabelBuilder?.call(pageIdx + 1) ?? 'p. ${pageIdx + 1}')
            : 'Link';
      }

      final rawSubtitle = formatInternalLinkPdfSubtitle(
        link,
        pageLabelBuilder: pageLabelBuilder,
      );
      final cleanSubtitle = rawSubtitle == null
          ? ''
          : PdfLatexRenderer.sanitizeWinAnsi(rawSubtitle).trim();
      final showSubtitle =
          cleanSubtitle.isNotEmpty && size.y >= 34.0 && availW >= 24.0;

      if (showSubtitle) {
        final primarySize = math.min(11.0, math.max(7.0, size.y * 0.27));
        final subSize = math.min(8.5, math.max(6.0, primarySize * 0.78));
        final fittedPrimary = _truncateToWidth(
          cleanLabel,
          font: labelFont,
          fontSize: primarySize,
          maxWidth: availW,
        );
        final activeSubFont = subtitleFont ?? labelFont;
        final fittedSub = _truncateToWidth(
          cleanSubtitle,
          font: activeSubFont,
          fontSize: subSize,
          maxWidth: availW,
        );

        if (fittedPrimary.isNotEmpty) {
          final pMetrics = labelFont.stringMetrics(fittedPrimary) * primarySize;
          final sMetrics =
              activeSubFont.stringMetrics(fittedSub.isEmpty ? 'A' : fittedSub) *
              subSize;
          const lineGap = 1.5;
          final pHeight = math.max(primarySize * 0.72, pMetrics.ascent);
          final sHeight = math.max(subSize * 0.72, sMetrics.ascent);
          final blockH = pHeight + lineGap + sHeight;
          final blockBottom = (size.y - blockH) * 0.5;
          final subY = blockBottom - sMetrics.descent * 0.3;
          final primaryY = blockBottom + sHeight + lineGap;

          canvas.setFillColor(fgColor);
          canvas.drawString(
            labelFont,
            primarySize,
            fittedPrimary,
            textLeft,
            primaryY,
          );

          if (fittedSub.isNotEmpty) {
            canvas.saveContext();
            canvas.setGraphicState(const PdfGraphicState(fillOpacity: 0.74));
            canvas.setFillColor(fgColor);
            canvas.drawString(
              activeSubFont,
              subSize,
              fittedSub,
              textLeft,
              subY,
            );
            canvas.restoreContext();
          }
        }
      } else {
        final fontSize = math.min(11.5, math.max(6.5, size.y * 0.38));
        final fitted = _truncateToWidth(
          cleanLabel,
          font: labelFont,
          fontSize: fontSize,
          maxWidth: availW,
        );
        if (fitted.isNotEmpty) {
          final metrics = labelFont.stringMetrics(fitted) * fontSize;
          final textY = (size.y - (metrics.ascent + metrics.descent)) * 0.5;
          canvas.setFillColor(fgColor);
          canvas.drawString(labelFont, fontSize, fitted, textLeft, textY);
        }
      }
    }

    canvas.restoreContext();
  }

  static PdfColor _resolveLinkForegroundColor(
    int colorArgb, {
    required bool isDarkSurface,
  }) {
    final rgb = colorArgb & 0x00FFFFFF;
    final r = ((rgb >> 16) & 0xFF) / 255.0;
    final g = ((rgb >> 8) & 0xFF) / 255.0;
    final b = (rgb & 0xFF) / 255.0;
    final luminance = 0.299 * r + 0.587 * g + 0.114 * b;
    if (isDarkSurface) {
      final mix = luminance < 0.55 ? 0.58 : 0.25;
      return PdfColor(
        r + (0.97 - r) * mix,
        g + (0.98 - g) * mix,
        b + (0.99 - b) * mix,
      );
    }
    if (luminance > 0.72) {
      return PdfColor(r * 0.45, g * 0.45, b * 0.45);
    }
    return PdfColor(r, g, b);
  }

  static String _truncateToWidth(
    String text, {
    required PdfFont font,
    required double fontSize,
    required double maxWidth,
  }) {
    if (text.isEmpty || maxWidth <= 0.0 || !maxWidth.isFinite) return '';
    if (font.stringMetrics(text).width * fontSize <= maxWidth) return text;
    const ellipsis = '...';
    final ellipsisW = font.stringMetrics(ellipsis).width * fontSize;
    if (ellipsisW >= maxWidth) return '';
    var lo = 0;
    var hi = text.length;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      final candidate = '${text.substring(0, mid)}$ellipsis';
      if (font.stringMetrics(candidate).width * fontSize <= maxWidth) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    if (lo <= 0) return '';
    return '${text.substring(0, lo).trimRight()}$ellipsis';
  }

  /// Builds the positioned `package:pdf` widget for a non-shape [PageObject],
  /// honoring universal [PageObject.rotationRadians], or `null` if [obj] is
  /// drawn on the vector canvas pass or has no renderable content.
  static pw.Widget? buildPositionedObjectWidget(
    PageObject obj, {
    required Map<String, pw.MemoryImage> pdfImages,
    required PdfFont? eqRomanFont,
    required PdfFont? eqItalicFont,
    PdfFont? eqMathFont,
    required PdfFont? tapeLabelFont,
    PdfFont? linkLabelFont,
    PdfFont? linkSubtitleFont,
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
            child: pw.Image(pdfImages[obj.id]!, fit: pw.BoxFit.cover),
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
                  fontWeight: obj.isBold
                      ? pw.FontWeight.bold
                      : pw.FontWeight.normal,
                  fontStyle: obj.isItalic
                      ? pw.FontStyle.italic
                      : pw.FontStyle.normal,
                  color: PdfColor.fromInt(
                    obj.resolvedColorArgb(isDarkBackground: isDarkSurface),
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
                mathFont: eqMathFont,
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

    if (obj is InternalLinkPageObject) {
      if (!obj.x.isFinite ||
          !obj.y.isFinite ||
          !obj.width.isFinite ||
          !obj.height.isFinite ||
          obj.width <= 0.0 ||
          obj.height <= 0.0) {
        return null;
      }
      return pw.Positioned(
        left: obj.x,
        top: obj.y,
        child: maybeRotateWidget(
          obj.rotationRadians,
          pw.CustomPaint(
            size: PdfPoint(obj.width, obj.height),
            painter: (PdfGraphics canvas, PdfPoint size) {
              paintInternalLinkObject(
                canvas,
                obj,
                size: size,
                labelFont: linkLabelFont,
                subtitleFont: linkSubtitleFont,
                isDarkSurface: isDarkSurface,
              );
            },
          ),
        ),
      );
    }

    return null;
  }
}
