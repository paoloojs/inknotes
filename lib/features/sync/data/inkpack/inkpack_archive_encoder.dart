// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../../../core/document_model/document_model.dart';
import '../elements_inkpack_codec.dart';
import 'inkpack_models.dart';
import 'inkpack_security.dart';
import 'inkpack_streaming_io.dart';

/// Top-level isolate entry point that encodes an `.inkpack` archive directly
/// from disk files to [InkpackExportJobRequest.outputTempPath] in constant
/// memory.
InkpackExportJobSummary runInkpackExportIsolate(
  InkpackExportJobRequest request,
) => InkpackArchiveEncoder.encode(request);

/// Pure-Dart background-isolate encoder for streaming `.inkpack` ZIP archives.
abstract final class InkpackArchiveEncoder {
  /// Encodes [request] into a streamed ZIP file on disk and returns its
  /// summary counts and total byte length.
  static InkpackExportJobSummary encode(InkpackExportJobRequest request) {
    final outputFile = File(request.outputTempPath);
    var succeeded = false;
    var totalPageCount = 0;
    var totalAssetCount = 0;
    var totalElementsCount = 0;

    final output = OutputFileStream(
      request.outputTempPath,
      bufferSize: InkpackFormatConstants.ioBufferSize,
    );
    try {
      final encoder = ZipEncoder(streamed: true);
      encoder.startEncode(output, level: DeflateLevel.bestSpeed);

      InkpackFileIo.addUtf8Entry(
        encoder,
        'inkpack.json',
        jsonEncode(_buildRootMetadataJson(request)),
      );

      for (final notebook in request.notebooks) {
        final counts = _encodeNotebookPackage(encoder, notebook);
        totalPageCount += counts.pageCount;
        totalAssetCount += counts.assetCount;
      }

      if (request.elements.isNotEmpty) {
        totalElementsCount = ElementsInkpackCodec.encodeToZip(
          encoder,
          request.elements,
          exportedAtIso: request.exportedAtIso,
        );
      }

      encoder.endEncode();
      succeeded = true;
    } on InkpackException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException('Failed to encode .inkpack archive: $e');
    } finally {
      output.closeSync();
      if (!succeeded) {
        InkpackFileIo.tryDeleteFileSync(outputFile);
      }
    }

