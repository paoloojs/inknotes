// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../../../core/logging/local_log_service.dart';
import '../google_drive_conditional_helper.dart';
import '../google_drive_oauth_client.dart';
import 'google_drive_models.dart';
import 'google_drive_protocol.dart';
import 'google_drive_retry_policy.dart';

/// Authenticated `dart:io` [HttpClient] transport for Google Drive REST v3.
///
/// Manages OAuth 2.0 bearer token freshness (including single-shot HTTP 401
/// refresh-and-retry), disables automatic redirect following to prevent token
/// leakage and allow HTTP 308 resumable replies through, and retries transient
/// HTTP/socket failures using [retryPolicy].
final class GoogleDriveHttpClient {
  GoogleDriveHttpClient({
    required this._tokens,
    required this.retryPolicy,
    this._oauthClient,
    this._onTokensRefreshed,
    this._httpClient,
    LocalLogService? logger,
    Future<void> Function(Duration delay)? delayFn,
  }) : _logger = logger ?? LocalLogService.instance,
       _delayFn = delayFn ?? _defaultDelay;

  static Future<void> _defaultDelay(Duration delay) =>
      Future<void>.delayed(delay);

  final GoogleDriveRetryPolicy retryPolicy;
  GoogleDriveTokens _tokens;
  final GoogleDriveOAuthClient? _oauthClient;
  final void Function(GoogleDriveTokens refreshed)? _onTokensRefreshed;
  final HttpClient? _httpClient;
  final LocalLogService _logger;
  final Future<void> Function(Duration delay) _delayFn;

  /// Latest OAuth token snapshot (updated in place after token refresh).
  GoogleDriveTokens get currentTokens => _tokens;

  /// Whether this client has both an OAuth client and a non-empty refresh token.
  bool get canRefreshToken =>
      _oauthClient != null &&
      _tokens.refreshToken != null &&
      _tokens.refreshToken!.trim().isNotEmpty;

  /// Returns a valid bearer access token, refreshing it via [_oauthClient] when
  /// expired or when [forceRefresh] is `true`.
  Future<String> ensureValidAccessToken({bool forceRefresh = false}) async {
    final refreshToken = _tokens.refreshToken;
    final canRefresh =
        _oauthClient != null &&
        refreshToken != null &&
        refreshToken.trim().isNotEmpty;

    if ((forceRefresh || _tokens.isExpired()) && canRefresh) {
      final refreshed = await _oauthClient.refreshAccessToken(
        refreshToken: refreshToken,
        scope: _tokens.scope,
      );
      _tokens = refreshed;
      _onTokensRefreshed?.call(refreshed);
    }

    if (_tokens.accessToken.trim().isEmpty) {
      throw const GoogleDriveOAuthException(
        'Google Drive access token is missing.',
      );
    }
    return _tokens.accessToken;
  }

  /// Runs [action] with the injected [HttpClient] or a short-lived client that
  /// is forcibly closed in a `finally` block.
  Future<T> withClient<T>(Future<T> Function(HttpClient client) action) async {
    final client =
        _httpClient ??
        (HttpClient()
          ..connectionTimeout = GoogleDriveConstants.connectionTimeout);
    try {
      return await action(client);
    } finally {
      if (_httpClient == null) {
        client.close(force: true);
      }
    }
  }

