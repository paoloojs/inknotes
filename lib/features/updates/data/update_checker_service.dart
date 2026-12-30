// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';

/// Fallback application version used when platform package metadata is
/// unavailable (for example, in headless unit tests).
const String kFallbackAppVersion = '1.0.4';

/// Default GitHub REST API endpoint for checking the latest InkNotes release.
const String kDefaultGitHubLatestReleaseApiUrl =
    'https://api.github.com/repos/paoloojs/inknotes/releases/latest';

/// Strict allowlist prefix for external release URLs opened in the user's
/// browser when an update is available.
const String kAllowedGitHubReleaseUrlPrefix =
    'https://github.com/paoloojs/inknotes/releases/';

const String _kAllowedReleasePathPrefix = '/paoloojs/inknotes/releases/';
const int _kMaxResponseBytes = 1024 * 1024;
const int _kMaxReleaseNotesSummaryLength = 280;

/// Outcome status of a manual update check.
enum UpdateCheckStatus { upToDate, updateAvailable, error }

/// Immutable result of a manual update check against GitHub Releases.
final class UpdateCheckResult {
  const UpdateCheckResult.upToDate({
    required this.currentVersion,
    this.latestVersion,
  }) : status = UpdateCheckStatus.upToDate,
       releaseUrl = null,
       releaseNotesSummary = null,
       errorMessage = null;

  const UpdateCheckResult.updateAvailable({
    required this.currentVersion,
    required String this.latestVersion,
    required Uri this.releaseUrl,
    this.releaseNotesSummary,
  }) : status = UpdateCheckStatus.updateAvailable,
       errorMessage = null;

  const UpdateCheckResult.error({
    required this.currentVersion,
    required String this.errorMessage,
  }) : status = UpdateCheckStatus.error,
       latestVersion = null,
       releaseUrl = null,
       releaseNotesSummary = null;

  final UpdateCheckStatus status;
  final String currentVersion;
  final String? latestVersion;
  final Uri? releaseUrl;
  final String? releaseNotesSummary;
  final String? errorMessage;

  bool get isUpdateAvailable => status == UpdateCheckStatus.updateAvailable;
  bool get isUpToDate => status == UpdateCheckStatus.upToDate;
  bool get hasError => status == UpdateCheckStatus.error;
}

/// Normalizes a raw version string for display by trimming whitespace,
/// stripping an optional leading `v`/`V`, and removing `+...` build metadata.
String normalizeSemVerDisplay(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final plusIndex = value.indexOf('+');
  if (plusIndex != -1) {
    value = value.substring(0, plusIndex);
  }
  return value.trim();
}

/// Compares two SemVer strings (`a` and `b`) according to SemVer 2.0.0
/// precedence rules.
///
/// Trims whitespace, strips an optional leading `v`/`V`, and ignores `+...`
/// build metadata so `0.7.0+8` and `v0.7.0` compare equal (`0`).
///
/// Returns `-1` when `a < b`, `0` when `a == b`, and `1` when `a > b`.
int compareSemVer(String a, String b) {
  final parsedA = _ParsedSemVer.parse(a);
  final parsedB = _ParsedSemVer.parse(b);

  final majorCmp = parsedA.major.compareTo(parsedB.major);
  if (majorCmp != 0) return majorCmp.sign;

  final minorCmp = parsedA.minor.compareTo(parsedB.minor);
  if (minorCmp != 0) return minorCmp.sign;

  final patchCmp = parsedA.patch.compareTo(parsedB.patch);
  if (patchCmp != 0) return patchCmp.sign;

  final preA = parsedA.prerelease;
  final preB = parsedB.prerelease;

  if (preA == null && preB == null) return 0;
  if (preA == null) return 1;
  if (preB == null) return -1;

  final sharedLength = preA.length < preB.length ? preA.length : preB.length;
  for (var i = 0; i < sharedLength; i++) {
    final segA = preA[i];
    final segB = preB[i];
    if (segA == segB) continue;

    final numA = int.tryParse(segA);
    final numB = int.tryParse(segB);
    if (numA != null && numB != null) {
      final numCmp = numA.compareTo(numB);
      if (numCmp != 0) return numCmp.sign;
    } else if (numA != null) {
      // SemVer 2.0.0 §11.4.3: numeric identifiers have lower precedence than
      // non-numeric identifiers.
      return -1;
    } else if (numB != null) {
      return 1;
    } else {
      final lexCmp = segA.compareTo(segB);
      if (lexCmp != 0) return lexCmp.sign;
    }
  }

  return preA.length.compareTo(preB.length).sign;
}

