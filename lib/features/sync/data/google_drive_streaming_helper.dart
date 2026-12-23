// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import 'http_file_stream_sink.dart';

/// Outcome of streaming a Google Drive media download directly to disk.
enum DriveStreamDownloadStatus { ok, notFound }

/// Minimal HTTP reply contract shared with `GoogleDriveSyncProvider`.
typedef DriveStreamHttpReply = ({
  int statusCode,
  Uint8List body,
  String? retryAfter,
  String? location,
  String? range,
  String? etag,
});

/// File-backed streaming download and chunked `RandomAccessFile` resumable
/// upload helpers for `GoogleDriveSyncProvider`.
final class GoogleDriveStreamingHelper {
  GoogleDriveStreamingHelper({
    required this._logger,
    required this.maxDownloadBytes,
    required this.receiveTimeout,
    required this.maxRetries,
    required this.resumableUploadThresholdBytes,
    required this.resumableChunkSizeBytes,
    required this._delayFn,
    required this._computeRetryDelay,
    required this._ensureValidAccessToken,
    required this._canRefreshToken,
    required this._isTransientHttpStatus,
    required this._isRetryableNetworkException,
    required this._sanitizedUriForDiagnostics,
    required this._validatedResumableSessionUri,
    required this._parseResumeRangeNextOffset,
  });

  static const String _logSource = 'GoogleDriveStreamingHelper';
  static const int _statusResumeIncomplete = 308;

  final LocalLogService _logger;
  final int maxDownloadBytes;
  final Duration receiveTimeout;
  final int maxRetries;
  final int resumableUploadThresholdBytes;
  final int resumableChunkSizeBytes;
  final Future<void> Function(Duration delay) _delayFn;
  final Duration Function(int retryAttempt, {String? retryAfterHeader})
  _computeRetryDelay;
  final Future<String> Function({bool forceRefresh}) _ensureValidAccessToken;
  final bool Function() _canRefreshToken;
  final bool Function(int statusCode, Uint8List body) _isTransientHttpStatus;
  final bool Function(Object error) _isRetryableNetworkException;
  final Uri Function(Uri uri) _sanitizedUriForDiagnostics;
  final Uri Function(Uri candidate, Uri uploadBaseUri)
  _validatedResumableSessionUri;
  final int? Function(String? rawRange, int totalBytes)
  _parseResumeRangeNextOffset;

