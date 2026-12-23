// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import '../domain/sync_remote_provider.dart';

/// Minimal Drive file descriptor returned by path queries for conditional CAS.
final class DriveMatchingFile {
  const DriveMatchingFile({
    required this.id,
    this.createdTime,
    this.md5Checksum,
  });

  final String id;
  final String? createdTime;
  final String? md5Checksum;

  /// Deterministic total order: earliest `createdTime`, then smallest `id`.
  static int compareWinner(DriveMatchingFile a, DriveMatchingFile b) {
    final tA = a.createdTime ?? '';
    final tB = b.createdTime ?? '';
    if (tA.isNotEmpty && tB.isNotEmpty) {
      final tCmp = tA.compareTo(tB);
      if (tCmp != 0) return tCmp;
    } else if (tA.isNotEmpty) {
      return -1;
    } else if (tB.isNotEmpty) {
      return 1;
    }
    return a.id.compareTo(b.id);
  }
}

/// Minimal HTTP response projection passed from `GoogleDriveSyncProvider`.
typedef DriveHttpReply = ({int statusCode, Uint8List body, String? etag});

/// Implements optimistic concurrency control (`downloadFileWithEtag` and
/// `uploadFileIfMatch`) for `GoogleDriveSyncProvider`:
/// - `PATCH` updates attach HTTP `If-Match: <etag>` and map HTTP `412` to `false`.
/// - `POST` creations (`ifNoneMatch: true`) guard against Google Drive's
///   duplicate-filename semantics by re-listing matching files after `POST`,
///   deterministically electing the earliest `(createdTime, id)` winner, and
///   deleting the losing duplicate file before returning `false`.
final class GoogleDriveConditionalHelper {
  const GoogleDriveConditionalHelper({required this._logger});

  static const String _logSource = 'GoogleDriveConditionalHelper';
  static const String _inknotesPathProperty = 'inknotesPath';

  final LocalLogService _logger;

  /// Downloads [normalizedPath] paired with its ETag (HTTP `ETag` header,
  /// falling back to Drive metadata `ETag`/`version`/`md5Checksum`).
  Future<SyncRemoteObject?> downloadFileWithEtag({
    required HttpClient client,
    required Uri apiBaseUri,
    required String parentId,
    required String normalizedPath,
    required Future<List<DriveMatchingFile>> Function(
      HttpClient client,
      Uri apiBaseUri,
      String parentId,
      String normalizedPath,
    )
    findMatchingFiles,
    required Uri Function(
      Uri baseUri,
      List<String> extraSegments, {
      Map<String, String>? queryParameters,
    })
    buildEndpointUri,
    required Future<DriveHttpReply> Function(
      HttpClient client,
      String method,
      Uri uri, {
      Map<String, String>? headers,
      List<int>? body,
      bool allowSocketRetry,
    })
    sendAuthed,
  }) async {
    final matches = await findMatchingFiles(
      client,
      apiBaseUri,
      parentId,
      normalizedPath,
    );
    if (matches.isEmpty) return null;

    final sorted = List<DriveMatchingFile>.from(matches)
      ..sort(DriveMatchingFile.compareWinner);
    final entry = sorted.first;

    final mediaUri = buildEndpointUri(
      apiBaseUri,
      <String>['files', entry.id],
      queryParameters: const <String, String>{'alt': 'media'},
    );
    final resp = await sendAuthed(
      client,
      'GET',
      mediaUri,
      allowSocketRetry: true,
    );
    if (resp.statusCode == HttpStatus.notFound) {
      return null;
    }
    if (resp.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Google Drive download failed with HTTP ${resp.statusCode}',
        uri: mediaUri,
      );
    }

    var etag = _nonEmptyTrimmed(resp.etag);
    if (etag == null) {
      final metaUri = buildEndpointUri(
        apiBaseUri,
        <String>['files', entry.id],
        queryParameters: const <String, String>{
          'fields': 'id,version,md5Checksum',
        },
      );
      final metaResp = await sendAuthed(
        client,
        'GET',
        metaUri,
        allowSocketRetry: true,
      );
      if (metaResp.statusCode == HttpStatus.ok) {
        etag = _nonEmptyTrimmed(metaResp.etag);
        if (etag == null) {
          final decoded = _tryDecodeJsonMap(metaResp.body);
          etag =
              _nonEmptyTrimmed(decoded?['version'] as String?) ??
              _nonEmptyTrimmed(decoded?['md5Checksum'] as String?);
        }
      }
    }
    etag ??= _nonEmptyTrimmed(entry.md5Checksum);

