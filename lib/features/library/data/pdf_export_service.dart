import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../../../core/ink_engine/ink_engine.dart';
import '../../editor/domain/editor_tool_state.dart';
import '../../editor/domain/latex_engine.dart';
import '../../editor/domain/page_model.dart';
import '../../editor/domain/page_objects.dart';
import '../../editor/rendering/latex_painter.dart';
import '../../editor/rendering/paper_template_painter.dart';
import '../../editor/rendering/shape_geometry.dart';
import '../../editor/rendering/shape_object_painter.dart';
import '../../editor/rendering/stroke_renderer.dart';
import '../domain/page_record.dart';
import 'library_repository.dart';

/// Page subset selector for PDF export.
enum PdfPageRangeMode {
  all,
  current,
  bookmarked,
  custom,
}

/// Export handling mode for active-recall [TapePageObject] strips.
enum PdfStudyTapeMode {
  currentState,
  forceHidden,
  forceRevealed,
  exclude,
}

/// Result of parsing a user-entered 1-based custom page range specification
/// (e.g. `"1-3, 5, 8-10"`) into sorted, deduplicated 0-based page indices.
final class PdfPageRangeParseResult {
  const PdfPageRangeParseResult({
    required this.pageIndices,
    this.errorMessage,
  });

  final List<int> pageIndices;
  final String? errorMessage;

  bool get isValid => errorMessage == null && pageIndices.isNotEmpty;
}

/// Deterministic parser & resolver for PDF export page range selections.
abstract final class PdfPageRangeParser {
  static final RegExp _digitsOnly = RegExp(r'^\d+$');

  /// Parses a 1-based custom page range string such as `"1-3, 5, 2"` against
  /// [pageCount] and returns sorted, deduplicated 0-based page indices.
  static PdfPageRangeParseResult parseCustom(
    String input, {
    required int pageCount,
  }) {
    if (pageCount <= 0) {
      return const PdfPageRangeParseResult(
        pageIndices: <int>[],
        errorMessage: 'No pages available',
      );
    }

    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return const PdfPageRangeParseResult(
        pageIndices: <int>[],
        errorMessage: 'Empty page range',
      );
    }

    final indices = <int>{};
    final tokens = trimmed.split(',');
    for (final rawToken in tokens) {
      final token = rawToken.trim();
      if (token.isEmpty) {
        return const PdfPageRangeParseResult(
          pageIndices: <int>[],
          errorMessage: 'Empty range token',
        );
      }

      if (token.contains('-')) {
        final parts = token.split('-');
        if (parts.length != 2) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Invalid range: $token',
          );
        }
        final startStr = parts[0].trim();
        final endStr = parts[1].trim();
        if (!_digitsOnly.hasMatch(startStr) || !_digitsOnly.hasMatch(endStr)) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Non-numeric range: $token',
          );
        }
        final start = int.tryParse(startStr);
        final end = int.tryParse(endStr);
        if (start == null ||
            end == null ||
            start <= 0 ||
            end <= 0 ||
            start > end ||
            end > pageCount) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Out-of-bounds or reversed range: $token',
          );
        }
        for (var p = start; p <= end; p++) {
          indices.add(p - 1);
        }
      } else {
        if (!_digitsOnly.hasMatch(token)) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Invalid page number: $token',
          );
        }
        final pageNum = int.tryParse(token);
        if (pageNum == null || pageNum <= 0 || pageNum > pageCount) {
          return PdfPageRangeParseResult(
            pageIndices: const <int>[],
            errorMessage: 'Out-of-bounds page number: $token',
          );
        }
        indices.add(pageNum - 1);
      }
    }

    if (indices.isEmpty) {
      return const PdfPageRangeParseResult(
        pageIndices: <int>[],
        errorMessage: 'No pages selected',
      );
    }

    final sorted = indices.toList()..sort();
    return PdfPageRangeParseResult(
      pageIndices: List<int>.unmodifiable(sorted),
    );
  }

  /// Resolves the ordered, deduplicated 0-based page indices selected by
  /// [options] for a document of [pageCount] pages.
  static List<int> resolvePageIndices({
    required PdfExportOptions options,
    required int pageCount,
    int currentPageIndex = 0,
    Set<int> bookmarkedPageIndices = const <int>{},
  }) {
    if (pageCount <= 0) return const <int>[];
    switch (options.pageRangeMode) {
      case PdfPageRangeMode.all:
        return List<int>.generate(pageCount, (i) => i, growable: false);
      case PdfPageRangeMode.current:
        return <int>[currentPageIndex.clamp(0, pageCount - 1)];
      case PdfPageRangeMode.bookmarked:
        final valid = <int>[
          for (final idx in bookmarkedPageIndices)
            if (idx >= 0 && idx < pageCount) idx,
        ]..sort();
        return List<int>.unmodifiable(valid);
      case PdfPageRangeMode.custom:
        return parseCustom(options.customPageRange, pageCount: pageCount)
            .pageIndices;
    }
  }
}

/// User-configurable options for vector & rasterized PDF export.
final class PdfExportOptions {
  const PdfExportOptions({
    this.includeTemplate = true,
    this.includeBackgroundColor = true,
    this.pageRangeMode = PdfPageRangeMode.all,
    this.customPageRange = '',
    this.studyTapeMode = PdfStudyTapeMode.currentState,
    this.whiteboardMultiPageTiling = false,
    this.whiteboardTileFormat = PdfPageFormat.a4,
    this.whiteboardTileOverlapPt = 18.0,
    this.rasterizePages = false,
    this.rasterDpi = 150.0,
  });

  /// When true, draws vector ruling (lines, grid, dots, hexagonal) into the
  /// exported PDF. When false, exports only the strokes (and PDF backing).
  final bool includeTemplate;

  /// When true, fills vector pages with their [PageBackground] color (white,
  /// cream, or dark). When false, keeps a clean white printable sheet.
  final bool includeBackgroundColor;

  /// Which pages of the notebook to include in the export.
  final PdfPageRangeMode pageRangeMode;

  /// User-supplied 1-based page range string when [pageRangeMode] is
  /// [PdfPageRangeMode.custom].
  final String customPageRange;

  /// How active-recall [TapePageObject] strips should be rendered on export.
  final PdfStudyTapeMode studyTapeMode;

  /// When true, large infinite whiteboards are split across multiple printable
  /// [whiteboardTileFormat] tiles with content-aware empty tile skipping.
  final bool whiteboardMultiPageTiling;

  /// Target page size for each tile when [whiteboardMultiPageTiling] is true.
  final PdfPageFormat whiteboardTileFormat;

  /// Overlap in PostScript points between adjacent whiteboard tiles so content
  /// near a tile edge remains legible when printed.
  final double whiteboardTileOverlapPt;

  /// When true, flattens each page into a high-resolution PNG raster embedded
  /// in the PDF for maximum print/viewer compatibility.
  final bool rasterizePages;

  /// Target resolution in DPI when [rasterizePages] is true (capped to a safe
  /// 2400px maximum dimension).
  final double rasterDpi;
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
    this.isWhiteboard = false,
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
        isWhiteboard: session.isWhiteboard,
      );

  /// Computes the tight axis-aligned bounding box of all non-empty [strokes]
  /// and [objects] (supporting arbitrary negative and positive coordinates),
  /// or `null` if there is no content.
  static Rect2D? computeContentBounds({
    required Iterable<Stroke> strokes,
    required Iterable<PageObject> objects,
  }) {
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var hasAny = false;

    void include(Rect2D r) {
      hasAny = true;
      if (r.left < minX) minX = r.left;
      if (r.top < minY) minY = r.top;
      if (r.right > maxX) maxX = r.right;
      if (r.bottom > maxY) maxY = r.bottom;
    }

    for (final s in strokes) {
      if (s.isEmpty) continue;
      include(s.bounds);
    }
    for (final o in objects) {
      include(o.rotatedBounds);
    }
    if (!hasAny) return null;
    return Rect2D(minX, minY, maxX, maxY);
  }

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
    bool isWhiteboard = false,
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
      isWhiteboard: isWhiteboard,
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
  final bool isWhiteboard;

  bool get hasPdf => pdfDocument != null && pdfPageNumber != null;
}

/// Pure-Dart vector PDF exporter (`package:pdf`) supporting smooth Bézier
/// strokes, dashed/dotted styles, adaptive colors, optional vector paper
/// templates, and annotated PDF background pages.
final class PdfExportService {
  const PdfExportService();

  /// Margin in PostScript points added around whiteboard content bounds on export.
  static const double whiteboardExportMarginPt = 36.0;

  /// Normalizes an unbounded whiteboard [page] into a tight bounding-box PDF
  /// page with [marginPt] padding on each side, translating all strokes and
  /// objects from arbitrary negative/positive coordinates into positive PDF space.
  static ExportablePageData prepareWhiteboardPageForExport(
    ExportablePageData page, {
    double marginPt = whiteboardExportMarginPt,
  }) {
    final bounds = ExportablePageData.computeContentBounds(
      strokes: page.strokes,
      objects: page.objects,
    );
    if (bounds == null) {
      return ExportablePageData(
        widthPt: 595.0,
        heightPt: 842.0,
        style: page.style,
        strokes: const <Stroke>[],
        objects: const <PageObject>[],
        imageBytesByObjectId: page.imageBytesByObjectId,
        rotationQuarterTurns: 0,
        isWhiteboard: true,
      );
    }

    final exportW = math.max(120.0, bounds.width + marginPt * 2);
    final exportH = math.max(120.0, bounds.height + marginPt * 2);
    final tx = -bounds.left + marginPt;
    final ty = -bounds.top + marginPt;
    final shift = Transform2D.translation(tx, ty);

    final shiftedStrokes = <Stroke>[
      for (final s in page.strokes) s.transformed(shift),
    ];
    final shiftedObjects = <PageObject>[
      for (final o in page.objects) o.copyWithRect(x: o.x + tx, y: o.y + ty),
    ];

    return ExportablePageData(
      widthPt: exportW,
      heightPt: exportH,
      style: page.style,
      strokes: List<Stroke>.unmodifiable(shiftedStrokes),
      objects: List<PageObject>.unmodifiable(shiftedObjects),
      imageBytesByObjectId: page.imageBytesByObjectId,
      rotationQuarterTurns: 0,
      isWhiteboard: true,
    );
  }

