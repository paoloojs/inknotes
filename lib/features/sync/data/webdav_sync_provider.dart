import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../../../shared/platform/app_directories.dart';
import '../domain/sync_remote_provider.dart';

/// Configuration for a WebDAV remote sync endpoint (e.g. Nextcloud, ownCloud,
/// Synology NAS, or a self-hosted WebDAV server).
final class WebDavConfig {
  const WebDavConfig({
    required this.baseUrl,
    this.username = '',
    this.password = '',
    this.remoteRootPath = 'InkNotes',
    this.allowInsecureHttp = false,
  });

  final String baseUrl;
  final String username;
  final String password;
  final String remoteRootPath;
  final bool allowInsecureHttp;
}

/// Pure-Dart WebDAV implementation of [SyncRemoteProvider] built directly on
/// `dart:io` [HttpClient] and `package:xml`.
///
/// Offline-first invariant: constructing [WebDavSyncProvider] performs zero
/// network activity. Network requests occur strictly when methods are invoked
/// by explicit user actions (e.g. Test Connection / Sync Now).
final class WebDavSyncProvider implements SyncRemoteProvider {
  WebDavSyncProvider({
    required this.config,
    this._httpClient,
    this.connectionTimeout = defaultConnectionTimeout,
    this.receiveTimeout = defaultReceiveTimeout,
    this.maxBinaryResponseBytes = defaultMaxBinaryResponseBytes,
    this.maxMetadataResponseBytes = defaultMaxMetadataResponseBytes,
  }) : assert(connectionTimeout > Duration.zero),
       assert(receiveTimeout > Duration.zero),
       assert(maxBinaryResponseBytes > 0),
       assert(maxMetadataResponseBytes > 0);

  /// Default timeout for establishing a TCP/TLS connection.
  static const Duration defaultConnectionTimeout = Duration(seconds: 15);

  /// Default inactivity timeout while waiting for response headers or chunks.
  static const Duration defaultReceiveTimeout = Duration(seconds: 60);

  /// Maximum allowed response body size for binary downloads (`.ink`,
  /// `.inkpack`, PDFs, images, etc.): 256 MB.
  static const int defaultMaxBinaryResponseBytes = 256 * 1024 * 1024;

  /// Maximum allowed response body size for XML/PROPFIND, manifests, sidecar
  /// JSON, and status responses: 16 MB.
  static const int defaultMaxMetadataResponseBytes = 16 * 1024 * 1024;

  static const String _propfindTestBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:">'
      '<d:prop><d:resourcetype/></d:prop>'
      '</d:propfind>';
  static const String _propfindListBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:">'
      '<d:prop>'
      '<d:resourcetype/>'
      '<d:getcontentlength/>'
      '<d:getlastmodified/>'
      '<d:getetag/>'
      '</d:prop>'
      '</d:propfind>';

  final WebDavConfig config;
  final HttpClient? _httpClient;
  final Duration connectionTimeout;
  final Duration receiveTimeout;
  final int maxBinaryResponseBytes;
  final int maxMetadataResponseBytes;

  @override
  String get providerId => 'webdav';

  Uri _validatedBaseUri() {
    final trimmed = config.baseUrl.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('WebDAV base URL must not be empty.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw FormatException('Invalid WebDAV base URL: "$trimmed"');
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
      'WebDAV URL must use HTTPS (or localhost/explicitly allowed HTTP): '
      '"$trimmed"',
    );
  }

