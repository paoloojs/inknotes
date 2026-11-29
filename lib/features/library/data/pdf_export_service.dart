import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../../../core/ink_engine/ink_engine.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../editor/domain/page_model.dart';
import '../../editor/domain/page_objects.dart';
import '../../editor/rendering/shape_geometry.dart';
import '../domain/page_record.dart';
import 'library_repository.dart';

/// User-configurable options for vector PDF export.
final class PdfExportOptions {
  const PdfExportOptions({
    this.includeTemplate = true,
    this.includeBackgroundColor = true,
  });

  /// When true, draws vector ruling (lines, grid, dots, hexagonal) into the
  /// exported PDF. When false, exports only the strokes (and PDF backing).
  final bool includeTemplate;

  /// When true, fills vector pages with their [PageBackground] color (white,
  /// cream, or dark). When false, keeps a clean white printable sheet.
  final bool includeBackgroundColor;
}

/// Snapshot of one page prepared for vector PDF export (usable from either an
/// open [EditorPageSession] or persisted storage).
final class ExportablePageData {
  const ExportablePageData({
    required this.widthPt,
    required this.heightPt,
    required this.style,
    required this.strokes,
    this.objects = const <PageObject>[],
    this.imageBytesByObjectId = const <String, Uint8List>{},
    this.rotationQuarterTurns = 0,
    this.pdfDocument,
    this.pdfPageNumber,
  });

  factory ExportablePageData.fromSession(
    EditorPageSession session, {
    Map<String, Uint8List> imageBytesByObjectId = const <String, Uint8List>{},
  }) =>
      ExportablePageData(
        widthPt: session.width,
        heightPt: session.height,
        style: session.style,
        strokes: session.canvasController.document.strokes,
        objects: List<PageObject>.unmodifiable(session.objects),
        imageBytesByObjectId: imageBytesByObjectId,
        rotationQuarterTurns: session.rotationQuarterTurns,
        pdfDocument: session.pdfDocument,
        pdfPageNumber: session.pdfPageNumber,
      );

  /// Loads raw image bytes for every [ImagePageObject] in [objects] using
  /// [resolveImageFile] so vector PDF exports from both the Editor and the
  /// Library embed images identically.
  static Future<Map<String, Uint8List>> loadImageBytes({
    required Iterable<PageObject> objects,
    required Future<File?> Function(ImagePageObject img) resolveImageFile,
  }) async {
    final imageBytes = <String, Uint8List>{};
    for (final obj in objects) {
      if (obj is ImagePageObject) {
        final file = await resolveImageFile(obj);
        if (file != null && await file.exists()) {
          imageBytes[obj.id] = await file.readAsBytes();
        }
      }
    }
    return imageBytes;
  }

  /// Shared helper to build an [ExportablePageData] from an open
  /// [EditorPageSession], resolving all embedded [ImagePageObject] assets.
  static Future<ExportablePageData> fromSessionWithImages(
    EditorPageSession session, {
    required Future<File?> Function(ImagePageObject img) resolveImageFile,
  }) async {
    final imageBytes = await loadImageBytes(
      objects: session.objects,
      resolveImageFile: resolveImageFile,
    );
    return ExportablePageData.fromSession(
      session,
      imageBytesByObjectId: imageBytes,
    );
  }

  /// Shared helper to build an [ExportablePageData] from persisted storage
  /// (binary `.ink` strokes, `.json` sidecar objects/rotation, and image
  /// assets) so exporting from the Library matches exporting from the Editor.
  static Future<ExportablePageData> fromPersistedPage({
    required PageRecord page,
    required LibraryRepository repository,
    pdfrx.PdfDocument? pdfDocument,
  }) async {
    final strokes = await repository.loadPageInk(page);
    final sidecar = await repository.loadPageSidecar(
      notebookId: page.notebookId,
      pageId: page.id,
    );
    final imageBytes = await loadImageBytes(
      objects: sidecar.objects,
      resolveImageFile: repository.storage.resolveImageFile,
    );
    return ExportablePageData(
      widthPt: page.widthPt,
      heightPt: page.heightPt,
      style: page.style,
      strokes: strokes,
      objects: List<PageObject>.unmodifiable(sidecar.objects),
      imageBytesByObjectId: imageBytes,
      rotationQuarterTurns: sidecar.rotationQuarterTurns,
      pdfDocument: page.hasPdfPage ? pdfDocument : null,
      pdfPageNumber: page.pdfPageNumber,
    );
  }

