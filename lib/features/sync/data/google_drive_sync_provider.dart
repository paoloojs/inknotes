import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../../shared/platform/app_directories.dart';
import '../domain/sync_remote_provider.dart';
import 'google_drive_oauth_client.dart';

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

/// Pure-Dart Google Drive REST v3 implementation of [SyncRemoteProvider] built
/// directly on `dart:io` [HttpClient] with zero proprietary Google SDKs.
///
/// Offline-first invariant: constructing [GoogleDriveSyncProvider] performs
/// zero network activity. Network requests occur strictly when methods are
/// explicitly invoked by the caller.
final class GoogleDriveSyncProvider implements SyncRemoteProvider {
  GoogleDriveSyncProvider({
    required this.config,
    required this._tokens,
    this._oauthClient,
    this._onTokensRefreshed,
    this._httpClient,
  });

  static const Duration _connectionTimeout = Duration(seconds: 20);
  static const String _folderMimeType = 'application/vnd.google-apps.folder';
  static const String _appDataFolderParentId = 'appDataFolder';
  static const String _inknotesPathProperty = 'inknotesPath';

  final GoogleDriveConfig config;
  GoogleDriveTokens _tokens;
  final GoogleDriveOAuthClient? _oauthClient;
  final void Function(GoogleDriveTokens refreshed)? _onTokensRefreshed;
  final HttpClient? _httpClient;

  String? _cachedRootFolderId;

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
      final isLoopback = hostLower == 'localhost' ||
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
    final baseSegments =
        baseUri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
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
    final client = _httpClient ??
        (HttpClient()..connectionTimeout = _connectionTimeout);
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
    final canRefresh = _oauthClient != null &&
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