  /// Splits an unbounded whiteboard [page] into content-aware printable tiles
  /// of size [tileFormat] with [overlapPt] edge overlap, skipping completely
  /// empty tiles. If the padded whiteboard fits within a single tile, falls
  /// back to [prepareWhiteboardPageForExport].
  static List<ExportablePageData> tileWhiteboardPageForExport(
    ExportablePageData page, {
    PdfPageFormat tileFormat = PdfPageFormat.a4,
    double overlapPt = 18.0,
    double marginPt = whiteboardExportMarginPt,
  }) {
    final bounds = ExportablePageData.computeContentBounds(
      strokes: page.strokes,
      objects: page.objects,
    );
    if (bounds == null) {
      return <ExportablePageData>[
        ExportablePageData(
          widthPt: tileFormat.width,
          heightPt: tileFormat.height,
          style: page.style,
          strokes: const <Stroke>[],
          objects: const <PageObject>[],
          imageBytesByObjectId: page.imageBytesByObjectId,
          rotationQuarterTurns: 0,
          isWhiteboard: false,
        ),
      ];
    }

    final originX = bounds.left - marginPt;
    final originY = bounds.top - marginPt;
    final paddedW = bounds.width + marginPt * 2.0;
    final paddedH = bounds.height + marginPt * 2.0;

    if (paddedW <= tileFormat.width && paddedH <= tileFormat.height) {
      return <ExportablePageData>[
        prepareWhiteboardPageForExport(page, marginPt: marginPt),
      ];
    }

    final clampedOverlap = overlapPt.clamp(
      0.0,
      math.min(tileFormat.width, tileFormat.height) * 0.4,
    );
    final stepX = math.max(100.0, tileFormat.width - clampedOverlap);
    final stepY = math.max(100.0, tileFormat.height - clampedOverlap);

    final cols = ((paddedW - clampedOverlap) / stepX).ceil().clamp(1, 50);
    final rows = ((paddedH - clampedOverlap) / stepY).ceil().clamp(1, 50);

    final tiles = <ExportablePageData>[];
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final tileLeft = originX + c * stepX;
        final tileTop = originY + r * stepY;
        final tileRect = Rect2D(
          tileLeft,
          tileTop,
          tileLeft + tileFormat.width,
          tileTop + tileFormat.height,
        );

        final intersectingStrokes = <Stroke>[
          for (final s in page.strokes)
            if (!s.isEmpty && s.bounds.overlaps(tileRect)) s,
        ];
        final intersectingObjects = <PageObject>[
          for (final o in page.objects)
            if (o.rotatedBounds.overlaps(tileRect)) o,
        ];

        // Content-aware skip: omit tiles with no strokes and no objects.
        if (intersectingStrokes.isEmpty && intersectingObjects.isEmpty) {
          continue;
        }

        final shift = Transform2D.translation(-tileLeft, -tileTop);
        final shiftedStrokes = <Stroke>[
          for (final s in intersectingStrokes) s.transformed(shift),
        ];
        final shiftedObjects = <PageObject>[
          for (final o in intersectingObjects)
            o.copyWithRect(x: o.x - tileLeft, y: o.y - tileTop),
        ];

        tiles.add(
          ExportablePageData(
            widthPt: tileFormat.width,
            heightPt: tileFormat.height,
            style: page.style,
            strokes: List<Stroke>.unmodifiable(shiftedStrokes),
            objects: List<PageObject>.unmodifiable(shiftedObjects),
            imageBytesByObjectId: page.imageBytesByObjectId,
            rotationQuarterTurns: 0,
            isWhiteboard: false,
          ),
        );
      }
    }

    if (tiles.isEmpty) {
      return <ExportablePageData>[
        prepareWhiteboardPageForExport(page, marginPt: marginPt),
      ];
    }
    return tiles;
  }

  /// Transforms [objects] according to [mode] for Study Tape export.
  static List<PageObject> _applyStudyTapeMode(
    List<PageObject> objects,
    PdfStudyTapeMode mode,
  ) {
    return switch (mode) {
      PdfStudyTapeMode.currentState => objects,
      PdfStudyTapeMode.exclude => objects
          .where((o) => o is! TapePageObject)
          .toList(growable: false),
      PdfStudyTapeMode.forceHidden => <PageObject>[
          for (final o in objects)
            o is TapePageObject ? o.copyWith(isRevealed: false) : o,
        ],
      PdfStudyTapeMode.forceRevealed => <PageObject>[
          for (final o in objects)
            o is TapePageObject ? o.copyWith(isRevealed: true) : o,
        ],
    };
  }

  /// Generates the exported PDF bytes in memory.
  ///
  /// Phase 1 (main isolate): resolves Flutter/`pdfrx`-dependent resources
  /// (PDF backdrop PNG bytes and optional Flutter-rasterized page PNG bytes)
  /// and snapshots all page data into a pure-Dart immutable DTO.
  ///
  /// Phase 2 (background isolate via [Isolate.run]): constructs the
  /// `package:pdf` document (including vector templates, Bézier ink strokes,
  /// STEM shapes, LaTeX equations, images, sticky notes, and whiteboard tiling)
  /// and executes `doc.save()` completely off the UI thread.
  Future<Uint8List> buildPdfBytes({
    required String title,
    required List<ExportablePageData> pages,
    PdfExportOptions options = const PdfExportOptions(),
  }) async {
    final preparedPages = <_PreparedPdfPageDto>[];

    for (final rawPage in pages) {
      if (options.rasterizePages) {
        final expandedPages = rawPage.isWhiteboard
            ? (options.whiteboardMultiPageTiling
                ? tileWhiteboardPageForExport(
                    rawPage,
                    tileFormat: options.whiteboardTileFormat,
                    overlapPt: options.whiteboardTileOverlapPt,
                  )
                : <ExportablePageData>[prepareWhiteboardPageForExport(rawPage)])
            : <ExportablePageData>[rawPage];

        for (final page in expandedPages) {
          ui.Image? pdfBackdropImage;
          Uint8List? pngBytes;
          try {
            if (page.hasPdf) {
              pdfBackdropImage = await _renderPdfBackdropUiImage(
                page.pdfDocument!,
                page.pdfPageNumber!,
                page.widthPt,
                page.heightPt,
                options.rasterDpi,
              );
            }
            pngBytes = await _renderRasterizedPagePng(
              page,
              options,
              pdfBackdropImage,
            );
          } finally {
            pdfBackdropImage?.dispose();
          }

          if (pngBytes != null) {
            preparedPages.add(
              _RasterizedPdfPageDto(
                widthPt: page.widthPt,
                heightPt: page.heightPt,
                rotationQuarterTurns: page.rotationQuarterTurns,
                pngBytes: pngBytes,
              ),
            );
            continue;
          }

          preparedPages.add(await _prepareVectorPageDto(page));
        }
        continue;
      }

      preparedPages.add(await _prepareVectorPageDto(rawPage));
    }

    final payload = _PdfBuildPayloadDto(
      title: title,
      includeTemplate: options.includeTemplate,
      includeBackgroundColor: options.includeBackgroundColor,
      studyTapeMode: options.studyTapeMode,
      whiteboardMultiPageTiling: options.whiteboardMultiPageTiling,
      whiteboardTileWidthPt: options.whiteboardTileFormat.width,
      whiteboardTileHeightPt: options.whiteboardTileFormat.height,
      whiteboardTileOverlapPt: options.whiteboardTileOverlapPt,
      pages: List<_PreparedPdfPageDto>.unmodifiable(preparedPages),
    );

    return _runBuildPdfBytesIsolate(payload);
  }

  /// Phase 1 helper: extracts any `pdfrx` backdrop into raw PNG bytes on the
  /// main isolate and snapshots immutable pure-Dart page data for isolate
  /// transfer (zero `ui.Image`, `pdfrx.PdfDocument`, or mutable collections).
  Future<_VectorPdfPageDto> _prepareVectorPageDto(
    ExportablePageData page,
  ) async {
    Uint8List? pdfBackdropPngBytes;
    if (!page.isWhiteboard && page.hasPdf) {
      pdfBackdropPngBytes = await _renderPdfBackdropPngBytes(
        page.pdfDocument!,
        page.pdfPageNumber!,
        page.widthPt,
        page.heightPt,
      );
    }

    return _VectorPdfPageDto(
      widthPt: page.widthPt,
      heightPt: page.heightPt,
      style: page.style,
      strokes: List<Stroke>.unmodifiable(page.strokes),
      objects: List<PageObject>.unmodifiable(page.objects),
      imageBytesByObjectId:
          Map<String, Uint8List>.unmodifiable(page.imageBytesByObjectId),
      rotationQuarterTurns: page.rotationQuarterTurns,
      hasPdf: page.hasPdf,
      pdfBackdropPngBytes: pdfBackdropPngBytes,
      isWhiteboard: page.isWhiteboard,
    );
  }

  static Future<Uint8List> _runBuildPdfBytesIsolate(
    _PdfBuildPayloadDto payload,
  ) =>
      Isolate.run(() => _buildPdfBytesIsolateEntry(payload));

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

  Future<ui.Image?> _renderPdfBackdropUiImage(
    pdfrx.PdfDocument pdfDoc,
    int pageNumber,
    double widthPt,
    double heightPt,
    double rasterDpi,
  ) async {
    final idx = pageNumber - 1;
    if (idx < 0 || idx >= pdfDoc.pages.length) return null;
    final pdfPage = pdfDoc.pages[idx];
    final rawScale = (rasterDpi / 72.0).clamp(1.0, 3.0);
    final maxDim = math.max(widthPt, heightPt);
    final scale = (maxDim * rawScale > 2400.0) ? (2400.0 / maxDim) : rawScale;
    final targetW = math.max(1, (widthPt * scale).round());
    final targetH = math.max(1, (heightPt * scale).round());

    final rendered = await pdfPage.render(
      width: targetW,
      height: targetH,
      fullWidth: targetW.toDouble(),
      fullHeight: targetH.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (rendered == null) return null;
    try {
      return await rendered.createImage();
    } finally {
      rendered.dispose();
    }
  }

  /// Flattens a single [page] (background, optional PDF backdrop, paper
  /// template, images, highlighters, pen strokes, vector shapes, text boxes,
  /// sticky notes, equations, and study tapes) into a PNG byte buffer.
  Future<Uint8List?> _renderRasterizedPagePng(
    ExportablePageData page,
    PdfExportOptions options,
    ui.Image? pdfBackdropImage,
  ) async {
    if (page.widthPt <= 0.0 || page.heightPt <= 0.0) return null;
    final rawScale = (options.rasterDpi / 72.0).clamp(1.0, 3.0);
    final maxDim = math.max(page.widthPt, page.heightPt);
    final scale = (maxDim * rawScale > 2400.0) ? (2400.0 / maxDim) : rawScale;
    final outW = math.max(1, (page.widthPt * scale).round());
    final outH = math.max(1, (page.heightPt * scale).round());

    final isDarkSurface =
        !page.hasPdf && options.includeBackgroundColor && page.style.isDark;
    final effectiveObjects =
        _applyStudyTapeMode(page.objects, options.studyTapeMode);
    final sortedObjects = List<PageObject>.of(effectiveObjects)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final decodedImages = <String, ui.Image>{};
    try {
      for (final obj in sortedObjects) {
        if (obj is! ImagePageObject) continue;
        final bytes = page.imageBytesByObjectId[obj.id];
        if (bytes == null || bytes.isEmpty) continue;
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          final frame = await codec.getNextFrame();
          decodedImages[obj.id] = frame.image;
        } finally {
          codec.dispose();
        }
      }

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      );
      canvas.scale(scale, scale);
      canvas.clipRect(Rect.fromLTWH(0, 0, page.widthPt, page.heightPt));

      final pageSize = Size(page.widthPt, page.heightPt);

      // 1-3. Paper background fill, optional PDF backdrop, and template.
      if (page.hasPdf) {
        canvas.drawRect(
          Rect.fromLTWH(0, 0, page.widthPt, page.heightPt),
          Paint()..color = Colors.white,
        );
        if (pdfBackdropImage != null) {
          canvas.drawImageRect(
            pdfBackdropImage,
            Rect.fromLTWH(
              0,
              0,
              pdfBackdropImage.width.toDouble(),
              pdfBackdropImage.height.toDouble(),
            ),
            Rect.fromLTWH(0, 0, page.widthPt, page.heightPt),
            Paint()..filterQuality = FilterQuality.high,
          );
        }
        if (options.includeTemplate &&
            page.style.template != PaperTemplate.blank) {
          PaperTemplatePainter(
            style: PageStyle(
              template: page.style.template,
              background: PageBackground.white,
            ),
            drawPaperFill: false,
          ).paint(canvas, pageSize);
        }
      } else {
        final surfaceBackground = options.includeBackgroundColor
            ? page.style.background
            : PageBackground.white;
        PaperTemplatePainter(
          style: PageStyle(
            template: options.includeTemplate
                ? page.style.template
                : PaperTemplate.blank,
            background: surfaceBackground,
          ),
          drawPaperFill: true,
        ).paint(canvas, pageSize);
      }

      // 4. Image rasters rendered beneath ink so annotations stay visible.
      for (final obj in sortedObjects) {
        if (obj is! ImagePageObject) continue;
        final img = decodedImages[obj.id];
        if (img == null) continue;
        _withRasterObjectRotation(canvas, obj, () {
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromLTWH(obj.x, obj.y, obj.width, obj.height),
            Paint()..filterQuality = FilterQuality.high,
          );
        });
      }

      // 5. Highlighters then pen strokes.
      StrokeRenderer.drawStrokes(
        canvas,
        page.strokes,
        isDarkBackground: isDarkSurface,
      );

      // 6-7. Shapes, text boxes, sticky notes, equations, and study tapes.
      for (final obj in sortedObjects) {
        switch (obj) {
          case ShapePageObject shape:
            ShapeVectorPainter.drawShapeObject(
              canvas,
              shape,
              bounds: Rect.fromLTWH(
                shape.x,
                shape.y,
                shape.width,
                shape.height,
              ),
              isDarkBackground: isDarkSurface,
              applyRotation: true,
            );
          case TextPageObject textObj:
            _paintRasterTextObject(canvas, textObj, isDarkSurface);
          case StickyNotePageObject sticky:
            _paintRasterStickyNote(canvas, sticky);
          case EquationPageObject eq:
            _paintRasterEquationObject(canvas, eq, isDarkSurface);
          case TapePageObject tape:
            _paintRasterTapeObject(canvas, tape);
          case ImagePageObject _:
            break;
        }
      }

      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(outW, outH);
        try {
          final byteData =
              await image.toByteData(format: ui.ImageByteFormat.png);
          return byteData?.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      for (final img in decodedImages.values) {
        img.dispose();
      }
    }
  }

  static void _withRasterObjectRotation(
    Canvas canvas,
    PageObject obj,
    VoidCallback draw,
  ) {
    if (obj.rotationRadians.abs() <= 1e-6) {
      draw();
      return;
    }
    final cx = obj.x + obj.width * 0.5;
    final cy = obj.y + obj.height * 0.5;
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(obj.rotationRadians);
    canvas.translate(-cx, -cy);
    draw();
    canvas.restore();
  }

  static void _paintRasterTextObject(
    Canvas canvas,
    TextPageObject textObj,
    bool isDarkBackground,
  ) {
    if (textObj.text.isEmpty) return;
    final align = switch (textObj.align) {
      TextObjectAlign.left => TextAlign.left,
      TextObjectAlign.center => TextAlign.center,
      TextObjectAlign.right => TextAlign.right,
    };
    final painter = TextPainter(
      text: TextSpan(
        text: textObj.text,
        style: TextStyle(
          fontSize: textObj.fontSize,
          fontWeight: textObj.isBold ? FontWeight.w700 : FontWeight.w400,
          fontStyle: textObj.isItalic ? FontStyle.italic : FontStyle.normal,
          color: Color(
            textObj.resolvedColorArgb(isDarkBackground: isDarkBackground),
          ),
          height: 1.3,
        ),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(8.0, textObj.width - 12.0));
    _withRasterObjectRotation(canvas, textObj, () {
      painter.paint(canvas, Offset(textObj.x + 6.0, textObj.y + 6.0));
    });
  }

  static void _paintRasterStickyNote(
    Canvas canvas,
    StickyNotePageObject sticky,
  ) {
    _withRasterObjectRotation(canvas, sticky, () {
      final rect = Rect.fromLTWH(
        sticky.x,
        sticky.y,
        sticky.width,
        sticky.height,
      );
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
      canvas.drawRRect(rrect, Paint()..color = Color(sticky.noteColor.fillArgb));
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = Color(sticky.noteColor.borderArgb).withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      if (sticky.text.isNotEmpty) {
        final painter = TextPainter(
          text: TextSpan(
            text: sticky.text,
            style: TextStyle(
              fontSize: sticky.fontSize,
              color: const Color(0xFF0F172A),
              height: 1.32,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: math.max(8.0, sticky.width - 16.0));
        painter.paint(canvas, Offset(sticky.x + 8.0, sticky.y + 10.0));
      }
    });
  }

  static void _paintRasterEquationObject(
    Canvas canvas,
    EquationPageObject eq,
    bool isDarkBackground,
  ) {
    if (eq.latex.trim().isEmpty) return;
    _withRasterObjectRotation(canvas, eq, () {
      final bounds = Rect.fromLTWH(
        eq.x + 6.0,
        eq.y + 6.0,
        math.max(4.0, eq.width - 12.0),
        math.max(4.0, eq.height - 12.0),
      );
      LatexCanvasRenderer.paint(
        canvas,
        bounds,
        latex: eq.latex,
        fontSize: eq.fontSizePt,
        color: Color(eq.resolvedColorArgb(isDarkBackground: isDarkBackground)),
      );
    });
  }

  static void _paintRasterTapeObject(Canvas canvas, TapePageObject tape) {
    _withRasterObjectRotation(canvas, tape, () {
      final rect = Rect.fromLTWH(tape.x, tape.y, tape.width, tape.height);
      final radius = Radius.circular(
        math.min(6.0, math.min(tape.width, tape.height) * 0.25),
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);
      final baseColor = Color(tape.colorArgb);
      final isDarkFill =
          ThemeData.estimateBrightnessForColor(baseColor) == Brightness.dark;
      final fgColor = isDarkFill ? Colors.white : const Color(0xFF0F172A);

      if (!tape.isRevealed) {
        canvas.drawRRect(
          rrect,
          Paint()..color = baseColor.withValues(alpha: 0.94),
        );
        canvas.save();
        canvas.clipRRect(rrect);
        final hatchPaint = Paint()
          ..color = fgColor.withValues(alpha: 0.13)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..isAntiAlias = true;
        const step = 10.0;
        for (var dx = -tape.height; dx < tape.width + tape.height; dx += step) {
          canvas.drawLine(
            Offset(tape.x + dx, tape.y + tape.height),
            Offset(tape.x + dx + tape.height, tape.y),
            hatchPaint,
          );
        }
        canvas.restore();

        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(0.75), radius),
          Paint()
            ..color =
                Color.lerp(baseColor, fgColor, 0.28)!.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );

        final labelText = tape.label?.trim() ?? '';
        if (labelText.isNotEmpty) {
          final painter = TextPainter(
            text: TextSpan(
              text: labelText,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: fgColor.withValues(alpha: 0.90),
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: math.max(8.0, tape.width - 16.0));
          painter.paint(
            canvas,
            Offset(
              tape.x + 8.0,
              tape.y + (tape.height - painter.height) * 0.5,
            ),
          );
        }
        return;
      }

      canvas.drawRRect(
        rrect,
        Paint()..color = baseColor.withValues(alpha: 0.10),
      );
      final borderPath = Path()
        ..addRRect(RRect.fromRectAndRadius(rect.deflate(0.75), radius));
      final dashedPath = Path();
      const dashLen = 5.0;
      const gapLen = 3.5;
      for (final metric in borderPath.computeMetrics()) {
        var dist = 0.0;
        while (dist < metric.length) {
          final next = math.min(dist + dashLen, metric.length);
          dashedPath.addPath(metric.extractPath(dist, next), Offset.zero);
          dist += dashLen + gapLen;
        }
      }
      canvas.drawPath(
        dashedPath,
        Paint()
          ..color = baseColor.withValues(alpha: 0.58)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round,
      );
    });
  }

  Future<Uint8List?> _renderPdfBackdropPngBytes(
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
        return byteData?.buffer.asUint8List();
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
    required PageBackground surfaceBackground,
  }) {
    final isDarkSurface = surfaceBackground.isDark;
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

      case PaperTemplate.engineeringGrid:
        _paintPdfEngineeringGrid(
          canvas,
          width: width,
          height: height,
          surfaceBackground: surfaceBackground,
        );

      case PaperTemplate.isometric:
        _paintPdfIsometric(
          canvas,
          width: width,
          height: height,
          surfaceBackground: surfaceBackground,
        );

      case PaperTemplate.cornell:
        _paintPdfCornell(
          canvas,
          width: width,
          height: height,
          surfaceBackground: surfaceBackground,
        );
    }
  }

  static void _paintPdfEngineeringGrid(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageBackground surfaceBackground,
  }) {
    const minorStep = 14.173; // 5 mm in PostScript points
    final minMargin = math.min(28.0, math.min(width, height) * 0.05);
    final availW = width - minMargin * 2;
    final availH = height - minMargin * 2;
    if (availW < minorStep || availH < minorStep) return;

    final rawCols = (availW / minorStep).floor();
    final rawRows = (availH / minorStep).floor();
    final cols = rawCols >= 10 ? (rawCols ~/ 5) * 5 : rawCols;
    final rows = rawRows >= 10 ? (rawRows ~/ 5) * 5 : rawRows;
    if (cols <= 0 || rows <= 0) return;

    final gridW = cols * minorStep;
    final gridH = rows * minorStep;
    final left = (width - gridW) * 0.5;
    final top = (height - gridH) * 0.5;
    final right = left + gridW;
    final bottom = top + gridH;
    double pdfY(double y) => height - y;

    final (
      minorColor,
      minorAlpha,
      majorColor,
      majorAlpha,
      frameColor,
      frameAlpha,
    ) = switch (surfaceBackground) {
      PageBackground.white => (
          const PdfColor.fromInt(0xFF2E7D6B),
          0.20,
          const PdfColor.fromInt(0xFF2E7D6B),
          0.45,
          const PdfColor.fromInt(0xFF1F6657),
          0.62,
        ),
      PageBackground.cream => (
          const PdfColor.fromInt(0xFF2D6A4F),
          0.22,
          const PdfColor.fromInt(0xFF2D6A4F),
          0.48,
          const PdfColor.fromInt(0xFF1B513A),
          0.64,
        ),
      PageBackground.dark => (
          const PdfColor.fromInt(0xFF5EEAD4),
          0.15,
          const PdfColor.fromInt(0xFF5EEAD4),
          0.34,
          const PdfColor.fromInt(0xFF5EEAD4),
          0.50,
        ),
    };

    canvas.saveContext();

    // Minor interior lines.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: minorAlpha));
    canvas.setStrokeColor(minorColor);
    canvas.setLineWidth(0.50);
    for (var i = 1; i < cols; i++) {
      if (i % 5 == 0) continue;
      final x = left + i * minorStep;
      canvas.moveTo(x, pdfY(top));
      canvas.lineTo(x, pdfY(bottom));
    }
    for (var j = 1; j < rows; j++) {
      if (j % 5 == 0) continue;
      final py = pdfY(top + j * minorStep);
      canvas.moveTo(left, py);
      canvas.lineTo(right, py);
    }
    canvas.strokePath();

    // Major 5x5 interior lines.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: majorAlpha));
    canvas.setStrokeColor(majorColor);
    canvas.setLineWidth(0.95);
    for (var i = 5; i < cols; i += 5) {
      final x = left + i * minorStep;
      canvas.moveTo(x, pdfY(top));
      canvas.lineTo(x, pdfY(bottom));
    }
    for (var j = 5; j < rows; j += 5) {
      final py = pdfY(top + j * minorStep);
      canvas.moveTo(left, py);
      canvas.lineTo(right, py);
    }
    canvas.strokePath();

    // Crisp outer frame around the computation grid block.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: frameAlpha));
    canvas.setStrokeColor(frameColor);
    canvas.setLineWidth(1.25);
    canvas.drawRect(left, pdfY(bottom), gridW, gridH);
    canvas.strokePath();

    canvas.restoreContext();
  }

  static void _paintPdfIsometric(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageBackground surfaceBackground,
  }) {
    const step = 20.0;
    final dx = step * math.sqrt(3) * 0.5;
    final slope = 1.0 / math.sqrt(3);
    final margin = math.min(20.0, math.min(width, height) * 0.05);
    final left = margin;
    final top = margin;
    final right = width - margin;
    final bottom = height - margin;
    if (right <= left || bottom <= top) return;

    final rectW = right - left;
    final rectH = bottom - top;
    double pdfY(double y) => height - y;

    final (lineColor, lineAlpha) = switch (surfaceBackground) {
      PageBackground.white => (const PdfColor.fromInt(0xFF94A3B8), 0.55),
      PageBackground.cream => (const PdfColor.fromInt(0xFF8B8175), 0.45),
      PageBackground.dark => (const PdfColor.fromInt(0xFF64748B), 0.42),
    };

    canvas.saveContext();
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: lineAlpha));
    canvas.setStrokeColor(lineColor);
    canvas.setLineWidth(0.60);

    // 90° vertical lines.
    for (var x = left; x <= right + 0.01; x += dx) {
      canvas.moveTo(x, pdfY(top));
      canvas.lineTo(x, pdfY(bottom));
    }

    // +30° down-right diagonal family (analytically clipped to page margins).
    final posMin = (-(slope * rectW) / step).floor();
    final posMax = (rectH / step).ceil();
    for (var m = posMin; m <= posMax; m++) {
      final yLeft = top + m * step;
      final x0 = math.max(left, left + (top - yLeft) / slope);
      final x1 = math.min(right, left + (bottom - yLeft) / slope);
      if (x1 > x0) {
        canvas.moveTo(x0, pdfY(yLeft + slope * (x0 - left)));
        canvas.lineTo(x1, pdfY(yLeft + slope * (x1 - left)));
      }
    }

    // 150° (-30°) up-right diagonal family (analytically clipped).
    final negMax = ((rectH + slope * rectW) / step).ceil();
    for (var m = 0; m <= negMax; m++) {
      final yLeft = top + m * step;
      final x0 = math.max(left, left + (yLeft - bottom) / slope);
      final x1 = math.min(right, left + (yLeft - top) / slope);
      if (x1 > x0) {
        canvas.moveTo(x0, pdfY(yLeft - slope * (x0 - left)));
        canvas.lineTo(x1, pdfY(yLeft - slope * (x1 - left)));
      }
    }

    canvas.strokePath();
    canvas.restoreContext();
  }

  static void _paintPdfCornell(
    PdfGraphics canvas, {
    required double width,
    required double height,
    required PageBackground surfaceBackground,
  }) {
    final sideMargin = (width * 0.04).clamp(16.0, 28.0);
    final bottomMargin = (height * 0.025).clamp(12.0, 24.0);
    final contentW = width - sideMargin * 2;
    if (contentW <= 0 || height <= 0) return;

    var headerY = (height * 0.115).clamp(48.0, 110.0);
    var summaryY = height - (height * 0.165).clamp(64.0, 160.0);
    if (summaryY <= headerY + 24.0) {
      headerY = height * 0.12;
      summaryY = height * 0.84;
    }
    final cueX = sideMargin + contentW * 0.30;
    const lineSpacing = 24.0;
    double pdfY(double y) => height - y;

    final (
      dividerColor,
      dividerAlpha,
      notesColor,
      notesAlpha,
      summaryColor,
      summaryAlpha,
    ) = switch (surfaceBackground) {
      PageBackground.white => (
          const PdfColor.fromInt(0xFF64748B),
          0.62,
          const PdfColor.fromInt(0xFFCBD5E1),
          0.85,
          const PdfColor.fromInt(0xFFCBD5E1),
          0.58,
        ),
      PageBackground.cream => (
          const PdfColor.fromInt(0xFF78716C),
          0.58,
          const PdfColor.fromInt(0xFFD6CEC0),
          0.88,
          const PdfColor.fromInt(0xFFD6CEC0),
          0.62,
        ),
      PageBackground.dark => (
          const PdfColor.fromInt(0xFF94A3B8),
          0.48,
          const PdfColor.fromInt(0xFF475569),
          0.55,
          const PdfColor.fromInt(0xFF475569),
          0.38,
        ),
    };

    canvas.saveContext();

    // Main right-hand notes ruling.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: notesAlpha));
    canvas.setStrokeColor(notesColor);
    canvas.setLineWidth(0.65);
    for (var y = headerY + lineSpacing;
        y <= summaryY - 8.0;
        y += lineSpacing) {
      final py = pdfY(y);
      canvas.moveTo(cueX, py);
      canvas.lineTo(width - sideMargin, py);
    }
    canvas.strokePath();

    // Subtle ruling inside bottom summary band.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: summaryAlpha));
    canvas.setStrokeColor(summaryColor);
    canvas.setLineWidth(0.65);
    for (var y = summaryY + lineSpacing;
        y <= height - bottomMargin;
        y += lineSpacing) {
      final py = pdfY(y);
      canvas.moveTo(sideMargin, py);
      canvas.lineTo(width - sideMargin, py);
    }
    canvas.strokePath();

    // Structural Cornell dividers.
    canvas.setGraphicState(PdfGraphicState(strokeOpacity: dividerAlpha));
    canvas.setStrokeColor(dividerColor);
    canvas.setLineWidth(1.15);
    canvas.moveTo(sideMargin, pdfY(headerY));
    canvas.lineTo(width - sideMargin, pdfY(headerY));
    canvas.moveTo(sideMargin, pdfY(summaryY));
    canvas.lineTo(width - sideMargin, pdfY(summaryY));
    canvas.moveTo(cueX, pdfY(headerY));
    canvas.lineTo(cueX, pdfY(summaryY));
    canvas.strokePath();

    canvas.restoreContext();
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

  static void _paintEquationObject(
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

    var layout = _PdfLatexRenderer.layout(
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
      layout = _PdfLatexRenderer.layout(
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

  static void _paintTapeObject(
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
          _PdfLatexRenderer.sanitizeWinAnsi(tape.label?.trim() ?? '');
      if (cleanLabel.isNotEmpty && labelFont != null) {
        final fontSize = math.min(11.0, math.max(7.0, size.y * 0.42));
        final metrics = labelFont.stringMetrics(cleanLabel) * fontSize;
        final textY = (size.y - (metrics.ascent + metrics.descent)) * 0.5;
        canvas.saveContext();
        canvas.drawRRect(4.0, 2.0, math.max(1.0, size.x - 8.0),
            math.max(1.0, size.y - 4.0), 2.0, 2.0);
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
}

// -----------------------------------------------------------------------------
// Background-Isolate Pure-Dart PDF Assembly DTOs & Entrypoint
// -----------------------------------------------------------------------------

/// Pure-Dart immutable payload transferred to the background PDF isolate.
/// Contains strictly primitives, `Uint8List`, pure-Dart enums, and pure-Dart
/// ink/page-object models — zero `dart:ui`, Flutter widgets, or `pdfrx` handles.
final class _PdfBuildPayloadDto {
  const _PdfBuildPayloadDto({
    required this.title,
    required this.includeTemplate,
    required this.includeBackgroundColor,
    required this.studyTapeMode,
    required this.whiteboardMultiPageTiling,
    required this.whiteboardTileWidthPt,
    required this.whiteboardTileHeightPt,
    required this.whiteboardTileOverlapPt,
    required this.pages,
  });

  final String title;
  final bool includeTemplate;
  final bool includeBackgroundColor;
  final PdfStudyTapeMode studyTapeMode;
  final bool whiteboardMultiPageTiling;
  final double whiteboardTileWidthPt;
  final double whiteboardTileHeightPt;
  final double whiteboardTileOverlapPt;
  final List<_PreparedPdfPageDto> pages;
}

sealed class _PreparedPdfPageDto {
  const _PreparedPdfPageDto({
    required this.widthPt,
    required this.heightPt,
    required this.rotationQuarterTurns,
  });

  final double widthPt;
  final double heightPt;
  final int rotationQuarterTurns;
}

final class _RasterizedPdfPageDto extends _PreparedPdfPageDto {
  const _RasterizedPdfPageDto({
    required super.widthPt,
    required super.heightPt,
    required super.rotationQuarterTurns,
    required this.pngBytes,
  });

  final Uint8List pngBytes;
}

final class _VectorPdfPageDto extends _PreparedPdfPageDto {
  const _VectorPdfPageDto({
    required super.widthPt,
    required super.heightPt,
    required this.style,
    required this.strokes,
    required this.objects,
    required this.imageBytesByObjectId,
    required super.rotationQuarterTurns,
    required this.hasPdf,
    required this.pdfBackdropPngBytes,
    required this.isWhiteboard,
  });

  final PageStyle style;
  final List<Stroke> strokes;
  final List<PageObject> objects;
  final Map<String, Uint8List> imageBytesByObjectId;
  final bool hasPdf;
  final Uint8List? pdfBackdropPngBytes;
  final bool isWhiteboard;
}

List<_VectorPdfPageDto> _expandWhiteboardDto(
  _VectorPdfPageDto dto, {
  required bool multiPageTiling,
  required PdfPageFormat tileFormat,
  required double overlapPt,
}) {
  final asExportable = ExportablePageData(
    widthPt: dto.widthPt,
    heightPt: dto.heightPt,
    style: dto.style,
    strokes: dto.strokes,
    objects: dto.objects,
    imageBytesByObjectId: dto.imageBytesByObjectId,
    rotationQuarterTurns: dto.rotationQuarterTurns,
    isWhiteboard: true,
  );
  final expanded = multiPageTiling
      ? PdfExportService.tileWhiteboardPageForExport(
          asExportable,
          tileFormat: tileFormat,
          overlapPt: overlapPt,
        )
      : <ExportablePageData>[
          PdfExportService.prepareWhiteboardPageForExport(asExportable),
        ];

  return <_VectorPdfPageDto>[
    for (final p in expanded)
      _VectorPdfPageDto(
        widthPt: p.widthPt,
        heightPt: p.heightPt,
        style: p.style,
        strokes: p.strokes,
        objects: p.objects,
        imageBytesByObjectId: p.imageBytesByObjectId,
        rotationQuarterTurns: p.rotationQuarterTurns,
        hasPdf: false,
        pdfBackdropPngBytes: null,
        isWhiteboard: p.isWhiteboard,
      ),
  ];
}

Future<Uint8List> _buildPdfBytesIsolateEntry(
  _PdfBuildPayloadDto payload,
) async {
  final doc = pw.Document(
    title: payload.title,
    creator: 'InkNotes',
  );

  final tileFormat = PdfPageFormat(
    payload.whiteboardTileWidthPt,
    payload.whiteboardTileHeightPt,
  );

  for (final preparedPage in payload.pages) {
    switch (preparedPage) {
      case _RasterizedPdfPageDto rasterPage:
        final pageFormat = PdfPageFormat(
          rasterPage.widthPt,
          rasterPage.heightPt,
          marginAll: 0,
        );
        final memImg = pw.MemoryImage(rasterPage.pngBytes);
        doc.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: pw.EdgeInsets.zero,
            build: (context) {
              final quarterTurns =
                  ((rasterPage.rotationQuarterTurns % 4) + 4) % 4;
              if (quarterTurns != 0) {
                context.page.rotate = PdfPageRotation.values[quarterTurns];
              }
              return pw.SizedBox(
                width: rasterPage.widthPt,
                height: rasterPage.heightPt,
                child: pw.Image(memImg, fit: pw.BoxFit.fill),
              );
            },
          ),
        );

      case _VectorPdfPageDto vectorPage:
        final expandedPages = vectorPage.isWhiteboard
            ? _expandWhiteboardDto(
                vectorPage,
                multiPageTiling: payload.whiteboardMultiPageTiling,
                tileFormat: tileFormat,
                overlapPt: payload.whiteboardTileOverlapPt,
              )
            : <_VectorPdfPageDto>[vectorPage];

        for (final page in expandedPages) {
          _addVectorPdfPage(doc, page, payload);
        }
    }
  }

  return doc.save();
}

void _addVectorPdfPage(
  pw.Document doc,
  _VectorPdfPageDto page,
  _PdfBuildPayloadDto payload,
) {
  final pageFormat = PdfPageFormat(
    page.widthPt,
    page.heightPt,
    marginAll: 0,
  );

  final pdfBackdrop = page.pdfBackdropPngBytes != null
      ? pw.MemoryImage(page.pdfBackdropPngBytes!)
      : null;

  final isDarkSurface =
      !page.hasPdf && payload.includeBackgroundColor && page.style.isDark;

  final effectiveObjects =
      PdfExportService._applyStudyTapeMode(page.objects, payload.studyTapeMode);
  final sortedObjects = List<PageObject>.of(effectiveObjects)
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
        final hasEquations =
            sortedObjects.any((o) => o is EquationPageObject);
        final hasTapeLabels = sortedObjects.any(
          (o) =>
              o is TapePageObject &&
              !o.isRevealed &&
              (o.label?.trim().isNotEmpty ?? false),
        );
        final eqRomanFont =
            hasEquations ? pw.Font.times().getFont(context) : null;
        final eqItalicFont =
            hasEquations ? pw.Font.timesItalic().getFont(context) : null;
        final tapeLabelFont =
            hasTapeLabels ? pw.Font.helvetica().getFont(context) : null;
        return pw.Stack(
          overflow: pw.Overflow.clip,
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
                  canvas.saveContext();
                  canvas.drawRect(0, 0, size.x, size.y);
                  canvas.clipPath();

                  // 1. Optional background color fill (non-PDF pages).
                  if (!page.hasPdf && payload.includeBackgroundColor) {
                    canvas.saveContext();
                    canvas.setFillColor(
                      PdfColor.fromInt(page.style.backgroundColorArgb),
                    );
                    canvas.drawRect(0, 0, size.x, size.y);
                    canvas.fillPath();
                    canvas.restoreContext();
                  }

                  // 2. Optional crisp vector paper template.
                  if (payload.includeTemplate &&
                      page.style.template != PaperTemplate.blank) {
                    final surfaceBackground = isDarkSurface
                        ? PageBackground.dark
                        : (!page.hasPdf &&
                                payload.includeBackgroundColor &&
                                page.style.background == PageBackground.cream
                            ? PageBackground.cream
                            : PageBackground.white);
                    PdfExportService._paintVectorTemplate(
                      canvas,
                      width: size.x,
                      height: h,
                      style: page.style,
                      surfaceBackground: surfaceBackground,
                    );
                  }

                  // 3. Pass 1: Translucent highlighters underneath pen ink.
                  for (final stroke in page.strokes) {
                    if (!stroke.style.isHighlighter) continue;
                    PdfExportService._paintVectorStroke(
                      canvas,
                      stroke,
                      pageHeight: h,
                      isDarkBackground: isDarkSurface,
                    );
                  }

                  // 4. Pass 2: Crisp vector pen strokes on top.
                  for (final stroke in page.strokes) {
                    if (stroke.style.isHighlighter) continue;
                    PdfExportService._paintVectorStroke(
                      canvas,
                      stroke,
                      pageHeight: h,
                      isDarkBackground: isDarkSurface,
                    );
                  }

                  // 5. Preset vector shapes.
                  for (final obj in sortedObjects) {
                    if (obj is ShapePageObject) {
                      PdfExportService._paintShapeObject(
                        canvas,
                        obj,
                        pageHeight: h,
                        isDarkSurface: isDarkSurface,
                      );
                    }
                  }

                  canvas.restoreContext();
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
                  child: PdfExportService._maybeRotateWidget(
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
                  child: PdfExportService._maybeRotateWidget(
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
                  child: PdfExportService._maybeRotateWidget(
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
                )
              else if (obj is EquationPageObject &&
                  obj.latex.trim().isNotEmpty &&
                  eqRomanFont != null &&
                  eqItalicFont != null)
                pw.Positioned(
                  left: obj.x,
                  top: obj.y,
                  child: PdfExportService._maybeRotateWidget(
                    obj.rotationRadians,
                    pw.CustomPaint(
                      size: PdfPoint(obj.width, obj.height),
                      painter: (PdfGraphics canvas, PdfPoint size) {
                        PdfExportService._paintEquationObject(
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
                )
              else if (obj is TapePageObject)
                pw.Positioned(
                  left: obj.x,
                  top: obj.y,
                  child: PdfExportService._maybeRotateWidget(
                    obj.rotationRadians,
                    pw.CustomPaint(
                      size: PdfPoint(obj.width, obj.height),
                      painter: (PdfGraphics canvas, PdfPoint size) {
                        PdfExportService._paintTapeObject(
                          canvas,
                          obj,
                          size: size,
                          labelFont: tapeLabelFont,
                        );
                      },
                    ),
                  ),
                ),
          ],
        );
      },
    ),
  );
}

/// Pure-Dart vector PDF layout & renderer for [LatexNode] trees.
///
/// Renders mathematical text with Standard 14 Type-1 serif fonts (`Times-Roman`
/// and `Times-Italic`), draws fraction bars, radical hooks/overbars, scaled
/// delimiters, and key non-Latin-1 mathematical symbols as crisp PDF vector
/// paths, and sanitizes all remaining runes to WinAnsi so `package:pdf` never
/// throws on Unicode characters.
abstract final class _PdfLatexRenderer {
  static _PdfMathBox layout(
    LatexNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    bool isLeadingInGroup = false,
  }) {
    return switch (node) {
      LatexGroupNode group => _layoutGroup(
          group,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
        ),
      LatexTextNode text => _layoutText(
          text,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
          isLeadingInGroup: isLeadingInGroup,
        ),
      LatexFractionNode frac => _layoutFraction(
          frac,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
        ),
      LatexSqrtNode sqrtNode => _layoutSqrt(
          sqrtNode,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
        ),
      LatexScriptNode script => _layoutScript(
          script,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
        ),
      LatexDelimitedNode delim => _layoutDelimited(
          delim,
          fontSize: fontSize,
          romanFont: romanFont,
          italicFont: italicFont,
        ),
      LatexSpaceNode space => _PdfSpaceBox(
          width: math.max(0.0, space.emWidth * fontSize),
          ascent: fontSize * 0.72,
          descent: fontSize * 0.22,
        ),
    };
  }

  static _PdfMathBox _layoutGroup(
    LatexGroupNode group, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
  }) {
    if (group.children.isEmpty) {
      return _PdfSpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    final boxes = <_PdfMathBox>[];
    var totalWidth = 0.0;
    var maxAscent = fontSize * 0.72;
    var maxDescent = fontSize * 0.22;

    for (var i = 0; i < group.children.length; i++) {
      final child = group.children[i];
      final prevIsOp = i > 0 &&
          group.children[i - 1] is LatexTextNode &&
          (group.children[i - 1] as LatexTextNode).isOperator;
      final childBox = layout(
        child,
        fontSize: fontSize,
        romanFont: romanFont,
        italicFont: italicFont,
        isLeadingInGroup: i == 0 || prevIsOp,
      );
      boxes.add(childBox);
      totalWidth += childBox.width;
      if (childBox.ascent > maxAscent) maxAscent = childBox.ascent;
      if (childBox.descent > maxDescent) maxDescent = childBox.descent;
    }

    return _PdfGroupBox(
      children: boxes,
      width: totalWidth,
      ascent: maxAscent,
      descent: maxDescent,
    );
  }

  static _PdfMathBox _layoutText(
    LatexTextNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
    required bool isLeadingInGroup,
  }) {
    if (node.text.isEmpty) {
      return _PdfSpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    final font = node.isMathItalic ? italicFont : romanFont;
    final parts = <_PdfMathBox>[];
    final textBuffer = StringBuffer();

    void flushTextRun() {
      if (textBuffer.isEmpty) return;
      final raw = textBuffer.toString();
      textBuffer.clear();
      final safe = sanitizeWinAnsi(raw);
      if (safe.isEmpty) return;
      final metrics = font.stringMetrics(safe);
      final w = math.max(0.0, metrics.advanceWidth * fontSize);
      final asc = math.max(fontSize * 0.68, metrics.ascent * fontSize);
      final desc = math.max(fontSize * 0.20, (-metrics.descent) * fontSize);
      parts.add(
        _PdfTextRunBox(
          text: safe,
          font: font,
          fontSize: fontSize,
          width: w,
          ascent: asc,
          descent: desc,
        ),
      );
    }

    for (final rune in node.text.runes) {
      final ch = String.fromCharCode(rune);
      if (_PdfVectorGlyphBox.isSupported(ch)) {
        flushTextRun();
        parts.add(_PdfVectorGlyphBox.create(ch, fontSize));
      } else {
        textBuffer.write(ch);
      }
    }
    flushTextRun();

    if (parts.isEmpty) {
      return _PdfSpaceBox(
        width: 0.0,
        ascent: fontSize * 0.72,
        descent: fontSize * 0.22,
      );
    }

    var leftPad = 0.0;
    var rightPad = 0.0;
    if (node.isOperator) {
      final trimmed = node.text.trim();
      if (trimmed == ',' || trimmed == ';') {
        rightPad = fontSize * 0.16;
      } else if (trimmed == '!' || trimmed == '′') {
        rightPad = fontSize * 0.06;
      } else if (isLeadingInGroup &&
          (trimmed == '-' ||
              trimmed == '−' ||
              trimmed == '+' ||
              trimmed == '±')) {
        leftPad = fontSize * 0.04;
        rightPad = fontSize * 0.06;
      } else {
        leftPad = fontSize * 0.18;
        rightPad = fontSize * 0.18;
      }
    } else if (node.isFunction) {
      leftPad = isLeadingInGroup ? 0.0 : fontSize * 0.06;
      rightPad = fontSize * 0.14;
    } else if (node.isMathItalic) {
      rightPad = fontSize * 0.04;
    }

    final children = <_PdfMathBox>[
      if (leftPad > 0.0)
        _PdfSpaceBox(
          width: leftPad,
          ascent: fontSize * 0.72,
          descent: fontSize * 0.22,
        ),
      ...parts,
      if (rightPad > 0.0)
        _PdfSpaceBox(
          width: rightPad,
          ascent: fontSize * 0.72,
          descent: fontSize * 0.22,
        ),
    ];

    if (children.length == 1) return children.first;
    var w = 0.0;
    var asc = fontSize * 0.72;
    var desc = fontSize * 0.22;
    for (final c in children) {
      w += c.width;
      if (c.ascent > asc) asc = c.ascent;
      if (c.descent > desc) desc = c.descent;
    }
    return _PdfGroupBox(children: children, width: w, ascent: asc, descent: desc);
  }

  static _PdfMathBox _layoutFraction(
    LatexFractionNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
  }) {
    final childSize = math.max(5.0, fontSize * 0.82);
    final numBox = layout(
      node.numerator,
      fontSize: childSize,
      romanFont: romanFont,
      italicFont: italicFont,
    );
    final denBox = layout(
      node.denominator,
      fontSize: childSize,
      romanFont: romanFont,
      italicFont: italicFont,
    );

    final mathAxis = fontSize * 0.30;
    final barThickness = math.max(0.8, fontSize * 0.06);
    final gap = math.max(1.8, fontSize * 0.14);
    final innerPad = fontSize * 0.14;
    final outerPad = fontSize * 0.08;

    final barWidth = math.max(numBox.width, denBox.width) + innerPad * 2.0;
    final numShiftUp = mathAxis + barThickness * 0.5 + gap + numBox.descent;
    final denShiftDown = -mathAxis + barThickness * 0.5 + gap + denBox.ascent;

    return _PdfFractionBox(
      numerator: numBox,
      denominator: denBox,
      mathAxis: mathAxis,
      barThickness: barThickness,
      barWidth: barWidth,
      outerPad: outerPad,
      numShiftUp: numShiftUp,
      denShiftDown: denShiftDown,
      width: barWidth + outerPad * 2.0,
      ascent: numShiftUp + numBox.ascent,
      descent: math.max(fontSize * 0.22, denShiftDown + denBox.descent),
    );
  }

  static _PdfMathBox _layoutSqrt(
    LatexSqrtNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
  }) {
    final radBox = layout(
      node.radicand,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
    );
    final indexBox = node.index != null
        ? layout(
            node.index!,
            fontSize: math.max(4.5, fontSize * 0.58),
            romanFont: romanFont,
            italicFont: italicFont,
          )
        : null;

    final strokeW = math.max(0.85, fontSize * 0.065);
    final topPad = math.max(2.0, fontSize * 0.16) + strokeW;
    final radTopOffset = radBox.ascent + topPad;
    final radBottomOffset = math.max(radBox.descent, fontSize * 0.18);

    final hookLead = math.max(3.0, fontSize * 0.20);
    final hookDrop = math.max(3.0, fontSize * 0.22);
    final hookRise = math.max(4.8, fontSize * 0.34);
    final radicalW = hookLead + hookDrop + hookRise;
    final innerLeftPad = fontSize * 0.06;
    final rightPad = fontSize * 0.14;

    var indexExtraLeft = 0.0;
    var indexBaselineAbove = 0.0;
    var ascent = radTopOffset + strokeW * 0.5;
    if (indexBox != null) {
      indexExtraLeft = math.max(
        0.0,
        indexBox.width - (hookLead + hookDrop * 0.45) + fontSize * 0.06,
      );
      final hookMidAbove =
          math.max(fontSize * 0.24, (radTopOffset - radBottomOffset) * 0.35);
      indexBaselineAbove = hookMidAbove + indexBox.descent + fontSize * 0.10;
      final indexTopAbove = indexBaselineAbove + indexBox.ascent;
      if (indexTopAbove > ascent) ascent = indexTopAbove;
    }

    return _PdfSqrtBox(
      radicand: radBox,
      index: indexBox,
      fontSize: fontSize,
      strokeW: strokeW,
      radTopOffset: radTopOffset,
      radBottomOffset: radBottomOffset,
      hookLead: hookLead,
      hookDrop: hookDrop,
      radicalW: radicalW,
      innerLeftPad: innerLeftPad,
      rightPad: rightPad,
      indexExtraLeft: indexExtraLeft,
      indexBaselineAbove: indexBaselineAbove,
      width: indexExtraLeft + radicalW + innerLeftPad + radBox.width + rightPad,
      ascent: ascent,
      descent: radBottomOffset + strokeW * 0.5,
    );
  }

  static _PdfMathBox _layoutScript(
    LatexScriptNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
  }) {
    final baseBox = layout(
      node.base,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
    );
    final scriptSize = math.max(5.0, fontSize * 0.68);
    final supBox = node.superscript != null
        ? layout(
            node.superscript!,
            fontSize: scriptSize,
            romanFont: romanFont,
            italicFont: italicFont,
          )
        : null;
    final subBox = node.subscript != null
        ? layout(
            node.subscript!,
            fontSize: scriptSize,
            romanFont: romanFont,
            italicFont: italicFont,
          )
        : null;
    if (supBox == null && subBox == null) return baseBox;

    final gap = fontSize * 0.05;
    var supShift = math.max(baseBox.ascent * 0.56, fontSize * 0.42);
    var subShift =
        math.max(baseBox.descent * 0.50 + fontSize * 0.22, fontSize * 0.24);

    if (supBox != null && subBox != null) {
      final minSep = fontSize * 0.10;
      final supBottom = supShift - supBox.descent;
      final subTop = -subShift + subBox.ascent;
      final overlap = (subTop + minSep) - supBottom;
      if (overlap > 0.0) {
        supShift += overlap * 0.55;
        subShift += overlap * 0.45;
      }
    }

    final scriptsWidth = math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0);
    return _PdfScriptBox(
      base: baseBox,
      superscript: supBox,
      subscript: subBox,
      gap: gap,
      supShift: supShift,
      subShift: subShift,
      width: baseBox.width + gap + scriptsWidth + fontSize * 0.04,
      ascent: math.max(
        baseBox.ascent,
        supBox != null ? supShift + supBox.ascent : 0.0,
      ),
      descent: math.max(
        baseBox.descent,
        subBox != null ? subShift + subBox.descent : 0.0,
      ),
    );
  }

  static _PdfMathBox _layoutDelimited(
    LatexDelimitedNode node, {
    required double fontSize,
    required PdfFont romanFont,
    required PdfFont italicFont,
  }) {
    final bodyBox = layout(
      node.body,
      fontSize: fontSize,
      romanFont: romanFont,
      italicFont: italicFont,
    );
    final padY = fontSize * 0.07;
    final topExtent = math.max(bodyBox.ascent + padY, fontSize * 0.78);
    final bottomExtent = math.max(bodyBox.descent + padY, fontSize * 0.26);
    final delimHeight = topExtent + bottomExtent;

    double delimWidth(String sym) {
      final t = sym.trim();
      if (t.isEmpty || t == '.') return 0.0;
      final sf = (delimHeight / (fontSize * 1.1)).clamp(1.0, 1.55);
      return switch (t) {
        '|' => math.max(3.0, fontSize * 0.22),
        '||' || '‖' => math.max(5.5, fontSize * 0.36),
        '{' || '}' => math.max(5.5, fontSize * 0.38 * sf),
        _ => math.max(4.5, fontSize * 0.30 * sf),
      };
    }

    final leftW = delimWidth(node.left);
    final rightW = delimWidth(node.right);
    final innerGap = fontSize * 0.06;
    final leftGap = leftW > 0.0 ? innerGap : 0.0;
    final rightGap = rightW > 0.0 ? innerGap : 0.0;

    return _PdfDelimitedBox(
      left: node.left,
      right: node.right,
      body: bodyBox,
      fontSize: fontSize,
      leftW: leftW,
      rightW: rightW,
      leftGap: leftGap,
      rightGap: rightGap,
      topExtent: topExtent,
      bottomExtent: bottomExtent,
      width: leftW + leftGap + bodyBox.width + rightGap + rightW,
      ascent: topExtent,
      descent: bottomExtent,
    );
  }

  /// Maps Unicode Greek/math symbols to clean WinAnsi / Latin-1 characters so
  /// built-in Type-1 PDF fonts (`Times`, `Helvetica`) never throw on Unicode.
  static String sanitizeWinAnsi(String input) {
    final out = StringBuffer();
    for (final rune in input.runes) {
      final mapped = _unicodeToWinAnsi[rune];
      if (mapped != null) {
        out.write(mapped);
      } else if (rune >= 0x20 && rune <= 0x7E) {
        out.writeCharCode(rune);
      } else if (rune >= 0xA0 && rune <= 0xFF) {
        out.writeCharCode(rune);
      } else if (rune == 0x09 || rune == 0x0A || rune == 0x0D) {
        out.write(' ');
      } else {
        out.write('?');
      }
    }
    return out.toString();
  }

  static const Map<int, String> _unicodeToWinAnsi = <int, String>{
    // Math punctuation & operators
    0x2212: '-', // MINUS SIGN
    0x2013: '-', // EN DASH
    0x2014: '-', // EM DASH
    0x22C5: '\u00B7', // DOT OPERATOR -> MIDDLE DOT
    0x2219: '\u00B7', // BULLET OPERATOR
    0x2022: '\u00B7', // BULLET
    0x2032: "'", // PRIME
    0x2033: "''", // DOUBLE PRIME
    0x2026: '...', // HORIZONTAL ELLIPSIS
    0x22EF: '...', // MIDLINE ELLIPSIS
    0x2213: '-/+', // MINUS-OR-PLUS
    0x2202: 'd', // PARTIAL DIFFERENTIAL
    0x221D: '~', // PROPORTIONAL TO
    0x2227: '^', // LOGICAL AND
    0x2228: 'v', // LOGICAL OR
    0x2225: '||', // PARALLEL TO
    0x2245: '~=', // APPROXIMATELY EQUAL TO
    0x2261: '===', // IDENTICAL TO
    0x226A: '<<', // MUCH LESS-THAN
    0x226B: '>>', // MUCH GREATER-THAN
    0x27E8: '<', // LEFT ANGLE BRACKET
    0x27E9: '>', // RIGHT ANGLE BRACKET
    0x2016: '||', // DOUBLE VERTICAL LINE
    // Blackboard bold sets
    0x211D: 'R',
    0x2115: 'N',
    0x2124: 'Z',
    0x211A: 'Q',
    0x2102: 'C',
    // Greek lowercase
    0x03B1: 'alpha',
    0x03B2: 'beta',
    0x03B3: 'gamma',
    0x03B4: 'delta',
    0x03B5: 'eps',
    0x03F5: 'eps',
    0x03B6: 'zeta',
    0x03B7: 'eta',
    0x03B8: 'theta',
    0x03D1: 'theta',
    0x03B9: 'iota',
    0x03BA: 'kappa',
    0x03BB: 'lambda',
    0x03BC: '\u00B5', // MICRO SIGN (native Latin-1 mu)
    0x03BD: 'nu',
    0x03BE: 'xi',
    0x03BF: 'o',
    0x03C0: 'pi',
    0x03C1: 'rho',
    0x03F1: 'rho',
    0x03C2: 'sigma',
    0x03C3: 'sigma',
    0x03C4: 'tau',
    0x03C5: 'upsilon',
    0x03C6: 'phi',
    0x03D5: 'phi',
    0x03C7: 'chi',
    0x03C8: 'psi',
    0x03C9: 'omega',
    // Greek uppercase
    0x0391: 'A',
    0x0392: 'B',
    0x0393: 'Gamma',
    0x0394: 'Delta',
    0x0395: 'E',
    0x0396: 'Z',
    0x0397: 'H',
    0x0398: 'Theta',
    0x0399: 'I',
    0x039A: 'K',
    0x039B: 'Lambda',
    0x039C: 'M',
    0x039D: 'N',
    0x039E: 'Xi',
    0x039F: 'O',
    0x03A0: 'Pi',
    0x03A1: 'P',
    0x03A3: 'Sigma',
    0x03A4: 'T',
    0x03A5: 'Y',
    0x03A6: 'Phi',
    0x03A7: 'X',
    0x03A8: 'Psi',
    0x03A9: 'Omega',
  };
}