  final double widthPt;
  final double heightPt;
  final PageStyle style;
  final List<Stroke> strokes;
  final List<PageObject> objects;
  final Map<String, Uint8List> imageBytesByObjectId;
  final int rotationQuarterTurns;
  final pdfrx.PdfDocument? pdfDocument;
  final int? pdfPageNumber;

  bool get hasPdf => pdfDocument != null && pdfPageNumber != null;
}

/// Pure-Dart vector PDF exporter (`package:pdf`) supporting smooth Bézier
/// strokes, dashed/dotted styles, adaptive colors, optional vector paper
/// templates, and annotated PDF background pages.
final class PdfExportService {
  const PdfExportService();

  /// Generates the exported PDF bytes in memory.
  Future<Uint8List> buildPdfBytes({
    required String title,
    required List<ExportablePageData> pages,
    PdfExportOptions options = const PdfExportOptions(),
  }) async {
    final doc = pw.Document(
      title: title,
      creator: 'InkNotes',
    );

    for (final page in pages) {
      pw.MemoryImage? pdfBackdrop;
      if (page.hasPdf) {
        pdfBackdrop = await _renderPdfBackdrop(
          page.pdfDocument!,
          page.pdfPageNumber!,
          page.widthPt,
          page.heightPt,
        );
      }

      final pageFormat = PdfPageFormat(
        page.widthPt,
        page.heightPt,
        marginAll: 0,
      );

      final isDarkSurface =
          !page.hasPdf && options.includeBackgroundColor && page.style.isDark;

      final sortedObjects = List<PageObject>.of(page.objects)
        ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

      final pdfImages = <String, pw.MemoryImage>{};
      for (final obj in sortedObjects) {
        if (obj is ImagePageObject) {
          final bytes = page.imageBytesByObjectId[obj.id];
          if (bytes != null && bytes.isNotEmpty) {
            pdfImages[obj.id] = pw.MemoryImage(bytes);
          }
        }
      }

      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: pw.EdgeInsets.zero,
          build: (context) {
            final quarterTurns = ((page.rotationQuarterTurns % 4) + 4) % 4;
            if (quarterTurns != 0) {
              context.page.rotate = PdfPageRotation.values[quarterTurns];
            }
            return pw.Stack(
              children: [
                if (pdfBackdrop != null)
                  pw.Positioned.fill(
                    child: pw.Image(
                      pdfBackdrop,
                      fit: pw.BoxFit.fill,
                    ),
                  ),
                pw.Positioned.fill(
                  child: pw.CustomPaint(
                    size: PdfPoint(page.widthPt, page.heightPt),
                    painter: (PdfGraphics canvas, PdfPoint size) {
                      final h = size.y;

                      // 1. Optional background color fill (non-PDF pages).
                      if (!page.hasPdf && options.includeBackgroundColor) {
                        canvas.saveContext();
                        canvas.setFillColor(
                          PdfColor.fromInt(page.style.backgroundColorArgb),
                        );
                        canvas.drawRect(0, 0, size.x, size.y);
                        canvas.fillPath();
                        canvas.restoreContext();
                      }

                      // 2. Optional crisp vector paper template.
                      if (options.includeTemplate &&
                          page.style.template != PaperTemplate.blank) {
                        _paintVectorTemplate(
                          canvas,
                          width: size.x,
                          height: h,
                          style: page.style,
                          isDarkSurface: isDarkSurface,
                        );
                      }

                      // 3. Pass 1: Translucent highlighters underneath pen ink.
                      for (final stroke in page.strokes) {
                        if (!stroke.style.isHighlighter) continue;
                        _paintVectorStroke(
                          canvas,
                          stroke,
                          pageHeight: h,
                          isDarkBackground: isDarkSurface,
                        );
                      }

                      // 4. Pass 2: Crisp vector pen strokes on top.
                      for (final stroke in page.strokes) {
                        if (stroke.style.isHighlighter) continue;
                        _paintVectorStroke(
                          canvas,
                          stroke,
                          pageHeight: h,
                          isDarkBackground: isDarkSurface,
                        );
                      }

                      // 5. Preset vector shapes.
                      for (final obj in sortedObjects) {
                        if (obj is ShapePageObject) {
                          _paintShapeObject(
                            canvas,
                            obj,
                            pageHeight: h,
                            isDarkSurface: isDarkSurface,
                          );
                        }
                      }
                    },
                  ),
                ),

                // 6. Persisted images, sticky notes, and text boxes (all
                //    honoring universal [PageObject.rotationRadians]).
                for (final obj in sortedObjects)
                  if (obj is ImagePageObject && pdfImages.containsKey(obj.id))
                    pw.Positioned(
                      left: obj.x,
                      top: obj.y,
                      child: _maybeRotateWidget(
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
                    )
                  else if (obj is StickyNotePageObject)
                    pw.Positioned(
                      left: obj.x,
                      top: obj.y,
                      child: _maybeRotateWidget(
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
                    )
                  else if (obj is TextPageObject && obj.text.isNotEmpty)
                    pw.Positioned(
                      left: obj.x,
                      top: obj.y,
                      child: _maybeRotateWidget(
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
                                  obj.resolvedColorArgb(
                                    isDarkBackground: isDarkSurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }

  /// Wraps [child] in a centered PDF rotation matching Flutter's clockwise
  /// [rotationRadians] convention (PDF's +Y axis points upward, so clockwise
  /// screen rotation is `-rotationRadians`).
  static pw.Widget _maybeRotateWidget(double rotationRadians, pw.Widget child) {
    if (rotationRadians.abs() <= 1e-6) return child;
    return pw.Transform.rotate(
      angle: -rotationRadians,
      alignment: pw.Alignment.center,
      child: child,
    );
  }

  /// Writes the exported PDF atomically to [destinationPath].
  Future<File> exportToFile({
    required String title,
    required List<ExportablePageData> pages,
    required String destinationPath,
    PdfExportOptions options = const PdfExportOptions(),
  }) async {
    final bytes = await buildPdfBytes(
      title: title,
      pages: pages,
      options: options,
    );
    final file = File(destinationPath);
    final tmp = File('$destinationPath.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    return tmp.rename(file.path);
  }

  Future<pw.MemoryImage?> _renderPdfBackdrop(
    pdfrx.PdfDocument pdfDoc,
    int pageNumber,
    double widthPt,
    double heightPt,
  ) async {
    final idx = pageNumber - 1;
    if (idx < 0 || idx >= pdfDoc.pages.length) return null;
    final pdfPage = pdfDoc.pages[idx];
    final targetW = (widthPt * 2.0).round().clamp(1, 2400);
    final targetH = (heightPt * 2.0).round().clamp(1, 3400);

    final rendered = await pdfPage.render(
      width: targetW,
      height: targetH,
      fullWidth: targetW.toDouble(),
      fullHeight: targetH.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (rendered == null) return null;
    try {
      final uiImage = await rendered.createImage();
      try {
        final byteData =
            await uiImage.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) return null;
        return pw.MemoryImage(byteData.buffer.asUint8List());
      } finally {
        uiImage.dispose();
      }
    } finally {
      rendered.dispose();
    }
  }

  static void _paintVectorTemplate(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageStyle style,
    required bool isDarkSurface,
  }) {
    final lineColor = isDarkSurface
        ? const PdfColor.fromInt(0xFF475569)
        : const PdfColor.fromInt(0xFFCBD5E1);
    final lineAlpha = isDarkSurface ? 0.55 : 0.85;
    final dotColor = isDarkSurface
        ? const PdfColor.fromInt(0xFF64748B)
        : const PdfColor.fromInt(0xFF94A3B8);
    final dotAlpha = isDarkSurface ? 0.72 : 0.65;

    double pdfY(double y) => height - y;

    switch (style.template) {
      case PaperTemplate.blank:
        return;

      case PaperTemplate.dotted:
        const spacing = 22.0;
        const margin = 28.0;
        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(fillOpacity: dotAlpha));
        canvas.setFillColor(dotColor);
        for (var y = margin; y <= height - margin; y += spacing) {
          for (var x = margin; x <= width - margin; x += spacing) {
            canvas.drawEllipse(x, pdfY(y), 1.0, 1.0);
          }
        }
        canvas.fillPath();
        canvas.restoreContext();

      case PaperTemplate.lined:
      case PaperTemplate.linedWide:
        final spacing = style.template == PaperTemplate.linedWide ? 32.0 : 24.0;
        const topMargin = 56.0;
        const sideMargin = 24.0;
        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
        canvas.setStrokeColor(lineColor);
        canvas.setLineWidth(0.75);
        for (var y = topMargin; y <= height - 28.0; y += spacing) {
          final py = pdfY(y);
          canvas.moveTo(sideMargin, py);
          canvas.lineTo(width - sideMargin, py);
        }
        canvas.strokePath();

        // Soft vertical margin guide.
        canvas.setGraphicState(
          PdfGraphicState(strokeOpacity: isDarkSurface ? 0.30 : 0.42),
        );
        canvas.setStrokeColor(const PdfColor.fromInt(0xFFF87171));
        canvas.setLineWidth(0.85);
        canvas.moveTo(64.0, 0);
        canvas.lineTo(64.0, height);
        canvas.strokePath();
        canvas.restoreContext();

      case PaperTemplate.grid:
      case PaperTemplate.gridSmall:
        final spacing = style.template == PaperTemplate.gridSmall ? 14.0 : 20.0;
        const margin = 20.0;
        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
        canvas.setStrokeColor(lineColor);
        canvas.setLineWidth(0.65);
        for (var x = margin; x <= width - margin; x += spacing) {
          canvas.moveTo(x, pdfY(margin));
          canvas.lineTo(x, pdfY(height - margin));
        }
        for (var y = margin; y <= height - margin; y += spacing) {
          final py = pdfY(y);
          canvas.moveTo(margin, py);
          canvas.lineTo(width - margin, py);
        }
        canvas.strokePath();
        canvas.restoreContext();

      case PaperTemplate.hexagonal:
        const radius = 16.0;
        const margin = 22.0;
        final hexWidth = math.sqrt(3) * radius;
        final vertStep = radius * 1.5;

        canvas.saveContext();
        canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
        canvas.setStrokeColor(lineColor);
        canvas.setLineWidth(0.65);

        var row = 0;
        for (var cy = margin + radius;
            cy <= height - margin - radius;
            cy += vertStep) {
          final xOffset = row.isOdd ? hexWidth * 0.5 : 0.0;
          for (var cx = margin + radius + xOffset;
              cx <= width - margin - radius;
              cx += hexWidth) {
            for (var i = 0; i < 6; i++) {
              final angle = (math.pi / 180.0) * (60 * i - 30);
              final vx = cx + radius * math.cos(angle);
              final vy = pdfY(cy + radius * math.sin(angle));
              if (i == 0) {
                canvas.moveTo(vx, vy);
              } else {
                canvas.lineTo(vx, vy);
              }
            }
            canvas.closePath();
          }
          row++;
        }
        canvas.strokePath();
        canvas.restoreContext();
    }
  }

  static void _paintVectorStroke(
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

    // Highlighters & patterned strokes (dashed/dotted) draw along smooth centerline.
    if (style.isHighlighter ||
        (style.lineType != StrokeLineType.solid && !outline.isDot)) {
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

      if (!style.isHighlighter) {
        if (style.lineType == StrokeLineType.dashed) {
          final dash = (style.baseWidth * 3.0).clamp(4.0, 28.0);
          final gap = (style.baseWidth * 2.2).clamp(3.5, 22.0);
          canvas.setLineDashPattern(<num>[dash, gap]);
        } else if (style.lineType == StrokeLineType.dotted) {
          final gap = (style.baseWidth * 2.2).clamp(4.0, 22.0);
          canvas.setLineDashPattern(<num>[0.1, gap]);
        }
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
      final isClosed = pts.length >= 4 &&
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

  static void _paintShapeObject(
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

    final spec = ShapeGeometry.build(
      kind: obj.shapeKind,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      strokeWidth: obj.strokeWidth,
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
}
