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
  const SyncConnectionResult({
    required this.ok,
    this.message,
  });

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
