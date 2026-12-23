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
import '../../domain/sync_remote_provider.dart';
import '../sync_streaming_transfer.dart';
import 'manifest_sync_security.dart';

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

  /// Uploads a local page's `.ink` and `.json` sidecar files when present in
  /// [localEntry], or deletes stale remote counterparts that no longer exist
  /// locally.
  Future<void> uploadLocalPageFiles({
    required SyncRemoteProvider provider,
    required String notebookId,
    required ManifestPageEntry localEntry,
    required ManifestPageEntry? remoteEntry,
  }) async {
    final inkRelPath = PageStorageService.relativeInkPath(
      notebookId,
      localEntry.id,
    );
    if (localEntry.inkSha256 != null) {
      await uploadLocalFileIfExists(
        provider: provider,
        relativePath: inkRelPath,
      );
    } else if (remoteEntry?.inkSha256 != null) {
      await provider.deleteFile(inkRelPath);
    }

    final sidecarRelPath = PageStorageService.relativeSidecarPath(
      notebookId,
      localEntry.id,
    );
    if (localEntry.sidecarSha256 != null) {
      await uploadLocalFileIfExists(
        provider: provider,
        relativePath: sidecarRelPath,
      );
    } else if (remoteEntry?.sidecarSha256 != null) {
      await provider.deleteFile(sidecarRelPath);
    }
  }

  /// Uploads [relativePath] from local storage via streaming when supported.
  Future<void> uploadLocalFileIfExists({
    required SyncRemoteProvider provider,
    required String relativePath,
  }) => SyncStreamingTransfer.uploadLocalFileIfExists(
    provider: provider,
    storage: _storage,
    relativePath: relativePath,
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
      final inkRelPath = PageStorageService.relativeInkPath(
        notebookId,
        entry.id,
      );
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
        relativePath: PageStorageService.relativeSidecarPath(
          notebookId,
          entry.id,
        ),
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
