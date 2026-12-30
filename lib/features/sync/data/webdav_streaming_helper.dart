// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'http_file_stream_sink.dart';

/// File-backed HTTP streaming helpers for `WebDavSyncProvider` so large binary
/// transfers (`.ink`, `source.pdf`, assets) never accumulate full payloads in
/// RAM (`BytesBuilder` / `Uint8List`).
abstract final class WebDavStreamingHelper {
  /// Streams a WebDAV `GET` response directly to a temporary sibling file and
  /// atomically promotes it to [destinationFile] on HTTP 200.
  ///
  /// Enforces [connectionTimeout], per-chunk [receiveTimeout], [maxBytes], and
  /// `followRedirects = false`. Deletes any partial temporary file on error.
  /// Returns `false` on HTTP 404.
  static Future<bool> downloadToFile({
    required HttpClient client,
    required Uri fileUri,
    required File destinationFile,
    required Duration connectionTimeout,
    required Duration receiveTimeout,
    required int maxBytes,
    required void Function(HttpClientRequest request) applyAuthHeaders,
  }) async {
    final HttpClientRequest request;
    try {
      request = await client.openUrl('GET', fileUri).timeout(connectionTimeout);
    } on TimeoutException {
      throw TimeoutException(
        'WebDAV connection timed out after '
        '${connectionTimeout.inMilliseconds}ms (GET $fileUri)',
        connectionTimeout,
      );
    }
    request.followRedirects = false;
    request.maxRedirects = 0;
    applyAuthHeaders(request);

    final HttpClientResponse response;
    try {
      response = await request.close().timeout(receiveTimeout);
    } on TimeoutException {
      request.abort();
      throw TimeoutException(
        'WebDAV response timed out after '
        '${receiveTimeout.inMilliseconds}ms (GET $fileUri)',
        receiveTimeout,
      );
    }

    if (response.statusCode >= 300 && response.statusCode < 400) {
      await HttpFileStreamSink.cancelResponseStream(response);
      throw HttpException(
        'WebDAV GET redirect refused (HTTP ${response.statusCode}); '
        'redirects are disabled to protect credentials.',
        uri: fileUri,
      );
    }
    if (response.statusCode == HttpStatus.notFound) {
      await HttpFileStreamSink.cancelResponseStream(response);
      return false;
    }
    if (response.statusCode != HttpStatus.ok) {
      await HttpFileStreamSink.cancelResponseStream(response);
      throw HttpException(
        'WebDAV GET failed with HTTP ${response.statusCode}',
        uri: fileUri,
      );
    }

    await HttpFileStreamSink.writeResponseToFile(
      response: response,
      destinationFile: destinationFile,
      diagnosticUri: fileUri,
      receiveTimeout: receiveTimeout,
      maxBytes: maxBytes,
      providerLabel: 'WebDAV',
    );
    return true;
  }

  /// Streams [sourceFile] directly into a WebDAV `PUT` request without reading
  /// the entire file into RAM.
  static Future<void> uploadFromFile({
    required HttpClient client,
    required Uri fileUri,
    required File sourceFile,
    required Duration connectionTimeout,
    required Duration receiveTimeout,
    required void Function(HttpClientRequest request) applyAuthHeaders,
  }) async {
    final fileLength = await sourceFile.length();
    final HttpClientRequest request;
    try {
      request = await client.openUrl('PUT', fileUri).timeout(connectionTimeout);
    } on TimeoutException {
      throw TimeoutException(
        'WebDAV connection timed out after '
        '${connectionTimeout.inMilliseconds}ms (PUT $fileUri)',
        connectionTimeout,
      );
    }
    request.followRedirects = false;
    request.maxRedirects = 0;
    applyAuthHeaders(request);
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/octet-stream',
    );
    request.contentLength = fileLength;

    final iterator = StreamIterator<List<int>>(sourceFile.openRead());
    try {
      while (await iterator.moveNext().timeout(receiveTimeout)) {
        request.add(iterator.current);
        await request.flush().timeout(receiveTimeout);
      }
    } on TimeoutException {
      request.abort();
      throw TimeoutException(
        'WebDAV upload stream timed out after '
        '${receiveTimeout.inMilliseconds}ms (PUT $fileUri)',
        receiveTimeout,
      );
    } on Object {
      request.abort();
      rethrow;
    } finally {
      try {
        await iterator.cancel();
      } on Object {
        // Best-effort cleanup of file read iterator.
      }
    }

    final HttpClientResponse response;
    try {
      response = await request.close().timeout(receiveTimeout);
    } on TimeoutException {
      request.abort();
      throw TimeoutException(
        'WebDAV response timed out after '
        '${receiveTimeout.inMilliseconds}ms (PUT $fileUri)',
        receiveTimeout,
      );
    }

    await HttpFileStreamSink.cancelResponseStream(response);

    if (response.statusCode >= 300 && response.statusCode < 400) {
      throw HttpException(
        'WebDAV PUT redirect refused (HTTP ${response.statusCode}); '
        'redirects are disabled to protect credentials.',
        uri: fileUri,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'WebDAV PUT failed with HTTP ${response.statusCode}',
        uri: fileUri,
      );
    }
  }
}