sealed class _PdfMathBox {
  const _PdfMathBox({
    required this.width,
    required this.ascent,
    required this.descent,
  });

  final double width;
  final double ascent;
  final double descent;

  double get height => ascent + descent;

  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  });
}

final class _PdfSpaceBox extends _PdfMathBox {
  const _PdfSpaceBox({
    required super.width,
    required super.ascent,
    required super.descent,
  });

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {}
}

final class _PdfGroupBox extends _PdfMathBox {
  const _PdfGroupBox({
    required this.children,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final List<_PdfMathBox> children;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    var cursorX = originX;
    for (final child in children) {
      child.paint(
        canvas,
        originX: cursorX,
        baselineTopDownY: baselineTopDownY,
        boxHeight: boxHeight,
        color: color,
      );
      cursorX += child.width;
    }
  }
}

final class _PdfTextRunBox extends _PdfMathBox {
  const _PdfTextRunBox({
    required this.text,
    required this.font,
    required this.fontSize,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String text;
  final PdfFont font;
  final double fontSize;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    canvas.setFillColor(color);
    canvas.drawString(
      font,
      fontSize,
      text,
      originX,
      boxHeight - baselineTopDownY,
    );
  }
}

/// Pure-vector PDF stroke glyph for non-WinAnsi mathematical operators &
/// symbols (`∑`, `∫`, `∞`, `≤`, `≥`, `≠`, `≈`, `→`, `←`, `↔`, `⇒`, `⇔`, `√`,
/// `Δ`, `∇`, `∏`, `π`, `θ`, `∅`, `⊥`, `∠`, `∈`, `∉`, `∪`, `∩`, `⊂`, `⊆`,
/// `∀`, `∃`).
final class _PdfVectorGlyphBox extends _PdfMathBox {
  const _PdfVectorGlyphBox({
    required this.symbol,
    required this.fontSize,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String symbol;
  final double fontSize;

  static const Set<String> _supported = <String>{
    '∑',
    '∏',
    '∫',
    '∞',
    '≤',
    '≥',
    '≠',
    '≈',
    '→',
    '←',
    '↔',
    '⇒',
    '⇔',
    '√',
    'Δ',
    '∇',
    'π',
    'θ',
    '∅',
    '⊥',
    '∠',
    '∈',
    '∉',
    '∪',
    '∩',
    '⊂',
    '⊆',
    '∀',
    '∃',
  };

  static bool isSupported(String symbol) => _supported.contains(symbol);

  factory _PdfVectorGlyphBox.create(String symbol, double fontSize) {
    final (wFactor, ascFactor, descFactor) = switch (symbol) {
      '∑' || '∏' => (0.78, 0.90, 0.28),
      '∫' => (0.48, 0.96, 0.34),
      '∞' => (0.90, 0.56, 0.14),
      '→' || '←' || '↔' || '⇒' || '⇔' => (0.88, 0.62, 0.16),
      '≤' || '≥' || '≠' || '≈' => (0.64, 0.68, 0.18),
      '√' => (0.66, 0.80, 0.18),
      'Δ' || '∇' || '∀' || '∃' => (0.72, 0.76, 0.12),
      'π' || 'θ' => (0.58, 0.62, 0.14),
      _ => (0.64, 0.68, 0.16),
    };
    return _PdfVectorGlyphBox(
      symbol: symbol,
      fontSize: fontSize,
      width: fontSize * wFactor,
      ascent: fontSize * ascFactor,
      descent: fontSize * descFactor,
    );
  }

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final l = originX + width * 0.08;
    final r = originX + width * 0.92;
    final t = baselineTopDownY - ascent * 0.88;
    final b = baselineTopDownY + descent * 0.55;
    final mx = (l + r) * 0.5;
    final my = (t + b) * 0.5;
    final w = r - l;
    final h = b - t;
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(math.max(0.8, fontSize * 0.068));
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);

    switch (symbol) {
      case '∑':
        canvas.moveTo(r, py(t + h * 0.12));
        canvas.lineTo(r, py(t));
        canvas.lineTo(l, py(t));
        canvas.lineTo(l + w * 0.54, py(my));
        canvas.lineTo(l, py(b));
        canvas.lineTo(r, py(b));
        canvas.lineTo(r, py(b - h * 0.12));
        canvas.strokePath();
      case '∏':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.moveTo(l + w * 0.22, py(t));
        canvas.lineTo(l + w * 0.22, py(b));
        canvas.moveTo(r - w * 0.22, py(t));
        canvas.lineTo(r - w * 0.22, py(b));
        canvas.strokePath();
      case '∫':
        canvas.moveTo(r, py(t + h * 0.06));
        canvas.curveTo(
          mx + w * 0.05,
          py(t - h * 0.04),
          mx + w * 0.10,
          py(t + h * 0.22),
          mx,
          py(my),
        );
        canvas.curveTo(
          mx - w * 0.10,
          py(b - h * 0.22),
          mx - w * 0.05,
          py(b + h * 0.04),
          l,
          py(b - h * 0.06),
        );
        canvas.strokePath();
      case '∞':
        final cy = baselineTopDownY - fontSize * 0.26;
        final rx = w * 0.25;
        final ry = fontSize * 0.20;
        canvas.drawEllipse(mx - rx, py(cy), rx, ry);
        canvas.drawEllipse(mx + rx, py(cy), rx, ry);
        canvas.strokePath();
      case '≤':
        final yTop = baselineTopDownY - fontSize * 0.56;
        final yMid = baselineTopDownY - fontSize * 0.34;
        final yBot = baselineTopDownY - fontSize * 0.12;
        final yBar = baselineTopDownY + fontSize * 0.04;
        canvas.moveTo(r, py(yTop));
        canvas.lineTo(l, py(yMid));
        canvas.lineTo(r, py(yBot));
        canvas.moveTo(l, py(yBar));
        canvas.lineTo(r, py(yBar));
        canvas.strokePath();
      case '≥':
        final yTop = baselineTopDownY - fontSize * 0.56;
        final yMid = baselineTopDownY - fontSize * 0.34;
        final yBot = baselineTopDownY - fontSize * 0.12;
        final yBar = baselineTopDownY + fontSize * 0.04;
        canvas.moveTo(l, py(yTop));
        canvas.lineTo(r, py(yMid));
        canvas.lineTo(l, py(yBot));
        canvas.moveTo(l, py(yBar));
        canvas.lineTo(r, py(yBar));
        canvas.strokePath();
      case '≠':
        final y1 = baselineTopDownY - fontSize * 0.40;
        final y2 = baselineTopDownY - fontSize * 0.18;
        canvas.moveTo(l, py(y1));
        canvas.lineTo(r, py(y1));
        canvas.moveTo(l, py(y2));
        canvas.lineTo(r, py(y2));
        canvas.moveTo(l + w * 0.20, py(baselineTopDownY + fontSize * 0.02));
        canvas.lineTo(r - w * 0.20, py(baselineTopDownY - fontSize * 0.58));
        canvas.strokePath();
      case '≈':
        for (final offset in <double>[0.40, 0.18]) {
          final cy = baselineTopDownY - fontSize * offset;
          final amp = fontSize * 0.08;
          canvas.moveTo(l, py(cy));
          canvas.curveTo(
            l + w * 0.25,
            py(cy - amp * 2.0),
            l + w * 0.35,
            py(cy - amp * 2.0),
            mx,
            py(cy),
          );
          canvas.curveTo(
            r - w * 0.35,
            py(cy + amp * 2.0),
            r - w * 0.25,
            py(cy + amp * 2.0),
            r,
            py(cy),
          );
        }
        canvas.strokePath();
      case '→':
        final cy = baselineTopDownY - fontSize * 0.28;
        final head = fontSize * 0.18;
        canvas.moveTo(l, py(cy));
        canvas.lineTo(r, py(cy));
        canvas.moveTo(r - head, py(cy - head * 0.8));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.8));
        canvas.strokePath();
      case '←':
        final cy = baselineTopDownY - fontSize * 0.28;
        final head = fontSize * 0.18;
        canvas.moveTo(r, py(cy));
        canvas.lineTo(l, py(cy));
        canvas.moveTo(l + head, py(cy - head * 0.8));
        canvas.lineTo(l, py(cy));
        canvas.lineTo(l + head, py(cy + head * 0.8));
        canvas.strokePath();
      case '↔':
        final cy = baselineTopDownY - fontSize * 0.28;
        final head = fontSize * 0.16;
        canvas.moveTo(l, py(cy));
        canvas.lineTo(r, py(cy));
        canvas.moveTo(l + head, py(cy - head * 0.8));
        canvas.lineTo(l, py(cy));
        canvas.lineTo(l + head, py(cy + head * 0.8));
        canvas.moveTo(r - head, py(cy - head * 0.8));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.8));
        canvas.strokePath();
      case '⇒':
        final cy = baselineTopDownY - fontSize * 0.28;
        final sep = fontSize * 0.08;
        final head = fontSize * 0.20;
        canvas.moveTo(l, py(cy - sep));
        canvas.lineTo(r - head * 0.45, py(cy - sep));
        canvas.moveTo(l, py(cy + sep));
        canvas.lineTo(r - head * 0.45, py(cy + sep));
        canvas.moveTo(r - head, py(cy - head * 0.95));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.95));
        canvas.strokePath();
      case '⇔':
        final cy = baselineTopDownY - fontSize * 0.28;
        final sep = fontSize * 0.08;
        final head = fontSize * 0.18;
        canvas.moveTo(l + head * 0.45, py(cy - sep));
        canvas.lineTo(r - head * 0.45, py(cy - sep));
        canvas.moveTo(l + head * 0.45, py(cy + sep));
        canvas.lineTo(r - head * 0.45, py(cy + sep));
        canvas.moveTo(l + head, py(cy - head * 0.9));
        canvas.lineTo(l, py(cy));
        canvas.lineTo(l + head, py(cy + head * 0.9));
        canvas.moveTo(r - head, py(cy - head * 0.9));
        canvas.lineTo(r, py(cy));
        canvas.lineTo(r - head, py(cy + head * 0.9));
        canvas.strokePath();
      case '√':
        canvas.moveTo(l, py(my));
        canvas.lineTo(l + w * 0.22, py(my));
        canvas.lineTo(l + w * 0.46, py(b));
        canvas.lineTo(r, py(t));
        canvas.strokePath();
      case 'Δ':
        canvas.moveTo(mx, py(t));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.lineTo(l, py(baselineTopDownY));
        canvas.closePath();
        canvas.strokePath();
      case '∇':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.lineTo(mx, py(baselineTopDownY));
        canvas.closePath();
        canvas.strokePath();
      case 'π':
        final yTop = baselineTopDownY - fontSize * 0.48;
        canvas.moveTo(l, py(yTop));
        canvas.lineTo(r, py(yTop));
        canvas.moveTo(l + w * 0.26, py(yTop));
        canvas.lineTo(l + w * 0.22, py(baselineTopDownY));
        canvas.moveTo(r - w * 0.26, py(yTop));
        canvas.lineTo(r - w * 0.24, py(baselineTopDownY));
        canvas.strokePath();
      case 'θ':
        final cy = baselineTopDownY - fontSize * 0.30;
        final rx = w * 0.40;
        final ry = fontSize * 0.32;
        canvas.drawEllipse(mx, py(cy), rx, ry);
        canvas.moveTo(mx - rx, py(cy));
        canvas.lineTo(mx + rx, py(cy));
        canvas.strokePath();
      case '∅':
        final cy = baselineTopDownY - fontSize * 0.30;
        final rad = math.min(w * 0.38, fontSize * 0.28);
        canvas.drawEllipse(mx, py(cy), rad, rad);
        canvas.moveTo(mx - rad * 1.1, py(cy + rad * 1.1));
        canvas.lineTo(mx + rad * 1.1, py(cy - rad * 1.1));
        canvas.strokePath();
      case '⊥':
        canvas.moveTo(l, py(baselineTopDownY));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.moveTo(mx, py(baselineTopDownY));
        canvas.lineTo(mx, py(t));
        canvas.strokePath();
      case '∠':
        canvas.moveTo(r, py(t));
        canvas.lineTo(l, py(baselineTopDownY));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.strokePath();
      case '∈' || '∉':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.04;
        final cy = (yTop + yBot) * 0.5;
        canvas.moveTo(r, py(yTop));
        canvas.curveTo(l, py(yTop), l, py(yBot), r, py(yBot));
        canvas.moveTo(l + w * 0.10, py(cy));
        canvas.lineTo(r, py(cy));
        if (symbol == '∉') {
          canvas.moveTo(l + w * 0.20, py(yBot + fontSize * 0.08));
          canvas.lineTo(r - w * 0.15, py(yTop - fontSize * 0.08));
        }
        canvas.strokePath();
      case '∪':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.04;
        canvas.moveTo(l, py(yTop));
        canvas.lineTo(l, py(yBot - fontSize * 0.14));
        canvas.curveTo(
          l,
          py(yBot + fontSize * 0.06),
          r,
          py(yBot + fontSize * 0.06),
          r,
          py(yBot - fontSize * 0.14),
        );
        canvas.lineTo(r, py(yTop));
        canvas.strokePath();
      case '∩':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.04;
        canvas.moveTo(l, py(yBot));
        canvas.lineTo(l, py(yTop + fontSize * 0.14));
        canvas.curveTo(
          l,
          py(yTop - fontSize * 0.06),
          r,
          py(yTop - fontSize * 0.06),
          r,
          py(yTop + fontSize * 0.14),
        );
        canvas.lineTo(r, py(yBot));
        canvas.strokePath();
      case '⊂' || '⊆':
        final yTop = baselineTopDownY - fontSize * 0.54;
        final yBot = baselineTopDownY - fontSize * 0.12;
        canvas.moveTo(r, py(yTop));
        canvas.curveTo(l, py(yTop), l, py(yBot), r, py(yBot));
        if (symbol == '⊆') {
          final yBar = baselineTopDownY + fontSize * 0.04;
          canvas.moveTo(l, py(yBar));
          canvas.lineTo(r, py(yBar));
        }
        canvas.strokePath();
      case '∀':
        canvas.moveTo(l, py(t));
        canvas.lineTo(mx, py(baselineTopDownY));
        canvas.lineTo(r, py(t));
        canvas.moveTo(l + w * 0.22, py(my));
        canvas.lineTo(r - w * 0.22, py(my));
        canvas.strokePath();
      case '∃':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(t));
        canvas.lineTo(r, py(baselineTopDownY));
        canvas.lineTo(l, py(baselineTopDownY));
        canvas.moveTo(l + w * 0.10, py(my));
        canvas.lineTo(r, py(my));
        canvas.strokePath();
    }

    canvas.restoreContext();
  }
}

