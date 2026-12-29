// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/document_model/document_model.dart';
import '../../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../domain/inkpack_import_models.dart';
import 'inkpack_models.dart';
import 'inkpack_security.dart';

/// Validates per-page manifest metadata, SHA-256 checksums, `INK1` binary
/// payloads, and `.json` sidecar payloads for a staged `.inkpack` notebook.
abstract final class InkpackPageValidator {
  /// Validates every page entry in [rawPages] against [stagedByPath] and
  /// returns them sorted ascending by `pageIndex`.
  static List<InkpackStagedPage> validatePages({
    required String notebookId,
    required String manifestPath,
    required Object? rawPages,
    required Map<String, InkpackStagedArchiveEntry> stagedByPath,
  }) {
    if (rawPages is! List<Object?>) {
      throw InkpackException(
        'Manifest "$manifestPath" is missing a valid "pages" array.',
      );
    }

    final validatedPages = <InkpackStagedPage>[];
    final seenPageIds = <String>{};

    for (final rawPage in rawPages) {
      validatedPages.add(
        _validateSinglePage(
          notebookId: notebookId,
          manifestPath: manifestPath,
          rawPage: rawPage,
          seenPageIds: seenPageIds,
          stagedByPath: stagedByPath,
        ),
      );
    }

    validatedPages.sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
    return validatedPages;
  }

  static InkpackStagedPage _validateSinglePage({
    required String notebookId,
    required String manifestPath,
    required Object? rawPage,
    required Set<String> seenPageIds,
    required Map<String, InkpackStagedArchiveEntry> stagedByPath,
  }) {
    if (rawPage is! Map<String, Object?>) {
      throw InkpackException('Invalid page entry in "$manifestPath".');
    }
    final pageId = InkpackSecurity.readRequiredString(
      rawPage,
      'id',
      manifestPath,
    );
    InkpackSecurity.validateSingleSegment(pageId, 'pageId');
    if (!seenPageIds.add(pageId)) {
      throw InkpackException('Duplicate pageId "$pageId" in "$manifestPath".');
    }

    final pageIndex = InkpackSecurity.readRequiredInt(
      rawPage,
      'pageIndex',
      manifestPath,
    );
    if (pageIndex < 0) {
      throw InkpackException(
        'Negative pageIndex ($pageIndex) for page "$pageId" in "$manifestPath".',
      );
    }

    final rawWidthPt = rawPage['widthPt'];
    final rawHeightPt = rawPage['heightPt'];
    final widthPt = rawWidthPt == null
        ? 595.0
        : (rawWidthPt is num ? rawWidthPt.toDouble() : double.nan);
    final heightPt = rawHeightPt == null
        ? 842.0
        : (rawHeightPt is num ? rawHeightPt.toDouble() : double.nan);
    if (!widthPt.isFinite ||
        widthPt <= 0 ||
        !heightPt.isFinite ||
        heightPt <= 0) {
      throw InkpackException(
        'Invalid dimensions ($widthPt x $heightPt) for page "$pageId".',
      );
    }

    final rawTemplate = rawPage['templateType'];
    final templateType = PaperTemplate.fromStorageName(
      rawTemplate is String ? rawTemplate : null,
    );
    final rawBackground = rawPage['backgroundType'];
    final backgroundType = PageBackground.fromStorageName(
      rawBackground is String ? rawBackground : null,
    );
    final rawPdfPage = rawPage['pdfPageNumber'];
    final pdfPageNumber = (rawPdfPage is num && rawPdfPage.isFinite)
        ? rawPdfPage.toInt()
        : null;
    final pageCreatedAt = InkpackSecurity.parseTimestamp(
      rawPage['createdAt'],
      'pages[$pageId].createdAt',
      manifestPath,
    );
    final pageUpdatedAt = InkpackSecurity.parseTimestamp(
      rawPage['updatedAt'],
      'pages[$pageId].updatedAt',
      manifestPath,
    );

    final stagedInkPath = _validateInkPayload(
      notebookId: notebookId,
      pageId: pageId,
      manifestPath: manifestPath,
      rawInkHash: rawPage['inkSha256'],
      stagedByPath: stagedByPath,
    );
    final sidecar = _validateSidecarPayload(
      notebookId: notebookId,
      pageId: pageId,
      manifestPath: manifestPath,
      rawSidecarHash: rawPage['sidecarSha256'],
      stagedByPath: stagedByPath,
    );

    return InkpackStagedPage(
      id: pageId,
      pageIndex: pageIndex,
      widthPt: widthPt,
      heightPt: heightPt,
      templateType: templateType,
      backgroundType: backgroundType,
      pdfPageNumber: pdfPageNumber,
      createdAt: pageCreatedAt,
      updatedAt: pageUpdatedAt,
      stagedInkPath: stagedInkPath,
      sidecar: sidecar,
    );
  }

