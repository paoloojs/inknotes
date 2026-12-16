import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../domain/sync_remote_provider.dart';
import 'google_drive_conditional_helper.dart';
import 'google_drive_oauth_client.dart';
import 'google_drive_session_cache.dart';
import 'google_drive_streaming_helper.dart';

typedef _DriveHttpResponse = ({
  int statusCode,
  Uint8List body,
  String? retryAfter,
  String? location,
  String? range,
  String? etag,
});

/// Configuration for [GoogleDriveSyncProvider].
final class GoogleDriveConfig {
  const GoogleDriveConfig({
    this.scope = GoogleDriveScope.appDataFolder,
    this.rootFolderName = 'InkNotes',
    this.apiBaseUrl = 'https://www.googleapis.com/drive/v3',
    this.uploadBaseUrl = 'https://www.googleapis.com/upload/drive/v3',
    this.allowInsecureHttp = false,
  });

  final GoogleDriveScope scope;
  final String rootFolderName;
  final String apiBaseUrl;
  final String uploadBaseUrl;
  final bool allowInsecureHttp;
}

/// Pure-Dart Google Drive REST v3 implementation of
/// [ConditionalSyncRemoteProvider] built directly on `dart:io` [HttpClient]
/// with zero proprietary Google SDKs.
///
/// Offline-first invariant: constructing [GoogleDriveSyncProvider] performs
/// zero network activity. Network requests occur strictly when methods are
/// explicitly invoked by the caller.
final class GoogleDriveSyncProvider
    implements
        ConditionalSyncRemoteProvider,
        StreamingSyncRemoteProvider,
        SyncSessionCacheAware {
  GoogleDriveSyncProvider({
    required this.config,
    required this._tokens,
    this._oauthClient,
    this._onTokensRefreshed,
    this._httpClient,
    LocalLogService? logger,
    this.maxRetries = defaultMaxRetries,
    this.initialBackoff = defaultInitialBackoff,
    this.maxBackoff = defaultMaxBackoff,
    Future<void> Function(Duration delay)? delayFn,
    DateTime Function()? clock,
    this.resumableUploadThresholdBytes = defaultResumableUploadThresholdBytes,
    this.resumableChunkSizeBytes = defaultResumableChunkSizeBytes,
    this.maxBinaryResponseBytes = defaultMaxBinaryResponseBytes,
    this.receiveTimeout = defaultReceiveTimeout,
  }) : assert(maxRetries >= 0, 'maxRetries must be non-negative'),
       assert(
         !initialBackoff.isNegative,
         'initialBackoff must be non-negative',
       ),
       assert(!maxBackoff.isNegative, 'maxBackoff must be non-negative'),
       assert(
         resumableUploadThresholdBytes >= 0,
         'resumableUploadThresholdBytes must be non-negative',
       ),
       assert(
         resumableChunkSizeBytes > 0,
         'resumableChunkSizeBytes must be positive',
       ),
       assert(
         maxBinaryResponseBytes > 0,
         'maxBinaryResponseBytes must be positive',
       ),
       assert(
         !receiveTimeout.isNegative,
         'receiveTimeout must be non-negative',
       ),
       _logger = logger ?? LocalLogService.instance,
       _delayFn = delayFn ?? _defaultDelay,
       _clock = clock ?? DateTime.now;

  /// Default maximum number of retries for transient HTTP/network failures.
  static const int defaultMaxRetries = 4;

  /// Default initial backoff duration before the first retry.
  static const Duration defaultInitialBackoff = Duration(milliseconds: 500);

  /// Default upper bound applied to both exponential backoff and `Retry-After`.
  static const Duration defaultMaxBackoff = Duration(seconds: 30);

  /// Payload size threshold (5 MiB) above which uploads switch from
  /// `uploadType=multipart` to Google Drive's `uploadType=resumable` protocol.
  static const int defaultResumableUploadThresholdBytes = 5 * 1024 * 1024;

  /// Default chunk size (2 MiB, an exact multiple of Google Drive's 256 KiB
  /// chunk granularity) used when streaming resumable uploads.
  static const int defaultResumableChunkSizeBytes = 2 * 1024 * 1024;

  /// Default maximum size (256 MiB) for a streamed media download.
  static const int defaultMaxBinaryResponseBytes = 256 * 1024 * 1024;

  /// Default idle/receive timeout for streaming media downloads.
  static const Duration defaultReceiveTimeout = Duration(seconds: 60);

  static const Duration _connectionTimeout = Duration(seconds: 20);
  static const String _folderMimeType = 'application/vnd.google-apps.folder';
  static const String _appDataFolderParentId = 'appDataFolder';
  static const String _inknotesPathProperty = 'inknotesPath';
  static const String _logSource = 'GoogleDriveSyncProvider';
  static const int _statusTooManyRequests = 429;
  static const int _statusResumeIncomplete = 308;

  static Future<void> _defaultDelay(Duration delay) =>
      Future<void>.delayed(delay);

  final GoogleDriveConfig config;
  GoogleDriveTokens _tokens;
  final GoogleDriveOAuthClient? _oauthClient;
  final void Function(GoogleDriveTokens refreshed)? _onTokensRefreshed;
  final HttpClient? _httpClient;
  final LocalLogService _logger;
  final int maxRetries;
  final Duration initialBackoff;
  final Duration maxBackoff;
  final Future<void> Function(Duration delay) _delayFn;
  final DateTime Function() _clock;
  final int resumableUploadThresholdBytes;
  final int resumableChunkSizeBytes;
  final int maxBinaryResponseBytes;
  final Duration receiveTimeout;

  String? _cachedRootFolderId;
  final GoogleDriveSessionCache _sessionCache = GoogleDriveSessionCache();
  late final GoogleDriveConditionalHelper _conditionalHelper =
      GoogleDriveConditionalHelper(logger: _logger);
  late final GoogleDriveStreamingHelper _streamingHelper =
      GoogleDriveStreamingHelper(
        logger: _logger,
        maxDownloadBytes: maxBinaryResponseBytes,
        receiveTimeout: receiveTimeout,
        maxRetries: maxRetries,
        resumableUploadThresholdBytes: resumableUploadThresholdBytes,
        resumableChunkSizeBytes: resumableChunkSizeBytes,
        delayFn: _delayFn,
        computeRetryDelay: _computeRetryDelay,
        ensureValidAccessToken: _ensureValidAccessToken,
        canRefreshToken: () => _canRefreshToken,
        isTransientHttpStatus: _isTransientHttpStatus,
        isRetryableNetworkException: isRetryableNetworkException,
        sanitizedUriForDiagnostics: _sanitizedUriForDiagnostics,
        validatedResumableSessionUri: _validatedResumableSessionUri,
        parseResumeRangeNextOffset: _parseResumeRangeNextOffset,
      );

  @override
  void beginSyncSession() {
    _sessionCache.clear();
  }

  @override
  void endSyncSession() {
    _sessionCache.clear();
  }

  @override
  String get providerId => 'google_drive';

  GoogleDriveTokens get currentTokens => _tokens;

  Uri _validatedBaseUri(String rawUrl, String label) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw FormatException('Google Drive $label must not be empty.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw FormatException('Invalid Google Drive $label: "$trimmed"');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') {
      return uri;
    }
    if (scheme == 'http') {
      final hostLower = uri.host.toLowerCase();
      final isLoopback =
          hostLower == 'localhost' ||
          hostLower == '127.0.0.1' ||
          hostLower == '::1' ||
          hostLower == '[::1]';
      if (config.allowInsecureHttp || isLoopback) {
        return uri;
      }
    }
    throw FormatException(
      'Google Drive $label must use HTTPS (or localhost/explicitly allowed HTTP): '
      '"$trimmed"',
    );
  }

  String _normalizeAndValidatePath(
    String relativePath, {
    bool allowEmpty = false,
  }) {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (!allowEmpty && normalized.isEmpty) {
      throw FormatException('Relative path must not be empty: "$relativePath"');
    }
    if (_containsSqliteSegment(normalized)) {
      throw FormatException(
        'SQLite database files must never be synced remotely: "$relativePath"',
      );
    }
    return normalized;
  }

  static bool _containsSqliteSegment(String normalizedPath) =>
      normalizedPath.toLowerCase().contains('.sqlite');

  static String _escapeDriveQueryValue(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  Uri _buildEndpointUri(
    Uri baseUri,
    List<String> extraSegments, {
    Map<String, String>? queryParameters,
  }) {
    final baseSegments = baseUri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final allSegments = <String>[...baseSegments, ...extraSegments];
    final encodedPath = allSegments.isEmpty
        ? '/'
        : '/${allSegments.map(Uri.encodeComponent).join('/')}';
    return Uri.parse('${baseUri.origin}$encodedPath').replace(
      queryParameters: (queryParameters == null || queryParameters.isEmpty)
          ? null
          : queryParameters,
    );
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

  Future<String> _ensureValidAccessToken({bool forceRefresh = false}) async {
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

  Future<Uint8List> _readResponseBytes(HttpClientResponse response) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  bool get _canRefreshToken =>
      _oauthClient != null &&
      _tokens.refreshToken != null &&
      _tokens.refreshToken!.trim().isNotEmpty;

  static Uri _sanitizedUriForDiagnostics(Uri uri) => Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
  );

  static String _safeLogUri(Uri uri) =>
      _sanitizedUriForDiagnostics(uri).toString();

  static Duration _clampDuration(
    Duration value,
    Duration minValue,
    Duration maxValue,
  ) {
    if (value < minValue) return minValue;
    if (value > maxValue) return maxValue;
    return value;
  }

  static bool _isRateLimitForbiddenBody(Uint8List body) {
    final decoded = _decodeJsonMap(body);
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

  static const List<String> _transientHttpExceptionPatterns = <String>[
    'connection abort',
    'connection reset',
    'connection closed',
    'broken pipe',
  ];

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

  static bool _isTransientHttpStatus(int statusCode, Uint8List body) {
    if (statusCode == _statusTooManyRequests ||
        statusCode == HttpStatus.internalServerError ||
        statusCode == HttpStatus.badGateway ||
        statusCode == HttpStatus.serviceUnavailable ||
        statusCode == HttpStatus.gatewayTimeout) {
      return true;
    }
    if (statusCode == HttpStatus.forbidden) {
      return _isRateLimitForbiddenBody(body);
    }
    return false;
  }

  Duration? _parseRetryAfter(String? rawHeader) {
    if (rawHeader == null) return null;
    final trimmed = rawHeader.trim();
    if (trimmed.isEmpty) return null;

    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      if (seconds <= 0) return Duration.zero;
      return _clampDuration(
        Duration(seconds: seconds),
        Duration.zero,
        maxBackoff,
      );
    }

    try {
      final retryAt = HttpDate.parse(trimmed).toUtc();
      final delta = retryAt.difference(_clock().toUtc());
      if (delta <= Duration.zero) return Duration.zero;
      return _clampDuration(delta, Duration.zero, maxBackoff);
    } on HttpException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Duration _computeRetryDelay(int retryAttempt, {String? retryAfterHeader}) {
    final retryAfter = _parseRetryAfter(retryAfterHeader);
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

  Future<_DriveHttpResponse> _sendRequestOnce(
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

  Future<_DriveHttpResponse> _sendAuthedRequest(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
    bool allowSocketRetry = false,
  }) async {
    var accessToken = await _ensureValidAccessToken();
    var didRefreshOn401 = false;
    var retryAttempt = 0;

    while (true) {
      final _DriveHttpResponse response;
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
        if (!isRetryableNetworkException(e)) {
          rethrow;
        }
        if (!allowSocketRetry || retryAttempt >= maxRetries) {
          _logger.log(
            'Google Drive $method ${_safeLogUri(uri)} failed with '
            '${e.runtimeType} after $retryAttempt retries.',
            level: LogLevel.error,
            source: _logSource,
          );
          rethrow;
        }
        final delay = _computeRetryDelay(retryAttempt);
        retryAttempt++;
        _logger.log(
          'Google Drive $method ${_safeLogUri(uri)} hit transient '
          '${e.runtimeType}; retrying ($retryAttempt/$maxRetries) in '
          '${delay.inMilliseconds}ms.',
          level: LogLevel.warn,
          source: _logSource,
        );
        await _delayFn(delay);
        continue;
      }

      if (response.statusCode == HttpStatus.unauthorized &&
          !didRefreshOn401 &&
          _canRefreshToken) {
        didRefreshOn401 = true;
        _logger.log(
          'Google Drive $method ${_safeLogUri(uri)} returned HTTP 401; '
          'refreshing OAuth access token and retrying once.',
          level: LogLevel.info,
          source: _logSource,
        );
        accessToken = await _ensureValidAccessToken(forceRefresh: true);
        continue;
      }

      if (_isTransientHttpStatus(response.statusCode, response.body)) {
        if (retryAttempt < maxRetries) {
          final delay = _computeRetryDelay(
            retryAttempt,
            retryAfterHeader: response.retryAfter,
          );
          retryAttempt++;
          _logger.log(
            'Google Drive $method ${_safeLogUri(uri)} returned HTTP '
            '${response.statusCode}; retrying ($retryAttempt/$maxRetries) in '
            '${delay.inMilliseconds}ms.',
            level: LogLevel.warn,
            source: _logSource,
          );
          await _delayFn(delay);
          continue;
        }
        _logger.log(
          'Google Drive $method ${_safeLogUri(uri)} returned HTTP '
          '${response.statusCode}; exhausted $maxRetries retries.',
          level: LogLevel.error,
          source: _logSource,
        );
      } else if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          response.statusCode != _statusResumeIncomplete) {
        _logger.log(
          'Google Drive $method ${_safeLogUri(uri)} returned redirect HTTP '
          '${response.statusCode}; redirects are not followed.',
          level: LogLevel.warn,
          source: _logSource,
        );
      }

      return response;
    }
  }

  Future<String> _ensureParentFolderId(
    HttpClient client,
    Uri apiBaseUri,
  ) async {
    if (config.scope == GoogleDriveScope.appDataFolder) {
      return _appDataFolderParentId;
    }
    if (_cachedRootFolderId != null) {
      return _cachedRootFolderId!;
    }

    final folderName = config.rootFolderName.trim().isEmpty
        ? 'InkNotes'
        : config.rootFolderName.trim();
    final escapedName = _escapeDriveQueryValue(folderName);
    final queryUri = _buildEndpointUri(
      apiBaseUri,
      const <String>['files'],
      queryParameters: <String, String>{
        'q':
            "mimeType = '$_folderMimeType' and name = '$escapedName' "
            'and trashed = false',
        'fields': 'files(id,name)',
        'pageSize': '10',
      },
    );

    final queryResp = await _sendAuthedRequest(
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

    final decoded = _decodeJsonMap(queryResp.body);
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

    final createUri = _buildEndpointUri(
      apiBaseUri,
      const <String>['files'],
      queryParameters: const <String, String>{'fields': 'id'},
    );
    final createBody = utf8.encode(
      jsonEncode(<String, Object?>{
        'name': folderName,
        'mimeType': _folderMimeType,
      }),
    );

    final createResp = await _sendAuthedRequest(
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

    final createdMap = _decodeJsonMap(createResp.body);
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

  Future<List<DriveMatchingFile>> _findMatchingFiles(
    HttpClient client,
    Uri apiBaseUri,
    String parentId,
    String normalizedPath,
  ) async {
    final escapedParent = _escapeDriveQueryValue(parentId);
    final escapedPath = _escapeDriveQueryValue(normalizedPath);
    final query =
        "'$escapedParent' in parents and trashed = false and "
        "(appProperties has { key='$_inknotesPathProperty' and value='$escapedPath' } "
        "or name = '$escapedPath')";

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
          'spaces': _appDataFolderParentId,
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = _buildEndpointUri(apiBaseUri, const <String>[
        'files',
      ], queryParameters: queryParams);

      final resp = await _sendAuthedRequest(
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

      final decoded = _decodeJsonMap(resp.body);
      final files = decoded?['files'];
      if (files is List) {
        for (final entry in files) {
          if (entry is! Map<String, Object?>) continue;
          if (entry['mimeType'] == _folderMimeType) continue;
          final id = entry['id'];
          if (id is! String || id.isEmpty) continue;

          final candidatePath = _extractNormalizedPath(entry);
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

  Future<String?> _findFileId(
    HttpClient client,
    Uri apiBaseUri,
    String parentId,
    String normalizedPath,
  ) async {
    final matches = await _findMatchingFiles(
      client,
      apiBaseUri,
      parentId,
      normalizedPath,
    );
    return matches.isEmpty ? null : matches.first.id;
  }

  static String? _extractNormalizedPath(Map<String, Object?> fileEntry) {
    String? rawPath;
    final appProps = fileEntry['appProperties'];
    if (appProps is Map) {
      final propValue = appProps[_inknotesPathProperty];
      if (propValue is String && propValue.trim().isNotEmpty) {
        rawPath = propValue;
      }
    }
    if (rawPath == null) {
      final name = fileEntry['name'];
      if (name is String && name.trim().isNotEmpty) {
        rawPath = name;
      }
    }
    if (rawPath == null) return null;

    try {
      final normalized = AppDirectories.normalizeRelativePath(rawPath);
      return normalized.isEmpty ? null : normalized;
    } on FormatException {
      return null;
    }
  }

  static Map<String, Object?>? _decodeJsonMap(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  static int _parseSizeBytes(Object? rawSize) {
    if (rawSize is int) return rawSize >= 0 ? rawSize : 0;
    if (rawSize is num && rawSize.isFinite) {
      final value = rawSize.toInt();
      return value >= 0 ? value : 0;
    }
    if (rawSize is String) {
      final parsed = int.tryParse(rawSize.trim());
      if (parsed != null && parsed >= 0) return parsed;
    }
    return 0;
  }

  static DateTime? _parseModifiedTime(Object? rawModified) {
    if (rawModified is! String) return null;
    final trimmed = rawModified.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc();
  }

  static String _generateMultipartBoundary() {
    final random = Random.secure();
    final buffer = StringBuffer('inknotes_drive_boundary_');
    for (var i = 0; i < 16; i++) {
      buffer.write(random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }

  static Uint8List _buildMultipartRelatedBody({
    required String boundary,
    required Map<String, Object?> metadata,
    required Uint8List contentBytes,
  }) {
    final builder = BytesBuilder(copy: false);
    builder.add(
      utf8.encode(
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n'
        '\r\n'
        '${jsonEncode(metadata)}\r\n'
        '--$boundary\r\n'
        'Content-Type: application/octet-stream\r\n'
        '\r\n',
      ),
    );
    builder.add(contentBytes);
    builder.add(utf8.encode('\r\n--$boundary--\r\n'));
    return builder.takeBytes();
  }

  @override
  Future<SyncConnectionResult> testConnection() async {
    try {
      final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
      _validatedBaseUri(config.uploadBaseUrl, 'upload base URL');

      return await _withClient((client) async {
        await _ensureValidAccessToken();

        if (config.scope == GoogleDriveScope.driveFile) {
          await _ensureParentFolderId(client, apiBaseUri);
        }

        final queryParams = <String, String>{
          'pageSize': '1',
          'fields': 'files(id)',
          if (config.scope == GoogleDriveScope.appDataFolder)
            'spaces': _appDataFolderParentId,
        };
        final uri = _buildEndpointUri(apiBaseUri, const <String>[
          'files',
        ], queryParameters: queryParams);
        final resp = await _sendAuthedRequest(
          client,
          'GET',
          uri,
          allowSocketRetry: true,
        );
        if (resp.statusCode == HttpStatus.ok) {
          return const SyncConnectionResult(ok: true);
        }
        return SyncConnectionResult(
          ok: false,
          message: 'HTTP ${resp.statusCode}',
        );
      });
    } catch (e) {
      return SyncConnectionResult(ok: false, message: '$e');
    }
  }

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final normalizedPrefix = _normalizeAndValidatePath(
      prefix,
      allowEmpty: true,
    );

    return _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final escapedParent = _escapeDriveQueryValue(parentId);
      final query = "'$escapedParent' in parents and trashed = false";

      final filesByPath = <String, SyncRemoteFile>{};
      final seenPageTokens = <String>{};
      String? pageToken;

      while (true) {
        final queryParams = <String, String>{
          'q': query,
          'fields': 'nextPageToken,files(id,name,mimeType,size,modifiedTime,md5Checksum,appProperties)',
          'pageSize': '1000',
          if (config.scope == GoogleDriveScope.appDataFolder)
            'spaces': _appDataFolderParentId,
          if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
        };
        final uri = _buildEndpointUri(apiBaseUri, const <String>[
          'files',
        ], queryParameters: queryParams);

        final resp = await _sendAuthedRequest(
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

        final decoded = _decodeJsonMap(resp.body);
        final files = decoded?['files'];
        if (files is List) {
          for (final entry in files) {
            if (entry is! Map<String, Object?>) continue;
            if (entry['mimeType'] == _folderMimeType) continue;

            final normalizedPath = _extractNormalizedPath(entry);
            if (normalizedPath == null) continue;
            if (_containsSqliteSegment(normalizedPath)) continue;

            if (normalizedPrefix.isNotEmpty &&
                normalizedPath != normalizedPrefix &&
                !normalizedPath.startsWith('$normalizedPrefix/')) {
              continue;
            }

            final id = entry['id'];
            if (id is String && id.trim().isNotEmpty) {
              _sessionCache.put(normalizedPath, id.trim());
            }

            final md5 = entry['md5Checksum'];
            final etag = (md5 is String && md5.trim().isNotEmpty)
                ? md5.trim()
                : null;

            filesByPath[normalizedPath] = SyncRemoteFile(
              relativePath: normalizedPath,
              sizeBytes: _parseSizeBytes(entry['size']),
              modifiedAt: _parseModifiedTime(entry['modifiedTime']),
              etag: etag,
            );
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

      final result = filesByPath.values.toList()
        ..sort((a, b) => a.relativePath.compareTo(b.relativePath));
      return result;
    });
  }

  @override
  Future<Uint8List?> downloadFile(String relativePath) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final normalized = _normalizeAndValidatePath(relativePath);

    return _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      return _sessionCache.runWithStaleRetry<Uint8List?>(
        normalizedPath: normalized,
        liveLookup: () => _findFileId(client, apiBaseUri, parentId, normalized),
        action: (fileId) async {
          if (fileId == null) return (stale: false, value: null);
          final uri = _buildEndpointUri(
            apiBaseUri,
            <String>['files', fileId],
            queryParameters: const <String, String>{'alt': 'media'},
          );
          final resp = await _sendAuthedRequest(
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
    });
  }

  @override
  Future<bool> downloadFileToFile(
    String relativePath,
    File destinationFile,
  ) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final normalized = _normalizeAndValidatePath(relativePath);

    return _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      return _sessionCache.runWithStaleRetry<bool>(
        normalizedPath: normalized,
        liveLookup: () => _findFileId(client, apiBaseUri, parentId, normalized),
        action: (fileId) async {
          if (fileId == null) return (stale: false, value: false);
          final mediaUri = _buildEndpointUri(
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
    });
  }

  static bool _isTrustedGoogleApisHost(String hostLower) =>
      hostLower == 'googleapis.com' || hostLower.endsWith('.googleapis.com');

  Uri _validatedResumableSessionUri(Uri candidate, Uri uploadBaseUri) {
    if (!candidate.hasScheme || candidate.host.isEmpty) {
      throw HttpException(
        'Google Drive resumable upload returned an invalid session Location',
        uri: _sanitizedUriForDiagnostics(uploadBaseUri),
      );
    }
    final scheme = candidate.scheme.toLowerCase();
    final hostLower = candidate.host.toLowerCase();
    final baseScheme = uploadBaseUri.scheme.toLowerCase();
    final baseHostLower = uploadBaseUri.host.toLowerCase();

    final isLoopback =
        hostLower == 'localhost' ||
        hostLower == '127.0.0.1' ||
        hostLower == '::1' ||
        hostLower == '[::1]';
    final schemeAllowed =
        scheme == 'https' ||
        (scheme == 'http' && (config.allowInsecureHttp || isLoopback));

    final sameOrigin =
        scheme == baseScheme &&
        hostLower == baseHostLower &&
        candidate.port == uploadBaseUri.port;
    final trustedGoogleApis =
        scheme == 'https' &&
        baseScheme == 'https' &&
        _isTrustedGoogleApisHost(baseHostLower) &&
        _isTrustedGoogleApisHost(hostLower);

    if (!schemeAllowed || (!sameOrigin && !trustedGoogleApis)) {
      _logger.log(
        'Rejected untrusted Google Drive resumable upload Location '
        '${_safeLogUri(candidate)}.',
        level: LogLevel.warn,
        source: _logSource,
      );
      throw HttpException(
        'Google Drive resumable upload returned an untrusted session Location',
        uri: _sanitizedUriForDiagnostics(candidate),
      );
    }
    return candidate;
  }

  static int? _parseResumeRangeNextOffset(String? rawRange, int totalBytes) {
    if (rawRange == null) return null;
    final match = RegExp(
      r'^bytes=(\d+)-(\d+)$',
      caseSensitive: false,
    ).firstMatch(rawRange.trim());
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    if (start == null || end == null || start != 0 || end < 0) {
      return null;
    }
    final nextOffset = end + 1;
    if (nextOffset > totalBytes) return null;
    return nextOffset;
  }

  Future<({String? fileId, bool staleExistingId})> _uploadResumable({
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
      initiateUri = _buildEndpointUri(
        uploadBaseUri,
        <String>['files', existingId],
        queryParameters: const <String, String>{
          'uploadType': 'resumable',
          'fields': 'id',
        },
      );
    } else {
      method = 'POST';
      initiateUri = _buildEndpointUri(
        uploadBaseUri,
        const <String>['files'],
        queryParameters: const <String, String>{
          'uploadType': 'resumable',
          'fields': 'id',
        },
      );
    }

    final metadataBytes = utf8.encode(jsonEncode(metadata));
    final initResp = await _sendAuthedRequest(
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
        source: _logSource,
      );
      throw HttpException(
        'Google Drive resumable upload initiation failed with HTTP '
        '${initResp.statusCode}',
        uri: _sanitizedUriForDiagnostics(initiateUri),
      );
    }

    final rawLocation = initResp.location?.trim();
    if (rawLocation == null || rawLocation.isEmpty) {
      _logger.log(
        'Google Drive resumable upload initiation omitted Location header.',
        level: LogLevel.error,
        source: _logSource,
      );
      throw HttpException(
        'Google Drive resumable upload initiation returned no Location header',
        uri: _sanitizedUriForDiagnostics(initiateUri),
      );
    }

    final resolvedSessionUri = initiateUri.resolve(rawLocation);
    final sessionUri = _validatedResumableSessionUri(
      resolvedSessionUri,
      uploadBaseUri,
    );
    final safeSessionUri = _sanitizedUriForDiagnostics(sessionUri);

    var offset = 0;
    while (offset < totalBytes) {
      final endExclusive = min(offset + resumableChunkSizeBytes, totalBytes);
      // Use a zero-copy view over the original payload buffer for each chunk.
      final chunkView = Uint8List.sublistView(bytes, offset, endExclusive);
      final contentRange = 'bytes $offset-${endExclusive - 1}/$totalBytes';

      final chunkResp = await _sendAuthedRequest(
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
        final returnedId = _decodeJsonMap(chunkResp.body)?['id'];
        return (
          fileId: (returnedId is String && returnedId.trim().isNotEmpty)
              ? returnedId.trim()
              : existingId,
          staleExistingId: false,
        );
      }

      if (chunkResp.statusCode == _statusResumeIncomplete) {
        final nextOffset = _parseResumeRangeNextOffset(
          chunkResp.range,
          totalBytes,
        );
        if (nextOffset == null || nextOffset <= offset) {
          _logger.log(
            'Google Drive resumable upload stalled at byte offset '
            '$offset/$totalBytes (HTTP 308 without advancing Range).',
            level: LogLevel.error,
            source: _logSource,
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
            source: _logSource,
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
        source: _logSource,
      );
      throw HttpException(
        'Google Drive resumable upload failed with HTTP ${chunkResp.statusCode}',
        uri: safeSessionUri,
      );
    }
    return (fileId: existingId, staleExistingId: false);
  }

  Map<String, Object?> _buildUploadMetadata(
    String normalized,
    String parentId,
    String? existingId,
  ) => <String, Object?>{
    'name': normalized,
    if (existingId == null) 'parents': <String>[parentId],
    'appProperties': <String, String>{_inknotesPathProperty: normalized},
  };

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final uploadBaseUri = _validatedBaseUri(
      config.uploadBaseUrl,
      'upload base URL',
    );
    final normalized = _normalizeAndValidatePath(relativePath);

    await _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final outcome = await _sessionCache
          .runWithStaleRetry<({String? fileId, bool staleExistingId})>(
            normalizedPath: normalized,
            liveLookup: () =>
                _findFileId(client, apiBaseUri, parentId, normalized),
            action: (existingId) async {
              final metadata = _buildUploadMetadata(
                normalized,
                parentId,
                existingId,
              );
              if (bytes.length > resumableUploadThresholdBytes) {
                final res = await _uploadResumable(
                  client: client,
                  uploadBaseUri: uploadBaseUri,
                  existingId: existingId,
                  metadata: metadata,
                  bytes: bytes,
                );
                return (stale: res.staleExistingId, value: res);
              }
              final boundary = _generateMultipartBoundary();
              final multipartBody = _buildMultipartRelatedBody(
                boundary: boundary,
                metadata: metadata,
                contentBytes: bytes,
              );
              final isPatch = existingId != null;
              final uploadUri = _buildEndpointUri(
                uploadBaseUri,
                isPatch
                    ? <String>['files', existingId]
                    : const <String>['files'],
                queryParameters: const <String, String>{
                  'uploadType': 'multipart',
                  'fields': 'id',
                },
              );
              final resp = await _sendAuthedRequest(
                client,
                isPatch ? 'PATCH' : 'POST',
                uploadUri,
                headers: <String, String>{
                  HttpHeaders.contentTypeHeader:
                      'multipart/related; boundary=$boundary',
                },
                body: multipartBody,
                allowSocketRetry: isPatch,
              );
              if (isPatch && resp.statusCode == HttpStatus.notFound) {
                return (
                  stale: true,
                  value: (fileId: null, staleExistingId: true),
                );
              }
              if (resp.statusCode < 200 || resp.statusCode >= 300) {
                throw HttpException(
                  'Google Drive upload failed with HTTP ${resp.statusCode}',
                  uri: uploadUri,
                );
              }
              final returnedId = _decodeJsonMap(resp.body)?['id'];
              final finalId =
                  (returnedId is String && returnedId.trim().isNotEmpty)
                  ? returnedId.trim()
                  : existingId;
              return (
                stale: false,
                value: (fileId: finalId, staleExistingId: false),
              );
            },
          );
      if (outcome.staleExistingId) {
        throw HttpException(
          'Google Drive upload failed with HTTP 404',
          uri: _sanitizedUriForDiagnostics(uploadBaseUri),
        );
      }
      if (outcome.fileId != null) {
        _sessionCache.put(normalized, outcome.fileId!);
      }
    });
  }

  @override
  Future<void> uploadFileFromFile(String relativePath, File sourceFile) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final uploadBaseUri = _validatedBaseUri(
      config.uploadBaseUrl,
      'upload base URL',
    );
    final normalized = _normalizeAndValidatePath(relativePath);

    await _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final outcome = await _sessionCache
          .runWithStaleRetry<({String? fileId, bool staleExistingId})>(
            normalizedPath: normalized,
            liveLookup: () =>
                _findFileId(client, apiBaseUri, parentId, normalized),
            action: (existingId) async {
              final res = await _streamingHelper.uploadFromFile(
                client: client,
                uploadBaseUri: uploadBaseUri,
                existingId: existingId,
                metadata: _buildUploadMetadata(
                  normalized,
                  parentId,
                  existingId,
                ),
                sourceFile: sourceFile,
                buildEndpointUri: _buildEndpointUri,
                sendAuthedRequest: _sendAuthedRequest,
                generateMultipartBoundary: _generateMultipartBoundary,
                buildMultipartRelatedBody: _buildMultipartRelatedBody,
              );
              return (stale: res.staleExistingId, value: res);
            },
          );
      if (outcome.staleExistingId) {
        throw HttpException(
          'Google Drive upload failed with HTTP 404',
          uri: _sanitizedUriForDiagnostics(uploadBaseUri),
        );
      }
      if (outcome.fileId != null) {
        _sessionCache.put(normalized, outcome.fileId!);
      }
    });
  }

  @override
  Future<SyncRemoteObject?> downloadFileWithEtag(String relativePath) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final normalized = _normalizeAndValidatePath(relativePath);
    return _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      return _conditionalHelper.downloadFileWithEtag(
        client: client,
        apiBaseUri: apiBaseUri,
        parentId: parentId,
        normalizedPath: normalized,
        findMatchingFiles: _findMatchingFiles,
        buildEndpointUri: _buildEndpointUri,
        sendAuthed: _sendAuthedReply,
      );
    });
  }

  @override
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  }) async {
    if (!ifNoneMatch && (ifMatchEtag == null || ifMatchEtag.trim().isEmpty)) {
      await uploadFile(relativePath, bytes);
      return true;
    }
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final uploadBaseUri = _validatedBaseUri(
      config.uploadBaseUrl,
      'upload base URL',
    );
    final normalized = _normalizeAndValidatePath(relativePath);
    return _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final updated = await _conditionalHelper.uploadFileIfMatch(
        client: client,
        apiBaseUri: apiBaseUri,
        uploadBaseUri: uploadBaseUri,
        parentId: parentId,
        normalizedPath: normalized,
        bytes: bytes,
        ifMatchEtag: ifMatchEtag,
        ifNoneMatch: ifNoneMatch,
        findMatchingFiles: _findMatchingFiles,
        buildEndpointUri: _buildEndpointUri,
        sendAuthed: _sendAuthedReply,
        deleteFileById: _deleteFileById,
        generateMultipartBoundary: _generateMultipartBoundary,
        buildMultipartRelatedBody: _buildMultipartRelatedBody,
      );
      if (updated) {
        _sessionCache.invalidate(normalized);
      }
      return updated;
    });
  }

  Future<DriveHttpReply> _sendAuthedReply(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
    bool allowSocketRetry = false,
  }) async {
    final resp = await _sendAuthedRequest(
      client,
      method,
      uri,
      headers: headers,
      body: body,
      allowSocketRetry: allowSocketRetry,
    );
    return (statusCode: resp.statusCode, body: resp.body, etag: resp.etag);
  }

  Future<bool> _deleteFileByIdReturningFound(
    HttpClient client,
    Uri apiBaseUri,
    String fileId,
  ) async {
    final uri = _buildEndpointUri(apiBaseUri, <String>['files', fileId]);
    final resp = await _sendAuthedRequest(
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

  Future<void> _deleteFileById(
    HttpClient client,
    Uri apiBaseUri,
    String fileId,
  ) async {
    await _deleteFileByIdReturningFound(client, apiBaseUri, fileId);
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final normalized = _normalizeAndValidatePath(relativePath);

    await _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final resolved = await _sessionCache.resolve(
        normalized,
        () => _findFileId(client, apiBaseUri, parentId, normalized),
      );
      _sessionCache.invalidate(normalized);
      final fileId = resolved.fileId;
      if (fileId == null) return;
      final found = await _deleteFileByIdReturningFound(
        client,
        apiBaseUri,
        fileId,
      );
      if (!found && resolved.fromCache) {
        final liveId = await _findFileId(
          client,
          apiBaseUri,
          parentId,
          normalized,
        );
        if (liveId != null && liveId != fileId) {
          await _deleteFileByIdReturningFound(client, apiBaseUri, liveId);
        }
      }
    });
  }
}
