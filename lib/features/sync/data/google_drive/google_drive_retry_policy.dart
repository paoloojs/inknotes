// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'google_drive_models.dart';
import 'google_drive_protocol.dart';

/// Pure retry, exponential backoff, `Retry-After` parsing, and transient
/// HTTP/network error classification policy for Google Drive requests.
final class GoogleDriveRetryPolicy {
  GoogleDriveRetryPolicy({
    this.maxRetries = GoogleDriveConstants.defaultMaxRetries,
    this.initialBackoff = GoogleDriveConstants.defaultInitialBackoff,
    this.maxBackoff = GoogleDriveConstants.defaultMaxBackoff,
    DateTime Function()? clock,
  }) : assert(maxRetries >= 0, 'maxRetries must be non-negative'),
       assert(
         !initialBackoff.isNegative,
         'initialBackoff must be non-negative',
       ),
       assert(!maxBackoff.isNegative, 'maxBackoff must be non-negative'),
       _clock = clock ?? DateTime.now;

  static const List<String> _transientHttpExceptionPatterns = <String>[
    'connection abort',
    'connection reset',
    'connection closed',
    'broken pipe',
  ];

  final int maxRetries;
  final Duration initialBackoff;
  final Duration maxBackoff;
  final DateTime Function() _clock;

  /// Clamps [value] into the closed interval `[minValue, maxValue]`.
  static Duration clampDuration(
    Duration value,
    Duration minValue,
    Duration maxValue,
  ) {
    if (value < minValue) return minValue;
    if (value > maxValue) return maxValue;
    return value;
  }

  /// Returns `true` when [body] is a Google API JSON error payload carrying a
  /// `rateLimitExceeded` or `userRateLimitExceeded` reason.
  static bool isRateLimitForbiddenBody(Uint8List body) {
    final decoded = GoogleDriveProtocol.decodeJsonMap(body);
    if (decoded == null) return false;

    bool isRateLimitReason(Object? value) {
      if (value is! String) return false;
      final normalized = value.trim().toLowerCase();
      return normalized == 'ratelimitexceeded' ||
          normalized == 'userratelimitexceeded';
    }

    if (isRateLimitReason(decoded['reason'])) {
      return true;
    }

    final error = decoded['error'];
    if (error is Map) {
      if (isRateLimitReason(error['reason'])) {
        return true;
      }
      final errors = error['errors'];
      if (errors is List) {
        for (final item in errors) {
          if (item is Map && isRateLimitReason(item['reason'])) {
            return true;
          }
        }
      }
      final details = error['details'];
      if (details is List) {
        for (final item in details) {
          if (item is Map && isRateLimitReason(item['reason'])) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Returns `true` when [error] is a transient [HttpException] caused by an
  /// abrupt socket or connection drop (for example, Android's
  /// `HttpException: Software caused connection abort`).
  static bool isTransientHttpException(HttpException error) {
    final messageLower = error.message.toLowerCase();
    for (final pattern in _transientHttpExceptionPatterns) {
      if (messageLower.contains(pattern)) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` when [error] is a transient transport or TLS handshake
  /// failure that is safe to retry for idempotent Google Drive requests.
  static bool isRetryableNetworkException(Object error) {
    if (error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException) {
      return true;
    }
    if (error is HttpException) {
      return isTransientHttpException(error);
    }
    return false;
  }

  /// Returns `true` when [statusCode] (and optional JSON [body] for HTTP 403
  /// rate-limit errors) indicates a transient server or quota condition.
  static bool isTransientHttpStatus(int statusCode, Uint8List body) {
    if (statusCode == GoogleDriveConstants.statusTooManyRequests ||
        statusCode == HttpStatus.internalServerError ||
        statusCode == HttpStatus.badGateway ||
        statusCode == HttpStatus.serviceUnavailable ||
        statusCode == HttpStatus.gatewayTimeout) {
      return true;
    }
    if (statusCode == HttpStatus.forbidden) {
      return isRateLimitForbiddenBody(body);
    }
    return false;
  }

  /// Parses an HTTP `Retry-After` header (delta-seconds or IMF-fixdate) and
  /// clamps the resulting delay to `[Duration.zero, maxBackoff]`.
  Duration? parseRetryAfter(String? rawHeader) {
    if (rawHeader == null) return null;
    final trimmed = rawHeader.trim();
    if (trimmed.isEmpty) return null;

    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      if (seconds <= 0) return Duration.zero;
      return clampDuration(
        Duration(seconds: seconds),
        Duration.zero,
        maxBackoff,
      );
    }

    try {
      final retryAt = HttpDate.parse(trimmed).toUtc();
      final delta = retryAt.difference(_clock().toUtc());
      if (delta <= Duration.zero) return Duration.zero;
      return clampDuration(delta, Duration.zero, maxBackoff);
    } on HttpException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Computes the delay before retrying attempt [retryAttempt] (0-based),
  /// honoring [retryAfterHeader] when present and otherwise using capped
  /// exponential backoff.
  Duration computeRetryDelay(int retryAttempt, {String? retryAfterHeader}) {
    final retryAfter = parseRetryAfter(retryAfterHeader);
    if (retryAfter != null) {
      return retryAfter;
    }
    if (initialBackoff <= Duration.zero || maxBackoff <= Duration.zero) {
      return Duration.zero;
    }
    final clampedShift = retryAttempt.clamp(0, 30);
    final multiplier = 1 << clampedShift;
    final maxMicros = maxBackoff.inMicroseconds;
    final baseMicros = initialBackoff.inMicroseconds;
    if (baseMicros >= maxMicros) {
      return maxBackoff;
    }
    if (multiplier > maxMicros ~/ baseMicros) {
      return maxBackoff;
    }
    return Duration(microseconds: baseMicros * multiplier);
  }
}