final class _PdfFractionBox extends _PdfMathBox {
  const _PdfFractionBox({
    required this.numerator,
    required this.denominator,
    required this.mathAxis,
    required this.barThickness,
    required this.barWidth,
    required this.outerPad,
    required this.numShiftUp,
    required this.denShiftDown,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final _PdfMathBox numerator;
  final _PdfMathBox denominator;
  final double mathAxis;
  final double barThickness;
  final double barWidth;
  final double outerPad;
  final double numShiftUp;
  final double denShiftDown;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final barLeft = originX + outerPad;
    final barPdfY = boxHeight - (baselineTopDownY - mathAxis);

    numerator.paint(
      canvas,
      originX: barLeft + (barWidth - numerator.width) * 0.5,
      baselineTopDownY: baselineTopDownY - numShiftUp,
      boxHeight: boxHeight,
      color: color,
    );
    denominator.paint(
      canvas,
      originX: barLeft + (barWidth - denominator.width) * 0.5,
      baselineTopDownY: baselineTopDownY + denShiftDown,
      boxHeight: boxHeight,
      color: color,
    );

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(barThickness);
    canvas.setLineCap(PdfLineCap.round);
    canvas.moveTo(barLeft, barPdfY);
    canvas.lineTo(barLeft + barWidth, barPdfY);
    canvas.strokePath();
    canvas.restoreContext();
  }
}

final class _PdfSqrtBox extends _PdfMathBox {
  const _PdfSqrtBox({
    required this.radicand,
    required this.index,
    required this.fontSize,
    required this.strokeW,
    required this.radTopOffset,
    required this.radBottomOffset,
    required this.hookLead,
    required this.hookDrop,
    required this.radicalW,
    required this.innerLeftPad,
    required this.rightPad,
    required this.indexExtraLeft,
    required this.indexBaselineAbove,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final _PdfMathBox radicand;
  final _PdfMathBox? index;
  final double fontSize;
  final double strokeW;
  final double radTopOffset;
  final double radBottomOffset;
  final double hookLead;
  final double hookDrop;
  final double radicalW;
  final double innerLeftPad;
  final double rightPad;
  final double indexExtraLeft;
  final double indexBaselineAbove;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final rx = originX + indexExtraLeft;
    final topY = baselineTopDownY - radTopOffset;
    final bottomY = baselineTopDownY + radBottomOffset;
    final midY = baselineTopDownY -
        math.max(fontSize * 0.24, (radTopOffset - radBottomOffset) * 0.35);
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(strokeW);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.miter);
    canvas.moveTo(rx, py(midY + fontSize * 0.04));
    canvas.lineTo(rx + hookLead, py(midY - fontSize * 0.03));
    canvas.lineTo(rx + hookLead + hookDrop, py(bottomY));
    canvas.lineTo(rx + radicalW, py(topY));
    canvas.lineTo(
      rx + radicalW + innerLeftPad + radicand.width + rightPad * 0.85,
      py(topY),
    );
    canvas.strokePath();
    canvas.restoreContext();

    if (index != null) {
      final indexX =
          (rx + hookLead + hookDrop * 0.45 - index!.width - fontSize * 0.04)
              .clamp(originX, rx + hookLead)
              .toDouble();
      index!.paint(
        canvas,
        originX: indexX,
        baselineTopDownY: baselineTopDownY - indexBaselineAbove,
        boxHeight: boxHeight,
        color: color,
      );
    }

    radicand.paint(
      canvas,
      originX: rx + radicalW + innerLeftPad,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );
  }
}

final class _PdfScriptBox extends _PdfMathBox {
  const _PdfScriptBox({
    required this.base,
    required this.superscript,
    required this.subscript,
    required this.gap,
    required this.supShift,
    required this.subShift,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final _PdfMathBox base;
  final _PdfMathBox? superscript;
  final _PdfMathBox? subscript;
  final double gap;
  final double supShift;
  final double subShift;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    base.paint(
      canvas,
      originX: originX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );
    final scriptX = originX + base.width + gap;
    superscript?.paint(
      canvas,
      originX: scriptX,
      baselineTopDownY: baselineTopDownY - supShift,
      boxHeight: boxHeight,
      color: color,
    );
    subscript?.paint(
      canvas,
      originX: scriptX,
      baselineTopDownY: baselineTopDownY + subShift,
      boxHeight: boxHeight,
      color: color,
    );
  }
}

final class _PdfDelimitedBox extends _PdfMathBox {
  const _PdfDelimitedBox({
    required this.left,
    required this.right,
    required this.body,
    required this.fontSize,
    required this.leftW,
    required this.rightW,
    required this.leftGap,
    required this.rightGap,
    required this.topExtent,
    required this.bottomExtent,
    required super.width,
    required super.ascent,
    required super.descent,
  });

