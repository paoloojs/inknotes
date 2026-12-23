// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../../../core/logging/local_log_service.dart';
import '../google_drive_session_cache.dart';
import '../google_drive_streaming_helper.dart';
import 'google_drive_folder_index.dart';
import 'google_drive_http_client.dart';
import 'google_drive_models.dart';
import 'google_drive_protocol.dart';

/// Handles Google Drive file downloads and uploads (in-memory multipart,
/// in-memory resumable HTTP 308 chunking, and disk-backed streaming transfers
/// via [GoogleDriveStreamingHelper]).
final class GoogleDriveTransferClient {
  GoogleDriveTransferClient({
    required this.config,
    required GoogleDriveHttpClient httpClient,
    required this._folderIndex,
    required this._sessionCache,
    required this._streamingHelper,
    required this._logger,
    required this.resumableUploadThresholdBytes,
    required this.resumableChunkSizeBytes,
  }) : _http = httpClient;

  final GoogleDriveConfig config;
  final GoogleDriveHttpClient _http;
  final GoogleDriveFolderIndex _folderIndex;
  final GoogleDriveSessionCache _sessionCache;
  final GoogleDriveStreamingHelper _streamingHelper;
  final LocalLogService _logger;
  final int resumableUploadThresholdBytes;
  final int resumableChunkSizeBytes;

  /// Downloads [normalizedPath] into memory, retrying once if a cached Drive
  /// file ID returns HTTP 404.
  Future<Uint8List?> downloadFile(
    HttpClient client,
    Uri apiBaseUri,
    String normalizedPath,
  ) async {
    final parentId = await _folderIndex.ensureParentFolderId(
      client,
      apiBaseUri,
    );
    return _sessionCache.runWithStaleRetry<Uint8List?>(
      normalizedPath: normalizedPath,
      liveLookup: () =>
          _folderIndex.findFileId(client, apiBaseUri, parentId, normalizedPath),
      action: (fileId) async {
        if (fileId == null) return (stale: false, value: null);
        final uri = GoogleDriveProtocol.buildEndpointUri(
          apiBaseUri,
          <String>['files', fileId],
          queryParameters: const <String, String>{'alt': 'media'},
        );
        final resp = await _http.sendAuthedRequest(
          client,
          'GET',
          uri,
          allowSocketRetry: true,
        );
        if (resp.statusCode == HttpStatus.notFound) {
          return (stale: true, value: null);
        }
        if (resp.statusCode == HttpStatus.ok) {
          return (stale: false, value: resp.body);
        }
        throw HttpException(
          'Google Drive download failed with HTTP ${resp.statusCode}',
          uri: uri,
        );
      },
    );
  }

  /// Streams [normalizedPath] directly to [destinationFile] on disk.
  Future<bool> downloadFileToFile(
    HttpClient client,
    Uri apiBaseUri,
    String normalizedPath,
    File destinationFile,
  ) async {
    final parentId = await _folderIndex.ensureParentFolderId(
      client,
      apiBaseUri,
    );
    return _sessionCache.runWithStaleRetry<bool>(
      normalizedPath: normalizedPath,
      liveLookup: () =>
          _folderIndex.findFileId(client, apiBaseUri, parentId, normalizedPath),
      action: (fileId) async {
        if (fileId == null) return (stale: false, value: false);
        final mediaUri = GoogleDriveProtocol.buildEndpointUri(
          apiBaseUri,
          <String>['files', fileId],
          queryParameters: const <String, String>{'alt': 'media'},
        );
        final status = await _streamingHelper.downloadMediaToFile(
          client: client,
          mediaUri: mediaUri,
          destinationFile: destinationFile,
        );
        return status == DriveStreamDownloadStatus.ok
            ? (stale: false, value: true)
            : (stale: true, value: false);
      },
    );
  }

  /// Uploads an in-memory [bytes] payload using `uploadType=multipart` at or
  /// below [resumableUploadThresholdBytes] and `uploadType=resumable` above it.
  Future<void> uploadFile(
    HttpClient client,
    Uri apiBaseUri,
    Uri uploadBaseUri,
    String normalizedPath,
    Uint8List bytes,
  ) async {
    final parentId = await _folderIndex.ensureParentFolderId(
      client,
      apiBaseUri,
    );
    final outcome = await _sessionCache.runWithStaleRetry<DriveUploadOutcome>(
      normalizedPath: normalizedPath,
      liveLookup: () =>
          _folderIndex.findFileId(client, apiBaseUri, parentId, normalizedPath),
      action: (existingId) async {
        final metadata = GoogleDriveProtocol.buildUploadMetadata(
          normalizedPath,
          parentId,
          existingId,
        );
        final res = bytes.length > resumableUploadThresholdBytes
            ? await _uploadResumable(
                client: client,
                uploadBaseUri: uploadBaseUri,
                existingId: existingId,
                metadata: metadata,
                bytes: bytes,
              )
            : await _uploadMultipart(
                client: client,
                uploadBaseUri: uploadBaseUri,
                existingId: existingId,
                metadata: metadata,
                bytes: bytes,
              );
        return (stale: res.staleExistingId, value: res);
      },
    );
    _finalizeUploadOutcome(normalizedPath, uploadBaseUri, outcome);
  }

