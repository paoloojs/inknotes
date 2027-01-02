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
    this._httpClientFactory,
    LocalLogService? logger,
    Future<void> Function(Duration delay)? delayFn,
    this.receiveTimeout = GoogleDriveConstants.defaultReceiveTimeout,
    this.maxResponseBytes = GoogleDriveConstants.defaultMaxBinaryResponseBytes,
  }) : _logger = logger ?? LocalLogService.instance,
       _delayFn = delayFn ?? _defaultDelay;

  static Future<void> _defaultDelay(Duration delay) =>
      Future<void>.delayed(delay);

  final GoogleDriveRetryPolicy retryPolicy;
  final Duration receiveTimeout;
  final int maxResponseBytes;
  GoogleDriveTokens _tokens;
  final GoogleDriveOAuthClient? _oauthClient;
  final void Function(GoogleDriveTokens refreshed)? _onTokensRefreshed;
  final HttpClient? _httpClient;
  final HttpClient Function()? _httpClientFactory;
  final LocalLogService _logger;
  final Future<void> Function(Duration delay) _delayFn;
  bool _sessionActive = false;
  HttpClient? _sessionClient;

  /// Begins a connection-pooled sync session that reuses a single [HttpClient].
  void beginSession() {
    _closeSessionClient();
    _sessionActive = true;
  }

  /// Ends the active sync session and closes any pooled [HttpClient].
  void endSession() {
    _sessionActive = false;
    _closeSessionClient();
  }

  /// Closes any pooled [HttpClient].
  void dispose() => endSession();

  void _closeSessionClient() {
    final client = _sessionClient;
    _sessionClient = null;
    client?.close(force: true);
  }

  HttpClient _createClient() =>
      _httpClientFactory?.call() ??
      (HttpClient()
        ..connectionTimeout = GoogleDriveConstants.connectionTimeout);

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

  /// Runs [action] with the injected [HttpClient], a session-pooled client
  /// when inside `beginSession()`..`endSession()`, or a short-lived client
  /// closed in a `finally` block.
  Future<T> withClient<T>(Future<T> Function(HttpClient client) action) async {
    if (_httpClient != null) {
      return action(_httpClient);
    }
    if (_sessionActive) {
      final client = _sessionClient ??= _createClient();
      return action(client);
    }
    final client = _createClient();
    try {
      return await action(client);
    } finally {
      client.close(force: true);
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
    final request = await client
        .openUrl(method, uri)
        .timeout(GoogleDriveConstants.connectionTimeout);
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
    final HttpClientResponse response;
    try {
      response = await request.close().timeout(receiveTimeout);
    } on TimeoutException {
      request.abort();
      throw TimeoutException(
        'Google Drive response timed out after '
        '${receiveTimeout.inMilliseconds}ms',
        receiveTimeout,
      );
    }
    final bytes = await _readResponseBytes(response, uri);
    return (
      statusCode: response.statusCode,
      body: bytes,
      retryAfter: response.headers.value(HttpHeaders.retryAfterHeader),
      location: response.headers.value(HttpHeaders.locationHeader),
      range: response.headers.value(HttpHeaders.rangeHeader),
      etag: response.headers.value(HttpHeaders.etagHeader),
    );
  }

  Future<Uint8List> _readResponseBytes(
    HttpClientResponse response,
    Uri uri,
  ) async {
    final safeUri = GoogleDriveProtocol.sanitizedUriForDiagnostics(uri);
    final declaredLength = int.tryParse(
      response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
    );
    if (declaredLength != null && declaredLength > maxResponseBytes) {
      throw HttpException(
        'Google Drive response exceeds max allowed size of '
        '$maxResponseBytes bytes',
        uri: safeUri,
      );
    }
    final builder = BytesBuilder(copy: false);
    var totalBytes = 0;
    final iterator = StreamIterator<List<int>>(response);
    try {
      while (await iterator.moveNext().timeout(receiveTimeout)) {
        final chunk = iterator.current;
        totalBytes += chunk.length;
        if (totalBytes > maxResponseBytes) {
          throw HttpException(
            'Google Drive response exceeded max allowed size of '
            '$maxResponseBytes bytes',
            uri: safeUri,
          );
        }
        builder.add(chunk);
      }
    } finally {
      try {
        await iterator.cancel();
      } on Object {
        // Best-effort stream cancellation after timeout or size cap breach.
      }
    }
    return builder.takeBytes();
  }
}
