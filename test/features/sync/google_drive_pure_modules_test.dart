// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_models.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_protocol.dart';
import 'package:ink_notes/features/sync/data/google_drive/google_drive_retry_policy.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/google_drive_sync_provider.dart';

void main() {
  group('GoogleDriveModels & Constants', () {
    test('GoogleDriveConfig defaults preserve offline-first Drive v3 URLs', () {
      const cfg = GoogleDriveConfig();
      expect(cfg.scope, GoogleDriveScope.appDataFolder);
      expect(cfg.rootFolderName, 'InkNotes');
      expect(cfg.apiBaseUrl, 'https://www.googleapis.com/drive/v3');
      expect(cfg.uploadBaseUrl, 'https://www.googleapis.com/upload/drive/v3');
      expect(cfg.allowInsecureHttp, isFalse);
    });

    test('GoogleDriveSyncProvider constants match GoogleDriveConstants', () {
      expect(
        GoogleDriveSyncProvider.defaultMaxRetries,
        GoogleDriveConstants.defaultMaxRetries,
      );
      expect(
        GoogleDriveSyncProvider.defaultInitialBackoff,
        GoogleDriveConstants.defaultInitialBackoff,
      );
      expect(
        GoogleDriveSyncProvider.defaultMaxBackoff,
        GoogleDriveConstants.defaultMaxBackoff,
      );
      expect(
        GoogleDriveSyncProvider.defaultResumableUploadThresholdBytes,
        GoogleDriveConstants.defaultResumableUploadThresholdBytes,
      );
      expect(
        GoogleDriveSyncProvider.defaultResumableChunkSizeBytes,
        GoogleDriveConstants.defaultResumableChunkSizeBytes,
      );
      expect(
        GoogleDriveSyncProvider.defaultMaxBinaryResponseBytes,
        GoogleDriveConstants.defaultMaxBinaryResponseBytes,
      );
      expect(
        GoogleDriveSyncProvider.defaultReceiveTimeout,
        GoogleDriveConstants.defaultReceiveTimeout,
      );
    });
  });

  group('GoogleDriveProtocol — URIs, paths & queries', () {
    test(
      'validatedBaseUri enforces HTTPS unless loopback or explicitly allowed',
      () {
        expect(
          GoogleDriveProtocol.validatedBaseUri(
            'https://www.googleapis.com/drive/v3',
            'API base URL',
            allowInsecureHttp: false,
          ).scheme,
          'https',
        );
        for (final loopback in const <String>[
          'http://localhost:8080/drive/v3',
          'http://127.0.0.1:9000/drive/v3',
          'http://[::1]:9000/drive/v3',
        ]) {
          expect(
            GoogleDriveProtocol.validatedBaseUri(
              loopback,
              'API base URL',
              allowInsecureHttp: false,
            ).scheme,
            'http',
          );
        }
        expect(
          GoogleDriveProtocol.validatedBaseUri(
            'http://drive.internal/v3',
            'API base URL',
            allowInsecureHttp: true,
          ).host,
          'drive.internal',
        );

        for (final invalid in const <String>[
          '',
          '   ',
          'not-a-uri',
          'http://example.com/drive/v3',
          'ftp://www.googleapis.com/drive/v3',
        ]) {
          expect(
            () => GoogleDriveProtocol.validatedBaseUri(
              invalid,
              'API base URL',
              allowInsecureHttp: false,
            ),
            throwsA(isA<FormatException>()),
            reason: 'Expected "$invalid" to be rejected',
          );
        }
      },
    );

    test('validatedResumableSessionUri accepts same-origin and trusted googleapis.com', () {
      final uploadBase = Uri.parse(
        'https://www.googleapis.com/upload/drive/v3',
      );
      final trustedSession = Uri.parse(
        'https://upload.googleapis.com/upload/drive/v3/files?upload_id=secret',
      );
      expect(
        GoogleDriveProtocol.validatedResumableSessionUri(
          trustedSession,
          uploadBase,
          allowInsecureHttp: false,
        ),
        trustedSession,
      );

      final localBase = Uri.parse('http://127.0.0.1:8123/upload/drive/v3');
      final localSession = Uri.parse(
        'http://127.0.0.1:8123/resumable/session-1?upload_id=abc',
      );
      expect(
        GoogleDriveProtocol.validatedResumableSessionUri(
          localSession,
          localBase,
          allowInsecureHttp: false,
        ),
        localSession,
      );

      expect(
        () => GoogleDriveProtocol.validatedResumableSessionUri(
          Uri.parse('https://evil.example.com/upload'),
          uploadBase,
          allowInsecureHttp: false,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(
        () => GoogleDriveProtocol.validatedResumableSessionUri(
          Uri.parse('http://www.googleapis.com/upload/drive/v3'),
          uploadBase,
          allowInsecureHttp: false,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(
        () => GoogleDriveProtocol.validatedResumableSessionUri(
          Uri.parse('https://googleapis.com.evil.example/upload'),
          uploadBase,
          allowInsecureHttp: false,
        ),
        throwsA(isA<HttpException>()),
      );
    });

    test('normalizeAndValidatePath rejects empty and SQLite files', () {
      expect(
        GoogleDriveProtocol.normalizeAndValidatePath(r'notebooks\nb1\p1.ink'),
        'notebooks/nb1/p1.ink',
      );
      expect(
        GoogleDriveProtocol.normalizeAndValidatePath('', allowEmpty: true),
        '',
      );
      expect(
        () => GoogleDriveProtocol.normalizeAndValidatePath(''),
        throwsA(isA<FormatException>()),
      );
      for (final sqlitePath in const <String>[
        'library.sqlite',
        'backups/LIBRARY.SQLITE-wal',
        'nested/db.sqlite-shm',
      ]) {
        expect(
          () => GoogleDriveProtocol.normalizeAndValidatePath(sqlitePath),
          throwsA(isA<FormatException>()),
          reason: 'Expected SQLite path "$sqlitePath" to be rejected',
        );
      }
    });

    test(
      'escapeDriveQueryValue and query builders escape quotes and backslashes',
      () {
        expect(
          GoogleDriveProtocol.escapeDriveQueryValue(r"O'Reilly\Notes'1"),
          r"O\'Reilly\\Notes\'1",
        );

        final folderQ = GoogleDriveProtocol.buildFolderLookupQuery(
          r"My'Notes\Dir",
        );
        expect(
          folderQ,
          contains("mimeType = 'application/vnd.google-apps.folder'"),
        );
        expect(folderQ, contains(r"name = 'My\'Notes\\Dir'"));
        expect(folderQ, contains('trashed = false'));

        final matchQ = GoogleDriveProtocol.buildMatchingFilesQuery(
          parentId: "parent'1",
          normalizedPath: "notebooks/nb'1/manifest.json",
        );
        expect(matchQ, contains(r"'parent\'1' in parents"));
        expect(
          matchQ,
          contains(
            r"key='inknotesPath' and value='notebooks/nb\'1/manifest.json'",
          ),
        );
        expect(matchQ, contains(r"name = 'notebooks/nb\'1/manifest.json'"));

        expect(
          GoogleDriveProtocol.buildParentChildrenQuery('appDataFolder'),
          "'appDataFolder' in parents and trashed = false",
        );
      },
    );

    test('buildEndpointUri encodes segments and sanitizedUriForDiagnostics strips secrets', () {
      final base = Uri.parse('https://www.googleapis.com/drive/v3');
      final uri = GoogleDriveProtocol.buildEndpointUri(
        base,
        const <String>['files', 'id with/slash'],
        queryParameters: const <String, String>{
          'alt': 'media',
          'upload_id': 'super-secret-token',
        },
      );
      expect(uri.path, '/drive/v3/files/id%20with%2Fslash');
      expect(uri.queryParameters['alt'], 'media');

      final sanitized = GoogleDriveProtocol.sanitizedUriForDiagnostics(
        Uri.parse(
          'https://user:pass@www.googleapis.com:443/drive/v3/files?upload_id=secret#frag',
        ),
      );
      expect(sanitized.hasQuery, isFalse);
      expect(sanitized.hasFragment, isFalse);
      expect(sanitized.userInfo, isEmpty);
      expect(sanitized.toString(), 'https://www.googleapis.com/drive/v3/files');
      expect(
        GoogleDriveProtocol.safeLogUri(uri),
        isNot(contains('super-secret-token')),
      );
    });
  });

  group('GoogleDriveProtocol — Metadata, range & multipart', () {
    test(
      'decodeJsonMap and extractFileId handle valid and malformed payloads',
      () {
        final valid = Uint8List.fromList(utf8.encode('{"id":"  file-42  "}'));
        expect(GoogleDriveProtocol.decodeJsonMap(valid), isNotNull);
        expect(GoogleDriveProtocol.extractFileId(valid), 'file-42');

        expect(GoogleDriveProtocol.decodeJsonMap(Uint8List(0)), isNull);
        expect(
          GoogleDriveProtocol.decodeJsonMap(
            Uint8List.fromList(utf8.encode('[1, 2, 3]')),
          ),
          isNull,
        );
        expect(
          GoogleDriveProtocol.decodeJsonMap(
            Uint8List.fromList(utf8.encode('{invalid')),
          ),
          isNull,
        );
        expect(
          GoogleDriveProtocol.extractFileId(
            Uint8List.fromList(utf8.encode('{"id":"   "}')),
          ),
          isNull,
        );
      },
    );

    test(
      'extractNormalizedPath prefers appProperties.inknotesPath over name',
      () {
        expect(
          GoogleDriveProtocol.extractNormalizedPath(<String, Object?>{
            'name': 'fallback.json',
            'appProperties': <String, Object?>{
              'inknotesPath': r'notebooks\nb1\manifest.json',
            },
          }),
          'notebooks/nb1/manifest.json',
        );
        expect(
          GoogleDriveProtocol.extractNormalizedPath(<String, Object?>{
            'name': 'sync_tombstones.json',
          }),
          'sync_tombstones.json',
        );
        expect(
          GoogleDriveProtocol.extractNormalizedPath(<String, Object?>{
            'name': '../escape.json',
          }),
          isNull,
        );
        expect(
          GoogleDriveProtocol.extractNormalizedPath(const <String, Object?>{}),
          isNull,
        );
      },
    );

    test('parseSizeBytes and parseModifiedTime handle edge cases safely', () {
      expect(GoogleDriveProtocol.parseSizeBytes(128), 128);
      expect(GoogleDriveProtocol.parseSizeBytes(-5), 0);
      expect(GoogleDriveProtocol.parseSizeBytes(42.9), 42);
      expect(GoogleDriveProtocol.parseSizeBytes(double.nan), 0);
      expect(GoogleDriveProtocol.parseSizeBytes('  2048  '), 2048);
      expect(GoogleDriveProtocol.parseSizeBytes('-10'), 0);
      expect(GoogleDriveProtocol.parseSizeBytes('abc'), 0);

      final parsed = GoogleDriveProtocol.parseModifiedTime(
        '2026-03-15T12:30:00+02:00',
      );
      expect(parsed, DateTime.utc(2026, 3, 15, 10, 30));
      expect(GoogleDriveProtocol.parseModifiedTime('  '), isNull);
      expect(GoogleDriveProtocol.parseModifiedTime('not-a-date'), isNull);
      expect(GoogleDriveProtocol.parseModifiedTime(12345), isNull);
    });

    test('parseResumeRangeNextOffset validates bounds and start=0', () {
      expect(
        GoogleDriveProtocol.parseResumeRangeNextOffset('bytes=0-1023', 4096),
        1024,
      );
      expect(
        GoogleDriveProtocol.parseResumeRangeNextOffset('  BYTES=0-0  ', 10),
        1,
      );
      expect(
        GoogleDriveProtocol.parseResumeRangeNextOffset('bytes=0-9', 10),
        10,
      );
      expect(
        GoogleDriveProtocol.parseResumeRangeNextOffset('bytes=0-10', 10),
        isNull,
      );
      expect(
        GoogleDriveProtocol.parseResumeRangeNextOffset('bytes=1-10', 20),
        isNull,
      );
      expect(
        GoogleDriveProtocol.parseResumeRangeNextOffset('items=0-5', 20),
        isNull,
      );
      expect(GoogleDriveProtocol.parseResumeRangeNextOffset(null, 20), isNull);
    });

    test('buildUploadMetadata and buildMultipartRelatedBody frame payload accurately', () {
      final createMeta = GoogleDriveProtocol.buildUploadMetadata(
        'notebooks/nb1/manifest.json',
        'parent-1',
        null,
      );
      expect(createMeta['parents'], <String>['parent-1']);
      expect(createMeta['appProperties'], <String, String>{
        'inknotesPath': 'notebooks/nb1/manifest.json',
      });

      final patchMeta = GoogleDriveProtocol.buildUploadMetadata(
        'notebooks/nb1/manifest.json',
        'parent-1',
        'existing-file-id',
      );
      expect(patchMeta.containsKey('parents'), isFalse);

      final boundary = GoogleDriveProtocol.generateMultipartBoundary();
      expect(boundary, startsWith('inknotes_drive_boundary_'));
      final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final body = GoogleDriveProtocol.buildMultipartRelatedBody(
        boundary: boundary,
        metadata: createMeta,
        contentBytes: payload,
      );
      final text = latin1.decode(body);
      expect(
        text,
        contains(
          '--$boundary\r\nContent-Type: application/json; charset=UTF-8',
        ),
      );
      expect(
        text,
        contains('--$boundary\r\nContent-Type: application/octet-stream'),
      );
      expect(text, endsWith('\r\n--$boundary--\r\n'));
    });
  });

  group('GoogleDriveRetryPolicy — Error classification & backoff', () {
    test('classifies transient vs non-transient exceptions consistently with provider', () {
      for (final msg in const <String>[
        'Software caused connection abort',
        'Connection Reset by peer',
        'Connection closed before full header was received',
        'Write failed: Broken pipe',
      ]) {
        final ex = HttpException(msg);
        expect(GoogleDriveRetryPolicy.isTransientHttpException(ex), isTrue);
        expect(GoogleDriveSyncProvider.isTransientHttpException(ex), isTrue);
        expect(GoogleDriveRetryPolicy.isRetryableNetworkException(ex), isTrue);
        expect(GoogleDriveSyncProvider.isRetryableNetworkException(ex), isTrue);
      }

      const permHttp = HttpException('Invalid HTTP response header');
      expect(
        GoogleDriveRetryPolicy.isTransientHttpException(permHttp),
        isFalse,
      );
      expect(
        GoogleDriveRetryPolicy.isRetryableNetworkException(permHttp),
        isFalse,
      );

      expect(
        GoogleDriveRetryPolicy.isRetryableNetworkException(
          const SocketException('unreachable'),
        ),
        isTrue,
      );
      expect(
        GoogleDriveRetryPolicy.isRetryableNetworkException(
          TimeoutException('timed out'),
        ),
        isTrue,
      );
      expect(
        GoogleDriveRetryPolicy.isRetryableNetworkException(
          const HandshakeException('tls reset'),
        ),
        isTrue,
      );
      expect(
        GoogleDriveRetryPolicy.isRetryableNetworkException(
          const FormatException('bad payload'),
        ),
        isFalse,
      );
    });

    test('detects rateLimitExceeded across Google API JSON shapes', () {
      final rateLimitPayloads = <String>[
        '{"reason":"rateLimitExceeded"}',
        '{"error":{"reason":"userRateLimitExceeded"}}',
        '{"error":{"errors":[{"domain":"usageLimits","reason":"rateLimitExceeded"}]}}',
        '{"error":{"details":[{"reason":"userRateLimitExceeded"}]}}',
      ];
      for (final raw in rateLimitPayloads) {
        final bytes = Uint8List.fromList(utf8.encode(raw));
        expect(GoogleDriveRetryPolicy.isRateLimitForbiddenBody(bytes), isTrue);
        expect(
          GoogleDriveRetryPolicy.isTransientHttpStatus(
            HttpStatus.forbidden,
            bytes,
          ),
          isTrue,
        );
      }

      final nonRateLimit = Uint8List.fromList(
        utf8.encode(
          '{"error":{"errors":[{"reason":"insufficientPermissions"}]}}',
        ),
      );
      expect(
        GoogleDriveRetryPolicy.isRateLimitForbiddenBody(nonRateLimit),
        isFalse,
      );
      expect(
        GoogleDriveRetryPolicy.isTransientHttpStatus(
          HttpStatus.forbidden,
          nonRateLimit,
        ),
        isFalse,
      );

      for (final transientCode in const <int>[429, 500, 502, 503, 504]) {
        expect(
          GoogleDriveRetryPolicy.isTransientHttpStatus(
            transientCode,
            Uint8List(0),
          ),
          isTrue,
        );
      }
      for (final permanentCode in const <int>[200, 308, 400, 401, 404, 412]) {
        expect(
          GoogleDriveRetryPolicy.isTransientHttpStatus(
            permanentCode,
            Uint8List(0),
          ),
          isFalse,
        );
      }
    });

    test('parseRetryAfter and computeRetryDelay honor Retry-After and cap exponential backoff', () {
      final fixedNow = DateTime.utc(2026, 3, 15, 12, 0, 0);
      final policy = GoogleDriveRetryPolicy(
        initialBackoff: const Duration(milliseconds: 500),
        maxBackoff: const Duration(seconds: 10),
        clock: () => fixedNow,
      );

      expect(policy.parseRetryAfter('4'), const Duration(seconds: 4));
      expect(policy.parseRetryAfter('60'), const Duration(seconds: 10));
      expect(policy.parseRetryAfter('0'), Duration.zero);
      expect(policy.parseRetryAfter('-3'), Duration.zero);
      expect(policy.parseRetryAfter('   '), isNull);
      expect(policy.parseRetryAfter('not-a-date'), isNull);

      final futureDate = HttpDate.format(
        fixedNow.add(const Duration(seconds: 7)),
      );
      expect(policy.parseRetryAfter(futureDate), const Duration(seconds: 7));

      final farFutureDate = HttpDate.format(
        fixedNow.add(const Duration(minutes: 5)),
      );
      expect(
        policy.parseRetryAfter(farFutureDate),
        const Duration(seconds: 10),
      );

      final pastDate = HttpDate.format(
        fixedNow.subtract(const Duration(seconds: 5)),
      );
      expect(policy.parseRetryAfter(pastDate), Duration.zero);

      expect(policy.computeRetryDelay(0), const Duration(milliseconds: 500));
      expect(policy.computeRetryDelay(1), const Duration(seconds: 1));
      expect(policy.computeRetryDelay(2), const Duration(seconds: 2));
      expect(policy.computeRetryDelay(3), const Duration(seconds: 4));
      expect(policy.computeRetryDelay(4), const Duration(seconds: 8));
      expect(policy.computeRetryDelay(5), const Duration(seconds: 10));
      expect(policy.computeRetryDelay(100), const Duration(seconds: 10));

      expect(
        policy.computeRetryDelay(0, retryAfterHeader: '3'),
        const Duration(seconds: 3),
      );

      final zeroPolicy = GoogleDriveRetryPolicy(
        initialBackoff: Duration.zero,
        maxBackoff: const Duration(seconds: 10),
      );
      expect(zeroPolicy.computeRetryDelay(2), Duration.zero);
    });
  });
}