  /// Streams [sourceFile] from disk via [GoogleDriveStreamingHelper].
  Future<void> uploadFileFromFile(
    HttpClient client,
    Uri apiBaseUri,
    Uri uploadBaseUri,
    String normalizedPath,
    File sourceFile,
  ) async {
    final parentId = await _folderIndex.ensureParentFolderId(
      client,
      apiBaseUri,
    );
    final outcome = await _sessionCache.runWithStaleRetry<DriveUploadOutcome>(
      normalizedPath: normalizedPath,
      liveLookup: () =>
          _folderIndex.findFileId(client, apiBaseUri, parentId, normalizedPath),
      action: (existingId) async {
        final res = await _streamingHelper.uploadFromFile(
          client: client,
          uploadBaseUri: uploadBaseUri,
          existingId: existingId,
          metadata: GoogleDriveProtocol.buildUploadMetadata(
            normalizedPath,
            parentId,
            existingId,
          ),
          sourceFile: sourceFile,
          buildEndpointUri: GoogleDriveProtocol.buildEndpointUri,
          sendAuthedRequest: _http.sendAuthedRequest,
          generateMultipartBoundary:
              GoogleDriveProtocol.generateMultipartBoundary,
          buildMultipartRelatedBody:
              GoogleDriveProtocol.buildMultipartRelatedBody,
        );
        return (stale: res.staleExistingId, value: res);
      },
    );
    _finalizeUploadOutcome(normalizedPath, uploadBaseUri, outcome);
  }

  void _finalizeUploadOutcome(
    String normalizedPath,
    Uri uploadBaseUri,
    DriveUploadOutcome outcome,
  ) {
    if (outcome.staleExistingId) {
      throw HttpException(
        'Google Drive upload failed with HTTP 404',
        uri: GoogleDriveProtocol.sanitizedUriForDiagnostics(uploadBaseUri),
      );
    }
    if (outcome.fileId != null) {
      _sessionCache.put(normalizedPath, outcome.fileId!);
    }
  }

