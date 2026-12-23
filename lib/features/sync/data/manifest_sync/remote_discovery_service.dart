// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../../shared/platform/app_directories.dart';
import '../../domain/notebook_manifest.dart';
import '../../domain/notebook_tombstone.dart';
import '../../domain/sync_remote_provider.dart';
import 'local_manifest_builder.dart';
import 'manifest_sync_models.dart';
import 'manifest_sync_security.dart';

/// Snapshot of remote manifests, ETags, tombstones, and notebook file paths
/// discovered under `notebooks/` in a single provider listing pass.
final class RemoteDiscoverySnapshot {
  const RemoteDiscoverySnapshot({
    required this.remoteManifests,
    required this.remoteManifestEtags,
    required this.remoteTombstones,
    required this.remoteFilesByNotebook,
    required this.errors,
    required this.failedNotebookIds,
  });

  final Map<String, NotebookManifest> remoteManifests;
  final Map<String, String?> remoteManifestEtags;
  final Map<String, NotebookTombstone> remoteTombstones;
  final Map<String, List<String>> remoteFilesByNotebook;
  final List<String> errors;
  final Set<String> failedNotebookIds;
}

/// Discovers and downloads remote notebook manifests (capturing ETags when the
/// provider supports [ConditionalSyncRemoteProvider]) and tombstones under
/// `notebooks/`.
final class RemoteDiscoveryService {
  const RemoteDiscoveryService();

  /// Lists `notebooks/` on [provider], downloads & decodes tombstones and
  /// `manifest.json` files in background isolates, and collects per-notebook
  /// remote file listings.
  ///
  /// Throws any failure raised by `provider.listFiles(prefix: 'notebooks')` and
  /// rethrows [SyncCancelledException] immediately. Per-notebook download or
  /// parse failures are captured in [RemoteDiscoverySnapshot.errors] and
  /// [RemoteDiscoverySnapshot.failedNotebookIds].
  Future<RemoteDiscoverySnapshot> discover({
    required SyncRemoteProvider provider,
    SyncCancellationToken? cancellationToken,
  }) async {
    final remoteManifests = <String, NotebookManifest>{};
    final remoteManifestEtags = <String, String?>{};
    final remoteTombstones = <String, NotebookTombstone>{};
    final remoteFilesByNotebook = <String, List<String>>{};
    final errors = <String>[];
    final failedNotebookIds = <String>{};
    final conditionalProvider = provider is ConditionalSyncRemoteProvider
        ? provider
        : null;

    final remoteFiles = await provider.listFiles(prefix: 'notebooks');
    for (final file in remoteFiles) {
      throwIfSyncCancelled(cancellationToken);
      final String normalized;
      try {
        normalized = AppDirectories.normalizeRelativePath(file.relativePath);
      } on FormatException {
        continue;
      }
      if (normalized.isEmpty || normalized.toLowerCase().contains('.sqlite')) {
        continue;
      }
      final segments = p.posix.split(normalized);
      if (segments.isEmpty || segments[0] != 'notebooks') {
        continue;
      }

      // Tombstone marker: `notebooks/<notebookId>.tombstone.json`.
      final tombstoneId = NotebookTombstone.parseNotebookIdFromRemotePath(
        normalized,
      );
      if (tombstoneId != null &&
          ManifestSyncSecurity.isValidSingleId(tombstoneId)) {
        try {
          final bytes = await provider.downloadFile(normalized);
          if (bytes == null) continue;
          final parsed =
              await LocalManifestBuilder.decodeRemoteTombstoneInIsolate(bytes);
          if (parsed.notebookId != tombstoneId) {
            throw FormatException(
              'Tombstone notebookId "${parsed.notebookId}" does not match '
              'file "$normalized".',
            );
          }
          remoteTombstones[tombstoneId] = parsed;
        } on SyncCancelledException {
          rethrow;
        } on Object catch (e) {
          errors.add(
            'Remote tombstone load failed for notebook $tombstoneId: $e',
          );
          failedNotebookIds.add(tombstoneId);
        }
        continue;
      }

      if (segments.length < 3) {
        continue;
      }
      final notebookId = segments[1];
      if (!ManifestSyncSecurity.isValidSingleId(notebookId)) {
        continue;
      }

      remoteFilesByNotebook
          .putIfAbsent(notebookId, () => <String>[])
          .add(normalized);

      if (segments.length != 3 || segments[2] != 'manifest.json') {
        continue;
      }

      try {
        Uint8List? bytes;
        String? manifestEtag;
        if (conditionalProvider != null) {
          final obj = await conditionalProvider.downloadFileWithEtag(
            normalized,
          );
          bytes = obj?.bytes;
          manifestEtag = obj?.etag;
        } else {
          bytes = await provider.downloadFile(normalized);
        }
        if (bytes == null) continue;
        final parsed = await LocalManifestBuilder.decodeRemoteManifestInIsolate(
          bytes,
        );
        if (parsed.notebookId != notebookId) {
          throw FormatException(
            'Manifest notebookId "${parsed.notebookId}" does not match '
            'directory "$notebookId".',
          );
        }
        remoteManifests[notebookId] = parsed;
        remoteManifestEtags[notebookId] = manifestEtag;
      } on SyncCancelledException {
        rethrow;
      } on Object catch (e) {
        errors.add('Remote manifest load failed for notebook $notebookId: $e');
        failedNotebookIds.add(notebookId);
      }
    }

    return RemoteDiscoverySnapshot(
      remoteManifests: remoteManifests,
      remoteManifestEtags: remoteManifestEtags,
      remoteTombstones: remoteTombstones,
      remoteFilesByNotebook: remoteFilesByNotebook,
      errors: errors,
      failedNotebookIds: failedNotebookIds,
    );
  }
}
