// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../../../core/document_model/document_model.dart';
import '../../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../../core/logging/local_log_service.dart';
import '../../../../shared/platform/app_directories.dart';
import '../../../library/data/page_storage_service.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/sync_blob_paths.dart';
import '../../domain/sync_remote_provider.dart';
import '../sync_streaming_transfer.dart';
import 'manifest_sync_security.dart';

/// Resolved immutable remote blob paths produced by
/// [SyncPayloadTransfer.uploadLocalPageFiles], paired with any superseded
/// remote paths whose deletion MUST be deferred until after manifest commit.
final class PageBlobUploadResult {
  const PageBlobUploadResult({
    this.inkBlobPath,
    this.sidecarBlobPath,
    this.obsoleteRemotePaths = const <String>[],
  });

  final String? inkBlobPath;
  final String? sidecarBlobPath;
  final List<String> obsoleteRemotePaths;
}

/// Verified remote page binary (`.ink`) and sanitized sidecar (`.json`)
/// payloads ready for atomic installation on local disk.
final class ValidatedPagePayload {
  const ValidatedPagePayload({
    required this.inkBytes,
    required this.sidecarBytes,
    required this.sidecar,
    this.stagedInkFile,
  });

  final Uint8List? inkBytes;
  final File? stagedInkFile;
  final Uint8List? sidecarBytes;
  final PageSidecarData? sidecar;
}

/// Pair associating a remote [ManifestPageEntry] with its staged/verified
/// [ValidatedPagePayload].
final class StagedRemotePage {
  const StagedRemotePage({required this.entry, required this.payload});

  final ManifestPageEntry entry;
  final ValidatedPagePayload payload;
}

/// Handles verified upload, streaming/isolate download, SHA-256 + `INK1` +
/// sidecar validation, and atomic local persistence for page and asset
/// payloads.
final class SyncPayloadTransfer {
  const SyncPayloadTransfer({
    required this._storage,
    required this._logger,
    this.logSource = 'ManifestSyncEngine',
  });

  final PageStorageService _storage;
  final LocalLogService _logger;
  final String logSource;

  /// Uploads a local page's `.ink` and `.json` sidecar files to immutable,
  /// content-addressed remote blob keys without overwriting or deleting any
  /// existing remote blob before the canonical manifest commits conditionally.
  ///
  /// Returns the resolved remote blob paths and any superseded remote paths to
  /// delete ONLY AFTER `uploadManifestConditionally` succeeds.
  Future<PageBlobUploadResult> uploadLocalPageFiles({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry? remoteEntry,
  }) async {
    final obsoletePaths = <String>[];

    final localInkRelPath = PageStorageService.relativeInkPath(
      notebookId,
      localEntry.id,
    );
    final oldRemoteInkPath = remoteEntry?.inkSha256 != null
        ? SyncBlobPaths.resolveRemoteInkPath(notebookId, remoteEntry!)
        : null;
    String? resolvedInkBlobPath;
    if (localEntry.inkSha256 != null) {
      if (remoteEntry != null &&
          remoteEntry.inkSha256 == localEntry.inkSha256) {
        resolvedInkBlobPath = remoteEntry.inkBlobPath;
      } else {
        resolvedInkBlobPath = SyncBlobPaths.pageInkBlobPath(
          notebookId,
          localEntry.id,
          localEntry.inkSha256!,
        );
        await uploadLocalFileIfExists(
          provider: provider,
          relativePath: localInkRelPath,
          remoteRelativePath: resolvedInkBlobPath,
        );
        if (oldRemoteInkPath != null &&
            oldRemoteInkPath != resolvedInkBlobPath) {
          obsoletePaths.add(oldRemoteInkPath);
        }
      }
    } else if (oldRemoteInkPath != null) {
      obsoletePaths.add(oldRemoteInkPath);
    }

    final localSidecarRelPath = PageStorageService.relativeSidecarPath(
      notebookId,
      localEntry.id,
    );
    final oldRemoteSidecarPath = remoteEntry?.sidecarSha256 != null
        ? SyncBlobPaths.resolveRemoteSidecarPath(notebookId, remoteEntry!)
        : null;
    String? resolvedSidecarBlobPath;
    if (localEntry.sidecarSha256 != null) {
      if (remoteEntry != null &&
          remoteEntry.sidecarSha256 == localEntry.sidecarSha256) {
        resolvedSidecarBlobPath = remoteEntry.sidecarBlobPath;
      } else {
        resolvedSidecarBlobPath = SyncBlobPaths.pageSidecarBlobPath(
          notebookId,
          localEntry.id,
          localEntry.sidecarSha256!,
        );
        await uploadLocalFileIfExists(
          provider: provider,
          relativePath: localSidecarRelPath,
          remoteRelativePath: resolvedSidecarBlobPath,
        );
        if (oldRemoteSidecarPath != null &&
            oldRemoteSidecarPath != resolvedSidecarBlobPath) {
          obsoletePaths.add(oldRemoteSidecarPath);
        }
      }
    } else if (oldRemoteSidecarPath != null) {
      obsoletePaths.add(oldRemoteSidecarPath);
    }

    return PageBlobUploadResult(
      inkBlobPath: resolvedInkBlobPath,
      sidecarBlobPath: resolvedSidecarBlobPath,
      obsoleteRemotePaths: obsoletePaths,
    );
  }

