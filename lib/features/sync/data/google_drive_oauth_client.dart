// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/logging/local_log_service.dart';

/// Optional build-time Google Drive OAuth 2.0 desktop client ID injected via
/// `--dart-define=INKNOTES_GDRIVE_CLIENT_ID=...`.
const String kCompiledGoogleDriveClientId = String.fromEnvironment(
  'INKNOTES_GDRIVE_CLIENT_ID',
);

/// Optional build-time Google Drive OAuth 2.0 desktop client secret injected
/// via `--dart-define=INKNOTES_GDRIVE_CLIENT_SECRET=...` (required by Google
/// for "Desktop app" OAuth clients even when PKCE is enabled).
const String kGoogleDriveClientSecret = String.fromEnvironment(
  'INKNOTES_GDRIVE_CLIENT_SECRET',
);

/// Google Drive OAuth 2.0 scope choices supported by InkNotes.
enum GoogleDriveScope {
  /// Hidden application-private folder (`appDataFolder`).
  appDataFolder('https://www.googleapis.com/auth/drive.appdata'),

  /// Per-file access limited to folders and files created or opened by InkNotes.
  driveFile('https://www.googleapis.com/auth/drive.file');

  const GoogleDriveScope(this.scopeUri);

  final String scopeUri;

  /// Resolves a stored scope identifier back to a [GoogleDriveScope], defaulting
  /// to [GoogleDriveScope.appDataFolder] for unknown or missing values.
  static GoogleDriveScope fromStorageName(String? value) {
    if (value == null) return GoogleDriveScope.appDataFolder;
    for (final scope in GoogleDriveScope.values) {
      if (scope.name == value || scope.scopeUri == value) {
        return scope;
      }
    }
    return GoogleDriveScope.appDataFolder;
  }
}

/// OAuth 2.0 credentials returned by [GoogleDriveOAuthClient].
///
/// Secrets ([accessToken], [refreshToken]) are intentionally omitted from
/// [toString] so credentials are never leaked into logs or crash reports.
final class GoogleDriveTokens {
  const GoogleDriveTokens({
    required this.accessToken,
    this.refreshToken,
    required this.expiresAtUtc,
    required this.scope,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAtUtc;
  final GoogleDriveScope scope;

  /// Returns `true` when [accessToken] is expired or within [skew] of expiry.
  bool isExpired({Duration skew = const Duration(minutes: 2)}) =>
      DateTime.now().toUtc().add(skew).isAfter(expiresAtUtc);

  GoogleDriveTokens copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAtUtc,
    GoogleDriveScope? scope,
  }) {
    return GoogleDriveTokens(
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAtUtc: expiresAtUtc ?? this.expiresAtUtc,
      scope: scope ?? this.scope,
    );
  }

  @override
  String toString() =>
      'GoogleDriveTokens(scope: ${scope.name}, '
      'expiresAtUtc: ${expiresAtUtc.toUtc().toIso8601String()}, '
      'hasRefreshToken: ${refreshToken != null && refreshToken!.isNotEmpty})';
}

/// Exception thrown when an OAuth 2.0 PKCE authorization or token operation fails.
final class GoogleDriveOAuthException implements Exception {
  const GoogleDriveOAuthException(this.message);

  final String message;

  @override
  String toString() => 'GoogleDriveOAuthException: $message';
}

