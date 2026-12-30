// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import '../../domain/sync_remote_provider.dart';
import '../google_drive_conditional_helper.dart';
import '../google_drive_oauth_client.dart';
import '../google_drive_session_cache.dart';
import 'google_drive_http_client.dart';
import 'google_drive_models.dart';
import 'google_drive_protocol.dart';

/// Resolves the Google Drive root parent folder, queries/lists remote files,
/// checks connectivity, and deletes files by ID or path.
final class GoogleDriveFolderIndex {
  GoogleDriveFolderIndex({
    required this.config,
    required GoogleDriveHttpClient httpClient,
    required this._sessionCache,
  }) : _http = httpClient;

  final GoogleDriveConfig config;
  final GoogleDriveHttpClient _http;
  final GoogleDriveSessionCache _sessionCache;

  String? _cachedRootFolderId;

  /// Probes connectivity and Drive scope access without mutating user files
  /// (creates the root folder only when using [GoogleDriveScope.driveFile]).
  Future<SyncConnectionResult> probeConnection(
    HttpClient client,
    Uri apiBaseUri,
  ) async {
    await _http.ensureValidAccessToken();

    if (config.scope == GoogleDriveScope.driveFile) {
      await ensureParentFolderId(client, apiBaseUri);
    }

    final queryParams = <String, String>{
      'pageSize': '1',
      'fields': 'files(id)',
      if (config.scope == GoogleDriveScope.appDataFolder)
        'spaces': GoogleDriveConstants.appDataFolderParentId,
    };
    final uri = GoogleDriveProtocol.buildEndpointUri(apiBaseUri, const <String>[
      'files',
    ], queryParameters: queryParams);
    final resp = await _http.sendAuthedRequest(
      client,
      'GET',
      uri,
      allowSocketRetry: true,
    );
    if (resp.statusCode == HttpStatus.ok) {
      return const SyncConnectionResult(ok: true);
    }
    return SyncConnectionResult(ok: false, message: 'HTTP ${resp.statusCode}');
  }

  /// Resolves (or lazily creates under [GoogleDriveScope.driveFile]) the parent
  /// folder ID used for all InkNotes sync files, caching it in memory.
  Future<String> ensureParentFolderId(HttpClient client, Uri apiBaseUri) async {
    if (config.scope == GoogleDriveScope.appDataFolder) {
      return GoogleDriveConstants.appDataFolderParentId;
    }
    if (_cachedRootFolderId != null) {
      return _cachedRootFolderId!;
    }

    final folderName = config.rootFolderName.trim().isEmpty
        ? 'InkNotes'
        : config.rootFolderName.trim();
    final queryUri = GoogleDriveProtocol.buildEndpointUri(
      apiBaseUri,
      const <String>['files'],
      queryParameters: <String, String>{
        'q': GoogleDriveProtocol.buildFolderLookupQuery(folderName),
        'fields': 'files(id,name)',
        'pageSize': '10',
      },
    );

    final queryResp = await _http.sendAuthedRequest(
      client,
      'GET',
      queryUri,
      allowSocketRetry: true,
    );
    if (queryResp.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Google Drive folder lookup failed with HTTP ${queryResp.statusCode}',
        uri: queryUri,
      );
    }

    final decoded = GoogleDriveProtocol.decodeJsonMap(queryResp.body);
    final files = decoded?['files'];
    if (files is List) {
      for (final entry in files) {
        if (entry is Map<String, Object?>) {
          final id = entry['id'];
          final name = entry['name'];
          if (id is String &&
              id.isNotEmpty &&
              (name == null || name == folderName)) {
            _cachedRootFolderId = id;
            return id;
          }
        }
      }
    }

    final createUri = GoogleDriveProtocol.buildEndpointUri(
      apiBaseUri,
      const <String>['files'],
      queryParameters: const <String, String>{'fields': 'id'},
    );
    final createBody = utf8.encode(
      jsonEncode(<String, Object?>{
        'name': folderName,
        'mimeType': GoogleDriveConstants.folderMimeType,
      }),
    );

    final createResp = await _http.sendAuthedRequest(
      client,
      'POST',
      createUri,
      headers: const <String, String>{
        HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
      },
      body: createBody,
    );
    if (createResp.statusCode < 200 || createResp.statusCode >= 300) {
      throw HttpException(
        'Google Drive folder creation failed with HTTP ${createResp.statusCode}',
        uri: createUri,
      );
    }