  /// Uploads [relativePath] from local storage (optionally to a distinct
  /// [remoteRelativePath]) via streaming when supported.
  Future<void> uploadLocalFileIfExists({
    required SyncRemoteProvider provider,
    required String relativePath,
    String? remoteRelativePath,
  }) => SyncStreamingTransfer.uploadLocalFileIfExists(
    provider: provider,
    storage: _storage,
    relativePath: relativePath,
    remoteRelativePath: remoteRelativePath,
  );

  /// Downloads [relativePath] to an isolated staging directory, verifies its
  /// SHA-256 digest in streaming chunks, and atomically installs it at
  /// [targetFile].
  Future<void> downloadVerifiedFileAtomically({
    required SyncRemoteProvider provider,
    required String relativePath,
    required String expectedSha256,
    required File targetFile,
    required String stagingPrefix,
  }) async {
    final stagingDir = await SyncStreamingTransfer.createStagingDir(
      _storage,
      prefix: stagingPrefix,
    );
    try {
      final staged = await SyncStreamingTransfer.downloadVerifiedToStagedFile(
        provider: provider,
        stagingDir: stagingDir,
        relativePath: relativePath,
        expectedSha256: expectedSha256,
        stagedFileName: 'payload.bin',
      );
      await SyncStreamingTransfer.installStagedFileAtomically(
        staged,
        targetFile,
      );
    } finally {
      await SyncStreamingTransfer.deleteStagingDirSafely(
        stagingDir,
        logger: _logger,
        logSource: logSource,
      );
    }
  }

  /// Downloads and validates a remote page's `.ink` (SHA-256 + `INK1` decode)
  /// and `.json` sidecar (SHA-256 + path sanitization) in background isolates.
  ///
  /// When [stagingDir] is supplied, `.ink` files are streamed to disk inside
  /// [stagingDir] instead of buffered in RAM.
  Future<ValidatedPagePayload> downloadAndValidatePagePayload({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry entry,
    Directory? stagingDir,
  }) async {
    Uint8List? inkBytes;
    File? stagedInkFile;
    if (entry.inkSha256 != null) {
      final inkRelPath = SyncBlobPaths.resolveRemoteInkPath(notebookId, entry);
      if (stagingDir != null) {
        stagedInkFile =
            await SyncStreamingTransfer.downloadAndValidateInkToStagedFile(
              provider: provider,
              stagingDir: stagingDir,
              relativePath: inkRelPath,
              expectedSha256: entry.inkSha256!,
              stagedFileName: 'page_${entry.id}.ink',
            );
      } else {
        final downloaded = await _downloadRawBytes(
          provider: provider,
          relativePath: inkRelPath,
        );
        await _verifyAndValidateInkInIsolate(
          bytes: downloaded.bytes,
          normalizedPath: downloaded.normalizedPath,
          expectedSha256: entry.inkSha256!,
        );
        inkBytes = downloaded.bytes;
      }
    }

    Uint8List? sidecarBytes;
    PageSidecarData? sidecarData;
    if (entry.sidecarSha256 != null) {
      final downloaded = await _downloadRawBytes(
        provider: provider,
        relativePath: SyncBlobPaths.resolveRemoteSidecarPath(notebookId, entry),
      );
      final validated = await _verifyAndSanitizeSidecarInIsolate(
        rawBytes: downloaded.bytes,
        normalizedPath: downloaded.normalizedPath,
        expectedSha256: entry.sidecarSha256!,
        notebookId: notebookId,
      );
      sidecarData = validated.data;
      sidecarBytes = validated.bytes;
    }

    return ValidatedPagePayload(
      inkBytes: inkBytes,
      stagedInkFile: stagedInkFile,
      sidecarBytes: sidecarBytes,
      sidecar: sidecarData,
    );
  }