/// Pure-Dart OAuth 2.0 PKCE (RFC 7636) client for Google Drive using an
/// ephemeral loopback redirect (`http://127.0.0.1:<port>/oauth2redirect`).
///
/// Offline-first invariant: constructing [GoogleDriveOAuthClient] performs zero
/// network calls and starts zero timers or servers. Network activity occurs
/// solely when callers invoke methods explicitly.
final class GoogleDriveOAuthClient {
  GoogleDriveOAuthClient({
    String? clientId,
    String? clientSecret,
    Uri? authorizationEndpoint,
    Uri? tokenEndpoint,
    Uri? revokeEndpoint,
    this._httpClient,
    Future<bool> Function(Uri url)? launchBrowser,
    Future<void> Function()? waitForForeground,
    this._tokenRetryDelay = const Duration(milliseconds: 1500),
    int maxTokenExchangeAttempts = 4,
  }) : _effectiveClientId = (clientId != null && clientId.trim().isNotEmpty)
           ? clientId.trim()
           : kCompiledGoogleDriveClientId.trim(),
       _clientSecret = _resolveClientSecret(clientSecret),
       _authorizationEndpoint =
           authorizationEndpoint ?? _defaultAuthorizationEndpoint,
       _tokenEndpoint = tokenEndpoint ?? _defaultTokenEndpoint,
       _revokeEndpoint = revokeEndpoint ?? _defaultRevokeEndpoint,
       _launchBrowser = launchBrowser ?? _defaultLaunchBrowser,
       _waitForForeground = waitForForeground ?? _defaultWaitForForeground,
       _maxTokenExchangeAttempts = maxTokenExchangeAttempts < 1
           ? 1
           : maxTokenExchangeAttempts;

  static String? _resolveClientSecret(String? overrideSecret) {
    if (overrideSecret != null && overrideSecret.trim().isNotEmpty) {
      return overrideSecret.trim();
    }
    final compiled = kGoogleDriveClientSecret.trim();
    return compiled.isNotEmpty ? compiled : null;
  }

  static final Uri _defaultAuthorizationEndpoint = Uri.parse(
    'https://accounts.google.com/o/oauth2/v2/auth',
  );
  static final Uri _defaultTokenEndpoint = Uri.parse(
    'https://oauth2.googleapis.com/token',
  );
  static final Uri _defaultRevokeEndpoint = Uri.parse(
    'https://oauth2.googleapis.com/revoke',
  );

  static const Duration _connectionTimeout = Duration(seconds: 20);
  static const Duration _foregroundResumeTimeout = Duration(seconds: 30);
  static const int _maxSafeDescriptionLength = 200;
  static const String _pkceCharset =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
  static final RegExp _safeOAuthErrorPattern = RegExp(
    r'^[A-Za-z0-9_.-]{1,64}$',
  );
  static final RegExp _controlCharsPattern = RegExp(r'[\r\n\t\x00-\x1F\x7F]+');

  static const String _callbackSuccessHtml =
      '<!doctype html><html><head><meta charset="utf-8">'
      '<title>InkNotes</title></head><body>'
      '<h2>InkNotes</h2>'
      '<p>Authorization complete. You may close this tab and return to InkNotes.</p>'
      '</body></html>';
  static const String _callbackErrorHtml =
      '<!doctype html><html><head><meta charset="utf-8">'
      '<title>InkNotes</title></head><body>'
      '<h2>InkNotes</h2>'
      '<p>Authorization could not be completed. You may close this tab and return to InkNotes.</p>'
      '</body></html>';

  final String _effectiveClientId;
  final String? _clientSecret;
  final Uri _authorizationEndpoint;
  final Uri _tokenEndpoint;
  final Uri _revokeEndpoint;
  final HttpClient? _httpClient;
  final Future<bool> Function(Uri url) _launchBrowser;
  final Future<void> Function() _waitForForeground;
  final Duration _tokenRetryDelay;
  final int _maxTokenExchangeAttempts;

  String get effectiveClientId => _effectiveClientId;

  bool get hasClientId => _effectiveClientId.isNotEmpty;

  bool get hasClientSecret => _clientSecret != null && _clientSecret.isNotEmpty;

  static Future<bool> _defaultLaunchBrowser(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// Waits up to [_foregroundResumeTimeout] for the app to return to
  /// [AppLifecycleState.resumed] after the browser redirect on Android/HyperOS,
  /// preventing background network restrictions from dropping the token call.
  static Future<void> _defaultWaitForForeground() async {
    WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } catch (_) {
      // Intentional fallback: headless/unit-test environments without a Flutter binding.
      return;
    }
    final currentState = binding.lifecycleState;
    if (currentState == null || currentState == AppLifecycleState.resumed) {
      return;
    }

    final resumed = Completer<void>();
    late final AppLifecycleListener listener;
    listener = AppLifecycleListener(
      onResume: () {
        if (!resumed.isCompleted) {
          resumed.complete();
        }
      },
    );
    try {
      await resumed.future.timeout(_foregroundResumeTimeout, onTimeout: () {});
    } finally {
      listener.dispose();
    }
  }

