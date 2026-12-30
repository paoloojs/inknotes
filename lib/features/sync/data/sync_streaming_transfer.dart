// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../core/ink_engine/serialization/ink_binary_codec.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/sync_remote_provider.dart';

/// File-backed streaming transfer, SHA-256 verification, and atomic staging
/// helpers used by `ManifestSyncEngine` to avoid buffering large payloads
/// (`source.pdf`, image assets, whole notebooks) in RAM.
abstract final class SyncStreamingTransfer {
  static const int _ioBufferSize = 64 * 1024;

  /// Uploads a local file at [relativePath] (optionally to a distinct
  /// content-addressed [remoteRelativePath]) if it exists on disk, using
  /// [StreamingSyncRemoteProvider.uploadFileFromFile] whenever supported so
  /// large PDFs and assets never load into a single `Uint8List`.
  static Future<void> uploadLocalFileIfExists({
    required SyncRemoteProvider provider,
    required PageStorageService storage,
    required String relativePath,
    String? remoteRelativePath,
  }) async {
    final file = await storage.resolveFile(relativePath);
    await storage.recoverOrphanTempFile(file);
    if (!await file.exists()) return;
    final targetPath = remoteRelativePath ?? relativePath;
    if (provider is StreamingSyncRemoteProvider) {
      await provider.uploadFileFromFile(targetPath, file);
      return;
    }
    final bytes = await file.readAsBytes();
    await provider.uploadFile(targetPath, bytes);
  }

  /// Downloads [relativePath] into [stagingDir]/[stagedFileName], verifies its
  /// SHA-256 digest in streaming 64 KiB chunks inside an isolate, and returns
  /// the verified staged [File].
  ///
  /// Throws [FormatException] (and removes the staged file) if the file is
  /// missing, prohibited, or fails SHA-256 verification.
  static Future<File> downloadVerifiedToStagedFile({
    required SyncRemoteProvider provider,
    required Directory stagingDir,
    required String relativePath,
    required String expectedSha256,
    required String stagedFileName,
  }) async {
    final normalized = _validateSafeRelativePath(relativePath);
    if (!await stagingDir.exists()) {
      await stagingDir.create(recursive: true);
    }
    final stagedFile = File(p.join(stagingDir.path, stagedFileName));
    try {
      if (provider is StreamingSyncRemoteProvider) {
        final found = await provider.downloadFileToFile(normalized, stagedFile);
        if (!found) {
          throw FormatException('Missing remote file "$normalized".');
        }
      } else {
        final bytes = await provider.downloadFile(normalized);
        if (bytes == null) {
          throw FormatException('Missing remote file "$normalized".');
        }
        await stagedFile.writeAsBytes(bytes, flush: true);
      }

      final actualSha256 = await sha256FileInIsolate(stagedFile.path);
      if (actualSha256 != expectedSha256.toLowerCase()) {
        throw FormatException(
          'SHA-256 mismatch for "$normalized" '
          '(expected $expectedSha256, got $actualSha256).',
        );
      }
      return stagedFile;
    } on Object {
      await _deleteFileBestEffort(stagedFile);
      rethrow;
    }
  }

  /// Downloads a remote `.ink` file to [stagingDir], verifies its SHA-256
  /// digest in streaming chunks, and validates `INK1` structural integrity in
  /// a background isolate without keeping its bytes in the caller's heap.
  static Future<File> downloadAndValidateInkToStagedFile({
    required SyncRemoteProvider provider,
    required Directory stagingDir,
    required String relativePath,
    required String expectedSha256,
    required String stagedFileName,
  }) async {
    final stagedFile = await downloadVerifiedToStagedFile(
      provider: provider,
      stagingDir: stagingDir,
      relativePath: relativePath,
      expectedSha256: expectedSha256,
      stagedFileName: stagedFileName,
    );
    try {
      await Isolate.run(() => _validateInkFileSync(stagedFile.path));
      return stagedFile;
    } on Object {
      await _deleteFileBestEffort(stagedFile);
      rethrow;
    }
  }

  /// Installs [stagedFile] at [targetFile] atomically via a sibling `.tmp`
  /// file and rename without buffering the payload into RAM.
  static Future<void> installStagedFileAtomically(
    File stagedFile,
    File targetFile,
  ) async {
    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final tmpFile = PageStorageService.tempFileFor(targetFile);
    try {
      await stagedFile.copy(tmpFile.path);
      try {
        await tmpFile.rename(targetFile.path);
      } on FileSystemException {
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        try {
          await tmpFile.rename(targetFile.path);
        } on FileSystemException {
          await tmpFile.copy(targetFile.path);
          await _deleteFileBestEffort(tmpFile);
        }
      }
    } finally {
      await _deleteFileBestEffort(tmpFile);
    }
  }

  /// Creates an isolated staging directory under `<rootDir>/sync_staging/`.
  static Future<Directory> createStagingDir(
    PageStorageService storage, {
    String prefix = 'sync_stage_',
  }) async {
    final root = await storage.directories.rootDir();
    final base = Directory(p.join(root.path, '.sync_staging'));
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return base.createTemp(prefix);
  }

  /// Best-effort recursive removal of a temporary staging directory.
  static Future<void> deleteStagingDirSafely(
    Directory dir, {
    required LocalLogService logger,
    required String logSource,
  }) async {
    if (!await dir.exists()) return;
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException catch (e) {
        if (attempt == 4) {
          logger.log(
            'Failed to clean up sync staging directory: ${e.message}',
            level: LogLevel.warn,
            source: logSource,
          );
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }

  /// Computes lowercase hex SHA-256 of the file at [filePath] in a background
  /// isolate using fixed 64 KiB chunks.
  static Future<String> sha256FileInIsolate(String filePath) =>
      Isolate.run(() => sha256FileSync(filePath));

  /// Synchronous streaming SHA-256 helper safe inside [Isolate.run].
  static String sha256FileSync(String filePath) {
    final digestSink = _SingleDigestSink();
    final hashSink = sha256.startChunkedConversion(digestSink);
    final raf = File(filePath).openSync(mode: FileMode.read);
    try {
      final buffer = Uint8List(_ioBufferSize);
      while (true) {
        final read = raf.readIntoSync(buffer);
        if (read <= 0) break;
        hashSink.addSlice(buffer, 0, read, false);
      }
    } finally {
      raf.closeSync();
    }
    hashSink.close();
    return digestSink.digest.toString();
  }

  static void _validateInkFileSync(String filePath) {
    final bytes = File(filePath).readAsBytesSync();
    InkBinaryCodec.decodeZlib(bytes);
  }

  static String _validateSafeRelativePath(String relativePath) {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
      throw FormatException(
        'Refusing to download prohibited path: "$relativePath"',
      );
    }
    return normalized;
  }

  static Future<void> _deleteFileBestEffort(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Best-effort cleanup of temp/staged file.
    }
  }
}

final class _SingleDigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest {
    final value = _digest;
    if (value == null) {
      throw StateError('SHA-256 digest has not been finalized yet.');
    }
    return value;
  }

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}