/// Validates that [rawUrl] is an HTTPS release page on the official InkNotes
/// GitHub repository without credentials, backslashes, or path traversal.
///
/// Returns the validated [Uri], or `null` if invalid or untrusted.
Uri? validateReleaseUrl(String? rawUrl) {
  if (rawUrl == null) return null;
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;

  // Reject backslashes (raw or percent-encoded) and whitespace/control chars.
  if (trimmed.contains(r'\') ||
      trimmed.toLowerCase().contains('%5c') ||
      RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(trimmed)) {
    return null;
  }

  // Inspect raw path segments before Uri normalization can resolve `..`.
  final schemeSep = trimmed.indexOf('://');
  if (schemeSep == -1) return null;
  final afterScheme = trimmed.substring(schemeSep + 3);
  final pathStart = afterScheme.indexOf('/');
  if (pathStart == -1) return null;
  var rawPath = afterScheme.substring(pathStart);
  final queryOrFrag = rawPath.indexOf(RegExp('[?#]'));
  if (queryOrFrag != -1) {
    rawPath = rawPath.substring(0, queryOrFrag);
  }
  for (final rawSeg in rawPath.split('/')) {
    final lowerSeg = rawSeg.toLowerCase();
    if (lowerSeg == '..' ||
        lowerSeg == '%2e%2e' ||
        lowerSeg == '.%2e' ||
        lowerSeg == '%2e.') {
      return null;
    }
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasAuthority) return null;
  if (uri.scheme != 'https') return null;
  if (uri.host.toLowerCase() != 'github.com') return null;
  if (uri.userInfo.isNotEmpty) return null;
  if (uri.hasPort && uri.port != 443) return null;
  if (uri.path.contains(r'\') || uri.pathSegments.contains('..')) return null;

  final normalized = uri.toString();
  if (!normalized.startsWith(kAllowedGitHubReleaseUrlPrefix)) return null;
  if (!uri.path.startsWith(_kAllowedReleasePathPrefix)) return null;

  final remainder = uri.path.substring(_kAllowedReleasePathPrefix.length);
  if (remainder.replaceAll('/', '').isEmpty) return null;

  return uri;
}

/// Manual, zero-telemetry update checker querying the public GitHub Releases
/// API only when explicitly invoked by the user.
///
/// Offline-first invariant: constructing [UpdateCheckerService] performs zero
/// network calls and schedules no background timers.
final class UpdateCheckerService {
  UpdateCheckerService({
    Uri? endpointUri,
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 10),
    this.allowInsecureHttp = false,
  }) : endpointUri =
           endpointUri ?? Uri.parse(kDefaultGitHubLatestReleaseApiUrl),
       _injectedClient = httpClient;

  final Uri endpointUri;
  final Duration timeout;
  final bool allowInsecureHttp;
  final HttpClient? _injectedClient;

  /// Sends a single anonymous `GET` request to [endpointUri] and compares the
  /// published release tag against [currentVersion].
  ///
  /// Never throws; network, timeout, HTTP, and parsing failures are returned
  /// as [UpdateCheckResult.error].
  Future<UpdateCheckResult> checkForUpdates({
    required String currentVersion,
  }) async {
    if (!_isAllowedEndpoint(endpointUri)) {
      return UpdateCheckResult.error(
        currentVersion: currentVersion,
        errorMessage: 'Insecure or unsupported update endpoint',
      );
    }

    final ownsClient = _injectedClient == null;
    final client =
        _injectedClient ??
        (HttpClient()
          ..connectionTimeout = timeout
          ..autoUncompress = true
          ..userAgent = null);

    try {
      final request = await client.getUrl(endpointUri).timeout(timeout);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'InkNotes');
      request.headers.removeAll(HttpHeaders.authorizationHeader);
      request.headers.removeAll(HttpHeaders.cookieHeader);
      request.cookies.clear();

      final response = await request.close().timeout(timeout);

      if (response.statusCode != HttpStatus.ok) {
        try {
          await response.drain<void>().timeout(timeout);
        } catch (drainErr) {
          LocalLogService.instance.log(
            'UpdateCheckerService failed to drain HTTP ${response.statusCode} body: $drainErr',
            level: LogLevel.warn,
            source: 'UpdateCheckerService',
          );
        }
        return UpdateCheckResult.error(
          currentVersion: currentVersion,
          errorMessage: 'HTTP ${response.statusCode}',
        );
      }

      final bodyText = await _readBoundedUtf8Body(
        response,
        maxBytes: _kMaxResponseBytes,
        timeout: timeout,
      );

      final decoded = jsonDecode(bodyText);
      if (decoded is! Map<String, dynamic>) {
        return UpdateCheckResult.error(
          currentVersion: currentVersion,
          errorMessage: 'Unexpected release payload',
        );
      }

      if (decoded['draft'] == true || decoded['prerelease'] == true) {
        return UpdateCheckResult.error(
          currentVersion: currentVersion,
          errorMessage: 'Release is a draft or prerelease',
        );
      }

      final rawTag = decoded['tag_name'];
      if (rawTag is! String || normalizeSemVerDisplay(rawTag).isEmpty) {
        return UpdateCheckResult.error(
          currentVersion: currentVersion,
          errorMessage: 'Missing release tag',
        );
      }

      final latestVersion = normalizeSemVerDisplay(rawTag);
      if (compareSemVer(currentVersion, rawTag) < 0) {
        final rawHtmlUrl = decoded['html_url'];
        final validatedUrl = validateReleaseUrl(
          rawHtmlUrl is String ? rawHtmlUrl : null,
        );
        if (validatedUrl == null) {
          return UpdateCheckResult.error(
            currentVersion: currentVersion,
            errorMessage: 'Invalid or untrusted release URL',
          );
        }

        final rawBody = decoded['body'];
        final summary = _summarizeReleaseNotes(
          rawBody is String ? rawBody : null,
        );
        return UpdateCheckResult.updateAvailable(
          currentVersion: currentVersion,
          latestVersion: latestVersion,
          releaseUrl: validatedUrl,
          releaseNotesSummary: summary,
        );
      }

      return UpdateCheckResult.upToDate(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
      );
    } on TimeoutException {
      return UpdateCheckResult.error(
        currentVersion: currentVersion,
        errorMessage: 'Update check timed out',
      );
    } on SocketException catch (e) {
      return UpdateCheckResult.error(
        currentVersion: currentVersion,
        errorMessage: 'Network error: ${e.message}',
      );
    } on HttpException catch (e) {
      return UpdateCheckResult.error(
        currentVersion: currentVersion,
        errorMessage: 'HTTP error: ${e.message}',
      );
    } on FormatException catch (e) {
      return UpdateCheckResult.error(
        currentVersion: currentVersion,
        errorMessage: 'Invalid release response: ${e.message}',
      );
    } on Object catch (e) {
      return UpdateCheckResult.error(
        currentVersion: currentVersion,
        errorMessage: e.toString(),
      );
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  bool _isAllowedEndpoint(Uri uri) {
    if (uri.scheme == 'https') return true;
    if (uri.scheme == 'http') {
      if (allowInsecureHttp) return true;
      final host = uri.host.toLowerCase();
      return host == 'localhost' ||
          host == '127.0.0.1' ||
          host == '::1' ||
          host == '[::1]';
    }
    return false;
  }

  Future<String> _readBoundedUtf8Body(
    HttpClientResponse response, {
    required int maxBytes,
    required Duration timeout,
  }) async {
    if (response.contentLength > maxBytes) {
      throw const FormatException('Response exceeds maximum allowed size');
    }

    Future<String> collect() async {
      final builder = BytesBuilder(copy: false);
      var totalBytes = 0;
      await for (final chunk in response) {
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          throw const FormatException('Response exceeds maximum allowed size');
        }
        builder.add(chunk);
      }
      return utf8.decode(builder.takeBytes());
    }

    return collect().timeout(timeout);
  }
}

String? _summarizeReleaseNotes(String? rawBody) {
  if (rawBody == null) return null;
  final collapsed = rawBody.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return null;
  if (collapsed.length <= _kMaxReleaseNotesSummaryLength) {
    return collapsed;
  }

  const ellipsis = '...';
  final cutLimit = _kMaxReleaseNotesSummaryLength - ellipsis.length;
  final candidate = collapsed.substring(0, cutLimit);
  final lastSpace = candidate.lastIndexOf(' ');
  final truncated = (lastSpace > 0 && lastSpace >= cutLimit - 40)
      ? candidate.substring(0, lastSpace)
      : candidate;
  return '${truncated.trimRight()}$ellipsis';
}

final class _ParsedSemVer {
  const _ParsedSemVer({
    required this.major,
    required this.minor,
    required this.patch,
    required this.prerelease,
  });

  final int major;
  final int minor;
  final int patch;
  final List<String>? prerelease;

  static final RegExp _semVerCorePattern = RegExp(r'^\d+\.\d+(?:\.\d+)?$');

  factory _ParsedSemVer.parse(String raw) {
    final normalized = normalizeSemVerDisplay(raw);
    final dashIndex = normalized.indexOf('-');
    final core = dashIndex == -1
        ? normalized
        : normalized.substring(0, dashIndex);
    final rawPre = dashIndex == -1
        ? ''
        : normalized.substring(dashIndex + 1).trim();
    if (!_semVerCorePattern.hasMatch(core)) {
      throw FormatException('Invalid SemVer version: "$raw"');
    }
    final parts = core.split('.');
    final preSegments = rawPre.isEmpty ? null : rawPre.split('.');
    if (preSegments != null && preSegments.any((s) => s.trim().isEmpty)) {
      throw FormatException('Invalid SemVer prerelease: "$raw"');
    }
    return _ParsedSemVer(
      major: int.parse(parts[0]),
      minor: int.parse(parts[1]),
      patch: parts.length > 2 ? int.parse(parts[2]) : 0,
      prerelease: preSegments,
    );
  }
}
