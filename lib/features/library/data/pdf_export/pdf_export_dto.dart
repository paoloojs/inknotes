// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';

import '../../../../core/document_model/document_model.dart';
import '../../../../core/ink_engine/ink_engine.dart';
import 'pdf_export_models.dart';

/// Margin in PostScript points added around whiteboard content bounds on export.
const double kWhiteboardExportMarginPt = 36.0;

/// Computes uniform-aspect-ratio PNG pixel dimensions for a PDF backdrop of
/// `[widthPt] × [heightPt]` points, capped at `<= 2400 × 3400` px and `<= 2.0x`
/// scale so wide landscape PDFs never deform.
(int, int) computePdfBackdropPngDimensions(double widthPt, double heightPt) {
  final safeW = math.max(1.0, widthPt.isFinite ? widthPt : 1.0);
  final safeH = math.max(1.0, heightPt.isFinite ? heightPt : 1.0);
  final scale = math.min(2.0, math.min(2400.0 / safeW, 3400.0 / safeH));
  return (
    math.max(1, (safeW * scale).round()),
    math.max(1, (safeH * scale).round()),
  );
}

/// Pure-Dart immutable payload transferred to the background PDF isolate.
/// Contains strictly primitives, `Uint8List`, pure-Dart enums, and pure-Dart
/// ink/page-object models — zero `dart:ui`, Flutter widgets, or `pdfrx` handles.
final class PdfBuildPayloadDto {
  const PdfBuildPayloadDto({
    required this.title,
    required this.includeTemplate,
    required this.includeBackgroundColor,
    required this.studyTapeMode,
    required this.whiteboardMultiPageTiling,
    required this.whiteboardTileWidthPt,
    required this.whiteboardTileHeightPt,
    required this.whiteboardTileOverlapPt,
    required this.pages,
    this.mathFontBytes,
  });

  final String title;
  final bool includeTemplate;
  final bool includeBackgroundColor;
  final PdfStudyTapeMode studyTapeMode;
  final bool whiteboardMultiPageTiling;
  final double whiteboardTileWidthPt;
  final double whiteboardTileHeightPt;
  final double whiteboardTileOverlapPt;
  final List<PreparedPdfPageDto> pages;

  /// Optional TrueType math font bytes (e.g. `STIXTwoMath-Regular.ttf`)
  /// preloaded on the main isolate for full Unicode LaTeX glyph rendering.
  final Uint8List? mathFontBytes;
}

sealed class PreparedPdfPageDto {
  const PreparedPdfPageDto({
    required this.widthPt,
    required this.heightPt,
    required this.rotationQuarterTurns,
  });

  final double widthPt;
  final double heightPt;
  final int rotationQuarterTurns;
}

final class RasterizedPdfPageDto extends PreparedPdfPageDto {
  const RasterizedPdfPageDto({
    required super.widthPt,
    required super.heightPt,
    required super.rotationQuarterTurns,
    required this.pngBytes,
  });

  final Uint8List pngBytes;
}

