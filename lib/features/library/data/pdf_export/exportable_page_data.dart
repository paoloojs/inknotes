import 'dart:io';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../editor/domain/page_model.dart';
import '../../../editor/domain/page_objects.dart';
import '../../domain/page_record.dart';
import '../library_repository.dart';
import 'pdf_export_dto.dart';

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
  }) =>
      computePdfContentBounds(strokes: strokes, objects: objects);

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
