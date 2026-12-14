import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/google_drive_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/updates/data/update_checker_service.dart';
import 'package:ink_notes/features/updates/state/update_checker_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

Stroke _sampleStroke(
  String id, {
  double x0 = 16.0,
  double y0 = 28.0,
  int colorArgb = 0xFF1A1D24,
  double baseWidth = 2.6,
}) {
  return Stroke(
    id: id,
    zIndex: 1,
    style: StrokeStyle(
      toolType: InkToolType.fountainPen,
      colorArgb: colorArgb,
      baseWidth: baseWidth,
      opacity: 0.95,
      smoothing: 0.50,
      streamline: 0.0,
      pressureSensitivity: 0.72,
      simulatePressure: true,
      colorFollowsTheme: false,
      lineType: StrokeLineType.solid,
      isUniformShape: false,
    ),
    points: <StrokePoint>[
      StrokePoint(x: x0, y: y0, pressure: 0.45, tiltX: 0.1, tiltY: -0.1),
      StrokePoint(
        x: x0 + 36.0,
        y: y0 + 18.0,
        pressure: 0.75,
        tiltX: 0.12,
        tiltY: -0.05,
      ),
      StrokePoint(
        x: x0 + 84.0,
        y: y0 + 10.0,
        pressure: 0.60,
        tiltX: 0.04,
        tiltY: 0.0,
      ),
    ],
  );
}

final class _TestLibrary {
  _TestLibrary._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.repo,
    required this.syncEngine,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;
  final ManifestSyncEngine syncEngine;

  static Future<_TestLibrary> create(String prefix) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final repo = LibraryRepository(database: db, storage: storage);
    final syncEngine = ManifestSyncEngine(repository: repo, storage: storage);
    return _TestLibrary._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      repo: repo,
      syncEngine: syncEngine,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

/// Loopback mock GitHub Releases API server recording incoming requests and
/// headers for Invariant #4 verification.
final class _MockGitHubReleasesServer {
  _MockGitHubReleasesServer._({
    required this.server,
    required this.statusCode,
    required this.jsonBody,
  });

  final HttpServer server;
  int statusCode;
  Map<String, Object?> jsonBody;

  int requestCount = 0;
  final List<String> methods = <String>[];
  final List<String?> authorizationHeaders = <String?>[];
  final List<String?> userAgents = <String?>[];
  final List<String?> acceptHeaders = <String?>[];

  Uri get endpointUri => Uri.parse(
        'http://127.0.0.1:${server.port}/repos/paoloojs/inknotes/releases/latest',
      );

  static Future<_MockGitHubReleasesServer> start({
    int statusCode = HttpStatus.ok,
    Map<String, Object?>? jsonBody,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = _MockGitHubReleasesServer._(
      server: server,
      statusCode: statusCode,
      jsonBody: jsonBody ??
          <String, Object?>{
            'tag_name': 'v0.7.0',
            'html_url': 'https://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
            'body': 'Optional Google Drive sync and manual update checker.',
          },
    );
    server.listen(instance._handleRequest);
    return instance;
  }

  Future<void> close() => server.close(force: true);

  Future<void> _handleRequest(HttpRequest req) async {
    requestCount++;
    methods.add(req.method);
    authorizationHeaders.add(req.headers.value(HttpHeaders.authorizationHeader));
    userAgents.add(req.headers.value(HttpHeaders.userAgentHeader));
    acceptHeaders.add(req.headers.value(HttpHeaders.acceptHeader));

    final res = req.response;
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(jsonBody));
    await res.close();
  }
}

final class _FlakySocketHttpClient implements HttpClient {
  _FlakySocketHttpClient({
    required this._delegate,
    required this.failuresBeforeSuccess,
  });

  final HttpClient _delegate;
  final int failuresBeforeSuccess;
  int postAttempts = 0;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    postAttempts++;
    if (postAttempts <= failuresBeforeSuccess) {
      throw const SocketException('Simulated HyperOS background network drop');
    }
    return _delegate.postUrl(url);
  }

  @override
  void close({bool force = false}) => _delegate.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Loopback mock Google OAuth 2.0 token & revocation server.
final class _MockGoogleOAuthServer {
  _MockGoogleOAuthServer._(this.server);

  final HttpServer server;
  final List<Map<String, String>> tokenRequests = <Map<String, String>>[];
  final List<String> revokedTokens = <String>[];

  String issuedAccessToken = 'mock-access-token-initial-987654';
  String issuedRefreshToken = 'mock-refresh-token-secret-123456';
  String refreshedAccessToken = 'mock-access-token-refreshed-654321';

  Uri get tokenEndpoint => Uri.parse('http://127.0.0.1:${server.port}/token');
  Uri get revokeEndpoint => Uri.parse('http://127.0.0.1:${server.port}/revoke');

  static Future<_MockGoogleOAuthServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = _MockGoogleOAuthServer._(server);
    server.listen(instance._handleRequest);
    return instance;
  }

  Future<void> close() => server.close(force: true);

  Future<String> _readBodyString(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes());
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    final body = await _readBodyString(req);
    final form = Uri.splitQueryString(body);

    if (req.uri.path == '/token' && req.method.toUpperCase() == 'POST') {
      tokenRequests.add(form);
      final grantType = form['grant_type'];

      if (grantType == 'authorization_code') {
        if ((form['code'] ?? '').isEmpty ||
            (form['code_verifier'] ?? '').isEmpty ||
            (form['client_id'] ?? '').isEmpty) {
          res.statusCode = HttpStatus.badRequest;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(<String, Object?>{'error': 'invalid_request'}));
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode(<String, Object?>{
            'access_token': issuedAccessToken,
            'refresh_token': issuedRefreshToken,
            'expires_in': 3600,
            'token_type': 'Bearer',
          }),
        );
        await res.close();
        return;
      }

      if (grantType == 'refresh_token') {
        if (form['refresh_token'] != issuedRefreshToken) {
          res.statusCode = HttpStatus.badRequest;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(<String, Object?>{'error': 'invalid_grant'}));
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode(<String, Object?>{
            'access_token': refreshedAccessToken,
            'expires_in': 3600,
            'token_type': 'Bearer',
          }),
        );
        await res.close();
        return;
      }

      res.statusCode = HttpStatus.badRequest;
      res.headers.contentType = ContentType.json;
      res.write(
        jsonEncode(<String, Object?>{'error': 'unsupported_grant_type'}),
      );
      await res.close();
      return;
    }

    if (req.uri.path == '/revoke' && req.method.toUpperCase() == 'POST') {
      final token = form['token'];
      if (token != null) revokedTokens.add(token);
      res.statusCode = HttpStatus.ok;
      await res.close();
      return;
    }

    res.statusCode = HttpStatus.notFound;
    await res.close();
  }
}

final class _MockDriveRecord {
  _MockDriveRecord({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.parents,
    required this.appProperties,
    required this.bytes,
    required this.modifiedTime,
  });

  final String id;
  String name;
  String mimeType;
  List<String> parents;
  Map<String, String> appProperties;
  Uint8List bytes;
  DateTime modifiedTime;
  bool trashed = false;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'mimeType': mimeType,
        'parents': parents,
        'size': '${bytes.length}',
        'modifiedTime': modifiedTime.toUtc().toIso8601String(),
        'md5Checksum': md5.convert(bytes).toString(),
        if (appProperties.isNotEmpty) 'appProperties': appProperties,
      };
}

