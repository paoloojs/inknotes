// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:crypto/crypto.dart';

import '../../../../core/document_model/document_model.dart';
import '../../../../shared/platform/app_directories.dart';
import '../../../library/domain/folder.dart';
import '../../domain/inkpack_import_models.dart';
import 'inkpack_models.dart';

/// Pure-Dart security, validation, JSON parsing, sidecar sanitization, and
/// ordering helpers shared across `.inkpack` export and import pipelines.
abstract final class InkpackSecurity {
  /// Validates common import/inspect arguments before touching the filesystem.
  static void validateImportArgs({
    required String archiveFilePath,
    required int maxDecompressedBytes,
  }) {
    if (maxDecompressedBytes <= 0) {
      throw const InkpackException(
        'maxDecompressedBytes must be a positive integer.',
      );
    }
    if (archiveFilePath.trim().isEmpty) {
      throw const InkpackException('Archive path must not be empty.');
    }
  }

  /// Returns `true` if [path] references a SQLite database artifact that must
  /// never enter or leave an `.inkpack` archive.
  static bool isForbiddenSqlitePath(String path) =>
      path.toLowerCase().contains('.sqlite');

  /// Returns `true` if [fileName] is a transient backup/temp/corrupt file that
  /// should be excluded from portable asset bundles.
  static bool isIgnoredAssetFileName(String fileName) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.tmp') ||
        lower.endsWith('.bak') ||
        lower.contains('.corrupt.');
  }

  /// Rejects empty values, traversal dots, path separators, NUL bytes, or
  /// non-canonical segments.
  static void validateSingleSegment(String value, String label) {
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('\u0000')) {
      throw InkpackException('Invalid $label: "$value"');
    }
    try {
      final normalized = AppDirectories.normalizeRelativePath(value);
      if (normalized != value || normalized.contains('/')) {
        throw InkpackException('Invalid $label: "$value"');
      }
    } on FormatException catch (e) {
      throw InkpackException('Invalid $label "$value": ${e.message}');
    }
  }

  /// Strips host-specific `fallbackAbsPath` fields and normalizes relative
  /// image paths before writing a sidecar JSON into an `.inkpack` archive.
  static PageSidecarData sanitizeSidecarForExport(PageSidecarData sidecar) {
    final sanitizedObjects = <PageObject>[
      for (final obj in sidecar.objects)
        if (obj is ImagePageObject)
          ImagePageObject(
            id: obj.id,
            x: obj.x,
            y: obj.y,
            width: obj.width,
            height: obj.height,
            zIndex: obj.zIndex,
            isLocked: obj.isLocked,
            rotationRadians: obj.rotationRadians,
            imageRelPath: safeNormalizeRelPath(obj.imageRelPath),
            fallbackAbsPath: null,
          )
        else
          obj,
    ];
    return PageSidecarData(
      objects: sanitizedObjects,
      rotationQuarterTurns: sidecar.rotationQuarterTurns,
      isBookmarked: sidecar.isBookmarked,
      outlineTitle: sidecar.outlineTitle,
      isConflictCopy: sidecar.isConflictCopy,
      conflictSourcePageIndex: sidecar.conflictSourcePageIndex,
    );
  }

  /// Normalizes a relative POSIX path, returning an empty string if invalid.
  static String safeNormalizeRelPath(String rawPath) {
    if (rawPath.isEmpty) return '';
    try {
      return AppDirectories.normalizeRelativePath(rawPath);
    } on FormatException {
      return '';
    }
  }

  /// Computes a lowercase hex SHA-256 digest for an in-memory byte buffer.
  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// Verifies that [actualHex] matches [expectedHex] (case-insensitive) for
  /// [entryPath], throwing [InkpackException] on mismatch.
  static void verifySha256Digest(
    String actualHex,
    String expectedHex,
    String entryPath,
  ) {
    if (actualHex != expectedHex.toLowerCase()) {
      throw InkpackException(
        'SHA-256 checksum mismatch for "$entryPath" '
        '(expected $expectedHex, got $actualHex).',
      );
    }
  }

  /// Reads a required integer field from [map], throwing [InkpackException] if
  /// missing or non-integral.
  static int readRequiredInt(
    Map<String, Object?> map,
    String key,
    String source,
  ) {
    final value = map[key];
    if (value is int) return value;
    if (value is num && value == value.toInt()) return value.toInt();
    throw InkpackException('Missing or invalid integer "$key" in $source.');
  }

  /// Reads a required non-empty string field from [map].
  static String readRequiredString(
    Map<String, Object?> map,
    String key,
    String source,
  ) {
    final value = map[key];
    if (value is! String || value.isEmpty) {
      throw InkpackException('Missing or invalid string "$key" in $source.');
    }
    return value;
  }

  /// Parses an optional ISO-8601 timestamp string, defaulting `null` to UTC
  /// now while rejecting non-string or malformed values.
  static DateTime parseTimestamp(Object? raw, String key, String source) {
    if (raw == null) return DateTime.now().toUtc();
    if (raw is! String) {
      throw InkpackException('Invalid timestamp "$key" in $source.');
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw InkpackException(
        'Malformed ISO-8601 timestamp "$raw" for "$key" in $source.',
      );
    }
    return parsed;
  }

  /// Parses the `scope` string from `inkpack.json`.
  static InkpackScope parseScope(String scopeName) {
    if (scopeName == InkpackScope.notebook.name) {
      return InkpackScope.notebook;
    }
    if (scopeName == InkpackScope.fullLibrary.name) {
      return InkpackScope.fullLibrary;
    }
    throw InkpackException('Invalid inkpack scope: "$scopeName"');
  }

  /// Parses and deduplicates the `notebookIds` array from `inkpack.json`.
  static List<String> parseNotebookIds(Object? rawNotebookIds) {
    if (rawNotebookIds is! List<Object?>) {
      throw const InkpackException(
        'inkpack.json is missing a valid "notebookIds" array.',
      );
    }
    final notebookIds = <String>[];
    final seenNotebookIds = <String>{};
    for (final rawId in rawNotebookIds) {
      if (rawId is! String) {
        throw const InkpackException(
          'inkpack.json "notebookIds" must contain only strings.',
        );
      }
      validateSingleSegment(rawId, 'notebookId');
      if (!seenNotebookIds.add(rawId)) {
        throw InkpackException(
          'inkpack.json contains duplicate notebookId "$rawId".',
        );
      }
      notebookIds.add(rawId);
    }
    return notebookIds;
  }

  /// Parses and validates the optional `folders` array from `inkpack.json`.
  static List<InkpackStagedFolder> parseFoldersList(Object? rawFolders) {
    if (rawFolders == null) return const <InkpackStagedFolder>[];
    if (rawFolders is! List<Object?>) {
      throw const InkpackException(
        'inkpack.json "folders" field must be an array.',
      );
    }
    final out = <InkpackStagedFolder>[];
    for (final entry in rawFolders) {
      if (entry is! Map<String, Object?>) {
        throw const InkpackException(
          'inkpack.json "folders" entries must be objects.',
        );
      }
      final id = readRequiredString(entry, 'id', 'inkpack.json.folders');
      validateSingleSegment(id, 'folderId');
      final rawParentId = entry['parentId'];
      String? parentId;
      if (rawParentId != null) {
        if (rawParentId is! String) {
          throw const InkpackException(
            'Invalid "parentId" in inkpack.json folders.',
          );
        }
        validateSingleSegment(rawParentId, 'parentId');
        parentId = rawParentId;
      }
      final name = readRequiredString(
        entry,
        'name',
        'inkpack.json.folders',
      ).trim();
      if (name.isEmpty) {
        throw const InkpackException(
          'Folder name in inkpack.json must not be empty.',
        );
      }
      final colorArgb = (entry['colorArgb'] as num?)?.toInt() ?? 0xFF3B82F6;
      out.add(
        InkpackStagedFolder(
          id: id,
          parentId: parentId,
          name: name,
          colorArgb: colorArgb,
        ),
      );
    }
    return out;
  }

  /// Orders domain [Folder] records parent-first while tolerating orphans or
  /// cycles without infinite recursion.
  static List<Folder> sortDomainFoldersTopologically(List<Folder> folders) {
    final byId = <String, Folder>{for (final f in folders) f.id: f};
    final result = <Folder>[];
    final visited = <String>{};
    final visiting = <String>{};

    void visit(Folder folder) {
      if (visited.contains(folder.id) || !visiting.add(folder.id)) return;
      final parentId = folder.parentId;
      if (parentId != null && byId.containsKey(parentId)) {
        visit(byId[parentId]!);
      }
      visiting.remove(folder.id);
      visited.add(folder.id);
      result.add(folder);
    }

    for (final folder in folders) {
      visit(folder);
    }
    return result;
  }
}
