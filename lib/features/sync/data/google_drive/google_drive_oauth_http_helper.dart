// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Bounded, timeout-guarded `dart:io` [HttpClientResponse] helpers for
/// `GoogleDriveOAuthClient` so OAuth token exchanges and revocations can never
/// hang indefinitely or exhaust memory on hostile/stalled responses.
abstract final class GoogleDriveOAuthHttpHelper {
  static const int maxOAuthResponseBytes = 1024 * 1024;

  /// Closes [request] with [receiveTimeout], aborting the request cleanly if
  /// the response headers do not arrive in time.
  static Future<HttpClientResponse> closeWithTimeout(
    HttpClientRequest request,
    Duration receiveTimeout,
  ) async {
    try {
      return await request.close().timeout(receiveTimeout);
    } on TimeoutException {
      request.abort();
      throw TimeoutException(
        'Google OAuth response timed out after '
        '${receiveTimeout.inMilliseconds}ms',
        receiveTimeout,
      );
    }
  }

  /// Reads [response] up to [maxBytes] enforcing per-chunk [receiveTimeout].
  static Future<Uint8List> readBoundedResponseBytes(
    HttpClientResponse response, {
    required Duration receiveTimeout,
    int maxBytes = maxOAuthResponseBytes,
  }) async {
    final declaredLength = int.tryParse(
      response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
    );
    if (declaredLength != null && declaredLength > maxBytes) {
      throw HttpException(
        'OAuth response exceeds maximum allowed size ($maxBytes bytes).',
      );
    }
    final builder = BytesBuilder(copy: false);
    var totalBytes = 0;
    final iterator = StreamIterator<List<int>>(response);
    try {
      while (await iterator.moveNext().timeout(receiveTimeout)) {
        final chunk = iterator.current;
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          throw HttpException(
            'OAuth response exceeded maximum allowed size ($maxBytes bytes).',
          );
        }
        builder.add(chunk);
      }
    } finally {
      try {
        await iterator.cancel();
      } on Object {
        // Best-effort cancellation on timeout or byte cap exceeded.
      }
    }
    return builder.takeBytes();
  }

  /// Drains [response] with [receiveTimeout] and [maxBytes] cap so best-effort
  /// revocation cannot stall indefinitely.
  static Future<void> drainBounded(
    HttpClientResponse response, {
    required Duration receiveTimeout,
    int maxBytes = maxOAuthResponseBytes,
  }) async {
    var totalBytes = 0;
    final iterator = StreamIterator<List<int>>(response);
    try {
      while (await iterator.moveNext().timeout(receiveTimeout)) {
        totalBytes += iterator.current.length;
        if (totalBytes > maxBytes) break;
      }
    } finally {
      try {
        await iterator.cancel();
      } on Object {
        // Best-effort cancellation after drain or timeout.
      }
    }
  }
}