final class _ScriptedDriveFault {
  const _ScriptedDriveFault({
    required this.statusCode,
    this.headers = const <String, String>{},
    this.jsonBody,
    this.methodFilter,
    this.pathPrefixFilter,
    this.skipOnRemaining = 0,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Map<String, Object?>? jsonBody;
  final String? methodFilter;
  final String? pathPrefixFilter;
  final int skipOnRemaining;
}

final class _ResumableUploadSession {
  _ResumableUploadSession({
    required this.sessionId,
    required this.existingFileId,
    required this.metadata,
    required this.expectedTotalBytes,
  });

  final String sessionId;
  final String? existingFileId;
  final Map<String, Object?> metadata;
  final int expectedTotalBytes;
  final BytesBuilder buffer = BytesBuilder(copy: false);
  int receivedBytes = 0;
}

/// Minimal in-memory Google Drive REST v3 server over loopback `dart:io`
/// [HttpServer] supporting Bearer auth, paginated `GET /drive/v3/files`,
/// `GET /drive/v3/files/{id}?alt=media`, folder creation `POST /drive/v3/files`,
/// multipart upload `POST /upload/drive/v3/files?uploadType=multipart`,
/// multipart update `PATCH /upload/drive/v3/files/{id}?uploadType=multipart`,
/// resumable upload `POST`/`PATCH` + chunked `PUT` (`308 Resume Incomplete`),
/// scripted fault injection, and `DELETE /drive/v3/files/{id}`.
final class _InMemoryGoogleDriveServer {
  _InMemoryGoogleDriveServer._({
    required this.server,
    required this.validAccessToken,
  });

  final HttpServer server;
  String validAccessToken;
  int? forcedPageSize;
  String? overrideResumableLocation;

  int _nextId = 1;
  int totalRequestCount = 0;
  int postUploadCount = 0;
  int patchUploadCount = 0;
  int resumableInitPostCount = 0;
  int resumableInitPatchCount = 0;
  int resumablePutCount = 0;
  int resumable308Count = 0;
  int listRequestCount = 0;

  final List<String?> observedAuthHeaders = <String?>[];
  final List<String> recordedContentRanges = <String>[];
  final Queue<_ScriptedDriveFault> scriptedFaults =
      Queue<_ScriptedDriveFault>();

  final Map<String, _MockDriveRecord> _records = <String, _MockDriveRecord>{};
  final Map<String, _ResumableUploadSession> _resumableSessions =
      <String, _ResumableUploadSession>{};
  final Map<String, int> _faultMatchCounts = <String, int>{};

  String get apiBaseUrl => 'http://127.0.0.1:${server.port}/drive/v3';
  String get uploadBaseUrl =>
      'http://127.0.0.1:${server.port}/upload/drive/v3';

  static Future<_InMemoryGoogleDriveServer> start({
    required String validAccessToken,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = _InMemoryGoogleDriveServer._(
      server: server,
      validAccessToken: validAccessToken,
    );
    server.listen(instance._handleRequest);
    return instance;
  }

  Future<void> close() => server.close(force: true);

  bool _isAuthorized(HttpRequest req) {
    final header = req.headers.value(HttpHeaders.authorizationHeader);
    return header == 'Bearer $validAccessToken';
  }

  Future<Uint8List> _readBodyBytes(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _unescapeDriveValue(String raw) =>
      raw.replaceAll(r"\'", "'").replaceAll(r'\\', r'\');

  bool _isInAppDataSpace(_MockDriveRecord record) {
    if (record.parents.contains('appDataFolder')) return true;
    for (final parentId in record.parents) {
      final parent = _records[parentId];
      if (parent != null && _isInAppDataSpace(parent)) return true;
    }
    return false;
  }

  bool _matchesQuery(_MockDriveRecord record, String? q, String? spaces) {
    if (spaces == 'appDataFolder' && !_isInAppDataSpace(record)) {
      return false;
    }

    if (q == null || q.trim().isEmpty) {
      return !record.trashed;
    }

    if (RegExp(r'\btrashed\s*=\s*false\b').hasMatch(q)) {
      if (record.trashed) return false;
    } else if (RegExp(r'\btrashed\s*=\s*true\b').hasMatch(q)) {
      if (!record.trashed) return false;
    }

    for (final m in RegExp(r"'((?:\\.|[^'\\])*)'\s+in\s+parents").allMatches(q)) {
      final parent = _unescapeDriveValue(m.group(1)!);
      if (!record.parents.contains(parent)) return false;
    }

    final mimeEq =
        RegExp(r"\bmimeType\s*=\s*'((?:\\.|[^'\\])*)'").firstMatch(q);
    if (mimeEq != null) {
      final expectedMime = _unescapeDriveValue(mimeEq.group(1)!);
      if (record.mimeType != expectedMime) return false;
    }

    final mimeNeq =
        RegExp(r"\bmimeType\s*!=\s*'((?:\\.|[^'\\])*)'").firstMatch(q);
    if (mimeNeq != null) {
      final excludedMime = _unescapeDriveValue(mimeNeq.group(1)!);
      if (record.mimeType == excludedMime) return false;
    }

    // Handle parenthesized `(appProperties has { ... } or name = '...')`.
    final orGroup = RegExp(
      r"\(\s*appProperties\s+has\s*\{\s*key\s*=\s*'((?:\\.|[^'\\])*)'\s+and\s+value\s*=\s*'((?:\\.|[^'\\])*)'\s*\}\s+or\s+name\s*=\s*'((?:\\.|[^'\\])*)'\s*\)",
    ).firstMatch(q);
    if (orGroup != null) {
      final propKey = _unescapeDriveValue(orGroup.group(1)!);
      final propVal = _unescapeDriveValue(orGroup.group(2)!);
      final altName = _unescapeDriveValue(orGroup.group(3)!);
      final matchedProp = record.appProperties[propKey] == propVal;
      final matchedName = record.name == altName;
      if (!matchedProp && !matchedName) return false;
    } else {
      final nameEq = RegExp(r"\bname\s*=\s*'((?:\\.|[^'\\])*)'").firstMatch(q);
      if (nameEq != null) {
        final expectedName = _unescapeDriveValue(nameEq.group(1)!);
        if (record.name != expectedName) return false;
      }

      for (final m in RegExp(
        r"appProperties\s+has\s*\{\s*key\s*=\s*'((?:\\.|[^'\\])*)'\s+and\s+value\s*=\s*'((?:\\.|[^'\\])*)'\s*\}",
      ).allMatches(q)) {
        final propKey = _unescapeDriveValue(m.group(1)!);
        final propVal = _unescapeDriveValue(m.group(2)!);
        if (record.appProperties[propKey] != propVal) return false;
      }
    }

    return true;
  }

  static int _indexOfBytes(Uint8List haystack, List<int> needle, int start) {
    final limit = haystack.length - needle.length;
    for (var i = start; i <= limit; i++) {
      var match = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }

  static ({Map<String, Object?> metadata, Uint8List payload})
      _parseMultipartRelated(String contentType, Uint8List body) {
    final boundaryMatch =
        RegExp(r'boundary=([^;\s]+)', caseSensitive: false).firstMatch(
      contentType,
    );
    if (boundaryMatch == null) {
      throw const FormatException('Missing multipart boundary');
    }
    var boundary = boundaryMatch.group(1)!.trim();
    if (boundary.startsWith('"') && boundary.endsWith('"')) {
      boundary = boundary.substring(1, boundary.length - 1);
    }

    final delimiter = ascii.encode('--$boundary');
    final positions = <int>[];
    var searchStart = 0;
    while (true) {
      final idx = _indexOfBytes(body, delimiter, searchStart);
      if (idx == -1) break;
      positions.add(idx);
      searchStart = idx + delimiter.length;
    }

    final parts = <Uint8List>[];
    final crlf2 = <int>[13, 10, 13, 10];
    final lf2 = <int>[10, 10];

    for (var i = 0; i + 1 < positions.length; i++) {
      var partStart = positions[i] + delimiter.length;
      if (partStart + 1 < body.length &&
          body[partStart] == 45 &&
          body[partStart + 1] == 45) {
        break;
      }
      if (partStart + 1 < body.length &&
          body[partStart] == 13 &&
          body[partStart + 1] == 10) {
        partStart += 2;
      } else if (partStart < body.length && body[partStart] == 10) {
        partStart += 1;
      }

      var partEnd = positions[i + 1];
      if (partEnd >= 2 && body[partEnd - 2] == 13 && body[partEnd - 1] == 10) {
        partEnd -= 2;
      } else if (partEnd >= 1 && body[partEnd - 1] == 10) {
        partEnd -= 1;
      }

      var headerSep = _indexOfBytes(body, crlf2, partStart);
      var sepLen = 4;
      if (headerSep == -1 || headerSep >= partEnd) {
        headerSep = _indexOfBytes(body, lf2, partStart);
        sepLen = 2;
      }
      if (headerSep == -1 || headerSep >= partEnd) {
        continue;
      }
      final contentStart = headerSep + sepLen;
      parts.add(Uint8List.sublistView(body, contentStart, partEnd));
    }

    if (parts.length < 2) {
      throw const FormatException('Multipart upload must contain 2 parts');
    }

    final metaDecoded = jsonDecode(utf8.decode(parts[0]));
    final metadata = metaDecoded is Map<String, Object?>
        ? metaDecoded
        : <String, Object?>{};
    return (metadata: metadata, payload: Uint8List.fromList(parts[1]));
  }

  static Map<String, String> _extractStringMap(Object? raw) {
    final result = <String, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (entry.key is String && entry.value is String) {
          result[entry.key as String] = entry.value as String;
        }
      }
    }
    return result;
  }

  static List<String> _extractStringList(Object? raw) {
    if (raw is! List) return <String>[];
    return raw.whereType<String>().toList();
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    try {
      totalRequestCount++;
      observedAuthHeaders.add(
        req.headers.value(HttpHeaders.authorizationHeader),
      );

      if (!_isAuthorized(req)) {
        await req.drain<void>();
        res.statusCode = HttpStatus.unauthorized;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(<String, Object?>{'error': 'unauthorized'}));
        await res.close();
        return;
      }

      final method = req.method.toUpperCase();
      final path = req.uri.path;
      final qp = req.uri.queryParameters;

      if (scriptedFaults.isNotEmpty) {
        final nextFault = scriptedFaults.first;
        final methodMatches = nextFault.methodFilter == null ||
            nextFault.methodFilter!.toUpperCase() == method;
        final pathMatches = nextFault.pathPrefixFilter == null ||
            path.startsWith(nextFault.pathPrefixFilter!);
        if (methodMatches && pathMatches) {
          final key =
              '${nextFault.methodFilter ?? '*'}|${nextFault.pathPrefixFilter ?? '*'}';
          final seen = _faultMatchCounts[key] ?? 0;
          _faultMatchCounts[key] = seen + 1;
          if (seen >= nextFault.skipOnRemaining) {
            scriptedFaults.removeFirst();
            await req.drain<void>();
            res.statusCode = nextFault.statusCode;
            for (final entry in nextFault.headers.entries) {
              res.headers.set(entry.key, entry.value);
            }
            if (nextFault.jsonBody != null) {
              res.headers.contentType = ContentType.json;
              res.write(jsonEncode(nextFault.jsonBody));
            }
            await res.close();
            return;
          }
        }
      }

      // GET /drive/v3/files
      if (method == 'GET' && path == '/drive/v3/files') {
        listRequestCount++;
        final q = qp['q'];
        final spaces = qp['spaces'];
        final requestedPageSize = int.tryParse(qp['pageSize'] ?? '') ?? 100;
        final effectivePageSize = (forcedPageSize != null &&
                forcedPageSize! > 0 &&
                forcedPageSize! < requestedPageSize)
            ? forcedPageSize!
            : requestedPageSize;
        final offset = int.tryParse(qp['pageToken'] ?? '') ?? 0;

        final matching = _records.values
            .where((r) => _matchesQuery(r, q, spaces))
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));

        final start = offset.clamp(0, matching.length);
        final end = (start + effectivePageSize).clamp(0, matching.length);
        final pageItems = matching.sublist(start, end);
        final nextPageToken = end < matching.length ? '$end' : null;

        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode(<String, Object?>{
            'files': pageItems.map((r) => r.toJson()).toList(),
            'nextPageToken': ?nextPageToken,
          }),
        );
        await res.close();
        return;
      }

      // POST /drive/v3/files (folder / metadata-only creation)
      if (method == 'POST' && path == '/drive/v3/files') {
        final rawBody = await _readBodyBytes(req);
        final decoded = jsonDecode(utf8.decode(rawBody));
        final meta = decoded is Map<String, Object?>
            ? decoded
            : <String, Object?>{};
        final id = 'gdrive_item_${_nextId++}';
        final record = _MockDriveRecord(
          id: id,
          name: (meta['name'] as String?) ?? id,
          mimeType:
              (meta['mimeType'] as String?) ?? 'application/octet-stream',
          parents: _extractStringList(meta['parents']),
          appProperties: _extractStringMap(meta['appProperties']),
          bytes: Uint8List(0),
          modifiedTime: DateTime.now().toUtc(),
        );
        _records[id] = record;
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(record.toJson()));
        await res.close();
        return;
      }

      // GET /drive/v3/files/{id}
      if (method == 'GET' && path.startsWith('/drive/v3/files/')) {
        final id = Uri.decodeComponent(path.substring('/drive/v3/files/'.length));
        final record = _records[id];
        if (record == null || record.trashed) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        if (qp['alt'] == 'media') {
          res.statusCode = HttpStatus.ok;
          res.headers.contentType = ContentType.binary;
          res.contentLength = record.bytes.length;
          res.add(record.bytes);
        } else {
          res.statusCode = HttpStatus.ok;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(record.toJson()));
        }
        await res.close();
        return;
      }