  final String left;
  final String right;
  final _PdfMathBox body;
  final double fontSize;
  final double leftW;
  final double rightW;
  final double leftGap;
  final double rightGap;
  final double topExtent;
  final double bottomExtent;

  @override
  void paint(
    PdfGraphics canvas, {
    required double originX,
    required double baselineTopDownY,
    required double boxHeight,
    required PdfColor color,
  }) {
    final topY = baselineTopDownY - topExtent;
    final bottomY = baselineTopDownY + bottomExtent;

    if (leftW > 0.0) {
      _paintDelimiter(
        canvas,
        symbol: left.trim(),
        leftX: originX,
        rightX: originX + leftW,
        topY: topY,
        bottomY: bottomY,
        boxHeight: boxHeight,
        fontSize: fontSize,
        color: color,
      );
    }

    final bodyX = originX + leftW + leftGap;
    body.paint(
      canvas,
      originX: bodyX,
      baselineTopDownY: baselineTopDownY,
      boxHeight: boxHeight,
      color: color,
    );

    if (rightW > 0.0) {
      final rightStart = bodyX + body.width + rightGap;
      _paintDelimiter(
        canvas,
        symbol: right.trim(),
        leftX: rightStart,
        rightX: rightStart + rightW,
        topY: topY,
        bottomY: bottomY,
        boxHeight: boxHeight,
        fontSize: fontSize,
        color: color,
      );
    }
  }

