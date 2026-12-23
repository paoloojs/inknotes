// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:path/path.dart' as p;

import '../../../../core/document_model/document_model.dart';
import '../../../../shared/platform/app_directories.dart';
import '../../../library/data/page_storage_service.dart';

/// Pure validation and sanitization helpers used by manifest sync to confine
/// IDs, asset keys, and sidecar image paths strictly within each notebook's
/// storage directory.
abstract final class ManifestSyncSecurity {
  /// Strips `fallbackAbsPath` on every [ImagePageObject] and confines
  /// `imageRelPath` strictly to `notebooks/<notebookId>/assets/<fileName>`.
  static ({PageSidecarData data, bool modified}) sanitizeSidecar(
    String notebookId,
    PageSidecarData sidecar,
  ) {
    var modified = false;
    final sanitizedObjects = <PageObject>[];
    for (final obj in sidecar.objects) {
      if (obj is ImagePageObject) {
        final confinedRelPath = sanitizeImageRelPath(
          notebookId,
          obj.imageRelPath,
        );
        if (obj.fallbackAbsPath != null ||
            confinedRelPath != obj.imageRelPath) {
          modified = true;
          sanitizedObjects.add(
            ImagePageObject(
              id: obj.id,
              x: obj.x,
              y: obj.y,
              width: obj.width,
              height: obj.height,
              zIndex: obj.zIndex,
              isLocked: obj.isLocked,
              rotationRadians: obj.rotationRadians,
              imageRelPath: confinedRelPath,
              fallbackAbsPath: null,
            ),
          );
        } else {
          sanitizedObjects.add(obj);
        }
      } else {
        sanitizedObjects.add(obj);
      }
    }
    if (!modified) {
      return (data: sidecar, modified: false);
    }
    return (
      data: PageSidecarData(
        objects: sanitizedObjects,
        rotationQuarterTurns: sidecar.rotationQuarterTurns,
        isBookmarked: sidecar.isBookmarked,
        outlineTitle: sidecar.outlineTitle,
        isConflictCopy: sidecar.isConflictCopy,
        conflictSourcePageIndex: sidecar.conflictSourcePageIndex,
      ),
      modified: true,
    );
  }

  /// Normalizes a sidecar image relative path so it can never escape
  /// `notebooks/<notebookId>/assets/<fileName>`.
  static String sanitizeImageRelPath(String notebookId, String rawPath) {
    if (rawPath.trim().isEmpty || rawPath.contains('\u0000')) {
      return '';
    }
    final segments = rawPath
        .split(RegExp(r'[/\\]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return '';
    final fileName = segments.last.trim();
    if (!isValidSingleId(fileName) || fileName.contains(':')) {
      return '';
    }
    return AppDirectories.normalizeRelativePath(
      PageStorageService.relativeImageAssetPath(notebookId, fileName),
    );
  }

  /// Validates and extracts a single safe filename from a manifest asset key
  /// (`<name>`, `assets/<name>`, or `notebooks/<notebookId>/assets/<name>`).
  static String extractSafeAssetFileName(
    String notebookId,
    String rawAssetKey,
  ) {
    final normalized = AppDirectories.normalizeRelativePath(rawAssetKey);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException('Invalid asset key: "$rawAssetKey"');
    }
    final segments = p.posix.split(normalized);
    if (segments.length == 1 && isValidSingleId(segments[0])) {
      return segments[0];
    }
    if (segments.length == 2 &&
        segments[0] == 'assets' &&
        isValidSingleId(segments[1])) {
      return segments[1];
    }
    if (segments.length == 4 &&
        segments[0] == 'notebooks' &&
        segments[1] == notebookId &&
        segments[2] == 'assets' &&
        isValidSingleId(segments[3])) {
      return segments[3];
    }
    throw FormatException(
      'Asset key escapes notebook assets directory: "$rawAssetKey"',
    );
  }

  /// Returns `true` when [value] is a safe single path segment (no traversal,
  /// separators, NUL bytes, or `.sqlite` suffix).
  static bool isValidSingleId(String value) {
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('\u0000') ||
        value.toLowerCase().contains('.sqlite')) {
      return false;
    }
    try {
      final normalized = AppDirectories.normalizeRelativePath(value);
      return normalized.isNotEmpty && !normalized.contains('/');
    } on FormatException {
      return false;
    }
  }

  /// Throws [FormatException] if [value] is not a valid single path segment.
  static void validateSingleId(String value, String label) {
    if (!isValidSingleId(value)) {
      throw FormatException('Invalid $label: "$value"');
    }
  }

  /// Returns `true` for transient, backup, corrupt, or database files that
  /// should never be hashed or synced from a notebook's `assets/` directory.
  static bool shouldIgnoreSyncAssetFile(String fileName) {
    final lower = fileName.toLowerCase();
    return fileName.isEmpty ||
        fileName.startsWith('.syncthing.') ||
        lower.endsWith('.tmp') ||
        lower.endsWith('.bak') ||
        lower.contains('.corrupt.') ||
        lower.contains('.sqlite');
  }
}