  /// Executes an authenticated Google Drive HTTP request with automatic
  /// single-shot 401 refresh and bounded exponential backoff for transient
  /// HTTP statuses and retryable network drops.
  Future<DriveHttpResponse> sendAuthedRequest(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
    bool allowSocketRetry = false,
  }) async {
    var accessToken = await ensureValidAccessToken();
    var didRefreshOn401 = false;
    var retryAttempt = 0;

    while (true) {
      final DriveHttpResponse response;
      try {
        response = await _sendRequestOnce(
          client,
          method,
          uri,
          accessToken,
          headers: headers,
          body: body,
        );
      } on Object catch (e) {
        if (!GoogleDriveRetryPolicy.isRetryableNetworkException(e)) {
          rethrow;
        }
        if (!allowSocketRetry || retryAttempt >= retryPolicy.maxRetries) {
          _logger.log(
            'Google Drive $method ${GoogleDriveProtocol.safeLogUri(uri)} '
            'failed with ${e.runtimeType} after $retryAttempt retries.',
            level: LogLevel.error,
            source: GoogleDriveConstants.logSource,
          );
          rethrow;
        }
        final delay = retryPolicy.computeRetryDelay(retryAttempt);
        retryAttempt++;
        _logger.log(
          'Google Drive $method ${GoogleDriveProtocol.safeLogUri(uri)} hit '
          'transient ${e.runtimeType}; retrying '
          '($retryAttempt/${retryPolicy.maxRetries}) in '
          '${delay.inMilliseconds}ms.',
          level: LogLevel.warn,
          source: GoogleDriveConstants.logSource,
        );
        await _delayFn(delay);
        continue;
      }

      if (response.statusCode == HttpStatus.unauthorized &&
          !didRefreshOn401 &&
          canRefreshToken) {
        didRefreshOn401 = true;
        _logger.log(
          'Google Drive $method ${GoogleDriveProtocol.safeLogUri(uri)} '
          'returned HTTP 401; refreshing OAuth access token and retrying once.',
          level: LogLevel.info,
          source: GoogleDriveConstants.logSource,
        );
        accessToken = await ensureValidAccessToken(forceRefresh: true);
        continue;
      }

      if (GoogleDriveRetryPolicy.isTransientHttpStatus(
        response.statusCode,
        response.body,
      )) {
        if (retryAttempt < retryPolicy.maxRetries) {
          final delay = retryPolicy.computeRetryDelay(
            retryAttempt,
            retryAfterHeader: response.retryAfter,
          );
          retryAttempt++;
          _logger.log(
            'Google Drive $method ${GoogleDriveProtocol.safeLogUri(uri)} '
            'returned HTTP ${response.statusCode}; retrying '
            '($retryAttempt/${retryPolicy.maxRetries}) in '
            '${delay.inMilliseconds}ms.',
            level: LogLevel.warn,
            source: GoogleDriveConstants.logSource,
          );
          await _delayFn(delay);
          continue;
        }
        _logger.log(
          'Google Drive $method ${GoogleDriveProtocol.safeLogUri(uri)} '
          'returned HTTP ${response.statusCode}; exhausted '
          '${retryPolicy.maxRetries} retries.',
          level: LogLevel.error,
          source: GoogleDriveConstants.logSource,
        );
      } else if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          response.statusCode != GoogleDriveConstants.statusResumeIncomplete) {
        _logger.log(
          'Google Drive $method ${GoogleDriveProtocol.safeLogUri(uri)} '
          'returned redirect HTTP ${response.statusCode}; redirects are not '
          'followed.',
          level: LogLevel.warn,
          source: GoogleDriveConstants.logSource,
        );
      }

      return response;
    }
  }

  /// Projection adapter matching `GoogleDriveConditionalHelper`'s
  /// [DriveHttpReply] signature.
  Future<DriveHttpReply> sendAuthedReply(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
    bool allowSocketRetry = false,
  }) async {
    final resp = await sendAuthedRequest(
      client,
      method,
      uri,
      headers: headers,
      body: body,
      allowSocketRetry: allowSocketRetry,
    );
    return (statusCode: resp.statusCode, body: resp.body, etag: resp.etag);
  }

  Future<DriveHttpResponse> _sendRequestOnce(
    HttpClient client,
    String method,
    Uri uri,
    String accessToken, {
    Map<String, String>? headers,
    List<int>? body,
  }) async {
    final request = await client.openUrl(method, uri);
    // Never follow redirects automatically: prevents Authorization header
    // leakage to untrusted origins and lets 308 Resume Incomplete pass through.
    request.followRedirects = false;
    request.maxRedirects = 0;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
    if (headers != null) {
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
    }
    if (body != null) {
      request.contentLength = body.length;
      if (body.isNotEmpty) {
        request.add(body);
      }
    } else if (method == 'PUT' || method == 'POST' || method == 'PATCH') {
      request.contentLength = 0;
    }
    final response = await request.close();
    final bytes = await _readResponseBytes(response);
    return (
      statusCode: response.statusCode,
      body: bytes,
      retryAfter: response.headers.value(HttpHeaders.retryAfterHeader),
      location: response.headers.value(HttpHeaders.locationHeader),
      range: response.headers.value(HttpHeaders.rangeHeader),
      etag: response.headers.value(HttpHeaders.etagHeader),
    );
  }

  Future<Uint8List> _readResponseBytes(HttpClientResponse response) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}