    final totalBytes = outputFile.lengthSync();
    return InkpackExportJobSummary(
      notebookCount: request.notebooks.length,
      pageCount: totalPageCount,
      assetCount: totalAssetCount,
      totalBytes: totalBytes,
      elementsCount: totalElementsCount,
    );
  }

  static Map<String, Object?> _buildRootMetadataJson(
    InkpackExportJobRequest request,
  ) => <String, Object?>{
    'formatVersion': InkpackFormatConstants.formatVersion,
    'scope': request.scopeName,
    'exportedAt': request.exportedAtIso,
    'folders': <Map<String, Object?>>[
      for (final folder in request.folders)
        <String, Object?>{
          'id': folder.id,
          'parentId': folder.parentId,
          'name': folder.name,
          'colorArgb': folder.colorArgb,
          'createdAt': folder.createdAtIso,
          'updatedAt': folder.updatedAtIso,
        },
    ],
    'notebookIds': <String>[for (final nb in request.notebooks) nb.notebookId],
  };

  static ({int pageCount, int assetCount}) _encodeNotebookPackage(
    ZipEncoder encoder,
    InkpackExportNotebookDto notebook,
  ) {
    InkpackSecurity.validateSingleSegment(notebook.notebookId, 'notebookId');

    // Optional source.pdf streamed directly from disk.
    String? sourcePdfSha256;
    if (notebook.sourcePdfDiskPath != null) {
      final pdfFile = File(notebook.sourcePdfDiskPath!);
      if (pdfFile.existsSync()) {
        sourcePdfSha256 = InkpackFileIo.sha256FileSync(pdfFile);
        InkpackFileIo.addDiskFileEntry(
          encoder,
          pdfFile,
          p.posix.join('notebooks', notebook.notebookId, 'source.pdf'),
        );
      }
    }

    // Active pages (.ink streamed from disk + sanitized .json sidecars).
    final pageManifests = <Map<String, Object?>>[];
    for (final page in notebook.pages) {
      pageManifests.add(_encodePage(encoder, notebook.notebookId, page));
    }

    // Assets streamed directly from disk.
    final assetHashes = <String, String>{};
    var assetCount = 0;
    for (final asset in notebook.assets) {
      InkpackSecurity.validateSingleSegment(asset.fileName, 'asset fileName');
      if (InkpackSecurity.isIgnoredAssetFileName(asset.fileName) ||
          InkpackSecurity.isForbiddenSqlitePath(asset.fileName)) {
        continue;
      }
      final assetFile = File(asset.diskPath);
      if (!assetFile.existsSync()) continue;
      assetHashes[asset.fileName] = InkpackFileIo.sha256FileSync(assetFile);
      InkpackFileIo.addDiskFileEntry(
        encoder,
        assetFile,
        p.posix.join(
          'notebooks',
          notebook.notebookId,
          'assets',
          asset.fileName,
        ),
      );
      assetCount++;
    }

    final manifestJson = <String, Object?>{
      'schemaVersion': InkpackFormatConstants.manifestSchemaVersion,
      'notebookId': notebook.notebookId,
      'title': notebook.title,
      'folderId': notebook.folderId,
      'folderPath': notebook.folderPath,
      'notebookType': notebook.notebookTypeName,
      'coverColorArgb': notebook.coverColorArgb,
      'defaultTemplate': notebook.defaultTemplateName,
      'defaultBackground': notebook.defaultBackgroundName,
      'sourcePdfSha256': sourcePdfSha256,
      'isFavorite': notebook.isFavorite,
      'isPinned': notebook.isPinned,
      'createdAt': notebook.createdAtIso,
      'updatedAt': notebook.updatedAtIso,
      'pages': pageManifests,
      'assetHashes': assetHashes,
    };

    InkpackFileIo.addUtf8Entry(
      encoder,
      p.posix.join('notebooks', notebook.notebookId, 'manifest.json'),
      jsonEncode(manifestJson),
    );

    return (pageCount: notebook.pages.length, assetCount: assetCount);
  }

  static Map<String, Object?> _encodePage(
    ZipEncoder encoder,
    String notebookId,
    InkpackExportPageDto page,
  ) {
    InkpackSecurity.validateSingleSegment(page.id, 'pageId');

    String? inkSha256;
    if (page.inkDiskPath != null) {
      final inkFile = File(page.inkDiskPath!);
      if (inkFile.existsSync() && inkFile.lengthSync() > 0) {
        inkSha256 = InkpackFileIo.sha256FileSync(inkFile);
        InkpackFileIo.addDiskFileEntry(
          encoder,
          inkFile,
          p.posix.join('notebooks', notebookId, 'pages', '${page.id}.ink'),
        );
      }
    }

    String? sidecarSha256;
    if (page.sidecarDiskPath != null) {
      final sidecarFile = File(page.sidecarDiskPath!);
      if (sidecarFile.existsSync()) {
        final rawSidecar = sidecarFile.readAsStringSync();
        if (rawSidecar.trim().isNotEmpty) {
          final parsedSidecar = PageSidecarData.decodeJson(rawSidecar);
          final sanitizedSidecar = InkpackSecurity.sanitizeSidecarForExport(
            parsedSidecar,
          );
          if (!sanitizedSidecar.isEmpty) {
            final encodedBytes = Uint8List.fromList(
              utf8.encode(sanitizedSidecar.encodeJson()),
            );
            sidecarSha256 = InkpackSecurity.sha256Hex(encodedBytes);
            InkpackFileIo.addBytesEntry(
              encoder,
              p.posix.join('notebooks', notebookId, 'pages', '${page.id}.json'),
              encodedBytes,
            );
          }
        }
      }
    }

    return <String, Object?>{
      'id': page.id,
      'pageIndex': page.pageIndex,
      'widthPt': page.widthPt,
      'heightPt': page.heightPt,
      'templateType': page.templateName,
      'backgroundType': page.backgroundName,
      'pdfPageNumber': page.pdfPageNumber,
      'inkSha256': inkSha256,
      'sidecarSha256': sidecarSha256,
      'createdAt': page.createdAtIso,
      'updatedAt': page.updatedAtIso,
    };
  }
}