  Future<DriveUploadOutcome> _uploadMultipart({
    required HttpClient client,
    required Uri uploadBaseUri,
    required String? existingId,
    required Map<String, Object?> metadata,
    required Uint8List bytes,
  }) async {
    final boundary = GoogleDriveProtocol.generateMultipartBoundary();
    final multipartBody = GoogleDriveProtocol.buildMultipartRelatedBody(
      boundary: boundary,
      metadata: metadata,
      contentBytes: bytes,
    );
    final isPatch = existingId != null;
    final uploadUri = GoogleDriveProtocol.buildEndpointUri(
      uploadBaseUri,
      isPatch ? <String>['files', existingId] : const <String>['files'],
      queryParameters: const <String, String>{
        'uploadType': 'multipart',
        'fields': 'id',
      },
    );
    final resp = await _http.sendAuthedRequest(
      client,
      isPatch ? 'PATCH' : 'POST',
      uploadUri,
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: 'multipart/related; boundary=$boundary',
      },
      body: multipartBody,
      allowSocketRetry: isPatch,
    );
    if (isPatch && resp.statusCode == HttpStatus.notFound) {
      return (fileId: null, staleExistingId: true);
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Google Drive upload failed with HTTP ${resp.statusCode}',
        uri: uploadUri,
      );
    }
    final finalId = GoogleDriveProtocol.extractFileId(resp.body) ?? existingId;
    return (fileId: finalId, staleExistingId: false);
  }

  Future<DriveUploadOutcome> _uploadResumable({
    required HttpClient client,
    required Uri uploadBaseUri,
    required String? existingId,
    required Map<String, Object?> metadata,
    required Uint8List bytes,
  }) async {
    final totalBytes = bytes.length;
    final String method;
    final Uri initiateUri;
    if (existingId != null) {
      method = 'PATCH';
      initiateUri = GoogleDriveProtocol.buildEndpointUri(
        uploadBaseUri,
        <String>['files', existingId],
        queryParameters: const <String, String>{
          'uploadType': 'resumable',
          'fields': 'id',
        },
      );
    } else {
      method = 'POST';
      initiateUri = GoogleDriveProtocol.buildEndpointUri(
        uploadBaseUri,
        const <String>['files'],
        queryParameters: const <String, String>{
          'uploadType': 'resumable',
          'fields': 'id',
        },
      );
    }

    final metadataBytes = utf8.encode(jsonEncode(metadata));
    final initResp = await _http.sendAuthedRequest(
      client,
      method,
      initiateUri,
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
        'X-Upload-Content-Type': 'application/octet-stream',
        'X-Upload-Content-Length': '$totalBytes',
      },
      body: metadataBytes,
      allowSocketRetry: true,
    );
    if (existingId != null && initResp.statusCode == HttpStatus.notFound) {
      return (fileId: null, staleExistingId: true);
    }
    if (initResp.statusCode < 200 || initResp.statusCode >= 300) {
      _logger.log(
        'Google Drive resumable upload initiation failed with HTTP '
        '${initResp.statusCode}.',
        level: LogLevel.error,
        source: GoogleDriveConstants.logSource,
      );
      throw HttpException(
        'Google Drive resumable upload initiation failed with HTTP '
        '${initResp.statusCode}',
        uri: GoogleDriveProtocol.sanitizedUriForDiagnostics(initiateUri),
      );
    }

    final rawLocation = initResp.location?.trim();
    if (rawLocation == null || rawLocation.isEmpty) {
      _logger.log(
        'Google Drive resumable upload initiation omitted Location header.',
        level: LogLevel.error,
        source: GoogleDriveConstants.logSource,
      );
      throw HttpException(
        'Google Drive resumable upload initiation returned no Location header',
        uri: GoogleDriveProtocol.sanitizedUriForDiagnostics(initiateUri),
      );
    }

    final resolvedSessionUri = initiateUri.resolve(rawLocation);
    final sessionUri = GoogleDriveProtocol.validatedResumableSessionUri(
      resolvedSessionUri,
      uploadBaseUri,
      allowInsecureHttp: config.allowInsecureHttp,
      logger: _logger,
    );
    final safeSessionUri = GoogleDriveProtocol.sanitizedUriForDiagnostics(
      sessionUri,
    );

    var offset = 0;
    while (offset < totalBytes) {
      final endExclusive = min(offset + resumableChunkSizeBytes, totalBytes);
      // Use a zero-copy view over the original payload buffer for each chunk.
      final chunkView = Uint8List.sublistView(bytes, offset, endExclusive);
      final contentRange = 'bytes $offset-${endExclusive - 1}/$totalBytes';

      final chunkResp = await _http.sendAuthedRequest(
        client,
        'PUT',
        sessionUri,
        headers: <String, String>{
          HttpHeaders.contentTypeHeader: 'application/octet-stream',
          HttpHeaders.contentRangeHeader: contentRange,
        },
        body: chunkView,
        allowSocketRetry: true,
      );

      if (chunkResp.statusCode == HttpStatus.ok ||
          chunkResp.statusCode == HttpStatus.created) {
        return (
          fileId:
              GoogleDriveProtocol.extractFileId(chunkResp.body) ?? existingId,
          staleExistingId: false,
        );
      }

      if (chunkResp.statusCode == GoogleDriveConstants.statusResumeIncomplete) {
        final nextOffset = GoogleDriveProtocol.parseResumeRangeNextOffset(
          chunkResp.range,
          totalBytes,
        );
        if (nextOffset == null || nextOffset <= offset) {
          _logger.log(
            'Google Drive resumable upload stalled at byte offset '
            '$offset/$totalBytes (HTTP 308 without advancing Range).',
            level: LogLevel.error,
            source: GoogleDriveConstants.logSource,
          );
          throw HttpException(
            'Google Drive resumable upload did not advance (HTTP 308)',
            uri: safeSessionUri,
          );
        }
        if (nextOffset >= totalBytes) {
          _logger.log(
            'Google Drive resumable upload received HTTP 308 at end of payload '
            '($totalBytes bytes) without final 200/201 confirmation.',
            level: LogLevel.error,
            source: GoogleDriveConstants.logSource,
          );
          throw HttpException(
            'Google Drive resumable upload did not finalize with HTTP 200/201',
            uri: safeSessionUri,
          );
        }
        offset = nextOffset;
        continue;
      }

      _logger.log(
        'Google Drive resumable upload chunk ($offset-${endExclusive - 1}/'
        '$totalBytes) failed with HTTP ${chunkResp.statusCode}.',
        level: LogLevel.error,
        source: GoogleDriveConstants.logSource,
      );
      throw HttpException(
        'Google Drive resumable upload failed with HTTP ${chunkResp.statusCode}',
        uri: safeSessionUri,
      );
    }
    return (fileId: existingId, staleExistingId: false);
  }
}
