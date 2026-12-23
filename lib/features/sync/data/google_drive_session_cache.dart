// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Per-sync-session `normalizedPath -> fileId` cache for
/// `GoogleDriveSyncProvider`.
///
/// Populated by `listFiles()` and newly created uploads, invalidated on
/// `deleteFile()` or HTTP `404` during media/update requests, and cleared at
/// sync-session boundaries (`beginSyncSession` / `endSyncSession`).
///
/// Conditional CAS operations (`downloadFileWithEtag`, `uploadFileIfMatch`)
/// intentionally bypass this cache to guarantee fresh duplicate-race checks.
final class GoogleDriveSessionCache {
  final Map<String, String> _fileIdByPath = <String, String>{};

  int get length => _fileIdByPath.length;

  bool get isEmpty => _fileIdByPath.isEmpty;

  /// Returns the cached Drive `fileId` for [normalizedPath], or `null` on miss.
  String? lookup(String normalizedPath) => _fileIdByPath[normalizedPath];

  /// Records [fileId] for [normalizedPath] when both are non-empty.
  void put(String normalizedPath, String fileId) {
    if (normalizedPath.isEmpty || fileId.isEmpty) return;
    _fileIdByPath[normalizedPath] = fileId;
  }

  /// Replaces or merges entries discovered during a `listFiles()` scan.
  void putAll(Map<String, String> entries) {
    for (final entry in entries.entries) {
      put(entry.key, entry.value);
    }
  }

  /// Removes any cached `fileId` for [normalizedPath] (e.g., on delete or 404).
  void invalidate(String normalizedPath) {
    _fileIdByPath.remove(normalizedPath);
  }

  /// Clears all cached `path -> fileId` mappings.
  void clear() {
    _fileIdByPath.clear();
  }

  /// Resolves [normalizedPath] from the cache or performs [liveLookup],
  /// caching any non-null ID returned by [liveLookup].
  Future<({String? fileId, bool fromCache})> resolve(
    String normalizedPath,
    Future<String?> Function() liveLookup,
  ) async {
    final cached = lookup(normalizedPath);
    if (cached != null) {
      return (fileId: cached, fromCache: true);
    }
    final liveId = await liveLookup();
    if (liveId != null) {
      put(normalizedPath, liveId);
    }
    return (fileId: liveId, fromCache: false);
  }

  /// Executes [action] using the cached `fileId` when present; if [action]
  /// reports a stale ID (`stale == true`, e.g. HTTP 404) on a cache hit,
  /// invalidates the entry, refreshes via [liveLookup], and retries once.
  Future<T> runWithStaleRetry<T>({
    required String normalizedPath,
    required Future<String?> Function() liveLookup,
    required Future<({bool stale, T value})> Function(String? fileId) action,
  }) async {
    var resolved = await resolve(normalizedPath, liveLookup);
    while (true) {
      final outcome = await action(resolved.fileId);
      if (!outcome.stale) {
        return outcome.value;
      }
      invalidate(normalizedPath);
      if (!resolved.fromCache) {
        return outcome.value;
      }
      final liveId = await liveLookup();
      if (liveId != null) {
        put(normalizedPath, liveId);
      }
      resolved = (fileId: liveId, fromCache: false);
    }
  }
}