  static void _paintDelimiter(
    PdfGraphics canvas, {
    required String symbol,
    required double leftX,
    required double rightX,
    required double topY,
    required double bottomY,
    required double boxHeight,
    required double fontSize,
    required PdfColor color,
  }) {
    final strokeW = math.max(0.85, fontSize * 0.065);
    final l = leftX + strokeW * 0.5;
    final r = rightX - strokeW * 0.5;
    final t = topY + strokeW * 0.5;
    final b = bottomY - strokeW * 0.5;
    final midX = (l + r) * 0.5;
    final midY = (t + b) * 0.5;
    final h = b - t;
    double py(double y) => boxHeight - y;

    canvas.saveContext();
    canvas.setStrokeColor(color);
    canvas.setLineWidth(strokeW);
    canvas.setLineCap(PdfLineCap.round);
    canvas.setLineJoin(PdfLineJoin.round);

    switch (symbol) {
      case '(':
        canvas.moveTo(r, py(t));
        canvas.curveTo(l, py(t + h * 0.22), l, py(b - h * 0.22), r, py(b));
        canvas.strokePath();
      case ')':
        canvas.moveTo(l, py(t));
        canvas.curveTo(r, py(t + h * 0.22), r, py(b - h * 0.22), l, py(b));
        canvas.strokePath();
      case '[':
        final stemX = l + (r - l) * 0.22;
        canvas.moveTo(r, py(t));
        canvas.lineTo(stemX, py(t));
        canvas.lineTo(stemX, py(b));
        canvas.lineTo(r, py(b));
        canvas.strokePath();
      case ']':
        final stemX = r - (r - l) * 0.22;
        canvas.moveTo(l, py(t));
        canvas.lineTo(stemX, py(t));
        canvas.lineTo(stemX, py(b));
        canvas.lineTo(l, py(b));
        canvas.strokePath();
      case '{':
        canvas.moveTo(r, py(t));
        canvas.curveTo(
          midX,
          py(t),
          midX,
          py(midY - h * 0.08),
          midX,
          py(midY - h * 0.05),
        );
        canvas.lineTo(l, py(midY));
        canvas.lineTo(midX, py(midY + h * 0.05));
        canvas.curveTo(
          midX,
          py(midY + h * 0.08),
          midX,
          py(b),
          r,
          py(b),
        );
        canvas.strokePath();
      case '}':
        canvas.moveTo(l, py(t));
        canvas.curveTo(
          midX,
          py(t),
          midX,
          py(midY - h * 0.08),
          midX,
          py(midY - h * 0.05),
        );
        canvas.lineTo(r, py(midY));
        canvas.lineTo(midX, py(midY + h * 0.05));
        canvas.curveTo(
          midX,
          py(midY + h * 0.08),
          midX,
          py(b),
          l,
          py(b),
        );
        canvas.strokePath();
      case '|':
        canvas.moveTo(midX, py(t));
        canvas.lineTo(midX, py(b));
        canvas.strokePath();
      case '||' || '‖':
        final off = math.max(1.4, (r - l) * 0.22);
        canvas.moveTo(midX - off, py(t));
        canvas.lineTo(midX - off, py(b));
        canvas.moveTo(midX + off, py(t));
        canvas.lineTo(midX + off, py(b));
        canvas.strokePath();
      case '⟨' || '<':
        canvas.moveTo(r, py(t));
        canvas.lineTo(l, py(midY));
        canvas.lineTo(r, py(b));
        canvas.strokePath();
      case '⟩' || '>':
        canvas.moveTo(l, py(t));
        canvas.lineTo(r, py(midY));
        canvas.lineTo(l, py(b));
        canvas.strokePath();
      default:
        canvas.moveTo(midX, py(t));
        canvas.lineTo(midX, py(b));
        canvas.strokePath();
    }

    canvas.restoreContext();
  }
}