  /// Streams `GET /files/{fileId}?alt=media` directly to a temporary file and
  /// atomically promotes it to [destinationFile], retrying on 401 (refresh
  /// once), 429, 403 rateLimitExceeded, 5xx, and transient network drops.
  Future<DriveStreamDownloadStatus> downloadMediaToFile({
    required HttpClient client,
    required Uri mediaUri,
    required File destinationFile,
  }) async {
    var accessToken = await _ensureValidAccessToken();
    var didRefreshOn401 = false;
    var retryAttempt = 0;

    while (true) {
      try {
        final request = await client.openUrl('GET', mediaUri);
        request.followRedirects = false;
        request.maxRedirects = 0;
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $accessToken',
        );

        final HttpClientResponse response;
        try {
          response = await request.close().timeout(receiveTimeout);
        } on TimeoutException {
          request.abort();
          throw TimeoutException(
            'Google Drive download timed out after '
            '${receiveTimeout.inMilliseconds}ms',
            receiveTimeout,
          );
        }

        if (response.statusCode == HttpStatus.notFound) {
          await HttpFileStreamSink.cancelResponseStream(response);
          return DriveStreamDownloadStatus.notFound;
        }

        if (response.statusCode == HttpStatus.unauthorized &&
            !didRefreshOn401 &&
            _canRefreshToken()) {
          await HttpFileStreamSink.cancelResponseStream(response);
          didRefreshOn401 = true;
          accessToken = await _ensureValidAccessToken(forceRefresh: true);
          continue;
        }

        if (response.statusCode != HttpStatus.ok) {
          final errorBody = await _readBoundedErrorBody(response);
          final retryAfter = response.headers.value(
            HttpHeaders.retryAfterHeader,
          );
          if (_isTransientHttpStatus(response.statusCode, errorBody) &&
              retryAttempt < maxRetries) {
            final delay = _computeRetryDelay(
              retryAttempt,
              retryAfterHeader: retryAfter,
            );
            retryAttempt++;
            _logger.log(
              'Google Drive streaming GET ${_sanitizedUriForDiagnostics(mediaUri)} '
              'returned HTTP ${response.statusCode}; retrying '
              '($retryAttempt/$maxRetries) in ${delay.inMilliseconds}ms.',
              level: LogLevel.warn,
              source: _logSource,
            );
            await _delayFn(delay);
            continue;
          }
          throw HttpException(
            'Google Drive download failed with HTTP ${response.statusCode}',
            uri: _sanitizedUriForDiagnostics(mediaUri),
          );
        }

        await HttpFileStreamSink.writeResponseToFile(
          response: response,
          destinationFile: destinationFile,
          diagnosticUri: _sanitizedUriForDiagnostics(mediaUri),
          receiveTimeout: receiveTimeout,
          maxBytes: maxDownloadBytes,
          providerLabel: 'Google Drive',
        );
        return DriveStreamDownloadStatus.ok;
      } on Object catch (e) {
        if (!_isRetryableNetworkException(e) || retryAttempt >= maxRetries) {
          rethrow;
        }
        final delay = _computeRetryDelay(retryAttempt);
        retryAttempt++;
        _logger.log(
          'Google Drive streaming GET ${_sanitizedUriForDiagnostics(mediaUri)} '
          'hit ${e.runtimeType}; retrying ($retryAttempt/$maxRetries) in '
          '${delay.inMilliseconds}ms.',
          level: LogLevel.warn,
          source: _logSource,
        );
        await _delayFn(delay);
      }
    }
  }

  /// Uploads [sourceFile] using `uploadType=resumable` reading fixed chunks
  /// from [RandomAccessFile] when above [resumableUploadThresholdBytes], or
  /// multipart for small files.
  ///
  /// Returns `(fileId, notFoundOnExistingId)` so the caller can invalidate a
  /// stale cached `existingId` on HTTP 404.
  Future<({String? fileId, bool staleExistingId})> uploadFromFile({
    required HttpClient client,
    required Uri uploadBaseUri,
    required String? existingId,
    required Map<String, Object?> metadata,
    required File sourceFile,
    required Uri Function(
      Uri baseUri,
      List<String> extraSegments, {
      Map<String, String>? queryParameters,
    })
    buildEndpointUri,
    required Future<DriveStreamHttpReply> Function(
      HttpClient client,
      String method,
      Uri uri, {
      Map<String, String>? headers,
      List<int>? body,
      bool allowSocketRetry,
    })
    sendAuthedRequest,
    required String Function() generateMultipartBoundary,
    required Uint8List Function({
      required String boundary,
      required Map<String, Object?> metadata,
      required Uint8List contentBytes,
    })
    buildMultipartRelatedBody,
  }) async {
    final totalBytes = await sourceFile.length();

    if (totalBytes <= resumableUploadThresholdBytes) {
      final bytes = await sourceFile.readAsBytes();
      final boundary = generateMultipartBoundary();
      final multipartBody = buildMultipartRelatedBody(
        boundary: boundary,
        metadata: metadata,
        contentBytes: bytes,
      );
      final String method;
      final Uri uploadUri;
      if (existingId != null) {
        method = 'PATCH';
        uploadUri = buildEndpointUri(
          uploadBaseUri,
          <String>['files', existingId],
          queryParameters: const <String, String>{
            'uploadType': 'multipart',
            'fields': 'id',
          },
        );
      } else {
        method = 'POST';
        uploadUri = buildEndpointUri(
          uploadBaseUri,
          const <String>['files'],
          queryParameters: const <String, String>{
            'uploadType': 'multipart',
            'fields': 'id',
          },
        );
      }
      final resp = await sendAuthedRequest(
        client,
        method,
        uploadUri,
        headers: <String, String>{
          HttpHeaders.contentTypeHeader:
              'multipart/related; boundary=$boundary',
        },
        body: multipartBody,
        allowSocketRetry: existingId != null,
      );
      if (existingId != null && resp.statusCode == HttpStatus.notFound) {
        return (fileId: null, staleExistingId: true);
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'Google Drive upload failed with HTTP ${resp.statusCode}',
          uri: _sanitizedUriForDiagnostics(uploadUri),
        );
      }
      return (
        fileId: _extractFileId(resp.body) ?? existingId,
        staleExistingId: false,
      );
    }

    // Resumable chunked upload streamed directly from RandomAccessFile.
    final String method;
    final Uri initiateUri;
    if (existingId != null) {
      method = 'PATCH';
      initiateUri = buildEndpointUri(
        uploadBaseUri,
        <String>['files', existingId],
        queryParameters: const <String, String>{
          'uploadType': 'resumable',
          'fields': 'id',
        },
      );
    } else {
      method = 'POST';
      initiateUri = buildEndpointUri(
        uploadBaseUri,
        const <String>['files'],
        queryParameters: const <String, String>{
          'uploadType': 'resumable',
          'fields': 'id',
        },
      );
    }

    final metadataBytes = utf8.encode(jsonEncode(metadata));
    final initResp = await sendAuthedRequest(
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
      throw HttpException(
        'Google Drive resumable upload initiation failed with HTTP '
        '${initResp.statusCode}',
        uri: _sanitizedUriForDiagnostics(initiateUri),
      );
    }

    final rawLocation = initResp.location?.trim();
    if (rawLocation == null || rawLocation.isEmpty) {
      throw HttpException(
        'Google Drive resumable upload initiation returned no Location header',
        uri: _sanitizedUriForDiagnostics(initiateUri),
      );
    }

    final sessionUri = _validatedResumableSessionUri(
      initiateUri.resolve(rawLocation),
      uploadBaseUri,
    );
    final safeSessionUri = _sanitizedUriForDiagnostics(sessionUri);

    final raf = await sourceFile.open(mode: FileMode.read);
    try {
      var offset = 0;
      while (offset < totalBytes) {
        final chunkLen = min(resumableChunkSizeBytes, totalBytes - offset);
        await raf.setPosition(offset);
        final chunkBytes = await raf.read(chunkLen);
        final endExclusive = offset + chunkBytes.length;
        final contentRange = 'bytes $offset-${endExclusive - 1}/$totalBytes';

        final chunkResp = await sendAuthedRequest(
          client,
          'PUT',
          sessionUri,
          headers: <String, String>{
            HttpHeaders.contentTypeHeader: 'application/octet-stream',
            HttpHeaders.contentRangeHeader: contentRange,
          },
          body: chunkBytes,
          allowSocketRetry: true,
        );

        if (chunkResp.statusCode == HttpStatus.ok ||
            chunkResp.statusCode == HttpStatus.created) {
          return (
            fileId: _extractFileId(chunkResp.body) ?? existingId,
            staleExistingId: false,
          );
        }

        if (chunkResp.statusCode == _statusResumeIncomplete) {
          final nextOffset = _parseResumeRangeNextOffset(
            chunkResp.range,
            totalBytes,
          );
          if (nextOffset == null || nextOffset <= offset) {
            throw HttpException(
              'Google Drive resumable upload did not advance (HTTP 308)',
              uri: safeSessionUri,
            );
          }
          if (nextOffset >= totalBytes) {
            throw HttpException(
              'Google Drive resumable upload did not finalize with HTTP 200/201',
              uri: safeSessionUri,
            );
          }
          offset = nextOffset;
          continue;
        }

        throw HttpException(
          'Google Drive resumable upload failed with HTTP ${chunkResp.statusCode}',
          uri: safeSessionUri,
        );
      }
      return (fileId: existingId, staleExistingId: false);
    } finally {
      await raf.close();
    }
  }

  static Future<Uint8List> _readBoundedErrorBody(
    HttpClientResponse response,
  ) async {
    const cap = 64 * 1024;
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in response) {
      final remaining = cap - total;
      if (remaining <= 0) break;
      if (chunk.length <= remaining) {
        builder.add(chunk);
        total += chunk.length;
      } else {
        builder.add(chunk.sublist(0, remaining));
        total += remaining;
        break;
      }
    }
    return builder.takeBytes();
  }

  static String? _extractFileId(Uint8List body) {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(body, allowMalformed: true));
      if (decoded is Map<String, Object?>) {
        final id = decoded['id'];
        if (id is String && id.trim().isNotEmpty) return id.trim();
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
