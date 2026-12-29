// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:path/path.dart' as p;

import '../../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/inkpack_import_models.dart';
import '../../domain/manifest_compatibility.dart';
import '../../domain/notebook_manifest.dart';
import '../elements_inkpack_codec.dart';
import 'inkpack_archive_extractor.dart';
import 'inkpack_models.dart';
import 'inkpack_page_validator.dart';
import 'inkpack_security.dart';
import 'inkpack_streaming_io.dart';

/// Top-level isolate entry point that extracts an `.inkpack` archive into
/// staging, validates every manifest, checksum, `INK1` binary, and sidecar,
/// and returns a ready-to-commit [InkpackStagedPlan].
InkpackStagedPlan runInkpackImportValidationIsolate(
  InkpackImportJobRequest request,
) {
  final stagedByPath = InkpackArchiveExtractor.extractAndStage(
    archiveFilePath: request.archiveFilePath,
    stagingDirPath: request.stagingDirPath,
    maxDecompressedBytes: request.maxDecompressedBytes,
    maxEntryCount: request.maxEntryCount,
  );
  return InkpackManifestValidator.validateStagedArchive(stagedByPath);
}

/// Parses and validates `inkpack.json` and each notebook's `manifest.json`,
/// `source.pdf`, image assets, and page payloads against staged archive files.
abstract final class InkpackManifestValidator {
  /// Validates a completely extracted archive map and produces an
  /// [InkpackStagedPlan].
  static InkpackStagedPlan validateStagedArchive(
    Map<String, InkpackStagedArchiveEntry> stagedByPath,
  ) {
    final rootMetaEntry = stagedByPath['inkpack.json'];
    if (rootMetaEntry == null) {
      throw const InkpackException('Archive is missing inkpack.json.');
    }
    final rootMeta = InkpackFileIo.decodeJsonMapFromFile(
      rootMetaEntry.diskPath,
      'inkpack.json',
    );

    final version = InkpackSecurity.readRequiredInt(
      rootMeta,
      'formatVersion',
      'inkpack.json',
    );
    if (version != InkpackFormatConstants.formatVersion) {
      throw InkpackException('Unsupported inkpack formatVersion: $version');
    }

    final scopeName = InkpackSecurity.readRequiredString(
      rootMeta,
      'scope',
      'inkpack.json',
    );
    final scope = InkpackSecurity.parseScope(scopeName);
    final parsedFolders = InkpackSecurity.parseFoldersList(rootMeta['folders']);
    final notebookIds = InkpackSecurity.parseNotebookIds(
      rootMeta['notebookIds'],
    );

    final validatedNotebooks = <InkpackStagedNotebook>[
      for (final notebookId in notebookIds)
        validateNotebookPackage(notebookId, stagedByPath),
    ];
    final validatedElements = ElementsInkpackCodec.validateStagedElements(
      stagedByPath,
    );

    return InkpackStagedPlan(
      scope: scope,
      folders: parsedFolders,
      notebooks: validatedNotebooks,
      elements: validatedElements,
    );
  }

  /// Validates a single notebook package under `notebooks/<notebookId>/`.
  static InkpackStagedNotebook validateNotebookPackage(
    String notebookId,
    Map<String, InkpackStagedArchiveEntry> stagedByPath,
  ) {
    final manifestPath = p.posix.join('notebooks', notebookId, 'manifest.json');
    final manifestEntry = stagedByPath[manifestPath];
    if (manifestEntry == null) {
      throw InkpackException(
        'Archive is missing manifest "$manifestPath" for notebook "$notebookId".',
      );
    }

    final manifest = InkpackFileIo.decodeJsonMapFromFile(
      manifestEntry.diskPath,
      manifestPath,
    );
    final schemaVersion = InkpackSecurity.readRequiredInt(
      manifest,
      'schemaVersion',
      manifestPath,
    );
    final compat = ManifestCompatibility.checkRawJson(manifest);
    if (!compat.isSupported) {
      throw UnsupportedFormatVersionException(
        foundVersion:
            compat.foundVersion ?? (NotebookManifest.currentReaderVersion + 1),
        maxSupportedVersion:
            compat.maxSupportedVersion ?? NotebookManifest.currentReaderVersion,
        formatName: 'NotebookManifest',
      );
    }
    if (schemaVersion < 1) {
      throw InkpackException(
        'Invalid manifest schemaVersion $schemaVersion in "$manifestPath".',
      );
    }

    final declaredId = InkpackSecurity.readRequiredString(
      manifest,
      'notebookId',
      manifestPath,
    );
    if (declaredId != notebookId) {
      throw InkpackException(
        'Manifest notebookId "$declaredId" does not match path "$notebookId".',
      );
    }

    final title = InkpackSecurity.readRequiredString(
      manifest,
      'title',
      manifestPath,
    ).trim();
    if (title.isEmpty) {
      throw InkpackException('Manifest "$manifestPath" has an empty title.');
    }

    final folderId = _parseOptionalFolderId(manifest['folderId'], manifestPath);
    final folderPath = _parseOptionalFolderPath(
      manifest['folderPath'],
      manifestPath,
    );

    final rawNotebookType = manifest['notebookType'];
    final notebookType = NotebookType.fromStorageName(
      rawNotebookType is String ? rawNotebookType : null,
    );
    final rawCoverColor = manifest['coverColorArgb'];
    final coverColorArgb = (rawCoverColor is num && rawCoverColor.isFinite)
        ? rawCoverColor.toInt()
        : 0xFF1E293B;
    final rawDefaultTemplate = manifest['defaultTemplate'];
    final defaultTemplate = PaperTemplate.fromStorageName(
      rawDefaultTemplate is String ? rawDefaultTemplate : null,
    );
    final rawDefaultBackground = manifest['defaultBackground'];
    final defaultBackground = PageBackground.fromStorageName(
      rawDefaultBackground is String ? rawDefaultBackground : null,
    );
    final isFavorite = manifest['isFavorite'] is bool
        ? manifest['isFavorite']! as bool
        : false;
    final isPinned = manifest['isPinned'] is bool
        ? manifest['isPinned']! as bool
        : false;
    final createdAt = InkpackSecurity.parseTimestamp(
      manifest['createdAt'],
      'createdAt',
      manifestPath,
    );
    final updatedAt = InkpackSecurity.parseTimestamp(
      manifest['updatedAt'],
      'updatedAt',
      manifestPath,
    );

    final stagedSourcePdfPath = _validateSourcePdf(
      notebookId: notebookId,
      manifestPath: manifestPath,
      rawPdfHash: manifest['sourcePdfSha256'],
      stagedByPath: stagedByPath,
    );
    final stagedAssetsByFileName = _validateAssets(
      notebookId: notebookId,
      manifestPath: manifestPath,
      rawAssetHashes: manifest['assetHashes'],
      stagedByPath: stagedByPath,
    );
    final validatedPages = InkpackPageValidator.validatePages(
      notebookId: notebookId,
      manifestPath: manifestPath,
      rawPages: manifest['pages'],
      stagedByPath: stagedByPath,
    );

    return InkpackStagedNotebook(
      notebookId: notebookId,
      title: title,
      folderId: folderId,
      folderPath: folderPath,
      notebookType: notebookType,
      coverColorArgb: coverColorArgb,
      defaultTemplate: defaultTemplate,
      defaultBackground: defaultBackground,
      isFavorite: isFavorite,
      isPinned: isPinned,
      createdAt: createdAt,
      updatedAt: updatedAt,
      stagedSourcePdfPath: stagedSourcePdfPath,
      pages: validatedPages,
      stagedAssetsByFileName: stagedAssetsByFileName,
    );
  }