  List<String> _basePathSegments(Uri baseUri) =>
      baseUri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);

  List<String> _normalizedRemoteRootSegments() {
    final trimmed = config.remoteRootPath.trim();
    if (trimmed.isEmpty) return const <String>[];
    final stripped = trimmed
        .replaceFirst(RegExp(r'^[/\\]+'), '')
        .replaceFirst(RegExp(r'[/\\]+$'), '');
    if (stripped.isEmpty) return const <String>[];
    final normalized = AppDirectories.normalizeRelativePath(stripped);
    if (normalized.isEmpty) return const <String>[];
    return normalized.split('/');
  }

  String _validateRelativePath(
    String relativePath, {
    required bool allowEmpty,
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

  Uri _buildUriForSegments(
    Uri baseUri,
    List<String> segments, {
    required bool isDirectory,
  }) {
    final encodedPath = segments.isEmpty
        ? '/'
        : '/${segments.map(Uri.encodeComponent).join('/')}${isDirectory ? '/' : ''}';
    return Uri.parse('${baseUri.origin}$encodedPath');
  }

  Uri _resolveUri(
    Uri baseUri,
    String normalizedRelPath, {
    required bool isDirectory,
  }) {
    final allSegments = <String>[
      ..._basePathSegments(baseUri),
      ..._normalizedRemoteRootSegments(),
      if (normalizedRelPath.isNotEmpty) ...normalizedRelPath.split('/'),
    ];
    return _buildUriForSegments(baseUri, allSegments, isDirectory: isDirectory);
  }

  Future<T> _withClient<T>(Future<T> Function(HttpClient client) action) async {
    final client =
        _httpClient ?? (HttpClient()..connectionTimeout = connectionTimeout);
    try {
      return await action(client);
    } finally {
      if (_httpClient == null) {
        client.close(force: true);
      }
    }
  }

  void _applyAuthHeaders(HttpClientRequest request) {
    if (config.username.isNotEmpty || config.password.isNotEmpty) {
      final credentials = '${config.username}:${config.password}';
      final encoded = base64Encode(utf8.encode(credentials));
      request.headers.set(HttpHeaders.authorizationHeader, 'Basic $encoded');
    }
  }

  int _maxResponseBytesForDownload(String normalizedPath) {
    final lower = normalizedPath.toLowerCase();
    if (lower.endsWith('.json') || lower.endsWith('.xml')) {
      return maxMetadataResponseBytes;
    }
    return maxBinaryResponseBytes;
  }

  Future<void> _cancelResponseStream(HttpClientResponse response) async {
    try {
      final subscription = response.listen(
        (_) {},
        onError: (_) {},
        cancelOnError: true,
      );
      await subscription.cancel();
    } catch (_) {
      // Ignore errors while tearing down a rejected response stream.
    }
  }

  Future<Uint8List> _readResponseBytes(
    HttpClientResponse response, {
    required int maxBytes,
    required Uri uri,
  }) async {
    final declaredLength = response.contentLength;
    if (declaredLength > 0 && declaredLength > maxBytes) {
      await _cancelResponseStream(response);
      throw HttpException(
        'WebDAV response Content-Length ($declaredLength bytes) exceeds '
        'maximum allowed size ($maxBytes bytes)',
        uri: uri,
      );
    }

    final builder = BytesBuilder(copy: false);
    var totalBytes = 0;
    var finished = false;
    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> subscription;
    Timer? idleTimer;

    void cancelTimer() {
      idleTimer?.cancel();
      idleTimer = null;
    }

    Future<void> abortAndFail(Object error) async {
      if (finished) return;
      finished = true;
      cancelTimer();
      try {
        await subscription.cancel();
      } catch (_) {
        // Ignore cancellation errors when aborting oversized or stalled streams.
      }
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    void resetIdleTimer() {
      idleTimer?.cancel();
      idleTimer = Timer(receiveTimeout, () {
        unawaited(
          abortAndFail(
            TimeoutException(
              'WebDAV response body timed out after '
              '${receiveTimeout.inMilliseconds}ms ($uri)',
              receiveTimeout,
            ),
          ),
        );
      });
    }

    resetIdleTimer();
    subscription = response.listen(
      (chunk) {
        if (finished) return;
        if (chunk.isEmpty) return;
        if (totalBytes + chunk.length > maxBytes) {
          subscription.pause();
          unawaited(
            abortAndFail(
              HttpException(
                'WebDAV response body exceeded maximum allowed size '
                '($maxBytes bytes)',
                uri: uri,
              ),
            ),
          );
          return;
        }
        totalBytes += chunk.length;
        builder.add(chunk);
        resetIdleTimer();
      },
      onDone: () {
        if (finished) return;
        finished = true;
        cancelTimer();
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (finished) return;
        finished = true;
        cancelTimer();
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  Future<({int statusCode, Uint8List body})> _sendRequest(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
    required int maxResponseBytes,
  }) async {
    final HttpClientRequest request;
    try {
      request = await client.openUrl(method, uri).timeout(connectionTimeout);
    } on TimeoutException {
      throw TimeoutException(
        'WebDAV connection timed out after '
        '${connectionTimeout.inMilliseconds}ms ($method $uri)',
        connectionTimeout,
      );
    }
    // Never follow HTTP redirects automatically so Basic Authorization headers
    // can never be forwarded to a different host or unintended target.
    request.followRedirects = false;
    request.maxRedirects = 0;
    _applyAuthHeaders(request);
    if (headers != null) {
      for (final entry in headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
    }
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final HttpClientResponse response;
    try {
      response = await request.close().timeout(receiveTimeout);
    } on TimeoutException {
      request.abort();
      throw TimeoutException(
        'WebDAV response timed out after '
        '${receiveTimeout.inMilliseconds}ms ($method $uri)',
        receiveTimeout,
      );
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      await _cancelResponseStream(response);
      throw HttpException(
        'WebDAV $method redirect refused (HTTP ${response.statusCode}); '
        'redirects are disabled to protect credentials.',
        uri: uri,
      );
    }
    final bytes = await _readResponseBytes(
      response,
      maxBytes: maxResponseBytes,
      uri: uri,
    );
    return (statusCode: response.statusCode, body: bytes);
  }

  Future<int> _ensureDirectories(
    HttpClient client,
    Uri baseUri,
    List<String> relativeDirSegments,
  ) async {
    final baseSegments = _basePathSegments(baseUri);
    final cumulative = <String>[...baseSegments];
    var lastStatus = HttpStatus.ok;

    if (relativeDirSegments.isEmpty) {
      final rootUri = _buildUriForSegments(
        baseUri,
        cumulative,
        isDirectory: true,
      );
      final resp = await _sendRequest(
        client,
        'MKCOL',
        rootUri,
        maxResponseBytes: maxMetadataResponseBytes,
      );
      lastStatus = resp.statusCode;
      if (!_isAcceptableMkcolStatus(lastStatus)) {
        throw HttpException(
          'WebDAV MKCOL failed with HTTP $lastStatus',
          uri: rootUri,
        );
      }
      return lastStatus;
    }

    for (final segment in relativeDirSegments) {
      cumulative.add(segment);
      final dirUri = _buildUriForSegments(
        baseUri,
        cumulative,
        isDirectory: true,
      );
      final resp = await _sendRequest(
        client,
        'MKCOL',
        dirUri,
        maxResponseBytes: maxMetadataResponseBytes,
      );
      lastStatus = resp.statusCode;
      if (!_isAcceptableMkcolStatus(lastStatus)) {
        throw HttpException(
          'WebDAV MKCOL failed with HTTP $lastStatus',
          uri: dirUri,
        );
      }
    }
    return lastStatus;
  }

  static bool _isAcceptableMkcolStatus(int statusCode) =>
      statusCode == HttpStatus.ok ||
      statusCode == HttpStatus.created ||
      statusCode == HttpStatus.noContent ||
      statusCode == HttpStatus.methodNotAllowed;

  @override
  Future<SyncConnectionResult> testConnection() async {
    try {
      final baseUri = _validatedBaseUri();
      final rootUri = _resolveUri(baseUri, '', isDirectory: true);
      final propfindBytes = utf8.encode(_propfindTestBody);

      return await _withClient((client) async {
        final resp = await _sendRequest(
          client,
          'PROPFIND',
          rootUri,
          headers: const <String, String>{
            'Depth': '0',
            HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
          },
          body: propfindBytes,
          maxResponseBytes: maxMetadataResponseBytes,
        );

        if (resp.statusCode == HttpStatus.ok ||
            resp.statusCode == HttpStatus.created ||
            resp.statusCode == HttpStatus.noContent ||
            resp.statusCode == 207) {
          return const SyncConnectionResult(ok: true);
        }

        if (resp.statusCode == HttpStatus.notFound) {
          final rootSegments = _normalizedRemoteRootSegments();
          try {
            final mkcolStatus = await _ensureDirectories(
              client,
              baseUri,
              rootSegments,
            );
            if (mkcolStatus == HttpStatus.ok ||
                mkcolStatus == HttpStatus.created ||
                mkcolStatus == HttpStatus.noContent ||
                mkcolStatus == HttpStatus.methodNotAllowed) {
              return const SyncConnectionResult(ok: true);
            }
            return SyncConnectionResult(
              ok: false,
              message: 'HTTP $mkcolStatus',
            );
          } on HttpException catch (e) {
            return SyncConnectionResult(ok: false, message: e.message);
          }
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
    final baseUri = _validatedBaseUri();
    final normalizedPrefix = _validateRelativePath(prefix, allowEmpty: true);
    final rootFullSegments = <String>[
      ..._basePathSegments(baseUri),
      ..._normalizedRemoteRootSegments(),
    ];
    final startUri = _resolveUri(baseUri, normalizedPrefix, isDirectory: true);
    final propfindBytes = utf8.encode(_propfindListBody);

    return _withClient((client) async {
      final resp = await _sendRequest(
        client,
        'PROPFIND',
        startUri,
        headers: const <String, String>{
          'Depth': 'infinity',
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
        },
        body: propfindBytes,
        maxResponseBytes: maxMetadataResponseBytes,
      );

      if (resp.statusCode == HttpStatus.notFound) {
        return const <SyncRemoteFile>[];
      }

      if (resp.statusCode == 207 || resp.statusCode == HttpStatus.ok) {
        final parsed = _parseMultistatus(
          utf8.decode(resp.body, allowMalformed: true),
          requestUri: startUri,
          rootFullSegments: rootFullSegments,
          normalizedPrefix: normalizedPrefix,
        );
        return parsed.files
          ..sort((a, b) => a.relativePath.compareTo(b.relativePath));
      }

      if (resp.statusCode == HttpStatus.forbidden ||
          resp.statusCode == HttpStatus.badRequest ||
          resp.statusCode == HttpStatus.notImplemented) {
        return _listFilesBfsDepthOne(
          client: client,
          baseUri: baseUri,
          startUri: startUri,
          rootFullSegments: rootFullSegments,
          normalizedPrefix: normalizedPrefix,
          propfindBytes: propfindBytes,
        );
      }

      throw HttpException(
        'WebDAV PROPFIND failed with HTTP ${resp.statusCode}',
        uri: startUri,
      );
    });
  }

  Future<List<SyncRemoteFile>> _listFilesBfsDepthOne({
    required HttpClient client,
    required Uri baseUri,
    required Uri startUri,
    required List<String> rootFullSegments,
    required String normalizedPrefix,
    required List<int> propfindBytes,
  }) async {
    final queue = Queue<Uri>()..add(startUri);
    final visitedDirs = <String>{_canonicalDirKey(startUri)};
    final filesByPath = <String, SyncRemoteFile>{};

    while (queue.isNotEmpty) {
      final currentUri = queue.removeFirst();
      final resp = await _sendRequest(
        client,
        'PROPFIND',
        currentUri,
        headers: const <String, String>{
          'Depth': '1',
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
        },
        body: propfindBytes,
        maxResponseBytes: maxMetadataResponseBytes,
      );

      if (resp.statusCode == HttpStatus.notFound) {
        continue;
      }
      if (resp.statusCode != 207 && resp.statusCode != HttpStatus.ok) {
        throw HttpException(
          'WebDAV PROPFIND (Depth: 1) failed with HTTP ${resp.statusCode}',
          uri: currentUri,
        );
      }

      final parsed = _parseMultistatus(
        utf8.decode(resp.body, allowMalformed: true),
        requestUri: currentUri,
        rootFullSegments: rootFullSegments,
        normalizedPrefix: normalizedPrefix,
      );

      for (final file in parsed.files) {
        filesByPath[file.relativePath] = file;
      }

      for (final childRelDir in parsed.collectionRelPaths) {
        final childUri = _resolveUri(baseUri, childRelDir, isDirectory: true);
        final key = _canonicalDirKey(childUri);
        if (visitedDirs.add(key)) {
          queue.add(childUri);
        }
      }
    }

    final result = filesByPath.values.toList()
      ..sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return result;
  }

  static String _canonicalDirKey(Uri uri) =>
      uri.pathSegments.where((s) => s.isNotEmpty).join('/');

  ({List<SyncRemoteFile> files, List<String> collectionRelPaths})
  _parseMultistatus(
    String xmlBody, {
    required Uri requestUri,
    required List<String> rootFullSegments,
    required String normalizedPrefix,
  }) {
    if (xmlBody.trim().isEmpty) {
      return (files: <SyncRemoteFile>[], collectionRelPaths: <String>[]);
    }

    final document = XmlDocument.parse(xmlBody);
    final files = <SyncRemoteFile>[];
    final collectionRelPaths = <String>[];
    final seenFiles = <String>{};

    for (final responseEl in document.descendantElements.where(
      (e) => e.name.local.toLowerCase() == 'response',
    )) {
      final hrefEl = _firstChildLocal(responseEl, 'href');
      if (hrefEl == null) continue;
      final rawHref = hrefEl.innerText.trim();
      if (rawHref.isEmpty) continue;

      final resolvedHref = _resolveHrefUri(requestUri, rawHref);
      if (resolvedHref == null) continue;

      final hrefSegments = resolvedHref.pathSegments
          .where((s) => s.isNotEmpty)
          .toList();
      if (hrefSegments.length < rootFullSegments.length) {
        continue;
      }
      var matchesRoot = true;
      for (var i = 0; i < rootFullSegments.length; i++) {
        if (hrefSegments[i] != rootFullSegments[i]) {
          matchesRoot = false;
          break;
        }
      }
      if (!matchesRoot) continue;

      final relSegments = hrefSegments.sublist(rootFullSegments.length);
      if (relSegments.isEmpty) continue;

      String normalizedRel;
      try {
        normalizedRel = AppDirectories.normalizeRelativePath(
          relSegments.join('/'),
        );
      } on FormatException {
        continue;
      }
      if (normalizedRel.isEmpty) continue;

      if (normalizedPrefix.isNotEmpty &&
          normalizedRel != normalizedPrefix &&
          !normalizedRel.startsWith('$normalizedPrefix/')) {
        continue;
      }

      var isCollection = rawHref.endsWith('/');
      int sizeBytes = 0;
      DateTime? modifiedAt;
      String? etag;

      for (final propstatEl in _childrenLocal(responseEl, 'propstat')) {
        final statusEl = _firstChildLocal(propstatEl, 'status');
        if (statusEl != null && !statusEl.innerText.contains('200')) {
          continue;
        }
        final propEl = _firstChildLocal(propstatEl, 'prop');
        if (propEl == null) continue;

        final resourceTypeEl = _firstChildLocal(propEl, 'resourcetype');
        if (resourceTypeEl != null &&
            _firstChildLocal(resourceTypeEl, 'collection') != null) {
          isCollection = true;
        }

        final lengthEl = _firstChildLocal(propEl, 'getcontentlength');
        if (lengthEl != null) {
          final parsedLength = int.tryParse(lengthEl.innerText.trim());
          if (parsedLength != null && parsedLength >= 0) {
            sizeBytes = parsedLength;
          }
        }

        final lastModEl = _firstChildLocal(propEl, 'getlastmodified');
        if (lastModEl != null) {
          modifiedAt ??= _parseLastModified(lastModEl.innerText);
        }

        final etagEl = _firstChildLocal(propEl, 'getetag');
        if (etagEl != null) {
          final trimmedEtag = etagEl.innerText.trim();
          if (trimmedEtag.isNotEmpty) {
            etag ??= trimmedEtag;
          }
        }
      }

      if (isCollection) {
        collectionRelPaths.add(normalizedRel);
        continue;
      }

      if (_containsSqliteSegment(normalizedRel)) {
        continue;
      }

      if (seenFiles.add(normalizedRel)) {
        files.add(
          SyncRemoteFile(
            relativePath: normalizedRel,
            sizeBytes: sizeBytes,
            modifiedAt: modifiedAt,
            etag: etag,
          ),
        );
      }
    }

    return (files: files, collectionRelPaths: collectionRelPaths);
  }

  static Uri? _resolveHrefUri(Uri requestUri, String rawHref) {
    try {
      return requestUri.resolve(rawHref.replaceAll(' ', '%20'));
    } catch (_) {
      return null;
    }
  }

  static XmlElement? _firstChildLocal(XmlElement parent, String localName) {
    final target = localName.toLowerCase();
    for (final child in parent.childElements) {
      if (child.name.local.toLowerCase() == target) {
        return child;
      }
    }
    return null;
  }

  static Iterable<XmlElement> _childrenLocal(
    XmlElement parent,
    String localName,
  ) {
    final target = localName.toLowerCase();
    return parent.childElements.where(
      (child) => child.name.local.toLowerCase() == target,
    );
  }

  static DateTime? _parseLastModified(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      return HttpDate.parse(trimmed).toUtc();
    } catch (_) {
      return DateTime.tryParse(trimmed)?.toUtc();
    }
  }

  @override
  Future<Uint8List?> downloadFile(String relativePath) async {
    final baseUri = _validatedBaseUri();
    final normalized = _validateRelativePath(relativePath, allowEmpty: false);
    final fileUri = _resolveUri(baseUri, normalized, isDirectory: false);

    return _withClient((client) async {
      final resp = await _sendRequest(
        client,
        'GET',
        fileUri,
        maxResponseBytes: _maxResponseBytesForDownload(normalized),
      );
      if (resp.statusCode == HttpStatus.notFound) {
        return null;
      }
      if (resp.statusCode == HttpStatus.ok) {
        return resp.body;
      }
      throw HttpException(
        'WebDAV GET failed with HTTP ${resp.statusCode}',
        uri: fileUri,
      );
    });
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final baseUri = _validatedBaseUri();
    final normalized = _validateRelativePath(relativePath, allowEmpty: false);
    final relSegments = normalized.split('/');
    final parentRelSegments = relSegments.length > 1
        ? relSegments.sublist(0, relSegments.length - 1)
        : const <String>[];
    final dirsToEnsure = <String>[
      ..._normalizedRemoteRootSegments(),
      ...parentRelSegments,
    ];
    final fileUri = _resolveUri(baseUri, normalized, isDirectory: false);

    await _withClient((client) async {
      if (dirsToEnsure.isNotEmpty) {
        await _ensureDirectories(client, baseUri, dirsToEnsure);
      }

      final resp = await _sendRequest(
        client,
        'PUT',
        fileUri,
        headers: const <String, String>{
          HttpHeaders.contentTypeHeader: 'application/octet-stream',
        },
        body: bytes,
        maxResponseBytes: maxMetadataResponseBytes,
      );

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'WebDAV PUT failed with HTTP ${resp.statusCode}',
          uri: fileUri,
        );
      }
    });
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    final baseUri = _validatedBaseUri();
    final normalized = _validateRelativePath(relativePath, allowEmpty: false);
    final fileUri = _resolveUri(baseUri, normalized, isDirectory: false);

    await _withClient((client) async {
      final resp = await _sendRequest(
        client,
        'DELETE',
        fileUri,
        maxResponseBytes: maxMetadataResponseBytes,
      );
      if (resp.statusCode == HttpStatus.ok ||
          resp.statusCode == HttpStatus.noContent ||
          resp.statusCode == HttpStatus.notFound) {
        return;
      }
      throw HttpException(
        'WebDAV DELETE failed with HTTP ${resp.statusCode}',
        uri: fileUri,
      );
    });
  }
}