  Future<({int statusCode, Uint8List body})> _sendRequestOnce(
    HttpClient client,
    String method,
    Uri uri,
    String accessToken, {
    Map<String, String>? headers,
    List<int>? body,
  }) async {
    final request = await client.openUrl(method, uri);
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer $accessToken',
    );
    if (headers != null) {
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
    }
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    final bytes = await _readResponseBytes(response);
    return (statusCode: response.statusCode, body: bytes);
  }

  Future<({int statusCode, Uint8List body})> _sendAuthedRequest(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
  }) async {
    final accessToken = await _ensureValidAccessToken();
    final first = await _sendRequestOnce(
      client,
      method,
      uri,
      accessToken,
      headers: headers,
      body: body,
    );

    if (first.statusCode == HttpStatus.unauthorized &&
        _oauthClient != null &&
        _tokens.refreshToken != null &&
        _tokens.refreshToken!.trim().isNotEmpty) {
      final refreshedToken = await _ensureValidAccessToken(forceRefresh: true);
      return _sendRequestOnce(
        client,
        method,
        uri,
        refreshedToken,
        headers: headers,
        body: body,
      );
    }

    return first;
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
        'q': "mimeType = '$_folderMimeType' and name = '$escapedName' "
            'and trashed = false',
        'fields': 'files(id,name)',
        'pageSize': '10',
      },
    );

    final queryResp = await _sendAuthedRequest(client, 'GET', queryUri);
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

  Future<String?> _findFileId(
    HttpClient client,
    Uri apiBaseUri,
    String parentId,
    String normalizedPath,
  ) async {
    final escapedParent = _escapeDriveQueryValue(parentId);
    final escapedPath = _escapeDriveQueryValue(normalizedPath);
    final query = "'$escapedParent' in parents and trashed = false and "
        "(appProperties has { key='$_inknotesPathProperty' and value='$escapedPath' } "
        "or name = '$escapedPath')";

    String? pageToken;
    final seenPageTokens = <String>{};

    while (true) {
      final queryParams = <String, String>{
        'q': query,
        'fields': 'nextPageToken,files(id,name,mimeType,appProperties)',
        'pageSize': '100',
        if (config.scope == GoogleDriveScope.appDataFolder)
          'spaces': _appDataFolderParentId,
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = _buildEndpointUri(
        apiBaseUri,
        const <String>['files'],
        queryParameters: queryParams,
      );

      final resp = await _sendAuthedRequest(client, 'GET', uri);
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
          if (candidatePath == normalizedPath) {
            return id;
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

    return null;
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
        final uri = _buildEndpointUri(
          apiBaseUri,
          const <String>['files'],
          queryParameters: queryParams,
        );
        final resp = await _sendAuthedRequest(client, 'GET', uri);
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
    final normalizedPrefix =
        _normalizeAndValidatePath(prefix, allowEmpty: true);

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
          'fields':
              'nextPageToken,files(id,name,mimeType,size,modifiedTime,md5Checksum,appProperties)',
          'pageSize': '1000',
          if (config.scope == GoogleDriveScope.appDataFolder)
            'spaces': _appDataFolderParentId,
          if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
        };
        final uri = _buildEndpointUri(
          apiBaseUri,
          const <String>['files'],
          queryParameters: queryParams,
        );

        final resp = await _sendAuthedRequest(client, 'GET', uri);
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
      final fileId = await _findFileId(client, apiBaseUri, parentId, normalized);
      if (fileId == null) {
        return null;
      }

      final uri = _buildEndpointUri(
        apiBaseUri,
        <String>['files', fileId],
        queryParameters: const <String, String>{'alt': 'media'},
      );
      final resp = await _sendAuthedRequest(client, 'GET', uri);
      if (resp.statusCode == HttpStatus.notFound) {
        return null;
      }
      if (resp.statusCode == HttpStatus.ok) {
        return resp.body;
      }
      throw HttpException(
        'Google Drive download failed with HTTP ${resp.statusCode}',
        uri: uri,
      );
    });
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final uploadBaseUri =
        _validatedBaseUri(config.uploadBaseUrl, 'upload base URL');
    final normalized = _normalizeAndValidatePath(relativePath);

    await _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final existingId =
          await _findFileId(client, apiBaseUri, parentId, normalized);

      final boundary = _generateMultipartBoundary();
      final metadata = <String, Object?>{
        'name': normalized,
        if (existingId == null) 'parents': <String>[parentId],
        'appProperties': <String, String>{
          _inknotesPathProperty: normalized,
        },
      };
      final multipartBody = _buildMultipartRelatedBody(
        boundary: boundary,
        metadata: metadata,
        contentBytes: bytes,
      );

      final Uri uploadUri;
      final String method;
      if (existingId != null) {
        method = 'PATCH';
        uploadUri = _buildEndpointUri(
          uploadBaseUri,
          <String>['files', existingId],
          queryParameters: const <String, String>{'uploadType': 'multipart'},
        );
      } else {
        method = 'POST';
        uploadUri = _buildEndpointUri(
          uploadBaseUri,
          const <String>['files'],
          queryParameters: const <String, String>{'uploadType': 'multipart'},
        );
      }

      final resp = await _sendAuthedRequest(
        client,
        method,
        uploadUri,
        headers: <String, String>{
          HttpHeaders.contentTypeHeader:
              'multipart/related; boundary=$boundary',
        },
        body: multipartBody,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'Google Drive upload failed with HTTP ${resp.statusCode}',
          uri: uploadUri,
        );
      }
    });
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    final apiBaseUri = _validatedBaseUri(config.apiBaseUrl, 'API base URL');
    final normalized = _normalizeAndValidatePath(relativePath);

    await _withClient((client) async {
      final parentId = await _ensureParentFolderId(client, apiBaseUri);
      final fileId = await _findFileId(client, apiBaseUri, parentId, normalized);
      if (fileId == null) {
        return;
      }

      final uri = _buildEndpointUri(apiBaseUri, <String>['files', fileId]);
      final resp = await _sendAuthedRequest(client, 'DELETE', uri);
      if (resp.statusCode == HttpStatus.ok ||
          resp.statusCode == HttpStatus.noContent ||
          resp.statusCode == HttpStatus.notFound) {
        return;
      }
      throw HttpException(
        'Google Drive delete failed with HTTP ${resp.statusCode}',
        uri: uri,
      );
    });
  }
}