  static String? _validateInkPayload({
    required String notebookId,
    required String pageId,
    required String manifestPath,
    required Object? rawInkHash,
    required Map<String, InkpackStagedArchiveEntry> stagedByPath,
  }) {
    if (rawInkHash != null && rawInkHash is! String) {
      throw InkpackException(
        'Invalid "inkSha256" for page "$pageId" in "$manifestPath".',
      );
    }
    final inkPath = p.posix.join(
      'notebooks',
      notebookId,
      'pages',
      '$pageId.ink',
    );
    if (rawInkHash is String && rawInkHash.isNotEmpty) {
      final stagedInk = stagedByPath[inkPath];
      if (stagedInk == null) {
        throw InkpackException(
          'Missing ink payload "$inkPath" declared in "$manifestPath".',
        );
      }
      InkpackSecurity.verifySha256Digest(
        stagedInk.sha256Hex,
        rawInkHash,
        inkPath,
      );
      try {
        final inkBytes = File(stagedInk.diskPath).readAsBytesSync();
        InkBinaryCodec.decodeZlib(inkBytes);
      } on UnsupportedFormatVersionException {
        rethrow;
      } on Object catch (e) {
        throw InkpackException(
          'Corrupt or invalid INK1 payload "$inkPath": $e',
        );
      }
      return stagedInk.diskPath;
    }
    if (stagedByPath.containsKey(inkPath)) {
      throw InkpackException(
        'Archive contains unverified "$inkPath" without inkSha256.',
      );
    }
    return null;
  }

  static PageSidecarData? _validateSidecarPayload({
    required String notebookId,
    required String pageId,
    required String manifestPath,
    required Object? rawSidecarHash,
    required Map<String, InkpackStagedArchiveEntry> stagedByPath,
  }) {
    if (rawSidecarHash != null && rawSidecarHash is! String) {
      throw InkpackException(
        'Invalid "sidecarSha256" for page "$pageId" in "$manifestPath".',
      );
    }
    final sidecarPath = p.posix.join(
      'notebooks',
      notebookId,
      'pages',
      '$pageId.json',
    );
    if (rawSidecarHash is String && rawSidecarHash.isNotEmpty) {
      final stagedSidecar = stagedByPath[sidecarPath];
      if (stagedSidecar == null) {
        throw InkpackException(
          'Missing sidecar "$sidecarPath" declared in "$manifestPath".',
        );
      }
      InkpackSecurity.verifySha256Digest(
        stagedSidecar.sha256Hex,
        rawSidecarHash,
        sidecarPath,
      );
      try {
        final rawBytes = File(stagedSidecar.diskPath).readAsBytesSync();
        final rawJson = utf8.decode(rawBytes);
        return PageSidecarData.decodeJson(rawJson);
      } on Object catch (e) {
        throw InkpackException(
          'Corrupt or invalid sidecar JSON "$sidecarPath": $e',
        );
      }
    }
    if (stagedByPath.containsKey(sidecarPath)) {
      throw InkpackException(
        'Archive contains unverified "$sidecarPath" without sidecarSha256.',
      );
    }
    return null;
  }
}