    final createdMap = GoogleDriveProtocol.decodeJsonMap(createResp.body);
    final createdId = createdMap?['id'];
    if (createdId is! String || createdId.isEmpty) {
      throw HttpException(
        'Google Drive folder creation returned no folder ID',
        uri: createUri,
      );
    }
    _cachedRootFolderId = createdId;
    return createdId;
  }

  /// Queries all non-trashed files under [parentId] matching [normalizedPath],
  /// sorted deterministically via [DriveMatchingFile.compareWinner].
  Future<List<DriveMatchingFile>> findMatchingFiles(
    HttpClient client,
    Uri apiBaseUri,
    String parentId,
    String normalizedPath,
  ) async {
    final query = GoogleDriveProtocol.buildMatchingFilesQuery(
      parentId: parentId,
      normalizedPath: normalizedPath,
    );

    final matches = <DriveMatchingFile>[];
    final seenIds = <String>{};
    String? pageToken;
    final seenPageTokens = <String>{};

    while (true) {
      final queryParams = <String, String>{
        'q': query,
        'fields': 'nextPageToken,files(id,name,mimeType,createdTime,md5Checksum,appProperties)',
        'pageSize': '100',
        if (config.scope == GoogleDriveScope.appDataFolder)
          'spaces': GoogleDriveConstants.appDataFolderParentId,
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = GoogleDriveProtocol.buildEndpointUri(
        apiBaseUri,
        const <String>['files'],
        queryParameters: queryParams,
      );

      final resp = await _http.sendAuthedRequest(
        client,
        'GET',
        uri,
        allowSocketRetry: true,
      );
      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Google Drive file lookup failed with HTTP ${resp.statusCode}',
          uri: uri,
        );
      }

      final decoded = GoogleDriveProtocol.decodeJsonMap(resp.body);
      final files = decoded?['files'];
      if (files is List) {
        for (final entry in files) {
          if (entry is! Map<String, Object?>) continue;
          if (entry['mimeType'] == GoogleDriveConstants.folderMimeType) {
            continue;
          }
          final id = entry['id'];
          if (id is! String || id.isEmpty) continue;

          final candidatePath = GoogleDriveProtocol.extractNormalizedPath(
            entry,
          );
          if (candidatePath == normalizedPath && seenIds.add(id)) {
            matches.add(
              DriveMatchingFile(
                id: id,
                createdTime: entry['createdTime'] as String?,
                md5Checksum: entry['md5Checksum'] as String?,
              ),
            );
          }
        }
      }

      final nextPageToken = decoded?['nextPageToken'];
      if (nextPageToken is! String ||
          nextPageToken.isEmpty ||
          !seenPageTokens.add(nextPageToken)) {
        break;
      }
      pageToken = nextPageToken;
    }

    matches.sort(DriveMatchingFile.compareWinner);
    return matches;
  }

  /// Resolves the canonical winning Drive file ID for [normalizedPath], or
  /// `null` if no matching remote file exists.
  Future<String?> findFileId(
    HttpClient client,
    Uri apiBaseUri,
    String parentId,
    String normalizedPath,
  ) async {
    final matches = await findMatchingFiles(
      client,
      apiBaseUri,
      parentId,
      normalizedPath,
    );
    return matches.isEmpty ? null : matches.first.id;
  }

  /// Lists all non-folder, non-SQLite remote files under the sync root matching
  /// [normalizedPrefix], deterministically selecting the canonical
  /// [DriveMatchingFile.compareWinner] entry per path before populating
  /// [_sessionCache] and the returned listing.
  Future<List<SyncRemoteFile>> listFiles(
    HttpClient client,
    Uri apiBaseUri, {
    required String normalizedPrefix,
  }) async {
    final parentId = await ensureParentFolderId(client, apiBaseUri);
    final query = GoogleDriveProtocol.buildParentChildrenQuery(parentId);

    final winnersByPath =
        <String, ({DriveMatchingFile match, SyncRemoteFile file})>{};
    final seenPageTokens = <String>{};
    String? pageToken;

    while (true) {
      final queryParams = <String, String>{
        'q': query,
        'fields': 'nextPageToken,files(id,name,mimeType,size,createdTime,modifiedTime,md5Checksum,appProperties)',
        'pageSize': '1000',
        if (config.scope == GoogleDriveScope.appDataFolder)
          'spaces': GoogleDriveConstants.appDataFolderParentId,
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = GoogleDriveProtocol.buildEndpointUri(
        apiBaseUri,
        const <String>['files'],
        queryParameters: queryParams,
      );

      final resp = await _http.sendAuthedRequest(
        client,
        'GET',
        uri,
        allowSocketRetry: true,
      );
      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Google Drive list failed with HTTP ${resp.statusCode}',
          uri: uri,
        );
      }

      final decoded = GoogleDriveProtocol.decodeJsonMap(resp.body);
      final files = decoded?['files'];
      if (files is List) {
        for (final entry in files) {
          if (entry is! Map<String, Object?>) continue;
          if (entry['mimeType'] == GoogleDriveConstants.folderMimeType) {
            continue;
          }

          final normalizedPath = GoogleDriveProtocol.extractNormalizedPath(
            entry,
          );
          if (normalizedPath == null) continue;
          if (GoogleDriveProtocol.containsSqliteSegment(normalizedPath)) {
            continue;
          }

          if (normalizedPrefix.isNotEmpty &&
              normalizedPath != normalizedPrefix &&
              !normalizedPath.startsWith('$normalizedPrefix/')) {
            continue;
          }

          final rawId = entry['id'];
          final trimmedId = rawId is String ? rawId.trim() : '';
          final md5 = entry['md5Checksum'];
          final etag = (md5 is String && md5.trim().isNotEmpty)
              ? md5.trim()
              : null;

          final candidateMatch = DriveMatchingFile(
            id: trimmedId,
            createdTime: entry['createdTime'] as String?,
            md5Checksum: etag,
          );
          final candidateFile = SyncRemoteFile(
            relativePath: normalizedPath,
            sizeBytes: GoogleDriveProtocol.parseSizeBytes(entry['size']),
            modifiedAt: GoogleDriveProtocol.parseModifiedTime(
              entry['modifiedTime'],
            ),
            etag: etag,
          );

          final existing = winnersByPath[normalizedPath];
          if (existing == null ||
              DriveMatchingFile.compareWinner(candidateMatch, existing.match) <
                  0) {
            winnersByPath[normalizedPath] = (
              match: candidateMatch,
              file: candidateFile,
            );
          }
        }
      }

      final nextPageToken = decoded?['nextPageToken'];
      if (nextPageToken is! String ||
          nextPageToken.isEmpty ||
          !seenPageTokens.add(nextPageToken)) {
        break;
      }
      pageToken = nextPageToken;
    }

    for (final entry in winnersByPath.entries) {
      if (entry.value.match.id.isNotEmpty) {
        _sessionCache.put(entry.key, entry.value.match.id);
      }
    }

    final result = <SyncRemoteFile>[
      for (final winner in winnersByPath.values) winner.file,
    ]..sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return result;
  }

  /// Deletes [fileId], returning `true` if deleted or `false` on HTTP 404.
  Future<bool> deleteFileByIdReturningFound(
    HttpClient client,
    Uri apiBaseUri,
    String fileId,
  ) async {
    final uri = GoogleDriveProtocol.buildEndpointUri(apiBaseUri, <String>[
      'files',
      fileId,
    ]);
    final resp = await _http.sendAuthedRequest(
      client,
      'DELETE',
      uri,
      allowSocketRetry: true,
    );
    if (resp.statusCode == HttpStatus.ok ||
        resp.statusCode == HttpStatus.noContent) {
      return true;
    }
    if (resp.statusCode == HttpStatus.notFound) {
      return false;
    }
    throw HttpException(
      'Google Drive delete failed with HTTP ${resp.statusCode}',
      uri: uri,
    );
  }

  /// Deletes [fileId], ignoring HTTP 404.
  Future<void> deleteFileById(
    HttpClient client,
    Uri apiBaseUri,
    String fileId,
  ) async {
    await deleteFileByIdReturningFound(client, apiBaseUri, fileId);
  }

  /// Deletes [normalizedPath] using [_sessionCache] with stale-cache retry.
  Future<void> deleteFile(
    HttpClient client,
    Uri apiBaseUri,
    String normalizedPath,
  ) async {
    final parentId = await ensureParentFolderId(client, apiBaseUri);
    final resolved = await _sessionCache.resolve(
      normalizedPath,
      () => findFileId(client, apiBaseUri, parentId, normalizedPath),
    );
    _sessionCache.invalidate(normalizedPath);
    final fileId = resolved.fileId;
    if (fileId == null) return;
    final found = await deleteFileByIdReturningFound(
      client,
      apiBaseUri,
      fileId,
    );
    if (!found && resolved.fromCache) {
      final liveId = await findFileId(
        client,
        apiBaseUri,
        parentId,
        normalizedPath,
      );
      if (liveId != null && liveId != fileId) {
        await deleteFileByIdReturningFound(client, apiBaseUri, liveId);
      }
    }
  }
}