  /// Atomically writes [payload] to local storage for [pageId], deleting any
  /// obsolete local `.ink` or `.json` files (and `.bak`/`.tmp` companions) when
  /// the corresponding remote artifact is absent.
  Future<void> writePagePayloadAtomically({
    required String notebookId,
    required String pageId,
    required ValidatedPagePayload payload,
  }) async {
    final inkFile = await _storage.resolveFile(
      PageStorageService.relativeInkPath(notebookId, pageId),
    );
    if (payload.stagedInkFile != null) {
      await SyncStreamingTransfer.installStagedFileAtomically(
        payload.stagedInkFile!,
        inkFile,
      );
    } else if (payload.inkBytes != null) {
      await _storage.writeBytesAtomically(inkFile, payload.inkBytes!);
    } else if (await inkFile.exists()) {
      await deleteFileWithCompanions(inkFile);
    }

    final sidecarFile = await _storage.resolveFile(
      PageStorageService.relativeSidecarPath(notebookId, pageId),
    );
    if (payload.sidecarBytes != null &&
        payload.sidecar != null &&
        !payload.sidecar!.isEmpty) {
      await _storage.writeBytesAtomically(sidecarFile, payload.sidecarBytes!);
    } else if (await sidecarFile.exists()) {
      await deleteFileWithCompanions(sidecarFile);
    }
  }

  /// Deletes [target] along with its `.bak` and `.tmp` companion files if
  /// present on disk.
  Future<void> deleteFileWithCompanions(File target) async {
    for (final candidate in <File>[
      target,
      PageStorageService.backupFileFor(target),
      PageStorageService.tempFileFor(target),
    ]) {
      if (await candidate.exists()) {
        await candidate.delete();
      }
    }
  }

  Future<({String normalizedPath, Uint8List bytes})> _downloadRawBytes({
    required SyncRemoteProvider provider,
    required String relativePath,
  }) async {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException(
        'Refusing to download prohibited path: "$relativePath"',
      );
    }
    final bytes = await provider.downloadFile(normalized);
    if (bytes == null) {
      throw FormatException('Missing remote file "$normalized".');
    }
    return (normalizedPath: normalized, bytes: bytes);
  }

  static Future<void> _verifyAndValidateInkInIsolate({
    required Uint8List bytes,
    required String normalizedPath,
    required String expectedSha256,
  }) => Isolate.run(
    () => _verifyAndValidateInkSync(
      bytes: bytes,
      normalizedPath: normalizedPath,
      expectedSha256: expectedSha256,
    ),
  );

  static Future<({PageSidecarData data, Uint8List bytes})>
  _verifyAndSanitizeSidecarInIsolate({
    required Uint8List rawBytes,
    required String normalizedPath,
    required String expectedSha256,
    required String notebookId,
  }) => Isolate.run(
    () => _verifyAndSanitizeSidecarSync(
      rawBytes: rawBytes,
      normalizedPath: normalizedPath,
      expectedSha256: expectedSha256,
      notebookId: notebookId,
    ),
  );
}

void _verifyAndValidateInkSync({
  required Uint8List bytes,
  required String normalizedPath,
  required String expectedSha256,
}) {
  final actualSha256 = computeSha256Hex(bytes);
  if (actualSha256 != expectedSha256.toLowerCase()) {
    throw FormatException(
      'SHA-256 mismatch for "$normalizedPath" '
      '(expected $expectedSha256, got $actualSha256).',
    );
  }
  // Validate bounded ZLib + INK1 binary integrity before trusting payload.
  InkBinaryCodec.decodeZlib(bytes);
}

({PageSidecarData data, Uint8List bytes}) _verifyAndSanitizeSidecarSync({
  required Uint8List rawBytes,
  required String normalizedPath,
  required String expectedSha256,
  required String notebookId,
}) {
  final actualSha256 = computeSha256Hex(rawBytes);
  if (actualSha256 != expectedSha256.toLowerCase()) {
    throw FormatException(
      'SHA-256 mismatch for "$normalizedPath" '
      '(expected $expectedSha256, got $actualSha256).',
    );
  }
  final parsed = PageSidecarData.decodeJson(utf8.decode(rawBytes));
  final sanitized = ManifestSyncSecurity.sanitizeSidecar(notebookId, parsed);
  final bytes = sanitized.modified
      ? Uint8List.fromList(utf8.encode(sanitized.data.encodeJson()))
      : rawBytes;
  return (data: sanitized.data, bytes: bytes);
}