final class VectorPdfPageDto extends PreparedPdfPageDto {
  const VectorPdfPageDto({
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

/// Computes the tight axis-aligned bounding box of all non-empty [strokes]
/// and [objects] (supporting arbitrary negative and positive coordinates),
/// or `null` if there is no content.
Rect2D? computePdfContentBounds({
  required Iterable<Stroke> strokes,
  required Iterable<PageObject> objects,
}) {
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  var hasAny = false;

  void include(Rect2D r) {
    if (!r.left.isFinite ||
        !r.top.isFinite ||
        !r.right.isFinite ||
        !r.bottom.isFinite) {
      return;
    }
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

/// Formats a human-readable primary label for an [InternalLinkPageObject]
/// during PDF export, falling back gracefully when [link.label] is blank.
///
/// UI callers can supply [pageLabelBuilder] (e.g.
/// `AppLocalizations.of(context)!.internalLinkDefaultLabel`) to avoid hardcoded
/// fallback text.
String formatInternalLinkPdfLabel(
  InternalLinkPageObject link, {
  String Function(int pageNumber)? pageLabelBuilder,
}) {
  final trimmed = link.label.trim();
  if (trimmed.isNotEmpty) return trimmed;
  final pageIdx = link.targetPageIndex;
  if (pageIdx != null && pageIdx >= 0) {
    final pageNumber = pageIdx + 1;
    return pageLabelBuilder != null
        ? pageLabelBuilder(pageNumber)
        : 'p. $pageNumber';
  }
  final notebookTitle = link.targetNotebookTitle?.trim();
  if (notebookTitle != null && notebookTitle.isNotEmpty) {
    return notebookTitle;
  }
  return 'Link';
}

/// Formats an optional subtle secondary subtitle for cross-notebook
/// [InternalLinkPageObject] pills during PDF export, or `null` when not
/// applicable (same-notebook link or redundant with the primary label).
String? formatInternalLinkPdfSubtitle(
  InternalLinkPageObject link, {
  String Function(int pageNumber)? pageLabelBuilder,
}) {
  final notebookTitle = link.targetNotebookTitle?.trim();
  if (notebookTitle == null || notebookTitle.isEmpty) return null;
  final primary = formatInternalLinkPdfLabel(
    link,
    pageLabelBuilder: pageLabelBuilder,
  );
  if (primary == notebookTitle) return null;
  final pageIdx = link.targetPageIndex;
  if (pageIdx != null && pageIdx >= 0) {
    final pageNumber = pageIdx + 1;
    final defaultPageLabel = pageLabelBuilder != null
        ? pageLabelBuilder(pageNumber)
        : 'p. $pageNumber';
    if (primary != defaultPageLabel) {
      return '$notebookTitle \u00B7 p.$pageNumber';
    }
  }
  return notebookTitle;
}

/// Transforms [objects] according to [mode] for Study Tape export.
List<PageObject> applyStudyTapeMode(
  List<PageObject> objects,
  PdfStudyTapeMode mode,
) {
  return switch (mode) {
    PdfStudyTapeMode.currentState => objects,
    PdfStudyTapeMode.exclude =>
      objects.where((o) => o is! TapePageObject).toList(growable: false),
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

/// Normalizes an unbounded whiteboard [page] into a tight bounding-box PDF
/// page with [marginPt] padding on each side, translating all strokes and
/// objects from arbitrary negative/positive coordinates into positive PDF space.
VectorPdfPageDto prepareVectorWhiteboardPage(
  VectorPdfPageDto page, {
  double marginPt = kWhiteboardExportMarginPt,
}) {
  final bounds = computePdfContentBounds(
    strokes: page.strokes,
    objects: page.objects,
  );
  if (bounds == null) {
    return VectorPdfPageDto(
      widthPt: 595.0,
      heightPt: 842.0,
      style: page.style,
      strokes: const <Stroke>[],
      objects: const <PageObject>[],
      imageBytesByObjectId: page.imageBytesByObjectId,
      rotationQuarterTurns: 0,
      hasPdf: false,
      pdfBackdropPngBytes: null,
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

  return VectorPdfPageDto(
    widthPt: exportW,
    heightPt: exportH,
    style: page.style,
    strokes: List<Stroke>.unmodifiable(shiftedStrokes),
    objects: List<PageObject>.unmodifiable(shiftedObjects),
    imageBytesByObjectId: page.imageBytesByObjectId,
    rotationQuarterTurns: 0,
    hasPdf: false,
    pdfBackdropPngBytes: null,
    isWhiteboard: true,
  );
}

/// Splits an unbounded whiteboard [page] into content-aware printable tiles
/// of size [tileFormat] with [overlapPt] edge overlap, skipping completely
/// empty tiles. If the padded whiteboard fits within a single tile, falls
/// back to [prepareVectorWhiteboardPage].
List<VectorPdfPageDto> tileVectorWhiteboardPage(
  VectorPdfPageDto page, {
  PdfPageFormat tileFormat = PdfPageFormat.a4,
  double overlapPt = 18.0,
  double marginPt = kWhiteboardExportMarginPt,
}) {
  final bounds = computePdfContentBounds(
    strokes: page.strokes,
    objects: page.objects,
  );
  if (bounds == null) {
    return <VectorPdfPageDto>[
      VectorPdfPageDto(
        widthPt: tileFormat.width,
        heightPt: tileFormat.height,
        style: page.style,
        strokes: const <Stroke>[],
        objects: const <PageObject>[],
        imageBytesByObjectId: page.imageBytesByObjectId,
        rotationQuarterTurns: 0,
        hasPdf: false,
        pdfBackdropPngBytes: null,
        isWhiteboard: false,
      ),
    ];
  }

  final originX = bounds.left - marginPt;
  final originY = bounds.top - marginPt;
  final paddedW = bounds.width + marginPt * 2.0;
  final paddedH = bounds.height + marginPt * 2.0;

  if (paddedW <= tileFormat.width && paddedH <= tileFormat.height) {
    return <VectorPdfPageDto>[
      prepareVectorWhiteboardPage(page, marginPt: marginPt),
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

  final tiles = <VectorPdfPageDto>[];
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
        VectorPdfPageDto(
          widthPt: tileFormat.width,
          heightPt: tileFormat.height,
          style: page.style,
          strokes: List<Stroke>.unmodifiable(shiftedStrokes),
          objects: List<PageObject>.unmodifiable(shiftedObjects),
          imageBytesByObjectId: page.imageBytesByObjectId,
          rotationQuarterTurns: 0,
          hasPdf: false,
          pdfBackdropPngBytes: null,
          isWhiteboard: false,
        ),
      );
    }
  }

  if (tiles.isEmpty) {
    return <VectorPdfPageDto>[
      prepareVectorWhiteboardPage(page, marginPt: marginPt),
    ];
  }
  return tiles;
}

/// Expands a whiteboard [VectorPdfPageDto] into either multi-page printable
/// tiles or a single tightly-bounded sheet.
List<VectorPdfPageDto> expandWhiteboardDto(
  VectorPdfPageDto dto, {
  required bool multiPageTiling,
  required PdfPageFormat tileFormat,
  required double overlapPt,
}) {
  return multiPageTiling
      ? tileVectorWhiteboardPage(
          dto,
          tileFormat: tileFormat,
          overlapPt: overlapPt,
        )
      : <VectorPdfPageDto>[prepareVectorWhiteboardPage(dto)];
}