  static String? _parseOptionalFolderId(
    Object? rawFolderId,
    String manifestPath,
  ) {
    if (rawFolderId == null) return null;
    if (rawFolderId is! String) {
      throw InkpackException('Invalid "folderId" in "$manifestPath".');
    }
    InkpackSecurity.validateSingleSegment(rawFolderId, 'folderId');
    return rawFolderId;
  }

  static List<String> _parseOptionalFolderPath(
    Object? rawFolderPath,
    String manifestPath,
  ) {
    final folderPath = <String>[];
    if (rawFolderPath == null) return folderPath;
    if (rawFolderPath is! List<Object?>) {
      throw InkpackException('Invalid "folderPath" in "$manifestPath".');
    }
    for (final segment in rawFolderPath) {
      if (segment is! String || segment.trim().isEmpty) {
        throw InkpackException(
          'Invalid folder name in "folderPath" of "$manifestPath".',
        );
      }
      folderPath.add(segment.trim());
    }
    return folderPath;
  }

  static String? _validateSourcePdf({
    required String notebookId,
    required String manifestPath,
    required Object? rawPdfHash,
    required Map<String, InkpackStagedArchiveEntry> stagedByPath,
  }) {
    if (rawPdfHash != null && rawPdfHash is! String) {
      throw InkpackException('Invalid "sourcePdfSha256" in "$manifestPath".');
    }
    final pdfEntryPath = p.posix.join('notebooks', notebookId, 'source.pdf');
    if (rawPdfHash is String && rawPdfHash.isNotEmpty) {
      final entry = stagedByPath[pdfEntryPath];
      if (entry == null) {
        throw InkpackException(
          'Missing "$pdfEntryPath" declared in "$manifestPath".',
        );
      }
      InkpackSecurity.verifySha256Digest(
        entry.sha256Hex,
        rawPdfHash,
        pdfEntryPath,
      );
      return entry.diskPath;
    }
    if (stagedByPath.containsKey(pdfEntryPath)) {
      throw InkpackException(
        'Archive contains unverified "$pdfEntryPath" without sourcePdfSha256.',
      );
    }
    return null;
  }

  static Map<String, String> _validateAssets({
    required String notebookId,
    required String manifestPath,
    required Object? rawAssetHashes,
    required Map<String, InkpackStagedArchiveEntry> stagedByPath,
  }) {
    final stagedAssetsByFileName = <String, String>{};
    if (rawAssetHashes == null) return stagedAssetsByFileName;
    if (rawAssetHashes is! Map<String, Object?>) {
      throw InkpackException('Invalid "assetHashes" in "$manifestPath".');
    }
    for (final entry in rawAssetHashes.entries) {
      final fileName = entry.key;
      final expectedHash = entry.value;
      InkpackSecurity.validateSingleSegment(fileName, 'asset fileName');
      if (InkpackSecurity.isForbiddenSqlitePath(fileName) ||
          InkpackSecurity.isIgnoredAssetFileName(fileName)) {
        throw InkpackException(
          'Disallowed asset fileName "$fileName" in "$manifestPath".',
        );
      }
      if (expectedHash is! String || expectedHash.isEmpty) {
        throw InkpackException(
          'Invalid SHA-256 hash for asset "$fileName" in "$manifestPath".',
        );
      }
      final assetPath = p.posix.join(
        'notebooks',
        notebookId,
        'assets',
        fileName,
      );
      final stagedAsset = stagedByPath[assetPath];
      if (stagedAsset == null) {
        throw InkpackException(
          'Missing asset "$assetPath" declared in "$manifestPath".',
        );
      }
      InkpackSecurity.verifySha256Digest(
        stagedAsset.sha256Hex,
        expectedHash,
        assetPath,
      );
      stagedAssetsByFileName[fileName] = stagedAsset.diskPath;
    }
    return stagedAssetsByFileName;
  }
}
