// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';
import 'notebook_manifest.dart';

/// Pure-Dart path helpers and strict confinement validators for immutable,
/// content-addressed remote page blobs (`notebooks/<nb>/pages/<pg>.<hash>.ink`
/// and `.json`) with 100% fallback compatibility for legacy v1 page paths.
abstract final class SyncBlobPaths {
  static const int _hashPrefixLength = 16;
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _blobHashSegmentPattern = RegExp(r'^[0-9a-f]{16,64}$');
  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:');

  /// Builds the immutable content-addressed remote path for a page's `.ink`
  /// payload: `notebooks/<notebookId>/pages/<pageId>.<sha16>.ink`.
  static String pageInkBlobPath(
    String notebookId,
    String pageId,
    String sha256Hex,
  ) {
    final safeNb = _validateSingleSegment(notebookId, 'notebookId');
    final safePg = _validateSingleSegment(pageId, 'pageId');
    final hashPrefix = _validateAndShortenSha256(sha256Hex, 'inkSha256');
    return p.posix.join(
      'notebooks',
      safeNb,
      'pages',
      '$safePg.$hashPrefix.ink',
    );
  }

  /// Builds the immutable content-addressed remote path for a page's `.json`
  /// sidecar payload: `notebooks/<notebookId>/pages/<pageId>.<sha16>.json`.
  static String pageSidecarBlobPath(
    String notebookId,
    String pageId,
    String sha256Hex,
  ) {
    final safeNb = _validateSingleSegment(notebookId, 'notebookId');
    final safePg = _validateSingleSegment(pageId, 'pageId');
    final hashPrefix = _validateAndShortenSha256(sha256Hex, 'sidecarSha256');
    return p.posix.join(
      'notebooks',
      safeNb,
      'pages',
      '$safePg.$hashPrefix.json',
    );
  }

  /// Resolves the remote `.ink` path for [entry], validating its optional
  /// [ManifestPageEntry.inkBlobPath] or falling back to the legacy v1 path
  /// `notebooks/<notebookId>/pages/<pageId>.ink`.
  static String resolveRemoteInkPath(
    String notebookId,
    ManifestPageEntry entry,
  ) {
    final explicit = entry.inkBlobPath;
    if (explicit != null && explicit.isNotEmpty) {
      return validatePageBlobPath(
        explicit,
        notebookId: notebookId,
        pageId: entry.id,
        expectedSuffix: '.ink',
      );
    }
    return PageStorageService.relativeInkPath(notebookId, entry.id);
  }

  /// Resolves the remote `.json` sidecar path for [entry], validating its
  /// optional [ManifestPageEntry.sidecarBlobPath] or falling back to the
  /// legacy v1 path `notebooks/<notebookId>/pages/<pageId>.json`.
  static String resolveRemoteSidecarPath(
    String notebookId,
    ManifestPageEntry entry,
  ) {
    final explicit = entry.sidecarBlobPath;
    if (explicit != null && explicit.isNotEmpty) {
      return validatePageBlobPath(
        explicit,
        notebookId: notebookId,
        pageId: entry.id,
        expectedSuffix: '.json',
      );
    }
    return PageStorageService.relativeSidecarPath(notebookId, entry.id);
  }