    return SyncRemoteObject(bytes: resp.body, etag: etag);
  }

  /// Conditionally uploads [bytes] to [normalizedPath].
  Future<bool> uploadFileIfMatch({
    required HttpClient client,
    required Uri apiBaseUri,
    required Uri uploadBaseUri,
    required String parentId,
    required String normalizedPath,
    required Uint8List bytes,
    String? ifMatchEtag,
    bool ifNoneMatch = false,
    required Future<List<DriveMatchingFile>> Function(
      HttpClient client,
      Uri apiBaseUri,
      String parentId,
      String normalizedPath,
    )
    findMatchingFiles,
    required Uri Function(
      Uri baseUri,
      List<String> extraSegments, {
      Map<String, String>? queryParameters,
    })
    buildEndpointUri,
    required Future<DriveHttpReply> Function(
      HttpClient client,
      String method,
      Uri uri, {
      Map<String, String>? headers,
      List<int>? body,
      bool allowSocketRetry,
    })
    sendAuthed,
    required Future<void> Function(
      HttpClient client,
      Uri apiBaseUri,
      String fileId,
    )
    deleteFileById,
    required String Function() generateMultipartBoundary,
    required Uint8List Function({
      required String boundary,
      required Map<String, Object?> metadata,
      required Uint8List contentBytes,
    })
    buildMultipartRelatedBody,
  }) async {
    final existing = await findMatchingFiles(
      client,
      apiBaseUri,
      parentId,
      normalizedPath,
    );

    if (ifNoneMatch) {
      if (existing.isNotEmpty) {
        return false;
      }
      final boundary = generateMultipartBoundary();
      final metadata = <String, Object?>{
        'name': normalizedPath,
        'parents': <String>[parentId],
        'appProperties': <String, String>{
          _inknotesPathProperty: normalizedPath,
        },
      };
      final multipartBody = buildMultipartRelatedBody(
        boundary: boundary,
        metadata: metadata,
        contentBytes: bytes,
      );
      final createUri = buildEndpointUri(
        uploadBaseUri,
        const <String>['files'],
        queryParameters: const <String, String>{
          'uploadType': 'multipart',
          'fields': 'id,createdTime',
        },
      );
      final resp = await sendAuthed(
        client,
        'POST',
        createUri,
        headers: <String, String>{
          HttpHeaders.contentTypeHeader:
              'multipart/related; boundary=$boundary',
        },
        body: multipartBody,
        allowSocketRetry: false,
      );
      if (resp.statusCode == HttpStatus.preconditionFailed) {
        return false;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'Google Drive conditional upload failed with HTTP ${resp.statusCode}',
          uri: createUri,
        );
      }

      final createdId = _nonEmptyTrimmed(
        _tryDecodeJsonMap(resp.body)?['id'] as String?,
      );
      final afterCreate = await findMatchingFiles(
        client,
        apiBaseUri,
        parentId,
        normalizedPath,
      );
      if (afterCreate.length > 1 && createdId != null) {
        final sorted = List<DriveMatchingFile>.from(afterCreate)
          ..sort(DriveMatchingFile.compareWinner);
        if (sorted.first.id != createdId) {
          _logger.log(
            'Google Drive concurrent create race detected for '
            '"$normalizedPath"; removing losing duplicate "$createdId".',
            level: LogLevel.warn,
            source: _logSource,
          );
          try {
            await deleteFileById(client, apiBaseUri, createdId);
          } on Object catch (e, st) {
            _logger.recordError(
              e,
              st,
              context: 'GoogleDriveConditionalHelper.cleanupDuplicate',
            );
          }
          return false;
        }
      }
      return true;
    }

    final cleanEtag = _nonEmptyTrimmed(ifMatchEtag);
    if (cleanEtag != null) {
      if (existing.isEmpty) {
        return false;
      }
      final sorted = List<DriveMatchingFile>.from(existing)
        ..sort(DriveMatchingFile.compareWinner);
      final targetId = sorted.first.id;

      final boundary = generateMultipartBoundary();
      final metadata = <String, Object?>{
        'name': normalizedPath,
        'appProperties': <String, String>{
          _inknotesPathProperty: normalizedPath,
        },
      };
      final multipartBody = buildMultipartRelatedBody(
        boundary: boundary,
        metadata: metadata,
        contentBytes: bytes,
      );
      final patchUri = buildEndpointUri(
        uploadBaseUri,
        <String>['files', targetId],
        queryParameters: const <String, String>{'uploadType': 'multipart'},
      );
      final resp = await sendAuthed(
        client,
        'PATCH',
        patchUri,
        headers: <String, String>{
          HttpHeaders.contentTypeHeader:
              'multipart/related; boundary=$boundary',
          HttpHeaders.ifMatchHeader: cleanEtag,
        },
        body: multipartBody,
        allowSocketRetry: true,
      );
      if (resp.statusCode == HttpStatus.preconditionFailed) {
        return false;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'Google Drive conditional update failed with HTTP ${resp.statusCode}',
          uri: patchUri,
        );
      }
      return true;
    }

    return false;
  }

  static String? _nonEmptyTrimmed(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, Object?>? _tryDecodeJsonMap(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }
}
