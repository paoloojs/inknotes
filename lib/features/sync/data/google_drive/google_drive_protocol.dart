// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../../../core/logging/local_log_service.dart';
import '../../../../shared/platform/app_directories.dart';
import 'google_drive_models.dart';

/// Pure-Dart Google Drive REST v3 URI, path, query, JSON metadata, multipart,
/// and resumable-range helpers (zero network or disk I/O).
abstract final class GoogleDriveProtocol {
  /// Returns `true` when [hostLower] (already lowercased) is a loopback host.
  static bool isLoopbackHost(String hostLower) =>
      hostLower == 'localhost' ||
      hostLower == '127.0.0.1' ||
      hostLower == '::1' ||
      hostLower == '[::1]';

  /// Returns `true` when [hostLower] belongs to `googleapis.com`.
  static bool isTrustedGoogleApisHost(String hostLower) =>
      hostLower == 'googleapis.com' || hostLower.endsWith('.googleapis.com');

  /// Parses and validates a Google Drive API or upload base URL, enforcing
  /// HTTPS unless [allowInsecureHttp] is enabled or the host is loopback.
  static Uri validatedBaseUri(
    String rawUrl,
    String label, {
    required bool allowInsecureHttp,
  }) {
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
      if (allowInsecureHttp || isLoopbackHost(hostLower)) {
        return uri;
      }
    }
    throw FormatException(
      'Google Drive $label must use HTTPS (or localhost/explicitly allowed HTTP): '
      '"$trimmed"',
    );
  }

  /// Normalizes a relative POSIX path and rejects empty paths (unless
  /// [allowEmpty] is `true`) and any `.sqlite` database segments.
  static String normalizeAndValidatePath(
    String relativePath, {
    bool allowEmpty = false,
  }) {
    final normalized = AppDirectories.normalizeRelativePath(relativePath);
    if (!allowEmpty && normalized.isEmpty) {
      throw FormatException('Relative path must not be empty: "$relativePath"');
    }
    if (containsSqliteSegment(normalized)) {
      throw FormatException(
        'SQLite database files must never be synced remotely: "$relativePath"',
      );
    }
    return normalized;
  }

  /// Returns `true` when [normalizedPath] references a SQLite database file.
  static bool containsSqliteSegment(String normalizedPath) =>
      normalizedPath.toLowerCase().contains('.sqlite');

  /// Escapes backslashes and single quotes for Google Drive v3 `q` filters.
  static String escapeDriveQueryValue(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  /// Builds a Drive v3 `q` filter matching non-trashed folders named [folderName].
  static String buildFolderLookupQuery(String folderName) {
    final escapedName = escapeDriveQueryValue(folderName);
    return "mimeType = '${GoogleDriveConstants.folderMimeType}' "
        "and name = '$escapedName' and trashed = false";
  }

  /// Builds a Drive v3 `q` filter matching files under [parentId] whose
  /// `appProperties.inknotesPath` or `name` equals [normalizedPath].
  static String buildMatchingFilesQuery({
    required String parentId,
    required String normalizedPath,
  }) {
    final escapedParent = escapeDriveQueryValue(parentId);
    final escapedPath = escapeDriveQueryValue(normalizedPath);
    return "'$escapedParent' in parents and trashed = false and "
        "(appProperties has { key='${GoogleDriveConstants.inknotesPathProperty}' "
        "and value='$escapedPath' } or name = '$escapedPath')";
  }

  /// Builds a Drive v3 `q` filter matching all non-trashed children of [parentId].
  static String buildParentChildrenQuery(String parentId) {
    final escapedParent = escapeDriveQueryValue(parentId);
    return "'$escapedParent' in parents and trashed = false";
  }

  /// Appends URL-encoded [extraSegments] and optional [queryParameters] to [baseUri].
  static Uri buildEndpointUri(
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

  /// Strips query parameters, fragments, and userInfo so logs/errors never leak
  /// OAuth tokens or resumable upload session IDs.
  static Uri sanitizedUriForDiagnostics(Uri uri) => Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
  );

  /// String representation of [sanitizedUriForDiagnostics].
  static String safeLogUri(Uri uri) =>
      sanitizedUriForDiagnostics(uri).toString();

  /// Validates the `Location` URI returned when initiating a Drive resumable
  /// upload session, ensuring it stays on the same origin or a trusted HTTPS
  /// `*.googleapis.com` host.
  static Uri validatedResumableSessionUri(
    Uri candidate,
    Uri uploadBaseUri, {
    required bool allowInsecureHttp,
    LocalLogService? logger,
    String logSource = GoogleDriveConstants.logSource,
  }) {
    if (!candidate.hasScheme || candidate.host.isEmpty) {
      throw HttpException(
        'Google Drive resumable upload returned an invalid session Location',
        uri: sanitizedUriForDiagnostics(uploadBaseUri),
      );
    }
    final scheme = candidate.scheme.toLowerCase();
    final hostLower = candidate.host.toLowerCase();
    final baseScheme = uploadBaseUri.scheme.toLowerCase();
    final baseHostLower = uploadBaseUri.host.toLowerCase();

    final schemeAllowed =
        scheme == 'https' ||
        (scheme == 'http' && (allowInsecureHttp || isLoopbackHost(hostLower)));

    final sameOrigin =
        scheme == baseScheme &&
        hostLower == baseHostLower &&
        candidate.port == uploadBaseUri.port;
    final trustedGoogleApis =
        scheme == 'https' &&
        baseScheme == 'https' &&
        isTrustedGoogleApisHost(baseHostLower) &&
        isTrustedGoogleApisHost(hostLower);

    if (!schemeAllowed || (!sameOrigin && !trustedGoogleApis)) {
      logger?.log(
        'Rejected untrusted Google Drive resumable upload Location '
        '${safeLogUri(candidate)}.',
        level: LogLevel.warn,
        source: logSource,
      );
      throw HttpException(
        'Google Drive resumable upload returned an untrusted session Location',
        uri: sanitizedUriForDiagnostics(candidate),
      );
    }
    return candidate;
  }

  /// Parses an HTTP 308 `Range: bytes=0-<end>` header and returns the next byte
  /// offset (`end + 1`), or `null` if malformed or out of bounds.
  static int? parseResumeRangeNextOffset(String? rawRange, int totalBytes) {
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

  /// Extracts and normalizes the InkNotes relative path from a Drive file entry,
  /// preferring `appProperties.inknotesPath` and falling back to `name`.
  static String? extractNormalizedPath(Map<String, Object?> fileEntry) {
    String? rawPath;
    final appProps = fileEntry['appProperties'];
    if (appProps is Map) {
      final propValue = appProps[GoogleDriveConstants.inknotesPathProperty];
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

  /// Safely decodes a UTF-8 JSON object from [bytes], returning `null` if empty
  /// or malformed.
  static Map<String, Object?>? decodeJsonMap(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// Extracts a trimmed non-empty Drive file `id` from a JSON response body.
  static String? extractFileId(Uint8List bytes) {
    final returnedId = decodeJsonMap(bytes)?['id'];
    if (returnedId is String && returnedId.trim().isNotEmpty) {
      return returnedId.trim();
    }
    return null;
  }

  /// Parses Drive's `size` metadata field (string or number) as a non-negative
  /// integer byte count.
  static int parseSizeBytes(Object? rawSize) {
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

  /// Parses Drive's ISO-8601 `modifiedTime` field as a UTC [DateTime].
  static DateTime? parseModifiedTime(Object? rawModified) {
    if (rawModified is! String) return null;
    final trimmed = rawModified.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc();
  }

  /// Builds the Drive metadata JSON map for creating or updating [normalized].
  static Map<String, Object?> buildUploadMetadata(
    String normalized,
    String parentId,
    String? existingId,
  ) => <String, Object?>{
    'name': normalized,
    if (existingId == null) 'parents': <String>[parentId],
    'appProperties': <String, String>{
      GoogleDriveConstants.inknotesPathProperty: normalized,
    },
  };

  /// Generates a cryptographically random `multipart/related` boundary string.
  static String generateMultipartBoundary() {
    final random = Random.secure();
    final buffer = StringBuffer('inknotes_drive_boundary_');
    for (var i = 0; i < 16; i++) {
      buffer.write(random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }

  /// Encodes a Google Drive `multipart/related` upload payload containing JSON
  /// [metadata] and raw [contentBytes].
  static Uint8List buildMultipartRelatedBody({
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
}