      // DELETE /drive/v3/files/{id}
      if (method == 'DELETE' && path.startsWith('/drive/v3/files/')) {
        final id = Uri.decodeComponent(path.substring('/drive/v3/files/'.length));
        final removed = _records.remove(id) != null;
        res.statusCode = removed ? HttpStatus.noContent : HttpStatus.notFound;
        await res.close();
        return;
      }

      // POST /upload/drive/v3/files?uploadType=multipart|resumable
      if (method == 'POST' && path == '/upload/drive/v3/files') {
        if (qp['uploadType'] == 'resumable') {
          resumableInitPostCount++;
          final rawBody = await _readBodyBytes(req);
          final decoded = rawBody.isEmpty
              ? <String, Object?>{}
              : jsonDecode(utf8.decode(rawBody));
          final meta = decoded is Map<String, Object?>
              ? decoded
              : <String, Object?>{};
          final totalLength =
              int.tryParse(req.headers.value('x-upload-content-length') ?? '') ??
                  0;
          final sessionId = 'resumable_sess_${_nextId++}';
          _resumableSessions[sessionId] = _ResumableUploadSession(
            sessionId: sessionId,
            existingFileId: null,
            metadata: meta,
            expectedTotalBytes: totalLength,
          );
          res.statusCode = HttpStatus.ok;
          res.headers.set(
            HttpHeaders.locationHeader,
            overrideResumableLocation ??
                'http://127.0.0.1:${server.port}/upload/drive/v3/files'
                    '?uploadType=resumable&upload_id=$sessionId',
          );
          await res.close();
          return;
        }

        postUploadCount++;
        final rawBody = await _readBodyBytes(req);
        final contentType =
            req.headers.value(HttpHeaders.contentTypeHeader) ?? '';
        final parsed = _parseMultipartRelated(contentType, rawBody);
        final id = 'gdrive_file_${_nextId++}';
        final record = _MockDriveRecord(
          id: id,
          name: (parsed.metadata['name'] as String?) ?? id,
          mimeType: (parsed.metadata['mimeType'] as String?) ??
              'application/octet-stream',
          parents: _extractStringList(parsed.metadata['parents']),
          appProperties: _extractStringMap(parsed.metadata['appProperties']),
          bytes: parsed.payload,
          modifiedTime: DateTime.now().toUtc(),
        );
        _records[id] = record;
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(record.toJson()));
        await res.close();
        return;
      }

      // PATCH /upload/drive/v3/files/{id}?uploadType=multipart|resumable
      if (method == 'PATCH' && path.startsWith('/upload/drive/v3/files/')) {
        final id = Uri.decodeComponent(
          path.substring('/upload/drive/v3/files/'.length),
        );
        final record = _records[id];
        if (record == null || record.trashed) {
          await req.drain<void>();
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }

        if (qp['uploadType'] == 'resumable') {
          resumableInitPatchCount++;
          final rawBody = await _readBodyBytes(req);
          final decoded = rawBody.isEmpty
              ? <String, Object?>{}
              : jsonDecode(utf8.decode(rawBody));
          final meta = decoded is Map<String, Object?>
              ? decoded
              : <String, Object?>{};
          final totalLength =
              int.tryParse(req.headers.value('x-upload-content-length') ?? '') ??
                  0;
          final sessionId = 'resumable_sess_${_nextId++}';
          _resumableSessions[sessionId] = _ResumableUploadSession(
            sessionId: sessionId,
            existingFileId: id,
            metadata: meta,
            expectedTotalBytes: totalLength,
          );
          res.statusCode = HttpStatus.ok;
          res.headers.set(
            HttpHeaders.locationHeader,
            overrideResumableLocation ??
                'http://127.0.0.1:${server.port}/upload/drive/v3/files/'
                    '${Uri.encodeComponent(id)}'
                    '?uploadType=resumable&upload_id=$sessionId',
          );
          await res.close();
          return;
        }

        patchUploadCount++;
        final rawBody = await _readBodyBytes(req);
        final contentType =
            req.headers.value(HttpHeaders.contentTypeHeader) ?? '';
        final parsed = _parseMultipartRelated(contentType, rawBody);
        if (parsed.metadata['name'] is String) {
          record.name = parsed.metadata['name'] as String;
        }
        final updatedProps = _extractStringMap(parsed.metadata['appProperties']);
        if (updatedProps.isNotEmpty) {
          record.appProperties = updatedProps;
        }
        record.bytes = parsed.payload;
        record.modifiedTime = DateTime.now().toUtc();

        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(record.toJson()));
        await res.close();
        return;
      }

      // PUT /upload/drive/v3/files[/{id}]?uploadType=resumable&upload_id=...
      if (method == 'PUT' &&
          (path == '/upload/drive/v3/files' ||
              path.startsWith('/upload/drive/v3/files/')) &&
          qp['uploadType'] == 'resumable') {
        resumablePutCount++;
        final sessionId = qp['upload_id'];
        final session =
            sessionId == null ? null : _resumableSessions[sessionId];
        if (session == null) {
          await req.drain<void>();
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }

        final chunkBytes = await _readBodyBytes(req);
        final contentRange =
            req.headers.value(HttpHeaders.contentRangeHeader) ?? '';
        recordedContentRanges.add(contentRange);

        final rangeMatch = RegExp(
          r'^bytes\s+(\d+)-(\d+)/(\d+)$',
          caseSensitive: false,
        ).firstMatch(contentRange.trim());
        if (rangeMatch == null) {
          res.statusCode = HttpStatus.badRequest;
          await res.close();
          return;
        }
        final start = int.parse(rangeMatch.group(1)!);
        final end = int.parse(rangeMatch.group(2)!);
        final total = int.parse(rangeMatch.group(3)!);

        if (total != session.expectedTotalBytes ||
            start != session.receivedBytes ||
            end - start + 1 != chunkBytes.length) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          await res.close();
          return;
        }

        session.buffer.add(chunkBytes);
        session.receivedBytes = end + 1;

        if (session.receivedBytes < session.expectedTotalBytes) {
          resumable308Count++;
          res.statusCode = 308;
          res.headers.set(
            HttpHeaders.rangeHeader,
            'bytes=0-${session.receivedBytes - 1}',
          );
          await res.close();
          return;
        }

        // Complete upload.
        _resumableSessions.remove(sessionId);
        final assembled = session.buffer.takeBytes();
        late final _MockDriveRecord record;
        if (session.existingFileId != null) {
          final existing = _records[session.existingFileId!]!;
          if (session.metadata['name'] is String) {
            existing.name = session.metadata['name'] as String;
          }
          final updatedProps = _extractStringMap(
            session.metadata['appProperties'],
          );
          if (updatedProps.isNotEmpty) {
            existing.appProperties = updatedProps;
          }
          existing.bytes = assembled;
          existing.modifiedTime = DateTime.now().toUtc();
          record = existing;
        } else {
          final id = 'gdrive_file_${_nextId++}';
          record = _MockDriveRecord(
            id: id,
            name: (session.metadata['name'] as String?) ?? id,
            mimeType: (session.metadata['mimeType'] as String?) ??
                'application/octet-stream',
            parents: _extractStringList(session.metadata['parents']),
            appProperties: _extractStringMap(session.metadata['appProperties']),
            bytes: assembled,
            modifiedTime: DateTime.now().toUtc(),
          );
          _records[id] = record;
        }

        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(record.toJson()));
        await res.close();
        return;
      }

      res.statusCode = HttpStatus.notFound;
      await res.close();
    } catch (_) {
      res.statusCode = HttpStatus.internalServerError;
      await res.close();
    }
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Group 1: Manual Update Checker (UpdateCheckerService)', () {
    test(
      '1. compareSemVer handles leading v, build metadata, major/minor/patch, and prerelease precedence',
      () {
        expect(compareSemVer('0.6.0', 'v0.7.0'), lessThan(0));
        expect(compareSemVer('0.7.0+8', 'v0.7.0'), equals(0));
        expect(compareSemVer('1.0.0', 'v0.9.9'), greaterThan(0));
        expect(compareSemVer('1.0.0-beta.1', '1.0.0'), lessThan(0));

        // Direct validation of trusted vs untrusted release URLs.
        expect(
          validateReleaseUrl(
            'https://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
          ),
          equals(
            Uri.parse(
              'https://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
            ),
          ),
        );
        expect(
          validateReleaseUrl('https://evil.example.com/releases/v0.7.0'),
          isNull,
        );
        expect(
          validateReleaseUrl(
            'http://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
          ),
          isNull,
        );
      },
    );

    test(
      '2. checkForUpdates parses GitHub release response, detects updateAvailable vs upToDate, and sends anonymous minimal headers',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await _MockGitHubReleasesServer.start(
          jsonBody: <String, Object?>{
            'tag_name': 'v0.7.0',
            'html_url':
                'https://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
            'body': 'Adds opt-in Google Drive sync and manual update checker.',
          },
        );
        addTearDown(server.close);

        final service = UpdateCheckerService(
          endpointUri: server.endpointUri,
          allowInsecureHttp: true,
        );

        final available = await service.checkForUpdates(
          currentVersion: '0.6.0',
        );
        expect(available.status, UpdateCheckStatus.updateAvailable);
        expect(available.isUpdateAvailable, isTrue);
        expect(available.isUpToDate, isFalse);
        expect(available.hasError, isFalse);
        expect(available.currentVersion, '0.6.0');
        expect(available.latestVersion, '0.7.0');
        expect(
          available.releaseUrl,
          Uri.parse('https://github.com/paoloojs/inknotes/releases/tag/v0.7.0'),
        );
        expect(available.releaseNotesSummary, isNotEmpty);

        final upToDate = await service.checkForUpdates(
          currentVersion: '0.7.0+8',
        );
        expect(upToDate.status, UpdateCheckStatus.upToDate);
        expect(upToDate.isUpToDate, isTrue);
        expect(upToDate.isUpdateAvailable, isFalse);
        expect(upToDate.hasError, isFalse);

        // Verify strictly anonymous minimal headers (Invariant #4).
        expect(server.requestCount, 2);
        expect(server.methods, everyElement('GET'));
        expect(server.authorizationHeaders, everyElement(isNull));
        expect(server.userAgents, everyElement('InkNotes'));
        expect(
          server.acceptHeaders,
          everyElement('application/vnd.github+json'),
        );
      },
    );

    test(
      '3. security: rejects untrusted html_url outside https://github.com/paoloojs/inknotes/releases/',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await _MockGitHubReleasesServer.start();
        addTearDown(server.close);

        final service = UpdateCheckerService(
          endpointUri: server.endpointUri,
          allowInsecureHttp: true,
        );

        final untrustedUrls = <String>[
          'https://evil.example.com/releases/v0.7.0',
          'http://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
          'https://github.com/other/inknotes/releases/tag/v0.7.0',
          'https://github.com/paoloojs/inknotes/releases/../../other/repo',
        ];

        for (final badUrl in untrustedUrls) {
          server.jsonBody = <String, Object?>{
            'tag_name': 'v0.7.0',
            'html_url': badUrl,
          };
          final result = await service.checkForUpdates(currentVersion: '0.6.0');
          expect(
            result.status,
            UpdateCheckStatus.error,
            reason: 'Expected untrusted URL to be rejected: $badUrl',
          );
          expect(result.hasError, isTrue);
          expect(result.releaseUrl, isNull);
        }
      },
    );

    test(
      '4. handles HTTP 403, HTTP 500, and unreachable server cleanly without throwing',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await _MockGitHubReleasesServer.start(
          statusCode: HttpStatus.forbidden,
          jsonBody: <String, Object?>{'message': 'API rate limit exceeded'},
        );
        addTearDown(server.close);

        final service = UpdateCheckerService(
          endpointUri: server.endpointUri,
          allowInsecureHttp: true,
          timeout: const Duration(seconds: 3),
        );

        final rateLimited = await service.checkForUpdates(
          currentVersion: '0.6.0',
        );
        expect(rateLimited.status, UpdateCheckStatus.error);
        expect(rateLimited.hasError, isTrue);
        expect(rateLimited.errorMessage, contains('403'));

        server.statusCode = HttpStatus.internalServerError;
        final serverError = await service.checkForUpdates(
          currentVersion: '0.6.0',
        );
        expect(serverError.status, UpdateCheckStatus.error);
        expect(serverError.hasError, isTrue);
        expect(serverError.errorMessage, contains('500'));

        // Reserve an ephemeral port and close it immediately to test unreachable host.
        final deadServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final closedPort = deadServer.port;
        await deadServer.close(force: true);

        final unreachableService = UpdateCheckerService(
          endpointUri: Uri.parse(
            'http://127.0.0.1:$closedPort/repos/paoloojs/inknotes/releases/latest',
          ),
          allowInsecureHttp: true,
          timeout: const Duration(seconds: 3),
        );
        final unreachableResult = await unreachableService.checkForUpdates(
          currentVersion: '0.6.0',
        );
        expect(unreachableResult.status, UpdateCheckStatus.error);
        expect(unreachableResult.hasError, isTrue);
        expect(unreachableResult.errorMessage, isNotEmpty);
      },
    );
  });

  group('Group 2: Google Drive OAuth PKCE & GoogleDriveSyncProvider', () {
    test(
      '5. PKCE S256 generation, token exchange & refresh against local mock OAuth HttpServer, and safe toString()',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final verifier = GoogleDriveOAuthClient.generateCodeVerifier();
        expect(verifier.length, greaterThanOrEqualTo(43));
        expect(verifier.length, lessThanOrEqualTo(128));
        expect(RegExp(r'^[A-Za-z0-9\-._~]+$').hasMatch(verifier), isTrue);

        final challenge = GoogleDriveOAuthClient.computeCodeChallengeS256(
          verifier,
        );
        final expectedChallenge = base64Url
            .encode(sha256.convert(ascii.encode(verifier)).bytes)
            .replaceAll('=', '');
        expect(challenge, equals(expectedChallenge));
        expect(challenge, isNot(contains('=')));

        final oauthServer = await _MockGoogleOAuthServer.start();
        addTearDown(oauthServer.close);

        final oauthClient = GoogleDriveOAuthClient(
          clientId: 'test-inknotes-desktop-client.apps.googleusercontent.com',
          tokenEndpoint: oauthServer.tokenEndpoint,
          revokeEndpoint: oauthServer.revokeEndpoint,
        );

        final initialTokens = await oauthClient.exchangeAuthorizationCode(
          code: 'auth-code-xyz',
          redirectUri: Uri.parse('http://127.0.0.1:43210/oauth2redirect'),
          codeVerifier: verifier,
          scope: GoogleDriveScope.appDataFolder,
        );
        expect(initialTokens.accessToken, oauthServer.issuedAccessToken);
        expect(initialTokens.refreshToken, oauthServer.issuedRefreshToken);
        expect(initialTokens.scope, GoogleDriveScope.appDataFolder);
        expect(initialTokens.expiresAtUtc.isAfter(DateTime.now().toUtc()), isTrue);

        // Verify toString() NEVER leaks access or refresh tokens.
        final safeSummary = initialTokens.toString();
        expect(safeSummary, isNot(contains(initialTokens.accessToken)));
        expect(safeSummary, isNot(contains(initialTokens.refreshToken!)));

        // Verify token exchange request sent PKCE code_verifier.
        expect(oauthServer.tokenRequests.length, 1);
        expect(oauthServer.tokenRequests.first['grant_type'], 'authorization_code');
        expect(oauthServer.tokenRequests.first['code_verifier'], verifier);
        expect(oauthServer.tokenRequests.first['code'], 'auth-code-xyz');

        // Refresh token flow preserves existing refresh token when server omits it.
        final refreshedTokens = await oauthClient.refreshAccessToken(
          refreshToken: initialTokens.refreshToken!,
          scope: GoogleDriveScope.appDataFolder,
        );
        expect(refreshedTokens.accessToken, oauthServer.refreshedAccessToken);
        expect(refreshedTokens.refreshToken, oauthServer.issuedRefreshToken);
        expect(
          refreshedTokens.toString(),
          isNot(contains(refreshedTokens.accessToken)),
        );
        expect(
          refreshedTokens.toString(),
          isNot(contains(refreshedTokens.refreshToken!)),
        );
        expect(oauthServer.tokenRequests.length, 2);
        expect(oauthServer.tokenRequests[1]['grant_type'], 'refresh_token');
        expect(
          oauthServer.tokenRequests[0].containsKey('client_secret'),
          isFalse,
        );
        expect(
          oauthServer.tokenRequests[1].containsKey('client_secret'),
          isFalse,
        );
      },
    );

    test(
      '5b. GoogleDriveOAuthClient sends client_secret, surfaces error_description safely, and retries transient SocketException',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final oauthServer = await _MockGoogleOAuthServer.start();
        final errorServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        const testSecret = 'GOCSPX-test-desktop-secret-999';
        errorServer.listen((HttpRequest req) async {
          await req.drain<void>();
          req.response.statusCode = HttpStatus.badRequest;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, Object?>{
              'error': 'invalid_request',
              'error_description':
                  'client_secret is missing or invalid ($testSecret).',
            }),
          );
          await req.response.close();
        });

        final realClient = HttpClient();
        addTearDown(() async {
          realClient.close(force: true);
          await oauthServer.close();
          await errorServer.close(force: true);
        });

        // a. Retry on transient SocketException (2 failures -> succeeds on 3rd) + sends client_secret.
        final flakyClient = _FlakySocketHttpClient(
          delegate: realClient,
          failuresBeforeSuccess: 2,
        );
        final oauthWithSecret = GoogleDriveOAuthClient(
          clientId: 'desktop-client-id',
          clientSecret: testSecret,
          tokenEndpoint: oauthServer.tokenEndpoint,
          revokeEndpoint: oauthServer.revokeEndpoint,
          httpClient: flakyClient,
          tokenRetryDelay: const Duration(milliseconds: 10),
          maxTokenExchangeAttempts: 4,
        );
        expect(oauthWithSecret.hasClientSecret, isTrue);

        final verifier = GoogleDriveOAuthClient.generateCodeVerifier();
        final tokens = await oauthWithSecret.exchangeAuthorizationCode(
          code: 'auth-code-retry',
          redirectUri: Uri.parse('http://127.0.0.1:43211/oauth2redirect'),
          codeVerifier: verifier,
          scope: GoogleDriveScope.appDataFolder,
        );
        expect(flakyClient.postAttempts, 3);
        expect(tokens.accessToken, oauthServer.issuedAccessToken);
        expect(oauthServer.tokenRequests.length, 1);
        expect(oauthServer.tokenRequests[0]['client_secret'], testSecret);

        // Refresh also includes client_secret.
        await oauthWithSecret.refreshAccessToken(
          refreshToken: tokens.refreshToken!,
          scope: GoogleDriveScope.appDataFolder,
        );
        expect(oauthServer.tokenRequests.length, 2);
        expect(oauthServer.tokenRequests[1]['client_secret'], testSecret);

        // b. Google error_description is included in GoogleDriveOAuthException
        // while redacting any echoed client_secret.
        final errorClient = GoogleDriveOAuthClient(
          clientId: 'desktop-client-id',
          clientSecret: testSecret,
          tokenEndpoint: Uri.parse(
            'http://127.0.0.1:${errorServer.port}/token',
          ),
          tokenRetryDelay: const Duration(milliseconds: 5),
        );
        await expectLater(
          errorClient.exchangeAuthorizationCode(
            code: 'bad-code',
            redirectUri: Uri.parse('http://127.0.0.1:43211/oauth2redirect'),
            codeVerifier: verifier,
            scope: GoogleDriveScope.appDataFolder,
          ),
          throwsA(
            isA<GoogleDriveOAuthException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('invalid_request'),
                contains('client_secret is missing'),
                isNot(contains(testSecret)),
              ),
            ),
          ),
        );
      },
    );

    test(
      '5c. authorizeInteractive rejects spurious callbacks with HTTP 400 and keeps listening until valid callback arrives',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final oauthServer = await _MockGoogleOAuthServer.start();
        final probeClient = HttpClient();
        addTearDown(() async {
          probeClient.close(force: true);
          await oauthServer.close();
        });

        Future<int> sendCallbackRequest(Uri uri, {String method = 'GET'}) async {
          final req = await probeClient.openUrl(method, uri);
          final res = await req.close();
          await res.drain<void>();
          return res.statusCode;
        }

        final observedStatuses = <String, int>{};
        late Uri capturedRedirectUri;

        final oauthClient = GoogleDriveOAuthClient(
          clientId: 'resilient-callback-client-id',
          tokenEndpoint: oauthServer.tokenEndpoint,
          revokeEndpoint: oauthServer.revokeEndpoint,
          waitForForeground: () async {},
          launchBrowser: (Uri authUrl) async {
            final redirectUri = Uri.parse(
              authUrl.queryParameters['redirect_uri']!,
            );
            final expectedState = authUrl.queryParameters['state']!;
            capturedRedirectUri = redirectUri;

            // Fire spurious requests followed by the genuine callback asynchronously
            // after launchBrowser returns so authorizeInteractive is actively listening.
            unawaited(
              Future<void>(() async {
                observedStatuses['wrong_path'] = await sendCallbackRequest(
                  redirectUri.replace(path: '/unexpected'),
                );
                observedStatuses['missing_state'] = await sendCallbackRequest(
                  redirectUri.replace(
                    queryParameters: const <String, String>{'code': 'spoofed'},
                  ),
                );
                observedStatuses['wrong_state'] = await sendCallbackRequest(
                  redirectUri.replace(
                    queryParameters: const <String, String>{
                      'state': 'wrong-state-value',
                      'code': 'spoofed',
                    },
                  ),
                );
                observedStatuses['missing_code_and_error'] =
                    await sendCallbackRequest(
                  redirectUri.replace(
                    queryParameters: <String, String>{'state': expectedState},
                  ),
                );
                observedStatuses['wrong_method'] = await sendCallbackRequest(
                  redirectUri.replace(
                    queryParameters: <String, String>{
                      'state': expectedState,
                      'code': 'valid-code-via-post',
                    },
                  ),
                  method: 'POST',
                );
                observedStatuses['valid_callback'] = await sendCallbackRequest(
                  redirectUri.replace(
                    queryParameters: <String, String>{
                      'state': expectedState,
                      'code': 'genuine-auth-code-42',
                    },
                  ),
                );
              }),
            );
            return true;
          },
        );

        final tokens = await oauthClient.authorizeInteractive(
          scope: GoogleDriveScope.appDataFolder,
          timeout: const Duration(seconds: 5),
        );

        expect(observedStatuses['wrong_path'], HttpStatus.notFound);
        expect(observedStatuses['missing_state'], HttpStatus.badRequest);
        expect(observedStatuses['wrong_state'], HttpStatus.badRequest);
        expect(
          observedStatuses['missing_code_and_error'],
          HttpStatus.badRequest,
        );
        expect(observedStatuses['wrong_method'], HttpStatus.badRequest);
        expect(observedStatuses['valid_callback'], HttpStatus.ok);

        expect(tokens.accessToken, oauthServer.issuedAccessToken);
        expect(tokens.refreshToken, oauthServer.issuedRefreshToken);
        expect(oauthServer.tokenRequests.length, 1);
        expect(oauthServer.tokenRequests.single['code'], 'genuine-auth-code-42');

        // Confirm the ephemeral loopback callback server was closed cleanly.
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, capturedRedirectUri.port),
          throwsA(isA<SocketException>()),
        );
      },
    );

    test(
      '5d. authorizeInteractive times out cleanly if only spurious callbacks arrive and closes server',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final oauthServer = await _MockGoogleOAuthServer.start();
        final probeClient = HttpClient();
        addTearDown(() async {
          probeClient.close(force: true);
          await oauthServer.close();
        });

        int? spuriousStatus;
        late Uri capturedRedirectUri;

        final oauthClient = GoogleDriveOAuthClient(
          clientId: 'timeout-callback-client-id',
          tokenEndpoint: oauthServer.tokenEndpoint,
          revokeEndpoint: oauthServer.revokeEndpoint,
          waitForForeground: () async {},
          launchBrowser: (Uri authUrl) async {
            capturedRedirectUri = Uri.parse(
              authUrl.queryParameters['redirect_uri']!,
            );
            unawaited(
              Future<void>(() async {
                final req = await probeClient.getUrl(
                  capturedRedirectUri.replace(
                    queryParameters: const <String, String>{
                      'state': 'attacker-state',
                      'code': 'attacker-code',
                    },
                  ),
                );
                final res = await req.close();
                await res.drain<void>();
                spuriousStatus = res.statusCode;
              }),
            );
            return true;
          },
        );

        await expectLater(
          oauthClient.authorizeInteractive(
            scope: GoogleDriveScope.appDataFolder,
            timeout: const Duration(milliseconds: 300),
          ),
          throwsA(
            isA<GoogleDriveOAuthException>().having(
              (e) => e.message,
              'message',
              contains('Timed out'),
            ),
          ),
        );

        expect(spuriousStatus, HttpStatus.badRequest);
        expect(oauthServer.tokenRequests, isEmpty);

        // Server must be closed after timeout.
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, capturedRedirectUri.port),
          throwsA(isA<SocketException>()),
        );
      },
    );

    test(
      '6. GoogleDriveSyncProvider CRUD, pagination, SQLite rejection, two-device ManifestSyncEngine sync & [Conflict] copy',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        const accessToken = 'drive-session-access-token-abc';
        final driveServer = await _InMemoryGoogleDriveServer.start(
          validAccessToken: accessToken,
        );
        final deviceA = await _TestLibrary.create('ink_notes_m18_5_drv_A_');
        final deviceB = await _TestLibrary.create('ink_notes_m18_5_drv_B_');
        addTearDown(() async {
          await driveServer.close();
          await deviceA.dispose();
          await deviceB.dispose();
        });

        final validTokens = GoogleDriveTokens(
          accessToken: accessToken,
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        );

        final provider = GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: GoogleDriveScope.appDataFolder,
            apiBaseUrl: driveServer.apiBaseUrl,
            uploadBaseUrl: driveServer.uploadBaseUrl,
            allowInsecureHttp: true,
          ),
          tokens: validTokens,
        );

        // a. testConnection succeeds with valid token and fails with invalid token.
        final okConn = await provider.testConnection();
        expect(okConn.ok, isTrue, reason: okConn.message);

        final badProvider = GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: GoogleDriveScope.appDataFolder,
            apiBaseUrl: driveServer.apiBaseUrl,
            uploadBaseUrl: driveServer.uploadBaseUrl,
            allowInsecureHttp: true,
          ),
          tokens: GoogleDriveTokens(
            accessToken: 'wrong-token',
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
            scope: GoogleDriveScope.appDataFolder,
          ),
        );
        expect((await badProvider.testConnection()).ok, isFalse);

        // b. SQLite files are strictly rejected on upload, download, and delete.
        for (final forbidden in const <String>[
          'library.sqlite',
          'library.sqlite-wal',
          'nested/backup.sqlite',
        ]) {
          await expectLater(
            provider.uploadFile(forbidden, Uint8List.fromList(<int>[1, 2, 3])),
            throwsFormatException,
          );
          await expectLater(
            provider.downloadFile(forbidden),
            throwsFormatException,
          );
          await expectLater(
            provider.deleteFile(forbidden),
            throwsFormatException,
          );
        }

        // c. CRUD round-trip: POST create, PATCH update, paginated listFiles, download, delete.
        final payloadV1 = Uint8List.fromList(<int>[0x49, 0x4E, 0x4B, 0x31, 0x00, 0xFF]);
        final payloadV2 = Uint8List.fromList(<int>[0x49, 0x4E, 0x4B, 0x31, 0x02, 0xEE, 0xAA]);

        await provider.uploadFile('scratch/file1.bin', payloadV1);
        expect(driveServer.postUploadCount, 1);
        expect(driveServer.patchUploadCount, 0);
        expect(
          await provider.downloadFile('scratch/file1.bin'),
          orderedEquals(payloadV1),
        );

        // Re-uploading the same path updates in place via PATCH.
        await provider.uploadFile('scratch/file1.bin', payloadV2);
        expect(driveServer.postUploadCount, 1);
        expect(driveServer.patchUploadCount, 1);
        expect(
          await provider.downloadFile('scratch/file1.bin'),
          orderedEquals(payloadV2),
        );

        // Upload additional files and force multi-page pagination (pageSize = 2).
        await provider.uploadFile('scratch/file2.bin', Uint8List.fromList(<int>[10, 20]));
        await provider.uploadFile('scratch/file3.bin', Uint8List.fromList(<int>[30, 40]));
        await provider.uploadFile('scratch/file4.bin', Uint8List.fromList(<int>[50, 60]));
        await provider.uploadFile('scratch/file5.bin', Uint8List.fromList(<int>[70, 80]));

        driveServer.forcedPageSize = 2;
        final beforeListCount = driveServer.listRequestCount;
        final listed = await provider.listFiles(prefix: 'scratch');
        expect(driveServer.listRequestCount - beforeListCount, greaterThanOrEqualTo(3));
        expect(
          listed.map((f) => f.relativePath).toList(),
          equals(<String>[
            'scratch/file1.bin',
            'scratch/file2.bin',
            'scratch/file3.bin',
            'scratch/file4.bin',
            'scratch/file5.bin',
          ]),
        );

        // Delete all scratch files and confirm download returns null.
        for (final item in listed) {
          await provider.deleteFile(item.relativePath);
        }
        expect(await provider.downloadFile('scratch/file1.bin'), isNull);
        expect(await provider.listFiles(prefix: 'scratch'), isEmpty);

        // Reset forcedPageSize for full ManifestSyncEngine sync & conflict tests.
        driveServer.forcedPageSize = null;

        // d. Full two-device ManifestSyncEngine sync over GoogleDriveSyncProvider.
        final nb = await deviceA.repo.createNotebook(title: 'Drive Sync Notes');
        final page1 = (await deviceA.repo.getActivePages(nb.id)).single;
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page1.id,
          strokes: <Stroke>[_sampleStroke('drv-base-stroke', x0: 20, y0: 30)],
        );
        await deviceA.repo.savePageSidecar(
          notebookId: nb.id,
          pageId: page1.id,
          data: const PageSidecarData(
            outlineTitle: 'Lecture 1',
            objects: <PageObject>[
              TextPageObject(
                id: 'drv-txt-1',
                x: 12,
                y: 12,
                width: 220,
                height: 48,
                text: 'F = m * a',
              ),
            ],
          ),
        );

        final pushA = await deviceA.syncEngine.syncWith(provider);
        expect(pushA.hasErrors, isFalse, reason: pushA.errors.join('; '));
        expect(pushA.uploadedNotebooks, 1);

        final pullB = await deviceB.syncEngine.syncWith(provider);
        expect(pullB.hasErrors, isFalse, reason: pullB.errors.join('; '));
        expect(pullB.downloadedNotebooks, 1);

        final nbB = await deviceB.repo.getNotebook(nb.id);
        expect(nbB, isNotNull);
        expect(nbB!.title, 'Drive Sync Notes');
        final pagesB = await deviceB.repo.getActivePages(nb.id);
        expect(pagesB.length, 1);
        final strokesB = await deviceB.repo.loadPageInk(pagesB.single);
        expect(strokesB.single.id, 'drv-base-stroke');

        // e. Concurrent offline edits on both devices create a non-destructive [Conflict] page copy.
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page1.id,
          strokes: <Stroke>[_sampleStroke('drv-remote-edit-A', x0: 40, y0: 40)],
        );
        await deviceB.repo.savePageInk(
          notebookId: nb.id,
          pageId: page1.id,
          strokes: <Stroke>[_sampleStroke('drv-local-edit-B', x0: 140, y0: 140)],
        );

        final reportA = await deviceA.syncEngine.syncWith(provider);
        expect(reportA.hasErrors, isFalse, reason: reportA.errors.join('; '));

        final reportB = await deviceB.syncEngine.syncWith(provider);
        expect(reportB.hasErrors, isFalse, reason: reportB.errors.join('; '));
        expect(reportB.conflictsCreated.length, 1);

        final conflict = reportB.conflictsCreated.single;
        expect(conflict.notebookId, nb.id);
        expect(conflict.originalPageId, page1.id);
        expect(conflict.conflictPageTitle, contains('[Conflict]'));

        final mergedPagesB = await deviceB.repo.getActivePages(nb.id);
        expect(mergedPagesB.length, 2);

        final preservedLocal = mergedPagesB.firstWhere((pg) => pg.id == page1.id);
        expect(
          (await deviceB.repo.loadPageInk(preservedLocal)).map((s) => s.id),
          contains('drv-local-edit-B'),
        );

        final conflictPage = mergedPagesB.firstWhere(
          (pg) => pg.id == conflict.conflictPageId,
        );
        expect(
          (await deviceB.repo.loadPageInk(conflictPage)).map((s) => s.id),
          contains('drv-remote-edit-A'),
        );
      },
    );

    test(
      '6b. GoogleDriveSyncProvider refreshes OAuth token on HTTP 401 and stops without looping on persistent 401',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final logDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_5_401_log_',
        );
        final logger = LocalLogService(rootDirectory: logDir);
        final oauthServer = await _MockGoogleOAuthServer.start();
        final driveServer = await _InMemoryGoogleDriveServer.start(
          validAccessToken: oauthServer.refreshedAccessToken,
        );
        addTearDown(() async {
          await driveServer.close();
          await oauthServer.close();
          await _deleteTempDirSafely(logDir);
        });

        final oauthClient = GoogleDriveOAuthClient(
          clientId: 'refresh-test-client.apps.googleusercontent.com',
          tokenEndpoint: oauthServer.tokenEndpoint,
          revokeEndpoint: oauthServer.revokeEndpoint,
        );

        const staleToken = 'stale-revoked-access-token-secret-111';
        final refreshedCallbacks = <GoogleDriveTokens>[];

        final provider = GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: GoogleDriveScope.appDataFolder,
            apiBaseUrl: driveServer.apiBaseUrl,
            uploadBaseUrl: driveServer.uploadBaseUrl,
            allowInsecureHttp: true,
          ),
          tokens: GoogleDriveTokens(
            accessToken: staleToken,
            refreshToken: oauthServer.issuedRefreshToken,
            // Not locally expired: forces reactive 401 refresh path.
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
            scope: GoogleDriveScope.appDataFolder,
          ),
          oauthClient: oauthClient,
          onTokensRefreshed: refreshedCallbacks.add,
          logger: logger,
          delayFn: (_) async {},
        );

        // a. First request returns 401 -> refreshes token -> retries with new token -> succeeds.
        final listed = await provider.listFiles();
        expect(listed, isEmpty);
        expect(oauthServer.tokenRequests.length, 1);
        expect(oauthServer.tokenRequests.single['grant_type'], 'refresh_token');
        expect(refreshedCallbacks.length, 1);
        expect(
          refreshedCallbacks.single.accessToken,
          oauthServer.refreshedAccessToken,
        );
        expect(
          provider.currentTokens.accessToken,
          oauthServer.refreshedAccessToken,
        );
        expect(
          driveServer.observedAuthHeaders,
          equals(<String?>[
            'Bearer $staleToken',
            'Bearer ${oauthServer.refreshedAccessToken}',
          ]),
        );

        // b. Persistent 401 even after refresh must NOT loop infinitely (max 1 refresh).
        driveServer.validAccessToken = 'different-server-token-never-issued';
        oauthServer.tokenRequests.clear();
        driveServer.observedAuthHeaders.clear();

        await expectLater(
          provider.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('401'),
            ),
          ),
        );
        expect(oauthServer.tokenRequests.length, 1);
        expect(driveServer.observedAuthHeaders.length, 2);

        // Logs must never leak access or refresh tokens.
        final logs = await logger.readLogs();
        expect(logs, contains('HTTP 401'));
        expect(logs, isNot(contains(staleToken)));
        expect(logs, isNot(contains(oauthServer.refreshedAccessToken)));
        expect(logs, isNot(contains(oauthServer.issuedRefreshToken)));
      },
    );

    test(
      '6c. GoogleDriveSyncProvider retries 429 (with Retry-After), 5xx, and 403 rateLimitExceeded while not retrying permanent 403 or following redirects',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final logDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_5_retry_log_',
        );
        final logger = LocalLogService(rootDirectory: logDir);
        const accessToken = 'retry-test-access-token-secret-222';
        final driveServer = await _InMemoryGoogleDriveServer.start(
          validAccessToken: accessToken,
        );
        addTearDown(() async {
          await driveServer.close();
          await _deleteTempDirSafely(logDir);
        });

        final fixedNow = DateTime.utc(2026, 6, 15, 12, 0, 0);
        final recordedDelays = <Duration>[];

        final provider = GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: GoogleDriveScope.appDataFolder,
            apiBaseUrl: driveServer.apiBaseUrl,
            uploadBaseUrl: driveServer.uploadBaseUrl,
            allowInsecureHttp: true,
          ),
          tokens: GoogleDriveTokens(
            accessToken: accessToken,
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
            scope: GoogleDriveScope.appDataFolder,
          ),
          logger: logger,
          maxRetries: 4,
          initialBackoff: const Duration(milliseconds: 10),
          maxBackoff: const Duration(seconds: 5),
          delayFn: (Duration d) async => recordedDelays.add(d),
          clock: () => fixedNow,
        );

        // a. 429 with integer Retry-After, clamped huge Retry-After, and RFC 1123 HTTP-date.
        final httpDatePlus3s = HttpDate.format(
          fixedNow.add(const Duration(seconds: 3)),
        );
        driveServer.scriptedFaults.addAll(<_ScriptedDriveFault>[
          const _ScriptedDriveFault(
            statusCode: 429,
            headers: <String, String>{'Retry-After': '2'},
          ),
          const _ScriptedDriveFault(
            statusCode: 429,
            headers: <String, String>{'Retry-After': '9999'},
          ),
          _ScriptedDriveFault(
            statusCode: 429,
            headers: <String, String>{'Retry-After': httpDatePlus3s},
          ),
        ]);

        final before429Count = driveServer.totalRequestCount;
        expect(await provider.listFiles(), isEmpty);
        expect(driveServer.totalRequestCount - before429Count, 4);
        expect(
          recordedDelays,
          equals(const <Duration>[
            Duration(seconds: 2),
            Duration(seconds: 5), // clamped to maxBackoff
            Duration(seconds: 3), // parsed from HTTP-date
          ]),
        );

        // b. Transient 5xx (503, 500, 502, 504) uses exponential backoff up to maxRetries.
        recordedDelays.clear();
        driveServer.scriptedFaults.addAll(const <_ScriptedDriveFault>[
          _ScriptedDriveFault(statusCode: HttpStatus.serviceUnavailable),
          _ScriptedDriveFault(statusCode: HttpStatus.internalServerError),
          _ScriptedDriveFault(statusCode: HttpStatus.badGateway),
          _ScriptedDriveFault(statusCode: HttpStatus.gatewayTimeout),
        ]);

        final before5xxCount = driveServer.totalRequestCount;
        expect(await provider.listFiles(), isEmpty);
        expect(driveServer.totalRequestCount - before5xxCount, 5);
        expect(
          recordedDelays,
          equals(const <Duration>[
            Duration(milliseconds: 10),
            Duration(milliseconds: 20),
            Duration(milliseconds: 40),
            Duration(milliseconds: 80),
          ]),
        );

        // c. 403 rateLimitExceeded & userRateLimitExceeded are retried until success.
        recordedDelays.clear();
        driveServer.scriptedFaults.addAll(const <_ScriptedDriveFault>[
          _ScriptedDriveFault(
            statusCode: HttpStatus.forbidden,
            jsonBody: <String, Object?>{
              'error': <String, Object?>{
                'code': 403,
                'errors': <Object?>[
                  <String, Object?>{
                    'domain': 'usageLimits',
                    'reason': 'userRateLimitExceeded',
                  },
                ],
              },
            },
          ),
          _ScriptedDriveFault(
            statusCode: HttpStatus.forbidden,
            jsonBody: <String, Object?>{
              'error': <String, Object?>{
                'code': 403,
                'errors': <Object?>[
                  <String, Object?>{
                    'domain': 'usageLimits',
                    'reason': 'rateLimitExceeded',
                  },
                ],
              },
            },
          ),
        ]);

        final before403RateLimitCount = driveServer.totalRequestCount;
        expect(await provider.listFiles(), isEmpty);
        expect(driveServer.totalRequestCount - before403RateLimitCount, 3);
        expect(
          recordedDelays,
          equals(const <Duration>[
            Duration(milliseconds: 10),
            Duration(milliseconds: 20),
          ]),
        );

        // d. Permanent 403 (insufficientPermissions) must NOT be retried.
        recordedDelays.clear();
        driveServer.scriptedFaults.add(
          const _ScriptedDriveFault(
            statusCode: HttpStatus.forbidden,
            jsonBody: <String, Object?>{
              'error': <String, Object?>{
                'code': 403,
                'errors': <Object?>[
                  <String, Object?>{
                    'domain': 'global',
                    'reason': 'insufficientPermissions',
                  },
                ],
              },
            },
          ),
        );

        final before403PermCount = driveServer.totalRequestCount;
        await expectLater(
          provider.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('403'),
            ),
          ),
        );
        expect(driveServer.totalRequestCount - before403PermCount, 1);
        expect(recordedDelays, isEmpty);

        // e. Redirects (302) must NOT be followed so Authorization never leaks.
        recordedDelays.clear();
        driveServer.scriptedFaults.add(
          const _ScriptedDriveFault(
            statusCode: HttpStatus.found,
            headers: <String, String>{
              HttpHeaders.locationHeader: 'https://evil.example.com/steal',
            },
          ),
        );

        final beforeRedirectCount = driveServer.totalRequestCount;
        await expectLater(
          provider.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('302'),
            ),
          ),
        );
        expect(driveServer.totalRequestCount - beforeRedirectCount, 1);
        expect(recordedDelays, isEmpty);

        // Logs must record retries and never leak the Bearer access token.
        final logs = await logger.readLogs();
        expect(logs, contains('HTTP 429'));
        expect(logs, contains('HTTP 503'));
        expect(logs, isNot(contains(accessToken)));
      },
    );

    test(
      '6d. GoogleDriveSyncProvider uses uploadType=resumable with 308 chunking for payloads above threshold (POST & PATCH) and keeps multipart at or below threshold',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        expect(
          GoogleDriveSyncProvider.defaultResumableUploadThresholdBytes,
          5 * 1024 * 1024,
        );

        final logDir = await Directory.systemTemp.createTemp(
          'ink_notes_m18_5_resumable_log_',
        );
        final logger = LocalLogService(rootDirectory: logDir);
        const accessToken = 'resumable-test-token-secret-333';
        final driveServer = await _InMemoryGoogleDriveServer.start(
          validAccessToken: accessToken,
        );
        addTearDown(() async {
          await driveServer.close();
          await _deleteTempDirSafely(logDir);
        });

        Uint8List makePatternBytes(int length, int seed) {
          final data = Uint8List(length);
          for (var i = 0; i < length; i++) {
            data[i] = ((i * 31) + seed) & 0xFF;
          }
          return data;
        }

        final recordedDelays = <Duration>[];
        const customThreshold = 512 * 1024; // 512 KiB
        const chunkSize = 256 * 1024; // 256 KiB (Drive chunk granularity)

        final provider = GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: GoogleDriveScope.appDataFolder,
            apiBaseUrl: driveServer.apiBaseUrl,
            uploadBaseUrl: driveServer.uploadBaseUrl,
            allowInsecureHttp: true,
          ),
          tokens: GoogleDriveTokens(
            accessToken: accessToken,
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
            scope: GoogleDriveScope.appDataFolder,
          ),
          logger: logger,
          initialBackoff: const Duration(milliseconds: 5),
          delayFn: (Duration d) async => recordedDelays.add(d),
          resumableUploadThresholdBytes: customThreshold,
          resumableChunkSizeBytes: chunkSize,
        );

        // a. Payload at exact threshold (<= 512 KiB) stays on uploadType=multipart.
        final boundaryBytes = makePatternBytes(customThreshold, 7);
        await provider.uploadFile('blobs/boundary.bin', boundaryBytes);
        expect(driveServer.postUploadCount, 1);
        expect(driveServer.resumableInitPostCount, 0);
        expect(
          await provider.downloadFile('blobs/boundary.bin'),
          orderedEquals(boundaryBytes),
        );

        // b. New file above threshold (> 512 KiB) uses POST uploadType=resumable
        //    with 3 chunks (256 KiB + 256 KiB + 128 KiB + 137 B), 308 Resume Incomplete,
        //    and recovers transparently from a transient 503 on chunk #2.
        final largeCreateBytes = makePatternBytes(640 * 1024 + 137, 19);
        driveServer.scriptedFaults.add(
          const _ScriptedDriveFault(
            statusCode: HttpStatus.serviceUnavailable,
            methodFilter: 'PUT',
            pathPrefixFilter: '/upload/drive/v3/files',
            skipOnRemaining: 1, // let chunk 1 succeed, fail first attempt of chunk 2
          ),
        );

        await provider.uploadFile('blobs/large.inkpack', largeCreateBytes);
        expect(driveServer.resumableInitPostCount, 1);
        expect(driveServer.resumableInitPatchCount, 0);
        expect(driveServer.resumable308Count, 2);
        // 3 successful PUT chunks (the 503 fault was intercepted before resumablePutCount).
        expect(driveServer.resumablePutCount, 3);
        expect(recordedDelays, equals(const <Duration>[Duration(milliseconds: 5)]));
        expect(
          driveServer.recordedContentRanges,
          equals(<String>[
            'bytes 0-262143/${largeCreateBytes.length}',
            'bytes 262144-524287/${largeCreateBytes.length}',
            'bytes 524288-${largeCreateBytes.length - 1}/${largeCreateBytes.length}',
          ]),
        );

        final downloadedCreate = await provider.downloadFile(
          'blobs/large.inkpack',
        );
        expect(downloadedCreate, isNotNull);
        expect(downloadedCreate, orderedEquals(largeCreateBytes));

        // c. Updating an existing file above threshold uses PATCH uploadType=resumable
        //    with multi-chunk 308 responses and replaces bytes in-place.
        final largeUpdateBytes = makePatternBytes(700 * 1024 + 55, 43);
        driveServer.recordedContentRanges.clear();
        await provider.uploadFile('blobs/large.inkpack', largeUpdateBytes);
        expect(driveServer.resumableInitPostCount, 1);
        expect(driveServer.resumableInitPatchCount, 1);
        expect(driveServer.resumable308Count, 4);
        expect(driveServer.resumablePutCount, 6);
        expect(
          driveServer.recordedContentRanges,
          equals(<String>[
            'bytes 0-262143/${largeUpdateBytes.length}',
            'bytes 262144-524287/${largeUpdateBytes.length}',
            'bytes 524288-${largeUpdateBytes.length - 1}/${largeUpdateBytes.length}',
          ]),
        );

        final downloadedUpdate = await provider.downloadFile(
          'blobs/large.inkpack',
        );
        expect(downloadedUpdate, isNotNull);
        expect(downloadedUpdate, orderedEquals(largeUpdateBytes));

        // d. Default 5 MiB threshold triggers resumable upload for a real > 5 MiB payload.
        final defaultThresholdProvider = GoogleDriveSyncProvider(
          config: GoogleDriveConfig(
            scope: GoogleDriveScope.appDataFolder,
            apiBaseUrl: driveServer.apiBaseUrl,
            uploadBaseUrl: driveServer.uploadBaseUrl,
            allowInsecureHttp: true,
          ),
          tokens: GoogleDriveTokens(
            accessToken: accessToken,
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
            scope: GoogleDriveScope.appDataFolder,
          ),
          logger: logger,
          delayFn: (_) async {},
        );
        final overFiveMbBytes = makePatternBytes(5 * 1024 * 1024 + 1024, 91);
        await defaultThresholdProvider.uploadFile(
          'blobs/real_over_5mb.inkpack',
          overFiveMbBytes,
        );
        expect(driveServer.resumableInitPostCount, 2);
        final downloadedFiveMb = await defaultThresholdProvider.downloadFile(
          'blobs/real_over_5mb.inkpack',
        );
        expect(downloadedFiveMb, isNotNull);
        expect(downloadedFiveMb!.length, overFiveMbBytes.length);
        expect(downloadedFiveMb, orderedEquals(overFiveMbBytes));

        // e. Untrusted cross-origin Location header is rejected before any PUT.
        final putsBeforeBadLoc = driveServer.resumablePutCount;
        driveServer.overrideResumableLocation =
            'https://evil.example.com/upload?upload_id=stolen';
        await expectLater(
          provider.uploadFile('blobs/untrusted.bin', largeCreateBytes),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('untrusted'),
            ),
          ),
        );
        driveServer.overrideResumableLocation = null;
        expect(driveServer.resumablePutCount, putsBeforeBadLoc);

        // Logs must never leak access tokens or resumable upload_id query params.
        final logs = await logger.readLogs();
        expect(logs, isNot(contains(accessToken)));
        expect(logs, isNot(contains('upload_id=')));
        expect(logs, isNot(contains('resumable_sess_')));
      },
    );
  });

  group(
    'Group 3: Invariant #4, SettingsDialog Manual Update Checker & Entitlements',
    () {
      testWidgets(
        '7. SettingsDialog makes ZERO background HTTP requests on mount and checks GitHub Releases only on explicit button tap',
        (WidgetTester tester) async {
          final prevOverrides = HttpOverrides.current;
          HttpOverrides.global = null;
          addTearDown(() => HttpOverrides.global = prevOverrides);

          tester.view.physicalSize = const Size(1280, 960);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final tempRoot = Directory.systemTemp.createTempSync(
            'ink_notes_m18_5_ui_',
          );
          final uiDirs = AppDirectories(overrideRootDir: tempRoot);
          addTearDown(() {
            if (tempRoot.existsSync()) {
              try {
                tempRoot.deleteSync(recursive: true);
              } catch (_) {}
            }
          });

          late _MockGitHubReleasesServer mockServer;
          await tester.runAsync(() async {
            mockServer = await _MockGitHubReleasesServer.start(
              jsonBody: <String, Object?>{
                'tag_name': 'v0.7.0',
                'html_url':
                    'https://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
                'body': 'M18.5 release notes',
              },
            );
          });

          final launchedUrls = <Uri>[];
          try {
            final checkerService = UpdateCheckerService(
              endpointUri: mockServer.endpointUri,
              allowInsecureHttp: true,
            );

            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  appDirectoriesProvider.overrideWithValue(uiDirs),
                  autoBackupTriggerProvider.overrideWith((ref) async => null),
                  updateCheckerServiceProvider.overrideWithValue(checkerService),
                  appVersionProvider.overrideWith((ref) async => '0.6.0'),
                ],
                child: InkNotesApp(
                  localeOverride: const Locale('en'),
                  home: Scaffold(
                    body: Center(
                      child: SettingsDialog(
                        onOpenBackups: () {},
                        onLaunchReleaseUrl: (Uri url) async {
                          launchedUrls.add(url);
                          return true;
                        },
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Invariant #4: ZERO HTTP requests made simply by opening SettingsDialog.
            expect(mockServer.requestCount, 0);

            final checkButton = find.byKey(
              const Key('settings_check_updates_button'),
            );
            expect(checkButton, findsOneWidget);
            await tester.ensureVisible(checkButton);
            await tester.pumpAndSettle();

            await tester.tap(checkButton);
            await tester.pump();

            // Alternate OS I/O turns and widget frame pumps until update banner renders.
            final openReleaseButton = find.byKey(
              const Key('settings_open_release_button'),
            );
            for (var attempt = 0; attempt < 60; attempt++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 25)),
              );
              await tester.pump();
              if (openReleaseButton.evaluate().isNotEmpty) {
                break;
              }
            }
            await tester.pumpAndSettle();

            // Exactly 1 HTTP request triggered by the explicit user tap.
            expect(mockServer.requestCount, 1);

            final statusBanner = find.byKey(
              const Key('settings_update_status_banner'),
            );
            expect(statusBanner, findsOneWidget);
            expect(
              find.descendant(
                of: statusBanner,
                matching: find.textContaining('0.7.0'),
              ),
              findsOneWidget,
            );

            expect(openReleaseButton, findsOneWidget);
            await tester.ensureVisible(openReleaseButton);
            await tester.pumpAndSettle();
            await tester.tap(openReleaseButton);
            await tester.pumpAndSettle();

            expect(launchedUrls, <Uri>[
              Uri.parse(
                'https://github.com/paoloojs/inknotes/releases/tag/v0.7.0',
              ),
            ]);

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 50));
          } finally {
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 25));
              await mockServer.close();
            });
          }
        },
      );

      test(
        '8. SyncPreferencesStore persists Google Drive config without tokens and macOS entitlements include network client & server',
        () async {
          final tempDir = await Directory.systemTemp.createTemp(
            'ink_notes_m18_5_prefs_',
          );
          addTearDown(() => _deleteTempDirSafely(tempDir));

          final dirs = AppDirectories(overrideRootDir: tempDir);
          final store = SyncPreferencesStore(directories: dirs);

          // Offline-first default remains SyncMode.disabled.
          expect((await store.load()).mode, SyncMode.disabled);

          const savedPrefs = SyncPreferences(
            mode: SyncMode.googleDrive,
            googleDriveScope: GoogleDriveScope.driveFile,
            googleDriveClientId:
                'custom-client-123.apps.googleusercontent.com',
          );
          await store.save(savedPrefs);

          final prefsFile = await dirs.syncPreferencesFile();
          expect(await prefsFile.exists(), isTrue);
          final rawJson = await prefsFile.readAsString();
          final lowerJson = rawJson.toLowerCase();
          expect(lowerJson, isNot(contains('accesstoken')));
          expect(lowerJson, isNot(contains('access_token')));
          expect(lowerJson, isNot(contains('refreshtoken')));
          expect(lowerJson, isNot(contains('refresh_token')));
          expect(lowerJson, isNot(contains('password')));

          final reloaded = await store.load();
          expect(reloaded, equals(savedPrefs));
          expect(reloaded.mode, SyncMode.googleDrive);
          expect(reloaded.googleDriveScope, GoogleDriveScope.driveFile);
          expect(
            reloaded.googleDriveClientId,
            'custom-client-123.apps.googleusercontent.com',
          );

          // Verify macOS sandbox entitlements enable both outbound HTTPS client
          // and loopback OAuth callback server.
          for (final entitlementsPath in const <String>[
            'macos/Runner/Release.entitlements',
            'macos/Runner/DebugProfile.entitlements',
          ]) {
            final file = File(entitlementsPath);
            expect(
              await file.exists(),
              isTrue,
              reason: 'Missing entitlements file: $entitlementsPath',
            );
            final content = await file.readAsString();
            expect(
              content,
              contains('<key>com.apple.security.network.client</key>'),
              reason: '$entitlementsPath must include network.client',
            );
            expect(
              content,
              contains('<key>com.apple.security.network.server</key>'),
              reason: '$entitlementsPath must include network.server',
            );
          }
        },
      );
    },
  );
}
