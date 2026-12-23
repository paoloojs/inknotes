// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:typed_data';

/// Metadata for a single file exposed by a [SyncRemoteProvider].
final class SyncRemoteFile {
  const SyncRemoteFile({
    required this.relativePath,
    required this.sizeBytes,
    this.modifiedAt,
    this.etag,
  });

  final String relativePath;
  final int sizeBytes;
  final DateTime? modifiedAt;
  final String? etag;
}

/// Outcome of testing connectivity / writeability against a [SyncRemoteProvider].
final class SyncConnectionResult {
  const SyncConnectionResult({required this.ok, this.message});

  final bool ok;
  final String? message;
}

/// Transport-agnostic remote storage interface for offline-first notebook sync
/// (e.g. local Syncthing folder or WebDAV server).
abstract interface class SyncRemoteProvider {
  /// Stable identifier for this provider implementation (e.g. `'syncthing_folder'`).
  String get providerId;

  /// Verifies that the remote target is reachable and writable.
  Future<SyncConnectionResult> testConnection();

  /// Lists regular files under the POSIX relative [prefix], ignoring temporary
  /// and prohibited files.
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''});

  /// Downloads the file at [relativePath], or returns `null` when it does not exist.
  Future<Uint8List?> downloadFile(String relativePath);

  /// Atomically uploads [bytes] to [relativePath], creating parent directories as needed.
  Future<void> uploadFile(String relativePath, Uint8List bytes);

  /// Deletes the file at [relativePath] if it exists.
  Future<void> deleteFile(String relativePath);
}

/// Downloaded remote object payload paired with an optional server ETag.
final class SyncRemoteObject {
  const SyncRemoteObject({required this.bytes, this.etag});

  final Uint8List bytes;
  final String? etag;
}

/// Optional capability interface for [SyncRemoteProvider] implementations that
/// support optimistic concurrency control (ETag / `If-None-Match` / `If-Match`)
/// on remote writes.
///
/// Implementing this interface is strictly optional; standard providers only
/// need to implement [SyncRemoteProvider].
abstract interface class ConditionalSyncRemoteProvider
    implements SyncRemoteProvider {
  /// Downloads the file at [relativePath] together with its current ETag, or
  /// returns `null` when it does not exist.
  Future<SyncRemoteObject?> downloadFileWithEtag(String relativePath);

  /// Atomically uploads [bytes] to [relativePath] only if the precondition
  /// holds:
  /// - When [ifNoneMatch] is `true`, succeeds only if the file does not yet
  ///   exist (`If-None-Match: *`).
  /// - When [ifMatchEtag] is provided, succeeds only if the current remote ETag
  ///   matches (`If-Match: <etag>`).
  ///
  /// Returns `true` when the upload succeeded, or `false` when the precondition
  /// failed due to a concurrent update.
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  });
}

/// Optional capability interface for [SyncRemoteProvider] implementations that
/// stream large payloads directly between disk and transport without buffering
/// whole files in RAM (`Uint8List`).
abstract interface class StreamingSyncRemoteProvider
    implements SyncRemoteProvider {
  /// Streams the remote file at [relativePath] directly into [destinationFile].
  ///
  /// Returns `true` when the remote file existed and was written atomically to
  /// [destinationFile], or `false` when the remote file does not exist (404).
  Future<bool> downloadFileToFile(String relativePath, File destinationFile);

  /// Streams [sourceFile] directly to [relativePath] without loading the entire
  /// payload into RAM.
  Future<void> uploadFileFromFile(String relativePath, File sourceFile);
}

/// Optional lifecycle hook for [SyncRemoteProvider] implementations maintaining
/// a per-sync-session lookup cache (for example, Google Drive `path -> fileId`).
abstract interface class SyncSessionCacheAware {
  /// Resets/prepares any session-scoped caches at the start of a sync run.
  void beginSyncSession();

  /// Releases session-scoped caches when a sync run completes or aborts.
  void endSyncSession();
}
