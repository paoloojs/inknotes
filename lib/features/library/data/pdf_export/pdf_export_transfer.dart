// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:isolate';
import 'dart:typed_data';

import '../../../../core/document_model/document_model.dart';
import '../../../../core/ink_engine/ink_engine.dart';
import 'pdf_export_dto.dart';
import 'pdf_export_models.dart';

/// Zero-copy [TransferableTypedData] envelope for transferring
/// [PdfBuildPayloadDto] binary buffers (PNG backdrops, raster pages, embedded
/// images, and bundled math fonts) across `Isolate.run` without cloning RAM.
final class TransferablePdfBuildPayload {
  const TransferablePdfBuildPayload({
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
  final List<TransferablePdfPageDto> pages;
  final TransferableTypedData? mathFontBytes;

  /// Packs [payload] by wrapping all [Uint8List] buffers in
  /// [TransferableTypedData] for zero-copy isolate handoff.
  static TransferablePdfBuildPayload pack(PdfBuildPayloadDto payload) =>
      TransferablePdfBuildPayload(
        title: payload.title,
        includeTemplate: payload.includeTemplate,
        includeBackgroundColor: payload.includeBackgroundColor,
        studyTapeMode: payload.studyTapeMode,
        whiteboardMultiPageTiling: payload.whiteboardMultiPageTiling,
        whiteboardTileWidthPt: payload.whiteboardTileWidthPt,
        whiteboardTileHeightPt: payload.whiteboardTileHeightPt,
        whiteboardTileOverlapPt: payload.whiteboardTileOverlapPt,
        pages: <TransferablePdfPageDto>[
          for (final page in payload.pages)
            switch (page) {
              RasterizedPdfPageDto() => TransferableRasterizedPdfPageDto(
                widthPt: page.widthPt,
                heightPt: page.heightPt,
                rotationQuarterTurns: page.rotationQuarterTurns,
                pngBytes: TransferableTypedData.fromList(<Uint8List>[
                  page.pngBytes,
                ]),
              ),
              VectorPdfPageDto() => TransferableVectorPdfPageDto(
                widthPt: page.widthPt,
                heightPt: page.heightPt,
                style: page.style,
                strokes: page.strokes,
                objects: page.objects,
                imageBytesByObjectId: <String, TransferableTypedData>{
                  for (final entry in page.imageBytesByObjectId.entries)
                    entry.key: TransferableTypedData.fromList(<Uint8List>[
                      entry.value,
                    ]),
                },
                rotationQuarterTurns: page.rotationQuarterTurns,
                hasPdf: page.hasPdf,
                pdfBackdropPngBytes: page.pdfBackdropPngBytes == null
                    ? null
                    : TransferableTypedData.fromList(<Uint8List>[
                        page.pdfBackdropPngBytes!,
                      ]),
                isWhiteboard: page.isWhiteboard,
              ),
            },
        ],
        mathFontBytes: payload.mathFontBytes == null
            ? null
            : TransferableTypedData.fromList(<Uint8List>[
                payload.mathFontBytes!,
              ]),
      );

  /// Materializes all [TransferableTypedData] handles inside the worker isolate
  /// back into a standard [PdfBuildPayloadDto].
  PdfBuildPayloadDto materialize() => PdfBuildPayloadDto(
    title: title,
    includeTemplate: includeTemplate,
    includeBackgroundColor: includeBackgroundColor,
    studyTapeMode: studyTapeMode,
    whiteboardMultiPageTiling: whiteboardMultiPageTiling,
    whiteboardTileWidthPt: whiteboardTileWidthPt,
    whiteboardTileHeightPt: whiteboardTileHeightPt,
    whiteboardTileOverlapPt: whiteboardTileOverlapPt,
    pages: <PreparedPdfPageDto>[for (final page in pages) page.materialize()],
    mathFontBytes: mathFontBytes?.materialize().asUint8List(),
  );
}

sealed class TransferablePdfPageDto {
  const TransferablePdfPageDto({
    required this.widthPt,
    required this.heightPt,
    required this.rotationQuarterTurns,
  });

  final double widthPt;
  final double heightPt;
  final int rotationQuarterTurns;

  PreparedPdfPageDto materialize();
}

final class TransferableRasterizedPdfPageDto extends TransferablePdfPageDto {
  const TransferableRasterizedPdfPageDto({
    required super.widthPt,
    required super.heightPt,
    required super.rotationQuarterTurns,
    required this.pngBytes,
  });

  final TransferableTypedData pngBytes;

  @override
  RasterizedPdfPageDto materialize() => RasterizedPdfPageDto(
    widthPt: widthPt,
    heightPt: heightPt,
    rotationQuarterTurns: rotationQuarterTurns,
    pngBytes: pngBytes.materialize().asUint8List(),
  );
}

final class TransferableVectorPdfPageDto extends TransferablePdfPageDto {
  const TransferableVectorPdfPageDto({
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
  final Map<String, TransferableTypedData> imageBytesByObjectId;
  final bool hasPdf;
  final TransferableTypedData? pdfBackdropPngBytes;
  final bool isWhiteboard;

  @override
  VectorPdfPageDto materialize() => VectorPdfPageDto(
    widthPt: widthPt,
    heightPt: heightPt,
    style: style,
    strokes: strokes,
    objects: objects,
    imageBytesByObjectId: <String, Uint8List>{
      for (final entry in imageBytesByObjectId.entries)
        entry.key: entry.value.materialize().asUint8List(),
    },
    rotationQuarterTurns: rotationQuarterTurns,
    hasPdf: hasPdf,
    pdfBackdropPngBytes: pdfBackdropPngBytes?.materialize().asUint8List(),
    isWhiteboard: isWhiteboard,
  );
}