  /// Validates that [rawPath] is a safe POSIX path strictly confined to either:
  /// - Legacy: `notebooks/<notebookId>/pages/<pageId><expectedSuffix>`
  /// - Content-addressed:
  ///   `notebooks/<notebookId>/pages/<pageId>.<16..64 hex><expectedSuffix>`
  static String validatePageBlobPath(
    String rawPath, {
    required String notebookId,
    required String pageId,
    required String expectedSuffix,
  }) {
    final safeNb = _validateSingleSegment(notebookId, 'notebookId');
    final safePg = _validateSingleSegment(pageId, 'pageId');
    if (rawPath.isEmpty ||
        rawPath.contains('\u0000') ||
        rawPath.contains(r'\') ||
        rawPath.startsWith('/') ||
        _windowsDrivePrefix.hasMatch(rawPath) ||
        rawPath.toLowerCase().contains('.sqlite')) {
      throw FormatException('Unsafe page blob path: "$rawPath"');
    }
    final segments = rawPath.split('/');
    if (segments.length != 4 ||
        segments[0] != 'notebooks' ||
        segments[1] != safeNb ||
        segments[2] != 'pages') {
      throw FormatException(
        'Page blob path "$rawPath" escapes notebooks/$safeNb/pages/.',
      );
    }
    final fileName = segments[3];
    if (!_matchesPageFileName(fileName, safePg, expectedSuffix)) {
      throw FormatException(
        'Page blob path "$rawPath" does not match page "$safePg$expectedSuffix".',
      );
    }
    final normalized = AppDirectories.normalizeRelativePath(rawPath);
    if (normalized != rawPath) {
      throw FormatException('Non-canonical page blob path: "$rawPath"');
    }
    return normalized;
  }

  /// Returns `true` when [normalizedPath] is any legacy or content-addressed
  /// remote `.ink` or `.json` artifact belonging to ([notebookId], [pageId]).
  static bool isRemotePageArtifactPath(
    String normalizedPath, {
    required String notebookId,
    required String pageId,
  }) {
    final segments = normalizedPath.split('/');
    if (segments.length != 4 ||
        segments[0] != 'notebooks' ||
        segments[1] != notebookId ||
        segments[2] != 'pages') {
      return false;
    }
    final fileName = segments[3];
    return _matchesPageFileName(fileName, pageId, '.ink') ||
        _matchesPageFileName(fileName, pageId, '.json');
  }

  /// Collects every remote `.ink` and `.json` blob path currently referenced by
  /// [manifest.pages] so deferred cleanup never deletes an active blob.
  static Set<String> collectReferencedRemotePagePaths(
    NotebookManifest manifest,
  ) {
    final referenced = <String>{};
    for (final page in manifest.pages) {
      if (page.inkSha256 != null) {
        referenced.add(resolveRemoteInkPath(manifest.notebookId, page));
      }
      if (page.sidecarSha256 != null) {
        referenced.add(resolveRemoteSidecarPath(manifest.notebookId, page));
      }
    }
    return referenced;
  }

  /// Derives a deterministic, single-segment conflict-copy page ID from
  /// `(originPageId, remoteInkSha256, remoteSidecarSha256)` so HTTP 412
  /// retries converge without creating duplicate conflict copies.
  static String deterministicConflictPageId(
    String originPageId, {
    String? remoteInkSha256,
    String? remoteSidecarSha256,
  }) {
    final safeOrigin = _validateSingleSegment(originPageId, 'originPageId');
    final digest = sha256
        .convert(
          utf8.encode(
            '$safeOrigin|${remoteInkSha256?.toLowerCase() ?? ''}|'
            '${remoteSidecarSha256?.toLowerCase() ?? ''}',
          ),
        )
        .toString();
    const maxPrefixLen = 40;
    final prefix = safeOrigin.length > maxPrefixLen
        ? safeOrigin.substring(0, maxPrefixLen)
        : safeOrigin;
    return '${prefix}_conflict_${digest.substring(0, 12)}';
  }

  static bool _matchesPageFileName(
    String fileName,
    String pageId,
    String suffix,
  ) {
    if (!fileName.endsWith(suffix)) return false;
    final stem = fileName.substring(0, fileName.length - suffix.length);
    if (stem == pageId) return true;
    if (!stem.startsWith('$pageId.')) return false;
    final hashPart = stem.substring(pageId.length + 1);
    return _blobHashSegmentPattern.hasMatch(hashPart);
  }

  static String _validateSingleSegment(String value, String label) {
    final normalized = AppDirectories.normalizeRelativePath(value.trim());
    if (normalized.isEmpty ||
        normalized != value ||
        normalized.contains('/') ||
        value.contains(r'\') ||
        normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException('Invalid $label: "$value"');
    }
    return normalized;
  }

  static String _validateAndShortenSha256(String rawHash, String label) {
    if (!_sha256Pattern.hasMatch(rawHash)) {
      throw FormatException('Invalid SHA-256 hex for $label: "$rawHash"');
    }
    return rawHash.toLowerCase().substring(0, _hashPrefixLength);
  }
}