  /// Generates a cryptographically random RFC 7636 PKCE `code_verifier` using
  /// unreserved characters (`A-Za-z0-9-._~`).
  static String generateCodeVerifier({int length = 64}) {
    if (length < 43 || length > 128) {
      throw ArgumentError.value(
        length,
        'length',
        'PKCE code_verifier length must be between 43 and 128 characters.',
      );
    }
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(_pkceCharset[random.nextInt(_pkceCharset.length)]);
    }
    return buffer.toString();
  }

  /// Computes the RFC 7636 `S256` PKCE `code_challenge` for [codeVerifier].
  static String computeCodeChallengeS256(String codeVerifier) {
    final digest = sha256.convert(ascii.encode(codeVerifier));
    return base64Url.encode(digest.bytes).replaceAll('=', '');
  }

  static String _generateStateToken() {
    final random = Random.secure();
    final bytes = Uint8List(32);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// Builds the Google OAuth 2.0 authorization URL with PKCE `S256` parameters.
  Uri buildAuthorizationUrl({
    required Uri redirectUri,
    required String codeChallenge,
    required String state,
    required GoogleDriveScope scope,
  }) {
    final queryParameters = <String, String>{
      ..._authorizationEndpoint.queryParameters,
      'client_id': _effectiveClientId,
      'redirect_uri': redirectUri.toString(),
      'response_type': 'code',
      'scope': scope.scopeUri,
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
      'state': state,
      'access_type': 'offline',
      'prompt': 'consent',
    };
    return _authorizationEndpoint.replace(queryParameters: queryParameters);
  }

  /// Runs an interactive browser-based OAuth 2.0 PKCE sign-in flow using an
  /// ephemeral IPv4 loopback server (`http://127.0.0.1:<port>/oauth2redirect`).
  Future<GoogleDriveTokens> authorizeInteractive({
    required GoogleDriveScope scope,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    if (!hasClientId) {
      throw const GoogleDriveOAuthException(
        'Google Drive OAuth client ID is not configured.',
      );
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = Uri.parse(
      'http://127.0.0.1:${server.port}/oauth2redirect',
    );
    final codeVerifier = generateCodeVerifier();
    final codeChallenge = computeCodeChallengeS256(codeVerifier);
    final expectedState = _generateStateToken();
    final authUrl = buildAuthorizationUrl(
      redirectUri: redirectUri,
      codeChallenge: codeChallenge,
      state: expectedState,
      scope: scope,
    );

    final callbackCompleter = Completer<Map<String, String>>();
    StreamSubscription<HttpRequest>? subscription;
    var isDisposed = false;
    var callbackAccepted = false;

    late final Map<String, String> callbackQuery;
    try {
      subscription = server.listen(
        (HttpRequest request) async {
          try {
            final path = request.uri.path;
            if (path == '/favicon.ico') {
              request.response.statusCode = HttpStatus.noContent;
              await request.response.close();
              return;
            }
            if (path != '/oauth2redirect') {
              request.response.statusCode = HttpStatus.notFound;
              await request.response.close();
              return;
            }

            if (callbackAccepted ||
                isDisposed ||
                callbackCompleter.isCompleted) {
              request.response.statusCode = HttpStatus.badRequest;
              request.response.headers.contentType = ContentType.html;
              request.response.write(_callbackErrorHtml);
              await request.response.close();
              return;
            }

            if (request.method.toUpperCase() != 'GET') {
              request.response.statusCode = HttpStatus.badRequest;
              request.response.headers.contentType = ContentType.html;
              request.response.write(_callbackErrorHtml);
              await request.response.close();
              return;
            }

            final queryParams = Map<String, String>.from(
              request.uri.queryParameters,
            );
            final returnedState = queryParams['state'];
            final hasValidState =
                returnedState != null &&
                _constantTimeEquals(returnedState, expectedState);
            final hasError = (queryParams['error'] ?? '').trim().isNotEmpty;
            final hasCode = (queryParams['code'] ?? '').trim().isNotEmpty;

            // Ignore spurious or malformed requests (missing/mismatched state or
            // missing both code and error) with HTTP 400 and keep listening until
            // the genuine callback arrives or the flow times out.
            if (!hasValidState || (!hasError && !hasCode)) {
              request.response.statusCode = HttpStatus.badRequest;
              request.response.headers.contentType = ContentType.html;
              request.response.write(_callbackErrorHtml);
              await request.response.close();
              return;
            }

            callbackAccepted = true;
            try {
              request.response.statusCode = HttpStatus.ok;
              request.response.headers.contentType = ContentType.html;
              request.response.write(
                (!hasError && hasCode)
                    ? _callbackSuccessHtml
                    : _callbackErrorHtml,
              );
              await request.response.close();
            } finally {
              if (!isDisposed && !callbackCompleter.isCompleted) {
                callbackCompleter.complete(queryParams);
              }
            }
          } catch (e) {
            // Log only error runtimeType so OAuth query params/codes are never logged.
            LocalLogService.instance.log(
              'OAuth loopback callback handler failed (${e.runtimeType}).',
              level: LogLevel.warn,
              source: 'GoogleDriveOAuthClient',
            );
            try {
              await request.response.close();
            } catch (closeErr) {
              LocalLogService.instance.log(
                'OAuth loopback response close failed (${closeErr.runtimeType}).',
                level: LogLevel.warn,
                source: 'GoogleDriveOAuthClient',
              );
            }
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!isDisposed && !callbackCompleter.isCompleted) {
            callbackCompleter.completeError(
              const GoogleDriveOAuthException(
                'Local OAuth callback server encountered an error.',
              ),
            );
          }
        },
        onDone: () {
          if (!isDisposed && !callbackCompleter.isCompleted) {
            callbackCompleter.completeError(
              const GoogleDriveOAuthException(
                'Local OAuth callback server closed before authorization completed.',
              ),
            );
          }
        },
      );

      final launched = await _launchBrowser(authUrl);
      if (!launched) {
        throw const GoogleDriveOAuthException(
          'Could not open the system browser for Google Drive sign-in.',
        );
      }

      callbackQuery = await callbackCompleter.future.timeout(
        timeout,
        onTimeout: () => throw const GoogleDriveOAuthException(
          'Timed out waiting for Google Drive authorization callback.',
        ),
      );
    } finally {
      isDisposed = true;
      await subscription?.cancel();
      await server.close(force: true);
    }

    final error = callbackQuery['error'];
    if (error != null && error.isNotEmpty) {
      final safeError = _sanitizeErrorCode(error);
      final safeDesc = _sanitizeErrorDescription(
        callbackQuery['error_description'],
      );
      final details = _formatSafeErrorDetails(safeError, safeDesc);
      throw GoogleDriveOAuthException(
        details != null
            ? 'Google Drive authorization failed ($details).'
            : 'Google Drive authorization failed.',
      );
    }

    final returnedState = callbackQuery['state'];
    if (returnedState == null ||
        !_constantTimeEquals(returnedState, expectedState)) {
      throw const GoogleDriveOAuthException(
        'OAuth state mismatch; authorization aborted.',
      );
    }

    final code = callbackQuery['code'];
    if (code == null || code.isEmpty) {
      throw const GoogleDriveOAuthException(
        'Authorization callback did not contain an authorization code.',
      );
    }

    // On Android/HyperOS, the app may still be in background when Chrome hits
    // the 127.0.0.1 loopback redirect; wait for foreground resume before
    // exchanging the code for tokens.
    await _waitForForeground();

    return exchangeAuthorizationCode(
      code: code,
      redirectUri: redirectUri,
      codeVerifier: codeVerifier,
      scope: scope,
    );
  }

  /// Exchanges an authorization [code] and PKCE [codeVerifier] for OAuth tokens.
  Future<GoogleDriveTokens> exchangeAuthorizationCode({
    required String code,
    required Uri redirectUri,
    required String codeVerifier,
    required GoogleDriveScope scope,
  }) async {
    if (!hasClientId) {
      throw const GoogleDriveOAuthException(
        'Google Drive OAuth client ID is not configured.',
      );
    }
    if (code.trim().isEmpty) {
      throw const GoogleDriveOAuthException(
        'Authorization code must not be empty.',
      );
    }

    final fields = <String, String>{
      'client_id': _effectiveClientId,
      if (_clientSecret != null) 'client_secret': _clientSecret,
      'code': code,
      'code_verifier': codeVerifier,
      'redirect_uri': redirectUri.toString(),
      'grant_type': 'authorization_code',
    };

    final jsonMap = await _postFormForJson(_tokenEndpoint, fields);
    return _parseTokenResponse(jsonMap, scope: scope);
  }

  /// Refreshes an expired access token using [refreshToken], preserving the
  /// existing [refreshToken] when the server omits a replacement.
  Future<GoogleDriveTokens> refreshAccessToken({
    required String refreshToken,
    required GoogleDriveScope scope,
  }) async {
    if (!hasClientId) {
      throw const GoogleDriveOAuthException(
        'Google Drive OAuth client ID is not configured.',
      );
    }
    if (refreshToken.trim().isEmpty) {
      throw const GoogleDriveOAuthException('Refresh token must not be empty.');
    }

    final fields = <String, String>{
      'client_id': _effectiveClientId,
      if (_clientSecret != null) 'client_secret': _clientSecret,
      'refresh_token': refreshToken,
      'grant_type': 'refresh_token',
    };

    final jsonMap = await _postFormForJson(_tokenEndpoint, fields);
    return _parseTokenResponse(
      jsonMap,
      scope: scope,
      fallbackRefreshToken: refreshToken,
    );
  }

  /// Best-effort OAuth 2.0 token revocation. Never throws or logs [token].
  Future<void> revokeToken(String token) async {
    if (token.trim().isEmpty) return;
    try {
      await _withClient((client) async {
        final bodyBytes = utf8.encode(
          Uri(queryParameters: <String, String>{'token': token}).query,
        );
        final request = await client.postUrl(_revokeEndpoint);
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/x-www-form-urlencoded; charset=utf-8',
        );
        request.contentLength = bodyBytes.length;
        request.add(bodyBytes);
        final response = await request.close();
        await response.drain<void>();
      });
    } catch (_) {
      // Best-effort revocation; intentionally swallow errors without logging secrets.
    }
  }

  Future<T> _withClient<T>(Future<T> Function(HttpClient client) action) async {
    final client =
        _httpClient ?? (HttpClient()..connectionTimeout = _connectionTimeout);
    try {
      return await action(client);
    } finally {
      if (_httpClient == null) {
        client.close(force: true);
      }
    }
  }

  Future<Map<String, Object?>> _postFormForJson(
    Uri endpoint,
    Map<String, String> fields,
  ) async {
    final formBody = Uri(queryParameters: fields).query;
    final bodyBytes = utf8.encode(formBody);

    for (var attempt = 1; attempt <= _maxTokenExchangeAttempts; attempt++) {
      try {
        return await _withClient((client) async {
          final request = await client.postUrl(endpoint);
          request.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/x-www-form-urlencoded; charset=utf-8',
          );
          request.headers.set(HttpHeaders.acceptHeader, 'application/json');
          request.contentLength = bodyBytes.length;
          request.add(bodyBytes);
          final response = await request.close();

          final responseBytes = await _readResponseBytes(response);
          final responseText = utf8.decode(responseBytes, allowMalformed: true);

          Object? decoded;
          try {
            decoded = jsonDecode(responseText);
          } on FormatException {
            decoded = null;
          }

          if (response.statusCode != HttpStatus.ok) {
            final safeError = _extractSafeOAuthError(decoded);
            throw GoogleDriveOAuthException(
              safeError != null
                  ? 'OAuth token request failed (HTTP ${response.statusCode}: $safeError).'
                  : 'OAuth token request failed (HTTP ${response.statusCode}).',
            );
          }

          if (decoded is! Map<String, Object?>) {
            throw const GoogleDriveOAuthException(
              'OAuth token endpoint returned a malformed JSON payload.',
            );
          }
          return decoded;
        });
      } on SocketException {
        if (attempt >= _maxTokenExchangeAttempts) {
          throw const GoogleDriveOAuthException(
            'Network error while contacting Google OAuth endpoint.',
          );
        }
        await Future<void>.delayed(_tokenRetryDelay);
      } on HttpException {
        if (attempt >= _maxTokenExchangeAttempts) {
          throw const GoogleDriveOAuthException(
            'HTTP error while contacting Google OAuth endpoint.',
          );
        }
        await Future<void>.delayed(_tokenRetryDelay);
      } on HandshakeException {
        throw const GoogleDriveOAuthException(
          'TLS handshake failed while contacting Google OAuth endpoint.',
        );
      }
    }

    throw const GoogleDriveOAuthException(
      'Network error while contacting Google OAuth endpoint.',
    );
  }

  GoogleDriveTokens _parseTokenResponse(
    Map<String, Object?> jsonMap, {
    required GoogleDriveScope scope,
    String? fallbackRefreshToken,
  }) {
    final accessToken = jsonMap['access_token'];
    if (accessToken is! String || accessToken.trim().isEmpty) {
      throw const GoogleDriveOAuthException(
        'OAuth token response did not include a valid access token.',
      );
    }

    final rawRefreshToken = jsonMap['refresh_token'];
    final refreshToken =
        (rawRefreshToken is String && rawRefreshToken.trim().isNotEmpty)
        ? rawRefreshToken
        : fallbackRefreshToken;

    final rawExpiresIn = jsonMap['expires_in'];
    var expiresInSeconds = 3600;
    if (rawExpiresIn is num && rawExpiresIn.isFinite && rawExpiresIn > 0) {
      expiresInSeconds = rawExpiresIn.floor();
    } else if (rawExpiresIn is String) {
      final parsed = int.tryParse(rawExpiresIn.trim());
      if (parsed != null && parsed > 0) {
        expiresInSeconds = parsed;
      }
    }

    final expiresAtUtc = DateTime.now().toUtc().add(
      Duration(seconds: expiresInSeconds),
    );

    return GoogleDriveTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtUtc: expiresAtUtc,
      scope: scope,
    );
  }

  static Future<Uint8List> _readResponseBytes(
    HttpClientResponse response,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  String? _extractSafeOAuthError(Object? decoded) {
    if (decoded is! Map<String, Object?>) return null;
    final rawError = decoded['error'];
    final rawDesc = decoded['error_description'];
    final safeError = rawError is String ? _sanitizeErrorCode(rawError) : null;
    final safeDesc = rawDesc is String
        ? _sanitizeErrorDescription(rawDesc)
        : null;
    return _formatSafeErrorDetails(safeError, safeDesc);
  }

  String? _sanitizeErrorDescription(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.replaceAll(_controlCharsPattern, ' ').trim();
    if (cleaned.isEmpty) return null;
    if (_clientSecret != null &&
        _clientSecret.isNotEmpty &&
        cleaned.contains(_clientSecret)) {
      cleaned = cleaned.replaceAll(_clientSecret, '[redacted]');
    }
    if (cleaned.length > _maxSafeDescriptionLength) {
      cleaned = '${cleaned.substring(0, _maxSafeDescriptionLength)}…';
    }
    return cleaned;
  }

  static String? _formatSafeErrorDetails(String? code, String? description) {
    if (code != null && description != null) {
      return '$code: $description';
    }
    return code ?? description;
  }

  static String? _sanitizeErrorCode(String raw) {
    final trimmed = raw.trim();
    if (_safeOAuthErrorPattern.hasMatch(trimmed)) {
      return trimmed;
    }
    return null;
  }

  static bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }
}
